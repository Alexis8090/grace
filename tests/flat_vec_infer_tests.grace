//! Regression tests for flat-packed `Vec[T]` inference on unannotated `Vec.new()` /
//! `Vec.with_capacity(n)` / `Vec.zeroed(n)` when elements are structs (including generic
//! structs like `Shared[AtomicBool]`) or `bool`.

use std.str
use std.sync.{AtomicBool, Shared}

struct Pair {
    pub a: i64,
    pub b: str,
}

struct Holder {
    pub pairs: Vec[Pair],
    pub flags: Vec[Shared[AtomicBool]],
    pub bits: Vec[bool],
}

fn make_flags_inferred(take root: Shared[AtomicBool]) -> Vec[Shared[AtomicBool]] {
    var fs = Vec.new()
    fs.push(take root)
    fs.push(Shared.new(AtomicBool.new(true)))
    fs
}

fn make_pairs_from_local() -> Vec[Pair] {
    var ps = Vec.with_capacity(4)
    let p1 = Pair { a: 10, b: "ten" }
    let p2 = Pair { a: 20, b: "twenty" }
    ps.push(p1)
    ps.push(p2)
    ps
}

fn make_holder_empty() -> Holder {
    Holder {
        pairs: Vec.with_capacity(4),
        flags: Vec.new(),
        bits: Vec.zeroed(3),
    }
}

test "unannotated Vec.new infers flat struct and Shared[T] element representation" {
    let root = Shared.new(AtomicBool.new(false))
    let flags = make_flags_inferred(root.clone())
    assert(flags.len() == 2)
    assert(!flags[0].get().load_acquire())
    assert(flags[1].get().load_acquire())
    root.get().store_release(true)
    assert(flags[0].get().load_acquire())
    assert(root.strong_count() == 2)

    let pairs = make_pairs_from_local()
    assert(pairs.len() == 2)
    assert(pairs[0].a == 10 && str.eq(pairs[0].b, "ten"))
    assert(pairs[1].a == 20 && str.eq(pairs[1].b, "twenty"))

    var bs = Vec.new()
    bs.push(true)
    bs.push(false)
    bs.push(true)
    assert(bs.len() == 3 && bs[0] && !bs[1] && bs[2])

    var h = make_holder_empty()
    h.pairs.push(Pair { a: 7, b: "seven" })
    h.flags.push(root.clone())
    assert(h.pairs.len() == 1 && h.pairs[0].a == 7)
    assert(h.flags.len() == 1 && h.flags[0].get().load_acquire())
    assert(h.bits.len() == 3 && !h.bits[0] && !h.bits[1] && !h.bits[2])
}
