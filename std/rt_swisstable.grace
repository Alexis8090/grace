//! Native hashing, SwissTable maps and sets, and open-addressed dictionaries.
//!
//! - WyHash (`__cpu.mul_u128_hi` 128-bit multiply-xor avalanche)
//! - Hardware Castagnoli CRC-32C (`__cpu.crc32_u64` / `__cpu.crc32_u8`)
//! - Keyed SipHash-1-3 (`__cpu.rotl`) for HashDoS-resistant `SecureMap`
//! - 64-bit FNV-1a
//! - 16-Way SwissTable with exact zero-borrow 16-byte SWAR parallel tag probe,
//!   Lemire 128-bit fastrange, 7/8 load factor, single-allocation `ctrl + entries`,
//!   and 16-byte mirror tail
//! - Complete iteration support: `grace_map_keys`, `grace_map_values`,
//!   `grace_set_values`, `grace_strmap_keys`, `grace_dict_keys`
//!
//! Exact ABI Memory Layouts:
//! - `GraceMap` / `SecureMap` (64B):
//!     `ctrl(+0), entries(+8), cap(+16), len(+24), growth_left(+32), k0(+40), k1(+48), secure(+56)`
//!     `GraceMapEntry` (16B): `key(+0), val(+8)`
//! - `GraceSet` (40B):
//!     `ctrl(+0), keys(+8), cap(+16), len(+24), growth_left(+32)`
//! - `GraceStrMap` (40B):
//!     `ctrl(+0), entries(+8), cap(+16), len(+24), growth_left(+32)`
//!     `GraceStrEntry` (24B): `key(+0), val(+8), klen(+16)`
//! - `GraceDict` (32B):
//!     `slots(+0), len(+8), cap(+16), used_or_tomb(+24)`
//!     `GraceDictSlot` (32B): `k(+0), v(+8), hash(+16), state(+24)`

use std.rt_alloc.*
use std.rt_arch.{rt_crc32c_has_vpclmul, rt_crc32c_vpclmul}
use std.rt_common.*
use std.rt_os.{os_getrandom}
use std.rt_str.*
use std.simd.{u8x16}

// ===========================================================================
// 1. Constants & Low-Level Bit Helpers
// ===========================================================================

const WY_S0: i64             = 0xa0761d6478bd642f
const WY_S1: i64             = 0xe7037ed1a0b428db
const WY_S2: i64             = 0x8ebc6af09c88c6e3
const WY_S3: i64             = 0x589965cc75374cc3

const SIP_V0_INIT: i64       = 0x736f6d6570736575
const SIP_V1_INIT: i64       = 0x646f72616e646f6d
const SIP_V2_INIT: i64       = 0x6c7967656e657261
const SIP_V3_INIT: i64       = 0x7465646279746573

const FNV1A_OFFSET: i64      = 0xcbf29ce484222325
const FNV1A_PRIME: i64       = 0x00000100000001b3

const SPLITMIX_INC: i64      = 0x9E3779B97F4A7C15
const SPLITMIX_MUL1: i64     = 0xBF58476D1CE4E5B9

const SWISS_EMPTY: i64       = 0x80
const SWISS_DELETED: i64     = 0xFE
const SWISS_GROUP: i64       = 16

const SWAR_MOVEMASK_MUL: i64 = 0x0102040810204080

@inline
fn rt_vec_new_empty() -> i64 {
    grace_calloc(1, 24)
}

// ===========================================================================
// 2. Fast Hashing: WyHash, Hardware CRC-32C, SipHash-1-3, FNV-1a
// ===========================================================================

@inline
fn rt_wymum(a: i64, b: i64) -> i64 {
    let lo = a * b
    let hi = __cpu.mul_u128_hi(a, b)
    lo ^ hi
}

@inline
fn rt_read4_le(p: i64) -> i64 {
    __mem.load_u32(p) & 0xFFFFFFFF
}

/// Core 64-bit WyHash over raw memory range `ptr[0..len)` with `seed0`.
/// Uses hardware `__cpu.mul_u128_hi`.
pub fn rt_wyhash_raw(ptr: i64, len: i64, seed0: i64) -> i64 {
    var seed = seed0 ^ rt_wymum(seed0 ^ WY_S0, WY_S1)
    var a: i64 = 0
    var b: i64 = 0
    if len <= 16 {
        if len >= 4 {
            let mid = (len >> 3) << 2
            a = (rt_read4_le(ptr) << 32) | rt_read4_le(ptr + mid)
            b = (rt_read4_le(ptr + len - 4) << 32) | rt_read4_le(ptr + len - 4 - mid)
        } else if len > 0 {
            a = (__mem.load_u8(ptr) << 16) |
                (__mem.load_u8(ptr + (len >> 1)) << 8) |
                __mem.load_u8(ptr + len - 1)
            b = 0
        }
    } else {
        var p = ptr
        var i = len
        if i > 48 {
            var see1 = seed
            var see2 = seed
            while i > 48 {
                seed = rt_wymum(__mem.load_i64(p) ^ WY_S1, __mem.load_i64(p + 8) ^ seed)
                see1 = rt_wymum(__mem.load_i64(p + 16) ^ WY_S2, __mem.load_i64(p + 24) ^ see1)
                see2 = rt_wymum(__mem.load_i64(p + 32) ^ WY_S3, __mem.load_i64(p + 40) ^ see2)
                p += 48
                i -= 48
            }
            seed = seed ^ see1 ^ see2
        }
        while i > 16 {
            seed = rt_wymum(__mem.load_i64(p) ^ WY_S1, __mem.load_i64(p + 8) ^ seed)
            i -= 16
            p += 16
        }
        a = __mem.load_i64(p + i - 16)
        b = __mem.load_i64(p + i - 8)
    }
    rt_wymum(WY_S1 ^ len, rt_wymum(a ^ WY_S1, b ^ seed))
}

pub fn grace_hash_wyhash_u64(v: i64, seed: i64) -> i64 {
    rt_wymum(v ^ WY_S0, seed ^ WY_S1)
}

pub fn grace_hash_wyhash_bytes(b: i64, seed: i64) -> i64 {
    if b == 0 { return rt_wyhash_raw(0, 0, seed) }
    let data = __mem.load_i64(b + 0)
    let len = __mem.load_i64(b + 8)
    if data == 0 || len <= 0 { return rt_wyhash_raw(0, 0, seed) }
    rt_wyhash_raw(data, len, seed)
}

pub fn grace_hash_wyhash_str(s: i64, seed: i64) -> i64 {
    if s == 0 { return rt_wyhash_raw(0, 0, seed) }
    let len = rt_cstr_len(s)
    rt_wyhash_raw(s, len, seed)
}

static mut g_crc32c_shift1k: i64 = 0

fn rt_crc32c_gf2_mat_vec(mat: i64, vec: i64) -> i64 {
    var sum: i64 = 0
    var v = vec & 0xFFFFFFFF
    var row: i64 = 0
    while v != 0 {
        if (v & 1) != 0 {
            sum = sum ^ __mem.load_u32(mat, row << 2)
        }
        v = v >> 1
        row += 1
    }
    sum
}

fn rt_crc32c_gf2_mat_sq(dst: i64, src: i64) {
    var i: i64 = 0
    while i < 32 {
        __mem.store_u32(dst, i << 2, rt_crc32c_gf2_mat_vec(src, __mem.load_u32(src, i << 2)))
        i += 1
    }
}

@cold
fn rt_crc32c_init_shift1k() -> i64 {
    let existing = g_crc32c_shift1k
    if existing != 0 { return existing }
    let odd = __mem.stack_alloc(128)
    let even = __mem.stack_alloc(128)
    // 1-bit reflected Castagnoli polynomial 0x82F63B78 shift operator
    __mem.store_u32(odd, 0, 0x82F63B78)
    var k: i64 = 1
    while k < 32 {
        __mem.store_u32(odd, k << 2, 1 << (k - 1))
        k += 1
    }
    // Square 13 times: 2^13 bits = 1024 zero bytes
    // (odd -> even: 2b, even -> odd: 4b, ..., 13th square lands in `even`)
    var s: i64 = 0
    while s < 6 {
        rt_crc32c_gf2_mat_sq(even, odd)
        rt_crc32c_gf2_mat_sq(odd, even)
        s += 1
    }
    rt_crc32c_gf2_mat_sq(even, odd)

    // Precompute 4 x 256 u32 byte lookup tables (4096 bytes) for O(1) 1024-byte shift
    let tbl = grace_alloc(4096)
    var b: i64 = 0
    while b < 256 {
        __mem.store_u32(tbl, b << 2, rt_crc32c_gf2_mat_vec(even, b))
        __mem.store_u32(tbl, 1024 + (b << 2), rt_crc32c_gf2_mat_vec(even, b << 8))
        __mem.store_u32(tbl, 2048 + (b << 2), rt_crc32c_gf2_mat_vec(even, b << 16))
        __mem.store_u32(tbl, 3072 + (b << 2), rt_crc32c_gf2_mat_vec(even, b << 24))
        b += 1
    }
    g_crc32c_shift1k = tbl
    tbl
}

@inline
fn rt_crc32c_shift1k(tbl: i64, c: i64) -> i64 {
    __mem.load_u32(tbl, (c & 255) << 2) ^
    __mem.load_u32(tbl, 1024 + (((c >> 8) & 255) << 2)) ^
    __mem.load_u32(tbl, 2048 + (((c >> 16) & 255) << 2)) ^
    __mem.load_u32(tbl, 3072 + (((c >> 24) & 255) << 2))
}

/// Hardware SSE4.2 / ARM64 Castagnoli CRC-32C over `ptr[0..len)`.
/// Uses 4-way parallel 1024B stripes (4096B/chunk, 4x unrolled = 128B/iter) with
/// O(1) GF(2) combine on large buffers to saturate hardware CRC32 pipes & DRAM.
@hot
fn rt_crc32c_raw(ptr: i64, len: i64) -> i64 {
    if ptr == 0 || len <= 0 { return 0 }
    var crc: i64 = 0xFFFFFFFF
    var p = ptr
    var rem = len
    if rem >= 512 && rt_crc32c_has_vpclmul() {
        crc = rt_crc32c_vpclmul(crc, p, rem)
        let done = rem & -256
        p += done
        rem -= done
    }
    if rem >= 4096 {
        var tbl = g_crc32c_shift1k
        if tbl == 0 { tbl = rt_crc32c_init_shift1k() }
        while rem >= 4096 {
            var c0 = crc
            var c1: i64 = 0
            var c2: i64 = 0
            var c3: i64 = 0
            var q = p
            let q_end = p + 1024
            while q < q_end {
                c0 = __cpu.crc32_u64(c0, __mem.load_i64(q, 0))
                c1 = __cpu.crc32_u64(c1, __mem.load_i64(q, 1024))
                c2 = __cpu.crc32_u64(c2, __mem.load_i64(q, 2048))
                c3 = __cpu.crc32_u64(c3, __mem.load_i64(q, 3072))
                c0 = __cpu.crc32_u64(c0, __mem.load_i64(q, 8))
                c1 = __cpu.crc32_u64(c1, __mem.load_i64(q, 1032))
                c2 = __cpu.crc32_u64(c2, __mem.load_i64(q, 2056))
                c3 = __cpu.crc32_u64(c3, __mem.load_i64(q, 3080))
                c0 = __cpu.crc32_u64(c0, __mem.load_i64(q, 16))
                c1 = __cpu.crc32_u64(c1, __mem.load_i64(q, 1040))
                c2 = __cpu.crc32_u64(c2, __mem.load_i64(q, 2064))
                c3 = __cpu.crc32_u64(c3, __mem.load_i64(q, 3088))
                c0 = __cpu.crc32_u64(c0, __mem.load_i64(q, 24))
                c1 = __cpu.crc32_u64(c1, __mem.load_i64(q, 1048))
                c2 = __cpu.crc32_u64(c2, __mem.load_i64(q, 2072))
                c3 = __cpu.crc32_u64(c3, __mem.load_i64(q, 3096))
                q += 32
            }
            var comb = rt_crc32c_shift1k(tbl, c0) ^ c1
            comb = rt_crc32c_shift1k(tbl, comb) ^ c2
            crc = rt_crc32c_shift1k(tbl, comb) ^ c3
            p += 4096
            rem -= 4096
        }
    }
    while rem >= 32 {
        crc = __cpu.crc32_u64(crc, __mem.load_i64(p, 0))
        crc = __cpu.crc32_u64(crc, __mem.load_i64(p, 8))
        crc = __cpu.crc32_u64(crc, __mem.load_i64(p, 16))
        crc = __cpu.crc32_u64(crc, __mem.load_i64(p, 24))
        p += 32
        rem -= 32
    }
    while rem >= 8 {
        crc = __cpu.crc32_u64(crc, __mem.load_i64(p, 0))
        p += 8
        rem -= 8
    }
    while rem > 0 {
        crc = __cpu.crc32_u8(crc, __mem.load_u8(p, 0))
        p += 1
        rem -= 1
    }
    (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF
}

pub fn grace_hash_crc32c_bytes(b: i64) -> i64 {
    if b == 0 { return 0 }
    let data = __mem.load_i64(b + 0)
    let len = __mem.load_i64(b + 8)
    if data == 0 || len <= 0 { return 0 }
    rt_crc32c_raw(data, len)
}

pub fn grace_hash_crc32c_str(s: i64) -> i64 {
    if s == 0 { return 0 }
    let len = rt_cstr_len(s)
    if len <= 0 { return 0 }
    rt_crc32c_raw(s, len)
}

@inline
fn rt_sip_round(mut v0: i64, mut v1: i64, mut v2: i64, mut v3: i64) {
    v0 = v0 + v1
    v1 = __cpu.rotl(v1, 13)
    v1 = v1 ^ v0
    v0 = __cpu.rotl(v0, 32)
    v2 = v2 + v3
    v3 = __cpu.rotl(v3, 16)
    v3 = v3 ^ v2
    v0 = v0 + v3
    v3 = __cpu.rotl(v3, 21)
    v3 = v3 ^ v0
    v2 = v2 + v1
    v1 = __cpu.rotl(v1, 17)
    v1 = v1 ^ v2
    v2 = __cpu.rotl(v2, 32)
}

fn rt_siphash13_raw(ptr: i64, len: i64, k0: i64, k1: i64) -> i64 {
    var v0 = SIP_V0_INIT ^ k0
    var v1 = SIP_V1_INIT ^ k1
    var v2 = SIP_V2_INIT ^ k0
    var v3 = SIP_V3_INIT ^ k1

    let end = len & (~7)
    var pos: i64 = 0
    while pos < end {
        let m = __mem.load_i64(ptr + pos)
        v3 = v3 ^ m
        rt_sip_round(mut v0, mut v1, mut v2, mut v3)
        v0 = v0 ^ m
        pos += 8
    }

    var b: i64 = (len & 255) << 56
    let rem = len & 7
    if rem >= 7 { b = b | (__mem.load_u8(ptr + pos + 6) << 48) }
    if rem >= 6 { b = b | (__mem.load_u8(ptr + pos + 5) << 40) }
    if rem >= 5 { b = b | (__mem.load_u8(ptr + pos + 4) << 32) }
    if rem >= 4 { b = b | (__mem.load_u8(ptr + pos + 3) << 24) }
    if rem >= 3 { b = b | (__mem.load_u8(ptr + pos + 2) << 16) }
    if rem >= 2 { b = b | (__mem.load_u8(ptr + pos + 1) << 8) }
    if rem >= 1 { b = b | __mem.load_u8(ptr + pos) }

    v3 = v3 ^ b
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    v0 = v0 ^ b

    v2 = v2 ^ 0xff
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    v0 ^ v1 ^ v2 ^ v3
}

@inline
fn rt_siphash13_u64(x: i64, k0: i64, k1: i64) -> i64 {
    var v0 = SIP_V0_INIT ^ k0
    var v1 = SIP_V1_INIT ^ k1
    var v2 = SIP_V2_INIT ^ k0
    var v3 = SIP_V3_INIT ^ k1
    v3 = v3 ^ x
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    v0 = v0 ^ x
    let b: i64 = 8 << 56
    v3 = v3 ^ b
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    v0 = v0 ^ b
    v2 = v2 ^ 0xff
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    rt_sip_round(mut v0, mut v1, mut v2, mut v3)
    v0 ^ v1 ^ v2 ^ v3
}

pub fn grace_hash_siphash13_bytes(b: i64, k0: i64, k1: i64) -> i64 {
    if b == 0 { return rt_siphash13_raw(0, 0, k0, k1) }
    let data = __mem.load_i64(b + 0)
    let len = __mem.load_i64(b + 8)
    if data == 0 || len <= 0 { return rt_siphash13_raw(0, 0, k0, k1) }
    rt_siphash13_raw(data, len, k0, k1)
}

pub fn grace_hash_fnv1a_bytes(b: i64) -> i64 {
    var h: i64 = FNV1A_OFFSET
    if b == 0 { return h }
    let data = __mem.load_i64(b + 0)
    let len = __mem.load_i64(b + 8)
    if data == 0 || len <= 0 { return h }
    var i: i64 = 0
    while i < len {
        h = (h ^ __mem.load_u8(data + i)) * FNV1A_PRIME
        i += 1
    }
    h
}

// ===========================================================================
// 3. 16-Way Parallel SwissTable Group Probing Primitives (Exact SWAR + Lemire)
// ===========================================================================

/// Compacts 8 byte-MSB indicators (bits 7,15,23,31,39,47,55,63) into an 8-bit bitmask.
@inline
fn swiss_movemask8(m80: i64) -> i64 {
    let z = (m80 >> 7) & RT_SWAR_ONES
    ((z * SWAR_MOVEMASK_MUL) >> 56) & 255
}

/// 16-byte parallel tag probe returning a 16-bit bitmask (bit `i` == 1 iff `ctrl[pos+i] == tag`).
@inline
fn swiss_match_byte16(w0: i64, w1: i64, tag: i64) -> i64 {
    let bc = (tag & 255) * RT_SWAR_ONES
    let m0 = swiss_movemask8(rt_eq_mask8(w0, bc))
    let m1 = swiss_movemask8(rt_eq_mask8(w1, bc))
    m0 | (m1 << 8)
}

/// 16-byte parallel EMPTY (`0x80`) probe.
/// Valid ctrl bytes are `0x00..0x7F` (full), `0x80` (empty), `0xFE` (deleted):
/// EMPTY iff bit 7 == 1 and bit 1 == 0.
@inline
fn swiss_match_empty16(w0: i64, w1: i64) -> i64 {
    let e0 = (w0 & ((~w0) << 6)) & RT_SWAR_HI1
    let e1 = (w1 & ((~w1) << 6)) & RT_SWAR_HI1
    swiss_movemask8(e0) | (swiss_movemask8(e1) << 8)
}

/// 16-byte parallel EMPTY-or-DELETED (`>= 0x80`) probe (bit 7 == 1).
@inline
fn swiss_match_avail16(w0: i64, w1: i64) -> i64 {
    let a0 = w0 & RT_SWAR_HI1
    let a1 = w1 & RT_SWAR_HI1
    swiss_movemask8(a0) | (swiss_movemask8(a1) << 8)
}

/// Writes `ctrl[idx] = val` and mirrors the first 16 bytes into `ctrl[cap..cap+16)`.
@inline
fn swiss_set_ctrl(ctrl: i64, cap: i64, idx: i64, val: i64) {
    __mem.store_u8(ctrl + idx, val)
    if idx < SWISS_GROUP {
        __mem.store_u8(ctrl + idx + cap, val)
    }
}

/// Lemire's 1-instruction 128-bit fastrange mapping 64-bit hash uniformly to `[0, cap)`.
@inline
fn swiss_fastrange(h: i64, cap: i64) -> i64 {
    __cpu.mul_u128_hi(h, cap)
}

@inline
fn swiss_hash_int(key: i64, secure: i64, k0: i64, k1: i64) -> i64 {
    if secure == 0 {
        var x = key
        x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
        return x ^ rt_u64_shr(x, 27)
    }
    rt_siphash13_u64(key, k0, k1)
}

// ===========================================================================
// 4. 16-Way SwissTable `GraceMap` / `SecureMap` (14 Exported Functions)
// ===========================================================================

fn rt_map_alloc_table(m: i64, cap0: i64) {
    var cap = (cap0 + 15) & (~15)
    if cap < 16 { cap = 16 }
    let ctrl_bytes = ((cap + SWISS_GROUP) + 63) & (~63)
    let total = rt_size_add(ctrl_bytes, rt_size_mul(cap, 16))
    let raw = grace_alloc(total)
    __mem.memset(raw, SWISS_EMPTY, cap + SWISS_GROUP)
    __mem.store_i64(m + 0, raw)
    __mem.store_i64(m + 8, raw + ctrl_bytes)
    __mem.store_i64(m + 16, cap)
    __mem.store_i64(m + 24, 0)
    __mem.store_i64(m + 32, (cap * 7) >> 3)
    if __mem.load_i64(m + 56) < 0 {
        __mem.store_i64(m + 56, -2)
    } else {
        __mem.store_i64(m + 56, 0)
    }
}

fn rt_map_create(cap_hint: i64, secure: i64) -> i64 {
    let m = grace_calloc(1, 64)
    __mem.store_i64(m + 56, if secure != 0 { -2 } else { 0 })
    if secure != 0 && os_getrandom(m + 40, 16) != 16 {
        grace_trap(__mem.ptr_of("random"), __mem.ptr_of("failed to seed SecureMap"))
    }
    if cap_hint > 0 {
        let need = (rt_size_mul(cap_hint, 8) / 7) + 16
        rt_map_alloc_table(m, need)
    }
    m
}

pub fn grace_map_new() -> i64 { rt_map_create(0, 0) }
pub fn grace_map_with_capacity(cap: i64) -> i64 { rt_map_create(cap, 0) }
pub fn grace_smap_new() -> i64 { rt_map_create(0, 1) }
pub fn grace_smap_with_capacity(cap: i64) -> i64 { rt_map_create(cap, 1) }

fn rt_map_rehash(m: i64, new_cap: i64) {
    let old_ctrl = __mem.load_i64(m + 0)
    let old_entries = __mem.load_i64(m + 8)
    let old_cap = __mem.load_i64(m + 16)
    let k0 = __mem.load_i64(m + 40)
    let k1 = __mem.load_i64(m + 48)
    let secure = if __mem.load_i64(m + 56) < 0 { 1 } else { 0 }

    rt_map_alloc_table(m, new_cap)
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var new_len: i64 = 0
    var gl = __mem.load_i64(m + 32)

    let v_empty = u8x16.splat(SWISS_EMPTY)
    var i: i64 = 0
    while i < old_cap {
        if (__mem.load_u8(old_ctrl + i) & 0x80) == 0 {
            let ek = __mem.load_i64(old_entries + (i << 4))
            let ev = __mem.load_i64(old_entries + (i << 4) + 8)
            let h = swiss_hash_int(ek, secure, k0, k1)
            let h2 = h & 0x7F
            var pos = swiss_fastrange(h, cap)
            while true {
                let g = __mem.load_u8x16(ctrl + pos)
                let emp = g.eq(v_empty).bitmask()
                if emp != 0 {
                    var idx = pos + __cpu.ctz(emp)
                    if idx >= cap { idx -= cap }
                    swiss_set_ctrl(ctrl, cap, idx, h2)
                    __mem.store_i64(entries + (idx << 4), ek)
                    __mem.store_i64(entries + (idx << 4) + 8, ev)
                    new_len += 1
                    gl -= 1
                    break
                }
                pos += SWISS_GROUP
                if pos >= cap { pos -= cap }
            }
        }
        i += 1
    }
    __mem.store_i64(m + 24, new_len)
    __mem.store_i64(m + 32, gl)
    if old_ctrl != 0 { grace_free(old_ctrl) }
}

fn rt_map_insert_secure(m: i64, key: i64, val: i64) {
    var gl = __mem.load_i64(m + 32)
    if gl == 0 {
        let ocap = __mem.load_i64(m + 16)
        let olen = __mem.load_i64(m + 24)
        let ncap = if ocap == 0 { 16 } else if olen * 2 < ocap { ocap } else { ocap * 2 }
        rt_map_rehash(m, ncap)
        gl = __mem.load_i64(m + 32)
    }
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let len = __mem.load_i64(m + 24)
    let h = rt_siphash13_u64(key, __mem.load_i64(m + 40), __mem.load_i64(m + 48))
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    let no_tombstones = (len + gl) == (cap - (cap >> 3))
    var first_avail: i64 = -1

    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key {
                __mem.store_i64(entries + (idx << 4) + 8, val)
                return
            }
            match_mask = match_mask & (match_mask - 1)
        }
        let emp = g.eq(v_empty).bitmask()
        if emp != 0 {
            var dst: i64 = 0
            if no_tombstones {
                dst = pos + __cpu.ctz(emp)
                if dst >= cap { dst -= cap }
                __mem.store_i64(m + 32, gl - 1)
            } else {
                if first_avail >= 0 {
                    dst = first_avail
                } else {
                    let avail = g.movemask()
                    dst = pos + __cpu.ctz(avail)
                    if dst >= cap { dst -= cap }
                }
                if __mem.load_u8(ctrl + dst) == SWISS_EMPTY {
                    __mem.store_i64(m + 32, gl - 1)
                }
            }
            swiss_set_ctrl(ctrl, cap, dst, h2)
            __mem.store_i64(entries + (dst << 4), key)
            __mem.store_i64(entries + (dst << 4) + 8, val)
            __mem.store_i64(m + 24, len + 1)
            return
        }
        if !no_tombstones && first_avail < 0 {
            let avail = g.movemask()
            if avail != 0 {
                var idx = pos + __cpu.ctz(avail)
                if idx >= cap { idx -= cap }
                first_avail = idx
            }
        }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
}

fn rt_map_insert_slow(m: i64, key: i64, val: i64) {
    if __mem.load_i64(m + 56) < 0 {
        become rt_map_insert_secure(m, key, val)
    }
    var gl = __mem.load_i64(m + 32)
    if gl == 0 {
        let ocap = __mem.load_i64(m + 16)
        let olen = __mem.load_i64(m + 24)
        let ncap = if ocap == 0 { 16 } else if olen * 2 < ocap { ocap } else { ocap * 2 }
        rt_map_rehash(m, ncap)
        gl = __mem.load_i64(m + 32)
    }
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let len = __mem.load_i64(m + 24)

    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    let max_load = cap - (cap >> 3)
    let no_tombstones = (len + gl) == max_load
    var first_avail: i64 = -1

    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key {
                __mem.store_i64(entries + (idx << 4) + 8, val)
                return
            }
            match_mask = match_mask & (match_mask - 1)
        }
        let emp = g.eq(v_empty).bitmask()
        if emp != 0 {
            var dst: i64 = 0
            var new_gl = gl
            if no_tombstones {
                dst = pos + __cpu.ctz(emp)
                if dst >= cap { dst -= cap }
                new_gl = gl - 1
                __mem.store_i64(m + 32, new_gl)
            } else {
                if first_avail >= 0 {
                    dst = first_avail
                } else {
                    let avail = g.movemask()
                    dst = pos + __cpu.ctz(avail)
                    if dst >= cap { dst -= cap }
                }
                if __mem.load_u8(ctrl + dst) == SWISS_EMPTY {
                    new_gl = gl - 1
                    __mem.store_i64(m + 32, new_gl)
                }
            }
            swiss_set_ctrl(ctrl, cap, dst, h2)
            __mem.store_i64(entries + (dst << 4), key)
            __mem.store_i64(entries + (dst << 4) + 8, val)
            let new_len = len + 1
            __mem.store_i64(m + 24, new_len)
            if (new_len + new_gl) == max_load {
                __mem.store_i64(m + 56, 0)
            }
            return
        }
        if !no_tombstones && first_avail < 0 {
            let avail = g.movemask()
            if avail != 0 {
                var idx = pos + __cpu.ctz(avail)
                if idx >= cap { idx -= cap }
                first_avail = idx
            }
        }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
}

fn rt_map_insert_probe(m: i64, key: i64, val: i64) {
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key {
                __mem.store_i64(entries + (idx << 4) + 8, val)
                return
            }
            match_mask = match_mask & (match_mask - 1)
        }
        let emp = g.movemask()
        if emp != 0 {
            var dst = pos + __cpu.ctz(emp)
            if dst >= cap { dst -= cap }
            swiss_set_ctrl(ctrl, cap, dst, h2)
            __mem.store_i64(entries + (dst << 4), key)
            __mem.store_i64(entries + (dst << 4) + 8, val)
            __mem.store_i64(m + 24, __mem.load_i64(m + 24) + 1)
            __mem.store_i64(m + 32, __mem.load_i64(m + 32) - 1)
            return
        }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
}

@hot
pub fn grace_map_insert(m: i64, key: i64, val: i64) {
    if m == 0 { return }
    if __mem.load_i64(m + 32) == 0 {
        become rt_map_insert_slow(m, key, val)
    }
    if __mem.load_i64(m + 56) != 0 {
        become rt_map_insert_slow(m, key, val)
    }
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let v_tag = u8x16.splat(h & 0x7F)
    let pos = swiss_fastrange(h, cap)
    let g = __mem.load_u8x16(__mem.load_i64(m + 0) + pos)

    if g.eq(v_tag).bitmask() != 0 {
        become rt_map_insert_probe(m, key, val)
    }
    // Invariant: flags == 0 guarantees secure == 0 and zero tombstones (0xFE),
    // so bit 7 == 1 uniquely identifies SWISS_EMPTY (0x80).
    let emp = g.movemask()
    if emp == 0 {
        become rt_map_insert_probe(m, key, val)
    }
    var dst = pos + __cpu.ctz(emp)
    if dst >= cap { dst -= cap }
    swiss_set_ctrl(__mem.load_i64(m + 0), cap, dst, v_tag.lane(0))
    let ep = __mem.load_i64(m + 8) + (dst << 4)
    __mem.store_i64(ep, key)
    __mem.store_i64(ep + 8, val)
    __mem.store_i64(m + 24, __mem.load_i64(m + 24) + 1)
    __mem.store_i64(m + 32, __mem.load_i64(m + 32) - 1)
}

fn rt_map_get_or_secure(m: i64, key: i64, default_val: i64) -> i64 {
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let h = rt_siphash13_u64(key, __mem.load_i64(m + 40), __mem.load_i64(m + 48))
    let v_tag = u8x16.splat(h & 0x7F)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key {
                return __mem.load_i64(entries + (idx << 4) + 8)
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return default_val }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    default_val
}

fn rt_map_get_or_slow(m: i64, key: i64, default_val: i64) -> i64 {
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let v_tag = u8x16.splat(h & 0x7F)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key {
                return __mem.load_i64(entries + (idx << 4) + 8)
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return default_val }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    default_val
}

@hot
pub fn grace_map_get_or(m: i64, key: i64, default_val: i64) -> i64 {
    if m == 0 { return default_val }
    if __mem.load_i64(m + 24) == 0 { return default_val }
    if __mem.load_i64(m + 56) < 0 {
        become rt_map_get_or_secure(m, key, default_val)
    }
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let v_tag = u8x16.splat(h & 0x7F)
    let pos = swiss_fastrange(h, cap)
    let g = __mem.load_u8x16(__mem.load_i64(m + 0) + pos)
    let match_mask = g.eq(v_tag).bitmask()
    if match_mask != 0 {
        var idx = pos + __cpu.ctz(match_mask)
        if idx >= cap { idx -= cap }
        let ep = __mem.load_i64(m + 8) + (idx << 4)
        if __mem.load_i64(ep) == key {
            return __mem.load_i64(ep + 8)
        }
        become rt_map_get_or_slow(m, key, default_val)
    }
    if g.eq(u8x16.splat(SWISS_EMPTY)).bitmask() != 0 { return default_val }
    become rt_map_get_or_slow(m, key, default_val)
}

fn rt_map_contains_secure(m: i64, key: i64) -> i64 {
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let h = rt_siphash13_u64(key, __mem.load_i64(m + 40), __mem.load_i64(m + 48))
    let v_tag = u8x16.splat(h & 0x7F)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key { return 1 }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

fn rt_map_contains_slow(m: i64, key: i64) -> i64 {
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let v_tag = u8x16.splat(h & 0x7F)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key { return 1 }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

@hot
pub fn grace_map_contains(m: i64, key: i64) -> i64 {
    if m == 0 { return 0 }
    if __mem.load_i64(m + 24) == 0 { return 0 }
    if __mem.load_i64(m + 56) < 0 {
        become rt_map_contains_secure(m, key)
    }
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let v_tag = u8x16.splat(h & 0x7F)
    let pos = swiss_fastrange(h, cap)
    let g = __mem.load_u8x16(__mem.load_i64(m + 0) + pos)
    let match_mask = g.eq(v_tag).bitmask()
    if match_mask != 0 {
        var idx = pos + __cpu.ctz(match_mask)
        if idx >= cap { idx -= cap }
        if __mem.load_i64(__mem.load_i64(m + 8) + (idx << 4)) == key { return 1 }
        become rt_map_contains_slow(m, key)
    }
    if g.eq(u8x16.splat(SWISS_EMPTY)).bitmask() != 0 { return 0 }
    become rt_map_contains_slow(m, key)
}

fn rt_map_remove_secure(m: i64, key: i64) -> i64 {
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let h = rt_siphash13_u64(key, __mem.load_i64(m + 40), __mem.load_i64(m + 48))
    let v_tag = u8x16.splat(h & 0x7F)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key {
                swiss_set_ctrl(ctrl, cap, idx, SWISS_DELETED)
                __mem.store_i64(m + 24, __mem.load_i64(m + 24) - 1)
                __mem.store_i64(m + 56, -1)
                return 1
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

fn rt_map_remove_slow(m: i64, key: i64) -> i64 {
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let v_tag = u8x16.splat(h & 0x7F)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(entries + (idx << 4)) == key {
                swiss_set_ctrl(ctrl, cap, idx, SWISS_DELETED)
                __mem.store_i64(m + 24, __mem.load_i64(m + 24) - 1)
                __mem.store_i64(m + 56, 2)
                return 1
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

@hot
pub fn grace_map_remove(m: i64, key: i64) -> i64 {
    if m == 0 { return 0 }
    if __mem.load_i64(m + 24) == 0 { return 0 }
    if __mem.load_i64(m + 56) < 0 {
        become rt_map_remove_secure(m, key)
    }
    let cap = __mem.load_i64(m + 16)
    var x = key
    x = (x ^ rt_u64_shr(x, 30)) * SPLITMIX_MUL1
    let h = x ^ rt_u64_shr(x, 27)
    let v_tag = u8x16.splat(h & 0x7F)
    let pos = swiss_fastrange(h, cap)
    let ctrl = __mem.load_i64(m + 0)
    let g = __mem.load_u8x16(ctrl + pos)
    let match_mask = g.eq(v_tag).bitmask()
    if match_mask != 0 {
        var idx = pos + __cpu.ctz(match_mask)
        if idx >= cap { idx -= cap }
        if __mem.load_i64(__mem.load_i64(m + 8) + (idx << 4)) == key {
            swiss_set_ctrl(ctrl, cap, idx, SWISS_DELETED)
            __mem.store_i64(m + 24, __mem.load_i64(m + 24) - 1)
            __mem.store_i64(m + 56, 2)
            return 1
        }
        become rt_map_remove_slow(m, key)
    }
    if g.eq(u8x16.splat(SWISS_EMPTY)).bitmask() != 0 { return 0 }
    become rt_map_remove_slow(m, key)
}

pub fn grace_map_len(m: i64) -> i64 {
    if m == 0 { return 0 }
    __mem.load_i64(m + 24)
}

pub fn grace_map_clear(m: i64) {
    if m == 0 { return }
    let ctrl = __mem.load_i64(m + 0)
    if ctrl == 0 { return }
    let cap = __mem.load_i64(m + 16)
    __mem.memset(ctrl, SWISS_EMPTY, cap + SWISS_GROUP)
    __mem.store_i64(m + 24, 0)
    __mem.store_i64(m + 32, (cap * 7) >> 3)
    if __mem.load_i64(m + 56) < 0 {
        __mem.store_i64(m + 56, -2)
    } else {
        __mem.store_i64(m + 56, 0)
    }
}

pub fn grace_map_sum_values(m: i64) -> i64 {
    if m == 0 { return 0 }
    let ctrl = __mem.load_i64(m + 0)
    if ctrl == 0 { return 0 }
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var s: i64 = 0
    var i: i64 = 0
    while i < cap {
        if (__mem.load_u8(ctrl + i) & 0x80) == 0 {
            s += __mem.load_i64(entries + (i << 4) + 8)
        }
        i += 1
    }
    s
}

/// Returns a newly allocated `GraceVec*` (`Vec[i64]`) containing all keys in `m`.
pub fn grace_map_keys(m: i64) -> i64 {
    if m == 0 { return rt_vec_new_empty() }
    let ctrl = __mem.load_i64(m + 0)
    let len = __mem.load_i64(m + 24)
    if ctrl == 0 || len <= 0 { return rt_vec_new_empty() }
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let v = grace_alloc(24)
    let data = grace_alloc(len << 3)
    var out_i: i64 = 0
    var i: i64 = 0
    while i < cap {
        if (__mem.load_u8(ctrl + i) & 0x80) == 0 {
            __mem.store_i64(data + (out_i << 3), __mem.load_i64(entries + (i << 4)))
            out_i += 1
        }
        i += 1
    }
    __mem.store_i64(v + 0, data)
    __mem.store_i64(v + 8, out_i)
    __mem.store_i64(v + 16, len)
    v
}

/// Returns a newly allocated `GraceVec*` (`Vec[i64]`) containing all values in `m`.
pub fn grace_map_values(m: i64) -> i64 {
    if m == 0 { return rt_vec_new_empty() }
    let ctrl = __mem.load_i64(m + 0)
    let len = __mem.load_i64(m + 24)
    if ctrl == 0 || len <= 0 { return rt_vec_new_empty() }
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let v = grace_alloc(24)
    let data = grace_alloc(len << 3)
    var out_i: i64 = 0
    var i: i64 = 0
    while i < cap {
        if (__mem.load_u8(ctrl + i) & 0x80) == 0 {
            __mem.store_i64(data + (out_i << 3), __mem.load_i64(entries + (i << 4) + 8))
            out_i += 1
        }
        i += 1
    }
    __mem.store_i64(v + 0, data)
    __mem.store_i64(v + 8, out_i)
    __mem.store_i64(v + 16, len)
    v
}

/// A copy of table header `h` of `hsz` bytes together with its one block of control bytes and entries of `esz` bytes
fn rt_swiss_clone(h: i64, hsz: i64, esz: i64) -> i64 {
    let out = rt_clone_mem(h, hsz)
    let ctrl = __mem.load_i64(h + 0)
    if ctrl != 0 {
        let off = __mem.load_i64(h + 8) - ctrl
        let raw = rt_clone_mem(ctrl, off + __mem.load_i64(h + 16) * esz)
        __mem.store_i64(out + 0, raw)
        __mem.store_i64(out + 8, raw + off)
    }
    out
}

/// Also for `SecureMap`: the copy keeps the hash key, as the entries are placed by it.
pub fn grace_map_clone(m: i64) -> i64 {
    if m == 0 { grace_map_new() } else { rt_swiss_clone(m, 64, 16) }
}

pub fn grace_map_free(m: i64) {
    if m == 0 { return }
    let ctrl = __mem.load_i64(m + 0)
    if ctrl != 0 { grace_free(ctrl) }
    grace_free(m)
}

// ===========================================================================
// 5. 16-Way SwissTable `GraceSet` (9 Exported Functions)
// ===========================================================================

fn rt_set_alloc(s: i64, cap0: i64) {
    var cap = (cap0 + 15) & (~15)
    if cap < 16 { cap = 16 }
    let ctrl_bytes = ((cap + SWISS_GROUP) + 63) & (~63)
    let total = rt_size_add(ctrl_bytes, rt_size_mul(cap, 8))
    let raw = grace_alloc(total)
    __mem.memset(raw, SWISS_EMPTY, cap + SWISS_GROUP)
    __mem.store_i64(s + 0, raw)
    __mem.store_i64(s + 8, raw + ctrl_bytes)
    __mem.store_i64(s + 16, cap)
    __mem.store_i64(s + 24, 0)
    __mem.store_i64(s + 32, (cap * 7) >> 3)
}

pub fn grace_set_with_capacity(cap_hint: i64) -> i64 {
    let s = grace_calloc(1, 40)
    if cap_hint > 0 {
        let need = (rt_size_mul(cap_hint, 8) / 7) + 16
        rt_set_alloc(s, need)
    }
    s
}

pub fn grace_set_new() -> i64 {
    grace_set_with_capacity(0)
}

fn rt_set_rehash(s: i64, new_cap: i64) {
    let oc = __mem.load_i64(s + 0)
    let ok = __mem.load_i64(s + 8)
    let ocap = __mem.load_i64(s + 16)
    rt_set_alloc(s, new_cap)
    let ctrl = __mem.load_i64(s + 0)
    let keys = __mem.load_i64(s + 8)
    let cap = __mem.load_i64(s + 16)
    var new_len: i64 = 0
    var gl = __mem.load_i64(s + 32)

    let v_empty = u8x16.splat(SWISS_EMPTY)
    var i: i64 = 0
    while i < ocap {
        if (__mem.load_u8(oc + i) & 0x80) == 0 {
            let k = __mem.load_i64(ok + (i << 3))
            let h = swiss_hash_int(k, 0, 0, 0)
            let h2 = h & 0x7F
            var pos = swiss_fastrange(h, cap)
            while true {
                let g = __mem.load_u8x16(ctrl + pos)
                let emp = g.eq(v_empty).bitmask()
                if emp != 0 {
                    var idx = pos + __cpu.ctz(emp)
                    if idx >= cap { idx -= cap }
                    swiss_set_ctrl(ctrl, cap, idx, h2)
                    __mem.store_i64(keys + (idx << 3), k)
                    new_len += 1
                    gl -= 1
                    break
                }
                pos += SWISS_GROUP
                if pos >= cap { pos -= cap }
            }
        }
        i += 1
    }
    __mem.store_i64(s + 24, new_len)
    __mem.store_i64(s + 32, gl)
    if oc != 0 { grace_free(oc) }
}

pub fn grace_set_insert(s: i64, key: i64) -> i64 {
    if s == 0 { return 0 }
    var gl = __mem.load_i64(s + 32)
    if gl == 0 {
        let ocap = __mem.load_i64(s + 16)
        let olen = __mem.load_i64(s + 24)
        let ncap = if ocap == 0 { 16 } else if olen * 2 < ocap { ocap } else { ocap * 2 }
        rt_set_rehash(s, ncap)
        gl = __mem.load_i64(s + 32)
    }
    let ctrl = __mem.load_i64(s + 0)
    let keys = __mem.load_i64(s + 8)
    let cap = __mem.load_i64(s + 16)
    let len = __mem.load_i64(s + 24)

    let h = swiss_hash_int(key, 0, 0, 0)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    var first_avail: i64 = -1

    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(keys + (idx << 3)) == key { return 0 }
            match_mask = match_mask & (match_mask - 1)
        }
        if first_avail < 0 {
            let avail = g.movemask()
            if avail != 0 {
                var idx = pos + __cpu.ctz(avail)
                if idx >= cap { idx -= cap }
                first_avail = idx
            }
        }
        let emp = g.eq(v_empty).bitmask()
        if emp != 0 {
            var dst: i64 = 0
            if first_avail >= 0 {
                dst = first_avail
            } else {
                dst = pos + __cpu.ctz(emp)
                if dst >= cap { dst -= cap }
            }
            if __mem.load_u8(ctrl + dst) == SWISS_EMPTY {
                __mem.store_i64(s + 32, gl - 1)
            }
            swiss_set_ctrl(ctrl, cap, dst, h2)
            __mem.store_i64(keys + (dst << 3), key)
            __mem.store_i64(s + 24, len + 1)
            return 1
        }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

pub fn grace_set_contains(s: i64, key: i64) -> i64 {
    if s == 0 || __mem.load_i64(s + 24) == 0 { return 0 }
    let ctrl = __mem.load_i64(s + 0)
    let keys = __mem.load_i64(s + 8)
    let cap = __mem.load_i64(s + 16)

    let h = swiss_hash_int(key, 0, 0, 0)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(keys + (idx << 3)) == key { return 1 }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

pub fn grace_set_remove(s: i64, key: i64) -> i64 {
    if s == 0 || __mem.load_i64(s + 24) == 0 { return 0 }
    let ctrl = __mem.load_i64(s + 0)
    let keys = __mem.load_i64(s + 8)
    let cap = __mem.load_i64(s + 16)
    let len = __mem.load_i64(s + 24)

    let h = swiss_hash_int(key, 0, 0, 0)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            if __mem.load_i64(keys + (idx << 3)) == key {
                swiss_set_ctrl(ctrl, cap, idx, SWISS_DELETED)
                __mem.store_i64(s + 24, len - 1)
                return 1
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

pub fn grace_set_len(s: i64) -> i64 {
    if s == 0 { return 0 }
    __mem.load_i64(s + 24)
}

pub fn grace_set_clear(s: i64) {
    if s == 0 { return }
    let ctrl = __mem.load_i64(s + 0)
    if ctrl == 0 { return }
    let cap = __mem.load_i64(s + 16)
    __mem.memset(ctrl, SWISS_EMPTY, cap + SWISS_GROUP)
    __mem.store_i64(s + 24, 0)
    __mem.store_i64(s + 32, (cap * 7) >> 3)
}

/// Returns a newly allocated `GraceVec*` (`Vec[i64]`) containing all elements in `s`.
pub fn grace_set_values(s: i64) -> i64 {
    if s == 0 { return rt_vec_new_empty() }
    let ctrl = __mem.load_i64(s + 0)
    let len = __mem.load_i64(s + 24)
    if ctrl == 0 || len <= 0 { return rt_vec_new_empty() }
    let keys = __mem.load_i64(s + 8)
    let cap = __mem.load_i64(s + 16)
    let v = grace_alloc(24)
    let data = grace_alloc(len << 3)
    var out_i: i64 = 0
    var i: i64 = 0
    while i < cap {
        if (__mem.load_u8(ctrl + i) & 0x80) == 0 {
            __mem.store_i64(data + (out_i << 3), __mem.load_i64(keys + (i << 3)))
            out_i += 1
        }
        i += 1
    }
    __mem.store_i64(v + 0, data)
    __mem.store_i64(v + 8, out_i)
    __mem.store_i64(v + 16, len)
    v
}

pub fn grace_set_clone(s: i64) -> i64 {
    if s == 0 { grace_set_new() } else { rt_swiss_clone(s, 40, 8) }
}

pub fn grace_set_free(s: i64) {
    if s == 0 { return }
    let ctrl = __mem.load_i64(s + 0)
    if ctrl != 0 { grace_free(ctrl) }
    grace_free(s)
}

// ===========================================================================
// 6. 16-Way SwissTable `GraceStrMap` (`str -> i64`, 10 Exported Functions)
// ===========================================================================

fn rt_strmap_alloc(m: i64, cap0: i64) {
    var cap = (cap0 + 15) & (~15)
    if cap < 16 { cap = 16 }
    let ctrl_bytes = ((cap + SWISS_GROUP) + 63) & (~63)
    let total = rt_size_add(ctrl_bytes, rt_size_mul(cap, 24))
    let raw = grace_calloc(1, total)
    __mem.memset(raw, SWISS_EMPTY, cap + SWISS_GROUP)
    __mem.store_i64(m + 0, raw)
    __mem.store_i64(m + 8, raw + ctrl_bytes)
    __mem.store_i64(m + 16, cap)
    __mem.store_i64(m + 24, 0)
    __mem.store_i64(m + 32, (cap * 7) >> 3)
}

pub fn grace_strmap_with_capacity(cap_hint: i64) -> i64 {
    let m = grace_calloc(1, 40)
    if cap_hint > 0 {
        let need = (rt_size_mul(cap_hint, 8) / 7) + 16
        rt_strmap_alloc(m, need)
    }
    m
}

pub fn grace_strmap_new() -> i64 {
    grace_strmap_with_capacity(0)
}

fn rt_strmap_rehash(m: i64, new_cap: i64) {
    let oc = __mem.load_i64(m + 0)
    let oe = __mem.load_i64(m + 8)
    let ocap = __mem.load_i64(m + 16)
    rt_strmap_alloc(m, new_cap)
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var new_len: i64 = 0
    var gl = __mem.load_i64(m + 32)

    let v_empty = u8x16.splat(SWISS_EMPTY)
    var i: i64 = 0
    while i < ocap {
        if (__mem.load_u8(oc + i) & 0x80) == 0 {
            let eoff = i * 24
            let ekey = __mem.load_i64(oe + eoff + 0)
            let eval = __mem.load_i64(oe + eoff + 8)
            let eklen = __mem.load_i64(oe + eoff + 16)
            let h = rt_wyhash_raw(ekey, eklen, SPLITMIX_INC)
            let h2 = h & 0x7F
            var pos = swiss_fastrange(h, cap)
            while true {
                let g = __mem.load_u8x16(ctrl + pos)
                let emp = g.eq(v_empty).bitmask()
                if emp != 0 {
                    var idx = pos + __cpu.ctz(emp)
                    if idx >= cap { idx -= cap }
                    swiss_set_ctrl(ctrl, cap, idx, h2)
                    let doff = idx * 24
                    __mem.store_i64(entries + doff + 0, ekey)
                    __mem.store_i64(entries + doff + 8, eval)
                    __mem.store_i64(entries + doff + 16, eklen)
                    new_len += 1
                    gl -= 1
                    break
                }
                pos += SWISS_GROUP
                if pos >= cap { pos -= cap }
            }
        }
        i += 1
    }
    __mem.store_i64(m + 24, new_len)
    __mem.store_i64(m + 32, gl)
    if oc != 0 { grace_free(oc) }
}

pub fn grace_strmap_insert(m: i64, key: i64, val: i64) {
    if m == 0 { return }
    var gl = __mem.load_i64(m + 32)
    if gl == 0 {
        let ocap = __mem.load_i64(m + 16)
        let olen = __mem.load_i64(m + 24)
        let ncap = if ocap == 0 { 16 } else if olen * 2 < ocap { ocap } else { ocap * 2 }
        rt_strmap_rehash(m, ncap)
        gl = __mem.load_i64(m + 32)
    }
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let len = __mem.load_i64(m + 24)
    let klen = if key != 0 { rt_cstr_len(key) } else { 0 }

    let h = rt_wyhash_raw(key, klen, SPLITMIX_INC)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    var first_avail: i64 = -1

    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            let eoff = idx * 24
            let eklen = __mem.load_i64(entries + eoff + 16)
            if eklen == klen {
                let ekey = __mem.load_i64(entries + eoff + 0)
                if klen == 0 || rt_memcmp(ekey, key, klen) == 0 {
                    __mem.store_i64(entries + eoff + 8, val)
                    return
                }
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if first_avail < 0 {
            let avail = g.movemask()
            if avail != 0 {
                var idx = pos + __cpu.ctz(avail)
                if idx >= cap { idx -= cap }
                first_avail = idx
            }
        }
        let emp = g.eq(v_empty).bitmask()
        if emp != 0 {
            var dst: i64 = 0
            if first_avail >= 0 {
                dst = first_avail
            } else {
                dst = pos + __cpu.ctz(emp)
                if dst >= cap { dst -= cap }
            }
            if __mem.load_u8(ctrl + dst) == SWISS_EMPTY {
                __mem.store_i64(m + 32, gl - 1)
            }
            swiss_set_ctrl(ctrl, cap, dst, h2)
            let dup = grace_alloc(klen + 1)
            if klen > 0 { __mem.memcpy(dup, key, klen) }
            __mem.store_u8(dup + klen, 0)
            let doff = dst * 24
            __mem.store_i64(entries + doff + 0, dup)
            __mem.store_i64(entries + doff + 8, val)
            __mem.store_i64(entries + doff + 16, klen)
            __mem.store_i64(m + 24, len + 1)
            return
        }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
}

pub fn grace_strmap_get_or(m: i64, key: i64, def: i64) -> i64 {
    if m == 0 || __mem.load_i64(m + 24) == 0 { return def }
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let klen = if key != 0 { rt_cstr_len(key) } else { 0 }

    let h = rt_wyhash_raw(key, klen, SPLITMIX_INC)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            let eoff = idx * 24
            if __mem.load_i64(entries + eoff + 16) == klen {
                let ekey = __mem.load_i64(entries + eoff + 0)
                if klen == 0 || rt_memcmp(ekey, key, klen) == 0 {
                    return __mem.load_i64(entries + eoff + 8)
                }
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return def }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    def
}

pub fn grace_strmap_contains(m: i64, key: i64) -> i64 {
    if m == 0 || __mem.load_i64(m + 24) == 0 { return 0 }
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let klen = if key != 0 { rt_cstr_len(key) } else { 0 }

    let h = rt_wyhash_raw(key, klen, SPLITMIX_INC)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            let eoff = idx * 24
            if __mem.load_i64(entries + eoff + 16) == klen {
                let ekey = __mem.load_i64(entries + eoff + 0)
                if klen == 0 || rt_memcmp(ekey, key, klen) == 0 { return 1 }
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

pub fn grace_strmap_remove(m: i64, key: i64) -> i64 {
    if m == 0 || __mem.load_i64(m + 24) == 0 { return 0 }
    let ctrl = __mem.load_i64(m + 0)
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    let len = __mem.load_i64(m + 24)
    let klen = if key != 0 { rt_cstr_len(key) } else { 0 }

    let h = rt_wyhash_raw(key, klen, SPLITMIX_INC)
    let h2 = h & 0x7F
    let v_tag = u8x16.splat(h2)
    let v_empty = u8x16.splat(SWISS_EMPTY)
    var pos = swiss_fastrange(h, cap)
    while true {
        let g = __mem.load_u8x16(ctrl + pos)
        var match_mask = g.eq(v_tag).bitmask()
        while match_mask != 0 {
            var idx = pos + __cpu.ctz(match_mask)
            if idx >= cap { idx -= cap }
            let eoff = idx * 24
            if __mem.load_i64(entries + eoff + 16) == klen {
                let ekey = __mem.load_i64(entries + eoff + 0)
                if klen == 0 || rt_memcmp(ekey, key, klen) == 0 {
                    if ekey != 0 { grace_free(ekey) }
                    __mem.store_i64(entries + eoff + 0, 0)
                    swiss_set_ctrl(ctrl, cap, idx, SWISS_DELETED)
                    __mem.store_i64(m + 24, len - 1)
                    return 1
                }
            }
            match_mask = match_mask & (match_mask - 1)
        }
        if g.eq(v_empty).bitmask() != 0 { return 0 }
        pos += SWISS_GROUP
        if pos >= cap { pos -= cap }
    }
    0
}

pub fn grace_strmap_len(m: i64) -> i64 {
    if m == 0 { return 0 }
    __mem.load_i64(m + 24)
}

pub fn grace_strmap_clear(m: i64) {
    if m == 0 { return }
    let ctrl = __mem.load_i64(m + 0)
    if ctrl == 0 { return }
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var i: i64 = 0
    while i < cap {
        if (__mem.load_u8(ctrl + i) & 0x80) == 0 {
            let eoff = i * 24
            let ekey = __mem.load_i64(entries + eoff + 0)
            if ekey != 0 { grace_free(ekey) }
            __mem.store_i64(entries + eoff + 0, 0)
        }
        i += 1
    }
    __mem.memset(ctrl, SWISS_EMPTY, cap + SWISS_GROUP)
    __mem.store_i64(m + 24, 0)
    __mem.store_i64(m + 32, (cap * 7) >> 3)
}

/// Returns a newly allocated `GraceStrVec*` (`StrVec`) containing copies of all keys in `m`.
pub fn grace_strmap_keys(m: i64) -> i64 {
    if m == 0 { return grace_strvec_new() }
    let ctrl = __mem.load_i64(m + 0)
    let len = __mem.load_i64(m + 24)
    let v = grace_strvec_with_capacity(if len > 4 { len } else { 4 })
    if ctrl == 0 || len <= 0 { return v }
    let entries = __mem.load_i64(m + 8)
    let cap = __mem.load_i64(m + 16)
    var i: i64 = 0
    while i < cap {
        if (__mem.load_u8(ctrl + i) & 0x80) == 0 {
            let ekey = __mem.load_i64(entries + (i * 24) + 0)
            grace_strvec_push(v, ekey)
        }
        i += 1
    }
    v
}

pub fn grace_strmap_clone(m: i64) -> i64 {
    if m == 0 { return grace_strmap_new() }
    let out = rt_swiss_clone(m, 40, 24)
    let ctrl = __mem.load_i64(out + 0)
    if ctrl == 0 { return out }
    let entries = __mem.load_i64(out + 8)
    let cap = __mem.load_i64(out + 16)
    var i: i64 = 0
    while i < cap {
        if (__mem.load_u8(ctrl + i) & 0x80) == 0 {
            let e = entries + i * 24
            __mem.store_i64(e, rt_clone_mem(__mem.load_i64(e), __mem.load_i64(e + 16) + 1))
        }
        i += 1
    }
    out
}

pub fn grace_strmap_free(m: i64) {
    if m == 0 { return }
    grace_strmap_clear(m)
    let ctrl = __mem.load_i64(m + 0)
    if ctrl != 0 { grace_free(ctrl) }
    grace_free(m)
}

// ===========================================================================
// 7. Open-Addressed `GraceDict` (`str -> str`, 11 Exported Functions)
// ===========================================================================

fn rt_dict_hash_str(s: i64) -> i64 {
    let slen = if s != 0 { rt_cstr_len(s) } else { 0 }
    let h = rt_wyhash_raw(s, slen, SPLITMIX_INC)
    if h == 0 { 1 } else { h }
}

pub fn grace_dict_with_capacity(cap: i64) -> i64 {
    let d = grace_calloc(1, 32)
    var c: i64 = 16
    if cap > 0 { c = rt_grow_capacity(c, rt_size_mul(cap, 2), 16) }
    let slots = grace_calloc(c, 32)
    __mem.store_i64(d + 0, slots)
    __mem.store_i64(d + 8, 0)
    __mem.store_i64(d + 16, c)
    __mem.store_i64(d + 24, 0)
    d
}

pub fn grace_dict_new() -> i64 {
    grace_dict_with_capacity(8)
}

fn rt_dict_rehash(d: i64, new_cap: i64) {
    let old_slots = __mem.load_i64(d + 0)
    let old_len = __mem.load_i64(d + 8)
    let old_cap = __mem.load_i64(d + 16)
    let ns = grace_calloc(new_cap, 32)
    let mask = new_cap - 1

    var i: i64 = 0
    while i < old_cap {
        let src = old_slots + (i << 5)
        if __mem.load_u8(src + 24) == 1 {
            let h = __mem.load_i64(src + 16)
            var idx = h & mask
            while __mem.load_u8(ns + (idx << 5) + 24) == 1 {
                idx = (idx + 1) & mask
            }
            let dst = ns + (idx << 5)
            __mem.store_i64(dst + 0, __mem.load_i64(src + 0))
            __mem.store_i64(dst + 8, __mem.load_i64(src + 8))
            __mem.store_i64(dst + 16, h)
            __mem.store_u8(dst + 24, 1)
        }
        i += 1
    }
    if old_slots != 0 { grace_free(old_slots) }
    __mem.store_i64(d + 0, ns)
    __mem.store_i64(d + 16, new_cap)
    __mem.store_i64(d + 24, old_len)
}

fn rt_dict_find_slot(d: i64, k: i64) -> i64 {
    if d == 0 || k == 0 || __mem.load_i64(d + 8) == 0 { return 0 }
    let slots = __mem.load_i64(d + 0)
    let cap = __mem.load_i64(d + 16)
    let mask = cap - 1
    let h = rt_dict_hash_str(k)
    var idx = h & mask
    while true {
        let sl = slots + (idx << 5)
        let st = __mem.load_u8(sl + 24)
        if st == 0 { return 0 }
        if st == 1 && __mem.load_i64(sl + 16) == h {
            if grace_str_eq(__mem.load_i64(sl + 0), k) != 0 { return sl }
        }
        idx = (idx + 1) & mask
    }
    0
}

pub fn grace_dict_set(d: i64, k: i64, v: i64) {
    if d == 0 || k == 0 { return }
    var cap = __mem.load_i64(d + 16)
    var len = __mem.load_i64(d + 8)
    var used_or_tomb = __mem.load_i64(d + 24)
    if (used_or_tomb + 1) * 10 >= cap * 7 {
        let ncap = if len * 4 < cap { cap } else { cap * 2 }
        rt_dict_rehash(d, ncap)
        cap = __mem.load_i64(d + 16)
        used_or_tomb = __mem.load_i64(d + 24)
    }
    let slots = __mem.load_i64(d + 0)
    let mask = cap - 1
    let h = rt_dict_hash_str(k)
    var idx = h & mask
    var first_tomb: i64 = -1

    while true {
        let sl = slots + (idx << 5)
        let st = __mem.load_u8(sl + 24)
        if st == 0 {
            let dst_idx = if first_tomb >= 0 { first_tomb } else { idx }
            let dst = slots + (dst_idx << 5)
            let old_st = __mem.load_u8(dst + 24)
            __mem.store_i64(dst + 0, grace_str_dup(k))
            __mem.store_i64(dst + 8, grace_str_dup(v))
            __mem.store_i64(dst + 16, h)
            __mem.store_u8(dst + 24, 1)
            if old_st == 0 {
                __mem.store_i64(d + 24, used_or_tomb + 1)
            }
            __mem.store_i64(d + 8, len + 1)
            return
        }
        if st == 2 && first_tomb < 0 {
            first_tomb = idx
        } else if st == 1 && __mem.load_i64(sl + 16) == h {
            if grace_str_eq(__mem.load_i64(sl + 0), k) != 0 {
                let old_v = __mem.load_i64(sl + 8)
                if old_v != 0 { grace_free(old_v) }
                __mem.store_i64(sl + 8, grace_str_dup(v))
                return
            }
        }
        idx = (idx + 1) & mask
    }
}

pub fn grace_dict_get(d: i64, k: i64) -> i64 {
    let sl = rt_dict_find_slot(d, k)
    if sl == 0 { return grace_str_dup(0) }
    grace_str_dup(__mem.load_i64(sl + 8))
}

pub fn grace_dict_get_or(d: i64, k: i64, def: i64) -> i64 {
    let sl = rt_dict_find_slot(d, k)
    if sl == 0 { return grace_str_dup(def) }
    grace_str_dup(__mem.load_i64(sl + 8))
}

pub fn grace_dict_contains(d: i64, k: i64) -> i64 {
    if rt_dict_find_slot(d, k) != 0 { 1 } else { 0 }
}

pub fn grace_dict_remove(d: i64, k: i64) -> i64 {
    let sl = rt_dict_find_slot(d, k)
    if sl == 0 { return 0 }
    let ok = __mem.load_i64(sl + 0)
    let ov = __mem.load_i64(sl + 8)
    if ok != 0 { grace_free(ok) }
    if ov != 0 { grace_free(ov) }
    __mem.store_i64(sl + 0, 0)
    __mem.store_i64(sl + 8, 0)
    __mem.store_u8(sl + 24, 2)
    __mem.store_i64(d + 8, __mem.load_i64(d + 8) - 1)
    1
}

pub fn grace_dict_len(d: i64) -> i64 {
    if d == 0 { return 0 }
    __mem.load_i64(d + 8)
}

pub fn grace_dict_keys(d: i64) -> i64 {
    let len = if d != 0 { __mem.load_i64(d + 8) } else { 0 }
    let v = grace_strvec_with_capacity(if len > 4 { len } else { 4 })
    if d == 0 || len <= 0 { return v }
    let slots = __mem.load_i64(d + 0)
    let cap = __mem.load_i64(d + 16)
    var i: i64 = 0
    while i < cap {
        let sl = slots + (i << 5)
        if __mem.load_u8(sl + 24) == 1 {
            grace_strvec_push(v, __mem.load_i64(sl + 0))
        }
        i += 1
    }
    grace_strvec_sort(v)
    v
}

pub fn grace_dict_clear(d: i64) {
    if d == 0 { return }
    let slots = __mem.load_i64(d + 0)
    let cap = __mem.load_i64(d + 16)
    var i: i64 = 0
    while i < cap {
        let sl = slots + (i << 5)
        if __mem.load_u8(sl + 24) == 1 {
            let ok = __mem.load_i64(sl + 0)
            let ov = __mem.load_i64(sl + 8)
            if ok != 0 { grace_free(ok) }
            if ov != 0 { grace_free(ov) }
        }
        __mem.store_i64(sl + 0, 0)
        __mem.store_i64(sl + 8, 0)
        __mem.store_u8(sl + 24, 0)
        i += 1
    }
    __mem.store_i64(d + 8, 0)
    __mem.store_i64(d + 24, 0)
}

pub fn grace_dict_clone(d: i64) -> i64 {
    if d == 0 { return grace_dict_new() }
    let out = rt_clone_mem(d, 32)
    let cap = __mem.load_i64(d + 16)
    let slots = rt_clone_mem(__mem.load_i64(d + 0), cap << 5)
    __mem.store_i64(out + 0, slots)
    var i: i64 = 0
    while i < cap {
        let sl = slots + (i << 5)
        if __mem.load_u8(sl + 24) == 1 {
            __mem.store_i64(sl + 0, grace_str_dup(__mem.load_i64(sl + 0)))
            __mem.store_i64(sl + 8, grace_str_dup(__mem.load_i64(sl + 8)))
        }
        i += 1
    }
    out
}

pub fn grace_dict_free(d: i64) {
    if d == 0 { return }
    grace_dict_clear(d)
    let slots = __mem.load_i64(d + 0)
    if slots != 0 { grace_free(slots) }
    grace_free(d)
}
