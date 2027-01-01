// compiler/wasm_codegen.grace — Direct Pure-Grace WebAssembly 1.0 Binary Emitter.
//
// Zero external `clang` or `wasm-ld` needed! Emits ultra-compact standalone `.wasm`
// modules (0.4 – 4 KiB) directly into `Bytes`:
// - Pure numeric modules emit ZERO imports (100% standalone Wasm32 MVP)
// - Browser islands lazily import only the `env.dom_*` / `env.canvas_*` host calls they use
// - String literals deduplicated into linear memory Data section at offset 1024,
//   packed as `i64 = (len << 32) | ptr`
// - Persistent island state (`wasm.state_get/set`) at offset 24576
// - Scratch memory (`mem.load/store`) at offset 32768

use std.str
use std.collections.{StrMap}
use compiler.ast.*

const WT_I32: i64 = 127 // 0x7F
const WT_I64: i64 = 126 // 0x7E
const W_STR_BASE: i64   = 1024
const W_STATE_BASE: i64 = 24576
const W_MEM_BASE: i64   = 32768

// Wasm emitter global pools
static mut g_w_inited: i64 = 0
static mut g_w_fn_idx: StrMap   = 0
static mut g_w_imp_idx: StrMap  = 0
static mut g_w_imp_name: StrVec = 0
static mut g_w_imp_mod: StrVec  = 0
static mut g_w_imp_mth: StrVec  = 0
static mut g_w_consts: StrMap   = 0
static mut g_w_str_pool: StrMap = 0 // str -> packed (len<<32 | ptr)
static mut g_w_str_data: Bytes  = 0
static mut g_w_locals: StrMap   = 0
static mut g_w_extra_loc: i64   = 0
static mut g_w_err: str         = ""

fn w_init() {
    g_w_err = ""
    if g_w_inited == 1 {
        g_w_fn_idx.clear()
        g_w_imp_idx.clear()
        g_w_imp_name.clear()
        g_w_imp_mod.clear()
        g_w_imp_mth.clear()
        g_w_consts.clear()
        g_w_str_pool.clear()
        g_w_str_data.clear()
        g_w_locals.clear()
        g_w_extra_loc = 0
        return
    }
    g_w_fn_idx   = StrMap.with_capacity(64)
    g_w_imp_idx  = StrMap.with_capacity(32)
    g_w_imp_name = StrVec.with_capacity(32)
    g_w_imp_mod  = StrVec.with_capacity(32)
    g_w_imp_mth  = StrVec.with_capacity(32)
    g_w_consts   = StrMap.with_capacity(64)
    g_w_str_pool = StrMap.with_capacity(128)
    g_w_str_data = Bytes.with_capacity(2048)
    g_w_locals   = StrMap.with_capacity(64)
    g_w_extra_loc = 0
    g_w_inited = 1
}

fn w_uleb(mut out: Bytes, val_in: i64) {
    var v: i64 = val_in
    loop {
        var b = v & 127
        v = (v >> 7) & 0x01FFFFFFFFFFFFFF
        if v != 0 { b = b | 128 }
        out.push(b)
        if v == 0 { break }
    }
}

fn w_sleb(mut out: Bytes, val_in: i64) {
    var v: i64 = val_in
    loop {
        let b = v & 127
        v = v >> 7
        let done = (v == 0 && (b & 64) == 0) || (v == -1 && (b & 64) != 0)
        if done {
            out.push(b)
            break
        } else {
            out.push(b | 128)
        }
    }
}

fn w_push_bytes(mut dst: Bytes, src: Bytes) {
    let n = src.len()
    var i: i64 = 0
    while i < n {
        dst.push(src[i])
        i += 1
    }
}

fn w_section(mut wasm: Bytes, sec_id: i64, payload: Bytes) {
    wasm.push(sec_id)
    w_uleb(wasm, payload.len())
    w_push_bytes(wasm, payload)
}

fn w_name(mut out: Bytes, s: str) {
    w_uleb(out, str.len(s))
    out.push_str(s)
}

fn w_intern_str(s: str) -> i64 {
    if g_w_str_pool.contains(s) {
        return g_w_str_pool.get_or(s, 0)
    }
    let ptr = W_STR_BASE + g_w_str_data.len()
    let len = str.len(s)
    g_w_str_data.push_str(s)
    g_w_str_data.push(0)
    let packed = (len << 32) | (ptr & 0xFFFFFFFF)
    g_w_str_pool.insert(s, packed)
    packed
}

fn w_host_import_name(m: str, method: str) -> str {
    if str.eq(m, "dom") {
        if str.eq(method, "set_text") { return "dom_set_text" }
        if str.eq(method, "set_html") { return "dom_set_html" }
        if str.eq(method, "set_i64") { return "dom_set_i64" }
        if str.eq(method, "set_fixed1") { return "dom_set_fixed1" }
        if str.eq(method, "set_attr") { return "dom_set_attr" }
        if str.eq(method, "set_style") { return "dom_set_style" }
        if str.eq(method, "set_width_pct") { return "dom_set_width_pct" }
        if str.eq(method, "set_class") { return "dom_set_class" }
    } else if str.eq(m, "canvas") {
        if str.eq(method, "clear") { return "canvas_clear" }
        if str.eq(method, "rect") { return "canvas_rect" }
        if str.eq(method, "round_rect") { return "canvas_round_rect" }
        if str.eq(method, "stroke_rect") { return "canvas_stroke_rect" }
        if str.eq(method, "circle") { return "canvas_circle" }
        if str.eq(method, "glow") { return "canvas_glow" }
        if str.eq(method, "alpha_rect") { return "canvas_alpha_rect" }
        if str.eq(method, "line") { return "canvas_line" }
        if str.eq(method, "text") { return "canvas_text" }
        if str.eq(method, "text_right") { return "canvas_text_right" }
        if str.eq(method, "text_i64") { return "canvas_text_i64" }
    } else if str.eq(m, "wasm") {
        if str.eq(method, "log_i64") { return "log_i64" }
        if str.eq(method, "now_ms") { return "now_ms" }
    }
    ""
}

fn w_host_str_mask(m: str, method: str) -> i64 {
    if str.eq(m, "dom") {
        if str.eq(method, "set_text") || str.eq(method, "set_html") || str.eq(method, "set_class") { return 3 }
        if str.eq(method, "set_i64") || str.eq(method, "set_width_pct") { return 1 }
        if str.eq(method, "set_fixed1") { return 5 }
        if str.eq(method, "set_attr") || str.eq(method, "set_style") { return 7 }
    } else if str.eq(m, "canvas") {
        if str.eq(method, "clear") { return 4 }
        if str.eq(method, "rect") || str.eq(method, "glow") { return 16 }
        if str.eq(method, "round_rect") || str.eq(method, "stroke_rect") || str.eq(method, "line") || str.eq(method, "alpha_rect") { return 32 }
        if str.eq(method, "circle") || str.eq(method, "text_i64") { return 8 }
        if str.eq(method, "text") || str.eq(method, "text_right") { return 24 }
    }
    0
}

fn w_host_has_ret(m: str, method: str) -> bool {
    str.eq(m, "wasm") && str.eq(method, "now_ms")
}

// Emits the Wasm function signature (0x60 params... results...) for a host import
fn w_emit_import_sig(mut out: Bytes, m: str, method: str) {
    out.push(96) // 0x60
    if str.eq(m, "dom") {
        if str.eq(method, "set_text") || str.eq(method, "set_html") {
            w_uleb(out, 4); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "set_i64") || str.eq(method, "set_width_pct") {
            w_uleb(out, 3); out.push(WT_I32); out.push(WT_I32); out.push(WT_I64)
        } else if str.eq(method, "set_fixed1") {
            w_uleb(out, 5); out.push(WT_I32); out.push(WT_I32); out.push(WT_I64); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "set_attr") || str.eq(method, "set_style") {
            w_uleb(out, 6); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "set_class") {
            w_uleb(out, 5); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32); out.push(WT_I64)
        }
    } else if str.eq(m, "canvas") {
        if str.eq(method, "clear") {
            w_uleb(out, 4); out.push(WT_I64); out.push(WT_I64); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "rect") || str.eq(method, "glow") {
            w_uleb(out, 6); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "round_rect") || str.eq(method, "stroke_rect") || str.eq(method, "line") || str.eq(method, "alpha_rect") {
            w_uleb(out, 7); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "circle") {
            w_uleb(out, 5); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "text") || str.eq(method, "text_right") {
            w_uleb(out, 7); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32); out.push(WT_I32)
        } else if str.eq(method, "text_i64") {
            w_uleb(out, 6); out.push(WT_I64); out.push(WT_I64); out.push(WT_I64); out.push(WT_I32); out.push(WT_I32); out.push(WT_I64)
        }
    } else if str.eq(m, "wasm") {
        if str.eq(method, "log_i64") {
            w_uleb(out, 1); out.push(WT_I64)
        } else if str.eq(method, "now_ms") {
            w_uleb(out, 0)
        }
    }
    if w_host_has_ret(m, method) {
        w_uleb(out, 1); out.push(WT_I64)
    } else {
        w_uleb(out, 0)
    }
}

fn w_register_import(m: str, method: str) {
    let iname = w_host_import_name(m, method)
    if str.len(iname) == 0 { return }
    if !g_w_imp_idx.contains(iname) {
        let idx = g_w_imp_name.len()
        g_w_imp_idx.insert(iname, idx)
        g_w_imp_name.push(iname)
        g_w_imp_mod.push(m)
        g_w_imp_mth.push(method)
    }
}

fn w_prescan_node(id: i64) {
    if id < 0 { return }
    let k: i64 = g_n_kind[id]
    if k == NK_METHOD_CALL {
        let r: i64 = g_n_i0[id]
        if r >= 0 && g_n_kind[r] == NK_PATH {
            w_register_import(g_n_s0.get(r), g_n_s0.get(id))
        }
        w_prescan_node(r)
        let n = ast_clen(id)
        var i: i64 = 0
        while i < n { w_prescan_node(g_n_i0[ast_child(id, i)]); i += 1 }
        return
    }
    if k == NK_CALL {
        w_prescan_node(g_n_i0[id])
        let n = ast_clen(id)
        var i: i64 = 0
        while i < n { w_prescan_node(g_n_i0[ast_child(id, i)]); i += 1 }
        return
    }
    if k == NK_BLOCK {
        let n = ast_clen(id)
        var i: i64 = 0
        while i < n { w_prescan_node(ast_child(id, i)); i += 1 }
        w_prescan_node(g_n_i0[id])
        return
    }
    if k == NK_STMT_LET || k == NK_STMT_VAR { w_prescan_node(g_n_i1[id]); return }
    if k == NK_STMT_EXPR || k == NK_STMT_ASSERT { w_prescan_node(g_n_i0[id]); return }
    if k == NK_STMT_CHECK { w_prescan_node(g_n_i0[id]); w_prescan_node(g_n_i1[id]); return }
    if k == NK_UNARY { w_prescan_node(g_n_i1[id]); return }
    if k == NK_BINARY || k == NK_ASSIGN { w_prescan_node(g_n_i1[id]); w_prescan_node(g_n_i2[id]); return }
    if k == NK_IF { w_prescan_node(g_n_i0[id]); w_prescan_node(g_n_i1[id]); w_prescan_node(g_n_i2[id]); return }
    if k == NK_WHILE || k == NK_FOR { w_prescan_node(g_n_i0[id]); w_prescan_node(g_n_i1[id]); return }
    if k == NK_LOOP || k == NK_RETURN || k == NK_BREAK || k == NK_BECOME || k == NK_TRY || k == NK_WITH {
        w_prescan_node(g_n_i0[id])
        return
    }
    if k == NK_RANGE { w_prescan_node(g_n_i0[id]); w_prescan_node(g_n_i1[id]); return }
    if k == NK_MATCH {
        w_prescan_node(g_n_i0[id])
        let n = ast_clen(id)
        var i: i64 = 0
        while i < n { w_prescan_node(g_n_i2[ast_child(id, i)]); i += 1 }
        return
    }
}

fn w_add_local(name: str) {
    if str.len(name) == 0 || str.eq(name, "_") { return }
    if !g_w_locals.contains(name) {
        let idx = g_w_locals.len()
        g_w_locals.insert(name, idx)
        g_w_extra_loc += 1
    }
}

fn w_collect_locals(id: i64) {
    if id < 0 { return }
    let k: i64 = g_n_kind[id]
    if k == NK_BLOCK {
        let n = ast_clen(id)
        var i: i64 = 0
        while i < n { w_collect_locals(ast_child(id, i)); i += 1 }
        w_collect_locals(g_n_i0[id])
        return
    }
    if k == NK_STMT_LET || k == NK_STMT_VAR {
        w_add_local(g_n_s0.get(id))
        w_collect_locals(g_n_i1[id])
        return
    }
    if k == NK_STMT_EXPR { w_collect_locals(g_n_i0[id]); return }
    if k == NK_IF { w_collect_locals(g_n_i1[id]); w_collect_locals(g_n_i2[id]); return }
    if k == NK_WHILE { w_collect_locals(g_n_i1[id]); return }
    if k == NK_LOOP { w_collect_locals(g_n_i0[id]); return }
    if k == NK_FOR {
        w_add_local(g_n_s0.get(id))
        w_add_local(str.concat("__wb_", str.from_i64(id)))
        w_collect_locals(g_n_i1[id])
        return
    }
    if k == NK_MATCH {
        let n = ast_clen(id)
        var i: i64 = 0
        while i < n {
            let arm = ast_child(id, i)
            let pat: i64 = g_n_i0[arm]
            if pat >= 0 && g_n_kind[pat] == NK_PAT_IDENT {
                w_add_local(g_n_s0.get(pat))
            }
            w_collect_locals(g_n_i2[arm])
            i += 1
        }
        return
    }
}

fn w_eval_const(e: i64) -> i64 {
    if e < 0 { return 0 }
    let k: i64 = g_n_kind[e]
    if k == NK_LIT_INT || k == NK_LIT_BOOL || k == NK_LIT_CHAR || k == NK_LIT_BYTE { return g_n_i0[e] }
    if k == NK_LIT_STR || k == NK_LIT_CSTR { return w_intern_str(g_n_s0.get(e)) }
    if k == NK_UNARY && g_n_i0[e] == UOP_NEG { return 0 - w_eval_const(g_n_i1[e]) }
    if k == NK_BINARY {
        let op: i64 = g_n_i0[e]
        let l = w_eval_const(g_n_i1[e])
        let r = w_eval_const(g_n_i2[e])
        if op == BOP_ADD { return l + r }
        if op == BOP_SUB { return l - r }
        if op == BOP_MUL { return l * r }
        if op == BOP_DIV && r != 0 { return l / r }
    }
    0
}

fn w_emit_block(blk: i64, mut out: Bytes, want_val: bool, ldepth: i64) {
    let n = ast_clen(blk)
    var i: i64 = 0
    while i < n {
        let s = ast_child(blk, i)
        let sk: i64 = g_n_kind[s]
        if sk == NK_STMT_LET || sk == NK_STMT_VAR {
            w_emit_expr(g_n_i1[s], out, ldepth)
            let bname = g_n_s0.get(s)
            if g_w_locals.contains(bname) {
                out.push(0x21) // local.set
                w_uleb(out, g_w_locals.get_or(bname, 0))
            } else {
                out.push(0x1A) // drop
            }
        } else if sk == NK_STMT_ASSERT {
            w_emit_expr(g_n_i0[s], out, ldepth)
            out.push(0x50); out.push(0x04); out.push(0x40); out.push(0x00); out.push(0x0B)
        } else if sk == NK_STMT_EXPR {
            w_emit_expr(g_n_i0[s], out, ldepth)
            out.push(0x1A) // drop
        }
        i += 1
    }
    let tail: i64 = g_n_i0[blk]
    if tail >= 0 {
        w_emit_expr(tail, out, ldepth)
        if !want_val { out.push(0x1A) }
    } else if want_val {
        out.push(0x42); w_sleb(out, 0)
    }
}

fn w_emit_match_chain(stmp: i64, mnode: i64, idx: i64, mut out: Bytes, ldepth: i64) {
    if idx >= ast_clen(mnode) {
        out.push(0x42); w_sleb(out, 0)
        return
    }
    let arm = ast_child(mnode, idx)
    let pat: i64 = g_n_i0[arm]
    let body: i64 = g_n_i2[arm]
    let pk: i64 = g_n_kind[pat]
    if pk == NK_PAT_WILD {
        w_emit_expr(body, out, ldepth)
        return
    }
    if pk == NK_PAT_IDENT {
        let nm = g_n_s0.get(pat)
        if g_w_consts.contains(nm) {
            out.push(0x20); w_uleb(out, stmp)
            out.push(0x42); w_sleb(out, g_w_consts.get_or(nm, 0))
            out.push(0x51); out.push(0x04); out.push(WT_I64)
            w_emit_expr(body, out, ldepth + 1)
            out.push(0x05)
            w_emit_match_chain(stmp, mnode, idx + 1, out, ldepth + 1)
            out.push(0x0B)
            return
        }
        if g_w_locals.contains(nm) {
            out.push(0x20); w_uleb(out, stmp)
            out.push(0x21); w_uleb(out, g_w_locals.get_or(nm, 0))
        }
        w_emit_expr(body, out, ldepth)
        return
    }
    if pk == NK_PAT_LIT {
        let lit: i64 = g_n_i0[pat]
        out.push(0x20); w_uleb(out, stmp)
        out.push(0x42); w_sleb(out, g_n_i0[lit])
        out.push(0x51); out.push(0x04); out.push(WT_I64)
        w_emit_expr(body, out, ldepth + 1)
        out.push(0x05)
        w_emit_match_chain(stmp, mnode, idx + 1, out, ldepth + 1)
        out.push(0x0B)
        return
    }
    w_emit_expr(body, out, ldepth)
}

fn w_emit_expr(e: i64, mut out: Bytes, ldepth: i64) {
    if e < 0 { out.push(0x42); w_sleb(out, 0); return }
    let k: i64 = g_n_kind[e]
    if k == NK_LIT_INT || k == NK_LIT_BOOL || k == NK_LIT_CHAR || k == NK_LIT_BYTE {
        out.push(0x42); w_sleb(out, g_n_i0[e])
        return
    }
    if k == NK_LIT_STR || k == NK_LIT_CSTR {
        let packed = w_intern_str(g_n_s0.get(e))
        out.push(0x42); w_sleb(out, packed)
        return
    }
    if k == NK_PATH {
        let nm = g_n_s0.get(e)
        if g_w_locals.contains(nm) {
            out.push(0x20); w_uleb(out, g_w_locals.get_or(nm, 0))
        } else if g_w_consts.contains(nm) {
            out.push(0x42); w_sleb(out, g_w_consts.get_or(nm, 0))
        } else {
            g_w_err = str.concat("wasm: unbound local `", str.concat(nm, "`"))
            out.push(0x42); w_sleb(out, 0)
        }
        return
    }
    if k == NK_UNARY {
        let op: i64 = g_n_i0[e]
        let inner: i64 = g_n_i1[e]
        if op == UOP_NEG {
            out.push(0x42); w_sleb(out, 0)
            w_emit_expr(inner, out, ldepth)
            out.push(0x7D) // i64.sub
        } else if op == UOP_NOT {
            w_emit_expr(inner, out, ldepth)
            out.push(0x50); out.push(0xAD)
        } else if op == UOP_BITNOT {
            w_emit_expr(inner, out, ldepth)
            out.push(0x42); w_sleb(out, -1); out.push(0x85)
        } else {
            w_emit_expr(inner, out, ldepth)
        }
        return
    }
    if k == NK_BINARY {
        let op: i64 = g_n_i0[e]
        let lhs: i64 = g_n_i1[e]
        let rhs: i64 = g_n_i2[e]
        if op == BOP_AND || op == BOP_OR {
            w_emit_expr(lhs, out, ldepth)
            out.push(0x42); w_sleb(out, 0); out.push(0x52)
            out.push(0x04); out.push(WT_I64)
            if op == BOP_AND {
                w_emit_expr(rhs, out, ldepth + 1)
                out.push(0x42); w_sleb(out, 0); out.push(0x52); out.push(0xAD)
                out.push(0x05); out.push(0x42); w_sleb(out, 0)
            } else {
                out.push(0x42); w_sleb(out, 1); out.push(0x05)
                w_emit_expr(rhs, out, ldepth + 1)
                out.push(0x42); w_sleb(out, 0); out.push(0x52); out.push(0xAD)
            }
            out.push(0x0B)
            return
        }
        w_emit_expr(lhs, out, ldepth)
        w_emit_expr(rhs, out, ldepth)
        if op == BOP_ADD { out.push(0x7C) }
        else if op == BOP_SUB { out.push(0x7D) }
        else if op == BOP_MUL { out.push(0x7E) }
        else if op == BOP_DIV { out.push(0x7F) }
        else if op == BOP_MOD { out.push(0x81) }
        else if op == BOP_BITAND { out.push(0x83) }
        else if op == BOP_BITOR { out.push(0x84) }
        else if op == BOP_BITXOR { out.push(0x85) }
        else if op == BOP_SHL { out.push(0x86) }
        else if op == BOP_SHR { out.push(0x87) }
        else if op == BOP_EQ { out.push(0x51); out.push(0xAD) }
        else if op == BOP_NE { out.push(0x52); out.push(0xAD) }
        else if op == BOP_LT { out.push(0x53); out.push(0xAD) }
        else if op == BOP_GT { out.push(0x55); out.push(0xAD) }
        else if op == BOP_LE { out.push(0x57); out.push(0xAD) }
        else if op == BOP_GE { out.push(0x59); out.push(0xAD) }
        else if op == BOP_COALESCE { out.push(0x1A) }
        return
    }
    if k == NK_ASSIGN {
        let aop: i64 = g_n_i0[e]
        let tgt: i64 = g_n_i1[e]
        let val: i64 = g_n_i2[e]
        if tgt >= 0 && g_n_kind[tgt] == NK_PATH {
            let nm = g_n_s0.get(tgt)
            let idx = g_w_locals.get_or(nm, 0)
            if aop == AOP_ASSIGN {
                w_emit_expr(val, out, ldepth)
            } else {
                out.push(0x20); w_uleb(out, idx)
                w_emit_expr(val, out, ldepth)
                if aop == AOP_ADD { out.push(0x7C) }
                else if aop == AOP_SUB { out.push(0x7D) }
                else if aop == AOP_MUL { out.push(0x7E) }
                else if aop == AOP_DIV { out.push(0x7F) }
                else if aop == AOP_MOD { out.push(0x81) }
                else if aop == AOP_BITAND { out.push(0x83) }
                else if aop == AOP_BITOR { out.push(0x84) }
                else if aop == AOP_BITXOR { out.push(0x85) }
                else if aop == AOP_SHL { out.push(0x86) }
                else if aop == AOP_SHR { out.push(0x87) }
            }
            out.push(0x21); w_uleb(out, idx)
        }
        out.push(0x42); w_sleb(out, 0)
        return
    }
    if k == NK_IF {
        w_emit_expr(g_n_i0[e], out, ldepth)
        out.push(0x42); w_sleb(out, 0); out.push(0x52)
        out.push(0x04); out.push(WT_I64)
        w_emit_block(g_n_i1[e], out, true, ldepth + 1)
        out.push(0x05)
        let eb: i64 = g_n_i2[e]
        if eb >= 0 { w_emit_expr(eb, out, ldepth + 1) }
        else { out.push(0x42); w_sleb(out, 0) }
        out.push(0x0B)
        return
    }
    if k == NK_WHILE {
        out.push(0x02); out.push(0x40)
        out.push(0x03); out.push(0x40)
        w_emit_expr(g_n_i0[e], out, 0)
        out.push(0x50); out.push(0x0D); w_uleb(out, 1)
        w_emit_block(g_n_i1[e], out, false, 0)
        out.push(0x0C); w_uleb(out, 0)
        out.push(0x0B); out.push(0x0B)
        out.push(0x42); w_sleb(out, 0)
        return
    }
    if k == NK_LOOP {
        out.push(0x02); out.push(0x40)
        out.push(0x03); out.push(0x40)
        w_emit_block(g_n_i0[e], out, false, 0)
        out.push(0x0C); w_uleb(out, 0)
        out.push(0x0B); out.push(0x0B)
        out.push(0x42); w_sleb(out, 0)
        return
    }
    if k == NK_FOR {
        let iter: i64 = g_n_i0[e]
        if iter >= 0 && g_n_kind[iter] == NK_RANGE {
            let vname = g_n_s0.get(e)
            let il = g_w_locals.get_or(vname, 0)
            let btmp = g_w_locals.get_or(str.concat("__wb_", str.from_i64(e)), 0)
            let rlo: i64 = g_n_i0[iter]
            let rhi: i64 = g_n_i1[iter]
            let incl: i64 = g_n_i2[iter]
            if rlo >= 0 { w_emit_expr(rlo, out, ldepth) } else { out.push(0x42); w_sleb(out, 0) }
            out.push(0x21); w_uleb(out, il)
            if rhi >= 0 { w_emit_expr(rhi, out, ldepth) } else { out.push(0x42); w_sleb(out, 0) }
            out.push(0x21); w_uleb(out, btmp)

            out.push(0x02); out.push(0x40)
            out.push(0x03); out.push(0x40)
            out.push(0x20); w_uleb(out, il)
            out.push(0x20); w_uleb(out, btmp)
            if incl != 0 { out.push(0x55) } else { out.push(0x59) }
            out.push(0x0D); w_uleb(out, 1)
            w_emit_block(g_n_i1[e], out, false, 0)
            out.push(0x20); w_uleb(out, il)
            out.push(0x42); w_sleb(out, 1); out.push(0x7C)
            out.push(0x21); w_uleb(out, il)
            out.push(0x0C); w_uleb(out, 0)
            out.push(0x0B); out.push(0x0B)
        }
        out.push(0x42); w_sleb(out, 0)
        return
    }
    if k == NK_BREAK {
        out.push(0x0C); w_uleb(out, ldepth + 1)
        out.push(0x42); w_sleb(out, 0)
        return
    }
    if k == NK_CONTINUE {
        out.push(0x0C); w_uleb(out, ldepth)
        out.push(0x42); w_sleb(out, 0)
        return
    }
    if k == NK_MATCH {
        let stmp = g_w_locals.get_or("__wasm_str_tmp", 0)
        w_emit_expr(g_n_i0[e], out, ldepth)
        out.push(0x21); w_uleb(out, stmp)
        w_emit_match_chain(stmp, e, 0, out, ldepth)
        return
    }
    if k == NK_METHOD_CALL {
        let r: i64 = g_n_i0[e]
        let mth = g_n_s0.get(e)
        let nargs = ast_clen(e)
        if r >= 0 && g_n_kind[r] == NK_PATH {
            let mname = g_n_s0.get(r)
            if str.eq(mname, "wasm") && str.eq(mth, "state_get") && nargs >= 1 {
                w_emit_expr(g_n_i0[ast_child(e, 0)], out, ldepth)
                out.push(0xA7); out.push(0x41); w_sleb(out, 3); out.push(0x74)
                out.push(0x29); w_uleb(out, 3); w_uleb(out, W_STATE_BASE)
                return
            }
            if str.eq(mname, "wasm") && str.eq(mth, "state_set") && nargs >= 2 {
                w_emit_expr(g_n_i0[ast_child(e, 0)], out, ldepth)
                out.push(0xA7); out.push(0x41); w_sleb(out, 3); out.push(0x74)
                w_emit_expr(g_n_i0[ast_child(e, 1)], out, ldepth)
                out.push(0x37); w_uleb(out, 3); w_uleb(out, W_STATE_BASE)
                out.push(0x42); w_sleb(out, 0)
                return
            }
            if str.eq(mname, "mem") && str.eq(mth, "load") && nargs >= 1 {
                w_emit_expr(g_n_i0[ast_child(e, 0)], out, ldepth)
                out.push(0xA7); out.push(0x41); w_sleb(out, 3); out.push(0x74)
                out.push(0x29); w_uleb(out, 3); w_uleb(out, W_MEM_BASE)
                return
            }
            if str.eq(mname, "mem") && str.eq(mth, "store") && nargs >= 2 {
                w_emit_expr(g_n_i0[ast_child(e, 0)], out, ldepth)
                out.push(0xA7); out.push(0x41); w_sleb(out, 3); out.push(0x74)
                w_emit_expr(g_n_i0[ast_child(e, 1)], out, ldepth)
                out.push(0x37); w_uleb(out, 3); w_uleb(out, W_MEM_BASE)
                out.push(0x42); w_sleb(out, 0)
                return
            }
            let iname = w_host_import_name(mname, mth)
            if str.len(iname) > 0 {
                let mask = w_host_str_mask(mname, mth)
                let stmp = g_w_locals.get_or("__wasm_str_tmp", 0)
                var ai: i64 = 0
                while ai < nargs {
                    w_emit_expr(g_n_i0[ast_child(e, ai)], out, ldepth)
                    if (mask & (1 << ai)) != 0 {
                        out.push(0x22); w_uleb(out, stmp)
                        out.push(0xA7)
                        out.push(0x20); w_uleb(out, stmp)
                        out.push(0x42); w_sleb(out, 32); out.push(0x88); out.push(0xA7)
                    }
                    ai += 1
                }
                out.push(0x10); w_uleb(out, g_w_imp_idx.get_or(iname, 0))
                if !w_host_has_ret(mname, mth) {
                    out.push(0x42); w_sleb(out, 0)
                }
                return
            }
        }
        out.push(0x42); w_sleb(out, 0)
        return
    }
    if k == NK_CALL {
        let nargs = ast_clen(e)
        var i: i64 = 0
        while i < nargs {
            w_emit_expr(g_n_i0[ast_child(e, i)], out, ldepth)
            i += 1
        }
        let callee: i64 = g_n_i0[e]
        if callee >= 0 && g_n_kind[callee] == NK_PATH {
            let cname = g_n_s0.get(callee)
            if g_w_fn_idx.contains(cname) {
                out.push(0x10); w_uleb(out, g_w_fn_idx.get_or(cname, 0))
            } else {
                g_w_err = str.concat("wasm: unknown function `", str.concat(cname, "`"))
                out.push(0x42); w_sleb(out, 0)
            }
        }
        return
    }
    if k == NK_BECOME {
        let call: i64 = g_n_i0[e]
        if call >= 0 && g_n_kind[call] == NK_CALL {
            w_emit_expr(call, out, ldepth)
            out.push(0x0F)
        }
        return
    }
    if k == NK_RETURN {
        let rv: i64 = g_n_i0[e]
        if rv >= 0 { w_emit_expr(rv, out, ldepth) } else { out.push(0x42); w_sleb(out, 0) }
        out.push(0x0F)
        return
    }
    if k == NK_BLOCK { w_emit_block(e, out, true, ldepth); return }
    out.push(0x42); w_sleb(out, 0)
}

fn w_fn_param_count(f: i64) -> i64 {
    var cnt: i64 = 0
    let n = ast_clen(f)
    var i: i64 = 0
    while i < n {
        if g_n_kind[ast_child(f, i)] == NK_PARAM { cnt += 1 }
        i += 1
    }
    cnt
}

fn w_emit_fn_body(f: i64) -> Bytes {
    g_w_locals.clear()
    g_w_extra_loc = 0
    let n = ast_clen(f)
    var i: i64 = 0
    var pidx: i64 = 0
    while i < n {
        let ch = ast_child(f, i)
        if g_n_kind[ch] == NK_PARAM {
            g_w_locals.insert(g_n_s0.get(ch), pidx)
            pidx += 1
        }
        i += 1
    }
    g_w_locals.insert("__wasm_str_tmp", pidx)
    g_w_extra_loc += 1

    let body: i64 = g_n_i2[f]
    if body >= 0 { w_collect_locals(body) }

    var instrs = Bytes.with_capacity(256)
    if body < 0 {
        instrs.push(0x42); w_sleb(instrs, 0)
    } else if (g_n_i0[f] & FN_EXPR_BODY) != 0 {
        w_emit_expr(body, instrs, 0)
    } else {
        w_emit_block(body, instrs, true, 0)
    }
    instrs.push(0x0B) // end

    var out = Bytes.with_capacity(instrs.len() + 16)
    if g_w_extra_loc > 0 {
        w_uleb(out, 1)
        w_uleb(out, g_w_extra_loc)
        out.push(WT_I64)
    } else {
        w_uleb(out, 0)
    }
    w_push_bytes(out, instrs)
    out
}

pub fn wasm_emit_module(mod_node: i64) -> Bytes {
    w_init()
    let n = ast_clen(mod_node)

    // Pass 1: consts & host import prescan
    var i: i64 = 0
    while i < n {
        let it = ast_child(mod_node, i)
        let k: i64 = g_n_kind[it]
        if k == NK_CONST {
            g_w_consts.insert(g_n_s0.get(it), w_eval_const(g_n_i1[it]))
        } else if k == NK_FN && g_n_i2[it] >= 0 {
            w_prescan_node(g_n_i2[it])
        }
        i += 1
    }

    let num_imports = g_w_imp_name.len()
    var fns = Vec.with_capacity(32)
    var exp_names = StrVec.with_capacity(32)
    var exp_idxs = Vec.with_capacity(32)

    // Pass 2: assign function indices
    i = 0
    while i < n {
        let it = ast_child(mod_node, i)
        if g_n_kind[it] == NK_FN && g_n_i2[it] >= 0 {
            let fname = g_n_s0.get(it)
            let fidx = num_imports + fns.len()
            g_w_fn_idx.insert(fname, fidx)
            let flags: i64 = g_n_i0[it]
            if (flags & FN_PUB) != 0 || (flags & FN_EXPORT) != 0 || str.eq(fname, "main") {
                exp_names.push(fname)
                exp_idxs.push(fidx)
            }
            fns.push(it)
        }
        i += 1
    }

    // Pass 3: emit function bodies first so all string literals are interned!
    var code_sec = Bytes.with_capacity(1024)
    w_uleb(code_sec, fns.len())
    i = 0
    while i < fns.len() {
        let body_bytes = w_emit_fn_body(fns[i])
        w_uleb(code_sec, body_bytes.len())
        w_push_bytes(code_sec, body_bytes)
        i += 1
    }

    var wasm = Bytes.with_capacity(code_sec.len() + g_w_str_data.len() + 256)
    // Magic + Version
    wasm.push(0x00); wasm.push(0x61); wasm.push(0x73); wasm.push(0x6D)
    wasm.push(0x01); wasm.push(0x00); wasm.push(0x00); wasm.push(0x00)

    // Section 1: Type section
    var type_sec = Bytes.with_capacity(128)
    w_uleb(type_sec, num_imports + fns.len())
    i = 0
    while i < num_imports {
        w_emit_import_sig(type_sec, g_w_imp_mod.get(i), g_w_imp_mth.get(i))
        i += 1
    }
    i = 0
    while i < fns.len() {
        let pc = w_fn_param_count(fns[i])
        type_sec.push(0x60)
        w_uleb(type_sec, pc)
        var pi: i64 = 0
        while pi < pc { type_sec.push(WT_I64); pi += 1 }
        w_uleb(type_sec, 1)
        type_sec.push(WT_I64)
        i += 1
    }
    w_section(wasm, 1, type_sec)

    // Section 2: Import section
    if num_imports > 0 {
        var imp_sec = Bytes.with_capacity(128)
        w_uleb(imp_sec, num_imports)
        i = 0
        while i < num_imports {
            w_name(imp_sec, "env")
            w_name(imp_sec, g_w_imp_name.get(i))
            imp_sec.push(0x00)
            w_uleb(imp_sec, i)
            i += 1
        }
        w_section(wasm, 2, imp_sec)
    }

    // Section 3: Function section
    var func_sec = Bytes.with_capacity(64)
    w_uleb(func_sec, fns.len())
    i = 0
    while i < fns.len() {
        w_uleb(func_sec, num_imports + i)
        i += 1
    }
    w_section(wasm, 3, func_sec)

    // Section 5: Memory section (2 pages = 128 KiB)
    var mem_sec = Bytes.with_capacity(8)
    w_uleb(mem_sec, 1); mem_sec.push(0x00); w_uleb(mem_sec, 2)
    w_section(wasm, 5, mem_sec)

    // Section 7: Export section
    var exp_sec = Bytes.with_capacity(128)
    w_uleb(exp_sec, exp_names.len() + 1)
    w_name(exp_sec, "memory"); exp_sec.push(0x02); w_uleb(exp_sec, 0)
    i = 0
    while i < exp_names.len() {
        w_name(exp_sec, exp_names.get(i))
        exp_sec.push(0x00)
        w_uleb(exp_sec, exp_idxs[i])
        i += 1
    }
    w_section(wasm, 7, exp_sec)

    // Section 10: Code section
    w_section(wasm, 10, code_sec)

    // Section 11: Data section
    if g_w_str_data.len() > 0 {
        var data_sec = Bytes.with_capacity(g_w_str_data.len() + 16)
        w_uleb(data_sec, 1)
        data_sec.push(0x00)
        data_sec.push(0x41)
        w_sleb(data_sec, W_STR_BASE)
        data_sec.push(0x0B)
        w_uleb(data_sec, g_w_str_data.len())
        w_push_bytes(data_sec, g_w_str_data)
        w_section(wasm, 11, data_sec)
    }
    wasm
}

pub fn wasm_last_error() -> str { g_w_err }
