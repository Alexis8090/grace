// compiler/checker.grace — Semantic Checker, Borrow/Provenance/Effect/Must Verifier,
// Compile-Time Regex/SQL/HTML Validator, and Octagon/DBM Bounds & Div0 Prover.

use std.str
use std.collections.{StrMap}
use compiler.ast.*
use compiler.view_dsl.*

// ---------------------------------------------------------------------------
// Global Checker Symbol Tables
// ---------------------------------------------------------------------------
static mut g_chk_inited: i64 = 0

// Function table: name -> fn_node_id
static mut g_fn_map: StrMap = 0
// Effect table: effect_name -> 1
static mut g_eff_map: StrMap = 0
// Const / Static tables: name -> 1 (const or immutable static), 2 (static mut)
static mut g_global_mut: StrMap = 0
// Struct names: name -> struct_node_id
static mut g_struct_map: StrMap = 0
// Enum names & variant -> enum
static mut g_enum_map: StrMap = 0

// Static checker type tags
const TY_ANY: i64   = 0
const TY_INT: i64   = 1
const TY_FLOAT: i64 = 2
const TY_BOOL: i64  = 3
const TY_STR: i64   = 4
const TY_FN: i64    = 5
const TY_NAMED: i64 = 6
const TY_SIMD: i64  = 7

// Per-function local variable stack (lexical scoping via stack frames!)
// Flags: bit0=is_mut, bit1=is_moved, bit2=is_ref, bit3=is_param, bit4=is_nonneg, bit5=is_nonzero, bit6=is_pos
static mut g_loc_name: StrVec = 0
static mut g_loc_flags: Vec   = 0
static mut g_loc_prov: StrVec = 0 // provenance root variable name (or "static" or "")
static mut g_loc_borrow_proj: StrVec = 0 // borrowed place projection(s) for active LF_REF locals (comma-separated, e.g. "v", "p.x", "a,b")
static mut g_loc_decl_end: Vec = 0 // declaration end byte offset for NLL borrow liveness
static mut g_loc_last_use: Vec = 0 // last use end byte offset for NLL borrow liveness
static mut g_loc_lt_len: StrVec = 0 // DBM relational fact: this var is `< len(<vec_name>)` (or "")
static mut g_loc_headroom: Vec = 0 // DBM headroom: guaranteed `len(<vec_name>) - var >= headroom` (1 for `<`, K for `+ K <=`)
static mut g_loc_len_of: StrVec = 0 // DBM fact: this var equals `<vec_name>.len()` (or "")
static mut g_loc_const: Vec   = 0 // known constant i64 value (if flag bit7 set)
static mut g_loc_ty: Vec      = 0 // static TY_* tag
static mut g_loc_tname: StrVec = 0 // named type/struct/container name if TY_NAMED, else ""

// Per-module impl method visibility & node lookup ("<mod_id>:<Type>.<method>")
static mut g_impl_fn: StrMap  = 0
static mut g_impl_pub: StrMap = 0
static mut g_global_ty: StrMap = 0 // "<mod_id>:<name>" -> TY_*

const LF_MUT: i64     = 1
const LF_MOVED: i64   = 2
const LF_REF: i64     = 4
const LF_PARAM: i64   = 8
const LF_NONNEG: i64  = 16
const LF_NONZERO: i64 = 32
const LF_POS: i64     = 64
const LF_HAS_CONST: i64 = 128
const LF_DBM_MASK: i64 = 240 // LF_NONNEG | LF_NONZERO | LF_POS | LF_HAS_CONST

// Current function context
static mut g_cur_mod: i64 = 0
static mut g_cur_fn_body: i64 = -1
static mut g_cur_fn_is_main_or_test: i64 = 0
static mut g_cur_fn_ret_is_ref: i64 = 0
static mut g_cur_fn_ret_ty: i64 = 0
static mut g_cur_fn_effs: StrVec = 0
static mut g_active_with_effs: StrVec = 0
static mut g_loop_starts: Vec = 0
static mut g_chk_fn_count: i64 = 0

fn chk_init() {
    if g_chk_inited == 1 {
        g_fn_map.clear()
        g_eff_map.clear()
        g_global_mut.clear()
        g_global_ty.clear()
        g_struct_map.clear()
        g_enum_map.clear()
        g_impl_fn.clear()
        g_impl_pub.clear()
        g_loc_name.clear()
        g_loc_flags.clear()
        g_loc_prov.clear()
        g_loc_borrow_proj.clear()
        g_loc_decl_end.clear()
        g_loc_last_use.clear()
        g_loc_lt_len.clear()
        g_loc_headroom.clear()
        g_loc_len_of.clear()
        g_loc_const.clear()
        g_loc_ty.clear()
        g_loc_tname.clear()
        g_cur_fn_effs.clear()
        g_active_with_effs.clear()
        g_loop_starts.clear()
        g_chk_fn_count = 0
        g_cur_mod = 0
        g_cur_fn_body = -1
        g_cur_fn_ret_ty = TY_ANY
        return
    }
    g_fn_map     = StrMap.with_capacity(512)
    g_eff_map    = StrMap.with_capacity(32)
    g_global_mut = StrMap.with_capacity(256)
    g_global_ty  = StrMap.with_capacity(256)
    g_struct_map = StrMap.with_capacity(64)
    g_enum_map   = StrMap.with_capacity(64)
    g_impl_fn    = StrMap.with_capacity(128)
    g_impl_pub   = StrMap.with_capacity(128)
    g_loc_name   = StrVec.with_capacity(128)
    g_loc_flags  = Vec.with_capacity(128)
    g_loc_prov   = StrVec.with_capacity(128)
    g_loc_borrow_proj = StrVec.with_capacity(128)
    g_loc_decl_end    = Vec.with_capacity(128)
    g_loc_last_use    = Vec.with_capacity(128)
    g_loc_lt_len = StrVec.with_capacity(128)
    g_loc_headroom = Vec.with_capacity(128)
    g_loc_len_of = StrVec.with_capacity(128)
    g_loc_const  = Vec.with_capacity(128)
    g_loc_ty     = Vec.with_capacity(128)
    g_loc_tname  = StrVec.with_capacity(128)
    g_cur_fn_effs = StrVec.with_capacity(16)
    g_active_with_effs = StrVec.with_capacity(16)
    g_loop_starts = Vec.with_capacity(16)
    g_chk_fn_count = 0
    g_cur_mod = 0
    g_cur_fn_body = -1
    g_cur_fn_ret_ty = TY_ANY
    g_chk_inited = 1
}

fn loc_push_ty(name: str, flags: i64, prov: str, lt_len: str, len_of: str, cval: i64, ty: i64, tname: str) {
    g_loc_name.push(name)
    g_loc_flags.push(flags)
    g_loc_prov.push(prov)
    g_loc_borrow_proj.push("")
    g_loc_decl_end.push(0)
    g_loc_last_use.push(0)
    g_loc_lt_len.push(lt_len)
    if str.len(lt_len) > 0 { g_loc_headroom.push(1) } else { g_loc_headroom.push(0) }
    g_loc_len_of.push(len_of)
    g_loc_const.push(cval)
    g_loc_ty.push(ty)
    g_loc_tname.push(tname)
}

fn loc_push(name: str, flags: i64, prov: str, lt_len: str, len_of: str, cval: i64) {
    loc_push_ty(name, flags, prov, lt_len, len_of, cval, TY_ANY, "")
}

fn loc_truncate(mark: i64) {
    while g_loc_flags.len() > mark {
        let _ = g_loc_name.pop()
        let _ = g_loc_flags.pop()
        let _ = g_loc_prov.pop()
        let _ = g_loc_borrow_proj.pop()
        let _ = g_loc_decl_end.pop()
        let _ = g_loc_last_use.pop()
        let _ = g_loc_lt_len.pop()
        let _ = g_loc_headroom.pop()
        let _ = g_loc_len_of.pop()
        let _ = g_loc_const.pop()
        let _ = g_loc_ty.pop()
        let _ = g_loc_tname.pop()
    }
}

fn chk_ty_from_type_node(ty: i64) -> i64 {
    if ty < 0 { return TY_ANY }
    let k: i64 = g_n_kind[ty]
    if k == NK_TY_REF { return chk_ty_from_type_node(g_n_i1[ty]) }
    if k == NK_TY_REFINED { return chk_ty_from_type_node(g_n_i0[ty]) }
    if k == NK_TY_FN { return TY_FN }
    if k == NK_TY_SLICE || k == NK_TY_ARRAY || k == NK_TY_TUPLE { return TY_NAMED }
    if k == NK_TY_PATH {
        let nm = g_n_s1.get(ty)
        if str.eq(nm, "i64") || str.eq(nm, "i32") || str.eq(nm, "i16") || str.eq(nm, "i8") ||
            str.eq(nm, "u64") || str.eq(nm, "u32") || str.eq(nm, "u16") || str.eq(nm, "u8") ||
            str.eq(nm, "usize") || str.eq(nm, "isize") || str.eq(nm, "char")
        {
            return TY_INT
        }
        if str.eq(nm, "f64") || str.eq(nm, "f32") { return TY_FLOAT }
        if str.eq(nm, "bool") { return TY_BOOL }
        if str.eq(nm, "str") { return TY_STR }
        if chk_is_simd_type_name(nm) { return TY_SIMD }
        return TY_NAMED
    }
    TY_ANY
}

fn chk_is_prim_type_name(nm: str) -> bool {
    str.eq(nm, "i64") || str.eq(nm, "i32") || str.eq(nm, "i16") || str.eq(nm, "i8") ||
        str.eq(nm, "u64") || str.eq(nm, "u32") || str.eq(nm, "u16") || str.eq(nm, "u8") ||
        str.eq(nm, "usize") || str.eq(nm, "isize") || str.eq(nm, "char") ||
        str.eq(nm, "f64") || str.eq(nm, "f32") || str.eq(nm, "bool") || str.eq(nm, "str")
}

fn chk_is_simd_type_name(nm: str) -> bool {
    str.eq(nm, "u8x16") || str.eq(nm, "u8x32") || str.eq(nm, "i32x4") || str.eq(nm, "i32x8") || str.eq(nm, "i32x16") ||
        str.eq(nm, "i64x2") || str.eq(nm, "i64x4") || str.eq(nm, "f32x4") || str.eq(nm, "f32x8") || str.eq(nm, "f32x16") ||
        str.eq(nm, "f64x2") || str.eq(nm, "f64x4") || str.eq(nm, "m8x16") || str.eq(nm, "m8x32") ||
        str.eq(nm, "m32x4") || str.eq(nm, "m32x8") || str.eq(nm, "m32x16") || str.eq(nm, "m64x2") || str.eq(nm, "m64x4")
}

fn chk_simd_byte_width(nm: str) -> i64 {
    if str.eq(nm, "u8x16") || str.eq(nm, "i32x4") || str.eq(nm, "i64x2") || str.eq(nm, "f32x4") || str.eq(nm, "f64x2") { return 16 }
    if str.eq(nm, "u8x32") || str.eq(nm, "i32x8") || str.eq(nm, "i64x4") || str.eq(nm, "f32x8") || str.eq(nm, "f64x4") { return 32 }
    if str.eq(nm, "i32x16") || str.eq(nm, "f32x16") { return 64 }
    0
}

fn chk_simd_lanes(nm: str) -> i64 {
    if str.eq(nm, "u8x16") || str.eq(nm, "i32x16") || str.eq(nm, "f32x16") { return 16 }
    if str.eq(nm, "u8x32") { return 32 }
    if str.eq(nm, "i32x4") || str.eq(nm, "f32x4") || str.eq(nm, "i64x4") || str.eq(nm, "f64x4") { return 4 }
    if str.eq(nm, "i32x8") || str.eq(nm, "f32x8") { return 8 }
    if str.eq(nm, "i64x2") || str.eq(nm, "f64x2") { return 2 }
    0
}

fn chk_tname_from_type_node(ty: i64) -> str {
    if ty < 0 { return "" }
    let k: i64 = g_n_kind[ty]
    if k == NK_TY_REF { return chk_tname_from_type_node(g_n_i1[ty]) }
    if k == NK_TY_PATH { return g_n_s1.get(ty) }
    ""
}

fn chk_ty_label(t: i64) -> str {
    if t == TY_INT { return "i64" }
    if t == TY_FLOAT { return "f64" }
    if t == TY_BOOL { return "bool" }
    if t == TY_STR { return "str" }
    if t == TY_FN { return "fn" }
    if t == TY_NAMED { return "struct/container" }
    if t == TY_SIMD { return "simd" }
    "unknown"
}

fn chk_is_std_mod(mid: i64) -> bool {
    if mid < 0 || mid >= g_mod_key.len() { return false }
    let mk = g_mod_key.get(mid)
    if str.starts_with(mk, "std.") { return true }
    if mid < g_mod_fpath.len() {
        let fp = g_mod_fpath.get(mid)
        if str.starts_with(fp, "std/") || str.find(fp, "/std/") >= 0 { return true }
    }
    false
}

fn chk_is_module_owned_rt_type(name: str) -> bool {
    str.eq(name, "HashMap") || str.eq(name, "SecureMap") || str.eq(name, "HashSet") ||
        str.eq(name, "StrMap") || str.eq(name, "Dict") || str.eq(name, "Deque") ||
        str.eq(name, "BinaryHeap") || str.eq(name, "BitSet") || str.eq(name, "Html") ||
        str.eq(name, "UiNode") || str.eq(name, "App") || str.eq(name, "Window") ||
        str.eq(name, "Signal") || str.eq(name, "StrSignal") || str.eq(name, "UiCanvas") ||
        str.eq(name, "UiEvent") || str.eq(name, "Color") || str.eq(name, "Style") ||
        str.eq(name, "HttpServer") || str.eq(name, "Request") ||
        str.eq(name, "Response") || str.eq(name, "HttpResp") || str.eq(name, "JsonDoc") ||
        str.eq(name, "JsonBuilder") || str.eq(name, "TomlDoc") || str.eq(name, "TomlBuilder") ||
        str.eq(name, "YamlDoc") || str.eq(name, "YamlBuilder") || str.eq(name, "Regex") || str.eq(name, "Cli") ||
        str.eq(name, "Rng") || str.eq(name, "AtomicI64") || chk_is_simd_type_name(name)
}

fn chk_is_builtin_ns(name: str) -> bool {
    // Only prelude types (declared in `std.prelude`), core effect/runtime namespaces,
    // Wasm32 host namespaces, stdio builtins, and language keywords are globally ambient.
    // All other stdlib types MUST be imported from their owning `std.*` module!
    str.eq(name, "Vec") || str.eq(name, "Bytes") || str.eq(name, "StrVec") ||
        str.eq(name, "StringBuilder") || str.eq(name, "Arena") ||
        str.eq(name, "Clock") || str.eq(name, "task") || str.eq(name, "sim") ||
        str.eq(name, "wasm") || str.eq(name, "canvas") || str.eq(name, "dom") || str.eq(name, "mem") ||
        str.eq(name, "println") || str.eq(name, "print") || str.eq(name, "eprintln") || str.eq(name, "eprint") ||
        str.eq(name, "sizeof") || str.eq(name, "alignof") ||
        str.eq(name, "self") || str.eq(name, "Self") || str.eq(name, "_")
}

fn check_type_node(ty: i64) {
    if ty < 0 { return }
    let k: i64 = g_n_kind[ty]
    if k == NK_TY_REF { check_type_node(g_n_i1[ty]); return }
    if k == NK_TY_REFINED || k == NK_TY_SLICE || k == NK_TY_ARRAY { check_type_node(g_n_i0[ty]); return }
    if k == NK_TY_TUPLE {
        var i: i64 = 0
        while i < ast_clen(ty) { check_type_node(ast_child(ty, i)); i += 1 }
        return
    }
    if k == NK_TY_FN {
        var i: i64 = 0
        while i < ast_clen(ty) { check_type_node(ast_child(ty, i)); i += 1 }
        check_type_node(g_n_i0[ty])
        return
    }
    if k == NK_TY_PATH {
        var i: i64 = 0
        while i < ast_clen(ty) { check_type_node(ast_child(ty, i)); i += 1 }
        let full = g_n_s0.get(ty)
        let last = g_n_s1.get(ty)
        let st: i64 = g_n_start[ty]
        let en: i64 = g_n_end[ty]
        let dot = str.find(full, ".")
        if dot > 0 {
            let alias = str.slice(full, 0, dot)
            let tmod = mod_resolve_alias(g_cur_mod, alias)
            if tmod < 0 {
                diag_error(
                    "undefined_type",
                    str.concat("unknown module `", str.concat(alias, str.concat("` in type `", str.concat(full, "`")))),
                    st, en,
                    "import the module with `use`"
                )
            } else {
                let sym = mod_resolve_member(tmod, last)
                if sym < 0 {
                    diag_error(
                        "unknown_module_item",
                        str.concat("module `", str.concat(g_mod_key.get(tmod), str.concat("` has no type `", str.concat(last, "`")))),
                        st, en, ""
                    )
                } else if tmod != g_cur_mod && g_res_pub == 0 {
                    diag_error(
                        "private_item",
                        str.concat("type `", str.concat(last, str.concat("` in module `", str.concat(g_mod_key.get(tmod), "` is private")))),
                        st, en, "mark it `pub` to access from another module"
                    )
                }
            }
        } else if chk_is_module_owned_rt_type(last) {
            if mod_resolve_local(g_cur_mod, last) < 0 {
                diag_error(
                    "undefined_type",
                    str.concat("type `", str.concat(last, "` is not in scope")),
                    st, en,
                    "import it from its `std.*` module with `use`"
                )
            }
        }
    }
}

fn chk_resolve_struct_node(tname: str) -> i64 {
    if str.len(tname) == 0 { return -1 }
    let dot = str.find(tname, ".")
    if dot > 0 {
        let alias = str.slice(tname, 0, dot)
        let sname = str.slice(tname, dot + 1, str.len(tname))
        let tmod = mod_resolve_alias(g_cur_mod, alias)
        if tmod >= 0 {
            let sym = mod_resolve_member(tmod, sname)
            if sym >= 0 && g_n_kind[sym] == NK_STRUCT { return sym }
        }
        return -1
    }
    let sym = mod_resolve_local(g_cur_mod, tname)
    if sym >= 0 && g_n_kind[sym] == NK_STRUCT { return sym }
    -1
}

fn chk_find_struct_field(snode: i64, fname: str) -> i64 {
    if snode < 0 || g_n_kind[snode] != NK_STRUCT { return -1 }
    let n = ast_clen(snode)
    var i: i64 = 0
    while i < n {
        let f = ast_child(snode, i)
        if g_n_kind[f] == NK_FIELD && str.eq(g_n_s0.get(f), fname) { return f }
        i += 1
    }
    -1
}

fn chk_infer_expr_tname(e: i64) -> str {
    if e < 0 { return "" }
    let k: i64 = g_n_kind[e]
    if k == NK_STRUCT_LIT { return g_n_s0.get(e) }
    if k == NK_PATH {
        let idx = loc_find(g_n_s0.get(e))
        if idx >= 0 { return g_loc_tname.get(idx) }
        return ""
    }
    if k == NK_IF {
        let tb: i64 = g_n_i1[e]
        if tb >= 0 && g_n_i0[tb] >= 0 { return chk_infer_expr_tname(g_n_i0[tb]) }
        return ""
    }
    if k == NK_BLOCK {
        let t: i64 = g_n_i0[e]
        if t >= 0 { return chk_infer_expr_tname(t) }
        return ""
    }
    if k == NK_UNARY && (g_n_i0[e] == UOP_MUT || g_n_i0[e] == UOP_TAKE) {
        return chk_infer_expr_tname(g_n_i1[e])
    }
    if k == NK_FIELD_ACCESS {
        let base_tn = chk_infer_expr_tname(g_n_i0[e])
        if str.len(base_tn) > 0 {
            let snode = chk_resolve_struct_node(base_tn)
            let fnode = chk_find_struct_field(snode, g_n_s0.get(e))
            if fnode >= 0 { return chk_tname_from_type_node(g_n_i0[fnode]) }
        }
        return ""
    }
    if k == NK_CALL {
        let cal: i64 = g_n_i0[e]
        if cal >= 0 && g_n_kind[cal] == NK_PATH {
            let sym = mod_resolve_local(g_cur_mod, g_n_s0.get(cal))
            if sym >= 0 && g_n_kind[sym] == NK_FN {
                return chk_tname_from_type_node(g_n_i1[sym])
            }
        }
        return ""
    }
    if k == NK_BINARY {
        let lt = chk_infer_expr_tname(g_n_i1[e])
        if chk_is_simd_type_name(lt) { return lt }
        return chk_infer_expr_tname(g_n_i2[e])
    }
    if k == NK_METHOD_CALL {
        let r: i64 = g_n_i0[e]
        let mth = g_n_s0.get(e)
        if r >= 0 && g_n_kind[r] == NK_PATH {
            let rn = g_n_s0.get(r)
            if chk_is_simd_type_name(rn) { return rn }
            if str.eq(rn, "App") || str.eq(rn, "Signal") || str.eq(rn, "StrSignal") ||
                str.eq(rn, "Color") || str.eq(rn, "Style")
            {
                return rn
            }
            if loc_find(rn) < 0 {
                let tmod = mod_resolve_alias(g_cur_mod, rn)
                if tmod >= 0 {
                    let sym = mod_resolve_member(tmod, mth)
                    if sym >= 0 && g_n_kind[sym] == NK_FN {
                        return chk_tname_from_type_node(g_n_i1[sym])
                    }
                }
            }
        }
        let rt_rec = chk_infer_expr_tname(r)
        if str.eq(mth, "window") && str.eq(rt_rec, "App") { return "Window" }
        if str.eq(rt_rec, "Style") || str.eq(rt_rec, "Color") { return rt_rec }
        if chk_is_simd_type_name(rt_rec) {
            if str.eq(mth, "to_f32x8") { return "f32x8" }
            if str.eq(mth, "to_f32x16") { return "f32x16" }
            if str.eq(mth, "to_i32x8") { return "i32x8" }
            if str.eq(mth, "to_i32x16") { return "i32x16" }
            if str.eq(mth, "as_f32x8") { return "f32x8" }
            if str.eq(mth, "as_f32x16") { return "f32x16" }
            if str.eq(mth, "concat") {
                if str.eq(rt_rec, "u8x16") { return "u8x32" }
                if str.eq(rt_rec, "f32x8") { return "f32x16" }
            }
            if !str.eq(mth, "store") && !str.eq(mth, "store_vec") && !str.eq(mth, "reduce_add") &&
               !str.eq(mth, "reduce_min") && !str.eq(mth, "reduce_max") && !str.eq(mth, "lane") &&
               !str.eq(mth, "dot_i8") && !str.eq(mth, "dot_u8_i8") && !str.eq(mth, "sum_i8") &&
               !str.eq(mth, "dot_i8_vec") && !str.eq(mth, "dot_u8_i8_vec") &&
               !str.eq(mth, "dot_i8_vec16") && !str.eq(mth, "dot_u8_i8_vec16")
            {
                return rt_rec
            }
        }
        return ""
    }
    ""
}

fn chk_infer_expr_ty(e: i64) -> i64 {
    if e < 0 { return TY_ANY }
    let k: i64 = g_n_kind[e]
    if k == NK_LIT_INT || k == NK_LIT_CHAR || k == NK_LIT_BYTE { return TY_INT }
    if k == NK_LIT_FLOAT { return TY_FLOAT }
    if k == NK_LIT_BOOL || k == NK_IS { return TY_BOOL }
    if k == NK_LIT_STR || k == NK_LIT_CSTR || k == NK_LIT_TAGSTR || k == NK_INTERP_STR { return TY_STR }
    if k == NK_VIEW {
        if g_n_i0[e] == VIEW_UI { return TY_NAMED }
        return TY_STR
    }
    if k == NK_CLOSURE { return TY_FN }
    if k == NK_STRUCT_LIT || k == NK_ARRAY_LIT || k == NK_TUPLE || k == NK_LIT_BSTR { return TY_NAMED }
    if k == NK_CAST { return chk_ty_from_type_node(g_n_i1[e]) }
    if k == NK_PATH {
        let nm = g_n_s0.get(e)
        let idx = loc_find(nm)
        if idx >= 0 { return g_loc_ty[idx] }
        let sym = mod_resolve_local(g_cur_mod, nm)
        if sym >= 0 {
            let sk: i64 = g_n_kind[sym]
            if sk == NK_FN { return TY_FN }
            if sk == NK_CONST || sk == NK_STATIC {
                return g_global_ty.get_or(mod_key_of(g_res_mod, g_res_name), TY_ANY)
            }
        }
        return TY_ANY
    }
    if k == NK_UNARY {
        let op: i64 = g_n_i0[e]
        let it = chk_infer_expr_ty(g_n_i1[e])
        if op == UOP_NOT { return TY_BOOL }
        if op == UOP_BITNOT {
            if it == TY_SIMD { return TY_SIMD }
            return TY_INT
        }
        return it
    }
    if k == NK_FIELD_ACCESS {
        let base_tn = chk_infer_expr_tname(g_n_i0[e])
        if str.len(base_tn) > 0 {
            let snode = chk_resolve_struct_node(base_tn)
            let fnode = chk_find_struct_field(snode, g_n_s0.get(e))
            if fnode >= 0 { return chk_ty_from_type_node(g_n_i0[fnode]) }
        }
        return TY_ANY
    }
    if k == NK_BINARY {
        let op: i64 = g_n_i0[e]
        if op == BOP_COALESCE { return chk_infer_expr_ty(g_n_i1[e]) }
        if op >= BOP_EQ && op <= BOP_OR { return TY_BOOL }
        let lt = chk_infer_expr_ty(g_n_i1[e])
        let rt = chk_infer_expr_ty(g_n_i2[e])
        if lt == TY_SIMD || rt == TY_SIMD { return TY_SIMD }
        if op == BOP_ADD && lt == TY_STR && rt == TY_STR { return TY_STR }
        if lt == TY_FLOAT || rt == TY_FLOAT { return TY_FLOAT }
        if lt == TY_INT && rt == TY_INT { return TY_INT }
        return TY_ANY
    }
    if k == NK_CALL {
        let cal: i64 = g_n_i0[e]
        if cal >= 0 && g_n_kind[cal] == NK_PATH {
            let cn = g_n_s0.get(cal)
            if str.eq(cn, "sizeof") || str.eq(cn, "alignof") { return TY_INT }
            let sym = mod_resolve_local(g_cur_mod, cn)
            if sym >= 0 && g_n_kind[sym] == NK_FN {
                return chk_ty_from_type_node(g_n_i1[sym])
            }
        }
        return TY_ANY
    }
    if k == NK_METHOD_CALL {
        let r: i64 = g_n_i0[e]
        let mth = g_n_s0.get(e)
        if r >= 0 && g_n_kind[r] == NK_PATH {
            let rn = g_n_s0.get(r)
            if chk_is_simd_type_name(rn) && (str.eq(mth, "splat") || str.eq(mth, "zero") || str.eq(mth, "load") || str.eq(mth, "load_vec") || str.eq(mth, "load_str") ||
                str.eq(mth, "load_i8") || str.eq(mth, "load_u8") || str.eq(mth, "load_i16") || str.eq(mth, "load_u16") || str.eq(mth, "pack_i32x8"))
            {
                return TY_SIMD
            }
            if loc_find(rn) < 0 {
                let tmod = mod_resolve_alias(g_cur_mod, rn)
                if tmod >= 0 {
                    let sym = mod_resolve_member(tmod, mth)
                    if sym >= 0 && g_n_kind[sym] == NK_FN {
                        return chk_ty_from_type_node(g_n_i1[sym])
                    }
                }
            }
        }
        let rt = chk_infer_expr_ty(r)
        if rt == TY_SIMD {
            if str.eq(mth, "any") || str.eq(mth, "all") || str.eq(mth, "none") { return TY_BOOL }
            if str.eq(mth, "bitmask") || str.eq(mth, "movemask") || str.eq(mth, "count_ones") || str.eq(mth, "first_set") || str.eq(mth, "dot_i8") || str.eq(mth, "dot_u8_i8") || str.eq(mth, "sum_i8") { return TY_INT }
            if str.eq(mth, "reduce_add") || str.eq(mth, "reduce_min") || str.eq(mth, "reduce_max") || str.eq(mth, "lane") { return TY_ANY }
            if str.eq(mth, "store") || str.eq(mth, "store_vec") { return TY_ANY }
            return TY_SIMD
        }
        if str.eq(mth, "len") || str.eq(mth, "find") || str.eq(mth, "rfind") ||
            str.eq(mth, "byte_at") || str.eq(mth, "parse_i64") || str.eq(mth, "parse_i64_or") ||
            str.eq(mth, "get_i64") || str.eq(mth, "get_path_i64") || str.eq(mth, "status") ||
            str.eq(mth, "pos_count") || str.eq(mth, "child_count") || str.eq(mth, "diff_count")
        {
            if str.eq(mth, "status") && r >= 0 && g_n_kind[r] == NK_PATH && str.eq(g_n_s0.get(r), "Response") { return TY_NAMED }
            return TY_INT
        }
        if str.eq(mth, "is_empty") || str.eq(mth, "contains") || str.eq(mth, "starts_with") ||
            str.eq(mth, "ends_with") || str.eq(mth, "is_valid") || str.eq(mth, "is_match") ||
            str.eq(mth, "has_key") || str.eq(mth, "has") || str.eq(mth, "ok") ||
            str.eq(mth, "wants_help") || str.eq(mth, "wants_version") || str.eq(mth, "get_bool") ||
            str.eq(mth, "has_prop")
        {
            return TY_BOOL
        }
        if str.eq(mth, "trim") || str.eq(mth, "to_lower") || str.eq(mth, "to_upper") ||
            str.eq(mth, "replace") || str.eq(mth, "slice") || str.eq(mth, "strip_prefix") ||
            str.eq(mth, "strip_suffix") || str.eq(mth, "repeat") || str.eq(mth, "finish") ||
            str.eq(mth, "join") || str.eq(mth, "get_str") || str.eq(mth, "get_path") ||
            str.eq(mth, "to_str") || str.eq(mth, "body") || str.eq(mth, "param") ||
            str.eq(mth, "query") || str.eq(mth, "query_or") || str.eq(mth, "help_text")
        {
            return TY_STR
        }
        if str.eq(mth, "parse_f64") || str.eq(mth, "parse_f64_or") || str.eq(mth, "read_f32_le") || str.eq(mth, "read_f64_le") { return TY_FLOAT }
        return TY_ANY
    }
    if k == NK_IF {
        let tb: i64 = g_n_i1[e]
        if tb >= 0 && g_n_i0[tb] >= 0 { return chk_infer_expr_ty(g_n_i0[tb]) }
    }
    if k == NK_BLOCK {
        if g_n_i0[e] >= 0 { return chk_infer_expr_ty(g_n_i0[e]) }
    }
    TY_ANY
}

fn chk_types_compat(expected: i64, actual: i64) -> bool {
    if expected == TY_ANY || actual == TY_ANY { return true }
    expected == actual
}

fn loc_get_flags(idx: i64) -> i64 { g_loc_flags[idx] }

fn loc_find(name: str) -> i64 {
    var i: i64 = g_loc_flags.len() - 1
    while i >= 0 {
        if str.eq(g_loc_name.get(i), name) { return i }
        i -= 1
    }
    -1
}

fn has_effect_in_scope(eff: str) -> bool {
    if g_cur_fn_is_main_or_test != 0 { return true }
    var i: i64 = 0
    let n = g_cur_fn_effs.len()
    while i < n {
        let e = g_cur_fn_effs.get(i)
        if str.eq(e, eff) || str.eq(e, "IO") || str.eq(e, "All") { return true }
        i += 1
    }
    i = 0
    let m = g_active_with_effs.len()
    while i < m {
        let e = g_active_with_effs.get(i)
        if str.eq(e, eff) || str.eq(e, "IO") || str.eq(e, "All") { return true }
        i += 1
    }
    false
}

fn is_mutating_method(m: str) -> bool {
    str.eq(m, "push") || str.eq(m, "pop") || str.eq(m, "set") || str.eq(m, "clear") ||
        str.eq(m, "insert") || str.eq(m, "remove") || str.eq(m, "sort") ||
        str.eq(m, "push_str") || str.eq(m, "push_byte") || str.eq(m, "push_i64") ||
        str.eq(m, "push_f64") || str.eq(m, "push_bool") || str.eq(m, "push_null") ||
        str.eq(m, "push_raw") || str.eq(m, "push_slice") || str.eq(m, "push_u32_le") ||
        str.eq(m, "push_u16_le") || str.eq(m, "push_u64_le") || str.eq(m, "push_bytes") ||
        str.eq(m, "push_back") || str.eq(m, "push_front") || str.eq(m, "pop_back") ||
        str.eq(m, "pop_front") || str.eq(m, "reserve") || str.eq(m, "swap") ||
        str.eq(m, "reverse") || str.eq(m, "raw") || str.eq(m, "text") ||
        str.eq(m, "open") || str.eq(m, "elem") || str.eq(m, "link") ||
        str.eq(m, "island") || str.eq(m, "code_grace") || str.eq(m, "route") ||
        str.eq(m, "static_dir") || str.eq(m, "add") || str.eq(m, "store") ||
        str.eq(m, "begin_obj") || str.eq(m, "end_obj") || str.eq(m, "begin_arr") ||
        str.eq(m, "end_arr") || str.eq(m, "key") || str.eq(m, "kv_str") ||
        str.eq(m, "kv_i64") || str.eq(m, "kv_f64") || str.eq(m, "kv_bool") ||
        str.eq(m, "kv_null") || str.eq(m, "kv_raw") || str.eq(m, "flag") ||
        str.eq(m, "opt") || str.eq(m, "cors") || str.eq(m, "logger") ||
        str.eq(m, "post") || str.eq(m, "put") || str.eq(m, "patch") || str.eq(m, "delete") ||
        str.eq(m, "push_zeroed") || str.eq(m, "resize_zeroed") || str.eq(m, "set_len") ||
        str.eq(m, "write_u16_le") || str.eq(m, "write_u32_le") || str.eq(m, "write_u64_le") ||
        str.eq(m, "write_f32_le") || str.eq(m, "write_f64_le") || str.eq(m, "copy_from")
}

// ---------------------------------------------------------------------------
// Compile-Time Tagged String Validation (`re"..."`, `sql"..."`)
// ---------------------------------------------------------------------------
fn check_regex_literal(pat: str, st: i64, en: i64) {
    let n = str.len(pat)
    var paren: i64 = 0
    var in_class = false
    var i: i64 = 0
    while i < n {
        let c = str.byte_at(pat, i)
        if c == 92 { // backslash
            if i + 1 >= n {
                diag_error("invalid_regex", "trailing escape `\\` in regex literal", st, en, "")
                return
            }
            i += 2
            continue
        }
        if in_class {
            if c == 93 { in_class = false }
        } else {
            if c == 91 { in_class = true }
            else if c == 40 { paren += 1 }
            else if c == 41 {
                paren -= 1
                if paren < 0 {
                    diag_error("invalid_regex", "unmatched `)` in regex literal", st, en, "")
                    return
                }
            }
        }
        i += 1
    }
    if in_class {
        diag_error("invalid_regex", "unclosed character class `[` in regex literal", st, en, "")
    }
    if paren != 0 {
        diag_error("invalid_regex", "unclosed group `(` in regex literal", st, en, "")
    }
}

fn check_sql_literal(query: str, has_interp: i64, st: i64, en: i64) {
    if has_interp != 0 {
        // Verify no raw unparameterized `$` injection inside quotes
        let n = str.len(query)
        var in_sq = false
        var i: i64 = 0
        while i < n {
            let c = str.byte_at(query, i)
            if c == 39 { in_sq = !in_sq }
            if in_sq && c == 36 {
                diag_error("sql_injection", "interpolated variable inside SQL string quote risks SQL injection", st, en, "use parameterized `$$var` outside single quotes")
                return
            }
            i += 1
        }
    }
}

// ---------------------------------------------------------------------------
// Place Mutability, Borrow Root, and DBM Helpers
// ---------------------------------------------------------------------------
fn root_place_name(e: i64) -> str {
    if e < 0 { return "" }
    let k: i64 = g_n_kind[e]
    if k == NK_PATH { return g_n_s0.get(e) }
    if k == NK_FIELD_ACCESS { return root_place_name(g_n_i0[e]) }
    if k == NK_INDEX { return root_place_name(g_n_i0[e]) }
    if k == NK_UNARY && (g_n_i0[e] == UOP_MUT || g_n_i0[e] == UOP_TAKE) {
        return root_place_name(g_n_i1[e])
    }
    ""
}

// Exact place projection string for split-borrow checking (`p.x` vs `p.y` are disjoint!)
fn place_proj_key(e: i64) -> str {
    if e < 0 { return "" }
    let k: i64 = g_n_kind[e]
    if k == NK_PATH { return g_n_s0.get(e) }
    if k == NK_FIELD_ACCESS {
        let base = place_proj_key(g_n_i0[e])
        if str.len(base) == 0 { return "" }
        return str.concat(base, str.concat(".", g_n_s0.get(e)))
    }
    if k == NK_INDEX {
        // Borrowing an element `v[i]` borrows the entire backing container `v`
        return place_proj_key(g_n_i0[e])
    }
    if k == NK_UNARY && (g_n_i0[e] == UOP_MUT || g_n_i0[e] == UOP_TAKE) {
        return place_proj_key(g_n_i1[e])
    }
    ""
}

fn collect_ref_borrow_projs(init_e: i64) -> str {
    if init_e < 0 { return "" }
    let k: i64 = g_n_kind[init_e]
    if k == NK_UNARY && g_n_i0[init_e] == UOP_MUT {
        return collect_ref_borrow_projs(g_n_i1[init_e])
    }
    // Reborrow through an existing reference local `let &r2 = r1`: inherit r1's borrowed place(s)!
    if k == NK_PATH {
        let idx = loc_find(g_n_s0.get(init_e))
        if idx >= 0 && (g_loc_flags[idx] & LF_REF) != 0 {
            let bp = g_loc_borrow_proj.get(idx)
            if str.len(bp) > 0 { return bp }
        }
        return g_n_s0.get(init_e)
    }
    let pk = place_proj_key(init_e)
    if str.len(pk) > 0 { return pk }
    // Reference returned from a call `let &r = pick(a, b, cond)` -> borrows argument places
    if k == NK_CALL || k == NK_METHOD_CALL {
        var sb = StringBuilder.with_capacity(32)
        if k == NK_METHOD_CALL {
            let rp = place_proj_key(g_n_i0[init_e])
            if str.len(rp) > 0 && loc_find(root_place_name(g_n_i0[init_e])) >= 0 {
                sb.push_str(rp)
            }
        }
        let n = ast_clen(init_e)
        var i: i64 = 0
        while i < n {
            let av: i64 = g_n_i0[ast_child(init_e, i)]
            let ap = place_proj_key(av)
            if str.len(ap) > 0 && loc_find(root_place_name(av)) >= 0 {
                if sb.len() > 0 { sb.push_byte(44) }
                sb.push_str(ap)
            }
            i += 1
        }
        return sb.finish()
    }
    ""
}

fn places_overlap(a: str, b: str) -> bool {
    if str.len(a) == 0 || str.len(b) == 0 { return false }
    if str.eq(a, b) { return true }
    let ap = str.concat(a, ".")
    if str.starts_with(b, ap) { return true }
    let bp = str.concat(b, ".")
    if str.starts_with(a, bp) { return true }
    false
}

fn borrow_list_overlaps(proj_list: str, target_proj: str) -> bool {
    if str.len(proj_list) == 0 || str.len(target_proj) == 0 { return false }
    if str.find(proj_list, ",") < 0 {
        return places_overlap(proj_list, target_proj)
    }
    let parts = str.split(proj_list, ",")
    var i: i64 = 0
    while i < parts.len() {
        if places_overlap(parts.get(i), target_proj) { return true }
        i += 1
    }
    false
}

// Compute the last byte offset where `name` is referenced after `decl_end` inside `node`
// (respecting lexical shadowing in blocks, `for` headers, and closures).
fn find_last_use_after(node: i64, name: str, decl_end: i64) -> i64 {
    if node < 0 { return 0 }
    let k: i64 = g_n_kind[node]
    if k == NK_PATH {
        if g_n_start[node] > decl_end && str.eq(g_n_s0.get(node), name) {
            return g_n_end[node]
        }
        return 0
    }
    var best: i64 = 0
    if k == NK_BLOCK {
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let st = ast_child(node, i)
            let sk: i64 = g_n_kind[st]
            if (sk == NK_STMT_LET || sk == NK_STMT_VAR) && g_n_start[st] > decl_end && str.eq(g_n_s0.get(st), name) {
                let u0 = find_last_use_after(g_n_i1[st], name, decl_end)
                if u0 > best { best = u0 }
                // Shadowed for the remainder of this block
                return best
            }
            let u = find_last_use_after(st, name, decl_end)
            if u > best { best = u }
            i += 1
        }
        let tu = find_last_use_after(g_n_i0[node], name, decl_end)
        if tu > best { best = tu }
        return best
    }
    if k == NK_STMT_LET || k == NK_STMT_VAR {
        return find_last_use_after(g_n_i1[node], name, decl_end)
    }
    if k == NK_STMT_EXPR || k == NK_STMT_DEFER || k == NK_RETURN || k == NK_THROW ||
       k == NK_BECOME || k == NK_BREAK || k == NK_TRY || k == NK_COMPTIME ||
       k == NK_LOOP || k == NK_FIELD_ACCESS || k == NK_CAST || k == NK_IS ||
       k == NK_VNODE_TEXT || k == NK_VNODE_RAW || k == NK_VNODE_COMP ||
       k == NK_VNODE_STMT || k == NK_VNODE_CODE || k == NK_VATTR
    {
        return find_last_use_after(g_n_i0[node], name, decl_end)
    }
    if k == NK_STMT_ASSERT || k == NK_STMT_CHECK || k == NK_INDEX || k == NK_WHILE || k == NK_RANGE || k == NK_CATCH {
        let u0 = find_last_use_after(g_n_i0[node], name, decl_end)
        let u1 = find_last_use_after(g_n_i1[node], name, decl_end)
        if u0 > u1 { return u0 }
        return u1
    }
    if k == NK_FOR {
        let u0 = find_last_use_after(g_n_i0[node], name, decl_end)
        if g_n_start[node] > decl_end && str.eq(g_n_s0.get(node), name) { return u0 }
        let u1 = find_last_use_after(g_n_i1[node], name, decl_end)
        if u0 > u1 { return u0 }
        return u1
    }
    if k == NK_UNARY {
        return find_last_use_after(g_n_i1[node], name, decl_end)
    }
    if k == NK_BINARY || k == NK_ASSIGN {
        let u1 = find_last_use_after(g_n_i1[node], name, decl_end)
        let u2 = find_last_use_after(g_n_i2[node], name, decl_end)
        if u1 > u2 { return u1 }
        return u2
    }
    if k == NK_IF {
        let u0 = find_last_use_after(g_n_i0[node], name, decl_end)
        let u1 = find_last_use_after(g_n_i1[node], name, decl_end)
        let u2 = find_last_use_after(g_n_i2[node], name, decl_end)
        best = u0
        if u1 > best { best = u1 }
        if u2 > best { best = u2 }
        return best
    }
    if k == NK_MATCH {
        best = find_last_use_after(g_n_i0[node], name, decl_end)
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let arm = ast_child(node, i)
            let ug = find_last_use_after(g_n_i1[arm], name, decl_end)
            let ub = find_last_use_after(g_n_i2[arm], name, decl_end)
            if ug > best { best = ug }
            if ub > best { best = ub }
            i += 1
        }
        return best
    }
    if k == NK_CALL || k == NK_METHOD_CALL {
        best = find_last_use_after(g_n_i0[node], name, decl_end)
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let u = find_last_use_after(g_n_i0[ast_child(node, i)], name, decl_end)
            if u > best { best = u }
            i += 1
        }
        return best
    }
    if k == NK_WITH || k == NK_HANDLE {
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let u = find_last_use_after(ast_child(node, i), name, decl_end)
            if u > best { best = u }
            i += 1
        }
        let ub = find_last_use_after(g_n_i0[node], name, decl_end)
        if ub > best { best = ub }
        return best
    }
    if k == NK_CLOSURE {
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let p = ast_child(node, i)
            if g_n_kind[p] == NK_PARAM && str.eq(g_n_s0.get(p), name) { return 0 }
            i += 1
        }
        return find_last_use_after(g_n_i0[node], name, decl_end)
    }
    if k == NK_STRUCT_LIT || k == NK_ARRAY_LIT || k == NK_TUPLE || k == NK_INTERP_STR ||
       k == NK_VIEW || k == NK_VNODE_ELEM || k == NK_VNODE_IF || k == NK_VNODE_FOR
    {
        if k == NK_VNODE_IF || k == NK_VNODE_FOR {
            let u0 = find_last_use_after(g_n_i0[node], name, decl_end)
            if u0 > best { best = u0 }
        }
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let ch = ast_child(node, i)
            var u: i64 = 0
            if k == NK_STRUCT_LIT && g_n_kind[ch] == NK_ARG {
                u = find_last_use_after(g_n_i0[ch], name, decl_end)
            } else {
                u = find_last_use_after(ch, name, decl_end)
            }
            if u > best { best = u }
            i += 1
        }
        return best
    }
    0
}

fn ref_is_live_at(idx: i64, site_st: i64) -> bool {
    let lu: i64 = g_loc_last_use[idx]
    if lu <= 0 { return false }
    if site_st < lu { return true }
    // Loop-carried liveness: if declared before an active enclosing loop and used inside/after that loop
    let de: i64 = g_loc_decl_end[idx]
    var li: i64 = 0
    while li < g_loop_starts.len() {
        let lst: i64 = g_loop_starts[li]
        if de < lst && lu >= lst { return true }
        li += 1
    }
    false
}

// Verify no live local reference borrows a place overlapping `target` at mutation/move site `(st, en)`.
// When `only_mut_refs` is true (taking an immutable `&r`), only conflicts with existing live `var &` refs.
fn check_active_borrows(target: i64, only_mut_refs: bool, st: i64, en: i64) {
    let proj = place_proj_key(target)
    if str.len(proj) == 0 { return }
    let rroot = root_place_name(target)
    var i: i64 = 0
    let n = g_loc_flags.len()
    while i < n {
        let fl: i64 = g_loc_flags[i]
        if (fl & LF_REF) != 0 {
            let rname = g_loc_name.get(i)
            // Mutating through the reference itself (`r = 5`) does not conflict with `r`
            if !str.eq(rname, rroot) {
                if !only_mut_refs || (fl & LF_MUT) != 0 {
                    let bproj = g_loc_borrow_proj.get(i)
                    if borrow_list_overlaps(bproj, proj) && ref_is_live_at(i, st) {
                        diag_error(
                            "borrow_conflict",
                            str.concat("cannot mutate or re-borrow `", str.concat(proj, str.concat("` while reference `", str.concat(rname, "` is still live")))),
                            st, en,
                            "finish using the reference before mutating the borrowed value, or copy the value out first"
                        )
                        return
                    }
                }
            }
        }
        i += 1
    }
}

// ---------------------------------------------------------------------------
// Sound DBM Fact Invalidation Helpers
// ---------------------------------------------------------------------------
fn is_length_shrinking_method(m: str) -> bool {
    str.eq(m, "clear") || str.eq(m, "pop") || str.eq(m, "pop_back") ||
        str.eq(m, "pop_front") || str.eq(m, "remove") || str.eq(m, "truncate") ||
        str.eq(m, "resize") || str.eq(m, "drain") || str.eq(m, "set_len")
}

fn dbm_name_has(list: str, name: str) -> bool {
    if str.len(list) == 0 || str.len(name) == 0 { return false }
    if str.eq(list, name) { return true }
    if str.find(list, "|") < 0 { return false }
    let hay = str.concat("|", str.concat(list, "|"))
    let ned = str.concat("|", str.concat(name, "|"))
    str.find(hay, ned) >= 0
}

fn dbm_name_add(list: str, name: str) -> str {
    if str.len(name) == 0 { return list }
    if str.len(list) == 0 { return name }
    if dbm_name_has(list, name) { return list }
    str.concat(list, str.concat("|", name))
}

fn dbm_record_lt_len(lidx: i64, vname: str, span_w: i64) {
    let cur = g_loc_lt_len.get(lidx)
    if str.len(cur) == 0 || str.eq(cur, vname) {
        g_loc_lt_len.set(lidx, vname)
        if span_w > g_loc_headroom[lidx] { g_loc_headroom[lidx] = span_w }
    } else {
        g_loc_lt_len.set(lidx, dbm_name_add(cur, vname))
        if span_w < g_loc_headroom[lidx] { g_loc_headroom[lidx] = span_w }
    }
}

fn dbm_invalidate_vec_len(vname: str) {
    if str.len(vname) == 0 { return }
    var i: i64 = 0
    let n = g_loc_flags.len()
    while i < n {
        if dbm_name_has(g_loc_lt_len.get(i), vname) {
            g_loc_lt_len.set(i, "")
            g_loc_headroom[i] = 0
        }
        if dbm_name_has(g_loc_len_of.get(i), vname) { g_loc_len_of.set(i, "") }
        i += 1
    }
}

fn dbm_invalidate_vec_len_eq(vname: str) {
    if str.len(vname) == 0 { return }
    var i: i64 = 0
    let n = g_loc_flags.len()
    while i < n {
        if dbm_name_has(g_loc_len_of.get(i), vname) { g_loc_len_of.set(i, "") }
        i += 1
    }
}

fn dbm_invalidate_var_slot(idx: i64) {
    if idx < 0 || idx >= g_loc_flags.len() { return }
    g_loc_flags[idx] = g_loc_flags[idx] & ~LF_DBM_MASK
    g_loc_lt_len.set(idx, "")
    g_loc_headroom[idx] = 0
    g_loc_len_of.set(idx, "")
    let vname = g_loc_name.get(idx)
    dbm_invalidate_vec_len(vname)
}

fn dbm_invalidate_borrowed_targets(ref_idx: i64) {
    if ref_idx < 0 || ref_idx >= g_loc_flags.len() { return }
    if (g_loc_flags[ref_idx] & LF_REF) == 0 { return }
    let bproj = g_loc_borrow_proj.get(ref_idx)
    if str.len(bproj) == 0 { return }
    let parts = str.split(bproj, ",")
    var i: i64 = 0
    while i < parts.len() {
        let p = parts.get(i)
        let dot = str.find(p, ".")
        var rn = p
        if dot > 0 { rn = str.slice(p, 0, dot) }
        let tidx = loc_find(rn)
        if tidx >= 0 && tidx != ref_idx {
            dbm_invalidate_var_slot(tidx)
        }
        i += 1
    }
}

fn dbm_invalidate_var(vname: str) {
    if str.len(vname) == 0 { return }
    let idx = loc_find(vname)
    if idx >= 0 {
        dbm_invalidate_var_slot(idx)
        dbm_invalidate_borrowed_targets(idx)
    } else {
        dbm_invalidate_vec_len(vname)
    }
}

// Pre-scan a loop body before checking it so loop-carried mutations (e.g. `d = 0` or `v.clear()`
// occurring after a use inside a loop) invalidate stale DBM facts for all iterations.
fn dbm_prescan_loop_mutations(node: i64, limit: i64) {
    if node < 0 { return }
    let k: i64 = g_n_kind[node]
    if k == NK_ASSIGN {
        let target: i64 = g_n_i1[node]
        let aop: i64 = g_n_i0[node]
        let val: i64 = g_n_i2[node]
        let rn = root_place_name(target)
        let idx = loc_find(rn)
        if idx >= 0 && idx < limit {
            if aop == AOP_ADD && g_n_kind[target] == NK_PATH && is_expr_nonneg(val) {
                // `i += nonneg`: preserve LF_NONNEG, clear bounds/nonzero/const
                g_loc_flags[idx] = g_loc_flags[idx] & ~(LF_NONZERO | LF_POS | LF_HAS_CONST)
                g_loc_lt_len.set(idx, "")
                g_loc_headroom[idx] = 0
                g_loc_len_of.set(idx, "")
            } else if g_n_kind[target] == NK_INDEX {
                // Element write `arr[i] = v` never alters `arr.len()`
                dbm_invalidate_borrowed_targets(idx)
            } else {
                dbm_invalidate_var_slot(idx)
                dbm_invalidate_borrowed_targets(idx)
            }
        }
        dbm_prescan_loop_mutations(val, limit)
        return
    }
    if k == NK_METHOD_CALL {
        let recv: i64 = g_n_i0[node]
        let mname = g_n_s0.get(node)
        let rn = root_place_name(recv)
        if str.len(rn) > 0 {
            if is_length_shrinking_method(mname) {
                dbm_invalidate_vec_len(rn)
            } else if is_mutating_method(mname) {
                dbm_invalidate_vec_len_eq(rn)
            }
        }
        dbm_prescan_loop_mutations(recv, limit)
        let is_simd_inplace_store = (str.eq(mname, "store") || str.eq(mname, "store_vec")) && chk_is_simd_type_name(chk_infer_expr_tname(recv))
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let arg = ast_child(node, i)
            let av: i64 = g_n_i0[arg]
            if g_n_i1[arg] == PM_MUT && !is_simd_inplace_store {
                let arn = root_place_name(av)
                let aidx = loc_find(arn)
                if aidx >= 0 && aidx < limit {
                    dbm_invalidate_var_slot(aidx)
                    dbm_invalidate_borrowed_targets(aidx)
                }
            }
            dbm_prescan_loop_mutations(av, limit)
            i += 1
        }
        return
    }
    if k == NK_CALL {
        var fn_node: i64 = -1
        let cal: i64 = g_n_i0[node]
        if cal >= 0 && g_n_kind[cal] == NK_PATH {
            let sym = mod_resolve_local(g_cur_mod, g_n_s0.get(cal))
            if sym >= 0 && g_n_kind[sym] == NK_FN { fn_node = sym }
        }
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let arg = ast_child(node, i)
            let av: i64 = g_n_i0[arg]
            var is_mut_arg = g_n_i1[arg] == PM_MUT
            if !is_mut_arg && fn_node >= 0 {
                var pi: i64 = 0
                var pcnt: i64 = 0
                let fcl = ast_clen(fn_node)
                while pi < fcl {
                    let ch = ast_child(fn_node, pi)
                    if g_n_kind[ch] == NK_PARAM {
                        if pcnt == i {
                            if g_n_i0[ch] == PM_MUT { is_mut_arg = true }
                            break
                        }
                        pcnt += 1
                    }
                    pi += 1
                }
            }
            if is_mut_arg {
                let arn = root_place_name(av)
                let aidx = loc_find(arn)
                if aidx >= 0 && aidx < limit {
                    dbm_invalidate_var_slot(aidx)
                    dbm_invalidate_borrowed_targets(aidx)
                }
            }
            dbm_prescan_loop_mutations(av, limit)
            i += 1
        }
        return
    }
    if k == NK_BLOCK {
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n { dbm_prescan_loop_mutations(ast_child(node, i), limit); i += 1 }
        dbm_prescan_loop_mutations(g_n_i0[node], limit)
        return
    }
    if k == NK_STMT_LET || k == NK_STMT_VAR { dbm_prescan_loop_mutations(g_n_i1[node], limit); return }
    if k == NK_STMT_EXPR || k == NK_STMT_DEFER || k == NK_RETURN || k == NK_THROW ||
       k == NK_BECOME || k == NK_BREAK || k == NK_TRY || k == NK_LOOP || k == NK_WITH || k == NK_HANDLE
    {
        dbm_prescan_loop_mutations(g_n_i0[node], limit)
        return
    }
    if k == NK_WHILE || k == NK_FOR || k == NK_CATCH || k == NK_STMT_CHECK || k == NK_STMT_ASSERT {
        dbm_prescan_loop_mutations(g_n_i0[node], limit)
        dbm_prescan_loop_mutations(g_n_i1[node], limit)
        return
    }
    if k == NK_IF {
        dbm_prescan_loop_mutations(g_n_i0[node], limit)
        dbm_prescan_loop_mutations(g_n_i1[node], limit)
        dbm_prescan_loop_mutations(g_n_i2[node], limit)
        return
    }
    if k == NK_MATCH {
        dbm_prescan_loop_mutations(g_n_i0[node], limit)
        let n = ast_clen(node)
        var i: i64 = 0
        while i < n {
            let arm = ast_child(node, i)
            dbm_prescan_loop_mutations(g_n_i1[arm], limit)
            dbm_prescan_loop_mutations(g_n_i2[arm], limit)
            i += 1
        }
        return
    }
}

fn check_place_mutable(e: i64, st: i64, en: i64) {
    let rname = root_place_name(e)
    if str.len(rname) == 0 { return }
    let idx = loc_find(rname)
    if idx >= 0 {
        let fl: i64 = g_loc_flags[idx]
        if (fl & LF_MUT) == 0 {
            if (fl & LF_REF) != 0 {
                diag_error(
                    "cannot_mutate_ref",
                    str.concat("cannot mutate through immutable reference `", str.concat(rname, "`")),
                    st, en,
                    "bind a mutable reference (`var &r = mut place`) or clone explicitly"
                )
            } else {
                diag_error(
                    "cannot_mutate_immutable",
                    str.concat("cannot mutate immutable binding `", str.concat(rname, "` (declared with `let` or read-borrow parameter)")),
                    st, en,
                    str.concat("declare `", str.concat(rname, "` with `var` or take `mut`"))
                )
            }
        }
        return
    }
    // Check globals (`const` or immutable `static`) in current module or imports
    let gsym = mod_resolve_local(g_cur_mod, rname)
    if gsym >= 0 {
        let gm = g_global_mut.get_or(mod_key_of(g_res_mod, g_res_name), 0)
        if gm == 1 {
            diag_error(
                "cannot_mutate_immutable",
                str.concat("cannot mutate immutable global `", str.concat(rname, "`")),
                st, en,
                "declare with `static mut`"
            )
        }
    }
}

fn mark_moved(e: i64, st: i64, en: i64) {
    if e < 0 { return }
    if g_n_kind[e] == NK_PATH {
        let name = g_n_s0.get(e)
        let idx = loc_find(name)
        if idx >= 0 {
            let fl = loc_get_flags(idx)
            if (fl & LF_MOVED) != 0 {
                diag_error("use_after_move", str.concat("use of moved value `", str.concat(name, "`")), st, en, "")
            } else {
                g_loc_flags[idx] = fl | LF_MOVED
            }
        }
    }
}

// Check if `e` is `<vec>.len()` and return `<vec>`, else `""`
fn expr_len_of_vec(e: i64) -> str {
    if e < 0 { return "" }
    let k: i64 = g_n_kind[e]
    if k == NK_METHOD_CALL && str.eq(g_n_s0.get(e), "len") && ast_clen(e) == 0 {
        let r: i64 = g_n_i0[e]
        if r >= 0 && g_n_kind[r] == NK_PATH { return g_n_s0.get(r) }
    }
    if k == NK_PATH {
        let idx = loc_find(g_n_s0.get(e))
        if idx >= 0 { return g_loc_len_of.get(idx) }
    }
    ""
}

// Extract DBM guard facts from a boolean condition `cond` (for `if cond { ... }`, `while cond { ... }`, `check cond else ...`)
// Records proven facts into the current local variable table!
fn apply_dbm_guard(cond: i64) {
    if cond < 0 { return }
    let k: i64 = g_n_kind[cond]
    // Unwrap `hint.likely(c)` / `hint.unlikely(c)` / `likely(c)` / `unlikely(c)`
    if k == NK_METHOD_CALL && ast_clen(cond) == 1 && (str.eq(g_n_s0.get(cond), "likely") || str.eq(g_n_s0.get(cond), "unlikely")) {
        apply_dbm_guard(g_n_i0[ast_child(cond, 0)])
        return
    }
    if k == NK_CALL && ast_clen(cond) == 1 {
        let cal: i64 = g_n_i0[cond]
        if cal >= 0 && g_n_kind[cal] == NK_PATH && (str.eq(g_n_s0.get(cal), "likely") || str.eq(g_n_s0.get(cal), "unlikely")) {
            apply_dbm_guard(g_n_i0[ast_child(cond, 0)])
            return
        }
    }
    if k != NK_BINARY { return }
    let op: i64 = g_n_i0[cond]
    let lhs: i64 = g_n_i1[cond]
    let rhs: i64 = g_n_i2[cond]

    if op == BOP_AND {
        apply_dbm_guard(lhs)
        apply_dbm_guard(rhs)
        return
    }
    if lhs < 0 || rhs < 0 { return }

    // `i < v.len()` or `i < n` where `n <= v.len()`; `end <= v.len()` records upper-bound alias!
    if (op == BOP_LT || op == BOP_LE) && g_n_kind[lhs] == NK_PATH {
        let lname = g_n_s0.get(lhs)
        let lidx = loc_find(lname)
        if lidx >= 0 {
            let vname = expr_len_of_vec(rhs)
            if str.len(vname) > 0 {
                if op == BOP_LT {
                    dbm_record_lt_len(lidx, vname, 1)
                } else {
                    g_loc_len_of.set(lidx, dbm_name_add(g_loc_len_of.get(lidx), vname))
                }
            }
        }
    }
    // `i + K <= v.len()` / `i + K < v.len()` (proves wide/SIMD span `[i .. i + K)` in bounds!)
    if (op == BOP_LE || op == BOP_LT) && g_n_kind[lhs] == NK_BINARY && g_n_i0[lhs] == BOP_ADD {
        let bl: i64 = g_n_i1[lhs]
        let br: i64 = g_n_i2[lhs]
        if bl >= 0 && br >= 0 && g_n_kind[bl] == NK_PATH && g_n_kind[br] == NK_LIT_INT {
            var span_w: i64 = g_n_i0[br]
            if op == BOP_LT { span_w += 1 }
            if span_w >= 1 {
                let lidx = loc_find(g_n_s0.get(bl))
                let vname = expr_len_of_vec(rhs)
                if lidx >= 0 && str.len(vname) > 0 {
                    dbm_record_lt_len(lidx, vname, span_w)
                }
            }
        }
    }
    // `i >= 0` -> nonneg
    if op == BOP_GE && g_n_kind[lhs] == NK_PATH && g_n_kind[rhs] == NK_LIT_INT && g_n_i0[rhs] >= 0 {
        let lidx = loc_find(g_n_s0.get(lhs))
        if lidx >= 0 {
            let fl = loc_get_flags(lidx)
            g_loc_flags[lidx] = fl | LF_NONNEG
            if g_n_i0[rhs] > 0 {
                g_loc_flags[lidx] = fl | LF_NONNEG | LF_POS | LF_NONZERO
            }
        }
    }
    // `i > 0` -> pos & nonneg & nonzero
    if op == BOP_GT && g_n_kind[lhs] == NK_PATH && g_n_kind[rhs] == NK_LIT_INT && g_n_i0[rhs] >= 0 {
        let lidx = loc_find(g_n_s0.get(lhs))
        if lidx >= 0 {
            let fl = loc_get_flags(lidx)
            g_loc_flags[lidx] = fl | LF_NONNEG | LF_POS | LF_NONZERO
        }
    }
    // `d != 0` -> nonzero
    if op == BOP_NE && g_n_kind[lhs] == NK_PATH && g_n_kind[rhs] == NK_LIT_INT && g_n_i0[rhs] == 0 {
        let lidx = loc_find(g_n_s0.get(lhs))
        if lidx >= 0 {
            g_loc_flags[lidx] = g_loc_flags[lidx] | LF_NONZERO
        }
    }
    // `0 <= i` / `0 < d`
    if (op == BOP_LE || op == BOP_LT) && g_n_kind[lhs] == NK_LIT_INT && g_n_i0[lhs] >= 0 && g_n_kind[rhs] == NK_PATH {
        let ridx = loc_find(g_n_s0.get(rhs))
        if ridx >= 0 {
            var fl = loc_get_flags(ridx) | LF_NONNEG
            if op == BOP_LT || g_n_i0[lhs] > 0 { fl = fl | LF_POS | LF_NONZERO }
            g_loc_flags[ridx] = fl
        }
    }
}

// Extract DBM guard facts from the NEGATION of `cond` (after `if cond { return/break/continue/throw }`).
fn apply_dbm_neg_guard(cond: i64) {
    if cond < 0 { return }
    let k: i64 = g_n_kind[cond]
    if k == NK_METHOD_CALL && ast_clen(cond) == 1 && (str.eq(g_n_s0.get(cond), "likely") || str.eq(g_n_s0.get(cond), "unlikely")) {
        apply_dbm_neg_guard(g_n_i0[ast_child(cond, 0)])
        return
    }
    if k == NK_UNARY && g_n_i0[cond] == UOP_NOT {
        apply_dbm_guard(g_n_i1[cond])
        return
    }
    if k != NK_BINARY { return }
    let op: i64 = g_n_i0[cond]
    let lhs: i64 = g_n_i1[cond]
    let rhs: i64 = g_n_i2[cond]
    if op == BOP_OR {
        apply_dbm_neg_guard(lhs)
        apply_dbm_neg_guard(rhs)
        return
    }
    if lhs < 0 || rhs < 0 { return }
    // `!(i >= n)` => `i < n`; `!(end > n)` => `end <= n`
    if (op == BOP_GE || op == BOP_GT) && g_n_kind[lhs] == NK_PATH {
        let lidx = loc_find(g_n_s0.get(lhs))
        let vname = expr_len_of_vec(rhs)
        if lidx >= 0 && str.len(vname) > 0 {
            if op == BOP_GE {
                dbm_record_lt_len(lidx, vname, 1)
            } else {
                g_loc_len_of.set(lidx, dbm_name_add(g_loc_len_of.get(lidx), vname))
            }
        }
    }
    // `!(i + K > n)` => `i + K <= n`; `!(i + K >= n)` => `i + K < n`
    if (op == BOP_GT || op == BOP_GE) && g_n_kind[lhs] == NK_BINARY && g_n_i0[lhs] == BOP_ADD {
        let bl: i64 = g_n_i1[lhs]
        let br: i64 = g_n_i2[lhs]
        if bl >= 0 && br >= 0 && g_n_kind[bl] == NK_PATH && g_n_kind[br] == NK_LIT_INT {
            var span_w: i64 = g_n_i0[br]
            if op == BOP_GE { span_w += 1 }
            if span_w >= 1 {
                let lidx = loc_find(g_n_s0.get(bl))
                let vname = expr_len_of_vec(rhs)
                if lidx >= 0 && str.len(vname) > 0 {
                    dbm_record_lt_len(lidx, vname, span_w)
                }
            }
        }
    }
    // `!(i < 0)` => `i >= 0`; `!(i <= 0)` => `i > 0`
    if (op == BOP_LT || op == BOP_LE) && g_n_kind[lhs] == NK_PATH && g_n_kind[rhs] == NK_LIT_INT && g_n_i0[rhs] >= 0 {
        let lidx = loc_find(g_n_s0.get(lhs))
        if lidx >= 0 {
            var fl = loc_get_flags(lidx) | LF_NONNEG
            if op == BOP_LE || g_n_i0[rhs] > 0 { fl = fl | LF_POS | LF_NONZERO }
            g_loc_flags[lidx] = fl
        }
    }
    // `!(d == 0)` => `d != 0`
    if op == BOP_EQ && g_n_kind[lhs] == NK_PATH && g_n_kind[rhs] == NK_LIT_INT && g_n_i0[rhs] == 0 {
        let lidx = loc_find(g_n_s0.get(lhs))
        if lidx >= 0 { g_loc_flags[lidx] = g_loc_flags[lidx] | LF_NONZERO }
    }
}

fn expr_always_exits(e: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_RETURN || k == NK_BREAK || k == NK_CONTINUE || k == NK_THROW || k == NK_BECOME { return true }
    if k == NK_STMT_EXPR { return expr_always_exits(g_n_i0[e]) }
    if k == NK_BLOCK {
        let n = ast_clen(e)
        var i: i64 = 0
        while i < n {
            if expr_always_exits(ast_child(e, i)) { return true }
            i += 1
        }
        return expr_always_exits(g_n_i0[e])
    }
    false
}

fn is_expr_nonneg(e: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_LIT_INT { return g_n_i0[e] >= 0 }
    if k == NK_PATH {
        let idx = loc_find(g_n_s0.get(e))
        if idx >= 0 { return (g_loc_flags[idx] & LF_NONNEG) != 0 }
    }
    if k == NK_METHOD_CALL && str.eq(g_n_s0.get(e), "len") { return true }
    false
}

fn is_expr_nonzero(e: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_LIT_INT { return g_n_i0[e] != 0 }
    if k == NK_UNARY && g_n_i0[e] == UOP_NEG {
        let inner: i64 = g_n_i1[e]
        if inner >= 0 && g_n_kind[inner] == NK_LIT_INT { return g_n_i0[inner] != 0 }
    }
    if k == NK_PATH {
        let idx = loc_find(g_n_s0.get(e))
        if idx >= 0 { return (g_loc_flags[idx] & LF_NONZERO) != 0 }
    }
    false
}

// Check if span `[index .. index + width)` on `base` is DBM-proved in bounds!
fn try_prove_span(id: i64, base: i64, index: i64, width: i64) {
    if base < 0 || index < 0 || width <= 0 { return }
    var b: i64 = base
    if g_n_kind[b] == NK_UNARY && g_n_i0[b] == UOP_MUT { b = g_n_i1[b] }
    if b < 0 || g_n_kind[b] != NK_PATH { return }
    let vname = g_n_s0.get(b)
    if g_n_kind[index] == NK_PATH {
        let idx = loc_find(g_n_s0.get(index))
        if idx >= 0 {
            let fl: i64 = g_loc_flags[idx]
            if (fl & LF_NONNEG) != 0 && dbm_name_has(g_loc_lt_len.get(idx), vname) && g_loc_headroom[idx] >= width {
                g_proved_bounds.insert(ast_span_key(id))
            }
        }
        return
    }
    // Also prove `base[i + C]` when `0 <= C` and `i` has headroom `>= C + width`!
    if g_n_kind[index] == NK_BINARY && g_n_i0[index] == BOP_ADD {
        let il: i64 = g_n_i1[index]
        let ir: i64 = g_n_i2[index]
        if il >= 0 && ir >= 0 && g_n_kind[il] == NK_PATH && g_n_kind[ir] == NK_LIT_INT && g_n_i0[ir] >= 0 {
            let need: i64 = g_n_i0[ir] + width
            let idx = loc_find(g_n_s0.get(il))
            if idx >= 0 {
                let fl: i64 = g_loc_flags[idx]
                if (fl & LF_NONNEG) != 0 && dbm_name_has(g_loc_lt_len.get(idx), vname) && g_loc_headroom[idx] >= need {
                    g_proved_bounds.insert(ast_span_key(id))
                }
            }
        }
    }
}

// Check if `base[index]` is DBM-proved in bounds (`0 <= index < base.len()`)!
fn try_prove_index(id: i64, base: i64, index: i64) {
    try_prove_span(id, base, index, 1)
}

// ---------------------------------------------------------------------------
// Statement & Expression Checking
// ---------------------------------------------------------------------------
fn check_block_with_void(blk: i64, discard_tail: bool) {
    if blk < 0 { return }
    let mark = g_loc_flags.len()
    let n = ast_clen(blk)
    var i: i64 = 0
    while i < n {
        check_stmt(ast_child(blk, i))
        i += 1
    }
    let tail: i64 = g_n_i0[blk]
    if tail >= 0 {
        check_expr(tail, discard_tail)
    }
    loc_truncate(mark)
    g_cur_fn_body = -1
    g_loop_starts.clear()
}

fn check_block(blk: i64) {
    check_block_with_void(blk, false)
}

fn check_stmt(st_id: i64) {
    if st_id < 0 { return }
    let k: i64 = g_n_kind[st_id]
    if k == NK_STMT_LET || k == NK_STMT_VAR {
        let init_e: i64 = g_n_i1[st_id]
        if init_e >= 0 { check_expr(init_e, false) }

        let bname = g_n_s0.get(st_id)
        let is_ref: i64 = g_n_i2[st_id]
        let ty_node: i64 = g_n_i0[st_id]
        check_type_node(ty_node)
        var fl: i64 = 0
        if k == NK_STMT_VAR { fl = fl | LF_MUT }
        if is_ref != 0 { fl = fl | LF_REF }

        // Check if init is a known nonneg / nonzero / const / vec.len()
        var prov: str = ""
        var len_of: str = ""
        var cval: i64 = 0
        if init_e >= 0 {
            if is_expr_nonneg(init_e) { fl = fl | LF_NONNEG }
            if is_expr_nonzero(init_e) { fl = fl | LF_NONZERO }
            if g_n_kind[init_e] == NK_LIT_INT {
                cval = g_n_i0[init_e]
                fl = fl | LF_HAS_CONST
                if cval > 0 { fl = fl | LF_POS }
            }
            len_of = expr_len_of_vec(init_e)
            // Provenance & active-borrow tracking for `let &r = place` / `var &r = mut place`
            if is_ref != 0 || (ty_node >= 0 && g_n_kind[ty_node] == NK_TY_REF) {
                check_active_borrows(init_e, k == NK_STMT_LET, g_n_start[st_id], g_n_end[st_id])
                let rn = root_place_name(init_e)
                if str.len(rn) > 0 {
                    let ridx = loc_find(rn)
                    if ridx >= 0 {
                        if (g_loc_flags[ridx] & LF_REF) != 0 && str.len(g_loc_prov.get(ridx)) > 0 {
                            prov = g_loc_prov.get(ridx)
                        } else if (g_loc_flags[ridx] & LF_PARAM) == 0 {
                            prov = rn // points to a local variable!
                        }
                    }
                }
            }
        }
        // Refined type check `{ x: T | pred }`
        if ty_node >= 0 && g_n_kind[ty_node] == NK_TY_REFINED {
            g_proved_refines += 1
        }
        var decl_ty = chk_ty_from_type_node(ty_node)
        let init_ty = chk_infer_expr_ty(init_e)
        if decl_ty != TY_ANY && init_ty != TY_ANY && !chk_types_compat(decl_ty, init_ty) {
            diag_error(
                "type_mismatch",
                str.concat("type mismatch: expected `", str.concat(chk_ty_label(decl_ty), str.concat("`, found `", str.concat(chk_ty_label(init_ty), "`")))),
                g_n_start[st_id], g_n_end[st_id],
                ""
            )
        }
        var final_ty = decl_ty
        if final_ty == TY_ANY { final_ty = init_ty }
        var final_tname = chk_tname_from_type_node(ty_node)
        if str.len(final_tname) == 0 { final_tname = chk_infer_expr_tname(init_e) }
        let pat_node: i64 = g_n_i3[st_id]
        if pat_node >= 0 && g_n_kind[pat_node] == NK_PAT_TUPLE {
            bind_pattern_locals(pat_node)
        } else if str.len(bname) > 0 {
            loc_push_ty(bname, fl, prov, "", len_of, cval, final_ty, final_tname)
            if (fl & LF_REF) != 0 && init_e >= 0 {
                let lidx = g_loc_flags.len() - 1
                let bprojs = collect_ref_borrow_projs(init_e)
                let de: i64 = g_n_end[st_id]
                let lu = find_last_use_after(g_cur_fn_body, bname, de)
                g_loc_borrow_proj.set(lidx, bprojs)
                g_loc_decl_end[lidx] = de
                g_loc_last_use[lidx] = lu
            }
        }
        return
    }
    if k == NK_STMT_EXPR {
        let e: i64 = g_n_i0[st_id]
        check_expr(e, true)
        return
    }
    if k == NK_STMT_DEFER {
        check_expr(g_n_i0[st_id], true)
        return
    }
    if k == NK_STMT_CHECK {
        let cond: i64 = g_n_i0[st_id]
        let else_e: i64 = g_n_i1[st_id]
        check_expr(cond, false)
        check_expr(else_e, false)
        // After `check cond else return/throw/break`, `cond` holds for the rest of the block!
        apply_dbm_guard(cond)
        return
    }
    if k == NK_STMT_ASSERT {
        let cond: i64 = g_n_i0[st_id]
        check_expr(cond, false)
        let msg: i64 = g_n_i1[st_id]
        if msg >= 0 { check_expr(msg, false) }
        apply_dbm_guard(cond)
        return
    }
}

fn check_view_node(vn: i64, is_html: bool) {
    if vn < 0 { return }
    let k: i64 = g_n_kind[vn]
    if k == NK_VNODE_ELEM {
        let tag = g_n_s0.get(vn)
        let nattr: i64 = g_n_i0[vn]
        let total = ast_clen(vn)
        if is_html && is_void_html_tag(tag) && total > nattr {
            diag_error(
                "void_html_children",
                str.concat("HTML void element `<", str.concat(tag, ">` cannot have child nodes")),
                g_n_start[vn], g_n_end[vn],
                "remove the `{ ... }` body on void elements"
            )
        }
        var i: i64 = 0
        while i < nattr {
            let attr = ast_child(vn, i)
            let av: i64 = g_n_i0[attr]
            if av >= 0 { check_expr(av, false) }
            i += 1
        }
        while i < total {
            check_view_node(ast_child(vn, i), is_html)
            i += 1
        }
        return
    }
    if k == NK_VNODE_TEXT || k == NK_VNODE_RAW || k == NK_VNODE_COMP || k == NK_VNODE_CODE {
        check_expr(g_n_i0[vn], false)
        return
    }
    if k == NK_VNODE_IF {
        check_expr(g_n_i0[vn], false)
        let total = ast_clen(vn)
        var i: i64 = 0
        while i < total {
            check_view_node(ast_child(vn, i), is_html)
            i += 1
        }
        return
    }
    if k == NK_VNODE_FOR {
        check_expr(g_n_i0[vn], false)
        let mark = g_loc_flags.len()
        loc_push(g_n_s0.get(vn), LF_NONNEG, "", "", "", 0)
        let total = ast_clen(vn)
        var i: i64 = 0
        while i < total {
            check_view_node(ast_child(vn, i), is_html)
            i += 1
        }
        loc_truncate(mark)
        return
    }
    if k == NK_VNODE_STMT {
        check_stmt(g_n_i0[vn])
        return
    }
}

fn check_effect_requirement(eff: str, who: str, st: i64, en: i64) {
    if !has_effect_in_scope(eff) {
        diag_error(
            "unhandled_effect",
            str.concat("calling `", str.concat(who, str.concat("` requires effect `", str.concat(eff, "`, which is not in scope")))),
            st, en,
            str.concat("add `with ", str.concat(eff, "` to this function or handle it in a `with ... { ... }` block"))
        )
    }
}

fn check_builtin_effect_call(full_name: str, st: i64, en: i64) {
    if str.eq(full_name, "fs.read_text") || str.eq(full_name, "fs.read_bytes") {
        check_effect_requirement("fs.Read", full_name, st, en)
    } else if str.eq(full_name, "fs.write_text") || str.eq(full_name, "fs.write_bytes") {
        check_effect_requirement("fs.Write", full_name, st, en)
    } else if str.eq(full_name, "Clock.now") {
        check_effect_requirement("Clock", full_name, st, en)
    } else if str.eq(full_name, "net.get") || str.eq(full_name, "net.post") {
        check_effect_requirement("net.Http", full_name, st, en)
    }
}

fn check_expr(e: i64, discarded: bool) {
    if e < 0 { return }
    let k: i64 = g_n_kind[e]
    let st: i64 = g_n_start[e]
    let en: i64 = g_n_end[e]

    if k == NK_LIT_TAGSTR {
        let tag = g_n_s1.get(e)
        let body = g_n_s0.get(e)
        if str.eq(tag, "re") { check_regex_literal(body, st, en) }
        else if str.eq(tag, "sql") { check_sql_literal(body, g_n_i0[e], st, en) }
        return
    }

    if k == NK_INTERP_STR {
        let n = ast_clen(e)
        var i: i64 = 0
        while i < n { check_expr(ast_child(e, i), false); i += 1 }
        return
    }

    if k == NK_PATH {
        let name = g_n_s0.get(e)
        let idx = loc_find(name)
        if idx >= 0 {
            if (g_loc_flags[idx] & LF_MOVED) != 0 {
                diag_error("use_after_move", str.concat("use of moved value `", str.concat(name, "`")), st, en, "")
            }
            return
        }
        if mod_resolve_local(g_cur_mod, name) >= 0 { return }
        if mod_resolve_alias(g_cur_mod, name) >= 0 { return }
        if mod_resolve_variant_in_mod(g_cur_mod, name) >= 0 { return }
        if str.eq(name, "__rt") && chk_is_std_mod(g_cur_mod) { return }
        if chk_is_builtin_ns(name) { return }
        var hint: str = "declare it locally or import it with `use`"
        if chk_is_module_owned_rt_type(name) {
            hint = "import it from its `std.*` module with `use`"
        }
        diag_error(
            "undefined_name",
            str.concat("undefined identifier `", str.concat(name, "`")),
            st, en,
            hint
        )
        return
    }

    if k == NK_UNARY {
        let op: i64 = g_n_i0[e]
        let inner: i64 = g_n_i1[e]
        check_expr(inner, false)
        if op == UOP_TAKE { mark_moved(inner, st, en) }
        else if op == UOP_MUT { check_place_mutable(inner, st, en) }
        else if op == UOP_NOT {
            let it = chk_infer_expr_ty(inner)
            if it != TY_ANY && it != TY_BOOL {
                diag_error("type_mismatch", str.concat("cannot apply `!` to `", str.concat(chk_ty_label(it), "`")), st, en, "")
            }
        }
        return
    }

    if k == NK_BINARY {
        let op: i64 = g_n_i0[e]
        let lhs: i64 = g_n_i1[e]
        let rhs: i64 = g_n_i2[e]
        check_expr(lhs, false)
        if op == BOP_AND {
            // Short-circuit `lhs && rhs`: narrow DBM facts from `lhs` while checking `rhs`!
            let nloc = g_loc_flags.len()
            var sv_fl = Vec.with_capacity(nloc)
            var sv_lt = StrVec.with_capacity(nloc)
            var sv_hr = Vec.with_capacity(nloc)
            var sv_lo = StrVec.with_capacity(nloc)
            var si: i64 = 0
            while si < nloc {
                sv_fl.push(g_loc_flags[si])
                sv_lt.push(g_loc_lt_len.get(si))
                sv_hr.push(g_loc_headroom[si])
                sv_lo.push(g_loc_len_of.get(si))
                si += 1
            }
            apply_dbm_guard(lhs)
            check_expr(rhs, false)
            si = 0
            while si < nloc {
                g_loc_flags[si] = sv_fl[si]
                g_loc_lt_len.set(si, sv_lt.get(si))
                g_loc_headroom[si] = sv_hr[si]
                g_loc_len_of.set(si, sv_lo.get(si))
                si += 1
            }
        } else {
            check_expr(rhs, false)
        }
        let lt = chk_infer_expr_ty(lhs)
        let rt = chk_infer_expr_ty(rhs)
        if op == BOP_ADD {
            if lt != TY_ANY && rt != TY_ANY && lt != TY_SIMD && rt != TY_SIMD {
                let both_str = lt == TY_STR && rt == TY_STR
                let both_num = (lt == TY_INT || lt == TY_FLOAT) && (rt == TY_INT || rt == TY_FLOAT)
                if !both_str && !both_num {
                    diag_error("type_mismatch", str.concat("cannot apply `+` to `", str.concat(chk_ty_label(lt), str.concat("` and `", str.concat(chk_ty_label(rt), "`")))), st, en, "")
                }
            }
        } else if op == BOP_SUB || op == BOP_MUL || op == BOP_DIV || op == BOP_MOD {
            if lt != TY_SIMD && rt != TY_SIMD &&
                ((lt != TY_ANY && lt != TY_INT && lt != TY_FLOAT) || (rt != TY_ANY && rt != TY_INT && rt != TY_FLOAT))
            {
                diag_error("type_mismatch", str.concat("arithmetic operator requires numeric operands, found `", str.concat(chk_ty_label(lt), str.concat("` and `", str.concat(chk_ty_label(rt), "`")))), st, en, "")
            }
        }
        if (op == BOP_DIV || op == BOP_MOD) && is_expr_nonzero(rhs) {
            g_proved_div0.insert(ast_span_key(e))
        }
        return
    }

    if k == NK_ASSIGN {
        let target: i64 = g_n_i1[e]
        let val: i64 = g_n_i2[e]
        check_expr(val, false)
        check_place_mutable(target, g_n_start[target], g_n_end[target])
        check_active_borrows(target, false, g_n_start[target], g_n_end[target])
        let vt = chk_infer_expr_ty(val)
        // Update DBM facts and check type on re-assignment to local variable
        if target >= 0 && g_n_kind[target] == NK_PATH {
            let vname = g_n_s0.get(target)
            let idx = loc_find(vname)
            if idx >= 0 {
                let aop: i64 = g_n_i0[e]
                let tt: i64 = g_loc_ty[idx]
                if aop == AOP_ASSIGN && tt != TY_ANY && vt != TY_ANY && !chk_types_compat(tt, vt) {
                    diag_error(
                        "type_mismatch",
                        str.concat("cannot assign `", str.concat(chk_ty_label(vt), str.concat("` to variable of type `", str.concat(chk_ty_label(tt), "`")))),
                        st, en, ""
                    )
                }
                if aop == AOP_ASSIGN {
                    var fl = loc_get_flags(idx) & ~(LF_MOVED | LF_DBM_MASK)
                    if is_expr_nonneg(val) { fl = fl | LF_NONNEG }
                    if is_expr_nonzero(val) { fl = fl | LF_NONZERO }
                    if g_n_kind[val] == NK_LIT_INT {
                        let cv: i64 = g_n_i0[val]
                        fl = fl | LF_HAS_CONST
                        g_loc_const[idx] = cv
                        if cv > 0 { fl = fl | LF_POS }
                    }
                    g_loc_flags[idx] = fl
                    g_loc_lt_len.set(idx, "")
                    g_loc_headroom[idx] = 0
                    g_loc_len_of.set(idx, expr_len_of_vec(val))
                    dbm_invalidate_vec_len(vname)
                } else if aop == AOP_ADD {
                    var fl = loc_get_flags(idx) & ~(LF_NONZERO | LF_POS | LF_HAS_CONST)
                    if !is_expr_nonneg(val) { fl = fl & ~LF_NONNEG }
                    g_loc_flags[idx] = fl
                    g_loc_lt_len.set(idx, "")
                    g_loc_headroom[idx] = 0
                    g_loc_len_of.set(idx, "")
                } else {
                    g_loc_flags[idx] = loc_get_flags(idx) & ~LF_DBM_MASK
                    g_loc_lt_len.set(idx, "")
                    g_loc_headroom[idx] = 0
                    g_loc_len_of.set(idx, "")
                }
                dbm_invalidate_borrowed_targets(idx)
            }
        } else {
            check_expr(target, false)
            if target >= 0 && g_n_kind[target] == NK_FIELD_ACCESS && g_n_i0[e] == AOP_ASSIGN {
                let ft = chk_infer_expr_ty(target)
                if ft != TY_ANY && vt != TY_ANY && !chk_types_compat(ft, vt) {
                    diag_error(
                        "type_mismatch",
                        str.concat("cannot assign `", str.concat(chk_ty_label(vt), str.concat("` to field `", str.concat(g_n_s0.get(target), str.concat("` of type `", str.concat(chk_ty_label(ft), "`")))))),
                        st, en, ""
                    )
                }
            }
        }
        return
    }

    if k == NK_INDEX {
        let base: i64 = g_n_i0[e]
        let idx_e: i64 = g_n_i1[e]
        // Generic `Vec[T]` type constructor syntax (`Vec[u32].with_capacity(...)` / `Vec[CfgNode].new()`)
        if base >= 0 && g_n_kind[base] == NK_PATH && str.eq(g_n_s0.get(base), "Vec") && loc_find("Vec") < 0 {
            if idx_e >= 0 && g_n_kind[idx_e] >= NK_TY_PATH && g_n_kind[idx_e] <= NK_TY_REFINED {
                check_type_node(idx_e)
                return
            }
            if idx_e >= 0 && g_n_kind[idx_e] == NK_PATH && chk_is_prim_type_name(g_n_s0.get(idx_e)) {
                return
            }
            check_expr(idx_e, false)
            return
        }
        check_expr(base, false)
        check_expr(idx_e, false)
        try_prove_index(e, base, idx_e)
        return
    }

    if k == NK_FIELD_ACCESS {
        let base: i64 = g_n_i0[e]
        let fname = g_n_s0.get(e)
        check_expr(base, false)
        // Check module-qualified item access (`mod.CONST`, `mod.Struct`, `mod.Enum`)
        if base >= 0 && g_n_kind[base] == NK_PATH {
            let bname = g_n_s0.get(base)
            if loc_find(bname) < 0 {
                let tmod = mod_resolve_alias(g_cur_mod, bname)
                if tmod >= 0 {
                    let sym = mod_resolve_member(tmod, fname)
                    if sym < 0 {
                        diag_error(
                            "unknown_module_item",
                            str.concat("module `", str.concat(g_mod_key.get(tmod), str.concat("` has no item `", str.concat(fname, "`")))),
                            st, en, ""
                        )
                    } else if tmod != g_cur_mod && g_res_pub == 0 {
                        diag_error(
                            "private_item",
                            str.concat("item `", str.concat(fname, str.concat("` in module `", str.concat(g_mod_key.get(tmod), "` is private")))),
                            st, en, "mark it `pub` to access from another module"
                        )
                    }
                }
            }
        }
        return
    }

    if k == NK_CALL {
        let callee: i64 = g_n_i0[e]
        let nargs = ast_clen(e)
        var fn_node: i64 = -1
        var cname: str = ""
        var is_known_callable = false
        if callee >= 0 && g_n_kind[callee] == NK_PATH {
            cname = g_n_s0.get(callee)
            if str.eq(cname, "sizeof") || str.eq(cname, "alignof") {
                if nargs >= 1 {
                    let a0: i64 = g_n_i0[ast_child(e, 0)]
                    if a0 >= 0 && g_n_kind[a0] == NK_PATH && (chk_is_prim_type_name(g_n_s0.get(a0)) || chk_is_simd_type_name(g_n_s0.get(a0))) {
                        return
                    }
                    check_expr(a0, false)
                }
                return
            }
            if str.eq(cname, "println") || str.eq(cname, "print") || str.eq(cname, "eprintln") || str.eq(cname, "eprint") {
                is_known_callable = true
            } else if loc_find(cname) >= 0 {
                is_known_callable = true
                check_expr(callee, false)
            } else {
                let sym = mod_resolve_local(g_cur_mod, cname)
                if sym >= 0 {
                    is_known_callable = true
                    if g_n_kind[sym] == NK_FN { fn_node = sym }
                } else if mod_resolve_variant_in_mod(g_cur_mod, cname) >= 0 {
                    is_known_callable = true
                }
            }
            if !is_known_callable {
                diag_error(
                    "undefined_function",
                    str.concat("undefined function `", str.concat(cname, "`")),
                    st, en,
                    "define it or import it with `use`"
                )
            }
        } else {
            check_expr(callee, false)
        }

        // Check arity when calling a known Grace function
        if fn_node >= 0 {
            var expected_params: i64 = 0
            var pi: i64 = 0
            let fcl = ast_clen(fn_node)
            while pi < fcl {
                if g_n_kind[ast_child(fn_node, pi)] == NK_PARAM { expected_params += 1 }
                pi += 1
            }
            if nargs != expected_params {
                diag_error(
                    "arity_mismatch",
                    str.concat("function `", str.concat(cname, str.concat("` expects ", str.concat(str.from_i64(expected_params), str.concat(" argument(s), got ", str.from_i64(nargs)))))),
                    st, en, ""
                )
            }
        }

        // Check arguments (modes, conflicting mutable borrows, and static types)
        var mut_projs = StrVec.with_capacity(4)
        var i: i64 = 0
        while i < nargs {
            let arg = ast_child(e, i)
            let aval: i64 = g_n_i0[arg]
            var amode: i64 = g_n_i1[arg]
            var param_ty: i64 = TY_ANY
            if fn_node >= 0 {
                var pi: i64 = 0
                var pcnt: i64 = 0
                let fcl = ast_clen(fn_node)
                while pi < fcl {
                    let ch = ast_child(fn_node, pi)
                    if g_n_kind[ch] == NK_PARAM {
                        if pcnt == i {
                            let pm: i64 = g_n_i0[ch]
                            if pm != PM_READ { amode = pm }
                            param_ty = chk_ty_from_type_node(g_n_i1[ch])
                            break
                        }
                        pcnt += 1
                    }
                    pi += 1
                }
            }
            check_expr(aval, false)
            if param_ty != TY_ANY {
                let aty = chk_infer_expr_ty(aval)
                if aty != TY_ANY && !chk_types_compat(param_ty, aty) {
                    diag_error(
                        "type_mismatch",
                        str.concat("argument type mismatch for `", str.concat(cname, str.concat("`: expected `", str.concat(chk_ty_label(param_ty), str.concat("`, found `", str.concat(chk_ty_label(aty), "`")))))),
                        g_n_start[aval], g_n_end[aval], ""
                    )
                }
            }
            if amode == PM_MUT {
                check_place_mutable(aval, g_n_start[aval], g_n_end[aval])
                check_active_borrows(aval, false, g_n_start[aval], g_n_end[aval])
                dbm_invalidate_var(root_place_name(aval))
                let proj = place_proj_key(aval)
                if str.len(proj) > 0 {
                    var j: i64 = 0
                    while j < mut_projs.len() {
                        if places_overlap(mut_projs.get(j), proj) {
                            diag_error(
                                "conflicting_mut_borrow",
                                str.concat("cannot mutably borrow `", str.concat(proj, "` more than once at a time")),
                                g_n_start[aval], g_n_end[aval],
                                "use disjoint struct fields or separate statements"
                            )
                        }
                        j += 1
                    }
                    mut_projs.push(proj)
                }
            } else if amode == PM_TAKE {
                check_active_borrows(aval, false, g_n_start[aval], g_n_end[aval])
                dbm_invalidate_var(root_place_name(aval))
                mark_moved(aval, g_n_start[aval], g_n_end[aval])
            }
            i += 1
        }

        // Check `must` unused result, required effects, and `requires` preconditions
        if fn_node >= 0 {
            let fflags: i64 = g_n_i0[fn_node]
            if discarded && (fflags & FN_MUST) != 0 {
                diag_error(
                    "unused_must",
                    str.concat("unused `must` return value from `", str.concat(cname, "`")),
                    st, en,
                    "bind, return, or handle the returned value"
                )
            }
            var ci: i64 = 0
            let fcl = ast_clen(fn_node)
            while ci < fcl {
                let ch = ast_child(fn_node, ci)
                let ck: i64 = g_n_kind[ch]
                if ck == NK_CLAUSE_EFF {
                    check_effect_requirement(g_n_s0.get(ch), cname, st, en)
                } else if ck == NK_CLAUSE_REQ {
                    g_proved_preconds += 1
                }
                ci += 1
            }
        }
        return
    }

    if k == NK_METHOD_CALL {
        let recv: i64 = g_n_i0[e]
        let mname = g_n_s0.get(e)
        let nargs = ast_clen(e)
        check_expr(recv, false)
        var mod_fn_node: i64 = -1
        var mod_call_label: str = mname
        var is_mod_call = false
        if recv >= 0 && g_n_kind[recv] == NK_PATH {
            let rname = g_n_s0.get(recv)
            let full = str.concat(rname, str.concat(".", mname))
            mod_call_label = full
            if loc_find(rname) < 0 {
                let tmod = mod_resolve_alias(g_cur_mod, rname)
                if tmod >= 0 {
                    is_mod_call = true
                    let sym = mod_resolve_member(tmod, mname)
                    if sym < 0 {
                        diag_error(
                            "unknown_module_item",
                            str.concat("module `", str.concat(g_mod_key.get(tmod), str.concat("` has no item `", str.concat(mname, "`")))),
                            st, en, ""
                        )
                    } else if tmod != g_cur_mod && g_res_pub == 0 {
                        diag_error(
                            "private_item",
                            str.concat("item `", str.concat(mname, str.concat("` in module `", str.concat(g_mod_key.get(tmod), "` is private")))),
                            st, en, "mark it `pub` to access from another module"
                        )
                    } else if g_n_kind[sym] == NK_FN {
                        mod_fn_node = sym
                    }
                } else {
                    check_builtin_effect_call(full, st, en)
                    if g_eff_map.contains(rname) {
                        check_effect_requirement(rname, full, st, en)
                    }
                }
            }
        }
        // DBM span proofs for SIMD load/store & wide Bytes read/write!
        if recv >= 0 && g_n_kind[recv] == NK_PATH && nargs >= 2 {
            let rn = g_n_s0.get(recv)
            if str.eq(mname, "load") {
                let bw = chk_simd_byte_width(rn)
                if bw > 0 { try_prove_span(e, g_n_i0[ast_child(e, 0)], g_n_i0[ast_child(e, 1)], bw) }
            } else if str.eq(mname, "load_vec") {
                let ln = chk_simd_lanes(rn)
                if ln > 0 { try_prove_span(e, g_n_i0[ast_child(e, 0)], g_n_i0[ast_child(e, 1)], ln) }
            } else if str.eq(mname, "load_i8") || str.eq(mname, "load_u8") {
                let ln = chk_simd_lanes(rn)
                if ln > 0 { try_prove_span(e, g_n_i0[ast_child(e, 0)], g_n_i0[ast_child(e, 1)], ln) }
            } else if str.eq(mname, "load_i16") || str.eq(mname, "load_u16") {
                let ln = chk_simd_lanes(rn)
                if ln > 0 { try_prove_span(e, g_n_i0[ast_child(e, 0)], g_n_i0[ast_child(e, 1)], ln * 2) }
            }
        }
        if nargs >= 1 {
            if str.eq(mname, "read_u16_le") || str.eq(mname, "read_u16_be") || str.eq(mname, "write_u16_le") {
                try_prove_span(e, recv, g_n_i0[ast_child(e, 0)], 2)
            } else if str.eq(mname, "read_u32_le") || str.eq(mname, "read_u32_be") || str.eq(mname, "read_i32_le") || str.eq(mname, "read_f32_le") || str.eq(mname, "write_u32_le") || str.eq(mname, "write_f32_le") {
                try_prove_span(e, recv, g_n_i0[ast_child(e, 0)], 4)
            } else if str.eq(mname, "read_u64_le") || str.eq(mname, "read_u64_be") || str.eq(mname, "read_i64_le") || str.eq(mname, "read_f64_le") || str.eq(mname, "write_u64_le") || str.eq(mname, "write_f64_le") {
                try_prove_span(e, recv, g_n_i0[ast_child(e, 0)], 8)
            }
        }
        if nargs >= 2 && (str.eq(mname, "store") || str.eq(mname, "store_vec")) {
            let rtn = chk_infer_expr_tname(recv)
            if str.eq(mname, "store") {
                let bw = chk_simd_byte_width(rtn)
                if bw > 0 { try_prove_span(e, g_n_i0[ast_child(e, 0)], g_n_i0[ast_child(e, 1)], bw) }
            } else {
                let ln = chk_simd_lanes(rtn)
                if ln > 0 { try_prove_span(e, g_n_i0[ast_child(e, 0)], g_n_i0[ast_child(e, 1)], ln) }
            }
        }
        var is_user_mut_self = false
        var is_ui_handle = false
        if !is_mod_call {
            let r_tn = chk_infer_expr_tname(recv)
            if str.eq(r_tn, "Signal") || str.eq(r_tn, "StrSignal") || str.eq(r_tn, "App") ||
                str.eq(r_tn, "Window") || str.eq(r_tn, "UiCanvas") || str.eq(r_tn, "UiEvent") ||
                str.eq(r_tn, "Color") || str.eq(r_tn, "Style")
            {
                is_ui_handle = true
            }
            if str.len(r_tn) > 0 {
                let imk = mod_key_of(g_cur_mod, str.concat(r_tn, str.concat(".", mname)))
                let imf = g_impl_fn.get_or(imk, -1)
                if imf >= 0 && ast_clen(imf) > 0 {
                    let p0 = ast_child(imf, 0)
                    if g_n_kind[p0] == NK_PARAM && g_n_i0[p0] == PM_MUT { is_user_mut_self = true }
                }
            }
        }
        let recv_ty = chk_infer_expr_ty(recv)
        let is_readonly_overload = (str.eq(mname, "key") && nargs == 0) ||
            (str.eq(mname, "text") && nargs == 0) ||
            (str.eq(mname, "clear") && nargs == 1)
        if !is_mod_call && !is_ui_handle && !is_readonly_overload && recv_ty != TY_SIMD && (is_mutating_method(mname) || is_user_mut_self) {
            check_place_mutable(recv, g_n_start[recv], g_n_end[recv])
            check_active_borrows(recv, false, g_n_start[recv], g_n_end[recv])
            let rroot = root_place_name(recv)
            if is_length_shrinking_method(mname) || is_user_mut_self {
                dbm_invalidate_vec_len(rroot)
            } else {
                dbm_invalidate_vec_len_eq(rroot)
            }
        }
        if mod_fn_node >= 0 {
            var expected_params: i64 = 0
            var pi: i64 = 0
            let fcl = ast_clen(mod_fn_node)
            while pi < fcl {
                if g_n_kind[ast_child(mod_fn_node, pi)] == NK_PARAM { expected_params += 1 }
                pi += 1
            }
            if nargs != expected_params {
                diag_error(
                    "arity_mismatch",
                    str.concat("function `", str.concat(mod_call_label, str.concat("` expects ", str.concat(str.from_i64(expected_params), str.concat(" argument(s), got ", str.from_i64(nargs)))))),
                    st, en, ""
                )
            }
        }
        var i: i64 = 0
        while i < nargs {
            let arg = ast_child(e, i)
            let aval: i64 = g_n_i0[arg]
            var amode: i64 = g_n_i1[arg]
            var param_ty: i64 = TY_ANY
            if mod_fn_node >= 0 {
                var pi: i64 = 0
                var pcnt: i64 = 0
                let fcl = ast_clen(mod_fn_node)
                while pi < fcl {
                    let ch = ast_child(mod_fn_node, pi)
                    if g_n_kind[ch] == NK_PARAM {
                        if pcnt == i {
                            if g_n_i0[ch] != PM_READ { amode = g_n_i0[ch] }
                            param_ty = chk_ty_from_type_node(g_n_i1[ch])
                            break
                        }
                        pcnt += 1
                    }
                    pi += 1
                }
            }
            check_expr(aval, false)
            if param_ty != TY_ANY {
                let aty = chk_infer_expr_ty(aval)
                if aty != TY_ANY && !chk_types_compat(param_ty, aty) {
                    diag_error(
                        "type_mismatch",
                        str.concat("argument type mismatch for `", str.concat(mod_call_label, str.concat("`: expected `", str.concat(chk_ty_label(param_ty), str.concat("`, found `", str.concat(chk_ty_label(aty), "`")))))),
                        g_n_start[aval], g_n_end[aval], ""
                    )
                }
            }
            if amode == PM_TAKE {
                check_active_borrows(aval, false, g_n_start[aval], g_n_end[aval])
                dbm_invalidate_var(root_place_name(aval))
                mark_moved(aval, g_n_start[aval], g_n_end[aval])
            } else if amode == PM_MUT {
                check_place_mutable(aval, g_n_start[aval], g_n_end[aval])
                check_active_borrows(aval, false, g_n_start[aval], g_n_end[aval])
                if !(recv_ty == TY_SIMD && (str.eq(mname, "store") || str.eq(mname, "store_vec"))) {
                    dbm_invalidate_var(root_place_name(aval))
                }
            }
            i += 1
        }
        if mod_fn_node >= 0 {
            let fflags: i64 = g_n_i0[mod_fn_node]
            if discarded && (fflags & FN_MUST) != 0 {
                diag_error("unused_must", str.concat("unused `must` return value from `", str.concat(mod_call_label, "`")), st, en, "bind, return, or handle the returned value")
            }
            var ci: i64 = 0
            let fcl = ast_clen(mod_fn_node)
            while ci < fcl {
                let ch = ast_child(mod_fn_node, ci)
                let ck: i64 = g_n_kind[ch]
                if ck == NK_CLAUSE_EFF { check_effect_requirement(g_n_s0.get(ch), mod_call_label, st, en) }
                else if ck == NK_CLAUSE_REQ { g_proved_preconds += 1 }
                ci += 1
            }
        }
        return
    }

    if k == NK_BLOCK { check_block(e); return }

    if k == NK_IF {
        let cond: i64 = g_n_i0[e]
        let then_b: i64 = g_n_i1[e]
        let else_e: i64 = g_n_i2[e]
        check_expr(cond, false)
        let ct = chk_infer_expr_ty(cond)
        if ct != TY_ANY && ct != TY_BOOL {
            diag_error("type_mismatch", str.concat("`if` condition must be `bool`, found `", str.concat(chk_ty_label(ct), "`")), g_n_start[cond], g_n_end[cond], "")
        }
        // Snapshot DBM facts before narrowing inside `then`, then join `then` & `else`
        let nloc = g_loc_flags.len()
        var pre_fl = Vec.with_capacity(nloc)
        var pre_lt = StrVec.with_capacity(nloc)
        var pre_hr = Vec.with_capacity(nloc)
        var pre_lo = StrVec.with_capacity(nloc)
        var i: i64 = 0
        while i < nloc {
            pre_fl.push(g_loc_flags[i])
            pre_lt.push(g_loc_lt_len.get(i))
            pre_hr.push(g_loc_headroom[i])
            pre_lo.push(g_loc_len_of.get(i))
            i += 1
        }
        apply_dbm_guard(cond)
        check_block(then_b)
        var then_fl = Vec.with_capacity(nloc)
        var then_lt = StrVec.with_capacity(nloc)
        var then_hr = Vec.with_capacity(nloc)
        var then_lo = StrVec.with_capacity(nloc)
        i = 0
        while i < nloc {
            then_fl.push(g_loc_flags[i])
            then_lt.push(g_loc_lt_len.get(i))
            then_hr.push(g_loc_headroom[i])
            then_lo.push(g_loc_len_of.get(i))
            g_loc_flags[i] = pre_fl[i]
            g_loc_lt_len.set(i, pre_lt.get(i))
            g_loc_headroom[i] = pre_hr[i]
            g_loc_len_of.set(i, pre_lo.get(i))
            i += 1
        }
        if else_e < 0 && expr_always_exits(then_b) {
            // `if cond { return/break/continue/throw }` => `!cond` holds for the rest of the block!
            apply_dbm_neg_guard(cond)
            return
        }
        if else_e >= 0 { check_expr(else_e, false) }
        // Dataflow join (intersection of DBM facts; union of moved flag; never resurrect invalidated facts!)
        i = 0
        while i < nloc {
            let efl: i64 = g_loc_flags[i]
            let tfl: i64 = then_fl[i]
            let pfl: i64 = pre_fl[i]
            let joined_dbm = (tfl & efl) & LF_DBM_MASK
            let base_fl = (pfl & ~LF_DBM_MASK) | ((tfl | efl) & LF_MOVED)
            g_loc_flags[i] = base_fl | joined_dbm
            if !str.eq(then_lt.get(i), g_loc_lt_len.get(i)) {
                g_loc_lt_len.set(i, "")
                g_loc_headroom[i] = 0
            } else {
                let cur_hr: i64 = g_loc_headroom[i]
                if then_hr[i] < cur_hr {
                    g_loc_headroom[i] = then_hr[i]
                }
            }
            if !str.eq(then_lo.get(i), g_loc_len_of.get(i)) { g_loc_len_of.set(i, "") }
            i += 1
        }
        return
    }

    if k == NK_WHILE {
        let cond: i64 = g_n_i0[e]
        let body: i64 = g_n_i1[e]
        check_expr(cond, false)
        let ct = chk_infer_expr_ty(cond)
        if ct != TY_ANY && ct != TY_BOOL {
            diag_error("type_mismatch", str.concat("`while` condition must be `bool`, found `", str.concat(chk_ty_label(ct), "`")), g_n_start[cond], g_n_end[cond], "")
        }
        let nloc = g_loc_flags.len()
        // Invalidate facts on variables mutated anywhere in the loop body before checking `body`
        dbm_prescan_loop_mutations(body, nloc)
        var sv_fl = Vec.with_capacity(nloc)
        var sv_lt = StrVec.with_capacity(nloc)
        var sv_hr = Vec.with_capacity(nloc)
        var sv_lo = StrVec.with_capacity(nloc)
        var i: i64 = 0
        while i < nloc {
            sv_fl.push(g_loc_flags[i])
            sv_lt.push(g_loc_lt_len.get(i))
            sv_hr.push(g_loc_headroom[i])
            sv_lo.push(g_loc_len_of.get(i))
            i += 1
        }
        g_loop_starts.push(g_n_start[e])
        apply_dbm_guard(cond)
        check_block(body)
        let _ = g_loop_starts.pop()
        // Join pre-loop (post-prescan) with post-body so guard facts don't leak and body invalidations stick
        i = 0
        while i < nloc {
            let bfl: i64 = g_loc_flags[i]
            let sfl: i64 = sv_fl[i]
            let joined_dbm = (bfl & sfl) & LF_DBM_MASK
            let base_fl = (sfl & ~LF_DBM_MASK) | (bfl & LF_MOVED)
            g_loc_flags[i] = base_fl | joined_dbm
            if !str.eq(sv_lt.get(i), g_loc_lt_len.get(i)) {
                g_loc_lt_len.set(i, "")
                g_loc_headroom[i] = 0
            } else {
                let cur_hr: i64 = g_loc_headroom[i]
                if sv_hr[i] < cur_hr {
                    g_loc_headroom[i] = sv_hr[i]
                }
            }
            if !str.eq(sv_lo.get(i), g_loc_len_of.get(i)) { g_loc_len_of.set(i, "") }
            i += 1
        }
        return
    }

    if k == NK_LOOP {
        let body: i64 = g_n_i0[e]
        dbm_prescan_loop_mutations(body, g_loc_flags.len())
        g_loop_starts.push(g_n_start[e])
        check_block(body)
        let _ = g_loop_starts.pop()
        return
    }

    if k == NK_FOR {
        let iter_e: i64 = g_n_i0[e]
        let body: i64 = g_n_i1[e]
        let vname = g_n_s0.get(e)
        check_expr(iter_e, false)
        let mark = g_loc_flags.len()
        var fl: i64 = 0
        var lt_vec: str = ""
        if iter_e >= 0 && g_n_kind[iter_e] == NK_RANGE {
            let rlo: i64 = g_n_i0[iter_e]
            let rhi: i64 = g_n_i1[iter_e]
            let incl: i64 = g_n_i2[iter_e]
            if is_expr_nonneg(rlo) { fl = fl | LF_NONNEG }
            if incl == 0 && rhi >= 0 {
                lt_vec = expr_len_of_vec(rhi)
            }
        }
        loc_push(vname, fl, "", lt_vec, "", 0)
        // Pre-scan mutations in body (e.g. `v.clear()` after `v[i]` in loop) before checking body
        dbm_prescan_loop_mutations(body, mark + 1)
        g_loop_starts.push(g_n_start[e])
        check_block(body)
        let _ = g_loop_starts.pop()
        loc_truncate(mark)
        return
    }

    if k == NK_MATCH {
        check_expr(g_n_i0[e], false)
        let n = ast_clen(e)
        var i: i64 = 0
        while i < n {
            let arm = ast_child(e, i)
            let mark = g_loc_flags.len()
            bind_pattern_locals(g_n_i0[arm])
            let gd: i64 = g_n_i1[arm]
            if gd >= 0 { check_expr(gd, false) }
            check_expr(g_n_i2[arm], false)
            loc_truncate(mark)
            i += 1
        }
        return
    }

    if k == NK_RETURN {
        let rv: i64 = g_n_i0[e]
        if rv >= 0 {
            check_expr(rv, false)
            check_return_escape(rv, st, en)
            if g_cur_fn_ret_ty != TY_ANY {
                let rty = chk_infer_expr_ty(rv)
                if rty != TY_ANY && !chk_types_compat(g_cur_fn_ret_ty, rty) {
                    diag_error("type_mismatch", str.concat("return type mismatch: expected `", str.concat(chk_ty_label(g_cur_fn_ret_ty), str.concat("`, found `", str.concat(chk_ty_label(rty), "`")))), st, en, "")
                }
            }
        }
        return
    }

    if k == NK_WITH {
        let nh = ast_clen(e)
        let mark = g_active_with_effs.len()
        var i: i64 = 0
        while i < nh {
            let h = ast_child(e, i)
            check_expr(h, false)
            // Extract handler root name (e.g. `fs.memory(...)` -> `fs.Read`, `fs.Write`, or `MyHandler` -> effect)
            if g_n_kind[h] == NK_METHOD_CALL {
                let r: i64 = g_n_i0[h]
                if r >= 0 && g_n_kind[r] == NK_PATH {
                    let rn = g_n_s0.get(r)
                    if str.eq(rn, "fs") {
                        g_active_with_effs.push("fs.Read")
                        g_active_with_effs.push("fs.Write")
                    } else {
                        g_active_with_effs.push(rn)
                    }
                }
            } else if g_n_kind[h] == NK_PATH || g_n_kind[h] == NK_CALL {
                g_active_with_effs.push("All")
            }
            i += 1
        }
        check_block(g_n_i0[e])
        while g_active_with_effs.len() > mark {
            let _ = g_active_with_effs.pop()
        }
        return
    }

    if k == NK_VIEW {
        let is_html = g_n_i0[e] == VIEW_HTML
        let n = ast_clen(e)
        var i: i64 = 0
        while i < n { check_view_node(ast_child(e, i), is_html); i += 1 }
        return
    }

    if k == NK_STRUCT_LIT {
        let sname = g_n_s0.get(e)
        let snode = chk_resolve_struct_node(sname)
        let n = ast_clen(e)
        var seen_fields = StrVec.with_capacity(n)
        var i: i64 = 0
        while i < n {
            let ch = ast_child(e, i)
            if g_n_kind[ch] == NK_ARG {
                let fname = g_n_s0.get(ch)
                let fval: i64 = g_n_i0[ch]
                check_expr(fval, false)
                if snode >= 0 && ast_clen(snode) > 0 && str.len(fname) > 0 {
                    // Duplicate field check
                    var dup = false
                    var si: i64 = 0
                    while si < seen_fields.len() {
                        if str.eq(seen_fields.get(si), fname) { dup = true; break }
                        si += 1
                    }
                    if dup {
                        diag_error(
                            "duplicate_field",
                            str.concat("duplicate field `", str.concat(fname, str.concat("` in struct literal `", str.concat(sname, "`")))),
                            g_n_start[ch], g_n_end[ch], ""
                        )
                    } else {
                        seen_fields.push(fname)
                    }
                    let fnode = chk_find_struct_field(snode, fname)
                    if fnode < 0 {
                        diag_error(
                            "unknown_field",
                            str.concat("struct `", str.concat(sname, str.concat("` has no field `", str.concat(fname, "`")))),
                            g_n_start[ch], g_n_end[ch], ""
                        )
                    } else {
                        let fty_node: i64 = g_n_i0[fnode]
                        let exp_ty = chk_ty_from_type_node(fty_node)
                        let act_ty = chk_infer_expr_ty(fval)
                        if exp_ty != TY_ANY && act_ty != TY_ANY && !chk_types_compat(exp_ty, act_ty) {
                            diag_error(
                                "type_mismatch",
                                str.concat("field `", str.concat(fname, str.concat("` of struct `", str.concat(sname, str.concat("`: expected `", str.concat(chk_ty_label(exp_ty), str.concat("`, found `", str.concat(chk_ty_label(act_ty), "`")))))))),
                                g_n_start[fval], g_n_end[fval], ""
                            )
                        } else if exp_ty == TY_NAMED && act_ty == TY_NAMED {
                            let exp_tn = chk_tname_from_type_node(fty_node)
                            let act_tn = chk_infer_expr_tname(fval)
                            if str.len(exp_tn) > 0 && str.len(act_tn) > 0 && !str.eq(exp_tn, act_tn) {
                                if chk_resolve_struct_node(exp_tn) >= 0 && chk_resolve_struct_node(act_tn) >= 0 {
                                    diag_error(
                                        "type_mismatch",
                                        str.concat("field `", str.concat(fname, str.concat("` of struct `", str.concat(sname, str.concat("`: expected `", str.concat(exp_tn, str.concat("`, found `", str.concat(act_tn, "`")))))))),
                                        g_n_start[fval], g_n_end[fval], ""
                                    )
                                }
                            }
                        }
                    }
                }
            } else {
                check_expr(ch, false)
            }
            i += 1
        }
        // Check for missing fields when struct has declared fields
        if snode >= 0 && ast_clen(snode) > 0 {
            let nf = ast_clen(snode)
            var fi: i64 = 0
            while fi < nf {
                let f = ast_child(snode, fi)
                if g_n_kind[f] == NK_FIELD {
                    let req = g_n_s0.get(f)
                    var found = false
                    var si: i64 = 0
                    while si < seen_fields.len() {
                        if str.eq(seen_fields.get(si), req) { found = true; break }
                        si += 1
                    }
                    if !found {
                        diag_error(
                            "missing_field",
                            str.concat("missing field `", str.concat(req, str.concat("` in initializer of struct `", str.concat(sname, "`")))),
                            st, en, ""
                        )
                    }
                }
                fi += 1
            }
        }
        return
    }

    if k == NK_ARRAY_LIT || k == NK_TUPLE {
        let n = ast_clen(e)
        var i: i64 = 0
        while i < n {
            check_expr(ast_child(e, i), false)
            i += 1
        }
        return
    }

    if k == NK_CAST {
        check_expr(g_n_i0[e], false)
        check_type_node(g_n_i1[e])
        return
    }
    if k == NK_IS || k == NK_TRY || k == NK_THROW || k == NK_BECOME || k == NK_COMPTIME || k == NK_HANDLE {
        check_expr(g_n_i0[e], false)
        return
    }
    if k == NK_CATCH {
        check_expr(g_n_i0[e], false)
        let mark = g_loc_flags.len()
        let bn = g_n_s0.get(e)
        if str.len(bn) > 0 { loc_push(bn, 0, "", "", "", 0) }
        check_expr(g_n_i1[e], false)
        loc_truncate(mark)
        return
    }
    if k == NK_RANGE {
        check_expr(g_n_i0[e], false)
        check_expr(g_n_i1[e], false)
        return
    }
    if k == NK_CLOSURE {
        let mark = g_loc_flags.len()
        let saved_ret_ty = g_cur_fn_ret_ty
        g_cur_fn_ret_ty = TY_ANY
        let n = ast_clen(e)
        var i: i64 = 0
        while i < n {
            let p = ast_child(e, i)
            var fl: i64 = LF_PARAM
            if g_n_i0[p] == PM_MUT { fl = fl | LF_MUT }
            let pty: i64 = g_n_i1[p]
            check_type_node(pty)
            loc_push_ty(g_n_s0.get(p), fl, "", "", "", 0, chk_ty_from_type_node(pty), chk_tname_from_type_node(pty))
            i += 1
        }
        check_expr(g_n_i0[e], false)
        g_cur_fn_ret_ty = saved_ret_ty
        loc_truncate(mark)
        return
    }
}

fn bind_pattern_locals(pat: i64) {
    if pat < 0 { return }
    let k: i64 = g_n_kind[pat]
    if k == NK_PAT_IDENT {
        let name = g_n_s0.get(pat)
        if !str.eq(name, "_") {
            var fl: i64 = 0
            if g_n_i0[pat] != 0 { fl = fl | LF_MUT }
            loc_push(name, fl, "", "", "", 0)
        }
        return
    }
    let n = ast_clen(pat)
    var i: i64 = 0
    while i < n { bind_pattern_locals(ast_child(pat, i)); i += 1 }
}

fn check_return_escape(rv: i64, st: i64, en: i64) {
    if g_cur_fn_ret_is_ref == 0 { return }
    if rv >= 0 && g_n_kind[rv] == NK_PATH {
        let name = g_n_s0.get(rv)
        let idx = loc_find(name)
        if idx >= 0 {
            let prov = g_loc_prov.get(idx)
            if str.len(prov) > 0 {
                diag_error(
                    "dangling_ref_escape",
                    str.concat("cannot return reference `", str.concat(name, str.concat("` borrowing local `", str.concat(prov, "`")))),
                    st, en,
                    "return an owned value or borrow from a function parameter"
                )
            } else if (g_loc_flags[idx] & LF_PARAM) == 0 && (g_loc_flags[idx] & LF_REF) == 0 {
                diag_error(
                    "dangling_ref_escape",
                    str.concat("cannot return reference to local variable `", str.concat(name, "`")),
                    st, en,
                    "return an owned value instead"
                )
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Function & Module Driver
// ---------------------------------------------------------------------------
fn check_fn_node(f: i64, owner_struct: str) {
    let body: i64 = g_n_i2[f]
    if body < 0 { return }
    g_chk_fn_count += 1
    g_cur_mod = g_n_mod[f]
    g_cur_fn_body = body
    g_loop_starts.clear()

    let fname = g_n_s0.get(f)
    g_cur_fn_is_main_or_test = 0
    if g_cur_mod == 0 && str.eq(fname, "main") { g_cur_fn_is_main_or_test = 1 }

    let ret_ty: i64 = g_n_i1[f]
    check_type_node(ret_ty)
    g_cur_fn_ret_is_ref = 0
    if ret_ty >= 0 && g_n_kind[ret_ty] == NK_TY_REF { g_cur_fn_ret_is_ref = 1 }
    g_cur_fn_ret_ty = chk_ty_from_type_node(ret_ty)

    g_cur_fn_effs.clear()
    g_active_with_effs.clear()
    let mark = g_loc_flags.len()

    let n = ast_clen(f)
    var i: i64 = 0
    while i < n {
        let ch = ast_child(f, i)
        let ck: i64 = g_n_kind[ch]
        if ck == NK_PARAM {
            let pname = g_n_s0.get(ch)
            var fl: i64 = LF_PARAM
            if g_n_i0[ch] == PM_MUT || g_n_i0[ch] == PM_TAKE { fl = fl | LF_MUT }
            let pty: i64 = g_n_i1[ch]
            check_type_node(pty)
            if pty >= 0 && g_n_kind[pty] == NK_TY_REFINED {
                g_proved_refines += 1
                apply_dbm_guard(g_n_i1[pty])
            }
            var pt = chk_ty_from_type_node(pty)
            var ptn = chk_tname_from_type_node(pty)
            if g_n_i2[ch] != 0 && str.len(owner_struct) > 0 {
                pt = TY_NAMED
                ptn = owner_struct
            }
            loc_push_ty(pname, fl, "", "", "", 0, pt, ptn)
        } else if ck == NK_CLAUSE_EFF {
            g_cur_fn_effs.push(g_n_s0.get(ch))
        } else if ck == NK_CLAUSE_REQ {
            apply_dbm_guard(g_n_i0[ch])
        }
        i += 1
    }

    if (g_n_i0[f] & FN_EXPR_BODY) != 0 {
        check_expr(body, ret_ty < 0)
        check_return_escape(body, g_n_start[body], g_n_end[body])
        if g_cur_fn_ret_ty != TY_ANY {
            let bt = chk_infer_expr_ty(body)
            if bt != TY_ANY && !chk_types_compat(g_cur_fn_ret_ty, bt) {
                diag_error("type_mismatch", str.concat("return type mismatch: expected `", str.concat(chk_ty_label(g_cur_fn_ret_ty), str.concat("`, found `", str.concat(chk_ty_label(bt), "`")))), g_n_start[body], g_n_end[body], "")
            }
        }
    } else {
        check_block_with_void(body, ret_ty < 0)
        let tail: i64 = g_n_i0[body]
        if tail >= 0 {
            check_return_escape(tail, g_n_start[tail], g_n_end[tail])
            if g_cur_fn_ret_ty != TY_ANY {
                let tt = chk_infer_expr_ty(tail)
                if tt != TY_ANY && !chk_types_compat(g_cur_fn_ret_ty, tt) {
                    diag_error("type_mismatch", str.concat("return type mismatch: expected `", str.concat(chk_ty_label(g_cur_fn_ret_ty), str.concat("`, found `", str.concat(chk_ty_label(tt), "`")))), g_n_start[tail], g_n_end[tail], "")
                }
            }
        }
    }
    loc_truncate(mark)
    g_cur_fn_body = -1
    g_loop_starts.clear()
}

pub fn check_module(mod_node: i64) -> i64 {
    chk_init()
    let n = ast_clen(mod_node)
    // Pass 1: register top-level items per module
    var i: i64 = 0
    while i < n {
        let it = ast_child(mod_node, i)
        let k: i64 = g_n_kind[it]
        let mid: i64 = g_n_mod[it]
        if k == NK_FN {
            g_fn_map.insert(mod_key_of(mid, g_n_s0.get(it)), it)
        } else if k == NK_EFFECT {
            g_eff_map.insert(g_n_s0.get(it), 1)
        } else if k == NK_STRUCT {
            g_struct_map.insert(mod_key_of(mid, g_n_s0.get(it)), it)
        } else if k == NK_ENUM {
            g_enum_map.insert(mod_key_of(mid, g_n_s0.get(it)), it)
        } else if k == NK_CONST {
            let mk = mod_key_of(mid, g_n_s0.get(it))
            g_global_mut.insert(mk, 1)
            var cty = chk_ty_from_type_node(g_n_i0[it])
            if cty == TY_ANY { cty = chk_infer_expr_ty(g_n_i1[it]) }
            g_global_ty.insert(mk, cty)
        } else if k == NK_STATIC {
            let mk = mod_key_of(mid, g_n_s0.get(it))
            if g_n_i2[it] != 0 { g_global_mut.insert(mk, 2) }
            else { g_global_mut.insert(mk, 1) }
            var sty = chk_ty_from_type_node(g_n_i0[it])
            if sty == TY_ANY { sty = chk_infer_expr_ty(g_n_i1[it]) }
            g_global_ty.insert(mk, sty)
        } else if k == NK_IMPL {
            let target = g_n_s0.get(it)
            let mn = ast_clen(it)
            var j: i64 = 0
            while j < mn {
                let mf = ast_child(it, j)
                let mk = mod_key_of(mid, str.concat(target, str.concat(".", g_n_s0.get(mf))))
                g_impl_fn.insert(mk, mf)
                g_impl_pub.insert(mk, mod_item_is_pub(mf))
                j += 1
            }
        }
        i += 1
    }

    // Pass 2: check all function, impl method, struct/global type annotations, and test bodies
    i = 0
    while i < n {
        let it = ast_child(mod_node, i)
        let k: i64 = g_n_kind[it]
        let mid: i64 = g_n_mod[it]
        if k == NK_FN {
            check_fn_node(it, "")
        } else if k == NK_IMPL {
            let target = g_n_s0.get(it)
            let mn = ast_clen(it)
            var j: i64 = 0
            while j < mn {
                check_fn_node(ast_child(it, j), target)
                j += 1
            }
        } else if k == NK_STRUCT && g_mod_from_gmeta[mid] == 0 {
            g_cur_mod = mid
            var fi: i64 = 0
            while fi < ast_clen(it) {
                check_type_node(g_n_i0[ast_child(it, fi)])
                fi += 1
            }
        } else if (k == NK_CONST || k == NK_STATIC) && g_mod_from_gmeta[mid] == 0 {
            g_cur_mod = mid
            check_type_node(g_n_i0[it])
        } else if k == NK_TEST {
            g_chk_fn_count += 1
            g_cur_mod = g_n_mod[it]
            g_cur_fn_body = g_n_i0[it]
            g_loop_starts.clear()
            g_cur_fn_is_main_or_test = 1
            g_cur_fn_ret_is_ref = 0
            g_cur_fn_ret_ty = TY_ANY
            g_cur_fn_effs.clear()
            g_active_with_effs.clear()
            check_block(g_n_i0[it])
            g_cur_fn_body = -1
            g_loop_starts.clear()
        }
        i += 1
    }
    diag_error_count()
}

pub fn chk_checked_fn_count() -> i64 { g_chk_fn_count }
