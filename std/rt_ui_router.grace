//! Native navigation, declarative route matching, and server rendering.
//! A context holds the branch that produced it. An asynchronous loader or
//! click handler can therefore still read its original path after a push.

use std.str
use std.sys
use std.time
use std.url
use std.collections.{Dict}
use std.json.{JsonBuilder}
use std.ui_router_pure.{PureRouter}
use std.ui_pure.{PureColor, PureStyle}
use std.web_pure.{PureUiNode, ui_copy_subtree, ui_slab_eq_str}
use std.rt_ui_reactive.{nui_invalidate}

const LAYOUT: i64 = 0
const INDEX: i64 = 1
const SCREEN: i64 = 2
const TABS: i64 = 3
const STACK: i64 = 4

const IDLE: i64 = 0
const PENDING: i64 = 1
const READY: i64 = 2
const FAILED: i64 = 3

const INTERNAL: i64 = 0
const PUSH: i64 = 1
const REPLACE: i64 = 2
const TRAVERSE: i64 = 3

// Vec stores records inline. Keep references in slots so that growing a
// vector never moves a route or a cache entry retained by a callback.
struct RouteChild { node: NuiRoute }

pub struct NuiRoute {
    kind: i64,
    segments: StrVec,
    priority: i64,
    children: Vec[RouteChild],
    id: str,
    title: str,
    description: str,
    status: i64,
    presentation: str,
    title_fn: i64,
    description_fn: i64,
    view: i64,
    pending: i64,
    error_view: i64,
    not_found: i64,
    before_load: i64,
    loader: i64,
    stale_ms: i64,
    params: StrVec,
    paths: StrVec,
    tab_id: str,
    tab_label: str,
    tab_icon: str,
}

struct RouteLoad {
    node: NuiRoute,
    key: str,
    data: str,
    error: str,
    state: i64,
    updated: i64,
    generation: i64,
    hydrated: bool,
}

struct LoadSlot { entry: RouteLoad }

struct RouteFrame {
    node: NuiRoute,
    ordinal: i64,
    start: i64,
    entry: RouteLoad,
    ctx: NuiCtx,
}

// Another frame for the same route. The route tree keeps the node.
fn frame_copy(f: RouteFrame) -> RouteFrame {
    RouteFrame {
        node: (__mem.ptr_of(f.node) as NuiRoute), ordinal: f.ordinal, start: f.start,
        entry: (__mem.ptr_of(f.entry) as RouteLoad), ctx: (__mem.ptr_of(f.ctx) as NuiCtx),
    }
}

struct RouteParam { name: str, value: str }

struct RouteBranch {
    url: PureRouter,
    path: str,
    full: str,
    segments: StrVec,
    params: Vec[RouteParam],
    frames: Vec[RouteFrame],
    matched: bool,
    presentation: str,
    background: bool,
    guard_failed: i64,
    guard_error: str,
    title: str,
    description: str,
    status: i64,
}

struct HistoryEntry {
    full: str,
    x: f64,
    y: f64,
    backdrop: str,
    modal_push: bool,
}

pub struct NuiRouter {
    pub has_root: bool,
    pub nav_gen: i64,
    pub preload: bool,
    pub pending_scroll_restore: bool,
    root: NuiRoute,
    current: RouteBranch,
    background: RouteBranch,
    modal_push: bool,
    active_tab: str,
    tabs: Dict,
    history: Vec[HistoryEntry],
    pub cursor: i64,
    pub traversing: bool,
    manifest: PureRouter,
    collected: bool,
    listeners: Vec,
    loads: Vec[LoadSlot],
    clock_ms: i64,
    ssr: bool,
    hydration: Dict,
    redirect: str,
    title: str,
    description: str,
    status: i64,
}

pub struct NuiCtx {
    router: NuiRouter,
    branch: RouteBranch,
    level: i64,
    generation: i64,
    guard: bool,
    redirect: str,
}

static mut g_active_router: NuiRouter = 0
static mut g_route_app_data: Dict = 0

pub fn nui_active_router() -> NuiRouter of(static) { g_active_router }

pub fn nui_route_app_data(data: Dict) {
    g_route_app_data = (__mem.ptr_of(data) as Dict)
    g_active_router = 0 as NuiRouter
}

pub fn nui_route_hydrate(mut r: NuiRouter, data: Dict) { r.hydration = (__mem.ptr_of(data) as Dict) }

// Builder and callback arguments may borrow a temporary string. Values
// retained by a route must live as long as its tree or cache entry.
fn route_text(value: str) -> str {
    if str.len(value) == 0 { return "" }
    str.slice(value, 0, str.len(value))
}

fn split_segments(path: str) -> StrVec {
    var result = StrVec.new()
    var i: i64 = 0
    while i < str.len(path) {
        if path[i] == 47 { i += 1; continue }
        let start = i
        while i < str.len(path) && path[i] != 47 { i += 1 }
        result.push(str.slice(path, start, i))
    }
    result
}

fn route_new(kind: i64, path: str) -> NuiRoute {
    let parts = split_segments(path)
    // Within each priority group keep the declaration order.
    var priority: i64 = 1
    if kind == INDEX { priority = 0 }
    else if parts.len() == 0 { priority = 2 }
    else if str.starts_with(parts.get(0), ":") { priority = 3 }
    else if str.starts_with(parts.get(0), "*") { priority = 4 }
    NuiRoute {
        kind: kind, segments: parts, priority: priority, children: Vec[RouteChild].new(),
        id: "", title: "", description: "", status: 0, presentation: "push",
        title_fn: 0, description_fn: 0, view: 0, pending: 0, error_view: 0,
        not_found: 0, before_load: 0, loader: 0, stale_ms: 30000,
        params: StrVec.new(), paths: StrVec.new(), tab_id: "", tab_label: "", tab_icon: "",
    }
}

pub fn grace_nui_route_layout(path: str) -> NuiRoute { route_new(LAYOUT, path) }
pub fn grace_nui_route_index() -> NuiRoute { route_new(INDEX, "") }
pub fn grace_nui_route_screen(path: str) -> NuiRoute { route_new(SCREEN, path) }
pub fn grace_nui_route_page(path: str) -> NuiRoute { route_new(SCREEN, path) }
pub fn grace_nui_route_tabs(path: str) -> NuiRoute { route_new(TABS, path) }
pub fn grace_nui_route_stack(path: str) -> NuiRoute { route_new(STACK, path) }

pub fn grace_nui_route_child(r: NuiRoute, child: NuiRoute) -> NuiRoute of(r) {
    var children = r.children
    children.push(RouteChild { node: (__mem.ptr_of(child) as NuiRoute) })
    r
}

pub fn grace_nui_route_tab(r: NuiRoute, id: str, label: str, icon: str, child: NuiRoute) -> NuiRoute of(r) {
    var tab = child
    tab.tab_id = route_text(id)
    tab.tab_label = route_text(label)
    tab.tab_icon = route_text(icon)
    grace_nui_route_child(r, tab)
}

pub fn grace_nui_route_id(r: NuiRoute, id: str) -> NuiRoute of(r) {
    var node = r
    node.id = route_text(id)
    node
}

pub fn grace_nui_route_title(r: NuiRoute, title: str) -> NuiRoute of(r) {
    var node = r
    node.title = route_text(title)
    node
}

pub fn grace_nui_route_description(r: NuiRoute, desc: str) -> NuiRoute of(r) {
    var node = r
    node.description = route_text(desc)
    node
}

pub fn grace_nui_route_status(r: NuiRoute, code: i64) -> NuiRoute of(r) {
    var node = r
    node.status = code
    node
}

fn is_overlay(mode: str) -> bool { str.eq(mode, "modal") || str.eq(mode, "sheet") }

pub fn grace_nui_route_presentation(r: NuiRoute, mode: str) -> NuiRoute of(r) {
    var node = r
    node.presentation = if is_overlay(mode) || str.eq(mode, "replace") { route_text(mode) } else { "push" }
    node
}

pub fn grace_nui_route_title_fn(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.title_fn = cb
    node
}

pub fn grace_nui_route_description_fn(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.description_fn = cb
    node
}

pub fn grace_nui_route_view(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.view = cb
    node
}

pub fn grace_nui_route_pending(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.pending = cb
    node
}

pub fn grace_nui_route_error_view(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.error_view = cb
    node
}

pub fn grace_nui_route_not_found(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.not_found = cb
    node
}

pub fn grace_nui_route_before_load(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.before_load = cb
    node
}

pub fn grace_nui_route_loader(r: NuiRoute, cb: i64) -> NuiRoute of(r) {
    var node = r
    node.loader = cb
    node
}

pub fn grace_nui_route_stale_ms(r: NuiRoute, ms: i64) -> NuiRoute of(r) {
    var node = r
    node.stale_ms = if ms > 0 { ms } else { 0 }
    node
}

pub fn grace_nui_route_prerender_param(r: NuiRoute, val: str) -> NuiRoute of(r) {
    var params = r.params
    params.push(val)
    r
}

pub fn grace_nui_route_prerender_path(r: NuiRoute, path: str) -> NuiRoute of(r) {
    var paths = r.paths
    paths.push(path)
    r
}

// Match encoded segments first. Only decode captures on the winning branch,
// so failed candidates cannot overwrite a parent's identically named param.
fn branch_at(raw: str, previous: RouteBranch) -> RouteBranch {
    // Repeated requests may share the parsed URL. Matches, loader results,
    // guards and metadata are always private to the new visit.
    let same = previous != 0 && str.eq(previous.full, raw)
    let loc = if same { (__mem.ptr_of(previous.url) as PureRouter) } else { PureRouter.new(raw) }
    let path = if same { route_text(previous.path) } else { loc.path() }
    RouteBranch {
        url: loc, path: path, full: if same { route_text(previous.full) } else { loc.full_path() },
        segments: if same { (__mem.ptr_of(previous.segments) as StrVec) } else { split_segments(path) },
        params: Vec[RouteParam].new(), frames: Vec[RouteFrame].new(), matched: false,
        presentation: "push", background: false, guard_failed: -1, guard_error: "",
        title: "", description: "", status: 0,
    }
}

fn branch_new(raw: str) -> RouteBranch { branch_at(raw, 0 as RouteBranch) }

fn match_segments(node: NuiRoute, parts: StrVec, pos: i64) -> i64 {
    if node.kind == INDEX && pos != parts.len() { return -1 }
    var i: i64 = 0
    while i < node.segments.len() {
        if pos + i >= parts.len() { return -1 }
        let segment = node.segments.get(i)
        if segment[0] == 42 { return parts.len() }
        if !(segment[0] == 58 && str.len(segment) > 1) && !str.eq(segment, parts.get(pos + i)) {
            return -1
        }
        i += 1
    }
    pos + i
}

fn match_node(b: RouteBranch, node: NuiRoute, ordinal: i64, pos: i64, mut chain: Vec[RouteFrame]) -> bool {
    let end = match_segments(node, b.segments, pos)
    if end < 0 { return false }
    let depth = chain.len()
    chain.push(RouteFrame { node: (__mem.ptr_of(node) as NuiRoute), ordinal: ordinal, start: pos, entry: 0 as RouteLoad, ctx: 0 as NuiCtx })
    // Keep the deepest enclosing layout for a nested not-found boundary.
    if node.kind == LAYOUT || node.kind == TABS || node.kind == STACK || node.not_found != 0 {
        var best = b.frames
        if chain.len() > best.len() || (chain.len() == best.len() && node.not_found != 0) {
            best.clear()
            var i: i64 = 0
            while i < chain.len() { best.push(frame_copy(chain[i])); i += 1 }
        }
    }
    var priority: i64 = 0
    while priority <= 4 {
        var i: i64 = 0
        while i < node.children.len() {
            let child = node.children[i].node
            if child.priority == priority && match_node(b, child, i, end, mut chain) { return true }
            i += 1
        }
        priority += 1
    }
    if end == b.segments.len() && (node.children.len() == 0 || (node.kind == SCREEN && node.view != 0)) {
        return true
    }
    chain.set_len(depth)
    false
}

fn join_segments(parts: StrVec, start: i64, end: i64) -> str {
    var result = StringBuilder.new()
    var i = start
    while i < end {
        if i > start { result.push_byte(47) }
        result.push_str(parts.get(i))
        i += 1
    }
    result.finish()
}

fn capture_params(b: RouteBranch, frame: RouteFrame) {
    var params = b.params
    let pattern = frame.node.segments
    var i: i64 = 0
    while i < pattern.len() {
        let seg = pattern.get(i)
        let pos = frame.start + i
        if pos >= b.segments.len() { break }
        if seg[0] == 42 {
            let key = if str.len(seg) > 1 { str.slice(seg, 1, str.len(seg)) } else { "*" }
            params.push(RouteParam {
                name: key, value: url.percent_decode(join_segments(b.segments, pos, b.segments.len())),
            })
            break
        }
        if seg[0] == 58 && str.len(seg) > 1 {
            params.push(RouteParam {
                name: str.slice(seg, 1, str.len(seg)), value: url.percent_decode(b.segments.get(pos)),
            })
        }
        i += 1
    }
}

fn match_tree(root: NuiRoute, mut b: RouteBranch) {
    var chain = Vec[RouteFrame].new()
    if match_node(b, root, 0, 0, mut chain) {
        b.matched = true
        var frames = b.frames
        frames.clear()
        for i in 0..chain.len() { frames.push(frame_copy(chain[i])) }
    } else if b.frames.len() == 0 {
        var frames = b.frames
        frames.push(RouteFrame { node: root, ordinal: 0, start: 0, entry: 0 as RouteLoad, ctx: 0 as NuiCtx })
        return
    }
    var i: i64 = 0
    while i < b.frames.len() {
        let frame = b.frames[i]
        capture_params(b, frame)
        if !str.eq(frame.node.presentation, "push") { b.presentation = frame.node.presentation }
        i += 1
    }
}

// Loader identity is local to a router. The serialized key is also stable
// across processes and targets, and deliberately excludes the URL fragment.
fn load_entry(mut r: NuiRouter, node: NuiRoute, key: str) -> RouteLoad of(r) {
    var cache = r.loads
    if node.loader != 0 {
        var i: i64 = 0
        while i < cache.len() {
            let existing = cache[i].entry
            if existing.node == node && str.eq(existing.key, key) { return existing }
            i += 1
        }
    }
    let entry = RouteLoad {
        node: (__mem.ptr_of(node) as NuiRoute), key: if node.loader == 0 { "" } else { route_text(key) },
        data: "", error: "", state: IDLE,
        updated: 0, generation: 0, hydrated: false,
    }
    let ep = (__mem.ptr_of(entry) as RouteLoad)
    if node.loader != 0 { cache.push(LoadSlot { entry: ep }) }
    ep
}

fn bind_loads(mut r: NuiRouter, b: RouteBranch) {
    var frames = b.frames
    let hash = str.find(b.full, "#")
    let key_url = if hash < 0 { b.full } else { str.slice(b.full, 0, hash) }
    var prefix = StringBuilder.new()
    prefix.push_str("r")
    var i: i64 = 0
    while i < frames.len() {
        let node = frames[i].node
        if i > 0 {
            prefix.push_byte(46)
            prefix.push_i64(frames[i].ordinal)
        }
        if node.loader == 0 {
            frames[i].entry = load_entry(mut r, node, "")
        } else {
            let name = if str.len(node.id) > 0 { node.id } else { prefix.finish() }
            let key = str.concat(str.concat(name, "|"), key_url)
            frames[i].entry = load_entry(mut r, node, key)
        }
        i += 1
    }
}

fn context(r: NuiRouter, b: RouteBranch, i: i64) -> NuiCtx of(b) {
    // Repaints can reuse a context. Revalidation must create a new one so
    // outstanding callbacks still bear the generation they were issued.
    var frames = b.frames
    let generation = frames[i].entry.generation
    let cached = frames[i].ctx
    if cached != 0 && cached.generation == generation && !cached.guard { return cached }
    let c = NuiCtx {
        router: (__mem.ptr_of(r) as NuiRouter), branch: (__mem.ptr_of(b) as RouteBranch), level: i, generation: generation,
        guard: false, redirect: "",
    }
    let cp = (__mem.ptr_of(c) as NuiCtx)
    frames[i].ctx = cp
    frames[i].ctx
}

pub fn grace_nui_ctx_path(c: NuiCtx) -> ref str of(c) { c.branch.path }
pub fn grace_nui_ctx_full_path(c: NuiCtx) -> ref str of(c) { c.branch.full }
pub fn grace_nui_ctx_param(c: NuiCtx, name: str) -> ref str of(c) {
    // A nested capture shadows an identically named ancestor.
    let params = c.branch.params
    var i = params.len() - 1
    while i >= 0 {
        if str.eq(params[i].name, name) { return params[i].value }
        i -= 1
    }
    ""
}

pub fn grace_nui_ctx_param_i64(c: NuiCtx, name: str, default_val: i64) -> i64 {
    str.parse_i64_or(grace_nui_ctx_param(c, name), default_val)
}

pub fn grace_nui_ctx_param_f64(c: NuiCtx, name: str, default_val: f64) -> f64 {
    str.parse_f64_or(grace_nui_ctx_param(c, name), default_val)
}

fn parse_bool(value: str, fallback: bool) -> bool {
    if str.eq(value, "1") || str.eq(value, "true") || str.eq(value, "yes") || str.eq(value, "on") { return true }
    if str.eq(value, "0") || str.eq(value, "false") || str.eq(value, "no") || str.eq(value, "off") { return false }
    fallback
}

pub fn grace_nui_ctx_param_bool(c: NuiCtx, name: str, default_val: bool) -> bool {
    parse_bool(grace_nui_ctx_param(c, name), default_val)
}

pub fn grace_nui_ctx_search(c: NuiCtx, key: str) -> str { c.branch.url.query(key) }

pub fn grace_nui_ctx_search_or(c: NuiCtx, key: str, default_val: str) -> str {
    let value = grace_nui_ctx_search(c, key)
    if str.len(value) == 0 { route_text(default_val) } else { value }
}

pub fn grace_nui_ctx_search_i64(c: NuiCtx, key: str, default_val: i64) -> i64 {
    str.parse_i64_or(grace_nui_ctx_search(c, key), default_val)
}

pub fn grace_nui_ctx_search_bool(c: NuiCtx, key: str, default_val: bool) -> bool {
    parse_bool(grace_nui_ctx_search(c, key), default_val)
}

pub fn grace_nui_ctx_hash(c: NuiCtx) -> str { c.branch.url.hash() }
pub fn grace_nui_ctx_router(c: NuiCtx) -> NuiRouter of(c) { c.router }
pub fn grace_nui_ctx_is_ssr(c: NuiCtx) -> bool { c.router.ssr }
pub fn grace_nui_ctx_data(c: NuiCtx) -> ref str of(c) { c.branch.frames[c.level].entry.data }
pub fn grace_nui_ctx_is_pending(c: NuiCtx) -> bool { c.branch.frames[c.level].entry.state == PENDING }

pub fn grace_nui_ctx_error(c: NuiCtx) -> ref str of(c) {
    if c.branch.guard_failed == c.level { return c.branch.guard_error }
    c.branch.frames[c.level].entry.error
}

pub fn grace_nui_ctx_set_title(mut c: NuiCtx, title: str) {
    var b = c.branch
    if str.eq(b.title, title) { return }
    b.title = route_text(title)
    if c.router.current == b && !c.router.ssr { nui_invalidate() }
}

pub fn grace_nui_ctx_set_description(mut c: NuiCtx, desc: str) {
    var b = c.branch
    if str.eq(b.description, desc) { return }
    b.description = route_text(desc)
    if c.router.current == b && !c.router.ssr { nui_invalidate() }
}

pub fn grace_nui_ctx_set_status(mut c: NuiCtx, code: i64) {
    var b = c.branch
    if b.status == code { return }
    b.status = code
    if c.router.current == b && !c.router.ssr { nui_invalidate() }
}

pub fn nui_route_title(r: NuiRouter) -> ref str of(r) {
    if str.len(r.current.title) > 0 { r.current.title } else { r.title }
}

pub fn nui_route_description(r: NuiRouter) -> ref str of(r) {
    if str.len(r.current.description) > 0 { r.current.description } else { r.description }
}

pub fn nui_route_status(r: NuiRouter) -> i64 {
    if r.current.status > 0 { r.current.status } else { r.status }
}

pub fn nui_route_redirect(r: NuiRouter) -> ref str of(r) { r.redirect }

fn meta_value(cb: i64, value: str, r: NuiRouter, b: RouteBranch, i: i64) -> str {
    if cb == 0 { return route_text(value) }
    let c = context(r, b, i)
    let raw = __mem.call_closure1(cb, __mem.ptr_of(c))
    if raw == 0 { return "" }
    __mem.str_from_ptr(raw)
}

fn sync_meta(mut r: NuiRouter) {
    let b = r.current
    var title = ""
    var description = ""
    var status: i64 = if b.matched { 200 } else { 404 }
    var i: i64 = 0
    while i < b.frames.len() {
        let node = b.frames[i].node
        let t = meta_value(node.title_fn, node.title, r, b, i)
        let d = meta_value(node.description_fn, node.description, r, b, i)
        if str.len(t) > 0 { title = t }
        if str.len(d) > 0 { description = d }
        if node.status > 0 { status = node.status }
        i += 1
    }
    if r.current != b { return }
    r.title = route_text(title)
    r.description = route_text(description)
    r.status = status
}

fn route_time(r: NuiRouter) -> i64 {
    let now = time.now_ns() / 1000000
    if r.clock_ms > now { r.clock_ms } else { now }
}

pub fn nui_route_step(mut r: NuiRouter, ms: i64) {
    if ms > 0 { r.clock_ms += ms }
    r.clock_ms = route_time(r)
}

fn run_loader(mut r: NuiRouter, b: RouteBranch, i: i64, force: bool) {
    var entry = b.frames[i].entry
    let node = entry.node
    let now = route_time(r)
    if !r.ssr && !force {
        if entry.state == PENDING { return }
        if !entry.hydrated && r.hydration != 0 {
            let sk = str.concat("__r:", entry.key)
            if r.hydration.contains(sk) {
                entry.data = r.hydration.get(sk)
                entry.error = ""
                entry.state = READY
                entry.hydrated = true
                entry.updated = now
                return
            }
        }
        if entry.state == READY && now - entry.updated < node.stale_ms { return }
    }
    // Revalidation keeps stale data visible. A generation belongs to the
    // specific entry, so preloading another URL cannot cancel this request.
    entry.generation += 1
    entry.hydrated = true
    entry.state = PENDING
    entry.error = ""
    let c = context(r, b, i)
    let _ = __mem.call_closure1(node.loader, __mem.ptr_of(c))
}

fn run_loaders(mut r: NuiRouter, b: RouteBranch, force: bool) {
    if !b.matched || b.guard_failed >= 0 { return }
    let nav = r.nav_gen
    var i: i64 = 0
    while i < b.frames.len() && r.nav_gen == nav {
        if b.frames[i].node.loader != 0 { run_loader(mut r, b, i, force) }
        i += 1
    }
}

fn branch_uses(b: RouteBranch, entry: RouteLoad) -> bool {
    if b == 0 { return false }
    var i: i64 = 0
    while i < b.frames.len() {
        if b.frames[i].entry == entry { return true }
        i += 1
    }
    false
}

fn finish_load(c: NuiCtx, state: i64, value: str) {
    var entry = c.branch.frames[c.level].entry
    if c.generation != entry.generation { return }
    entry.state = state
    if state == READY {
        entry.data = route_text(value)
        entry.error = ""
    } else {
        entry.error = route_text(value)
    }
    var r = c.router
    entry.updated = route_time(r)
    if entry.node.loader != 0 && r.hydration != 0 {
        let sk = str.concat("__r:", entry.key)
        if r.ssr || r.hydration.contains(sk) {
            // App.on_ssr runs before document generation and may read this
            // value. Also retire a hydrated value after a client refresh.
            if state == READY { r.hydration.set(sk, entry.data) }
            else { let _ = r.hydration.remove(sk) }
        }
    }
    if r.ssr { return }
    if branch_uses(r.current, entry) {
        sync_meta(mut r)
        nui_invalidate()
    } else if branch_uses(r.background, entry) {
        nui_invalidate()
    }
}

pub fn grace_nui_ctx_set_data(mut c: NuiCtx, val: str) { finish_load(c, READY, val) }

pub fn grace_nui_ctx_set_error(mut c: NuiCtx, err: str) {
    if c.guard {
        var b = c.branch
        b.guard_failed = c.level
        b.guard_error = route_text(err)
        return
    }
    finish_load(c, FAILED, err)
}

pub fn grace_nui_router_preload(mut r: NuiRouter, url: str) {
    if !r.has_root || str.len(url) == 0 { return }
    var b = branch_new(url)
    match_tree(r.root, mut b)
    if b.matched {
        bind_loads(mut r, b)
        run_loaders(mut r, b, false)
    }
}

pub fn grace_nui_router_set_preload(mut r: NuiRouter, mode: str) {
    r.preload = !str.eq(mode, "off")
}

pub fn grace_nui_router_invalidate(mut r: NuiRouter) {
    var i: i64 = 0
    while i < r.loads.len() {
        var entry = r.loads[i].entry
        entry.generation += 1
        entry.state = IDLE
        entry.hydrated = true
        i += 1
    }
    if r.has_root {
        run_loaders(mut r, r.current, true)
        if r.background != 0 { run_loaders(mut r, r.background, true) }
        sync_meta(mut r)
    }
    nui_invalidate()
}

fn write_state(b: RouteBranch, mut json: JsonBuilder) {
    var i: i64 = 0
    while i < b.frames.len() {
        let entry = b.frames[i].entry
        if entry.node.loader != 0 && entry.state == READY {
            json.kv_str(str.concat("__r:", entry.key), entry.data)
        }
        i += 1
    }
}

pub fn nui_route_state(r: NuiRouter) -> str {
    var json = JsonBuilder.new()
    json.begin_obj()
    write_state(r.current, mut json)
    if r.background != 0 { write_state(r.background, mut json) }
    json.end_obj()
    json.finish()
}

pub fn nui_route_ssr(mut r: NuiRouter, yes: bool) {
    r.ssr = yes || str.len(sys.env("GRACE_SSR_OUT")) > 0
}

// Tabs keep their last concrete URL on the router, independent of other
// routers that share the same declarative route tree.
struct TabGroup {
    node: NuiRoute,
    prefix: str,
}

fn absolute_path(prefix: str, node: NuiRoute) -> str {
    if node.segments.len() == 0 { return route_text(prefix) }
    let parent = if str.eq(prefix, "/") { "" } else { prefix }
    str.concat(str.concat(parent, "/"), node.segments.join("/"))
}

fn first_tabs(node: NuiRoute, prefix: str) -> TabGroup {
    let path = absolute_path(prefix, node)
    if node.kind == TABS { return TabGroup { node: (__mem.ptr_of(node) as NuiRoute), prefix: path } }
    var i: i64 = 0
    while i < node.children.len() {
        let group = first_tabs(node.children[i].node, path)
        if group != 0 { return group }
        i += 1
    }
    0 as TabGroup
}

fn branch_tabs(b: RouteBranch, level: i64) -> TabGroup {
    var i = level
    while i >= 0 {
        let frame = b.frames[i]
        if frame.node.kind == TABS {
            let end = frame.start + frame.node.segments.len()
            let path = str.concat("/", join_segments(b.segments, 0, end))
            return TabGroup { node: (__mem.ptr_of(frame.node) as NuiRoute), prefix: path }
        }
        i -= 1
    }
    0 as TabGroup
}

fn router_tabs(r: NuiRouter) -> TabGroup {
    if !r.has_root { return 0 as TabGroup }
    let group = branch_tabs(r.current, r.current.frames.len() - 1)
    if group != 0 { return group }
    if r.background != 0 {
        let bg = branch_tabs(r.background, r.background.frames.len() - 1)
        if bg != 0 { return bg }
    }
    first_tabs(r.root, "/")
}

fn ctx_tabs(c: NuiCtx) -> TabGroup {
    let group = branch_tabs(c.branch, c.level)
    if group != 0 { return group }
    router_tabs(c.router)
}

fn tab_child(group: TabGroup, idx: i64) -> NuiRoute of(group) {
    if group == 0 || idx < 0 || idx >= group.node.children.len() { return 0 as NuiRoute }
    group.node.children[idx].node
}

pub fn grace_nui_ctx_tab_count(c: NuiCtx) -> i64 {
    let group = ctx_tabs(c)
    if group == 0 { return 0 }
    group.node.children.len()
}

pub fn grace_nui_ctx_tab_id(c: NuiCtx, idx: i64) -> str {
    let child = tab_child(ctx_tabs(c), idx)
    if child == 0 { return "" }
    route_text(child.tab_id)
}

pub fn grace_nui_ctx_tab_label(c: NuiCtx, idx: i64) -> str {
    let child = tab_child(ctx_tabs(c), idx)
    if child == 0 { return "" }
    route_text(child.tab_label)
}

pub fn grace_nui_ctx_tab_icon(c: NuiCtx, idx: i64) -> str {
    let child = tab_child(ctx_tabs(c), idx)
    if child == 0 { return "" }
    route_text(child.tab_icon)
}

pub fn grace_nui_ctx_tab_href(c: NuiCtx, idx: i64) -> str {
    let group = ctx_tabs(c)
    let child = tab_child(group, idx)
    if child == 0 { return "/" }
    absolute_path(group.prefix, child)
}

pub fn grace_nui_router_active_tab(r: NuiRouter) -> ref str of(r) { r.active_tab }
pub fn grace_nui_ctx_active_tab(c: NuiCtx) -> ref str of(c) { c.router.active_tab }

fn tab_key(group: TabGroup, id: str) -> str {
    str.concat(str.concat(group.prefix, "|"), id)
}

fn remember_tabs(mut r: NuiRouter, b: RouteBranch) {
    r.active_tab = ""
    var tabs = r.tabs
    var i: i64 = 0
    while i + 1 < b.frames.len() {
        if b.frames[i].node.kind == TABS {
            let id = b.frames[i + 1].node.tab_id
            if str.len(id) > 0 {
                r.active_tab = id
                tabs.set(tab_key(branch_tabs(b, i), id), b.full)
            }
        }
        i += 1
    }
}

pub fn grace_nui_router_select_tab(mut r: NuiRouter, tab_id: str) {
    if str.len(tab_id) == 0 { return }
    let group = router_tabs(r)
    if group == 0 { return }
    var i: i64 = 0
    while i < group.node.children.len() {
        let child = group.node.children[i].node
        if str.eq(child.tab_id, tab_id) {
            let root = absolute_path(group.prefix, child)
            let active = str.eq(r.active_tab, tab_id) && !grace_nui_router_is_modal(r)
            let dest = if active { root } else { r.tabs.get_or(tab_key(group, tab_id), root) }
            grace_nui_router_push(mut r, dest)
            return
        }
        i += 1
    }
}

pub fn grace_nui_ctx_select_tab(mut c: NuiCtx, id: str) {
    grace_nui_router_select_tab(mut c.router, id)
}

fn branch_depth(b: RouteBranch) -> i64 {
    var depth: i64 = 1
    var i = b.frames.len() - 1
    while i > 0 {
        let node = b.frames[i].node
        if node.kind == STACK { break }
        if node.kind != INDEX && node.segments.len() > 0 { depth += 1 }
        i -= 1
    }
    depth
}

pub fn grace_nui_router_stack_depth(r: NuiRouter) -> i64 {
    if !r.has_root { return r.cursor + 1 }
    branch_depth(r.current)
}

pub fn grace_nui_ctx_stack_depth(c: NuiCtx) -> i64 { branch_depth(c.branch) }

pub fn grace_nui_router_is_modal(r: NuiRouter) -> bool { is_overlay(r.current.presentation) }
pub fn grace_nui_ctx_is_modal(c: NuiCtx) -> bool { !c.branch.background && is_overlay(c.branch.presentation) }
pub fn grace_nui_ctx_presentation(c: NuiCtx) -> ref str of(c) { c.branch.presentation }

fn parent_path(b: RouteBranch) -> str {
    var i = b.frames.len() - 1
    while i >= 0 {
        let frame = b.frames[i]
        if frame.start < b.segments.len() {
            return str.concat("/", join_segments(b.segments, 0, frame.start))
        }
        i -= 1
    }
    "/"
}

fn sync_background(mut r: NuiRouter, prev: RouteBranch, mode: i64) {
    if !grace_nui_router_is_modal(r) {
        r.background = 0 as RouteBranch
        r.modal_push = false
        remember_tabs(mut r, r.current)
        return
    }
    var path = parent_path(r.current)
    if mode == TRAVERSE && str.len(r.history[r.cursor].backdrop) > 0 {
        // History can re-enter an overlay from either direction. The screen
        // we just left need not be the one on which it was originally opened.
        path = r.history[r.cursor].backdrop
        r.modal_push = r.history[r.cursor].modal_push
    } else if mode == INTERNAL || r.ssr {
        r.modal_push = false
    } else if r.background != 0 && is_overlay(prev.presentation) {
        return
    } else if !str.eq(prev.full, r.current.full) {
        path = prev.full
        r.modal_push = mode == PUSH
    } else {
        r.modal_push = false
    }
    var bg = branch_new(path)
    bg.background = true
    match_tree(r.root, mut bg)
    bind_loads(mut r, bg)
    r.background = take bg
    remember_tabs(mut r, r.background)
}

// Guards finish before committing history. A redirect is a single navigation,
// even when it crosses several guarded layouts.
fn guard_branch(mut r: NuiRouter, take start: RouteBranch) {
    var b = take start
    var hop: i64 = 0
    while true {
        r.current = (__mem.ptr_of(b) as RouteBranch)
        match_tree(r.root, mut b)
        bind_loads(mut r, b)
        if hop >= 8 { return }
        var redirect = ""
        var i: i64 = 0
        while i < b.frames.len() {
            let cb = b.frames[i].node.before_load
            if cb != 0 {
                var c = context(r, b, i)
                c.guard = true
                let _ = __mem.call_closure1(cb, __mem.ptr_of(c))
                c.guard = false
                if r.current != b || b.guard_failed >= 0 { return }
                if str.len(c.redirect) > 0 { redirect = route_text(c.redirect); break }
            }
            i += 1
        }
        if str.len(redirect) == 0 { return }
        r.redirect = route_text(redirect)
        let next = branch_new(redirect)
        if str.eq(next.full, b.full) { return }
        b = take next
        hop += 1
    }
}

fn notify(r: NuiRouter) {
    nui_invalidate()
    let nav = r.nav_gen
    let count = r.listeners.len()
    var i: i64 = 0
    while i < count && nav == r.nav_gen {
        let _ = __mem.call_closure1(r.listeners[i], __mem.ptr_of(r.current.path))
        i += 1
    }
}

fn history_entry(full: str) -> HistoryEntry {
    HistoryEntry { full: route_text(full), x: 0.0, y: 0.0, backdrop: "", modal_push: false }
}

fn save_entry(r: NuiRouter) {
    var history = r.history
    history[r.cursor].full = route_text(r.current.full)
    history[r.cursor].backdrop = if r.background == 0 { "" } else { route_text(r.background.full) }
    history[r.cursor].modal_push = r.modal_push
}

fn apply_url(mut r: NuiRouter, raw: str, mode: i64) {
    let prev = r.current
    if mode == PUSH && str.eq(raw, prev.full) { return }
    let target = branch_at(raw, prev)
    if mode == PUSH && str.eq(target.full, prev.full) { return }
    r.nav_gen += 1
    r.traversing = mode == TRAVERSE
    let nav = r.nav_gen
    r.redirect = ""
    if r.has_root {
        guard_branch(mut r, take target)
        if r.nav_gen != nav { return }
        sync_background(mut r, prev, mode)
    } else {
        r.current = take target
    }

    var history = r.history
    if mode == PUSH && !str.eq(r.current.presentation, "replace") {
        history.set_len(r.cursor + 1)
        history.push(history_entry(r.current.full))
        r.cursor += 1
        r.pending_scroll_restore = !grace_nui_router_is_modal(r)
    } else if mode == REPLACE || mode == PUSH || mode == TRAVERSE {
        r.pending_scroll_restore = mode == TRAVERSE
    }
    if mode != INTERNAL { save_entry(r) }
    if r.has_root {
        run_loaders(mut r, r.current, false)
        if r.nav_gen != nav { return }
        if r.background != 0 { run_loaders(mut r, r.background, false) }
        if r.nav_gen != nav { return }
        sync_meta(mut r)
    }
    if r.nav_gen == nav { notify(r) }
}

pub fn grace_nui_router_new(initial_path: str) -> NuiRouter {
    let env = sys.env("GRACE_SSR_PATH")
    let first = branch_new(if str.len(env) > 0 { env } else { initial_path })
    var history = Vec[HistoryEntry].new()
    history.push(history_entry(first.full))
    let r = NuiRouter {
        has_root: false, nav_gen: 0, preload: true, pending_scroll_restore: false,
        root: 0 as NuiRoute, current: first, background: 0 as RouteBranch,
        modal_push: false, active_tab: "", tabs: Dict.new(), history: history, cursor: 0, traversing: false,
        manifest: PureRouter.new("/"), collected: false, listeners: Vec.new(),
        loads: Vec[LoadSlot].new(), clock_ms: time.now_ns() / 1000000,
        ssr: str.len(sys.env("GRACE_SSR_OUT")) > 0, hydration: (__mem.ptr_of(g_route_app_data) as Dict),
        redirect: "", title: "", description: "", status: 200,
    }
    g_active_router = (__mem.ptr_of(r) as NuiRouter)
    r
}

pub fn grace_nui_router_set_root(mut r: NuiRouter, root: NuiRoute) {
    r.root = (__mem.ptr_of(root) as NuiRoute)
    r.has_root = true
    r.collected = false
    apply_url(mut r, r.current.full, INTERNAL)
    save_entry(r)
}

pub fn grace_nui_router_from_routes(root: NuiRoute) -> NuiRouter {
    var r = grace_nui_router_new("/")
    grace_nui_router_set_root(mut r, root)
    r
}

pub fn grace_nui_router_path(r: NuiRouter) -> ref str of(r) { r.current.path }
pub fn grace_nui_router_peek_path(r: NuiRouter) -> ref str of(r) { r.current.path }
pub fn grace_nui_router_full_path(r: NuiRouter) -> ref str of(r) { r.current.full }
pub fn grace_nui_router_query_raw(r: NuiRouter) -> str { r.current.url.query_raw() }
pub fn grace_nui_router_query(r: NuiRouter, key: str) -> str { r.current.url.query(key) }
pub fn grace_nui_router_hash(r: NuiRouter) -> str { r.current.url.hash() }
pub fn grace_nui_router_matches(r: NuiRouter, pattern: str) -> bool { r.current.url.matches(pattern) }
pub fn grace_nui_router_param(r: NuiRouter, pattern: str, name: str) -> str { r.current.url.param(pattern, name) }

pub fn grace_nui_router_can_back(r: NuiRouter) -> bool { r.cursor > 0 }
pub fn grace_nui_router_can_forward(r: NuiRouter) -> bool { r.cursor + 1 < r.history.len() }
pub fn grace_nui_router_scroll_x(r: NuiRouter) -> f64 { r.history[r.cursor].x }
pub fn grace_nui_router_scroll_y(r: NuiRouter) -> f64 { r.history[r.cursor].y }

pub fn nui_route_scroll(mut r: NuiRouter, x: f64, y: f64) {
    var history = r.history
    history[r.cursor].x = x
    history[r.cursor].y = y
}

pub fn grace_nui_router_on_change(mut r: NuiRouter, cb: i64) {
    var listeners = r.listeners
    if cb != 0 { listeners.push(cb) }
}

pub fn grace_nui_router_push(mut r: NuiRouter, url: str) { apply_url(mut r, url, PUSH) }
pub fn grace_nui_router_replace(mut r: NuiRouter, url: str) { apply_url(mut r, url, REPLACE) }

pub fn grace_nui_router_back(mut r: NuiRouter) {
    if !grace_nui_router_can_back(r) { return }
    r.cursor -= 1
    apply_url(mut r, r.history[r.cursor].full, TRAVERSE)
}

pub fn grace_nui_router_forward(mut r: NuiRouter) {
    if !grace_nui_router_can_forward(r) { return }
    r.cursor += 1
    apply_url(mut r, r.history[r.cursor].full, TRAVERSE)
}

pub fn nui_route_popstate(mut r: NuiRouter, url: str, cursor: i64) {
    if cursor >= 0 && cursor < r.history.len() {
        r.cursor = cursor
    } else {
        // This entry predates the in-memory stack (e.g. a browser reload).
        var history = r.history
        history.clear()
        history.push(history_entry(url))
        r.cursor = 0
    }
    apply_url(mut r, url, TRAVERSE)
}

pub fn nui_route_request(mut r: NuiRouter, url: str) {
    // Server requests share a registered tree, never a previous user's data.
    var loads = r.loads
    for i in 0..loads.len() {
        var entry = loads[i].entry
        entry.generation += 1
    }
    loads.clear()
    var tabs = r.tabs
    tabs.clear()
    apply_url(mut r, url, INTERNAL)
}

pub fn grace_nui_router_dismiss(mut r: NuiRouter) {
    if !grace_nui_router_is_modal(r) { return }
    if r.modal_push && grace_nui_router_can_back(r) {
        grace_nui_router_back(mut r)
    } else {
        grace_nui_router_replace(mut r, r.background.full)
    }
}

fn previous_in_tab(r: NuiRouter) -> bool {
    if str.len(r.active_tab) == 0 { return true }
    var b = branch_new(r.history[r.cursor - 1].full)
    match_tree(r.root, mut b)
    var i: i64 = 0
    while i + 1 < b.frames.len() {
        if b.frames[i].node.kind == TABS && str.eq(b.frames[i + 1].node.tab_id, r.active_tab) { return true }
        i += 1
    }
    false
}

pub fn grace_nui_router_pop(mut r: NuiRouter) {
    if grace_nui_router_is_modal(r) { grace_nui_router_dismiss(mut r); return }
    if grace_nui_router_can_back(r) && previous_in_tab(r) {
        grace_nui_router_back(mut r)
    } else if grace_nui_router_stack_depth(r) > 1 {
        grace_nui_router_replace(mut r, parent_path(r.current))
    }
}

pub fn grace_nui_ctx_can_pop(c: NuiCtx) -> bool {
    grace_nui_ctx_is_modal(c) || grace_nui_ctx_stack_depth(c) > 1 || grace_nui_router_can_back(c.router)
}

pub fn grace_nui_ctx_pop(mut c: NuiCtx) { grace_nui_router_pop(mut c.router) }
pub fn grace_nui_ctx_dismiss(mut c: NuiCtx) { grace_nui_router_dismiss(mut c.router) }

pub fn grace_nui_ctx_navigate(mut c: NuiCtx, url: str) {
    if str.len(url) > 0 { grace_nui_router_push(mut c.router, url) }
}

pub fn grace_nui_ctx_redirect(mut c: NuiCtx, url: str) {
    if str.len(url) == 0 { return }
    if c.guard { c.redirect = route_text(url) }
    else { grace_nui_router_replace(mut c.router, url) }
}

// Static discovery preserves declaration order, including explicit paths.
// An explicit path can opt a wildcard or overlay into the manifest.
fn collect_paths(mut manifest: PureRouter, node: NuiRoute, prefix: str) {
    var i: i64 = 0
    while i < node.paths.len() {
        manifest.route(node.paths.get(i))
        i += 1
    }
    if is_overlay(node.presentation) { return }
    if node.kind == INDEX { manifest.route(prefix); return }
    var param: i64 = -1
    i = 0
    while i < node.segments.len() {
        let segment = node.segments.get(i)
        if segment[0] == 42 { return }
        if segment[0] == 58 {
            // More than one placeholder needs a complete explicit path.
            if param >= 0 { return }
            param = i
        }
        i += 1
    }
    let count = if param < 0 { 1 } else { node.params.len() }
    var k: i64 = 0
    while k < count {
        var path = StringBuilder.new()
        if !str.eq(prefix, "/") { path.push_str(prefix) }
        i = 0
        while i < node.segments.len() {
            path.push_byte(47)
            if i == param { path.push_str(node.params.get(k)) }
            else { path.push_str(node.segments.get(i)) }
            i += 1
        }
        let full = if path.len() == 0 { "/" } else { path.finish() }
        if node.children.len() == 0 {
            if node.kind == SCREEN || param >= 0 { manifest.route(full) }
        } else {
            i = 0
            while i < node.children.len() {
                collect_paths(mut manifest, node.children[i].node, full)
                i += 1
            }
        }
        k += 1
    }
}

fn ensure_manifest(router: NuiRouter) {
    if router.collected || !router.has_root { return }
    var r = router
    r.collected = true
    collect_paths(mut r.manifest, r.root, "/")
}

pub fn grace_nui_router_route(mut r: NuiRouter, path: str) { r.manifest.route(path) }

pub fn grace_nui_router_route_count(r: NuiRouter) -> i64 {
    ensure_manifest(r)
    r.manifest.route_count()
}

pub fn grace_nui_router_route_at(r: NuiRouter, idx: i64) -> str {
    ensure_manifest(r)
    r.manifest.route_at(idx)
}

// Declarative views may use the explicit context outlet or an Outlet node.
// Copy only the child subtree into the parent's slab. Leave the rest of the
// tree (including callbacks, styles and all other child edges) intact.
fn call_view(cb: i64, c: NuiCtx) -> PureUiNode {
    let raw = __mem.call_closure1(cb, __mem.ptr_of(c))
    if raw == 0 { return PureUiNode.elem("Box", "", "") }
    raw as PureUiNode
}

fn fallback_view(id: str, heading: str, message: str) -> PureUiNode {
    var box = PureUiNode.elem("VStack", id, "")
    var h = PureUiNode.elem("Heading", "", "")
    var text = PureUiNode.elem("Text", "", "")
    h.append_text(heading)
    text.append_text(message)
    box.append_child(h)
    box.append_child(text)
    box
}

fn not_found_view(r: NuiRouter, b: RouteBranch) -> PureUiNode {
    var i = b.frames.len() - 1
    while i >= 0 {
        let cb = b.frames[i].node.not_found
        if cb != 0 { return call_view(cb, context(r, b, i)) }
        i -= 1
    }
    fallback_view("__grace_404", "404 — Page Not Found", b.path)
}

fn splice_outlets(mut tree: PureUiNode, c: NuiCtx) {
    // Limit traversal to pre-existing edges. The nested render has already
    // handled every outlet inside the child it returns.
    var children = tree.e_child
    let count = children.len()
    var i: i64 = 0
    while i < count {
        if ui_slab_eq_str(tree.slab, tree.n_tag[children[i]], "Outlet") {
            let sub = grace_nui_ctx_outlet(c)
            let idx = ui_copy_subtree(mut tree, sub, sub.node_index())
            children[i] = idx
        }
        i += 1
    }
}

fn render_level(r: NuiRouter, b: RouteBranch, level: i64) -> PureUiNode {
    var i = level
    while i < b.frames.len() {
        let node = b.frames[i].node
        let entry = b.frames[i].entry
        let failed = b.guard_failed == i || entry.state == FAILED
        if failed || (entry.state == PENDING && str.len(entry.data) == 0) {
            let c = context(r, b, i)
            var j = i
            while j >= 0 {
                let owner = b.frames[j].node
                let cb = if failed { owner.error_view } else { owner.pending }
                if cb != 0 { return call_view(cb, c) }
                j -= 1
            }
            if failed && (node.view == 0 || b.guard_failed == i) {
                return fallback_view("__grace_error", "Route Error", grace_nui_ctx_error(c))
            }
        }
        if node.view != 0 {
            let c = context(r, b, i)
            var tree = call_view(node.view, c)
            if ui_slab_eq_str(tree.slab, tree.n_tag[tree.node_index()], "Outlet") {
                return grace_nui_ctx_outlet(c)
            }
            splice_outlets(mut tree, c)
            return tree
        }
        i += 1
    }
    if !b.matched { return not_found_view(r, b) }
    PureUiNode.elem("Box", "", "")
}

pub fn grace_nui_ctx_outlet(c: NuiCtx) -> PureUiNode {
    render_level(c.router, c.branch, c.level + 1)
}

fn render_modal(r: NuiRouter) -> PureUiNode {
    let b = r.current
    let sheet = str.eq(b.presentation, "sheet")
    var level: i64 = 0
    while level < b.frames.len() && !is_overlay(b.frames[level].node.presentation) { level += 1 }
    let background = render_level(r, r.background, 0)
    let content = render_level(r, b, level)
    var root = PureUiNode.elem("ZStack", "__grace_modal_root", "")
    PureStyle.new().fill().grow(1.0).apply(mut root)
    var backdrop = PureUiNode.elem("Box", "__grace_modal_backdrop", "")
    let shade = PureStyle.new().absolute().inset(0.0).z_index(900)
        .bg(PureColor.rgba(0, 0, 0, 144.0 / 255.0)).col().items("center")
    if sheet { shade.justify("end").apply(mut backdrop) }
    else { shade.justify("center").p(24.0).apply(mut backdrop) }
    let dismiss = |event: i64| {
        var router = r
        grace_nui_router_dismiss(mut router)
    }
    backdrop.set_prop_fn("on_click", __mem.ptr_of(dismiss), 1)
    var card = PureUiNode.elem("Box", "__grace_modal_card", "")
    let max_width = if sheet { 680.0 } else { 560.0 }
    let radius = if sheet { 16.0 } else { 12.0 }
    PureStyle.new().col().w_full().max_w(max_width).bg(PureColor.rgb(17, 17, 20))
        .border(1.0, PureColor.rgb(42, 42, 50)).radius(radius)
        .shadow(0.0, 12.0, 32.0, PureColor.rgba(0, 0, 0, 115.0 / 255.0))
        .overflow_hidden().apply(mut card)
    // Clicks on empty space inside the card stop before the backdrop.
    let consume = |event: i64| { }
    card.set_prop_fn("on_click", __mem.ptr_of(consume), 1)
    card.append_child(content)
    backdrop.append_child(card)
    root.append_child(background)
    root.append_child(backdrop)
    root
}

pub fn grace_nui_router_render_view(mut r: NuiRouter) -> PureUiNode {
    if !r.has_root { return PureUiNode.elem("Box", "", "") }
    if grace_nui_router_is_modal(r) { return render_modal(r) }
    render_level(r, r.current, 0)
}
