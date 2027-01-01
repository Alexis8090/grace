//! GTK 4 desktop host. Only the dynamic loader is linked into a Grace binary.
//! GtkDrawingArea records the retained tree into a Cairo GSK node. A GtkOverlay
//! keeps real editors and WebKit views alive across reactive layout passes.

use std.math
use std.str
use std.sys
use std.rt_alloc.{grace_calloc, grace_free}
use std.ui_pure.{PureLayout, StyleBase, ui_set_text_measure, ui_has_text_measure}
use std.collections.{StrMap}
use std.web_pure.{PureUiNode}
use std.rt_ui_core.*

extern "C" {
    fn dlopen(filename: i64, flags: i64) -> i64
    fn dlsym(handle: i64, name: i64) -> i64
}

// GTK, its main context and these handles belong to the UI thread. Keep the
// libraries loaded until process exit, including during GObject finalization.
static mut gtk_lib: i64 = 0
static mut gtk_display: i64 = 0
static mut gtk_tried: bool = false
static mut gtk_named: bool = false
static mut webkit_lib: i64 = 0
static mut webkit_tried: bool = false

fn gtk(name: str) -> i64 { dlsym(gtk_lib, __mem.ptr_of(name)) }
fn wk(name: str) -> i64 { dlsym(webkit_lib, __mem.ptr_of(name)) }

// The integer-only subset of the ABI. Use foreign_i64 directly when a
// parameter is a double, including for void functions with ignored results.
fn g0(name: str) -> i64 { __mem.foreign_i64(gtk(name)) }
fn g1(name: str, a: i64) -> i64 { __mem.foreign_i64(gtk(name), a) }
fn g2(name: str, a: i64, b: i64) -> i64 { __mem.foreign_i64(gtk(name), a, b) }
fn g3(name: str, a: i64, b: i64, c: i64) -> i64 { __mem.foreign_i64(gtk(name), a, b, c) }

fn g_connect(object: i64, signal: str, callback: i64, data: i64) {
    let _ = __mem.foreign_i64(gtk("g_signal_connect_data"), object, __mem.ptr_of(signal), callback, data, 0, 0)
}

fn g_disconnect(object: i64, data: i64) {
    if object != 0 {
        // G_SIGNAL_MATCH_DATA. A GtkTextBuffer or WebKit content manager
        // can outlive the view which originally supplied its callbacks.
        let _ = __mem.foreign_i64(gtk("g_signal_handlers_disconnect_matched"), object, 16, 0, 0, 0, 0, data)
    }
}

fn g_unref(object: i64) {
    if object != 0 { let _ = g1("g_object_unref", object) }
}

fn g_copy(p: i64) -> str {
    if p == 0 { return "" }
    let s = __mem.str_from_ptr(p)
    str.slice(s, 0, str.len(s))
}

fn g_take(p: i64) -> str {
    let result = g_copy(p)
    let _ = g1("g_free", p)
    result
}

fn gtk_load() -> bool {
    if gtk_lib == 0 { gtk_lib = dlopen(__mem.ptr_of("libgtk-4.so.1"), 1) }
    gtk_lib != 0
}

fn gtk_ready() -> bool {
    if !gtk_tried {
        gtk_tried = true
        if !sys.has_env("DISPLAY") && !sys.has_env("WAYLAND_DISPLAY") && !sys.has_env("WAYLAND_SOCKET") {
            return false
        }
        if !gtk_load() || gtk("gtk_init_check") == 0 { return false }
        // Grace enters through its own startup code. gtk_init_check() has
        // no argv in GTK 4, so GLib needs the program name separately.
        if g0("g_get_prgname") == 0 {
            let path = sys.arg(0)
            let name = str.slice(path, str.rfind(path, "/") + 1, str.len(path))
            let _ = g1("g_set_prgname", __mem.ptr_of(name))
        }
        if (g0("gtk_init_check") & 0xffffffff) != 0 {
            gtk_display = g0("gdk_display_get_default")
        }
    }
    gtk_display != 0
}

pub fn host_backend() -> str {
    if gtk_ready() { "gtk4" } else { "headless" }
}

pub fn host_has_webview() -> bool {
    if !gtk_ready() { return false }
    if !webkit_tried {
        webkit_tried = true
        webkit_lib = dlopen(__mem.ptr_of("libwebkitgtk-6.0.so.4"), 1)
        if webkit_lib == 0 { webkit_lib = dlopen(__mem.ptr_of("libwebkitgtk-6.0.so"), 1) }
        if webkit_lib != 0 && (wk("webkit_web_view_new") == 0 || wk("jsc_value_to_string") == 0) {
            webkit_lib = 0
        }
    }
    webkit_lib != 0
}

// Per-call state allows nested main-context dispatch during an editor callback.
// Always wait for completion (including cancellation) before releasing it.
struct GtkResult {
    done: bool, value: i64, cancel: i64, timer: i64,
}

fn gtk_clip_ready(source: i64, result: i64, mut state: GtkResult) {
    state.value = g3("gdk_clipboard_read_text_finish", source, result, 0)
    state.done = true
}

fn gtk_wait(state: GtkResult) {
    while !state.done { let _ = g2("g_main_context_iteration", 0, 1) }
}

fn gtk_clip_timeout(mut state: GtkResult) -> i64 {
    state.timer = 0
    let _ = g1("g_cancellable_cancel", state.cancel)
    0
}

pub fn host_clipboard_get() -> str {
    if !gtk_ready() { return "" }
    let clipboard = g1("gdk_display_get_clipboard", gtk_display)
    if clipboard == 0 { return "" }
    var state: GtkResult = __mem.stack_alloc(sizeof(GtkResult)) as GtkResult
    state.done = false
    state.cancel = g0("g_cancellable_new")
    state.timer = g3("g_timeout_add", 5000, __mem.addr_of(gtk_clip_timeout), __mem.ptr_of(state))
    let _ = __mem.foreign_i64(gtk("gdk_clipboard_read_text_async"), clipboard, state.cancel,
                             __mem.addr_of(gtk_clip_ready), __mem.ptr_of(state))
    gtk_wait(state)
    if state.timer != 0 { let _ = g1("g_source_remove", state.timer) }
    g_unref(state.cancel)
    g_take(state.value)
}

pub fn host_clipboard_set(text: str) {
    if !gtk_ready() { return }
    let clipboard = g1("gdk_display_get_clipboard", gtk_display)
    if clipboard != 0 { let _ = g2("gdk_clipboard_set_text", clipboard, __mem.ptr_of(text)) }
}

pub fn host_open_url(url: str) -> bool {
    if str.len(url) == 0 || !gtk_ready() { return false }
    (g3("g_app_info_launch_default_for_uri", __mem.ptr_of(url), 0, 0) & 0xffffffff) != 0
}

struct GtkControl {
    next: GtkControl, win: NuiWindow,
    id: str, tag: str, index: i64, value: str, syncing: bool, focused: bool,
    widget: i64, editor: i64, buffer: i64, focus: i64, manager: i64, frame: i64,
    x: i64, y: i64, width: i64, height: i64,
    child_x: i64, child_y: i64, child_w: i64, child_h: i64,
}

struct GtkWindow {
    next: GtkWindow, win: NuiWindow, controls: GtkControl,
    window: i64, overlay: i64, area: i64, foreground: i64,
    title: str, width: i64, height: i64, min_w: i64, min_h: i64,
    decorated: bool, resizable: bool,
    mouse_x: f64, mouse_y: f64, revision: i64,
}

static mut gtk_windows: GtkWindow = 0

fn gtk_host(win: NuiWindow) -> GtkWindow of(static) {
    var host = gtk_windows
    while __mem.ptr_of(host) != 0 {
        if __mem.ptr_of(host.win) == __mem.ptr_of(win) { return host }
        host = host.next
    }
    host
}

// GtkFileChooserNative also works with GTK 4.0-4.8 and uses desktop portals
// when available. The response signal carries a signed 32-bit GtkResponseType.
fn gtk_response(dialog: i64, response: i64, mut state: GtkResult) {
    if (response & 0xffffffff) == 0xfffffffd {
        let file = g1("gtk_file_chooser_get_file", dialog)
        if file != 0 {
            state.value = g1("g_file_get_path", file)
            g_unref(file)
        }
    }
    state.done = true
}

fn gtk_filters(dialog: i64, filters: str) {
    let filter = g0("gtk_file_filter_new")
    let _ = g2("gtk_file_filter_set_name", filter, __mem.ptr_of(filters))
    let parts = str.split(str.replace_all(filters, ";", ","), ",")
    for i in 0..parts.len() {
        let token = str.trim(parts.get(i))
        if str.len(token) == 0 { continue }
        if str.contains(token, "/") {
            let _ = g2("gtk_file_filter_add_mime_type", filter, __mem.ptr_of(token))
        } else if str.contains(token, "*") {
            let _ = g2("gtk_file_filter_add_pattern", filter, __mem.ptr_of(token))
        } else {
            let pattern = str.concat("*.", str.strip_prefix(token, "."))
            let _ = g2("gtk_file_filter_add_pattern", filter, __mem.ptr_of(pattern))
        }
    }
    let _ = g2("gtk_file_chooser_add_filter", dialog, filter)
    g_unref(filter)
}

pub fn host_dialog(mut win: NuiWindow, save: bool, title: str, arg: str) -> str {
    if win.headless || win.closed || !gtk_ready() { return "" }
    let host = gtk_host(win)
    let parent = if __mem.ptr_of(host) != 0 { host.window } else { 0 }
    let mode = if save { 1 } else { 0 }
    let dialog = __mem.foreign_i64(gtk("gtk_file_chooser_native_new"), __mem.ptr_of(title), parent, mode, 0, 0)
    if dialog == 0 { return "" }
    if str.len(arg) > 0 {
        if save { let _ = g2("gtk_file_chooser_set_current_name", dialog, __mem.ptr_of(arg)) }
        else { gtk_filters(dialog, arg) }
    }
    var state: GtkResult = __mem.stack_alloc(sizeof(GtkResult)) as GtkResult
    state.done = false
    state.value = 0
    g_connect(dialog, "response", __mem.addr_of(gtk_response), __mem.ptr_of(state))
    let _ = g2("gtk_native_dialog_set_modal", dialog, 1)
    let _ = g1("gtk_native_dialog_show", dialog)
    gtk_wait(state)
    g_disconnect(dialog, __mem.ptr_of(state))
    let _ = g1("gtk_native_dialog_destroy", dialog)
    g_unref(dialog)
    g_take(state.value)
}

// Cairo paths use logical coordinates. GTK applies the backing scale when
// recording the drawing area into the window's render node.
fn channel(color: i64, shift: i64) -> f64 {
    (((color >> shift) & 255) as f64) / 255.0
}

fn source(cr: i64, color: i64) {
    let _ = __mem.foreign_i64(gtk("cairo_set_source_rgba"), cr,
        channel(color, 24), channel(color, 16), channel(color, 8), channel(color, 0))
}

fn stop(pattern: i64, offset: f64, color: i64) {
    let _ = __mem.foreign_i64(gtk("cairo_pattern_add_color_stop_rgba"), pattern, offset,
        channel(color, 24), channel(color, 16), channel(color, 8), channel(color, 0))
}

fn gradient(cr: i64, x: f64, y: f64, w: f64, h: f64, angle: f64, start: i64, end: i64) {
    let rad = (angle - 90.0) * (math.PI / 180.0)
    let dx = math.cos(rad) * w * 0.5
    let dy = math.sin(rad) * h * 0.5
    let cx = x + w * 0.5
    let cy = y + h * 0.5
    let pattern = __mem.foreign_i64(gtk("cairo_pattern_create_linear"), cx - dx, cy - dy, cx + dx, cy + dy)
    stop(pattern, 0.0, start)
    stop(pattern, 1.0, end)
    let _ = g2("cairo_set_source", cr, pattern)
    let _ = g1("cairo_pattern_destroy", pattern)
}

fn translate(cr: i64, x: f64, y: f64) {
    let _ = __mem.foreign_i64(gtk("cairo_translate"), cr, x, y)
}

fn move_to(cr: i64, x: f64, y: f64) {
    let _ = __mem.foreign_i64(gtk("cairo_move_to"), cr, x, y)
}

fn line_to(cr: i64, x: f64, y: f64) {
    let _ = __mem.foreign_i64(gtk("cairo_line_to"), cr, x, y)
}

fn arc(cr: i64, x: f64, y: f64, r: f64, from: f64, to: f64) {
    let _ = __mem.foreign_i64(gtk("cairo_arc"), cr, x, y, r, from, to)
}

fn rounded(cr: i64, x: f64, y: f64, w: f64, h: f64, radius: f64) {
    let r = math.fmin(radius, math.fmin(w, h) * 0.5)
    if r <= 0.0 {
        let _ = __mem.foreign_i64(gtk("cairo_rectangle"), cr, x, y, w, h)
        return
    }
    let pi = math.PI
    let _ = g1("cairo_new_sub_path", cr)
    arc(cr, x + w - r, y + r, r, -0.5 * pi, 0.0)
    arc(cr, x + w - r, y + h - r, r, 0.0, 0.5 * pi)
    arc(cr, x + r, y + h - r, r, 0.5 * pi, pi)
    arc(cr, x + r, y + r, r, pi, 1.5 * pi)
    let _ = g1("cairo_close_path", cr)
}

fn fill(cr: i64, color: i64) {
    source(cr, color)
    let _ = g1("cairo_fill", cr)
}

fn stroke(cr: i64, color: i64, width: f64) {
    source(cr, color)
    let _ = __mem.foreign_i64(gtk("cairo_set_line_width"), cr, if width > 0.0 { width } else { 1.0 })
    let _ = g1("cairo_stroke", cr)
}

fn solid(cr: i64, x: f64, y: f64, w: f64, h: f64, radius: f64, color: i64) {
    if w <= 0.0 || h <= 0.0 { return }
    rounded(cr, x, y, w, h, radius)
    fill(cr, color)
}

// Font, tracking and CSS-style line height shared by painting and by the
// layout engine's measurements, so a box is sized for the glyphs it shows.
fn pango_style(layout: i64, text: str, size: f64, weight: i64, mono: bool, spacing: f64, line: f64) {
    let font = g0("pango_font_description_new")
    let family = if mono { "JetBrains Mono,JetBrainsMono Nerd Font,Monospace" } else { "Inter,Helvetica Neue,Sans" }
    let _ = g2("pango_font_description_set_family", font, __mem.ptr_of(family))
    let _ = __mem.foreign_i64(gtk("pango_font_description_set_absolute_size"), font, size * 1024.0)
    if weight > 0 { let _ = g2("pango_font_description_set_weight", font, weight) }
    let _ = g2("pango_layout_set_font_description", layout, font)
    let _ = g1("pango_font_description_free", font)
    let _ = g3("pango_layout_set_text", layout, __mem.ptr_of(text), -1)
    let attrs = g0("pango_attr_list_new")
    if spacing != 0.0 {
        let _ = g2("pango_attr_list_insert", attrs, g1("pango_attr_letter_spacing_new", (spacing * size * 1024.0) as i64))
    }
    // Pango 1.50+: an absolute line height matches CSS line-height, with the
    // leading split above and below each line.
    if line > 0.0 && gtk("pango_attr_line_height_new_absolute") != 0 {
        let _ = g2("pango_attr_list_insert", attrs, g1("pango_attr_line_height_new_absolute", (line * size * 1024.0) as i64))
    }
    let _ = g2("pango_layout_set_attributes", layout, attrs)
    let _ = g1("pango_attr_list_unref", attrs)
}

fn draw_text(cr: i64, text: str, x: f64, y: f64, w: f64, h: f64, size: f64,
             weight: i64, mono: bool, align: i64, truncate: bool, spacing: f64, line: f64, color: i64) {
    if str.len(text) == 0 || size <= 0.0 { return }
    let layout = g1("pango_cairo_create_layout", cr)
    pango_style(layout, text, size, weight, mono, spacing, line)
    var tw: i64 = 0
    var th: i64 = 0
    let _ = g3("pango_layout_get_pixel_size", layout, __mem.addr_of(tw), __mem.addr_of(th))
    var left = x
    if w <= 0.0 {
        if align == 2 { left = x - (tw as f64) }
    } else if truncate || (tw as f64) > w + 1.0 {
        // Wrap only at word boundaries. The layout engine sized this box with
        // the same shaping, so a word never needs to be split or hyphenated.
        let _ = g2("pango_layout_set_width", layout, math.ceil((w + 1.0) * 1024.0) as i64)
        let _ = g2("pango_layout_set_alignment", layout, align)
        let _ = g2("pango_layout_set_wrap", layout, 0)
        if truncate { let _ = g2("pango_layout_set_ellipsize", layout, 3) }
        let _ = g3("pango_layout_get_pixel_size", layout, __mem.addr_of(tw), __mem.addr_of(th))
    } else if align == 1 {
        left = x + (w - (tw as f64)) * 0.5
    } else if align == 2 {
        left = x + w - (tw as f64)
    }
    // Centre the line boxes like CSS half-leading, even when a tight line
    // height makes them taller than the element box.
    move_to(cr, left, y + (h - (th as f64)) * 0.5)
    source(cr, color)
    let _ = g2("pango_cairo_show_layout", cr, layout)
    let _ = g1("cairo_new_path", cr)
    g_unref(layout)
}

// Text measurement for the layout engine. A Pango context does not need a
// display, so offscreen screenshots measure exactly as a mapped window does.
static mut pango_context: i64 = 0
static mut pango_cache: StrMap = 0
static mut pango_cached: i64 = 0

fn gtk_measure(text: str, st: StyleBase, size_bits: i64, wrap_bits: i64) -> i64 {
    let size = math.f64_from_bits(size_bits)
    let wrap = math.f64_from_bits(wrap_bits)
    let line = if st.line_height > 0.0 { st.line_height } else { 1.2 }
    var key = StringBuilder.with_capacity(str.len(text) + 64)
    key.push_i64(size_bits); key.push_byte(47)
    key.push_i64(wrap_bits); key.push_byte(47)
    key.push_i64(__cpu.f64_to_bits(st.letter_spacing)); key.push_byte(47)
    key.push_i64(__cpu.f64_to_bits(line)); key.push_byte(47)
    key.push_i64(st.font_weight * 2 + (if st.font_mono != 0 { 1 } else { 0 })); key.push_byte(47)
    key.push_str(text)
    let k = key.finish()
    let hit = pango_cache.get_or(k, -1)
    if hit >= 0 { return hit }
    let layout = g1("pango_layout_new", pango_context)
    pango_style(layout, text, size, st.font_weight, st.font_mono != 0, st.letter_spacing, line)
    if wrap > 0.0 {
        let _ = g2("pango_layout_set_width", layout, math.floor(wrap * 1024.0) as i64)
        let _ = g2("pango_layout_set_wrap", layout, 0)
    }
    // Logical extents in Pango units, rounded up with one pixel of slack for
    // the hinting differences between this context and a Cairo surface.
    let rect = __mem.stack_alloc(32)
    let _ = g3("pango_layout_get_extents", layout, 0, rect)
    let width = ((__mem.load_u32(rect, 8) & 0x7fffffff) as f64) / 1024.0
    let lines = g1("pango_layout_get_line_count", layout) & 0xffffffff
    g_unref(layout)
    let w64 = if width > 0.0 { (math.ceil(width * 64.0) as i64) + 16 } else { 0 }
    let packed = (lines << 32) | w64
    if pango_cached > 20000 { pango_cache.clear(); pango_cached = 0 }
    pango_cache.insert(k, packed)
    pango_cached += 1
    packed
}

/// Installs shaped text measurement once Pango can be loaded. Returns true
/// when the layout engine switched from its estimate and must relayout.
fn gtk_install_measure() -> bool {
    if ui_has_text_measure() { return false }
    if !gtk_load() || gtk("pango_cairo_font_map_get_default") == 0 { return false }
    let map = g0("pango_cairo_font_map_get_default")
    if map == 0 { return false }
    pango_context = g1("pango_font_map_create_context", map)
    if pango_context == 0 { return false }
    pango_cache = StrMap.with_capacity(1024)
    ui_set_text_measure(__mem.addr_of(gtk_measure))
    true
}

fn draw_canvas(cr: i64, win: NuiWindow, node: PureUiNode) {
    let canvas = nui_canvas_commands(win, node)
    if __mem.ptr_of(canvas) == 0 { return }
    var depth = 0
    var path = false
    for i in 0..canvas.cmds.len() {
        let cmd = canvas.cmds[i]
        let op = cmd.op
        // The canvas API keeps the current path across standalone shapes,
        // text, and fill followed by stroke. Cairo consumes paths by default.
        var saved: i64 = 0
        if path && !str.ends_with(op, "_path") && (str.starts_with(op, "fill_") ||
           str.starts_with(op, "stroke_") || str.eq(op, "line") || str.eq(op, "clear")) {
            saved = g1("cairo_copy_path", cr)
            let _ = g1("cairo_new_path", cr)
        }
        if str.eq(op, "save") {
            let _ = g1("cairo_save", cr)
            depth += 1
        } else if str.eq(op, "restore") {
            if depth > 0 {
                let _ = g1("cairo_restore", cr)
                depth -= 1
            }
        } else if str.eq(op, "translate") {
            translate(cr, cmd.x, cmd.y)
        } else if str.eq(op, "rotate") {
            let _ = __mem.foreign_i64(gtk("cairo_rotate"), cr, cmd.angle)
        } else if str.eq(op, "scale") {
            if cmd.x != 0.0 && cmd.y != 0.0 {
                let _ = __mem.foreign_i64(gtk("cairo_scale"), cr, cmd.x, cmd.y)
            }
        } else if str.eq(op, "begin_path") { path = false; let _ = g1("cairo_new_path", cr) }
        else if str.eq(op, "move_to") { path = true; move_to(cr, cmd.x, cmd.y) }
        else if str.eq(op, "line_to") { path = true; line_to(cr, cmd.x, cmd.y) }
        else if str.eq(op, "close_path") { let _ = g1("cairo_close_path", cr) }
        else if str.eq(op, "fill_path") {
            source(cr, cmd.color)
            let _ = g1("cairo_fill_preserve", cr)
        } else if str.eq(op, "stroke_path") {
            source(cr, cmd.color)
            let width = if cmd.line_w > 0.0 { cmd.line_w } else { 1.0 }
            let _ = __mem.foreign_i64(gtk("cairo_set_line_width"), cr, width)
            let _ = g1("cairo_stroke_preserve", cr)
        } else if str.eq(op, "clear") {
            solid(cr, 0.0, 0.0, canvas.width, canvas.height, 0.0, cmd.color)
        } else if str.eq(op, "line") {
            move_to(cr, cmd.x, cmd.y)
            line_to(cr, cmd.w, cmd.h)
            stroke(cr, cmd.color, cmd.line_w)
        } else if str.starts_with(op, "fill_text") {
            let align = if str.ends_with(op, "_right") { 2 } else { 0 }
            draw_text(cr, cmd.text, cmd.x, cmd.y, 0.0, 0.0, cmd.h, 400, str.contains(op, "mono"),
                      align, false, 0.0, 0.0, cmd.color)
        } else {
            if str.ends_with(op, "_circle") {
                arc(cr, cmd.x, cmd.y, math.fmax(0.0, cmd.radius), 0.0, 2.0 * math.PI)
            } else {
                rounded(cr, cmd.x, cmd.y, cmd.w, cmd.h, cmd.radius)
            }
            if str.eq(op, "fill_gradient_rect") {
                gradient(cr, cmd.x, cmd.y, cmd.w, cmd.h, cmd.angle, cmd.color, cmd.color2)
                let _ = g1("cairo_fill", cr)
            } else if str.starts_with(op, "stroke_") { stroke(cr, cmd.color, cmd.line_w) }
            else { fill(cr, cmd.color) }
        }
        if saved != 0 {
            let _ = g2("cairo_append_path", cr, saved)
            let _ = g1("cairo_path_destroy", saved)
        }
    }
    let _ = g1("cairo_new_path", cr)
    while depth > 0 {
        let _ = g1("cairo_restore", cr)
        depth -= 1
    }
}

fn draw_background(cr: i64, st: StyleBase, w: f64, h: f64, radius: f64) {
    if st.shadow_mode != 0 {
        var blur = st.shadow_blur
        var dy = st.shadow_y
        var color = st.shadow_color
        if st.shadow_mode < 4 {
            if st.shadow_mode == 1 { dy = 1.0 }
            else if st.shadow_mode == 2 { dy = 4.0 }
            else { dy = 10.0 }
            blur = dy * 2.0
            color = if st.shadow_mode == 3 { 0x33 } else { 0x22 }
        }
        // Nested translucent outlines approximate the falloff of a soft shadow.
        let layers = if blur > 0.0 { 8 } else { 1 }
        let alpha = ((color & 255) + layers - 1) / layers
        for j in 0..layers {
            let d = blur * (j as f64) / (2.0 * (layers as f64))
            solid(cr, st.shadow_x - d, dy - d, w + d * 2.0, h + d * 2.0, radius + d,
                  (color & 0xffffff00) | alpha)
        }
    }
    if st.grad_from != 0 && st.grad_to != 0 {
        rounded(cr, 0.0, 0.0, w, h, radius)
        gradient(cr, 0.0, 0.0, w, h, st.grad_angle, st.grad_from, st.grad_to)
        let _ = g1("cairo_fill", cr)
    } else if (st.bg & 255) != 0 {
        solid(cr, 0.0, 0.0, w, h, radius, st.bg)
    }
}

fn draw_border(cr: i64, st: StyleBase, w: f64, h: f64, radius: f64) {
    let c = st.border_color
    if (c & 255) == 0 { return }
    let b = st.bdr_t
    if b == st.bdr_l && b == st.bdr_r && b == st.bdr_b {
        if b > 0.0 {
            rounded(cr, b * 0.5, b * 0.5, w - b, h - b, radius - b * 0.5)
            stroke(cr, c, b)
        }
        return
    }
    let _ = g1("cairo_save", cr)
    rounded(cr, 0.0, 0.0, w, h, radius)
    let _ = g1("cairo_clip", cr)
    solid(cr, 0.0, 0.0, w, b, 0.0, c)
    solid(cr, 0.0, h - st.bdr_b, w, st.bdr_b, 0.0, c)
    solid(cr, 0.0, 0.0, st.bdr_l, h, 0.0, c)
    solid(cr, w - st.bdr_r, 0.0, st.bdr_r, h, 0.0, c)
    let _ = g1("cairo_restore", cr)
}

fn draw_image(cr: i64, path: str, w: f64, h: f64) {
    if str.len(path) == 0 { return }
    let image = g2("gdk_pixbuf_new_from_file", __mem.ptr_of(path), 0)
    if image == 0 { return }
    let iw = g1("gdk_pixbuf_get_width", image) as f64
    let ih = g1("gdk_pixbuf_get_height", image) as f64
    if iw > 0.0 && ih > 0.0 {
        let _ = __mem.foreign_i64(gtk("cairo_scale"), cr, w / iw, h / ih)
        let _ = __mem.foreign_i64(gtk("gdk_cairo_set_source_pixbuf"), cr, image, 0.0, 0.0)
        let _ = g1("cairo_paint", cr)
    }
    g_unref(image)
}

fn editor_tag(tag: str) -> bool {
    str.eq(tag, "Input") || str.eq(tag, "TextInput") || str.eq(tag, "TextField") || str.eq(tag, "PasswordInput") || str.eq(tag, "TextArea")
}

fn password(node: PureUiNode, tag: str) -> bool {
    str.eq(tag, "PasswordInput") || str.eq(node.prop("type"), "password") || str.eq(node.prop("secure"), "true")
}

fn draw_control(cr: i64, win: NuiWindow, i: i64, st: StyleBase, w: f64, h: f64, r: f64,
                node: PureUiNode, tag: str) {
    let dark = grace_nui_window_is_dark(win)
    let off = if dark { 0x3f3f46ff } else { 0xd4d4d8ff }
    let accent = if (st.mask_hi & (1 << 4)) != 0 { st.color } else { 0x6366f1ff } // SB_COLOR
    if str.eq(tag, "Switch") || str.eq(tag, "Toggle") || str.eq(tag, "Checkbox") {
        let t = math.fmax(0.0, math.fmin(1.0, win.layout.toggle_at(i)))
        if str.eq(tag, "Checkbox") {
            rounded(cr, 0.75, 0.75, w - 1.5, h - 1.5, r)
            stroke(cr, 0x777780ff, 1.5)
            solid(cr, 0.0, 0.0, w, h, r, (accent & 0xffffff00) | ((t * 255.0) as i64))
            move_to(cr, w * 0.24, h * 0.52)
            line_to(cr, w * 0.44, h * 0.72)
            line_to(cr, w * 0.78, h * 0.30)
            stroke(cr, 0xffffff00 | ((t * 255.0) as i64), 2.2)
        } else {
            solid(cr, 0.0, 0.0, w, h, r, off)
            solid(cr, 0.0, 0.0, w, h, r, (accent & 0xffffff00) | ((t * 255.0) as i64))
            solid(cr, 3.0 + (w - h) * t, 3.0, h - 6.0, h - 6.0, h * 0.5, 0xffffffff)
        }
    } else {
        let lo = node.prop_f64("min", 0.0)
        let hi = node.prop_f64("max", 1.0)
        let val = node.prop_f64("value", lo)
        let t = if hi > lo { math.fmin(1.0, math.fmax(0.0, (val - lo) / (hi - lo))) } else { 0.0 }
        if str.eq(tag, "Slider") {
            let length = math.fmax(1.0, w - 16.0)
            solid(cr, 8.0, h * 0.5 - 3.0, length, 6.0, 3.0, off)
            solid(cr, 8.0, h * 0.5 - 3.0, length * t, 6.0, 3.0, accent)
            let cx = 8.0 + length * t
            arc(cr, cx, h * 0.5, 7.0, 0.0, 2.0 * math.PI)
            fill(cr, 0xffffffff)
            arc(cr, cx, h * 0.5, 7.0, 0.0, 2.0 * math.PI)
            stroke(cr, accent, 1.5)
        } else {
            solid(cr, 0.0, 0.0, w * t, h, r, accent)
        }
    }
}

fn draw_contents(cr: i64, win: NuiWindow, i: i64, st: StyleBase, w: f64, h: f64, r: f64, offline: bool) {
    let node = win.layout.node_at(i)
    let tag = node.tag()
    if str.eq(tag, "Switch") || str.eq(tag, "Toggle") || str.eq(tag, "Checkbox") ||
       str.eq(tag, "Slider") || str.eq(tag, "Progress") {
        draw_control(cr, win, i, st, w, h, r, node, tag)
    } else if str.eq(tag, "Image") || str.eq(tag, "Canvas") {
        let _ = g1("cairo_save", cr)
        rounded(cr, 0.0, 0.0, w, h, r)
        let _ = g1("cairo_clip", cr)
        if str.eq(tag, "Canvas") { draw_canvas(cr, win, node) }
        else {
            let path = node.prop("src")
            draw_image(cr, path, w, h)
        }
        let _ = g1("cairo_restore", cr)
    } else if str.eq(tag, "WebView") {
        if offline || !host_has_webview() {
            let msg = if offline { "WebView requires a desktop session" } else { "Install WebKitGTK 6.0 to display this view" }
            draw_text(cr, msg, 12.0, 0.0, w - 24.0, h, 14.0, 500, false, 1, false, 0.0, 0.0, st.color)
        }
    } else if editor_tag(tag) {
        if offline {
            let value = node.prop("value")
            let text = if str.len(value) == 0 { node.prop("placeholder") }
                       else if password(node, tag) { str.repeat("•", str.len(value)) }
                       else { value }
            draw_text(cr, text, st.pad_l, 0.0, w - st.pad_l - st.pad_r, h,
                      st.font_size, st.font_weight, st.font_mono != 0, 0, true, st.letter_spacing, 0.0, st.color)
        }
    } else if i + 1 >= win.layout.node_count() || win.layout.parent_at(i + 1) != i {
        if node.child_count() == 0 && !str.eq(tag, "#text") && !node.has_prop("text") { return }
        let text = if node.has_prop("text") { node.prop("text") } else { node.text() }
        var align = st.text_align
        if (st.mask_hi & (1 << 15)) == 0 && (str.eq(tag, "Button") || str.eq(tag, "Link") ||
            str.eq(tag, "Pill") || str.eq(tag, "Badge")) {
            if st.justify <= 2 { align = st.justify }
        }
        draw_text(cr, text, st.pad_l + st.bdr_l, st.pad_t + st.bdr_t,
                  math.fmax(1.0, w - st.pad_l - st.pad_r - st.bdr_l - st.bdr_r),
                  h - st.pad_t - st.pad_b - st.bdr_t - st.bdr_b, st.font_size, st.font_weight, st.font_mono != 0,
                  align, st.truncate != 0, st.letter_spacing,
                  if st.line_height > 0.0 { st.line_height } else { 1.2 }, st.color)
    }
}

fn draw_scrollbars(cr: i64, layout: PureLayout, i: i64, w: f64, h: f64) {
    let dx = layout.extent_x_at(i)
    let dy = layout.extent_y_at(i)
    if dy > 0.0 && h > 12.0 {
        let thumb = math.fmin(h - 4.0, math.fmax(20.0, h * h / (h + dy)))
        let y = (h - 4.0 - thumb) * layout.scroll_y_at(i) / dy
        solid(cr, w - 6.0, y + 2.0, 4.0, thumb, 2.0, 0x85858b99)
    }
    if dx > 0.0 && w > 12.0 {
        let thumb = math.fmin(w - 4.0, math.fmax(20.0, w * w / (w + dx)))
        let x = (w - 4.0 - thumb) * layout.scroll_x_at(i) / dx
        solid(cr, x + 2.0, h - 6.0, thumb, 4.0, 2.0, 0x85858b99)
    }
}

// Layout boxes are in preorder with absolute positions (including scroll).
// Return the next sibling so each normal subtree needs just one traversal.
// Positive z-index subtrees have their own drawing area above native controls.
fn draw_branch(cr: i64, win: NuiWindow, i: i64, layer: i64, above: bool) -> i64 {
    let layout = win.layout
    let st = layout.style_at(i)
    let front = above || st.z_index > 0
    let w = layout.w_at(i)
    let h = layout.h_at(i)
    var j = i + 1
    if st.hidden != 0 || st.opacity <= 0.0 || st.scale == 0.0 || (layer == 0 && front) {
        while j < layout.node_count() && layout.parent_at(j) >= i { j += 1 }
        return j
    }
    let p = layout.parent_at(i)
    let x = layout.x_at(i) - (if p < 0 { 0.0 } else { layout.x_at(p) })
    let y = layout.y_at(i) - (if p < 0 { 0.0 } else { layout.y_at(p) })
    let _ = g1("cairo_save", cr)
    translate(cr, x + st.translate_x, y + st.translate_y)
    if st.scale != 1.0 || st.rotate_deg != 0.0 {
        translate(cr, w * 0.5, h * 0.5)
        let _ = __mem.foreign_i64(gtk("cairo_rotate"), cr, st.rotate_deg * (math.PI / 180.0))
        let _ = __mem.foreign_i64(gtk("cairo_scale"), cr, st.scale, st.scale)
        translate(cr, -w * 0.5, -h * 0.5)
    }
    if st.opacity < 1.0 { let _ = g1("cairo_push_group", cr) }
    let r = if st.radius_full != 0 { math.fmin(w, h) * 0.5 } else { st.radius }
    let visible = w > 0.0 && h > 0.0 && (layer != 1 || front)
    if visible {
        draw_background(cr, st, w, h, r)
        draw_contents(cr, win, i, st, w, h, r, layer < 0)
    }
    if st.overflow_mode != 0 {
        rounded(cr, 0.0, 0.0, w, h, r)
        let _ = g1("cairo_clip", cr)
    }
    while j < layout.node_count() && layout.parent_at(j) == i {
        j = draw_branch(cr, win, j, layer, front)
    }
    if visible {
        if layout.scrollable(i) { draw_scrollbars(cr, layout, i, w, h) }
        draw_border(cr, st, w, h, r)
    }
    if st.opacity < 1.0 {
        let _ = g1("cairo_pop_group_to_source", cr)
        let _ = __mem.foreign_i64(gtk("cairo_paint_with_alpha"), cr, st.opacity)
    }
    let _ = g1("cairo_restore", cr)
    j
}

fn gtk_paint(cr: i64, win: NuiWindow, layer: i64) {
    if layer != 1 {
        source(cr, if grace_nui_window_is_dark(win) { 0x18181bff } else { 0xffffffff })
        let _ = g1("cairo_paint", cr)
    }
    if win.layout.node_count() > 0 { let _ = draw_branch(cr, win, 0, layer, false) }
}

fn gtk_draw(area: i64, cr: i64, width: i64, height: i64, host: GtkWindow) {
    gtk_paint(cr, host.win, if area == host.foreground { 1 } else { 0 })
}

// Controls carry a stable id (or unkeyed position), never a borrowed node.
// Suppress changed signals caused by applying model values to the editor.
fn gtk_remember(mut c: GtkControl, value: str) {
    if str.len(c.value) != 0 { __rt.str_free(c.value) }
    c.value = if str.len(value) == 0 { "" } else { str.slice(value, 0, str.len(value)) }
}

fn gtk_changed(object: i64, mut c: GtkControl) {
    if c.syncing || c.win.closed || c.index < 0 { return }
    var p: i64 = 0
    if c.buffer != 0 {
        let start = __mem.stack_alloc(128)
        let end = __mem.stack_alloc(128)
        let _ = g3("gtk_text_buffer_get_bounds", object, start, end)
        p = __mem.foreign_i64(gtk("gtk_text_buffer_get_text"), object, start, end, 1)
    } else {
        p = g1("gtk_editable_get_text", object)
    }
    if p != 0 {
        gtk_remember(mut c, __mem.str_from_ptr(p))
        if c.buffer != 0 { let _ = g1("g_free", p) }
        let _ = nui_type_into_at(mut c.win, c.index, c.value)
    }
}

fn gtk_submit(entry: i64, mut c: GtkControl) {
    if c.index >= 0 && !c.win.closed { let _ = nui_submit_at(mut c.win, c.index) }
}

fn gtk_focus(controller: i64, mut c: GtkControl) {
    c.focused = true
    if !c.syncing && !c.win.closed && c.index >= 0 && c.index != c.win.layout.focus_index() {
        grace_nui_window_set_focus(mut c.win, c.id)
    }
}

fn gtk_message(manager: i64, js: i64, mut c: GtkControl) {
    if js == 0 || c.index < 0 || c.win.closed { return }
    let message = g_take(__mem.foreign_i64(wk("jsc_value_to_string"), js))
    let _ = nui_webview_msg_at(mut c.win, c.index, message)
}

fn gtk_webview(mut c: GtkControl) {
    c.widget = __mem.foreign_i64(wk("webkit_web_view_new"))
    if c.widget == 0 { return }
    let manager = __mem.foreign_i64(wk("webkit_web_view_get_user_content_manager"), c.widget)
    if manager == 0 { return }
    c.manager = manager
    g_connect(manager, "script-message-received::grace", __mem.addr_of(gtk_message), __mem.ptr_of(c))
    let _ = __mem.foreign_i64(wk("webkit_user_content_manager_register_script_message_handler"),
                             manager, __mem.ptr_of("grace"), 0)
    let shim = "window.grace={postMessage:function(m){window.webkit.messageHandlers.grace.postMessage(String(m));}};"
    let script = __mem.foreign_i64(wk("webkit_user_script_new"), __mem.ptr_of(shim), 0, 0, 0, 0)
    if script != 0 {
        let _ = __mem.foreign_i64(wk("webkit_user_content_manager_add_script"), manager, script)
        let _ = __mem.foreign_i64(wk("webkit_user_script_unref"), script)
    }
}

fn gtk_web_command(view: i64, cmd: str, x: str, y: str) {
    if view == 0 || webkit_lib == 0 { return }
    if str.eq(cmd, "load_url") {
        let _ = __mem.foreign_i64(wk("webkit_web_view_load_uri"), view, __mem.ptr_of(x))
    } else if str.eq(cmd, "load_html") {
        let base = if str.len(y) > 0 { y } else { "https://grace.local/" }
        let _ = __mem.foreign_i64(wk("webkit_web_view_load_html"), view, __mem.ptr_of(x), __mem.ptr_of(base))
    } else if str.eq(cmd, "eval_js") {
        let _ = __mem.foreign_i64(wk("webkit_web_view_evaluate_javascript"), view, __mem.ptr_of(x), -1, 0, 0, 0, 0, 0)
    } else if str.eq(cmd, "go_back") { let _ = __mem.foreign_i64(wk("webkit_web_view_go_back"), view) }
    else if str.eq(cmd, "go_forward") { let _ = __mem.foreign_i64(wk("webkit_web_view_go_forward"), view) }
    else if str.eq(cmd, "reload") { let _ = __mem.foreign_i64(wk("webkit_web_view_reload"), view) }
}

pub fn host_webview_cmd(mut win: NuiWindow, id: str, cmd: str, x: str, y: str) {
    let host = gtk_host(win)
    if __mem.ptr_of(host) == 0 { return }
    var c = host.controls
    while __mem.ptr_of(c) != 0 {
        if str.eq(c.tag, "WebView") && str.eq(c.id, id) {
            if str.eq(cmd, "load_html") || str.eq(cmd, "load_url") { gtk_remember(mut c, x) }
            gtk_web_command(c.widget, cmd, x, y)
            return
        }
        c = c.next
    }
}

fn gtk_make_control(mut host: GtkWindow, tag: str, id: str, i: i64) -> GtkControl of(host) {
    var c: GtkControl = grace_calloc(1, sizeof(GtkControl)) as GtkControl
    c.next = host.controls
    c.win = host.win
    c.id = str.slice(id, 0, str.len(id))
    c.tag = str.slice(tag, 0, str.len(tag))
    c.index = i
    c.value = ""
    let data = __mem.ptr_of(c)
    if str.eq(tag, "WebView") {
        gtk_webview(mut c)
    } else if str.eq(tag, "TextArea") {
        c.widget = g0("gtk_scrolled_window_new")
        c.editor = g0("gtk_text_view_new")
        let _ = g2("gtk_text_view_set_wrap_mode", c.editor, 3)
        let _ = g2("gtk_scrolled_window_set_child", c.widget, c.editor)
        c.buffer = g1("gtk_text_view_get_buffer", c.editor)
        g_connect(c.buffer, "changed", __mem.addr_of(gtk_changed), data)
    } else {
        c.widget = g0("gtk_entry_new")
        c.editor = c.widget
        let _ = g2("gtk_entry_set_has_frame", c.widget, 0)
        g_connect(c.editor, "changed", __mem.addr_of(gtk_changed), data)
        g_connect(c.editor, "activate", __mem.addr_of(gtk_submit), data)
    }
    if c.widget != 0 {
        if c.editor != 0 {
            let _ = g2("gtk_widget_add_css_class", c.editor, __mem.ptr_of("grace-input"))
            c.focus = g0("gtk_event_controller_focus_new")
            g_connect(c.focus, "enter", __mem.addr_of(gtk_focus), data)
            let _ = g2("gtk_widget_add_controller", c.editor, c.focus)
        }
        host.controls = c
        // Allocate the native child at full size inside a clipped viewport.
        // A partially scrolled editor must not cover a sticky header.
        c.frame = g0("gtk_overlay_new")
        let _ = g2("gtk_widget_set_overflow", c.frame, 1)
        g_connect(c.frame, "get-child-position", __mem.addr_of(gtk_child_position), data)
        let _ = g2("gtk_overlay_add_overlay", c.frame, c.widget)
        let _ = g2("gtk_overlay_add_overlay", host.overlay, c.frame)
        let _ = g3("gtk_overlay_set_clip_overlay", host.overlay, c.frame, 1)
    }
    c
}

fn gtk_remove_control(host: GtkWindow, c: GtkControl) {
    let data = __mem.ptr_of(c)
    g_disconnect(c.editor, data)
    g_disconnect(c.buffer, data)
    g_disconnect(c.manager, data)
    g_disconnect(c.focus, data)
    if c.frame != 0 {
        g_disconnect(c.frame, data)
        let _ = g2("gtk_overlay_remove_overlay", host.overlay, c.frame)
    }
    __rt.str_free(c.id)
    __rt.str_free(c.tag)
    if str.len(c.value) != 0 { __rt.str_free(c.value) }
    grace_free(data)
}

fn gtk_update_control(mut c: GtkControl, node: PureUiNode) {
    if c.editor == 0 {
        let html = node.prop("html")
        let url = node.prop("url")
        let content = if str.len(html) > 0 { html } else { url }
        if !str.eq(c.value, content) {
            gtk_remember(mut c, content)
            if str.len(html) > 0 { gtk_web_command(c.widget, "load_html", html, node.prop("base_url")) }
            else { gtk_web_command(c.widget, "load_url", if str.len(url) > 0 { url } else { "about:blank" }, "") }
        }
        return
    }
    c.syncing = true
    if c.buffer == 0 {
        let placeholder = node.prop("placeholder")
        let _ = g2("gtk_entry_set_placeholder_text", c.editor, __mem.ptr_of(placeholder))
        let _ = g2("gtk_entry_set_visibility", c.editor, if password(node, c.tag) { 0 } else { 1 })
    }
    if node.has_prop("value") {
        let value = node.prop("value")
        if !str.eq(c.value, value) {
            gtk_remember(mut c, value)
            if c.buffer != 0 { let _ = g3("gtk_text_buffer_set_text", c.buffer, __mem.ptr_of(value), -1) }
            else { let _ = g2("gtk_editable_set_text", c.editor, __mem.ptr_of(value)) }
        }
    }
    let dark = grace_nui_window_is_dark(c.win)
    let css = if dark { "gtk_widget_add_css_class" } else { "gtk_widget_remove_css_class" }
    let _ = g2(css, c.editor, __mem.ptr_of("grace-dark"))
    c.syncing = false
}

// get-child-position takes a GdkRectangle of four C ints. Overlay children
// do not contribute their intrinsic minimum size to the window's requisition.
fn gtk_child_position(overlay: i64, child: i64, rect: i64, c: GtkControl) -> i64 {
    __mem.store_u32(rect, 0, c.child_x)
    __mem.store_u32(rect, 4, c.child_y)
    __mem.store_u32(rect, 8, c.child_w)
    __mem.store_u32(rect, 12, c.child_h)
    1
}

fn gtk_position(overlay: i64, child: i64, rect: i64, host: GtkWindow) -> i64 {
    var c = host.controls
    while __mem.ptr_of(c) != 0 {
        if c.frame == child {
            __mem.store_u32(rect, 0, c.x)
            __mem.store_u32(rect, 4, c.y)
            __mem.store_u32(rect, 8, c.width)
            __mem.store_u32(rect, 12, c.height)
            return 1
        }
        c = c.next
    }
    0
}

fn gtk_place(mut c: GtkControl, layout: PureLayout) {
    let i = c.index
    let st = layout.style_at(i)
    let left = if c.editor == 0 { 0.0 } else { st.pad_l }
    let top = if c.editor == 0 { 0.0 } else { st.pad_t }
    let right = if c.editor == 0 { 0.0 } else { st.pad_r }
    let bottom = if c.editor == 0 { 0.0 } else { st.pad_b }
    var x = layout.x_at(i) + left + st.translate_x
    var y = layout.y_at(i) + top + st.translate_y
    let w = layout.w_at(i) - left - right
    let h = layout.h_at(i) - top - bottom
    var opacity = st.opacity
    var x0 = 0.0
    var y0 = 0.0
    var x1 = w
    var y1 = h
    var p = layout.parent_at(i)
    while p >= 0 {
        let parent = layout.style_at(p)
        if parent.overflow_mode != 0 {
            x0 = math.fmax(x0, layout.x_at(p) - x)
            y0 = math.fmax(y0, layout.y_at(p) - y)
            x1 = math.fmin(x1, layout.x_at(p) + layout.w_at(p) - x)
            y1 = math.fmin(y1, layout.y_at(p) + layout.h_at(p) - y)
        }
        x += parent.translate_x
        y += parent.translate_y
        opacity *= parent.opacity
        p = layout.parent_at(p)
    }
    c.x = math.round(x + x0) as i64
    c.y = math.round(y + y0) as i64
    c.width = math.max(1, math.round(x1 - x0) as i64)
    c.height = math.max(1, math.round(y1 - y0) as i64)
    c.child_x = math.round(-x0) as i64
    c.child_y = math.round(-y0) as i64
    c.child_w = math.max(1, math.round(w) as i64)
    c.child_h = math.max(1, math.round(h) as i64)
    let visible = x1 > x0 && y1 > y0 && opacity > 0.0
    let _ = __mem.foreign_i64(gtk("gtk_widget_set_opacity"), c.frame, math.fmin(1.0, math.fmax(0.0, opacity)))
    let _ = g2("gtk_widget_set_visible", c.frame, if visible { 1 } else { 0 })
    let _ = g1("gtk_widget_queue_allocate", c.frame)
    // GtkEntry selects all on focus. Re-grabbing it after each on_change
    // would replace the whole value on the next keystroke.
    let focused = visible && c.editor != 0 && layout.focused_at(i)
    if focused && !c.focused {
        let _ = g1("gtk_widget_grab_focus", c.editor)
    }
    c.focused = focused
}

fn gtk_sync_controls(mut host: GtkWindow) {
    let layout = host.win.layout
    var old = host.controls
    while __mem.ptr_of(old) != 0 {
        old.index = -1 - old.index
        old = old.next
    }
    var front = false
    var added = false
    for i in 0..layout.node_count() {
        let node = layout.node_at(i)
        let tag = node.tag()
        if layout.style_at(i).z_index > 0 { front = true }
        if !editor_tag(tag) && !(str.eq(tag, "WebView") && host_has_webview()) { continue }
        let id = node.id()
        var c = host.controls
        while __mem.ptr_of(c) != 0 {
            if c.index < 0 && str.eq(c.tag, tag) && str.eq(c.id, id) && (str.len(id) != 0 || c.index == -1 - i) { break }
            c = c.next
        }
        if __mem.ptr_of(c) == 0 {
            c = gtk_make_control(mut host, tag, id, i)
            added = true
        }
        if c.widget == 0 { gtk_remove_control(host, c); continue }
        c.index = i
        gtk_update_control(mut c, node)
        gtk_place(mut c, layout)
    }
    var prev: GtkControl = 0 as GtkControl
    var current = host.controls
    while __mem.ptr_of(current) != 0 {
        let next = current.next
        if current.index < 0 {
            if __mem.ptr_of(prev) == 0 { host.controls = current.next }
            else { prev.next = current.next }
            gtk_remove_control(host, current)
        } else { prev = current }
        current = next
    }
    if added || !front {
        if host.foreground != 0 {
            let _ = g2("gtk_overlay_remove_overlay", host.overlay, host.foreground)
            host.foreground = 0
        }
    }
    if front && host.foreground == 0 {
        host.foreground = g0("gtk_drawing_area_new")
        let _ = g2("gtk_widget_set_can_target", host.foreground, 0)
        let _ = __mem.foreign_i64(gtk("gtk_drawing_area_set_draw_func"), host.foreground, __mem.addr_of(gtk_draw), __mem.ptr_of(host), 0)
        let _ = g2("gtk_overlay_add_overlay", host.overlay, host.foreground)
    }
    if __mem.ptr_of(host.controls) != 0 { let _ = g1("gtk_widget_queue_allocate", host.overlay) }
}

// GTK signal callbacks use the platform C ABI. The last argument is the
// stable Grace handle supplied to g_signal_connect_data.
fn gtk_motion(controller: i64, x: f64, y: f64, mut host: GtkWindow) {
    host.mouse_x = x
    host.mouse_y = y
    grace_nui_window_hover_at(mut host.win, x, y)
    let i = host.win.layout.hover_index()
    let pointer = i >= 0 && host.win.layout.style_at(i).cursor_pointer != 0
    let cursor = if pointer { "pointer" } else { "default" }
    let _ = g2("gtk_widget_set_cursor_from_name", host.area, __mem.ptr_of(cursor))
}

fn gtk_leave(controller: i64, mut host: GtkWindow) {
    if host.win.layout.pressed_index() < 0 {
        grace_nui_window_hover_at(mut host.win, -1000000.0, -1000000.0)
    }
}

fn gtk_press(gesture: i64, clicks: i64, x: f64, y: f64, mut host: GtkWindow) {
    let _ = g1("gtk_widget_grab_focus", host.area)
    nui_pointer_down(mut host.win, x, y)
}

fn gtk_release(gesture: i64, clicks: i64, x: f64, y: f64, mut host: GtkWindow) {
    let _ = nui_pointer_up(mut host.win, x, y)
}

fn gtk_scroll(controller: i64, dx: f64, dy: f64, mut host: GtkWindow) -> i64 {
    var unit = 36.0
    if gtk("gtk_event_controller_scroll_get_unit") != 0 &&
       g1("gtk_event_controller_scroll_get_unit", controller) == 1 { unit = 1.0 }
    grace_nui_window_scroll_at(mut host.win, host.mouse_x, host.mouse_y, dx * unit, dy * unit)
    1
}

fn gtk_key_name(name: str) -> ref str of(name) {
    if str.eq(name, "Return") || str.eq(name, "KP_Enter") { return "Enter" }
    if str.eq(name, "Up") { return "ArrowUp" }
    if str.eq(name, "Down") { return "ArrowDown" }
    if str.eq(name, "Left") { return "ArrowLeft" }
    if str.eq(name, "Right") { return "ArrowRight" }
    if str.eq(name, "ISO_Left_Tab") { return "Tab" }
    if str.eq(name, "space") { return " " }
    name
}

fn gtk_key(mut win: NuiWindow, keyval: i64, state: i64, down: bool) {
    let raw = g1("gdk_keyval_name", keyval)
    if raw == 0 { return }
    let name = gtk_key_name(__mem.str_from_ptr(raw))
    var mods = state & 1
    if (state & 4) != 0 { mods |= 2 }
    if (state & 8) != 0 { mods |= 4 }
    if (state & 0x14000000) != 0 { mods |= 8 }
    let unicode = g1("gdk_keyval_to_unicode", keyval)
    if unicode >= 32 && unicode != 127 {
        let buf = __mem.stack_alloc(8)
        __mem.store_i64(buf, 0, 0)
        let _ = g2("g_unichar_to_utf8", unicode, buf)
        nui_dispatch_key(mut win, name, __mem.str_from_ptr(buf), mods, down)
    } else { nui_dispatch_key(mut win, name, "", mods, down) }
}

fn gtk_key_down(controller: i64, key: i64, code: i64, state: i64, mut host: GtkWindow) -> i64 {
    gtk_key(mut host.win, key, state, true)
    0
}

fn gtk_key_up(controller: i64, key: i64, code: i64, state: i64, mut host: GtkWindow) {
    gtk_key(mut host.win, key, state, false)
}

fn gtk_close(window: i64, mut host: GtkWindow) -> i64 {
    grace_nui_window_close(mut host.win)
    // Defer destruction until the dispatch which closed the window returns.
    1
}

fn gtk_resize(area: i64, width: i64, height: i64, mut host: GtkWindow) {
    var w = width & 0xffffffff
    var h = height & 0xffffffff
    if w == 0 || h == 0 || host.win.closed { return }
    host.width = w
    host.height = h
    if host.win.max_width > 0 { w = math.min(w, host.win.max_width) }
    if host.win.max_height > 0 { h = math.min(h, host.win.max_height) }
    if w != host.win.width || h != host.win.height {
        grace_nui_window_set_size(mut host.win, w, h)
    }
}

fn gtk_scale(widget: i64, property: i64, mut host: GtkWindow) {
    let surface = g1("gtk_native_get_surface", host.window)
    if surface != 0 && gtk("gdk_surface_get_scale") != 0 {
        host.win.scale = __mem.foreign_f64(gtk("gdk_surface_get_scale"), surface)
    } else {
        host.win.scale = g1("gtk_widget_get_scale_factor", widget) as f64
    }
}

fn gtk_bind(host: GtkWindow) {
    let data = __mem.ptr_of(host)
    let motion = g0("gtk_event_controller_motion_new")
    g_connect(motion, "motion", __mem.addr_of(gtk_motion), data)
    g_connect(motion, "leave", __mem.addr_of(gtk_leave), data)
    let _ = g2("gtk_widget_add_controller", host.overlay, motion)
    let click = g0("gtk_gesture_click_new")
    g_connect(click, "pressed", __mem.addr_of(gtk_press), data)
    g_connect(click, "released", __mem.addr_of(gtk_release), data)
    let _ = g2("gtk_widget_add_controller", host.area, click)
    let scroll = g1("gtk_event_controller_scroll_new", 3)
    g_connect(scroll, "scroll", __mem.addr_of(gtk_scroll), data)
    let _ = g2("gtk_widget_add_controller", host.overlay, scroll)
    let keys = g0("gtk_event_controller_key_new")
    // Capture shortcuts first, then let the focused GtkEditable or WebView
    // process the key normally (including its IM context and text selection).
    let _ = g2("gtk_event_controller_set_propagation_phase", keys, 1)
    g_connect(keys, "key-pressed", __mem.addr_of(gtk_key_down), data)
    g_connect(keys, "key-released", __mem.addr_of(gtk_key_up), data)
    let _ = g2("gtk_widget_add_controller", host.overlay, keys)
    g_connect(host.window, "close-request", __mem.addr_of(gtk_close), data)
    g_connect(host.overlay, "get-child-position", __mem.addr_of(gtk_position), data)
    g_connect(host.area, "resize", __mem.addr_of(gtk_resize), data)
    g_connect(host.area, "notify::scale-factor", __mem.addr_of(gtk_scale), data)
    let _ = __mem.foreign_i64(gtk("gtk_drawing_area_set_draw_func"), host.area, __mem.addr_of(gtk_draw), data, 0)
}

fn gtk_refresh(mut host: GtkWindow) {
    let win = host.win
    if host.revision == win.paint_revision { return }
    let initial = host.revision < 0
    host.revision = win.paint_revision
    if initial || !str.eq(host.title, win.title) {
        host.title = win.title
        let _ = g2("gtk_window_set_title", host.window, __mem.ptr_of(win.title))
    }
    if initial || host.resizable != win.resizable {
        host.resizable = win.resizable
        let _ = g2("gtk_window_set_resizable", host.window, if win.resizable { 1 } else { 0 })
    }
    let decorated = win.decorated && !str.eq(win.titlebar_style, "hidden")
    if initial || host.decorated != decorated {
        host.decorated = decorated
        let _ = g2("gtk_window_set_decorated", host.window, if decorated { 1 } else { 0 })
    }
    if host.min_w != win.min_width || host.min_h != win.min_height {
        host.min_w = win.min_width
        host.min_h = win.min_height
        let _ = g3("gtk_widget_set_size_request", host.overlay, math.max(-1, host.min_w), math.max(-1, host.min_h))
    }
    if host.width != win.width || host.height != win.height {
        host.width = win.width
        host.height = win.height
        let _ = g3("gtk_window_set_default_size", host.window, win.width, win.height)
    }
    gtk_sync_controls(mut host)
    let _ = g1("gtk_widget_queue_draw", host.area)
    if host.foreground != 0 { let _ = g1("gtk_widget_queue_draw", host.foreground) }
}

fn gtk_present(mut win: NuiWindow) {
    var host = GtkWindow {
        next: gtk_windows, win: (__mem.ptr_of(win) as NuiWindow), controls: 0 as GtkControl,
        window: g0("gtk_window_new"), overlay: g0("gtk_overlay_new"), area: g0("gtk_drawing_area_new"), foreground: 0,
        title: "", width: 0, height: 0, min_w: 0, min_h: 0, decorated: false, resizable: false,
        mouse_x: (win.width as f64) * 0.5, mouse_y: (win.height as f64) * 0.5, revision: -1,
    }
    gtk_windows = host
    let _ = g2("gtk_widget_set_focusable", host.area, 1)
    let _ = g2("gtk_overlay_set_child", host.overlay, host.area)
    let _ = g2("gtk_window_set_child", host.window, host.overlay)
    gtk_bind(host)
    gtk_refresh(mut host)
    let _ = g1("gtk_window_present", host.window)
    gtk_scale(host.area, 0, mut host)
}

fn gtk_sync_windows(mut a: NuiApp) -> bool {
    var w = a.first
    while __mem.ptr_of(w) != 0 && !a.quit {
        if !w.closed && !w.headless {
            var host = gtk_host(w)
            if __mem.ptr_of(host) == 0 { gtk_present(mut w) }
            else { gtk_refresh(mut host) }
        }
        w = w.next
    }
    var prev: GtkWindow = 0 as GtkWindow
    var current = gtk_windows
    while __mem.ptr_of(current) != 0 {
        if a.quit || current.win.closed || current.win.headless {
            if __mem.ptr_of(prev) == 0 { gtk_windows = current.next }
            else { prev.next = current.next }
            while __mem.ptr_of(current.controls) != 0 {
                let old = current.controls
                current.controls = old.next
                gtk_remove_control(current, old)
            }
            let _ = g1("gtk_window_destroy", current.window)
        } else { prev = current }
        current = current.next
    }
    __mem.ptr_of(gtk_windows) != 0
}

fn gtk_style() -> i64 {
    let css = ".grace-input, .grace-input text, .grace-input:focus-within { background:transparent; border:none; outline:none; box-shadow:none; padding:0; min-height:0; color:#18181b; caret-color:#4f46e5; } .grace-input.grace-dark, .grace-input.grace-dark text { color:#f4f4f5; caret-color:#818cf8; }"
    let provider = g0("gtk_css_provider_new")
    let _ = g3("gtk_css_provider_load_from_data", provider, __mem.ptr_of(css), -1)
    let _ = g3("gtk_style_context_add_provider_for_display", gtk_display, provider, 600)
    provider
}

fn gtk_dark(settings: i64) -> bool {
    let value = __mem.stack_alloc(24)
    __mem.memset(value, 0, 24)
    if gtk("gtk_interface_color_scheme_get_type") != 0 {
        let _ = g3("g_object_get_property", settings, __mem.ptr_of("gtk-interface-color-scheme"), value)
        let scheme = g1("g_value_get_enum", value)
        let _ = g1("g_value_unset", value)
        if scheme == 2 || scheme == 3 { return scheme == 2 }
    }
    let _ = g3("g_object_get_property", settings, __mem.ptr_of("gtk-application-prefer-dark-theme"), value)
    let prefer = g1("g_value_get_boolean", value)
    let _ = g1("g_value_unset", value)
    prefer != 0 || str.contains(sys.env("GTK_THEME"), "dark")
}

fn gtk_theme_changed(settings: i64, property: i64, mut a: NuiApp) {
    let dark = gtk_dark(settings)
    if a.dark != dark {
        a.dark = dark
        var w = a.first
        while __mem.ptr_of(w) != 0 {
            w.dirty = true
            w = w.next
        }
    }
}

fn gtk_wake(data: i64) -> i64 { 1 }

pub fn host_run(mut a: NuiApp) -> i64 {
    if a.quit || __mem.ptr_of(gtk_windows) != 0 { return 0 }
    var first = a.first
    while __mem.ptr_of(first) != 0 && (first.headless || first.closed) { first = first.next }
    if __mem.ptr_of(first) == 0 { return 0 }
    if !gtk_ready() {
        let _ = grace_nui_app_run_frames(mut a, 0, 0)
        return 0
    }
    if !gtk_named {
        let _ = g1("g_set_application_name", __mem.ptr_of(a.name))
        gtk_named = true
    }
    if gtk_install_measure() {
        var w = a.first
        while __mem.ptr_of(w) != 0 {
            if w.renders > 0 { nui_layout(mut w, false) }
            w = w.next
        }
    }
    let provider = gtk_style()
    let settings = g0("gtk_settings_get_default")
    gtk_theme_changed(settings, 0, mut a)
    let connection = __mem.foreign_i64(gtk("g_signal_connect_data"), settings, __mem.ptr_of("notify"),
                                    __mem.addr_of(gtk_theme_changed), __mem.ptr_of(a), 0, 0)
    nui_frame(mut a, 0)
    var active = gtk_sync_windows(mut a)
    // One monotonic clock for all windows, including occluded ones. The
    // timeout only wakes the outer loop, never ticks the app recursively
    // while a synchronous dialog/clipboard operation is dispatching signals.
    let timer = g3("g_timeout_add", 16, __mem.addr_of(gtk_wake), 0)
    var last = g0("g_get_monotonic_time")
    while active {
        let _ = g2("g_main_context_iteration", 0, 1)
        let now = g0("g_get_monotonic_time")
        let ms = (now - last) / 1000
        if ms >= 16 || a.quit {
            last += ms * 1000
            if !a.quit { nui_frame(mut a, ms) }
            active = gtk_sync_windows(mut a)
        }
    }
    let _ = g1("g_source_remove", timer)
    let _ = g2("g_signal_handler_disconnect", settings, connection)
    let _ = g2("gtk_style_context_remove_provider_for_display", gtk_display, provider)
    g_unref(provider)
    0
}

// Capture the composed GTK scene, including real child widgets. A window
// which has not yet been mapped can still render its retained layout to PNG.
fn gtk_capture(host: GtkWindow, path: str) -> bool {
    let widget = host.overlay
    let width = g1("gtk_widget_get_width", widget)
    let height = g1("gtk_widget_get_height", widget)
    if width <= 0 || height <= 0 { return false }
    let renderer = g1("gtk_native_get_renderer", host.window)
    if renderer == 0 { return false }
    let paintable = g1("gtk_widget_paintable_new", widget)
    let snapshot = g0("gtk_snapshot_new")
    let _ = __mem.foreign_i64(gtk("gdk_paintable_snapshot"), paintable, snapshot, width as f64, height as f64)
    g_unref(paintable)
    let node = g1("gtk_snapshot_free_to_node", snapshot)
    if node == 0 { return false }
    let texture = g3("gsk_renderer_render_texture", renderer, node, 0)
    let _ = g1("gsk_render_node_unref", node)
    if texture == 0 { return false }
    let saved = g2("gdk_texture_save_to_png", texture, __mem.ptr_of(path))
    g_unref(texture)
    (saved & 0xffffffff) != 0
}

pub fn host_screenshot(mut win: NuiWindow, path: str) -> bool {
    if str.len(path) == 0 || win.closed || win.width <= 0 || win.height <= 0 || !gtk_load() { return false }
    let host = gtk_host(win)
    if __mem.ptr_of(host) != 0 && gtk_capture(host, path) { return true }
    if gtk_install_measure() && win.renders > 0 { nui_layout(mut win, false) }
    nui_step(mut win, 0)
    let surface = g3("cairo_image_surface_create", 0, win.width, win.height)
    let cr = g1("cairo_create", surface)
    gtk_paint(cr, win, -1)
    let _ = g1("cairo_destroy", cr)
    let status = g2("cairo_surface_write_to_png", surface, __mem.ptr_of(path))
    let _ = g1("cairo_surface_destroy", surface)
    (status & 0xffffffff) == 0
}
