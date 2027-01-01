//! Native UI signals and SVG drawing. The UI thread owns the render stack,
//! signal listeners and batch state, just as it owns the window tree.

use std.math
use std.rt_alloc.{grace_alloc, grace_free}
use std.str
use std.ui_pure.{PureColor, color_push_css}
use std.web_pure.{escape_html}

// Keep the dependency list on the window. Each pass replaces its previous
// reads, so conditional reads unsubscribe automatically and a signal never
// needs to hold a reference back to a window.
struct NuiSource {
    version: i64,
    last_pass: i64,
    listeners: Vec[i64],
}

struct NuiRead {
    source: NuiSource,
    version: i64,
}

pub struct NuiWatch {
    reads: Vec[NuiRead],
    pass: i64,
    revision: i64,
    invalidation: i64,
}

static mut g_nui_watches: Vec[NuiWatch] = 0
static mut g_nui_pass: i64 = 0
static mut g_nui_revision: i64 = 0
static mut g_nui_invalidation: i64 = 0
static mut g_nui_batch_depth: i64 = 0
static mut g_nui_pending: bool = false

pub fn nui_revision() -> i64 { g_nui_revision }

fn nui_changed() {
    if g_nui_batch_depth > 0 {
        g_nui_pending = true
    } else {
        g_nui_revision += 1
    }
}

// An explicit invalidation (e.g. routing) applies even without signal reads.
pub fn nui_invalidate() {
    g_nui_invalidation += 1
    nui_changed()
}

pub fn grace_nui_batch(cb: i64) {
    if cb == 0 { return }
    g_nui_batch_depth += 1
    let _ = __mem.call_closure0(cb)
    g_nui_batch_depth -= 1
    if g_nui_batch_depth == 0 && g_nui_pending {
        g_nui_pending = false
        g_nui_revision += 1
    }
}

pub fn nui_watch_new() -> NuiWatch {
    NuiWatch { reads: Vec[NuiRead].new(), pass: 0, revision: -1, invalidation: -1 }
}

pub fn nui_watch_begin(mut w: NuiWatch) {
    if g_nui_pass == 0 { g_nui_watches = Vec[NuiWatch].new() }
    g_nui_pass += 1
    w.pass = g_nui_pass
    w.revision = g_nui_revision
    w.invalidation = g_nui_invalidation
    w.reads.clear()
    g_nui_watches.push(__mem.ptr_of(w) as NuiWatch)
}

pub fn nui_watch_end() {
    let _ = g_nui_watches.pop()
}

pub fn nui_watch_dirty(w: NuiWatch) -> bool {
    if g_nui_batch_depth > 0 || w.revision == g_nui_revision { return false }
    if w.invalidation != g_nui_invalidation { return true }
    var i: i64 = 0
    while i < w.reads.len() {
        let read = w.reads[i]
        if read.source.version != read.version { return true }
        i += 1
    }
    // An unrelated signal changed. Skip further scans until the next change.
    var checked = w
    checked.revision = g_nui_revision
    false
}

fn nui_source() -> NuiSource {
    NuiSource { version: 0, last_pass: 0, listeners: Vec[i64].new() }
}

fn nui_track(source: NuiSource) {
    if g_nui_pass == 0 || g_nui_watches.len() == 0 { return }
    var w = g_nui_watches[g_nui_watches.len() - 1]
    if source.last_pass == w.pass { return }
    var observed = source
    observed.last_pass = w.pass
    w.reads.push(NuiRead { source: (__mem.ptr_of(source) as NuiSource), version: source.version })
}

fn nui_notify(mut source: NuiSource, value: i64) {
    source.version += 1
    nui_changed()
    // Registrations made during dispatch start on the next change. Keep the
    // event's value stable even if a listener sets the same signal again.
    let count = source.listeners.len()
    var i: i64 = 0
    while i < count {
        let _ = __mem.call_closure1(source.listeners[i], value)
        i += 1
    }
}

// The public integer view, peek and listeners all expose the same 64 bits.
// In particular, a float round trip preserves signed zero and NaN payloads.
pub struct NuiSignal {
    value: i64,
    source: NuiSource,
}

pub fn grace_nui_sig_new(initial: i64) -> NuiSignal {
    NuiSignal { value: initial, source: nui_source() }
}

pub fn grace_nui_sig_from_f64(initial: f64) -> NuiSignal {
    grace_nui_sig_new(math.f64_to_bits(initial))
}

pub fn grace_nui_sig_from_bool(initial: bool) -> NuiSignal {
    grace_nui_sig_new(if initial { 1 } else { 0 })
}

pub fn grace_nui_sig_get(s: NuiSignal) -> i64 {
    nui_track(s.source)
    s.value
}

pub fn grace_nui_sig_get_f64(s: NuiSignal) -> f64 {
    math.f64_from_bits(grace_nui_sig_get(s))
}

pub fn grace_nui_sig_get_bool(s: NuiSignal) -> bool {
    grace_nui_sig_get(s) != 0
}

pub fn grace_nui_sig_peek(s: NuiSignal) -> i64 { s.value }

pub fn grace_nui_sig_set(mut s: NuiSignal, val: i64) {
    if s.value == val { return }
    s.value = val
    nui_notify(mut s.source, val)
}

pub fn grace_nui_sig_set_f64(mut s: NuiSignal, val: f64) {
    grace_nui_sig_set(mut s, math.f64_to_bits(val))
}

pub fn grace_nui_sig_set_bool(mut s: NuiSignal, val: bool) {
    grace_nui_sig_set(mut s, if val { 1 } else { 0 })
}

pub fn grace_nui_sig_add(mut s: NuiSignal, delta: i64) -> i64 {
    grace_nui_sig_set(mut s, s.value + delta)
    s.value
}

pub fn grace_nui_sig_toggle(mut s: NuiSignal) -> bool {
    grace_nui_sig_set_bool(mut s, s.value == 0)
    s.value != 0
}

pub fn grace_nui_sig_on_change(mut s: NuiSignal, cb: i64) {
    if cb != 0 { s.source.listeners.push(cb) }
}

// Own the UTF-8 bytes independently of the caller's temporary strings. A
// value returned by get/peek remains valid across subsequent mutations.
pub struct NuiStrSignal {
    value: Bytes,
    source: NuiSource,
}

pub fn grace_nui_strsig_new(initial: str) -> NuiStrSignal {
    NuiStrSignal { value: Bytes.from_str(initial), source: nui_source() }
}

pub fn grace_nui_strsig_get(s: NuiStrSignal) -> str {
    nui_track(s.source)
    s.value.to_str()
}

pub fn grace_nui_strsig_peek(s: NuiStrSignal) -> str { s.value.to_str() }

pub fn grace_nui_strsig_len(s: NuiStrSignal) -> i64 {
    nui_track(s.source)
    s.value.len()
}

pub fn grace_nui_strsig_set(mut s: NuiStrSignal, val: str) {
    if s.value.len() == str.len(val) {
        let old = s.value.to_str()
        if str.eq(old, val) { return }
    }
    s.value.clear()
    s.value.push_str(val)
    nui_notify(mut s.source, __mem.ptr_of(val))
}

pub fn grace_nui_strsig_on_change(mut s: NuiStrSignal, cb: i64) {
    if cb != 0 { s.source.listeners.push(cb) }
}

// Record once, then replay the same draw calls in native hosts and inline
// SVG. Coordinates are logical pixels. For a line, w/h are the endpoint.
// For text, h stores the font size. Only rotate takes an angle in radians.
pub struct NuiCanvasCmd {
    pub op: str,
    pub x: f64, pub y: f64, pub w: f64, pub h: f64,
    pub radius: f64, pub line_w: f64, pub angle: f64,
    pub color: i64, pub color2: i64,
    pub text: str,
}

pub struct NuiCanvas {
    pub width: f64,
    pub height: f64,
    pub cmds: Vec[NuiCanvasCmd],
}

pub fn nui_record_canvas(width: f64, height: f64, cb: i64) -> NuiCanvas {
    // Recordings can outlive the render's arena. The window owns this handle
    // until the next frame and may lend it to several display backends.
    var c: NuiCanvas = grace_alloc(sizeof(NuiCanvas)) as NuiCanvas
    c.width = width
    c.height = height
    c.cmds = Vec[NuiCanvasCmd].new()
    if cb != 0 { let _ = __mem.call_closure1(cb, __mem.ptr_of(c)) }
    c
}

// The owning window releases the recording when it replaces its tree.
// Display hosts borrow it, so they must not release it after painting.
pub fn nui_canvas_release(mut c: NuiCanvas) {
    var i: i64 = 0
    while i < c.cmds.len() {
        __rt.str_free(c.cmds[i].text)
        i += 1
    }
    // A flat Vec[struct] uses the byte buffer allocator.
    __rt.bytes_free(c.cmds)
    grace_free(__mem.ptr_of(c))
}

pub fn nui_draw_canvas(width: f64, height: f64, cb: i64) -> str {
    var c = nui_record_canvas(width, height, cb)
    defer nui_canvas_release(mut c)
    nui_canvas_to_svg(c)
}

// The returned slot is valid until the next append. Fill it in place to
// avoid a separate allocation for every point in a path.
fn nui_command(mut c: NuiCanvas, op: str) -> ref mut NuiCanvasCmd of(c) {
    let i = c.cmds.push_zeroed()
    c.cmds[i].op = op
    c.cmds[i]
}

pub fn grace_nui_canvas_width(c: NuiCanvas) -> f64 { c.width }
pub fn grace_nui_canvas_height(c: NuiCanvas) -> f64 { c.height }

pub fn grace_nui_canvas_clear(mut c: NuiCanvas, color: PureColor) {
    var cmd = nui_command(mut c, "clear")
    cmd.color = color.packed
}

fn nui_box(mut c: NuiCanvas, op: str, x: f64, y: f64, w: f64, h: f64, color: PureColor) -> ref mut NuiCanvasCmd of(c) {
    var cmd = nui_command(mut c, op)
    cmd.x = x
    cmd.y = y
    cmd.w = w
    cmd.h = h
    cmd.color = color.packed
    cmd
}

pub fn grace_nui_canvas_fill_rect(mut c: NuiCanvas, x: f64, y: f64, w: f64, h: f64, color: PureColor) {
    let _ = nui_box(mut c, "fill_rect", x, y, w, h, color)
}

pub fn grace_nui_canvas_stroke_rect(mut c: NuiCanvas, x: f64, y: f64, w: f64, h: f64, line_w: f64, color: PureColor) {
    var cmd = nui_box(mut c, "stroke_rect", x, y, w, h, color)
    cmd.line_w = line_w
}

pub fn grace_nui_canvas_fill_rounded_rect(mut c: NuiCanvas, x: f64, y: f64, w: f64, h: f64, radius: f64, color: PureColor) {
    var cmd = nui_box(mut c, "fill_rounded_rect", x, y, w, h, color)
    cmd.radius = radius
}

pub fn grace_nui_canvas_stroke_rounded_rect(mut c: NuiCanvas, x: f64, y: f64, w: f64, h: f64, radius: f64, line_w: f64, color: PureColor) {
    var cmd = nui_box(mut c, "stroke_rounded_rect", x, y, w, h, color)
    cmd.radius = radius
    cmd.line_w = line_w
}

pub fn grace_nui_canvas_fill_circle(mut c: NuiCanvas, cx: f64, cy: f64, r: f64, color: PureColor) {
    var cmd = nui_box(mut c, "fill_circle", cx, cy, 0.0, 0.0, color)
    cmd.radius = r
}

pub fn grace_nui_canvas_stroke_circle(mut c: NuiCanvas, cx: f64, cy: f64, r: f64, line_w: f64, color: PureColor) {
    var cmd = nui_box(mut c, "stroke_circle", cx, cy, 0.0, 0.0, color)
    cmd.radius = r
    cmd.line_w = line_w
}

pub fn grace_nui_canvas_line(mut c: NuiCanvas, x1: f64, y1: f64, x2: f64, y2: f64, line_w: f64, color: PureColor) {
    var cmd = nui_box(mut c, "line", x1, y1, x2, y2, color)
    cmd.line_w = line_w
}

pub fn grace_nui_canvas_fill_gradient_rect(mut c: NuiCanvas, x: f64, y: f64, w: f64, h: f64, radius: f64, c1: PureColor, c2: PureColor, angle_deg: f64) {
    var cmd = nui_box(mut c, "fill_gradient_rect", x, y, w, h, c1)
    cmd.radius = radius
    cmd.color2 = c2.packed
    cmd.angle = angle_deg
}

fn nui_text(mut c: NuiCanvas, op: str, x: f64, y: f64, text: str, size: f64, color: PureColor) {
    var cmd = nui_box(mut c, op, x, y, 0.0, size, color)
    cmd.text = str.slice(text, 0, str.len(text))
}

pub fn grace_nui_canvas_fill_text(mut c: NuiCanvas, x: f64, y: f64, text: str, font_size: f64, color: PureColor) {
    nui_text(mut c, "fill_text", x, y, text, font_size, color)
}

pub fn grace_nui_canvas_fill_text_mono(mut c: NuiCanvas, x: f64, y: f64, text: str, font_size: f64, color: PureColor) {
    nui_text(mut c, "fill_text_mono", x, y, text, font_size, color)
}

pub fn grace_nui_canvas_fill_text_mono_right(mut c: NuiCanvas, x: f64, y: f64, text: str, font_size: f64, color: PureColor) {
    nui_text(mut c, "fill_text_mono_right", x, y, text, font_size, color)
}

fn nui_pair(mut c: NuiCanvas, op: str, x: f64, y: f64) {
    var cmd = nui_command(mut c, op)
    cmd.x = x
    cmd.y = y
}

pub fn grace_nui_canvas_begin_path(mut c: NuiCanvas) {
    let _ = nui_command(mut c, "begin_path")
}

pub fn grace_nui_canvas_move_to(mut c: NuiCanvas, x: f64, y: f64) {
    nui_pair(mut c, "move_to", x, y)
}

pub fn grace_nui_canvas_line_to(mut c: NuiCanvas, x: f64, y: f64) {
    nui_pair(mut c, "line_to", x, y)
}

pub fn grace_nui_canvas_close_path(mut c: NuiCanvas) {
    let _ = nui_command(mut c, "close_path")
}

pub fn grace_nui_canvas_fill_path(mut c: NuiCanvas, color: PureColor) {
    var cmd = nui_command(mut c, "fill_path")
    cmd.color = color.packed
}

pub fn grace_nui_canvas_stroke_path(mut c: NuiCanvas, line_w: f64, color: PureColor) {
    var cmd = nui_command(mut c, "stroke_path")
    cmd.color = color.packed
    cmd.line_w = line_w
}

pub fn grace_nui_canvas_save(mut c: NuiCanvas) {
    let _ = nui_command(mut c, "save")
}

pub fn grace_nui_canvas_restore(mut c: NuiCanvas) {
    let _ = nui_command(mut c, "restore")
}

pub fn grace_nui_canvas_translate(mut c: NuiCanvas, dx: f64, dy: f64) {
    nui_pair(mut c, "translate", dx, dy)
}

pub fn grace_nui_canvas_scale(mut c: NuiCanvas, sx: f64, sy: f64) {
    nui_pair(mut c, "scale", sx, sy)
}

pub fn grace_nui_canvas_rotate(mut c: NuiCanvas, rad: f64) {
    var cmd = nui_command(mut c, "rotate")
    cmd.angle = rad
}

fn svg_num(mut sb: StringBuilder, name: str, value: f64) {
    sb.push_byte(32)
    sb.push_str(name)
    sb.push_str("=\"")
    sb.push_f64(value)
    sb.push_byte(34)
}

fn svg_color(mut sb: StringBuilder, name: str, color: i64) {
    sb.push_byte(32)
    sb.push_str(name)
    sb.push_str("=\"")
    color_push_css(mut sb, color)
    sb.push_byte(34)
}

fn svg_fill(mut sb: StringBuilder, color: i64) {
    svg_color(mut sb, "fill", color)
    sb.push_str("/>")
}

fn svg_stroke(mut sb: StringBuilder, line_w: f64, color: i64) {
    sb.push_str(" fill=\"none\"")
    svg_color(mut sb, "stroke", color)
    svg_num(mut sb, "stroke-width", if line_w > 0.0 { line_w } else { 1.0 })
    sb.push_str("/>")
}

fn svg_rect(mut sb: StringBuilder, x: f64, y: f64, w: f64, h: f64, radius: f64) {
    sb.push_str("<rect")
    svg_num(mut sb, "x", x)
    svg_num(mut sb, "y", y)
    svg_num(mut sb, "width", w)
    svg_num(mut sb, "height", h)
    if radius > 0.0 { svg_num(mut sb, "rx", radius) }
}

fn svg_circle(mut sb: StringBuilder, cx: f64, cy: f64, r: f64) {
    sb.push_str("<circle")
    svg_num(mut sb, "cx", cx)
    svg_num(mut sb, "cy", cy)
    svg_num(mut sb, "r", if r > 0.0 { r } else { 0.0 })
}

fn svg_endpoints(mut sb: StringBuilder, x1: f64, y1: f64, x2: f64, y2: f64) {
    svg_num(mut sb, "x1", x1)
    svg_num(mut sb, "y1", y1)
    svg_num(mut sb, "x2", x2)
    svg_num(mut sb, "y2", y2)
}

// Inline SVG fragment identifiers share a namespace across the document.
static mut g_nui_gradient: i64 = 0

fn svg_gradient(mut svg: StringBuilder, cmd: NuiCanvasCmd) {
    let rad = (cmd.angle - 90.0) * (math.PI / 180.0)
    let cx = cmd.x + cmd.w * 0.5
    let cy = cmd.y + cmd.h * 0.5
    let dx = math.cos(rad) * cmd.w * 0.5
    let dy = math.sin(rad) * cmd.h * 0.5
    g_nui_gradient += 1
    svg.push_str("<defs><linearGradient id=\"gr")
    svg.push_i64(g_nui_gradient)
    svg.push_str("\" gradientUnits=\"userSpaceOnUse\"")
    svg_endpoints(mut svg, cx - dx, cy - dy, cx + dx, cy + dy)
    svg.push_str("><stop offset=\"0%\"")
    svg_color(mut svg, "stop-color", cmd.color)
    svg.push_str("/><stop offset=\"100%\"")
    svg_color(mut svg, "stop-color", cmd.color2)
    svg.push_str("/></linearGradient></defs>")
    svg_rect(mut svg, cmd.x, cmd.y, cmd.w, cmd.h, cmd.radius)
    svg.push_str(" fill=\"url(#gr")
    svg.push_i64(g_nui_gradient)
    svg.push_str(")\"/>")
}

fn svg_text(mut sb: StringBuilder, x: f64, y: f64, text: str, font_size: f64, color: i64, mono: bool, right: bool) {
    sb.push_str("<text")
    svg_num(mut sb, "x", x)
    svg_num(mut sb, "y", y)
    svg_color(mut sb, "fill", color)
    svg_num(mut sb, "font-size", if font_size > 0.0 { font_size } else { 13.0 })
    if mono {
        if right {
            sb.push_str(" text-anchor=\"end\" font-weight=\"700\"")
        } else {
            sb.push_str(" font-weight=\"600\"")
        }
        sb.push_str(" font-family=\"var(--g-mono, monospace)\"")
    } else {
        sb.push_str(" font-weight=\"500\" font-family=\"var(--g-sans, sans-serif)\"")
    }
    sb.push_str(" dominant-baseline=\"hanging\" xml:space=\"preserve\">")
    let escaped = escape_html(text)
    sb.push_str(escaped)
    sb.push_str("</text>")
}

fn svg_point(mut path: StringBuilder, op: str, x: f64, y: f64) {
    path.push_str(op)
    path.push_f64(x)
    path.push_byte(32)
    path.push_f64(y)
}

fn svg_transform(mut svg: StringBuilder, cmd: NuiCanvasCmd) {
    svg.push_str("<g transform=\"")
    svg.push_str(cmd.op)
    svg.push_byte(40)
    if str.eq(cmd.op, "rotate") {
        svg.push_f64(cmd.angle * (180.0 / math.PI))
    } else {
        svg.push_f64(cmd.x)
        svg.push_byte(44)
        svg.push_f64(cmd.y)
    }
    svg.push_str(")\">")
}

pub fn nui_canvas_to_svg(c: NuiCanvas) -> str {
    var svg = StringBuilder.with_capacity(512)
    var path = StringBuilder.with_capacity(64)
    var saves = Vec[i64].new()
    let width = if c.width > 0.0 { c.width } else { 600.0 }
    let height = if c.height > 0.0 { c.height } else { 200.0 }
    svg.push_str("<svg viewBox=\"0 0 ")
    svg.push_f64(width)
    svg.push_byte(32)
    svg.push_f64(height)
    svg.push_str("\" width=\"100%\"")
    svg_num(mut svg, "height", height)
    svg.push_str(" preserveAspectRatio=\"xMidYMid meet\" xmlns=\"http://www.w3.org/2000/svg\">")

    // Each transform opens a group. Restore closes every group opened since
    // the matching save, including multiple transforms in the same scope.
    var depth: i64 = 0
    var i: i64 = 0
    while i < c.cmds.len() {
        let cmd = c.cmds[i]
        let op = cmd.op
        if str.eq(op, "begin_path") {
            path.clear()
        } else if str.eq(op, "move_to") || str.eq(op, "line_to") {
            let move = path.len() == 0 || str.eq(op, "move_to")
            svg_point(mut path, if move { "M" } else { "L" }, cmd.x, cmd.y)
        } else if str.eq(op, "close_path") {
            if path.len() > 0 { path.push_str("Z") }
        } else if str.eq(op, "stroke_path") || str.eq(op, "fill_path") {
            if path.len() > 0 {
                let data = path.finish()
                svg.push_str("<path d=\"")
                svg.push_str(data)
                svg.push_byte(34)
                if str.eq(op, "stroke_path") {
                    svg.push_str(" stroke-linecap=\"round\" stroke-linejoin=\"round\"")
                    svg_stroke(mut svg, cmd.line_w, cmd.color)
                } else {
                    svg_fill(mut svg, cmd.color)
                }
            }
        } else if str.eq(op, "clear") {
            svg.push_str("<rect width=\"100%\" height=\"100%\"")
            svg_fill(mut svg, cmd.color)
        } else if str.eq(op, "fill_rect") || str.eq(op, "fill_rounded_rect") {
            svg_rect(mut svg, cmd.x, cmd.y, cmd.w, cmd.h, cmd.radius)
            svg_fill(mut svg, cmd.color)
        } else if str.eq(op, "stroke_rect") || str.eq(op, "stroke_rounded_rect") {
            svg_rect(mut svg, cmd.x, cmd.y, cmd.w, cmd.h, cmd.radius)
            svg_stroke(mut svg, cmd.line_w, cmd.color)
        } else if str.eq(op, "fill_gradient_rect") {
            svg_gradient(mut svg, cmd)
        } else if str.eq(op, "fill_circle") || str.eq(op, "stroke_circle") {
            svg_circle(mut svg, cmd.x, cmd.y, cmd.radius)
            if str.eq(op, "fill_circle") { svg_fill(mut svg, cmd.color) }
            else { svg_stroke(mut svg, cmd.line_w, cmd.color) }
        } else if str.eq(op, "line") {
            svg.push_str("<line")
            svg_endpoints(mut svg, cmd.x, cmd.y, cmd.w, cmd.h)
            svg_stroke(mut svg, cmd.line_w, cmd.color)
        } else if str.eq(op, "fill_text") || str.eq(op, "fill_text_mono") || str.eq(op, "fill_text_mono_right") {
            svg_text(mut svg, cmd.x, cmd.y, cmd.text, cmd.h, cmd.color,
                !str.eq(op, "fill_text"), str.eq(op, "fill_text_mono_right"))
        } else if str.eq(op, "save") {
            saves.push(depth)
        } else if str.eq(op, "restore") {
            if saves.len() > 0 {
                let keep = saves.pop()
                while depth > keep {
                    svg.push_str("</g>")
                    depth -= 1
                }
            }
        } else if str.eq(op, "translate") || str.eq(op, "scale") || str.eq(op, "rotate") {
            svg_transform(mut svg, cmd)
            depth += 1
        }
        i += 1
    }
    while depth > 0 {
        svg.push_str("</g>")
        depth -= 1
    }
    svg.push_str("</svg>")
    svg.finish()
}
