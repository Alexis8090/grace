// Compiled with `--target wasm32` by tests/wasm_target_tests.grace, which calls
// the exports from Node (tests/wasm_target.js) and from std.wasm_sandbox.
use std.str
use std.collections.{HashMap}

static mut g_drops: i64 = 0

struct Res { id: i64 }
impl Res { pub fn __drop(mut self) { g_drops += 1 } }

struct P { x: i64, y: f64 }
enum Shape { Circle(f64), Rect(i64, i64), Named(str), Empty }

const TAB: [i64; 4] = [3, 5, 7, 11]
const RAW: Bytes = b"a\x00b\xff"

pub fn sum_vec(n: i64) -> i64 {
    var v = Vec[i64].new()
    for i in 0..n { v.push(i) }
    var s = 0
    for x in v { s += x }
    s
}
pub fn floats(n: i64) -> f64 {
    var v = Vec[f64].new()
    for i in 0..n { v.push(i as f64 * 0.5) }
    var s = 0.0
    for x in v { s += x }
    s
}
pub fn structs(n: i64) -> f64 {
    var v = Vec[P].new()
    for i in 0..n { v.push(P { x: i, y: 0.25 }) }
    var s = 0.0
    for p in v { s += p.x as f64 + p.y }
    s
}
pub fn bytes(n: i64) -> i64 {
    var v = Vec[u8].new()
    for i in 0..n { v.push((i & 255) as u8) }
    var s = 0
    for x in v { s += x as i64 }
    s
}
pub fn nested(n: i64) -> i64 {
    var v = Vec[Vec[i64]].new()
    for i in 0..n { var r = Vec[i64].new(); for j in 0..i { r.push(j) }; v.push(take r) }
    var s = 0
    for r in v { s += r.len() }
    s
}
pub fn text(n: i64) -> i64 {
    var s = "x"
    for i in 0..n { s = s + str.from_i64(i) + "," }
    str.len(s.replace(",", "--"))
}
fn area(s: Shape) -> f64 {
    match s {
        .Circle(r) => r * r * 3.0,
        .Rect(a, b) => (a * b) as f64,
        .Named(n) => str.len(n) as f64,
        .Empty => 0.0,
    }
}
pub fn enums() -> f64 {
    area(.Circle(2.0)) + area(.Rect(3, 4)) + area(.Named("hello" + "!")) + area(.Empty)
}
fn apply(f: fn(i64) -> i64, x: i64) -> i64 { f(x) }
pub fn closures(k: i64) -> i64 {
    let add = |x: i64| -> i64 { x + k }
    apply(add, 10) + apply(|x: i64| -> i64 { x * k }, 5)
}
pub fn drops(n: i64) -> i64 {
    g_drops = 0
    {
        var v = Vec[Res].new()
        for i in 0..n { v.push(Res { id: i }) }
        let one = Res { id: -1 }
    }
    g_drops
}
pub fn consts(i: i64) -> i64 { TAB[i] * 1000 + RAW[3] + RAW.len() }
pub fn map(n: i64) -> i64 {
    var m = HashMap.new()
    for i in 0..n { m.insert(i, i * i) }
    m.get_or(n - 1, -1)
}
pub fn churn(n: i64, size: i64) -> i64 {
    var t = 0
    for i in 0..n { var b = Bytes.zeroed(size); b[size - 1] = 7; t += b[size - 1] }
    t
}
pub fn greet(name: str) -> str { "hello " + name }
pub fn half(x: f64) -> f64 { x / 2.0 }
pub fn half32(x: f32) -> f32 { x / 2.0 }
pub fn flag(x: i64) -> bool { x > 3 }
pub fn nothing(x: i64) { g_drops = x }
pub fn oob(i: i64) -> i64 { var v = Vec[i64].new(); v.push(1); v[i] }
pub fn div(a: i64, b: i64) -> i64 { a / b }
pub fn check(a: i64) -> i64 { assert a > 0, "must be positive"; a }
@export
fn hidden_name(a: i64) -> i64 { a + 1 }
fn private_fn(a: i64) -> i64 { a + 2 }
pub fn tail(n: i64) -> i64 { if n == 0 { return 1 }; become tail(n - 1) }
pub fn same[T](take x: T) -> T { x }
pub fn generic(n: i64) -> i64 { same(n) + str.len(same("abc")) }
