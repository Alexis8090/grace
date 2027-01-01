// Native @server handlers use the declared Grace ABI for the actual call.
// Only the dispatcher and callback boundaries exchange untyped words.
use std.str
use compiler.ast.*
use compiler.mir.*
use compiler.native_target.{NATIVE_WEB, target_wasm}
use compiler.parser.{g_link_platform}
use compiler.mir_lower.{
    MlCtx, ml_const_fn, ml_const_i64, ml_const_str,
    ml_emit_closure_val, ml_emit_expr, ml_emit_rt_call, ml_error_flag,
    ml_fn_returns_owned_str, ml_infer_expr_kind, ml_infer_type_node_kind,
    ml_loc_find, ml_release_text_temp, ml_to_f64_numeric,
}
use compiler.value_kinds.{LK_SCALAR}

// Public JSON kinds from std.json_pure. Each argument is one nonzero byte in
// the signature. The dispatcher checks this before invoking any user code.
const RPC_VOID: i64 = 0
const RPC_BOOL: i64 = 1
const RPC_INT: i64 = 2
const RPC_FLOAT: i64 = 3
const RPC_STR: i64 = 4

fn rpc_kind(ty: i64) -> i64 {
    if ty < 0 || g_n_kind[ty] == NK_TY_UNIT { return RPC_VOID }
    if g_n_kind[ty] == NK_TY_REFINED { return rpc_kind(g_n_i0[ty]) }
    if g_n_kind[ty] == NK_TY_PATH {
        let name = g_n_s1.get(ty)
        if str.eq(name, "str") { return RPC_STR }
        if str.eq(name, "bool") { return RPC_BOOL }
        if str.eq(name, "f64") || str.eq(name, "f32") { return RPC_FLOAT }
        if str.eq(name, "i64") || str.eq(name, "i32") || str.eq(name, "i16") || str.eq(name, "i8") ||
            str.eq(name, "u64") || str.eq(name, "u32") || str.eq(name, "u16") || str.eq(name, "u8") ||
            str.eq(name, "isize") || str.eq(name, "usize") || str.eq(name, "char") { return RPC_INT }
    }
    diag_error("rpc_type", "unsupported @server type", g_n_start[ty], g_n_end[ty],
        "use a string, boolean, integer or floating-point value")
    RPC_INT
}

fn rpc_suffix(kind: i64) -> str {
    if kind == RPC_STR { return "str" }
    if kind == RPC_FLOAT { return "f64" }
    if kind == RPC_BOOL { return "bool" }
    "i64"
}

fn rpc_signature(f: i64) -> str {
    var sig = StringBuilder.with_capacity(ast_clen(f))
    var i = 0
    while i < ast_clen(f) {
        let p = ast_child(f, i)
        if g_n_kind[p] == NK_PARAM {
            let kind = rpc_kind(g_n_i1[p])
            if kind == RPC_VOID || g_n_i0[p] == PM_MUT {
                diag_error("rpc_type", "@server parameters must be passed by value", g_n_start[p], g_n_end[p], "")
            }
            sig.push_byte(kind)
        }
        i += 1
    }
    sig.finish()
}

fn rpc_resolve(mut ml: MlCtx, recv: i64) -> i64 {
    if recv < 0 { return -1 }
    let name = g_n_s0.get(recv)
    if g_n_kind[recv] == NK_PATH && ml_loc_find(mut ml, name) < 0 {
        return mod_resolve_local(ml.cur_mod, name)
    }
    if g_n_kind[recv] == NK_FIELD_ACCESS {
        let base = g_n_i0[recv]
        if base >= 0 && g_n_kind[base] == NK_PATH && ml_loc_find(mut ml, g_n_s0.get(base)) < 0 {
            let mid = mod_resolve_alias(ml.cur_mod, g_n_s0.get(base))
            if mid >= 0 { return mod_resolve_member(mid, name) }
        }
    }
    -1
}

// Return -1 for an ordinary method with the same name, before evaluating it.
pub fn mir_rpc_call(mut ml: MlCtx, mut m: MirMod, e: i64, with_status: bool) -> i64 {
    let f = rpc_resolve(mut ml, g_n_i0[e])
    if f < 0 || g_n_kind[f] != NK_FN || (g_n_i0[f] & FN_SERVER) == 0 { return -1 }
    let sym = mod_mangle(g_n_mod[f], g_n_s0.get(f))
    let sig = rpc_signature(f)
    let np = str.len(sig)
    let ret = rpc_kind(g_n_i1[f])
    let zero = ml_const_i64(mut ml, mut m, 0)
    let builder = ml_emit_rt_call(mut ml, mut m, "grace_jb_new", MT_PTR, Vec[i64].new())
    var args = Vec[i64].with_capacity(6)
    args.push(builder)
    let _ = ml_emit_rt_call(mut ml, mut m, "grace_jb_begin_arr", MT_VOID, args)
    var i = 0
    while i < np && i < ast_clen(e) {
        let arg = g_n_i0[ast_child(e, i)]
        let kind = sig[i]
        var value = ml_emit_expr(mut ml, mut m, arg)
        if value < 0 { return zero }
        if kind == RPC_FLOAT {
            value = ml_to_f64_numeric(mut ml, mut m, value, ml_infer_expr_kind(mut ml, arg))
        }
        args.push(value)
        let _ = ml_emit_rt_call(mut ml, mut m, str.concat("grace_jb_push_", rpc_suffix(kind)), MT_VOID, args)
        if kind == RPC_STR { ml_release_text_temp(mut ml, mut m, arg, value) }
        let _ = args.pop()
        i += 1
    }
    let _ = ml_emit_rt_call(mut ml, mut m, "grace_jb_end_arr", MT_VOID, args)

    var callback = zero
    var arity = if with_status { 2 } else if ret == RPC_VOID { 0 } else { 1 }
    if ast_clen(e) > np {
        let cb = g_n_i0[ast_child(e, np)]
        if g_n_kind[cb] == NK_CLOSURE {
            arity = ast_clen(cb)
            if arity > 2 || (!with_status && arity > 1) {
                diag_error("rpc_callback", "too many RPC callback parameters", g_n_start[cb], g_n_end[cb], "")
            }
            let kind = ml_infer_type_node_kind(mut ml, g_n_i1[f])
            let p0 = if with_status { LK_SCALAR } else { kind }
            let p1 = if with_status { kind } else { LK_SCALAR }
            callback = ml_emit_closure_val(mut ml, mut m, cb, p0, p1, false)
        } else {
            callback = ml_emit_expr(mut ml, mut m, cb)
            if callback < 0 { return zero }
        }
    }
    args.push(ml_const_str(mut ml, mut m, sym))
    args.push(callback)
    args.push(ml_const_i64(mut ml, mut m, ret))
    args.push(ml_const_i64(mut ml, mut m, arity))
    args.push(ml_const_i64(mut ml, mut m, if with_status { 1 } else { 0 }))
    // Keep native HTTP, local dispatch and server bodies out of the browser's
    // reachability graph, even in unoptimized builds.
    let entry = if g_link_platform == NATIVE_WEB { "grace_nui_rpc_call_web" } else { "grace_nui_rpc_call" }
    let _ = ml_emit_rt_call(mut ml, mut m, entry, MT_VOID, args)
    args.clear()
    args.push(builder)
    let _ = ml_emit_rt_call(mut ml, mut m, "grace_jb_free", MT_VOID, args)
    zero
}

// Each adapter reads a parsed request and fills the caller's response builder.
// Functions reachable only via an incoming HTTP request need adapters too.
fn rpc_handler(mut ml: MlCtx, mut m: MirMod, f: i64, sym: str, sig: str) -> i64 {
    let fid = mir_add_fn(mut m, str.concat("grace_rpc_handler_", sym), 2, MT_I64, 0)
    let saved_bb = ml.cur_bb
    ml.cur_bb = mir_add_bb(mut m, fid)
    let doc = mir_new_vreg(mut m, MT_PTR)
    let _ = mir_emit(mut m, ml.cur_bb, MOP_ARG, MT_PTR, 0, doc, -1, -1, -1, 0)
    mir_set_param_vreg(mut m, fid, 0, doc)
    let out = mir_new_vreg(mut m, MT_PTR)
    let _ = mir_emit(mut m, ml.cur_bb, MOP_ARG, MT_PTR, 0, out, -1, -1, -1, 1)
    mir_set_param_vreg(mut m, fid, 1, out)
    var params = Vec[i64].with_capacity(str.len(sig))
    var args = Vec[i64].with_capacity(5)
    var i = 0
    while i < str.len(sig) {
        let kind = sig[i]
        let ty = if kind == RPC_FLOAT { MT_F64 } else { MT_I64 }
        args.clear()
        args.push(doc)
        args.push(ml_const_i64(mut ml, mut m, i))
        params.push(ml_emit_rt_call(mut ml, mut m, str.concat("grace_json_at_", rpc_suffix(kind)), ty, args))
        i += 1
    }
    let ret = rpc_kind(g_n_i1[f])
    let ret_ty = if ret == RPC_FLOAT { MT_F64 } else { MT_I64 }
    let value = ml_emit_rt_call(mut ml, mut m, sym, ret_ty, params)
    let zero = ml_const_i64(mut ml, mut m, 0)
    var failed = zero
    if g_n_i3[f] >= 0 {
        // Consume the thread-local throw flag at the RPC boundary. A thrown
        // value is an error envelope, with the same HTTP status as a response.
        let flag = ml_error_flag(mut ml, mut m)
        failed = mir_new_vreg(mut m, MT_I64)
        let _ = mir_emit(mut m, ml.cur_bb, MOP_LOAD, MT_I64, MW_I64, failed, flag, -1, -1, 0)
        let _ = mir_emit(mut m, ml.cur_bb, MOP_STORE, MT_VOID, MW_I64, -1, flag, zero, -1, 0)
    }
    args.clear()
    args.push(out)
    args.push(value)
    args.push(ml_const_i64(mut ml, mut m, ret))
    args.push(failed)
    args.push(ml_const_i64(mut ml, mut m, rpc_kind(g_n_i3[f])))
    let _ = ml_emit_rt_call(mut ml, mut m, "grace_nui_rpc_reply", MT_VOID, args)
    if ret == RPC_STR && g_n_i3[f] < 0 && ml_fn_returns_owned_str(mut ml, f) {
        args.clear()
        args.push(value)
        let _ = ml_emit_rt_call(mut ml, mut m, "grace_str_free", MT_VOID, args)
    }
    // A returned string can alias a decoded parameter. Release it only after
    // the builder has copied the response into its own buffer.
    i = 0
    while i < str.len(sig) {
        if sig[i] == RPC_STR {
            args.clear()
            args.push(params[i])
            let _ = ml_emit_rt_call(mut ml, mut m, "grace_str_free", MT_VOID, args)
        }
        i += 1
    }
    let _ = mir_emit(mut m, ml.cur_bb, MOP_RET, MT_VOID, 0, -1, failed, -1, -1, 0)
    ml.cur_bb = saved_bb
    fid
}

pub fn mir_rpc_register(mut ml: MlCtx, mut m: MirMod, root: i64) {
    if target_wasm(g_link_platform) { return }
    var i = 0
    while i < ast_clen(root) {
        let f = ast_child(root, i)
        if g_n_kind[f] == NK_FN && (g_n_i0[f] & FN_SERVER) != 0 {
            let sym = mod_mangle(g_n_mod[f], g_n_s0.get(f))
            let sig = rpc_signature(f)
            let fid = rpc_handler(mut ml, mut m, f, sym, sig)
            var args = Vec[i64].with_capacity(3)
            args.push(ml_const_str(mut ml, mut m, sym))
            args.push(ml_const_fn(mut ml, mut m, fid))
            args.push(ml_const_str(mut ml, mut m, sig))
            let _ = ml_emit_rt_call(mut ml, mut m, "grace_nui_rpc_register", MT_VOID, args)
        }
        i += 1
    }
}
