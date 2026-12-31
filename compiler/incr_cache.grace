// compiler/incr_cache.grace — Definition-Level Signature-Firewalled Incremental
// BLAKE3 Query Cache (`Stage<R>` Architecture) & Reaching-Test Selection.
//
// Computes two BLAKE3 digests per top-level definition in a module:
//   1. `sig_hash`  — covers only the public interface (name, params, return/throws/effect
//      types, struct/enum layout), IGNORING function bodies. Editing a body without
//      changing its signature keeps `sig_hash` identical, firewalling downstream callers!
//   2. `body_hash` — covers the exact body AST tokens/structure.
//
// Also extracts transitive call/reference edges between definitions and `test "..."`
// blocks so `incr_affected_tests(...)` identifies the exact minimal subset of tests
// whose transitive dependency closure reaches any modified definition.

use std.str
use std.fs
use std.crypto_pure.{blake3_str, blake3_bytes}
use std.collections.{StrMap, Dict}
use compiler.ast.*
use compiler.gmeta.{gmeta_cache_root_ro}

/// Computes the 64-char hex BLAKE3-256 digest of `s` (re-exported for compiler modules).
pub fn incr_blake3_str(s: str) -> str {
    blake3_str(s)
}

fn incr_hash_type(ty: i64, mut sb: StringBuilder) {
    if ty < 0 { sb.push_str("_"); return }
    let k: i64 = g_n_kind[ty]
    sb.push_i64(k)
    sb.push_byte(58)
    if k == NK_TY_PATH {
        sb.push_str(sym_str(g_n_sym0[ty]))
        let n = ast_clen(ty)
        if n > 0 {
            sb.push_byte(91)
            var i: i64 = 0
            while i < n {
                if i > 0 { sb.push_byte(44) }
                incr_hash_type(ast_child(ty, i), mut sb)
                i += 1
            }
            sb.push_byte(93)
        }
    } else if k == NK_TY_REF {
        sb.push_i64(g_n_i0[ty])
        sb.push_byte(40)
        incr_hash_type(g_n_i1[ty], mut sb)
        sb.push_byte(41)
    } else if k == NK_TY_UNION || k == NK_TY_TUPLE {
        let n = ast_clen(ty)
        var i: i64 = 0
        while i < n {
            if i > 0 { sb.push_byte(124) }
            incr_hash_type(ast_child(ty, i), mut sb)
            i += 1
        }
    } else if k == NK_TY_FN {
        sb.push_i64(g_n_i3[ty])
        sb.push_byte(40)
        var i: i64 = 0
        while i < ast_clen(ty) {
            if i > 0 { sb.push_byte(44) }
            incr_hash_type(ast_child(ty, i), mut sb)
            i += 1
        }
        sb.push_str(")->")
        incr_hash_type(g_n_i0[ty], mut sb)
    } else if k == NK_TY_OPT || k == NK_TY_SLICE || k == NK_TY_ARRAY {
        incr_hash_type(g_n_i0[ty], mut sb)
    }
    let ps = ast_ty_prov_sym(ty)
    if ps > 0 {
        sb.push_str("@of(")
        sb.push_str(sym_str(ps))
        sb.push_byte(41)
    }
}

fn incr_hash_expr(e: i64, mut sb: StringBuilder, mut refs: StrVec, mut seen: StrMap, depth: i64) {
    if e < 0 || depth > 96 { return }
    let k: i64 = g_n_kind[e]
    sb.push_i64(k)
    sb.push_byte(58)
    if k == NK_LIT_INT || k == NK_LIT_CHAR || k == NK_LIT_BYTE || k == NK_LIT_BOOL {
        sb.push_i64(g_n_i0[e])
        sb.push_byte(59)
        return
    }
    if k == NK_LIT_STR || k == NK_LIT_CSTR || k == NK_LIT_TAGSTR || k == NK_LIT_FLOAT {
        sb.push_str(ast_str0(e))
        sb.push_byte(59)
        return
    }
    if k == NK_LIT_BYTES {
        sb.push_str(blake3_bytes(ast_blit_bytes(g_n_i0[e])))
        sb.push_byte(59)
        return
    }
    if k == NK_PATH {
        let nm = sym_str(g_n_sym0[e])
        sb.push_str(nm)
        sb.push_byte(59)
        if !seen.contains(nm) {
            seen.insert(nm, 1)
            refs.push(nm)
        }
        return
    }
    if g_n_sym0[e] > 0 {
        sb.push_str(sym_str(g_n_sym0[e]))
        sb.push_byte(44)
    }
    sb.push_i64(g_n_i0[e]); sb.push_byte(44)
    if k == NK_STMT_LET || k == NK_STMT_VAR {
        incr_hash_type(g_n_i0[e], mut sb)
        incr_hash_expr(g_n_i1[e], mut sb, mut refs, mut seen, depth + 1)
    } else if k == NK_STMT_EXPR || k == NK_STMT_DEFER || k == NK_RETURN || k == NK_THROW ||
              k == NK_BECOME || k == NK_BREAK || k == NK_TRY || k == NK_COMPTIME ||
              k == NK_LOOP || k == NK_FIELD_ACCESS || k == NK_CALL || k == NK_METHOD_CALL ||
              k == NK_ARG || k == NK_MATCH || k == NK_WITH || k == NK_HANDLE || k == NK_BLOCK
    {
        incr_hash_expr(g_n_i0[e], mut sb, mut refs, mut seen, depth + 1)
    } else if k == NK_UNARY {
        incr_hash_expr(g_n_i1[e], mut sb, mut refs, mut seen, depth + 1)
    } else if k == NK_BINARY || k == NK_ASSIGN {
        incr_hash_expr(g_n_i1[e], mut sb, mut refs, mut seen, depth + 1)
        incr_hash_expr(g_n_i2[e], mut sb, mut refs, mut seen, depth + 1)
    } else if k == NK_IF || k == NK_MATCH_ARM {
        incr_hash_expr(g_n_i0[e], mut sb, mut refs, mut seen, depth + 1)
        incr_hash_expr(g_n_i1[e], mut sb, mut refs, mut seen, depth + 1)
        incr_hash_expr(g_n_i2[e], mut sb, mut refs, mut seen, depth + 1)
    } else if k == NK_WHILE || k == NK_FOR || k == NK_INDEX || k == NK_RANGE ||
              k == NK_CATCH || k == NK_CAST || k == NK_IS || k == NK_CLOSURE ||
              k == NK_STMT_ASSERT || k == NK_STMT_CHECK
    {
        incr_hash_expr(g_n_i0[e], mut sb, mut refs, mut seen, depth + 1)
        incr_hash_expr(g_n_i1[e], mut sb, mut refs, mut seen, depth + 1)
    }
    let cl = ast_clen(e)
    var i: i64 = 0
    while i < cl {
        incr_hash_expr(ast_child(e, i), mut sb, mut refs, mut seen, depth + 1)
        i += 1
    }
    sb.push_byte(59)
}

/// Computes per-definition signature BLAKE3 digest (body-firewalled) and body BLAKE3 digest
/// for all user definitions in module 0 (`mod_node`).
pub fn incr_compute_def_digests(
    mod_node: i64,
    mut def_names: StrVec,
    mut sig_hashes: StrVec,
    mut body_hashes: StrVec,
    mut dep_edges: StrVec
) {
    if mod_node < 0 { return }
    let n = ast_clen(mod_node)
    var i: i64 = 0
    while i < n {
        let it = ast_child(mod_node, i)
        if g_n_mod[it] != 0 { i += 1; continue }
        let k: i64 = g_n_kind[it]
        if k == NK_FN {
            let nm = sym_str(g_n_sym0[it])
            var ssb = StringBuilder.with_capacity(128)
            ssb.push_str("fn:")
            ssb.push_str(nm)
            ssb.push_byte(58)
            ssb.push_i64(g_n_i0[it])
            ssb.push_byte(40)
            var pi: i64 = 0
            while pi < ast_clen(it) {
                let ch = ast_child(it, pi)
                if g_n_kind[ch] == NK_PARAM {
                    ssb.push_i64(g_n_i0[ch])
                    ssb.push_byte(58)
                    incr_hash_type(g_n_i1[ch], mut ssb)
                    ssb.push_byte(44)
                } else if g_n_kind[ch] == NK_CLAUSE_EFF {
                    ssb.push_str("!eff:")
                    ssb.push_str(sym_str(g_n_sym0[ch]))
                }
                pi += 1
            }
            ssb.push_str(")->")
            incr_hash_type(g_n_i1[it], mut ssb)
            ssb.push_str("!throws:")
            incr_hash_type(g_n_i3[it], mut ssb)
            let sig_h = incr_blake3_str(ssb.finish())

            var bsb = StringBuilder.with_capacity(256)
            var refs = StrVec.new()
            var seen = StrMap.with_capacity(16)
            incr_hash_expr(g_n_i2[it], mut bsb, mut refs, mut seen, 0)
            let body_h = incr_blake3_str(bsb.finish())

            def_names.push(nm)
            sig_hashes.push(sig_h)
            body_hashes.push(body_h)
            var esb = StringBuilder.with_capacity(64)
            var ri: i64 = 0
            while ri < refs.len() {
                if ri > 0 { esb.push_byte(44) }
                esb.push_str(refs.get(ri))
                ri += 1
            }
            dep_edges.push(esb.finish())
        } else if k == NK_STRUCT || k == NK_ENUM {
            let nm = sym_str(g_n_sym0[it])
            var ssb = StringBuilder.with_capacity(128)
            ssb.push_str(if k == NK_STRUCT { "struct:" } else { "enum:" })
            ssb.push_str(nm)
            ssb.push_byte(58)
            ssb.push_i64(g_n_i0[it])
            var fi: i64 = 0
            while fi < ast_clen(it) {
                let ch = ast_child(it, fi)
                ssb.push_byte(44)
                ssb.push_str(sym_str(g_n_sym0[ch]))
                ssb.push_byte(58)
                if k == NK_STRUCT { incr_hash_type(g_n_i0[ch], mut ssb) }
                else { ssb.push_i64(g_n_i0[ch]) }
                fi += 1
            }
            let h = incr_blake3_str(ssb.finish())
            def_names.push(nm)
            sig_hashes.push(h)
            body_hashes.push(h)
            dep_edges.push("")
        } else if k == NK_TEST {
            let tname = str.concat("test:", ast_str0(it))
            var bsb = StringBuilder.with_capacity(256)
            var refs = StrVec.new()
            var seen = StrMap.with_capacity(16)
            incr_hash_expr(g_n_i0[it], mut bsb, mut refs, mut seen, 0)
            let bh = incr_blake3_str(bsb.finish())
            def_names.push(tname)
            sig_hashes.push(bh)
            body_hashes.push(bh)
            var esb = StringBuilder.with_capacity(64)
            var ri: i64 = 0
            while ri < refs.len() {
                if ri > 0 { esb.push_byte(44) }
                esb.push_str(refs.get(ri))
                ri += 1
            }
            dep_edges.push(esb.finish())
        }
        i += 1
    }
}

/// Computes the transitive set of definitions whose verification/tests are invalidated
/// given previous `(prev_sigs, prev_bodies)` vs current `(def_names, cur_sigs, cur_bodies, dep_edges)`.
/// Signature firewall: if only `body_hash` changed (not `sig_hash`), downstream callers
/// do NOT need re-typechecking, while tests transitively reaching the changed body DO run!
pub fn incr_compute_invalidated(
    def_names: StrVec,
    cur_sigs: StrVec,
    cur_bodies: StrVec,
    dep_edges: StrVec,
    prev_sigs: Dict,
    prev_bodies: Dict,
    mut recheck_defs: StrVec,
    mut affected_tests: StrVec
) {
    let n = def_names.len()
    var sig_dirty = StrMap.with_capacity(16)
    var body_dirty = StrMap.with_capacity(16)
    var i: i64 = 0
    while i < n {
        let nm = def_names.get(i)
        let cs = cur_sigs.get(i)
        let cb = cur_bodies.get(i)
        let ps = prev_sigs.get_or(nm, "")
        let pb = prev_bodies.get_or(nm, "")
        if !str.eq(cs, ps) {
            sig_dirty.insert(nm, 1)
            body_dirty.insert(nm, 1)
        } else if !str.eq(cb, pb) {
            body_dirty.insert(nm, 1)
        }
        i += 1
    }

    // 1. Typecheck invalidation: only propagates across SIGNATURE changes (signature firewall!)
    //    plus direct body edits.
    var check_dirty = StrMap.with_capacity(16)
    i = 0
    while i < n {
        let nm = def_names.get(i)
        if body_dirty.contains(nm) { check_dirty.insert(nm, 1) }
        else {
            let deps = str.split(dep_edges.get(i), ",")
            var di: i64 = 0
            while di < deps.len() {
                if sig_dirty.contains(deps.get(di)) {
                    check_dirty.insert(nm, 1)
                    break
                }
                di += 1
            }
        }
        i += 1
    }

    // 2. Reaching-test selection: propagate `body_dirty` transitively through call graph!
    var reach_dirty = StrMap.with_capacity(32)
    i = 0
    while i < n {
        let nm = def_names.get(i)
        if body_dirty.contains(nm) { reach_dirty.insert(nm, 1) }
        i += 1
    }
    var changed = true
    while changed {
        changed = false
        i = 0
        while i < n {
            let nm = def_names.get(i)
            if !reach_dirty.contains(nm) {
                let deps = str.split(dep_edges.get(i), ",")
                var di: i64 = 0
                while di < deps.len() {
                    if reach_dirty.contains(deps.get(di)) {
                        reach_dirty.insert(nm, 1)
                        changed = true
                        break
                    }
                    di += 1
                }
            }
            i += 1
        }
    }

    i = 0
    while i < n {
        let nm = def_names.get(i)
        if str.starts_with(nm, "test:") {
            if reach_dirty.contains(nm) {
                affected_tests.push(str.slice(nm, 5, str.len(nm)))
            }
        } else if check_dirty.contains(nm) {
            recheck_defs.push(nm)
        }
        i += 1
    }
}

/// Persists definition-level BLAKE3 cache state to `<cache>/incr/<key>.gincr`.
pub fn incr_cache_store(cache_key: str, def_names: StrVec, sig_hashes: StrVec, body_hashes: StrVec) with fs.Write {
    let dir = fs.path_join(gmeta_cache_root_ro(), "incr")
    let _ = fs.mkdir_all(dir)
    let path = fs.path_join(dir, str.concat(incr_blake3_str(cache_key), ".gincr"))
    var sb = StringBuilder.with_capacity(def_names.len() * 140)
    var i: i64 = 0
    while i < def_names.len() {
        sb.push_str(def_names.get(i))
        sb.push_byte(9)
        sb.push_str(sig_hashes.get(i))
        sb.push_byte(9)
        sb.push_str(body_hashes.get(i))
        sb.push_byte(10)
        i += 1
    }
    fs.write_text(path, sb.finish())
}

/// Loads previous definition-level BLAKE3 cache state into `(prev_sigs, prev_bodies)`.
pub fn incr_cache_load(cache_key: str, mut prev_sigs: Dict, mut prev_bodies: Dict) -> bool with fs.Read {
    let dir = fs.path_join(gmeta_cache_root_ro(), "incr")
    let path = fs.path_join(dir, str.concat(incr_blake3_str(cache_key), ".gincr"))
    if !fs.is_file(path) { return false }
    let lines = fs.read_text(path).lines()
    for ln in lines {
        let parts = str.split(ln, "\t")
        if parts.len() >= 3 {
            prev_sigs.set(parts.get(0), parts.get(1))
            prev_bodies.set(parts.get(0), parts.get(2))
        }
    }
    true
}
