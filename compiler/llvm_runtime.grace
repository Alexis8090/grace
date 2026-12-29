// compiler/llvm_runtime.grace — LLVM IR Buffer Helpers, LocalKind Table,
// Runtime Declarations, and Complete 24-Module `std.*` Intrinsic Dispatch.

use std.str
use std.sys
use compiler.embedded.*

// ---------------------------------------------------------------------------
// LocalKind Constants
// ---------------------------------------------------------------------------
pub const LK_SCALAR: i64      = 0
pub const LK_BOOL: i64        = 1
pub const LK_STR: i64         = 2
pub const LK_OWNED_STR: i64   = 3
pub const LK_VEC: i64         = 4
pub const LK_STACK_VEC: i64   = 5
pub const LK_BYTES: i64       = 6
pub const LK_STACK_BYTES: i64 = 7
pub const LK_ARENA: i64       = 8
pub const LK_HASHMAP: i64     = 9
pub const LK_HASHSET: i64     = 10
pub const LK_STRMAP: i64      = 11
pub const LK_BITSET: i64      = 12
pub const LK_DEQUE: i64       = 13
pub const LK_HEAP: i64        = 14
pub const LK_SB: i64          = 15
pub const LK_STRVEC: i64      = 16
pub const LK_HTML: i64        = 17
pub const LK_UINODE: i64      = 18
pub const LK_HTTP: i64        = 19
pub const LK_JSON: i64             = 20
pub const LK_RNG: i64              = 21
pub const LK_ATOMIC: i64           = 22
pub const LK_FLOAT: i64            = 23
pub const LK_JSON_BUILDER: i64     = 24
pub const LK_DICT: i64             = 25
pub const LK_REGEX: i64            = 26
pub const LK_CLI: i64              = 27
pub const LK_HTTP_REQ: i64         = 28
pub const LK_HTTP_RESP: i64        = 29
pub const LK_HTTP_CLIENT_RESP: i64 = 30
pub const LK_FN: i64               = 31
pub const LK_TUPLE: i64            = 32
pub const LK_TOML: i64             = 33
pub const LK_TOML_BUILDER: i64     = 34
pub const LK_YAML: i64             = 35
pub const LK_YAML_BUILDER: i64     = 36
pub const LK_FLAT_VEC: i64         = 37
pub const LK_STACK_FLAT_VEC: i64   = 38

// First-class portable LLVM SIMD vector & mask LocalKinds
pub const LK_U8X16: i64            = 40
pub const LK_U8X32: i64            = 41
pub const LK_I32X4: i64            = 42
pub const LK_I32X8: i64            = 43
pub const LK_I32X16: i64           = 44
pub const LK_I64X2: i64            = 45
pub const LK_I64X4: i64            = 46
pub const LK_F32X4: i64            = 47
pub const LK_F32X8: i64            = 48
pub const LK_F32X16: i64           = 49
pub const LK_F64X2: i64            = 50
pub const LK_F64X4: i64            = 51
pub const LK_M8X16: i64            = 52
pub const LK_M8X32: i64            = 53
pub const LK_M32X4: i64            = 54
pub const LK_M32X8: i64            = 55
pub const LK_M32X16: i64           = 56
pub const LK_M64X2: i64            = 57
pub const LK_M64X4: i64            = 58

// Native Cross-Platform UI Runtime (`std.ui`) LocalKinds
pub const LK_UI_APP: i64           = 60
pub const LK_UI_WINDOW: i64        = 61
pub const LK_UI_SIGNAL: i64        = 62
pub const LK_UI_STR_SIGNAL: i64    = 63
pub const LK_UI_CANVAS: i64        = 64
pub const LK_UI_EVENT: i64         = 65
pub const LK_UI_COLOR: i64         = 66
pub const LK_UI_STYLE: i64         = 67

pub fn lk_is_bytes(k: i64) -> bool { k == LK_BYTES || k == LK_STACK_BYTES }
pub fn lk_is_vec(k: i64) -> bool { k == LK_VEC || k == LK_STACK_VEC }
pub fn lk_is_flat_vec(k: i64) -> bool { k == LK_FLAT_VEC || k == LK_STACK_FLAT_VEC }
pub fn lk_is_any_vec(k: i64) -> bool { lk_is_vec(k) || lk_is_flat_vec(k) }
pub fn lk_is_str(k: i64) -> bool { k == LK_STR || k == LK_OWNED_STR }
pub fn lk_is_simd_vec(k: i64) -> bool { k >= LK_U8X16 && k <= LK_F64X4 }
pub fn lk_is_simd_mask(k: i64) -> bool { k >= LK_M8X16 && k <= LK_M64X4 }
pub fn lk_is_simd(k: i64) -> bool { k >= LK_U8X16 && k <= LK_M64X4 }
pub fn lk_is_simd_float(k: i64) -> bool { k >= LK_F32X4 && k <= LK_F64X4 }
pub fn lk_is_simd_unsigned(k: i64) -> bool { k == LK_U8X16 || k == LK_U8X32 }

pub fn lk_simd_lanes(k: i64) -> i64 {
    if k == LK_U8X16 || k == LK_M8X16 { return 16 }
    if k == LK_U8X32 || k == LK_M8X32 { return 32 }
    if k == LK_I32X4 || k == LK_F32X4 || k == LK_M32X4 { return 4 }
    if k == LK_I32X8 || k == LK_F32X8 || k == LK_M32X8 { return 8 }
    if k == LK_I32X16 || k == LK_F32X16 || k == LK_M32X16 { return 16 }
    if k == LK_I64X2 || k == LK_F64X2 || k == LK_M64X2 { return 2 }
    if k == LK_I64X4 || k == LK_F64X4 || k == LK_M64X4 { return 4 }
    0
}

pub fn lk_simd_elem_bytes(k: i64) -> i64 {
    if k == LK_U8X16 || k == LK_U8X32 { return 1 }
    if k == LK_I32X4 || k == LK_I32X8 || k == LK_I32X16 || k == LK_F32X4 || k == LK_F32X8 || k == LK_F32X16 { return 4 }
    if k == LK_I64X2 || k == LK_I64X4 || k == LK_F64X2 || k == LK_F64X4 { return 8 }
    0
}

pub fn lk_simd_byte_width(k: i64) -> i64 {
    lk_simd_lanes(k) * lk_simd_elem_bytes(k)
}

pub fn lk_simd_elem_ty(k: i64) -> str {
    if k == LK_U8X16 || k == LK_U8X32 { return "i8" }
    if k == LK_I32X4 || k == LK_I32X8 || k == LK_I32X16 { return "i32" }
    if k == LK_I64X2 || k == LK_I64X4 { return "i64" }
    if k == LK_F32X4 || k == LK_F32X8 || k == LK_F32X16 { return "float" }
    if k == LK_F64X2 || k == LK_F64X4 { return "double" }
    if lk_is_simd_mask(k) { return "i1" }
    "i64"
}

pub fn lk_simd_mask_of(k: i64) -> i64 {
    if k == LK_U8X16 { return LK_M8X16 }
    if k == LK_U8X32 { return LK_M8X32 }
    if k == LK_I32X4 || k == LK_F32X4 { return LK_M32X4 }
    if k == LK_I32X8 || k == LK_F32X8 { return LK_M32X8 }
    if k == LK_I32X16 || k == LK_F32X16 { return LK_M32X16 }
    if k == LK_I64X2 || k == LK_F64X2 { return LK_M64X2 }
    if k == LK_I64X4 || k == LK_F64X4 { return LK_M64X4 }
    LK_BOOL
}

pub fn lk_llvm_ty(k: i64) -> str {
    if k == LK_U8X16 { return "<16 x i8>" }
    if k == LK_U8X32 { return "<32 x i8>" }
    if k == LK_I32X4 { return "<4 x i32>" }
    if k == LK_I32X8 { return "<8 x i32>" }
    if k == LK_I32X16 { return "<16 x i32>" }
    if k == LK_I64X2 { return "<2 x i64>" }
    if k == LK_I64X4 { return "<4 x i64>" }
    if k == LK_F32X4 { return "<4 x float>" }
    if k == LK_F32X8 { return "<8 x float>" }
    if k == LK_F32X16 { return "<16 x float>" }
    if k == LK_F64X2 { return "<2 x double>" }
    if k == LK_F64X4 { return "<4 x double>" }
    if k == LK_M8X16 { return "<16 x i1>" }
    if k == LK_M8X32 { return "<32 x i1>" }
    if k == LK_M32X4 { return "<4 x i1>" }
    if k == LK_M32X8 { return "<8 x i1>" }
    if k == LK_M32X16 { return "<16 x i1>" }
    if k == LK_M64X2 { return "<2 x i1>" }
    if k == LK_M64X4 { return "<4 x i1>" }
    "i64"
}

pub fn lk_simd_from_name(name: str) -> i64 {
    if str.eq(name, "u8x16") { return LK_U8X16 }
    if str.eq(name, "u8x32") { return LK_U8X32 }
    if str.eq(name, "i32x4") { return LK_I32X4 }
    if str.eq(name, "i32x8") { return LK_I32X8 }
    if str.eq(name, "i32x16") { return LK_I32X16 }
    if str.eq(name, "i64x2") { return LK_I64X2 }
    if str.eq(name, "i64x4") { return LK_I64X4 }
    if str.eq(name, "f32x4") { return LK_F32X4 }
    if str.eq(name, "f32x8") { return LK_F32X8 }
    if str.eq(name, "f32x16") { return LK_F32X16 }
    if str.eq(name, "f64x2") { return LK_F64X2 }
    if str.eq(name, "f64x4") { return LK_F64X4 }
    if str.eq(name, "m8x16") { return LK_M8X16 }
    if str.eq(name, "m8x32") { return LK_M8X32 }
    if str.eq(name, "m32x4") { return LK_M32X4 }
    if str.eq(name, "m32x8") { return LK_M32X8 }
    if str.eq(name, "m32x16") { return LK_M32X16 }
    if str.eq(name, "m64x2") { return LK_M64X2 }
    if str.eq(name, "m64x4") { return LK_M64X4 }
    0
}

pub fn lk_simd_reduce_suffix(k: i64) -> str {
    if k == LK_U8X16 { return "v16i8" }
    if k == LK_U8X32 { return "v32i8" }
    if k == LK_I32X4 { return "v4i32" }
    if k == LK_I32X8 { return "v8i32" }
    if k == LK_I32X16 { return "v16i32" }
    if k == LK_I64X2 { return "v2i64" }
    if k == LK_I64X4 { return "v4i64" }
    if k == LK_F32X4 { return "v4f32" }
    if k == LK_F32X8 { return "v8f32" }
    if k == LK_F32X16 { return "v16f32" }
    if k == LK_F64X2 { return "v2f64" }
    if k == LK_F64X4 { return "v4f64" }
    if k == LK_M8X16 || k == LK_M32X16 { return "v16i1" }
    if k == LK_M8X32 { return "v32i1" }
    if k == LK_M32X4 || k == LK_M64X4 { return "v4i1" }
    if k == LK_M32X8 { return "v8i1" }
    if k == LK_M64X2 { return "v2i1" }
    "v4i64"
}

pub fn lk_drop_fn(k: i64) -> str {
    if k == LK_OWNED_STR        { return "@grace_str_free" }
    if k == LK_VEC              { return "@grace_vec_free" }
    if k == LK_STACK_VEC        { return "@grace_vec_drop_buf" }
    if k == LK_FLAT_VEC         { return "@grace_bytes_free" }
    if k == LK_STACK_FLAT_VEC   { return "@grace_bytes_drop_buf" }
    if k == LK_BYTES            { return "@grace_bytes_free" }
    if k == LK_STACK_BYTES      { return "@grace_bytes_drop_buf" }
    if k == LK_ARENA            { return "@grace_arena_free" }
    if k == LK_HASHMAP          { return "@grace_map_free" }
    if k == LK_HASHSET          { return "@grace_set_free" }
    if k == LK_STRMAP           { return "@grace_strmap_free" }
    if k == LK_BITSET           { return "@grace_bitset_free" }
    if k == LK_DEQUE            { return "@grace_deque_free" }
    if k == LK_HEAP             { return "@grace_heap_free" }
    if k == LK_SB               { return "@grace_sb_free" }
    if k == LK_STRVEC           { return "@grace_strvec_free" }
    if k == LK_HTML             { return "@grace_html_free" }
    if k == LK_UINODE           { return "@grace_ui_free" }
    if k == LK_HTTP             { return "@grace_http_free" }
    if k == LK_JSON             { return "@grace_json_free" }
    if k == LK_TOML             { return "@grace_toml_free" }
    if k == LK_TOML_BUILDER     { return "@grace_tb_free" }
    if k == LK_YAML             { return "@grace_yaml_free" }
    if k == LK_YAML_BUILDER     { return "@grace_yb_free" }
    if k == LK_RNG              { return "@grace_rng_free" }
    if k == LK_ATOMIC           { return "@grace_atomic_free" }
    if k == LK_JSON_BUILDER     { return "@grace_jb_free" }
    if k == LK_DICT             { return "@grace_dict_free" }
    if k == LK_REGEX            { return "@grace_regex_free" }
    if k == LK_CLI              { return "@grace_cli_free" }
    if k == LK_HTTP_RESP        { return "@grace_http_resp_free" }
    if k == LK_HTTP_CLIENT_RESP { return "@grace_http_cresp_free" }
    ""
}

pub fn lk_from_type_name(name: str) -> i64 {
    if str.eq(name, "bool")        { return LK_BOOL }
    if str.eq(name, "f64") || str.eq(name, "f32") { return LK_FLOAT }
    if str.eq(name, "str")         { return LK_STR }
    if str.eq(name, "Bytes")       { return LK_BYTES }
    if str.eq(name, "Vec")         { return LK_VEC }
    if str.eq(name, "Arena")       { return LK_ARENA }
    if str.eq(name, "HashMap") || str.eq(name, "SecureMap") { return LK_HASHMAP }
    if str.eq(name, "HashSet")     { return LK_HASHSET }
    if str.eq(name, "StrMap")      { return LK_STRMAP }
    if str.eq(name, "BitSet")      { return LK_BITSET }
    if str.eq(name, "Deque")       { return LK_DEQUE }
    if str.eq(name, "BinaryHeap")  { return LK_HEAP }
    if str.eq(name, "StringBuilder") { return LK_SB }
    if str.eq(name, "StrVec")      { return LK_STRVEC }
    if str.eq(name, "Html")        { return LK_HTML }
    if str.eq(name, "UiNode")      { return LK_UINODE }
    if str.eq(name, "App")         { return LK_UI_APP }
    if str.eq(name, "Window")      { return LK_UI_WINDOW }
    if str.eq(name, "Signal")      { return LK_UI_SIGNAL }
    if str.eq(name, "StrSignal")   { return LK_UI_STR_SIGNAL }
    if str.eq(name, "UiCanvas")    { return LK_UI_CANVAS }
    if str.eq(name, "UiEvent")     { return LK_UI_EVENT }
    if str.eq(name, "Color")       { return LK_UI_COLOR }
    if str.eq(name, "Style")       { return LK_UI_STYLE }
    if str.eq(name, "HttpServer")  { return LK_HTTP }
    if str.eq(name, "JsonDoc")     { return LK_JSON }
    if str.eq(name, "TomlDoc")     { return LK_TOML }
    if str.eq(name, "TomlBuilder") { return LK_TOML_BUILDER }
    if str.eq(name, "YamlDoc")     { return LK_YAML }
    if str.eq(name, "YamlBuilder") { return LK_YAML_BUILDER }
    if str.eq(name, "Rng")         { return LK_RNG }
    if str.eq(name, "AtomicI64")   { return LK_ATOMIC }
    if str.eq(name, "JsonBuilder") { return LK_JSON_BUILDER }
    if str.eq(name, "Dict")        { return LK_DICT }
    if str.eq(name, "Regex")       { return LK_REGEX }
    if str.eq(name, "Cli")         { return LK_CLI }
    if str.eq(name, "Request")     { return LK_HTTP_REQ }
    if str.eq(name, "Response")    { return LK_HTTP_RESP }
    if str.eq(name, "HttpResp")    { return LK_HTTP_CLIENT_RESP }
    let sk = lk_simd_from_name(name)
    if sk != 0 { return sk }
    LK_SCALAR
}

pub fn rt_static_ctor_kind(tname: str, mth: str) -> i64 {
    if str.eq(tname, "Vec") && (str.eq(mth, "new") || str.eq(mth, "with_capacity") || str.eq(mth, "zeroed")) { return LK_VEC }
    if str.eq(tname, "Bytes") && (str.eq(mth, "new") || str.eq(mth, "with_capacity") || str.eq(mth, "zeroed") || str.eq(mth, "from_str")) { return LK_BYTES }
    let sk = lk_simd_from_name(tname)
    if sk != 0 && (str.eq(mth, "splat") || str.eq(mth, "zero") || str.eq(mth, "load") || str.eq(mth, "load_vec") || str.eq(mth, "load_str") ||
        str.eq(mth, "load_i8") || str.eq(mth, "load_u8") || str.eq(mth, "load_i16") || str.eq(mth, "load_u16") || str.eq(mth, "pack_i32x8"))
    {
        return sk
    }
    if str.eq(tname, "Arena") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_ARENA }
    if (str.eq(tname, "HashMap") || str.eq(tname, "SecureMap")) && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_HASHMAP }
    if str.eq(tname, "HashSet") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_HASHSET }
    if str.eq(tname, "StrMap") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_STRMAP }
    if str.eq(tname, "BitSet") && str.eq(mth, "new") { return LK_BITSET }
    if str.eq(tname, "Deque") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_DEQUE }
    if str.eq(tname, "BinaryHeap") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_HEAP }
    if str.eq(tname, "StringBuilder") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_SB }
    if str.eq(tname, "StrVec") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_STRVEC }
    if str.eq(tname, "Html") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_HTML }
    if str.eq(tname, "HttpServer") && str.eq(mth, "new") { return LK_HTTP }
    if str.eq(tname, "JsonDoc") && str.eq(mth, "parse") { return LK_JSON }
    if str.eq(tname, "JsonBuilder") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_JSON_BUILDER }
    if str.eq(tname, "TomlDoc") && str.eq(mth, "parse") { return LK_TOML }
    if str.eq(tname, "TomlBuilder") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_TOML_BUILDER }
    if str.eq(tname, "YamlDoc") && str.eq(mth, "parse") { return LK_YAML }
    if str.eq(tname, "YamlBuilder") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_YAML_BUILDER }
    if str.eq(tname, "Dict") && (str.eq(mth, "new") || str.eq(mth, "with_capacity")) { return LK_DICT }
    if str.eq(tname, "Regex") && str.eq(mth, "compile") { return LK_REGEX }
    if str.eq(tname, "Cli") && str.eq(mth, "new") { return LK_CLI }
    if str.eq(tname, "Response") && (str.eq(mth, "new") || str.eq(mth, "html") || str.eq(mth, "json") || str.eq(mth, "text") || str.eq(mth, "empty") || str.eq(mth, "redirect")) { return LK_HTTP_RESP }
    if str.eq(tname, "Rng") && str.eq(mth, "seeded") { return LK_RNG }
    if str.eq(tname, "AtomicI64") && str.eq(mth, "new") { return LK_ATOMIC }
    if str.eq(tname, "App") && str.eq(mth, "new") { return LK_UI_APP }
    if str.eq(tname, "Signal") && (str.eq(mth, "new") || str.eq(mth, "from_f64") || str.eq(mth, "from_bool")) { return LK_UI_SIGNAL }
    if str.eq(tname, "StrSignal") && str.eq(mth, "new") { return LK_UI_STR_SIGNAL }
    if str.eq(tname, "Style") && str.eq(mth, "new") { return LK_UI_STYLE }
    if str.eq(tname, "Color") && (str.eq(mth, "hex") || str.eq(mth, "hexa") || str.eq(mth, "rgb") || str.eq(mth, "rgba") || str.eq(mth, "parse") || str.eq(mth, "white") || str.eq(mth, "black") || str.eq(mth, "transparent")) { return LK_UI_COLOR }
    LK_SCALAR
}

// ---------------------------------------------------------------------------
// Global IR Builders & Counters (shared with compiler/llvm_codegen.grace)
// ---------------------------------------------------------------------------
pub static mut g_ir: StringBuilder   = 0
pub static mut g_glob: StringBuilder = 0
pub static mut g_help: StringBuilder = 0
pub static mut g_cg_sb_inited: i64   = 0
pub static mut g_tmp_id: i64         = 0
pub static mut g_lbl_id: i64         = 0
pub static mut g_str_id: i64         = 0
pub static mut g_helper_id: i64      = 0

pub fn cg_sb_init() {
    g_tmp_id = 0
    g_lbl_id = 0
    g_str_id = 0
    g_helper_id = 0
    if g_cg_sb_inited == 1 {
        g_ir.clear()
        g_glob.clear()
        g_help.clear()
        return
    }
    g_ir   = StringBuilder.with_capacity(65536)
    g_glob = StringBuilder.with_capacity(8192)
    g_help = StringBuilder.with_capacity(4096)
    g_cg_sb_inited = 1
}

pub fn ir_s(s: str) { g_ir.push_str(s) }
pub fn ir_i(n: i64) { g_ir.push_i64(n) }
pub fn ir_nl() { g_ir.push_byte(10) }
pub fn ir_ln(s: str) { g_ir.push_str(s); g_ir.push_byte(10) }

pub fn next_tmp() -> str {
    let n = g_tmp_id
    g_tmp_id += 1
    str.concat("%t", str.from_i64(n))
}

pub fn next_lbl(pfx: str) -> str {
    let n = g_lbl_id
    g_lbl_id += 1
    var sb = StringBuilder.with_capacity(24)
    sb.push_str(pfx)
    sb.push_byte(46)
    sb.push_i64(n)
    sb.finish()
}

pub fn to_i1(reg: str) -> str {
    let t = next_tmp()
    ir_s("  "); ir_s(t); ir_s(" = icmp ne i64 "); ir_s(reg); ir_ln(", 0")
    t
}

pub fn to_ptr(reg: str) -> str {
    let p = next_tmp()
    ir_s("  "); ir_s(p); ir_s(" = inttoptr i64 "); ir_s(reg); ir_ln(" to ptr")
    p
}

fn hex_digit_char(n: i64) -> i64 {
    if n < 10 { return 48 + n }
    55 + n
}

pub fn intern_cstr(text: str) -> str {
    let id = g_str_id
    g_str_id += 1
    let sym = str.concat("@.str.", str.from_i64(id))
    let slen = str.len(text)
    g_glob.push_str(sym)
    g_glob.push_str(" = private unnamed_addr constant [")
    g_glob.push_i64(slen + 1)
    g_glob.push_str(" x i8] c\"")
    var i: i64 = 0
    while i < slen {
        let b = str.byte_at(text, i)
        if b == 92 { g_glob.push_str("\\5C") }
        else if b == 34 { g_glob.push_str("\\22") }
        else if b >= 32 && b <= 126 { g_glob.push_byte(b) }
        else {
            g_glob.push_byte(92)
            g_glob.push_byte(hex_digit_char((b >> 4) & 15))
            g_glob.push_byte(hex_digit_char(b & 15))
        }
        i += 1
    }
    g_glob.push_str("\\00\"\n")
    sym
}

// ---------------------------------------------------------------------------
// Runtime Header Declarations (Portable or Host-Targeted)
// ---------------------------------------------------------------------------
pub fn emit_runtime_header_for_target(portable: bool, checked_arith: bool, target_triple: str) -> str {
    var h = StringBuilder.with_capacity(8192)
    h.push_str("; Generated by Grace Self-Hosted Compiler v")
    h.push_str(GRACE_VERSION)
    h.push_str(" (LLVM IR)\n")
    if !portable {
        if str.len(target_triple) > 0 && !str.eq(target_triple, "native") {
            h.push_str("target triple = \"")
            h.push_str(target_triple)
            h.push_str("\"\n\n")
        } else {
            let arch = sys.arch()
            let os = sys.os()
            if str.eq(arch, "x86_64") && str.eq(os, "linux") {
                h.push_str("target triple = \"x86_64-pc-linux-gnu\"\n\n")
            } else if str.eq(arch, "aarch64") && str.eq(os, "linux") {
                h.push_str("target triple = \"aarch64-unknown-linux-gnu\"\n\n")
            } else if str.eq(arch, "aarch64") && str.eq(os, "macos") {
                h.push_str("target triple = \"arm64-apple-darwin\"\n\n")
            } else if str.eq(arch, "x86_64") && str.eq(os, "macos") {
                h.push_str("target triple = \"x86_64-apple-darwin\"\n\n")
            } else if str.eq(arch, "x86_64") && str.eq(os, "windows") {
                h.push_str("target triple = \"x86_64-pc-windows-gnu\"\n\n")
            } else if str.eq(arch, "aarch64") && str.eq(os, "windows") {
                h.push_str("target triple = \"aarch64-pc-windows-gnu\"\n\n")
            }
        }
    }
    h.push_str("%GraceResult = type { i1, i64 }\n")
    h.push_str("%OverflowI64 = type { i64, i1 }\n")
    h.push_str("%GraceVec = type { ptr, i64, i64 }\n")
    h.push_str("@g_arena_cur = external global ptr\n")
    h.push_str("@g_arena_end = external global ptr\n")
    h.push_str("declare void @grace_trap(ptr, ptr) #0\n")
    h.push_str("declare void @grace_assert_fail(ptr) #0\n")
    h.push_str("declare void @grace_println_i64(i64)\n")
    h.push_str("declare void @grace_print_i64(i64)\n")
    h.push_str("declare void @grace_eprintln_i64(i64)\n")
    h.push_str("declare void @grace_eprint_i64(i64)\n")
    h.push_str("declare void @grace_println_f64(i64)\n")
    h.push_str("declare void @grace_print_f64(i64)\n")
    h.push_str("declare void @grace_eprintln_f64(i64)\n")
    h.push_str("declare void @grace_eprint_f64(i64)\n")
    h.push_str("declare ptr @grace_str_from_f64(i64, i64)\n")
    h.push_str("declare void @grace_println_str(ptr)\n")
    h.push_str("declare void @grace_print_str(ptr)\n")
    h.push_str("declare void @grace_str_free(ptr)\n")
    h.push_str("declare ptr @grace_str_dup(ptr)\n")
    // Vec
    h.push_str("declare void @grace_vec_init(ptr)\n")
    h.push_str("declare void @grace_vec_init_cap(ptr, i64)\n")
    h.push_str("declare void @grace_vec_init_zeroed(ptr, i64)\n")
    h.push_str("declare void @grace_vec_drop_buf(ptr)\n")
    h.push_str("declare noalias ptr @grace_vec_new()\n")
    h.push_str("declare noalias ptr @grace_vec_with_capacity(i64)\n")
    h.push_str("declare noalias ptr @grace_vec_zeroed(i64)\n")
    h.push_str("declare void @grace_vec_grow(ptr, i64)\n")
    h.push_str("declare void @grace_vec_push(ptr, i64)\n")
    h.push_str("declare i64 @grace_vec_pop(ptr)\n")
    h.push_str("declare void @grace_vec_clear(ptr)\n")
    h.push_str("declare i64 @grace_vec_len(ptr)\n")
    h.push_str("declare i64 @grace_vec_get_checked(ptr, i64)\n")
    h.push_str("declare i64 @grace_vec_get_unchecked(ptr, i64)\n")
    h.push_str("declare void @grace_vec_free(ptr)\n")
    // Stride-typed unboxed Vec[T]
    h.push_str("declare void @grace_buf_init_cap(ptr, i64, i64)\n")
    h.push_str("declare void @grace_buf_init_zeroed(ptr, i64, i64)\n")
    h.push_str("declare noalias ptr @grace_buf_with_capacity(i64, i64)\n")
    h.push_str("declare noalias ptr @grace_buf_zeroed(i64, i64)\n")
    h.push_str("declare void @grace_buf_grow(ptr, i64)\n")
    h.push_str("declare void @grace_buf_reserve(ptr, i64, i64)\n")
    h.push_str("declare void @grace_buf_resize_zeroed(ptr, i64, i64)\n")
    // Bytes
    h.push_str("declare void @grace_bytes_init(ptr)\n")
    h.push_str("declare void @grace_bytes_init_cap(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_init_zeroed(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_drop_buf(ptr)\n")
    h.push_str("declare noalias ptr @grace_bytes_new()\n")
    h.push_str("declare noalias ptr @grace_bytes_with_capacity(i64)\n")
    h.push_str("declare noalias ptr @grace_bytes_zeroed(i64)\n")
    h.push_str("declare noalias ptr @grace_bytes_from_str(ptr)\n")
    h.push_str("declare void @grace_bytes_grow(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_reserve(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_set_len(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_copy_from(ptr, i64, ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_bytes_slice_eq(ptr, i64, i64, ptr, i64)\n")
    h.push_str("declare i64 @grace_bytes_slice_eq_str(ptr, i64, i64, ptr)\n")
    h.push_str("declare ptr @grace_bytes_slice_str(ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_bytes_slice_hash(ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_bytes_slice_parse_i64(ptr, i64, i64)\n")
    h.push_str("declare void @grace_bytes_push(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_push_str(ptr, ptr)\n")
    h.push_str("declare void @grace_bytes_push_u32_le(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_push_u32_be(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_push_u64_le(ptr, i64)\n")
    h.push_str("declare void @grace_bytes_push_u64_be(ptr, i64)\n")
    h.push_str("declare i64 @grace_bytes_read_u32_le(ptr, i64)\n")
    h.push_str("declare i64 @grace_bytes_read_u32_be(ptr, i64)\n")
    h.push_str("declare i64 @grace_bytes_read_u64_le(ptr, i64)\n")
    h.push_str("declare i64 @grace_bytes_read_u64_be(ptr, i64)\n")
    h.push_str("declare i64 @grace_bytes_find_byte(ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_bytes_count_byte(ptr, i64)\n")
    h.push_str("declare i64 @grace_bytes_eq(ptr, ptr)\n")
    h.push_str("declare void @grace_bytes_fill(ptr, i64)\n")
    h.push_str("declare ptr @grace_bytes_to_str(ptr)\n")
    h.push_str("declare void @grace_bytes_clear(ptr)\n")
    h.push_str("declare i64 @grace_bytes_len(ptr)\n")
    h.push_str("declare void @grace_bytes_free(ptr)\n")
    // BitSet, Deque, Heap, SwissTable
    h.push_str("declare noalias ptr @grace_bitset_new(i64)\n")
    h.push_str("declare void @grace_bitset_set(ptr, i64)\n")
    h.push_str("declare void @grace_bitset_clear(ptr, i64)\n")
    h.push_str("declare i64 @grace_bitset_test(ptr, i64)\n")
    h.push_str("declare void @grace_bitset_toggle(ptr, i64)\n")
    h.push_str("declare i64 @grace_bitset_count(ptr)\n")
    h.push_str("declare i64 @grace_bitset_next_set(ptr, i64)\n")
    h.push_str("declare void @grace_bitset_clear_all(ptr)\n")
    h.push_str("declare void @grace_bitset_union_with(ptr, ptr)\n")
    h.push_str("declare void @grace_bitset_intersect_with(ptr, ptr)\n")
    h.push_str("declare void @grace_bitset_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_deque_new()\n")
    h.push_str("declare noalias ptr @grace_deque_with_capacity(i64)\n")
    h.push_str("declare void @grace_deque_push_back(ptr, i64)\n")
    h.push_str("declare void @grace_deque_push_front(ptr, i64)\n")
    h.push_str("declare i64 @grace_deque_pop_back(ptr)\n")
    h.push_str("declare i64 @grace_deque_pop_front(ptr)\n")
    h.push_str("declare i64 @grace_deque_peek_front(ptr)\n")
    h.push_str("declare i64 @grace_deque_peek_back(ptr)\n")
    h.push_str("declare i64 @grace_deque_len(ptr)\n")
    h.push_str("declare void @grace_deque_clear(ptr)\n")
    h.push_str("declare void @grace_deque_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_heap_new()\n")
    h.push_str("declare noalias ptr @grace_heap_with_capacity(i64)\n")
    h.push_str("declare void @grace_heap_push(ptr, i64)\n")
    h.push_str("declare i64 @grace_heap_pop(ptr)\n")
    h.push_str("declare i64 @grace_heap_peek(ptr)\n")
    h.push_str("declare i64 @grace_heap_len(ptr)\n")
    h.push_str("declare void @grace_heap_clear(ptr)\n")
    h.push_str("declare void @grace_heap_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_map_new()\n")
    h.push_str("declare noalias ptr @grace_map_with_capacity(i64)\n")
    h.push_str("declare noalias ptr @grace_smap_new()\n")
    h.push_str("declare noalias ptr @grace_smap_with_capacity(i64)\n")
    h.push_str("declare void @grace_map_insert(ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_map_get_or(ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_map_contains(ptr, i64)\n")
    h.push_str("declare i64 @grace_map_remove(ptr, i64)\n")
    h.push_str("declare i64 @grace_map_len(ptr)\n")
    h.push_str("declare void @grace_map_clear(ptr)\n")
    h.push_str("declare i64 @grace_map_sum_values(ptr)\n")
    h.push_str("declare void @grace_map_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_set_new()\n")
    h.push_str("declare noalias ptr @grace_set_with_capacity(i64)\n")
    h.push_str("declare i64 @grace_set_insert(ptr, i64)\n")
    h.push_str("declare i64 @grace_set_contains(ptr, i64)\n")
    h.push_str("declare i64 @grace_set_remove(ptr, i64)\n")
    h.push_str("declare i64 @grace_set_len(ptr)\n")
    h.push_str("declare void @grace_set_clear(ptr)\n")
    h.push_str("declare void @grace_set_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_strmap_new()\n")
    h.push_str("declare noalias ptr @grace_strmap_with_capacity(i64)\n")
    h.push_str("declare void @grace_strmap_insert(ptr, ptr, i64)\n")
    h.push_str("declare i64 @grace_strmap_get_or(ptr, ptr, i64)\n")
    h.push_str("declare i64 @grace_strmap_contains(ptr, ptr)\n")
    h.push_str("declare i64 @grace_strmap_remove(ptr, ptr)\n")
    h.push_str("declare i64 @grace_strmap_len(ptr)\n")
    h.push_str("declare void @grace_strmap_clear(ptr)\n")
    h.push_str("declare void @grace_strmap_free(ptr)\n")
    // Math, Bits, Rand, Atomic, Sort, Hash, Crypto, Enc
    h.push_str("declare i64 @grace_math_popcnt(i64)\n")
    h.push_str("declare i64 @grace_math_clz(i64)\n")
    h.push_str("declare i64 @grace_math_ctz(i64)\n")
    h.push_str("declare i64 @grace_math_rotl(i64, i64)\n")
    h.push_str("declare i64 @grace_math_rotr(i64, i64)\n")
    h.push_str("declare i64 @grace_math_saturating_add(i64, i64)\n")
    h.push_str("declare i64 @grace_math_saturating_sub(i64, i64)\n")
    h.push_str("declare i64 @grace_bits_zigzag_decode(i64)\n")
    h.push_str("declare i64 @grace_bits_varint_len(i64)\n")
    h.push_str("declare i64 @grace_bits_bswap64(i64)\n")
    h.push_str("declare i64 @grace_bits_bswap32(i64)\n")
    h.push_str("declare i64 @grace_rand_splitmix64(i64)\n")
    h.push_str("declare noalias ptr @grace_rng_seeded(i64)\n")
    h.push_str("declare i64 @grace_rng_next_i64(ptr)\n")
    h.push_str("declare i64 @grace_rng_range(ptr, i64, i64)\n")
    h.push_str("declare void @grace_rng_fill_bytes(ptr, ptr)\n")
    h.push_str("declare void @grace_rng_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_atomic_new(i64)\n")
    h.push_str("declare i64 @grace_atomic_load(ptr)\n")
    h.push_str("declare void @grace_atomic_store(ptr, i64)\n")
    h.push_str("declare i64 @grace_atomic_fetch_add(ptr, i64)\n")
    h.push_str("declare i64 @grace_atomic_fetch_sub(ptr, i64)\n")
    h.push_str("declare i64 @grace_atomic_cas(ptr, i64, i64)\n")
    h.push_str("declare void @grace_atomic_free(ptr)\n")
    h.push_str("declare void @grace_sort_i64_asc(ptr)\n")
    h.push_str("declare void @grace_sort_i64_desc(ptr)\n")
    h.push_str("declare i64 @grace_sort_nth_i64(ptr, i64)\n")
    h.push_str("declare i64 @grace_hash_wyhash_u64(i64, i64)\n")
    h.push_str("declare i64 @grace_hash_wyhash_bytes(ptr, i64)\n")
    h.push_str("declare i64 @grace_hash_wyhash_str(ptr, i64)\n")
    h.push_str("declare i64 @grace_hash_crc32c_bytes(ptr)\n")
    h.push_str("declare i64 @grace_hash_crc32c_str(ptr)\n")
    h.push_str("declare i64 @grace_hash_siphash13_bytes(ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_hash_fnv1a_bytes(ptr)\n")
    h.push_str("declare ptr @grace_crypto_sha256_str(ptr)\n")
    h.push_str("declare ptr @grace_crypto_sha256_bytes(ptr)\n")
    h.push_str("declare noalias ptr @grace_crypto_sha256_raw(ptr)\n")
    h.push_str("declare ptr @grace_crypto_hmac_sha256_str(ptr, ptr)\n")
    h.push_str("declare void @grace_crypto_chacha20_xor(ptr, ptr, ptr, i64)\n")
    h.push_str("declare i64 @grace_crypto_ct_eq_bytes(ptr, ptr)\n")
    h.push_str("declare i64 @grace_crypto_ct_eq_str(ptr, ptr)\n")
    h.push_str("declare ptr @grace_enc_hex_encode_bytes(ptr)\n")
    h.push_str("declare ptr @grace_enc_hex_encode_str(ptr)\n")
    h.push_str("declare noalias ptr @grace_enc_hex_decode(ptr)\n")
    h.push_str("declare ptr @grace_enc_base64_encode_bytes(ptr)\n")
    h.push_str("declare ptr @grace_enc_base64_encode_str(ptr)\n")
    h.push_str("declare ptr @grace_enc_base64url_encode_bytes(ptr)\n")
    h.push_str("declare noalias ptr @grace_enc_base64_decode(ptr)\n")
    // Str, StringBuilder, StrVec, Json, IO, FS, Sys, Web, UI, HTTP, Time, Arena
    h.push_str("declare i64 @grace_str_len(ptr)\n")
    h.push_str("declare i64 @grace_str_eq(ptr, ptr)\n")
    h.push_str("declare i64 @grace_str_cmp(ptr, ptr)\n")
    h.push_str("declare i64 @grace_str_find(ptr, ptr)\n")
    h.push_str("declare i64 @grace_str_starts_with(ptr, ptr)\n")
    h.push_str("declare i64 @grace_str_ends_with(ptr, ptr)\n")
    h.push_str("declare i64 @grace_str_count_byte(ptr, i64)\n")
    h.push_str("declare i64 @grace_str_is_valid_utf8(ptr)\n")
    h.push_str("declare i64 @grace_str_parse_i64_or(ptr, i64)\n")
    h.push_str("declare ptr @grace_str_trim(ptr)\n")
    h.push_str("declare ptr @grace_str_to_ascii_lower(ptr)\n")
    h.push_str("declare ptr @grace_str_to_ascii_upper(ptr)\n")
    h.push_str("declare ptr @grace_str_from_i64(i64)\n")
    h.push_str("declare i64 @grace_str_byte_at(ptr, i64)\n")
    h.push_str("declare ptr @grace_str_slice(ptr, i64, i64)\n")
    h.push_str("declare ptr @grace_str_concat(ptr, ptr)\n")
    h.push_str("declare ptr @grace_str_from_byte(i64)\n")
    h.push_str("declare i64 @grace_str_find_from(ptr, ptr, i64)\n")
    h.push_str("declare ptr @grace_str_replace_all(ptr, ptr, ptr)\n")
    h.push_str("declare i64 @grace_str_parse_f64_bits(ptr)\n")
    h.push_str("declare i64 @grace_str_parse_f64_or(ptr, i64)\n")
    h.push_str("declare noalias ptr @grace_str_split(ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_str_lines(ptr)\n")
    h.push_str("declare ptr @grace_str_repeat(ptr, i64)\n")
    h.push_str("declare ptr @grace_str_pad_left(ptr, i64, ptr)\n")
    h.push_str("declare ptr @grace_str_pad_right(ptr, i64, ptr)\n")
    h.push_str("declare i64 @grace_str_rfind(ptr, ptr)\n")
    h.push_str("declare ptr @grace_str_strip_prefix(ptr, ptr)\n")
    h.push_str("declare ptr @grace_str_strip_suffix(ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_sb_new()\n")
    h.push_str("declare noalias ptr @grace_sb_with_capacity(i64)\n")
    h.push_str("declare void @grace_sb_push_str(ptr, ptr)\n")
    h.push_str("declare void @grace_sb_push_slice(ptr, ptr, i64, i64)\n")
    h.push_str("declare void @grace_sb_push_byte(ptr, i64)\n")
    h.push_str("declare void @grace_sb_push_i64(ptr, i64)\n")
    h.push_str("declare void @grace_sb_push_f64(ptr, i64)\n")
    h.push_str("declare i64 @grace_sb_len(ptr)\n")
    h.push_str("declare void @grace_sb_clear(ptr)\n")
    h.push_str("declare ptr @grace_sb_finish(ptr)\n")
    h.push_str("declare void @grace_sb_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_strvec_new()\n")
    h.push_str("declare noalias ptr @grace_strvec_with_capacity(i64)\n")
    h.push_str("declare void @grace_strvec_push(ptr, ptr)\n")
    h.push_str("declare ptr @grace_strvec_get(ptr, i64)\n")
    h.push_str("declare void @grace_strvec_set(ptr, i64, ptr)\n")
    h.push_str("declare i64 @grace_strvec_len(ptr)\n")
    h.push_str("declare ptr @grace_strvec_pop(ptr)\n")
    h.push_str("declare void @grace_strvec_clear(ptr)\n")
    h.push_str("declare void @grace_strvec_sort(ptr)\n")
    h.push_str("declare ptr @grace_strvec_join(ptr, ptr)\n")
    h.push_str("declare void @grace_strvec_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_json_parse(ptr)\n")
    h.push_str("declare i64 @grace_json_is_valid(ptr)\n")
    h.push_str("declare i64 @grace_json_root_kind(ptr)\n")
    h.push_str("declare i64 @grace_json_len(ptr)\n")
    h.push_str("declare i64 @grace_json_count_nodes(ptr)\n")
    h.push_str("declare i64 @grace_json_get_i64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_json_get_bool(ptr, ptr)\n")
    h.push_str("declare ptr @grace_json_get_str(ptr, ptr)\n")
    h.push_str("declare i64 @grace_json_has_key(ptr, ptr)\n")
    h.push_str("declare ptr @grace_json_get_path(ptr, ptr)\n")
    h.push_str("declare i64 @grace_json_get_path_i64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_json_at_i64(ptr, i64)\n")
    h.push_str("declare ptr @grace_json_at_str(ptr, i64)\n")
    h.push_str("declare void @grace_json_free(ptr)\n")
    h.push_str("declare i64 @grace_json_validate(ptr)\n")
    h.push_str("declare ptr @grace_json_minify(ptr)\n")
    h.push_str("declare ptr @grace_json_stringify_i64_vec(ptr)\n")
    // TOML v1.0.0 & YAML 1.2 (Zero-Copy 16B Flat-Node SIMD)
    h.push_str("declare noalias ptr @grace_toml_parse(ptr)\n")
    h.push_str("declare i64 @grace_toml_is_valid(ptr)\n")
    h.push_str("declare i64 @grace_toml_len(ptr)\n")
    h.push_str("declare i64 @grace_toml_count_nodes(ptr)\n")
    h.push_str("declare i64 @grace_toml_has_key(ptr, ptr)\n")
    h.push_str("declare ptr @grace_toml_get_str(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_get_i64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_get_f64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_get_bool(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_has_path(ptr, ptr)\n")
    h.push_str("declare ptr @grace_toml_get_path(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_get_path_i64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_get_path_f64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_get_path_bool(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_path_len(ptr, ptr)\n")
    h.push_str("declare i64 @grace_toml_path_kind(ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_toml_keys(ptr)\n")
    h.push_str("declare ptr @grace_toml_to_json(ptr)\n")
    h.push_str("declare void @grace_toml_free(ptr)\n")
    h.push_str("declare i64 @grace_toml_validate(ptr)\n")
    h.push_str("declare ptr @grace_toml_str_to_json(ptr)\n")
    h.push_str("declare noalias ptr @grace_tb_new()\n")
    h.push_str("declare noalias ptr @grace_tb_with_capacity(i64)\n")
    h.push_str("declare void @grace_tb_table(ptr, ptr)\n")
    h.push_str("declare void @grace_tb_array_table(ptr, ptr)\n")
    h.push_str("declare void @grace_tb_kv_str(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_tb_kv_i64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_tb_kv_f64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_tb_kv_bool(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_tb_kv_i64_array(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_tb_kv_str_array(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_tb_comment(ptr, ptr)\n")
    h.push_str("declare void @grace_tb_blank(ptr)\n")
    h.push_str("declare ptr @grace_tb_finish(ptr)\n")
    h.push_str("declare void @grace_tb_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_yaml_parse(ptr)\n")
    h.push_str("declare i64 @grace_yaml_is_valid(ptr)\n")
    h.push_str("declare i64 @grace_yaml_root_kind(ptr)\n")
    h.push_str("declare i64 @grace_yaml_len(ptr)\n")
    h.push_str("declare i64 @grace_yaml_count_nodes(ptr)\n")
    h.push_str("declare i64 @grace_yaml_has_key(ptr, ptr)\n")
    h.push_str("declare ptr @grace_yaml_get_str(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_get_i64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_get_f64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_get_bool(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_has_path(ptr, ptr)\n")
    h.push_str("declare ptr @grace_yaml_get_path(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_get_path_i64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_get_path_f64(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_get_path_bool(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_path_len(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_path_kind(ptr, ptr)\n")
    h.push_str("declare i64 @grace_yaml_at_i64(ptr, i64)\n")
    h.push_str("declare ptr @grace_yaml_at_str(ptr, i64)\n")
    h.push_str("declare noalias ptr @grace_yaml_keys(ptr)\n")
    h.push_str("declare ptr @grace_yaml_to_json(ptr)\n")
    h.push_str("declare void @grace_yaml_free(ptr)\n")
    h.push_str("declare i64 @grace_yaml_validate(ptr)\n")
    h.push_str("declare ptr @grace_yaml_str_to_json(ptr)\n")
    h.push_str("declare noalias ptr @grace_yb_new()\n")
    h.push_str("declare noalias ptr @grace_yb_with_capacity(i64)\n")
    h.push_str("declare void @grace_yb_begin_map(ptr, ptr)\n")
    h.push_str("declare void @grace_yb_end_map(ptr)\n")
    h.push_str("declare void @grace_yb_begin_seq(ptr, ptr)\n")
    h.push_str("declare void @grace_yb_end_seq(ptr)\n")
    h.push_str("declare void @grace_yb_kv_str(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_yb_kv_i64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_yb_kv_f64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_yb_kv_bool(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_yb_kv_null(ptr, ptr)\n")
    h.push_str("declare void @grace_yb_item_str(ptr, ptr)\n")
    h.push_str("declare void @grace_yb_item_i64(ptr, i64)\n")
    h.push_str("declare void @grace_yb_item_bool(ptr, i64)\n")
    h.push_str("declare void @grace_yb_comment(ptr, ptr)\n")
    h.push_str("declare ptr @grace_yb_finish(ptr)\n")
    h.push_str("declare void @grace_yb_free(ptr)\n")
    // JsonBuilder, Dict, Regex, Cli
    h.push_str("declare noalias ptr @grace_jb_new()\n")
    h.push_str("declare noalias ptr @grace_jb_with_capacity(i64)\n")
    h.push_str("declare void @grace_jb_begin_obj(ptr)\n")
    h.push_str("declare void @grace_jb_end_obj(ptr)\n")
    h.push_str("declare void @grace_jb_begin_arr(ptr)\n")
    h.push_str("declare void @grace_jb_end_arr(ptr)\n")
    h.push_str("declare void @grace_jb_key(ptr, ptr)\n")
    h.push_str("declare void @grace_jb_kv_str(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_jb_kv_i64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_jb_kv_f64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_jb_kv_bool(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_jb_kv_null(ptr, ptr)\n")
    h.push_str("declare void @grace_jb_kv_raw(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_jb_push_str(ptr, ptr)\n")
    h.push_str("declare void @grace_jb_push_i64(ptr, i64)\n")
    h.push_str("declare void @grace_jb_push_f64(ptr, i64)\n")
    h.push_str("declare void @grace_jb_push_bool(ptr, i64)\n")
    h.push_str("declare void @grace_jb_push_null(ptr)\n")
    h.push_str("declare void @grace_jb_push_raw(ptr, ptr)\n")
    h.push_str("declare ptr @grace_jb_finish(ptr)\n")
    h.push_str("declare void @grace_jb_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_dict_new()\n")
    h.push_str("declare noalias ptr @grace_dict_with_capacity(i64)\n")
    h.push_str("declare void @grace_dict_set(ptr, ptr, ptr)\n")
    h.push_str("declare ptr @grace_dict_get(ptr, ptr)\n")
    h.push_str("declare ptr @grace_dict_get_or(ptr, ptr, ptr)\n")
    h.push_str("declare i64 @grace_dict_contains(ptr, ptr)\n")
    h.push_str("declare i64 @grace_dict_remove(ptr, ptr)\n")
    h.push_str("declare i64 @grace_dict_len(ptr)\n")
    h.push_str("declare noalias ptr @grace_dict_keys(ptr)\n")
    h.push_str("declare void @grace_dict_clear(ptr)\n")
    h.push_str("declare void @grace_dict_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_regex_compile(ptr)\n")
    h.push_str("declare i64 @grace_regex_is_valid(ptr)\n")
    h.push_str("declare i64 @grace_regex_is_match(ptr, ptr)\n")
    h.push_str("declare ptr @grace_regex_find(ptr, ptr)\n")
    h.push_str("declare i64 @grace_regex_find_start(ptr, ptr)\n")
    h.push_str("declare i64 @grace_regex_find_end(ptr, ptr)\n")
    h.push_str("declare ptr @grace_regex_group(ptr, ptr, i64)\n")
    h.push_str("declare noalias ptr @grace_regex_find_all(ptr, ptr)\n")
    h.push_str("declare ptr @grace_regex_replace_all(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_regex_free(ptr)\n")
    h.push_str("declare i64 @grace_re_is_match(ptr, ptr)\n")
    h.push_str("declare ptr @grace_re_find(ptr, ptr)\n")
    h.push_str("declare ptr @grace_re_replace_all(ptr, ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_cli_new(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_cli_flag(ptr, ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_cli_opt(ptr, ptr, ptr, ptr, ptr)\n")
    h.push_str("declare i64 @grace_cli_parse(ptr)\n")
    h.push_str("declare i64 @grace_cli_parse_args(ptr, ptr)\n")
    h.push_str("declare i64 @grace_cli_has(ptr, ptr)\n")
    h.push_str("declare ptr @grace_cli_get(ptr, ptr)\n")
    h.push_str("declare i64 @grace_cli_get_i64(ptr, ptr, i64)\n")
    h.push_str("declare i64 @grace_cli_pos_count(ptr)\n")
    h.push_str("declare ptr @grace_cli_pos(ptr, i64)\n")
    h.push_str("declare ptr @grace_cli_subcommand(ptr)\n")
    h.push_str("declare i64 @grace_cli_wants_help(ptr)\n")
    h.push_str("declare i64 @grace_cli_wants_version(ptr)\n")
    h.push_str("declare ptr @grace_cli_help_text(ptr)\n")
    h.push_str("declare void @grace_cli_free(ptr)\n")
    h.push_str("declare i64 @grace_term_is_tty()\n")
    h.push_str("declare i64 @grace_term_width()\n")
    h.push_str("declare i64 @grace_term_color_enabled()\n")
    h.push_str("declare ptr @grace_ansi_wrap(ptr, ptr)\n")
    h.push_str("declare ptr @grace_ansi_strip(ptr)\n")
    h.push_str("declare ptr @grace_cli_prompt(ptr)\n")
    h.push_str("declare i64 @grace_cli_confirm(ptr, i64)\n")
    h.push_str("declare void @grace_io_print(ptr)\n")
    h.push_str("declare void @grace_io_println(ptr)\n")
    h.push_str("declare void @grace_io_eprintln(ptr)\n")
    h.push_str("declare void @grace_io_eprint(ptr)\n")
    h.push_str("declare void @grace_io_flush()\n")
    h.push_str("declare ptr @grace_fs_read_text(ptr)\n")
    h.push_str("declare noalias ptr @grace_fs_read_bytes(ptr)\n")
    h.push_str("declare i64 @grace_fs_write_text(ptr, ptr)\n")
    h.push_str("declare i64 @grace_fs_write_bytes(ptr, ptr)\n")
    h.push_str("declare i64 @grace_fs_exists(ptr)\n")
    h.push_str("declare i64 @grace_fs_file_size(ptr)\n")
    h.push_str("declare i64 @grace_fs_remove(ptr)\n")
    h.push_str("declare i64 @grace_fs_mkdir_all(ptr)\n")
    h.push_str("declare i64 @grace_fs_copy_file(ptr, ptr)\n")
    h.push_str("declare i64 @grace_fs_is_file(ptr)\n")
    h.push_str("declare i64 @grace_fs_is_dir(ptr)\n")
    h.push_str("declare i64 @grace_fs_mtime_sec(ptr)\n")
    h.push_str("declare i64 @grace_fs_rename(ptr, ptr)\n")
    h.push_str("declare i64 @grace_fs_hard_link(ptr, ptr)\n")
    h.push_str("declare i64 @grace_fs_chmod_exec(ptr)\n")
    h.push_str("declare i64 @grace_fs_remove_all(ptr)\n")
    h.push_str("declare noalias ptr @grace_fs_list_dir(ptr)\n")
    h.push_str("declare ptr @grace_fs_path_parent(ptr)\n")
    h.push_str("declare ptr @grace_fs_path_stem(ptr)\n")
    h.push_str("declare ptr @grace_fs_path_ext(ptr)\n")
    h.push_str("declare ptr @grace_fs_path_join(ptr, ptr)\n")
    h.push_str("declare i64 @grace_fs_append_text(ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_fs_walk_dir(ptr)\n")
    h.push_str("declare noalias ptr @grace_fs_read_lines(ptr)\n")
    h.push_str("declare ptr @grace_fs_abs_path(ptr)\n")
    h.push_str("declare i64 @grace_fs_glob_match(ptr, ptr)\n")
    h.push_str("declare void @grace_sys_init_args(i32, ptr)\n")
    h.push_str("declare i64 @grace_sys_argc()\n")
    h.push_str("declare ptr @grace_sys_arg(i64)\n")
    h.push_str("declare ptr @grace_sys_env(ptr)\n")
    h.push_str("declare i64 @grace_sys_has_env(ptr)\n")
    h.push_str("declare i64 @grace_sys_pid()\n")
    h.push_str("declare ptr @grace_sys_arch()\n")
    h.push_str("declare ptr @grace_sys_os()\n")
    h.push_str("declare ptr @grace_sys_cwd()\n")
    h.push_str("declare ptr @grace_sys_temp_dir()\n")
    h.push_str("declare ptr @grace_sys_find_in_path(ptr)\n")
    h.push_str("declare i64 @grace_sys_exec_argv(ptr)\n")
    h.push_str("declare i64 @grace_sys_exec_capture(ptr)\n")
    h.push_str("declare i64 @grace_sys_exec_capture_stdin(ptr, ptr)\n")
    h.push_str("declare ptr @grace_sys_last_stdout()\n")
    h.push_str("declare ptr @grace_sys_last_stderr()\n")
    h.push_str("declare i64 @grace_sys_cpu_count()\n")
    h.push_str("declare i64 @grace_sys_exec_parallel(ptr, i64)\n")
    h.push_str("declare ptr @grace_sys_read_stdin_line()\n")
    h.push_str("declare i64 @grace_sys_stdin_eof()\n")
    h.push_str("declare ptr @grace_sys_read_stdin_bytes(i64)\n")
    h.push_str("declare void @grace_sys_exit(i64) #0\n")
    h.push_str("declare i64 @grace_sys_set_env(ptr, ptr)\n")
    h.push_str("declare i64 @grace_sys_unset_env(ptr)\n")
    h.push_str("declare i64 @grace_sys_chdir(ptr)\n")
    h.push_str("declare ptr @grace_sys_read_stdin_all()\n")
    h.push_str("declare ptr @grace_sys_home_dir()\n")
    h.push_str("declare noalias ptr @grace_html_new()\n")
    h.push_str("declare noalias ptr @grace_html_with_capacity(i64)\n")
    h.push_str("declare void @grace_html_free(ptr)\n")
    h.push_str("declare i64 @grace_html_len(ptr)\n")
    h.push_str("declare void @grace_html_clear(ptr)\n")
    h.push_str("declare ptr @grace_html_finish(ptr)\n")
    h.push_str("declare ptr @grace_html_into_str(ptr)\n")
    h.push_str("declare void @grace_html_raw(ptr, ptr)\n")
    h.push_str("declare void @grace_html_raw_len(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_html_text(ptr, ptr)\n")
    h.push_str("declare void @grace_html_i64(ptr, i64)\n")
    h.push_str("declare void @grace_html_bool(ptr, i64)\n")
    h.push_str("declare void @grace_html_open(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_html_open_id(ptr, ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_html_open_attrs(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_html_close(ptr, ptr)\n")
    h.push_str("declare void @grace_html_elem(ptr, ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_html_link(ptr, ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_html_code_grace(ptr, ptr)\n")
    h.push_str("declare void @grace_html_island(ptr, ptr, ptr, ptr, ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_ui_elem(ptr, ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_ui_fragment()\n")
    h.push_str("declare noalias ptr @grace_ui_text_node(ptr)\n")
    h.push_str("declare ptr @grace_ui_retain(ptr)\n")
    h.push_str("declare void @grace_ui_free(ptr)\n")
    h.push_str("declare void @grace_ui_set_prop_str(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_ui_set_prop_i64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_ui_set_prop_bool(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_ui_set_prop_f64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_ui_set_prop_fn(ptr, ptr, i64, i64)\n")
    h.push_str("declare void @grace_ui_set_style(ptr, ptr)\n")
    h.push_str("declare i64 @grace_ui_prop_f64(ptr, ptr, i64)\n")
    h.push_str("declare void @grace_ui_append_child(ptr, ptr)\n")
    h.push_str("declare void @grace_ui_append_text(ptr, ptr)\n")
    h.push_str("declare void @grace_ui_append_i64(ptr, i64)\n")
    h.push_str("declare void @grace_ui_append_bool(ptr, i64)\n")
    h.push_str("declare ptr @grace_ui_tag(ptr)\n")
    h.push_str("declare ptr @grace_ui_id(ptr)\n")
    h.push_str("declare ptr @grace_ui_class(ptr)\n")
    h.push_str("declare ptr @grace_ui_text(ptr)\n")
    h.push_str("declare ptr @grace_ui_prop(ptr, ptr)\n")
    h.push_str("declare i64 @grace_ui_has_prop(ptr, ptr)\n")
    h.push_str("declare i64 @grace_ui_child_count(ptr)\n")
    h.push_str("declare ptr @grace_ui_child(ptr, i64)\n")
    h.push_str("declare ptr @grace_ui_find_id(ptr, ptr)\n")
    h.push_str("declare ptr @grace_ui_to_json(ptr)\n")
    h.push_str("declare ptr @grace_ui_to_html(ptr)\n")
    h.push_str("declare i64 @grace_ui_diff_count(ptr, ptr)\n")
    // Native Cross-Platform UI Runtime (`std.ui` — GDK4/GTK4 + macOS AppKit + Headless)
    h.push_str("declare ptr @grace_nui_default_backend()\n")
    h.push_str("declare void @grace_nui_batch(i64)\n")
    h.push_str("declare i64 @grace_nui_color_hex(i64)\n")
    h.push_str("declare i64 @grace_nui_color_hexa(i64)\n")
    h.push_str("declare i64 @grace_nui_color_rgb(i64, i64, i64)\n")
    h.push_str("declare i64 @grace_nui_color_rgba(i64, i64, i64, i64)\n")
    h.push_str("declare i64 @grace_nui_color_parse(ptr)\n")
    h.push_str("declare i64 @grace_nui_color_alpha(i64, i64)\n")
    h.push_str("declare noalias ptr @grace_nui_style_new()\n")
    h.push_str("declare ptr @grace_nui_style_merge(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_style_w(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_h(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_size(ptr, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_w_pct(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_h_pct(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_w_full(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_h_full(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_fill(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_min_w(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_max_w(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_min_h(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_max_h(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_p(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_px(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_py(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_pt(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_pr(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_pb(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_pl(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_m(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_mx(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_my(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_mt(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_mr(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_mb(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_ml(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_gap(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_gap_xy(ptr, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_flex(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_grow(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_shrink(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_dir(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_wrap(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_justify(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_style_items(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_style_align_self(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_style_center(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_pos(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_top(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_right(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_bottom(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_left(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_inset(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_z_index(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_hidden(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_overflow(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_cursor_pointer(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_pointer_none(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_bg(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_bg_gradient(ptr, i64, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_color(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_radius(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_radius_full(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_border(ptr, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_border_side(ptr, i64, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_border_color(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_shadow(ptr, i64, i64, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_shadow_preset(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_font_size(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_font_weight(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_font_mono(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_text_align(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_style_truncate(ptr)\n")
    h.push_str("declare ptr @grace_nui_style_opacity(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_scale(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_translate(ptr, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_rotate(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_transition(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_style_spring(ptr, i64, i64)\n")
    h.push_str("declare ptr @grace_nui_style_state(ptr, i64, ptr)\n")
    h.push_str("declare noalias ptr @grace_nui_app_new(ptr)\n")
    h.push_str("declare noalias ptr @grace_nui_app_window(ptr, ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_app_set_theme(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_app_is_dark(ptr)\n")
    h.push_str("declare ptr @grace_nui_app_clipboard_get(ptr)\n")
    h.push_str("declare void @grace_nui_app_clipboard_set(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_app_open_url(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_app_backend(ptr)\n")
    h.push_str("declare i64 @grace_nui_app_is_webview_available(ptr)\n")
    h.push_str("declare i64 @grace_nui_app_on_interval(ptr, i64, i64)\n")
    h.push_str("declare i64 @grace_nui_app_after(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_app_cancel_timer(ptr, i64)\n")
    h.push_str("declare i64 @grace_nui_app_run(ptr)\n")
    h.push_str("declare i64 @grace_nui_app_run_frames(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_app_quit(ptr)\n")
    h.push_str("declare void @grace_nui_win_set_title(ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_set_size(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_win_min_size(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_win_max_size(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_win_set_resizable(ptr, i64)\n")
    h.push_str("declare void @grace_nui_win_set_decorated(ptr, i64)\n")
    h.push_str("declare void @grace_nui_win_set_titlebar_style(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_width(ptr)\n")
    h.push_str("declare i64 @grace_nui_win_height(ptr)\n")
    h.push_str("declare i64 @grace_nui_win_scale(ptr)\n")
    h.push_str("declare i64 @grace_nui_win_is_dark(ptr)\n")
    h.push_str("declare void @grace_nui_win_set_theme(ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_render(ptr, i64)\n")
    h.push_str("declare void @grace_nui_win_invalidate(ptr)\n")
    h.push_str("declare void @grace_nui_win_set_focus(ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_scroll_to(ptr, ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_win_webview_load_url(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_webview_load_html(ptr, ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_webview_eval_js(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_webview_go_back(ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_webview_go_forward(ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_webview_reload(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_win_open_file_dialog(ptr, ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_win_save_file_dialog(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_on_key(ptr, i64)\n")
    h.push_str("declare void @grace_nui_win_on_close(ptr, i64)\n")
    h.push_str("declare i64 @grace_nui_win_screenshot(ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_close(ptr)\n")
    h.push_str("declare void @grace_nui_win_mount_headless(ptr)\n")
    h.push_str("declare void @grace_nui_win_step(ptr, i64)\n")
    h.push_str("declare i64 @grace_nui_win_click_id(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_click_at(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_win_hover_at(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_win_scroll_at(ptr, i64, i64, i64, i64)\n")
    h.push_str("declare i64 @grace_nui_win_type_into(ptr, ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_submit_id(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_send_webview_msg(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_nui_win_press_key(ptr, ptr, i64)\n")
    h.push_str("declare i64 @grace_nui_win_box_x(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_box_y(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_box_w(ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_box_h(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_win_node_text(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_win_node_prop(ptr, ptr, ptr)\n")
    h.push_str("declare i64 @grace_nui_win_node_count(ptr)\n")
    h.push_str("declare i64 @grace_nui_win_render_count(ptr)\n")
    h.push_str("declare i64 @grace_nui_win_active_animations(ptr)\n")
    h.push_str("declare ptr @grace_nui_win_layout_json(ptr)\n")
    h.push_str("declare noalias ptr @grace_nui_sig_new(i64)\n")
    h.push_str("declare i64 @grace_nui_sig_get(ptr)\n")
    h.push_str("declare i64 @grace_nui_sig_get_bool(ptr)\n")
    h.push_str("declare void @grace_nui_sig_set(ptr, i64)\n")
    h.push_str("declare i64 @grace_nui_sig_add(ptr, i64)\n")
    h.push_str("declare i64 @grace_nui_sig_toggle(ptr)\n")
    h.push_str("declare i64 @grace_nui_sig_peek(ptr)\n")
    h.push_str("declare void @grace_nui_sig_on_change(ptr, i64)\n")
    h.push_str("declare noalias ptr @grace_nui_strsig_new(ptr)\n")
    h.push_str("declare ptr @grace_nui_strsig_get(ptr)\n")
    h.push_str("declare void @grace_nui_strsig_set(ptr, ptr)\n")
    h.push_str("declare ptr @grace_nui_strsig_peek(ptr)\n")
    h.push_str("declare i64 @grace_nui_strsig_len(ptr)\n")
    h.push_str("declare void @grace_nui_strsig_on_change(ptr, i64)\n")
    h.push_str("declare i64 @grace_nui_canvas_width(ptr)\n")
    h.push_str("declare i64 @grace_nui_canvas_height(ptr)\n")
    h.push_str("declare void @grace_nui_canvas_clear(ptr, i64)\n")
    h.push_str("declare void @grace_nui_canvas_fill_rect(ptr, i64, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_stroke_rect(ptr, i64, i64, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_fill_rrect(ptr, i64, i64, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_stroke_rrect(ptr, i64, i64, i64, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_fill_circle(ptr, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_stroke_circle(ptr, i64, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_line(ptr, i64, i64, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_fill_grad_rect(ptr, i64, i64, i64, i64, i64, i64, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_fill_text(ptr, i64, i64, ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_begin_path(ptr)\n")
    h.push_str("declare void @grace_nui_canvas_move_to(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_line_to(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_close_path(ptr)\n")
    h.push_str("declare void @grace_nui_canvas_fill_path(ptr, i64)\n")
    h.push_str("declare void @grace_nui_canvas_stroke_path(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_save(ptr)\n")
    h.push_str("declare void @grace_nui_canvas_restore(ptr)\n")
    h.push_str("declare void @grace_nui_canvas_translate(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_scale(ptr, i64, i64)\n")
    h.push_str("declare void @grace_nui_canvas_rotate(ptr, i64)\n")
    h.push_str("declare ptr @grace_nui_ev_kind(ptr)\n")
    h.push_str("declare ptr @grace_nui_ev_target_id(ptr)\n")
    h.push_str("declare ptr @grace_nui_ev_key(ptr)\n")
    h.push_str("declare ptr @grace_nui_ev_text(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_x(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_y(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_dx(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_dy(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_mods(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_ctrl(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_shift(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_alt(ptr)\n")
    h.push_str("declare i64 @grace_nui_ev_meta(ptr)\n")
    h.push_str("declare ptr @grace_web_escape_html(ptr)\n")
    h.push_str("declare ptr @grace_web_escape_attr(ptr)\n")
    h.push_str("declare ptr @grace_web_slugify(ptr)\n")
    h.push_str("declare ptr @grace_web_minify_css(ptr)\n")
    h.push_str("declare ptr @grace_web_highlight_grace(ptr)\n")
    h.push_str("declare ptr @grace_web_markdown_to_html(ptr)\n")
    h.push_str("declare ptr @grace_web_document(ptr, ptr, ptr, ptr, ptr)\n")
    h.push_str("declare ptr @grace_web_islands_runtime_js()\n")
    h.push_str("declare ptr @grace_web_island_tag(ptr, ptr, ptr, ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_http_new()\n")
    h.push_str("declare void @grace_http_route(ptr, ptr, ptr, i64)\n")
    h.push_str("declare void @grace_http_get_html(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_http_get_json(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_http_get_text(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_http_static_dir(ptr, ptr)\n")
    h.push_str("declare void @grace_http_cors(ptr, ptr)\n")
    h.push_str("declare void @grace_http_logger(ptr, i64)\n")
    h.push_str("declare i64 @grace_http_listen_host(ptr, ptr, i64)\n")
    h.push_str("declare i64 @grace_http_listen(ptr, i64)\n")
    h.push_str("declare i64 @grace_http_start_bg(ptr, i64)\n")
    h.push_str("declare i64 @grace_http_bound_port(ptr)\n")
    h.push_str("declare void @grace_http_stop(ptr)\n")
    h.push_str("declare void @grace_http_free(ptr)\n")
    h.push_str("declare i64 @grace_http_serve_dir(i64, ptr)\n")
    h.push_str("declare ptr @grace_url_encode(ptr)\n")
    h.push_str("declare ptr @grace_url_decode(ptr)\n")
    h.push_str("declare ptr @grace_http_req_method(ptr)\n")
    h.push_str("declare ptr @grace_http_req_path(ptr)\n")
    h.push_str("declare ptr @grace_http_req_raw_query(ptr)\n")
    h.push_str("declare ptr @grace_http_req_body(ptr)\n")
    h.push_str("declare ptr @grace_http_req_remote_addr(ptr)\n")
    h.push_str("declare ptr @grace_http_req_param(ptr, ptr)\n")
    h.push_str("declare ptr @grace_http_req_query(ptr, ptr)\n")
    h.push_str("declare ptr @grace_http_req_query_or(ptr, ptr, ptr)\n")
    h.push_str("declare i64 @grace_http_req_query_i64(ptr, ptr, i64)\n")
    h.push_str("declare ptr @grace_http_req_header(ptr, ptr)\n")
    h.push_str("declare ptr @grace_http_req_cookie(ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_http_req_json(ptr)\n")
    h.push_str("declare noalias ptr @grace_http_resp_new(i64, ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_http_resp_html(i64, ptr)\n")
    h.push_str("declare noalias ptr @grace_http_resp_json(i64, ptr)\n")
    h.push_str("declare noalias ptr @grace_http_resp_text(i64, ptr)\n")
    h.push_str("declare noalias ptr @grace_http_resp_empty(i64)\n")
    h.push_str("declare noalias ptr @grace_http_resp_redirect(ptr, i64)\n")
    h.push_str("declare ptr @grace_http_resp_set_status(ptr, i64)\n")
    h.push_str("declare ptr @grace_http_resp_header(ptr, ptr, ptr)\n")
    h.push_str("declare ptr @grace_http_resp_cookie(ptr, ptr, ptr)\n")
    h.push_str("declare void @grace_http_resp_free(ptr)\n")
    h.push_str("declare noalias ptr @grace_http_client_request(ptr, ptr, ptr, ptr, ptr)\n")
    h.push_str("declare i64 @grace_http_cresp_status(ptr)\n")
    h.push_str("declare i64 @grace_http_cresp_ok(ptr)\n")
    h.push_str("declare ptr @grace_http_cresp_body(ptr)\n")
    h.push_str("declare ptr @grace_http_cresp_header(ptr, ptr)\n")
    h.push_str("declare noalias ptr @grace_http_cresp_json(ptr)\n")
    h.push_str("declare void @grace_http_cresp_free(ptr)\n")
    h.push_str("declare i64 @grace_time_now_ns()\n")
    h.push_str("declare i64 @grace_time_unix_sec()\n")
    h.push_str("declare i64 @grace_time_unix_ms()\n")
    h.push_str("declare ptr @grace_time_format_iso8601(i64)\n")
    h.push_str("declare ptr @grace_time_format_http_date(i64)\n")
    h.push_str("declare void @grace_time_sleep_ms(i64)\n")
    h.push_str("declare noalias ptr @grace_arena_new()\n")
    h.push_str("declare ptr @grace_arena_alloc(ptr, i64)\n")
    h.push_str("declare void @grace_arena_free(ptr)\n")
    h.push_str("declare void @grace_arena_push()\n")
    h.push_str("declare void @grace_arena_pop()\n")
    h.push_str("declare noalias ptr @grace_alloc_struct_slow(i64)\n")
    h.push_str("declare void @grace_sim_enter(i64)\n")
    h.push_str("declare void @grace_sim_leave()\n")
    h.push_str("declare i64 @grace_clock_now_ns()\n")
    h.push_str("declare void @grace_task_sleep_ns(i64)\n")
    h.push_str("declare i64 @grace_sim_race2(ptr, ptr)\n")
    h.push_str("declare i64 @grace_opt_affine_pow(i64, i64, i64, i64, i64)\n")
    h.push_str("declare noalias ptr @grace_alloc(i64)\n")
    // Portable LLVM hardware bit-ops, branch hints, memory, and SIMD intrinsics
    h.push_str("declare i64 @llvm.cttz.i64(i64, i1 immarg)\n")
    h.push_str("declare i64 @llvm.ctlz.i64(i64, i1 immarg)\n")
    h.push_str("declare i64 @llvm.ctpop.i64(i64)\n")
    h.push_str("declare i64 @llvm.fshl.i64(i64, i64, i64)\n")
    h.push_str("declare i64 @llvm.fshr.i64(i64, i64, i64)\n")
    h.push_str("declare i64 @llvm.bswap.i64(i64)\n")
    h.push_str("declare i32 @llvm.bswap.i32(i32)\n")
    h.push_str("declare i16 @llvm.bswap.i16(i16)\n")
    h.push_str("declare i64 @llvm.sadd.sat.i64(i64, i64)\n")
    h.push_str("declare i64 @llvm.ssub.sat.i64(i64, i64)\n")
    h.push_str("declare i1 @llvm.expect.i1(i1, i1)\n")
    h.push_str("declare void @llvm.assume(i1)\n")
    h.push_str("declare void @llvm.prefetch.p0(ptr, i32 immarg, i32 immarg, i32 immarg)\n")
    h.push_str("declare void @llvm.memcpy.p0.p0.i64(ptr noalias nocapture writeonly, ptr noalias nocapture readonly, i64, i1 immarg)\n")
    h.push_str("declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)\n")
    h.push_str("declare i1 @llvm.vector.reduce.or.v16i1(<16 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.or.v32i1(<32 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.or.v4i1(<4 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.or.v8i1(<8 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.or.v2i1(<2 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.and.v16i1(<16 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.and.v32i1(<32 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.and.v4i1(<4 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.and.v8i1(<8 x i1>)\n")
    h.push_str("declare i1 @llvm.vector.reduce.and.v2i1(<2 x i1>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.add.v16i32(<16 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.add.v32i32(<32 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.add.v4i32(<4 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.add.v8i32(<8 x i32>)\n")
    h.push_str("declare i64 @llvm.vector.reduce.add.v2i64(<2 x i64>)\n")
    h.push_str("declare i64 @llvm.vector.reduce.add.v4i64(<4 x i64>)\n")
    h.push_str("declare float @llvm.vector.reduce.fadd.v4f32(float, <4 x float>)\n")
    h.push_str("declare float @llvm.vector.reduce.fadd.v8f32(float, <8 x float>)\n")
    h.push_str("declare float @llvm.vector.reduce.fadd.v16f32(float, <16 x float>)\n")
    h.push_str("declare double @llvm.vector.reduce.fadd.v2f64(double, <2 x double>)\n")
    h.push_str("declare double @llvm.vector.reduce.fadd.v4f64(double, <4 x double>)\n")
    h.push_str("declare i8 @llvm.vector.reduce.umin.v16i8(<16 x i8>)\n")
    h.push_str("declare i8 @llvm.vector.reduce.umin.v32i8(<32 x i8>)\n")
    h.push_str("declare i8 @llvm.vector.reduce.umax.v16i8(<16 x i8>)\n")
    h.push_str("declare i8 @llvm.vector.reduce.umax.v32i8(<32 x i8>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.smin.v4i32(<4 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.smin.v8i32(<8 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.smin.v16i32(<16 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.smax.v4i32(<4 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.smax.v8i32(<8 x i32>)\n")
    h.push_str("declare i32 @llvm.vector.reduce.smax.v16i32(<16 x i32>)\n")
    h.push_str("declare i64 @llvm.vector.reduce.smin.v2i64(<2 x i64>)\n")
    h.push_str("declare i64 @llvm.vector.reduce.smin.v4i64(<4 x i64>)\n")
    h.push_str("declare i64 @llvm.vector.reduce.smax.v2i64(<2 x i64>)\n")
    h.push_str("declare i64 @llvm.vector.reduce.smax.v4i64(<4 x i64>)\n")
    h.push_str("declare float @llvm.vector.reduce.fmin.v4f32(<4 x float>)\n")
    h.push_str("declare float @llvm.vector.reduce.fmin.v8f32(<8 x float>)\n")
    h.push_str("declare float @llvm.vector.reduce.fmin.v16f32(<16 x float>)\n")
    h.push_str("declare float @llvm.vector.reduce.fmax.v4f32(<4 x float>)\n")
    h.push_str("declare float @llvm.vector.reduce.fmax.v8f32(<8 x float>)\n")
    h.push_str("declare float @llvm.vector.reduce.fmax.v16f32(<16 x float>)\n")
    h.push_str("declare double @llvm.vector.reduce.fmin.v2f64(<2 x double>)\n")
    h.push_str("declare double @llvm.vector.reduce.fmin.v4f64(<4 x double>)\n")
    h.push_str("declare double @llvm.vector.reduce.fmax.v2f64(<2 x double>)\n")
    h.push_str("declare double @llvm.vector.reduce.fmax.v4f64(<4 x double>)\n")
    h.push_str("declare <16 x i8> @llvm.umin.v16i8(<16 x i8>, <16 x i8>)\n")
    h.push_str("declare <32 x i8> @llvm.umin.v32i8(<32 x i8>, <32 x i8>)\n")
    h.push_str("declare <16 x i8> @llvm.umax.v16i8(<16 x i8>, <16 x i8>)\n")
    h.push_str("declare <32 x i8> @llvm.umax.v32i8(<32 x i8>, <32 x i8>)\n")
    h.push_str("declare <16 x i8> @llvm.uadd.sat.v16i8(<16 x i8>, <16 x i8>)\n")
    h.push_str("declare <32 x i8> @llvm.uadd.sat.v32i8(<32 x i8>, <32 x i8>)\n")
    h.push_str("declare <16 x i8> @llvm.usub.sat.v16i8(<16 x i8>, <16 x i8>)\n")
    h.push_str("declare <32 x i8> @llvm.usub.sat.v32i8(<32 x i8>, <32 x i8>)\n")
    h.push_str("declare <4 x i32> @llvm.smin.v4i32(<4 x i32>, <4 x i32>)\n")
    h.push_str("declare <8 x i32> @llvm.smin.v8i32(<8 x i32>, <8 x i32>)\n")
    h.push_str("declare <16 x i32> @llvm.smin.v16i32(<16 x i32>, <16 x i32>)\n")
    h.push_str("declare <4 x i32> @llvm.smax.v4i32(<4 x i32>, <4 x i32>)\n")
    h.push_str("declare <8 x i32> @llvm.smax.v8i32(<8 x i32>, <8 x i32>)\n")
    h.push_str("declare <16 x i32> @llvm.smax.v16i32(<16 x i32>, <16 x i32>)\n")
    h.push_str("declare <2 x i64> @llvm.smin.v2i64(<2 x i64>, <2 x i64>)\n")
    h.push_str("declare <4 x i64> @llvm.smin.v4i64(<4 x i64>, <4 x i64>)\n")
    h.push_str("declare <2 x i64> @llvm.smax.v2i64(<2 x i64>, <2 x i64>)\n")
    h.push_str("declare <4 x i64> @llvm.smax.v4i64(<4 x i64>, <4 x i64>)\n")
    h.push_str("declare <4 x float> @llvm.minnum.v4f32(<4 x float>, <4 x float>)\n")
    h.push_str("declare <8 x float> @llvm.minnum.v8f32(<8 x float>, <8 x float>)\n")
    h.push_str("declare <16 x float> @llvm.minnum.v16f32(<16 x float>, <16 x float>)\n")
    h.push_str("declare <4 x float> @llvm.maxnum.v4f32(<4 x float>, <4 x float>)\n")
    h.push_str("declare <8 x float> @llvm.maxnum.v8f32(<8 x float>, <8 x float>)\n")
    h.push_str("declare <16 x float> @llvm.maxnum.v16f32(<16 x float>, <16 x float>)\n")
    h.push_str("declare <2 x double> @llvm.minnum.v2f64(<2 x double>, <2 x double>)\n")
    h.push_str("declare <4 x double> @llvm.minnum.v4f64(<4 x double>, <4 x double>)\n")
    h.push_str("declare <2 x double> @llvm.maxnum.v2f64(<2 x double>, <2 x double>)\n")
    h.push_str("declare <4 x double> @llvm.maxnum.v4f64(<4 x double>, <4 x double>)\n")
    h.push_str("declare <4 x float> @llvm.fmuladd.v4f32(<4 x float>, <4 x float>, <4 x float>)\n")
    h.push_str("declare <8 x float> @llvm.fmuladd.v8f32(<8 x float>, <8 x float>, <8 x float>)\n")
    h.push_str("declare <16 x float> @llvm.fmuladd.v16f32(<16 x float>, <16 x float>, <16 x float>)\n")
    h.push_str("declare <2 x double> @llvm.fmuladd.v2f64(<2 x double>, <2 x double>, <2 x double>)\n")
    h.push_str("declare <4 x double> @llvm.fmuladd.v4f64(<4 x double>, <4 x double>, <4 x double>)\n")
    h.push_str("declare <4 x float> @llvm.sqrt.v4f32(<4 x float>)\n")
    h.push_str("declare <8 x float> @llvm.sqrt.v8f32(<8 x float>)\n")
    h.push_str("declare <16 x float> @llvm.sqrt.v16f32(<16 x float>)\n")
    h.push_str("declare <2 x double> @llvm.sqrt.v2f64(<2 x double>)\n")
    h.push_str("declare <4 x double> @llvm.sqrt.v4f64(<4 x double>)\n")
    h.push_str("declare <4 x float> @llvm.fabs.v4f32(<4 x float>)\n")
    h.push_str("declare <8 x float> @llvm.fabs.v8f32(<8 x float>)\n")
    h.push_str("declare <16 x float> @llvm.fabs.v16f32(<16 x float>)\n")
    h.push_str("declare <2 x double> @llvm.fabs.v2f64(<2 x double>)\n")
    h.push_str("declare <4 x double> @llvm.fabs.v4f64(<4 x double>)\n")
    h.push_str("declare double @llvm.sqrt.f64(double)\n")
    h.push_str("declare double @llvm.fabs.f64(double)\n")
    h.push_str("declare double @llvm.fmuladd.f64(double, double, double)\n")
    h.push_str("declare double @llvm.minnum.f64(double, double)\n")
    h.push_str("declare double @llvm.maxnum.f64(double, double)\n")
    if checked_arith {
        h.push_str("declare %OverflowI64 @llvm.sadd.with.overflow.i64(i64, i64)\n")
        h.push_str("declare %OverflowI64 @llvm.ssub.with.overflow.i64(i64, i64)\n")
        h.push_str("declare %OverflowI64 @llvm.smul.with.overflow.i64(i64, i64)\n")
    }
    h.finish()
}

pub fn emit_runtime_header(portable: bool, checked_arith: bool) -> str {
    emit_runtime_header_for_target(portable, checked_arith, "")
}

// ---------------------------------------------------------------------------
// Generic C-ABI Runtime Call Emitters
// ---------------------------------------------------------------------------
// `sig` encodes parameter types using single chars: 'p' = ptr, 'i' = i64.
// `ret_mode`: 0 = void (returns "0"), 1 = i64, 2 = ptr (ptrtoint -> i64).
fn emit_rt_call(sym: str, ret_mode: i64, sig: str, args: StrVec) -> str {
    let n = str.len(sig)
    var p_sb = StringBuilder.with_capacity(64)
    var i: i64 = 0
    while i < n {
        if i > 0 { p_sb.push_str(", ") }
        var av: str = "0"
        if i < args.len() { av = args.get(i) }
        if str.byte_at(sig, i) == 112 { // 'p'
            let pv = to_ptr(av)
            p_sb.push_str("ptr ")
            p_sb.push_str(pv)
        } else {
            p_sb.push_str("i64 ")
            p_sb.push_str(av)
        }
        i += 1
    }
    let plist = p_sb.finish()
    if ret_mode == 0 {
        ir_s("  call void "); ir_s(sym); ir_s("("); ir_s(plist); ir_ln(")")
        return "0"
    }
    if ret_mode == 1 {
        let r = next_tmp()
        ir_s("  "); ir_s(r); ir_s(" = call i64 "); ir_s(sym); ir_s("("); ir_s(plist); ir_ln(")")
        return r
    }
    let p = next_tmp()
    let r = next_tmp()
    ir_s("  "); ir_s(p); ir_s(" = call ptr "); ir_s(sym); ir_s("("); ir_s(plist); ir_ln(")")
    ir_s("  "); ir_s(r); ir_s(" = ptrtoint ptr "); ir_s(p); ir_ln(" to i64")
    r
}

// Returns "" if (module, method) is not a built-in static stdlib call; otherwise returns LLVM reg.
pub fn cg_emit_static_stdlib(m: str, method: str, av: StrVec) -> str {
    // Container constructors
    if str.eq(m, "Vec") {
        if str.eq(method, "new") { return emit_rt_call("@grace_vec_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_vec_with_capacity", 2, "i", av) }
        if str.eq(method, "zeroed") { return emit_rt_call("@grace_vec_zeroed", 2, "i", av) }
    } else if str.eq(m, "Bytes") {
        if str.eq(method, "new") { return emit_rt_call("@grace_bytes_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_bytes_with_capacity", 2, "i", av) }
        if str.eq(method, "zeroed") { return emit_rt_call("@grace_bytes_zeroed", 2, "i", av) }
        if str.eq(method, "from_str") { return emit_rt_call("@grace_bytes_from_str", 2, "p", av) }
    } else if str.eq(m, "Arena") {
        if str.eq(method, "new") || str.eq(method, "with_capacity") { return emit_rt_call("@grace_arena_new", 2, "", av) }
    } else if str.eq(m, "HashMap") {
        if str.eq(method, "new") { return emit_rt_call("@grace_map_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_map_with_capacity", 2, "i", av) }
    } else if str.eq(m, "SecureMap") {
        if str.eq(method, "new") { return emit_rt_call("@grace_smap_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_smap_with_capacity", 2, "i", av) }
    } else if str.eq(m, "HashSet") {
        if str.eq(method, "new") { return emit_rt_call("@grace_set_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_set_with_capacity", 2, "i", av) }
    } else if str.eq(m, "StrMap") {
        if str.eq(method, "new") { return emit_rt_call("@grace_strmap_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_strmap_with_capacity", 2, "i", av) }
    } else if str.eq(m, "BitSet") {
        if str.eq(method, "new") { return emit_rt_call("@grace_bitset_new", 2, "i", av) }
    } else if str.eq(m, "Deque") {
        if str.eq(method, "new") { return emit_rt_call("@grace_deque_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_deque_with_capacity", 2, "i", av) }
    } else if str.eq(m, "BinaryHeap") {
        if str.eq(method, "new") { return emit_rt_call("@grace_heap_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_heap_with_capacity", 2, "i", av) }
    } else if str.eq(m, "StringBuilder") {
        if str.eq(method, "new") { return emit_rt_call("@grace_sb_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_sb_with_capacity", 2, "i", av) }
    } else if str.eq(m, "StrVec") {
        if str.eq(method, "new") { return emit_rt_call("@grace_strvec_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_strvec_with_capacity", 2, "i", av) }
    } else if str.eq(m, "Html") {
        if str.eq(method, "new") { return emit_rt_call("@grace_html_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_html_with_capacity", 2, "i", av) }
    } else if str.eq(m, "HttpServer") {
        if str.eq(method, "new") { return emit_rt_call("@grace_http_new", 2, "", av) }
    } else if str.eq(m, "JsonDoc") {
        if str.eq(method, "parse") { return emit_rt_call("@grace_json_parse", 2, "p", av) }
    } else if str.eq(m, "TomlDoc") {
        if str.eq(method, "parse") { return emit_rt_call("@grace_toml_parse", 2, "p", av) }
    } else if str.eq(m, "TomlBuilder") {
        if str.eq(method, "new") { return emit_rt_call("@grace_tb_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_tb_with_capacity", 2, "i", av) }
    } else if str.eq(m, "YamlDoc") {
        if str.eq(method, "parse") { return emit_rt_call("@grace_yaml_parse", 2, "p", av) }
    } else if str.eq(m, "YamlBuilder") {
        if str.eq(method, "new") { return emit_rt_call("@grace_yb_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_yb_with_capacity", 2, "i", av) }
    } else if str.eq(m, "Rng") {
        if str.eq(method, "seeded") { return emit_rt_call("@grace_rng_seeded", 2, "i", av) }
    } else if str.eq(m, "AtomicI64") {
        if str.eq(method, "new") { return emit_rt_call("@grace_atomic_new", 2, "i", av) }
    } else if str.eq(m, "App") {
        if str.eq(method, "new") { return emit_rt_call("@grace_nui_app_new", 2, "p", av) }
    } else if str.eq(m, "Signal") {
        if str.eq(method, "new") || str.eq(method, "from_f64") || str.eq(method, "from_bool") {
            return emit_rt_call("@grace_nui_sig_new", 2, "i", av)
        }
    } else if str.eq(m, "StrSignal") {
        if str.eq(method, "new") { return emit_rt_call("@grace_nui_strsig_new", 2, "p", av) }
    } else if str.eq(m, "Style") {
        if str.eq(method, "new") { return emit_rt_call("@grace_nui_style_new", 2, "", av) }
    } else if str.eq(m, "Color") {
        if str.eq(method, "hex") { return emit_rt_call("@grace_nui_color_hex", 1, "i", av) }
        if str.eq(method, "hexa") { return emit_rt_call("@grace_nui_color_hexa", 1, "i", av) }
        if str.eq(method, "rgb") { return emit_rt_call("@grace_nui_color_rgb", 1, "iii", av) }
        if str.eq(method, "rgba") { return emit_rt_call("@grace_nui_color_rgba", 1, "iiii", av) }
        if str.eq(method, "parse") { return emit_rt_call("@grace_nui_color_parse", 1, "p", av) }
        if str.eq(method, "white") {
            var c = StrVec.with_capacity(1); c.push("16777215")
            return emit_rt_call("@grace_nui_color_hex", 1, "i", c)
        }
        if str.eq(method, "black") {
            var c = StrVec.with_capacity(1); c.push("0")
            return emit_rt_call("@grace_nui_color_hex", 1, "i", c)
        }
        if str.eq(method, "transparent") {
            var c = StrVec.with_capacity(1); c.push("0")
            return emit_rt_call("@grace_nui_color_hexa", 1, "i", c)
        }
    } else if str.eq(m, "JsonBuilder") {
        if str.eq(method, "new") { return emit_rt_call("@grace_jb_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_jb_with_capacity", 2, "i", av) }
    } else if str.eq(m, "Dict") {
        if str.eq(method, "new") { return emit_rt_call("@grace_dict_new", 2, "", av) }
        if str.eq(method, "with_capacity") { return emit_rt_call("@grace_dict_with_capacity", 2, "i", av) }
    } else if str.eq(m, "Regex") {
        if str.eq(method, "compile") { return emit_rt_call("@grace_regex_compile", 2, "p", av) }
    } else if str.eq(m, "Cli") {
        if str.eq(method, "new") { return emit_rt_call("@grace_cli_new", 2, "ppp", av) }
    } else if str.eq(m, "Response") {
        if str.eq(method, "new") { return emit_rt_call("@grace_http_resp_new", 2, "ipp", av) }
        if str.eq(method, "html") {
            if av.len() == 1 {
                var a2 = StrVec.with_capacity(2)
                a2.push("200")
                a2.push(av.get(0))
                return emit_rt_call("@grace_http_resp_html", 2, "ip", a2)
            }
            return emit_rt_call("@grace_http_resp_html", 2, "ip", av)
        }
        if str.eq(method, "json") {
            if av.len() == 1 {
                var a2 = StrVec.with_capacity(2)
                a2.push("200")
                a2.push(av.get(0))
                return emit_rt_call("@grace_http_resp_json", 2, "ip", a2)
            }
            return emit_rt_call("@grace_http_resp_json", 2, "ip", av)
        }
        if str.eq(method, "text") {
            if av.len() == 1 {
                var a2 = StrVec.with_capacity(2)
                a2.push("200")
                a2.push(av.get(0))
                return emit_rt_call("@grace_http_resp_text", 2, "ip", a2)
            }
            return emit_rt_call("@grace_http_resp_text", 2, "ip", av)
        }
        if str.eq(method, "empty") {
            if av.len() == 0 {
                var a1 = StrVec.with_capacity(1)
                a1.push("204")
                return emit_rt_call("@grace_http_resp_empty", 2, "i", a1)
            }
            return emit_rt_call("@grace_http_resp_empty", 2, "i", av)
        }
        if str.eq(method, "redirect") {
            if av.len() == 1 {
                var a2 = StrVec.with_capacity(2)
                a2.push(av.get(0))
                a2.push("302")
                return emit_rt_call("@grace_http_resp_redirect", 2, "pi", a2)
            }
            return emit_rt_call("@grace_http_resp_redirect", 2, "pi", av)
        }
    } else if str.eq(m, "__rt") {
        // Private runtime intrinsic bridge — called only by `std.*` modules!
        // Zero-overhead inline LLVM hardware bit-ops & branch hints!
        if str.eq(method, "math_popcnt") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.ctpop.i64(i64 "); ir_s(av.get(0)); ir_ln(")")
            return r
        }
        if str.eq(method, "math_clz") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.ctlz.i64(i64 "); ir_s(av.get(0)); ir_ln(", i1 false)")
            return r
        }
        if str.eq(method, "math_ctz") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.cttz.i64(i64 "); ir_s(av.get(0)); ir_ln(", i1 false)")
            return r
        }
        if str.eq(method, "math_rotl") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.fshl.i64(i64 "); ir_s(av.get(0)); ir_s(", i64 "); ir_s(av.get(0)); ir_s(", i64 "); ir_s(av.get(1)); ir_ln(")")
            return r
        }
        if str.eq(method, "math_rotr") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.fshr.i64(i64 "); ir_s(av.get(0)); ir_s(", i64 "); ir_s(av.get(0)); ir_s(", i64 "); ir_s(av.get(1)); ir_ln(")")
            return r
        }
        if str.eq(method, "math_saturating_add") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.sadd.sat.i64(i64 "); ir_s(av.get(0)); ir_s(", i64 "); ir_s(av.get(1)); ir_ln(")")
            return r
        }
        if str.eq(method, "math_saturating_sub") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.ssub.sat.i64(i64 "); ir_s(av.get(0)); ir_s(", i64 "); ir_s(av.get(1)); ir_ln(")")
            return r
        }
        if str.eq(method, "math_sqrt_f64") || str.eq(method, "math_fabs_f64") {
            var intr: str = "@llvm.sqrt.f64"
            if str.eq(method, "math_fabs_f64") { intr = "@llvm.fabs.f64" }
            let d = next_tmp()
            let res = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(d); ir_s(" = bitcast i64 "); ir_s(av.get(0)); ir_ln(" to double")
            ir_s("  "); ir_s(res); ir_s(" = call double "); ir_s(intr); ir_s("(double "); ir_s(d); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(res); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "math_fmin_f64") || str.eq(method, "math_fmax_f64") {
            var intr: str = "@llvm.minnum.f64"
            if str.eq(method, "math_fmax_f64") { intr = "@llvm.maxnum.f64" }
            let d0 = next_tmp()
            let d1 = next_tmp()
            let res = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(d0); ir_s(" = bitcast i64 "); ir_s(av.get(0)); ir_ln(" to double")
            ir_s("  "); ir_s(d1); ir_s(" = bitcast i64 "); ir_s(av.get(1)); ir_ln(" to double")
            ir_s("  "); ir_s(res); ir_s(" = call double "); ir_s(intr); ir_s("(double "); ir_s(d0); ir_s(", double "); ir_s(d1); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(res); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "math_fma_f64") {
            let d0 = next_tmp()
            let d1 = next_tmp()
            let d2 = next_tmp()
            let res = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(d0); ir_s(" = bitcast i64 "); ir_s(av.get(0)); ir_ln(" to double")
            ir_s("  "); ir_s(d1); ir_s(" = bitcast i64 "); ir_s(av.get(1)); ir_ln(" to double")
            ir_s("  "); ir_s(d2); ir_s(" = bitcast i64 "); ir_s(av.get(2)); ir_ln(" to double")
            ir_s("  "); ir_s(res); ir_s(" = call double @llvm.fmuladd.f64(double "); ir_s(d0); ir_s(", double "); ir_s(d1); ir_s(", double "); ir_s(d2); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(res); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "math_f64_to_bits") || str.eq(method, "math_f64_from_bits") {
            return av.get(0)
        }
        if str.eq(method, "math_f32_to_bits") {
            let d = next_tmp()
            let f = next_tmp()
            let i32v = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(d); ir_s(" = bitcast i64 "); ir_s(av.get(0)); ir_ln(" to double")
            ir_s("  "); ir_s(f); ir_s(" = fptrunc double "); ir_s(d); ir_ln(" to float")
            ir_s("  "); ir_s(i32v); ir_s(" = bitcast float "); ir_s(f); ir_ln(" to i32")
            ir_s("  "); ir_s(r); ir_s(" = zext i32 "); ir_s(i32v); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "math_f32_from_bits") {
            let i32v = next_tmp()
            let f = next_tmp()
            let d = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(i32v); ir_s(" = trunc i64 "); ir_s(av.get(0)); ir_ln(" to i32")
            ir_s("  "); ir_s(f); ir_s(" = bitcast i32 "); ir_s(i32v); ir_ln(" to float")
            ir_s("  "); ir_s(d); ir_s(" = fpext float "); ir_s(f); ir_ln(" to double")
            ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(d); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "math_f16_to_f32") {
            let i16v = next_tmp()
            let h = next_tmp()
            let d = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(i16v); ir_s(" = trunc i64 "); ir_s(av.get(0)); ir_ln(" to i16")
            ir_s("  "); ir_s(h); ir_s(" = bitcast i16 "); ir_s(i16v); ir_ln(" to half")
            ir_s("  "); ir_s(d); ir_s(" = fpext half "); ir_s(h); ir_ln(" to double")
            ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(d); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "bits_zigzag_decode") { return emit_rt_call("@grace_bits_zigzag_decode", 1, "i", av) }
        if str.eq(method, "bits_varint_len") { return emit_rt_call("@grace_bits_varint_len", 1, "i", av) }
        if str.eq(method, "bits_bswap64") {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.bswap.i64(i64 "); ir_s(av.get(0)); ir_ln(")")
            return r
        }
        if str.eq(method, "bits_bswap32") {
            let t32 = next_tmp()
            let bs = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(t32); ir_s(" = trunc i64 "); ir_s(av.get(0)); ir_ln(" to i32")
            ir_s("  "); ir_s(bs); ir_s(" = call i32 @llvm.bswap.i32(i32 "); ir_s(t32); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = zext i32 "); ir_s(bs); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "bits_bswap16") {
            let t16 = next_tmp()
            let bs = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(t16); ir_s(" = trunc i64 "); ir_s(av.get(0)); ir_ln(" to i16")
            ir_s("  "); ir_s(bs); ir_s(" = call i16 @llvm.bswap.i16(i16 "); ir_s(t16); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = zext i16 "); ir_s(bs); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "hint_likely") {
            let b = to_i1(av.get(0))
            let ex = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(ex); ir_s(" = call i1 @llvm.expect.i1(i1 "); ir_s(b); ir_ln(", i1 true)")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(ex); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "hint_unlikely") {
            let b = to_i1(av.get(0))
            let ex = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(ex); ir_s(" = call i1 @llvm.expect.i1(i1 "); ir_s(b); ir_ln(", i1 false)")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(ex); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "hint_assume") {
            let b = to_i1(av.get(0))
            ir_s("  call void @llvm.assume(i1 "); ir_s(b); ir_ln(")")
            return "0"
        }
        if str.eq(method, "hint_black_box") {
            let slot = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(slot); ir_ln(" = alloca i64")
            ir_s("  store volatile i64 "); ir_s(av.get(0)); ir_s(", ptr "); ir_ln(slot)
            ir_s("  "); ir_s(r); ir_s(" = load volatile i64, ptr "); ir_ln(slot)
            return r
        }
        if str.eq(method, "hint_prefetch_read") {
            let vp = to_ptr(av.get(0))
            let dp = next_tmp()
            let ep = next_tmp()
            ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
            ir_s("  "); ir_s(ep); ir_s(" = getelementptr i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(av.get(1))
            ir_s("  call void @llvm.prefetch.p0(ptr "); ir_s(ep); ir_ln(", i32 0, i32 3, i32 1)")
            return "0"
        }
        if str.eq(method, "hint_prefetch_write") {
            let vp = to_ptr(av.get(0))
            let dp = next_tmp()
            let ep = next_tmp()
            ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
            ir_s("  "); ir_s(ep); ir_s(" = getelementptr i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(av.get(1))
            ir_s("  call void @llvm.prefetch.p0(ptr "); ir_s(ep); ir_ln(", i32 1, i32 3, i32 1)")
            return "0"
        }
        if str.eq(method, "hint_prefetch_vec_f32") || str.eq(method, "hint_prefetch_vec_u32") {
            let vp = to_ptr(av.get(0))
            let dp = next_tmp()
            let ep = next_tmp()
            ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
            ir_s("  "); ir_s(ep); ir_s(" = getelementptr float, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(av.get(1))
            ir_s("  call void @llvm.prefetch.p0(ptr "); ir_s(ep); ir_ln(", i32 0, i32 3, i32 1)")
            return "0"
        }
        if str.eq(method, "hint_prefetch_vec_i64") {
            let vp = to_ptr(av.get(0))
            let dp = next_tmp()
            let ep = next_tmp()
            ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
            ir_s("  "); ir_s(ep); ir_s(" = getelementptr i64, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(av.get(1))
            ir_s("  call void @llvm.prefetch.p0(ptr "); ir_s(ep); ir_ln(", i32 0, i32 3, i32 1)")
            return "0"
        }
        if str.eq(method, "hint_spin_loop") { return "0" }
        if str.eq(method, "bytes_find_byte") { return emit_rt_call("@grace_bytes_find_byte", 1, "pii", av) }
        if str.eq(method, "bytes_count_byte") { return emit_rt_call("@grace_bytes_count_byte", 1, "pi", av) }
        if str.eq(method, "bytes_eq") { return emit_rt_call("@grace_bytes_eq", 1, "pp", av) }
        if str.eq(method, "bytes_fill") { return emit_rt_call("@grace_bytes_fill", 0, "pi", av) }
        if str.eq(method, "str_len") { return emit_rt_call("@grace_str_len", 1, "p", av) }
        if str.eq(method, "str_eq") { return emit_rt_call("@grace_str_eq", 1, "pp", av) }
        if str.eq(method, "str_cmp") { return emit_rt_call("@grace_str_cmp", 1, "pp", av) }
        if str.eq(method, "str_find") { return emit_rt_call("@grace_str_find", 1, "pp", av) }
        if str.eq(method, "str_starts_with") { return emit_rt_call("@grace_str_starts_with", 1, "pp", av) }
        if str.eq(method, "str_ends_with") { return emit_rt_call("@grace_str_ends_with", 1, "pp", av) }
        if str.eq(method, "str_count_byte") { return emit_rt_call("@grace_str_count_byte", 1, "pi", av) }
        if str.eq(method, "str_is_valid_utf8") { return emit_rt_call("@grace_str_is_valid_utf8", 1, "p", av) }
        if str.eq(method, "str_parse_i64_or") { return emit_rt_call("@grace_str_parse_i64_or", 1, "pi", av) }
        if str.eq(method, "str_trim") { return emit_rt_call("@grace_str_trim", 2, "p", av) }
        if str.eq(method, "str_to_ascii_lower") { return emit_rt_call("@grace_str_to_ascii_lower", 2, "p", av) }
        if str.eq(method, "str_to_ascii_upper") { return emit_rt_call("@grace_str_to_ascii_upper", 2, "p", av) }
        if str.eq(method, "str_from_i64") { return emit_rt_call("@grace_str_from_i64", 2, "i", av) }
        if str.eq(method, "str_byte_at") { return emit_inline_str_byte_at(av.get(0), av.get(1), false) }
        if str.eq(method, "str_slice") { return emit_rt_call("@grace_str_slice", 2, "pii", av) }
        if str.eq(method, "str_concat") { return emit_rt_call("@grace_str_concat", 2, "pp", av) }
        if str.eq(method, "str_from_byte") { return emit_rt_call("@grace_str_from_byte", 2, "i", av) }
        if str.eq(method, "str_find_from") { return emit_rt_call("@grace_str_find_from", 1, "ppi", av) }
        if str.eq(method, "str_replace_all") { return emit_rt_call("@grace_str_replace_all", 2, "ppp", av) }
        if str.eq(method, "str_parse_f64_bits") { return emit_rt_call("@grace_str_parse_f64_bits", 1, "p", av) }
        if str.eq(method, "str_parse_f64_or") { return emit_rt_call("@grace_str_parse_f64_or", 1, "pi", av) }
        if str.eq(method, "str_from_f64") { return emit_rt_call("@grace_str_from_f64", 2, "ii", av) }
        if str.eq(method, "str_split") { return emit_rt_call("@grace_str_split", 2, "pp", av) }
        if str.eq(method, "str_lines") { return emit_rt_call("@grace_str_lines", 2, "p", av) }
        if str.eq(method, "str_repeat") { return emit_rt_call("@grace_str_repeat", 2, "pi", av) }
        if str.eq(method, "str_pad_left") { return emit_rt_call("@grace_str_pad_left", 2, "pip", av) }
        if str.eq(method, "str_pad_right") { return emit_rt_call("@grace_str_pad_right", 2, "pip", av) }
        if str.eq(method, "str_rfind") { return emit_rt_call("@grace_str_rfind", 1, "pp", av) }
        if str.eq(method, "str_strip_prefix") { return emit_rt_call("@grace_str_strip_prefix", 2, "pp", av) }
        if str.eq(method, "str_strip_suffix") { return emit_rt_call("@grace_str_strip_suffix", 2, "pp", av) }
        if str.eq(method, "sort_i64_asc") { return emit_rt_call("@grace_sort_i64_asc", 0, "p", av) }
        if str.eq(method, "sort_i64_desc") { return emit_rt_call("@grace_sort_i64_desc", 0, "p", av) }
        if str.eq(method, "sort_nth_i64") { return emit_rt_call("@grace_sort_nth_i64", 1, "pi", av) }
        if str.eq(method, "hash_wyhash_u64") { return emit_rt_call("@grace_hash_wyhash_u64", 1, "ii", av) }
        if str.eq(method, "hash_wyhash_bytes") { return emit_rt_call("@grace_hash_wyhash_bytes", 1, "pi", av) }
        if str.eq(method, "hash_wyhash_str") { return emit_rt_call("@grace_hash_wyhash_str", 1, "pi", av) }
        if str.eq(method, "hash_crc32c_bytes") { return emit_rt_call("@grace_hash_crc32c_bytes", 1, "p", av) }
        if str.eq(method, "hash_crc32c_str") { return emit_rt_call("@grace_hash_crc32c_str", 1, "p", av) }
        if str.eq(method, "hash_siphash13_bytes") { return emit_rt_call("@grace_hash_siphash13_bytes", 1, "pii", av) }
        if str.eq(method, "hash_fnv1a_bytes") { return emit_rt_call("@grace_hash_fnv1a_bytes", 1, "p", av) }
        if str.eq(method, "crypto_sha256_str") { return emit_rt_call("@grace_crypto_sha256_str", 2, "p", av) }
        if str.eq(method, "crypto_sha256_bytes") { return emit_rt_call("@grace_crypto_sha256_bytes", 2, "p", av) }
        if str.eq(method, "crypto_sha256_raw") { return emit_rt_call("@grace_crypto_sha256_raw", 2, "p", av) }
        if str.eq(method, "crypto_hmac_sha256_str") { return emit_rt_call("@grace_crypto_hmac_sha256_str", 2, "pp", av) }
        if str.eq(method, "crypto_chacha20_xor") { return emit_rt_call("@grace_crypto_chacha20_xor", 0, "pppi", av) }
        if str.eq(method, "crypto_ct_eq_bytes") { return emit_rt_call("@grace_crypto_ct_eq_bytes", 1, "pp", av) }
        if str.eq(method, "crypto_ct_eq_str") { return emit_rt_call("@grace_crypto_ct_eq_str", 1, "pp", av) }
        if str.eq(method, "enc_hex_encode_bytes") { return emit_rt_call("@grace_enc_hex_encode_bytes", 2, "p", av) }
        if str.eq(method, "enc_hex_encode_str") { return emit_rt_call("@grace_enc_hex_encode_str", 2, "p", av) }
        if str.eq(method, "enc_hex_decode") { return emit_rt_call("@grace_enc_hex_decode", 2, "p", av) }
        if str.eq(method, "enc_base64_encode_bytes") { return emit_rt_call("@grace_enc_base64_encode_bytes", 2, "p", av) }
        if str.eq(method, "enc_base64_encode_str") { return emit_rt_call("@grace_enc_base64_encode_str", 2, "p", av) }
        if str.eq(method, "enc_base64url_encode_bytes") { return emit_rt_call("@grace_enc_base64url_encode_bytes", 2, "p", av) }
        if str.eq(method, "enc_base64_decode") { return emit_rt_call("@grace_enc_base64_decode", 2, "p", av) }
        if str.eq(method, "json_parse") { return emit_rt_call("@grace_json_parse", 2, "p", av) }
        if str.eq(method, "json_validate") { return emit_rt_call("@grace_json_validate", 1, "p", av) }
        if str.eq(method, "json_minify") { return emit_rt_call("@grace_json_minify", 2, "p", av) }
        if str.eq(method, "json_stringify_i64_vec") { return emit_rt_call("@grace_json_stringify_i64_vec", 2, "p", av) }
        if str.eq(method, "toml_parse") { return emit_rt_call("@grace_toml_parse", 2, "p", av) }
        if str.eq(method, "toml_validate") { return emit_rt_call("@grace_toml_validate", 1, "p", av) }
        if str.eq(method, "toml_str_to_json") { return emit_rt_call("@grace_toml_str_to_json", 2, "p", av) }
        if str.eq(method, "yaml_parse") { return emit_rt_call("@grace_yaml_parse", 2, "p", av) }
        if str.eq(method, "yaml_validate") { return emit_rt_call("@grace_yaml_validate", 1, "p", av) }
        if str.eq(method, "yaml_str_to_json") { return emit_rt_call("@grace_yaml_str_to_json", 2, "p", av) }
        if str.eq(method, "io_print") { return emit_rt_call("@grace_io_print", 0, "p", av) }
        if str.eq(method, "io_println") { return emit_rt_call("@grace_io_println", 0, "p", av) }
        if str.eq(method, "io_eprintln") { return emit_rt_call("@grace_io_eprintln", 0, "p", av) }
        if str.eq(method, "io_eprint") { return emit_rt_call("@grace_io_eprint", 0, "p", av) }
        if str.eq(method, "io_flush") { return emit_rt_call("@grace_io_flush", 0, "", av) }
        if str.eq(method, "fs_read_text") { return emit_rt_call("@grace_fs_read_text", 2, "p", av) }
        if str.eq(method, "fs_read_bytes") { return emit_rt_call("@grace_fs_read_bytes", 2, "p", av) }
        if str.eq(method, "fs_write_text") { return emit_rt_call("@grace_fs_write_text", 1, "pp", av) }
        if str.eq(method, "fs_write_bytes") { return emit_rt_call("@grace_fs_write_bytes", 1, "pp", av) }
        if str.eq(method, "fs_exists") { return emit_rt_call("@grace_fs_exists", 1, "p", av) }
        if str.eq(method, "fs_file_size") { return emit_rt_call("@grace_fs_file_size", 1, "p", av) }
        if str.eq(method, "fs_remove") { return emit_rt_call("@grace_fs_remove", 1, "p", av) }
        if str.eq(method, "fs_mkdir_all") { return emit_rt_call("@grace_fs_mkdir_all", 1, "p", av) }
        if str.eq(method, "fs_copy_file") { return emit_rt_call("@grace_fs_copy_file", 1, "pp", av) }
        if str.eq(method, "fs_is_file") { return emit_rt_call("@grace_fs_is_file", 1, "p", av) }
        if str.eq(method, "fs_is_dir") { return emit_rt_call("@grace_fs_is_dir", 1, "p", av) }
        if str.eq(method, "fs_mtime_sec") { return emit_rt_call("@grace_fs_mtime_sec", 1, "p", av) }
        if str.eq(method, "fs_rename") { return emit_rt_call("@grace_fs_rename", 1, "pp", av) }
        if str.eq(method, "fs_hard_link") { return emit_rt_call("@grace_fs_hard_link", 1, "pp", av) }
        if str.eq(method, "fs_chmod_exec") { return emit_rt_call("@grace_fs_chmod_exec", 1, "p", av) }
        if str.eq(method, "fs_remove_all") { return emit_rt_call("@grace_fs_remove_all", 1, "p", av) }
        if str.eq(method, "fs_list_dir") { return emit_rt_call("@grace_fs_list_dir", 2, "p", av) }
        if str.eq(method, "fs_path_parent") { return emit_rt_call("@grace_fs_path_parent", 2, "p", av) }
        if str.eq(method, "fs_path_stem") { return emit_rt_call("@grace_fs_path_stem", 2, "p", av) }
        if str.eq(method, "fs_path_ext") { return emit_rt_call("@grace_fs_path_ext", 2, "p", av) }
        if str.eq(method, "fs_path_join") { return emit_rt_call("@grace_fs_path_join", 2, "pp", av) }
        if str.eq(method, "fs_append_text") { return emit_rt_call("@grace_fs_append_text", 1, "pp", av) }
        if str.eq(method, "fs_walk_dir") { return emit_rt_call("@grace_fs_walk_dir", 2, "p", av) }
        if str.eq(method, "fs_read_lines") { return emit_rt_call("@grace_fs_read_lines", 2, "p", av) }
        if str.eq(method, "fs_abs_path") { return emit_rt_call("@grace_fs_abs_path", 2, "p", av) }
        if str.eq(method, "fs_glob_match") { return emit_rt_call("@grace_fs_glob_match", 1, "pp", av) }
        if str.eq(method, "sys_argc") { return emit_rt_call("@grace_sys_argc", 1, "", av) }
        if str.eq(method, "sys_arg") { return emit_rt_call("@grace_sys_arg", 2, "i", av) }
        if str.eq(method, "sys_env") { return emit_rt_call("@grace_sys_env", 2, "p", av) }
        if str.eq(method, "sys_has_env") { return emit_rt_call("@grace_sys_has_env", 1, "p", av) }
        if str.eq(method, "sys_pid") { return emit_rt_call("@grace_sys_pid", 1, "", av) }
        if str.eq(method, "sys_arch") { return emit_rt_call("@grace_sys_arch", 2, "", av) }
        if str.eq(method, "sys_os") { return emit_rt_call("@grace_sys_os", 2, "", av) }
        if str.eq(method, "sys_cwd") { return emit_rt_call("@grace_sys_cwd", 2, "", av) }
        if str.eq(method, "sys_temp_dir") { return emit_rt_call("@grace_sys_temp_dir", 2, "", av) }
        if str.eq(method, "sys_find_in_path") { return emit_rt_call("@grace_sys_find_in_path", 2, "p", av) }
        if str.eq(method, "sys_exec_argv") { return emit_rt_call("@grace_sys_exec_argv", 1, "p", av) }
        if str.eq(method, "sys_exec_capture") { return emit_rt_call("@grace_sys_exec_capture", 1, "p", av) }
        if str.eq(method, "sys_exec_capture_stdin") { return emit_rt_call("@grace_sys_exec_capture_stdin", 1, "pp", av) }
        if str.eq(method, "sys_last_stdout") { return emit_rt_call("@grace_sys_last_stdout", 2, "", av) }
        if str.eq(method, "sys_last_stderr") { return emit_rt_call("@grace_sys_last_stderr", 2, "", av) }
        if str.eq(method, "sys_cpu_count") { return emit_rt_call("@grace_sys_cpu_count", 1, "", av) }
        if str.eq(method, "sys_exec_parallel") { return emit_rt_call("@grace_sys_exec_parallel", 1, "pi", av) }
        if str.eq(method, "sys_read_stdin_line") { return emit_rt_call("@grace_sys_read_stdin_line", 2, "", av) }
        if str.eq(method, "sys_stdin_eof") { return emit_rt_call("@grace_sys_stdin_eof", 1, "", av) }
        if str.eq(method, "sys_read_stdin_bytes") { return emit_rt_call("@grace_sys_read_stdin_bytes", 2, "i", av) }
        if str.eq(method, "sys_exit") { return emit_rt_call("@grace_sys_exit", 0, "i", av) }
        if str.eq(method, "sys_set_env") { return emit_rt_call("@grace_sys_set_env", 1, "pp", av) }
        if str.eq(method, "sys_unset_env") { return emit_rt_call("@grace_sys_unset_env", 1, "p", av) }
        if str.eq(method, "sys_chdir") { return emit_rt_call("@grace_sys_chdir", 1, "p", av) }
        if str.eq(method, "sys_read_stdin_all") { return emit_rt_call("@grace_sys_read_stdin_all", 2, "", av) }
        if str.eq(method, "sys_home_dir") { return emit_rt_call("@grace_sys_home_dir", 2, "", av) }
        if str.eq(method, "web_escape_html") { return emit_rt_call("@grace_web_escape_html", 2, "p", av) }
        if str.eq(method, "web_escape_attr") { return emit_rt_call("@grace_web_escape_attr", 2, "p", av) }
        if str.eq(method, "web_slugify") { return emit_rt_call("@grace_web_slugify", 2, "p", av) }
        if str.eq(method, "web_minify_css") { return emit_rt_call("@grace_web_minify_css", 2, "p", av) }
        if str.eq(method, "web_highlight_grace") { return emit_rt_call("@grace_web_highlight_grace", 2, "p", av) }
        if str.eq(method, "web_markdown_to_html") { return emit_rt_call("@grace_web_markdown_to_html", 2, "p", av) }
        if str.eq(method, "web_document") { return emit_rt_call("@grace_web_document", 2, "ppppp", av) }
        if str.eq(method, "web_islands_runtime_js") { return emit_rt_call("@grace_web_islands_runtime_js", 2, "", av) }
        if str.eq(method, "web_island_tag") { return emit_rt_call("@grace_web_island_tag", 2, "ppppp", av) }
        if str.eq(method, "http_serve_dir") { return emit_rt_call("@grace_http_serve_dir", 1, "ip", av) }
        if str.eq(method, "http_request") { return emit_rt_call("@grace_http_client_request", 2, "ppppp", av) }
        if str.eq(method, "http_url_encode") { return emit_rt_call("@grace_url_encode", 2, "p", av) }
        if str.eq(method, "http_url_decode") { return emit_rt_call("@grace_url_decode", 2, "p", av) }
        if str.eq(method, "time_now_ns") { return emit_rt_call("@grace_time_now_ns", 1, "", av) }
        if str.eq(method, "time_unix_sec") { return emit_rt_call("@grace_time_unix_sec", 1, "", av) }
        if str.eq(method, "time_unix_ms") { return emit_rt_call("@grace_time_unix_ms", 1, "", av) }
        if str.eq(method, "time_format_iso8601") { return emit_rt_call("@grace_time_format_iso8601", 2, "i", av) }
        if str.eq(method, "time_format_http_date") { return emit_rt_call("@grace_time_format_http_date", 2, "i", av) }
        if str.eq(method, "time_sleep_ms") { return emit_rt_call("@grace_time_sleep_ms", 0, "i", av) }
        if str.eq(method, "cli_term_is_tty") { return emit_rt_call("@grace_term_is_tty", 1, "", av) }
        if str.eq(method, "cli_term_width") { return emit_rt_call("@grace_term_width", 1, "", av) }
        if str.eq(method, "cli_term_color_enabled") { return emit_rt_call("@grace_term_color_enabled", 1, "", av) }
        if str.eq(method, "cli_ansi_wrap") { return emit_rt_call("@grace_ansi_wrap", 2, "pp", av) }
        if str.eq(method, "cli_ansi_strip") { return emit_rt_call("@grace_ansi_strip", 2, "p", av) }
        if str.eq(method, "cli_prompt") { return emit_rt_call("@grace_cli_prompt", 2, "p", av) }
        if str.eq(method, "cli_confirm") { return emit_rt_call("@grace_cli_confirm", 1, "pi", av) }
        if str.eq(method, "regex_is_match") { return emit_rt_call("@grace_re_is_match", 1, "pp", av) }
        if str.eq(method, "regex_find") { return emit_rt_call("@grace_re_find", 2, "pp", av) }
        if str.eq(method, "regex_replace_all") { return emit_rt_call("@grace_re_replace_all", 2, "ppp", av) }
        if str.eq(method, "rand_splitmix64") { return emit_rt_call("@grace_rand_splitmix64", 1, "i", av) }
        if str.eq(method, "nui_default_backend") { return emit_rt_call("@grace_nui_default_backend", 2, "", av) }
        if str.eq(method, "nui_batch") { return emit_rt_call("@grace_nui_batch", 0, "i", av) }
    } else if str.eq(m, "Clock") {
        if str.eq(method, "now") { return emit_rt_call("@grace_clock_now_ns", 1, "", av) }
    } else if str.eq(m, "task") {
        if str.eq(method, "sleep") { return emit_rt_call("@grace_task_sleep_ns", 0, "i", av) }
    }
    ""
}

pub fn rt_return_kind(method: str) -> i64 {
    if str.eq(method, "str_trim") || str.eq(method, "str_to_ascii_lower") ||
        str.eq(method, "str_to_ascii_upper") || str.eq(method, "str_from_i64") ||
        str.eq(method, "str_from_f64") || str.eq(method, "str_slice") ||
        str.eq(method, "str_concat") || str.eq(method, "str_from_byte") ||
        str.eq(method, "str_replace_all") || str.eq(method, "str_repeat") ||
        str.eq(method, "str_pad_left") || str.eq(method, "str_pad_right") ||
        str.eq(method, "str_strip_prefix") || str.eq(method, "str_strip_suffix") ||
        str.eq(method, "fs_read_text") || str.eq(method, "fs_path_parent") ||
        str.eq(method, "fs_path_stem") || str.eq(method, "fs_path_ext") ||
        str.eq(method, "fs_path_join") || str.eq(method, "fs_abs_path") ||
        str.eq(method, "sys_arg") || str.eq(method, "sys_env") || str.eq(method, "sys_arch") ||
        str.eq(method, "sys_os") || str.eq(method, "sys_cwd") || str.eq(method, "sys_temp_dir") ||
        str.eq(method, "sys_find_in_path") || str.eq(method, "sys_last_stdout") ||
        str.eq(method, "sys_last_stderr") || str.eq(method, "sys_read_stdin_line") ||
        str.eq(method, "sys_read_stdin_bytes") || str.eq(method, "sys_read_stdin_all") ||
        str.eq(method, "sys_home_dir") || str.eq(method, "time_format_iso8601") ||
        str.eq(method, "time_format_http_date") || str.eq(method, "http_url_encode") ||
        str.eq(method, "http_url_decode") || str.eq(method, "cli_ansi_wrap") ||
        str.eq(method, "cli_ansi_strip") || str.eq(method, "cli_prompt") ||
        str.eq(method, "regex_find") || str.eq(method, "regex_replace_all") ||
        str.eq(method, "crypto_sha256_str") || str.eq(method, "crypto_sha256_bytes") ||
        str.eq(method, "crypto_hmac_sha256_str") || str.eq(method, "enc_hex_encode_bytes") ||
        str.eq(method, "enc_hex_encode_str") || str.eq(method, "enc_base64_encode_bytes") ||
        str.eq(method, "enc_base64_encode_str") || str.eq(method, "enc_base64url_encode_bytes") ||
        str.eq(method, "json_minify") || str.eq(method, "json_stringify_i64_vec") ||
        str.eq(method, "toml_str_to_json") || str.eq(method, "yaml_str_to_json") ||
        str.eq(method, "web_escape_html") || str.eq(method, "web_escape_attr") ||
        str.eq(method, "web_slugify") || str.eq(method, "web_minify_css") ||
        str.eq(method, "web_highlight_grace") || str.eq(method, "web_markdown_to_html") ||
        str.eq(method, "web_document") || str.eq(method, "web_islands_runtime_js") ||
        str.eq(method, "web_island_tag") ||
        str.eq(method, "nui_default_backend")
    {
        return LK_OWNED_STR
    }
    if str.eq(method, "str_split") || str.eq(method, "str_lines") ||
        str.eq(method, "fs_list_dir") || str.eq(method, "fs_walk_dir") || str.eq(method, "fs_read_lines")
    {
        return LK_STRVEC
    }
    if str.eq(method, "fs_read_bytes") || str.eq(method, "crypto_sha256_raw") ||
        str.eq(method, "enc_hex_decode") || str.eq(method, "enc_base64_decode")
    {
        return LK_BYTES
    }
    if str.eq(method, "json_parse") { return LK_JSON }
    if str.eq(method, "toml_parse") { return LK_TOML }
    if str.eq(method, "yaml_parse") { return LK_YAML }
    if str.eq(method, "http_request") { return LK_HTTP_CLIENT_RESP }
    if str.eq(method, "str_parse_f64_or") ||
        str.eq(method, "math_sqrt_f64") || str.eq(method, "math_fabs_f64") ||
        str.eq(method, "math_floor_f64") || str.eq(method, "math_ceil_f64") || str.eq(method, "math_round_f64") ||
        str.eq(method, "math_fma_f64") || str.eq(method, "math_fmin_f64") || str.eq(method, "math_fmax_f64") ||
        str.eq(method, "math_f64_from_bits") || str.eq(method, "math_f32_from_bits") || str.eq(method, "math_f16_to_f32")
    {
        return LK_FLOAT
    }
    if str.eq(method, "str_eq") || str.eq(method, "str_starts_with") || str.eq(method, "str_ends_with") ||
        str.eq(method, "str_is_valid_utf8") || str.eq(method, "bytes_eq") || str.eq(method, "json_validate") ||
        str.eq(method, "toml_validate") || str.eq(method, "yaml_validate") ||
        str.eq(method, "crypto_ct_eq_bytes") || str.eq(method, "crypto_ct_eq_str") ||
        str.eq(method, "fs_write_text") || str.eq(method, "fs_write_bytes") || str.eq(method, "fs_exists") ||
        str.eq(method, "fs_remove") || str.eq(method, "fs_mkdir_all") || str.eq(method, "fs_copy_file") ||
        str.eq(method, "fs_is_file") || str.eq(method, "fs_is_dir") || str.eq(method, "fs_rename") ||
        str.eq(method, "fs_hard_link") || str.eq(method, "fs_chmod_exec") || str.eq(method, "fs_remove_all") ||
        str.eq(method, "fs_append_text") || str.eq(method, "fs_glob_match") ||
        str.eq(method, "sys_has_env") || str.eq(method, "sys_stdin_eof") ||
        str.eq(method, "sys_set_env") || str.eq(method, "sys_unset_env") || str.eq(method, "sys_chdir") ||
        str.eq(method, "cli_term_is_tty") || str.eq(method, "cli_term_color_enabled") ||
        str.eq(method, "cli_confirm") || str.eq(method, "regex_is_match") ||
        str.eq(method, "hint_likely") || str.eq(method, "hint_unlikely")
    {
        return LK_BOOL
    }
    LK_SCALAR
}

// Emits an instance method on a built-in container type. Returns "" if unhandled.
pub fn cg_emit_instance_stdlib(rk: i64, rv: str, method: str, av: StrVec) -> str {
    // Build full args list [rv, av[0], av[1], ...]
    var all = StrVec.with_capacity(av.len() + 1)
    all.push(rv)
    var i: i64 = 0
    while i < av.len() { all.push(av.get(i)); i += 1 }

    // Inline 6-instruction fast-path Vec.push / len / pop / clear!
    if lk_is_vec(rk) {
        if str.eq(method, "push") {
            let vp = to_ptr(rv)
            let val = av.get(0)
            let len_p = next_tmp()
            let cap_p = next_tmp()
            let len_v = next_tmp()
            let cap_v = next_tmp()
            let need = next_tmp()
            let grow_l = next_lbl("vec.grow")
            let store_l = next_lbl("vec.store")
            ir_s("  "); ir_s(len_p); ir_s(" = getelementptr inbounds i64, ptr "); ir_s(vp); ir_ln(", i64 1")
            ir_s("  "); ir_s(cap_p); ir_s(" = getelementptr inbounds i64, ptr "); ir_s(vp); ir_ln(", i64 2")
            ir_s("  "); ir_s(len_v); ir_s(" = load i64, ptr "); ir_ln(len_p)
            ir_s("  "); ir_s(cap_v); ir_s(" = load i64, ptr "); ir_ln(cap_p)
            ir_s("  "); ir_s(need); ir_s(" = icmp eq i64 "); ir_s(len_v); ir_s(", "); ir_ln(cap_v)
            ir_s("  br i1 "); ir_s(need); ir_s(", label %"); ir_s(grow_l); ir_s(", label %"); ir_s(store_l); ir_ln(", !prof !0")
            ir_s(grow_l); ir_ln(":")
            ir_s("  call void @grace_vec_grow(ptr "); ir_s(vp); ir_s(", i64 "); ir_s(val); ir_ln(")")
            let done_l = next_lbl("vec.done")
            ir_s("  br label %"); ir_ln(done_l)
            ir_s(store_l); ir_ln(":")
            let data_v = next_tmp()
            let slot = next_tmp()
            let nlen = next_tmp()
            ir_s("  "); ir_s(data_v); ir_s(" = load ptr, ptr "); ir_ln(vp)
            ir_s("  "); ir_s(slot); ir_s(" = getelementptr inbounds i64, ptr "); ir_s(data_v); ir_s(", i64 "); ir_ln(len_v)
            ir_s("  store i64 "); ir_s(val); ir_s(", ptr "); ir_ln(slot)
            ir_s("  "); ir_s(nlen); ir_s(" = add nuw i64 "); ir_s(len_v); ir_ln(", 1")
            ir_s("  store i64 "); ir_s(nlen); ir_s(", ptr "); ir_ln(len_p)
            ir_s("  br label %"); ir_ln(done_l)
            ir_s(done_l); ir_ln(":")
            return "0"
        }
        if str.eq(method, "len") {
            let vp = to_ptr(rv)
            let lp = next_tmp()
            let lv = next_tmp()
            ir_s("  "); ir_s(lp); ir_s(" = getelementptr i64, ptr "); ir_s(vp); ir_ln(", i64 1")
            ir_s("  "); ir_s(lv); ir_s(" = load i64, ptr "); ir_ln(lp)
            return lv
        }
        if str.eq(method, "is_empty") {
            let vp = to_ptr(rv)
            let lp = next_tmp()
            let lv = next_tmp()
            let z = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(lp); ir_s(" = getelementptr i64, ptr "); ir_s(vp); ir_ln(", i64 1")
            ir_s("  "); ir_s(lv); ir_s(" = load i64, ptr "); ir_ln(lp)
            ir_s("  "); ir_s(z); ir_s(" = icmp eq i64 "); ir_s(lv); ir_ln(", 0")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(z); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "cap") {
            let vp = to_ptr(rv)
            let cp = next_tmp()
            let cv = next_tmp()
            ir_s("  "); ir_s(cp); ir_s(" = getelementptr i64, ptr "); ir_s(vp); ir_ln(", i64 2")
            ir_s("  "); ir_s(cv); ir_s(" = load i64, ptr "); ir_ln(cp)
            return cv
        }
        if str.eq(method, "reserve") {
            let vp = to_ptr(rv)
            ir_s("  call void @grace_buf_reserve(ptr "); ir_s(vp); ir_s(", i64 "); ir_s(av.get(0)); ir_ln(", i64 8)")
            return "0"
        }
        if str.eq(method, "pop") { return emit_rt_call("@grace_vec_pop", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_vec_clear", 0, "p", all) }
    } else if lk_is_bytes(rk) {
        // Inline 6-instruction fast-path Bytes.push / push_byte!
        if str.eq(method, "push") || str.eq(method, "push_byte") {
            let vp = to_ptr(rv)
            let val = av.get(0)
            let len_p = next_tmp()
            let cap_p = next_tmp()
            let len_v = next_tmp()
            let cap_v = next_tmp()
            let need = next_tmp()
            let grow_l = next_lbl("bytes.grow")
            let store_l = next_lbl("bytes.store")
            let done_l = next_lbl("bytes.done")
            ir_s("  "); ir_s(len_p); ir_s(" = getelementptr inbounds i64, ptr "); ir_s(vp); ir_ln(", i64 1")
            ir_s("  "); ir_s(cap_p); ir_s(" = getelementptr inbounds i64, ptr "); ir_s(vp); ir_ln(", i64 2")
            ir_s("  "); ir_s(len_v); ir_s(" = load i64, ptr "); ir_ln(len_p)
            ir_s("  "); ir_s(cap_v); ir_s(" = load i64, ptr "); ir_ln(cap_p)
            ir_s("  "); ir_s(need); ir_s(" = icmp eq i64 "); ir_s(len_v); ir_s(", "); ir_ln(cap_v)
            ir_s("  br i1 "); ir_s(need); ir_s(", label %"); ir_s(grow_l); ir_s(", label %"); ir_s(store_l); ir_ln(", !prof !0")
            ir_s(grow_l); ir_ln(":")
            ir_s("  call void @grace_bytes_grow(ptr "); ir_s(vp); ir_s(", i64 "); ir_s(val); ir_ln(")")
            ir_s("  br label %"); ir_ln(done_l)
            ir_s(store_l); ir_ln(":")
            let data_v = next_tmp()
            let slot = next_tmp()
            let tr = next_tmp()
            let nlen = next_tmp()
            ir_s("  "); ir_s(data_v); ir_s(" = load ptr, ptr "); ir_ln(vp)
            ir_s("  "); ir_s(slot); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(data_v); ir_s(", i64 "); ir_ln(len_v)
            ir_s("  "); ir_s(tr); ir_s(" = trunc i64 "); ir_s(val); ir_ln(" to i8")
            ir_s("  store i8 "); ir_s(tr); ir_s(", ptr "); ir_ln(slot)
            ir_s("  "); ir_s(nlen); ir_s(" = add nuw i64 "); ir_s(len_v); ir_ln(", 1")
            ir_s("  store i64 "); ir_s(nlen); ir_s(", ptr "); ir_ln(len_p)
            ir_s("  br label %"); ir_ln(done_l)
            ir_s(done_l); ir_ln(":")
            return "0"
        }
        if str.eq(method, "len") {
            let vp = to_ptr(rv)
            let lp = next_tmp()
            let lv = next_tmp()
            ir_s("  "); ir_s(lp); ir_s(" = getelementptr i64, ptr "); ir_s(vp); ir_ln(", i64 1")
            ir_s("  "); ir_s(lv); ir_s(" = load i64, ptr "); ir_ln(lp)
            return lv
        }
        if str.eq(method, "cap") {
            let vp = to_ptr(rv)
            let cp = next_tmp()
            let cv = next_tmp()
            ir_s("  "); ir_s(cp); ir_s(" = getelementptr i64, ptr "); ir_s(vp); ir_ln(", i64 2")
            ir_s("  "); ir_s(cv); ir_s(" = load i64, ptr "); ir_ln(cp)
            return cv
        }
        if str.eq(method, "is_empty") {
            let vp = to_ptr(rv)
            let lp = next_tmp()
            let lv = next_tmp()
            let z = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(lp); ir_s(" = getelementptr i64, ptr "); ir_s(vp); ir_ln(", i64 1")
            ir_s("  "); ir_s(lv); ir_s(" = load i64, ptr "); ir_ln(lp)
            ir_s("  "); ir_s(z); ir_s(" = icmp eq i64 "); ir_s(lv); ir_ln(", 0")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(z); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "clear") { return emit_rt_call("@grace_bytes_clear", 0, "p", all) }
        if str.eq(method, "reserve") { return emit_rt_call("@grace_bytes_reserve", 0, "pi", all) }
        if str.eq(method, "set_len") { return emit_rt_call("@grace_bytes_set_len", 0, "pi", all) }
        if str.eq(method, "copy_from") { return emit_rt_call("@grace_bytes_copy_from", 0, "pipii", all) }
        if str.eq(method, "slice_eq") { return emit_rt_call("@grace_bytes_slice_eq", 1, "piipi", all) }
        if str.eq(method, "slice_eq_str") { return emit_rt_call("@grace_bytes_slice_eq_str", 1, "piip", all) }
        if str.eq(method, "slice_str") { return emit_rt_call("@grace_bytes_slice_str", 2, "pii", all) }
        if str.eq(method, "slice_hash") { return emit_rt_call("@grace_bytes_slice_hash", 1, "pii", all) }
        if str.eq(method, "slice_parse_i64") { return emit_rt_call("@grace_bytes_slice_parse_i64", 1, "pii", all) }
        if str.eq(method, "push_str") { return emit_rt_call("@grace_bytes_push_str", 0, "pp", all) }
        if str.eq(method, "push_u32_le") { return emit_rt_call("@grace_bytes_push_u32_le", 0, "pi", all) }
        if str.eq(method, "push_u32_be") { return emit_rt_call("@grace_bytes_push_u32_be", 0, "pi", all) }
        if str.eq(method, "push_u64_le") { return emit_rt_call("@grace_bytes_push_u64_le", 0, "pi", all) }
        if str.eq(method, "push_u64_be") { return emit_rt_call("@grace_bytes_push_u64_be", 0, "pi", all) }
        if str.eq(method, "read_u16_le") { return emit_bytes_wide_load(rv, av.get(0), 2, false, false, false) }
        if str.eq(method, "read_u16_be") { return emit_bytes_wide_load(rv, av.get(0), 2, true, false, false) }
        if str.eq(method, "read_u32_le") { return emit_bytes_wide_load(rv, av.get(0), 4, false, false, false) }
        if str.eq(method, "read_u32_be") { return emit_bytes_wide_load(rv, av.get(0), 4, true, false, false) }
        if str.eq(method, "read_i32_le") { return emit_bytes_wide_load(rv, av.get(0), 4, false, true, false) }
        if str.eq(method, "read_u64_le") { return emit_bytes_wide_load(rv, av.get(0), 8, false, false, false) }
        if str.eq(method, "read_u64_be") { return emit_bytes_wide_load(rv, av.get(0), 8, true, false, false) }
        if str.eq(method, "read_i64_le") { return emit_bytes_wide_load(rv, av.get(0), 8, false, true, false) }
        if str.eq(method, "write_u16_le") { return emit_bytes_wide_store(rv, av.get(0), av.get(1), 2, false, false) }
        if str.eq(method, "write_u32_le") { return emit_bytes_wide_store(rv, av.get(0), av.get(1), 4, false, false) }
        if str.eq(method, "write_u64_le") { return emit_bytes_wide_store(rv, av.get(0), av.get(1), 8, false, false) }
        if str.eq(method, "find_byte") { return emit_rt_call("@grace_bytes_find_byte", 1, "pii", all) }
        if str.eq(method, "count_byte") { return emit_rt_call("@grace_bytes_count_byte", 1, "pi", all) }
        if str.eq(method, "eq") { return emit_rt_call("@grace_bytes_eq", 1, "pp", all) }
        if str.eq(method, "fill") { return emit_rt_call("@grace_bytes_fill", 0, "pi", all) }
        if str.eq(method, "to_str") { return emit_rt_call("@grace_bytes_to_str", 2, "p", all) }
    } else if rk == LK_HASHMAP {
        if str.eq(method, "insert") { return emit_rt_call("@grace_map_insert", 0, "pii", all) }
        if str.eq(method, "get_or") { return emit_rt_call("@grace_map_get_or", 1, "pii", all) }
        if str.eq(method, "contains") { return emit_rt_call("@grace_map_contains", 1, "pi", all) }
        if str.eq(method, "remove") { return emit_rt_call("@grace_map_remove", 1, "pi", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_map_len", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_map_clear", 0, "p", all) }
        if str.eq(method, "sum_values") { return emit_rt_call("@grace_map_sum_values", 1, "p", all) }
        if str.eq(method, "is_empty") {
            let l = emit_rt_call("@grace_map_len", 1, "p", all)
            let z = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(z); ir_s(" = icmp eq i64 "); ir_s(l); ir_ln(", 0")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(z); ir_ln(" to i64")
            return r
        }
    } else if rk == LK_HASHSET {
        if str.eq(method, "insert") { return emit_rt_call("@grace_set_insert", 1, "pi", all) }
        if str.eq(method, "contains") { return emit_rt_call("@grace_set_contains", 1, "pi", all) }
        if str.eq(method, "remove") { return emit_rt_call("@grace_set_remove", 1, "pi", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_set_len", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_set_clear", 0, "p", all) }
    } else if rk == LK_STRMAP {
        if str.eq(method, "insert") { return emit_rt_call("@grace_strmap_insert", 0, "ppi", all) }
        if str.eq(method, "get_or") { return emit_rt_call("@grace_strmap_get_or", 1, "ppi", all) }
        if str.eq(method, "contains") { return emit_rt_call("@grace_strmap_contains", 1, "pp", all) }
        if str.eq(method, "remove") { return emit_rt_call("@grace_strmap_remove", 1, "pp", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_strmap_len", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_strmap_clear", 0, "p", all) }
    } else if rk == LK_BITSET {
        if str.eq(method, "set") { return emit_rt_call("@grace_bitset_set", 0, "pi", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_bitset_clear", 0, "pi", all) }
        if str.eq(method, "test") { return emit_rt_call("@grace_bitset_test", 1, "pi", all) }
        if str.eq(method, "toggle") { return emit_rt_call("@grace_bitset_toggle", 0, "pi", all) }
        if str.eq(method, "count") { return emit_rt_call("@grace_bitset_count", 1, "p", all) }
        if str.eq(method, "next_set") { return emit_rt_call("@grace_bitset_next_set", 1, "pi", all) }
        if str.eq(method, "clear_all") { return emit_rt_call("@grace_bitset_clear_all", 0, "p", all) }
        if str.eq(method, "union_with") { return emit_rt_call("@grace_bitset_union_with", 0, "pp", all) }
        if str.eq(method, "intersect_with") { return emit_rt_call("@grace_bitset_intersect_with", 0, "pp", all) }
    } else if rk == LK_DEQUE {
        if str.eq(method, "push_back") { return emit_rt_call("@grace_deque_push_back", 0, "pi", all) }
        if str.eq(method, "push_front") { return emit_rt_call("@grace_deque_push_front", 0, "pi", all) }
        if str.eq(method, "pop_back") { return emit_rt_call("@grace_deque_pop_back", 1, "p", all) }
        if str.eq(method, "pop_front") { return emit_rt_call("@grace_deque_pop_front", 1, "p", all) }
        if str.eq(method, "peek_front") { return emit_rt_call("@grace_deque_peek_front", 1, "p", all) }
        if str.eq(method, "peek_back") { return emit_rt_call("@grace_deque_peek_back", 1, "p", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_deque_len", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_deque_clear", 0, "p", all) }
    } else if rk == LK_HEAP {
        if str.eq(method, "push") { return emit_rt_call("@grace_heap_push", 0, "pi", all) }
        if str.eq(method, "pop") { return emit_rt_call("@grace_heap_pop", 1, "p", all) }
        if str.eq(method, "peek") { return emit_rt_call("@grace_heap_peek", 1, "p", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_heap_len", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_heap_clear", 0, "p", all) }
    } else if rk == LK_SB {
        if str.eq(method, "push_str") { return emit_rt_call("@grace_sb_push_str", 0, "pp", all) }
        if str.eq(method, "push_slice") { return emit_rt_call("@grace_sb_push_slice", 0, "ppii", all) }
        if str.eq(method, "push_byte") { return emit_rt_call("@grace_sb_push_byte", 0, "pi", all) }
        if str.eq(method, "push_i64") { return emit_rt_call("@grace_sb_push_i64", 0, "pi", all) }
        if str.eq(method, "push_f64") { return emit_rt_call("@grace_sb_push_f64", 0, "pi", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_sb_len", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_sb_clear", 0, "p", all) }
        if str.eq(method, "finish") { return emit_rt_call("@grace_sb_finish", 2, "p", all) }
    } else if rk == LK_STRVEC {
        if str.eq(method, "push") { return emit_rt_call("@grace_strvec_push", 0, "pp", all) }
        if str.eq(method, "get") { return emit_rt_call("@grace_strvec_get", 2, "pi", all) }
        if str.eq(method, "set") { return emit_rt_call("@grace_strvec_set", 0, "pip", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_strvec_len", 1, "p", all) }
        if str.eq(method, "is_empty") {
            let l = emit_rt_call("@grace_strvec_len", 1, "p", all)
            let z = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(z); ir_s(" = icmp eq i64 "); ir_s(l); ir_ln(", 0")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(z); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "pop") { return emit_rt_call("@grace_strvec_pop", 2, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_strvec_clear", 0, "p", all) }
        if str.eq(method, "sort") { return emit_rt_call("@grace_strvec_sort", 0, "p", all) }
        if str.eq(method, "join") { return emit_rt_call("@grace_strvec_join", 2, "pp", all) }
    } else if rk == LK_HTML {
        if str.eq(method, "raw") { return emit_rt_call("@grace_html_raw", 0, "pp", all) }
        if str.eq(method, "text") { return emit_rt_call("@grace_html_text", 0, "pp", all) }
        if str.eq(method, "i64") { return emit_rt_call("@grace_html_i64", 0, "pi", all) }
        if str.eq(method, "open") { return emit_rt_call("@grace_html_open", 0, "ppp", all) }
        if str.eq(method, "open_id") { return emit_rt_call("@grace_html_open_id", 0, "pppp", all) }
        if str.eq(method, "open_attrs") { return emit_rt_call("@grace_html_open_attrs", 0, "ppp", all) }
        if str.eq(method, "close") { return emit_rt_call("@grace_html_close", 0, "pp", all) }
        if str.eq(method, "elem") { return emit_rt_call("@grace_html_elem", 0, "pppp", all) }
        if str.eq(method, "link") { return emit_rt_call("@grace_html_link", 0, "pppp", all) }
        if str.eq(method, "code_grace") { return emit_rt_call("@grace_html_code_grace", 0, "pp", all) }
        if str.eq(method, "island") { return emit_rt_call("@grace_html_island", 0, "pppppp", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_html_len", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_html_clear", 0, "p", all) }
        if str.eq(method, "finish") { return emit_rt_call("@grace_html_finish", 2, "p", all) }
    } else if rk == LK_UINODE {
        if str.eq(method, "tag") { return emit_rt_call("@grace_ui_tag", 2, "p", all) }
        if str.eq(method, "id") { return emit_rt_call("@grace_ui_id", 2, "p", all) }
        if str.eq(method, "class") { return emit_rt_call("@grace_ui_class", 2, "p", all) }
        if str.eq(method, "text") { return emit_rt_call("@grace_ui_text", 2, "p", all) }
        if str.eq(method, "prop") { return emit_rt_call("@grace_ui_prop", 2, "pp", all) }
        if str.eq(method, "prop_f64") { return emit_rt_call("@grace_ui_prop_f64", 1, "ppi", all) }
        if str.eq(method, "has_prop") { return emit_rt_call("@grace_ui_has_prop", 1, "pp", all) }
        if str.eq(method, "child_count") { return emit_rt_call("@grace_ui_child_count", 1, "p", all) }
        if str.eq(method, "child") { return emit_rt_call("@grace_ui_child", 2, "pi", all) }
        if str.eq(method, "find_id") { return emit_rt_call("@grace_ui_find_id", 2, "pp", all) }
        if str.eq(method, "to_json") { return emit_rt_call("@grace_ui_to_json", 2, "p", all) }
        if str.eq(method, "to_html") { return emit_rt_call("@grace_ui_to_html", 2, "p", all) }
        if str.eq(method, "diff_count") { return emit_rt_call("@grace_ui_diff_count", 1, "pp", all) }
    } else if rk == LK_UI_APP {
        if str.eq(method, "window") { return emit_rt_call("@grace_nui_app_window", 2, "ppii", all) }
        if str.eq(method, "set_theme") { return emit_rt_call("@grace_nui_app_set_theme", 0, "pp", all) }
        if str.eq(method, "is_dark") { return emit_rt_call("@grace_nui_app_is_dark", 1, "p", all) }
        if str.eq(method, "clipboard_get") { return emit_rt_call("@grace_nui_app_clipboard_get", 2, "p", all) }
        if str.eq(method, "clipboard_set") { return emit_rt_call("@grace_nui_app_clipboard_set", 0, "pp", all) }
        if str.eq(method, "open_url") { return emit_rt_call("@grace_nui_app_open_url", 1, "pp", all) }
        if str.eq(method, "backend") { return emit_rt_call("@grace_nui_app_backend", 2, "p", all) }
        if str.eq(method, "is_webview_available") { return emit_rt_call("@grace_nui_app_is_webview_available", 1, "p", all) }
        if str.eq(method, "on_interval") { return emit_rt_call("@grace_nui_app_on_interval", 1, "pii", all) }
        if str.eq(method, "after") { return emit_rt_call("@grace_nui_app_after", 1, "pii", all) }
        if str.eq(method, "cancel_timer") { return emit_rt_call("@grace_nui_app_cancel_timer", 0, "pi", all) }
        if str.eq(method, "run") { return emit_rt_call("@grace_nui_app_run", 1, "p", all) }
        if str.eq(method, "run_frames") { return emit_rt_call("@grace_nui_app_run_frames", 1, "pii", all) }
        if str.eq(method, "quit") { return emit_rt_call("@grace_nui_app_quit", 0, "p", all) }
    } else if rk == LK_UI_WINDOW {
        if str.eq(method, "set_title") { return emit_rt_call("@grace_nui_win_set_title", 0, "pp", all) }
        if str.eq(method, "set_size") { return emit_rt_call("@grace_nui_win_set_size", 0, "pii", all) }
        if str.eq(method, "min_size") { return emit_rt_call("@grace_nui_win_min_size", 0, "pii", all) }
        if str.eq(method, "max_size") { return emit_rt_call("@grace_nui_win_max_size", 0, "pii", all) }
        if str.eq(method, "set_resizable") { return emit_rt_call("@grace_nui_win_set_resizable", 0, "pi", all) }
        if str.eq(method, "set_decorated") { return emit_rt_call("@grace_nui_win_set_decorated", 0, "pi", all) }
        if str.eq(method, "set_titlebar_style") { return emit_rt_call("@grace_nui_win_set_titlebar_style", 0, "pp", all) }
        if str.eq(method, "width") { return emit_rt_call("@grace_nui_win_width", 1, "p", all) }
        if str.eq(method, "height") { return emit_rt_call("@grace_nui_win_height", 1, "p", all) }
        if str.eq(method, "scale") { return emit_rt_call("@grace_nui_win_scale", 1, "p", all) }
        if str.eq(method, "is_dark") { return emit_rt_call("@grace_nui_win_is_dark", 1, "p", all) }
        if str.eq(method, "set_theme") { return emit_rt_call("@grace_nui_win_set_theme", 0, "pp", all) }
        if str.eq(method, "render") { return emit_rt_call("@grace_nui_win_render", 0, "pi", all) }
        if str.eq(method, "invalidate") { return emit_rt_call("@grace_nui_win_invalidate", 0, "p", all) }
        if str.eq(method, "set_focus") { return emit_rt_call("@grace_nui_win_set_focus", 0, "pp", all) }
        if str.eq(method, "scroll_to") { return emit_rt_call("@grace_nui_win_scroll_to", 0, "ppii", all) }
        if str.eq(method, "webview_load_url") { return emit_rt_call("@grace_nui_win_webview_load_url", 0, "ppp", all) }
        if str.eq(method, "webview_load_html") { return emit_rt_call("@grace_nui_win_webview_load_html", 0, "pppp", all) }
        if str.eq(method, "webview_eval_js") { return emit_rt_call("@grace_nui_win_webview_eval_js", 0, "ppp", all) }
        if str.eq(method, "webview_go_back") { return emit_rt_call("@grace_nui_win_webview_go_back", 0, "pp", all) }
        if str.eq(method, "webview_go_forward") { return emit_rt_call("@grace_nui_win_webview_go_forward", 0, "pp", all) }
        if str.eq(method, "webview_reload") { return emit_rt_call("@grace_nui_win_webview_reload", 0, "pp", all) }
        if str.eq(method, "open_file_dialog") { return emit_rt_call("@grace_nui_win_open_file_dialog", 2, "ppp", all) }
        if str.eq(method, "save_file_dialog") { return emit_rt_call("@grace_nui_win_save_file_dialog", 2, "ppp", all) }
        if str.eq(method, "on_key") { return emit_rt_call("@grace_nui_win_on_key", 0, "pi", all) }
        if str.eq(method, "on_close") { return emit_rt_call("@grace_nui_win_on_close", 0, "pi", all) }
        if str.eq(method, "screenshot") { return emit_rt_call("@grace_nui_win_screenshot", 1, "pp", all) }
        if str.eq(method, "close") { return emit_rt_call("@grace_nui_win_close", 0, "p", all) }
        if str.eq(method, "mount_headless") { return emit_rt_call("@grace_nui_win_mount_headless", 0, "p", all) }
        if str.eq(method, "step") { return emit_rt_call("@grace_nui_win_step", 0, "pi", all) }
        if str.eq(method, "click_id") { return emit_rt_call("@grace_nui_win_click_id", 1, "pp", all) }
        if str.eq(method, "click_at") { return emit_rt_call("@grace_nui_win_click_at", 1, "pii", all) }
        if str.eq(method, "hover_at") { return emit_rt_call("@grace_nui_win_hover_at", 0, "pii", all) }
        if str.eq(method, "scroll_at") { return emit_rt_call("@grace_nui_win_scroll_at", 0, "piiii", all) }
        if str.eq(method, "type_into") { return emit_rt_call("@grace_nui_win_type_into", 1, "ppp", all) }
        if str.eq(method, "submit_id") { return emit_rt_call("@grace_nui_win_submit_id", 1, "pp", all) }
        if str.eq(method, "send_webview_msg") { return emit_rt_call("@grace_nui_win_send_webview_msg", 1, "ppp", all) }
        if str.eq(method, "press_key") { return emit_rt_call("@grace_nui_win_press_key", 0, "ppi", all) }
        if str.eq(method, "box_x") { return emit_rt_call("@grace_nui_win_box_x", 1, "pp", all) }
        if str.eq(method, "box_y") { return emit_rt_call("@grace_nui_win_box_y", 1, "pp", all) }
        if str.eq(method, "box_w") { return emit_rt_call("@grace_nui_win_box_w", 1, "pp", all) }
        if str.eq(method, "box_h") { return emit_rt_call("@grace_nui_win_box_h", 1, "pp", all) }
        if str.eq(method, "node_text") { return emit_rt_call("@grace_nui_win_node_text", 2, "pp", all) }
        if str.eq(method, "node_prop") { return emit_rt_call("@grace_nui_win_node_prop", 2, "ppp", all) }
        if str.eq(method, "node_count") { return emit_rt_call("@grace_nui_win_node_count", 1, "p", all) }
        if str.eq(method, "render_count") { return emit_rt_call("@grace_nui_win_render_count", 1, "p", all) }
        if str.eq(method, "active_animations") { return emit_rt_call("@grace_nui_win_active_animations", 1, "p", all) }
        if str.eq(method, "layout_json") { return emit_rt_call("@grace_nui_win_layout_json", 2, "p", all) }
    } else if rk == LK_UI_SIGNAL {
        if str.eq(method, "get") || str.eq(method, "get_f64") { return emit_rt_call("@grace_nui_sig_get", 1, "p", all) }
        if str.eq(method, "get_bool") { return emit_rt_call("@grace_nui_sig_get_bool", 1, "p", all) }
        if str.eq(method, "set") || str.eq(method, "set_f64") || str.eq(method, "set_bool") {
            return emit_rt_call("@grace_nui_sig_set", 0, "pi", all)
        }
        if str.eq(method, "add") { return emit_rt_call("@grace_nui_sig_add", 1, "pi", all) }
        if str.eq(method, "toggle") { return emit_rt_call("@grace_nui_sig_toggle", 1, "p", all) }
        if str.eq(method, "peek") { return emit_rt_call("@grace_nui_sig_peek", 1, "p", all) }
        if str.eq(method, "on_change") { return emit_rt_call("@grace_nui_sig_on_change", 0, "pi", all) }
    } else if rk == LK_UI_STR_SIGNAL {
        if str.eq(method, "get") { return emit_rt_call("@grace_nui_strsig_get", 2, "p", all) }
        if str.eq(method, "set") { return emit_rt_call("@grace_nui_strsig_set", 0, "pp", all) }
        if str.eq(method, "peek") { return emit_rt_call("@grace_nui_strsig_peek", 2, "p", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_nui_strsig_len", 1, "p", all) }
        if str.eq(method, "on_change") { return emit_rt_call("@grace_nui_strsig_on_change", 0, "pi", all) }
    } else if rk == LK_UI_CANVAS {
        if str.eq(method, "width") { return emit_rt_call("@grace_nui_canvas_width", 1, "p", all) }
        if str.eq(method, "height") { return emit_rt_call("@grace_nui_canvas_height", 1, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_nui_canvas_clear", 0, "pi", all) }
        if str.eq(method, "fill_rect") { return emit_rt_call("@grace_nui_canvas_fill_rect", 0, "piiiii", all) }
        if str.eq(method, "stroke_rect") { return emit_rt_call("@grace_nui_canvas_stroke_rect", 0, "piiiiii", all) }
        if str.eq(method, "fill_rounded_rect") { return emit_rt_call("@grace_nui_canvas_fill_rrect", 0, "piiiiii", all) }
        if str.eq(method, "stroke_rounded_rect") { return emit_rt_call("@grace_nui_canvas_stroke_rrect", 0, "piiiiiii", all) }
        if str.eq(method, "fill_circle") { return emit_rt_call("@grace_nui_canvas_fill_circle", 0, "piiii", all) }
        if str.eq(method, "stroke_circle") { return emit_rt_call("@grace_nui_canvas_stroke_circle", 0, "piiiii", all) }
        if str.eq(method, "line") { return emit_rt_call("@grace_nui_canvas_line", 0, "piiiiii", all) }
        if str.eq(method, "fill_gradient_rect") { return emit_rt_call("@grace_nui_canvas_fill_grad_rect", 0, "piiiiiiii", all) }
        if str.eq(method, "fill_text") { return emit_rt_call("@grace_nui_canvas_fill_text", 0, "piipii", all) }
        if str.eq(method, "begin_path") { return emit_rt_call("@grace_nui_canvas_begin_path", 0, "p", all) }
        if str.eq(method, "move_to") { return emit_rt_call("@grace_nui_canvas_move_to", 0, "pii", all) }
        if str.eq(method, "line_to") { return emit_rt_call("@grace_nui_canvas_line_to", 0, "pii", all) }
        if str.eq(method, "close_path") { return emit_rt_call("@grace_nui_canvas_close_path", 0, "p", all) }
        if str.eq(method, "fill_path") { return emit_rt_call("@grace_nui_canvas_fill_path", 0, "pi", all) }
        if str.eq(method, "stroke_path") { return emit_rt_call("@grace_nui_canvas_stroke_path", 0, "pii", all) }
        if str.eq(method, "save") { return emit_rt_call("@grace_nui_canvas_save", 0, "p", all) }
        if str.eq(method, "restore") { return emit_rt_call("@grace_nui_canvas_restore", 0, "p", all) }
        if str.eq(method, "translate") { return emit_rt_call("@grace_nui_canvas_translate", 0, "pii", all) }
        if str.eq(method, "scale") { return emit_rt_call("@grace_nui_canvas_scale", 0, "pii", all) }
        if str.eq(method, "rotate") { return emit_rt_call("@grace_nui_canvas_rotate", 0, "pi", all) }
    } else if rk == LK_UI_EVENT {
        if str.eq(method, "kind") { return emit_rt_call("@grace_nui_ev_kind", 2, "p", all) }
        if str.eq(method, "target_id") { return emit_rt_call("@grace_nui_ev_target_id", 2, "p", all) }
        if str.eq(method, "key") { return emit_rt_call("@grace_nui_ev_key", 2, "p", all) }
        if str.eq(method, "text") { return emit_rt_call("@grace_nui_ev_text", 2, "p", all) }
        if str.eq(method, "x") { return emit_rt_call("@grace_nui_ev_x", 1, "p", all) }
        if str.eq(method, "y") { return emit_rt_call("@grace_nui_ev_y", 1, "p", all) }
        if str.eq(method, "dx") { return emit_rt_call("@grace_nui_ev_dx", 1, "p", all) }
        if str.eq(method, "dy") { return emit_rt_call("@grace_nui_ev_dy", 1, "p", all) }
        if str.eq(method, "mods") { return emit_rt_call("@grace_nui_ev_mods", 1, "p", all) }
        if str.eq(method, "ctrl") { return emit_rt_call("@grace_nui_ev_ctrl", 1, "p", all) }
        if str.eq(method, "shift") { return emit_rt_call("@grace_nui_ev_shift", 1, "p", all) }
        if str.eq(method, "alt") { return emit_rt_call("@grace_nui_ev_alt", 1, "p", all) }
        if str.eq(method, "meta") { return emit_rt_call("@grace_nui_ev_meta", 1, "p", all) }
    } else if rk == LK_UI_COLOR {
        if str.eq(method, "alpha") { return emit_rt_call("@grace_nui_color_alpha", 1, "ii", all) }
    } else if rk == LK_UI_STYLE {
        if str.eq(method, "merge") { return emit_rt_call("@grace_nui_style_merge", 2, "pp", all) }
        if str.eq(method, "w") { return emit_rt_call("@grace_nui_style_w", 2, "pi", all) }
        if str.eq(method, "h") { return emit_rt_call("@grace_nui_style_h", 2, "pi", all) }
        if str.eq(method, "size") { return emit_rt_call("@grace_nui_style_size", 2, "pii", all) }
        if str.eq(method, "w_pct") { return emit_rt_call("@grace_nui_style_w_pct", 2, "pi", all) }
        if str.eq(method, "h_pct") { return emit_rt_call("@grace_nui_style_h_pct", 2, "pi", all) }
        if str.eq(method, "w_full") { return emit_rt_call("@grace_nui_style_w_full", 2, "p", all) }
        if str.eq(method, "h_full") { return emit_rt_call("@grace_nui_style_h_full", 2, "p", all) }
        if str.eq(method, "fill") { return emit_rt_call("@grace_nui_style_fill", 2, "p", all) }
        if str.eq(method, "min_w") { return emit_rt_call("@grace_nui_style_min_w", 2, "pi", all) }
        if str.eq(method, "max_w") { return emit_rt_call("@grace_nui_style_max_w", 2, "pi", all) }
        if str.eq(method, "min_h") { return emit_rt_call("@grace_nui_style_min_h", 2, "pi", all) }
        if str.eq(method, "max_h") { return emit_rt_call("@grace_nui_style_max_h", 2, "pi", all) }
        if str.eq(method, "p") { return emit_rt_call("@grace_nui_style_p", 2, "pi", all) }
        if str.eq(method, "px") { return emit_rt_call("@grace_nui_style_px", 2, "pi", all) }
        if str.eq(method, "py") { return emit_rt_call("@grace_nui_style_py", 2, "pi", all) }
        if str.eq(method, "pt") { return emit_rt_call("@grace_nui_style_pt", 2, "pi", all) }
        if str.eq(method, "pr") { return emit_rt_call("@grace_nui_style_pr", 2, "pi", all) }
        if str.eq(method, "pb") { return emit_rt_call("@grace_nui_style_pb", 2, "pi", all) }
        if str.eq(method, "pl") { return emit_rt_call("@grace_nui_style_pl", 2, "pi", all) }
        if str.eq(method, "m") { return emit_rt_call("@grace_nui_style_m", 2, "pi", all) }
        if str.eq(method, "mx") { return emit_rt_call("@grace_nui_style_mx", 2, "pi", all) }
        if str.eq(method, "my") { return emit_rt_call("@grace_nui_style_my", 2, "pi", all) }
        if str.eq(method, "mt") { return emit_rt_call("@grace_nui_style_mt", 2, "pi", all) }
        if str.eq(method, "mr") { return emit_rt_call("@grace_nui_style_mr", 2, "pi", all) }
        if str.eq(method, "mb") { return emit_rt_call("@grace_nui_style_mb", 2, "pi", all) }
        if str.eq(method, "ml") { return emit_rt_call("@grace_nui_style_ml", 2, "pi", all) }
        if str.eq(method, "gap") { return emit_rt_call("@grace_nui_style_gap", 2, "pi", all) }
        if str.eq(method, "gap_xy") { return emit_rt_call("@grace_nui_style_gap_xy", 2, "pii", all) }
        if str.eq(method, "flex") { return emit_rt_call("@grace_nui_style_flex", 2, "pi", all) }
        if str.eq(method, "grow") { return emit_rt_call("@grace_nui_style_grow", 2, "pi", all) }
        if str.eq(method, "shrink") { return emit_rt_call("@grace_nui_style_shrink", 2, "pi", all) }
        if str.eq(method, "col") { all.push("0"); return emit_rt_call("@grace_nui_style_dir", 2, "pi", all) }
        if str.eq(method, "row") { all.push("1"); return emit_rt_call("@grace_nui_style_dir", 2, "pi", all) }
        if str.eq(method, "wrap") { return emit_rt_call("@grace_nui_style_wrap", 2, "p", all) }
        if str.eq(method, "justify") { return emit_rt_call("@grace_nui_style_justify", 2, "pp", all) }
        if str.eq(method, "items") { return emit_rt_call("@grace_nui_style_items", 2, "pp", all) }
        if str.eq(method, "align_self") { return emit_rt_call("@grace_nui_style_align_self", 2, "pp", all) }
        if str.eq(method, "center") { return emit_rt_call("@grace_nui_style_center", 2, "p", all) }
        if str.eq(method, "relative") { all.push("0"); return emit_rt_call("@grace_nui_style_pos", 2, "pi", all) }
        if str.eq(method, "absolute") { all.push("1"); return emit_rt_call("@grace_nui_style_pos", 2, "pi", all) }
        if str.eq(method, "top") { return emit_rt_call("@grace_nui_style_top", 2, "pi", all) }
        if str.eq(method, "right") { return emit_rt_call("@grace_nui_style_right", 2, "pi", all) }
        if str.eq(method, "bottom") { return emit_rt_call("@grace_nui_style_bottom", 2, "pi", all) }
        if str.eq(method, "left") { return emit_rt_call("@grace_nui_style_left", 2, "pi", all) }
        if str.eq(method, "inset") { return emit_rt_call("@grace_nui_style_inset", 2, "pi", all) }
        if str.eq(method, "z_index") { return emit_rt_call("@grace_nui_style_z_index", 2, "pi", all) }
        if str.eq(method, "hidden") { return emit_rt_call("@grace_nui_style_hidden", 2, "pi", all) }
        if str.eq(method, "overflow_hidden") { all.push("1"); return emit_rt_call("@grace_nui_style_overflow", 2, "pi", all) }
        if str.eq(method, "overflow_scroll") { all.push("2"); return emit_rt_call("@grace_nui_style_overflow", 2, "pi", all) }
        if str.eq(method, "cursor_pointer") { return emit_rt_call("@grace_nui_style_cursor_pointer", 2, "p", all) }
        if str.eq(method, "pointer_none") { return emit_rt_call("@grace_nui_style_pointer_none", 2, "p", all) }
        if str.eq(method, "bg") { return emit_rt_call("@grace_nui_style_bg", 2, "pi", all) }
        if str.eq(method, "bg_gradient") { return emit_rt_call("@grace_nui_style_bg_gradient", 2, "piii", all) }
        if str.eq(method, "color") { return emit_rt_call("@grace_nui_style_color", 2, "pi", all) }
        if str.eq(method, "radius") { return emit_rt_call("@grace_nui_style_radius", 2, "pi", all) }
        if str.eq(method, "radius_full") { return emit_rt_call("@grace_nui_style_radius_full", 2, "p", all) }
        if str.eq(method, "border") { return emit_rt_call("@grace_nui_style_border", 2, "pii", all) }
        if str.eq(method, "border_t") {
            var a = StrVec.with_capacity(4); a.push(rv); a.push("0"); a.push(av.get(0)); a.push(av.get(1))
            return emit_rt_call("@grace_nui_style_border_side", 2, "piii", a)
        }
        if str.eq(method, "border_r") {
            var a = StrVec.with_capacity(4); a.push(rv); a.push("1"); a.push(av.get(0)); a.push(av.get(1))
            return emit_rt_call("@grace_nui_style_border_side", 2, "piii", a)
        }
        if str.eq(method, "border_b") {
            var a = StrVec.with_capacity(4); a.push(rv); a.push("2"); a.push(av.get(0)); a.push(av.get(1))
            return emit_rt_call("@grace_nui_style_border_side", 2, "piii", a)
        }
        if str.eq(method, "border_l") {
            var a = StrVec.with_capacity(4); a.push(rv); a.push("3"); a.push(av.get(0)); a.push(av.get(1))
            return emit_rt_call("@grace_nui_style_border_side", 2, "piii", a)
        }
        if str.eq(method, "border_color") { return emit_rt_call("@grace_nui_style_border_color", 2, "pi", all) }
        if str.eq(method, "shadow") { return emit_rt_call("@grace_nui_style_shadow", 2, "piiii", all) }
        if str.eq(method, "shadow_none") { all.push("0"); return emit_rt_call("@grace_nui_style_shadow_preset", 2, "pi", all) }
        if str.eq(method, "shadow_sm") { all.push("1"); return emit_rt_call("@grace_nui_style_shadow_preset", 2, "pi", all) }
        if str.eq(method, "shadow_md") { all.push("2"); return emit_rt_call("@grace_nui_style_shadow_preset", 2, "pi", all) }
        if str.eq(method, "shadow_lg") { all.push("3"); return emit_rt_call("@grace_nui_style_shadow_preset", 2, "pi", all) }
        if str.eq(method, "font_size") { return emit_rt_call("@grace_nui_style_font_size", 2, "pi", all) }
        if str.eq(method, "font_weight") { return emit_rt_call("@grace_nui_style_font_weight", 2, "pi", all) }
        if str.eq(method, "bold") { all.push("700"); return emit_rt_call("@grace_nui_style_font_weight", 2, "pi", all) }
        if str.eq(method, "semibold") { all.push("600"); return emit_rt_call("@grace_nui_style_font_weight", 2, "pi", all) }
        if str.eq(method, "medium") { all.push("500"); return emit_rt_call("@grace_nui_style_font_weight", 2, "pi", all) }
        if str.eq(method, "mono") { all.push("1"); return emit_rt_call("@grace_nui_style_font_mono", 2, "pi", all) }
        if str.eq(method, "sans") { all.push("0"); return emit_rt_call("@grace_nui_style_font_mono", 2, "pi", all) }
        if str.eq(method, "text_align") { return emit_rt_call("@grace_nui_style_text_align", 2, "pp", all) }
        if str.eq(method, "truncate") { return emit_rt_call("@grace_nui_style_truncate", 2, "p", all) }
        if str.eq(method, "opacity") { return emit_rt_call("@grace_nui_style_opacity", 2, "pi", all) }
        if str.eq(method, "scale") { return emit_rt_call("@grace_nui_style_scale", 2, "pi", all) }
        if str.eq(method, "translate") { return emit_rt_call("@grace_nui_style_translate", 2, "pii", all) }
        if str.eq(method, "rotate") { return emit_rt_call("@grace_nui_style_rotate", 2, "pi", all) }
        if str.eq(method, "transition") { return emit_rt_call("@grace_nui_style_transition", 2, "pi", all) }
        if str.eq(method, "spring") { return emit_rt_call("@grace_nui_style_spring", 2, "pii", all) }
        if str.eq(method, "hover") {
            var a = StrVec.with_capacity(3); a.push(rv); a.push("0"); a.push(av.get(0))
            return emit_rt_call("@grace_nui_style_state", 2, "pip", a)
        }
        if str.eq(method, "active") {
            var a = StrVec.with_capacity(3); a.push(rv); a.push("1"); a.push(av.get(0))
            return emit_rt_call("@grace_nui_style_state", 2, "pip", a)
        }
        if str.eq(method, "focus") {
            var a = StrVec.with_capacity(3); a.push(rv); a.push("2"); a.push(av.get(0))
            return emit_rt_call("@grace_nui_style_state", 2, "pip", a)
        }
        if str.eq(method, "dark") {
            var a = StrVec.with_capacity(3); a.push(rv); a.push("3"); a.push(av.get(0))
            return emit_rt_call("@grace_nui_style_state", 2, "pip", a)
        }
        if str.eq(method, "light") {
            var a = StrVec.with_capacity(3); a.push(rv); a.push("4"); a.push(av.get(0))
            return emit_rt_call("@grace_nui_style_state", 2, "pip", a)
        }
    } else if rk == LK_HTTP {
        if str.eq(method, "route") { return emit_rt_call("@grace_http_route", 0, "pppi", all) }
        if str.eq(method, "get") || str.eq(method, "post") || str.eq(method, "put") ||
            str.eq(method, "patch") || str.eq(method, "delete") || str.eq(method, "any")
        {
            var verb: str = "*"
            if str.eq(method, "get") { verb = "GET" }
            else if str.eq(method, "post") { verb = "POST" }
            else if str.eq(method, "put") { verb = "PUT" }
            else if str.eq(method, "patch") { verb = "PATCH" }
            else if str.eq(method, "delete") { verb = "DELETE" }
            let vsym = intern_cstr(verb)
            let vreg = next_tmp()
            ir_s("  "); ir_s(vreg); ir_s(" = ptrtoint ptr "); ir_s(vsym); ir_ln(" to i64")
            var rargs = StrVec.with_capacity(4)
            rargs.push(rv)
            rargs.push(vreg)
            rargs.push(av.get(0))
            rargs.push(av.get(1))
            return emit_rt_call("@grace_http_route", 0, "pppi", rargs)
        }
        if str.eq(method, "get_html") { return emit_rt_call("@grace_http_get_html", 0, "ppp", all) }
        if str.eq(method, "get_json") { return emit_rt_call("@grace_http_get_json", 0, "ppp", all) }
        if str.eq(method, "get_text") { return emit_rt_call("@grace_http_get_text", 0, "ppp", all) }
        if str.eq(method, "static_dir") { return emit_rt_call("@grace_http_static_dir", 0, "pp", all) }
        if str.eq(method, "cors") { return emit_rt_call("@grace_http_cors", 0, "pp", all) }
        if str.eq(method, "logger") { return emit_rt_call("@grace_http_logger", 0, "pi", all) }
        if str.eq(method, "listen_host") { return emit_rt_call("@grace_http_listen_host", 1, "ppi", all) }
        if str.eq(method, "listen") { return emit_rt_call("@grace_http_listen", 1, "pi", all) }
        if str.eq(method, "start_bg") { return emit_rt_call("@grace_http_start_bg", 1, "pi", all) }
        if str.eq(method, "bound_port") { return emit_rt_call("@grace_http_bound_port", 1, "p", all) }
        if str.eq(method, "stop") { return emit_rt_call("@grace_http_stop", 0, "p", all) }
    } else if rk == LK_HTTP_REQ {
        if str.eq(method, "method") { return emit_rt_call("@grace_http_req_method", 2, "p", all) }
        if str.eq(method, "path") { return emit_rt_call("@grace_http_req_path", 2, "p", all) }
        if str.eq(method, "raw_query") { return emit_rt_call("@grace_http_req_raw_query", 2, "p", all) }
        if str.eq(method, "body") { return emit_rt_call("@grace_http_req_body", 2, "p", all) }
        if str.eq(method, "remote_addr") { return emit_rt_call("@grace_http_req_remote_addr", 2, "p", all) }
        if str.eq(method, "param") { return emit_rt_call("@grace_http_req_param", 2, "pp", all) }
        if str.eq(method, "query") { return emit_rt_call("@grace_http_req_query", 2, "pp", all) }
        if str.eq(method, "query_or") { return emit_rt_call("@grace_http_req_query_or", 2, "ppp", all) }
        if str.eq(method, "query_i64") { return emit_rt_call("@grace_http_req_query_i64", 1, "ppi", all) }
        if str.eq(method, "header") { return emit_rt_call("@grace_http_req_header", 2, "pp", all) }
        if str.eq(method, "cookie") { return emit_rt_call("@grace_http_req_cookie", 2, "pp", all) }
        if str.eq(method, "json") { return emit_rt_call("@grace_http_req_json", 2, "p", all) }
    } else if rk == LK_HTTP_RESP {
        if str.eq(method, "status") { return emit_rt_call("@grace_http_resp_set_status", 2, "pi", all) }
        if str.eq(method, "header") { return emit_rt_call("@grace_http_resp_header", 2, "ppp", all) }
        if str.eq(method, "cookie") { return emit_rt_call("@grace_http_resp_cookie", 2, "ppp", all) }
    } else if rk == LK_HTTP_CLIENT_RESP {
        if str.eq(method, "status") { return emit_rt_call("@grace_http_cresp_status", 1, "p", all) }
        if str.eq(method, "ok") { return emit_rt_call("@grace_http_cresp_ok", 1, "p", all) }
        if str.eq(method, "body") { return emit_rt_call("@grace_http_cresp_body", 2, "p", all) }
        if str.eq(method, "header") { return emit_rt_call("@grace_http_cresp_header", 2, "pp", all) }
        if str.eq(method, "json") { return emit_rt_call("@grace_http_cresp_json", 2, "p", all) }
    } else if rk == LK_JSON {
        if str.eq(method, "is_valid") { return emit_rt_call("@grace_json_is_valid", 1, "p", all) }
        if str.eq(method, "root_kind") { return emit_rt_call("@grace_json_root_kind", 1, "p", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_json_len", 1, "p", all) }
        if str.eq(method, "count_nodes") { return emit_rt_call("@grace_json_count_nodes", 1, "p", all) }
        if str.eq(method, "get_i64") { return emit_rt_call("@grace_json_get_i64", 1, "pp", all) }
        if str.eq(method, "get_bool") { return emit_rt_call("@grace_json_get_bool", 1, "pp", all) }
        if str.eq(method, "get_str") { return emit_rt_call("@grace_json_get_str", 2, "pp", all) }
        if str.eq(method, "has_key") { return emit_rt_call("@grace_json_has_key", 1, "pp", all) }
        if str.eq(method, "get_path") { return emit_rt_call("@grace_json_get_path", 2, "pp", all) }
        if str.eq(method, "get_path_i64") { return emit_rt_call("@grace_json_get_path_i64", 1, "pp", all) }
        if str.eq(method, "at_i64") { return emit_rt_call("@grace_json_at_i64", 1, "pi", all) }
        if str.eq(method, "at_str") { return emit_rt_call("@grace_json_at_str", 2, "pi", all) }
    } else if rk == LK_JSON_BUILDER {
        if str.eq(method, "begin_obj") { return emit_rt_call("@grace_jb_begin_obj", 0, "p", all) }
        if str.eq(method, "end_obj") { return emit_rt_call("@grace_jb_end_obj", 0, "p", all) }
        if str.eq(method, "begin_arr") { return emit_rt_call("@grace_jb_begin_arr", 0, "p", all) }
        if str.eq(method, "end_arr") { return emit_rt_call("@grace_jb_end_arr", 0, "p", all) }
        if str.eq(method, "key") { return emit_rt_call("@grace_jb_key", 0, "pp", all) }
        if str.eq(method, "kv_str") { return emit_rt_call("@grace_jb_kv_str", 0, "ppp", all) }
        if str.eq(method, "kv_i64") { return emit_rt_call("@grace_jb_kv_i64", 0, "ppi", all) }
        if str.eq(method, "kv_f64") { return emit_rt_call("@grace_jb_kv_f64", 0, "ppi", all) }
        if str.eq(method, "kv_bool") { return emit_rt_call("@grace_jb_kv_bool", 0, "ppi", all) }
        if str.eq(method, "kv_null") { return emit_rt_call("@grace_jb_kv_null", 0, "pp", all) }
        if str.eq(method, "kv_raw") { return emit_rt_call("@grace_jb_kv_raw", 0, "ppp", all) }
        if str.eq(method, "push_str") { return emit_rt_call("@grace_jb_push_str", 0, "pp", all) }
        if str.eq(method, "push_i64") { return emit_rt_call("@grace_jb_push_i64", 0, "pi", all) }
        if str.eq(method, "push_f64") { return emit_rt_call("@grace_jb_push_f64", 0, "pi", all) }
        if str.eq(method, "push_bool") { return emit_rt_call("@grace_jb_push_bool", 0, "pi", all) }
        if str.eq(method, "push_null") { return emit_rt_call("@grace_jb_push_null", 0, "p", all) }
        if str.eq(method, "push_raw") { return emit_rt_call("@grace_jb_push_raw", 0, "pp", all) }
        if str.eq(method, "finish") { return emit_rt_call("@grace_jb_finish", 2, "p", all) }
    } else if rk == LK_TOML {
        if str.eq(method, "is_valid") { return emit_rt_call("@grace_toml_is_valid", 1, "p", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_toml_len", 1, "p", all) }
        if str.eq(method, "count_nodes") { return emit_rt_call("@grace_toml_count_nodes", 1, "p", all) }
        if str.eq(method, "has_key") { return emit_rt_call("@grace_toml_has_key", 1, "pp", all) }
        if str.eq(method, "get_str") { return emit_rt_call("@grace_toml_get_str", 2, "pp", all) }
        if str.eq(method, "get_i64") { return emit_rt_call("@grace_toml_get_i64", 1, "pp", all) }
        if str.eq(method, "get_f64") { return emit_rt_call("@grace_toml_get_f64", 1, "pp", all) }
        if str.eq(method, "get_bool") { return emit_rt_call("@grace_toml_get_bool", 1, "pp", all) }
        if str.eq(method, "has_path") { return emit_rt_call("@grace_toml_has_path", 1, "pp", all) }
        if str.eq(method, "get_path") { return emit_rt_call("@grace_toml_get_path", 2, "pp", all) }
        if str.eq(method, "get_path_i64") { return emit_rt_call("@grace_toml_get_path_i64", 1, "pp", all) }
        if str.eq(method, "get_path_f64") { return emit_rt_call("@grace_toml_get_path_f64", 1, "pp", all) }
        if str.eq(method, "get_path_bool") { return emit_rt_call("@grace_toml_get_path_bool", 1, "pp", all) }
        if str.eq(method, "path_len") { return emit_rt_call("@grace_toml_path_len", 1, "pp", all) }
        if str.eq(method, "path_kind") { return emit_rt_call("@grace_toml_path_kind", 1, "pp", all) }
        if str.eq(method, "keys") { return emit_rt_call("@grace_toml_keys", 2, "p", all) }
        if str.eq(method, "to_json") { return emit_rt_call("@grace_toml_to_json", 2, "p", all) }
    } else if rk == LK_TOML_BUILDER {
        if str.eq(method, "table") { return emit_rt_call("@grace_tb_table", 0, "pp", all) }
        if str.eq(method, "array_table") { return emit_rt_call("@grace_tb_array_table", 0, "pp", all) }
        if str.eq(method, "kv_str") { return emit_rt_call("@grace_tb_kv_str", 0, "ppp", all) }
        if str.eq(method, "kv_i64") { return emit_rt_call("@grace_tb_kv_i64", 0, "ppi", all) }
        if str.eq(method, "kv_f64") { return emit_rt_call("@grace_tb_kv_f64", 0, "ppi", all) }
        if str.eq(method, "kv_bool") { return emit_rt_call("@grace_tb_kv_bool", 0, "ppi", all) }
        if str.eq(method, "kv_i64_array") { return emit_rt_call("@grace_tb_kv_i64_array", 0, "ppp", all) }
        if str.eq(method, "kv_str_array") { return emit_rt_call("@grace_tb_kv_str_array", 0, "ppp", all) }
        if str.eq(method, "comment") { return emit_rt_call("@grace_tb_comment", 0, "pp", all) }
        if str.eq(method, "blank") { return emit_rt_call("@grace_tb_blank", 0, "p", all) }
        if str.eq(method, "finish") { return emit_rt_call("@grace_tb_finish", 2, "p", all) }
    } else if rk == LK_YAML {
        if str.eq(method, "is_valid") { return emit_rt_call("@grace_yaml_is_valid", 1, "p", all) }
        if str.eq(method, "root_kind") { return emit_rt_call("@grace_yaml_root_kind", 1, "p", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_yaml_len", 1, "p", all) }
        if str.eq(method, "count_nodes") { return emit_rt_call("@grace_yaml_count_nodes", 1, "p", all) }
        if str.eq(method, "has_key") { return emit_rt_call("@grace_yaml_has_key", 1, "pp", all) }
        if str.eq(method, "get_str") { return emit_rt_call("@grace_yaml_get_str", 2, "pp", all) }
        if str.eq(method, "get_i64") { return emit_rt_call("@grace_yaml_get_i64", 1, "pp", all) }
        if str.eq(method, "get_f64") { return emit_rt_call("@grace_yaml_get_f64", 1, "pp", all) }
        if str.eq(method, "get_bool") { return emit_rt_call("@grace_yaml_get_bool", 1, "pp", all) }
        if str.eq(method, "has_path") { return emit_rt_call("@grace_yaml_has_path", 1, "pp", all) }
        if str.eq(method, "get_path") { return emit_rt_call("@grace_yaml_get_path", 2, "pp", all) }
        if str.eq(method, "get_path_i64") { return emit_rt_call("@grace_yaml_get_path_i64", 1, "pp", all) }
        if str.eq(method, "get_path_f64") { return emit_rt_call("@grace_yaml_get_path_f64", 1, "pp", all) }
        if str.eq(method, "get_path_bool") { return emit_rt_call("@grace_yaml_get_path_bool", 1, "pp", all) }
        if str.eq(method, "path_len") { return emit_rt_call("@grace_yaml_path_len", 1, "pp", all) }
        if str.eq(method, "path_kind") { return emit_rt_call("@grace_yaml_path_kind", 1, "pp", all) }
        if str.eq(method, "at_i64") { return emit_rt_call("@grace_yaml_at_i64", 1, "pi", all) }
        if str.eq(method, "at_str") { return emit_rt_call("@grace_yaml_at_str", 2, "pi", all) }
        if str.eq(method, "keys") { return emit_rt_call("@grace_yaml_keys", 2, "p", all) }
        if str.eq(method, "to_json") { return emit_rt_call("@grace_yaml_to_json", 2, "p", all) }
    } else if rk == LK_YAML_BUILDER {
        if str.eq(method, "begin_map") { return emit_rt_call("@grace_yb_begin_map", 0, "pp", all) }
        if str.eq(method, "end_map") { return emit_rt_call("@grace_yb_end_map", 0, "p", all) }
        if str.eq(method, "begin_seq") { return emit_rt_call("@grace_yb_begin_seq", 0, "pp", all) }
        if str.eq(method, "end_seq") { return emit_rt_call("@grace_yb_end_seq", 0, "p", all) }
        if str.eq(method, "kv_str") { return emit_rt_call("@grace_yb_kv_str", 0, "ppp", all) }
        if str.eq(method, "kv_i64") { return emit_rt_call("@grace_yb_kv_i64", 0, "ppi", all) }
        if str.eq(method, "kv_f64") { return emit_rt_call("@grace_yb_kv_f64", 0, "ppi", all) }
        if str.eq(method, "kv_bool") { return emit_rt_call("@grace_yb_kv_bool", 0, "ppi", all) }
        if str.eq(method, "kv_null") { return emit_rt_call("@grace_yb_kv_null", 0, "pp", all) }
        if str.eq(method, "item_str") { return emit_rt_call("@grace_yb_item_str", 0, "pp", all) }
        if str.eq(method, "item_i64") { return emit_rt_call("@grace_yb_item_i64", 0, "pi", all) }
        if str.eq(method, "item_bool") { return emit_rt_call("@grace_yb_item_bool", 0, "pi", all) }
        if str.eq(method, "comment") { return emit_rt_call("@grace_yb_comment", 0, "pp", all) }
        if str.eq(method, "finish") { return emit_rt_call("@grace_yb_finish", 2, "p", all) }
    } else if rk == LK_DICT {
        if str.eq(method, "set") { return emit_rt_call("@grace_dict_set", 0, "ppp", all) }
        if str.eq(method, "get") { return emit_rt_call("@grace_dict_get", 2, "pp", all) }
        if str.eq(method, "get_or") { return emit_rt_call("@grace_dict_get_or", 2, "ppp", all) }
        if str.eq(method, "contains") { return emit_rt_call("@grace_dict_contains", 1, "pp", all) }
        if str.eq(method, "remove") { return emit_rt_call("@grace_dict_remove", 1, "pp", all) }
        if str.eq(method, "len") { return emit_rt_call("@grace_dict_len", 1, "p", all) }
        if str.eq(method, "is_empty") {
            let l = emit_rt_call("@grace_dict_len", 1, "p", all)
            let z = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(z); ir_s(" = icmp eq i64 "); ir_s(l); ir_ln(", 0")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(z); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "keys") { return emit_rt_call("@grace_dict_keys", 2, "p", all) }
        if str.eq(method, "clear") { return emit_rt_call("@grace_dict_clear", 0, "p", all) }
    } else if rk == LK_REGEX {
        if str.eq(method, "is_valid") { return emit_rt_call("@grace_regex_is_valid", 1, "p", all) }
        if str.eq(method, "is_match") { return emit_rt_call("@grace_regex_is_match", 1, "pp", all) }
        if str.eq(method, "find") { return emit_rt_call("@grace_regex_find", 2, "pp", all) }
        if str.eq(method, "find_start") { return emit_rt_call("@grace_regex_find_start", 1, "pp", all) }
        if str.eq(method, "find_end") { return emit_rt_call("@grace_regex_find_end", 1, "pp", all) }
        if str.eq(method, "group") { return emit_rt_call("@grace_regex_group", 2, "ppi", all) }
        if str.eq(method, "find_all") { return emit_rt_call("@grace_regex_find_all", 2, "pp", all) }
        if str.eq(method, "replace_all") { return emit_rt_call("@grace_regex_replace_all", 2, "ppp", all) }
    } else if rk == LK_CLI {
        if str.eq(method, "flag") { return emit_rt_call("@grace_cli_flag", 0, "pppp", all) }
        if str.eq(method, "opt") { return emit_rt_call("@grace_cli_opt", 0, "ppppp", all) }
        if str.eq(method, "parse") { return emit_rt_call("@grace_cli_parse", 1, "p", all) }
        if str.eq(method, "parse_args") { return emit_rt_call("@grace_cli_parse_args", 1, "pp", all) }
        if str.eq(method, "has") { return emit_rt_call("@grace_cli_has", 1, "pp", all) }
        if str.eq(method, "get") { return emit_rt_call("@grace_cli_get", 2, "pp", all) }
        if str.eq(method, "get_i64") { return emit_rt_call("@grace_cli_get_i64", 1, "ppi", all) }
        if str.eq(method, "pos_count") { return emit_rt_call("@grace_cli_pos_count", 1, "p", all) }
        if str.eq(method, "pos") { return emit_rt_call("@grace_cli_pos", 2, "pi", all) }
        if str.eq(method, "subcommand") { return emit_rt_call("@grace_cli_subcommand", 2, "p", all) }
        if str.eq(method, "wants_help") { return emit_rt_call("@grace_cli_wants_help", 1, "p", all) }
        if str.eq(method, "wants_version") { return emit_rt_call("@grace_cli_wants_version", 1, "p", all) }
        if str.eq(method, "help_text") { return emit_rt_call("@grace_cli_help_text", 2, "p", all) }
    } else if lk_is_str(rk) {
        if str.eq(method, "len") { return emit_rt_call("@grace_str_len", 1, "p", all) }
        if str.eq(method, "is_empty") {
            let l = emit_rt_call("@grace_str_len", 1, "p", all)
            let z = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(z); ir_s(" = icmp eq i64 "); ir_s(l); ir_ln(", 0")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(z); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "starts_with") { return emit_rt_call("@grace_str_starts_with", 1, "pp", all) }
        if str.eq(method, "ends_with") { return emit_rt_call("@grace_str_ends_with", 1, "pp", all) }
        if str.eq(method, "contains") {
            let idx = emit_rt_call("@grace_str_find", 1, "pp", all)
            let ge = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(ge); ir_s(" = icmp sge i64 "); ir_s(idx); ir_ln(", 0")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(ge); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "find") { return emit_rt_call("@grace_str_find", 1, "pp", all) }
        if str.eq(method, "rfind") { return emit_rt_call("@grace_str_rfind", 1, "pp", all) }
        if str.eq(method, "trim") { return emit_rt_call("@grace_str_trim", 2, "p", all) }
        if str.eq(method, "split") { return emit_rt_call("@grace_str_split", 2, "pp", all) }
        if str.eq(method, "lines") { return emit_rt_call("@grace_str_lines", 2, "p", all) }
        if str.eq(method, "replace") { return emit_rt_call("@grace_str_replace_all", 2, "ppp", all) }
        if str.eq(method, "to_lower") || str.eq(method, "to_ascii_lower") { return emit_rt_call("@grace_str_to_ascii_lower", 2, "p", all) }
        if str.eq(method, "to_upper") || str.eq(method, "to_ascii_upper") { return emit_rt_call("@grace_str_to_ascii_upper", 2, "p", all) }
        if str.eq(method, "slice") { return emit_rt_call("@grace_str_slice", 2, "pii", all) }
        if str.eq(method, "strip_prefix") { return emit_rt_call("@grace_str_strip_prefix", 2, "pp", all) }
        if str.eq(method, "strip_suffix") { return emit_rt_call("@grace_str_strip_suffix", 2, "pp", all) }
        if str.eq(method, "repeat") { return emit_rt_call("@grace_str_repeat", 2, "pi", all) }
        if str.eq(method, "byte_at") { return emit_inline_str_byte_at(rv, av.get(0), false) }
        if str.eq(method, "parse_i64") || str.eq(method, "parse_i64_or") {
            if av.len() == 0 {
                var a2 = StrVec.with_capacity(2)
                a2.push(rv)
                a2.push("0")
                return emit_rt_call("@grace_str_parse_i64_or", 1, "pi", a2)
            }
            return emit_rt_call("@grace_str_parse_i64_or", 1, "pi", all)
        }
        if str.eq(method, "parse_f64") || str.eq(method, "parse_f64_or") {
            if av.len() == 0 {
                var a2 = StrVec.with_capacity(2)
                a2.push(rv)
                a2.push("0")
                return emit_rt_call("@grace_str_parse_f64_or", 1, "pi", a2)
            }
            return emit_rt_call("@grace_str_parse_f64_or", 1, "pi", all)
        }
    } else if rk == LK_RNG {
        if str.eq(method, "next_i64") { return emit_rt_call("@grace_rng_next_i64", 1, "p", all) }
        if str.eq(method, "range") { return emit_rt_call("@grace_rng_range", 1, "pii", all) }
        if str.eq(method, "fill_bytes") { return emit_rt_call("@grace_rng_fill_bytes", 0, "pp", all) }
    } else if rk == LK_ATOMIC {
        if str.eq(method, "load") { return emit_rt_call("@grace_atomic_load", 1, "p", all) }
        if str.eq(method, "store") { return emit_rt_call("@grace_atomic_store", 0, "pi", all) }
        if str.eq(method, "fetch_add") { return emit_rt_call("@grace_atomic_fetch_add", 1, "pi", all) }
        if str.eq(method, "fetch_sub") { return emit_rt_call("@grace_atomic_fetch_sub", 1, "pi", all) }
        if str.eq(method, "cas") { return emit_rt_call("@grace_atomic_cas", 1, "pii", all) }
    }
    ""
}


// ---------------------------------------------------------------------------
// Inline String Byte Load & Wide Unaligned Bytes Codecs
// ---------------------------------------------------------------------------
pub fn emit_inline_str_byte_at(sv: str, iv: str, nonneg_proved: bool) -> str {
    if nonneg_proved {
        let sp = to_ptr(sv)
        let ep = next_tmp()
        let b = next_tmp()
        let r = next_tmp()
        ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(sp); ir_s(", i64 "); ir_ln(iv)
        ir_s("  "); ir_s(b); ir_s(" = load i8, ptr "); ir_ln(ep)
        ir_s("  "); ir_s(r); ir_s(" = zext i8 "); ir_s(b); ir_ln(" to i64")
        return r
    }
    let is_null = next_tmp()
    let is_neg = next_tmp()
    let bad = next_tmp()
    let ok_l = next_lbl("sb.ok")
    let bad_l = next_lbl("sb.bad")
    let end_l = next_lbl("sb.end")
    ir_s("  "); ir_s(is_null); ir_s(" = icmp eq i64 "); ir_s(sv); ir_ln(", 0")
    ir_s("  "); ir_s(is_neg); ir_s(" = icmp slt i64 "); ir_s(iv); ir_ln(", 0")
    ir_s("  "); ir_s(bad); ir_s(" = or i1 "); ir_s(is_null); ir_s(", "); ir_ln(is_neg)
    ir_s("  br i1 "); ir_s(bad); ir_s(", label %"); ir_s(bad_l); ir_s(", label %"); ir_s(ok_l); ir_ln(", !prof !0")
    ir_s(bad_l); ir_ln(":")
    ir_s("  br label %"); ir_ln(end_l)
    ir_s(ok_l); ir_ln(":")
    let sp = to_ptr(sv)
    let ep = next_tmp()
    let b = next_tmp()
    let z = next_tmp()
    ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(sp); ir_s(", i64 "); ir_ln(iv)
    ir_s("  "); ir_s(b); ir_s(" = load i8, ptr "); ir_ln(ep)
    ir_s("  "); ir_s(z); ir_s(" = zext i8 "); ir_s(b); ir_ln(" to i64")
    ir_s("  br label %"); ir_ln(end_l)
    ir_s(end_l); ir_ln(":")
    let r = next_tmp()
    ir_s("  "); ir_s(r); ir_s(" = phi i64 [ -1, %"); ir_s(bad_l); ir_s(" ], [ "); ir_s(z); ir_s(", %"); ir_s(ok_l); ir_ln(" ]")
    r
}

pub fn emit_span_bounds_check(vp: str, off: str, need: i64, msg: str) {
    let lp = next_tmp()
    let lv = next_tmp()
    let le_ok = next_tmp()
    let rem = next_tmp()
    let sp_ok = next_tmp()
    let ok = next_tmp()
    let ok_l = next_lbl("span.ok")
    let oob_l = next_lbl("span.oob")
    ir_s("  "); ir_s(lp); ir_s(" = getelementptr i64, ptr "); ir_s(vp); ir_ln(", i64 1")
    ir_s("  "); ir_s(lv); ir_s(" = load i64, ptr "); ir_ln(lp)
    ir_s("  "); ir_s(le_ok); ir_s(" = icmp ule i64 "); ir_s(off); ir_s(", "); ir_ln(lv)
    ir_s("  "); ir_s(rem); ir_s(" = sub i64 "); ir_s(lv); ir_s(", "); ir_ln(off)
    ir_s("  "); ir_s(sp_ok); ir_s(" = icmp uge i64 "); ir_s(rem); ir_s(", "); ir_i(need); ir_nl()
    ir_s("  "); ir_s(ok); ir_s(" = and i1 "); ir_s(le_ok); ir_s(", "); ir_ln(sp_ok)
    ir_s("  br i1 "); ir_s(ok); ir_s(", label %"); ir_s(ok_l); ir_s(", label %"); ir_s(oob_l); ir_ln(", !prof !1")
    ir_s(oob_l); ir_ln(":")
    let tk = intern_cstr("bounds_check")
    let tm = intern_cstr(msg)
    ir_s("  call void @grace_trap(ptr "); ir_s(tk); ir_s(", ptr "); ir_s(tm); ir_ln(")")
    ir_ln("  unreachable")
    ir_s(ok_l); ir_ln(":")
}

pub fn emit_bytes_wide_load(rv: str, off: str, width: i64, is_be: bool, is_signed: bool, proved: bool) -> str {
    let vp = to_ptr(rv)
    if !proved {
        emit_span_bounds_check(vp, off, width, "Bytes wide read out of bounds")
    } else {
        ir_ln("  ; [PROVED BY DBM] wide load bounds check elided")
    }
    let dp = next_tmp()
    let ep = next_tmp()
    ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
    ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off)
    var lty: str = "i64"
    if width == 2 { lty = "i16" }
    else if width == 4 { lty = "i32" }
    var v = next_tmp()
    ir_s("  "); ir_s(v); ir_s(" = load "); ir_s(lty); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
    if is_be {
        let bs = next_tmp()
        ir_s("  "); ir_s(bs); ir_s(" = call "); ir_s(lty); ir_s(" @llvm.bswap."); ir_s(lty); ir_s("("); ir_s(lty); ir_s(" "); ir_s(v); ir_ln(")")
        v = bs
    }
    if width == 8 { return v }
    let r = next_tmp()
    if is_signed {
        ir_s("  "); ir_s(r); ir_s(" = sext "); ir_s(lty); ir_s(" "); ir_s(v); ir_ln(" to i64")
    } else {
        ir_s("  "); ir_s(r); ir_s(" = zext "); ir_s(lty); ir_s(" "); ir_s(v); ir_ln(" to i64")
    }
    r
}

pub fn emit_bytes_wide_store(rv: str, off: str, val: str, width: i64, is_be: bool, proved: bool) -> str {
    let vp = to_ptr(rv)
    if !proved {
        emit_span_bounds_check(vp, off, width, "Bytes wide write out of bounds")
    } else {
        ir_ln("  ; [PROVED BY DBM] wide store bounds check elided")
    }
    let dp = next_tmp()
    let ep = next_tmp()
    ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
    ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off)
    var lty: str = "i64"
    if width == 2 { lty = "i16" }
    else if width == 4 { lty = "i32" }
    var v: str = val
    if width < 8 {
        let tr = next_tmp()
        ir_s("  "); ir_s(tr); ir_s(" = trunc i64 "); ir_s(val); ir_s(" to "); ir_ln(lty)
        v = tr
    }
    if is_be {
        let bs = next_tmp()
        ir_s("  "); ir_s(bs); ir_s(" = call "); ir_s(lty); ir_s(" @llvm.bswap."); ir_s(lty); ir_s("("); ir_s(lty); ir_s(" "); ir_s(v); ir_ln(")")
        v = bs
    }
    ir_s("  store "); ir_s(lty); ir_s(" "); ir_s(v); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
    "0"
}

pub fn emit_bytes_float_load(rv: str, off: str, is_f64: bool, proved: bool) -> str {
    let vp = to_ptr(rv)
    var width: i64 = 4
    if is_f64 { width = 8 }
    if !proved {
        emit_span_bounds_check(vp, off, width, "Bytes float read out of bounds")
    } else {
        ir_ln("  ; [PROVED BY DBM] float load bounds check elided")
    }
    let dp = next_tmp()
    let ep = next_tmp()
    ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
    ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off)
    if is_f64 {
        let r = next_tmp()
        ir_s("  "); ir_s(r); ir_s(" = load i64, ptr "); ir_s(ep); ir_ln(", align 1")
        return r
    }
    let f = next_tmp()
    let d = next_tmp()
    let r = next_tmp()
    ir_s("  "); ir_s(f); ir_s(" = load float, ptr "); ir_s(ep); ir_ln(", align 1")
    ir_s("  "); ir_s(d); ir_s(" = fpext float "); ir_s(f); ir_ln(" to double")
    ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(d); ir_ln(" to i64")
    r
}

pub fn emit_bytes_float_store(rv: str, off: str, val: str, is_f64: bool, proved: bool) -> str {
    let vp = to_ptr(rv)
    var width: i64 = 4
    if is_f64 { width = 8 }
    if !proved {
        emit_span_bounds_check(vp, off, width, "Bytes float write out of bounds")
    } else {
        ir_ln("  ; [PROVED BY DBM] float store bounds check elided")
    }
    let dp = next_tmp()
    let ep = next_tmp()
    ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
    ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off)
    if is_f64 {
        ir_s("  store i64 "); ir_s(val); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
        return "0"
    }
    let d = next_tmp()
    let f = next_tmp()
    ir_s("  "); ir_s(d); ir_s(" = bitcast i64 "); ir_s(val); ir_ln(" to double")
    ir_s("  "); ir_s(f); ir_s(" = fptrunc double "); ir_s(d); ir_ln(" to float")
    ir_s("  store float "); ir_s(f); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
    "0"
}

// ---------------------------------------------------------------------------
// Portable First-Class Hardware SIMD IR Emitters (AVX2 / SSE2 / ARM64 NEON)
// ---------------------------------------------------------------------------
fn simd_scalar_to_lane(sk: i64, sv: str) -> str {
    let ety = lk_simd_elem_ty(sk)
    if str.eq(ety, "i64") { return sv }
    if str.eq(ety, "i8") || str.eq(ety, "i32") {
        let r = next_tmp()
        ir_s("  "); ir_s(r); ir_s(" = trunc i64 "); ir_s(sv); ir_s(" to "); ir_ln(ety)
        return r
    }
    if str.eq(ety, "double") {
        let r = next_tmp()
        ir_s("  "); ir_s(r); ir_s(" = bitcast i64 "); ir_s(sv); ir_ln(" to double")
        return r
    }
    if str.eq(ety, "float") {
        let d = next_tmp()
        let f = next_tmp()
        ir_s("  "); ir_s(d); ir_s(" = bitcast i64 "); ir_s(sv); ir_ln(" to double")
        ir_s("  "); ir_s(f); ir_s(" = fptrunc double "); ir_s(d); ir_ln(" to float")
        return f
    }
    sv
}

fn simd_lane_to_scalar(sk: i64, lv: str) -> str {
    let ety = lk_simd_elem_ty(sk)
    if str.eq(ety, "i64") { return lv }
    if str.eq(ety, "i8") {
        let r = next_tmp()
        ir_s("  "); ir_s(r); ir_s(" = zext i8 "); ir_s(lv); ir_ln(" to i64")
        return r
    }
    if str.eq(ety, "i32") {
        let r = next_tmp()
        ir_s("  "); ir_s(r); ir_s(" = sext i32 "); ir_s(lv); ir_ln(" to i64")
        return r
    }
    if str.eq(ety, "double") {
        let r = next_tmp()
        ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(lv); ir_ln(" to i64")
        return r
    }
    if str.eq(ety, "float") {
        let d = next_tmp()
        let r = next_tmp()
        ir_s("  "); ir_s(d); ir_s(" = fpext float "); ir_s(lv); ir_ln(" to double")
        ir_s("  "); ir_s(r); ir_s(" = bitcast double "); ir_s(d); ir_ln(" to i64")
        return r
    }
    lv
}

pub fn emit_simd_splat(sk: i64, scalar_reg: str) -> str {
    let vty = lk_llvm_ty(sk)
    let ety = lk_simd_elem_ty(sk)
    let n = lk_simd_lanes(sk)
    let el = simd_scalar_to_lane(sk, scalar_reg)
    let ins = next_tmp()
    let spl = next_tmp()
    ir_s("  "); ir_s(ins); ir_s(" = insertelement "); ir_s(vty); ir_s(" poison, "); ir_s(ety); ir_s(" "); ir_s(el); ir_ln(", i32 0")
    ir_s("  "); ir_s(spl); ir_s(" = shufflevector "); ir_s(vty); ir_s(" "); ir_s(ins); ir_s(", "); ir_s(vty); ir_s(" poison, <"); ir_i(n); ir_ln(" x i32> zeroinitializer")
    spl
}

pub fn emit_simd_load(sk: i64, buf_reg: str, off_reg: str, from_vec: bool, proved: bool) -> str {
    let vp = to_ptr(buf_reg)
    let vty = lk_llvm_ty(sk)
    let ety = lk_simd_elem_ty(sk)
    var need = lk_simd_byte_width(sk)
    if from_vec { need = lk_simd_lanes(sk) }
    if !proved {
        emit_span_bounds_check(vp, off_reg, need, "SIMD load out of bounds")
    } else {
        ir_ln("  ; [PROVED BY DBM] SIMD load bounds check elided")
    }
    let dp = next_tmp()
    let ep = next_tmp()
    let r = next_tmp()
    ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
    if from_vec {
        ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds "); ir_s(ety); ir_s(", ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off_reg)
    } else {
        ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off_reg)
    }
    ir_s("  "); ir_s(r); ir_s(" = load "); ir_s(vty); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
    r
}

pub fn emit_simd_load_str(sk: i64, str_reg: str, off_reg: str) -> str {
    let sp = to_ptr(str_reg)
    let vty = lk_llvm_ty(sk)
    let ep = next_tmp()
    let r = next_tmp()
    ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(sp); ir_s(", i64 "); ir_ln(off_reg)
    ir_s("  "); ir_s(r); ir_s(" = load "); ir_s(vty); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
    r
}

pub fn emit_simd_load_widen(sk: i64, buf_reg: str, off_reg: str, elem_bytes: i64, is_signed: bool, proved: bool) -> str {
    let vp = to_ptr(buf_reg)
    let lanes = lk_simd_lanes(sk)
    let vty = lk_llvm_ty(sk)
    let need = lanes * elem_bytes
    if !proved {
        emit_span_bounds_check(vp, off_reg, need, "SIMD widening load out of bounds")
    } else {
        ir_ln("  ; [PROVED BY DBM] SIMD widening load bounds check elided")
    }
    let dp = next_tmp()
    let ep = next_tmp()
    let raw = next_tmp()
    let r = next_tmp()
    var nty: str = "<8 x i8>"
    if lanes == 4 && elem_bytes == 1 { nty = "<4 x i8>" }
    else if lanes == 4 && elem_bytes == 2 { nty = "<4 x i16>" }
    else if lanes == 8 && elem_bytes == 2 { nty = "<8 x i16>" }
    else if lanes == 16 && elem_bytes == 1 { nty = "<16 x i8>" }
    else if lanes == 16 && elem_bytes == 2 { nty = "<16 x i16>" }
    ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
    ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off_reg)
    ir_s("  "); ir_s(raw); ir_s(" = load "); ir_s(nty); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
    if is_signed {
        ir_s("  "); ir_s(r); ir_s(" = sext "); ir_s(nty); ir_s(" "); ir_s(raw); ir_s(" to "); ir_ln(vty)
    } else {
        ir_s("  "); ir_s(r); ir_s(" = zext "); ir_s(nty); ir_s(" "); ir_s(raw); ir_s(" to "); ir_ln(vty)
    }
    r
}

pub fn emit_simd_pack_i32x8(a: str, b: str, c: str, d: str) -> str {
    let t0 = next_tmp()
    let t1 = next_tmp()
    let t2 = next_tmp()
    let t3 = next_tmp()
    let lo = next_tmp()
    let hi = next_tmp()
    let r = next_tmp()
    ir_s("  "); ir_s(t0); ir_s(" = trunc <8 x i32> "); ir_s(a); ir_ln(" to <8 x i8>")
    ir_s("  "); ir_s(t1); ir_s(" = trunc <8 x i32> "); ir_s(b); ir_ln(" to <8 x i8>")
    ir_s("  "); ir_s(t2); ir_s(" = trunc <8 x i32> "); ir_s(c); ir_ln(" to <8 x i8>")
    ir_s("  "); ir_s(t3); ir_s(" = trunc <8 x i32> "); ir_s(d); ir_ln(" to <8 x i8>")
    ir_s("  "); ir_s(lo); ir_s(" = shufflevector <8 x i8> "); ir_s(t0); ir_s(", <8 x i8> "); ir_s(t1)
    ir_ln(", <16 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15>")
    ir_s("  "); ir_s(hi); ir_s(" = shufflevector <8 x i8> "); ir_s(t2); ir_s(", <8 x i8> "); ir_s(t3)
    ir_ln(", <16 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15>")
    ir_s("  "); ir_s(r); ir_s(" = shufflevector <16 x i8> "); ir_s(lo); ir_s(", <16 x i8> "); ir_s(hi)
    ir_ln(", <32 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15, i32 16, i32 17, i32 18, i32 19, i32 20, i32 21, i32 22, i32 23, i32 24, i32 25, i32 26, i32 27, i32 28, i32 29, i32 30, i32 31>")
    r
}

pub fn emit_simd_store(sk: i64, vec_reg: str, buf_reg: str, off_reg: str, to_vec: bool, proved: bool) -> str {
    let vp = to_ptr(buf_reg)
    let vty = lk_llvm_ty(sk)
    let ety = lk_simd_elem_ty(sk)
    var need = lk_simd_byte_width(sk)
    if to_vec { need = lk_simd_lanes(sk) }
    if !proved {
        emit_span_bounds_check(vp, off_reg, need, "SIMD store out of bounds")
    } else {
        ir_ln("  ; [PROVED BY DBM] SIMD store bounds check elided")
    }
    let dp = next_tmp()
    let ep = next_tmp()
    ir_s("  "); ir_s(dp); ir_s(" = load ptr, ptr "); ir_ln(vp)
    if to_vec {
        ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds "); ir_s(ety); ir_s(", ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off_reg)
    } else {
        ir_s("  "); ir_s(ep); ir_s(" = getelementptr inbounds i8, ptr "); ir_s(dp); ir_s(", i64 "); ir_ln(off_reg)
    }
    ir_s("  store "); ir_s(vty); ir_s(" "); ir_s(vec_reg); ir_s(", ptr "); ir_s(ep); ir_ln(", align 1")
    "0"
}

pub fn emit_simd_mask_bitmask(mk: i64, mv: str) -> str {
    let mty = lk_llvm_ty(mk)
    let lanes = lk_simd_lanes(mk)
    let ity = str.concat("i", str.from_i64(lanes))
    let bc = next_tmp()
    let r = next_tmp()
    ir_s("  "); ir_s(bc); ir_s(" = bitcast "); ir_s(mty); ir_s(" "); ir_s(mv); ir_s(" to "); ir_ln(ity)
    ir_s("  "); ir_s(r); ir_s(" = zext "); ir_s(ity); ir_s(" "); ir_s(bc); ir_ln(" to i64")
    r
}

pub fn emit_simd_binary_op(sk: i64, op_name: str, lhs: str, rhs: str) -> str {
    let vty = lk_llvm_ty(sk)
    let is_f = lk_is_simd_float(sk)
    let is_u = lk_is_simd_unsigned(sk)
    let r = next_tmp()
    if str.eq(op_name, "add") {
        if is_f { ir_s("  "); ir_s(r); ir_s(" = fadd "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        else { ir_s("  "); ir_s(r); ir_s(" = add "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        return r
    }
    if str.eq(op_name, "sub") {
        if is_f { ir_s("  "); ir_s(r); ir_s(" = fsub "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        else { ir_s("  "); ir_s(r); ir_s(" = sub "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        return r
    }
    if str.eq(op_name, "mul") {
        if is_f { ir_s("  "); ir_s(r); ir_s(" = fmul "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        else { ir_s("  "); ir_s(r); ir_s(" = mul "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        return r
    }
    if str.eq(op_name, "div") {
        if is_f { ir_s("  "); ir_s(r); ir_s(" = fdiv "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        else if is_u { ir_s("  "); ir_s(r); ir_s(" = udiv "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        else { ir_s("  "); ir_s(r); ir_s(" = sdiv "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        return r
    }
    if str.eq(op_name, "and") {
        ir_s("  "); ir_s(r); ir_s(" = and "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs)
        return r
    }
    if str.eq(op_name, "or") {
        ir_s("  "); ir_s(r); ir_s(" = or "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs)
        return r
    }
    if str.eq(op_name, "xor") {
        ir_s("  "); ir_s(r); ir_s(" = xor "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs)
        return r
    }
    if str.eq(op_name, "shl") {
        ir_s("  "); ir_s(r); ir_s(" = shl "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs)
        return r
    }
    if str.eq(op_name, "shr") {
        if is_u { ir_s("  "); ir_s(r); ir_s(" = lshr "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        else { ir_s("  "); ir_s(r); ir_s(" = ashr "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs) }
        return r
    }
    // Comparisons -> <N x i1>
    if str.eq(op_name, "eq") || str.eq(op_name, "ne") || str.eq(op_name, "lt") ||
        str.eq(op_name, "le") || str.eq(op_name, "gt") || str.eq(op_name, "ge")
    {
        if is_f {
            var pred: str = "oeq"
            if str.eq(op_name, "ne") { pred = "one" }
            else if str.eq(op_name, "lt") { pred = "olt" }
            else if str.eq(op_name, "le") { pred = "ole" }
            else if str.eq(op_name, "gt") { pred = "ogt" }
            else if str.eq(op_name, "ge") { pred = "oge" }
            ir_s("  "); ir_s(r); ir_s(" = fcmp "); ir_s(pred); ir_s(" "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs)
            return r
        }
        var pred: str = "eq"
        if str.eq(op_name, "ne") { pred = "ne" }
        else if str.eq(op_name, "lt") { if is_u { pred = "ult" } else { pred = "slt" } }
        else if str.eq(op_name, "le") { if is_u { pred = "ule" } else { pred = "sle" } }
        else if str.eq(op_name, "gt") { if is_u { pred = "ugt" } else { pred = "sgt" } }
        else if str.eq(op_name, "ge") { if is_u { pred = "uge" } else { pred = "sge" } }
        ir_s("  "); ir_s(r); ir_s(" = icmp "); ir_s(pred); ir_s(" "); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_ln(rhs)
        return r
    }
    if str.eq(op_name, "min") || str.eq(op_name, "max") {
        let sfx = lk_simd_reduce_suffix(sk)
        var intr: str = "@llvm.smin."
        if str.eq(op_name, "min") {
            if is_f { intr = "@llvm.minnum." }
            else if is_u { intr = "@llvm.umin." }
            else { intr = "@llvm.smin." }
        } else {
            if is_f { intr = "@llvm.maxnum." }
            else if is_u { intr = "@llvm.umax." }
            else { intr = "@llvm.smax." }
        }
        ir_s("  "); ir_s(r); ir_s(" = call "); ir_s(vty); ir_s(" "); ir_s(intr); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_s(vty); ir_s(" "); ir_s(rhs); ir_ln(")")
        return r
    }
    if str.eq(op_name, "sat_add") && is_u {
        let sfx = lk_simd_reduce_suffix(sk)
        ir_s("  "); ir_s(r); ir_s(" = call "); ir_s(vty); ir_s(" @llvm.uadd.sat."); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_s(vty); ir_s(" "); ir_s(rhs); ir_ln(")")
        return r
    }
    if str.eq(op_name, "sat_sub") && is_u {
        let sfx = lk_simd_reduce_suffix(sk)
        ir_s("  "); ir_s(r); ir_s(" = call "); ir_s(vty); ir_s(" @llvm.usub.sat."); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(lhs); ir_s(", "); ir_s(vty); ir_s(" "); ir_s(rhs); ir_ln(")")
        return r
    }
    lhs
}

pub fn emit_simd_unary_not(sk: i64, val: str) -> str {
    let vty = lk_llvm_ty(sk)
    let n = lk_simd_lanes(sk)
    let ety = lk_simd_elem_ty(sk)
    let ones = next_tmp()
    let spl = next_tmp()
    let r = next_tmp()
    ir_s("  "); ir_s(ones); ir_s(" = insertelement "); ir_s(vty); ir_s(" poison, "); ir_s(ety); ir_ln(" -1, i32 0")
    ir_s("  "); ir_s(spl); ir_s(" = shufflevector "); ir_s(vty); ir_s(" "); ir_s(ones); ir_s(", "); ir_s(vty); ir_s(" poison, <"); ir_i(n); ir_ln(" x i32> zeroinitializer")
    ir_s("  "); ir_s(r); ir_s(" = xor "); ir_s(vty); ir_s(" "); ir_s(val); ir_s(", "); ir_ln(spl)
    r
}

pub fn simd_method_ret_kind(rk: i64, method: str, a0k: i64) -> i64 {
    if lk_is_simd_mask(rk) {
        if str.eq(method, "and") || str.eq(method, "or") || str.eq(method, "xor") || str.eq(method, "not") {
            return rk
        }
        if str.eq(method, "any") || str.eq(method, "all") || str.eq(method, "none") {
            return LK_BOOL
        }
        if str.eq(method, "select") && lk_is_simd_vec(a0k) { return a0k }
        return LK_SCALAR
    }
    if lk_is_simd_vec(rk) {
        if str.eq(method, "eq") || str.eq(method, "ne") || str.eq(method, "lt") ||
            str.eq(method, "le") || str.eq(method, "gt") || str.eq(method, "ge")
        {
            return lk_simd_mask_of(rk)
        }
        if str.eq(method, "add") || str.eq(method, "sub") || str.eq(method, "mul") || str.eq(method, "div") ||
            str.eq(method, "and") || str.eq(method, "or") || str.eq(method, "xor") || str.eq(method, "not") ||
            str.eq(method, "shl") || str.eq(method, "shr") || str.eq(method, "min") || str.eq(method, "max") ||
            str.eq(method, "sat_add") || str.eq(method, "sat_sub") || str.eq(method, "select") || str.eq(method, "with_lane") ||
            str.eq(method, "fma") || str.eq(method, "sqrt") || str.eq(method, "abs")
        {
            return rk
        }
        if str.eq(method, "to_f32x16") || str.eq(method, "as_f32x16") { return LK_F32X16 }
        if str.eq(method, "to_i32x16") { return LK_I32X16 }
        if str.eq(method, "to_f32x8") { return LK_F32X8 }
        if str.eq(method, "to_i32x8") { return LK_I32X8 }
        if str.eq(method, "to_f32x4") { return LK_F32X4 }
        if str.eq(method, "to_i32x4") { return LK_I32X4 }
        if str.eq(method, "concat") && rk == LK_U8X16 { return LK_U8X32 }
        if str.eq(method, "concat") && rk == LK_F32X8 { return LK_F32X16 }
        if (str.eq(method, "dot_i8_vec") || str.eq(method, "dot_u8_i8_vec")) && rk == LK_U8X32 { return LK_I32X8 }
        if (str.eq(method, "dot_i8_vec16") || str.eq(method, "dot_u8_i8_vec16")) && rk == LK_U8X32 { return LK_I32X16 }
        if lk_is_simd_float(rk) && (str.eq(method, "reduce_add") || str.eq(method, "reduce_min") || str.eq(method, "reduce_max") || str.eq(method, "lane")) {
            return LK_FLOAT
        }
        return LK_SCALAR
    }
    LK_SCALAR
}

pub fn emit_simd_instance_method(rk: i64, rv: str, method: str, av: StrVec, ak: Vec, proved: bool) -> str {
    if lk_is_simd_mask(rk) {
        let mty = lk_llvm_ty(rk)
        let sfx = lk_simd_reduce_suffix(rk)
        if str.eq(method, "and") || str.eq(method, "or") || str.eq(method, "xor") {
            return emit_simd_binary_op(rk, method, rv, av.get(0))
        }
        if str.eq(method, "not") { return emit_simd_unary_not(rk, rv) }
        if str.eq(method, "bitmask") { return emit_simd_mask_bitmask(rk, rv) }
        if str.eq(method, "any") {
            let b = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(b); ir_s(" = call i1 @llvm.vector.reduce.or."); ir_s(sfx); ir_s("("); ir_s(mty); ir_s(" "); ir_s(rv); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(b); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "all") {
            let b = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(b); ir_s(" = call i1 @llvm.vector.reduce.and."); ir_s(sfx); ir_s("("); ir_s(mty); ir_s(" "); ir_s(rv); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(b); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "none") {
            let b = next_tmp()
            let nb = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(b); ir_s(" = call i1 @llvm.vector.reduce.or."); ir_s(sfx); ir_s("("); ir_s(mty); ir_s(" "); ir_s(rv); ir_ln(")")
            ir_s("  "); ir_s(nb); ir_s(" = xor i1 "); ir_s(b); ir_ln(", true")
            ir_s("  "); ir_s(r); ir_s(" = zext i1 "); ir_s(nb); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "count_ones") {
            let bm = emit_simd_mask_bitmask(rk, rv)
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call i64 @llvm.ctpop.i64(i64 "); ir_s(bm); ir_ln(")")
            return r
        }
        if str.eq(method, "first_set") {
            let bm = emit_simd_mask_bitmask(rk, rv)
            let isz = next_tmp()
            let tz = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(isz); ir_s(" = icmp eq i64 "); ir_s(bm); ir_ln(", 0")
            ir_s("  "); ir_s(tz); ir_s(" = call i64 @llvm.cttz.i64(i64 "); ir_s(bm); ir_ln(", i1 false)")
            ir_s("  "); ir_s(r); ir_s(" = select i1 "); ir_s(isz); ir_s(", i64 -1, i64 "); ir_ln(tz)
            return r
        }
        if str.eq(method, "select") && av.len() >= 2 {
            let vty = lk_llvm_ty(ak[0])
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = select "); ir_s(mty); ir_s(" "); ir_s(rv); ir_s(", "); ir_s(vty); ir_s(" "); ir_s(av.get(0)); ir_s(", "); ir_s(vty); ir_s(" "); ir_ln(av.get(1))
            return r
        }
        return ""
    }

    if lk_is_simd_vec(rk) {
        let vty = lk_llvm_ty(rk)
        let ety = lk_simd_elem_ty(rk)
        let sfx = lk_simd_reduce_suffix(rk)
        if str.eq(method, "eq") || str.eq(method, "ne") || str.eq(method, "lt") ||
            str.eq(method, "le") || str.eq(method, "gt") || str.eq(method, "ge") ||
            str.eq(method, "add") || str.eq(method, "sub") || str.eq(method, "mul") || str.eq(method, "div") ||
            str.eq(method, "and") || str.eq(method, "or") || str.eq(method, "xor") ||
            str.eq(method, "min") || str.eq(method, "max") || str.eq(method, "sat_add") || str.eq(method, "sat_sub")
        {
            var rhs: str = av.get(0)
            if ak.len() > 0 && !lk_is_simd(ak[0]) {
                rhs = emit_simd_splat(rk, rhs)
            }
            return emit_simd_binary_op(rk, method, rv, rhs)
        }
        if str.eq(method, "shl") || str.eq(method, "shr") {
            var rhs: str = av.get(0)
            if ak.len() > 0 && !lk_is_simd(ak[0]) {
                rhs = emit_simd_splat(rk, rhs)
            }
            return emit_simd_binary_op(rk, method, rv, rhs)
        }
        if str.eq(method, "not") { return emit_simd_unary_not(rk, rv) }
        if str.eq(method, "fma") && lk_is_simd_float(rk) && av.len() >= 2 {
            var b: str = av.get(0)
            var c: str = av.get(1)
            if ak.len() > 0 && !lk_is_simd(ak[0]) { b = emit_simd_splat(rk, b) }
            if ak.len() > 1 && !lk_is_simd(ak[1]) { c = emit_simd_splat(rk, c) }
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call "); ir_s(vty); ir_s(" @llvm.fmuladd."); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(rv); ir_s(", "); ir_s(vty); ir_s(" "); ir_s(b); ir_s(", "); ir_s(vty); ir_s(" "); ir_s(c); ir_ln(")")
            return r
        }
        if str.eq(method, "sqrt") && lk_is_simd_float(rk) {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call "); ir_s(vty); ir_s(" @llvm.sqrt."); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(rv); ir_ln(")")
            return r
        }
        if str.eq(method, "abs") && lk_is_simd_float(rk) {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = call "); ir_s(vty); ir_s(" @llvm.fabs."); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(rv); ir_ln(")")
            return r
        }
        if str.eq(method, "as_f32x16") && rk == LK_I32X16 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = bitcast <16 x i32> "); ir_s(rv); ir_ln(" to <16 x float>")
            return r
        }
        if str.eq(method, "to_f32x16") && rk == LK_I32X16 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = sitofp <16 x i32> "); ir_s(rv); ir_ln(" to <16 x float>")
            return r
        }
        if str.eq(method, "to_i32x16") && rk == LK_F32X16 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = fptosi <16 x float> "); ir_s(rv); ir_ln(" to <16 x i32>")
            return r
        }
        if str.eq(method, "to_f32x8") && rk == LK_I32X8 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = sitofp <8 x i32> "); ir_s(rv); ir_ln(" to <8 x float>")
            return r
        }
        if str.eq(method, "to_i32x8") && rk == LK_F32X8 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = fptosi <8 x float> "); ir_s(rv); ir_ln(" to <8 x i32>")
            return r
        }
        if str.eq(method, "to_f32x4") && rk == LK_I32X4 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = sitofp <4 x i32> "); ir_s(rv); ir_ln(" to <4 x float>")
            return r
        }
        if str.eq(method, "to_i32x4") && rk == LK_F32X4 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = fptosi <4 x float> "); ir_s(rv); ir_ln(" to <4 x i32>")
            return r
        }
        if str.eq(method, "concat") && rk == LK_U8X16 && av.len() >= 1 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = shufflevector <16 x i8> "); ir_s(rv); ir_s(", <16 x i8> "); ir_s(av.get(0))
            ir_ln(", <32 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15, i32 16, i32 17, i32 18, i32 19, i32 20, i32 21, i32 22, i32 23, i32 24, i32 25, i32 26, i32 27, i32 28, i32 29, i32 30, i32 31>")
            return r
        }
        if str.eq(method, "concat") && rk == LK_F32X8 && av.len() >= 1 {
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = shufflevector <8 x float> "); ir_s(rv); ir_s(", <8 x float> "); ir_s(av.get(0))
            ir_ln(", <16 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15>")
            return r
        }
        if str.eq(method, "sum_i8") && rk == LK_U8X32 {
            let w = next_tmp()
            let s32 = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(w); ir_s(" = sext <32 x i8> "); ir_s(rv); ir_ln(" to <32 x i32>")
            ir_s("  "); ir_s(s32); ir_s(" = call i32 @llvm.vector.reduce.add.v32i32(<32 x i32> "); ir_s(w); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = sext i32 "); ir_s(s32); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "dot_u8_i8") && rk == LK_U8X32 && av.len() >= 1 {
            // Portable unsigned x signed 32-lane dot product -> AVX-512/AVX VNNI `vpdpbusd`, AVX2 `vpmaddwd`, NEON `usdot`!
            let aw = next_tmp()
            let bw = next_tmp()
            let p = next_tmp()
            let s32 = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(aw); ir_s(" = zext <32 x i8> "); ir_s(rv); ir_ln(" to <32 x i32>")
            ir_s("  "); ir_s(bw); ir_s(" = sext <32 x i8> "); ir_s(av.get(0)); ir_ln(" to <32 x i32>")
            ir_s("  "); ir_s(p); ir_s(" = mul nsw <32 x i32> "); ir_s(aw); ir_s(", "); ir_ln(bw)
            ir_s("  "); ir_s(s32); ir_s(" = call i32 @llvm.vector.reduce.add.v32i32(<32 x i32> "); ir_s(p); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = sext i32 "); ir_s(s32); ir_ln(" to i64")
            return r
        }
        if (str.eq(method, "dot_i8_vec") || str.eq(method, "dot_u8_i8_vec")) && rk == LK_U8X32 && av.len() >= 1 {
            // Zero-hsum 32-lane dot product -> <8 x i32> partial sums (2-step i8->i16->i32 widen for clean vpmaddwd CSE)!
            let is_u = str.eq(method, "dot_u8_i8_vec")
            let a0 = next_tmp()
            let a1 = next_tmp()
            let b0 = next_tmp()
            let b1 = next_tmp()
            let a0s = next_tmp()
            let a1s = next_tmp()
            let b0s = next_tmp()
            let b1s = next_tmp()
            let a0w = next_tmp()
            let a1w = next_tmp()
            let b0w = next_tmp()
            let b1w = next_tmp()
            let p0 = next_tmp()
            let p1 = next_tmp()
            let e0 = next_tmp()
            let o0 = next_tmp()
            let s0 = next_tmp()
            let e1 = next_tmp()
            let o1 = next_tmp()
            let s1 = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(a0); ir_s(" = shufflevector <32 x i8> "); ir_s(rv); ir_ln(", <32 x i8> poison, <16 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15>")
            ir_s("  "); ir_s(a1); ir_s(" = shufflevector <32 x i8> "); ir_s(rv); ir_ln(", <32 x i8> poison, <16 x i32> <i32 16, i32 17, i32 18, i32 19, i32 20, i32 21, i32 22, i32 23, i32 24, i32 25, i32 26, i32 27, i32 28, i32 29, i32 30, i32 31>")
            ir_s("  "); ir_s(b0); ir_s(" = shufflevector <32 x i8> "); ir_s(av.get(0)); ir_ln(", <32 x i8> poison, <16 x i32> <i32 0, i32 1, i32 2, i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10, i32 11, i32 12, i32 13, i32 14, i32 15>")
            ir_s("  "); ir_s(b1); ir_s(" = shufflevector <32 x i8> "); ir_s(av.get(0)); ir_ln(", <32 x i8> poison, <16 x i32> <i32 16, i32 17, i32 18, i32 19, i32 20, i32 21, i32 22, i32 23, i32 24, i32 25, i32 26, i32 27, i32 28, i32 29, i32 30, i32 31>")
            var ext_a: str = "sext"
            if is_u { ext_a = "zext" }
            ir_s("  "); ir_s(a0s); ir_s(" = "); ir_s(ext_a); ir_s(" <16 x i8> "); ir_s(a0); ir_ln(" to <16 x i16>")
            ir_s("  "); ir_s(a0w); ir_s(" = "); ir_s(ext_a); ir_s(" <16 x i16> "); ir_s(a0s); ir_ln(" to <16 x i32>")
            ir_s("  "); ir_s(b0s); ir_s(" = sext <16 x i8> "); ir_s(b0); ir_ln(" to <16 x i16>")
            ir_s("  "); ir_s(b0w); ir_s(" = sext <16 x i16> "); ir_s(b0s); ir_ln(" to <16 x i32>")
            ir_s("  "); ir_s(p0); ir_s(" = mul nsw <16 x i32> "); ir_s(a0w); ir_s(", "); ir_ln(b0w)
            ir_s("  "); ir_s(e0); ir_s(" = shufflevector <16 x i32> "); ir_s(p0); ir_ln(", <16 x i32> poison, <8 x i32> <i32 0, i32 2, i32 4, i32 6, i32 8, i32 10, i32 12, i32 14>")
            ir_s("  "); ir_s(o0); ir_s(" = shufflevector <16 x i32> "); ir_s(p0); ir_ln(", <16 x i32> poison, <8 x i32> <i32 1, i32 3, i32 5, i32 7, i32 9, i32 11, i32 13, i32 15>")
            ir_s("  "); ir_s(s0); ir_s(" = add nsw <8 x i32> "); ir_s(e0); ir_s(", "); ir_ln(o0)
            ir_s("  "); ir_s(a1s); ir_s(" = "); ir_s(ext_a); ir_s(" <16 x i8> "); ir_s(a1); ir_ln(" to <16 x i16>")
            ir_s("  "); ir_s(a1w); ir_s(" = "); ir_s(ext_a); ir_s(" <16 x i16> "); ir_s(a1s); ir_ln(" to <16 x i32>")
            ir_s("  "); ir_s(b1s); ir_s(" = sext <16 x i8> "); ir_s(b1); ir_ln(" to <16 x i16>")
            ir_s("  "); ir_s(b1w); ir_s(" = sext <16 x i16> "); ir_s(b1s); ir_ln(" to <16 x i32>")
            ir_s("  "); ir_s(p1); ir_s(" = mul nsw <16 x i32> "); ir_s(a1w); ir_s(", "); ir_ln(b1w)
            ir_s("  "); ir_s(e1); ir_s(" = shufflevector <16 x i32> "); ir_s(p1); ir_ln(", <16 x i32> poison, <8 x i32> <i32 0, i32 2, i32 4, i32 6, i32 8, i32 10, i32 12, i32 14>")
            ir_s("  "); ir_s(o1); ir_s(" = shufflevector <16 x i32> "); ir_s(p1); ir_ln(", <16 x i32> poison, <8 x i32> <i32 1, i32 3, i32 5, i32 7, i32 9, i32 11, i32 13, i32 15>")
            ir_s("  "); ir_s(s1); ir_s(" = add nsw <8 x i32> "); ir_s(e1); ir_s(", "); ir_ln(o1)
            ir_s("  "); ir_s(r); ir_s(" = add nsw <8 x i32> "); ir_s(s0); ir_s(", "); ir_ln(s1)
            return r
        }
        if (str.eq(method, "dot_i8_vec16") || str.eq(method, "dot_u8_i8_vec16")) && rk == LK_U8X32 && av.len() >= 1 {
            // Zero-hsum 32-lane pairwise dot product -> <16 x i32> (2-step i8->i16->i32 widen -> pure shared vpmovsxbw+vpmaddwd zmm)!
            let is_u = str.eq(method, "dot_u8_i8_vec16")
            let as16 = next_tmp()
            let bs16 = next_tmp()
            let aw = next_tmp()
            let bw = next_tmp()
            let p = next_tmp()
            let e = next_tmp()
            let o = next_tmp()
            let r = next_tmp()
            var ext_a: str = "sext"
            if is_u { ext_a = "zext" }
            ir_s("  "); ir_s(as16); ir_s(" = "); ir_s(ext_a); ir_s(" <32 x i8> "); ir_s(rv); ir_ln(" to <32 x i16>")
            ir_s("  "); ir_s(aw); ir_s(" = "); ir_s(ext_a); ir_s(" <32 x i16> "); ir_s(as16); ir_ln(" to <32 x i32>")
            ir_s("  "); ir_s(bs16); ir_s(" = sext <32 x i8> "); ir_s(av.get(0)); ir_ln(" to <32 x i16>")
            ir_s("  "); ir_s(bw); ir_s(" = sext <32 x i16> "); ir_s(bs16); ir_ln(" to <32 x i32>")
            ir_s("  "); ir_s(p); ir_s(" = mul nsw <32 x i32> "); ir_s(aw); ir_s(", "); ir_ln(bw)
            ir_s("  "); ir_s(e); ir_s(" = shufflevector <32 x i32> "); ir_s(p); ir_ln(", <32 x i32> poison, <16 x i32> <i32 0, i32 2, i32 4, i32 6, i32 8, i32 10, i32 12, i32 14, i32 16, i32 18, i32 20, i32 22, i32 24, i32 26, i32 28, i32 30>")
            ir_s("  "); ir_s(o); ir_s(" = shufflevector <32 x i32> "); ir_s(p); ir_ln(", <32 x i32> poison, <16 x i32> <i32 1, i32 3, i32 5, i32 7, i32 9, i32 11, i32 13, i32 15, i32 17, i32 19, i32 21, i32 23, i32 25, i32 27, i32 29, i32 31>")
            ir_s("  "); ir_s(r); ir_s(" = add nsw <16 x i32> "); ir_s(e); ir_s(", "); ir_ln(o)
            return r
        }
        if str.eq(method, "dot_i8") && (rk == LK_U8X16 || rk == LK_U8X32) && av.len() >= 1 {
            if rk == LK_U8X32 {
                // Full <32 x i8> signed dot product -> AVX-512 single `vpmovsxbw zmm + vpmaddwd zmm`, AVX2 2x `vpmaddwd ymm`, NEON `sdot`!
                let aw = next_tmp()
                let bw = next_tmp()
                let p = next_tmp()
                let s32 = next_tmp()
                let r = next_tmp()
                ir_s("  "); ir_s(aw); ir_s(" = sext <32 x i8> "); ir_s(rv); ir_ln(" to <32 x i32>")
                ir_s("  "); ir_s(bw); ir_s(" = sext <32 x i8> "); ir_s(av.get(0)); ir_ln(" to <32 x i32>")
                ir_s("  "); ir_s(p); ir_s(" = mul nsw <32 x i32> "); ir_s(aw); ir_s(", "); ir_ln(bw)
                ir_s("  "); ir_s(s32); ir_s(" = call i32 @llvm.vector.reduce.add.v32i32(<32 x i32> "); ir_s(p); ir_ln(")")
                ir_s("  "); ir_s(r); ir_s(" = sext i32 "); ir_s(s32); ir_ln(" to i64")
                return r
            }
            let a32 = next_tmp()
            let b32 = next_tmp()
            let p32 = next_tmp()
            let s32 = next_tmp()
            let r = next_tmp()
            ir_s("  "); ir_s(a32); ir_s(" = sext <16 x i8> "); ir_s(rv); ir_ln(" to <16 x i32>")
            ir_s("  "); ir_s(b32); ir_s(" = sext <16 x i8> "); ir_s(av.get(0)); ir_ln(" to <16 x i32>")
            ir_s("  "); ir_s(p32); ir_s(" = mul nsw <16 x i32> "); ir_s(a32); ir_s(", "); ir_ln(b32)
            ir_s("  "); ir_s(s32); ir_s(" = call i32 @llvm.vector.reduce.add.v16i32(<16 x i32> "); ir_s(p32); ir_ln(")")
            ir_s("  "); ir_s(r); ir_s(" = sext i32 "); ir_s(s32); ir_ln(" to i64")
            return r
        }
        if str.eq(method, "movemask") || str.eq(method, "bitmask") {
            if rk == LK_U8X16 || rk == LK_U8X32 {
                let mk = lk_simd_mask_of(rk)
                let cmp = next_tmp()
                ir_s("  "); ir_s(cmp); ir_s(" = icmp slt "); ir_s(vty); ir_s(" "); ir_s(rv); ir_ln(", zeroinitializer")
                return emit_simd_mask_bitmask(mk, cmp)
            }
            return "0"
        }
        if str.eq(method, "select") && av.len() >= 2 {
            let mty = lk_llvm_ty(lk_simd_mask_of(rk))
            let r = next_tmp()
            ir_s("  "); ir_s(r); ir_s(" = select "); ir_s(mty); ir_s(" "); ir_s(av.get(0)); ir_s(", "); ir_s(vty); ir_s(" "); ir_s(rv); ir_s(", "); ir_s(vty); ir_s(" "); ir_ln(av.get(1))
            return r
        }
        if str.eq(method, "reduce_add") {
            if rk == LK_U8X16 {
                let w = next_tmp()
                let s = next_tmp()
                let r = next_tmp()
                ir_s("  "); ir_s(w); ir_s(" = zext <16 x i8> "); ir_s(rv); ir_ln(" to <16 x i32>")
                ir_s("  "); ir_s(s); ir_s(" = call i32 @llvm.vector.reduce.add.v16i32(<16 x i32> "); ir_s(w); ir_ln(")")
                ir_s("  "); ir_s(r); ir_s(" = zext i32 "); ir_s(s); ir_ln(" to i64")
                return r
            }
            if rk == LK_U8X32 {
                let w = next_tmp()
                let s = next_tmp()
                let r = next_tmp()
                ir_s("  "); ir_s(w); ir_s(" = zext <32 x i8> "); ir_s(rv); ir_ln(" to <32 x i32>")
                ir_s("  "); ir_s(s); ir_s(" = call i32 @llvm.vector.reduce.add.v32i32(<32 x i32> "); ir_s(w); ir_ln(")")
                ir_s("  "); ir_s(r); ir_s(" = zext i32 "); ir_s(s); ir_ln(" to i64")
                return r
            }
            if lk_is_simd_float(rk) {
                let s = next_tmp()
                ir_s("  "); ir_s(s); ir_s(" = call fast "); ir_s(ety); ir_s(" @llvm.vector.reduce.fadd."); ir_s(sfx); ir_s("("); ir_s(ety); ir_s(" -0.0, "); ir_s(vty); ir_s(" "); ir_s(rv); ir_ln(")")
                return simd_lane_to_scalar(rk, s)
            }
            let s = next_tmp()
            ir_s("  "); ir_s(s); ir_s(" = call "); ir_s(ety); ir_s(" @llvm.vector.reduce.add."); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(rv); ir_ln(")")
            return simd_lane_to_scalar(rk, s)
        }
        if str.eq(method, "reduce_min") || str.eq(method, "reduce_max") {
            let is_f = lk_is_simd_float(rk)
            let is_u = lk_is_simd_unsigned(rk)
            var intr: str = "@llvm.vector.reduce.smin."
            if str.eq(method, "reduce_min") {
                if is_f { intr = "@llvm.vector.reduce.fmin." }
                else if is_u { intr = "@llvm.vector.reduce.umin." }
                else { intr = "@llvm.vector.reduce.smin." }
            } else {
                if is_f { intr = "@llvm.vector.reduce.fmax." }
                else if is_u { intr = "@llvm.vector.reduce.umax." }
                else { intr = "@llvm.vector.reduce.smax." }
            }
            let s = next_tmp()
            ir_s("  "); ir_s(s); ir_s(" = call "); ir_s(ety); ir_s(" "); ir_s(intr); ir_s(sfx); ir_s("("); ir_s(vty); ir_s(" "); ir_s(rv); ir_ln(")")
            return simd_lane_to_scalar(rk, s)
        }
        if str.eq(method, "lane") {
            let idx = next_tmp()
            let el = next_tmp()
            ir_s("  "); ir_s(idx); ir_s(" = trunc i64 "); ir_s(av.get(0)); ir_ln(" to i32")
            ir_s("  "); ir_s(el); ir_s(" = extractelement "); ir_s(vty); ir_s(" "); ir_s(rv); ir_s(", i32 "); ir_ln(idx)
            return simd_lane_to_scalar(rk, el)
        }
        if str.eq(method, "with_lane") {
            let idx = next_tmp()
            let el = simd_scalar_to_lane(rk, av.get(1))
            let r = next_tmp()
            ir_s("  "); ir_s(idx); ir_s(" = trunc i64 "); ir_s(av.get(0)); ir_ln(" to i32")
            ir_s("  "); ir_s(r); ir_s(" = insertelement "); ir_s(vty); ir_s(" "); ir_s(rv); ir_s(", "); ir_s(ety); ir_s(" "); ir_s(el); ir_s(", i32 "); ir_ln(idx)
            return r
        }
        if str.eq(method, "store") {
            return emit_simd_store(rk, rv, av.get(0), av.get(1), false, proved)
        }
        if str.eq(method, "store_vec") {
            return emit_simd_store(rk, rv, av.get(0), av.get(1), true, proved)
        }
    }
    ""
}
