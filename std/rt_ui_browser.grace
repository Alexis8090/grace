//! Browser implementation of std.rt_ui_ssr. The server is remote. Only the
//! hydrated data, pending HTTP requests and response callbacks live here.

use std.str
use std.json_pure.{PureJsonDoc}
use std.rt_alloc.{grace_free}
use std.rt_web.{web_read}
use std.rt_ui_core.{NuiApp, NuiWindow}
use std.rt_ui_rpc.{nui_rpc_set_base, nui_rpc_set_fetch}
use std.rt_ui_html.{render_html}

extern "C" {
    fn grace_js_fetch(app: i64, id: i64, method: str, url: str, body: str, content_type: str)
    fn grace_js_dark() -> i64
}

pub struct NuiServer {
    pub next_request: i64,
}

pub struct NuiFetch {
    pub id: i64,
    pub cb: i64,
    pub status: i64,
    pub response: i64,
}

pub fn grace_nui_app_set_api_base(mut a: NuiApp, base_url: str) {
    var end = str.len(base_url)
    while end > 0 && base_url[end - 1] == 47 { end -= 1 }
    let previous = a.api_base
    a.api_base = if end == 0 { "" } else { str.slice(base_url, 0, end) }
    if !str.is_empty(previous) { __rt.str_free(previous) }
    nui_rpc_set_base(a.api_base)
    // An empty base in a browser means same-origin fetch.
    nui_rpc_set_fetch(|path: str, body: str, cb: i64| {
        grace_nui_app_fetch_post(mut a, path, body, cb)
    })
}

pub fn nui_ssr_init(mut a: NuiApp) {
    a.server = NuiServer { next_request: 1 }
    a.dark = grace_js_dark() != 0
    grace_nui_app_set_api_base(mut a, "")
    // App.new binds this dictionary to the router. Populate it before the
    // first Router.from_routes / set_root can start a loader or RPC.
    var state = web_read("state")
    if str.is_empty(state) { return }
    defer __rt.str_free(state)
    let doc = PureJsonDoc.parse(state)
    let keys = doc.keys()
    for i in 0..keys.len() {
        let key = keys.get(i)
        let value = doc.get_str(key)
        a.ssr_data.set(key, value)
    }
}

pub fn grace_nui_app_is_ssr(a: NuiApp) -> bool { a.ssr }

pub fn grace_nui_app_set_ssr_data(mut a: NuiApp, key: str, value: str) {
    if !str.is_empty(key) { a.ssr_data.set(key, value) }
}

pub fn grace_nui_app_get_ssr_data(a: NuiApp, key: str) -> str { a.ssr_data.get(key) }
pub fn grace_nui_app_has_ssr_data(a: NuiApp, key: str) -> bool { a.ssr_data.contains(key) }
pub fn grace_nui_app_clear_ssr_data(mut a: NuiApp) { a.ssr_data.clear() }

pub fn grace_nui_app_fetch(mut a: NuiApp, method: str, url: str, body: str, content_type: str, cb: i64) {
    let verb = if str.is_empty(method) { "GET" } else { method }
    let path = if str.is_empty(url) { "/" } else { url }
    let id = a.server.next_request
    a.server.next_request += 1
    a.fetches.push(NuiFetch { id: id, cb: cb, status: 0, response: 0 })
    if str.is_empty(a.api_base) || str.starts_with(path, "http://") || str.starts_with(path, "https://") {
        grace_js_fetch(__mem.ptr_of(a), id, verb, path, body, content_type)
    } else {
        let separator = if str.starts_with(path, "/") { "" } else { "/" }
        let target = a.api_base + separator + path
        grace_js_fetch(__mem.ptr_of(a), id, verb, target, body, content_type)
    }
}

pub fn grace_nui_app_fetch_get(mut a: NuiApp, url: str, cb: i64) {
    grace_nui_app_fetch(mut a, "GET", url, "", "", cb)
}

pub fn grace_nui_app_fetch_post(mut a: NuiApp, url: str, body: str, cb: i64) {
    grace_nui_app_fetch(mut a, "POST", url, body, "application/json", cb)
}

// Ownership of the NUL-terminated response passes to Grace. A request ID,
// unlike a vector index, remains valid across reordering and nested requests.
@export
pub fn grace_web_fetch_done(mut a: NuiApp, id: i64, status: i64, response: i64) {
    for i in 0..a.fetches.len() {
        var request = a.fetches[i]
        if request.id == id && request.response == 0 && !a.quit {
            request.status = status
            request.response = response
            a.fetches[i] = request
            // A fetch started before App.run can complete without a window.
            if !a.running { nui_ssr_step(mut a) }
            return
        }
    }
    grace_free(response)
}

pub fn nui_ssr_step(mut a: NuiApp) {
    var i = 0
    while i < a.fetches.len() {
        let request = a.fetches[i]
        if request.response == 0 { i += 1; continue }
        // Remove before invoking user code. A callback can grow the vector.
        let cb = request.cb
        let status = request.status
        let body = request.response
        let last = a.fetches.len() - 1
        if last != i { a.fetches[i] = a.fetches[last] }
        let _ = a.fetches.pop()
        if cb != 0 && !a.quit { let _ = __mem.call_closure2(cb, status, body) }
        grace_free(body)
    }
}

pub fn grace_nui_window_render_ssr(mut win: NuiWindow) -> str {
    render_html(mut win, false, "", "")
}

pub fn grace_nui_window_render_ssr_document(mut win: NuiWindow, js_url: str, wasm_url: str) -> str {
    render_html(mut win, true, js_url, wasm_url)
}
