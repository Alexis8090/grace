// tests/systems_core_tests.grace — Comprehensive verification of Grace's Zero-Ceiling Systems Core:
// - Real C-ABI & @packed struct layouts, narrow fields, sizeof/alignof
// - Contiguous unboxed Vec[T] for narrow ints, floats, and packed structs
// - Portable hardware SIMD (u8x16, u8x32, i32x4, i32x8, i64x4, f64x4 + hardware masks)
// - DBM bounds-check elision on SIMD loads/stores & wide Bytes codecs
// - Inline hardware bit-ops (std.bits), branch/prefetch hints (std.hint), and @inline/@cold/@hot
// - Zero-copy Bytes slices & inline str indexing

use std.str
use std.bits
use std.hint
use std.math
use std.simd.{u8x16, u8x32, m8x32, i32x4, i32x8, i64x4, f32x4, f32x8, f64x4}

struct CfgNode {
    key_meta: u32,
    parent_meta: u32,
    payload: u64,
}

@packed
struct Tight9 {
    tag: u8,
    val: u64,
}

struct Padded16 {
    tag: u8,
    val: u64,
}

struct NarrowMix {
    a: u8,
    b: i8,
    c: u16,
    d: i16,
    e: u32,
    f: i32,
    g: f32,
    ok: bool,
}

const CFG_NODE_SIZE: i64 = sizeof(CfgNode)
const TIGHT9_SIZE: i64 = sizeof(Tight9)
const TIGHT9_ALIGN: i64 = alignof(Tight9)
const PADDED16_SIZE: i64 = sizeof(Padded16)
const U8X32_SIZE: i64 = sizeof(u8x32)

@inline
fn fast_add_u32(a: i64, b: i64) -> i64 {
    (a + b) & 0xFFFFFFFF
}

@cold
fn cold_error_path(code: i64) -> i64 {
    code * -1
}

@hot
fn hot_find_eol_simd(buf: Bytes, start: i64) -> i64
    requires start >= 0
{
    let n = buf.len()
    let v_lf = u8x32.splat(10)
    let v_cr = u8x32.splat(13)
    var i = start
    while i + 32 <= n {
        let chunk = u8x32.load(buf, i)
        let hit = chunk.eq(v_lf) | chunk.eq(v_cr)
        if hint.unlikely(hit.any()) {
            return i + hit.first_set()
        }
        i += 32
    }
    while i < n {
        let b = buf[i]
        if b == 10 || b == 13 { return i }
        i += 1
    }
    n
}

@inline
fn simd_xor_pair(a: u8x32, b: u8x32) -> u8x32 {
    a ^ b
}

fn fill_nodes(mut nodes: Vec[CfgNode], count: i64) {
    nodes.reserve(count)
    var i: i64 = 0
    while i < count {
        nodes.push(CfgNode {
            key_meta: (i * 3) + 1,
            parent_meta: i,
            payload: i * 1000 + 7,
        })
        i += 1
    }
}

fn make_u32_vec(n: i64) -> Vec[u32] {
    var out = Vec[u32].with_capacity(n)
    var i: i64 = 0
    while i < n {
        out.push(i * 10 + 3)
        i += 1
    }
    out
}

test "C-ABI & @packed struct layout, narrow fields, sizeof and alignof" {
    assert(CFG_NODE_SIZE == 16, "CfgNode must be 16 bytes")
    assert(sizeof(CfgNode) == 16, "sizeof(CfgNode) == 16")
    assert(alignof(CfgNode) == 8, "alignof(CfgNode) == 8")
    assert(TIGHT9_SIZE == 9, "@packed Tight9 must be 9 bytes")
    assert(TIGHT9_ALIGN == 1, "@packed Tight9 align must be 1")
    assert(PADDED16_SIZE == 16, "naturally aligned Padded16 must be 16 bytes")
    assert(alignof(Padded16) == 8, "alignof(Padded16) == 8")
    assert(U8X32_SIZE == 32, "sizeof(u8x32) == 32")
    assert(sizeof(u8) == 1 && sizeof(u16) == 2 && sizeof(u32) == 4 && sizeof(u64) == 8, "primitive sizes")

    var t = Tight9 { tag: 255, val: 0x1122334455667788 }
    assert(t.tag == 255, "Tight9.tag")
    assert(t.val == 0x1122334455667788, "Tight9.val")
    t.tag = 42
    t.val += 1
    assert(t.tag == 42 && t.val == 0x1122334455667789, "Tight9 mutate")

    var m = NarrowMix {
        a: 250,
        b: -120,
        c: 65000,
        d: -32000,
        e: 3000000000,
        f: -2000000000,
        g: 3.5,
        ok: true,
    }
    assert(m.a == 250, "u8 unsigned load")
    assert(m.b == -120, "i8 signed load")
    assert(m.c == 65000, "u16 unsigned load")
    assert(m.d == -32000, "i16 signed load")
    assert(m.e == 3000000000, "u32 unsigned load")
    assert(m.f == -2000000000, "i32 signed load")
    assert(m.g > 3.49 && m.g < 3.51, "f32 load")
    assert(m.ok, "bool load")
    m.b += 20
    m.f += 500000000
    m.g += 1.25
    m.ok = false
    assert(m.b == -100, "i8 compound +=")
    assert(m.f == -1500000000, "i32 compound +=")
    assert(m.g > 4.74 && m.g < 4.76, "f32 compound +=")
    assert(!m.ok, "bool store")
}

test "unboxed contiguous Vec[T] for narrow integers, floats, and packed structs" {
    var vu32 = make_u32_vec(128)
    assert(vu32.len() == 128, "Vec[u32] len")
    assert(vu32[0] == 3 && vu32[127] == 1273, "Vec[u32] values")
    vu32[10] = 3500000000
    assert(vu32[10] == 3500000000, "Vec[u32] unsigned > 2^31")
    vu32[10] += 5
    assert(vu32[10] == 3500000005, "Vec[u32] compound +=")

    var vi32 = Vec[i32].zeroed(8)
    vi32[0] = -42
    vi32[1] = 100
    assert(vi32[0] == -42 && vi32[1] == 100 && vi32[7] == 0, "Vec[i32] signed + zeroed")

    var vf32 = Vec[f32].with_capacity(4)
    vf32.push(1.5)
    vf32.push(2.25)
    vf32[1] += 0.75
    assert(vf32[0] > 1.49 && vf32[0] < 1.51, "Vec[f32][0]")
    assert(vf32[1] > 2.99 && vf32[1] < 3.01, "Vec[f32][1]")

    // Flat 16-byte CfgNode array: direct in-place field access & mutation!
    var nodes = Vec[CfgNode].with_capacity(64)
    fill_nodes(mut nodes, 1000)
    assert(nodes.len() == 1000, "Vec[CfgNode] len")
    assert(nodes[0].key_meta == 1 && nodes[0].payload == 7, "nodes[0]")
    assert(nodes[999].key_meta == 2998 && nodes[999].parent_meta == 999 && nodes[999].payload == 999007, "nodes[999]")

    // Direct in-place mutation of fields inside the flat buffer
    nodes[500].parent_meta |= 0x80000000
    nodes[500].payload += 100
    assert(nodes[500].parent_meta == (500 | 0x80000000), "in-place |= on Vec[CfgNode] field")
    assert(nodes[500].payload == 500107, "in-place += on Vec[CfgNode] field")

    // Zero-initialized slot allocation returning index
    let zidx = nodes.push_zeroed()
    assert(zidx == 1000, "push_zeroed returns new index")
    assert(nodes[zidx].key_meta == 0 && nodes[zidx].payload == 0, "zeroed slot")
    nodes[zidx].key_meta = 777
    nodes[zidx].payload = 888
    assert(nodes[1000].key_meta == 777 && nodes[1000].payload == 888, "mutate zeroed slot")

    // Iteration over flat Vec[CfgNode]
    var sum: i64 = 0
    for nd in nodes {
        sum += nd.key_meta
    }
    assert(sum > 1000000, "for nd in Vec[CfgNode]")
}

test "portable hardware SIMD u8x16, u8x32, i32x4, i32x8, i64x4, f64x4 + DBM elision" {
    var buf = Bytes.with_capacity(128)
    var i: i64 = 0
    while i < 70 {
        buf.push(65) // 'A'
        i += 1
    }
    buf.push(10) // '\n' at index 70
    while i < 100 {
        buf.push(66) // 'B'
        i += 1
    }

    let eol = hot_find_eol_simd(buf, 0)
    assert(eol == 70, "u8x32 SIMD find_eol exact index")
    let eol2 = hot_find_eol_simd(buf, 71)
    assert(eol2 == buf.len(), "u8x32 SIMD find_eol fallback to len")

    // SIMD arithmetic, comparisons, masks, bitmask, select, reductions, and function passing
    let a = u8x32.splat(10)
    let b = u8x32.splat(25)
    let c = a + b
    assert(c.lane(0) == 35 && c.lane(31) == 35, "u8x32 add + lane")
    assert(c.reduce_add() == 35 * 32, "u8x32 reduce_add without 8-bit overflow")
    let xored = simd_xor_pair(a, b)
    assert(xored.lane(5) == (10 ^ 25), "pass/return u8x32 across fn")

    let d = a.with_lane(7, 200).with_lane(29, 200)
    let m = d.eq(u8x32.splat(200))
    assert(m.any() && !m.all() && !m.none(), "m8x32 any/all/none")
    assert(m.count_ones() == 2, "m8x32 count_ones")
    assert(m.first_set() == 7, "m8x32 first_set")
    assert(m.bitmask() == ((1 << 7) | (1 << 29)), "m8x32 bitmask exact")
    let sel = m.select(u8x32.splat(99), u8x32.splat(1))
    assert(sel.lane(7) == 99 && sel.lane(29) == 99 && sel.lane(0) == 1, "m8x32 select")

    // Saturating add/sub + store
    let sat = u8x32.splat(250).sat_add(u8x32.splat(20))
    assert(sat.lane(0) == 255, "u8x32 sat_add clamps to 255")
    var out = Bytes.zeroed(64)
    let nout = out.len()
    var off: i64 = 0
    while off + 32 <= nout {
        sat.store(mut out, off)
        off += 32
    }
    assert(out[0] == 255 && out[63] == 255, "u8x32 store")

    // 128-bit u8x16
    let v16 = u8x16.load(out, 0)
    assert(v16.reduce_min() == 255 && v16.reduce_max() == 255, "u8x16 load & min/max")

    // i32x8 + Vec[i32] load_vec / store_vec
    var vi = Vec[i32].zeroed(16)
    var k: i64 = 0
    while k < 16 { vi[k] = k + 1; k += 1 }
    let w0 = i32x8.load_vec(vi, 0)
    let w1 = i32x8.load_vec(vi, 8)
    let wsum = w0 + w1
    assert(wsum.reduce_add() == 136, "i32x8 load_vec + add + reduce_add")
    wsum.store_vec(mut vi, 0)
    assert(vi[0] == 10 && vi[7] == 24, "i32x8 store_vec")

    // i64x4 & f64x4
    let l4 = i64x4.splat(100).with_lane(2, 500)
    assert(l4.reduce_add() == 800 && l4.reduce_max() == 500 && l4.reduce_min() == 100, "i64x4 ops")
    let f4 = f64x4.splat(2.5) * f64x4.splat(4.0)
    assert(f4.reduce_add() > 39.99 && f4.reduce_add() < 40.01, "f64x4 mul + reduce_add")
}

test "inline hardware bit-ops, std.hint, inline Bytes wide codecs, and zero-copy slices" {
    assert(bits.ctz(1 << 19) == 19, "bits.ctz")
    assert(bits.clz(1 << 60) == 3, "bits.clz")
    assert(bits.popcnt(0xF0F0F0F0) == 16, "bits.popcnt")
    assert(bits.blsr(0b10110) == 0b10100, "bits.blsr")
    assert(bits.blsi(0b10110) == 0b00010, "bits.blsi")
    assert(bits.bswap16(0x1234) == 0x3412, "bits.bswap16")
    assert(bits.bswap32(0x12345678) == 0x78563412, "bits.bswap32")
    assert(fast_add_u32(10, 20) == 30, "@inline fn")
    assert(cold_error_path(7) == -7, "@cold fn")

    var bb = Bytes.from_str("port = 8080\nhost = \"localhost\"\n")
    hint.prefetch_read(bb, 0)
    assert(hint.black_box(42) == 42, "hint.black_box")
    assert(bb.slice_eq_str(0, 4, "port"), "zero-copy slice_eq_str")
    assert(bb.slice_parse_i64(7, 4) == 8080, "zero-copy slice_parse_i64")
    assert(str.eq(bb.slice_str(20, 9), "localhost"), "slice_str")
    assert(bb.slice_hash(0, 4) != 0 && bb.slice_hash(0, 4) == bb.slice_hash(0, 4), "slice_hash deterministic")

    // Inline wide unaligned loads/stores with DBM elision
    var rw = Bytes.zeroed(32)
    let nrw = rw.len()
    var p: i64 = 0
    while p + 8 <= nrw {
        rw.write_u64_le(p, 0x0807060504030201 + p)
        p += 8
    }
    assert(rw.read_u64_le(0) == 0x0807060504030201, "inline read_u64_le")
    assert(rw.read_u32_le(0) == 0x04030201, "inline read_u32_le")
    assert(rw.read_u16_le(0) == 0x0201, "inline read_u16_le")
    assert(rw.read_u32_be(0) == 0x01020304, "inline read_u32_be")

    // Inline str[i] and for b in s
    let s = "GraceSIMD"
    assert(s[0] == 71 && s[8] == 68, "inline str[i]")
    var ssum: i64 = 0
    for ch in s { ssum += ch }
    assert(ssum == 71 + 114 + 97 + 99 + 101 + 83 + 73 + 77 + 68, "inline for ch in s")
}

test "f32x8 FMA/sqrt/abs, i32x8 widening loads, u8x16/u8x32 dot_i8 & Bytes float codecs" {
    var va = Vec[f32].zeroed(16)
    var vb = Vec[f32].zeroed(16)
    var i: i64 = 0
    while i < 16 {
        va[i] = (i as f64) - 7.5
        vb[i] = 2.0
        i += 1
    }
    hint.prefetch_vec_f32(va, 0)
    let f0 = f32x8.load_vec(va, 0)
    let f1 = f32x8.load_vec(vb, 0)
    let fma_v = f0.fma(f1, f32x8.splat(1.0))
    assert(math.fabs(fma_v.lane(0) - (-7.5 * 2.0 + 1.0)) < 1.0e-5, "f32x8.fma")
    let abs_v = f0.abs()
    assert(math.fabs(abs_v.lane(0) - 7.5) < 1.0e-5, "f32x8.abs")
    let sq_v = f32x8.splat(9.0).sqrt()
    assert(math.fabs(sq_v.lane(3) - 3.0) < 1.0e-5, "f32x8.sqrt")
    let i8v = f32x8.splat(4.0).to_i32x8()
    assert(i8v.reduce_add() == 32, "f32x8.to_i32x8")

    // i32x8.load_i8 / load_u8 -> to_f32x8
    var sb = Bytes.zeroed(32)
    i = 0
    while i < 32 {
        let sv = (i % 15) - 7
        sb[i] = sv & 0xFF
        i += 1
    }
    let w_i8 = i32x8.load_i8(sb, 0)
    assert(w_i8.lane(0) == -7 && w_i8.lane(7) == 0, "i32x8.load_i8 sign-extension")
    let wf = w_i8.to_f32x8()
    assert(math.fabs(wf.lane(0) + 7.0) < 1.0e-5, "i32x8.to_f32x8")

    // u8x16.concat + u8x32.dot_i8 (vpmaddwd / sdot)
    let lo16 = u8x16.load(sb, 0)
    let hi16 = u8x16.load(sb, 16)
    let joined = lo16.concat(hi16)
    let direct = u8x32.load(sb, 0)
    let d_join = joined.dot_i8(direct)
    var ref_d: i64 = 0
    i = 0
    while i < 32 {
        let sv = (i % 15) - 7
        ref_d += sv * sv
        i += 1
    }
    assert(d_join == ref_d, "u8x16.concat + u8x32.dot_i8 exact match")
    assert(lo16.dot_i8(lo16) + hi16.dot_i8(hi16) == ref_d, "u8x16.dot_i8 exact match")

    // Inline Bytes float codecs (read_f32_le, write_f32_le, read_f64_le, write_f64_le)
    var fb = Bytes.zeroed(16)
    fb.write_f32_le(0, -3.25)
    fb.write_f64_le(8, 123456.7890123)
    assert(math.fabs(fb.read_f32_le(0) + 3.25) < 1.0e-6, "Bytes write/read_f32_le")
    assert(math.fabs(fb.read_f64_le(8) - 123456.7890123) < 1.0e-12, "Bytes write/read_f64_le")
}
