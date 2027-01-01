// `Option[str]` owns its text when a function builds it: every way of taking one
// apart frees the text once, and never while something still refers to it.
use std.str
use std.fs
use std.bytes
use std.prelude.{Option}
use std.collections.{Map}

const TEXT: str = "abcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefgh"

struct Box1 { name: str }
struct Cfg { name: Option[str] }
impl Cfg { fn set(mut self, take n: Option[str]) { self.name = n } }

fn mk(n: i64) -> str { str.repeat("abcdefgh", n) }

// Reuses whatever was freed, so a stale reference reads other text.
fn churn() {
    for i in 0..50 {
        let z = str.repeat("ZZZZZZZZ", 8)
        assert(str.len(z) == 64)
    }
}

fn opt(n: i64) -> Option[str] {
    if n == 0 { return Option[str].None }
    Option[str].Some(mk(n))
}

// A literal and a local, returned from one function
fn mixed(n: i64) -> Option[str] {
    let s = mk(n)
    if n == 1 { return Option[str].Some("literal") }
    Option[str].Some(s)
}

fn forward(n: i64) -> Option[str] { mixed(n) }
fn by_default(n: i64) -> str { opt(n) ?? "none" }
fn by_match(n: i64) -> str {
    match opt(n) { Option.Some(s) => s, Option.None => "none" }
}
fn by_let_else(n: i64) -> str {
    let .Some(s) = opt(n) else { return "none" }
    s
}
fn size(o: Option[str]) -> i64 {
    match o { Option.Some(s) => str.len(s), Option.None => 0 }
}
fn eat(take o: Option[str]) -> i64 { str.len(o ?? "") }
fn keep_text(take s: str) -> str { s }
fn find(want: i64) -> str {
    for j in 0..5 {
        match opt(8) { Option.Some(s) => { if j == want { return s } }, Option.None => {} }
    }
    "none"
}

struct Feed { left: i64 }
impl Feed {
    pub fn next(mut self) -> Option[str] {
        if self.left == 0 { return Option[str].None }
        self.left -= 1
        Option[str].Some(mk(8))
    }
}

fn same(s: str) -> bool {
    churn()
    str.eq(s, TEXT)
}

test "text taken out of an option stays valid" {
    assert(same(by_default(8)) && str.eq(by_default(0), "none"))
    assert(same(by_match(8)) && str.eq(by_match(0), "none"))
    assert(same(by_let_else(8)) && str.eq(by_let_else(0), "none"))
    assert(same(forward(8) ?? "") && str.eq(forward(1) ?? "", "literal"))
    assert(same(find(2)) && str.eq(find(9), "none"))
    let a = opt(8).unwrap()
    assert(same(a))
    let b = opt(8).unwrap_or("x")
    assert(same(b))
    let c = opt(0).unwrap_or(mk(8))
    assert(same(c))
    let d = opt(0) ?? (opt(8) ?? "x")
    assert(same(d))
}

test "an option that is read stays usable" {
    let o = opt(8)
    for i in 0..3 {
        let s = o ?? "none"
        assert(same(s))
        match o { Option.Some(x) => { assert(same(x)) }, Option.None => { assert(false) } }
    }
    let first = match o { Option.Some(s) => s, Option.None => "" }
    assert(size(o) == 64 && o.is_some() && same(first) && same(o ?? ""))
}

test "text kept from a match, condition or loop outlives the option" {
    var kept = ""
    match opt(8) { Option.Some(s) => { kept = s }, Option.None => {} }
    assert(same(kept))
    let w = match opt(8) { Option.Some(s) => Box1 { name: s }, Option.None => Box1 { name: "" } }
    assert(same(w.name))
    kept = ""
    if opt(8) is .Some(k) { kept = k }
    assert(same(kept))
    kept = ""
    var feed = Feed { left: 3 }
    for s in feed { assert(same(s)); kept = s }
    assert(same(kept))
    let copied = match opt(8) { Option.Some(s) => { let t = s
        t }, Option.None => "" }
    assert(same(copied))
    let pair = match opt(8) { Option.Some(s) => (s, 1), Option.None => ("", 0) }
    let (text, _) = pair
    assert(same(text))
}

test "conditions free what they test" {
    if opt(8) is .Some(a) && opt(8) is .Some(b) && str.eq(a, b) { assert(same(a) && same(b)) } else { assert(false) }
    if str.len("x") == 2 && opt(8) is .Some(z) { assert(str.len(z) == 0) }
    var f = Feed { left: 3 }
    var n: i64 = 0
    while f.next() is .Some(s) {
        n += 1
        if n == 1 { continue }
        assert(same(s))
        if n == 2 { break }
    }
    assert(n == 2)
}

test "options moved into parameters, fields, maps and function values" {
    let o = opt(8)
    assert(eat(take o) == 64 && eat(opt(0)) == 0 && eat(Option[str].Some("lit")) == 3)
    var c = Cfg { name: Option[str].None }
    c.set(opt(8))
    let from_field = c.name ?? ""
    assert(same(from_field) && same(c.name ?? ""))
    var m = Map[str, str].new()
    m.insert("k", mk(8))
    let got = m.get("k") ?? ""
    let gone = m.remove("k") ?? ""
    assert(same(got) && same(gone))
    // Callers of a function value do not know that it takes its argument
    let lit = Option[str].Some("literal")
    let f = eat
    assert(f(lit) == 7 && str.eq(lit ?? "", "literal"))
    let g = keep_text
    let owned = mk(8)
    let back = g(owned)
    assert(same(back) && same(owned) && str.eq(g("literal"), "literal"))
}

fn resident_kb() -> i64 with fs.Read {
    let status = fs.read_text("/proc/self/status")
    let at = str.find(status, "VmRSS:")
    if at < 0 { return 0 }
    str.parse_i64_or(str.trim(str.slice(status, at + 6, str.find_from(status, " kB", at))), 0)
}

test "options do not leak" {
    let b = Bytes.from_str(mk(128))
    var m = Map[str, str].new()
    m.insert("k", mk(128))
    var t: i64 = 0
    var base: i64 = 0
    // Each round leaked about 20 KB before
    for i in 0..6000 {
        if i == 1000 { base = resident_kb() }
        match bytes.to_str_checked(b) { Option.Some(s) => { t += str.len(s) }, Option.None => {} }
        match opt(128) { Option.Some(_) => { t += 1 }, Option.None => {} }
        let o = opt(128)
        t += size(o) + size(opt(128)) + eat(opt(128))
        let v = match o { Option.Some(s) => s, Option.None => "" }
        t += str.len(v) + str.len(opt(128) ?? "none") + str.len(by_match(128)) + str.len(by_default(128))
        if opt(128) is .Some(s) && str.len(s) > 5000 { t += 1 }
        if opt(128).is_some() { t += 1 }
        let .Some(e) = forward(128) else { return }
        t += str.len(e)
        let u = opt(128).unwrap()
        let d = opt(0).unwrap_or(mk(128))
        t += str.len(u) + str.len(d) + str.len(m.get("k") ?? "")
        var feed = Feed { left: 2 }
        for s in feed { t += str.len(s) }
        let _ = opt(128)
        opt(128)
    }
    assert(t > 0)
    assert(resident_kb() - base < 8000)
}
