//! macOS desktop host. The executable imports only libSystem. Load
//! AppKit lazily so command-line, server and headless programs still work.
//!
//! On arm64 a CGPoint, CGSize or CGRect argument is a homogeneous aggregate
//! of two or four doubles. Keep those arguments in d0..d7, independent of
//! the object, selector and integer arguments in x0..x7. For struct results
//! use Foundation's NSValue boxing instead of assuming a scalar return ABI.

use std.math
use std.str
use std.time
use std.ui_pure.{StyleBase, ui_set_text_measure, ui_has_text_measure}
use std.collections.{StrMap}
use std.web_pure.{PureUiNode}
use std.rt_ui_core.*
use std.rt_alloc.{grace_calloc, grace_free}
use std.rt_arch.{ARCH_ARM64}
use std.rt_ui_reactive.{NuiCanvas, NuiCanvasCmd}

extern "C" {
    fn dlopen(name: i64, mode: i64) -> i64
    fn dlsym(handle: i64, name: i64) -> i64
}

static mut mac_checked: bool = false
static mut mac_ready: bool = false
static mut mac_webkit: i64 = 0
static mut mac_send: i64 = 0
static mut mac_class: i64 = 0
static mut mac_sel: i64 = 0
static mut mac_alloc_class: i64 = 0
static mut mac_register_class: i64 = 0
static mut mac_add_method: i64 = 0
static mut mac_push: i64 = 0
static mut mac_pop: i64 = 0
static mut mac_default_mode: i64 = 0
static mut mac_paste_type: i64 = 0
static mut mac_font_key: i64 = 0
static mut mac_color_key: i64 = 0
static mut mac_paragraph_key: i64 = 0
static mut mac_kern_key: i64 = 0
static mut mac_alpha: i64 = 0
static mut mac_begin: i64 = 0
static mut mac_end: i64 = 0

fn mac_symbol(name: str) -> i64 {
    // RTLD_DEFAULT searches the global scope, including the shared cache.
    dlsym(-2, __mem.ptr_of(name))
}

fn mac_constant(name: str) -> i64 {
    let p = mac_symbol(name)
    if p == 0 { return 0 }
    __mem.load_i64(p, 0)
}

fn mac_load(path: str) -> bool {
    dlopen(__mem.ptr_of(path), 9) != 0 // RTLD_LAZY | RTLD_GLOBAL
}

fn cls(name: str) -> i64 { __mem.foreign_i64(mac_class, __mem.ptr_of(name)) }
fn sel(name: str) -> i64 { __mem.foreign_i64(mac_sel, __mem.ptr_of(name)) }

fn msg(obj: i64, name: str) -> i64 { __mem.foreign_i64(mac_send, obj, sel(name)) }
fn send(obj: i64, name: str, a: i64) -> i64 { __mem.foreign_i64(mac_send, obj, sel(name), a) }
fn send2(obj: i64, name: str, a: i64, b: i64) -> i64 {
    __mem.foreign_i64(mac_send, obj, sel(name), a, b)
}
fn number(obj: i64, name: str) -> f64 { __mem.foreign_f64(mac_send, obj, sel(name)) }
fn scalar(obj: i64, name: str, v: f64) -> i64 {
    __mem.foreign_i64(mac_send, obj, sel(name), v)
}
fn pair(obj: i64, name: str, x: f64, y: f64) -> i64 {
    __mem.foreign_i64(mac_send, obj, sel(name), x, y)
}
// Intel's SysV ABI puts a 32-byte CGRect in memory. Fill all six integer
// registers (receiver, selector, up to three trailing integer arguments,
// padding) so the four raw CGFloat words occupy consecutive stack slots.
// Any trailing corner radii are independent, in xmm0 and xmm1.
fn intel_rect(obj: i64, method: i64, x: f64, y: f64, w: f64, h: f64, a: i64, b: i64, c: i64, r: f64) -> i64 {
    __mem.foreign_i64(mac_send, obj, method, a, b, c, 0,
        math.f64_to_bits(x), math.f64_to_bits(y), math.f64_to_bits(w), math.f64_to_bits(h), r, r)
}
fn rect(obj: i64, name: str, x: f64, y: f64, w: f64, h: f64) -> i64 {
    if ARCH_ARM64 == 0 { return intel_rect(obj, sel(name), x, y, w, h, 0, 0, 0, 0.0) }
    __mem.foreign_i64(mac_send, obj, sel(name), x, y, w, h)
}
fn rect_args(obj: i64, name: str, x: f64, y: f64, w: f64, h: f64, a: i64, b: i64, c: i64) -> i64 {
    if ARCH_ARM64 == 0 { return intel_rect(obj, sel(name), x, y, w, h, a, b, c, 0.0) }
    __mem.foreign_i64(mac_send, obj, sel(name), x, y, w, h, a, b, c)
}
fn alloc(name: str) -> i64 { msg(cls(name), "alloc") }
fn release(obj: i64) { let _ = msg(obj, "release") }
fn pool() -> i64 { __mem.foreign_i64(mac_push) }
fn drain(token: i64) { let _ = __mem.foreign_i64(mac_pop, token) }
fn ns(s: str) -> i64 { send(cls("NSString"), "stringWithUTF8String:", __mem.ptr_of(s)) }
fn as_str(obj: i64) -> str {
    let p = msg(obj, "UTF8String")
    if p == 0 { return "" }
    let s = __mem.str_from_ptr(p)
    // The autorelease pool may drain as soon as this method returns.
    str.slice(s, 0, str.len(s))
}

fn mac_display() -> bool {
    // Avoid NSApplication and its WindowServer connection in login-less
    // sessions. A remote shell may have displays but no graphical session.
    let session_fn = mac_symbol("CGSessionCopyCurrentDictionary")
    let free_fn = mac_symbol("CFRelease")
    let displays = mac_symbol("CGGetActiveDisplayList")
    if session_fn == 0 || free_fn == 0 || displays == 0 { return false }
    let session = __mem.foreign_i64(session_fn)
    if session == 0 { return false }
    let _ = __mem.foreign_i64(free_fn, session)
    let count = __mem.stack_alloc(8)
    __mem.store_i64(count, 0, 0)
    let err = __mem.foreign_i64(displays, 0, 0, count)
    (err & 0xffffffff) == 0 && __mem.load_i32(count, 0) > 0
}

fn mac_init() -> bool {
    let main = mac_symbol("pthread_main_np")
    if main == 0 || (__mem.foreign_i64(main) & 0xffffffff) != 1 { return false }
    if mac_checked { return mac_ready }
    mac_checked = true
    if !mac_load("/usr/lib/libobjc.A.dylib") ||
       !mac_load("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics") ||
       !mac_display() ||
       !mac_load("/System/Library/Frameworks/AppKit.framework/AppKit") { return false }
    mac_send = mac_symbol("objc_msgSend")
    mac_class = mac_symbol("objc_getClass")
    mac_sel = mac_symbol("sel_registerName")
    mac_alloc_class = mac_symbol("objc_allocateClassPair")
    mac_register_class = mac_symbol("objc_registerClassPair")
    mac_add_method = mac_symbol("class_addMethod")
    mac_push = mac_symbol("objc_autoreleasePoolPush")
    mac_pop = mac_symbol("objc_autoreleasePoolPop")
    mac_default_mode = mac_constant("NSDefaultRunLoopMode")
    mac_paste_type = mac_constant("NSPasteboardTypeString")
    mac_font_key = mac_constant("NSFontAttributeName")
    mac_color_key = mac_constant("NSForegroundColorAttributeName")
    mac_paragraph_key = mac_constant("NSParagraphStyleAttributeName")
    mac_kern_key = mac_constant("NSKernAttributeName")
    mac_alpha = mac_symbol("CGContextSetAlpha")
    mac_begin = mac_symbol("CGContextBeginTransparencyLayer")
    mac_end = mac_symbol("CGContextEndTransparencyLayer")
    mac_ready = mac_send != 0 && mac_class != 0 && mac_sel != 0 &&
        mac_alloc_class != 0 && mac_register_class != 0 && mac_add_method != 0 &&
        mac_push != 0 && mac_pop != 0 && mac_default_mode != 0 &&
        mac_font_key != 0 && mac_color_key != 0 && mac_paragraph_key != 0 &&
        mac_alpha != 0 && mac_begin != 0 && mac_end != 0 && cls("NSApplication") != 0
    mac_ready
}

pub fn host_backend() -> str {
    if mac_init() { return "appkit" }
    "headless"
}

pub fn host_has_webview() -> bool {
    if !mac_init() { return false }
    if mac_webkit == 0 {
        mac_webkit = -1
        if mac_load("/System/Library/Frameworks/WebKit.framework/WebKit") &&
           cls("WKWebView") != 0 { mac_webkit = 1 }
    }
    mac_webkit == 1
}

pub fn host_clipboard_get() -> str {
    if !mac_init() || mac_paste_type == 0 { return "" }
    let token = pool()
    let board = msg(cls("NSPasteboard"), "generalPasteboard")
    let text = as_str(send(board, "stringForType:", mac_paste_type))
    drain(token)
    text
}

pub fn host_clipboard_set(text: str) {
    if !mac_init() || mac_paste_type == 0 { return }
    let token = pool()
    let board = msg(cls("NSPasteboard"), "generalPasteboard")
    let _ = msg(board, "clearContents")
    let _ = send2(board, "setString:forType:", ns(text), mac_paste_type)
    drain(token)
}

fn mac_url(url: str) -> i64 { send(cls("NSURL"), "URLWithString:", ns(url)) }

pub fn host_open_url(url: str) -> bool {
    if str.len(url) == 0 || !mac_init() { return false }
    let token = pool()
    let u = mac_url(url)
    let workspace = msg(cls("NSWorkspace"), "sharedWorkspace")
    let ok = u != 0 && (send(workspace, "openURL:", u) & 255) != 0
    drain(token)
    ok
}

pub fn host_dialog(mut win: NuiWindow, save: bool, title: str, arg: str) -> str {
    if win.headless || win.closed || !mac_init() { return "" }
    let token = pool()
    let _ = msg(cls("NSApplication"), "sharedApplication")
    let panel = if save { msg(cls("NSSavePanel"), "savePanel") }
        else { msg(cls("NSOpenPanel"), "openPanel") }
    let _ = send(panel, "setTitle:", ns(title))
    if save && str.len(arg) > 0 {
        let _ = send(panel, "setNameFieldStringValue:", ns(arg))
    } else if !save && str.len(arg) > 0 {
        let types = msg(cls("NSMutableArray"), "array")
        let parts = str.split(str.replace_all(arg, ";", ","), ",")
        var i = 0
        while i < parts.len() {
            var ext = str.trim(parts.get(i))
            if str.starts_with(ext, "*.") { ext = str.slice(ext, 2, str.len(ext)) }
            else if str.starts_with(ext, ".") { ext = str.slice(ext, 1, str.len(ext)) }
            if str.len(ext) > 0 && !str.eq(ext, "*") { let _ = send(types, "addObject:", ns(ext)) }
            i += 1
        }
        if msg(types, "count") > 0 { let _ = send(panel, "setAllowedFileTypes:", types) }
    }
    var path = ""
    if msg(panel, "runModal") == 1 { path = as_str(msg(msg(panel, "URL"), "path")) }
    drain(token)
    path
}

// AppKit owns the view hierarchy. Keep a separate retained reference to
// each control, so moving a keyed node preserves selection and web history.
struct MacControl {
    id: str, key: str, kind: str, index: i64, live: bool,
    container: i64, view: i64, editor: i64, source: str, html: bool, image: i64, syncing: bool,
}
struct MacSlot { control: MacControl }
struct MacHost {
    win: NuiWindow, next: MacHost,
    window: i64, root: i64, overlay: i64, controls: Vec[MacSlot],
    revision: i64, mask: i64, width: i64, height: i64,
    min_w: i64, min_h: i64, max_w: i64, max_h: i64,
    title: str, appearance: i64, focus: i64, closing: bool,
}

static mut mac_hosts: MacHost = 0
static mut mac_root_class: i64 = 0
static mut mac_overlay_class: i64 = 0
static mut mac_tls: i64 = 0

fn mac_find(view: i64) -> MacHost of(static) {
    var host = mac_hosts
    while __mem.ptr_of(host) != 0 {
        if host.root == view || host.overlay == view { return host }
        host = host.next
    }
    0 as MacHost
}

fn mac_window(win: NuiWindow) -> MacHost of(static) {
    var host = mac_hosts
    while __mem.ptr_of(host) != 0 {
        if __mem.ptr_of(host.win) == __mem.ptr_of(win) { return host }
        host = host.next
    }
    0 as MacHost
}

fn mac_color(packed: i64) -> i64 {
    let r = (((packed >> 24) & 255) as f64) / 255.0
    let g = (((packed >> 16) & 255) as f64) / 255.0
    let b = (((packed >> 8) & 255) as f64) / 255.0
    let a = ((packed & 255) as f64) / 255.0
    __mem.foreign_i64(mac_send, cls("NSColor"), sel("colorWithSRGBRed:green:blue:alpha:"), r, g, b, a)
}

fn mac_font_sized(st: StyleBase, size: f64) -> i64 {
    // NSFontWeight constants, matching the CSS weights of the web renderer.
    var weight = 0.0
    if st.font_weight >= 900 { weight = 0.62 }
    else if st.font_weight >= 800 { weight = 0.56 }
    else if st.font_weight >= 700 { weight = 0.4 }
    else if st.font_weight >= 600 { weight = 0.3 }
    else if st.font_weight >= 500 { weight = 0.23 }
    else if st.font_weight > 0 && st.font_weight <= 300 { weight = -0.4 }
    let method = if st.font_mono != 0 { "monospacedSystemFontOfSize:weight:" }
        else { "systemFontOfSize:weight:" }
    pair(cls("NSFont"), method, size, weight)
}

fn mac_font(st: StyleBase) -> i64 {
    mac_font_sized(st, st.font_size)
}

// TargetConditionals sets TARGET_ABI_USES_IOS_VALUES on arm64 macOS
// (Center=1, Right=2), whereas x86_64 AppKit uses Right=1, Center=2.
fn mac_align(align: i64) -> i64 {
    if align == 1 { return if ARCH_ARM64 != 0 { 1 } else { 2 } }
    if align == 2 { return if ARCH_ARM64 != 0 { 2 } else { 1 } }
    0
}

fn foreground(st: StyleBase) -> i64 {
    if st.color != 0 { return mac_color(st.color) }
    msg(cls("NSColor"), "labelColor")
}

fn save_graphics() { let _ = msg(cls("NSGraphicsContext"), "saveGraphicsState") }
fn restore_graphics() { let _ = msg(cls("NSGraphicsContext"), "restoreGraphicsState") }

fn mac_radius(st: StyleBase, w: f64, h: f64) -> f64 {
    let limit = math.fmin(w, h) * 0.5
    if st.radius_full != 0 { return limit }
    math.fmax(0.0, math.fmin(limit, st.radius))
}

fn shape(x: f64, y: f64, w: f64, h: f64, radius: f64) -> i64 {
    let path = cls("NSBezierPath")
    if radius <= 0.0 { return rect(path, "bezierPathWithRect:", x, y, w, h) }
    let r = math.fmin(radius, math.fmin(w, h) * 0.5)
    let method = sel("bezierPathWithRoundedRect:xRadius:yRadius:")
    if ARCH_ARM64 == 0 { return intel_rect(path, method, x, y, w, h, 0, 0, 0, r) }
    __mem.foreign_i64(mac_send, path, method, x, y, w, h, r, r)
}

fn fill(path: i64, color: i64) {
    let _ = msg(color, "setFill")
    let _ = msg(path, "fill")
}

fn stroke(path: i64, color: i64, width: f64) {
    let _ = msg(color, "setStroke")
    let _ = scalar(path, "setLineWidth:", width)
    let _ = msg(path, "stroke")
}

fn mac_shadow(st: StyleBase) {
    var x = st.shadow_x
    var y = st.shadow_y
    var blur = st.shadow_blur
    var color = st.shadow_color
    if st.shadow_mode < 4 {
        y = if st.shadow_mode == 1 { 1.0 } else if st.shadow_mode == 2 { 4.0 } else { 10.0 }
        blur = 2.0 * y
        color = if st.shadow_mode == 3 { 51 } else { 34 }
    }
    let shadow = msg(alloc("NSShadow"), "init")
    let _ = send(shadow, "setShadowColor:", mac_color(color))
    let _ = pair(shadow, "setShadowOffset:", x, -y)
    let _ = scalar(shadow, "setShadowBlurRadius:", blur)
    let _ = msg(shadow, "set")
    release(shadow)
}

fn mac_background(path: i64, st: StyleBase) {
    if st.shadow_mode > 0 { save_graphics(); mac_shadow(st) }
    if st.grad_from != 0 && st.grad_to != 0 {
        let gradient = send2(alloc("NSGradient"), "initWithStartingColor:endingColor:",
            mac_color(st.grad_from), mac_color(st.grad_to))
        let _ = __mem.foreign_i64(mac_send, gradient, sel("drawInBezierPath:angle:"), path, st.grad_angle - 90.0)
        release(gradient)
    } else if st.bg != 0 {
        fill(path, mac_color(st.bg))
    }
    if st.shadow_mode > 0 { restore_graphics() }
}

fn mac_border(st: StyleBase, w: f64, h: f64, radius: f64) {
    let t = st.bdr_t
    let b = st.bdr_b
    let l = st.bdr_l
    let r = st.bdr_r
    if t + b + l + r <= 0.0 { return }
    let color = if st.border_color != 0 { mac_color(st.border_color) } else { msg(cls("NSColor"), "separatorColor") }
    if t == b && t == l && t == r && w > t && h > t {
        let d = t * 0.5
        stroke(shape(d, d, w - t, h - t, radius - d), color, t)
        return
    }
    if t > 0.0 { fill(shape(0.0, 0.0, w, t, 0.0), color) }
    if l > 0.0 { fill(shape(0.0, 0.0, l, h, 0.0), color) }
    if b > 0.0 { fill(shape(0.0, h - b, w, b, 0.0), color) }
    if r > 0.0 { fill(shape(w - r, 0.0, r, h, 0.0), color) }
}

fn mac_line_height(st: StyleBase) -> f64 {
    st.font_size * (if st.line_height > 0.0 { st.line_height } else { 1.2 })
}

// Font and tracking shared by painting and by layout measurement.
fn mac_attrs(st: StyleBase, size: f64, font: i64) -> i64 {
    let attrs = msg(cls("NSMutableDictionary"), "dictionary")
    if st.letter_spacing != 0.0 && mac_kern_key != 0 {
        let spacing = scalar(cls("NSNumber"), "numberWithDouble:", st.letter_spacing * size)
        let _ = send2(attrs, "setObject:forKey:", spacing, mac_kern_key)
    }
    let _ = send2(attrs, "setObject:forKey:", font, mac_font_key)
    attrs
}

// Text measurement for the layout engine with CoreText's typesetter. Every
// call returns a scalar (CFRange is two integer registers on both ABIs).
static mut ct_typesetter: i64 = 0
static mut ct_break: i64 = 0
static mut ct_line: i64 = 0
static mut ct_bounds: i64 = 0
static mut ct_trailing: i64 = 0
static mut ct_release: i64 = 0
static mut mac_measures: StrMap = 0
static mut mac_measured: i64 = 0

fn mac_measure(text: str, st: StyleBase, size_bits: i64, wrap_bits: i64) -> i64 {
    let size = math.f64_from_bits(size_bits)
    let wrap = math.f64_from_bits(wrap_bits)
    var key = StringBuilder.with_capacity(str.len(text) + 64)
    key.push_i64(size_bits); key.push_byte(47)
    key.push_i64(wrap_bits); key.push_byte(47)
    key.push_i64(__cpu.f64_to_bits(st.letter_spacing)); key.push_byte(47)
    key.push_i64(st.font_weight * 2 + (if st.font_mono != 0 { 1 } else { 0 })); key.push_byte(47)
    key.push_str(text)
    let k = key.finish()
    let hit = mac_measures.get_or(k, -1)
    if hit >= 0 { return hit }
    let token = pool()
    let font = mac_font_sized(st, size)
    let line = send2(alloc("NSAttributedString"), "initWithString:attributes:", ns(text), mac_attrs(st, size, font))
    let n = msg(line, "length")
    let ts = __mem.foreign_i64(ct_typesetter, line)
    let limit = if wrap > 0.0 { wrap } else { 1.0e7 }
    var start: i64 = 0
    var lines: i64 = 0
    var widest = 0.0
    while ts != 0 && start < n {
        let count = __mem.foreign_i64(ct_break, ts, start, limit)
        if count <= 0 { break }
        let ln = __mem.foreign_i64(ct_line, ts, start, count)
        if ln != 0 {
            var w = __mem.foreign_f64(ct_bounds, ln, 0, 0, 0)
            // Strip soft-wrap break whitespace, but preserve explicit spaces on
            // unwrapped tokens (such as syntax-highlighted indentation) and last lines.
            if wrap > 0.0 && start + count < n {
                w -= __mem.foreign_f64(ct_trailing, ln)
            }
            widest = math.fmax(widest, w)
            let _ = __mem.foreign_i64(ct_release, ln)
        }
        start += count
        lines += 1
    }
    if n > 0 && str.len(text) > 0 && str.byte_at(text, str.len(text) - 1) == 10 {
        lines += 1
    }
    if ts != 0 { let _ = __mem.foreign_i64(ct_release, ts) }
    release(line)
    drain(token)
    let w64 = if widest > 0.0 { (math.ceil(widest * 64.0) as i64) + 4 } else { 0 }
    let packed = (math.max(1, lines) << 32) | w64
    if mac_measured > 20000 { mac_measures.clear(); mac_measured = 0 }
    mac_measures.insert(k, packed)
    mac_measured += 1
    packed
}

/// Returns true when shaped measurement replaced the layout estimate.
fn mac_install_measure() -> bool {
    if ui_has_text_measure() { return false }
    let _ = mac_load("/System/Library/Frameworks/CoreText.framework/CoreText")
    ct_typesetter = mac_symbol("CTTypesetterCreateWithAttributedString")
    ct_break = mac_symbol("CTTypesetterSuggestLineBreak")
    ct_line = mac_symbol("CTTypesetterCreateLine")
    ct_bounds = mac_symbol("CTLineGetTypographicBounds")
    ct_trailing = mac_symbol("CTLineGetTrailingWhitespaceWidth")
    ct_release = mac_symbol("CFRelease")
    if ct_typesetter == 0 || ct_break == 0 || ct_line == 0 || ct_bounds == 0 ||
       ct_trailing == 0 || ct_release == 0 { return false }
    mac_measures = StrMap.with_capacity(1024)
    ui_set_text_measure(__mem.addr_of(mac_measure))
    true
}

fn mac_text(text: str, st: StyleBase, button: bool, w: f64, h: f64) {
    if str.len(text) == 0 { return }
    let font = mac_font(st)
    let attrs = mac_attrs(st, st.font_size, font)
    let paragraph = msg(alloc("NSMutableParagraphStyle"), "init")
    var align = st.text_align
    // StyleBase text-align is bit 47.
    if button && (st.mask_hi & (1 << 15)) == 0 { align = st.justify }
    let _ = send(paragraph, "setAlignment:", mac_align(align))
    if st.truncate != 0 { let _ = send(paragraph, "setLineBreakMode:", 4) }
    // A fixed line box, as CSS line-height, so measured and drawn heights agree.
    // AppKit puts all extra (or negative) leading above the ascender, anchoring
    // each line's baseline at draw_y + k*lh + lh + descender; shift draw_y by
    // half the difference to match CSS half-leading for both loose and tight lh.
    let lh = mac_line_height(st)
    let _ = scalar(paragraph, "setMinimumLineHeight:", lh)
    let _ = scalar(paragraph, "setMaximumLineHeight:", lh)
    let natural = number(font, "ascender") - number(font, "descender")
    let _ = send2(attrs, "setObject:forKey:", foreground(st), mac_color_key)
    let _ = send2(attrs, "setObject:forKey:", paragraph, mac_paragraph_key)
    release(paragraph)
    let line = send2(alloc("NSAttributedString"), "initWithString:attributes:", ns(text), attrs)
    let left = st.pad_l + st.bdr_l
    let width = math.fmax(1.0, w - left - st.pad_r - st.bdr_r)
    let height = math.fmax(1.0, h - st.pad_t - st.pad_b - st.bdr_t - st.bdr_b)
    var lines: i64 = 1
    if ui_has_text_measure() && st.truncate == 0 {
        lines = mac_measure(text, st, __cpu.f64_to_bits(st.font_size), __cpu.f64_to_bits(width)) >> 32
    }
    let used = (lines as f64) * lh
    let y = st.pad_t + st.bdr_t + (height - used) * 0.5 - (lh - natural) * 0.5
    let draw_w = if align == 0 && st.truncate == 0 { width + 0.5 } else { width }
    let _ = rect(line, "drawInRect:", left, y, draw_w, math.fmax(used, height) + math.fmax(lh, natural))
    release(line)
}

fn paint_control(tag: str, st: StyleBase, w: f64, h: f64, radius: f64, value: f64, dark: bool) {
    let t = math.fmax(0.0, math.fmin(1.0, value))
    // Use the explicit color override (StyleBase bit 36). Inherited label
    // colors can be almost white in dark mode and obscure the white thumb.
    let accent = if (st.mask_hi & (1 << 4)) != 0 { mac_color(st.color) } else { mac_color(0x6366f1ff) }
    let track = if dark { mac_color(0x3f3f46ff) } else { mac_color(0xd4d4d8ff) }
    let white = msg(cls("NSColor"), "whiteColor")
    if str.eq(tag, "Switch") {
        let base = shape(0.0, 0.0, w, h, h * 0.5)
        fill(base, track)
        fill(base, scalar(accent, "colorWithAlphaComponent:", t))
        let size = math.fmax(1.0, h - 6.0)
        fill(shape(3.0 + (w - size - 6.0) * t, 3.0, size, size, size * 0.5), white)
    } else if str.eq(tag, "Checkbox") {
        let base = shape(0.75, 0.75, w - 1.5, h - 1.5, radius)
        stroke(base, if t > 0.5 { accent } else { mac_color(0x737380ff) }, 1.5)
        if t > 0.0 {
            fill(base, scalar(accent, "colorWithAlphaComponent:", t))
            let tick = msg(cls("NSBezierPath"), "bezierPath")
            let _ = pair(tick, "moveToPoint:", w * 0.24, h * 0.52)
            let _ = pair(tick, "lineToPoint:", w * 0.44, h * 0.72)
            let _ = pair(tick, "lineToPoint:", w * 0.78, h * 0.30)
            stroke(tick, scalar(white, "colorWithAlphaComponent:", t), 2.2)
        }
    } else if str.eq(tag, "Slider") {
        let width = math.fmax(1.0, w - 16.0)
        let y = h * 0.5
        fill(shape(8.0, y - 3.0, width, 6.0, 3.0), track)
        fill(shape(8.0, y - 3.0, math.fmax(6.0, width * t), 6.0, 3.0), accent)
        let thumb = shape(width * t, y - 8.0, 16.0, 16.0, 8.0)
        fill(thumb, white)
        stroke(thumb, accent, 1.5)
    } else if t > 0.0 {
        fill(shape(0.0, 0.0, w * t, h, radius), accent)
    }
}

fn mac_asset(host: MacHost, index: i64) -> i64 {
    var i = 0
    while i < host.controls.len() {
        let c = host.controls[i].control
        if c.index == index { return c.image }
        i += 1
    }
    0
}

fn paint_content(host: MacHost, index: i64, st: StyleBase, w: f64, h: f64, r: f64) {
    let layout = host.win.layout
    let node = layout.node_at(index)
    var tag = node.tag()
    defer __rt.str_free(tag)
    if str.eq(tag, "Canvas") {
        paint_canvas(nui_canvas_commands(host.win, node), w, h, r)
    } else if str.eq(tag, "Image") || str.eq(tag, "WebView") {
        let image = mac_asset(host, index)
        if image != 0 {
            save_graphics()
            let _ = msg(shape(0.0, 0.0, w, h, r), "addClip")
            let _ = rect(image, "drawInRect:", 0.0, 0.0, w, h)
            restore_graphics()
        }
    } else if str.eq(tag, "Switch") || str.eq(tag, "Toggle") || str.eq(tag, "Checkbox") ||
              str.eq(tag, "Slider") || str.eq(tag, "Progress") {
        var value = layout.toggle_at(index)
        if str.eq(tag, "Slider") || str.eq(tag, "Progress") {
            let lo = node.prop_f64("min", 0.0)
            let hi = node.prop_f64("max", 1.0)
            let raw = node.prop_f64("value", lo)
            value = if hi > lo { math.fmin(1.0, math.fmax(0.0, (raw - lo) / (hi - lo))) } else { 0.0 }
        }
        paint_control(if str.eq(tag, "Toggle") { "Switch" } else { tag }, st, w, h, r,
            value, grace_nui_window_is_dark(host.win))
    } else if index + 1 >= layout.node_count() || layout.parent_at(index + 1) != index {
        // Text children are folded into their parent by PureLayout.
        let button = str.eq(tag, "Button") || str.eq(tag, "Link") || str.eq(tag, "A") ||
                     str.eq(tag, "Badge") || str.eq(tag, "Pill")
        if node.child_count() > 0 || str.eq(tag, "#text") {
            let text = node.text()
            mac_text(text, st, button, w, h)
        }
    }
}

fn mac_transform(st: StyleBase, x: f64, y: f64, w: f64, h: f64) {
    let transform = msg(cls("NSAffineTransform"), "transform")
    let _ = pair(transform, "translateXBy:yBy:", x + st.translate_x, y + st.translate_y)
    if st.scale != 1.0 || st.rotate_deg != 0.0 {
        let _ = pair(transform, "translateXBy:yBy:", w * 0.5, h * 0.5)
        let _ = scalar(transform, "rotateByDegrees:", st.rotate_deg)
        let _ = scalar(transform, "scaleBy:", st.scale)
        let _ = pair(transform, "translateXBy:yBy:", -w * 0.5, -h * 0.5)
    }
    let _ = msg(transform, "concat")
}

// The flat layout is in preorder, with absolute scrolled coordinates. Walk
// each subtree once per layer, returning the next sibling's index. The
// second layer places elevated content above native editor and WebKit views.
fn paint_node(host: MacHost, cg: i64, i: i64, parent_x: f64, parent_y: f64, elevated: bool, overlay: bool) -> i64 {
    let layout = host.win.layout
    let st = layout.style_at(i)
    let x = layout.x_at(i)
    let y = layout.y_at(i)
    let w = layout.w_at(i)
    let h = layout.h_at(i)
    let raised = elevated || st.z_index > 0
    let visible = raised == overlay && w > 0.0 && h > 0.0
    var next = i + 1
    if st.opacity <= 0.0 || st.hidden != 0 || (raised && !overlay) {
        while next < layout.node_count() && layout.parent_at(next) >= i { next += 1 }
        return next
    }
    save_graphics()
    mac_transform(st, x - parent_x, y - parent_y, w, h)
    if st.opacity < 1.0 {
        let _ = __mem.foreign_i64(mac_alpha, cg, st.opacity)
        let _ = __mem.foreign_i64(mac_begin, cg, 0)
    }
    let radius = mac_radius(st, w, h)
    if visible {
        if st.bg != 0 || st.grad_from != 0 { mac_background(shape(0.0, 0.0, w, h, radius), st) }
        paint_content(host, i, st, w, h, radius)
    }
    if st.overflow_mode != 0 { let _ = msg(shape(0.0, 0.0, w, h, radius), "addClip") }
    while next < layout.node_count() && layout.parent_at(next) == i {
        next = paint_node(host, cg, next, x, y, raised, overlay)
    }
    if visible {
        if layout.scrollable(i) {
            let color = if grace_nui_window_is_dark(host.win) { 0xffffff3d } else { 0x0000003d }
            let dx = layout.extent_x_at(i)
            let dy = layout.extent_y_at(i)
            if dy > 1.0 && h > 32.0 {
                let length = math.fmax(24.0, (h - 8.0) * h / (h + dy))
                let pos = 4.0 + (h - 8.0 - length) * layout.scroll_y_at(i) / dy
                fill(shape(w - 7.0, pos, 4.0, length, 2.0), mac_color(color))
            }
            if dx > 1.0 && w > 32.0 {
                let length = math.fmax(24.0, (w - 8.0) * w / (w + dx))
                let pos = 4.0 + (w - 8.0 - length) * layout.scroll_x_at(i) / dx
                fill(shape(pos, h - 7.0, length, 4.0, 2.0), mac_color(color))
            }
        }
        mac_border(st, w, h, radius)
    }
    if st.opacity < 1.0 { let _ = __mem.foreign_i64(mac_end, cg) }
    restore_graphics()
    next
}

// AppKit preserves x28 (Intel r15) across a call, but can use it for its own
// temporaries before calling back. Restore the UI thread's Grace TLS at each
// entry, then put AppKit's register back on return (including nested events).
fn mac_enter() -> i64 {
    let previous = __cpu.thread_ptr()
    __cpu.set_thread_ptr(mac_tls)
    previous
}

fn mac_draw(view: i64, selector: i64) {
    let previous = mac_enter()
    let host = mac_find(view)
    if __mem.ptr_of(host) != 0 && !host.closing {
        let cg = msg(msg(cls("NSGraphicsContext"), "currentContext"), "CGContext")
        let overlay = view == host.overlay
        if !overlay {
            fill(shape(0.0, 0.0, host.width as f64, host.height as f64, 0.0), msg(cls("NSColor"), "windowBackgroundColor"))
        }
        if cg != 0 && host.win.layout.node_count() > 0 {
            with Arena.new() {
                let _ = paint_node(host, cg, 0, 0.0, 0.0, false, overlay)
            }
        }
    }
    __cpu.set_thread_ptr(previous)
}

fn web_command(view: i64, cmd: str, x: str, y: str) {
    if str.eq(cmd, "load_url") {
        let url = mac_url(x)
        if url != 0 { let _ = send(view, "loadRequest:", send(cls("NSURLRequest"), "requestWithURL:", url)) }
    } else if str.eq(cmd, "load_html") {
        let base = mac_url(if str.len(y) > 0 { y } else { "https://grace.local/" })
        let _ = send2(view, "loadHTMLString:baseURL:", ns(x), base)
    } else if str.eq(cmd, "eval_js") {
        let _ = send2(view, "evaluateJavaScript:completionHandler:", ns(x), 0)
    } else if str.eq(cmd, "go_back") { let _ = msg(view, "goBack") }
    else if str.eq(cmd, "go_forward") { let _ = msg(view, "goForward") }
    else if str.eq(cmd, "reload") { let _ = msg(view, "reload") }
}

pub fn host_webview_cmd(mut win: NuiWindow, id: str, cmd: str, x: str, y: str) {
    let host = mac_window(win)
    if __mem.ptr_of(host) == 0 || win.closed { return }
    var i = 0
    while i < host.controls.len() {
        let c = host.controls[i].control
        if str.eq(c.kind, "WebView") && str.eq(c.id, id) {
            if str.eq(cmd, "load_html") || str.eq(cmd, "load_url") {
                var current = c
                current.html = str.eq(cmd, "load_html")
                remember_source(mut current, x)
            }
            web_command(c.view, cmd, x, y)
            return
        }
        i += 1
    }
}

fn create_webview(root: i64, w: f64, h: f64) -> i64 {
    if !host_has_webview() { return 0 }
    let config = msg(alloc("WKWebViewConfiguration"), "init")
    let controller = msg(config, "userContentController")
    let _ = send2(controller, "addScriptMessageHandler:name:", root, ns("grace"))
    let shim = "window.grace={postMessage:function(m){window.webkit.messageHandlers.grace.postMessage(String(m));}};"
    let script = __mem.foreign_i64(mac_send, alloc("WKUserScript"),
        sel("initWithSource:injectionTime:forMainFrameOnly:"), ns(shim), 0, 0)
    let _ = send(controller, "addUserScript:", script)
    release(script)
    let view = rect_args(alloc("WKWebView"), "initWithFrame:configuration:", 0.0, 0.0, w, h, config, 0, 0)
    release(config)
    let _ = send(view, "setWantsLayer:", 1)
    view
}

fn create_control(host: MacHost, mut c: MacControl, w: f64, h: f64) {
    if str.eq(c.kind, "WebView") {
        c.view = create_webview(host.root, w, h)
    } else if str.eq(c.kind, "TextArea") {
        c.view = rect(alloc("NSScrollView"), "initWithFrame:", 0.0, 0.0, w, h)
        c.editor = rect(alloc("NSTextView"), "initWithFrame:", 0.0, 0.0, w, h)
        let _ = send(c.view, "setDrawsBackground:", 0)
        let _ = send(c.view, "setHasVerticalScroller:", 1)
        let _ = send(c.editor, "setRichText:", 0)
        let _ = send(c.editor, "setVerticallyResizable:", 1)
        let _ = send(c.editor, "setAutoresizingMask:", 2)
        let _ = send(msg(c.editor, "textContainer"), "setWidthTracksTextView:", 1)
        let _ = send(c.view, "setDocumentView:", c.editor)
    } else {
        let name = if str.eq(c.kind, "PasswordInput") { "NSSecureTextField" } else { "NSTextField" }
        c.view = rect(alloc(name), "initWithFrame:", 0.0, 0.0, w, h)
        c.editor = c.view
        let _ = send(c.editor, "setBordered:", 0)
        let _ = send(c.editor, "setBezeled:", 0)
        let _ = send(c.editor, "setFocusRingType:", 1)
        let _ = send(c.editor, "setTarget:", host.root)
        let _ = send(c.editor, "setAction:", sel("graceSubmit:"))
    }
    if c.editor != 0 {
        let _ = send(c.editor, "setDrawsBackground:", 0)
        let _ = send(c.editor, "setSelectable:", 1)
        let _ = send(c.editor, "setDelegate:", host.root)
    }
    if c.view != 0 {
        c.container = rect(alloc("NSView"), "initWithFrame:", 0.0, 0.0, w, h)
        let _ = send(c.container, "setWantsLayer:", 1)
        let _ = send(msg(c.container, "layer"), "setMasksToBounds:", 1)
        let _ = send(c.container, "addSubview:", c.view)
        let _ = __mem.foreign_i64(mac_send, host.root, sel("addSubview:positioned:relativeTo:"), c.container, -1, host.overlay)
    }
}

fn dispose_control(c: MacControl) {
    if str.eq(c.kind, "WebView") && c.view != 0 {
        let controller = msg(msg(c.view, "configuration"), "userContentController")
        let _ = send(controller, "removeScriptMessageHandlerForName:", ns("grace"))
        let _ = msg(c.view, "stopLoading")
    }
    if c.editor != 0 {
        let _ = send(c.editor, "setDelegate:", 0)
        if c.editor != c.view { release(c.editor) }
    }
    let _ = msg(c.container, "removeFromSuperview")
    release(c.container)
    release(c.view)
    release(c.image)
    __rt.str_free(c.id)
    __rt.str_free(c.key)
    if str.len(c.source) > 0 { __rt.str_free(c.source) }
}

// Replay the window's recording. AppKit may call drawRect more than once
// per frame, including for offscreen captures. Never rerun on_draw here.
fn canvas_text(cmd: NuiCanvasCmd, width: f64) {
    let right = str.eq(cmd.op, "fill_text_mono_right")
    let mono = !str.eq(cmd.op, "fill_text")
    let method = if mono { "monospacedSystemFontOfSize:weight:" } else { "systemFontOfSize:weight:" }
    let size = if cmd.h > 0.0 { cmd.h } else { 13.0 }
    let weight = if right { 0.4 } else if mono { 0.3 } else { 0.23 }
    let attrs = msg(cls("NSMutableDictionary"), "dictionary")
    let _ = send2(attrs, "setObject:forKey:", pair(cls("NSFont"), method, size, weight), mac_font_key)
    let _ = send2(attrs, "setObject:forKey:", mac_color(cmd.color), mac_color_key)
    if right {
        let p = msg(alloc("NSMutableParagraphStyle"), "init")
        let _ = send(p, "setAlignment:", mac_align(2))
        let _ = send2(attrs, "setObject:forKey:", p, mac_paragraph_key)
        release(p)
    }
    let text = send2(alloc("NSAttributedString"), "initWithString:attributes:", ns(cmd.text), attrs)
    let x = if right { 0.0 } else { cmd.x }
    let w = if right { cmd.x } else { width - x }
    let _ = rect(text, "drawInRect:", x, cmd.y, math.fmax(1.0, w), size * 1.6)
    release(text)
}

fn paint_canvas(canvas: NuiCanvas, w: f64, h: f64, radius: f64) {
    if __mem.ptr_of(canvas) == 0 { return }
    save_graphics()
    let _ = msg(shape(0.0, 0.0, w, h, radius), "addClip")
    var depth = 0
    var path = msg(cls("NSBezierPath"), "bezierPath")
    var i = 0
    while i < canvas.cmds.len() {
        let c = canvas.cmds[i]
        let op = c.op
        let width = if c.line_w > 0.0 { c.line_w } else { 1.0 }
        if str.eq(op, "save") {
            depth += 1
            save_graphics()
        } else if str.eq(op, "restore") {
            if depth > 0 { restore_graphics(); depth -= 1 }
        } else if str.eq(op, "translate") || str.eq(op, "scale") || str.eq(op, "rotate") {
            let tr = msg(cls("NSAffineTransform"), "transform")
            if str.eq(op, "rotate") { let _ = scalar(tr, "rotateByRadians:", c.angle) }
            else if str.eq(op, "scale") { let _ = pair(tr, "scaleXBy:yBy:", c.x, c.y) }
            else { let _ = pair(tr, "translateXBy:yBy:", c.x, c.y) }
            let _ = msg(tr, "concat")
        } else if str.eq(op, "clear") {
            fill(shape(0.0, 0.0, w, h, 0.0), mac_color(c.color))
        } else if str.starts_with(op, "fill_text") {
            canvas_text(c, w)
        } else if str.eq(op, "begin_path") {
            path = msg(cls("NSBezierPath"), "bezierPath")
        } else if str.eq(op, "move_to") || str.eq(op, "line_to") {
            let move = str.eq(op, "move_to") || msg(path, "elementCount") == 0
            let _ = pair(path, if move { "moveToPoint:" } else { "lineToPoint:" }, c.x, c.y)
        } else if str.eq(op, "close_path") {
            if msg(path, "elementCount") > 0 { let _ = msg(path, "closePath") }
        } else if str.eq(op, "fill_path") {
            fill(path, mac_color(c.color))
        } else if str.eq(op, "stroke_path") {
            stroke(path, mac_color(c.color), width)
        } else if str.eq(op, "line") {
            let line = msg(cls("NSBezierPath"), "bezierPath")
            let _ = pair(line, "moveToPoint:", c.x, c.y)
            let _ = pair(line, "lineToPoint:", c.w, c.h)
            stroke(line, mac_color(c.color), width)
        } else if str.eq(op, "fill_gradient_rect") {
            let gradient = send2(alloc("NSGradient"), "initWithStartingColor:endingColor:",
                mac_color(c.color), mac_color(c.color2))
            let box = shape(c.x, c.y, c.w, c.h, c.radius)
            let _ = __mem.foreign_i64(mac_send, gradient, sel("drawInBezierPath:angle:"), box, c.angle - 90.0)
            release(gradient)
        } else {
            var outline = 0
            if str.ends_with(op, "_circle") {
                let d = 2.0 * c.radius
                outline = rect(cls("NSBezierPath"), "bezierPathWithOvalInRect:", c.x - c.radius, c.y - c.radius, d, d)
            } else if str.ends_with(op, "_rect") {
                outline = shape(c.x, c.y, c.w, c.h, c.radius)
            }
            if str.starts_with(op, "fill_") { fill(outline, mac_color(c.color)) }
            else { stroke(outline, mac_color(c.color), width) }
        }
        i += 1
    }
    while depth > 0 { restore_graphics(); depth -= 1 }
    restore_graphics()
}

fn control_kind(node: PureUiNode) -> str {
    var tag = node.tag()
    defer __rt.str_free(tag)
    if str.eq(tag, "Input") || str.eq(tag, "TextField") {
        if str.eq(node.prop("password"), "true") || str.eq(node.prop("type"), "password") { return "PasswordInput" }
        return "Input"
    }
    if str.eq(tag, "PasswordInput") { return "PasswordInput" }
    if str.eq(tag, "TextArea") { return "TextArea" }
    if str.eq(tag, "WebView") { return "WebView" }
    if str.eq(tag, "Image") { return "Image" }
    ""
}

fn mac_reuse(mut host: MacHost, node: PureUiNode, kind: str, index: i64) -> MacControl {
    // New slots take ownership of these two independent slab copies.
    var id = node.id()
    var key = node.prop("key")
    var i = 0
    while i < host.controls.len() {
        let c = host.controls[i].control
        if !c.live && str.eq(c.kind, kind) && str.eq(c.id, id) && str.eq(c.key, key) &&
           (str.len(id) > 0 || str.len(key) > 0 || c.index == index) {
            __rt.str_free(id)
            __rt.str_free(key)
            return c
        }
        i += 1
    }
    let c = MacControl {
        id: id, key: key, kind: str.concat(kind, ""), index: index, live: true,
        container: 0, view: 0, editor: 0, source: "", html: false, image: 0, syncing: false,
    }
    host.controls.push(MacSlot { control: c })
    c
}

fn mac_place(host: MacHost, c: MacControl, st: StyleBase) {
    let layout = host.win.layout
    var x = layout.x_at(c.index) + st.translate_x
    var y = layout.y_at(c.index) + st.translate_y
    var w = layout.w_at(c.index)
    var h = layout.h_at(c.index)
    if c.editor != 0 {
        x += st.pad_l
        w -= st.pad_l + st.pad_r
        if str.eq(c.kind, "TextArea") {
            y += st.pad_t
            h -= st.pad_t + st.pad_b
        } else {
            let line = math.fmin(h, st.font_size * 1.5)
            y += (h - line) * 0.5
            h = line
        }
    }
    // Intersect the control with every clipping ancestor. The outer NSView
    // clips the inner, full-sized editor without making a WebView reflow.
    var left = x
    var top = y
    var right = x + w
    var bottom = y + h
    var opacity = st.opacity
    var parent = layout.parent_at(c.index)
    while parent >= 0 {
        let ps = layout.style_at(parent)
        opacity *= ps.opacity
        if ps.overflow_mode != 0 {
            left = math.fmax(left, layout.x_at(parent))
            top = math.fmax(top, layout.y_at(parent))
            right = math.fmin(right, layout.x_at(parent) + layout.w_at(parent))
            bottom = math.fmin(bottom, layout.y_at(parent) + layout.h_at(parent))
        }
        x += ps.translate_x
        left += ps.translate_x
        right += ps.translate_x
        y += ps.translate_y
        top += ps.translate_y
        bottom += ps.translate_y
        parent = layout.parent_at(parent)
    }
    let hidden = right <= left || bottom <= top || opacity <= 0.0
    let _ = send(c.container, "setHidden:", if hidden { 1 } else { 0 })
    if hidden { return }
    let _ = scalar(c.container, "setAlphaValue:", opacity)
    let _ = rect(c.container, "setFrame:", left, top, right - left, bottom - top)
    // The Grace root is flipped, a plain NSView isn't.
    let _ = rect(c.view, "setFrame:", x - left, bottom - y - h, w, h)
    if str.eq(c.kind, "WebView") {
        let layer = msg(c.view, "layer")
        let _ = scalar(layer, "setCornerRadius:", mac_radius(st, w, h))
        let _ = send(layer, "setMasksToBounds:", 1)
    }
}

fn remember_source(mut c: MacControl, source: str) {
    if str.len(c.source) > 0 { __rt.str_free(c.source) }
    c.source = if str.len(source) == 0 { "" } else { str.slice(source, 0, str.len(source)) }
}

fn sync_control(mut host: MacHost, node: PureUiNode, kind: str, index: i64) {
    var c = mac_reuse(mut host, node, kind, index)
    c.live = true
    c.index = index
    if str.eq(kind, "Image") {
        var source = node.prop("src")
        defer __rt.str_free(source)
        if !str.eq(source, c.source) {
            release(c.image)
            remember_source(mut c, source)
            c.image = send(alloc("NSImage"), "initWithContentsOfFile:", ns(source))
        }
        return
    }
    let layout = host.win.layout
    if c.view == 0 {
        create_control(host, mut c, math.fmax(1.0, layout.w_at(index)), math.fmax(1.0, layout.h_at(index)))
    }
    if c.view == 0 { return }
    let st = layout.style_at(index)
    mac_place(host, c, st)
    if str.eq(kind, "WebView") {
        var html = node.prop("html")
        defer __rt.str_free(html)
        let inline_html = str.len(html) > 0
        var source = if inline_html { html } else { node.prop("url") }
        if inline_html != c.html || !str.eq(source, c.source) {
            c.html = inline_html
            remember_source(mut c, source)
            if inline_html { web_command(c.view, "load_html", source, node.prop("base_url")) }
            else if str.len(source) > 0 { web_command(c.view, "load_url", source, "") }
            else { web_command(c.view, "load_html", "", "") }
        }
        if !inline_html { __rt.str_free(source) }
        return
    }
    let multiline = str.eq(kind, "TextArea")
    let disabled = str.eq(node.prop("disabled"), "true")
    let _ = send(c.editor, "setEditable:", if disabled { 0 } else { 1 })
    let _ = send(c.editor, "setFont:", mac_font(st))
    let _ = send(c.editor, "setTextColor:", foreground(st))
    if !multiline { let _ = send(c.editor, "setPlaceholderString:", ns(node.prop("placeholder"))) }
    if node.has_prop("value") {
        let value = ns(node.prop("value"))
        let current = msg(c.editor, if multiline { "string" } else { "stringValue" })
        if (send(current, "isEqualToString:", value) & 255) == 0 {
            c.syncing = true
            let _ = send(c.editor, if multiline { "setString:" } else { "setStringValue:" }, value)
            c.syncing = false
        }
    }
    if layout.focused_at(index) && host.focus != c.editor {
        host.focus = c.editor
        let _ = send(host.window, "makeFirstResponder:", c.editor)
    } else if !layout.focused_at(index) && host.focus == c.editor && str.len(c.id) > 0 {
        host.focus = 0
        let _ = send(host.window, "makeFirstResponder:", host.root)
    }
}

fn mac_sync(mut host: MacHost) {
    if host.revision == host.win.paint_revision { return }
    host.revision = host.win.paint_revision
    let layout = host.win.layout
    var i = 0
    while i < host.controls.len() {
        var c = host.controls[i].control
        c.live = false
        i += 1
    }
    i = 0
    while i < layout.node_count() {
        let node = layout.node_at(i)
        let kind = control_kind(node)
        if str.len(kind) > 0 { sync_control(mut host, node, kind, i) }
        i += 1
    }
    var live = 0
    i = 0
    while i < host.controls.len() {
        let c = host.controls[i].control
        if c.live {
            if live != i { host.controls[live] = host.controls[i] }
            live += 1
        } else {
            if host.focus == c.editor { host.focus = 0 }
            dispose_control(c)
        }
        i += 1
    }
    while host.controls.len() > live { let _ = host.controls.pop() }
    let _ = send(host.root, "setNeedsDisplay:", 1)
    let _ = send(host.overlay, "setNeedsDisplay:", 1)
}

// AppKit dispatches these methods on the main thread. The root view also
// serves as its window's delegate and its text and script-message delegate.
fn mac_true(obj: i64, selector: i64) -> i64 { 1 }

fn mac_hit(view: i64, selector: i64, x: f64, y: f64) -> i64 {
    let previous = mac_enter()
    let host = mac_find(view)
    var target = 0
    if __mem.ptr_of(host) != 0 {
        let layout = host.win.layout
        var index = layout.hit_test(x, y)
        var i = 0
        while i < host.controls.len() && index >= 0 {
            let c = host.controls[i].control
            if c.index == index && c.view != 0 { index = -1 }
            i += 1
        }
        while index >= 0 {
            if layout.style_at(index).z_index > 0 { target = host.root; break }
            index = layout.parent_at(index)
        }
    }
    __cpu.set_thread_ptr(previous)
    target
}

fn geometry(obj: i64, property: str, bytes: i64, size: i64) -> bool {
    let value = send(obj, "valueForKey:", ns(property))
    if value == 0 { return false }
    let _ = send2(value, "getValue:size:", bytes, size)
    true
}

fn mac_mouse(view: i64, selector: i64, event: i64) {
    let previous = mac_enter()
    let host = mac_find(view)
    if __mem.ptr_of(host) != 0 && !host.closing {
        var win = host.win
        let point = __mem.stack_alloc(16)
        if selector == sel("mouseExited:") {
            grace_nui_window_hover_at(mut win, -1000000.0, -1000000.0)
            let _ = msg(msg(cls("NSCursor"), "arrowCursor"), "set")
        } else if geometry(event, "locationInWindow", point, 16) {
            let x = math.f64_from_bits(__mem.load_i64(point, 0))
            let y = (host.height as f64) - math.f64_from_bits(__mem.load_i64(point, 8))
            if selector == sel("mouseDown:") {
                let _ = send(host.window, "makeFirstResponder:", view)
                nui_pointer_down(mut win, x, y)
            } else if selector == sel("mouseUp:") {
                let _ = nui_pointer_up(mut win, x, y)
            } else if selector == sel("scrollWheel:") {
                let factor = if (msg(event, "hasPreciseScrollingDeltas") & 255) != 0 { -1.0 } else { -14.0 }
                let dx = factor * number(event, "scrollingDeltaX")
                let dy = factor * number(event, "scrollingDeltaY")
                grace_nui_window_scroll_at(mut win, x, y, dx, dy)
            } else {
                grace_nui_window_hover_at(mut win, x, y)
                var index = win.layout.hover_index()
                var hand = false
                while index >= 0 {
                    if win.layout.style_at(index).cursor_pointer != 0 { hand = true; break }
                    index = win.layout.parent_at(index)
                }
                let _ = msg(msg(cls("NSCursor"), if hand { "pointingHandCursor" } else { "arrowCursor" }), "set")
            }
        }
    }
    __cpu.set_thread_ptr(previous)
}

fn mac_key_name(code: i64, event: i64) -> str {
    if code == 36 || code == 76 { return "Enter" }
    if code == 53 { return "Escape" }
    if code == 48 { return "Tab" }
    if code == 51 { return "Backspace" }
    if code == 117 { return "Delete" }
    if code == 126 { return "ArrowUp" }
    if code == 125 { return "ArrowDown" }
    if code == 123 { return "ArrowLeft" }
    if code == 124 { return "ArrowRight" }
    if code == 115 { return "Home" }
    if code == 119 { return "End" }
    if code == 116 { return "PageUp" }
    if code == 121 { return "PageDown" }
    as_str(msg(event, "charactersIgnoringModifiers"))
}

fn mac_key(view: i64, selector: i64, event: i64) {
    let previous = mac_enter()
    var host = mac_find(view)
    if __mem.ptr_of(host) != 0 {
        let name = mac_key_name(msg(event, "keyCode") & 65535, event)
        // NSEvent flags 17..20 are Shift, Control, Option and Command.
        let mods = (msg(event, "modifierFlags") >> 17) & 15
        nui_dispatch_key(mut host.win, name, as_str(msg(event, "characters")), mods, selector == sel("keyDown:"))
    }
    __cpu.set_thread_ptr(previous)
}

fn mac_notification(view: i64, selector: i64, notification: i64) {
    let previous = mac_enter()
    var host = mac_find(view)
    if __mem.ptr_of(host) != 0 && !host.closing {
        var win = host.win
        if selector == sel("windowWillClose:") {
            host.closing = true
            grace_nui_window_close(mut win)
        } else {
            let bounds = __mem.stack_alloc(32)
            if geometry(view, "bounds", bounds, 32) {
                let w = math.f64_from_bits(__mem.load_i64(bounds, 16)) as i64
                let h = math.f64_from_bits(__mem.load_i64(bounds, 24)) as i64
                if w > 0 && h > 0 && (host.width != w || host.height != h) {
                    host.width = w
                    host.height = h
                    grace_nui_window_set_size(mut win, w, h)
                }
            }
            let scale = number(host.window, "backingScaleFactor")
            if scale > 0.0 && scale != win.scale { win.scale = scale; win.dirty = true }
            // A live resize enters its own AppKit tracking loop.
            if win.dirty || host.revision != win.paint_revision {
                nui_step(mut win, 0)
                mac_sync(mut host)
            }
        }
    }
    __cpu.set_thread_ptr(previous)
}

fn mac_quit(window: i64, selector: i64, sender: i64) {
    let previous = mac_enter()
    var host = mac_hosts
    if __mem.ptr_of(host) != 0 { grace_nui_app_quit(mut host.win.app) }
    __cpu.set_thread_ptr(previous)
}

fn mac_edit(view: i64, selector: i64, notification: i64) {
    let previous = mac_enter()
    var host = mac_find(view)
    if __mem.ptr_of(host) != 0 && !host.closing {
        let submit = selector == sel("graceSubmit:")
        let editor = if submit { notification } else { msg(notification, "object") }
        var i = 0
        while i < host.controls.len() {
            let c = host.controls[i].control
            if c.editor == editor && !c.syncing && c.live {
                if submit {
                    let _ = nui_submit_at(mut host.win, c.index)
                } else if selector == sel("controlTextDidChange:") || selector == sel("textDidChange:") {
                    let value = msg(editor, if str.eq(c.kind, "TextArea") { "string" } else { "stringValue" })
                    let _ = nui_type_into_at(mut host.win, c.index, as_str(value))
                } else if selector == sel("controlTextDidBeginEditing:") || selector == sel("textDidBeginEditing:") {
                    host.focus = editor
                    grace_nui_window_set_focus(mut host.win, c.id)
                } else if host.focus == editor {
                    host.focus = 0
                    grace_nui_window_set_focus(mut host.win, "")
                }
                break
            }
            i += 1
        }
    }
    __cpu.set_thread_ptr(previous)
}

fn mac_script(view: i64, selector: i64, controller: i64, message: i64) {
    let previous = mac_enter()
    var host = mac_find(view)
    if __mem.ptr_of(host) != 0 && !host.closing {
        let sender = msg(message, "webView")
        var i = 0
        while i < host.controls.len() {
            let c = host.controls[i].control
            if c.view == sender && str.eq(c.kind, "WebView") {
                let text = as_str(msg(msg(message, "body"), "description"))
                let _ = nui_webview_msg_at(mut host.win, c.index, text)
                break
            }
            i += 1
        }
    }
    __cpu.set_thread_ptr(previous)
}

fn install(class_ptr: i64, name: str, callback: i64, encoding: str) -> bool {
    (__mem.foreign_i64(mac_add_method, class_ptr, sel(name), callback, __mem.ptr_of(encoding)) & 255) != 0
}

fn mac_subclass(base: str, name: str) -> i64 {
    __mem.foreign_i64(mac_alloc_class, cls(base), __mem.ptr_of(name), 0)
}

static mut mac_window_class: i64 = 0

fn mac_register() -> bool {
    if mac_root_class != 0 { return true }
    let window = mac_subclass("NSWindow", "GraceNativeWindow")
    let root = mac_subclass("NSView", "GraceNativeView")
    let overlay = mac_subclass("NSView", "GraceNativeOverlay")
    if root == 0 || overlay == 0 || window == 0 { return false }
    let yes = __mem.addr_of(mac_true)
    let draw = __mem.addr_of(mac_draw)
    let mouse = __mem.addr_of(mac_mouse)
    let edit = __mem.addr_of(mac_edit)
    let notify = __mem.addr_of(mac_notification)
    let drawing = "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"
    let boolean = if ARCH_ARM64 == 0 { "c@:" } else { "B@:" }
    if !install(window, "canBecomeKeyWindow", yes, boolean) ||
       !install(window, "canBecomeMainWindow", yes, boolean) ||
       !install(window, "graceQuit:", __mem.addr_of(mac_quit), "v@:@") ||
       !install(root, "isFlipped", yes, boolean) ||
       !install(root, "acceptsFirstResponder", yes, boolean) ||
       !install(root, "drawRect:", draw, drawing) ||
       !install(overlay, "isFlipped", yes, boolean) ||
       !install(overlay, "drawRect:", draw, drawing) ||
       !install(overlay, "hitTest:", __mem.addr_of(mac_hit), "@@:{CGPoint=dd}") ||
       !install(root, "mouseDown:", mouse, "v@:@") ||
       !install(root, "mouseUp:", mouse, "v@:@") ||
       !install(root, "mouseDragged:", mouse, "v@:@") ||
       !install(root, "mouseMoved:", mouse, "v@:@") ||
       !install(root, "mouseEntered:", mouse, "v@:@") ||
       !install(root, "mouseExited:", mouse, "v@:@") ||
       !install(root, "scrollWheel:", mouse, "v@:@") ||
       !install(root, "keyDown:", __mem.addr_of(mac_key), "v@:@") ||
       !install(root, "keyUp:", __mem.addr_of(mac_key), "v@:@") ||
       !install(root, "windowDidResize:", notify, "v@:@") ||
       !install(root, "windowDidChangeBackingProperties:", notify, "v@:@") ||
       !install(root, "windowWillClose:", notify, "v@:@") ||
       !install(root, "controlTextDidBeginEditing:", edit, "v@:@") ||
       !install(root, "controlTextDidChange:", edit, "v@:@") ||
       !install(root, "controlTextDidEndEditing:", edit, "v@:@") ||
       !install(root, "textDidBeginEditing:", edit, "v@:@") ||
       !install(root, "textDidChange:", edit, "v@:@") ||
       !install(root, "textDidEndEditing:", edit, "v@:@") ||
       !install(root, "graceSubmit:", edit, "v@:@") ||
       !install(root, "userContentController:didReceiveScriptMessage:", __mem.addr_of(mac_script), "v@:@@") {
        return false
    }
    let _ = __mem.foreign_i64(mac_register_class, window)
    let _ = __mem.foreign_i64(mac_register_class, root)
    let _ = __mem.foreign_i64(mac_register_class, overlay)
    mac_window_class = window
    mac_root_class = root
    mac_overlay_class = overlay
    true
}

fn mac_menu_item(menu: i64, title: str, action: str, key: str) {
    let item = __mem.foreign_i64(mac_send, alloc("NSMenuItem"), sel("initWithTitle:action:keyEquivalent:"),
        ns(title), sel(action), ns(key))
    let _ = send(menu, "addItem:", item)
    release(item)
}

fn mac_submenu(bar: i64, title: str) -> i64 {
    let item = msg(alloc("NSMenuItem"), "init")
    let _ = send(bar, "addItem:", item)
    let menu = send(alloc("NSMenu"), "initWithTitle:", ns(title))
    let _ = send(item, "setSubmenu:", menu)
    release(item)
    release(menu)
    menu
}

fn mac_menu(app: i64, name: str) {
    let bar = msg(alloc("NSMenu"), "init")
    let main_menu = mac_submenu(bar, name)
    mac_menu_item(main_menu, str.concat("Quit ", name), "graceQuit:", "q")
    let file = mac_submenu(bar, "File")
    mac_menu_item(file, "Close", "performClose:", "w")
    let edit = mac_submenu(bar, "Edit")
    mac_menu_item(edit, "Undo", "undo:", "z")
    mac_menu_item(edit, "Cut", "cut:", "x")
    mac_menu_item(edit, "Copy", "copy:", "c")
    mac_menu_item(edit, "Paste", "paste:", "v")
    mac_menu_item(edit, "Select All", "selectAll:", "a")
    let _ = send(app, "setMainMenu:", bar)
    release(bar)
}

fn mac_mask(win: NuiWindow) -> i64 {
    var mask = 0
    if win.decorated && !str.eq(win.titlebar_style, "hidden") {
        mask = 7 // Titled, closable and miniaturizable
        if str.eq(win.titlebar_style, "unified") { mask = mask | 32768 }
    }
    if win.resizable { mask = mask | 8 }
    mask
}

fn mac_meta(mut host: MacHost) {
    let win = host.win
    let window = host.window
    let mask = mac_mask(win)
    if host.mask != mask {
        host.mask = mask
        let _ = send(window, "setStyleMask:", mask)
        let _ = send(window, "setTitlebarAppearsTransparent:", if (mask & 32768) != 0 { 1 } else { 0 })
    }
    if !str.eq(host.title, win.title) {
        host.title = win.title
        let _ = send(window, "setTitle:", ns(win.title))
    }
    let mode = if grace_nui_window_is_dark(win) { 1 } else { 2 }
    if host.appearance != mode {
        let name = if mode == 1 { "NSAppearanceNameDarkAqua" } else { "NSAppearanceNameAqua" }
        let _ = send(window, "setAppearance:", send(cls("NSAppearance"), "appearanceNamed:", ns(name)))
        host.appearance = mode
    }
    if win.min_width != host.min_w || win.min_height != host.min_h {
        host.min_w = win.min_width
        host.min_h = win.min_height
        let _ = pair(window, "setContentMinSize:", host.min_w as f64, host.min_h as f64)
    }
    if win.max_width != host.max_w || win.max_height != host.max_h {
        host.max_w = win.max_width
        host.max_h = win.max_height
        let w = if host.max_w > 0 { host.max_w as f64 } else { 1000000.0 }
        let h = if host.max_h > 0 { host.max_h as f64 } else { 1000000.0 }
        let _ = pair(window, "setContentMaxSize:", w, h)
    }
    if host.width != win.width || host.height != win.height {
        host.width = win.width
        host.height = win.height
        let _ = pair(window, "setContentSize:", host.width as f64, host.height as f64)
    }
}

fn mac_create(mut win: NuiWindow) -> bool {
    let w = win.width as f64
    let h = win.height as f64
    let mask = mac_mask(win)
    let window = rect_args(msg(mac_window_class, "alloc"),
        "initWithContentRect:styleMask:backing:defer:", 120.0, 120.0, w, h, mask, 2, 0)
    if window == 0 { return false }
    let _ = send(window, "setReleasedWhenClosed:", 0)
    let root = rect(msg(mac_root_class, "alloc"), "initWithFrame:", 0.0, 0.0, w, h)
    let overlay = rect(msg(mac_overlay_class, "alloc"), "initWithFrame:", 0.0, 0.0, w, h)
    var host = MacHost {
        win: (__mem.ptr_of(win) as NuiWindow), next: mac_hosts, window: window, root: root, overlay: overlay, controls: Vec[MacSlot].new(),
        revision: -1, mask: mask, width: win.width, height: win.height, min_w: 0, min_h: 0,
        max_w: 0, max_h: 0, title: "", appearance: 0, focus: 0, closing: false,
    }
    mac_hosts = host
    let _ = send(window, "setAcceptsMouseMovedEvents:", 1)
    if (mask & 32768) != 0 { let _ = send(window, "setTitlebarAppearsTransparent:", 1) }
    let _ = send(root, "setWantsLayer:", 1)
    let _ = send(root, "setAutoresizingMask:", 18)
    let _ = send(overlay, "setWantsLayer:", 1)
    let _ = send(overlay, "setAutoresizingMask:", 18)
    let _ = send(root, "addSubview:", overlay)
    // Enter/exit, motion, active in key window, tracking the visible rect.
    let tracking = rect_args(alloc("NSTrackingArea"),
        "initWithRect:options:owner:userInfo:", 0.0, 0.0, w, h, 0x223, root, 0)
    let _ = send(root, "addTrackingArea:", tracking)
    release(tracking)
    let _ = send(window, "setContentView:", root)
    let _ = send(window, "setDelegate:", root)
    let _ = msg(window, "center")
    let scale = number(window, "backingScaleFactor")
    if scale > 0.0 && scale != win.scale { win.scale = scale; win.dirty = true }
    nui_step(mut win, 0)
    mac_meta(mut host)
    let _ = send(window, "makeFirstResponder:", root)
    mac_sync(mut host)
    let _ = send(window, "makeKeyAndOrderFront:", 0)
    true
}

fn mac_dispose(mut host: MacHost) {
    let _ = send(host.window, "setDelegate:", 0)
    if !host.closing {
        host.closing = true
        let _ = msg(host.window, "close")
    }
    var i = 0
    while i < host.controls.len() {
        dispose_control(host.controls[i].control)
        i += 1
    }
    __rt.vec_free(host.controls)
    release(host.overlay)
    release(host.root)
    release(host.window)
}

// Walk the current set every frame so callbacks can create and close
// windows without mutating the native list while AppKit is dispatching.
fn mac_windows(mut a: NuiApp) -> bool {
    var previous = 0 as MacHost
    var host = mac_hosts
    while __mem.ptr_of(host) != 0 {
        let next = host.next
        if host.win.closed || a.quit {
            if __mem.ptr_of(previous) == 0 { mac_hosts = next }
            else { previous.next = next }
            mac_dispose(mut host)
        } else {
            mac_meta(mut host)
            mac_sync(mut host)
            previous = host
        }
        host = next
    }
    var win = a.first
    while __mem.ptr_of(win) != 0 && !a.quit {
        if !win.closed && !win.headless && __mem.ptr_of(mac_window(win)) == 0 {
            if !mac_create(mut win) { grace_nui_window_close(mut win) }
        }
        win = win.next
    }
    __mem.ptr_of(mac_hosts) != 0
}

fn mac_tick_appearance(mut a: NuiApp, app: i64, last: i64) -> i64 {
    let appearance = msg(app, "effectiveAppearance")
    if appearance == last { return last }
    let dark = str.contains(as_str(msg(appearance, "name")), "Dark")
    if dark != a.dark {
        a.dark = dark
        var win = a.first
        while __mem.ptr_of(win) != 0 {
            win.dirty = true
            win = win.next
        }
    }
    appearance
}

static mut mac_launched: bool = false

pub fn host_run(mut a: NuiApp) -> i64 {
    if a.quit || __mem.ptr_of(mac_hosts) != 0 { return 0 }
    var win = a.first
    while __mem.ptr_of(win) != 0 && (win.headless || win.closed) { win = win.next }
    if __mem.ptr_of(win) == 0 { return 0 }
    if !mac_init() {
        let _ = grace_nui_app_run_frames(mut a, 0, 0)
        return 0
    }
    mac_tls = __cpu.thread_ptr()
    let outer = pool()
    if mac_install_measure() {
        var dirty = a.first
        while __mem.ptr_of(dirty) != 0 {
            if dirty.renders > 0 { nui_layout(mut dirty, false) }
            dirty = dirty.next
        }
    }
    let app = msg(cls("NSApplication"), "sharedApplication")
    if app == 0 || !mac_register() { drain(outer); return 1 }
    let _ = send(app, "setActivationPolicy:", 0)
    mac_menu(app, a.name)
    if !mac_launched {
        let _ = msg(app, "finishLaunching")
        mac_launched = true
    }
    var appearance = mac_tick_appearance(mut a, app, 0)
    var open = mac_windows(mut a)
    if open { let _ = send(app, "activateIgnoringOtherApps:", 1) }
    var last = time.now_ns()
    while open && !a.quit {
        let token = pool()
        let deadline = scalar(cls("NSDate"), "dateWithTimeIntervalSinceNow:", 0.016)
        let event = __mem.foreign_i64(mac_send, app, sel("nextEventMatchingMask:untilDate:inMode:dequeue:"),
            -1, deadline, mac_default_mode, 1)
        if event != 0 { let _ = send(app, "sendEvent:", event) }
        let elapsed = (time.now_ns() - last) / 1000000
        last += elapsed * 1000000
        appearance = mac_tick_appearance(mut a, app, appearance)
        if !a.quit { nui_frame(mut a, elapsed) }
        open = mac_windows(mut a)
        let _ = msg(app, "updateWindows")
        drain(token)
    }
    while __mem.ptr_of(mac_hosts) != 0 {
        var host = mac_hosts
        mac_hosts = host.next
        mac_dispose(mut host)
    }
    drain(outer)
    0
}

// WKWebView's remote layer isn't part of cacheDisplayInRect:. Ask WebKit
// for an NSImage before capturing. Its completion is a copied Objective-C
// block, with one pointer-sized capture and an immutable process-lifetime
// descriptor. Both the waiter and callback run on the main thread.
static mut mac_snapshot_desc: i64 = 0

fn mac_snapshot_done(block_ptr: i64, image: i64, error: i64) {
    let previous = mac_enter()
    let state = __mem.load_i64(block_ptr, 32)
    if __mem.load_i64(state, 0) == -1 {
        // The waiter timed out. Only this completion can still see state.
        grace_free(state)
    } else {
        __mem.store_i64(state, 8, msg(image, "retain"))
        __mem.store_i64(state, 0, 1)
    }
    __cpu.set_thread_ptr(previous)
}

fn mac_snapshot(view: i64) -> i64 {
    let isa = mac_symbol("_NSConcreteStackBlock")
    if isa == 0 { return 0 }
    if mac_snapshot_desc == 0 {
        mac_snapshot_desc = grace_calloc(1, 16)
        __mem.store_i64(mac_snapshot_desc, 8, 40)
    }
    let state = grace_calloc(1, 16)
    let block_ptr = __mem.stack_alloc(40)
    __mem.store_i64(block_ptr, 0, isa)
    __mem.store_i64(block_ptr, 8, 0) // flags and reserved
    __mem.store_i64(block_ptr, 16, __mem.addr_of(mac_snapshot_done))
    __mem.store_i64(block_ptr, 24, mac_snapshot_desc)
    __mem.store_i64(block_ptr, 32, state)
    let _ = send2(view, "takeSnapshotWithConfiguration:completionHandler:", 0, block_ptr)
    let runloop = msg(cls("NSRunLoop"), "currentRunLoop")
    let deadline = time.now_ns() + 1500000000
    while __mem.load_i64(state, 0) == 0 && time.now_ns() < deadline {
        let until = scalar(cls("NSDate"), "dateWithTimeIntervalSinceNow:", 0.01)
        let _ = send2(runloop, "runMode:beforeDate:", mac_default_mode, until)
    }
    if __mem.load_i64(state, 0) == 0 {
        __mem.store_i64(state, 0, -1)
        return 0
    }
    let image = __mem.load_i64(state, 8)
    grace_free(state)
    image
}

fn capture_webviews(host: MacHost, start: bool) {
    var i = 0
    while i < host.controls.len() {
        var c = host.controls[i].control
        if str.eq(c.kind, "WebView") && c.view != 0 {
            if start && (msg(c.container, "isHidden") & 255) == 0 {
                c.image = mac_snapshot(c.view)
                if c.image != 0 { let _ = send(c.container, "setHidden:", 1) }
            } else if !start && c.image != 0 {
                let _ = send(c.container, "setHidden:", 0)
                release(c.image)
                c.image = 0
            }
        }
        i += 1
    }
}

static mut mac_capturing: bool = false

pub fn host_screenshot(mut win: NuiWindow, path: str) -> bool {
    var host = mac_window(win)
    if __mem.ptr_of(host) == 0 || win.closed || str.len(path) == 0 || mac_capturing { return false }
    mac_capturing = true
    let token = pool()
    nui_step(mut win, 0)
    mac_meta(mut host)
    mac_sync(mut host)
    let w = host.width as f64
    let h = host.height as f64
    let _ = msg(host.root, "displayIfNeeded")
    let bitmap = rect(host.root, "bitmapImageRepForCachingDisplayInRect:", 0.0, 0.0, w, h)
    var ok = false
    if bitmap != 0 {
        capture_webviews(host, true)
        let _ = rect_args(host.root, "cacheDisplayInRect:toBitmapImageRep:", 0.0, 0.0, w, h, bitmap, 0, 0)
        capture_webviews(host, false)
        let png = send2(bitmap, "representationUsingType:properties:", 4, msg(cls("NSDictionary"), "dictionary"))
        ok = (send2(png, "writeToFile:atomically:", ns(path), 1) & 255) != 0
    }
    drain(token)
    mac_capturing = false
    ok
}
