//! Native UI document rendering, static generation and full-stack HTTP transport.
//! The app owns its request data, listener and outstanding desktop fetches.

use std.fs
use std.http
use std.http.{HttpServer, Request, Response}
use std.str
use std.sync.{AtomicI64}
use std.sys
use std.thread
use std.thread.{Thread}
use std.rt_ui_html.{render_html}
use std.rt_ui_core.{NuiApp, NuiWindow, nui_first_window, nui_step}
use std.rt_ui_router.{
    NuiRouter, nui_active_router, nui_route_request, nui_route_redirect, nui_route_ssr,
    grace_nui_router_route_count, grace_nui_router_route_at,
}
use std.rt_ui_rpc.{nui_rpc_dispatch, nui_rpc_status, nui_rpc_set_base, nui_rpc_set_fetch}

pub fn grace_nui_app_is_ssr(a: NuiApp) -> bool {
    a.ssr || !str.is_empty(sys.env("GRACE_SSR_OUT"))
}

pub fn grace_nui_app_on_ssr(mut a: NuiApp, cb: i64) {
    a.on_ssr = cb
}

pub fn grace_nui_app_set_ssr_data(mut a: NuiApp, key: str, val: str) {
    if !str.is_empty(key) { a.ssr_data.set(key, val) }
}

pub fn grace_nui_app_get_ssr_data(a: NuiApp, key: str) -> str {
    a.ssr_data.get(key)
}

pub fn grace_nui_app_has_ssr_data(a: NuiApp, key: str) -> bool {
    a.ssr_data.contains(key)
}

pub fn grace_nui_app_clear_ssr_data(mut a: NuiApp) {
    a.ssr_data.clear()
}

struct SsrPage {
    html: str,
    status: i64,
    redirect: str,
}

// A render closure can read the active router without calling set_router.
// Explicit window and app associations take precedence.
fn request_router(win: NuiWindow) -> NuiRouter of(win, static) {
    if __mem.ptr_of(win.router) != 0 { return win.router }
    if __mem.ptr_of(win.app.router) != 0 { return win.app.router }
    nui_active_router()
}

// A request starts a new data scope. Direct renders preserve the active
// route and any data the application has already supplied for it.
fn render_page(mut win: NuiWindow, url: str, live: bool, document: bool, js: str, wasm: str) -> SsrPage {
    var a = win.app
    let saved_router = win.router
    let request = !str.is_empty(url)
    if request { win.router = request_router(win) }
    var r = win.router
    let previous = a.ssr
    a.ssr = true
    if __mem.ptr_of(r) != 0 { nui_route_ssr(mut r, true) }
    var redirect = ""
    if request {
        grace_nui_app_clear_ssr_data(mut a)
        win.status = 200
        if __mem.ptr_of(r) != 0 {
            nui_route_request(mut r, url)
            if live { redirect = str.concat(nui_route_redirect(r), "") }
        }
        if str.is_empty(redirect) && a.on_ssr != 0 {
            let _ = __mem.call_closure1(a.on_ssr, __mem.ptr_of(url))
        }
    }
    let html = if str.is_empty(redirect) { render_html(mut win, document, js, wasm) } else { "" }
    if __mem.ptr_of(r) != 0 { nui_route_ssr(mut r, previous) }
    if request { win.router = saved_router }
    a.ssr = previous
    SsrPage { html: html, status: if win.status > 0 { win.status } else { 200 }, redirect: redirect }
}

pub fn grace_nui_window_render_ssr(mut win: NuiWindow) -> str {
    render_page(mut win, "", false, false, "", "").html
}

pub fn grace_nui_window_render_ssr_document(mut win: NuiWindow, js_url: str, wasm_url: str) -> str {
    render_page(mut win, "", false, true, js_url, wasm_url).html
}

fn page_path(dir: str, route: str) -> str {
    let path = str.strip_prefix(route, "/")
    if str.starts_with(path, "/") { return "" }
    let parts = str.split(path, "/")
    for i in 0..parts.len() {
        let part = parts.get(i)
        if str.eq(part, "..") || str.contains(part, "\\") || str.contains(part, ":") { return "" }
    }
    if str.is_empty(path) { return fs.path_join(dir, "index.html") }
    let file = fs.path_join(dir, path)
    if str.ends_with(path, ".html") { return file }
    fs.path_join(file, "index.html")
}

pub fn grace_nui_app_prerender(mut a: NuiApp, out_dir: str, js_url: str, wasm_url: str) -> i64 with fs.Write {
    var win = nui_first_window(a)
    if __mem.ptr_of(win) == 0 || str.is_empty(out_dir) || !fs.mkdir_all(out_dir) { return -1 }
    let r = request_router(win)
    let routes = if __mem.ptr_of(r) == 0 { 0 } else { grace_nui_router_route_count(r) }
    let count = if routes > 0 { routes } else { 1 }
    for i in 0..count {
        let route = if routes > 0 { grace_nui_router_route_at(r, i) } else { "/" }
        let path = page_path(out_dir, route)
        if str.is_empty(path) || !fs.mkdir_all(fs.path_parent(path)) { return -1 }
        let page = render_page(mut win, route, false, true, js_url, wasm_url)
        let written = fs.write_text(path, page.html)
        __rt.str_free(page.html)
        if !written { return -1 }
    }
    count
}

// Only the UI thread owns the queue and invokes callbacks. Worker-visible
// data lives separately so a growing or compacting Vec cannot invalidate it.
pub struct FetchJob {
    pub method: str, pub url: str, pub body: str, pub content_type: str,
    pub ready: AtomicI64, pub status: i64, pub response: str,
}

pub struct NuiFetch {
    pub worker: Thread,
    pub job: FetchJob,
    pub cb: i64,
}

pub fn nui_ssr_init(mut a: NuiApp) {
    nui_rpc_set_base(a.api_base)
}

pub fn grace_nui_app_set_api_base(mut a: NuiApp, base_url: str) {
    var end = str.len(base_url)
    while end > 0 && base_url[end - 1] == 47 { end -= 1 }
    let previous = a.api_base
    a.api_base = if end > 0 { str.slice(base_url, 0, end) } else { "" }
    if !str.is_empty(previous) { __rt.str_free(previous) }
    nui_rpc_set_base(a.api_base)
    if end > 0 {
        nui_rpc_set_fetch(|path: str, body: str, cb: i64| {
            grace_nui_app_fetch_post(mut a, path, body, cb)
        })
    }
}

fn fetch_url(base: str, url: str) -> str {
    if str.is_empty(base) || str.starts_with(url, "http://") || str.starts_with(url, "https://") {
        return str.slice(url, 0, str.len(url))
    }
    if str.starts_with(url, "/") { return str.concat(base, url) }
    base + "/" + url
}

fn fetch_worker(mut job: FetchJob) -> i64 {
    let response = http.request(job.method, job.url, job.body, job.content_type, "X-Grace-Rpc: 1\r\n")
    job.status = response.status()
    job.response = response.body()
    job.ready.store(1)
    0
}

fn deliver(mut a: NuiApp, cb: i64, status: i64, body: str) {
    if cb == 0 { return }
    let _ = __mem.call_closure2(cb, status, __mem.ptr_of(body))
    if a.running || a.ssr { return }
    var w = nui_first_window(a)
    while __mem.ptr_of(w) != 0 {
        if w.headless && !w.closed { nui_step(mut w, 0) }
        w = w.next
    }
}

fn finish_job(mut a: NuiApp, job: FetchJob, cb: i64) {
    deliver(mut a, cb, job.status, job.response)
    __rt.atomic_free(job.ready)
    __rt.str_free(job.method)
    __rt.str_free(job.url)
    __rt.str_free(job.body)
    __rt.str_free(job.content_type)
    __rt.str_free(job.response)
}

fn drain_fetches(mut a: NuiApp, wait: bool) {
    var i = 0
    while i < a.fetches.len() {
        let job = a.fetches[i].job
        if !wait && job.ready.load() == 0 {
            i += 1
            continue
        }
        let _ = a.fetches[i].worker.join()
        let cb = a.fetches[i].cb
        // Remove first, since a callback can enqueue work or step recursively.
        let last = a.fetches.len() - 1
        if i != last { a.fetches[i] = a.fetches[last] }
        a.fetches.set_len(last)
        finish_job(mut a, job, cb)
    }
}

pub fn nui_ssr_step(mut a: NuiApp) { drain_fetches(mut a, false) }
pub fn nui_ssr_finish(mut a: NuiApp) { drain_fetches(mut a, true) }

pub fn grace_nui_app_fetch(mut a: NuiApp, method: str, url: str, body: str, content_type: str, cb: i64) {
    let verb = if str.is_empty(method) { "GET" } else { method }
    let path = if str.is_empty(url) { "/" } else { url }
    if str.is_empty(a.api_base) && str.starts_with(path, "/_rpc/") {
        let name = str.strip_prefix(path, "/_rpc/")
        let result = nui_rpc_dispatch(name, body)
        deliver(mut a, cb, nui_rpc_status(name), result)
        return
    }
    if a.running && !a.ssr {
        var job = FetchJob {
            method: str.slice(verb, 0, str.len(verb)), url: fetch_url(a.api_base, path),
            body: str.slice(body, 0, str.len(body)), content_type: str.slice(content_type, 0, str.len(content_type)),
            ready: AtomicI64.new(0), status: 0, response: "",
        }
        let pending = NuiFetch { worker: thread.spawn(|| fetch_worker(mut job)), job: job, cb: cb }
        if pending.worker.is_valid() { a.fetches.push(pending) }
        else {
            let _ = fetch_worker(mut job)
            finish_job(mut a, job, cb)
        }
        return
    }
    // Headless frames and SSR loaders have no event loop to drain a worker.
    let target = fetch_url(a.api_base, path)
    let response = http.request(verb, target, body, content_type, "X-Grace-Rpc: 1\r\n")
    var data = response.body()
    deliver(mut a, cb, response.status(), data)
    __rt.str_free(data)
}

pub fn grace_nui_app_fetch_get(mut a: NuiApp, url: str, cb: i64) {
    grace_nui_app_fetch(mut a, "GET", url, "", "", cb)
}

pub fn grace_nui_app_fetch_post(mut a: NuiApp, url: str, body: str, cb: i64) {
    grace_nui_app_fetch(mut a, "POST", url, body, "application/json", cb)
}

fn rpc_response(req: Request) -> Response {
    var method = req.method()
    defer __rt.str_free(method)
    if str.eq(method, "OPTIONS") { return Response.empty(204) }
    if !str.eq(method, "POST") {
        return Response.json(405, "{\"ok\":false,\"error\":\"method not allowed\"}").header("Allow", "POST, OPTIONS")
    }
    var name = req.param("name")
    var body = req.body()
    defer __rt.str_free(name)
    defer __rt.str_free(body)
    let result = nui_rpc_dispatch(name, if str.is_empty(body) { "[]" } else { body })
    Response.json(nui_rpc_status(name), result).header("Cache-Control", "no-store")
}

fn live_response(a: NuiApp, req: Request) -> Response {
    var win = nui_first_window(a)
    if __mem.ptr_of(win) == 0 { return Response.text(500, "No UI window configured\n") }
    var query = req.raw_query()
    var url = req.path()
    if !str.is_empty(query) {
        let path = url
        url = path + "?" + query
        __rt.str_free(path)
    }
    __rt.str_free(query)
    let page = render_page(mut win, url, true, true, "/grace_web.js", "/app.wasm")
    __rt.str_free(url)
    if !str.is_empty(page.redirect) {
        return Response.redirect(page.redirect, 302).header("Cache-Control", "no-store")
    }
    defer __rt.str_free(page.html)
    Response.html(page.status, page.html).header("Cache-Control", "no-store")
}

pub struct NuiServer {
    pub listener: HttpServer,
}

fn prepare_server(mut a: NuiApp, static_dir: str) {
    if __mem.ptr_of(a.server) == 0 {
        a.server = NuiServer { listener: HttpServer.new() }
        // One worker serializes access to the app's mutable route and view.
        a.server.listener.workers(1)
        a.server.listener.any("/_rpc/*name", |req| rpc_response(req))
        a.server.listener.get("/*path", |req| live_response(a, req))
    } else {
        a.server.listener.stop()
    }
    a.server.listener.static_dir(static_dir)
}

pub fn grace_nui_app_serve(mut a: NuiApp, port: i64, static_dir: str) -> i64 {
    prepare_server(mut a, static_dir)
    a.server.listener.listen(port)
}

pub fn grace_nui_app_start_server_bg(mut a: NuiApp, port: i64, static_dir: str) -> i64 {
    prepare_server(mut a, static_dir)
    a.server.listener.start_bg(port)
}

pub fn grace_nui_app_stop_server(mut a: NuiApp) {
    if __mem.ptr_of(a.server) == 0 { return }
    a.server.listener.stop()
    // Drop the open asset directory while retaining the registered routes.
    a.server.listener.static_dir("")
}
