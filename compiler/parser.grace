// compiler/parser.grace — Full Recursive-Descent + Pratt Grace Parser,
// Unified View DSL (`html { ... }` & `ui { ... }`) Parser, Module Linker,
// and Compile-Time `include_str(...)` Expander.

use std.str
use std.fs
use std.sys
use std.crypto
use compiler.embedded.*
use compiler.tokens.*
use compiler.lexer.*
use compiler.ast.*
use compiler.gmeta.*
use compiler.pkg.*

// Parser cursor & state
static mut g_p_pos: i64 = 0
static mut g_p_no_struct: i64 = 0
static mut g_p_no_pipe_type: i64 = 0
static mut g_p_span_base: i64 = 0
static mut g_p_cur_dir: str = ""
static mut g_p_src: str = ""

fn p_kind() -> i64 { g_tok_kind[g_p_pos] }
fn p_start() -> i64 { g_tok_start[g_p_pos] + g_p_span_base }
fn p_end() -> i64 { g_tok_end[g_p_pos] + g_p_span_base }
fn p_nl() -> bool { g_tok_nl[g_p_pos] != 0 }
fn p_int() -> i64 { g_tok_int[g_p_pos] }
fn p_text() -> str { g_tok_text.get(g_p_pos) }
fn p_tag() -> str { g_tok_tag.get(g_p_pos) }

fn p_prev_end() -> i64 {
    if g_p_pos > 0 { return g_tok_end[g_p_pos - 1] + g_p_span_base }
    g_p_span_base
}

fn p_peek_kind(off: i64) -> i64 {
    let idx = g_p_pos + off
    let n = g_tok_kind.len()
    if idx >= n { return TK_EOF }
    g_tok_kind[idx]
}

fn p_peek_text(off: i64) -> str {
    let idx = g_p_pos + off
    if idx >= g_tok_kind.len() { return "" }
    g_tok_text.get(idx)
}

fn p_at(k: i64) -> bool { g_tok_kind[g_p_pos] == k }
fn p_eof() -> bool { g_tok_kind[g_p_pos] == TK_EOF }

fn p_at_word(w: str) -> bool {
    g_tok_kind[g_p_pos] == TK_IDENT && str.eq(g_tok_text.get(g_p_pos), w)
}

fn p_bump() {
    if g_tok_kind[g_p_pos] != TK_EOF {
        g_p_pos += 1
    }
}

fn p_eat(k: i64) -> bool {
    if g_tok_kind[g_p_pos] == k {
        p_bump()
        return true
    }
    false
}

fn p_expect(k: i64, what: str) -> i64 {
    let sp = p_end()
    if g_tok_kind[g_p_pos] == k {
        p_bump()
        return sp
    }
    diag_error("syntax_error", str.concat("expected ", what), p_start(), p_end(), "")
    sp
}

fn p_stmt_break() -> bool {
    if p_at(TK_SEMI) || p_at(TK_RBRACE) || p_eof() { return true }
    if !p_nl() { return false }
    if g_p_pos > 0 && tok_suppresses_newline(g_tok_kind[g_p_pos - 1]) { return false }
    if tok_continues_from_newline(p_kind(), p_text()) { return false }
    true
}

fn p_ident() -> str {
    let k = p_kind()
    if k == TK_IDENT || k == TK_SELF_LOWER || k == TK_SELF_UPPER || (k >= TK_AS && k <= TK_WITH) {
        let s = p_text()
        p_bump()
        return s
    }
    diag_error("expected_ident", "expected identifier", p_start(), p_end(), "")
    ""
}

fn p_member_ident() -> str {
    let k = p_kind()
    if k == TK_INT {
        let s = p_text()
        p_bump()
        return s
    }
    p_ident()
}

// Skip balanced `[ ... ]` or `( ... )` when we don't need full generic AST
fn p_skip_balanced(open_k: i64, close_k: i64) {
    if !p_at(open_k) { return }
    p_bump()
    var depth: i64 = 1
    while !p_eof() && depth > 0 {
        let k = p_kind()
        if k == open_k { depth += 1 }
        else if k == close_k { depth -= 1 }
        p_bump()
    }
}

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
fn parse_type() -> i64 {
    let st = p_start()
    var base = parse_base_type()
    // Optional `?` (Option)
    while p_eat(TK_QUESTION) {
        base = ast_new(NK_TY_OPT, st, p_prev_end(), base, 0, 0, 0, "", "")
    }
    // Optional trailing provenance clause `of(static)` / `of(a, b)` on any type
    if p_at_word("of") && p_peek_kind(1) == TK_LPAREN {
        p_bump()
        p_skip_balanced(TK_LPAREN, TK_RPAREN)
    }
    // Optional union `A | B` (suppressed inside `|param: Ty|` closure param lists)
    while g_p_no_pipe_type == 0 && p_at(TK_PIPE) {
        p_bump()
        let _rhs = parse_base_type()
    }
    base
}

fn parse_base_type() -> i64 {
    let st = p_start()
    // `ref [mut] T [of(...)]` or `&[mut] T`
    if p_at_word("ref") || p_at(TK_AMP) {
        p_bump()
        var is_mut: i64 = 0
        if p_eat(TK_MUT) { is_mut = 1 }
        let inner = parse_base_type()
        var prov: str = ""
        if p_at_word("of") {
            p_bump()
            if p_at(TK_LPAREN) {
                p_bump()
                var sb = StringBuilder.with_capacity(32)
                var depth: i64 = 1
                while !p_eof() && depth > 0 {
                    if p_at(TK_LPAREN) { depth += 1; sb.push_byte(40); p_bump() }
                    else if p_at(TK_RPAREN) {
                        depth -= 1
                        if depth > 0 { sb.push_byte(41) }
                        p_bump()
                    } else if p_at(TK_COMMA) { sb.push_byte(44); p_bump() }
                    else if p_at(TK_DOT) { sb.push_byte(46); p_bump() }
                    else { sb.push_str(p_text()); p_bump() }
                }
                prov = sb.finish()
            }
        }
        return ast_new(NK_TY_REF, st, p_prev_end(), is_mut, inner, 0, 0, prov, "")
    }
    // `of(...)` provenance type argument e.g. `Token[of(src)]`
    if p_at_word("of") && p_peek_kind(1) == TK_LPAREN {
        p_bump()
        p_skip_balanced(TK_LPAREN, TK_RPAREN)
        return ast_new(NK_TY_PATH, st, p_prev_end(), 0, 0, 0, 0, "of", "of")
    }
    // `own [mut] fn(...)` or `own T`
    if p_at_word("own") {
        p_bump()
        let _ = p_eat(TK_MUT)
        return parse_base_type()
    }
    // `mut T`
    if p_eat(TK_MUT) {
        let inner = parse_base_type()
        return ast_new(NK_TY_REF, st, p_prev_end(), 1, inner, 0, 0, "", "")
    }
    // `dyn Trait`
    if p_eat(TK_DYN) {
        return parse_base_type()
    }
    // `never` or `!`
    if p_eat(TK_NEVER) || p_eat(TK_BANG) {
        return ast_new(NK_TY_NEVER, st, p_prev_end(), 0, 0, 0, 0, "", "")
    }
    // Refined type `{ x: T | pred }`
    if p_at(TK_LBRACE) {
        p_bump()
        let bname = p_ident()
        p_expect(TK_COLON, "`:`")
        let bty = parse_type()
        var pred: i64 = -1
        if p_eat(TK_PIPE) {
            pred = parse_expr()
        }
        p_expect(TK_RBRACE, "`}`")
        return ast_new(NK_TY_REFINED, st, p_prev_end(), bty, pred, 0, 0, bname, "")
    }
    // Slice `[T]` or fixed array `[T; N]`
    if p_eat(TK_LBRACKET) {
        let elem = parse_type()
        if p_eat(TK_SEMI) {
            let len_e = parse_expr()
            p_expect(TK_RBRACKET, "`]`")
            return ast_new(NK_TY_ARRAY, st, p_prev_end(), elem, len_e, 0, 0, "", "")
        }
        p_expect(TK_RBRACKET, "`]`")
        return ast_new(NK_TY_SLICE, st, p_prev_end(), elem, 0, 0, 0, "", "")
    }
    // Tuple / unit `(T1, T2)` or `()`
    if p_eat(TK_LPAREN) {
        if p_eat(TK_RPAREN) {
            return ast_new(NK_TY_UNIT, st, p_prev_end(), 0, 0, 0, 0, "", "")
        }
        var kids = Vec.new()
        while !p_at(TK_RPAREN) && !p_eof() {
            kids.push(parse_type())
            if !p_eat(TK_COMMA) { break }
        }
        p_expect(TK_RPAREN, "`)`")
        let id = ast_new(NK_TY_TUPLE, st, p_prev_end(), 0, 0, 0, 0, "", "")
        ast_set_children(id, kids)
        return id
    }
    // Function type `fn(T1, T2) -> R`
    if p_eat(TK_FN) {
        p_expect(TK_LPAREN, "`(`")
        var kids = Vec.new()
        while !p_at(TK_RPAREN) && !p_eof() {
            kids.push(parse_type())
            if !p_eat(TK_COMMA) { break }
        }
        p_expect(TK_RPAREN, "`)`")
        var rty: i64 = -1
        if p_eat(TK_ARROW) { rty = parse_type() }
        // Optional throws / with on fn type
        if p_eat(TK_THROWS) { let _ = parse_type() }
        if p_eat(TK_WITH) { let _ = parse_effect_row_skip() }
        let id = ast_new(NK_TY_FN, st, p_prev_end(), rty, 0, 0, 0, "", "")
        ast_set_children(id, kids)
        return id
    }
    // Named path type `Foo.Bar[T1, T2]`
    var full_sb = StringBuilder.with_capacity(32)
    var last: str = p_ident()
    full_sb.push_str(last)
    while p_eat(TK_DOT) {
        last = p_ident()
        full_sb.push_byte(46)
        full_sb.push_str(last)
    }
    var targs = Vec.new()
    if p_at(TK_LBRACKET) && !p_nl() {
        p_bump()
        while !p_at(TK_RBRACKET) && !p_eof() {
            targs.push(parse_type())
            if !p_eat(TK_COMMA) { break }
        }
        p_expect(TK_RBRACKET, "`]`")
    }
    let id = ast_new(NK_TY_PATH, st, p_prev_end(), 0, 0, 0, 0, full_sb.finish(), last)
    ast_set_children(id, targs)
    id
}

fn parse_effect_row_skip() -> i64 {
    if p_eat(TK_LPAREN) {
        while !p_at(TK_RPAREN) && !p_eof() {
            let _ = parse_type()
            if !p_eat(TK_COMMA) && !p_eat(TK_PLUS) { break }
        }
        p_expect(TK_RPAREN, "`)`")
        return 0
    }
    let _ = parse_type()
    while p_eat(TK_PLUS) {
        let _ = parse_type()
    }
    0
}

// ---------------------------------------------------------------------------
// Patterns
// ---------------------------------------------------------------------------
fn parse_pattern() -> i64 {
    let st = p_start()
    var first = parse_base_pattern()
    if p_at(TK_PIPE) {
        var alts = Vec.new()
        alts.push(first)
        while p_eat(TK_PIPE) {
            alts.push(parse_base_pattern())
        }
        let id = ast_new(NK_PAT_OR, st, p_prev_end(), 0, 0, 0, 0, "", "")
        ast_set_children(id, alts)
        return id
    }
    first
}

fn parse_base_pattern() -> i64 {
    let st = p_start()
    // Wildcard `_`
    if p_at_word("_") {
        p_bump()
        return ast_new(NK_PAT_WILD, st, p_prev_end(), 0, 0, 0, 0, "_", "")
    }
    // Negative number literal or range pattern
    if p_at(TK_MINUS) && (p_peek_kind(1) == TK_INT || p_peek_kind(1) == TK_FLOAT) {
        p_bump()
        let v = 0 - p_int()
        let raw = str.concat("-", p_text())
        p_bump()
        let lit = ast_new(NK_LIT_INT, st, p_prev_end(), v, 0, 0, 0, raw, "")
        if p_at(TK_DOTDOT) || p_at(TK_DOTDOTEQ) {
            var incl: i64 = 0
            if p_at(TK_DOTDOTEQ) { incl = 1 }
            p_bump()
            let hi = parse_pat_lit_expr()
            return ast_new(NK_PAT_RANGE, st, p_prev_end(), lit, hi, incl, 0, "", "")
        }
        return ast_new(NK_PAT_LIT, st, p_prev_end(), lit, 0, 0, 0, "", "")
    }
    if p_at(TK_INT) || p_at(TK_CHAR) || p_at(TK_BYTE) || p_at(TK_STR) || p_at(TK_TRUE) || p_at(TK_FALSE) {
        let lit = parse_pat_lit_expr()
        if p_at(TK_DOTDOT) || p_at(TK_DOTDOTEQ) {
            var incl: i64 = 0
            if p_at(TK_DOTDOTEQ) { incl = 1 }
            p_bump()
            let hi = parse_pat_lit_expr()
            return ast_new(NK_PAT_RANGE, st, p_prev_end(), lit, hi, incl, 0, "", "")
        }
        return ast_new(NK_PAT_LIT, st, p_prev_end(), lit, 0, 0, 0, "", "")
    }
    // Tuple pattern `(a, b)`
    if p_eat(TK_LPAREN) {
        var kids = Vec.new()
        while !p_at(TK_RPAREN) && !p_eof() {
            kids.push(parse_pattern())
            if !p_eat(TK_COMMA) { break }
        }
        p_expect(TK_RPAREN, "`)`")
        let id = ast_new(NK_PAT_TUPLE, st, p_prev_end(), 0, 0, 0, 0, "", "")
        ast_set_children(id, kids)
        return id
    }
    // Shorthand enum variant `.Variant(...)`
    if p_eat(TK_DOT) {
        let vname = p_ident()
        var kids = Vec.new()
        if p_eat(TK_LPAREN) {
            while !p_at(TK_RPAREN) && !p_eof() {
                kids.push(parse_pattern())
                if !p_eat(TK_COMMA) { break }
            }
            p_expect(TK_RPAREN, "`)`")
        } else if p_eat(TK_LBRACE) {
            while !p_at(TK_RBRACE) && !p_eof() {
                if p_eat(TK_DOTDOT) { break }
                let fname = p_ident()
                if p_eat(TK_COLON) { kids.push(parse_pattern()) }
                else { kids.push(ast_new(NK_PAT_IDENT, st, p_prev_end(), 0, 0, 0, 0, fname, "")) }
                if !p_eat(TK_COMMA) { break }
            }
            p_expect(TK_RBRACE, "`}`")
        }
        let id = ast_new(NK_PAT_VARIANT, st, p_prev_end(), 0, 0, 0, 0, vname, vname)
        ast_set_children(id, kids)
        return id
    }
    // `mut x` or `ref x` or `&x`
    var is_mut: i64 = 0
    if p_eat(TK_MUT) { is_mut = 1 }
    if p_eat(TK_AMP) {
        if p_eat(TK_MUT) { is_mut = 1 }
    }
    if p_at_word("ref") && p_peek_kind(1) == TK_IDENT {
        p_bump()
        if p_eat(TK_MUT) { is_mut = 1 }
    }
    let first = p_ident()
    var full_sb = StringBuilder.with_capacity(32)
    full_sb.push_str(first)
    var last: str = first
    var has_dot = false
    while p_eat(TK_DOT) {
        has_dot = true
        last = p_ident()
        full_sb.push_byte(46)
        full_sb.push_str(last)
    }
    let full = full_sb.finish()
    // Variant with payload `Enum.Var(a, b)` or `Var(a, b)` or `Struct { f: p }`
    if p_at(TK_LPAREN) && !p_nl() {
        p_bump()
        var kids = Vec.new()
        while !p_at(TK_RPAREN) && !p_eof() {
            kids.push(parse_pattern())
            if !p_eat(TK_COMMA) { break }
        }
        p_expect(TK_RPAREN, "`)`")
        let id = ast_new(NK_PAT_VARIANT, st, p_prev_end(), 0, 0, 0, 0, last, full)
        ast_set_children(id, kids)
        return id
    }
    if p_at(TK_LBRACE) && !p_nl() {
        p_bump()
        var kids = Vec.new()
        while !p_at(TK_RBRACE) && !p_eof() {
            if p_eat(TK_DOTDOT) { let _ = p_eat(TK_COMMA); break }
            let fname = p_ident()
            if p_eat(TK_COLON) { kids.push(parse_pattern()) }
            else { kids.push(ast_new(NK_PAT_IDENT, st, p_prev_end(), 0, 0, 0, 0, fname, "")) }
            if !p_eat(TK_COMMA) { break }
        }
        p_expect(TK_RBRACE, "`}`")
        let id = ast_new(NK_PAT_VARIANT, st, p_prev_end(), 0, 0, 0, 0, last, full)
        ast_set_children(id, kids)
        return id
    }
    if has_dot {
        return ast_new(NK_PAT_VARIANT, st, p_prev_end(), 0, 0, 0, 0, last, full)
    }
    ast_new(NK_PAT_IDENT, st, p_prev_end(), is_mut, 0, 0, 0, first, "")
}

fn parse_pat_lit_expr() -> i64 {
    let st = p_start()
    if p_eat(TK_MINUS) {
        let v = 0 - p_int()
        let raw = str.concat("-", p_text())
        p_bump()
        return ast_new(NK_LIT_INT, st, p_prev_end(), v, 0, 0, 0, raw, "")
    }
    let k = p_kind()
    if k == TK_INT {
        let v = p_int()
        let raw = p_text()
        let sf = p_tag()
        p_bump()
        return ast_new(NK_LIT_INT, st, p_prev_end(), v, 0, 0, 0, raw, sf)
    }
    if k == TK_CHAR {
        let v = p_int()
        p_bump()
        return ast_new(NK_LIT_CHAR, st, p_prev_end(), v, 0, 0, 0, "", "")
    }
    if k == TK_BYTE {
        let v = p_int()
        p_bump()
        return ast_new(NK_LIT_BYTE, st, p_prev_end(), v, 0, 0, 0, "", "")
    }
    if k == TK_STR {
        let s = p_text()
        p_bump()
        return ast_new(NK_LIT_STR, st, p_prev_end(), 0, 0, 0, 0, s, "")
    }
    if k == TK_TRUE {
        p_bump()
        return ast_new(NK_LIT_BOOL, st, p_prev_end(), 1, 0, 0, 0, "true", "")
    }
    if k == TK_FALSE {
        p_bump()
        return ast_new(NK_LIT_BOOL, st, p_prev_end(), 0, 0, 0, 0, "false", "")
    }
    p_bump()
    ast_new(NK_LIT_INT, st, p_prev_end(), 0, 0, 0, 0, "0", "")
}

// ---------------------------------------------------------------------------
// Blocks & Statements
// ---------------------------------------------------------------------------
fn parse_block() -> i64 {
    let st = p_start()
    p_expect(TK_LBRACE, "`{`")
    var stmts = Vec.new()
    var tail: i64 = -1

    while !p_at(TK_RBRACE) && !p_eof() {
        let loop_pos = g_p_pos
        if p_eat(TK_SEMI) { continue }
        let k = p_kind()
        if k == TK_LET || k == TK_VAR || k == TK_DEFER || k == TK_ERRDEFER || k == TK_CHECK || k == TK_USE {
            stmts.push(parse_stmt())
            let _ = p_eat(TK_SEMI)
        } else if k == TK_IDENT && str.eq(p_text(), "assert") {
            stmts.push(parse_stmt())
            let _ = p_eat(TK_SEMI)
        } else if k == TK_FN || k == TK_STRUCT || k == TK_ENUM || k == TK_CONST || k == TK_TYPE {
            // Nested item inside block
            let _ = parse_item()
        } else {
            let e = parse_expr()
            if p_eat(TK_SEMI) {
                stmts.push(ast_new(NK_STMT_EXPR, g_n_start[e], p_prev_end(), e, 0, 0, 0, "", ""))
            } else if p_at(TK_RBRACE) {
                tail = e
                break
            } else {
                stmts.push(ast_new(NK_STMT_EXPR, g_n_start[e], g_n_end[e], e, 0, 0, 0, "", ""))
            }
        }
        if g_p_pos == loop_pos { p_bump() }
    }
    let en = p_expect(TK_RBRACE, "`}`")
    let id = ast_new(NK_BLOCK, st, en, tail, 0, 0, 0, "", "")
    ast_set_children(id, stmts)
    id
}

fn parse_stmt() -> i64 {
    let st = p_start()
    let k = p_kind()
    if k == TK_LET || k == TK_VAR || k == TK_USE {
        var is_var = k == TK_VAR
        p_bump()
        if k == TK_USE && p_eat(TK_MUT) { is_var = true }
        var is_ref: i64 = 0
        if p_eat(TK_AMP) { is_ref = 1 }
        else if p_at_word("ref") && p_peek_kind(1) == TK_IDENT {
            p_bump()
            is_ref = 1
        }
        let pat = parse_pattern()
        var bname: str = ""
        if g_n_kind[pat] == NK_PAT_IDENT { bname = g_n_s0.get(pat) }
        var ty: i64 = -1
        if p_eat(TK_COLON) { ty = parse_type() }
        var init_e: i64 = -1
        if p_eat(TK_EQ) { init_e = parse_expr() }
        var sk = NK_STMT_LET
        if is_var { sk = NK_STMT_VAR }
        return ast_new(sk, st, p_prev_end(), ty, init_e, is_ref, pat, bname, "")
    }
    if k == TK_DEFER || k == TK_ERRDEFER {
        var is_err: i64 = 0
        if k == TK_ERRDEFER { is_err = 1 }
        p_bump()
        let e = parse_expr()
        return ast_new(NK_STMT_DEFER, st, p_prev_end(), e, is_err, 0, 0, "", "")
    }
    if k == TK_CHECK {
        p_bump()
        let saved = g_p_no_struct
        g_p_no_struct = 1
        let cond = parse_expr()
        g_p_no_struct = saved
        p_expect(TK_ELSE, "`else`")
        let else_e = parse_expr()
        return ast_new(NK_STMT_CHECK, st, p_prev_end(), cond, else_e, 0, 0, "", "")
    }
    if k == TK_IDENT && str.eq(p_text(), "assert") {
        p_bump()
        var cond: i64 = -1
        var msg: i64 = -1
        if p_eat(TK_LPAREN) {
            cond = parse_expr()
            if p_eat(TK_COMMA) {
                if !p_at(TK_RPAREN) { msg = parse_expr() }
            }
            p_expect(TK_RPAREN, "`)`")
        } else {
            cond = parse_expr()
            if p_eat(TK_COMMA) { msg = parse_expr() }
        }
        return ast_new(NK_STMT_ASSERT, st, p_prev_end(), cond, msg, 0, 0, "", "")
    }
    let e = parse_expr()
    ast_new(NK_STMT_EXPR, st, p_prev_end(), e, 0, 0, 0, "", "")
}

// ---------------------------------------------------------------------------
// Expressions (Precedence Climbing)
// ---------------------------------------------------------------------------
fn parse_expr() -> i64 {
    parse_assign()
}

fn parse_assign() -> i64 {
    let st = p_start()
    let lhs = parse_coalesce()
    let k = p_kind()
    var aop: i64 = 0
    if k == TK_EQ { aop = AOP_ASSIGN }
    else if k == TK_PLUSEQ { aop = AOP_ADD }
    else if k == TK_MINUSEQ { aop = AOP_SUB }
    else if k == TK_STAREQ { aop = AOP_MUL }
    else if k == TK_SLASHEQ { aop = AOP_DIV }
    else if k == TK_PERCENTEQ { aop = AOP_MOD }
    else if k == TK_AMPEQ { aop = AOP_BITAND }
    else if k == TK_PIPEEQ { aop = AOP_BITOR }
    else if k == TK_CARETEQ { aop = AOP_BITXOR }
    else if k == TK_SHLEQ { aop = AOP_SHL }
    else if k == TK_SHREQ { aop = AOP_SHR }
    if aop != 0 {
        p_bump()
        let rhs = parse_assign()
        return ast_new(NK_ASSIGN, st, p_prev_end(), aop, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_coalesce() -> i64 {
    let st = p_start()
    var lhs = parse_or()
    while p_eat(TK_QUESTQUEST) {
        let rhs = parse_or()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), BOP_COALESCE, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_or() -> i64 {
    let st = p_start()
    var lhs = parse_and()
    while p_eat(TK_PIPEPIPE) {
        let rhs = parse_and()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), BOP_OR, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_and() -> i64 {
    let st = p_start()
    var lhs = parse_is()
    while p_eat(TK_AMPAMP) {
        let rhs = parse_is()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), BOP_AND, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_is() -> i64 {
    let st = p_start()
    var lhs = parse_eq()
    if p_eat(TK_IS) {
        let pat = parse_pattern()
        lhs = ast_new(NK_IS, st, p_prev_end(), lhs, pat, 0, 0, "", "")
    }
    lhs
}

fn parse_eq() -> i64 {
    let st = p_start()
    var lhs = parse_rel()
    while p_at(TK_EQEQ) || p_at(TK_BANGEQ) {
        var op = BOP_EQ
        if p_at(TK_BANGEQ) { op = BOP_NE }
        p_bump()
        let rhs = parse_rel()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), op, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_rel() -> i64 {
    let st = p_start()
    var lhs = parse_range()
    while p_at(TK_LT) || p_at(TK_LTEQ) || p_at(TK_GT) || p_at(TK_GTEQ) {
        var op = BOP_LT
        if p_at(TK_LTEQ) { op = BOP_LE }
        else if p_at(TK_GT) { op = BOP_GT }
        else if p_at(TK_GTEQ) { op = BOP_GE }
        p_bump()
        let rhs = parse_range()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), op, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_range() -> i64 {
    let st = p_start()
    if p_at(TK_DOTDOT) || p_at(TK_DOTDOTEQ) {
        var incl: i64 = 0
        if p_at(TK_DOTDOTEQ) { incl = 1 }
        p_bump()
        var rhs: i64 = -1
        if can_start_expr() { rhs = parse_bitor() }
        return ast_new(NK_RANGE, st, p_prev_end(), -1, rhs, incl, 0, "", "")
    }
    var lhs = parse_bitor()
    if p_at(TK_DOTDOT) || p_at(TK_DOTDOTEQ) {
        var incl: i64 = 0
        if p_at(TK_DOTDOTEQ) { incl = 1 }
        p_bump()
        var rhs: i64 = -1
        if can_start_expr() { rhs = parse_bitor() }
        return ast_new(NK_RANGE, st, p_prev_end(), lhs, rhs, incl, 0, "", "")
    }
    lhs
}

fn parse_bitor() -> i64 {
    let st = p_start()
    var lhs = parse_bitxor()
    while p_eat(TK_PIPE) {
        let rhs = parse_bitxor()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), BOP_BITOR, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_bitxor() -> i64 {
    let st = p_start()
    var lhs = parse_bitand()
    while p_eat(TK_CARET) {
        let rhs = parse_bitand()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), BOP_BITXOR, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_bitand() -> i64 {
    let st = p_start()
    var lhs = parse_shift()
    while p_eat(TK_AMP) {
        let rhs = parse_shift()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), BOP_BITAND, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_shift() -> i64 {
    let st = p_start()
    var lhs = parse_add()
    while p_at(TK_SHL) || p_at(TK_SHR) {
        var op = BOP_SHL
        if p_at(TK_SHR) { op = BOP_SHR }
        p_bump()
        let rhs = parse_add()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), op, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_add() -> i64 {
    let st = p_start()
    var lhs = parse_mul()
    while (p_at(TK_PLUS) || p_at(TK_MINUS)) && !p_nl() {
        var op = BOP_ADD
        if p_at(TK_MINUS) { op = BOP_SUB }
        p_bump()
        let rhs = parse_mul()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), op, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_mul() -> i64 {
    let st = p_start()
    var lhs = parse_cast()
    while (p_at(TK_STAR) || p_at(TK_SLASH) || p_at(TK_PERCENT)) && !p_nl() {
        var op = BOP_MUL
        if p_at(TK_SLASH) { op = BOP_DIV }
        else if p_at(TK_PERCENT) { op = BOP_MOD }
        p_bump()
        let rhs = parse_cast()
        lhs = ast_new(NK_BINARY, st, p_prev_end(), op, lhs, rhs, 0, "", "")
    }
    lhs
}

fn parse_cast() -> i64 {
    let st = p_start()
    var lhs = parse_unary()
    while p_eat(TK_AS) {
        let ty = parse_type()
        lhs = ast_new(NK_CAST, st, p_prev_end(), lhs, ty, 0, 0, "", "")
    }
    lhs
}

fn parse_unary() -> i64 {
    let st = p_start()
    if p_eat(TK_MINUS) {
        let e = parse_unary()
        return ast_new(NK_UNARY, st, p_prev_end(), UOP_NEG, e, 0, 0, "", "")
    }
    if p_eat(TK_BANG) {
        let e = parse_unary()
        return ast_new(NK_UNARY, st, p_prev_end(), UOP_NOT, e, 0, 0, "", "")
    }
    if p_eat(TK_TILDE) {
        let e = parse_unary()
        return ast_new(NK_UNARY, st, p_prev_end(), UOP_BITNOT, e, 0, 0, "", "")
    }
    if p_eat(TK_TAKE) {
        let e = parse_unary()
        return ast_new(NK_UNARY, st, p_prev_end(), UOP_TAKE, e, 0, 0, "", "")
    }
    if p_eat(TK_MUT) {
        let e = parse_unary()
        return ast_new(NK_UNARY, st, p_prev_end(), UOP_MUT, e, 0, 0, "", "")
    }
    if p_eat(TK_AMP) {
        if p_eat(TK_MUT) {
            let e = parse_unary()
            return ast_new(NK_UNARY, st, p_prev_end(), UOP_MUT, e, 0, 0, "", "")
        }
        return parse_unary()
    }
    parse_postfix()
}

fn parse_call_args() -> Vec {
    p_expect(TK_LPAREN, "`(`")
    let saved = g_p_no_struct
    g_p_no_struct = 0
    var args = Vec.new()
    while !p_at(TK_RPAREN) && !p_eof() {
        let ast_st = p_start()
        var mode = PM_READ
        var label: str = ""
        if p_at(TK_IDENT) && p_peek_kind(1) == TK_COLON {
            label = p_text()
            p_bump()
            p_bump()
        }
        if p_eat(TK_MUT) { mode = PM_MUT }
        else if p_eat(TK_TAKE) { mode = PM_TAKE }
        let val = parse_expr()
        args.push(ast_new(NK_ARG, ast_st, p_prev_end(), val, mode, 0, 0, label, ""))
        if !p_eat(TK_COMMA) { break }
    }
    g_p_no_struct = saved
    p_expect(TK_RPAREN, "`)`")
    args
}

fn parse_postfix() -> i64 {
    let st = p_start()
    var expr = parse_primary()
    loop {
        if p_at(TK_LPAREN) && !p_nl() {
            var args = parse_call_args()
            if g_p_no_struct == 0 && p_at(TK_LBRACE) && !p_nl() {
                let cl = parse_trailing_closure_block()
                args.push(ast_new(NK_ARG, g_n_start[cl], g_n_end[cl], cl, 0, 0, 0, "", ""))
            }
            let id = ast_new(NK_CALL, st, p_prev_end(), expr, 0, 0, 0, "", "")
            ast_set_children(id, args)
            expr = id
            continue
        }
        if p_at(TK_DOT) {
            // Do not steal a newline-prefixed `.Variant` match arm onto previous expression!
            if p_nl() {
                let nt = p_peek_text(1)
                if str.len(nt) > 0 {
                    let c0 = str.byte_at(nt, 0)
                    if c0 >= 65 && c0 <= 90 { break }
                }
            }
            p_bump()
            // Dynamic field access `val.(field)`
            if p_at(TK_LPAREN) {
                p_bump()
                let _fe = parse_expr()
                p_expect(TK_RPAREN, "`)`")
                expr = ast_new(NK_FIELD_ACCESS, st, p_prev_end(), expr, 0, 0, 0, "__dyn", "")
                continue
            }
            let mem = p_member_ident()
            // Optional generic args on method `x.foo[T](...)`
            if p_at(TK_LBRACKET) && !p_nl() && is_method_turbofish() {
                p_skip_balanced(TK_LBRACKET, TK_RBRACKET)
            }
            if p_at(TK_LPAREN) && !p_nl() {
                var args = parse_call_args()
                if g_p_no_struct == 0 && p_at(TK_LBRACE) && !p_nl() {
                    let cl = parse_trailing_closure_block()
                    args.push(ast_new(NK_ARG, g_n_start[cl], g_n_end[cl], cl, 0, 0, 0, "", ""))
                }
                let id = ast_new(NK_METHOD_CALL, st, p_prev_end(), expr, 0, 0, 0, mem, "")
                ast_set_children(id, args)
                expr = id
            } else if g_p_no_struct == 0 && p_at(TK_LBRACE) && !p_nl() && is_trailing_closure_ahead() {
                let cl = parse_trailing_closure_block()
                var args = Vec.with_capacity(1)
                args.push(ast_new(NK_ARG, g_n_start[cl], g_n_end[cl], cl, 0, 0, 0, "", ""))
                let id = ast_new(NK_METHOD_CALL, st, p_prev_end(), expr, 0, 0, 0, mem, "")
                ast_set_children(id, args)
                expr = id
            } else if g_p_no_struct == 0 && p_at(TK_LBRACE) && !p_nl() && is_struct_lit_ahead() && g_n_kind[expr] == NK_PATH {
                // Module-qualified struct literal: `models.User { name: "Ada" }`
                let mod_alias = g_n_s0.get(expr)
                p_bump()
                var fields = Vec.new()
                while !p_at(TK_RBRACE) && !p_eof() {
                    if p_eat(TK_DOTDOT) {
                        let _rest = parse_expr()
                        let _ = p_eat(TK_COMMA)
                        break
                    }
                    let fst = p_start()
                    let fname = p_ident()
                    var fval: i64 = -1
                    if p_eat(TK_COLON) { fval = parse_expr() }
                    else { fval = ast_new(NK_PATH, fst, p_prev_end(), 0, 0, 0, 0, fname, fname) }
                    fields.push(ast_new(NK_ARG, fst, p_prev_end(), fval, 0, 0, 0, fname, ""))
                    if !p_eat(TK_COMMA) { break }
                }
                p_expect(TK_RBRACE, "`}`")
                let id = ast_new(NK_STRUCT_LIT, st, p_prev_end(), 0, 0, 0, 0, mem, mod_alias)
                ast_set_children(id, fields)
                expr = id
            } else {
                expr = ast_new(NK_FIELD_ACCESS, st, p_prev_end(), expr, 0, 0, 0, mem, "")
            }
            continue
        }
        if p_at(TK_LBRACKET) && !p_nl() {
            // Check if this is generic call `Foo[i64](...)` or `Vec[u32].new()` (never `nodes[i].field`!)
            if g_n_kind[expr] == NK_PATH && is_type_arg_brackets(g_n_s0.get(expr)) {
                if str.eq(g_n_s0.get(expr), "Vec") {
                    p_bump()
                    let targ = parse_type()
                    while p_eat(TK_COMMA) { let _ = parse_type() }
                    p_expect(TK_RBRACKET, "`]`")
                    expr = ast_new(NK_INDEX, st, p_prev_end(), expr, targ, 0, 0, "", "")
                    continue
                }
                p_skip_balanced(TK_LBRACKET, TK_RBRACKET)
                continue
            }
            p_bump()
            let saved = g_p_no_struct
            g_p_no_struct = 0
            let idx = parse_expr()
            g_p_no_struct = saved
            p_expect(TK_RBRACKET, "`]`")
            expr = ast_new(NK_INDEX, st, p_prev_end(), expr, idx, 0, 0, "", "")
            continue
        }
        if p_eat(TK_QUESTION) {
            expr = ast_new(NK_TRY, st, p_prev_end(), expr, 0, 0, 0, "", "")
            continue
        }
        if p_eat(TK_CATCH) {
            var bname: str = ""
            if p_at(TK_IDENT) && (p_peek_kind(1) == TK_FATARROW || p_peek_kind(1) == TK_LBRACE) {
                bname = p_text()
                p_bump()
                let _ = p_eat(TK_FATARROW)
            }
            let h = parse_expr()
            expr = ast_new(NK_CATCH, st, p_prev_end(), expr, h, 0, 0, bname, "")
            continue
        }
        break
    }
    expr
}

fn p_is_type_tok_word(w: str) -> bool {
    if str.len(w) == 0 { return false }
    let c0 = str.byte_at(w, 0)
    if c0 >= 65 && c0 <= 90 { return true }
    str.eq(w, "i64") || str.eq(w, "i32") || str.eq(w, "i16") || str.eq(w, "i8") ||
        str.eq(w, "u64") || str.eq(w, "u32") || str.eq(w, "u16") || str.eq(w, "u8") ||
        str.eq(w, "f64") || str.eq(w, "f32") || str.eq(w, "bool") || str.eq(w, "str") ||
        str.eq(w, "char") || str.eq(w, "usize") || str.eq(w, "isize") ||
        str.eq(w, "u8x16") || str.eq(w, "u8x32") || str.eq(w, "i32x4") || str.eq(w, "i32x8") || str.eq(w, "i32x16") ||
        str.eq(w, "i64x2") || str.eq(w, "i64x4") || str.eq(w, "f32x4") || str.eq(w, "f32x8") || str.eq(w, "f32x16") ||
        str.eq(w, "f64x2") || str.eq(w, "f64x4")
}

// Distinguish `Vec[u32].new()` / `Vec[CfgNode].with_capacity(n)` / `foo[i64](x)` from `nodes[i].field`!
fn is_type_arg_brackets(base_name: str) -> bool {
    var depth: i64 = 0
    var i: i64 = 0
    let k1 = p_peek_kind(1)
    // First token inside `[...]` cannot be a literal (`nodes[0].x`), unary op, etc.
    if k1 == TK_INT || k1 == TK_FLOAT || k1 == TK_STR || k1 == TK_CHAR || k1 == TK_MINUS {
        return false
    }
    var base_is_upper = false
    if str.len(base_name) > 0 {
        let bc0 = str.byte_at(base_name, 0)
        if bc0 >= 65 && bc0 <= 90 { base_is_upper = true }
    }
    while true {
        let k = p_peek_kind(i)
        if k == TK_EOF { return false }
        if k == TK_LBRACKET { depth += 1 }
        else if k == TK_RBRACKET {
            depth -= 1
            if depth == 0 {
                let after = p_peek_kind(i + 1)
                if after == TK_DOT {
                    // `Type[T].method()` requires an uppercase type receiver (never `nodes[i].field`!)
                    return base_is_upper
                }
                if after == TK_LBRACE {
                    // `Struct[T] { ... }` only when struct literals are allowed and base is an uppercase type name
                    if g_p_no_struct != 0 || !base_is_upper { return false }
                    if k1 == TK_IDENT {
                        let w1 = g_tok_text.get(g_p_pos + 1)
                        if p_is_type_tok_word(w1) { return true }
                        if p_peek_kind(2) == TK_DOT { return true }
                    }
                    return false
                }
                if after == TK_LPAREN {
                    // `foo[T](...)` requires a type keyword/uppercase ident inside `[...]`
                    if k1 == TK_IDENT {
                        let w1 = g_tok_text.get(g_p_pos + 1)
                        if p_is_type_tok_word(w1) { return true }
                        if p_peek_kind(2) == TK_DOT { return true }
                    }
                    return false
                }
                return false
            }
        } else if k == TK_SEMI || k == TK_EQ || k == TK_PLUS || k == TK_MINUS || k == TK_STAR || k == TK_SLASH {
            return false
        }
        i += 1
    }
    false
}

fn is_method_turbofish() -> bool {
    is_type_arg_brackets("")
}

fn record_include_str(mid: i64, fpath: str, content: str) with fs.Read {
    let abs = fs.abs_path(fpath)
    var use_p: str = fpath
    if str.len(abs) > 0 { use_p = abs }
    let h = crypto.sha256_str(content)
    let entry = str.concat(use_p, str.concat("|", h))
    let prev = g_mod_incs_str.get(mid)
    if str.len(prev) == 0 { g_mod_incs_str.set(mid, entry) }
    else { g_mod_incs_str.set(mid, str.concat(prev, str.concat("\n", entry))) }
}

fn resolve_include_str(rel: str, cur_dir: str, st: i64, en: i64) -> str with fs.Read {
    if fs.exists(rel) {
        let c = fs.read_text(rel)
        record_include_str(g_cur_parse_mod, rel, c)
        return c
    }
    if str.len(cur_dir) > 0 {
        let cand = fs.path_join(cur_dir, rel)
        if fs.exists(cand) {
            let c = fs.read_text(cand)
            record_include_str(g_cur_parse_mod, cand, c)
            return c
        }
    }
    diag_error("include_str_missing", str.concat("cannot read include_str file: ", rel), st, en, "")
    ""
}

fn expand_include_strs_range(start_id: i64, end_id: i64, cur_dir: str) with fs.Read {
    var id: i64 = start_id
    while id < end_id {
        if g_n_kind[id] == NK_CALL && ast_clen(id) == 1 {
            let callee: i64 = g_n_i0[id]
            if callee >= 0 && g_n_kind[callee] == NK_PATH && str.eq(g_n_s0.get(callee), "include_str") {
                let arg = ast_child(id, 0)
                let a0: i64 = g_n_i0[arg]
                if a0 >= 0 && g_n_kind[a0] == NK_LIT_STR {
                    let rel = g_n_s0.get(a0)
                    let content = resolve_include_str(rel, cur_dir, g_n_start[id], g_n_end[id])
                    g_n_kind[id] = NK_LIT_STR
                    g_n_s0.set(id, content)
                }
            }
        }
        id += 1
    }
}

// Parse interpolated string raw body `"hello $name, 1+2=${1 + 2}!"`
fn parse_interp_str_node(raw: str, st: i64, en: i64) -> i64 {
    let n = str.len(raw)
    var parts = Vec.new()
    var lit = StringBuilder.with_capacity(64)
    var i: i64 = 0

    while i < n {
        let c = str.byte_at(raw, i)
        if c == 92 && i + 1 < n { // escape
            let nc = str.byte_at(raw, i + 1)
            if nc == 110 { lit.push_byte(10) }
            else if nc == 114 { lit.push_byte(13) }
            else if nc == 116 { lit.push_byte(9) }
            else if nc == 92 { lit.push_byte(92) }
            else if nc == 34 { lit.push_byte(34) }
            else if nc == 36 { lit.push_byte(36) }
            else if nc == 48 { lit.push_byte(0) }
            else { lit.push_byte(nc) }
            i += 2
            continue
        }
        if c == 36 && i + 1 < n { // $
            let nc = str.byte_at(raw, i + 1)
            if nc == 36 {
                lit.push_byte(36)
                i += 2
                continue
            }
            if nc == 123 { // ${expr}
                if lit.len() > 0 {
                    let s = lit.finish()
                    lit.clear()
                    parts.push(ast_new(NK_LIT_STR, st, en, 0, 0, 0, 0, s, ""))
                }
                i += 2
                let expr_st = i
                var depth: i64 = 1
                while i < n && depth > 0 {
                    let cc = str.byte_at(raw, i)
                    if cc == 123 { depth += 1 }
                    else if cc == 125 { depth -= 1 }
                    if depth > 0 { i += 1 }
                }
                let expr_src = str.slice(raw, expr_st, i)
                if i < n && str.byte_at(raw, i) == 125 { i += 1 }
                let sub = parse_embedded_expr(expr_src, st)
                parts.push(sub)
                continue
            }
            if (nc >= 65 && nc <= 90) || (nc >= 97 && nc <= 122) || nc == 95 { // $ident
                if lit.len() > 0 {
                    let s = lit.finish()
                    lit.clear()
                    parts.push(ast_new(NK_LIT_STR, st, en, 0, 0, 0, 0, s, ""))
                }
                i += 1
                let id_st = i
                while i < n {
                    let cc = str.byte_at(raw, i)
                    if (cc >= 65 && cc <= 90) || (cc >= 97 && cc <= 122) || (cc >= 48 && cc <= 57) || cc == 95 {
                        i += 1
                    } else {
                        break
                    }
                }
                let id_name = str.slice(raw, id_st, i)
                parts.push(ast_new(NK_PATH, st, en, 0, 0, 0, 0, id_name, id_name))
                continue
            }
        }
        lit.push_byte(c)
        i += 1
    }
    if lit.len() > 0 {
        parts.push(ast_new(NK_LIT_STR, st, en, 0, 0, 0, 0, lit.finish(), ""))
    }
    let id = ast_new(NK_INTERP_STR, st, en, 0, 0, 0, 0, "", "")
    ast_set_children(id, parts)
    id
}

// Parses a small expression string (used by `${expr}` interpolation) by saving & restoring token pools.
fn parse_embedded_expr(expr_src: str, span_off: i64) -> i64 {
    // Save current token stream into local vectors
    let saved_pos = g_p_pos
    let saved_no_struct = g_p_no_struct
    let saved_base = g_p_span_base
    let n = g_tok_kind.len()
    var sv_kind = Vec.with_capacity(n)
    var sv_st = Vec.with_capacity(n)
    var sv_en = Vec.with_capacity(n)
    var sv_nl = Vec.with_capacity(n)
    var sv_iv = Vec.with_capacity(n)
    var sv_txt = StrVec.with_capacity(n)
    var sv_tag = StrVec.with_capacity(n)
    var i: i64 = 0
    while i < n {
        sv_kind.push(g_tok_kind[i])
        sv_st.push(g_tok_start[i])
        sv_en.push(g_tok_end[i])
        sv_nl.push(g_tok_nl[i])
        sv_iv.push(g_tok_int[i])
        sv_txt.push(g_tok_text.get(i))
        sv_tag.push(g_tok_tag.get(i))
        i += 1
    }

    lex_source(expr_src)
    g_p_pos = 0
    g_p_no_struct = 0
    g_p_span_base = span_off
    let res = parse_expr()

    // Restore token stream
    tok_init()
    i = 0
    while i < n {
        tok_push(sv_kind[i], sv_st[i], sv_en[i], sv_nl[i], sv_iv[i], sv_txt.get(i), sv_tag.get(i))
        i += 1
    }
    g_p_pos = saved_pos
    g_p_no_struct = saved_no_struct
    g_p_span_base = saved_base
    res
}

fn parse_primary() -> i64 {
    let st = p_start()
    let k = p_kind()

    if k == TK_INT {
        let v = p_int()
        let raw = p_text()
        let sf = p_tag()
        p_bump()
        return ast_new(NK_LIT_INT, st, p_prev_end(), v, 0, 0, 0, raw, sf)
    }
    if k == TK_FLOAT {
        let bits = p_int()
        let raw = p_text()
        let sf = p_tag()
        p_bump()
        return ast_new(NK_LIT_FLOAT, st, p_prev_end(), bits, 0, 0, 0, raw, sf)
    }
    if k == TK_TRUE {
        p_bump()
        return ast_new(NK_LIT_BOOL, st, p_prev_end(), 1, 0, 0, 0, "true", "")
    }
    if k == TK_FALSE {
        p_bump()
        return ast_new(NK_LIT_BOOL, st, p_prev_end(), 0, 0, 0, 0, "false", "")
    }
    if k == TK_CHAR {
        let v = p_int()
        p_bump()
        return ast_new(NK_LIT_CHAR, st, p_prev_end(), v, 0, 0, 0, "", "")
    }
    if k == TK_BYTE {
        let v = p_int()
        p_bump()
        return ast_new(NK_LIT_BYTE, st, p_prev_end(), v, 0, 0, 0, "", "")
    }
    if k == TK_STR {
        let s = p_text()
        p_bump()
        return ast_new(NK_LIT_STR, st, p_prev_end(), 0, 0, 0, 0, s, "")
    }
    if k == TK_INTERP {
        let raw = p_text()
        let en = p_end()
        p_bump()
        return parse_interp_str_node(raw, st, en)
    }
    if k == TK_BSTR {
        let s = p_text()
        p_bump()
        return ast_new(NK_LIT_BSTR, st, p_prev_end(), 0, 0, 0, 0, s, "")
    }
    if k == TK_CSTR {
        let s = p_text()
        p_bump()
        return ast_new(NK_LIT_CSTR, st, p_prev_end(), 0, 0, 0, 0, s, "")
    }
    if k == TK_TAGSTR {
        let body = p_text()
        let tag = p_tag()
        let has_i = p_int()
        p_bump()
        return ast_new(NK_LIT_TAGSTR, st, p_prev_end(), has_i, 0, 0, 0, body, tag)
    }

    // Unified View DSL: `html { ... }` or `ui { ... }`
    if k == TK_IDENT && (str.eq(p_text(), "html") || str.eq(p_text(), "ui")) && p_peek_kind(1) == TK_LBRACE {
        var vkind = VIEW_HTML
        if str.eq(p_text(), "ui") { vkind = VIEW_UI }
        p_bump()
        p_bump()
        let vnodes = parse_view_nodes()
        let en = p_expect(TK_RBRACE, "`}`")
        let id = ast_new(NK_VIEW, st, en, vkind, 0, 0, 0, "", "")
        ast_set_children(id, vnodes)
        return id
    }

    // Control flow expressions
    if k == TK_IF { return parse_if_expr() }
    if k == TK_MATCH { return parse_match_expr() }
    if k == TK_WHILE { return parse_while_expr() }
    if k == TK_LOOP {
        p_bump()
        let body = parse_block()
        return ast_new(NK_LOOP, st, p_prev_end(), body, 0, 0, 0, "", "")
    }
    if k == TK_FOR { return parse_for_expr() }
    if k == TK_LBRACE {
        // Empty map literal `{:}`
        if p_peek_kind(1) == TK_COLON && p_peek_kind(2) == TK_RBRACE {
            p_bump(); p_bump(); p_bump()
            return ast_new(NK_ARRAY_LIT, st, p_prev_end(), 0, 0, 0, 0, "", "")
        }
        // Map literal `{"k": v, ...}`
        if p_peek_kind(1) == TK_STR && p_peek_kind(2) == TK_COLON {
            p_bump()
            var entries = Vec.new()
            while !p_at(TK_RBRACE) && !p_eof() {
                entries.push(parse_expr())
                p_expect(TK_COLON, "`:`")
                entries.push(parse_expr())
                if !p_eat(TK_COMMA) { break }
            }
            p_expect(TK_RBRACE, "`}`")
            let id = ast_new(NK_ARRAY_LIT, st, p_prev_end(), 0, 0, 0, 0, "", "")
            ast_set_children(id, entries)
            return id
        }
        return parse_trailing_closure_block()
    }
    if k == TK_RETURN {
        p_bump()
        var val: i64 = -1
        if !p_stmt_break() && can_start_expr() { val = parse_expr() }
        return ast_new(NK_RETURN, st, p_prev_end(), val, 0, 0, 0, "", "")
    }
    if k == TK_BREAK {
        p_bump()
        var val: i64 = -1
        if !p_stmt_break() && can_start_expr() { val = parse_expr() }
        return ast_new(NK_BREAK, st, p_prev_end(), val, 0, 0, 0, "", "")
    }
    if k == TK_CONTINUE {
        p_bump()
        return ast_new(NK_CONTINUE, st, p_prev_end(), 0, 0, 0, 0, "", "")
    }
    if k == TK_THROW {
        p_bump()
        let val = parse_expr()
        return ast_new(NK_THROW, st, p_prev_end(), val, 0, 0, 0, "", "")
    }
    if k == TK_BECOME {
        p_bump()
        let call = parse_expr()
        return ast_new(NK_BECOME, st, p_prev_end(), call, 0, 0, 0, "", "")
    }
    if k == TK_TRY {
        p_bump()
        let inner = parse_expr()
        return ast_new(NK_TRY, st, p_prev_end(), inner, 0, 0, 0, "", "")
    }
    if k == TK_COMPTIME {
        p_bump()
        let inner = parse_expr()
        return ast_new(NK_COMPTIME, st, p_prev_end(), inner, 0, 0, 0, "", "")
    }
    if k == TK_WITH { return parse_with_expr() }
    if k == TK_HANDLE { return parse_handle_expr() }

    // Closure `|a, b| body` or `|| body`
    if k == TK_PIPE || k == TK_PIPEPIPE {
        return parse_closure_expr()
    }

    // Parenthesized expr or tuple
    if k == TK_LPAREN {
        p_bump()
        let saved = g_p_no_struct
        g_p_no_struct = 0
        if p_eat(TK_RPAREN) {
            g_p_no_struct = saved
            return ast_new(NK_TUPLE, st, p_prev_end(), 0, 0, 0, 0, "", "")
        }
        let first = parse_expr()
        if p_eat(TK_COMMA) {
            var elems = Vec.new()
            elems.push(first)
            while !p_at(TK_RPAREN) && !p_eof() {
                elems.push(parse_expr())
                if !p_eat(TK_COMMA) { break }
            }
            g_p_no_struct = saved
            p_expect(TK_RPAREN, "`)`")
            let id = ast_new(NK_TUPLE, st, p_prev_end(), 0, 0, 0, 0, "", "")
            ast_set_children(id, elems)
            return id
        }
        g_p_no_struct = saved
        p_expect(TK_RPAREN, "`)`")
        return first
    }

    // Array literal `[a, b, c]` or list comprehension `[expr for x in iter]`
    if k == TK_LBRACKET {
        p_bump()
        let saved = g_p_no_struct
        g_p_no_struct = 0
        var elems = Vec.new()
        while !p_at(TK_RBRACKET) && !p_eof() {
            elems.push(parse_expr())
            if p_eat(TK_FOR) {
                let _p = parse_pattern()
                let _ = p_eat(TK_IN)
                let _it = parse_expr()
                if p_eat(TK_IF) { let _c = parse_expr() }
                break
            }
            if !p_eat(TK_COMMA) { break }
        }
        g_p_no_struct = saved
        p_expect(TK_RBRACKET, "`]`")
        let id = ast_new(NK_ARRAY_LIT, st, p_prev_end(), 0, 0, 0, 0, "", "")
        ast_set_children(id, elems)
        return id
    }

    // Shorthand enum literal `.Variant`, `.Variant(args)`, or `.Variant { f: v }`
    if k == TK_DOT {
        p_bump()
        let vname = p_ident()
        if g_p_no_struct == 0 && p_at(TK_LBRACE) && !p_nl() && is_struct_lit_ahead() {
            p_bump()
            var fields = Vec.new()
            while !p_at(TK_RBRACE) && !p_eof() {
                let fst = p_start()
                let fname = p_ident()
                var fval: i64 = -1
                if p_eat(TK_COLON) { fval = parse_expr() }
                else { fval = ast_new(NK_PATH, fst, p_prev_end(), 0, 0, 0, 0, fname, fname) }
                fields.push(ast_new(NK_ARG, fst, p_prev_end(), fval, 0, 0, 0, fname, ""))
                if !p_eat(TK_COMMA) { break }
            }
            p_expect(TK_RBRACE, "`}`")
            let id = ast_new(NK_STRUCT_LIT, st, p_prev_end(), 0, 0, 0, 0, vname, "")
            ast_set_children(id, fields)
            return id
        }
        return ast_new(NK_PATH, st, p_prev_end(), 0, 0, 0, 0, vname, vname)
    }

    // Module alias `test.assert_eq(...)` when `use std.test` is in scope
    if k == TK_TEST && p_peek_kind(1) == TK_DOT {
        p_bump()
        return ast_new(NK_PATH, st, p_prev_end(), 0, 0, 0, 0, "test", "test")
    }

    // Identifier / path / struct literal
    if k == TK_IDENT || k == TK_SELF_LOWER || k == TK_SELF_UPPER {
        let name = p_text()
        p_bump()
        // Struct literal `Name { field: expr, ... }`
        if g_p_no_struct == 0 && p_at(TK_LBRACE) && !p_nl() && is_struct_lit_ahead() {
            p_bump()
            var fields = Vec.new()
            while !p_at(TK_RBRACE) && !p_eof() {
                if p_eat(TK_DOTDOT) {
                    let _rest = parse_expr()
                    let _ = p_eat(TK_COMMA)
                    break
                }
                let fst = p_start()
                let fname = p_ident()
                var fval: i64 = -1
                if p_eat(TK_COLON) {
                    fval = parse_expr()
                } else {
                    fval = ast_new(NK_PATH, fst, p_prev_end(), 0, 0, 0, 0, fname, fname)
                }
                fields.push(ast_new(NK_ARG, fst, p_prev_end(), fval, 0, 0, 0, fname, ""))
                if !p_eat(TK_COMMA) { break }
            }
            p_expect(TK_RBRACE, "`}`")
            let id = ast_new(NK_STRUCT_LIT, st, p_prev_end(), 0, 0, 0, 0, name, "")
            ast_set_children(id, fields)
            return id
        }
        return ast_new(NK_PATH, st, p_prev_end(), 0, 0, 0, 0, name, name)
    }

    diag_error("expected_expr", "expected expression", st, p_end(), "")
    p_bump()
    ast_new(NK_LIT_INT, st, p_prev_end(), 0, 0, 0, 0, "0", "")
}

fn is_struct_lit_ahead() -> bool {
    // Expect `{ }` or `{ ident : ... }` or `{ ident , ... }`
    let k1 = p_peek_kind(1)
    if k1 == TK_RBRACE { return true }
    if k1 == TK_IDENT {
        let k2 = p_peek_kind(2)
        return k2 == TK_COLON || k2 == TK_COMMA || k2 == TK_RBRACE
    }
    false
}

fn parse_if_expr() -> i64 {
    let st = p_start()
    p_expect(TK_IF, "`if`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    let cond = parse_expr()
    g_p_no_struct = saved
    let then_b = parse_block()
    var else_e: i64 = -1
    if p_eat(TK_ELSE) {
        if p_at(TK_IF) { else_e = parse_if_expr() }
        else { else_e = parse_block() }
    }
    ast_new(NK_IF, st, p_prev_end(), cond, then_b, else_e, 0, "", "")
}

fn parse_match_expr() -> i64 {
    let st = p_start()
    p_expect(TK_MATCH, "`match`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    let scrut = parse_expr()
    g_p_no_struct = saved
    p_expect(TK_LBRACE, "`{`")
    var arms = Vec.new()
    while !p_at(TK_RBRACE) && !p_eof() {
        let loop_pos = g_p_pos
        let ast_st = p_start()
        let pat = parse_pattern()
        var guard: i64 = -1
        if p_eat(TK_IF) { guard = parse_expr() }
        p_expect(TK_FATARROW, "`=>`")
        let body = parse_expr()
        let _ = p_eat(TK_COMMA)
        arms.push(ast_new(NK_MATCH_ARM, ast_st, p_prev_end(), pat, guard, body, 0, "", ""))
        if g_p_pos == loop_pos { p_bump() }
    }
    let en = p_expect(TK_RBRACE, "`}`")
    let id = ast_new(NK_MATCH, st, en, scrut, 0, 0, 0, "", "")
    ast_set_children(id, arms)
    id
}

fn parse_while_expr() -> i64 {
    let st = p_start()
    p_expect(TK_WHILE, "`while`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    let cond = parse_expr()
    g_p_no_struct = saved
    let body = parse_block()
    ast_new(NK_WHILE, st, p_prev_end(), cond, body, 0, 0, "", "")
}

fn parse_for_expr() -> i64 {
    let st = p_start()
    p_expect(TK_FOR, "`for`")
    let _ = p_eat(TK_TAKE)
    let pat = parse_pattern()
    var vname: str = "_"
    if g_n_kind[pat] == NK_PAT_IDENT { vname = g_n_s0.get(pat) }
    if p_eat(TK_COMMA) {
        let _second = parse_pattern()
    }
    p_expect(TK_IN, "`in`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    let iter = parse_expr()
    g_p_no_struct = saved
    let body = parse_block()
    ast_new(NK_FOR, st, p_prev_end(), iter, body, pat, 0, vname, "")
}

fn parse_with_expr() -> i64 {
    let st = p_start()
    p_expect(TK_WITH, "`with`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    var handlers = Vec.new()
    while !p_at(TK_LBRACE) && !p_eof() {
        handlers.push(parse_expr())
        if !p_eat(TK_COMMA) { break }
    }
    g_p_no_struct = saved
    let body = parse_block()
    let id = ast_new(NK_WITH, st, p_prev_end(), body, 0, 0, 0, "", "")
    ast_set_children(id, handlers)
    id
}

fn is_trailing_closure_ahead() -> bool {
    if !p_at(TK_LBRACE) { return false }
    var i: i64 = 1
    var limit: i64 = 0
    while limit < 12 {
        let k = p_peek_kind(i)
        if k == TK_EOF || k == TK_RBRACE || k == TK_SEMI { return false }
        if k == TK_FATARROW { return true }
        i += 1
        limit += 1
    }
    false
}

fn parse_trailing_closure_block() -> i64 {
    let st = p_start()
    if !is_trailing_closure_ahead() {
        return parse_block()
    }
    p_expect(TK_LBRACE, "`{`")
    var params = Vec.new()
    while !p_at(TK_FATARROW) && !p_eof() {
        let pst = p_start()
        var mode = PM_READ
        if p_eat(TK_MUT) { mode = PM_MUT }
        else if p_eat(TK_TAKE) { mode = PM_TAKE }
        let pat = parse_pattern()
        var pname: str = "_"
        if g_n_kind[pat] == NK_PAT_IDENT { pname = g_n_s0.get(pat) }
        var pty: i64 = -1
        if p_eat(TK_COLON) { pty = parse_type() }
        params.push(ast_new(NK_PARAM, pst, p_prev_end(), mode, pty, 0, 0, pname, ""))
        if !p_eat(TK_COMMA) { break }
    }
    p_expect(TK_FATARROW, "`=>`")
    var stmts = Vec.new()
    var tail: i64 = -1
    while !p_at(TK_RBRACE) && !p_eof() {
        let loop_pos = g_p_pos
        if p_eat(TK_SEMI) { continue }
        let k = p_kind()
        if k == TK_LET || k == TK_VAR || k == TK_DEFER || k == TK_ERRDEFER || k == TK_CHECK || k == TK_USE ||
            (k == TK_IDENT && str.eq(p_text(), "assert"))
        {
            stmts.push(parse_stmt())
            let _ = p_eat(TK_SEMI)
        } else {
            let e = parse_expr()
            if p_eat(TK_SEMI) {
                stmts.push(ast_new(NK_STMT_EXPR, g_n_start[e], p_prev_end(), e, 0, 0, 0, "", ""))
            } else if p_at(TK_RBRACE) {
                tail = e
                break
            } else {
                stmts.push(ast_new(NK_STMT_EXPR, g_n_start[e], g_n_end[e], e, 0, 0, 0, "", ""))
            }
        }
        if g_p_pos == loop_pos { p_bump() }
    }
    let en = p_expect(TK_RBRACE, "`}`")
    let blk = ast_new(NK_BLOCK, st, en, tail, 0, 0, 0, "", "")
    ast_set_children(blk, stmts)
    let id = ast_new(NK_CLOSURE, st, en, blk, 0, 0, 0, "", "")
    ast_set_children(id, params)
    id
}

fn parse_handle_expr() -> i64 {
    let st = p_start()
    p_expect(TK_HANDLE, "`handle`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    let body = parse_expr()
    g_p_no_struct = saved
    if p_eat(TK_WITH) {
        if !p_at(TK_LBRACE) {
            let _et = parse_type()
        }
        if p_at(TK_LBRACE) {
            p_skip_balanced(TK_LBRACE, TK_RBRACE)
        }
    }
    ast_new(NK_HANDLE, st, p_prev_end(), body, 0, 0, 0, "", "")
}

fn parse_closure_expr() -> i64 {
    let st = p_start()
    var params = Vec.new()
    if p_eat(TK_PIPEPIPE) {
        // zero params
    } else {
        p_expect(TK_PIPE, "`|`")
        let saved_pipe = g_p_no_pipe_type
        g_p_no_pipe_type = 1
        while !p_at(TK_PIPE) && !p_eof() {
            let pst = p_start()
            var mode = PM_READ
            if p_eat(TK_MUT) { mode = PM_MUT }
            else if p_eat(TK_TAKE) { mode = PM_TAKE }
            let pname = p_ident()
            var pty: i64 = -1
            if p_eat(TK_COLON) { pty = parse_type() }
            params.push(ast_new(NK_PARAM, pst, p_prev_end(), mode, pty, 0, 0, pname, ""))
            if !p_eat(TK_COMMA) { break }
        }
        g_p_no_pipe_type = saved_pipe
        p_expect(TK_PIPE, "`|`")
    }
    if p_eat(TK_ARROW) { let _ = parse_type() }
    let body = parse_expr()
    let id = ast_new(NK_CLOSURE, st, p_prev_end(), body, 0, 0, 0, "", "")
    ast_set_children(id, params)
    id
}

fn can_start_expr() -> bool {
    let k = p_kind()
    k == TK_INT || k == TK_FLOAT || k == TK_CHAR || k == TK_BYTE ||
        k == TK_STR || k == TK_INTERP || k == TK_BSTR || k == TK_CSTR ||
        k == TK_TAGSTR || k == TK_IDENT || k == TK_TRUE || k == TK_FALSE ||
        k == TK_SELF_LOWER || k == TK_SELF_UPPER || k == TK_DOT ||
        k == TK_LPAREN || k == TK_LBRACKET || k == TK_LBRACE ||
        k == TK_MINUS || k == TK_BANG || k == TK_TILDE || k == TK_TAKE ||
        k == TK_MUT || k == TK_IF || k == TK_MATCH || k == TK_FOR ||
        k == TK_WHILE || k == TK_LOOP || k == TK_TRY || k == TK_HANDLE ||
        k == TK_WITH || k == TK_COMPTIME || k == TK_RETURN ||
        k == TK_BECOME || k == TK_BREAK || k == TK_CONTINUE || k == TK_THROW ||
        k == TK_PIPE || k == TK_PIPEPIPE
}

// ---------------------------------------------------------------------------
// Unified View DSL Parser (`html { ... }` & `ui { ... }`)
// ---------------------------------------------------------------------------
fn parse_view_component_expr() -> i64 {
    let st = p_start()
    let name = p_ident()
    var expr = ast_new(NK_PATH, st, p_prev_end(), 0, 0, 0, 0, name, name)
    loop {
        if p_at(TK_DOT) && !p_nl() {
            p_bump()
            let mem = p_ident()
            if p_at(TK_LPAREN) && !p_nl() {
                let args = parse_call_args()
                let id = ast_new(NK_METHOD_CALL, st, p_prev_end(), expr, 0, 0, 0, mem, "")
                ast_set_children(id, args)
                expr = id
            } else if g_p_no_struct == 0 && p_at(TK_LBRACE) && !p_nl() && is_struct_lit_ahead() && g_n_kind[expr] == NK_PATH {
                // Module-qualified struct literal: `models.User { name: "Ada" }`
                let mod_alias = g_n_s0.get(expr)
                p_bump()
                var fields = Vec.new()
                while !p_at(TK_RBRACE) && !p_eof() {
                    if p_eat(TK_DOTDOT) {
                        let _rest = parse_expr()
                        let _ = p_eat(TK_COMMA)
                        break
                    }
                    let fst = p_start()
                    let fname = p_ident()
                    var fval: i64 = -1
                    if p_eat(TK_COLON) { fval = parse_expr() }
                    else { fval = ast_new(NK_PATH, fst, p_prev_end(), 0, 0, 0, 0, fname, fname) }
                    fields.push(ast_new(NK_ARG, fst, p_prev_end(), fval, 0, 0, 0, fname, ""))
                    if !p_eat(TK_COMMA) { break }
                }
                p_expect(TK_RBRACE, "`}`")
                let id = ast_new(NK_STRUCT_LIT, st, p_prev_end(), 0, 0, 0, 0, mem, mod_alias)
                ast_set_children(id, fields)
                expr = id
            } else {
                expr = ast_new(NK_FIELD_ACCESS, st, p_prev_end(), expr, 0, 0, 0, mem, "")
            }
        } else if p_at(TK_LPAREN) && !p_nl() {
            let args = parse_call_args()
            let id = ast_new(NK_CALL, st, p_prev_end(), expr, 0, 0, 0, "", "")
            ast_set_children(id, args)
            expr = id
        } else {
            break
        }
    }
    expr
}

fn parse_view_word() -> str {
    var sb = StringBuilder.with_capacity(24)
    var last_end: i64 = -1
    let k = p_kind()
    if tok_is_html_word(k) || k == TK_INT {
        sb.push_str(p_text())
        last_end = g_tok_end[g_p_pos]
        p_bump()
    } else {
        diag_error("expected_view_ident", "expected element, class, id, or attribute name", p_start(), p_end(), "")
        return ""
    }
    // Support hyphenated names like `data-island`, `aria-label`, `grid-2`
    while p_at(TK_MINUS) && g_tok_start[g_p_pos] == last_end {
        sb.push_byte(45)
        last_end = g_tok_end[g_p_pos]
        p_bump()
        if g_tok_start[g_p_pos] == last_end {
            let nk = p_kind()
            if tok_is_html_word(nk) || nk == TK_INT {
                sb.push_str(p_text())
                last_end = g_tok_end[g_p_pos]
                p_bump()
            } else {
                break
            }
        } else {
            break
        }
    }
    sb.finish()
}

fn parse_view_nodes() -> Vec {
    var nodes = Vec.new()
    while !p_at(TK_RBRACE) && !p_eof() {
        let loop_pos = g_p_pos
        if p_eat(TK_SEMI) { continue }
        let k = p_kind()
        if k == TK_IF {
            nodes.push(parse_view_if())
        } else if k == TK_FOR {
            nodes.push(parse_view_for())
        } else if k == TK_LET || k == TK_VAR {
            let s = parse_stmt()
            nodes.push(ast_new(NK_VNODE_STMT, g_n_start[s], g_n_end[s], s, 0, 0, 0, "", ""))
        } else if k == TK_AT {
            let st = p_start()
            p_bump()
            if p_at(TK_IDENT) && (str.eq(p_text(), "raw") || str.eq(p_text(), "code")) && p_peek_kind(1) == TK_LPAREN {
                let is_code = str.eq(p_text(), "code")
                p_bump()
                p_bump()
                let saved = g_p_no_struct
                g_p_no_struct = 0
                let e = parse_expr()
                g_p_no_struct = saved
                let _ = p_eat(TK_COMMA)
                p_expect(TK_RPAREN, "`)`")
                if is_code {
                    nodes.push(ast_new(NK_VNODE_CODE, st, p_prev_end(), e, 0, 0, 0, "", ""))
                } else {
                    nodes.push(ast_new(NK_VNODE_RAW, st, p_prev_end(), e, 0, 0, 0, "", ""))
                }
            } else {
                let comp = parse_view_component_expr()
                nodes.push(ast_new(NK_VNODE_COMP, st, p_prev_end(), comp, 0, 0, 0, "", ""))
            }
        } else if k == TK_LBRACE {
            let st = p_start()
            p_bump()
            let saved = g_p_no_struct
            g_p_no_struct = 0
            let e = parse_expr()
            g_p_no_struct = saved
            p_expect(TK_RBRACE, "`}`")
            nodes.push(ast_new(NK_VNODE_TEXT, st, p_prev_end(), e, 0, 0, 0, "", ""))
        } else if k == TK_STR || k == TK_INTERP || k == TK_CSTR {
            let e = parse_primary()
            nodes.push(ast_new(NK_VNODE_TEXT, g_n_start[e], g_n_end[e], e, 0, 0, 0, "", ""))
        } else if k == TK_HASH || k == TK_DOT || k == TK_IDENT {
            nodes.push(parse_view_element())
        } else {
            diag_error("unexpected_view_token", "unexpected token inside view block", p_start(), p_end(), "")
            p_bump()
        }
        if g_p_pos == loop_pos { p_bump() }
    }
    nodes
}

fn parse_view_if() -> i64 {
    let st = p_start()
    p_expect(TK_IF, "`if`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    let cond = parse_expr()
    g_p_no_struct = saved
    p_expect(TK_LBRACE, "`{`")
    let then_nodes = parse_view_nodes()
    let then_n = then_nodes.len()
    p_expect(TK_RBRACE, "`}`")

    var all = Vec.with_capacity(then_n + 4)
    var i: i64 = 0
    while i < then_n { all.push(then_nodes[i]); i += 1 }

    if p_eat(TK_ELSE) {
        if p_at(TK_IF) {
            all.push(parse_view_if())
        } else {
            p_expect(TK_LBRACE, "`{`")
            let enodes = parse_view_nodes()
            p_expect(TK_RBRACE, "`}`")
            var j: i64 = 0
            while j < enodes.len() { all.push(enodes[j]); j += 1 }
        }
    }
    let id = ast_new(NK_VNODE_IF, st, p_prev_end(), cond, then_n, 0, 0, "", "")
    ast_set_children(id, all)
    id
}

fn parse_view_for() -> i64 {
    let st = p_start()
    p_expect(TK_FOR, "`for`")
    let pat = parse_pattern()
    var vname: str = "_"
    if g_n_kind[pat] == NK_PAT_IDENT { vname = g_n_s0.get(pat) }
    if p_eat(TK_COMMA) { let _ = parse_pattern() }
    p_expect(TK_IN, "`in`")
    let saved = g_p_no_struct
    g_p_no_struct = 1
    let iter = parse_expr()
    g_p_no_struct = saved
    p_expect(TK_LBRACE, "`{`")
    let body = parse_view_nodes()
    p_expect(TK_RBRACE, "`}`")
    let id = ast_new(NK_VNODE_FOR, st, p_prev_end(), iter, pat, 0, 0, vname, "")
    ast_set_children(id, body)
    id
}

fn parse_view_element() -> i64 {
    let st = p_start()
    var tag: str = "div"
    var last_end: i64 = g_tok_start[g_p_pos]
    if !p_at(TK_HASH) && !p_at(TK_DOT) {
        tag = parse_view_word()
        last_end = g_tok_end[g_p_pos - 1]
    }

    var elem_id: str = ""
    var cls_sb = StringBuilder.with_capacity(48)
    while g_tok_start[g_p_pos] == last_end && (p_at(TK_HASH) || p_at(TK_DOT)) {
        let is_hash = p_at(TK_HASH)
        p_bump()
        let w = parse_view_word()
        last_end = g_tok_end[g_p_pos - 1]
        if is_hash {
            elem_id = w
        } else if str.len(w) > 0 {
            if cls_sb.len() > 0 { cls_sb.push_byte(32) }
            cls_sb.push_str(w)
        }
    }
    var cls_node: i64 = -1
    if cls_sb.len() > 0 {
        cls_node = ast_new(NK_LIT_STR, st, p_prev_end(), 0, 0, 0, 0, cls_sb.finish(), "")
    }

    var kids = Vec.new()
    var nattr: i64 = 0
    if p_at(TK_LPAREN) && !p_nl() {
        p_bump()
        let saved = g_p_no_struct
        g_p_no_struct = 0
        while !p_at(TK_RPAREN) && !p_eof() {
            let ast_st = p_start()
            let aname = parse_view_word()
            if str.len(aname) == 0 { p_bump(); continue }
            var aval: i64 = -1
            if p_eat(TK_COLON) || p_eat(TK_EQ) {
                aval = parse_expr()
            }
            kids.push(ast_new(NK_VATTR, ast_st, p_prev_end(), aval, 0, 0, 0, aname, ""))
            nattr += 1
            if !p_eat(TK_COMMA) { break }
        }
        g_p_no_struct = saved
        p_expect(TK_RPAREN, "`)`")
    }

    if p_at(TK_LBRACE) && !p_nl() {
        p_bump()
        let vch = parse_view_nodes()
        p_expect(TK_RBRACE, "`}`")
        var ci: i64 = 0
        while ci < vch.len() { kids.push(vch[ci]); ci += 1 }
    }

    let id = ast_new(NK_VNODE_ELEM, st, p_prev_end(), nattr, cls_node, 0, 0, tag, elem_id)
    ast_set_children(id, kids)
    id
}

// ---------------------------------------------------------------------------
// Top-Level Items
// ---------------------------------------------------------------------------
// Packed bitmask returned by `parse_item_attrs()`:
//   bits 0..9 : FN_* flags (FN_EXPORT, FN_INLINE, FN_NOINLINE, FN_COLD, FN_HOT)
//   bits 16.. : STRUCT_* flags shifted left by 16 (STRUCT_PACKED, STRUCT_VALUE)
fn parse_item_attrs() -> i64 {
    var mask: i64 = 0
    while p_at(TK_AT) || p_at(TK_ATBANG) {
        p_bump()
        let aname = p_ident()
        if str.eq(aname, "export") || str.eq(aname, "wasm") {
            mask = mask | FN_EXPORT
        } else if str.eq(aname, "inline") {
            if p_at(TK_LPAREN) {
                p_bump()
                let arg = p_ident()
                if str.eq(arg, "never") { mask = mask | FN_NOINLINE }
                else { mask = mask | FN_INLINE }
                while !p_at(TK_RPAREN) && !p_eof() { p_bump() }
                let _ = p_eat(TK_RPAREN)
            } else {
                mask = mask | FN_INLINE
            }
            continue
        } else if str.eq(aname, "noinline") {
            mask = mask | FN_NOINLINE
        } else if str.eq(aname, "cold") {
            mask = mask | FN_COLD
        } else if str.eq(aname, "hot") {
            mask = mask | FN_HOT
        } else if str.eq(aname, "packed") {
            mask = mask | (STRUCT_PACKED << 16)
        } else if str.eq(aname, "value") {
            mask = mask | (STRUCT_VALUE << 16)
        } else if str.eq(aname, "repr") && p_at(TK_LPAREN) {
            p_bump()
            while !p_at(TK_RPAREN) && !p_eof() {
                let ra = p_ident()
                if str.eq(ra, "packed") { mask = mask | (STRUCT_PACKED << 16) }
                else if str.eq(ra, "C") || str.eq(ra, "c") || str.eq(ra, "value") { mask = mask | (STRUCT_VALUE << 16) }
                if !p_eat(TK_COMMA) { break }
            }
            while !p_at(TK_RPAREN) && !p_eof() { p_bump() }
            let _ = p_eat(TK_RPAREN)
            continue
        }
        if p_at(TK_LPAREN) { p_skip_balanced(TK_LPAREN, TK_RPAREN) }
        if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
    }
    mask
}

fn parse_import_paths(prefix: str, mut out_items: Vec) {
    let st = p_start()
    var sb = StringBuilder.with_capacity(48)
    sb.push_str(prefix)
    let seg = p_ident()
    if sb.len() > 0 { sb.push_byte(46) }
    sb.push_str(seg)
    while p_eat(TK_DOT) {
        if p_eat(TK_STAR) {
            out_items.push(ast_new(NK_USE, st, p_prev_end(), USE_GLOB, 0, 0, 0, sb.finish(), "*"))
            return
        }
        if p_eat(TK_LBRACE) {
            let mod_pfx = sb.finish()
            while !p_at(TK_RBRACE) && !p_eof() {
                let ist = p_start()
                if p_eat(TK_STAR) {
                    out_items.push(ast_new(NK_USE, ist, p_prev_end(), USE_GLOB, 0, 0, 0, mod_pfx, "*"))
                } else if p_eat(TK_SELF_LOWER) {
                    var al: str = ""
                    if p_eat(TK_AS) { al = p_ident() }
                    out_items.push(ast_new(NK_USE, ist, p_prev_end(), USE_MODULE, 0, 0, 0, mod_pfx, al))
                } else {
                    let sym = p_ident()
                    var spec: str = sym
                    if p_eat(TK_AS) {
                        let al = p_ident()
                        spec = str.concat(sym, str.concat("=", al))
                    }
                    out_items.push(ast_new(NK_USE, ist, p_prev_end(), USE_SYMBOL, 0, 0, 0, mod_pfx, spec))
                }
                if !p_eat(TK_COMMA) { break }
            }
            p_expect(TK_RBRACE, "`}`")
            return
        }
        sb.push_byte(46)
        sb.push_str(p_ident())
    }
    var alias: str = ""
    if p_eat(TK_AS) { alias = p_ident() }
    out_items.push(ast_new(NK_USE, st, p_prev_end(), USE_AUTO, 0, 0, 0, sb.finish(), alias))
}

fn parse_fn_item(flags_in: i64, owner: str) -> i64 {
    let st = p_start()
    var flags = flags_in
    p_expect(TK_FN, "`fn`")
    let name = p_ident()
    // Optional generic params `[T, U]`
    if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }

    // Parameter list
    p_expect(TK_LPAREN, "`(`")
    var kids = Vec.new()
    while !p_at(TK_RPAREN) && !p_eof() {
        let pst = p_start()
        var mode = PM_READ
        if p_eat(TK_MUT) { mode = PM_MUT }
        else if p_eat(TK_TAKE) { mode = PM_TAKE }
        if p_eat(TK_AMP) {
            if p_eat(TK_MUT) { mode = PM_MUT }
        }
        var is_self: i64 = 0
        var pname: str = ""
        if p_at(TK_SELF_LOWER) {
            pname = "self"
            is_self = 1
            p_bump()
            // Modular split-borrow self projection: `self.{mut rx_bytes, mut frames}`
            if p_at(TK_DOT) && p_peek_kind(1) == TK_LBRACE {
                p_bump()
                mode = PM_MUT
                p_skip_balanced(TK_LBRACE, TK_RBRACE)
            }
        } else {
            pname = p_ident()
        }
        var pty: i64 = -1
        if p_eat(TK_COLON) { pty = parse_type() }
        // Optional default value `= expr`
        if p_eat(TK_EQ) { let _ = parse_expr() }
        kids.push(ast_new(NK_PARAM, pst, p_prev_end(), mode, pty, is_self, 0, pname, ""))
        if !p_eat(TK_COMMA) { break }
    }
    p_expect(TK_RPAREN, "`)`")

    // Return type `-> T`
    var ret_ty: i64 = -1
    if p_eat(TK_ARROW) { ret_ty = parse_type() }

    // Throws / Effect clauses in either order (`throws E with A + B` OR `with A + B throws E`)
    var throws_ty: i64 = -1
    loop {
        if p_eat(TK_THROWS) {
            throws_ty = parse_type()
        } else if p_eat(TK_WITH) {
            if p_eat(TK_LPAREN) {
                while !p_at(TK_RPAREN) && !p_eof() {
                    let est = p_start()
                    let et = parse_type()
                    kids.push(ast_new(NK_CLAUSE_EFF, est, p_prev_end(), et, 0, 0, 0, g_n_s0.get(et), ""))
                    if !p_eat(TK_COMMA) && !p_eat(TK_PLUS) { break }
                }
                p_expect(TK_RPAREN, "`)`")
            } else {
                let est = p_start()
                let et = parse_type()
                kids.push(ast_new(NK_CLAUSE_EFF, est, p_prev_end(), et, 0, 0, 0, g_n_s0.get(et), ""))
                while p_eat(TK_PLUS) {
                    let est2 = p_start()
                    let et2 = parse_type()
                    kids.push(ast_new(NK_CLAUSE_EFF, est2, p_prev_end(), et2, 0, 0, 0, g_n_s0.get(et2), ""))
                }
            }
        } else {
            break
        }
    }

    // Optional `where`, `requires`, `ensures`
    loop {
        if p_eat(TK_WHERE) {
            while !p_at(TK_LBRACE) && !p_at(TK_EQ) && !p_at(TK_SEMI) && !p_eof() {
                if p_at_word("requires") || p_at_word("ensures") { break }
                p_bump()
            }
        } else if p_at_word("requires") {
            let rst = p_start()
            p_bump()
            let saved = g_p_no_struct
            g_p_no_struct = 1
            let re = parse_expr()
            g_p_no_struct = saved
            kids.push(ast_new(NK_CLAUSE_REQ, rst, p_prev_end(), re, 0, 0, 0, "", ""))
        } else if p_at_word("ensures") {
            let est = p_start()
            p_bump()
            let saved = g_p_no_struct
            g_p_no_struct = 1
            let ee = parse_expr()
            g_p_no_struct = saved
            kids.push(ast_new(NK_CLAUSE_ENS, est, p_prev_end(), ee, 0, 0, 0, "", ""))
        } else {
            break
        }
    }

    // Body: `{ ... }` OR `= expr` OR signature-only
    var body: i64 = -1
    if p_at(TK_LBRACE) {
        body = parse_block()
    } else if p_eat(TK_EQ) {
        flags = flags | FN_EXPR_BODY
        body = parse_expr()
    }
    let id = ast_new(NK_FN, st, p_prev_end(), flags, ret_ty, body, throws_ty, name, owner)
    ast_set_children(id, kids)
    id
}

fn parse_struct_item(is_pub: i64) -> i64 {
    let st = p_start()
    p_expect(TK_STRUCT, "`struct`")
    let name = p_ident()
    if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
    var fields = Vec.new()
    if p_eat(TK_LBRACE) {
        while !p_at(TK_RBRACE) && !p_eof() {
            let _ = parse_item_attrs()
            var fpub: i64 = 0
            if p_eat(TK_PUB) {
                fpub = 1
                if p_at(TK_LPAREN) { p_skip_balanced(TK_LPAREN, TK_RPAREN) }
            }
            let fst = p_start()
            let fname = p_ident()
            p_expect(TK_COLON, "`:`")
            let fty = parse_type()
            if p_eat(TK_EQ) { let _ = parse_expr() }
            fields.push(ast_new(NK_FIELD, fst, p_prev_end(), fty, fpub, 0, 0, fname, ""))
            let _ = p_eat(TK_COMMA)
        }
        p_expect(TK_RBRACE, "`}`")
    } else if p_eat(TK_LPAREN) {
        var idx: i64 = 0
        while !p_at(TK_RPAREN) && !p_eof() {
            var fpub: i64 = 0
            if p_eat(TK_PUB) {
                fpub = 1
                if p_at(TK_LPAREN) { p_skip_balanced(TK_LPAREN, TK_RPAREN) }
            }
            let fst = p_start()
            let fty = parse_type()
            fields.push(ast_new(NK_FIELD, fst, p_prev_end(), fty, fpub, 0, 0, str.from_i64(idx), ""))
            idx += 1
            if !p_eat(TK_COMMA) { break }
        }
        p_expect(TK_RPAREN, "`)`")
    }
    let id = ast_new(NK_STRUCT, st, p_prev_end(), is_pub, 0, 0, 0, name, "")
    ast_set_children(id, fields)
    id
}

fn parse_enum_item(is_pub: i64) -> i64 {
    let st = p_start()
    p_expect(TK_ENUM, "`enum`")
    let name = p_ident()
    if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
    var vars = Vec.new()
    if p_eat(TK_LBRACE) {
        while !p_at(TK_RBRACE) && !p_eof() {
            let vst = p_start()
            let vname = p_ident()
            var vfields = Vec.new()
            if p_eat(TK_LPAREN) {
                var idx: i64 = 0
                while !p_at(TK_RPAREN) && !p_eof() {
                    let fst = p_start()
                    let fty = parse_type()
                    vfields.push(ast_new(NK_FIELD, fst, p_prev_end(), fty, 0, 0, 0, str.from_i64(idx), ""))
                    idx += 1
                    if !p_eat(TK_COMMA) { break }
                }
                p_expect(TK_RPAREN, "`)`")
            } else if p_eat(TK_LBRACE) {
                while !p_at(TK_RBRACE) && !p_eof() {
                    let fst = p_start()
                    let fname = p_ident()
                    p_expect(TK_COLON, "`:`")
                    let fty = parse_type()
                    vfields.push(ast_new(NK_FIELD, fst, p_prev_end(), fty, 0, 0, 0, fname, ""))
                    let _ = p_eat(TK_COMMA)
                }
                p_expect(TK_RBRACE, "`}`")
            }
            if p_eat(TK_EQ) { let _ = parse_expr() }
            let vid = ast_new(NK_VARIANT, vst, p_prev_end(), vfields.len(), 0, 0, 0, vname, "")
            ast_set_children(vid, vfields)
            vars.push(vid)
            let _ = p_eat(TK_COMMA)
        }
        p_expect(TK_RBRACE, "`}`")
    }
    let id = ast_new(NK_ENUM, st, p_prev_end(), is_pub, 0, 0, 0, name, "")
    ast_set_children(id, vars)
    id
}

fn parse_item() -> i64 {
    let st = p_start()
    let amask = parse_item_attrs()
    var flags: i64 = amask & 0xFFFF
    let sflags: i64 = (amask >> 16) & 0xFFFF
    var is_pub: i64 = 0
    if p_eat(TK_PUB) {
        is_pub = 1
        flags = flags | FN_PUB
        if p_at(TK_LPAREN) { p_skip_balanced(TK_LPAREN, TK_RPAREN) }
    }
    if p_eat(TK_COMPTIME) { flags = flags | FN_COMPTIME }
    if p_eat(TK_MUST) { flags = flags | FN_MUST }
    if p_eat(TK_COPY) { }

    let k = p_kind()
    if k == TK_FN { return parse_fn_item(flags, "") }
    if k == TK_STRUCT { return parse_struct_item(is_pub | sflags) }
    if k == TK_ENUM { return parse_enum_item(is_pub) }
    if k == TK_UNION {
        p_bump()
        let name = p_ident()
        if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
        if p_at(TK_LBRACE) { p_skip_balanced(TK_LBRACE, TK_RBRACE) }
        return ast_new(NK_STRUCT, st, p_prev_end(), is_pub, 0, 0, 0, name, "")
    }
    if k == TK_TYPE {
        p_bump()
        let name = p_ident()
        if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
        p_expect(TK_EQ, "`=`")
        let ty = parse_type()
        return ast_new(NK_TYPE_ALIAS, st, p_prev_end(), ty, is_pub, 0, 0, name, "")
    }
    if k == TK_CONST {
        p_bump()
        let name = p_ident()
        var ty: i64 = -1
        if p_eat(TK_COLON) { ty = parse_type() }
        p_expect(TK_EQ, "`=`")
        let init_e = parse_expr()
        return ast_new(NK_CONST, st, p_prev_end(), ty, init_e, is_pub, 0, name, "")
    }
    // `static [mut] name: Ty = init`
    if k == TK_IDENT && str.eq(p_text(), "static") {
        p_bump()
        var is_mut: i64 = 0
        if p_eat(TK_MUT) { is_mut = 1 }
        let name = p_ident()
        var ty: i64 = -1
        if p_eat(TK_COLON) { ty = parse_type() }
        p_expect(TK_EQ, "`=`")
        let init_e = parse_expr()
        return ast_new(NK_STATIC, st, p_prev_end(), ty, init_e, is_mut, is_pub, name, "")
    }
    if k == TK_TEST {
        p_bump()
        var tname: str = "test"
        if p_at(TK_STR) { tname = p_text(); p_bump() }
        let body = parse_block()
        return ast_new(NK_TEST, st, p_prev_end(), body, 0, 0, 0, tname, "")
    }
    if k == TK_EFFECT {
        p_bump()
        let name = p_ident()
        if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
        var ops = Vec.new()
        if p_eat(TK_LBRACE) {
            while !p_at(TK_RBRACE) && !p_eof() {
                let loop_pos = g_p_pos
                if p_at(TK_IDENT) && (str.eq(p_text(), "once") || str.eq(p_text(), "multi") || str.eq(p_text(), "tail")) {
                    p_bump()
                }
                if p_at(TK_FN) { ops.push(parse_fn_item(0, name)) }
                else { p_bump() }
                if g_p_pos == loop_pos { p_bump() }
            }
            p_expect(TK_RBRACE, "`}`")
        }
        let id = ast_new(NK_EFFECT, st, p_prev_end(), is_pub, 0, 0, 0, name, "")
        ast_set_children(id, ops)
        return id
    }
    if k == TK_HANDLER {
        p_bump()
        var name: str = p_ident()
        while p_eat(TK_DOT) {
            name = str.concat(name, str.concat(".", p_ident()))
        }
        if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
        if p_at(TK_LPAREN) { p_skip_balanced(TK_LPAREN, TK_RPAREN) }
        var eff_name: str = ""
        if p_eat(TK_FOR) {
            let et = parse_type()
            eff_name = g_n_s0.get(et)
        }
        if p_eat(TK_WITH) { let _ = parse_effect_row_skip() }
        if p_at(TK_LBRACE) { p_skip_balanced(TK_LBRACE, TK_RBRACE) }
        return ast_new(NK_HANDLER, st, p_prev_end(), 0, 0, 0, 0, name, eff_name)
    }
    if k == TK_TRAIT {
        p_bump()
        let name = p_ident()
        if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
        if p_eat(TK_COLON) { let _ = parse_type() }
        var methods = Vec.new()
        if p_eat(TK_LBRACE) {
            while !p_at(TK_RBRACE) && !p_eof() {
                let loop_pos = g_p_pos
                if p_at(TK_FN) { methods.push(parse_fn_item(0, name)) }
                else { p_bump() }
                if g_p_pos == loop_pos { p_bump() }
            }
            p_expect(TK_RBRACE, "`}`")
        }
        let id = ast_new(NK_TRAIT, st, p_prev_end(), is_pub, 0, 0, 0, name, "")
        ast_set_children(id, methods)
        return id
    }
    if k == TK_IMPL {
        p_bump()
        if p_at(TK_LBRACKET) { p_skip_balanced(TK_LBRACKET, TK_RBRACKET) }
        let t1 = parse_type()
        var target: str = g_n_s1.get(t1)
        var tr_name: str = ""
        if p_eat(TK_FOR) {
            tr_name = target
            let t2 = parse_type()
            target = g_n_s1.get(t2)
        }
        if p_eat(TK_WHERE) {
            while !p_at(TK_LBRACE) && !p_eof() { p_bump() }
        }
        var methods = Vec.new()
        if p_eat(TK_LBRACE) {
            while !p_at(TK_RBRACE) && !p_eof() {
                let loop_pos = g_p_pos
                var mf: i64 = parse_item_attrs() & 0xFFFF
                if p_eat(TK_PUB) { mf = mf | FN_PUB }
                if p_eat(TK_MUST) { mf = mf | FN_MUST }
                if p_at(TK_FN) { methods.push(parse_fn_item(mf, target)) }
                else { p_bump() }
                if g_p_pos == loop_pos { p_bump() }
            }
            p_expect(TK_RBRACE, "`}`")
        }
        let id = ast_new(NK_IMPL, st, p_prev_end(), 0, 0, 0, 0, target, tr_name)
        ast_set_children(id, methods)
        return id
    }
    if k == TK_EXTERN {
        p_bump()
        var abi: str = "C"
        if p_at(TK_STR) { abi = p_text(); p_bump() }
        var fns = Vec.new()
        if p_eat(TK_LBRACE) {
            while !p_at(TK_RBRACE) && !p_eof() {
                let loop_pos = g_p_pos
                if p_eat(TK_PUB) {}
                if p_at(TK_FN) { fns.push(parse_fn_item(FN_EXTERN, "")) }
                else { p_bump() }
                if g_p_pos == loop_pos { p_bump() }
            }
            p_expect(TK_RBRACE, "`}`")
        } else if p_at(TK_FN) {
            fns.push(parse_fn_item(FN_EXTERN, ""))
        }
        let id = ast_new(NK_EXTERN, st, p_prev_end(), 0, 0, 0, 0, abi, "")
        ast_set_children(id, fns)
        return id
    }
    if k == TK_IDENT && str.eq(p_text(), "bench") {
        p_bump()
        if p_at(TK_STR) { p_bump() }
        if p_at(TK_LBRACE) { p_skip_balanced(TK_LBRACE, TK_RBRACE) }
        return -1
    }

    diag_error("unexpected_token", str.concat("unexpected top-level token `", str.concat(p_text(), "`")), p_start(), p_end(), "")
    p_bump()
    -1
}

// Parse a single source file into the current AST pool (does NOT reset `g_n_*`!).
pub fn parse_file_into_ast(src: str, file_dir: str, span_base: i64) -> i64 {
    lex_source(src)
    g_p_pos = 0
    g_p_no_struct = 0
    g_p_span_base = span_base
    g_p_cur_dir = file_dir
    g_p_src = src

    var items = Vec.new()
    while !p_eof() {
        let loop_pos = g_p_pos
        if p_eat(TK_SEMI) { continue }
        if p_at(TK_USE) {
            p_bump()
            parse_import_paths("", items)
            let _ = p_eat(TK_SEMI)
            continue
        }
        let it = parse_item()
        if it >= 0 { items.push(it) }
        if g_p_pos == loop_pos { p_bump() }
    }
    let m = ast_new(NK_MODULE, span_base, span_base + str.len(src), 0, 0, 0, 0, "", "")
    ast_set_children(m, items)
    m
}

// ---------------------------------------------------------------------------
// Recursive Module Linker (Embedded `std.*` + Local Multi-File Project Imports)
// ---------------------------------------------------------------------------
fn item_def_name(id: i64) -> str {
    let k: i64 = g_n_kind[id]
    if k == NK_FN || k == NK_STRUCT || k == NK_ENUM || k == NK_TYPE_ALIAS ||
        k == NK_CONST || k == NK_STATIC || k == NK_EFFECT || k == NK_TRAIT
    {
        return g_n_s0.get(id)
    }
    ""
}

fn resolve_local_module_path(use_path: str, entry_dir: str) -> str with fs.Read {
    // 1. Check `package.grace` dependencies (`use dep` / `use dep.submod`) and project `src/`
    let pkg_p = pkg_resolve_module_path(use_path, entry_dir)
    if str.len(pkg_p) > 0 { return pkg_p }

    // 2. Fallback to direct relative filesystem paths
    let rel_slashes = str.replace_all(use_path, ".", "/")
    let cand1 = str.concat(rel_slashes, ".grace")
    if fs.exists(cand1) { return cand1 }
    let cand1_mod = fs.path_join(rel_slashes, "mod.grace")
    if fs.exists(cand1_mod) { return cand1_mod }
    if str.len(entry_dir) > 0 {
        let cand2 = fs.path_join(entry_dir, cand1)
        if fs.exists(cand2) { return cand2 }
        let cand2_mod = fs.path_join(entry_dir, cand1_mod)
        if fs.exists(cand2_mod) { return cand2_mod }
        let parent = fs.path_parent(entry_dir)
        if str.len(parent) > 0 {
            let cand3 = fs.path_join(parent, cand1)
            if fs.exists(cand3) { return cand3 }
            let cand3_mod = fs.path_join(parent, cand1_mod)
            if fs.exists(cand3_mod) { return cand3_mod }
        }
    }
    ""
}

fn path_last_segment(path: str) -> str {
    let n = str.len(path)
    var i: i64 = n - 1
    while i >= 0 {
        if str.byte_at(path, i) == 46 {
            return str.slice(path, i + 1, n)
        }
        i -= 1
    }
    path
}

fn path_strip_last_segment(path: str) -> str {
    let n = str.len(path)
    var i: i64 = n - 1
    while i >= 0 {
        if str.byte_at(path, i) == 46 {
            return str.slice(path, 0, i)
        }
        i -= 1
    }
    ""
}

static mut g_link_span_cursor: i64 = 0
static mut g_link_allow_gmeta: i64 = 0
static mut g_link_mode_key: str = ""
static mut g_link_has_cycle: i64 = 0
static mut g_link_visiting: Vec = 0
static mut g_link_v_inited: i64 = 0

fn link_reset_visiting() {
    if g_link_v_inited == 1 {
        g_link_visiting.clear()
        return
    }
    g_link_visiting = Vec.with_capacity(64)
    g_link_v_inited = 1
}

fn link_set_visiting(mid: i64, val: i64) {
    while g_link_visiting.len() <= mid { g_link_visiting.push(0) }
    g_link_visiting[mid] = val
}

fn link_append_dep(mid: i64, dep_key: str) {
    if str.len(dep_key) == 0 { return }
    let prev = g_mod_deps_str.get(mid)
    if str.len(prev) == 0 {
        g_mod_deps_str.set(mid, dep_key)
        return
    }
    // Deduplicate comma-separated direct deps
    let parts = str.split(prev, ",")
    var i: i64 = 0
    while i < parts.len() {
        if str.eq(parts.get(i), dep_key) { return }
        i += 1
    }
    g_mod_deps_str.set(mid, str.concat(prev, str.concat(",", dep_key)))
}

// Loads module `mod_path` if it exists (embedded `std.<name>` or local `.grace` file).
// When `g_link_allow_gmeta != 0`, attempts zero-parse `.gmeta` hydration first!
// Returns its `mod_id` (>= 0), or `-1` if `mod_path` is not a module.
fn ensure_module_loaded(mod_path: str, entry_dir: str) -> i64 with fs.Read {
    if str.len(mod_path) == 0 { return -1 }
    var is_std = false
    var canon: str = mod_path
    var fpath: str = ""
    var src: str = ""
    if str.starts_with(mod_path, "std.") {
        let rest = str.slice(mod_path, 4, str.len(mod_path))
        if str.find(rest, ".") >= 0 { return -1 } // `std.fs.foo` is a symbol, not a module!
        if !embedded_has_std(rest) { return -1 }
        is_std = true
        canon = str.concat("std.", rest)
        if g_mod_by_key.contains(canon) {
            let ex = g_mod_by_key.get_or(canon, -1)
            if ex >= 0 && ex < g_link_visiting.len() && g_link_visiting[ex] == 1 { g_link_has_cycle = 1 }
            return ex
        }
        fpath = str.concat("std/", str.concat(rest, ".grace"))
        src = embedded_std_source(rest)
    } else {
        fpath = resolve_local_module_path(mod_path, entry_dir)
        if str.len(fpath) == 0 { return -1 }
        if g_mod_by_key.contains(canon) {
            let ex = g_mod_by_key.get_or(canon, -1)
            if ex >= 0 && ex < g_link_visiting.len() && g_link_visiting[ex] == 1 { g_link_has_cycle = 1 }
            return ex
        }
        src = fs.read_text(fpath)
    }

    let mid = mod_register_module(canon)
    let src_hash = crypto.sha256_str(src)
    g_mod_fpath.set(mid, fpath)
    g_mod_src_hash.set(mid, src_hash)
    link_set_visiting(mid, 1)

    // Fast path: hydrate from cached `.gmeta` export interface if valid & all dep ABIs match!
    if g_link_allow_gmeta != 0 && mid > 0 {
        let mpath = gmeta_meta_path_ro(canon, src_hash)
        if fs.is_file(mpath) {
            let gtxt = fs.read_text(mpath)
            var dep_keys = StrVec.with_capacity(8)
            if gmeta_validate_header(gtxt, canon, src_hash, dep_keys) {
                var all_deps_ok = true
                var di: i64 = 0
                while di < dep_keys.len() {
                    let dmid = ensure_module_loaded(dep_keys.get(di), entry_dir)
                    if dmid < 0 { all_deps_ok = false; break }
                    di += 1
                }
                if all_deps_ok && g_link_has_cycle == 0 && gmeta_dep_abis_match(gtxt) &&
                    gmeta_has_cached_obj(gtxt, canon, src_hash, g_link_mode_key)
                {
                    let stub_mod = gmeta_hydrate_module(mid, gtxt)
                    g_mod_root[mid] = stub_mod
                    link_set_visiting(mid, 2)
                    return mid
                }
            }
        }
    }

    // Cache miss (or full parse requested): lex, parse, expand include_str, and load deps
    let base = g_link_span_cursor
    g_link_span_cursor += str.len(src) + 16
    ast_register_source(base, base + str.len(src), fpath, src)
    let saved_mod = g_cur_parse_mod
    g_cur_parse_mod = mid
    let sub_st = g_n_kind.len()
    var fdir: str = ""
    if !is_std { fdir = fs.path_parent(fpath) }
    let sub = parse_file_into_ast(src, fdir, base)
    if !is_std { expand_include_strs_range(sub_st, g_n_kind.len(), fdir) }
    g_cur_parse_mod = saved_mod
    g_mod_root[mid] = sub
    var dep_dir: str = entry_dir
    if !is_std && str.len(fdir) > 0 { dep_dir = fdir }
    load_module_deps(mid, dep_dir)
    link_set_visiting(mid, 2)
    mid
}

fn load_module_deps(mid: i64, entry_dir: str) with fs.Read {
    let mod_node: i64 = g_mod_root[mid]
    if mod_node < 0 { return }
    let n = ast_clen(mod_node)
    var i: i64 = 0
    while i < n {
        let it = ast_child(mod_node, i)
        if g_n_kind[it] == NK_USE {
            let uk: i64 = g_n_i0[it]
            let upath = g_n_s0.get(it)
            if uk == USE_AUTO {
                let tmod = ensure_module_loaded(upath, entry_dir)
                if tmod >= 0 {
                    // Resolved as a module import (`use std.fs` or `use app.routes as r`)
                    g_n_i0[it] = USE_MODULE
                    g_n_i1[it] = tmod
                    link_append_dep(mid, g_mod_key.get(tmod))
                } else {
                    // Try stripping final segment as a symbol import (`use std.fs.read_text`)
                    let parent_mod = path_strip_last_segment(upath)
                    let sym = path_last_segment(upath)
                    let pmod = ensure_module_loaded(parent_mod, entry_dir)
                    if pmod >= 0 {
                        let al = g_n_s1.get(it)
                        g_n_i0[it] = USE_SYMBOL
                        g_n_i1[it] = pmod
                        g_n_s0.set(it, parent_mod)
                        if str.len(al) > 0 {
                            g_n_s1.set(it, str.concat(sym, str.concat("=", al)))
                        } else {
                            g_n_s1.set(it, sym)
                        }
                        link_append_dep(mid, g_mod_key.get(pmod))
                    } else {
                        g_n_i1[it] = -1
                        diag_error(
                            "module_not_found",
                            str.concat("cannot find module `", str.concat(upath, "`")),
                            g_n_start[it], g_n_end[it],
                            "check the module path or file name"
                        )
                    }
                }
            } else {
                let tmod = ensure_module_loaded(upath, entry_dir)
                g_n_i1[it] = tmod
                if tmod >= 0 {
                    link_append_dep(mid, g_mod_key.get(tmod))
                } else {
                    diag_error(
                        "module_not_found",
                        str.concat("cannot find module `", str.concat(upath, "`")),
                        g_n_start[it], g_n_end[it],
                        "check the module path or file name"
                    )
                }
            }
        }
        i += 1
    }
}

fn register_module_defs(mid: i64) {
    let mod_node: i64 = g_mod_root[mid]
    if mod_node < 0 { return }
    let n = ast_clen(mod_node)
    var i: i64 = 0
    while i < n {
        let it = ast_child(mod_node, i)
        let dn = item_def_name(it)
        if str.len(dn) > 0 {
            mod_register_def(mid, dn, it, mod_item_is_pub(it))
        }
        if g_n_kind[it] == NK_ENUM {
            let nv = ast_clen(it)
            var vi: i64 = 0
            while vi < nv {
                let v = ast_child(it, vi)
                let vname = g_n_s0.get(v)
                g_mod_var_enum.insert(mod_key_of(mid, vname), it)
                vi += 1
            }
        }
        i += 1
    }
}

fn bind_module_imports(mid: i64) {
    let mod_node: i64 = g_mod_root[mid]
    if mod_node < 0 { return }
    let n = ast_clen(mod_node)
    var i: i64 = 0
    while i < n {
        let it = ast_child(mod_node, i)
        if g_n_kind[it] == NK_USE {
            let uk: i64 = g_n_i0[it]
            let tmod: i64 = g_n_i1[it]
            if tmod < 0 { i += 1; continue }
            let upath = g_n_s0.get(it)
            let spec = g_n_s1.get(it)
            if uk == USE_MODULE {
                var al: str = spec
                if str.len(al) == 0 { al = path_last_segment(upath) }
                mod_add_alias(mid, al, tmod)
            } else if uk == USE_SYMBOL {
                let eq = str.find(spec, "=")
                var orig: str = spec
                var local: str = spec
                if eq >= 0 {
                    orig = str.slice(spec, 0, eq)
                    local = str.slice(spec, eq + 1, str.len(spec))
                }
                let target_node = mod_resolve_member(tmod, orig)
                if target_node < 0 {
                    diag_error(
                        "unknown_module_item",
                        str.concat("module `", str.concat(g_mod_key.get(tmod), str.concat("` has no item `", str.concat(orig, "`")))),
                        g_n_start[it], g_n_end[it],
                        ""
                    )
                } else if tmod != mid && g_res_pub == 0 {
                    diag_error(
                        "private_item",
                        str.concat("item `", str.concat(orig, str.concat("` in module `", str.concat(g_mod_key.get(tmod), "` is private")))),
                        g_n_start[it], g_n_end[it],
                        "mark the item `pub` to import it"
                    )
                } else {
                    mod_add_sym_import(mid, local, tmod, orig)
                    // If importing a pub enum, also make its variants resolvable
                    if g_n_kind[target_node] == NK_ENUM {
                        let nv = ast_clen(target_node)
                        var vi: i64 = 0
                        while vi < nv {
                            let vname = g_n_s0.get(ast_child(target_node, vi))
                            g_mod_var_enum.insert(mod_key_of(mid, vname), target_node)
                            vi += 1
                        }
                    }
                }
            } else if uk == USE_GLOB {
                let troot: i64 = g_mod_root[tmod]
                if troot >= 0 {
                    let tn = ast_clen(troot)
                    var j: i64 = 0
                    while j < tn {
                        let tit = ast_child(troot, j)
                        let dn = item_def_name(tit)
                        if str.len(dn) > 0 && (tmod == mid || mod_item_is_pub(tit) != 0) {
                            mod_add_sym_import(mid, dn, tmod, dn)
                            if g_n_kind[tit] == NK_ENUM {
                                let nv = ast_clen(tit)
                                var vi: i64 = 0
                                while vi < nv {
                                    let vname = g_n_s0.get(ast_child(tit, vi))
                                    g_mod_var_enum.insert(mod_key_of(mid, vname), tit)
                                    vi += 1
                                }
                            }
                        }
                        j += 1
                    }
                }
            }
        }
        i += 1
    }
}

/// Internal program parser/linker supporting optional zero-parse `.gmeta` hydration.
pub fn parse_program_opts(entry_path: str, entry_src: str, allow_gmeta: bool, mode_key: str) -> i64 with fs.Read {
    ast_init()
    link_reset_visiting()
    if allow_gmeta { g_link_allow_gmeta = 1 } else { g_link_allow_gmeta = 0 }
    g_link_mode_key = mode_key
    g_link_has_cycle = 0
    let entry_dir = fs.path_parent(entry_path)
    g_link_span_cursor = str.len(entry_src) + 16

    // Module 0 is always the entry file
    let root_mid = mod_register_module("main")
    g_mod_fpath.set(root_mid, entry_path)
    g_mod_src_hash.set(root_mid, crypto.sha256_str(entry_src))
    link_set_visiting(root_mid, 1)
    ast_register_source(0, str.len(entry_src), entry_path, entry_src)
    g_cur_parse_mod = root_mid
    let root_st = g_n_kind.len()
    let root = parse_file_into_ast(entry_src, entry_dir, 0)
    expand_include_strs_range(root_st, g_n_kind.len(), entry_dir)
    g_mod_root[root_mid] = root

    // Pass 1: Recursively load every reachable module (hydrating from `.gmeta` when cached!)
    load_module_deps(root_mid, entry_dir)
    link_set_visiting(root_mid, 2)

    // Pass 2: Register every module's own top-level definitions & pub flags
    var m: i64 = 0
    while m < g_mod_count {
        register_module_defs(m)
        m += 1
    }

    // Pass 3: Bind every module's `use` aliases, selective imports, and glob imports
    // (skipping `.gmeta`-hydrated modules whose bodies aren't checked)
    m = 0
    while m < g_mod_count {
        if g_mod_from_gmeta[m] == 0 {
            bind_module_imports(m)
        }
        m += 1
    }

    // Collect all items across all modules (imported modules first, then entry module)
    var all_items = Vec.with_capacity(256)
    m = 1
    while m < g_mod_count {
        let mroot: i64 = g_mod_root[m]
        if mroot >= 0 {
            let mn = ast_clen(mroot)
            var j: i64 = 0
            while j < mn {
                let it = ast_child(mroot, j)
                if g_n_kind[it] != NK_USE { all_items.push(it) }
                j += 1
            }
        }
        m += 1
    }
    let rn = ast_clen(root)
    var ri: i64 = 0
    while ri < rn {
        let it = ast_child(root, ri)
        if g_n_kind[it] != NK_USE { all_items.push(it) }
        ri += 1
    }

    g_cur_parse_mod = 0
    let unified = ast_new(NK_MODULE, 0, str.len(entry_src), 0, 0, 0, 0, entry_path, "")
    ast_set_children(unified, all_items)
    unified
}

/// Parses a single `.grace` file into its AST without loading imported modules.
/// Used by `grace doc` for fast standalone documentation extraction.
pub fn parse_single_file(file_path: str, src: str) -> i64 {
    ast_init()
    let root_mid = mod_register_module("main")
    g_mod_fpath.set(root_mid, file_path)
    ast_register_source(0, str.len(src), file_path, src)
    g_cur_parse_mod = root_mid
    let root = parse_file_into_ast(src, "", 0)
    g_mod_root[root_mid] = root
    g_cur_parse_mod = 0
    root
}

/// Parses `entry_src` (full AST for monolithic `--emit-ir`, `--target wasm32`, `fmt`, `lint`, `audit`).
pub fn parse_program(entry_path: str, entry_src: str) -> i64 with fs.Read {
    parse_program_opts(entry_path, entry_src, false, "mono")
}

/// Parses `entry_src` with `.gmeta` export-interface hydration for unchanged modules.
pub fn parse_program_cached(entry_path: str, entry_src: str, mode_key: str) -> i64 with fs.Read {
    let allow = !sys.has_env("GRACE_NO_CACHE")
    parse_program_opts(entry_path, entry_src, allow, mode_key)
}
