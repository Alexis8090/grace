// Which functions return something that still belongs to somebody else. `fn f(x: X) -> T of(x)` may hand out a
// part of `x`, or a value of its own that only refers to `x`: the body tells. Used by the checker, where nobody
// else may become the owner of a part, and by the lowering, which drops only what the function made.

use std.str
use std.collections.HashSet
use compiler.ast.*

pub static mut g_fn_lends: HashSet = 0 // functions whose result belongs to one of their arguments

pub fn ast_diverges(e: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_RETURN || k == NK_THROW || k == NK_BREAK || k == NK_CONTINUE || k == NK_LOOP { return true }
    if k == NK_CALL {
        let cal: i64 = g_n_i0[e]
        if cal >= 0 && g_n_kind[cal] == NK_PATH {
            let cn = sym_str(g_n_sym0[cal])
            return cn == "panic" || cn == "unreachable" || cn == "todo"
        }
        return false
    }
    if k == NK_BLOCK {
        if g_n_i0[e] >= 0 && ast_diverges(g_n_i0[e]) { return true }
        let n = ast_clen(e)
        if n > 0 {
            let last = ast_child(e, n - 1)
            let lk: i64 = g_n_kind[last]
            if lk == NK_STMT_EXPR { return ast_diverges(g_n_i0[last]) }
            if lk == NK_STMT_ASSERT && g_n_i0[last] >= 0 && g_n_kind[g_n_i0[last]] == NK_LIT_BOOL && g_n_i0[g_n_i0[last]] == 0 { return true }
        }
    }
    false
}

/// Whether `e` makes its value on every path that has one
pub fn ast_fresh(e: i64) -> bool {
    if e < 0 || g_chk_closures.get_or(e, 0) == CL_KEPT { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_CALL || k == NK_METHOD_CALL || k == NK_STRUCT_LIT || k == NK_ARRAY_LIT || k == NK_LIT_BSTR || k == NK_LIT_BYTES { return true }
    if k == NK_UNARY { return g_n_i0[e] == UOP_TAKE }
    if k == NK_LIT_INT { return g_n_i0[e] == 0 }
    if k == NK_TUPLE {
        var i: i64 = 0
        while i < ast_clen(e) {
            let c = ast_child(e, i)
            if !(g_n_kind[c] >= NK_LIT_INT && g_n_kind[c] <= NK_LIT_TAGSTR) && !ast_fresh(c) { return false }
            i += 1
        }
        return true
    }
    if k == NK_BLOCK { return ast_diverges(e) || ast_fresh(g_n_i0[e]) }
    if k == NK_IF { return ast_fresh(g_n_i1[e]) && ast_fresh(g_n_i2[e]) }
    if k == NK_MATCH {
        var i: i64 = 0
        while i < ast_clen(e) {
            let b: i64 = g_n_i2[ast_child(e, i)]
            if !ast_diverges(b) && !ast_fresh(b) { return false }
            i += 1
        }
        return ast_clen(e) > 0
    }
    false
}

// Whether the body `e` of a `__drop` frees field `f` of `self` by hand: gives it to a function of the runtime
pub fn ast_frees(e: i64, f: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_BLOCK {
        for i in 0..ast_clen(e) { if ast_frees(ast_child(e, i), f) { return true } }
        return ast_frees(g_n_i0[e], f)
    }
    if k == NK_STMT_EXPR || k == NK_LOOP || k == NK_STMT_DEFER { return ast_frees(g_n_i0[e], f) }
    if k == NK_STMT_LET || k == NK_STMT_VAR { return ast_frees(g_n_i1[e], f) }
    if k == NK_IF { return ast_frees(g_n_i1[e], f) || ast_frees(g_n_i2[e], f) }
    if k == NK_WHILE || k == NK_FOR { return ast_frees(g_n_i1[e], f) }
    if k == NK_METHOD_CALL && g_n_kind[g_n_i0[e]] == NK_PATH {
        let m = sym_str(g_n_sym0[g_n_i0[e]])
        if m == "__rt" || m == "__mem" || str.starts_with(m, "rt_") {
            for i in 0..ast_clen(e) {
                var x: i64 = g_n_i0[ast_child(e, i)]
                while x >= 0 && g_n_kind[x] == NK_CAST { x = g_n_i0[x] }
                if x >= 0 && g_n_kind[x] == NK_FIELD_ACCESS && g_n_sym0[x] == f { return true }
            }
        }
    }
    false
}

// Whether pattern `pat` gives `sym` to something that it takes over at some point, see `CL_TAKEN`
pub fn ast_taken(pat: i64, sym: i64) -> bool {
    if pat < 0 { return false }
    if g_n_kind[pat] == NK_PAT_IDENT { return g_n_sym0[pat] == sym && (g_chk_closures.get_or(pat, 0) & CL_TAKEN) != 0 }
    for i in 0..ast_clen(pat) { if ast_taken(ast_child(pat, i), sym) { return true } }
    false
}

/// Whether some value that `e` may have belongs to somebody else, or has an LK_VIEW entry
pub fn ast_kept(e: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if (g_chk_closures.get_or(e, 0) & (CL_KEPT | CL_VIEW)) != 0 { return true }
    if k == NK_BLOCK || k == NK_TRY { return ast_kept(g_n_i0[e]) }
    if k == NK_IF || k == NK_BINARY { return ast_kept(g_n_i1[e]) || ast_kept(g_n_i2[e]) }
    if k == NK_CATCH { return ast_kept(g_n_i0[e]) || ast_kept(g_n_i1[e]) }
    if k == NK_MATCH { for i in 0..ast_clen(e) { if ast_kept(g_n_i2[ast_child(e, i)]) { return true } } }
    if k == NK_TUPLE { for i in 0..ast_clen(e) { if ast_kept(ast_child(e, i)) { return true } } }
    false
}

// `ast_fresh` for function `f`, knowing that a call may lend out something too
fn made(f: i64, e: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_CALL {
        let cal: i64 = g_n_i0[e]
        let g: i64 = if cal >= 0 && g_n_kind[cal] == NK_PATH { mod_resolve_local_pure(g_n_mod[f], g_n_sym0[cal]).nid } else { -1 }
        return g >= 0 && g_n_kind[g] == NK_FN && g_n_i1[g] >= 0 && g_n_kind[g_n_i1[g]] != NK_TY_REF && !g_fn_lends.contains(g)
    }
    k != NK_METHOD_CALL && ast_fresh(e)
}

// The number of times that `node` declares `sym`, or -1 when a value it gives `sym` was not made there
fn made_local(f: i64, node: i64, sym: i64) -> i64 {
    if node < 0 { return 0 }
    let k: i64 = g_n_kind[node]
    if k == NK_STMT_LET || k == NK_STMT_VAR {
        if g_n_sym0[node] != sym || (g_n_i3[node] >= 0 && g_n_kind[g_n_i3[node]] != NK_PAT_IDENT) { return 0 }
        return if made(f, g_n_i1[node]) { 1 } else { -1 }
    }
    if k == NK_ASSIGN {
        let t: i64 = g_n_i1[node]
        return if t >= 0 && g_n_kind[t] == NK_PATH && g_n_sym0[t] == sym && !made(f, g_n_i2[node]) { -1 } else { 0 }
    }
    if k == NK_STMT_EXPR || k == NK_LOOP || k == NK_WITH { return made_local(f, g_n_i0[node], sym) }
    if k == NK_WHILE || k == NK_FOR { return made_local(f, g_n_i1[node], sym) }
    if k == NK_IF { return both(made_local(f, g_n_i1[node], sym), made_local(f, g_n_i2[node], sym)) }
    var n: i64 = 0
    if k == NK_BLOCK || k == NK_MATCH {
        var i: i64 = 0
        while i < ast_clen(node) {
            let c = ast_child(node, i)
            n = both(n, made_local(f, if k == NK_MATCH { g_n_i2[c] } else { c }, sym))
            i += 1
        }
    }
    if k == NK_BLOCK { both(n, made_local(f, g_n_i0[node], sym)) } else { n }
}

fn both(a: i64, b: i64) -> i64 { if a < 0 || b < 0 { -1 } else { a + b } }

fn gives(f: i64, e: i64) -> bool {
    if e < 0 { return false }
    let k: i64 = g_n_kind[e]
    if k == NK_PATH { return made_local(f, g_n_i2[f], g_n_sym0[e]) > 0 }
    if k == NK_BLOCK { return gives(f, g_n_i0[e]) }
    if k == NK_IF { return gives(f, g_n_i1[e]) && gives(f, g_n_i2[e]) }
    made(f, e)
}

fn returns_give(f: i64, id: i64) -> bool {
    if id < 0 { return true }
    let k: i64 = g_n_kind[id]
    if k == NK_RETURN { return gives(f, g_n_i0[id]) }
    if k == NK_BLOCK {
        var i: i64 = 0
        while i < ast_clen(id) {
            if !returns_give(f, ast_child(id, i)) { return false }
            i += 1
        }
        return returns_give(f, g_n_i0[id])
    }
    if k == NK_STMT_EXPR || k == NK_LOOP || k == NK_WITH { return returns_give(f, g_n_i0[id]) }
    if k == NK_STMT_LET || k == NK_STMT_VAR || k == NK_WHILE || k == NK_FOR { return returns_give(f, g_n_i1[id]) }
    if k == NK_CATCH { return returns_give(f, g_n_i0[id]) && returns_give(f, g_n_i1[id]) }
    if k == NK_IF { return returns_give(f, g_n_i1[id]) && returns_give(f, g_n_i2[id]) }
    if k == NK_MATCH {
        var i: i64 = 0
        while i < ast_clen(id) {
            if !returns_give(f, g_n_i2[ast_child(id, i)]) { return false }
            i += 1
        }
    }
    true
}

// Whether function `f`, which returns `T of(x)`, only ever returns what it made itself
fn fn_gives(f: i64) -> bool {
    let body: i64 = g_n_i2[f]
    if body < 0 { return false }
    if (g_n_i0[f] & FN_EXPR_BODY) != 0 || g_n_kind[body] != NK_BLOCK { return gives(f, body) }
    if g_n_i0[body] >= 0 { return gives(f, g_n_i0[body]) && returns_give(f, body) }
    let n = ast_clen(body)
    if n == 0 { return false }
    let last = ast_child(body, n - 1)
    g_n_kind[last] == NK_STMT_EXPR && g_n_i0[last] >= 0 && g_n_kind[g_n_i0[last]] == NK_RETURN && returns_give(f, body)
}

fn note(f: i64, mut fns: Vec[i64]) {
    let ty: i64 = g_n_i1[f]
    if ty >= 0 && g_n_kind[ty] != NK_TY_REF && ast_ty_prov_sym(ty) > 0 { fns.push(f) }
}

/// Fills `g_fn_lends` for the program `root`
pub fn find_lending_fns(root: i64) {
    g_fn_lends = HashSet.with_capacity(8)
    var fns = Vec[i64].new()
    var i: i64 = 0
    while i < ast_clen(root) {
        let it = ast_child(root, i)
        let k: i64 = g_n_kind[it]
        if k == NK_FN { note(it, mut fns) }
        if k == NK_IMPL {
            var j: i64 = 0
            while j < ast_clen(it) { if g_n_kind[ast_child(it, j)] == NK_FN { note(ast_child(it, j), mut fns) }; j += 1 }
        }
        i += 1
    }
    // One that returns what another lends lends it too
    var more = true
    while more {
        more = false
        for f in fns { if !g_fn_lends.contains(f) && !fn_gives(f) { g_fn_lends.insert(f); more = true } }
    }
}
