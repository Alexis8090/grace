//! Retained native UI, independent of the display server. Headless tests and
//! desktop hosts deliver events to the same layout and frame scheduler.

use std.str
use std.collections.{Dict}
use std.ui_pure.{PureLayout, PureStyleFrame}
use std.web_pure.{PureUiNode}
use std.rt_ui_reactive.{NuiWatch, nui_watch_new, nui_watch_begin, nui_watch_end, nui_watch_dirty, NuiCanvas, nui_record_canvas, nui_canvas_to_svg, nui_canvas_release}
use std.rt_ui_router.{NuiRouter, nui_active_router, nui_route_title, nui_route_description, nui_route_status, nui_route_step, nui_route_scroll, nui_route_app_data, nui_route_hydrate, grace_nui_router_scroll_x, grace_nui_router_scroll_y, grace_nui_router_render_view, grace_nui_router_push, grace_nui_router_preload}
use std.rt_ui_ssr.{NuiServer, NuiFetch, nui_ssr_init, nui_ssr_step}
use std.rt_ui_platform.{nui_webview_cmd, grace_nui_app_open_url}

struct NuiTimer {
    id: i64, interval: i64, elapsed: i64, repeating: bool, cb: i64,
}

pub struct NuiApp {
    pub name: str,
    pub first: NuiWindow, pub last: NuiWindow,
    pub quit: bool, pub running: bool, pub dark: bool,
    pub headless: bool, pub clipboard: Bytes,
    pub api_base: str, pub ssr_data: Dict, pub on_ssr: i64, pub ssr: bool,
    pub server: NuiServer, pub fetches: Vec[NuiFetch],
    pub router: NuiRouter,
    pub theme: i64, next_id: i64, timers: Vec[NuiTimer],
}

struct NuiDrawing { source: i64, canvas: NuiCanvas }
struct NuiRetired { tree: PureUiNode }

pub struct NuiWindow {
    pub app: NuiApp, pub next: NuiWindow,
    pub title: str, pub description: str, pub status: i64,
    pub width: i64, pub height: i64, pub scale: f64,
    pub min_width: i64, pub min_height: i64, pub max_width: i64, pub max_height: i64,
    pub resizable: bool, pub decorated: bool, pub titlebar_style: str,
    pub closed: bool, pub headless: bool,
    pub router: NuiRouter, pub tree: PureUiNode, pub layout: PureLayout,
    pub watch: NuiWatch, pub dirty: bool, pub paint_revision: i64,
    theme: i64, builder: i64, router_view: bool, rendering: bool,
    styles: PureStyleFrame, dispatch_depth: i64, retired: Vec[NuiRetired],
    drawings: Vec[NuiDrawing], pub renders: i64, on_key: i64, on_close: i64,
}

pub struct NuiEvent {
    kind: str, target: str, key: str, text: str, mods: i64,
    x: f64, y: f64, dx: f64, dy: f64,
}

pub fn grace_nui_event_kind(e: NuiEvent) -> ref str of(e) { e.kind }
pub fn grace_nui_event_target_id(e: NuiEvent) -> ref str of(e) { e.target }
pub fn grace_nui_event_key(e: NuiEvent) -> ref str of(e) { e.key }
pub fn grace_nui_event_text(e: NuiEvent) -> ref str of(e) { e.text }
pub fn grace_nui_event_x(e: NuiEvent) -> f64 { e.x }
pub fn grace_nui_event_y(e: NuiEvent) -> f64 { e.y }
pub fn grace_nui_event_dx(e: NuiEvent) -> f64 { e.dx }
pub fn grace_nui_event_dy(e: NuiEvent) -> f64 { e.dy }
pub fn grace_nui_event_mods(e: NuiEvent) -> i64 { e.mods }
pub fn grace_nui_event_shift(e: NuiEvent) -> bool { (e.mods & 1) != 0 }
pub fn grace_nui_event_ctrl(e: NuiEvent) -> bool { (e.mods & 2) != 0 }
pub fn grace_nui_event_alt(e: NuiEvent) -> bool { (e.mods & 4) != 0 }
pub fn grace_nui_event_meta(e: NuiEvent) -> bool { (e.mods & 8) != 0 }

fn nui_owned(s: str) -> str { str.slice(s, 0, str.len(s)) }

pub fn grace_nui_app_new(name: str) -> NuiApp {
    var a = NuiApp {
        name: if str.len(name) > 0 { nui_owned(name) } else { "Grace App" },
        first: 0 as NuiWindow, last: 0 as NuiWindow, quit: false, running: false, dark: true,
        headless: false, clipboard: Bytes.new(),
        api_base: "", ssr_data: Dict.new(), on_ssr: 0, ssr: false,
        server: 0 as NuiServer, fetches: Vec[NuiFetch].new(), router: 0 as NuiRouter,
        theme: 0, next_id: 1, timers: Vec[NuiTimer].new(),
    }
    nui_route_app_data(a.ssr_data)
    nui_ssr_init(mut a)
    a
}

pub fn nui_first_window(a: NuiApp) -> NuiWindow of(a) { a.first }

pub fn grace_nui_app_window(mut a: NuiApp, title: str, width: i64, height: i64) -> NuiWindow of(a) {
    let w = NuiWindow {
        app: (__mem.ptr_of(a) as NuiApp), next: 0 as NuiWindow, title: if str.len(title) > 0 { nui_owned(title) } else { nui_owned(a.name) },
        description: "", status: 200, width: if width > 0 { width } else { 960 },
        height: if height > 0 { height } else { 640 }, scale: 1.0,
        min_width: 0, min_height: 0, max_width: 0, max_height: 0,
        resizable: true, decorated: true, titlebar_style: "",
        closed: false, headless: false, router: 0 as NuiRouter,
        tree: PureUiNode.fragment(), layout: PureLayout.empty(),
        watch: nui_watch_new(), dirty: true, paint_revision: 0, theme: 0, builder: 0, router_view: false,
        styles: PureStyleFrame.new(), dispatch_depth: 0, retired: Vec[NuiRetired].new(),
        rendering: false, drawings: Vec[NuiDrawing].new(), renders: 0, on_key: 0, on_close: 0,
    }
    let wp = (__mem.ptr_of(w) as NuiWindow)
    if __mem.ptr_of(a.last) == 0 { a.first = wp }
    else { a.last.next = wp }
    a.last = (__mem.ptr_of(wp) as NuiWindow)
    a.last
}

fn nui_theme(mode: str) -> i64 {
    if str.eq(mode, "dark") { return 1 }
    if str.eq(mode, "light") { return 2 }
    0
}

pub fn grace_nui_app_set_theme(mut a: NuiApp, mode: str) {
    a.theme = nui_theme(mode)
    var w = a.first
    while __mem.ptr_of(w) != 0 {
        w.dirty = true
        w = w.next
    }
}

pub fn grace_nui_app_is_dark(a: NuiApp) -> bool {
    if a.theme == 0 { return a.dark }
    a.theme == 1
}

pub fn grace_nui_window_is_dark(w: NuiWindow) -> bool {
    if w.theme == 0 { return grace_nui_app_is_dark(w.app) }
    w.theme == 1
}

pub fn grace_nui_window_set_theme(mut w: NuiWindow, mode: str) {
    w.theme = nui_theme(mode)
    w.dirty = true
}

fn nui_timer(mut a: NuiApp, ms: i64, cb: i64, repeating: bool) -> i64 {
    if cb == 0 { return 0 }
    let id = a.next_id
    a.next_id += 1
    a.timers.push(NuiTimer {
        id: id, interval: if ms > 0 { ms } else { 1 }, elapsed: 0, repeating: repeating, cb: cb,
    })
    id
}

pub fn grace_nui_app_on_interval(mut a: NuiApp, ms: i64, cb: i64) -> i64 {
    nui_timer(mut a, ms, cb, true)
}

pub fn grace_nui_app_after(mut a: NuiApp, ms: i64, cb: i64) -> i64 {
    nui_timer(mut a, ms, cb, false)
}

pub fn grace_nui_app_cancel_timer(mut a: NuiApp, id: i64) {
    var i = 0
    while i < a.timers.len() {
        var t = a.timers[i]
        if t.id == id {
            t.cb = 0
            a.timers[i] = t
            return
        }
        i += 1
    }
}

// Callbacks can cancel themselves or add timers. Store state before invoking
// user code and defer newly scheduled timers until the next frame.
fn nui_timers(mut a: NuiApp, ms: i64) {
    let end = a.timers.len()
    var i = 0
    while i < end && i < a.timers.len() && !a.quit {
        var t = a.timers[i]
        if t.cb != 0 {
            t.elapsed += ms
            let fire = t.elapsed >= t.interval
            let cb = t.cb
            if fire {
                t.elapsed -= t.interval
                if !t.repeating { t.cb = 0 }
            }
            a.timers[i] = t
            if fire { let _ = __mem.call_closure0(cb) }
        }
        i += 1
    }
    i = 0
    var live = 0
    while i < a.timers.len() {
        if a.timers[i].cb != 0 {
            if live != i { a.timers[live] = a.timers[i] }
            live += 1
        }
        i += 1
    }
    while a.timers.len() > live { let _ = a.timers.pop() }
}

pub fn nui_frame(mut a: NuiApp, ms: i64) {
    nui_timers(mut a, ms)
    nui_ssr_step(mut a)
    var w = a.first
    while __mem.ptr_of(w) != 0 && !a.quit {
        if !w.closed { nui_step(mut w, ms) }
        w = w.next
    }
}

pub fn grace_nui_app_run_frames(mut a: NuiApp, frames: i64, dt_ms: i64) -> i64 {
    a.headless = true
    var w = a.first
    while __mem.ptr_of(w) != 0 {
        w.headless = true
        nui_prepare(w)
        w = w.next
    }
    let ms = if dt_ms > 0 { dt_ms } else { 16 }
    var i = 0
    while i < frames && !a.quit {
        nui_frame(mut a, ms)
        i += 1
    }
    i
}

pub fn grace_nui_app_quit(mut a: NuiApp) { a.running = false; a.quit = true }

pub fn grace_nui_window_set_title(mut w: NuiWindow, title: str) {
    if str.eq(w.title, title) { return }
    w.title = nui_owned(title)
    w.paint_revision += 1
}

pub fn grace_nui_window_set_description(mut w: NuiWindow, desc: str) {
    if str.eq(w.description, desc) { return }
    w.description = nui_owned(desc)
}

pub fn grace_nui_window_set_status(mut w: NuiWindow, code: i64) {
    w.status = if code >= 100 && code <= 599 { code } else { 200 }
}

fn nui_sync_meta(mut w: NuiWindow) {
    if __mem.ptr_of(w.router) == 0 || !w.router.has_root { return }
    let title = nui_route_title(w.router)
    let desc = nui_route_description(w.router)
    if str.len(title) != 0 { grace_nui_window_set_title(mut w, title) }
    if str.len(desc) != 0 { grace_nui_window_set_description(mut w, desc) }
    grace_nui_window_set_status(mut w, nui_route_status(w.router))
}

pub fn grace_nui_window_set_router(mut w: NuiWindow, router: NuiRouter) {
    let rp = (__mem.ptr_of(router) as NuiRouter)
    w.router = rp
    w.app.router = (__mem.ptr_of(rp) as NuiRouter)
    if __mem.ptr_of(router) != 0 {
        nui_route_hydrate(mut w.router, w.app.ssr_data)
        nui_sync_meta(mut w)
    }
    w.dirty = true
}

pub fn grace_nui_window_mount_router(mut w: NuiWindow, router: NuiRouter) {
    grace_nui_window_set_router(mut w, router)
    w.router_view = true
    w.builder = 0
}

pub fn grace_nui_window_render(mut w: NuiWindow, builder: i64) {
    w.builder = builder
    w.router_view = false
    w.dirty = true
}

pub fn grace_nui_window_invalidate(mut w: NuiWindow) { w.dirty = true }
pub fn grace_nui_window_width(w: NuiWindow) -> i64 { w.width }
pub fn grace_nui_window_height(w: NuiWindow) -> i64 { w.height }
pub fn grace_nui_window_scale(w: NuiWindow) -> f64 { w.scale }

pub fn grace_nui_window_set_size(mut w: NuiWindow, width: i64, height: i64) {
    if width > 0 { w.width = width }
    if height > 0 { w.height = height }
    if w.renders > 0 && !w.rendering { nui_layout(mut w, true) }
    w.paint_revision += 1
}

pub fn grace_nui_window_min_size(mut w: NuiWindow, width: i64, height: i64) {
    w.min_width = width; w.min_height = height; w.paint_revision += 1
}

pub fn grace_nui_window_max_size(mut w: NuiWindow, width: i64, height: i64) {
    w.max_width = width; w.max_height = height; w.paint_revision += 1
}

pub fn grace_nui_window_set_resizable(mut w: NuiWindow, resizable: bool) {
    w.resizable = resizable; w.paint_revision += 1
}

pub fn grace_nui_window_set_decorated(mut w: NuiWindow, decorated: bool) {
    w.decorated = decorated; w.paint_revision += 1
}

pub fn grace_nui_window_set_titlebar_style(mut w: NuiWindow, style: str) {
    if str.eq(w.titlebar_style, style) { return }
    w.titlebar_style = nui_owned(style); w.paint_revision += 1
}

pub fn grace_nui_window_on_key(mut w: NuiWindow, cb: i64) { w.on_key = cb }
pub fn grace_nui_window_on_close(mut w: NuiWindow, cb: i64) { w.on_close = cb }

fn nui_release_drawings(mut w: NuiWindow) {
    var i = 0
    while i < w.drawings.len() {
        var c = w.drawings[i].canvas
        nui_canvas_release(mut c)
        i += 1
    }
    w.drawings.clear()
}

pub fn grace_nui_window_close(mut w: NuiWindow) {
    if w.closed { return }
    w.closed = true
    if w.on_close != 0 { let _ = __mem.call_closure0(w.on_close) }
    nui_release_drawings(mut w)
}

/// Canvas commands belong to a window frame. Display hosts borrow the same
/// recording for every repaint, so a draw callback runs only once per build.
pub fn nui_canvas_commands(win: NuiWindow, node: PureUiNode) -> NuiCanvas of(win) {
    let src = node.node_index()
    var i = 0
    while i < win.drawings.len() {
        let d = win.drawings[i]
        if d.source == src { return d.canvas }
        i += 1
    }
    0 as NuiCanvas
}

pub fn nui_canvas_svg(win: NuiWindow, node: PureUiNode) -> str {
    let c = nui_canvas_commands(win, node)
    if __mem.ptr_of(c) == 0 { return "" }
    nui_canvas_to_svg(c)
}

pub fn nui_layout(mut w: NuiWindow, record: bool) {
    let theme = if grace_nui_window_is_dark(w) { 1 } else { 0 }
    w.layout.rebuild(w.tree, w.width as f64, w.height as f64, theme)
    w.paint_revision += 1
    if __mem.ptr_of(w.router) != 0 && w.router.pending_scroll_restore {
        let i = w.layout.primary_scroll()
        if i >= 0 {
            w.layout.set_scroll(i, grace_nui_router_scroll_x(w.router), grace_nui_router_scroll_y(w.router))
        }
        w.router.pending_scroll_restore = false
    }
    if record {
        nui_release_drawings(mut w)
        var i = 0
        while i < w.layout.node_count() {
            let node = w.layout.node_at(i)
            if node.tag_is("Canvas") {
                let canvas = nui_record_canvas(w.layout.w_at(i), w.layout.h_at(i), node.fn_prop_closure("on_draw"))
                let slot = w.drawings.push_zeroed()
                w.drawings[slot].source = node.node_index()
                w.drawings[slot].canvas = canvas
            }
            i += 1
        }
    }
}

// A callback can synchronously rebuild the window and then resume the
// original event handler. Keep that handler's node views alive until it ends.
fn nui_end_dispatch(mut w: NuiWindow) {
    w.dispatch_depth -= 1
    if w.dispatch_depth != 0 { return }
    var i = 0
    while i < w.retired.len() {
        __rt.ui_free(w.retired[i].tree)
        i += 1
    }
    w.retired.clear()
}

pub fn nui_render(mut w: NuiWindow) {
    if w.rendering || w.closed { return }
    w.rendering = true
    w.dirty = false
    let old = w.tree
    nui_watch_begin(mut w.watch)
    w.styles.begin()
    if w.router_view && __mem.ptr_of(w.router) != 0 {
        w.tree = grace_nui_router_render_view(mut w.router)
    } else if w.builder != 0 {
        w.tree = __mem.call_closure0(w.builder) as PureUiNode
    }
    nui_sync_meta(mut w)
    w.renders += 1
    nui_layout(mut w, true)
    w.styles.finish()
    nui_watch_end()
    w.rendering = false
    if __mem.ptr_of(old) != __mem.ptr_of(w.tree) {
        if w.dispatch_depth == 0 { __rt.ui_free(old) }
        else { w.retired.push(NuiRetired { tree: old }) }
    }
}

fn nui_prepare(win: NuiWindow) {
    var w = win
    if w.dirty || nui_watch_dirty(w.watch) { nui_render(mut w) }
}

pub fn nui_step(mut w: NuiWindow, ms: i64) {
    if w.closed { return }
    if __mem.ptr_of(w.router) != 0 { nui_route_step(mut w.router, ms) }
    nui_prepare(w)
    if w.layout.active_animations() > 0 && ms > 0 {
        w.layout.advance(ms)
        w.paint_revision += 1
    }
}

pub fn grace_nui_window_step(mut w: NuiWindow, dt_ms: i64) {
    nui_step(mut w, if dt_ms > 0 { dt_ms } else { 16 })
}

pub fn grace_nui_window_mount_headless(mut w: NuiWindow) {
    w.headless = true
    w.app.headless = true
    nui_render(mut w)
}

pub fn grace_nui_window_box_x(w: NuiWindow, id: str) -> f64 {
    nui_prepare(w)
    w.layout.box_x(id)
}

pub fn grace_nui_window_box_y(w: NuiWindow, id: str) -> f64 {
    nui_prepare(w)
    w.layout.box_y(id)
}

pub fn grace_nui_window_box_w(w: NuiWindow, id: str) -> f64 {
    nui_prepare(w)
    w.layout.box_w(id)
}

pub fn grace_nui_window_box_h(w: NuiWindow, id: str) -> f64 {
    nui_prepare(w)
    w.layout.box_h(id)
}

fn nui_editable(tag: str) -> bool {
    str.eq(tag, "Input") || str.eq(tag, "TextArea") || str.eq(tag, "TextField") ||
    str.eq(tag, "TextInput") || str.eq(tag, "PasswordInput")
}

pub fn grace_nui_window_node_text(w: NuiWindow, id: str) -> str {
    nui_prepare(w)
    let i = w.layout.find(id)
    if i < 0 { return "" }
    let node = w.layout.node_at(i)
    if nui_editable(node.tag()) && node.has_prop("value") { return node.prop("value") }
    node.text()
}

pub fn grace_nui_window_node_prop(w: NuiWindow, id: str, key: str) -> str {
    nui_prepare(w)
    let i = w.layout.find(id)
    if i < 0 { return "" }
    let node = w.layout.node_at(i)
    node.prop(key)
}

pub fn grace_nui_window_node_count(w: NuiWindow) -> i64 {
    nui_prepare(w)
    w.layout.node_count()
}

pub fn grace_nui_window_render_count(w: NuiWindow) -> i64 { w.renders }
pub fn grace_nui_window_active_animations(w: NuiWindow) -> i64 { w.layout.active_animations() }

pub fn grace_nui_window_layout_json(w: NuiWindow) -> str {
    nui_prepare(w)
    w.layout.inspector_json()
}

// All event arguments cross exactly one untyped closure boundary. Controls
// retain their value on the tree so a callback may read it synchronously.
fn nui_call(node: PureUiNode, name: str, arg: i64) -> bool {
    let cb = node.fn_prop_closure(name)
    if cb == 0 { return false }
    if node.fn_prop_arity(name) == 0 { let _ = __mem.call_closure0(cb) }
    else { let _ = __mem.call_closure1(cb, arg) }
    true
}

fn nui_true(node: PureUiNode, name: str) -> bool {
    let s = node.prop(name)
    str.eq(s, "true") || str.eq(s, "1") || str.eq(s, "yes")
}

fn nui_toggle(tag: str) -> bool {
    str.eq(tag, "Switch") || str.eq(tag, "Toggle") || str.eq(tag, "Checkbox")
}

fn nui_target(w: NuiWindow, hit: i64) -> i64 {
    var i = hit
    while i >= 0 && i < w.layout.node_count() {
        let node = w.layout.node_at(i)
        if nui_true(node, "disabled") { return -1 }
        let tag = node.tag()
        if str.eq(tag, "Button") || str.eq(tag, "Link") || str.eq(tag, "Slider") ||
           nui_toggle(tag) || nui_editable(tag) || node.has_fn_prop("on_click") ||
           node.has_fn_prop("on_press") || node.has_fn_prop("on_slide") ||
           node.has_fn_prop("on_toggle") { return i }
        i = w.layout.parent_at(i)
    }
    -1
}

fn nui_external(node: PureUiNode) -> bool {
    if nui_true(node, "external") || str.eq(node.prop("target"), "_blank") { return true }
    let href = node.prop("href")
    str.starts_with(href, "https://") || str.starts_with(href, "http://") ||
    str.starts_with(href, "mailto:") || str.starts_with(href, "tel:")
}

fn nui_link_router(w: NuiWindow) -> NuiRouter of(w, static) {
    if __mem.ptr_of(w.router) != 0 { return w.router }
    if __mem.ptr_of(w.app.router) != 0 { return w.app.router }
    nui_active_router()
}

fn nui_restyle(mut w: NuiWindow, hover: i64, focus: i64, pressed: i64) {
    if hover == w.layout.hover_index() && focus == w.layout.focus_index() &&
        pressed == w.layout.pressed_index() { return }
    w.layout.set_interaction(hover, focus, pressed)
    nui_layout(mut w, false)
}

pub fn grace_nui_window_set_focus(mut w: NuiWindow, id: str) {
    nui_prepare(w)
    nui_restyle(mut w, w.layout.hover_index(), w.layout.find(id), w.layout.pressed_index())
}

fn nui_scroll(mut w: NuiWindow, i: i64, x: f64, y: f64) {
    w.layout.set_scroll(i, x, y)
    if __mem.ptr_of(w.router) != 0 && i == w.layout.primary_scroll() {
        nui_route_scroll(mut w.router, w.layout.scroll_x_at(i), w.layout.scroll_y_at(i))
    }
    w.paint_revision += 1
}

pub fn grace_nui_window_scroll_to(mut w: NuiWindow, id: str, x: f64, y: f64) {
    nui_prepare(w)
    let i = w.layout.find(id)
    if i >= 0 { nui_scroll(mut w, i, x, y) }
}

pub fn grace_nui_window_scroll_at(mut w: NuiWindow, x: f64, y: f64, dx: f64, dy: f64) {
    nui_prepare(w)
    var i = w.layout.hit_test(x, y)
    while i >= 0 {
        if w.layout.scrollable(i) {
            nui_scroll(mut w, i, w.layout.scroll_x_at(i) + dx, w.layout.scroll_y_at(i) + dy)
            let node = w.layout.node_at(i)
            let _ = nui_call(node, "on_scroll", __cpu.f64_to_bits(w.layout.scroll_y_at(i)))
            nui_prepare(w)
            return
        }
        i = w.layout.parent_at(i)
    }
}

fn nui_slide(mut w: NuiWindow, i: i64, x: f64) {
    if i < 0 || w.layout.w_at(i) <= 1.0 { return }
    var node = w.layout.node_at(i)
    let min = node.prop_f64("min", 0.0)
    let max = node.prop_f64("max", 1.0)
    let width = w.layout.w_at(i)
    let pad = if width > 16.0 { 8.0 } else { 0.0 }
    var t = (x - w.layout.x_at(i) - pad) / (width - 2.0 * pad)
    if t < 0.0 { t = 0.0 } else if t > 1.0 { t = 1.0 }
    let value = min + t * (max - min)
    node.set_prop_f64("value", value)
    let _ = nui_call(node, "on_slide", __cpu.f64_to_bits(value))
    w.paint_revision += 1
}

pub fn grace_nui_window_hover_at(mut w: NuiWindow, x: f64, y: f64) {
    w.dispatch_depth += 1
    defer nui_end_dispatch(mut w)
    nui_prepare(w)
    let pressed = w.layout.pressed_index()
    if pressed >= 0 && str.eq(w.layout.node_at(pressed).tag(), "Slider") {
        nui_slide(mut w, pressed, x)
        nui_prepare(w)
        return
    }
    let hit = w.layout.hit_test(x, y)
    let target = nui_target(w, hit)
    let i = if target >= 0 { target } else { hit }
    let old = w.layout.hover_index()
    if old == i { return }
    if old >= 0 {
        let node = w.layout.node_at(old)
        let _ = nui_call(node, "on_hover", 0)
    }
    if i >= 0 {
        let node = w.layout.node_at(i)
        let _ = nui_call(node, "on_hover", 1)
        if node.tag_is("Link") && !nui_external(node) && !str.eq(node.prop("preload"), "off") {
            var r = nui_link_router(w)
            if __mem.ptr_of(r) != 0 && r.has_root && r.preload && node.has_prop("href") {
                grace_nui_router_preload(mut r, node.prop("href"))
            }
        }
    }
    nui_restyle(mut w, i, w.layout.focus_index(), pressed)
    nui_prepare(w)
}

pub fn nui_pointer_down(mut w: NuiWindow, x: f64, y: f64) {
    nui_prepare(w)
    let i = nui_target(w, w.layout.hit_test(x, y))
    nui_restyle(mut w, w.layout.hover_index(), w.layout.focus_index(), i)
    if i >= 0 && str.eq(w.layout.node_at(i).tag(), "Slider") { nui_slide(mut w, i, x) }
}

fn nui_click(mut w: NuiWindow, i: i64, x: f64, y: f64) -> bool {
    w.dispatch_depth += 1
    defer nui_end_dispatch(mut w)
    var node = w.layout.node_at(i)
    let tag = node.tag()
    if nui_toggle(tag) {
        let on = !w.layout.checked_at(i)
        node.set_prop_str("checked", if on { "true" } else { "false" })
        let _ = nui_call(node, "on_toggle", if on { 1 } else { 0 })
    }
    w.layout.set_interaction(w.layout.hover_index(), i, -1)
    nui_layout(mut w, false)
    let ev = NuiEvent {
        kind: "click", target: node.id(), key: "", text: "", mods: 0,
        x: x, y: y, dx: 0.0, dy: 0.0,
    }
    var r = nui_link_router(w)
    let gen = if __mem.ptr_of(r) != 0 { r.nav_gen } else { 0 }
    let custom = nui_call(node, "on_click", __mem.ptr_of(ev)) || nui_call(node, "on_press", __mem.ptr_of(ev))
    if str.eq(tag, "Link") && node.has_prop("href") {
        let href = node.prop("href")
        if nui_external(node) {
            if !custom && !w.headless && !w.app.headless && !w.app.ssr {
                let _ = grace_nui_app_open_url(w.app, href)
            }
        } else if __mem.ptr_of(r) != 0 && r.nav_gen == gen && str.len(href) > 0 {
            grace_nui_router_push(mut r, href)
        }
    }
    nui_prepare(w)
    true
}

/// The DOM supplies a target directly. Desktop hosts and headless tests use
/// the same activation path after resolving their pointer coordinates.
pub fn nui_activate(mut w: NuiWindow, index: i64) -> bool {
    let i = nui_target(w, index)
    if i < 0 { return false }
    nui_click(mut w, i, w.layout.x_at(i) + w.layout.w_at(i) * 0.5, w.layout.y_at(i) + w.layout.h_at(i) * 0.5)
}

pub fn nui_pointer_up(mut w: NuiWindow, x: f64, y: f64) -> bool {
    let pressed = w.layout.pressed_index()
    let i = nui_target(w, w.layout.hit_test(x, y))
    if i < 0 || (pressed >= 0 && i != pressed) {
        nui_restyle(mut w, w.layout.hover_index(), w.layout.focus_index(), -1)
        return false
    }
    nui_click(mut w, i, x, y)
}

pub fn grace_nui_window_click_at(mut w: NuiWindow, x: f64, y: f64) -> bool {
    nui_pointer_down(mut w, x, y)
    nui_pointer_up(mut w, x, y)
}

pub fn grace_nui_window_click_id(mut w: NuiWindow, id: str) -> bool {
    nui_prepare(w)
    let i = w.layout.find(id)
    if i < 0 { return false }
    let x = w.layout.x_at(i) + w.layout.w_at(i) * 0.5
    let y = w.layout.y_at(i) + w.layout.h_at(i) * 0.5
    grace_nui_window_click_at(mut w, x, y)
}

pub fn nui_dispatch_key(mut w: NuiWindow, key: str, text: str, mods: i64, down: bool) {
    nui_prepare(w)
    let i = w.layout.focus_index()
    let ev = NuiEvent {
        kind: if down { "keydown" } else { "keyup" },
        target: if i >= 0 { w.layout.node_at(i).id() } else { "" },
        key: key, text: text, mods: mods, x: 0.0, y: 0.0, dx: 0.0, dy: 0.0,
    }
    if i >= 0 {
        let node = w.layout.node_at(i)
        let _ = nui_call(node, "on_key", __mem.ptr_of(ev))
    }
    if w.on_key != 0 { let _ = __mem.call_closure1(w.on_key, __mem.ptr_of(ev)) }
    nui_prepare(w)
}

pub fn grace_nui_window_press_key(mut w: NuiWindow, key: str, mods: i64) {
    nui_dispatch_key(mut w, key, key, mods, true)
}

pub fn grace_nui_window_type_into(mut w: NuiWindow, id: str, text: str) -> bool {
    nui_prepare(w)
    nui_type_into_at(mut w, w.layout.find(id), text)
}

pub fn nui_type_into_at(mut w: NuiWindow, i: i64, text: str) -> bool {
    w.dispatch_depth += 1
    defer nui_end_dispatch(mut w)
    if i < 0 || i >= w.layout.node_count() { return false }
    var node = w.layout.node_at(i)
    node.set_prop_str("value", text)
    let _ = nui_call(node, "on_change", __mem.ptr_of(text))
    let _ = nui_call(node, "on_input", __mem.ptr_of(text))
    w.paint_revision += 1
    nui_prepare(w)
    true
}

pub fn grace_nui_window_submit_id(mut w: NuiWindow, id: str) -> bool {
    nui_prepare(w)
    nui_submit_at(mut w, w.layout.find(id))
}

pub fn nui_submit_at(mut w: NuiWindow, i: i64) -> bool {
    if i < 0 || i >= w.layout.node_count() { return false }
    let node = w.layout.node_at(i)
    let value = node.prop("value")
    let _ = nui_call(node, "on_submit", __mem.ptr_of(value))
    nui_prepare(w)
    true
}

pub fn grace_nui_window_send_webview_msg(mut w: NuiWindow, id: str, msg: str) -> bool {
    nui_prepare(w)
    nui_webview_msg_at(mut w, w.layout.find(id), msg)
}

pub fn nui_webview_msg_at(mut w: NuiWindow, i: i64, msg: str) -> bool {
    if i < 0 || i >= w.layout.node_count() { return false }
    let node = w.layout.node_at(i)
    let _ = nui_call(node, "on_message", __mem.ptr_of(msg))
    nui_prepare(w)
    true
}

fn nui_webview(mut w: NuiWindow, id: str, cmd: str, x: str, y: str) {
    nui_prepare(w)
    let i = w.layout.find(id)
    if i < 0 { return }
    var node = w.layout.node_at(i)
    if !node.tag_is("WebView") { return }
    if str.eq(cmd, "load_url") {
        node.set_prop_str("url", x)
        node.set_prop_str("html", "")
    } else if str.eq(cmd, "load_html") {
        node.set_prop_str("html", x)
        node.set_prop_str("base_url", y)
    }
    if !w.headless { nui_webview_cmd(mut w, id, cmd, x, y) }
    w.paint_revision += 1
}

pub fn grace_nui_window_webview_load_url(mut w: NuiWindow, id: str, url: str) {
    nui_webview(mut w, id, "load_url", url, "")
}

pub fn grace_nui_window_webview_load_html(mut w: NuiWindow, id: str, html: str, base_url: str) {
    nui_webview(mut w, id, "load_html", html, base_url)
}

pub fn grace_nui_window_webview_eval_js(mut w: NuiWindow, id: str, js: str) {
    nui_webview(mut w, id, "eval_js", js, "")
}

pub fn grace_nui_window_webview_go_back(mut w: NuiWindow, id: str) {
    nui_webview(mut w, id, "go_back", "", "")
}

pub fn grace_nui_window_webview_go_forward(mut w: NuiWindow, id: str) {
    nui_webview(mut w, id, "go_forward", "", "")
}

pub fn grace_nui_window_webview_reload(mut w: NuiWindow, id: str) {
    nui_webview(mut w, id, "reload", "", "")
}
