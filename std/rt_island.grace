//! Host interface of a standalone module (`--target wasm32`). The compiler
//! binds `dom`, `canvas`, `wasm` and `mem` to this module. Every function is an
//! import that the module lists only when it uses it, except for the slots of
//! `wasm.state_*` and `mem.*`, which are in linear memory.

use std.rt_alloc.{grace_trap}

// The backend drops the prefix and imports these from `env`. A string crosses
// as an i32 address and an i32 byte length, every other argument as an i64.
extern "C" {
    fn grace_env_dom_set_text(sel: i64, sel_len: i64, text: i64, text_len: i64)
    fn grace_env_dom_set_html(sel: i64, sel_len: i64, html: i64, html_len: i64)
    fn grace_env_dom_set_i64(sel: i64, sel_len: i64, value: i64)
    fn grace_env_dom_set_fixed1(sel: i64, sel_len: i64, value: i64, unit: i64, unit_len: i64)
    fn grace_env_dom_set_attr(sel: i64, sel_len: i64, name: i64, name_len: i64, value: i64, value_len: i64)
    fn grace_env_dom_set_style(sel: i64, sel_len: i64, name: i64, name_len: i64, value: i64, value_len: i64)
    fn grace_env_dom_set_width_pct(sel: i64, sel_len: i64, tenths: i64)
    fn grace_env_dom_set_class(sel: i64, sel_len: i64, name: i64, name_len: i64, on: i64)
    fn grace_env_canvas_clear(w: i64, h: i64, color: i64, color_len: i64)
    fn grace_env_canvas_rect(x: i64, y: i64, w: i64, h: i64, color: i64, color_len: i64)
    fn grace_env_canvas_round_rect(x: i64, y: i64, w: i64, h: i64, r: i64, color: i64, color_len: i64)
    fn grace_env_canvas_stroke_rect(x: i64, y: i64, w: i64, h: i64, line: i64, color: i64, color_len: i64)
    fn grace_env_canvas_circle(x: i64, y: i64, r: i64, color: i64, color_len: i64)
    fn grace_env_canvas_glow(x: i64, y: i64, r: i64, alpha: i64, color: i64, color_len: i64)
    fn grace_env_canvas_alpha_rect(x: i64, y: i64, w: i64, h: i64, alpha: i64, color: i64, color_len: i64)
    fn grace_env_canvas_line(x1: i64, y1: i64, x2: i64, y2: i64, line: i64, color: i64, color_len: i64)
    fn grace_env_canvas_text(x: i64, y: i64, size: i64, color: i64, color_len: i64, text: i64, text_len: i64)
    fn grace_env_canvas_text_right(x: i64, y: i64, size: i64, color: i64, color_len: i64, text: i64, text_len: i64)
    fn grace_env_canvas_text_i64(x: i64, y: i64, size: i64, color: i64, color_len: i64, value: i64)
    fn grace_env_log_i64(value: i64)
    fn grace_env_now_ms() -> i64
    // Address of `SLOTS` zeroed words that the backend reserves on first use.
    fn grace_wasm_slots() -> i64
}

const STATE_SLOTS: i64 = 1024
const SLOTS: i64 = 13312 // the state slots, followed by 12288 for `mem`

// Out of range is a trap. Both counts are what the address space held before
// slots moved to reserved storage.
fn slot(first: i64, count: i64, i: i64) -> i64 {
    if i < 0 || i >= count { grace_trap(__mem.ptr_of("index_oob"), __mem.ptr_of("island slot out of range")) }
    grace_wasm_slots() + (first + i) * 8
}

// Names, colors and labels are short, so a loop over bytes is enough here and
// keeps the vectorized search of `std.str` out of the module.
@noinline
fn length(s: str) -> i64 {
    let at = __mem.ptr_of(s)
    if at == 0 { return 0 }
    var n = 0
    while __mem.load_u8(at, n) != 0 { n += 1 }
    n
}

/// Returns the value of persistent slot `i`, zero until it is set.
pub fn state_get(i: i64) -> i64 { __mem.load_i64(slot(0, STATE_SLOTS, i)) }
/// Sets persistent slot `i`.
pub fn state_set(i: i64, value: i64) { __mem.store_i64(slot(0, STATE_SLOTS, i), 0, value) }
/// Returns word `i` of scratch memory.
pub fn load(i: i64) -> i64 { __mem.load_i64(slot(STATE_SLOTS, SLOTS - STATE_SLOTS, i)) }
/// Sets word `i` of scratch memory.
pub fn store(i: i64, value: i64) { __mem.store_i64(slot(STATE_SLOTS, SLOTS - STATE_SLOTS, i), 0, value) }

pub fn log_i64(value: i64) { grace_env_log_i64(value) }
pub fn now_ms() -> i64 { grace_env_now_ms() }

@noinline
pub fn set_text(sel: str, text: str) {
    grace_env_dom_set_text(__mem.ptr_of(sel), length(sel), __mem.ptr_of(text), length(text))
}
@noinline
pub fn set_html(sel: str, html: str) {
    grace_env_dom_set_html(__mem.ptr_of(sel), length(sel), __mem.ptr_of(html), length(html))
}
@noinline
pub fn set_i64(sel: str, value: i64) {
    grace_env_dom_set_i64(__mem.ptr_of(sel), length(sel), value)
}
/// Shows `value / 10` with one decimal, followed by `unit`.
@noinline
pub fn set_fixed1(sel: str, value: i64, unit: str) {
    grace_env_dom_set_fixed1(__mem.ptr_of(sel), length(sel), value, __mem.ptr_of(unit), length(unit))
}
@noinline
pub fn set_attr(sel: str, name: str, value: str) {
    grace_env_dom_set_attr(__mem.ptr_of(sel), length(sel), __mem.ptr_of(name), length(name), __mem.ptr_of(value), length(value))
}
@noinline
pub fn set_style(sel: str, name: str, value: str) {
    grace_env_dom_set_style(__mem.ptr_of(sel), length(sel), __mem.ptr_of(name), length(name), __mem.ptr_of(value), length(value))
}
/// Sets the width to `tenths / 10` percent.
@noinline
pub fn set_width_pct(sel: str, tenths: i64) {
    grace_env_dom_set_width_pct(__mem.ptr_of(sel), length(sel), tenths)
}
// `on` is a `bool` or an integer.
@noinline
pub fn set_class[T](sel: str, name: str, on: T) {
    grace_env_dom_set_class(__mem.ptr_of(sel), length(sel), __mem.ptr_of(name), length(name), on as i64)
}

@noinline
pub fn clear(w: i64, h: i64, color: str) {
    grace_env_canvas_clear(w, h, __mem.ptr_of(color), length(color))
}
@noinline
pub fn rect(x: i64, y: i64, w: i64, h: i64, color: str) {
    grace_env_canvas_rect(x, y, w, h, __mem.ptr_of(color), length(color))
}
@noinline
pub fn round_rect(x: i64, y: i64, w: i64, h: i64, r: i64, color: str) {
    grace_env_canvas_round_rect(x, y, w, h, r, __mem.ptr_of(color), length(color))
}
@noinline
pub fn stroke_rect(x: i64, y: i64, w: i64, h: i64, line: i64, color: str) {
    grace_env_canvas_stroke_rect(x, y, w, h, line, __mem.ptr_of(color), length(color))
}
@noinline
pub fn circle(x: i64, y: i64, r: i64, color: str) {
    grace_env_canvas_circle(x, y, r, __mem.ptr_of(color), length(color))
}
@noinline
pub fn glow(x: i64, y: i64, r: i64, alpha: i64, color: str) {
    grace_env_canvas_glow(x, y, r, alpha, __mem.ptr_of(color), length(color))
}
@noinline
pub fn alpha_rect(x: i64, y: i64, w: i64, h: i64, alpha: i64, color: str) {
    grace_env_canvas_alpha_rect(x, y, w, h, alpha, __mem.ptr_of(color), length(color))
}
@noinline
pub fn line(x1: i64, y1: i64, x2: i64, y2: i64, line: i64, color: str) {
    grace_env_canvas_line(x1, y1, x2, y2, line, __mem.ptr_of(color), length(color))
}
@noinline
pub fn text(x: i64, y: i64, size: i64, color: str, text: str) {
    grace_env_canvas_text(x, y, size, __mem.ptr_of(color), length(color), __mem.ptr_of(text), length(text))
}
@noinline
pub fn text_right(x: i64, y: i64, size: i64, color: str, text: str) {
    grace_env_canvas_text_right(x, y, size, __mem.ptr_of(color), length(color), __mem.ptr_of(text), length(text))
}
@noinline
pub fn text_i64(x: i64, y: i64, size: i64, color: str, value: i64) {
    grace_env_canvas_text_i64(x, y, size, __mem.ptr_of(color), length(color), value)
}
