// Strings: `str` is shared, not owned, so it is freed only where nothing else can refer to it. A `var` frees what
// it replaces, and a function that builds its result hands it over.

use std.fs
use std.str
use std.sys

@noinline fn mk(n: i64) -> str { str.repeat("abcdefgh", n) }
struct N { s: str }
// Reuses whatever was freed, so a stale reference reads other text
fn churn() { for i in 0..50 { let z = str.repeat("ZZZZZZZZ", 8); assert(str.len(z) == 64) } }
fn same(s: str) -> bool { churn(); str.eq(s, "abcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefgh") }
fn eats(take s: str) { assert(str.len(s) == 64) }

fn build(n: i64) -> str { var s = ""; for i in 0..n { s += "abcdefgh" }; s }
fn build2(n: i64) -> str { var s = mk(1); if n == 1 { return s }; for i in 1..n { s = s + "abcdefgh" }; return s }
fn alias() -> str { var s = mk(8); let t = s; s = mk(2); assert(same(t)); mk(8) }
fn pushed() { var v: Vec[str] = Vec.new(); var s = mk(8); v.push(s); s = mk(1); assert(same(v[0])) }
fn field() { var s = mk(8); let q = N { s: s }; s = mk(1); assert(same(q.s)) }
fn clos() { var s = mk(8); let f = || s; s = mk(1); assert(same(f())) }
fn lit() { var s = "abc"; for i in 0..3 { s = if i == 1 { "lit" } else { mk(8) }; churn() }; assert(same(s)); s = "x"; assert(s == "x") }
fn selfy() { var s = mk(8); s = s; assert(same(s)); s = str.trim(s); assert(same(s)); s += s; assert(str.len(s) == 128); s = s[0..64]; assert(same(s)) }
fn shadow() { var s = mk(8); { var s = mk(1); s = mk(2); assert(str.len(s) == 16) }; assert(same(s)); s = mk(1) }
fn opts() { var s = ""; for i in 0..4 { let p = s; s = mk(8); if i > 1 { assert(same(p)) } }; assert(same(s)) }
fn tup() { var s = mk(8); let t = (s, 1); s = mk(1); assert(same(t.0)) }
fn r1(c: bool) -> str { var s = "literal text of some length, thirty"; if c { s = mk(8) }; s }
fn r2(a: str) -> str { let t = a + "!"; t }
fn r3(a: str) -> str { let t = mk(8); if str.len(a) > 3 { return "long enough" }; t }
fn r4(a: str) -> str { let t = mk(8); { let t = a; assert(str.len(t) >= 0) }; t }
fn r5(mut v: Vec[str]) -> str { let t = mk(8); v.push(t + ""); t }
fn r6(a: str) -> str { var s = a; if str.len(s) == 0 { s = mk(8) }; s }
fn r7() -> str { let n = N { s: mk(8) }; let t = n.s; t }
fn r8(a: str) -> str { var s = a + ""; for i in 0..3 { if i == 1 { return s }; s = s + "x" }; s }

test "a variable keeps the strings that others still have" {
    assert(same(build(8)) && same(build2(8)) && str.len(build2(1)) == 8 && same(alias()))
    pushed(); field(); clos(); lit(); selfy(); shadow(); opts(); tup()
}

test "functions hand over the string they built" {
    let lit = "literal text of some length, thirty"
    for i in 0..3 {
        assert(same(r1(true))); assert(r1(false) == lit); assert(r2("ab") == "ab!"); assert(r3("long enough") == "long enough"); assert(same(r3("")))
        assert(same(r4("z"))); var v: Vec[str] = Vec.new(); let q = r5(mut v); assert(same(q)); assert(same(v[0]))
        let own = mk(8); let z = r6(own); assert(same(z)); assert(same(own)); assert(same(r6(""))); assert(same(r7())); let w = r8(own); assert(str.len(w) == 65); assert(same(own))
        r1(true); let _ = r2("x")
    }
}

fn a1() { let s = mk(8); var o: Vec[str] = Vec.new(); o.push(s); eats(take s); assert(same(o[0])) }
fn a3() -> N { let s = mk(8); let n = N { s: s }; n }
fn a4() -> (str, i64) { let s = mk(8); (s, 1) }
fn a5() -> Vec[str] { let s = mk(8); [s] }
fn a6() { let s = mk(8); let n = N { s: s }; eats(s); assert(same(n.s)) }
fn a7() { let s = mk(8); let t = s; eats(take s); assert(same(t)) }
fn a8() -> N { var s = mk(8); let n = N { s: s }; s = "x"; n }

test "a string that something else has is not freed by a function that takes it" {
    a1(); assert(same(a3().s)); let q = a4(); assert(same(q.0)); let v = a5(); assert(same(v[0])); a6(); a7(); assert(same(a8().s))
}

fn resident_kb() -> i64 with fs.Read {
    let status = fs.read_text("/proc/self/status")
    let at = str.find(status, "VmRSS:")
    if at < 0 { return 0 }
    str.parse_i64_or(str.trim(str.slice(status, at + 6, str.find_from(status, " kB", at))), 0)
}

@noinline fn run_it(f: fn() -> i64) -> i64 { f() }

test "strings and closures do not leak" {
    var t: i64 = 0
    var base: i64 = 0
    for i in 0..9000 {
        if i == 1000 { base = resident_kb() }
        var s = mk(100)
        s = mk(101)
        s += mk(3)
        s = s + "x"
        t += str.len(s) + str.len(build(40)) + str.len(r2(mk(50)))
        let v = [i, i]
        t += run_it(|| v[0]) + run_it(move || v[1])
    }
    assert(t > 0)
    assert(resident_kb() - base < 6000)
}
