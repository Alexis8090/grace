//! Pure Grace styles and rendering for std.web_pure.PureUiNode.
//! The native UI shares these styles and this layout engine with explicit
//! node builders. Use decimal literals for f64 arguments.
//!
//!     var root = PureUiNode.elem("VStack", "root", "")
//!     PureStyle.new().fill().p(16.0).apply(mut root)
//!     root.append_text("Hello")
//!     let html = ui_pure.render_ssr(root)
//!     let layout = PureLayout.compute(root, 800.0, 600.0)
//!
//! Styles use a single-threaded arena. Reuse style handles between renders,
//! or reset_styles() when all styled trees for a session have been discarded.

use std.str
use std.math
use std.collections.{HashSet, HashMap, StrMap}
use std.web_pure
use std.web_pure.{PureUiNode}

// ===========================================================================
// 1. Public Modifier Constants & Low-Level Numeric / String Helpers
// ===========================================================================

/// Modifier key bitmask: Shift.
pub const MOD_SHIFT: i64 = 1
/// Modifier key bitmask: Control.
pub const MOD_CTRL: i64  = 2
/// Modifier key bitmask: Alt / Option.
pub const MOD_ALT: i64   = 4
/// Modifier key bitmask: Super / Command.
pub const MOD_META: i64  = 8

@inline
fn ui_clamp_f64(v: f64, lo: f64, hi: f64) -> f64 {
    if v < lo { return lo }
    if v > hi { return hi }
    v
}

@inline
fn ui_fmin(a: f64, b: f64) -> f64 {
    if a < b { a } else { b }
}

@inline
fn ui_fmax(a: f64, b: f64) -> f64 {
    if a > b { a } else { b }
}

@inline
fn ui_fabs(a: f64) -> f64 {
    if a < 0.0 { -a } else { a }
}

@inline
fn ui_round_i64(x: f64) -> i64 {
    math.round(x) as i64
}

@inline
fn ui_hex_nibble(ch: i64) -> i64 {
    if ch >= 48 && ch <= 57 { return ch - 48 }
    if ch >= 97 && ch <= 102 { return 10 + (ch - 97) }
    if ch >= 65 && ch <= 70 { return 10 + (ch - 65) }
    -1
}

fn ui_push_hex2(mut sb: StringBuilder, v: i64) {
    let hex = "0123456789abcdef"
    let hi = (v >> 4) & 15
    let lo = v & 15
    sb.push_byte(str.byte_at(hex, hi))
    sb.push_byte(str.byte_at(hex, lo))
}

fn ui_push_escaped_html(mut sb: StringBuilder, s: str) {
    let n = str.len(s)
    var i: i64 = 0
    while i < n {
        let c = str.byte_at(s, i)
        if c == 38 { sb.push_str("&amp;") }
        else if c == 60 { sb.push_str("&lt;") }
        else if c == 62 { sb.push_str("&gt;") }
        else if c == 34 { sb.push_str("&quot;") }
        else if c == 39 { sb.push_str("&#39;") }
        else { sb.push_byte(c) }
        i += 1
    }
}

fn ui_push_json_str(mut sb: StringBuilder, s: str) {
    if !str.is_valid_utf8(s) {
        ui_push_json_str(mut sb, Bytes.from_str(s).to_str_lossy())
        return
    }
    sb.push_byte(34) // '"'
    let n = str.len(s)
    var i: i64 = 0
    while i < n {
        let c = str.byte_at(s, i)
        if c == 34 { sb.push_str("\\\"") }
        else if c == 92 { sb.push_str("\\\\") }
        else if c == 10 { sb.push_str("\\n") }
        else if c == 13 { sb.push_str("\\r") }
        else if c == 9 { sb.push_str("\\t") }
        else if c == 8 { sb.push_str("\\b") }
        else if c == 12 { sb.push_str("\\f") }
        else if c < 32 {
            sb.push_str("\\u00")
            ui_push_hex2(mut sb, c)
        } else {
            sb.push_byte(c)
        }
        i += 1
    }
    sb.push_byte(34)
}

fn ui_push_num_trimmed(mut sb: StringBuilder, v: f64, prec: i64) {
    if ui_fabs(v) < 0.000001 {
        sb.push_byte(48) // '0'
        return
    }
    let raw = str.from_f64(v, prec)
    let dot = str.find(raw, ".")
    if dot < 0 {
        sb.push_str(raw)
        return
    }
    var end = str.len(raw)
    while end > dot && str.byte_at(raw, end - 1) == 48 {
        end -= 1
    }
    if end > 0 && str.byte_at(raw, end - 1) == 46 {
        end -= 1
    }
    if end == 0 {
        sb.push_byte(48)
    } else {
        sb.push_slice(raw, 0, end)
    }
}

// ===========================================================================
// 2. Packed 64-Bit RGBA Color (`PureColor`)
// ===========================================================================
// Bit layout: bit 32 = set flag, bits 24..31 = R, 16..23 = G, 8..15 = B, 0..7 = A

const COLOR_SET_BIT: i64 = 4294967296 // 1 << 32

fn color_pack_u8(r0: i64, g0: i64, b0: i64, a0: i64) -> i64 {
    var r = r0
    var g = g0
    var b = b0
    var a = a0
    if r < 0 { r = 0 } else if r > 255 { r = 255 }
    if g < 0 { g = 0 } else if g > 255 { g = 255 }
    if b < 0 { b = 0 } else if b > 255 { b = 255 }
    if a < 0 { a = 0 } else if a > 255 { a = 255 }
    COLOR_SET_BIT | (r << 24) | (g << 16) | (b << 8) | a
}

fn color_is_set(packed: i64) -> bool {
    (packed & COLOR_SET_BIT) != 0
}

pub fn color_push_css(mut sb: StringBuilder, packed: i64) {
    if !color_is_set(packed) {
        sb.push_str("transparent")
        return
    }
    let a = packed & 255
    if a == 0 {
        sb.push_str("transparent")
        return
    }
    let r = (packed >> 24) & 255
    let g = (packed >> 16) & 255
    let b = (packed >> 8) & 255
    if a >= 255 {
        sb.push_byte(35) // '#'
        ui_push_hex2(mut sb, r)
        ui_push_hex2(mut sb, g)
        ui_push_hex2(mut sb, b)
    } else {
        sb.push_str("rgba(")
        sb.push_i64(r)
        sb.push_byte(44)
        sb.push_i64(g)
        sb.push_byte(44)
        sb.push_i64(b)
        sb.push_byte(44)
        sb.push_str(str.from_f64((a as f64) / 255.0, 3))
        sb.push_byte(41)
    }
}

// parse_f64_or accepts valid prefixes. Require a complete decimal component.
fn ui_decimal(s: str) -> bool {
    var i: i64 = 0
    let n = str.len(s)
    if n > 0 && (s[0] == 43 || s[0] == 45) { i += 1 }
    var digits = false
    var dot = false
    while i < n {
        let c = s[i]
        if c >= 48 && c <= 57 { digits = true }
        else if c == 46 && !dot { dot = true }
        else { return false }
        i += 1
    }
    digits
}

fn color_parse_packed(raw: str) -> i64 {
    let s = str.to_lower(str.trim(raw))
    let n = str.len(s)
    if n == 0 { return 0 }
    if str.eq(s, "transparent") { return color_pack_u8(0, 0, 0, 0) }
    if str.eq(s, "white") { return color_pack_u8(255, 255, 255, 255) }
    if str.eq(s, "black") { return color_pack_u8(0, 0, 0, 255) }

    if str.byte_at(s, 0) == 35 { // '#'
        let hl = n - 1
        if hl == 3 || hl == 4 {
            let r = ui_hex_nibble(str.byte_at(s, 1))
            let g = ui_hex_nibble(str.byte_at(s, 2))
            let b = ui_hex_nibble(str.byte_at(s, 3))
            let a = if hl == 4 { ui_hex_nibble(str.byte_at(s, 4)) } else { 15 }
            if r >= 0 && g >= 0 && b >= 0 && a >= 0 {
                return color_pack_u8(r * 17, g * 17, b * 17, a * 17)
            }
        } else if hl == 6 || hl == 8 {
            let r0 = ui_hex_nibble(str.byte_at(s, 1))
            let r1 = ui_hex_nibble(str.byte_at(s, 2))
            let g0 = ui_hex_nibble(str.byte_at(s, 3))
            let g1 = ui_hex_nibble(str.byte_at(s, 4))
            let b0 = ui_hex_nibble(str.byte_at(s, 5))
            let b1 = ui_hex_nibble(str.byte_at(s, 6))
            let a0 = if hl == 8 { ui_hex_nibble(str.byte_at(s, 7)) } else { 15 }
            let a1 = if hl == 8 { ui_hex_nibble(str.byte_at(s, 8)) } else { 15 }
            if r0 >= 0 && r1 >= 0 && g0 >= 0 && g1 >= 0 && b0 >= 0 && b1 >= 0 && a0 >= 0 && a1 >= 0 {
                return color_pack_u8((r0 << 4) | r1, (g0 << 4) | g1, (b0 << 4) | b1, (a0 << 4) | a1)
            }
        }
        return 0
    }

    if str.starts_with(s, "rgb(") || str.starts_with(s, "rgba(") {
        if s[n - 1] != 41 { return 0 }
        let rgba = str.starts_with(s, "rgba(")
        let start = if rgba { 5 } else { 4 }
        let parts = str.split(str.slice(s, start, n - 1), ",")
        let count = if rgba { 4 } else { 3 }
        if parts.len() != count { return 0 }
        var packed = COLOR_SET_BIT
        var i: i64 = 0
        while i < count {
            let component = str.trim(parts.get(i))
            if !ui_decimal(component) { return 0 }
            var v = str.parse_f64_or(component, 0.0)
            if i == 3 { v *= 255.0 }
            packed = packed | (ui_round_i64(ui_clamp_f64(v, 0.0, 255.0)) << (24 - i * 8))
            i += 1
        }
        if !rgba { packed = packed | 255 }
        return packed
    }
    0
}

/// Packed RGBA color value (`PureColor.hex(0x6366f1)`, `PureColor.rgba(...)`, `PureColor.parse(...)`).
pub struct PureColor {
    pub packed: i64,
}

impl PureColor {
    /// Creates an opaque sRGB color from a 24-bit hex integer (`0xRRGGBB`).
    pub fn hex(rgb: i64) -> PureColor {
        frame_color(color_pack_u8((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255, 255))
    }

    /// Creates an sRGB color with alpha from a 32-bit hex integer (`0xRRGGBBAA`).
    pub fn hexa(rgba: i64) -> PureColor {
        frame_color(color_pack_u8((rgba >> 24) & 255, (rgba >> 16) & 255, (rgba >> 8) & 255, rgba & 255))
    }

    /// Creates an opaque sRGB color from channel values in `0..255`.
    pub fn rgb(r: i64, g: i64, b: i64) -> PureColor {
        frame_color(color_pack_u8(r, g, b, 255))
    }

    /// Creates an sRGB color from `r, g, b` (`0..255`) and alpha `a` (`0.0..1.0`).
    pub fn rgba(r: i64, g: i64, b: i64, a: f64) -> PureColor {
        let ai = ui_round_i64(ui_clamp_f64(a, 0.0, 1.0) * 255.0)
        frame_color(color_pack_u8(r, g, b, ai))
    }

    /// Parses black, white, transparent, hex and comma-separated decimal colors (`"#rgb"`, `"#rrggbb"`, `"#rrggbbaa"`, `"rgb(...)"`, `"rgba(...)"`).
    pub fn parse(s: str) -> PureColor {
        frame_color(color_parse_packed(s))
    }

    /// Returns opaque white (`#ffffff`).
    pub fn white() -> PureColor {
        frame_color(color_pack_u8(255, 255, 255, 255))
    }

    /// Returns opaque black (`#000000`).
    pub fn black() -> PureColor {
        frame_color(color_pack_u8(0, 0, 0, 255))
    }

    /// Returns fully transparent black.
    pub fn transparent() -> PureColor {
        frame_color(color_pack_u8(0, 0, 0, 0))
    }

    /// Returns a copy of this color with alpha set to `a` (`0.0..1.0`).
    pub fn alpha(self, a: f64) -> PureColor {
        let r = (self.packed >> 24) & 255
        let g = (self.packed >> 16) & 255
        let b = (self.packed >> 8) & 255
        let ai = ui_round_i64(ui_clamp_f64(a, 0.0, 1.0) * 255.0)
        frame_color(color_pack_u8(r, g, b, ai))
    }

    /// Returns `true` if this color is explicitly set.
    pub fn is_set(self) -> bool {
        color_is_set(self.packed)
    }

    /// Returns red channel (`0..255`).
    pub fn r_u8(self) -> i64 { (self.packed >> 24) & 255 }
    /// Returns green channel (`0..255`).
    pub fn g_u8(self) -> i64 { (self.packed >> 16) & 255 }
    /// Returns blue channel (`0..255`).
    pub fn b_u8(self) -> i64 { (self.packed >> 8) & 255 }
    /// Returns alpha channel (`0..255`).
    pub fn a_u8(self) -> i64 { self.packed & 255 }

    /// Formats this color as a CSS hex or `rgba(...)` string.
    pub fn to_css(self) -> str {
        var sb = StringBuilder.with_capacity(32)
        color_push_css(mut sb, self.packed)
        sb.finish()
    }
}

// ===========================================================================
// 3. Style Constants, Immutable Order-Independent `PureStyle` Arena
// ===========================================================================

const DIR_COL: i64   = 0
const DIR_ROW: i64   = 1
const JUSTIFY_START: i64   = 0
const JUSTIFY_CENTER: i64  = 1
const JUSTIFY_END: i64     = 2
const JUSTIFY_BETWEEN: i64 = 3
const JUSTIFY_AROUND: i64  = 4
const JUSTIFY_EVENLY: i64  = 5

const ALIGN_STRETCH: i64 = 0
const ALIGN_START: i64   = 1
const ALIGN_CENTER: i64  = 2
const ALIGN_END: i64     = 3
const ALIGN_AUTO: i64    = 4

const DIM_AUTO: i64 = 0
const DIM_PX: i64   = 1
const DIM_PCT: i64  = 2

const OVERFLOW_HIDDEN: i64  = 1
const OVERFLOW_SCROLL: i64  = 2

const POS_RELATIVE: i64 = 0
const POS_ABSOLUTE: i64 = 1

const TEXT_LEFT: i64   = 0
const TEXT_CENTER: i64 = 1
const TEXT_RIGHT: i64  = 2

// Bitmask bits for StyleBase (0..63, split into mask_lo 0..31 and mask_hi 32..63 for signed-safe ops)
const SB_HIDDEN: i64         = 0
const SB_DIR: i64            = 1
const SB_WRAP: i64           = 2
const SB_JUSTIFY: i64        = 3
const SB_ALIGN_ITEMS: i64    = 4
const SB_ALIGN_SELF: i64     = 5
const SB_POSITION: i64       = 6
const SB_TOP: i64            = 7
const SB_RIGHT: i64          = 8
const SB_BOTTOM: i64         = 9
const SB_LEFT: i64           = 10
const SB_Z_INDEX: i64        = 11
const SB_OVERFLOW: i64       = 12
const SB_CURSOR_PTR: i64     = 13
const SB_POINTER_NONE: i64   = 14
const SB_FLEX_GROW: i64      = 15
const SB_FLEX_SHRINK: i64    = 16
const SB_FLEX_BASIS: i64     = 17
const SB_W: i64              = 18
const SB_H: i64              = 19
const SB_MIN_W: i64          = 20
const SB_MAX_W: i64          = 21
const SB_MIN_H: i64          = 22
const SB_MAX_H: i64          = 23
const SB_PT: i64             = 24
const SB_PR: i64             = 25
const SB_PB: i64             = 26
const SB_PL: i64             = 27
const SB_MT: i64             = 28
const SB_MR: i64             = 29
const SB_MB: i64             = 30
const SB_ML: i64             = 31
const SB_GAP_X: i64          = 32
const SB_GAP_Y: i64          = 33
const SB_BG: i64             = 34
const SB_GRAD: i64           = 35
const SB_COLOR: i64          = 36
const SB_RADIUS: i64         = 37
const SB_BORDER_T: i64       = 38
const SB_BORDER_R: i64       = 39
const SB_BORDER_B: i64       = 40
const SB_BORDER_L: i64       = 41
const SB_BORDER_COLOR: i64   = 42
const SB_SHADOW: i64         = 43
const SB_FONT_SIZE: i64      = 44
const SB_FONT_WEIGHT: i64    = 45
const SB_FONT_MONO: i64      = 46
const SB_TEXT_ALIGN: i64     = 47
const SB_TRUNCATE: i64       = 48
const SB_OPACITY: i64        = 49
const SB_SCALE: i64          = 50
const SB_TRANSLATE: i64      = 51
const SB_ROTATE: i64         = 52
const SB_TRANSITION: i64     = 53
const SB_SPRING: i64         = 54
const SB_LETTER_SPACING: i64 = 55
const SB_LINE_HEIGHT: i64    = 56
const SB_FS_CLAMP: i64       = 57
const SB_PX_CLAMP: i64       = 58
const SB_PT_CLAMP: i64       = 59
const SB_PB_CLAMP: i64       = 60
const SB_GAP_CLAMP: i64      = 61
const SB_ML_EM: i64          = 62
const SB_STICKY: i64         = 63

const ST_HOVER: i64        = 0
const ST_ACTIVE: i64       = 1
const ST_FOCUS: i64        = 2
const ST_DARK: i64         = 3
const ST_LIGHT: i64        = 4
const ST_DARK_HOVER: i64   = 5
const ST_DARK_ACTIVE: i64  = 6
const ST_DARK_FOCUS: i64   = 7
const ST_LIGHT_HOVER: i64  = 8
const ST_LIGHT_ACTIVE: i64 = 9
const ST_LIGHT_FOCUS: i64  = 10

// Scalar fields allow inline storage in Vec[StyleBase].
pub struct StyleBase {
    pub mask_lo: i64,
    pub mask_hi: i64,
    pub hidden: i64,
    pub dir: i64,
    pub wrap: i64,
    pub justify: i64,
    pub align_items: i64,
    pub align_self: i64,
    pub position: i64,
    pub overflow_mode: i64,
    pub cursor_pointer: i64,
    pub pointer_none: i64,
    pub radius_full: i64,
    pub shadow_mode: i64,
    pub font_mono: i64,
    pub text_align: i64,
    pub truncate: i64,
    pub use_spring: i64,
    pub z_index: i64,
    pub font_weight: i64,
    pub flex_basis_kind: i64,
    pub w_kind: i64,
    pub h_kind: i64,
    pub min_w_kind: i64,
    pub max_w_kind: i64,
    pub min_h_kind: i64,
    pub max_h_kind: i64,
    pub flex_grow: f64,
    pub flex_shrink: f64,
    pub flex_basis_val: f64,
    pub w_val: f64,
    pub h_val: f64,
    pub min_w_val: f64,
    pub max_w_val: f64,
    pub min_h_val: f64,
    pub max_h_val: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
    pub left: f64,
    pub pad_t: f64,
    pub pad_r: f64,
    pub pad_b: f64,
    pub pad_l: f64,
    pub mar_t: f64,
    pub mar_r: f64,
    pub mar_b: f64,
    pub mar_l: f64,
    pub gap_x: f64,
    pub gap_y: f64,
    pub grad_angle: f64,
    pub bdr_t: f64,
    pub bdr_r: f64,
    pub bdr_b: f64,
    pub bdr_l: f64,
    pub radius: f64,
    pub shadow_x: f64,
    pub shadow_y: f64,
    pub shadow_blur: f64,
    pub font_size: f64,
    pub letter_spacing: f64,
    pub line_height: f64,
    pub opacity: f64,
    pub scale: f64,
    pub translate_x: f64,
    pub translate_y: f64,
    pub rotate_deg: f64,
    pub transition_ms: f64,
    pub spring_stiffness: f64,
    pub spring_damping: f64,
    pub bg: i64,
    pub grad_from: i64,
    pub grad_to: i64,
    pub color: i64,
    pub border_color: i64,
    pub shadow_color: i64,
    pub fs_c_lo: f64,
    pub fs_c_vw: f64,
    pub fs_c_hi: f64,
    pub px_c_lo: f64,
    pub px_c_vw: f64,
    pub px_c_hi: f64,
    pub pt_c_lo: f64,
    pub pt_c_vw: f64,
    pub pt_c_hi: f64,
    pub pb_c_lo: f64,
    pub pb_c_vw: f64,
    pub pb_c_hi: f64,
    pub gap_c_lo: f64,
    pub gap_c_vw: f64,
    pub gap_c_hi: f64,
    pub ml_em: f64,
    pub sticky_top: f64,
}

struct StyleSpec {
    pub base_idx: i64,
    pub st_hover: i64,
    pub st_active: i64,
    pub st_focus: i64,
    pub st_dark: i64,
    pub st_light: i64,
    pub st_dark_hover: i64,
    pub st_dark_active: i64,
    pub st_dark_focus: i64,
    pub st_light_hover: i64,
    pub st_light_active: i64,
    pub st_light_focus: i64,
}

static mut g_style_bases: Vec[StyleBase] = 0
static mut g_style_specs: Vec[StyleSpec] = 0
static mut g_styles_ready: bool = false

// A window owns the styles constructed inside its builder. The next build
// reuses these arena entries. Styles built outside a render are persistent,
// and nested builds draw from their own windows' pools.
struct FrameSpec { value: PureStyle, base: i64 }
struct FrameColor { value: PureColor }
pub struct PureStyleFrame {
    specs: Vec[FrameSpec], bases: Vec[i64], used: i64, merged: i64, epoch: i64,
    colors: Vec[FrameColor], palette: HashMap,
}
struct FrameSlot { frame: PureStyleFrame }
static mut g_style_stack: Vec[FrameSlot] = 0
static mut g_style_epoch: i64 = 0

impl PureStyleFrame {
    pub fn new() -> PureStyleFrame {
        PureStyleFrame {
            specs: Vec[FrameSpec].new(), bases: Vec[i64].new(), used: 0, merged: 0, epoch: g_style_epoch,
            colors: Vec[FrameColor].new(), palette: HashMap.new(),
        }
    }

    pub fn begin(mut self) {
        ensure_ui_init()
        if self.epoch != g_style_epoch {
            self.specs.clear()
            self.bases.clear()
            self.epoch = g_style_epoch
        }
        self.used = 0
        self.merged = 0
        let i = g_style_stack.push_zeroed()
        g_style_stack[i].frame = (__mem.ptr_of(self) as PureStyleFrame)
    }

    pub fn finish(mut self) {
        let _ = g_style_stack.pop()
    }
}

// Colors can escape a render in callbacks. Intern by packed RGBA so a new
// frame never changes a color already returned to application code.
fn frame_color(packed: i64) -> PureColor {
    if !g_styles_ready || g_style_stack.len() == 0 { return PureColor { packed: packed } }
    var frame = g_style_stack[g_style_stack.len() - 1].frame
    let index = frame.palette.get_or(packed, -1)
    if index >= 0 { return frame.colors[index].value }
    let color = PureColor { packed: packed }
    frame.palette.insert(packed, frame.colors.len())
    let slot = frame.colors.push_zeroed()
    frame.colors[slot].value = color
    color
}

fn ensure_ui_init() {
    if g_styles_ready { return }
    g_style_bases = Vec[StyleBase].new()
    g_style_specs = Vec[StyleSpec].new()
    g_style_stack = Vec[FrameSlot].new()
    g_styles_ready = true
    // PureUiNode reserves handle 0 for "unstyled".
    let _ = spec_clone_id(-1)
}

/// Clear the single-threaded style arena between independent UI sessions.
/// All styles and nodes using them must have gone out of scope before this call.
pub fn reset_styles() {
    ensure_ui_init()
    g_style_epoch += 1
    g_style_bases.clear()
    g_style_specs.clear()
    let _ = spec_clone_id(-1)
}

fn sb_empty() -> StyleBase {
    StyleBase {
        mask_lo: 0, mask_hi: 0,
        hidden: 0, dir: 0, wrap: 0, justify: 0, align_items: 0, align_self: 0,
        position: 0, overflow_mode: 0, cursor_pointer: 0, pointer_none: 0,
        radius_full: 0, shadow_mode: 0, font_mono: 0, text_align: 0,
        truncate: 0, use_spring: 0, z_index: 0, font_weight: 0,
        flex_basis_kind: 0, w_kind: 0, h_kind: 0, min_w_kind: 0, max_w_kind: 0, min_h_kind: 0, max_h_kind: 0,
        flex_grow: 0.0, flex_shrink: 1.0, flex_basis_val: 0.0,
        w_val: 0.0, h_val: 0.0, min_w_val: 0.0, max_w_val: 0.0, min_h_val: 0.0, max_h_val: 0.0,
        top: 0.0, right: 0.0, bottom: 0.0, left: 0.0,
        pad_t: 0.0, pad_r: 0.0, pad_b: 0.0, pad_l: 0.0,
        mar_t: 0.0, mar_r: 0.0, mar_b: 0.0, mar_l: 0.0,
        gap_x: 0.0, gap_y: 0.0, grad_angle: 135.0,
        bdr_t: 0.0, bdr_r: 0.0, bdr_b: 0.0, bdr_l: 0.0,
        radius: 0.0, shadow_x: 0.0, shadow_y: 0.0, shadow_blur: 0.0,
        font_size: 14.0, letter_spacing: 0.0, line_height: 0.0,
        opacity: 1.0, scale: 1.0, translate_x: 0.0, translate_y: 0.0, rotate_deg: 0.0,
        transition_ms: 0.0, spring_stiffness: 280.0, spring_damping: 24.0,
        bg: 0, grad_from: 0, grad_to: 0, color: 0, border_color: 0, shadow_color: 0,
        fs_c_lo: 0.0, fs_c_vw: 0.0, fs_c_hi: 0.0,
        px_c_lo: 0.0, px_c_vw: 0.0, px_c_hi: 0.0,
        pt_c_lo: 0.0, pt_c_vw: 0.0, pt_c_hi: 0.0,
        pb_c_lo: 0.0, pb_c_vw: 0.0, pb_c_hi: 0.0,
        gap_c_lo: 0.0, gap_c_vw: 0.0, gap_c_hi: 0.0,
        ml_em: 0.0, sticky_top: 0.0,
    }
}

@inline
fn sb_has(b: StyleBase, bit: i64) -> bool {
    if bit < 32 {
        (b.mask_lo & (1 << bit)) != 0
    } else {
        (b.mask_hi & (1 << (bit - 32))) != 0
    }
}

@inline
fn sb_set_bit(b: StyleBase, bit: i64) -> StyleBase of(b) {
    var out = b
    if bit == SB_FONT_SIZE { out = sb_clr_bit(out, SB_FS_CLAMP) }
    if bit == SB_PT { out = sb_clr_bit(out, SB_PT_CLAMP) }
    if bit == SB_PB { out = sb_clr_bit(out, SB_PB_CLAMP) }
    if bit == SB_ML { out = sb_clr_bit(out, SB_ML_EM) }
    if bit == SB_POSITION || bit == SB_TOP { out = sb_clr_bit(out, SB_STICKY) }
    if bit == SB_PX_CLAMP {
        out = sb_clr_bit(sb_clr_bit(out, SB_PL), SB_PR)
    }
    if bit == SB_GAP_X || bit == SB_GAP_Y { out = sb_clr_bit(out, SB_GAP_CLAMP) }
    if bit < 32 {
        out.mask_lo = out.mask_lo | (1 << bit)
    } else {
        out.mask_hi = out.mask_hi | (1 << (bit - 32))
    }
    out
}

@inline
fn sb_clr_bit(b: StyleBase, bit: i64) -> StyleBase of(b) {
    var out = b
    if bit < 32 {
        out.mask_lo = out.mask_lo & (~(1 << bit))
    } else {
        out.mask_hi = out.mask_hi & (~(1 << (bit - 32)))
    }
    out
}

fn sb_alloc(take b: StyleBase) -> i64 {
    ensure_ui_init()
    let id = g_style_bases.len()
    g_style_bases.push(take b)
    id
}

fn sb_merge_vals(dst0: StyleBase, src: StyleBase) -> StyleBase of(dst0) {
    if src.mask_lo == 0 && src.mask_hi == 0 { return dst0 }
    var d = dst0
    if sb_has(src, SB_HIDDEN)         { d.hidden = src.hidden }
    if sb_has(src, SB_DIR)            { d.dir = src.dir }
    if sb_has(src, SB_WRAP)           { d.wrap = src.wrap }
    if sb_has(src, SB_JUSTIFY)        { d.justify = src.justify }
    if sb_has(src, SB_ALIGN_ITEMS)    { d.align_items = src.align_items }
    if sb_has(src, SB_ALIGN_SELF)     { d.align_self = src.align_self }
    if sb_has(src, SB_POSITION)       { d.position = src.position }
    if sb_has(src, SB_TOP)            { d.top = src.top }
    if sb_has(src, SB_RIGHT)          { d.right = src.right }
    if sb_has(src, SB_BOTTOM)         { d.bottom = src.bottom }
    if sb_has(src, SB_LEFT)           { d.left = src.left }
    if sb_has(src, SB_Z_INDEX)        { d.z_index = src.z_index }
    if sb_has(src, SB_OVERFLOW)       { d.overflow_mode = src.overflow_mode }
    if sb_has(src, SB_CURSOR_PTR)     { d.cursor_pointer = src.cursor_pointer }
    if sb_has(src, SB_POINTER_NONE)   { d.pointer_none = src.pointer_none }
    if sb_has(src, SB_FLEX_GROW)      { d.flex_grow = src.flex_grow }
    if sb_has(src, SB_FLEX_SHRINK)    { d.flex_shrink = src.flex_shrink }
    if sb_has(src, SB_FLEX_BASIS)     { d.flex_basis_kind = src.flex_basis_kind; d.flex_basis_val = src.flex_basis_val }
    if sb_has(src, SB_W)              { d.w_kind = src.w_kind; d.w_val = src.w_val }
    if sb_has(src, SB_H)              { d.h_kind = src.h_kind; d.h_val = src.h_val }
    if sb_has(src, SB_MIN_W)          { d.min_w_kind = src.min_w_kind; d.min_w_val = src.min_w_val }
    if sb_has(src, SB_MAX_W)          { d.max_w_kind = src.max_w_kind; d.max_w_val = src.max_w_val }
    if sb_has(src, SB_MIN_H)          { d.min_h_kind = src.min_h_kind; d.min_h_val = src.min_h_val }
    if sb_has(src, SB_MAX_H)          { d.max_h_kind = src.max_h_kind; d.max_h_val = src.max_h_val }
    if sb_has(src, SB_PT)             { d.pad_t = src.pad_t }
    if sb_has(src, SB_PR)             { d.pad_r = src.pad_r }
    if sb_has(src, SB_PB)             { d.pad_b = src.pad_b }
    if sb_has(src, SB_PL)             { d.pad_l = src.pad_l }
    if sb_has(src, SB_MT)             { d.mar_t = src.mar_t }
    if sb_has(src, SB_MR)             { d.mar_r = src.mar_r }
    if sb_has(src, SB_MB)             { d.mar_b = src.mar_b }
    if sb_has(src, SB_ML)             { d.mar_l = src.mar_l }
    if sb_has(src, SB_GAP_X)          { d.gap_x = src.gap_x }
    if sb_has(src, SB_GAP_Y)          { d.gap_y = src.gap_y }
    if sb_has(src, SB_BG)             { d.bg = src.bg; d = sb_clr_bit(d, SB_GRAD) }
    if sb_has(src, SB_GRAD)           { d.grad_angle = src.grad_angle; d.grad_from = src.grad_from; d.grad_to = src.grad_to; d = sb_clr_bit(d, SB_BG) }
    if sb_has(src, SB_COLOR)          { d.color = src.color }
    if sb_has(src, SB_RADIUS)         { d.radius = src.radius; d.radius_full = src.radius_full }
    if sb_has(src, SB_BORDER_T)       { d.bdr_t = src.bdr_t }
    if sb_has(src, SB_BORDER_R)       { d.bdr_r = src.bdr_r }
    if sb_has(src, SB_BORDER_B)       { d.bdr_b = src.bdr_b }
    if sb_has(src, SB_BORDER_L)       { d.bdr_l = src.bdr_l }
    if sb_has(src, SB_BORDER_COLOR)   { d.border_color = src.border_color }
    if sb_has(src, SB_SHADOW)         { d.shadow_mode = src.shadow_mode; d.shadow_x = src.shadow_x; d.shadow_y = src.shadow_y; d.shadow_blur = src.shadow_blur; d.shadow_color = src.shadow_color }
    if sb_has(src, SB_FONT_SIZE)      { d.font_size = src.font_size }
    if sb_has(src, SB_FONT_WEIGHT)    { d.font_weight = src.font_weight }
    if sb_has(src, SB_FONT_MONO)      { d.font_mono = src.font_mono }
    if sb_has(src, SB_TEXT_ALIGN)     { d.text_align = src.text_align }
    if sb_has(src, SB_TRUNCATE)       { d.truncate = src.truncate }
    if sb_has(src, SB_OPACITY)        { d.opacity = src.opacity }
    if sb_has(src, SB_SCALE)          { d.scale = src.scale }
    if sb_has(src, SB_TRANSLATE)      { d.translate_x = src.translate_x; d.translate_y = src.translate_y }
    if sb_has(src, SB_ROTATE)         { d.rotate_deg = src.rotate_deg }
    if sb_has(src, SB_TRANSITION)     { d.transition_ms = src.transition_ms }
    if sb_has(src, SB_SPRING)         { d.use_spring = src.use_spring; d.spring_stiffness = src.spring_stiffness; d.spring_damping = src.spring_damping }
    if sb_has(src, SB_LETTER_SPACING) { d.letter_spacing = src.letter_spacing }
    if sb_has(src, SB_LINE_HEIGHT)    { d.line_height = src.line_height }
    if sb_has(src, SB_FS_CLAMP)       { d.fs_c_lo = src.fs_c_lo; d.fs_c_vw = src.fs_c_vw; d.fs_c_hi = src.fs_c_hi }
    if sb_has(src, SB_PX_CLAMP)       { d.px_c_lo = src.px_c_lo; d.px_c_vw = src.px_c_vw; d.px_c_hi = src.px_c_hi }
    if sb_has(src, SB_PT_CLAMP)       { d.pt_c_lo = src.pt_c_lo; d.pt_c_vw = src.pt_c_vw; d.pt_c_hi = src.pt_c_hi }
    if sb_has(src, SB_PB_CLAMP)       { d.pb_c_lo = src.pb_c_lo; d.pb_c_vw = src.pb_c_vw; d.pb_c_hi = src.pb_c_hi }
    if sb_has(src, SB_GAP_CLAMP)      { d.gap_c_lo = src.gap_c_lo; d.gap_c_vw = src.gap_c_vw; d.gap_c_hi = src.gap_c_hi }
    if sb_has(src, SB_ML_EM)          { d.ml_em = src.ml_em }
    if sb_has(src, SB_STICKY)         { d.sticky_top = src.sticky_top }
    if sb_has(src, SB_FONT_SIZE) { d = sb_clr_bit(d, SB_FS_CLAMP) }
    if sb_has(src, SB_PT) { d = sb_clr_bit(d, SB_PT_CLAMP) }
    if sb_has(src, SB_PB) { d = sb_clr_bit(d, SB_PB_CLAMP) }
    if sb_has(src, SB_ML) { d = sb_clr_bit(d, SB_ML_EM) }
    if sb_has(src, SB_POSITION) || sb_has(src, SB_TOP) { d = sb_clr_bit(d, SB_STICKY) }
    if sb_has(src, SB_PX_CLAMP) { d = sb_clr_bit(sb_clr_bit(d, SB_PL), SB_PR) }
    if sb_has(src, SB_GAP_X) { d = sb_clr_bit(d, SB_GAP_CLAMP) }
    d.mask_lo = d.mask_lo | src.mask_lo
    d.mask_hi = d.mask_hi | src.mask_hi
    d
}

fn spec_get_slot(sp: StyleSpec, slot: i64) -> i64 {
    if slot == ST_HOVER        { return sp.st_hover }
    if slot == ST_ACTIVE       { return sp.st_active }
    if slot == ST_FOCUS        { return sp.st_focus }
    if slot == ST_DARK         { return sp.st_dark }
    if slot == ST_LIGHT        { return sp.st_light }
    if slot == ST_DARK_HOVER   { return sp.st_dark_hover }
    if slot == ST_DARK_ACTIVE  { return sp.st_dark_active }
    if slot == ST_DARK_FOCUS   { return sp.st_dark_focus }
    if slot == ST_LIGHT_HOVER  { return sp.st_light_hover }
    if slot == ST_LIGHT_ACTIVE { return sp.st_light_active }
    if slot == ST_LIGHT_FOCUS  { return sp.st_light_focus }
    -1
}

fn spec_set_slot(sp0: StyleSpec, slot: i64, idx: i64) -> StyleSpec of(sp0) {
    var sp = sp0
    if slot == ST_HOVER        { sp.st_hover = idx }
    else if slot == ST_ACTIVE       { sp.st_active = idx }
    else if slot == ST_FOCUS        { sp.st_focus = idx }
    else if slot == ST_DARK         { sp.st_dark = idx }
    else if slot == ST_LIGHT        { sp.st_light = idx }
    else if slot == ST_DARK_HOVER   { sp.st_dark_hover = idx }
    else if slot == ST_DARK_ACTIVE  { sp.st_dark_active = idx }
    else if slot == ST_DARK_FOCUS   { sp.st_dark_focus = idx }
    else if slot == ST_LIGHT_HOVER  { sp.st_light_hover = idx }
    else if slot == ST_LIGHT_ACTIVE { sp.st_light_active = idx }
    else if slot == ST_LIGHT_FOCUS  { sp.st_light_focus = idx }
    sp
}

fn spec_clone_id(src_id: i64) -> i64 {
    ensure_ui_init()
    // Handle zero holds the immutable defaults. Later clones copy records
    // directly into the flat buffers; no intermediate heap objects are needed.
    if g_style_specs.len() == 0 {
        let sp = StyleSpec {
            base_idx: sb_alloc(sb_empty()),
            st_hover: -1, st_active: -1, st_focus: -1, st_dark: -1, st_light: -1,
            st_dark_hover: -1, st_dark_active: -1, st_dark_focus: -1,
            st_light_hover: -1, st_light_active: -1, st_light_focus: -1,
        }
        g_style_specs.push(sp)
        return 0
    }
    var id = 0
    var slot = 0
    if g_style_stack.len() == 0 {
        id = g_style_specs.push_zeroed()
        slot = g_style_bases.push_zeroed()
    } else {
        var frame = g_style_stack[g_style_stack.len() - 1].frame
        if frame.used == frame.specs.len() {
            id = g_style_specs.push_zeroed()
            slot = g_style_bases.push_zeroed()
            frame.specs.push(FrameSpec { value: PureStyle { id: id }, base: slot })
        } else {
            let entry = frame.specs[frame.used]
            id = entry.value.id
            slot = entry.base
        }
        frame.used += 1
    }
    let source = if src_id >= 0 && src_id < g_style_specs.len() { src_id } else { 0 }
    g_style_specs[id] = g_style_specs[source]
    g_style_bases[slot] = g_style_bases[g_style_specs[source].base_idx]
    g_style_specs[id].base_idx = slot
    id
}

fn frame_style(id: i64) -> PureStyle {
    if g_style_stack.len() > 0 {
        let frame = g_style_stack[g_style_stack.len() - 1].frame
        return frame.specs[frame.used - 1].value
    }
    PureStyle { id: id }
}

fn merge_slot() -> i64 {
    if g_style_stack.len() == 0 { return g_style_bases.push_zeroed() }
    var frame = g_style_stack[g_style_stack.len() - 1].frame
    let i = frame.merged
    frame.merged += 1
    if i == frame.bases.len() { frame.bases.push(g_style_bases.push_zeroed()) }
    frame.bases[i]
}

fn spec_merge_state_slot(spec_id: i64, slot: i64, src: i64) {
    if g_style_bases[src].mask_lo == 0 && g_style_bases[src].mask_hi == 0 { return }
    let sp = g_style_specs[spec_id]
    let prev = spec_get_slot(sp, slot)
    var next = src
    if prev >= 0 {
        // A push can relocate the vector. Load by index after allocating.
        next = merge_slot()
        g_style_bases[next] = g_style_bases[prev]
        g_style_bases[next] = sb_merge_vals(g_style_bases[next], g_style_bases[src])
    }
    g_style_specs[spec_id] = spec_set_slot(sp, slot, next)
}

fn parse_justify_mode(mode: str) -> i64 {
    if str.eq(mode, "center")  { return JUSTIFY_CENTER }
    if str.eq(mode, "end")     { return JUSTIFY_END }
    if str.eq(mode, "between") { return JUSTIFY_BETWEEN }
    if str.eq(mode, "around")  { return JUSTIFY_AROUND }
    if str.eq(mode, "evenly")  { return JUSTIFY_EVENLY }
    JUSTIFY_START
}

fn parse_align_mode(mode: str) -> i64 {
    if str.eq(mode, "start")   { return ALIGN_START }
    if str.eq(mode, "center")  { return ALIGN_CENTER }
    if str.eq(mode, "end")     { return ALIGN_END }
    if str.eq(mode, "auto")    { return ALIGN_AUTO }
    ALIGN_STRETCH
}

/// Immutable style handle. Later declarations override earlier ones for the same property.
pub struct PureStyle {
    pub id: i64,
}

impl PureStyle {
    /// Creates an empty style with no properties set.
    pub fn new() -> PureStyle {
        frame_style(spec_clone_id(-1))
    }

    /// Attach this style to the root of a std.web_pure tree.
    pub fn apply(self, mut node: PureUiNode) {
        node.set_style(self.id)
    }

    /// Serialize only the explicitly set base declarations, in canonical order.
    pub fn to_css(self) -> str {
        var out = StringBuilder.with_capacity(128)
        css_decls(mut out, ui_style_base(self.id))
        out.finish()
    }

    /// Returns a new style combining `self` with every explicitly set field from `other` (which wins).
    pub fn merge(self, other: PureStyle) -> PureStyle {
        let nid = spec_clone_id(self.id)
        if other.id >= 0 && other.id < g_style_specs.len() {
            let osp = g_style_specs[other.id]
            let nsp = g_style_specs[nid]
            if osp.base_idx >= 0 {
                g_style_bases[nsp.base_idx] = sb_merge_vals(g_style_bases[nsp.base_idx], g_style_bases[osp.base_idx])
            }
            var s: i64 = 0
            while s < 11 {
                let osi = spec_get_slot(osp, s)
                if osi >= 0 {
                    spec_merge_state_slot(nid, s, osi)
                }
                s += 1
            }
        }
        frame_style(nid)
    }

    // --- Sizing ---

    pub fn w(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.w_kind = DIM_PX
        b.w_val = px
        g_style_bases[bi] = sb_set_bit(b, SB_W)
        frame_style(nid)
    }

    pub fn h(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.h_kind = DIM_PX
        b.h_val = px
        g_style_bases[bi] = sb_set_bit(b, SB_H)
        frame_style(nid)
    }

    pub fn size(self, w: f64, h: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.w_kind = DIM_PX; b.w_val = w
        b.h_kind = DIM_PX; b.h_val = h
        b = sb_set_bit(b, SB_W)
        b = sb_set_bit(b, SB_H)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn w_pct(self, pct: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.w_kind = DIM_PCT; b.w_val = pct
        g_style_bases[bi] = sb_set_bit(b, SB_W)
        frame_style(nid)
    }

    pub fn h_pct(self, pct: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.h_kind = DIM_PCT; b.h_val = pct
        g_style_bases[bi] = sb_set_bit(b, SB_H)
        frame_style(nid)
    }

    pub fn w_full(self) -> PureStyle { self.w_pct(100.0) }
    pub fn h_full(self) -> PureStyle { self.h_pct(100.0) }

    pub fn fill(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.w_kind = DIM_PCT; b.w_val = 100.0
        b.h_kind = DIM_PCT; b.h_val = 100.0
        b = sb_set_bit(b, SB_W)
        b = sb_set_bit(b, SB_H)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn min_w(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.min_w_kind = DIM_PX; b.min_w_val = px
        g_style_bases[bi] = sb_set_bit(b, SB_MIN_W)
        frame_style(nid)
    }

    pub fn max_w(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.max_w_kind = DIM_PX; b.max_w_val = px
        g_style_bases[bi] = sb_set_bit(b, SB_MAX_W)
        frame_style(nid)
    }

    pub fn min_h(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.min_h_kind = DIM_PX; b.min_h_val = px
        g_style_bases[bi] = sb_set_bit(b, SB_MIN_H)
        frame_style(nid)
    }

    pub fn max_h(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.max_h_kind = DIM_PX; b.max_h_val = px
        g_style_bases[bi] = sb_set_bit(b, SB_MAX_H)
        frame_style(nid)
    }

    // --- Inner Padding & Outer Margin (Order-Independent) ---

    pub fn p(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.pad_t = px; b.pad_r = px; b.pad_b = px; b.pad_l = px
        b = sb_set_bit(sb_set_bit(sb_set_bit(sb_set_bit(b, SB_PT), SB_PR), SB_PB), SB_PL)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn px(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.pad_r = px; b.pad_l = px
        b = sb_set_bit(sb_set_bit(b, SB_PR), SB_PL)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn py(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.pad_t = px; b.pad_b = px
        b = sb_set_bit(sb_set_bit(b, SB_PT), SB_PB)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn pt(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.pad_t = px
        g_style_bases[bi] = sb_set_bit(b, SB_PT)
        frame_style(nid)
    }

    pub fn pr(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.pad_r = px
        g_style_bases[bi] = sb_set_bit(b, SB_PR)
        frame_style(nid)
    }

    pub fn pb(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.pad_b = px
        g_style_bases[bi] = sb_set_bit(b, SB_PB)
        frame_style(nid)
    }

    pub fn pl(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.pad_l = px
        g_style_bases[bi] = sb_set_bit(b, SB_PL)
        frame_style(nid)
    }

    pub fn m(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.mar_t = px; b.mar_r = px; b.mar_b = px; b.mar_l = px
        b = sb_set_bit(sb_set_bit(sb_set_bit(sb_set_bit(b, SB_MT), SB_MR), SB_MB), SB_ML)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn mx(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.mar_r = px; b.mar_l = px
        b = sb_set_bit(sb_set_bit(b, SB_MR), SB_ML)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn my(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.mar_t = px; b.mar_b = px
        b = sb_set_bit(sb_set_bit(b, SB_MT), SB_MB)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn mt(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.mar_t = px
        g_style_bases[bi] = sb_set_bit(b, SB_MT)
        frame_style(nid)
    }

    pub fn mr(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.mar_r = px
        g_style_bases[bi] = sb_set_bit(b, SB_MR)
        frame_style(nid)
    }

    pub fn mb(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.mar_b = px
        g_style_bases[bi] = sb_set_bit(b, SB_MB)
        frame_style(nid)
    }

    pub fn ml(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.mar_l = px
        g_style_bases[bi] = sb_set_bit(b, SB_ML)
        frame_style(nid)
    }

    pub fn ml_em(self, em: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.ml_em = em
        g_style_bases[bi] = sb_set_bit(b, SB_ML_EM)
        frame_style(nid)
    }

    pub fn px_clamp(self, min_px: f64, vw_pct: f64, max_px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.px_c_lo = min_px; b.px_c_vw = vw_pct; b.px_c_hi = max_px
        g_style_bases[bi] = sb_set_bit(b, SB_PX_CLAMP)
        frame_style(nid)
    }

    pub fn pt_clamp(self, min_px: f64, vw_pct: f64, max_px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.pt_c_lo = min_px; b.pt_c_vw = vw_pct; b.pt_c_hi = max_px
        g_style_bases[bi] = sb_set_bit(b, SB_PT_CLAMP)
        frame_style(nid)
    }

    pub fn pb_clamp(self, min_px: f64, vw_pct: f64, max_px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.pb_c_lo = min_px; b.pb_c_vw = vw_pct; b.pb_c_hi = max_px
        g_style_bases[bi] = sb_set_bit(b, SB_PB_CLAMP)
        frame_style(nid)
    }

    pub fn gap_clamp(self, min_px: f64, vw_pct: f64, max_px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.gap_c_lo = min_px; b.gap_c_vw = vw_pct; b.gap_c_hi = max_px
        g_style_bases[bi] = sb_set_bit(b, SB_GAP_CLAMP)
        frame_style(nid)
    }

    pub fn sticky(self, top_px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.sticky_top = top_px
        g_style_bases[bi] = sb_set_bit(b, SB_STICKY)
        frame_style(nid)
    }

    // --- Layout, Flexbox & Positioning ---

    pub fn gap(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.gap_x = px; b.gap_y = px
        g_style_bases[bi] = sb_set_bit(sb_set_bit(b, SB_GAP_X), SB_GAP_Y)
        frame_style(nid)
    }

    pub fn gap_xy(self, gx: f64, gy: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.gap_x = gx; b.gap_y = gy
        g_style_bases[bi] = sb_set_bit(sb_set_bit(b, SB_GAP_X), SB_GAP_Y)
        frame_style(nid)
    }

    pub fn flex(self, grow: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.flex_grow = grow
        b.flex_shrink = 1.0
        b.flex_basis_kind = DIM_PX
        b.flex_basis_val = 0.0
        b = sb_set_bit(sb_set_bit(sb_set_bit(b, SB_FLEX_GROW), SB_FLEX_SHRINK), SB_FLEX_BASIS)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn grow(self, v: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.flex_grow = v
        g_style_bases[bi] = sb_set_bit(b, SB_FLEX_GROW)
        frame_style(nid)
    }

    pub fn shrink(self, v: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.flex_shrink = v
        g_style_bases[bi] = sb_set_bit(b, SB_FLEX_SHRINK)
        frame_style(nid)
    }

    pub fn row(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.dir = DIR_ROW
        g_style_bases[bi] = sb_set_bit(b, SB_DIR)
        frame_style(nid)
    }

    pub fn col(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.dir = DIR_COL
        g_style_bases[bi] = sb_set_bit(b, SB_DIR)
        frame_style(nid)
    }

    pub fn wrap(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.wrap = 1
        g_style_bases[bi] = sb_set_bit(b, SB_WRAP)
        frame_style(nid)
    }

    pub fn justify(self, mode: str) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.justify = parse_justify_mode(mode)
        g_style_bases[bi] = sb_set_bit(b, SB_JUSTIFY)
        frame_style(nid)
    }

    pub fn items(self, mode: str) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.align_items = parse_align_mode(mode)
        g_style_bases[bi] = sb_set_bit(b, SB_ALIGN_ITEMS)
        frame_style(nid)
    }

    pub fn align_self(self, mode: str) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.align_self = parse_align_mode(mode)
        g_style_bases[bi] = sb_set_bit(b, SB_ALIGN_SELF)
        frame_style(nid)
    }

    pub fn center(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.justify = JUSTIFY_CENTER
        b.align_items = ALIGN_CENTER
        g_style_bases[bi] = sb_set_bit(sb_set_bit(b, SB_JUSTIFY), SB_ALIGN_ITEMS)
        frame_style(nid)
    }

    pub fn absolute(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.position = POS_ABSOLUTE
        g_style_bases[bi] = sb_set_bit(b, SB_POSITION)
        frame_style(nid)
    }

    pub fn relative(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.position = POS_RELATIVE
        g_style_bases[bi] = sb_set_bit(b, SB_POSITION)
        frame_style(nid)
    }

    pub fn top(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.top = px
        g_style_bases[bi] = sb_set_bit(b, SB_TOP)
        frame_style(nid)
    }

    pub fn right(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.right = px
        g_style_bases[bi] = sb_set_bit(b, SB_RIGHT)
        frame_style(nid)
    }

    pub fn bottom(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.bottom = px
        g_style_bases[bi] = sb_set_bit(b, SB_BOTTOM)
        frame_style(nid)
    }

    pub fn left(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.left = px
        g_style_bases[bi] = sb_set_bit(b, SB_LEFT)
        frame_style(nid)
    }

    pub fn inset(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.top = px; b.right = px; b.bottom = px; b.left = px
        b = sb_set_bit(sb_set_bit(sb_set_bit(sb_set_bit(b, SB_TOP), SB_RIGHT), SB_BOTTOM), SB_LEFT)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn z_index(self, z: i64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.z_index = z
        g_style_bases[bi] = sb_set_bit(b, SB_Z_INDEX)
        frame_style(nid)
    }

    pub fn hidden(self, v: bool) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.hidden = if v { 1 } else { 0 }
        g_style_bases[bi] = sb_set_bit(b, SB_HIDDEN)
        frame_style(nid)
    }

    pub fn overflow_hidden(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.overflow_mode = 1
        g_style_bases[bi] = sb_set_bit(b, SB_OVERFLOW)
        frame_style(nid)
    }

    pub fn overflow_scroll(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.overflow_mode = 2
        g_style_bases[bi] = sb_set_bit(b, SB_OVERFLOW)
        frame_style(nid)
    }

    pub fn overflow_x_scroll(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.overflow_mode = 3
        g_style_bases[bi] = sb_set_bit(b, SB_OVERFLOW)
        frame_style(nid)
    }

    pub fn cursor_pointer(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.cursor_pointer = 1
        g_style_bases[bi] = sb_set_bit(b, SB_CURSOR_PTR)
        frame_style(nid)
    }

    pub fn pointer_none(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.pointer_none = 1
        g_style_bases[bi] = sb_set_bit(b, SB_POINTER_NONE)
        frame_style(nid)
    }

    // --- Visuals, Borders, Gradients & Shadows ---

    pub fn bg(self, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.bg = c.packed
        b = sb_clr_bit(b, SB_GRAD)
        g_style_bases[bi] = sb_set_bit(b, SB_BG)
        frame_style(nid)
    }

    pub fn bg_gradient(self, angle_deg: f64, from: PureColor, to: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.grad_angle = angle_deg; b.grad_from = from.packed; b.grad_to = to.packed
        b = sb_clr_bit(b, SB_BG)
        g_style_bases[bi] = sb_set_bit(b, SB_GRAD)
        frame_style(nid)
    }

    pub fn color(self, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.color = c.packed
        g_style_bases[bi] = sb_set_bit(b, SB_COLOR)
        frame_style(nid)
    }

    pub fn radius(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.radius = px; b.radius_full = 0
        g_style_bases[bi] = sb_set_bit(b, SB_RADIUS)
        frame_style(nid)
    }

    pub fn radius_full(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.radius_full = 1
        g_style_bases[bi] = sb_set_bit(b, SB_RADIUS)
        frame_style(nid)
    }

    pub fn border(self, width: f64, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.bdr_t = width; b.bdr_r = width; b.bdr_b = width; b.bdr_l = width
        b.border_color = c.packed
        b = sb_set_bit(sb_set_bit(sb_set_bit(sb_set_bit(sb_set_bit(b, SB_BORDER_T), SB_BORDER_R), SB_BORDER_B), SB_BORDER_L), SB_BORDER_COLOR)
        g_style_bases[bi] = b
        frame_style(nid)
    }

    pub fn border_t(self, width: f64, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.bdr_t = width; b.border_color = c.packed
        g_style_bases[bi] = sb_set_bit(sb_set_bit(b, SB_BORDER_T), SB_BORDER_COLOR)
        frame_style(nid)
    }

    pub fn border_r(self, width: f64, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.bdr_r = width; b.border_color = c.packed
        g_style_bases[bi] = sb_set_bit(sb_set_bit(b, SB_BORDER_R), SB_BORDER_COLOR)
        frame_style(nid)
    }

    pub fn border_b(self, width: f64, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.bdr_b = width; b.border_color = c.packed
        g_style_bases[bi] = sb_set_bit(sb_set_bit(b, SB_BORDER_B), SB_BORDER_COLOR)
        frame_style(nid)
    }

    pub fn border_l(self, width: f64, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.bdr_l = width; b.border_color = c.packed
        g_style_bases[bi] = sb_set_bit(sb_set_bit(b, SB_BORDER_L), SB_BORDER_COLOR)
        frame_style(nid)
    }

    pub fn border_color(self, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.border_color = c.packed
        g_style_bases[bi] = sb_set_bit(b, SB_BORDER_COLOR)
        frame_style(nid)
    }

    pub fn shadow(self, x: f64, y: f64, blur: f64, c: PureColor) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.shadow_mode = 4; b.shadow_x = x; b.shadow_y = y; b.shadow_blur = blur; b.shadow_color = c.packed
        g_style_bases[bi] = sb_set_bit(b, SB_SHADOW)
        frame_style(nid)
    }

    pub fn shadow_sm(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.shadow_mode = 1
        g_style_bases[bi] = sb_set_bit(b, SB_SHADOW)
        frame_style(nid)
    }

    pub fn shadow_md(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.shadow_mode = 2
        g_style_bases[bi] = sb_set_bit(b, SB_SHADOW)
        frame_style(nid)
    }

    pub fn shadow_lg(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.shadow_mode = 3
        g_style_bases[bi] = sb_set_bit(b, SB_SHADOW)
        frame_style(nid)
    }

    pub fn shadow_none(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.shadow_mode = 0
        g_style_bases[bi] = sb_set_bit(b, SB_SHADOW)
        frame_style(nid)
    }

    // --- Typography ---

    pub fn font_size(self, px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.font_size = px
        g_style_bases[bi] = sb_set_bit(b, SB_FONT_SIZE)
        frame_style(nid)
    }

    pub fn font_size_clamp(self, min_px: f64, vw_pct: f64, max_px: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.fs_c_lo = min_px; b.fs_c_vw = vw_pct; b.fs_c_hi = max_px
        g_style_bases[bi] = sb_set_bit(b, SB_FS_CLAMP)
        frame_style(nid)
    }

    pub fn font_weight(self, w: i64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.font_weight = w
        g_style_bases[bi] = sb_set_bit(b, SB_FONT_WEIGHT)
        frame_style(nid)
    }

    pub fn black(self) -> PureStyle     { self.font_weight(900) }
    pub fn extrabold(self) -> PureStyle { self.font_weight(800) }
    pub fn bold(self) -> PureStyle      { self.font_weight(700) }
    pub fn semibold(self) -> PureStyle  { self.font_weight(600) }
    pub fn medium(self) -> PureStyle    { self.font_weight(500) }

    pub fn letter_spacing(self, em: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.letter_spacing = em
        g_style_bases[bi] = sb_set_bit(b, SB_LETTER_SPACING)
        frame_style(nid)
    }

    pub fn line_height(self, mul: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.line_height = mul
        g_style_bases[bi] = sb_set_bit(b, SB_LINE_HEIGHT)
        frame_style(nid)
    }

    pub fn mono(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.font_mono = 1
        g_style_bases[bi] = sb_set_bit(b, SB_FONT_MONO)
        frame_style(nid)
    }

    pub fn sans(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.font_mono = 0
        g_style_bases[bi] = sb_set_bit(b, SB_FONT_MONO)
        frame_style(nid)
    }

    pub fn text_align(self, align: str) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        if str.eq(align, "center") { b.text_align = TEXT_CENTER }
        else if str.eq(align, "right") { b.text_align = TEXT_RIGHT }
        else { b.text_align = TEXT_LEFT }
        g_style_bases[bi] = sb_set_bit(b, SB_TEXT_ALIGN)
        frame_style(nid)
    }

    pub fn truncate(self) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.truncate = 1
        g_style_bases[bi] = sb_set_bit(b, SB_TRUNCATE)
        frame_style(nid)
    }

    // --- Transforms & Motion ---

    pub fn opacity(self, a: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.opacity = ui_clamp_f64(a, 0.0, 1.0)
        g_style_bases[bi] = sb_set_bit(b, SB_OPACITY)
        frame_style(nid)
    }

    pub fn scale(self, v: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.scale = v
        g_style_bases[bi] = sb_set_bit(b, SB_SCALE)
        frame_style(nid)
    }

    pub fn translate(self, x: f64, y: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.translate_x = x; b.translate_y = y
        g_style_bases[bi] = sb_set_bit(b, SB_TRANSLATE)
        frame_style(nid)
    }

    pub fn rotate(self, deg: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.rotate_deg = deg
        g_style_bases[bi] = sb_set_bit(b, SB_ROTATE)
        frame_style(nid)
    }

    pub fn transition(self, ms: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]; b.transition_ms = ms
        g_style_bases[bi] = sb_set_bit(b, SB_TRANSITION)
        frame_style(nid)
    }

    pub fn spring(self, stiffness: f64, damping: f64) -> PureStyle {
        let nid = spec_clone_id(self.id)
        let bi = g_style_specs[nid].base_idx
        var b = g_style_bases[bi]
        b.use_spring = 1; b.spring_stiffness = stiffness; b.spring_damping = damping
        g_style_bases[bi] = sb_set_bit(b, SB_SPRING)
        frame_style(nid)
    }

    // --- Built-in State & Theme Overrides ---

    fn with_state(self, kind: i64, st: PureStyle) -> PureStyle {
        let nid = spec_clone_id(self.id)
        if st.id >= 0 && st.id < g_style_specs.len() {
            let sub = g_style_specs[st.id]
            if sub.base_idx >= 0 {
                spec_merge_state_slot(nid, kind, sub.base_idx)
            }
            if kind == ST_DARK {
                if sub.st_hover >= 0  { spec_merge_state_slot(nid, ST_DARK_HOVER,  sub.st_hover) }
                if sub.st_active >= 0 { spec_merge_state_slot(nid, ST_DARK_ACTIVE, sub.st_active) }
                if sub.st_focus >= 0  { spec_merge_state_slot(nid, ST_DARK_FOCUS,  sub.st_focus) }
            } else if kind == ST_LIGHT {
                if sub.st_hover >= 0  { spec_merge_state_slot(nid, ST_LIGHT_HOVER,  sub.st_hover) }
                if sub.st_active >= 0 { spec_merge_state_slot(nid, ST_LIGHT_ACTIVE, sub.st_active) }
                if sub.st_focus >= 0  { spec_merge_state_slot(nid, ST_LIGHT_FOCUS,  sub.st_focus) }
            }
        }
        frame_style(nid)
    }

    pub fn hover(self, st: PureStyle) -> PureStyle  { self.with_state(ST_HOVER, st) }
    pub fn active(self, st: PureStyle) -> PureStyle { self.with_state(ST_ACTIVE, st) }
    pub fn focus(self, st: PureStyle) -> PureStyle  { self.with_state(ST_FOCUS, st) }
    pub fn dark(self, st: PureStyle) -> PureStyle   { self.with_state(ST_DARK, st) }
    pub fn light(self, st: PureStyle) -> PureStyle  { self.with_state(ST_LIGHT, st) }
}

// CSS declaration order is stable across builder and merge order.
fn ui_style_base(id: i64) -> StyleBase of(static) {
    ensure_ui_init()
    if id <= 0 || id >= g_style_specs.len() { return g_style_bases[0] }
    g_style_bases[g_style_specs[id].base_idx]
}

fn css_number(mut out: StringBuilder, name: str, value: f64, unit: str) {
    out.push_str(name)
    ui_push_num_trimmed(mut out, value, 4)
    out.push_str(unit)
    out.push_byte(59)
}

fn css_dim(mut out: StringBuilder, name: str, kind: i64, value: f64) {
    if kind == DIM_PX { css_number(mut out, name, value, "px") }
    if kind == DIM_PCT { css_number(mut out, name, value, "%") }
}

fn css_clamp(mut out: StringBuilder, name: str, lo: f64, vw: f64, hi: f64) {
    out.push_str(name)
    out.push_str("clamp(")
    ui_push_num_trimmed(mut out, lo, 4)
    out.push_str("px,")
    ui_push_num_trimmed(mut out, vw, 4)
    out.push_str("vw,")
    ui_push_num_trimmed(mut out, hi, 4)
    out.push_str("px);")
}

fn css_color(mut out: StringBuilder, name: str, value: i64) {
    out.push_str(name)
    color_push_css(mut out, value)
    out.push_byte(59)
}

fn css_justify(mode: i64) -> str {
    if mode == JUSTIFY_CENTER { return "center" }
    if mode == JUSTIFY_END { return "flex-end" }
    if mode == JUSTIFY_BETWEEN { return "space-between" }
    if mode == JUSTIFY_AROUND { return "space-around" }
    if mode == JUSTIFY_EVENLY { return "space-evenly" }
    "flex-start"
}

fn css_align(mode: i64) -> str {
    if mode == ALIGN_START { return "flex-start" }
    if mode == ALIGN_CENTER { return "center" }
    if mode == ALIGN_END { return "flex-end" }
    if mode == ALIGN_AUTO { return "auto" }
    "stretch"
}

// Step response of a unit-mass damped spring, initially at rest.
fn spring_at(k: f64, damping: f64, t: f64) -> f64 {
    let a = damping * 0.5
    let q = k - a * a
    if ui_fabs(q) < 0.000001 { return 1.0 - (1.0 + a * t) * math.exp(-a * t) }
    if q > 0.0 {
        let w = math.sqrt(q)
        return 1.0 - math.exp(-a * t) * (math.cos(w * t) + a / w * math.sin(w * t))
    }
    let s = math.sqrt(-q)
    let r1 = -a + s
    let r2 = -a - s
    1.0 + (r2 * math.exp(r1 * t) - r1 * math.exp(r2 * t)) / (r1 - r2)
}

fn css_motion(mut out: StringBuilder, b: StyleBase) {
    if sb_has(b, SB_OPACITY) { css_number(mut out, "opacity:", b.opacity, "") }
    if sb_has(b, SB_TRANSLATE) {
        out.push_str("translate:")
        ui_push_num_trimmed(mut out, b.translate_x, 4)
        css_number(mut out, "px ", b.translate_y, "px")
    }
    if sb_has(b, SB_ROTATE) { css_number(mut out, "rotate:", b.rotate_deg, "deg") }
    if sb_has(b, SB_SCALE) { css_number(mut out, "scale:", b.scale, "") }
    if !sb_has(b, SB_TRANSITION) && !sb_has(b, SB_SPRING) { return }
    let ms = if sb_has(b, SB_TRANSITION) { ui_fmax(b.transition_ms, 0.0) } else { 600.0 }
    out.push_str("transition:all ")
    ui_push_num_trimmed(mut out, ms, 3)
    out.push_str("ms ease-out;")
    if b.use_spring != 0 && b.spring_stiffness > 0.0 && b.spring_damping >= 0.0 && ms > 0.0 {
        // Keep ease-out as a fallback in engines without CSS linear().
        out.push_str("transition-timing-function:linear(0")
        var i: i64 = 1
        while i < 32 {
            out.push_byte(44)
            let v = spring_at(b.spring_stiffness, b.spring_damping, ms * (i as f64) / 32000.0)
            ui_push_num_trimmed(mut out, v, 4)
            i += 1
        }
        out.push_str(",1);")
    }
}

fn css_decls(mut out: StringBuilder, b: StyleBase) {
    if sb_has(b, SB_HIDDEN) {
        if b.hidden != 0 { out.push_str("display:none;") }
        else { out.push_str("display:var(--gr-display,block);") }
    }
    if sb_has(b, SB_DIR) {
        if b.dir == DIR_ROW { out.push_str("flex-direction:row;") }
        else { out.push_str("flex-direction:column;") }
    }
    if b.wrap != 0 { out.push_str("flex-wrap:wrap;") }
    if sb_has(b, SB_JUSTIFY) {
        out.push_str("justify-content:"); out.push_str(css_justify(b.justify)); out.push_byte(59)
    }
    if sb_has(b, SB_ALIGN_ITEMS) {
        out.push_str("align-items:"); out.push_str(css_align(b.align_items)); out.push_byte(59)
    }
    if sb_has(b, SB_ALIGN_SELF) {
        out.push_str("align-self:"); out.push_str(css_align(b.align_self)); out.push_byte(59)
    }
    if sb_has(b, SB_STICKY) {
        out.push_str("position:sticky;")
        css_number(mut out, "top:", b.sticky_top, "px")
    } else {
        if sb_has(b, SB_POSITION) {
            if b.position == POS_ABSOLUTE { out.push_str("position:absolute;") }
            else { out.push_str("position:relative;") }
        }
        if sb_has(b, SB_TOP) { css_number(mut out, "top:", b.top, "px") }
    }
    if sb_has(b, SB_RIGHT) { css_number(mut out, "right:", b.right, "px") }
    if sb_has(b, SB_BOTTOM) { css_number(mut out, "bottom:", b.bottom, "px") }
    if sb_has(b, SB_LEFT) { css_number(mut out, "left:", b.left, "px") }
    if sb_has(b, SB_Z_INDEX) { out.push_str("z-index:"); out.push_i64(b.z_index); out.push_byte(59) }
    if b.overflow_mode == OVERFLOW_HIDDEN { out.push_str("overflow:hidden;") }
    else if b.overflow_mode == OVERFLOW_SCROLL { out.push_str("overflow:auto;") }
    else if b.overflow_mode == 3 { out.push_str("overflow-x:auto;overflow-y:hidden;") }
    if b.cursor_pointer != 0 { out.push_str("cursor:pointer;") }
    if b.pointer_none != 0 { out.push_str("pointer-events:none;") }
    if sb_has(b, SB_FLEX_GROW) { css_number(mut out, "flex-grow:", b.flex_grow, "") }
    if sb_has(b, SB_FLEX_SHRINK) { css_number(mut out, "flex-shrink:", b.flex_shrink, "") }
    css_dim(mut out, "flex-basis:", b.flex_basis_kind, b.flex_basis_val)
    css_dim(mut out, "width:", b.w_kind, b.w_val)
    css_dim(mut out, "height:", b.h_kind, b.h_val)
    css_dim(mut out, "min-width:", b.min_w_kind, b.min_w_val)
    css_dim(mut out, "max-width:", b.max_w_kind, b.max_w_val)
    css_dim(mut out, "min-height:", b.min_h_kind, b.min_h_val)
    css_dim(mut out, "max-height:", b.max_h_kind, b.max_h_val)
    if sb_has(b, SB_PT_CLAMP) { css_clamp(mut out, "padding-top:", b.pt_c_lo, b.pt_c_vw, b.pt_c_hi) }
    else if sb_has(b, SB_PT) { css_number(mut out, "padding-top:", b.pad_t, "px") }
    if sb_has(b, SB_PR) { css_number(mut out, "padding-right:", b.pad_r, "px") }
    else if sb_has(b, SB_PX_CLAMP) { css_clamp(mut out, "padding-right:", b.px_c_lo, b.px_c_vw, b.px_c_hi) }
    if sb_has(b, SB_PB_CLAMP) { css_clamp(mut out, "padding-bottom:", b.pb_c_lo, b.pb_c_vw, b.pb_c_hi) }
    else if sb_has(b, SB_PB) { css_number(mut out, "padding-bottom:", b.pad_b, "px") }
    if sb_has(b, SB_PL) { css_number(mut out, "padding-left:", b.pad_l, "px") }
    else if sb_has(b, SB_PX_CLAMP) { css_clamp(mut out, "padding-left:", b.px_c_lo, b.px_c_vw, b.px_c_hi) }
    if sb_has(b, SB_MT) { css_number(mut out, "margin-top:", b.mar_t, "px") }
    if sb_has(b, SB_MR) { css_number(mut out, "margin-right:", b.mar_r, "px") }
    if sb_has(b, SB_MB) { css_number(mut out, "margin-bottom:", b.mar_b, "px") }
    if sb_has(b, SB_ML_EM) { css_number(mut out, "margin-left:", b.ml_em, "em") }
    else if sb_has(b, SB_ML) { css_number(mut out, "margin-left:", b.mar_l, "px") }
    if sb_has(b, SB_GAP_CLAMP) {
        css_clamp(mut out, "gap:", b.gap_c_lo, b.gap_c_vw, b.gap_c_hi)
    } else {
        if sb_has(b, SB_GAP_X) { css_number(mut out, "column-gap:", b.gap_x, "px") }
        if sb_has(b, SB_GAP_Y) { css_number(mut out, "row-gap:", b.gap_y, "px") }
    }
    if sb_has(b, SB_BG) { css_color(mut out, "background:", b.bg) }
    if sb_has(b, SB_GRAD) {
        out.push_str("background:linear-gradient(")
        ui_push_num_trimmed(mut out, b.grad_angle, 4)
        out.push_str("deg,"); color_push_css(mut out, b.grad_from)
        out.push_byte(44); color_push_css(mut out, b.grad_to)
        out.push_str(");")
    }
    if sb_has(b, SB_COLOR) { css_color(mut out, "color:", b.color) }
    if b.radius_full != 0 { out.push_str("border-radius:9999px;") }
    else if sb_has(b, SB_RADIUS) { css_number(mut out, "border-radius:", b.radius, "px") }
    if sb_has(b, SB_BORDER_T) { css_number(mut out, "border-top-style:solid;border-top-width:", b.bdr_t, "px") }
    if sb_has(b, SB_BORDER_R) { css_number(mut out, "border-right-style:solid;border-right-width:", b.bdr_r, "px") }
    if sb_has(b, SB_BORDER_B) { css_number(mut out, "border-bottom-style:solid;border-bottom-width:", b.bdr_b, "px") }
    if sb_has(b, SB_BORDER_L) { css_number(mut out, "border-left-style:solid;border-left-width:", b.bdr_l, "px") }
    if sb_has(b, SB_BORDER_COLOR) { css_color(mut out, "border-color:", b.border_color) }
    if sb_has(b, SB_SHADOW) {
        if b.shadow_mode == 0 { out.push_str("box-shadow:none;") }
        else if b.shadow_mode == 1 { out.push_str("box-shadow:0 1px 2px #0002;") }
        else if b.shadow_mode == 2 { out.push_str("box-shadow:0 4px 8px #0002;") }
        else if b.shadow_mode == 3 { out.push_str("box-shadow:0 10px 20px #0003;") }
        else {
            out.push_str("box-shadow:")
            ui_push_num_trimmed(mut out, b.shadow_x, 4); out.push_str("px ")
            ui_push_num_trimmed(mut out, b.shadow_y, 4); out.push_str("px ")
            ui_push_num_trimmed(mut out, b.shadow_blur, 4)
            css_color(mut out, "px ", b.shadow_color)
        }
    }
    if sb_has(b, SB_FS_CLAMP) { css_clamp(mut out, "font-size:", b.fs_c_lo, b.fs_c_vw, b.fs_c_hi) }
    else if sb_has(b, SB_FONT_SIZE) { css_number(mut out, "font-size:", b.font_size, "px") }
    if sb_has(b, SB_FONT_WEIGHT) { out.push_str("font-weight:"); out.push_i64(b.font_weight); out.push_byte(59) }
    if sb_has(b, SB_FONT_MONO) {
        if b.font_mono != 0 { out.push_str("font-family:var(--g-mono,ui-monospace,monospace);") }
        else { out.push_str("font-family:var(--g-sans,system-ui,sans-serif);") }
    }
    if sb_has(b, SB_TEXT_ALIGN) {
        if b.text_align == TEXT_CENTER { out.push_str("text-align:center;") }
        else if b.text_align == TEXT_RIGHT { out.push_str("text-align:right;") }
        else { out.push_str("text-align:left;") }
    }
    if b.truncate != 0 { out.push_str("white-space:nowrap;overflow:hidden;text-overflow:ellipsis;") }
    if sb_has(b, SB_LETTER_SPACING) { css_number(mut out, "letter-spacing:", b.letter_spacing, "em") }
    if sb_has(b, SB_LINE_HEIGHT) { css_number(mut out, "line-height:", b.line_height, "") }
    css_motion(mut out, b)
}

// SSR uses the public tree API, so a subtree may also be inspected, diffed,
// or serialized with std.web_pure without giving ownership to a renderer.
const UI_DEFAULT_CSS: str = ":where(.gr-ui){--gr-display:block;box-sizing:border-box;min-width:0;min-height:0}:where(span.gr-ui){white-space:pre-wrap;overflow-wrap:break-word}:where(.gr-pre){white-space:pre}:where(.gr-col,.gr-row,.gr-scroll,.gr-scroll-page){--gr-display:flex;display:flex;flex-direction:column}:where(.gr-row){flex-direction:row}:where(.gr-scroll){overflow:auto}.gr-ui.gr-scroll-page{flex:1 0 auto;overflow:visible}.gr-ui.gr-scroll-sticky{height:calc(100vh - var(--gr-sticky-top,0px));align-self:flex-start;overflow-x:hidden;overflow-y:auto}:where(.gr-grid,.gr-stack){--gr-display:grid;display:grid}:where(.gr-grid){grid-template-columns:repeat(var(--gr-cols),minmax(0,1fr))}:where(.gr-stack){position:relative}:where(.gr-stack) > :where(.gr-ui){grid-area:1/1}:where(.gr-gap){gap:var(--gr-gap)}"

fn css_rule(mut css: StringBuilder, id: i64, suffix: str, idx: i64) {
    if idx < 0 { return }
    let b = g_style_bases[idx]
    if b.mask_lo == 0 && b.mask_hi == 0 { return }
    css.push_str(".gr-s")
    css.push_i64(id)
    css.push_str(suffix)
    css.push_byte(123)
    css_decls(mut css, b)
    css.push_byte(125)
}

fn css_theme(mut css: StringBuilder, id: i64, scheme: str, base: i64, hover: i64, focus: i64, active: i64) {
    if base < 0 && hover < 0 && focus < 0 && active < 0 { return }
    css.push_str("@media (prefers-color-scheme:")
    css.push_str(scheme)
    css.push_str("){")
    css_rule(mut css, id, "", base)
    css_rule(mut css, id, ":hover", hover)
    css_rule(mut css, id, ":focus", focus)
    css_rule(mut css, id, ":active", active)
    css.push_byte(125)
}

fn css_rules(mut css: StringBuilder, id: i64) {
    let sp = g_style_specs[id]
    css_rule(mut css, id, "", sp.base_idx)
    css_rule(mut css, id, ":hover", sp.st_hover)
    css_rule(mut css, id, ":focus", sp.st_focus)
    css_rule(mut css, id, ":active", sp.st_active)
    css_theme(mut css, id, "dark", sp.st_dark, sp.st_dark_hover, sp.st_dark_focus, sp.st_dark_active)
    css_theme(mut css, id, "light", sp.st_light, sp.st_light_hover, sp.st_light_focus, sp.st_light_active)
}

// UI widget names and raw element names are never interpolated in markup.
fn html_tag(widget: str) -> str {
    if str.eq(widget, "Link") || str.eq(widget, "a") { return "a" }
    if str.eq(widget, "Text") || str.eq(widget, "span") { return "span" }
    if str.eq(widget, "Image") || str.eq(widget, "img") { return "img" }
    if str.eq(widget, "Divider") || str.eq(widget, "hr") { return "hr" }
    if str.eq(widget, "Input") || str.eq(widget, "Slider") || str.eq(widget, "Checkbox") ||
        str.eq(widget, "Switch") || str.eq(widget, "input") { return "input" }
    if str.eq(widget, "Button") { return "button" }
    if str.eq(widget, "TextArea") { return "textarea" }
    if str.eq(widget, "Box") || str.eq(widget, "VStack") || str.eq(widget, "HStack") ||
       str.eq(widget, "Grid") || str.eq(widget, "ZStack") || str.eq(widget, "ScrollView") { return "div" }
    let tag = str.to_lower(widget)
    if str.eq(tag, "h1") { return "h1" }
    if str.eq(tag, "h2") { return "h2" }
    if str.eq(tag, "h3") { return "h3" }
    if str.eq(tag, "h4") { return "h4" }
    if str.eq(tag, "h5") { return "h5" }
    if str.eq(tag, "h6") { return "h6" }
    if str.eq(tag, "main") { return "main" }
    if str.eq(tag, "section") { return "section" }
    if str.eq(tag, "header") { return "header" }
    if str.eq(tag, "nav") { return "nav" }
    if str.eq(tag, "footer") { return "footer" }
    if str.eq(tag, "article") { return "article" }
    if str.eq(tag, "aside") { return "aside" }
    if str.eq(tag, "strong") { return "strong" }
    if str.eq(tag, "em") { return "em" }
    if str.eq(tag, "ul") { return "ul" }
    if str.eq(tag, "ol") { return "ol" }
    if str.eq(tag, "li") { return "li" }
    if str.eq(tag, "label") { return "label" }
    if str.eq(tag, "button") { return "button" }
    if str.eq(tag, "textarea") { return "textarea" }
    if str.eq(tag, "progress") { return "progress" }
    if str.eq(tag, "pre") { return "pre" }
    if str.eq(tag, "code") { return "code" }
    if str.eq(tag, "p") { return "p" }
    if str.eq(tag, "br") { return "br" }
    "div"
}

fn html_attr(mut out: StringBuilder, name: str, value: str) {
    out.push_byte(32)
    out.push_str(name)
    out.push_str("=\"")
    ui_push_escaped_html(mut out, value)
    out.push_byte(34)
}

fn html_prop(mut out: StringBuilder, node: PureUiNode, name: str) {
    if node.has_prop(name) {
        let value = node.prop(name)
        html_attr(mut out, name, value)
    }
}

fn ui_bool_prop(node: PureUiNode, name: str) -> bool {
    if !node.has_prop(name) { return false }
    let value = node.prop(name)
    str.eq(value, "true") || str.eq(value, "1") || str.eq(value, name)
}

// Only relative, HTTP(S), mailto and telephone references are link targets.
// Block control characters before testing the scheme.
fn ui_url_ok(value: str, link: bool) -> bool {
    let n = str.len(value)
    if n == 0 || value[0] <= 32 { return false }
    var i: i64 = 0
    while i < n {
        let c = value[i]
        if c < 32 || c == 127 { return false }
        if c == 47 || c == 35 || c == 63 { return true }
        if c == 58 {
            let scheme = str.to_lower(str.slice(value, 0, i))
            if str.eq(scheme, "https") || str.eq(scheme, "http") { return true }
            return link && (str.eq(scheme, "mailto") || str.eq(scheme, "tel"))
        }
        i += 1
    }
    true
}

fn html_widget_attrs(mut out: StringBuilder, node: PureUiNode, widget: str, tag: str) {
    html_prop(mut out, node, "title")
    html_prop(mut out, node, "aria-label")
    if str.eq(tag, "a") {
        let href = node.prop("href")
        if ui_url_ok(href, true) { html_attr(mut out, "href", href) }
    } else if str.eq(tag, "img") {
        let src = node.prop("src")
        if ui_url_ok(src, false) { html_attr(mut out, "src", src) }
        let alt = node.prop("alt")
        html_attr(mut out, "alt", alt)
    } else if str.eq(tag, "label") {
        html_prop(mut out, node, "for")
    } else if str.eq(tag, "progress") {
        html_prop(mut out, node, "value")
        html_prop(mut out, node, "max")
    } else if str.eq(tag, "button") || str.eq(tag, "input") || str.eq(tag, "textarea") {
        html_prop(mut out, node, "name")
        if ui_bool_prop(node, "disabled") { out.push_str(" disabled") }
        if str.eq(tag, "button") { out.push_str(" type=\"button\""); return }
        html_prop(mut out, node, "placeholder")
        if str.eq(tag, "textarea") { return }
        if str.eq(widget, "Switch") || str.eq(widget, "Checkbox") {
            out.push_str(" type=\"checkbox\"")
            if str.eq(widget, "Switch") { out.push_str(" role=\"switch\"") }
            if ui_bool_prop(node, "checked") { out.push_str(" checked") }
        } else if str.eq(widget, "Slider") {
            out.push_str(" type=\"range\"")
            html_prop(mut out, node, "min")
            html_prop(mut out, node, "max")
            html_prop(mut out, node, "step")
        } else {
            html_prop(mut out, node, "type")
        }
        html_prop(mut out, node, "value")
    }
}

fn grid_columns(node: PureUiNode) -> i64 {
    let raw = node.prop("cols")
    let cols = str.parse_i64_or(raw, 1)
    if cols < 1 { return 1 }
    if cols > 1024 { return 1024 }
    cols
}

fn scroll_mode(id: i64) -> i64 {
    // 0 = full-page natural document flow, 1 = sticky viewport sidebar, 2 = fixed inner scroll container
    if id <= 0 || id >= g_style_specs.len() { return 0 }
    let bi = g_style_specs[id].base_idx
    if bi < 0 { return 0 }
    let b = g_style_bases[bi]
    if sb_has(b, SB_STICKY) { return 1 }
    if b.w_kind == DIM_PX || b.h_kind == DIM_PX { return 2 }
    0
}

fn scroll_sticky_top(id: i64) -> f64 {
    if id <= 0 || id >= g_style_specs.len() { return 0.0 }
    let bi = g_style_specs[id].base_idx
    if bi < 0 { return 0.0 }
    g_style_bases[bi].sticky_top
}

fn is_row_pre_text(id: i64) -> bool {
    if id <= 0 || id >= g_style_specs.len() { return false }
    let bi = g_style_specs[id].base_idx
    if bi < 0 { return false }
    let b = g_style_bases[bi]
    b.truncate == 0 && b.w_kind == DIM_AUTO && sb_has(b, SB_FLEX_SHRINK) && b.flex_shrink < 0.01
}

fn html_node(node: PureUiNode, in_row: bool, mut out: StringBuilder, mut css: StringBuilder, mut seen: HashSet, custom: fn(PureUiNode) -> str, attrs: fn(PureUiNode) -> str) {
    if node.tag_is("#text") {
        node.write_leaf_html(mut out)
        return
    }
    let widget = node.tag()
    if str.eq(widget, "Canvas") || str.eq(widget, "WebView") {
        let html = custom(node)
        if str.len(html) > 0 {
            let id = node.style()
            if id > 0 && id < g_style_specs.len() && seen.insert(id) { css_rules(mut css, id) }
            out.push_str(html)
            return
        }
    }
    let frag = str.eq(widget, "fragment")
    let tag = html_tag(widget)
    let id = node.style()
    let is_row = str.eq(widget, "HStack")
    var sc_mode: i64 = -1
    if !frag {
        out.push_byte(60)
        out.push_str(tag)
        if node.has_prop("id") {
            let name = node.id()
            html_attr(mut out, "id", name)
        }
        out.push_str(" class=\"gr-ui")
        let grid = str.eq(widget, "Grid")
        if grid { out.push_str(" gr-grid") }
        else if is_row { out.push_str(" gr-row") }
        else if str.eq(widget, "ZStack") { out.push_str(" gr-stack") }
        else if str.eq(widget, "ScrollView") {
            sc_mode = scroll_mode(id)
            if sc_mode == 0 { out.push_str(" gr-scroll-page") }
            else if sc_mode == 1 { out.push_str(" gr-scroll gr-scroll-sticky") }
            else { out.push_str(" gr-scroll") }
        } else if str.eq(tag, "div") { out.push_str(" gr-col") }
        if in_row && str.eq(widget, "Text") && is_row_pre_text(id) { out.push_str(" gr-pre") }
        let gap = node.has_prop("gap")
        if gap { out.push_str(" gr-gap") }
        if id > 0 && id < g_style_specs.len() {
            out.push_str(" gr-s")
            out.push_i64(id)
            if seen.insert(id) { css_rules(mut css, id) }
        }
        if node.has_prop("class") {
            out.push_byte(32)
            let cls = node.class()
            ui_push_escaped_html(mut out, cls)
        }
        out.push_byte(34)
        out.push_str(attrs(node))
        if grid || gap || sc_mode == 1 {
            out.push_str(" style=\"")
            if grid { out.push_str("--gr-cols:"); out.push_i64(grid_columns(node)); out.push_byte(59) }
            if gap { css_number(mut out, "--gr-gap:", ui_fmax(0.0, node.prop_f64("gap", 0.0)), "px") }
            if sc_mode == 1 { css_number(mut out, "--gr-sticky-top:", scroll_sticky_top(id), "px") }
            out.push_byte(34)
        }
        html_widget_attrs(mut out, node, widget, tag)
        out.push_byte(62)
        if str.eq(tag, "input") || str.eq(tag, "img") || str.eq(tag, "hr") || str.eq(tag, "br") { return }
    }
    if str.eq(tag, "textarea") {
        if node.has_prop("value") {
            let value = node.prop("value")
            ui_push_escaped_html(mut out, value)
        } else {
            let text = node.text()
            ui_push_escaped_html(mut out, text)
        }
    } else {
        var edge = node.first_edge()
        while edge >= 0 {
            let child = node.child_view(edge)
            html_node(child, is_row, mut out, mut css, mut seen, custom, attrs)
            edge = node.next_edge(edge)
        }
    }
    if !frag { out.push_str("</"); out.push_str(tag); out.push_byte(62) }
}

/// Write CSS and body separately. The callback may supply trusted markup for
/// a Canvas or WebView. An empty result keeps the default escaped element.
pub fn render_ssr_parts(root: PureUiNode, mut css: StringBuilder, mut body: StringBuilder, widget: fn(PureUiNode) -> str) {
    render_web_parts(root, mut css, mut body, widget, |_| { "" })
}

/// As render_ssr_parts, with trusted per-element attributes for the DOM host.
pub fn render_web_parts(root: PureUiNode, mut css: StringBuilder, mut body: StringBuilder,
                        widget: fn(PureUiNode) -> str, attrs: fn(PureUiNode) -> str) {
    ensure_ui_init()
    var seen = HashSet.new()
    css.push_str(UI_DEFAULT_CSS)
    html_node(root, false, mut body, mut css, mut seen, widget, attrs)
}

fn ui_render(root: PureUiNode, document: bool, title: str, desc: str) -> str {
    var css = StringBuilder.with_capacity(1024)
    var body = StringBuilder.with_capacity(1024)
    render_ssr_parts(root, mut css, mut body, |_| { "" })
    if document { return web_pure.document(title, desc, css.finish(), body.finish(), "") }
    var out = StringBuilder.with_capacity(css.len() + body.len() + 16)
    out.push_str("<style>")
    out.push_str(css.finish())
    out.push_str("</style>")
    out.push_str(body.finish())
    out.finish()
}

/// Return a self-contained HTML fragment with one set of rules per style handle.
pub fn render_ssr(root: PureUiNode) -> str {
    ui_render(root, false, "", "")
}

/// Return a static HTML document. Event callbacks are never serialized.
pub fn render_ssr_document(root: PureUiNode, title: str, description: str) -> str {
    ui_render(root, true, title, description)
}

// Headless layout. Flatten visible elements once, measure intrinsic sizes
// from the leaves, then distribute space from the viewport down.
const FLOW_COLUMN: i64 = 0
const FLOW_ROW: i64 = 1
const FLOW_STACK: i64 = 2
const FLOW_GRID: i64 = 3

struct LayoutBox {
    id_offset: i64, id_size: i64,
    key_offset: i64, key_size: i64,
    source: i64, parent: i64, first: i64, next: i64,
    style: StyleBase, from_style: StyleBase, paint: StyleBase,
    hover: bool, focus: bool, pressed: bool, checked: bool,
    duration: f64, elapsed: f64, toggle_from: f64,
    scroll_x: f64, scroll_y: f64, extent_x: f64, extent_y: f64,
    flow: i64, cols: i64,
    left: f64, top: f64, right: f64, bottom: f64,
    gx: f64, gy: f64, ml: f64,
    x: f64, y: f64, w: f64, h: f64,
    basis: f64, frozen: bool,
    // Unwrapped content width of a text leaf (0 otherwise) and the scroll
    // offset requested before the extent clamp of a provisional pass.
    text_w: f64, want_x: f64, want_y: f64,
}

// A display host may shape text with its real font stack. The callback is
// fn(text: str, style: StyleBase, font_size_bits: i64, wrap_bits: i64) -> i64
// returning (lines << 32) | (width * 64); wrap 0 measures a single line per
// paragraph. Headless layout keeps the deterministic estimate.
static mut g_text_measure: i64 = 0

pub fn ui_set_text_measure(fp: i64) { g_text_measure = fp }
pub fn ui_has_text_measure() -> bool { g_text_measure != 0 }

fn text_metrics(text: str, b: StyleBase, fs: f64, wrap: f64) -> i64 {
    __mem.call_fn_ptr4(g_text_measure, __mem.ptr_of(text), __mem.ptr_of(b),
                       __cpu.f64_to_bits(fs), __cpu.f64_to_bits(wrap))
}

/// Snapshot of visible element boxes in preorder, in logical pixels.
/// Supports single-line flex rows/columns, equal-column grids, overlays and
/// absolute children. Text uses a single-line estimate without font shaping.
/// The HTML renderer delegates wrapping and final text measurement to CSS.
pub struct PureLayout {
    boxes: Vec[LayoutBox], prev: Vec[LayoutBox],
    styles: Vec[StyleBase], prev_styles: Vec[StyleBase],
    ids: Bytes, by_source: Vec[i64], root: PureUiNode, theme: i64,
    hover: i64, focus: i64, pressed: i64, primary: i64,
    animations: i64, wrap_pass: bool,
}

fn layout_clamp(lo: f64, pct: f64, hi: f64, viewport: f64) -> f64 {
    ui_fmax(lo, ui_fmin(hi, viewport * pct * 0.01))
}

fn bounded_size(size: f64, min_kind: i64, lo: f64, max_kind: i64, hi: f64) -> f64 {
    var value = size
    if max_kind == DIM_PX { value = ui_fmin(value, hi) }
    if min_kind == DIM_PX { value = ui_fmax(value, lo) }
    ui_fmax(0.0, value)
}

fn bounded_w(b: StyleBase, w: f64) -> f64 {
    bounded_size(w, b.min_w_kind, b.min_w_val, b.max_w_kind, b.max_w_val)
}

fn bounded_h(b: StyleBase, h: f64) -> f64 {
    bounded_size(h, b.min_h_kind, b.min_h_val, b.max_h_kind, b.max_h_val)
}

// Apply defaults before the explicit style so users can override even the
// built-in dimensions and animation behavior of a control.
fn widget_style(mut b: StyleBase, tag: str, dark: bool, parent: StyleBase) -> StyleBase of(b) {
    if dark { b.color = color_pack_u8(244, 244, 245, 255) }
    else { b.color = color_pack_u8(24, 24, 27, 255) }
    b.font_weight = 400
    if parent.color != 0 {
        b.color = parent.color
        b.font_size = parent.font_size
        b.font_weight = parent.font_weight
        b.font_mono = parent.font_mono
        b.letter_spacing = parent.letter_spacing
        b.line_height = parent.line_height
        b.text_align = parent.text_align
    }
    if str.eq(tag, "H1") { b.font_size = 28.0; b.font_weight = 700 }
    else if str.eq(tag, "H2") { b.font_size = 22.0; b.font_weight = 700 }
    else if str.eq(tag, "H3") { b.font_size = 18.0; b.font_weight = 600 }
    else if str.eq(tag, "Code") { b.font_mono = 1 }
    else if str.eq(tag, "Spacer") { b.flex_grow = 1.0 }
    else if str.eq(tag, "ScrollView") { b.overflow_mode = OVERFLOW_SCROLL; b.flex_grow = 1.0 }
    else if str.eq(tag, "Button") || str.eq(tag, "Link") || str.eq(tag, "Badge") || str.eq(tag, "Pill") {
        b.dir = DIR_ROW
        b.align_items = ALIGN_CENTER
        b.justify = JUSTIFY_CENTER
        b.flex_shrink = 0.0
        if str.eq(tag, "Button") || str.eq(tag, "Link") {
            b.cursor_pointer = 1
            b.transition_ms = 120.0
            if str.eq(tag, "Button") {
                b.pad_l = 14.0; b.pad_r = 14.0; b.pad_t = 8.0; b.pad_b = 8.0
                b.radius = 8.0; b.font_weight = 500
            } else { b.justify = JUSTIFY_START }
        } else {
            b.pad_l = 8.0; b.pad_r = 8.0; b.pad_t = 3.0; b.pad_b = 3.0
            b.radius_full = 1; b.font_size = 12.0; b.font_weight = 600
            b.align_self = ALIGN_START
            let _ = sb_set_bit(b, SB_ALIGN_SELF)
        }
    } else if str.eq(tag, "Input") || str.eq(tag, "TextField") || str.eq(tag, "TextInput") ||
              str.eq(tag, "PasswordInput") || str.eq(tag, "TextArea") || str.eq(tag, "Card") {
        let card = str.eq(tag, "Card")
        let area = str.eq(tag, "TextArea")
        b.bdr_t = 1.0; b.bdr_r = 1.0; b.bdr_b = 1.0; b.bdr_l = 1.0
        b.bg = if dark { color_pack_u8(24, 24, 27, 255) } else { color_pack_u8(255, 255, 255, 255) }
        b.border_color = if dark { color_pack_u8(63, 63, 70, 255) } else { color_pack_u8(212, 212, 216, 255) }
        if card {
            b.pad_t = 16.0; b.pad_l = 16.0; b.radius = 12.0
        } else {
            b.h_kind = DIM_PX; b.min_w_kind = DIM_PX
            b.h_val = if area { 110.0 } else { 38.0 }
            b.min_w_val = if area { 160.0 } else { 120.0 }
            b.pad_t = if area { 8.0 } else { 6.0 }
            b.pad_l = if area { 8.0 } else { 10.0 }
            b.radius = 8.0; b.flex_shrink = 0.0
        }
        b.pad_b = b.pad_t; b.pad_r = b.pad_l
    } else if str.eq(tag, "Switch") || str.eq(tag, "Toggle") || str.eq(tag, "Checkbox") {
        b.w_kind = DIM_PX; b.h_kind = DIM_PX
        b.cursor_pointer = 1; b.flex_shrink = 0.0
        if str.eq(tag, "Checkbox") {
            b.w_val = 20.0; b.h_val = 20.0; b.radius = 5.0; b.transition_ms = 120.0
        } else {
            b.w_val = 44.0; b.h_val = 24.0; b.radius_full = 1
            b.transition_ms = 160.0; b.use_spring = 1
        }
    } else if str.eq(tag, "Slider") {
        b.h_kind = DIM_PX; b.h_val = 24.0; b.min_w_kind = DIM_PX; b.min_w_val = 120.0
        b.cursor_pointer = 1; b.flex_shrink = 0.0
    } else if str.eq(tag, "Progress") || str.eq(tag, "Divider") {
        b.h_kind = DIM_PX; b.h_val = if str.eq(tag, "Divider") { 1.0 } else { 8.0 }
        b.bg = if dark { color_pack_u8(39, 39, 42, 255) } else { color_pack_u8(228, 228, 231, 255) }
        b.flex_shrink = 0.0
    } else if str.eq(tag, "WebView") || str.eq(tag, "Canvas") {
        b.min_h_kind = DIM_PX; b.min_h_val = if str.eq(tag, "WebView") { 160.0 } else { 64.0 }
        b.overflow_mode = OVERFLOW_HIDDEN
    }
    b
}

fn style_slot(base: StyleBase, idx: i64) -> StyleBase of(base) {
    if idx < 0 { return base }
    sb_merge_vals(base, g_style_bases[idx])
}

fn resolved_style(mut slot: StyleBase, node: PureUiNode, widget: str, theme: i64, parent: StyleBase, hover: bool, focus: bool, pressed: bool) -> StyleBase of(slot) {
    let id = node.style()
    let base = ui_style_base(id)
    if theme < 0 { return sb_merge_vals(slot, base) }
    let dark = theme == 1
    var b = sb_merge_vals(widget_style(mut slot, widget, dark, parent), base)
    if id <= 0 || id >= g_style_specs.len() { return b }
    let sp = g_style_specs[id]
    b = style_slot(b, if dark { sp.st_dark } else { sp.st_light })
    if hover {
        b = style_slot(b, sp.st_hover)
        b = style_slot(b, if dark { sp.st_dark_hover } else { sp.st_light_hover })
    }
    if focus {
        b = style_slot(b, sp.st_focus)
        b = style_slot(b, if dark { sp.st_dark_focus } else { sp.st_light_focus })
    }
    if pressed {
        b = style_slot(b, sp.st_active)
        b = style_slot(b, if dark { sp.st_dark_active } else { sp.st_light_active })
    }
    b
}

fn motion_diff(a: StyleBase, b: StyleBase) -> bool {
    a.bg != b.bg || a.color != b.color || a.opacity != b.opacity || a.scale != b.scale ||
    a.translate_x != b.translate_x || a.translate_y != b.translate_y || a.rotate_deg != b.rotate_deg
}

fn lerp(a: f64, b: f64, t: f64) -> f64 { a + (b - a) * t }

fn mix_channel(a: i64, b: i64, shift: i64, t: f64) -> i64 {
    let x = (a >> shift) & 255
    let y = (b >> shift) & 255
    (lerp(x as f64, y as f64, t) + 0.5) as i64
}

fn mix_color(a: i64, b: i64, t: f64) -> i64 {
    if a == b { return a }
    color_pack_u8(mix_channel(a,b,24,t), mix_channel(a,b,16,t), mix_channel(a,b,8,t), mix_channel(a,b,0,t))
}

fn motion_t(box: LayoutBox) -> f64 {
    if box.duration <= 0.0 { return 1.0 }
    let st = box.style
    if st.use_spring != 0 && st.spring_stiffness > 0.0 && st.spring_damping >= 0.0 {
        return spring_at(st.spring_stiffness, st.spring_damping, box.elapsed * 0.001)
    }
    let t = box.elapsed / box.duration
    1.0 - (1.0 - t) * (1.0 - t) * (1.0 - t)
}

fn motion_toggle(box: LayoutBox) -> f64 {
    lerp(box.toggle_from, if box.checked { 1.0 } else { 0.0 }, motion_t(box))
}

fn motion_style(box: LayoutBox) -> StyleBase of(box) {
    if box.duration <= 0.0 { return box.style }
    let t = motion_t(box)
    let start = box.from_style
    let goal = box.style
    // Isolate the interpolated values from the target retained for next tick.
    var b = box.paint
    b.scale = lerp(start.scale, goal.scale, t)
    b.opacity = lerp(start.opacity, goal.opacity, t)
    b.translate_x = lerp(start.translate_x, goal.translate_x, t)
    b.translate_y = lerp(start.translate_y, goal.translate_y, t)
    b.rotate_deg = lerp(start.rotate_deg, goal.rotate_deg, t)
    b.bg = mix_color(start.bg, goal.bg, t)
    b.color = mix_color(start.color, goal.color, t)
    b
}

// A key is scoped to its parent. An explicit id survives changes of parent,
// and unkeyed children keep positional identity among siblings of a given tag.
fn node_key(node: PureUiNode, tag: str, id: str, scope: str, child: i64) -> str {
    let keyed = node.has_prop("key")
    var key = StringBuilder.with_capacity(str.len(scope) + 32)
    if !keyed && str.len(id) > 0 {
        key.push_byte(35)
        key.push_str(id)
        key.push_byte(58)
        key.push_str(tag)
    } else {
        key.push_str(scope)
        key.push_byte(47)
        key.push_str(tag)
        if keyed {
            let value = node.prop("key")
            key.push_byte(58)
            key.push_i64(str.len(value))
            key.push_byte(58)
            key.push_str(value)
        } else {
            key.push_byte(91)
            key.push_i64(child)
            key.push_byte(93)
        }
    }
    key.finish()
}

fn measure_node(mut layout: PureLayout, node: PureUiNode, viewport: f64, parent: i64, scope: str, ordinal: i64, lookup: StrMap) -> i64 {
    let widget = node.tag()
    let id = node.id()
    let key = node_key(node, widget, id, scope, ordinal)
    let old = lookup.get_or(key, -1)
    var hover = false
    var focus = false
    var pressed = false
    if old >= 0 {
        let prev = layout.prev[old]
        hover = prev.hover; focus = prev.focus; pressed = prev.pressed
    }
    let inherited = if parent < 0 { g_style_bases[0] } else { layout.boxes[parent].style }
    var styles = layout.styles
    let style_index = styles.len()
    styles.push(g_style_bases[0])
    var slot = styles[style_index]
    var b = resolved_style(mut slot, node, widget, layout.theme, inherited, hover, focus, pressed)

    if b.hidden != 0 { return -1 }
    var flow = FLOW_COLUMN
    if str.eq(widget, "HStack") { flow = FLOW_ROW }
    if sb_has(b, SB_DIR) || b.dir == DIR_ROW { flow = b.dir }
    if str.eq(widget, "Grid") { flow = FLOW_GRID }
    if str.eq(widget, "ZStack") { flow = FLOW_STACK }
    let cols = if flow == FLOW_GRID { grid_columns(node) } else { 1 }
    let gap = ui_fmax(0.0, node.prop_f64("gap", 0.0))
    var gx = if sb_has(b, SB_GAP_X) { b.gap_x } else { gap }
    var gy = if sb_has(b, SB_GAP_Y) { b.gap_y } else { gap }
    if sb_has(b, SB_GAP_CLAMP) {
        gx = layout_clamp(b.gap_c_lo, b.gap_c_vw, b.gap_c_hi, viewport)
        gy = gx
    }
    var pl = b.pad_l
    var pr = b.pad_r
    var pt = b.pad_t
    var pb = b.pad_b
    if sb_has(b, SB_PX_CLAMP) {
        let px = layout_clamp(b.px_c_lo, b.px_c_vw, b.px_c_hi, viewport)
        if !sb_has(b, SB_PL) { pl = px }
        if !sb_has(b, SB_PR) { pr = px }
    }
    if sb_has(b, SB_PT_CLAMP) { pt = layout_clamp(b.pt_c_lo, b.pt_c_vw, b.pt_c_hi, viewport) }
    if sb_has(b, SB_PB_CLAMP) { pb = layout_clamp(b.pb_c_lo, b.pb_c_vw, b.pb_c_hi, viewport) }
    var fs = b.font_size
    if sb_has(b, SB_FS_CLAMP) { fs = layout_clamp(b.fs_c_lo, b.fs_c_vw, b.fs_c_hi, viewport) }
    // Display hosts and descendants see the same resolved metrics that the
    // measure pass uses, including responsive padding and typography.
    slot.font_size = fs
    slot.pad_l = pl; slot.pad_r = pr; slot.pad_t = pt; slot.pad_b = pb
    let ml = if sb_has(b, SB_ML_EM) { fs * b.ml_em } else { b.mar_l }
    var boxes = layout.boxes
    var ids = layout.ids
    let idx = boxes.push_zeroed()
    var box = boxes[idx]
    box.id_offset = ids.len(); box.id_size = str.len(id)
    box.key_offset = ids.len() + str.len(id); box.key_size = str.len(key)
    box.source = node.node_index(); box.parent = parent
    box.first = -1; box.next = -1; box.flow = flow; box.cols = cols
    box.style = b; box.from_style = b; box.paint = b
    box.hover = hover; box.focus = focus; box.pressed = pressed
    box.checked = ui_bool_prop(node, "checked")
    box.left = pl + b.bdr_l; box.top = pt + b.bdr_t
    box.right = pr + b.bdr_r; box.bottom = pb + b.bdr_b
    box.gx = gx; box.gy = gy; box.ml = ml
    if old >= 0 {
        let prev = layout.prev[old]
        // The provisional pass clamps against an extent which may be too
        // short before text wraps. Restore the offset the frame asked for.
        box.scroll_x = if layout.wrap_pass { prev.want_x } else { prev.scroll_x }
        box.scroll_y = if layout.wrap_pass { prev.want_y } else { prev.scroll_y }
        box.want_x = box.scroll_x
        box.want_y = box.scroll_y
        if !node.has_prop("checked") && !node.has_fn_prop("on_toggle") { box.checked = prev.checked }
        if motion_diff(prev.style, b) || prev.checked != box.checked {
            box.from_style = motion_style(layout.prev[old])
            box.toggle_from = motion_toggle(prev)
            box.duration = if b.use_spring != 0 { 600.0 } else { b.transition_ms }
        } else if prev.duration > 0.0 {
            box.from_style = prev.from_style
            box.toggle_from = prev.toggle_from
            box.duration = prev.duration
            box.elapsed = prev.elapsed
        }
        if box.duration > 0.0 {
            let start = styles.len()
            styles.push(box.from_style)
            let paint_idx = styles.push_zeroed()
            b = styles[style_index]
            styles[paint_idx] = b
            box.style = b
            box.from_style = styles[start]
            box.paint = styles[paint_idx]
            layout.animations += 1
        }
    }
    if hover { layout.hover = idx }
    if focus { layout.focus = idx }
    if pressed { layout.pressed = idx }
    if b.overflow_mode == OVERFLOW_SCROLL && layout.primary < 0 { layout.primary = idx }
    ids.push_str(id)
    ids.push_str(key)
    var by_source = layout.by_source
    while by_source.len() <= box.source { by_source.push(-1) }
    by_source[box.source] = idx

    var count: i64 = 0
    var last: i64 = -1
    var row_height = 0.0
    var has_text = false
    var has_elem = false
    var edge = node.first_edge()
    while edge >= 0 {
        let child = node.child_view(edge)
        edge = node.next_edge(edge)
        if child.tag_is("#text") {
            let chars = child.leaf_chars()
            box.w += (chars as f64) * fs * (0.6 + b.letter_spacing)
            let line = if b.line_height > 0.0 { b.line_height } else { 1.2 }
            box.h = ui_fmax(box.h, fs * line)
            has_text = true
            continue
        }
        has_elem = true
        let ci = measure_node(mut layout, child, viewport, idx, key, count, lookup)
        if ci < 0 { continue }
        if last < 0 { box.first = ci }
        else {
            var prev = boxes[last]
            prev.next = ci
            boxes[last] = prev
        }
        last = ci
        let c = boxes[ci]
        let st = c.style
        if st.position == POS_ABSOLUTE { continue }
        let cw = c.w + c.ml + st.mar_r
        let ch = c.h + st.mar_t + st.mar_b
        if flow == FLOW_GRID {
            if count % cols == 0 && count > 0 {
                box.h += row_height + gy
                row_height = 0.0
            }
            row_height = ui_fmax(ch, row_height)
            box.w = ui_fmax(box.w, cw * (cols as f64) + gx * ((cols - 1) as f64))
        } else if flow == FLOW_ROW {
            if count > 0 { box.w += gx }
            box.w += cw
            box.h = ui_fmax(box.h, ch)
        } else if flow == FLOW_COLUMN {
            if count > 0 { box.h += gy }
            box.h += ch
            box.w = ui_fmax(box.w, cw)
        } else {
            box.w = ui_fmax(box.w, cw)
            box.h = ui_fmax(box.h, ch)
        }
        count += 1
    }
    if has_text && !has_elem && fs > 0.0 {
        // A text leaf: first its unwrapped width, then (in the wrap pass)
        // the line count at the width its container actually granted.
        let lh = fs * (if b.line_height > 0.0 { b.line_height } else { 1.2 })
        let hook = g_text_measure != 0
        let text = if hook { node.text() } else { "" }
        var lines: i64 = 1
        var tw = box.w
        if hook {
            let m = text_metrics(text, styles[style_index], fs, 0.0)
            tw = ((m & 0xffffffff) as f64) / 64.0
            lines = math.max(1, m >> 32)
        }
        box.text_w = ui_fmax(tw, 0.01)
        var w = tw
        if layout.wrap_pass && old >= 0 && b.truncate == 0 {
            let prev = layout.prev[old]
            let avail = prev.w - prev.left - prev.right
            if prev.text_w > 0.0 && avail > 0.0 && avail < tw - 0.5 {
                if hook {
                    let m = text_metrics(text, styles[style_index], fs, avail)
                    w = ui_fmin(avail, ((m & 0xffffffff) as f64) / 64.0)
                    lines = math.max(1, m >> 32)
                } else {
                    lines = math.max(1, math.ceil(tw / avail) as i64)
                    w = avail
                }
            }
        }
        box.w = w
        box.h = (lines as f64) * lh
    }
    box.w += box.left + box.right
    box.h += row_height + box.top + box.bottom
    if b.w_kind == DIM_PX { box.w = b.w_val }
    if b.h_kind == DIM_PX { box.h = b.h_val }
    box.w = bounded_w(b, box.w)
    box.h = bounded_h(b, box.h)
    boxes[idx] = box
    idx
}

fn layout_align(align: i64, free: f64) -> f64 {
    if align == ALIGN_CENTER { return free * 0.5 }
    if align == ALIGN_END { return free }
    0.0
}

// Resolve a single flex line. Freeze items that reach their min/max and
// redistribute only the remaining space among the still-flexible siblings.
fn flex_line(mut boxes: Vec[LayoutBox], first: i64, row: bool, available: f64, growing: bool) -> f64 {
    var remaining = available
    var weight = 0.0
    var ci = first
    while ci >= 0 {
        var c = boxes[ci]
        let b = c.style
        let size = if row { c.w } else { c.h }
        let factor = if growing { b.flex_grow } else { b.flex_shrink * c.basis }
        c.frozen = factor <= 0.0 || b.position == POS_ABSOLUTE ||
            (growing && c.basis > size) || (!growing && c.basis < size)
        if b.position != POS_ABSOLUTE {
            if c.frozen { remaining -= size }
            else { remaining -= c.basis; weight += factor }
        }
        boxes[ci] = c
        ci = c.next
    }
    while weight > 0.0 {
        var violation = 0.0
        ci = first
        while ci >= 0 {
            var c = boxes[ci]
            if !c.frozen {
                let b = c.style
                let factor = if growing { b.flex_grow } else { b.flex_shrink * c.basis }
                let target = c.basis + remaining * factor / weight
                let size = if row { bounded_w(b, target) } else { bounded_h(b, target) }
                violation += size - target
                if row { c.w = size } else { c.h = size }
                boxes[ci] = c
            }
            ci = c.next
        }
        if ui_fabs(violation) < 0.000001 { return 0.0 }
        let share = remaining / weight
        var changed = false
        ci = first
        while ci >= 0 {
            var c = boxes[ci]
            if !c.frozen {
                let b = c.style
                let factor = if growing { b.flex_grow } else { b.flex_shrink * c.basis }
                let target = c.basis + share * factor
                let size = if row { c.w } else { c.h }
                if (violation > 0.0 && size > target) || (violation < 0.0 && size < target) {
                    c.frozen = true
                    boxes[ci] = c
                    remaining -= size - c.basis
                    weight -= factor
                    changed = true
                }
            }
            ci = c.next
        }
        if !changed { break }
    }
    remaining
}

fn arrange_node(mut boxes: Vec[LayoutBox], idx: i64) {
    let parent = boxes[idx]
    if parent.first < 0 {
        boxes[idx].scroll_x = 0.0
        boxes[idx].scroll_y = 0.0
        return
    }
    let st = parent.style
    let scroll_x = parent.scroll_x
    let scroll_y = parent.scroll_y
    let x = parent.x + parent.left - scroll_x
    let y = parent.y + parent.top - parent.scroll_y
    var extent_x = 0.0
    var extent_y = 0.0
    let w = ui_fmax(0.0, parent.w - parent.left - parent.right)
    let h = ui_fmax(0.0, parent.h - parent.top - parent.bottom)
    let row = parent.flow == FLOW_ROW
    let flex = row || parent.flow == FLOW_COLUMN
    let grid = parent.flow == FLOW_GRID
    let cols = parent.cols
    let col_w = ui_fmax(0.0, (w - parent.gx * ((cols - 1) as f64)) / (cols as f64))
    var gap = if row { parent.gx } else { parent.gy }
    var available = if row { w } else { h }
    var occupied = 0.0
    var count: i64 = 0
    var ci = parent.first
    while ci >= 0 {
        var c = boxes[ci]
        let b = c.style
        let abs = b.position == POS_ABSOLUTE
        let avail_w = if grid && !abs { col_w } else { w }
        if b.w_kind == DIM_PCT { c.w = avail_w * b.w_val * 0.01 }
        if b.h_kind == DIM_PCT { c.h = h * b.h_val * 0.01 }
        if flex && !abs && b.flex_basis_kind == DIM_PX {
            if row { c.w = b.flex_basis_val } else { c.h = b.flex_basis_val }
        }
        c.basis = if row { c.w } else { c.h }
        c.w = bounded_w(b, c.w)
        c.h = bounded_h(b, c.h)
        boxes[ci] = c
        if flex && !abs {
            if count > 0 { available -= gap }
            if row { available -= c.ml + b.mar_r; occupied += c.w }
            else { available -= b.mar_t + b.mar_b; occupied += c.h }
            count += 1
        }
        ci = c.next
    }
    var cursor = 0.0
    var free = 0.0
    if flex && count > 0 && (st.overflow_mode != OVERFLOW_SCROLL || available >= occupied) {
        free = flex_line(mut boxes, parent.first, row, available, available > occupied)
    }
    if free > 0.0 {
        if st.justify == JUSTIFY_CENTER { cursor = free * 0.5 }
        else if st.justify == JUSTIFY_END { cursor = free }
        else if st.justify == JUSTIFY_BETWEEN && count > 1 { gap += free / ((count - 1) as f64) }
        else if st.justify == JUSTIFY_AROUND {
            cursor = free / (count as f64) * 0.5
            gap += cursor * 2.0
        } else if st.justify == JUSTIFY_EVENLY {
            cursor = free / ((count + 1) as f64)
            gap += cursor
        }
    }
    var col: i64 = 0
    var row_height = 0.0
    ci = parent.first
    while ci >= 0 {
        var c = boxes[ci]
        let b = c.style
        c.x = x + c.ml
        c.y = y + b.mar_t
        let mx = c.ml + b.mar_r
        let my = b.mar_t + b.mar_b
        var align = st.align_items
        if sb_has(b, SB_ALIGN_SELF) && b.align_self != ALIGN_AUTO { align = b.align_self }
        if b.position == POS_ABSOLUTE {
            if sb_has(b, SB_LEFT) && sb_has(b, SB_RIGHT) && b.w_kind == DIM_AUTO {
                c.w = bounded_w(b, w - b.left - b.right - mx)
            }
            if sb_has(b, SB_TOP) && sb_has(b, SB_BOTTOM) && b.h_kind == DIM_AUTO {
                c.h = bounded_h(b, h - b.top - b.bottom - my)
            }
            if sb_has(b, SB_LEFT) { c.x += b.left }
            else if sb_has(b, SB_RIGHT) { c.x = x + w - b.right - c.w - b.mar_r }
            if sb_has(b, SB_TOP) { c.y += b.top }
            else if sb_has(b, SB_BOTTOM) { c.y = y + h - b.bottom - c.h - b.mar_b }
        } else if flex {
            if row {
                if align == ALIGN_STRETCH && b.h_kind == DIM_AUTO { c.h = bounded_h(b, h - my) }
                c.x += cursor
                c.y += layout_align(align, h - c.h - my)
                cursor += c.w + mx + gap
            } else {
                if align == ALIGN_STRETCH && b.w_kind == DIM_AUTO { c.w = bounded_w(b, w - mx) }
                c.x += layout_align(align, w - c.w - mx)
                c.y += cursor
                cursor += c.h + my + gap
            }
        } else if grid {
            if b.w_kind == DIM_AUTO { c.w = bounded_w(b, col_w - mx) }
            c.x += (col as f64) * (col_w + parent.gx)
            c.y += cursor
            row_height = ui_fmax(row_height, c.h + my)
            col += 1
            if col == cols {
                cursor += row_height + parent.gy
                row_height = 0.0
                col = 0
            }
        } else {
            if align == ALIGN_STRETCH && b.w_kind == DIM_AUTO { c.w = bounded_w(b, w - mx) }
            if align == ALIGN_STRETCH && b.h_kind == DIM_AUTO { c.h = bounded_h(b, h - my) }
            c.x += layout_align(align, w - c.w - mx)
            c.y += layout_align(align, h - c.h - my)
        }
        if b.position == POS_RELATIVE {
            if sb_has(b, SB_LEFT) { c.x += b.left } else if sb_has(b, SB_RIGHT) { c.x -= b.right }
            if sb_has(b, SB_TOP) { c.y += b.top } else if sb_has(b, SB_BOTTOM) { c.y -= b.bottom }
        }
        extent_x = ui_fmax(extent_x, c.x - x + c.w + b.mar_r)
        extent_y = ui_fmax(extent_y, c.y - y + c.h + b.mar_b)
        boxes[ci] = c
        arrange_node(mut boxes, ci)
        ci = c.next
    }
    var updated = boxes[idx]
    updated.extent_x = ui_fmax(0.0, extent_x - w)
    updated.extent_y = ui_fmax(0.0, extent_y - h)
    updated.scroll_x = ui_fmin(updated.scroll_x, updated.extent_x)
    updated.scroll_y = ui_fmin(updated.scroll_y, updated.extent_y)
    boxes[idx] = updated
    if updated.scroll_x != scroll_x || updated.scroll_y != scroll_y { arrange_node(mut boxes, idx) }
}

impl PureLayout {
    /// Size an auto-sized root to the viewport. Explicit root dimensions win.
    pub fn compute(root: PureUiNode, width: f64, height: f64) -> PureLayout {
        var result = PureLayout.empty()
        result.rebuild(root, width, height, -1)
        result
    }

    pub fn empty() -> PureLayout {
        PureLayout {
            boxes: Vec[LayoutBox].new(), prev: Vec[LayoutBox].new(), ids: Bytes.new(), by_source: Vec[i64].new(),
            styles: Vec[StyleBase].new(), prev_styles: Vec[StyleBase].new(),
            root: 0 as PureUiNode, theme: -1, animations: 0, hover: -1, focus: -1, pressed: -1, primary: -1,
            wrap_pass: false,
        }
    }

    /// Reuse the previous frame's buffers and reconcile state by stable key.
    /// The caller owns root and must retain it until the next rebuild.
    /// Text is first laid out unwrapped (its max-content width, as a CSS flex
    /// basis). If a container then grants a text leaf less than that width,
    /// a second pass wraps it at the granted width so ancestors grow to fit.
    pub fn rebuild(mut self, root: PureUiNode, width: f64, height: f64, theme: i64) {
        self.wrap_pass = false
        self.layout_pass(root, width, height, theme)
        var wrap = false
        var i = 0
        while i < self.boxes.len() && !wrap {
            let b = self.boxes[i]
            wrap = b.text_w > 0.0 && b.style.truncate == 0 && b.w - b.left - b.right < b.text_w - 0.5
            i += 1
        }
        if wrap {
            self.wrap_pass = true
            self.layout_pass(root, width, height, theme)
            self.wrap_pass = false
        }
    }

    fn layout_pass(mut self, root: PureUiNode, width: f64, height: f64, theme: i64) {
        var lookup = StrMap.with_capacity(self.boxes.len())
        var i = 0
        while i < self.boxes.len() {
            let b = self.boxes[i]
            if b.key_size > 0 {
                let key = self.ids.slice_str(b.key_offset, b.key_size)
                lookup.insert(key, i)
            }
            i += 1
        }
        let spare = self.prev
        self.prev = self.boxes
        self.boxes = spare
        self.ids.clear()
        self.by_source.clear()
        self.boxes.clear()
        let spare_styles = self.prev_styles
        self.prev_styles = self.styles
        self.styles = spare_styles
        self.styles.clear()
        // LayoutBox holds references to its style, and to two additional
        // snapshots during a transition. Reserve before taking references:
        // recursion must never relocate a live box or one of its styles.
        ensure_ui_init()
        self.boxes.reserve(root.node_slots())
        self.styles.reserve(root.node_slots() * 3)
        self.root = (__mem.ptr_of(root) as PureUiNode)
        self.theme = theme
        self.focus = -1; self.hover = -1; self.pressed = -1; self.primary = -1; self.animations = 0
        let idx = measure_node(mut self, root, width, -1, "", 0, lookup)
        if idx >= 0 {
            var boxes = self.boxes
            var box = boxes[idx]
            let b = box.style
            if b.w_kind == DIM_AUTO { box.w = bounded_w(b, width) }
            if b.h_kind == DIM_AUTO { box.h = bounded_h(b, height) }
            if b.w_kind == DIM_PCT { box.w = bounded_w(b, width * b.w_val * 0.01) }
            if b.h_kind == DIM_PCT { box.h = bounded_h(b, height * b.h_val * 0.01) }
            boxes[idx] = box
            arrange_node(mut boxes, idx)
        }
        self.prev.clear()
        self.prev_styles.clear()
    }

    pub fn __drop(mut self) {
        __rt.bytes_free(self.boxes)
        __rt.bytes_free(self.prev)
        __rt.bytes_free(self.styles)
        __rt.bytes_free(self.prev_styles)
        __rt.vec_free(self.by_source)
        __rt.bytes_free(self.ids)
    }

    pub fn node_count(self) -> i64 { self.boxes.len() }

    /// Views borrow the window tree. The host consumes them during this frame.
    pub fn node_at(self, i: i64) -> PureUiNode of(self) { self.root.view(self.boxes[i].source) }
    pub fn style_at(self, i: i64) -> StyleBase of(self) { motion_style(self.boxes[i]) }
    pub fn index_of(self, node: PureUiNode) -> i64 {
        let i = node.node_index()
        if i < 0 || i >= self.by_source.len() { return -1 }
        self.by_source[i]
    }
    pub fn parent_at(self, i: i64) -> i64 { self.boxes[i].parent }
    pub fn x_at(self, i: i64) -> f64 { self.boxes[i].x }
    pub fn y_at(self, i: i64) -> f64 { self.boxes[i].y }
    pub fn w_at(self, i: i64) -> f64 { self.boxes[i].w }
    pub fn h_at(self, i: i64) -> f64 { self.boxes[i].h }
    pub fn scroll_x_at(self, i: i64) -> f64 { self.boxes[i].scroll_x }
    pub fn scroll_y_at(self, i: i64) -> f64 { self.boxes[i].scroll_y }
    pub fn extent_x_at(self, i: i64) -> f64 { self.boxes[i].extent_x }
    pub fn extent_y_at(self, i: i64) -> f64 { self.boxes[i].extent_y }
    pub fn toggle_at(self, i: i64) -> f64 { motion_toggle(self.boxes[i]) }
    pub fn checked_at(self, i: i64) -> bool { self.boxes[i].checked }
    pub fn focused_at(self, i: i64) -> bool { self.boxes[i].focus }
    pub fn focus_index(self) -> i64 { self.focus }
    pub fn hover_index(self) -> i64 { self.hover }
    pub fn pressed_index(self) -> i64 { self.pressed }
    pub fn primary_scroll(self) -> i64 { self.primary }
    pub fn active_animations(self) -> i64 { self.animations }

    pub fn advance(mut self, ms: i64) {
        if self.animations == 0 || ms <= 0 { return }
        var boxes = self.boxes
        var i = 0
        while i < boxes.len() {
            var b = boxes[i]
            if b.duration > 0.0 {
                b.elapsed += ms as f64
                if b.elapsed >= b.duration {
                    b.duration = 0.0
                    self.animations -= 1
                }
                boxes[i] = b
            }
            i += 1
        }
    }

    fn interaction(mut self, i: i64, hover: bool, focus: bool, pressed: bool) {
        if i < 0 || i >= self.boxes.len() { return }
        var boxes = self.boxes
        var b = boxes[i]
        b.hover = hover; b.focus = focus; b.pressed = pressed
        boxes[i] = b
    }

    /// Set interaction flags prior to a relayout. Reconciliation carries them
    /// with their keyed nodes when the builder reorders siblings.
    pub fn set_interaction(mut self, hover: i64, focus: i64, pressed: i64) {
        self.interaction(self.hover, false, false, false)
        self.interaction(self.focus, false, false, false)
        self.interaction(self.pressed, false, false, false)
        self.interaction(hover, true, hover == focus, hover == pressed)
        self.interaction(focus, focus == hover, true, focus == pressed)
        self.interaction(pressed, pressed == hover, pressed == focus, true)
        self.hover = hover; self.focus = focus; self.pressed = pressed
    }

    pub fn scrollable(self, i: i64) -> bool {
        let b = self.boxes[i]
        b.style.overflow_mode == OVERFLOW_SCROLL && (b.extent_x > 0.0 || b.extent_y > 0.0)
    }

    pub fn set_scroll(mut self, i: i64, x: f64, y: f64) {
        if i < 0 || i >= self.boxes.len() { return }
        var boxes = self.boxes
        var b = boxes[i]
        b.scroll_x = ui_clamp_f64(x, 0.0, b.extent_x)
        b.scroll_y = ui_clamp_f64(y, 0.0, b.extent_y)
        boxes[i] = b
        arrange_node(mut boxes, i)
    }

    /// Descend only inside clipping ancestors. Overlapping siblings compete
    /// by z-index first and then by paint order.
    fn hit_branch(self, i: i64, x: f64, y: f64) -> i64 {
        let b = self.boxes[i]
        if b.style.pointer_none != 0 { return -1 }
        let st = motion_style(b)
        let sx = x - st.translate_x
        let sy = y - st.translate_y
        let inside = sx >= b.x && sy >= b.y && sx < b.x + b.w && sy < b.y + b.h
        if !inside && st.overflow_mode != 0 { return -1 }
        var found = -1
        var z = 0
        var c = b.first
        while c >= 0 {
            let child = self.boxes[c]
            if found < 0 || child.style.z_index >= z {
                let hit = self.hit_branch(c, sx, sy)
                if hit >= 0 { found = hit; z = child.style.z_index }
            }
            c = child.next
        }
        if found >= 0 { return found }
        if inside { return i }
        -1
    }

    pub fn hit_test(self, x: f64, y: f64) -> i64 {
        if self.boxes.len() == 0 { return -1 }
        self.hit_branch(0, x, y)
    }

    fn write_inspector(self, i: i64, mut out: StringBuilder) {
        let b = self.boxes[i]
        let st = motion_style(b)
        let node = self.node_at(i)
        out.push_str("{\"tag\":")
        ui_push_json_str(mut out, node.tag())
        if b.id_size > 0 {
            out.push_str(",\"id\":")
            ui_push_json_str(mut out, node.id())
        }
        out.push_str(",\"x\":"); out.push_str(str.from_f64(b.x, 2))
        out.push_str(",\"y\":"); out.push_str(str.from_f64(b.y, 2))
        out.push_str(",\"w\":"); out.push_str(str.from_f64(b.w, 2))
        out.push_str(",\"h\":"); out.push_str(str.from_f64(b.h, 2))
        out.push_str(",\"scroll_x\":"); out.push_str(str.from_f64(b.scroll_x, 2))
        out.push_str(",\"scroll_y\":"); out.push_str(str.from_f64(b.scroll_y, 2))
        out.push_str(",\"opacity\":"); out.push_str(str.from_f64(st.opacity, 3))
        out.push_str(",\"scale\":"); out.push_str(str.from_f64(st.scale, 3))
        if b.first >= 0 {
            out.push_str(",\"children\":[")
            var c = b.first
            while c >= 0 {
                if c != b.first { out.push_byte(44) }
                self.write_inspector(c, mut out)
                c = self.boxes[c].next
            }
            out.push_byte(93)
        } else {
            let text = node.text()
            if str.len(text) > 0 { out.push_str(",\"text\":"); ui_push_json_str(mut out, text) }
        }
        out.push_byte(125)
    }

    pub fn inspector_json(self) -> str {
        if self.boxes.len() == 0 { return "null" }
        var out = StringBuilder.with_capacity(512)
        self.write_inspector(0, mut out)
        out.finish()
    }

    pub fn find(self, id: str) -> i64 {
        if str.len(id) == 0 { return -1 }
        var i: i64 = 0
        while i < self.boxes.len() {
            let b = self.boxes[i]
            if self.ids.slice_eq_str(b.id_offset, b.id_size, id) { return i }
            i += 1
        }
        -1
    }

    pub fn has_box(self, id: str) -> bool { self.find(id) >= 0 }

    pub fn box_x(self, id: str) -> f64 {
        let i = self.find(id)
        if i < 0 { return 0.0 }
        self.boxes[i].x
    }

    pub fn box_y(self, id: str) -> f64 {
        let i = self.find(id)
        if i < 0 { return 0.0 }
        self.boxes[i].y
    }

    pub fn box_w(self, id: str) -> f64 {
        let i = self.find(id)
        if i < 0 { return 0.0 }
        self.boxes[i].w
    }

    pub fn box_h(self, id: str) -> f64 {
        let i = self.find(id)
        if i < 0 { return 0.0 }
        self.boxes[i].h
    }

    pub fn layout_json(self) -> str {
        var out = StringBuilder.with_capacity(256)
        out.push_byte(91)
        var i: i64 = 0
        while i < self.boxes.len() {
            let b = self.boxes[i]
            if i > 0 { out.push_byte(44) }
            out.push_str("{\"id\":")
            ui_push_json_str(mut out, self.ids.slice_str(b.id_offset, b.id_size))
            out.push_str(",\"x\":"); ui_push_num_trimmed(mut out, b.x, 4)
            out.push_str(",\"y\":"); ui_push_num_trimmed(mut out, b.y, 4)
            out.push_str(",\"w\":"); ui_push_num_trimmed(mut out, b.w, 4)
            out.push_str(",\"h\":"); ui_push_num_trimmed(mut out, b.h, 4)
            out.push_byte(125)
            i += 1
        }
        out.push_byte(93)
        out.finish()
    }
}
