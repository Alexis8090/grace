// Run by `tests/clone_tests.grace`: clones of every kind of value in loops. What a clone owns is freed with it, so
// the process stays as large as it is. Only Linux can tell; elsewhere the loops just run.
use std.fs
use std.str
use std.prelude.{Option}
use std.collections.{Map, IndexMap, Dict, HashMap, StrMap, Deque, BinaryHeap, HashSet, Set}

struct D { id: i64, v: Vec[i64] }
impl D {
    fn __drop(mut self) { }
    fn clone(self) -> D { D { id: self.id, v: self.v.clone() } }
}
@derive(Clone)
struct S { a: i64, v: Vec[i64], d: D, o: Option[Vec[i64]], b: Bytes, vv: Vec[Vec[i64]] }
@derive(Clone)
enum F { A, B(Vec[i64]), C(D, i64) }
struct P { name: str, n: i64 }

fn mk(i: i64) -> D { D { id: i, v: [1, 2, 3] } }
fn big() -> Vec[i64] { var v: Vec[i64] = []; for i in 0..1000 { v.push(i) }; v }
fn mks() -> S { S { a: 1, v: big(), d: mk(1), o: Option.Some(big()), b: Bytes.zeroed(1000), vv: [big(), big()] } }

fn resident_kb() -> i64 with fs.Read {
    if !fs.exists("/proc/self/status") { return 0 }
    for line in str.lines(fs.read_text("/proc/self/status")) {
        if str.starts_with(line, "VmRSS:") { return str.parse_i64_or(str.trim(str.slice(line, 6, str.len(line) - 3)), 0) }
    }
    0
}

fn clones(n: i64) -> i64 {
    var t = 0
    let ints = big()
    let ds: Vec[D] = [mk(1), mk(2), mk(3)]
    let ss: Vec[S] = [mks()]
    let one = mks()
    let fs: Vec[F] = [F.B([1, 2]), F.C(mk(1), 4), F.A]
    let f = F.C(mk(1), 4)
    let ps: Vec[P] = [P { name: "text" + str.from_i64(n), n: 1 }]
    let text: Vec[str] = ["text" + str.from_i64(n), "x"]
    let nested: Vec[Vec[D]] = [[mk(1)], [mk(2)]]
    let opts: Vec[Option[i64]] = [Option.Some(1)]
    let optd: Vec[Option[D]] = [Option.Some(mk(1)), Option.None]
    var m: Map[str, D] = Map.new()
    m.insert("a", mk(3))
    var im: IndexMap[str, str] = IndexMap.new()
    im.insert("a", "q")
    var set: Set[str] = Set.new()
    let _ = set.insert("a")
    var dict = Dict.new()
    dict.set("a", "q")
    var sm = StrMap.new()
    sm.insert("a", 1)
    var hm = HashMap.new()
    hm.insert(1, 1)
    var hs = HashSet.new()
    let _ = hs.insert(1)
    var dq = Deque.new()
    dq.push_back(1)
    var heap = BinaryHeap.new()
    heap.push(1)
    var sv = StrVec.new()
    sv.push("a")
    var sb = StringBuilder.new()
    sb.push_str("abc")
    let s = "text" + str.from_i64(n)
    var again = ds.clone()
    for i in 0..n {
        t += ints.clone()[5] + ds.clone()[2].id + ss.clone()[0].v[3] + fs.clone().len()
        let c = one.clone()
        t += c.v[3]
        if f.clone() is .C(d, k) { t += k }
        t += ps.clone()[0].n + text.clone().len() + nested.clone()[1][0].id + opts.clone().len() + optd.clone().len()
        t += m.clone().len() + im.clone().len() + set.clone().len() + dict.clone().len() + sm.clone().len()
        t += hm.clone().len() + hs.clone().len() + dq.clone().len() + heap.clone().len()
        t += sv.clone().len() + sb.clone().len() + s.clone().len() + one.b.clone().len()
        again = again.clone()
    }
    t
}

fn main() with fs.Read {
    let _ = clones(100)
    let before = resident_kb()
    assert clones(100000) > 0
    let grew = resident_kb() - before
    assert(grew < 2048, "cloning in a loop took ${grew} KB")
}
