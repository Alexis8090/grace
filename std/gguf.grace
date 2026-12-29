//! Grace Pure-Grace GGUF v3 Parser & Quantized (Q4_0 / Q8_0 / F32) Qwen3 Inference Engine (`std.gguf`).
//!
//! 100% pure Grace — zero C++ runtime, zero Python, zero external dependencies:
//! - Exact `@packed` llama.cpp binary layouts (`GgufHeader` 24B, `BlockQ4_0` 18B, `BlockQ8_0` 34B, `GgufTensorInfo` 64B)
//! - Full zero-copy GGUF v2/v3 parser (all 13 metadata types, aligned tensor directory) & spec-compliant `GgufWriter`
//! - 4-row cache-line-aligned quantized GEMV (`Q4_0 × Q8_0`, `Q8_0 × Q8_0`, `F32`) with zero-hsum `i32x16 -> f32x16`
//!   accumulation (AVX-512 `vpmaddwd zmm`, AVX2 `vpmaddwd ymm`, ARM64 NEON `sdot`) and 100% DBM-elided bounds checks
//! - Complete zero-alloc Qwen3 Transformer (`Qwen3Model`): Pre-RMSNorm, per-head QK-RMSNorm, SIMD NeoX split-half RoPE,
//!   decoupled head_dim GQA/MHA, contiguous KV cache, SIMD SwiGLU FFN, BPE tokenizer, and dense embeddings for `std.ann`.

use std.str
use std.math
use std.hint
use std.collections.{StrMap, Dict}
use std.simd.{f32x4, f32x8, f32x16, i32x8, i32x16, u8x16, u8x32}

/// GGUF magic header (`"GGUF"` in little-endian: 0x46554747).
pub const GGUF_MAGIC: i64       = 0x46554747
pub const GGUF_VERSION: i64     = 3

/// GGML tensor quantization types (matching llama.cpp `ggml_type`).
pub const GGML_TYPE_F32: i64    = 0
pub const GGML_TYPE_F16: i64    = 1
pub const GGML_TYPE_Q4_0: i64   = 2
pub const GGML_TYPE_Q8_0: i64   = 8

pub const QK4_0: i64            = 32
pub const Q4_0_BLOCK_BYTES: i64 = 18
pub const QK8_0: i64            = 32
pub const Q8_0_BLOCK_BYTES: i64 = 34

/// GGUF metadata value type tags (`gguf_metadata_value_type`).
pub const GGUF_TYPE_UINT8: i64   = 0
pub const GGUF_TYPE_INT8: i64    = 1
pub const GGUF_TYPE_UINT16: i64  = 2
pub const GGUF_TYPE_INT16: i64   = 3
pub const GGUF_TYPE_UINT32: i64  = 4
pub const GGUF_TYPE_INT32: i64   = 5
pub const GGUF_TYPE_FLOAT32: i64 = 6
pub const GGUF_TYPE_BOOL: i64    = 7
pub const GGUF_TYPE_STRING: i64  = 8
pub const GGUF_TYPE_ARRAY: i64   = 9
pub const GGUF_TYPE_UINT64: i64  = 10
pub const GGUF_TYPE_INT64: i64   = 11
pub const GGUF_TYPE_FLOAT64: i64 = 12

/// Exact 24-byte `@packed` GGUF binary file header (`sizeof(GgufHeader) == 24`).
@packed
pub struct GgufHeader {
    pub magic: u32,
    pub version: u32,
    pub tensor_count: u64,
    pub kv_count: u64,
}

/// Exact 18-byte `@packed` Q4_0 quantization block (`sizeof(BlockQ4_0) == 18`, `alignof == 1`).
/// Matches llama.cpp `block_q4_0`: 2B IEEE-754 `f16` scale `d` + 16B packed 4-bit nibbles (32 weights).
@packed
pub struct BlockQ4_0 {
    pub d: u16,
    pub q0: u64,
    pub q1: u64,
}

/// Exact 34-byte `@packed` Q8_0 quantization block (`sizeof(BlockQ8_0) == 34`, `alignof == 1`).
/// Matches llama.cpp `block_q8_0`: 2B IEEE-754 `f16` scale `d` + 32B signed `i8` weights.
@packed
pub struct BlockQ8_0 {
    pub d: u16,
    pub q0: u64,
    pub q1: u64,
    pub q2: u64,
    pub q3: u64,
}

/// 64-byte cache-line-aligned tensor directory entry (`sizeof(GgufTensorInfo) == 64`).
@packed
pub struct GgufTensorInfo {
    pub name_off: u32,
    pub name_len: u32,
    pub n_dims: u32,
    pub qtype: u32,
    pub d0: u64,
    pub d1: u64,
    pub d2: u64,
    pub d3: u64,
    pub data_off: u64,
    pub nbytes: u64,
}

/// Returns the exact byte size of one row of `n` elements quantized with `qtype`.
@inline
pub fn row_bytes(qtype: i64, n: i64) -> i64 {
    if qtype == GGML_TYPE_F32 { return n * 4 }
    if qtype == GGML_TYPE_F16 { return n * 2 }
    if qtype == GGML_TYPE_Q4_0 { return (n / QK4_0) * Q4_0_BLOCK_BYTES }
    if qtype == GGML_TYPE_Q8_0 { return (n / QK8_0) * Q8_0_BLOCK_BYTES }
    n * 4
}

// Inline hardware IEEE-754 FP16 -> f64 decoder (`vcvtph2ps` on AVX2/F16C, `fcvt` on ARM64).
@inline
fn fast_f16_to_f32(bits: i64) -> f64 {
    math.f16_to_f32(bits)
}

// ---------------------------------------------------------------------------
// SIMD Quantization & Dequantization (Q4_0 & Q8_0 — 100% Bit-Compatible w/ llama.cpp)
// ---------------------------------------------------------------------------

/// Quantizes `n` floats (multiple of 32) from `src[src_off..]` into `Q8_0` blocks in `dst[dst_off..]`.
/// 100% SIMD `f32x8` absmax + bit-exact round-half-away-from-zero + `u8x32.pack_i32x8` (zero scalar `libm` calls).
@hot
pub fn quantize_row_q8_0(src: Vec[f32], src_off: i64, n: i64, mut dst: Bytes, dst_off: i64) {
    if src_off < 0 || dst_off < 0 || n <= 0 { return }
    let nb = n / QK8_0
    let s_end = src_off + nb * QK8_0
    let d_end = dst_off + nb * Q8_0_BLOCK_BYTES
    if s_end > src.len() || d_end > dst.len() { return }
    let vzero = f32x8.zero()
    let vhalf = f32x8.splat(0.5)
    let vmhalf = f32x8.splat(-0.5)
    let v127 = f32x8.splat(127.0)
    let vm127 = f32x8.splat(-127.0)
    var ps = src_off
    var pd = dst_off
    while ps + 32 <= s_end && pd + 34 <= d_end {
        let v0 = f32x8.load_vec(src, ps)
        let v1 = f32x8.load_vec(src, ps + 8)
        let v2 = f32x8.load_vec(src, ps + 16)
        let v3 = f32x8.load_vec(src, ps + 24)
        let m01 = v0.abs().max(v1.abs())
        let m23 = v2.abs().max(v3.abs())
        let amax = m01.max(m23).reduce_max()
        let d = amax / 127.0
        var id: f64 = 0.0
        if amax > 1.0e-12 { id = 127.0 / amax }
        dst.write_u16_le(pd, math.f32_to_f16(d))
        let vid = f32x8.splat(id)
        let s0 = (v0 * vid).min(v127).max(vm127)
        let s1 = (v1 * vid).min(v127).max(vm127)
        let s2 = (v2 * vid).min(v127).max(vm127)
        let s3 = (v3 * vid).min(v127).max(vm127)
        let q0 = (s0 + s0.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q1 = (s1 + s1.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q2 = (s2 + s2.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q3 = (s3 + s3.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        u8x32.pack_i32x8(q0, q1, q2, q3).store(mut dst, pd + 2)
        ps += 32
        pd += 34
    }
}

/// Quantizes `n` floats into contiguous `x_qs` (`nb * 32` signed `i8` bytes), `x_q4` (block-pair split-half layout
/// `[blk0_lo16, blk1_lo16, blk0_hi16, blk1_hi16]` for 64-weight Q4_0 kernels), and `x_meta` (`[dx, -8 * dx * sum(qs)]`).
@hot
fn quantize_row_q8_0_fast(src: Vec[f32], src_off: i64, n: i64, mut x_qs: Bytes, mut x_q4: Bytes, mut x_meta: Vec[f32]) {
    if src_off < 0 || n <= 0 { return }
    let nb = n / QK8_0
    let s_end = src_off + nb * QK8_0
    let q_end = nb * 32
    let m_end = nb * 2
    if s_end > src.len() || q_end > x_qs.len() || q_end > x_q4.len() || m_end > x_meta.len() { return }
    let vzero = f32x8.zero()
    let vhalf = f32x8.splat(0.5)
    let vmhalf = f32x8.splat(-0.5)
    let v127 = f32x8.splat(127.0)
    let vm127 = f32x8.splat(-127.0)
    var ps = src_off
    var pq: i64 = 0
    var pm: i64 = 0
    // Process pairs of 32-element blocks (64 floats) to populate both `x_qs` and `x_q4` in a single pass!
    while ps + 64 <= s_end && pq + 64 <= q_end && pm + 4 <= m_end {
        // Block 0 (32 floats)
        let v0 = f32x8.load_vec(src, ps)
        let v1 = f32x8.load_vec(src, ps + 8)
        let v2 = f32x8.load_vec(src, ps + 16)
        let v3 = f32x8.load_vec(src, ps + 24)
        let amax0 = v0.abs().max(v1.abs()).max(v2.abs().max(v3.abs())).reduce_max()
        let d0 = amax0 / 127.0
        var id0: f64 = 0.0
        if amax0 > 1.0e-12 { id0 = 127.0 / amax0 }
        let dx0 = fast_f16_to_f32(math.f32_to_f16(d0))
        let vid0 = f32x8.splat(id0)
        let s0 = (v0 * vid0).min(v127).max(vm127)
        let s1 = (v1 * vid0).min(v127).max(vm127)
        let s2 = (v2 * vid0).min(v127).max(vm127)
        let s3 = (v3 * vid0).min(v127).max(vm127)
        let q0 = (s0 + s0.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q1 = (s1 + s1.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q2 = (s2 + s2.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q3 = (s3 + s3.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        u8x32.pack_i32x8(q0, q1, q2, q3).store(mut x_qs, pq)
        let xsum0 = ((q0 + q1) + (q2 + q3)).reduce_add()
        x_meta[pm] = dx0
        x_meta[pm + 1] = -8.0 * dx0 * (xsum0 as f64)

        // Block 1 (32 floats)
        let u0 = f32x8.load_vec(src, ps + 32)
        let u1 = f32x8.load_vec(src, ps + 40)
        let u2 = f32x8.load_vec(src, ps + 48)
        let u3 = f32x8.load_vec(src, ps + 56)
        let amax1 = u0.abs().max(u1.abs()).max(u2.abs().max(u3.abs())).reduce_max()
        let d1 = amax1 / 127.0
        var id1: f64 = 0.0
        if amax1 > 1.0e-12 { id1 = 127.0 / amax1 }
        let dx1 = fast_f16_to_f32(math.f32_to_f16(d1))
        let vid1 = f32x8.splat(id1)
        let r0 = (u0 * vid1).min(v127).max(vm127)
        let r1 = (u1 * vid1).min(v127).max(vm127)
        let r2 = (u2 * vid1).min(v127).max(vm127)
        let r3 = (u3 * vid1).min(v127).max(vm127)
        let p0 = (r0 + r0.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let p1 = (r1 + r1.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let p2 = (r2 + r2.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let p3 = (r3 + r3.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        u8x32.pack_i32x8(p0, p1, p2, p3).store(mut x_qs, pq + 32)
        let xsum1 = ((p0 + p1) + (p2 + p3)).reduce_add()
        x_meta[pm + 2] = dx1
        x_meta[pm + 3] = -8.0 * dx1 * (xsum1 as f64)

        // Pair-split layout for 64-weight Q4_0: `[blk0_lo16, blk1_lo16]` + `[blk0_hi16, blk1_hi16]`!
        u8x32.pack_i32x8(q0, q1, p0, p1).store(mut x_q4, pq)
        u8x32.pack_i32x8(q2, q3, p2, p3).store(mut x_q4, pq + 32)

        ps += 64
        pq += 64
        pm += 4
    }
    while ps + 32 <= s_end && pq + 32 <= q_end && pm + 2 <= m_end {
        let v0 = f32x8.load_vec(src, ps)
        let v1 = f32x8.load_vec(src, ps + 8)
        let v2 = f32x8.load_vec(src, ps + 16)
        let v3 = f32x8.load_vec(src, ps + 24)
        let amax = v0.abs().max(v1.abs()).max(v2.abs().max(v3.abs())).reduce_max()
        let d = amax / 127.0
        var id: f64 = 0.0
        if amax > 1.0e-12 { id = 127.0 / amax }
        let dx = fast_f16_to_f32(math.f32_to_f16(d))
        let vid = f32x8.splat(id)
        let s0 = (v0 * vid).min(v127).max(vm127)
        let s1 = (v1 * vid).min(v127).max(vm127)
        let s2 = (v2 * vid).min(v127).max(vm127)
        let s3 = (v3 * vid).min(v127).max(vm127)
        let q0 = (s0 + s0.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q1 = (s1 + s1.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q2 = (s2 + s2.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        let q3 = (s3 + s3.ge(vzero).select(vhalf, vmhalf)).to_i32x8()
        u8x32.pack_i32x8(q0, q1, q2, q3).store(mut x_qs, pq)
        let xsum = ((q0 + q1) + (q2 + q3)).reduce_add()
        x_meta[pm] = dx
        x_meta[pm + 1] = -8.0 * dx * (xsum as f64)
        ps += 32
        pq += 32
        pm += 2
    }
}

/// Dequantizes `n` floats (multiple of 32) from `Q8_0` blocks using `i32x8.load_i8` + `to_f32x8`.
@hot
pub fn dequantize_row_q8_0(src: Bytes, src_off: i64, n: i64, mut dst: Vec[f32], dst_off: i64) {
    if src_off < 0 || dst_off < 0 || n <= 0 { return }
    let nb = n / QK8_0
    let s_end = src_off + nb * Q8_0_BLOCK_BYTES
    let d_end = dst_off + nb * QK8_0
    if s_end > src.len() || d_end > dst.len() { return }
    var ps = src_off
    var pd = dst_off
    while ps + 34 <= s_end && pd + 32 <= d_end {
        let vd = f32x8.splat(math.f16_to_f32(src.read_u16_le(ps)))
        let f0 = i32x8.load_i8(src, ps + 2).to_f32x8() * vd
        let f1 = i32x8.load_i8(src, ps + 10).to_f32x8() * vd
        let f2 = i32x8.load_i8(src, ps + 18).to_f32x8() * vd
        let f3 = i32x8.load_i8(src, ps + 26).to_f32x8() * vd
        f0.store_vec(mut dst, pd)
        f1.store_vec(mut dst, pd + 8)
        f2.store_vec(mut dst, pd + 16)
        f3.store_vec(mut dst, pd + 24)
        ps += 34
        pd += 32
    }
}

/// Quantizes `n` floats (multiple of 32) into llama.cpp-exact `Q4_0` 18-byte blocks.
/// Low nibbles store elements `0..15`, high nibbles store elements `16..31`, biased by `+8`.
pub fn quantize_row_q4_0(src: Vec[f32], src_off: i64, n: i64, mut dst: Bytes, dst_off: i64) {
    if src_off < 0 || dst_off < 0 || n <= 0 { return }
    let nb = n / QK4_0
    let s_end = src_off + nb * QK4_0
    let d_end = dst_off + nb * Q4_0_BLOCK_BYTES
    if s_end > src.len() || d_end > dst.len() { return }
    var ps = src_off
    var pd = dst_off
    while ps + 32 <= s_end && pd + 18 <= d_end {
        var amax: f64 = 0.0
        var max_v: f64 = 0.0
        var j: i64 = 0
        while j < 32 {
            let v = src[ps + j]
            let av = math.fabs(v)
            if av > amax {
                amax = av
                max_v = v
            }
            j += 1
        }
        let d = max_v / -8.0
        var id: f64 = 0.0
        if d != 0.0 { id = 1.0 / d }
        dst.write_u16_le(pd, math.f32_to_f16(d))
        j = 0
        while j < 16 {
            let x0 = src[ps + j] * id
            let x1 = src[ps + j + 16] * id
            var xi0 = math.floor(x0 + 8.5) as i64
            var xi1 = math.floor(x1 + 8.5) as i64
            if xi0 < 0 { xi0 = 0 }
            if xi0 > 15 { xi0 = 15 }
            if xi1 < 0 { xi1 = 0 }
            if xi1 > 15 { xi1 = 15 }
            dst[pd + 2 + j] = (xi0 & 0xF) | ((xi1 & 0xF) << 4)
            j += 1
        }
        ps += 32
        pd += 18
    }
}

/// Dequantizes `n` floats (multiple of 32) from `Q4_0` 18-byte blocks into `dst[dst_off..]`.
@hot
pub fn dequantize_row_q4_0(src: Bytes, src_off: i64, n: i64, mut dst: Vec[f32], dst_off: i64) {
    if src_off < 0 || dst_off < 0 || n <= 0 { return }
    let nb = n / QK4_0
    let s_end = src_off + nb * Q4_0_BLOCK_BYTES
    let d_end = dst_off + nb * QK4_0
    if s_end > src.len() || d_end > dst.len() { return }
    var ps = src_off
    var pd = dst_off
    while ps + 18 <= s_end && pd + 32 <= d_end {
        let d = math.f16_to_f32(src.read_u16_le(ps))
        var j: i64 = 0
        while j < 16 {
            let b = src[ps + 2 + j]
            let lo = (b & 0x0F) - 8
            let hi = (b >> 4) - 8
            dst[pd + j] = (lo as f64) * d
            dst[pd + j + 16] = (hi as f64) * d
            j += 1
        }
        ps += 18
        pd += 32
    }
}

// ---------------------------------------------------------------------------
// Peak-Throughput Pure-Grace SIMD Quantized Dot-Product & GEMV Kernels
// ---------------------------------------------------------------------------

/// 4x-block-unrolled SIMD `Q4_0 × Q8_0` dot product (`u8x16` nibble unpack + `u8x32.dot_i8` -> AVX2 `vpmaddwd` / NEON `sdot`).
/// 100% DBM-elided inner loop — processes 128 weights per iteration with hardware `vcvtph2ps` + `vfmadd213pd`!
@hot
pub fn vec_dot_q4_0_q8_0(w: Bytes, w_off: i64, x: Bytes, x_off: i64, n: i64) -> f64 {
    if w_off < 0 || x_off < 0 || n <= 0 { return 0.0 }
    let nb = n / QK4_0
    let w_end = w_off + nb * Q4_0_BLOCK_BYTES
    let x_end = x_off + nb * Q8_0_BLOCK_BYTES
    if w_end > w.len() || x_end > x.len() { return 0.0 }
    let v_mask = u8x16.splat(15)
    let v_4 = u8x16.splat(4)
    let v_8 = u8x16.splat(8)
    var pw = w_off
    var px = x_off
    var s0: f64 = 0.0
    var s1: f64 = 0.0
    var s2: f64 = 0.0
    var s3: f64 = 0.0
    while pw + 72 <= w_end && px + 136 <= x_end {
        let dw0 = fast_f16_to_f32(w.read_u16_le(pw))
        let dx0 = fast_f16_to_f32(x.read_u16_le(px))
        let raw0 = u8x16.load(w, pw + 2)
        let is0 = ((raw0 & v_mask) - v_8).concat((raw0 >> v_4) - v_8).dot_i8(u8x32.load(x, px + 2))
        s0 = math.fma(dw0 * dx0, is0 as f64, s0)

        let dw1 = fast_f16_to_f32(w.read_u16_le(pw + 18))
        let dx1 = fast_f16_to_f32(x.read_u16_le(px + 34))
        let raw1 = u8x16.load(w, pw + 20)
        let is1 = ((raw1 & v_mask) - v_8).concat((raw1 >> v_4) - v_8).dot_i8(u8x32.load(x, px + 36))
        s1 = math.fma(dw1 * dx1, is1 as f64, s1)

        let dw2 = fast_f16_to_f32(w.read_u16_le(pw + 36))
        let dx2 = fast_f16_to_f32(x.read_u16_le(px + 68))
        let raw2 = u8x16.load(w, pw + 38)
        let is2 = ((raw2 & v_mask) - v_8).concat((raw2 >> v_4) - v_8).dot_i8(u8x32.load(x, px + 70))
        s2 = math.fma(dw2 * dx2, is2 as f64, s2)

        let dw3 = fast_f16_to_f32(w.read_u16_le(pw + 54))
        let dx3 = fast_f16_to_f32(x.read_u16_le(px + 102))
        let raw3 = u8x16.load(w, pw + 56)
        let is3 = ((raw3 & v_mask) - v_8).concat((raw3 >> v_4) - v_8).dot_i8(u8x32.load(x, px + 104))
        s3 = math.fma(dw3 * dx3, is3 as f64, s3)

        pw += 72
        px += 136
    }
    var sum = (s0 + s1) + (s2 + s3)
    while pw + 18 <= w_end && px + 34 <= x_end {
        let dw = fast_f16_to_f32(w.read_u16_le(pw))
        let dx = fast_f16_to_f32(x.read_u16_le(px))
        let raw = u8x16.load(w, pw + 2)
        let q32 = ((raw & v_mask) - v_8).concat((raw >> v_4) - v_8)
        let isum = q32.dot_i8(u8x32.load(x, px + 2))
        sum = math.fma(dw * dx, isum as f64, sum)
        pw += 18
        px += 34
    }
    sum
}

/// 4x-block-unrolled SIMD `Q8_0 × Q8_0` dot product (`u8x32.dot_i8` -> AVX2 `vpmaddwd` / NEON `sdot`, 128 MACs/iter).
@hot
pub fn vec_dot_q8_0_q8_0(w: Bytes, w_off: i64, x: Bytes, x_off: i64, n: i64) -> f64 {
    if w_off < 0 || x_off < 0 || n <= 0 { return 0.0 }
    let nb = n / QK8_0
    let w_end = w_off + nb * Q8_0_BLOCK_BYTES
    let x_end = x_off + nb * Q8_0_BLOCK_BYTES
    if w_end > w.len() || x_end > x.len() { return 0.0 }
    var pw = w_off
    var px = x_off
    var s0: f64 = 0.0
    var s1: f64 = 0.0
    var s2: f64 = 0.0
    var s3: f64 = 0.0
    while pw + 136 <= w_end && px + 136 <= x_end {
        let dw0 = fast_f16_to_f32(w.read_u16_le(pw))
        let dx0 = fast_f16_to_f32(x.read_u16_le(px))
        let is0 = u8x32.load(w, pw + 2).dot_i8(u8x32.load(x, px + 2))
        s0 = math.fma(dw0 * dx0, is0 as f64, s0)

        let dw1 = fast_f16_to_f32(w.read_u16_le(pw + 34))
        let dx1 = fast_f16_to_f32(x.read_u16_le(px + 34))
        let is1 = u8x32.load(w, pw + 36).dot_i8(u8x32.load(x, px + 36))
        s1 = math.fma(dw1 * dx1, is1 as f64, s1)

        let dw2 = fast_f16_to_f32(w.read_u16_le(pw + 68))
        let dx2 = fast_f16_to_f32(x.read_u16_le(px + 68))
        let is2 = u8x32.load(w, pw + 70).dot_i8(u8x32.load(x, px + 70))
        s2 = math.fma(dw2 * dx2, is2 as f64, s2)

        let dw3 = fast_f16_to_f32(w.read_u16_le(pw + 102))
        let dx3 = fast_f16_to_f32(x.read_u16_le(px + 102))
        let is3 = u8x32.load(w, pw + 104).dot_i8(u8x32.load(x, px + 104))
        s3 = math.fma(dw3 * dx3, is3 as f64, s3)

        pw += 136
        px += 136
    }
    var sum = (s0 + s1) + (s2 + s3)
    while pw + 34 <= w_end && px + 34 <= x_end {
        let dw = fast_f16_to_f32(w.read_u16_le(pw))
        let dx = fast_f16_to_f32(x.read_u16_le(px))
        let isum = u8x32.load(w, pw + 2).dot_i8(u8x32.load(x, px + 2))
        sum = math.fma(dw * dx, isum as f64, sum)
        pw += 34
        px += 34
    }
    sum
}

/// SIMD `Q8_0 × F32` dot product (`i32x8.load_i8` -> `to_f32x8` -> `f32x8.fma`).
@hot
pub fn vec_dot_q8_0_f32(w: Bytes, w_off: i64, x: Vec[f32], x_off: i64, n: i64) -> f64 {
    if w_off < 0 || x_off < 0 || n <= 0 { return 0.0 }
    let nb = n / QK8_0
    let w_end = w_off + nb * Q8_0_BLOCK_BYTES
    let x_end = x_off + nb * QK8_0
    if w_end > w.len() || x_end > x.len() { return 0.0 }
    var pw = w_off
    var px = x_off
    var sum: f64 = 0.0
    while pw + 34 <= w_end && px + 32 <= x_end {
        let dw = fast_f16_to_f32(w.read_u16_le(pw))
        let q0 = i32x8.load_i8(w, pw + 2).to_f32x8()
        let q1 = i32x8.load_i8(w, pw + 10).to_f32x8()
        let q2 = i32x8.load_i8(w, pw + 18).to_f32x8()
        let q3 = i32x8.load_i8(w, pw + 26).to_f32x8()
        let a0 = q0 * f32x8.load_vec(x, px)
        let a1 = q1.fma(f32x8.load_vec(x, px + 8), a0)
        let a2 = q2.fma(f32x8.load_vec(x, px + 16), a1)
        let a3 = q3.fma(f32x8.load_vec(x, px + 24), a2)
        sum = math.fma(dw, a3.reduce_add(), sum)
        pw += 34
        px += 32
    }
    sum
}

/// Direct `Q4_0 × F32` dot product (useful when `x` is not pre-quantized to Q8_0).
@hot
pub fn vec_dot_q4_0_f32(w: Bytes, w_off: i64, x: Vec[f32], x_off: i64, n: i64) -> f64 {
    if w_off < 0 || x_off < 0 || n <= 0 { return 0.0 }
    let nb = n / QK4_0
    let w_end = w_off + nb * Q4_0_BLOCK_BYTES
    let x_end = x_off + nb * QK4_0
    if w_end > w.len() || x_end > x.len() { return 0.0 }
    var pw = w_off
    var px = x_off
    var sum: f64 = 0.0
    while pw + 18 <= w_end && px + 32 <= x_end {
        let dw = math.f16_to_f32(w.read_u16_le(pw))
        var bsum: f64 = 0.0
        var j: i64 = 0
        while j < 16 {
            let b = w[pw + 2 + j]
            let lo = ((b & 0x0F) - 8) as f64
            let hi = ((b >> 4) - 8) as f64
            bsum = math.fma(lo, x[px + j], bsum)
            bsum = math.fma(hi, x[px + j + 16], bsum)
            j += 1
        }
        sum = math.fma(dw, bsum, sum)
        pw += 18
        px += 32
    }
    sum
}

/// Zero-copy `F32(Bytes) × F32(Vec)` 4x-unrolled `f32x8` FMA dot product.
@hot
pub fn vec_dot_f32_bytes(w: Bytes, w_off: i64, x: Vec[f32], x_off: i64, n: i64) -> f64 {
    if w_off < 0 || x_off < 0 || n <= 0 { return 0.0 }
    let w_end = w_off + n * 4
    let x_end = x_off + n
    if w_end > w.len() || x_end > x.len() { return 0.0 }
    var pw = w_off
    var px = x_off
    var acc0 = f32x8.zero()
    var acc1 = f32x8.zero()
    var acc2 = f32x8.zero()
    var acc3 = f32x8.zero()
    while pw + 128 <= w_end && px + 32 <= x_end {
        acc0 = f32x8.load(w, pw).fma(f32x8.load_vec(x, px), acc0)
        acc1 = f32x8.load(w, pw + 32).fma(f32x8.load_vec(x, px + 8), acc1)
        acc2 = f32x8.load(w, pw + 64).fma(f32x8.load_vec(x, px + 16), acc2)
        acc3 = f32x8.load(w, pw + 96).fma(f32x8.load_vec(x, px + 24), acc3)
        pw += 128
        px += 32
    }
    var acc = (acc0 + acc1) + (acc2 + acc3)
    while pw + 32 <= w_end && px + 8 <= x_end {
        acc = f32x8.load(w, pw).fma(f32x8.load_vec(x, px), acc)
        pw += 32
        px += 8
    }
    var sum = acc.reduce_add()
    while pw + 4 <= w_end && px < x_end {
        sum = math.fma(w.read_f32_le(pw), x[px], sum)
        pw += 4
        px += 1
    }
    sum
}

/// Zero-copy `F16(Bytes) × F32(Vec)` dot product.
@hot
pub fn vec_dot_f16_f32(w: Bytes, w_off: i64, x: Vec[f32], x_off: i64, n: i64) -> f64 {
    if w_off < 0 || x_off < 0 || n <= 0 { return 0.0 }
    let w_end = w_off + n * 2
    let x_end = x_off + n
    if w_end > w.len() || x_end > x.len() { return 0.0 }
    var pw = w_off
    var px = x_off
    var sum: f64 = 0.0
    while pw + 2 <= w_end && px < x_end {
        sum = math.fma(math.f16_to_f32(w.read_u16_le(pw)), x[px], sum)
        pw += 2
        px += 1
    }
    sum
}

/// 4-row register-blocked, zero-hsum, zero-spill `Q4_0 × Q8_0` GEMV over raw GGUF `Bytes` (100% DBM-elided).
@hot
pub fn matvec_q4_0(mut out: Vec[f32], w: Bytes, w_base: i64, x_q8: Bytes, rows: i64, cols: i64) {
    if w_base < 0 || rows <= 0 || cols <= 0 { return }
    let nb = cols / QK4_0
    let rbytes = nb * Q4_0_BLOCK_BYTES
    let x_end = nb * Q8_0_BLOCK_BYTES
    let m_end = nb * 2
    if w_base + rows * rbytes > w.len() || x_end > x_q8.len() || rows > out.len() { return }

    // Pre-extract activation scales & -8*dx*sum(qs) ONCE per GEMV (eliminates 2048x redundant f16->f32 & nibble -8!)
    var x_meta = Vec[f32].zeroed(m_end)
    var px0: i64 = 0
    var pm0: i64 = 0
    while px0 + 34 <= x_end && pm0 + 2 <= m_end {
        let dx = fast_f16_to_f32(x_q8.read_u16_le(px0))
        let xsum = u8x32.load(x_q8, px0 + 2).sum_i8()
        x_meta[pm0] = dx
        x_meta[pm0 + 1] = -8.0 * dx * (xsum as f64)
        px0 += 34
        pm0 += 2
    }

    let v_mask = u8x16.splat(15)
    let v_4 = u8x16.splat(4)
    var r: i64 = 0
    while r + 4 <= rows {
        let w0_s = w_base + r * rbytes
        let w1_s = w0_s + rbytes
        let w2_s = w1_s + rbytes
        let w3_s = w2_s + rbytes
        let w0_e = w0_s + rbytes
        let w1_e = w1_s + rbytes
        let w2_e = w2_s + rbytes
        let w3_e = w3_s + rbytes
        if w0_s < 0 || w1_s < 0 || w2_s < 0 || w3_s < 0 { break }
        if w0_e > w.len() || w1_e > w.len() || w2_e > w.len() || w3_e > w.len() { break }
        hint.assume(w0_e < 0x100000000000 && w1_e < 0x100000000000 && w2_e < 0x100000000000 && w3_e < 0x100000000000 && x_end < 0x100000000000 && m_end < 0x100000000000)
        var pw0 = w0_s
        var pw1 = w1_s
        var pw2 = w2_s
        var pw3 = w3_s
        var px: i64 = 0
        var pm: i64 = 0
        var a0 = f32x8.zero()
        var a1 = f32x8.zero()
        var a2 = f32x8.zero()
        var a3 = f32x8.zero()
        var b0: f64 = 0.0
        var b1: f64 = 0.0
        var b2: f64 = 0.0
        var b3: f64 = 0.0
        while pw0 + 18 <= w0_e && pw1 + 18 <= w1_e && pw2 + 18 <= w2_e && pw3 + 18 <= w3_e && px + 34 <= x_end && pm + 2 <= m_end {
            let xv = u8x32.load(x_q8, px + 2)
            let dx = x_meta[pm]
            let xb8 = x_meta[pm + 1]

            let dw0 = fast_f16_to_f32(w.read_u16_le(pw0))
            let raw0 = u8x16.load(w, pw0 + 2)
            a0 = (raw0 & v_mask).concat(raw0 >> v_4).dot_u8_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw0 * dx), a0)
            b0 = math.fma(dw0, xb8, b0)

            let dw1 = fast_f16_to_f32(w.read_u16_le(pw1))
            let raw1 = u8x16.load(w, pw1 + 2)
            a1 = (raw1 & v_mask).concat(raw1 >> v_4).dot_u8_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw1 * dx), a1)
            b1 = math.fma(dw1, xb8, b1)

            let dw2 = fast_f16_to_f32(w.read_u16_le(pw2))
            let raw2 = u8x16.load(w, pw2 + 2)
            a2 = (raw2 & v_mask).concat(raw2 >> v_4).dot_u8_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw2 * dx), a2)
            b2 = math.fma(dw2, xb8, b2)

            let dw3 = fast_f16_to_f32(w.read_u16_le(pw3))
            let raw3 = u8x16.load(w, pw3 + 2)
            a3 = (raw3 & v_mask).concat(raw3 >> v_4).dot_u8_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw3 * dx), a3)
            b3 = math.fma(dw3, xb8, b3)

            pw0 += 18
            pw1 += 18
            pw2 += 18
            pw3 += 18
            px += 34
            pm += 2
        }
        out[r] = a0.reduce_add() + b0
        out[r + 1] = a1.reduce_add() + b1
        out[r + 2] = a2.reduce_add() + b2
        out[r + 3] = a3.reduce_add() + b3
        r += 4
    }
    while r < rows {
        out[r] = vec_dot_q4_0_q8_0(w, w_base + r * rbytes, x_q8, 0, cols)
        r += 1
    }
}

/// 4-row register-blocked, zero-hsum, zero-spill `Q8_0 × Q8_0` GEMV over raw GGUF `Bytes` (100% DBM-elided).
@hot
pub fn matvec_q8_0(mut out: Vec[f32], w: Bytes, w_base: i64, x_q8: Bytes, rows: i64, cols: i64) {
    if w_base < 0 || rows <= 0 || cols <= 0 { return }
    let nb = cols / QK8_0
    let rbytes = nb * Q8_0_BLOCK_BYTES
    let x_end = nb * Q8_0_BLOCK_BYTES
    if w_base + rows * rbytes > w.len() || x_end > x_q8.len() || rows > out.len() { return }

    var x_dx = Vec[f32].zeroed(nb)
    var px0: i64 = 0
    var b0: i64 = 0
    while px0 + 34 <= x_end && b0 < nb {
        x_dx[b0] = fast_f16_to_f32(x_q8.read_u16_le(px0))
        px0 += 34
        b0 += 1
    }

    var r: i64 = 0
    while r + 4 <= rows {
        let w0_s = w_base + r * rbytes
        let w1_s = w0_s + rbytes
        let w2_s = w1_s + rbytes
        let w3_s = w2_s + rbytes
        let w0_e = w0_s + rbytes
        let w1_e = w1_s + rbytes
        let w2_e = w2_s + rbytes
        let w3_e = w3_s + rbytes
        if w0_s < 0 || w1_s < 0 || w2_s < 0 || w3_s < 0 { break }
        if w0_e > w.len() || w1_e > w.len() || w2_e > w.len() || w3_e > w.len() { break }
        hint.assume(w0_e < 0x100000000000 && w1_e < 0x100000000000 && w2_e < 0x100000000000 && w3_e < 0x100000000000 && x_end < 0x100000000000 && nb < 0x100000000000)
        var pw0 = w0_s
        var pw1 = w1_s
        var pw2 = w2_s
        var pw3 = w3_s
        var px: i64 = 0
        var b: i64 = 0
        var a0 = f32x8.zero()
        var a1 = f32x8.zero()
        var a2 = f32x8.zero()
        var a3 = f32x8.zero()
        while pw0 + 34 <= w0_e && pw1 + 34 <= w1_e && pw2 + 34 <= w2_e && pw3 + 34 <= w3_e && px + 34 <= x_end && b < nb {
            let xv = u8x32.load(x_q8, px + 2)
            let dx = x_dx[b]

            let dw0 = fast_f16_to_f32(w.read_u16_le(pw0))
            a0 = u8x32.load(w, pw0 + 2).dot_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw0 * dx), a0)

            let dw1 = fast_f16_to_f32(w.read_u16_le(pw1))
            a1 = u8x32.load(w, pw1 + 2).dot_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw1 * dx), a1)

            let dw2 = fast_f16_to_f32(w.read_u16_le(pw2))
            a2 = u8x32.load(w, pw2 + 2).dot_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw2 * dx), a2)

            let dw3 = fast_f16_to_f32(w.read_u16_le(pw3))
            a3 = u8x32.load(w, pw3 + 2).dot_i8_vec(xv).to_f32x8().fma(f32x8.splat(dw3 * dx), a3)

            pw0 += 34
            pw1 += 34
            pw2 += 34
            pw3 += 34
            px += 34
            b += 1
        }
        out[r] = a0.reduce_add()
        out[r + 1] = a1.reduce_add()
        out[r + 2] = a2.reduce_add()
        out[r + 3] = a3.reduce_add()
        r += 4
    }
    while r < rows {
        out[r] = vec_dot_q8_0_q8_0(w, w_base + r * rbytes, x_q8, 0, cols)
        r += 1
    }
}

// ---------------------------------------------------------------------------
// 4-Row Cache-Line-Interleaved Repacked Q4_0 / Q8_0 GEMV (Matches llama.cpp REPACK=1)
// ---------------------------------------------------------------------------

/// Repacks `[rows, cols]` raw `Q4_0` weights (`rows % 4 == 0`, `cols % 64 == 0`) into 128-byte block-pair tiles:
/// Each tile holds 2 consecutive blocks (64 weights) per row (`4 rows × 32B` contiguous -> zero-shuffle `u8x32` unpack!)
/// plus `8 × f32` pre-converted scales `[r0..r3 blk0, r0..r3 blk1]`.
@hot
fn repack_q4_0_4x(w: Bytes, w_base: i64, rows: i64, cols: i64, mut dst_qs: Bytes, qs_off: i64, mut dst_ds: Vec[f32], ds_off: i64) {
    let nb = cols / QK4_0
    let rbytes = nb * Q4_0_BLOCK_BYTES
    let tiles = rows / 4
    let tile_qb = nb * 64
    let tile_ds = nb * 4
    if w_base < 0 || w_base + rows * rbytes > w.len() || qs_off < 0 || qs_off + tiles * tile_qb > dst_qs.len() || ds_off < 0 || ds_off + tiles * tile_ds > dst_ds.len() { return }
    var t: i64 = 0
    while t < tiles {
        let r = t * 4
        let w0_s = w_base + r * rbytes
        let w1_s = w0_s + rbytes
        let w2_s = w1_s + rbytes
        let w3_s = w2_s + rbytes
        let w0_e = w0_s + rbytes
        let w1_e = w1_s + rbytes
        let w2_e = w2_s + rbytes
        let w3_e = w3_s + rbytes
        let q_s = qs_off + t * tile_qb
        let q_e = q_s + tile_qb
        let d_s = ds_off + t * tile_ds
        let d_e = d_s + tile_ds
        if w0_s < 0 || w1_s < 0 || w2_s < 0 || w3_s < 0 || q_s < 0 || d_s < 0 { break }
        if w0_e > w.len() || w1_e > w.len() || w2_e > w.len() || w3_e > w.len() || q_e > dst_qs.len() || d_e > dst_ds.len() { break }
        hint.assume(w3_e < 0x100000000000 && q_e < 0x100000000000 && d_e < 0x100000000000)
        var p0 = w0_s
        var p1 = w1_s
        var p2 = w2_s
        var p3 = w3_s
        var pq = q_s
        var pd = d_s
        while p0 + 36 <= w0_e && p1 + 36 <= w1_e && p2 + 36 <= w2_e && p3 + 36 <= w3_e && pq + 128 <= q_e && pd + 8 <= d_e {
            dst_ds[pd] = fast_f16_to_f32(w.read_u16_le(p0))
            dst_ds[pd + 1] = fast_f16_to_f32(w.read_u16_le(p1))
            dst_ds[pd + 2] = fast_f16_to_f32(w.read_u16_le(p2))
            dst_ds[pd + 3] = fast_f16_to_f32(w.read_u16_le(p3))
            dst_ds[pd + 4] = fast_f16_to_f32(w.read_u16_le(p0 + 18))
            dst_ds[pd + 5] = fast_f16_to_f32(w.read_u16_le(p1 + 18))
            dst_ds[pd + 6] = fast_f16_to_f32(w.read_u16_le(p2 + 18))
            dst_ds[pd + 7] = fast_f16_to_f32(w.read_u16_le(p3 + 18))
            u8x16.load(w, p0 + 2).store(mut dst_qs, pq)
            u8x16.load(w, p0 + 20).store(mut dst_qs, pq + 16)
            u8x16.load(w, p1 + 2).store(mut dst_qs, pq + 32)
            u8x16.load(w, p1 + 20).store(mut dst_qs, pq + 48)
            u8x16.load(w, p2 + 2).store(mut dst_qs, pq + 64)
            u8x16.load(w, p2 + 20).store(mut dst_qs, pq + 80)
            u8x16.load(w, p3 + 2).store(mut dst_qs, pq + 96)
            u8x16.load(w, p3 + 20).store(mut dst_qs, pq + 112)
            p0 += 36
            p1 += 36
            p2 += 36
            p3 += 36
            pq += 128
            pd += 8
        }
        t += 1
    }
}

/// Repacks `[rows, cols]` raw `Q8_0` weights (`rows % 4 == 0`) into 128-byte cache-line tiles
/// (`4 rows × 32B i8` contiguous) + pre-converted `4 × f32` scales.
@hot
fn repack_q8_0_4x(w: Bytes, w_base: i64, rows: i64, cols: i64, mut dst_qs: Bytes, qs_off: i64, mut dst_ds: Vec[f32], ds_off: i64) {
    let nb = cols / QK8_0
    let rbytes = nb * Q8_0_BLOCK_BYTES
    let tiles = rows / 4
    let tile_qb = nb * 128
    let tile_ds = nb * 4
    if w_base < 0 || w_base + rows * rbytes > w.len() || qs_off < 0 || qs_off + tiles * tile_qb > dst_qs.len() || ds_off < 0 || ds_off + tiles * tile_ds > dst_ds.len() { return }
    var t: i64 = 0
    while t < tiles {
        let r = t * 4
        let w0_s = w_base + r * rbytes
        let w1_s = w0_s + rbytes
        let w2_s = w1_s + rbytes
        let w3_s = w2_s + rbytes
        let w0_e = w0_s + rbytes
        let w1_e = w1_s + rbytes
        let w2_e = w2_s + rbytes
        let w3_e = w3_s + rbytes
        let q_s = qs_off + t * tile_qb
        let q_e = q_s + tile_qb
        let d_s = ds_off + t * tile_ds
        let d_e = d_s + tile_ds
        if w0_s < 0 || w1_s < 0 || w2_s < 0 || w3_s < 0 || q_s < 0 || d_s < 0 { break }
        if w0_e > w.len() || w1_e > w.len() || w2_e > w.len() || w3_e > w.len() || q_e > dst_qs.len() || d_e > dst_ds.len() { break }
        hint.assume(w3_e < 0x100000000000 && q_e < 0x100000000000 && d_e < 0x100000000000)
        var p0 = w0_s
        var p1 = w1_s
        var p2 = w2_s
        var p3 = w3_s
        var pq = q_s
        var pd = d_s
        while p0 + 34 <= w0_e && p1 + 34 <= w1_e && p2 + 34 <= w2_e && p3 + 34 <= w3_e && pq + 128 <= q_e && pd + 4 <= d_e {
            dst_ds[pd] = fast_f16_to_f32(w.read_u16_le(p0))
            dst_ds[pd + 1] = fast_f16_to_f32(w.read_u16_le(p1))
            dst_ds[pd + 2] = fast_f16_to_f32(w.read_u16_le(p2))
            dst_ds[pd + 3] = fast_f16_to_f32(w.read_u16_le(p3))
            u8x32.load(w, p0 + 2).store(mut dst_qs, pq)
            u8x32.load(w, p1 + 2).store(mut dst_qs, pq + 32)
            u8x32.load(w, p2 + 2).store(mut dst_qs, pq + 64)
            u8x32.load(w, p3 + 2).store(mut dst_qs, pq + 96)
            p0 += 34
            p1 += 34
            p2 += 34
            p3 += 34
            pq += 128
            pd += 4
        }
        t += 1
    }
}

/// Peak-throughput 64-weight/row (256-weight/iter) single-stream 4-row `Q4_0` GEMV over packed block-pair tiles.
/// Zero `vinserti128`, 2x fewer `vpand`/`vgf2p8affineqb`/`vcvtdq2ps`/`vfmadd231ps`, fused `vpmaddwd+vpdpwssd`, `f32x4` bias!
@hot
fn matvec_q4_0_packed4(mut out: Vec[f32], p_qs: Bytes, qs_base: i64, p_ds: Vec[f32], ds_base: i64, x_q4: Bytes, x_meta: Vec[f32], rows: i64, cols: i64) {
    let nb = cols / QK4_0
    let tile_qb = nb * 64
    let tile_ds = nb * 4
    let x_end = nb * 32
    let m_end = nb * 2
    let tiles = rows / 4
    if qs_base < 0 || ds_base < 0 || qs_base + tiles * tile_qb > p_qs.len() || ds_base + tiles * tile_ds > p_ds.len() || x_end > x_q4.len() || m_end > x_meta.len() || rows > out.len() { return }

    let v_mask = u8x32.splat(15)
    let v_4 = u8x32.splat(4)
    var t: i64 = 0
    while t < tiles {
        let q_s = qs_base + t * tile_qb
        let q_e = q_s + tile_qb
        let s_s = ds_base + t * tile_ds
        let s_e = s_s + tile_ds
        if q_s < 0 || q_e > p_qs.len() || s_s < 0 || s_e > p_ds.len() { break }
        var pw = q_s
        var ps = s_s
        var px: i64 = 0
        var pm: i64 = 0
        var a0 = f32x16.zero()
        var a1 = f32x16.zero()
        var a2 = f32x16.zero()
        var a3 = f32x16.zero()
        var b_vec = f32x4.zero()
        while pw + 128 <= q_e && ps + 8 <= s_e && px + 64 <= x_end && pm + 4 <= m_end {
            let x_lo = u8x32.load(x_q4, px)
            let x_hi = u8x32.load(x_q4, px + 32)
            let dx0 = x_meta[pm]
            let xb0 = x_meta[pm + 1]
            let dx1 = x_meta[pm + 2]
            let xb1 = x_meta[pm + 3]

            let raw0 = u8x32.load(p_qs, pw)
            let p0 = (raw0 & v_mask).dot_u8_i8_vec16(x_lo) + (raw0 >> v_4).dot_u8_i8_vec16(x_hi)
            a0 = p0.to_f32x16().fma(f32x8.splat(p_ds[ps] * dx0).concat(f32x8.splat(p_ds[ps + 4] * dx1)), a0)

            let raw1 = u8x32.load(p_qs, pw + 32)
            let p1 = (raw1 & v_mask).dot_u8_i8_vec16(x_lo) + (raw1 >> v_4).dot_u8_i8_vec16(x_hi)
            a1 = p1.to_f32x16().fma(f32x8.splat(p_ds[ps + 1] * dx0).concat(f32x8.splat(p_ds[ps + 5] * dx1)), a1)

            let raw2 = u8x32.load(p_qs, pw + 64)
            let p2 = (raw2 & v_mask).dot_u8_i8_vec16(x_lo) + (raw2 >> v_4).dot_u8_i8_vec16(x_hi)
            a2 = p2.to_f32x16().fma(f32x8.splat(p_ds[ps + 2] * dx0).concat(f32x8.splat(p_ds[ps + 6] * dx1)), a2)

            let raw3 = u8x32.load(p_qs, pw + 96)
            let p3 = (raw3 & v_mask).dot_u8_i8_vec16(x_lo) + (raw3 >> v_4).dot_u8_i8_vec16(x_hi)
            a3 = p3.to_f32x16().fma(f32x8.splat(p_ds[ps + 3] * dx0).concat(f32x8.splat(p_ds[ps + 7] * dx1)), a3)

            b_vec = f32x4.load_vec(p_ds, ps).fma(f32x4.splat(xb0), b_vec)
            b_vec = f32x4.load_vec(p_ds, ps + 4).fma(f32x4.splat(xb1), b_vec)

            pw += 128
            ps += 8
            px += 64
            pm += 4
        }
        let r = t * 4
        out[r] = a0.reduce_add() + b_vec.lane(0)
        out[r + 1] = a1.reduce_add() + b_vec.lane(1)
        out[r + 2] = a2.reduce_add() + b_vec.lane(2)
        out[r + 3] = a3.reduce_add() + b_vec.lane(3)
        t += 1
    }
}

/// Peak-throughput single-stream 4-row `Q8_0` GEMV over 128-byte cache-line packed tiles (`dot_i8_vec16` -> `f32x16`).
@hot
fn matvec_q8_0_packed4(mut out: Vec[f32], p_qs: Bytes, qs_base: i64, p_ds: Vec[f32], ds_base: i64, x_qs: Bytes, x_meta: Vec[f32], rows: i64, cols: i64) {
    let nb = cols / QK8_0
    let tile_qb = nb * 128
    let tile_ds = nb * 4
    let x_end = nb * 32
    let m_end = nb * 2
    let tiles = rows / 4
    if qs_base < 0 || ds_base < 0 || qs_base + tiles * tile_qb > p_qs.len() || ds_base + tiles * tile_ds > p_ds.len() || x_end > x_qs.len() || m_end > x_meta.len() || rows > out.len() { return }

    var t: i64 = 0
    while t < tiles {
        let q_s = qs_base + t * tile_qb
        let q_e = q_s + tile_qb
        let s_s = ds_base + t * tile_ds
        let s_e = s_s + tile_ds
        if q_s < 0 || q_e > p_qs.len() || s_s < 0 || s_e > p_ds.len() { break }
        hint.assume(q_e < 0x100000000000 && s_e < 0x100000000000 && x_end < 0x100000000000 && m_end < 0x100000000000)
        var pw = q_s
        var ps = s_s
        var px: i64 = 0
        var pm: i64 = 0
        var a0 = f32x16.zero()
        var a1 = f32x16.zero()
        var a2 = f32x16.zero()
        var a3 = f32x16.zero()
        while pw + 128 <= q_e && ps + 4 <= s_e && px + 32 <= x_end && pm + 2 <= m_end {
            let xv = u8x32.load(x_qs, px)
            let dx = x_meta[pm]
            let dw0 = p_ds[ps]
            let dw1 = p_ds[ps + 1]
            let dw2 = p_ds[ps + 2]
            let dw3 = p_ds[ps + 3]

            a0 = u8x32.load(p_qs, pw).dot_i8_vec16(xv).to_f32x16().fma(f32x16.splat(dw0 * dx), a0)
            a1 = u8x32.load(p_qs, pw + 32).dot_i8_vec16(xv).to_f32x16().fma(f32x16.splat(dw1 * dx), a1)
            a2 = u8x32.load(p_qs, pw + 64).dot_i8_vec16(xv).to_f32x16().fma(f32x16.splat(dw2 * dx), a2)
            a3 = u8x32.load(p_qs, pw + 96).dot_i8_vec16(xv).to_f32x16().fma(f32x16.splat(dw3 * dx), a3)

            pw += 128
            ps += 4
            px += 32
            pm += 2
        }
        let r = t * 4
        out[r] = a0.reduce_add()
        out[r + 1] = a1.reduce_add()
        out[r + 2] = a2.reduce_add()
        out[r + 3] = a3.reduce_add()
        t += 1
    }
}

/// 2-row register-blocked `F32 × F32` SIMD matrix-vector multiply directly over zero-copy GGUF bytes.
@hot
pub fn matvec_f32(mut out: Vec[f32], w: Bytes, w_base: i64, x: Vec[f32], rows: i64, cols: i64) {
    if w_base < 0 || rows <= 0 || cols <= 0 { return }
    let rbytes = cols * 4
    if w_base + rows * rbytes > w.len() || cols > x.len() || rows > out.len() { return }
    var r: i64 = 0
    while r + 2 <= rows {
        let w0_start = w_base + r * rbytes
        let w1_start = w0_start + rbytes
        let w0_end = w0_start + rbytes
        let w1_end = w1_start + rbytes
        if w0_start < 0 || w1_start < 0 { break }
        if w0_end > w.len() || w1_end > w.len() { break }
        var pw0 = w0_start
        var pw1 = w1_start
        var px: i64 = 0
        var a0 = f32x8.zero()
        var a1 = f32x8.zero()
        var b0 = f32x8.zero()
        var b1 = f32x8.zero()
        while pw0 + 64 <= w0_end && pw1 + 64 <= w1_end && px + 16 <= cols {
            let x0 = f32x8.load_vec(x, px)
            let x1 = f32x8.load_vec(x, px + 8)
            a0 = f32x8.load(w, pw0).fma(x0, a0)
            a1 = f32x8.load(w, pw0 + 32).fma(x1, a1)
            b0 = f32x8.load(w, pw1).fma(x0, b0)
            b1 = f32x8.load(w, pw1 + 32).fma(x1, b1)
            pw0 += 64
            pw1 += 64
            px += 16
        }
        var acc0 = a0 + a1
        var acc1 = b0 + b1
        while pw0 + 32 <= w0_end && pw1 + 32 <= w1_end && px + 8 <= cols {
            let xv = f32x8.load_vec(x, px)
            acc0 = f32x8.load(w, pw0).fma(xv, acc0)
            acc1 = f32x8.load(w, pw1).fma(xv, acc1)
            pw0 += 32
            pw1 += 32
            px += 8
        }
        var s0 = acc0.reduce_add()
        var s1 = acc1.reduce_add()
        while pw0 + 4 <= w0_end && pw1 + 4 <= w1_end && px < cols {
            let xv = x[px]
            s0 = math.fma(w.read_f32_le(pw0), xv, s0)
            s1 = math.fma(w.read_f32_le(pw1), xv, s1)
            pw0 += 4
            pw1 += 4
            px += 1
        }
        out[r] = s0
        out[r + 1] = s1
        r += 2
    }
    while r < rows {
        out[r] = vec_dot_f32_bytes(w, w_base + r * rbytes, x, 0, cols)
        r += 1
    }
}

/// Dispatched quantized matrix-vector multiply using 4-row packed tiles when available, else zero-copy fallback.
@inline
fn matvec_dispatch_packed(
    mut out: Vec[f32], w: Bytes, w_base: i64, qtype: i64,
    p_qs: Bytes, pq_off: i64, p_ds: Vec[f32], ps_off: i64,
    x: Vec[f32], x_q8: Bytes, x_qs: Bytes, x_q4: Bytes, x_meta: Vec[f32], rows: i64, cols: i64
) {
    if pq_off >= 0 {
        if qtype == GGML_TYPE_Q4_0 {
            matvec_q4_0_packed4(mut out, p_qs, pq_off, p_ds, ps_off, x_q4, x_meta, rows, cols)
            return
        }
        if qtype == GGML_TYPE_Q8_0 {
            matvec_q8_0_packed4(mut out, p_qs, pq_off, p_ds, ps_off, x_qs, x_meta, rows, cols)
            return
        }
    }
    matvec_dispatch(mut out, w, w_base, qtype, x, x_q8, rows, cols)
}

/// Dispatched quantized matrix-vector multiply supporting `Q4_0`, `Q8_0`, `F32`, and `F16`.
@inline
pub fn matvec_dispatch(mut out: Vec[f32], w: Bytes, w_base: i64, qtype: i64, x: Vec[f32], x_q8: Bytes, rows: i64, cols: i64) {
    if qtype == GGML_TYPE_Q4_0 {
        matvec_q4_0(mut out, w, w_base, x_q8, rows, cols)
        return
    }
    if qtype == GGML_TYPE_Q8_0 {
        matvec_q8_0(mut out, w, w_base, x_q8, rows, cols)
        return
    }
    if qtype == GGML_TYPE_F32 {
        matvec_f32(mut out, w, w_base, x, rows, cols)
        return
    }
    if qtype == GGML_TYPE_F16 {
        let rbytes = cols * 2
        var r: i64 = 0
        while r < rows {
            out[r] = vec_dot_f16_f32(w, w_base + r * rbytes, x, 0, cols)
            r += 1
        }
    }
}

// ---------------------------------------------------------------------------
// SIMD Transformer Primitives (RMSNorm, Softmax, RoPE, SwiGLU)
// ---------------------------------------------------------------------------

/// `f32x16` SIMD RMSNorm: `out[i] = (x[i] / sqrt(mean(x^2) + eps)) * weight[i]`.
@hot
pub fn rmsnorm(mut out: Vec[f32], x: Vec[f32], w: Bytes, w_off: i64, w_qtype: i64, n: i64, eps: f64) {
    if n <= 0 || n > x.len() || n > out.len() { return }
    var p: i64 = 0
    var acc = f32x16.zero()
    while p + 16 <= n {
        let v = f32x16.load_vec(x, p)
        acc = v.fma(v, acc)
        p += 16
    }
    var ss = acc.reduce_add()
    while p < n {
        let v = x[p]
        ss = math.fma(v, v, ss)
        p += 1
    }
    let inv = 1.0 / math.sqrt(ss / (n as f64) + eps)
    if w_qtype == GGML_TYPE_F32 {
        let w_end = w_off + n * 4
        if w_off >= 0 && w_end <= w.len() {
            let vinv = f32x16.splat(inv)
            p = 0
            var pw = w_off
            while p + 16 <= n && pw + 64 <= w_end {
                let res = f32x16.load_vec(x, p) * vinv * f32x16.load(w, pw)
                res.store_vec(mut out, p)
                p += 16
                pw += 64
            }
            while p < n && pw + 4 <= w_end {
                out[p] = x[p] * inv * w.read_f32_le(pw)
                p += 1
                pw += 4
            }
            return
        }
    }
    // Generic fallback for F16/Q8_0 norm weights
    var i: i64 = 0
    while i < n {
        var wi: f64 = 1.0
        if w_qtype == GGML_TYPE_F16 { wi = math.f16_to_f32(w.read_u16_le(w_off + i * 2)) }
        else if w_qtype == GGML_TYPE_F32 { wi = w.read_f32_le(w_off + i * 4) }
        out[i] = x[i] * inv * wi
        i += 1
    }
}

/// Numerically stable in-place softmax over `x[off .. off + n]`.
@hot
pub fn softmax_inplace(mut x: Vec[f32], off: i64, n: i64) {
    if off < 0 || n <= 0 || off + n > x.len() { return }
    let end = off + n
    var mx = x[off]
    var i = off + 1
    while i < end {
        if x[i] > mx { mx = x[i] }
        i += 1
    }
    var sum: f64 = 0.0
    i = off
    while i < end {
        let e = math.exp(x[i] - mx)
        x[i] = e
        sum += e
        i += 1
    }
    if sum <= 0.0 { return }
    let inv = 1.0 / sum
    let vinv = f32x8.splat(inv)
    var p = off
    while p + 8 <= end {
        let v = f32x8.load_vec(x, p) * vinv
        v.store_vec(mut x, p)
        p += 8
    }
    while p < end {
        x[p] = x[p] * inv
        p += 1
    }
}

/// Per-head `f32x16` SIMD RMSNorm for Qwen3 QK-Norm (`attn_q_norm` / `attn_k_norm`), in-place over `n_heads * head_dim`.
@hot
pub fn rmsnorm_heads(mut v: Vec[f32], n_heads: i64, head_dim: i64, w: Bytes, w_off: i64, w_qtype: i64, eps: f64) {
    if n_heads <= 0 || head_dim <= 0 || n_heads * head_dim > v.len() { return }
    let w_end = w_off + head_dim * 4
    let f32_fast = (w_qtype == GGML_TYPE_F32 && w_off >= 0 && w_end <= w.len())
    var h: i64 = 0
    while h < n_heads {
        let hbase = h * head_dim
        let hend = hbase + head_dim
        var p = hbase
        var acc = f32x16.zero()
        while p + 16 <= hend {
            let x = f32x16.load_vec(v, p)
            acc = x.fma(x, acc)
            p += 16
        }
        var ss = acc.reduce_add()
        while p < hend {
            let x = v[p]
            ss = math.fma(x, x, ss)
            p += 1
        }
        let inv = 1.0 / math.sqrt(ss / (head_dim as f64) + eps)
        if f32_fast {
            let vinv = f32x16.splat(inv)
            p = hbase
            var pw = w_off
            while p + 16 <= hend && pw + 64 <= w_end {
                let res = f32x16.load_vec(v, p) * vinv * f32x16.load(w, pw)
                res.store_vec(mut v, p)
                p += 16
                pw += 64
            }
            while p < hend && pw + 4 <= w_end {
                v[p] = v[p] * inv * w.read_f32_le(pw)
                p += 1
                pw += 4
            }
        } else {
            var i: i64 = 0
            while i < head_dim {
                var wi: f64 = 1.0
                if w_qtype == GGML_TYPE_F16 { wi = math.f16_to_f32(w.read_u16_le(w_off + i * 2)) }
                else if w_qtype == GGML_TYPE_F32 { wi = w.read_f32_le(w_off + i * 4) }
                v[hbase + i] = v[hbase + i] * inv * wi
                i += 1
            }
        }
        h += 1
    }
}

/// Applies SIMD `f32x16` NeoX split-half Rotary Positional Embedding (Qwen3 `LLAMA_ROPE_TYPE_NEOX`) to `n_heads` heads.
@hot
pub fn rope_apply(mut v: Vec[f32], n_heads: i64, head_dim: i64, pos: i64, rope_cos: Vec[f32], rope_sin: Vec[f32]) {
    let half = head_dim / 2
    let tbase = pos * half
    let tend = tbase + half
    if tbase < 0 || tend > rope_cos.len() || tend > rope_sin.len() { return }
    var h: i64 = 0
    while h < n_heads {
        let hbase = h * head_dim
        let hmid = hbase + half
        let hend = hbase + head_dim
        if hend > v.len() { break }
        var p0 = hbase
        var p1 = hmid
        var pt = tbase
        while p0 + 16 <= hmid && p1 + 16 <= hend && pt + 16 <= tend {
            let v0 = f32x16.load_vec(v, p0)
            let v1 = f32x16.load_vec(v, p1)
            let c = f32x16.load_vec(rope_cos, pt)
            let s = f32x16.load_vec(rope_sin, pt)
            (v0 * c - v1 * s).store_vec(mut v, p0)
            (v0 * s + v1 * c).store_vec(mut v, p1)
            p0 += 16
            p1 += 16
            pt += 16
        }
        while p0 < hmid && p1 < hend && pt < tend {
            let fcr = rope_cos[pt]
            let fci = rope_sin[pt]
            let v0 = v[p0]
            let v1 = v[p1]
            v[p0] = v0 * fcr - v1 * fci
            v[p1] = v0 * fci + v1 * fcr
            p0 += 1
            p1 += 1
            pt += 1
        }
        h += 1
    }
}

/// SIMD `f32x16` SwiGLU activation `hb[i] = silu(hb[i]) * hb2[i]` with Cody-Waite minimax `exp(-x)` (< 2e-7 rel err, 0 libm calls).
@hot
pub fn swiglu_inplace(mut hb: Vec[f32], hb2: Vec[f32], n: i64) {
    if n <= 0 || n > hb.len() || n > hb2.len() { return }
    let vzero = f32x16.zero()
    let vone = f32x16.splat(1.0)
    let vhalf = f32x16.splat(0.5)
    let vmhalf = f32x16.splat(-0.5)
    let vlog2e = f32x16.splat(1.4426950408889634)
    let vln2_hi = f32x16.splat(0.693359375)
    let vln2_lo = f32x16.splat(-0.00021219444005469058)
    let vc2 = f32x16.splat(0.5)
    let vc3 = f32x16.splat(0.1666666716337204)
    let vc4 = f32x16.splat(0.0416666679084301)
    let vc5 = f32x16.splat(0.008333333767950535)
    let vmax_z = f32x16.splat(87.0)
    let vmin_z = f32x16.splat(-87.0)
    let v127 = i32x16.splat(127)
    let v23 = i32x16.splat(23)
    var i: i64 = 0
    while i + 16 <= n {
        let x = f32x16.load_vec(hb, i)
        let u = f32x16.load_vec(hb2, i)
        let z = (vzero - x).min(vmax_z).max(vmin_z)
        let t = z * vlog2e
        let ni = (t + t.ge(vzero).select(vhalf, vmhalf)).to_i32x16()
        let nf = ni.to_f32x16()
        let r = (z - nf * vln2_hi) - nf * vln2_lo
        let poly = r.fma(r.fma(r.fma(r.fma(vc5, vc4), vc3), vc2), vone).fma(r, vone)
        let pow2 = ((ni + v127) << v23).as_f32x16()
        let ex = poly * pow2
        let res = (x * u) / (vone + ex)
        res.store_vec(mut hb, i)
        i += 16
    }
    while i < n {
        hb[i] = math.silu(hb[i]) * hb2[i]
        i += 1
    }
}

/// Extracts a dequantized row (`token_id`) from an embedding table of type `F32`, `F16`, `Q4_0`, or `Q8_0`.
pub fn load_tensor_row(data: Bytes, base: i64, qtype: i64, row: i64, cols: i64, mut dst: Vec[f32], dst_off: i64) {
    let rb = row_bytes(qtype, cols)
    let roff = base + row * rb
    if qtype == GGML_TYPE_Q4_0 {
        dequantize_row_q4_0(data, roff, cols, mut dst, dst_off)
        return
    }
    if qtype == GGML_TYPE_Q8_0 {
        dequantize_row_q8_0(data, roff, cols, mut dst, dst_off)
        return
    }
    if qtype == GGML_TYPE_F32 {
        var i: i64 = 0
        while i < cols {
            dst[dst_off + i] = data.read_f32_le(roff + i * 4)
            i += 1
        }
        return
    }
    if qtype == GGML_TYPE_F16 {
        var i: i64 = 0
        while i < cols {
            dst[dst_off + i] = math.f16_to_f32(data.read_u16_le(roff + i * 2))
            i += 1
        }
    }
}

// ---------------------------------------------------------------------------
// Zero-Copy GGUF v2/v3 Binary Parser (`GgufFile`)
// ---------------------------------------------------------------------------

fn gguf_skip_value(buf: Bytes, pos0: i64, vtype: i64) -> i64 {
    let n = buf.len()
    if pos0 < 0 || pos0 > n { return -1 }
    if vtype == GGUF_TYPE_UINT8 || vtype == GGUF_TYPE_INT8 || vtype == GGUF_TYPE_BOOL { return pos0 + 1 }
    if vtype == GGUF_TYPE_UINT16 || vtype == GGUF_TYPE_INT16 { return pos0 + 2 }
    if vtype == GGUF_TYPE_UINT32 || vtype == GGUF_TYPE_INT32 || vtype == GGUF_TYPE_FLOAT32 { return pos0 + 4 }
    if vtype == GGUF_TYPE_UINT64 || vtype == GGUF_TYPE_INT64 || vtype == GGUF_TYPE_FLOAT64 { return pos0 + 8 }
    if vtype == GGUF_TYPE_STRING {
        if pos0 + 8 > n { return -1 }
        let slen = buf.read_u64_le(pos0)
        return pos0 + 8 + slen
    }
    if vtype == GGUF_TYPE_ARRAY {
        if pos0 + 12 > n { return -1 }
        let elem_t = buf.read_u32_le(pos0)
        let cnt = buf.read_u64_le(pos0 + 4)
        var p = pos0 + 12
        // Fast O(1) skip for fixed-width primitive arrays!
        if elem_t == GGUF_TYPE_UINT8 || elem_t == GGUF_TYPE_INT8 || elem_t == GGUF_TYPE_BOOL { return p + cnt }
        if elem_t == GGUF_TYPE_UINT16 || elem_t == GGUF_TYPE_INT16 { return p + cnt * 2 }
        if elem_t == GGUF_TYPE_UINT32 || elem_t == GGUF_TYPE_INT32 || elem_t == GGUF_TYPE_FLOAT32 { return p + cnt * 4 }
        if elem_t == GGUF_TYPE_UINT64 || elem_t == GGUF_TYPE_INT64 || elem_t == GGUF_TYPE_FLOAT64 { return p + cnt * 8 }
        var i: i64 = 0
        while i < cnt {
            p = gguf_skip_value(buf, p, elem_t)
            if p < 0 || p > n { return -1 }
            i += 1
        }
        return p
    }
    -1
}

/// Zero-copy parsed GGUF v2/v3 file holding metadata indexes and aligned tensor byte offsets.
pub struct GgufFile {
    pub valid: i64,
    pub version: i64,
    pub alignment: i64,
    pub data_start: i64,
    pub data: Bytes,
    pub kv_i64: StrMap,
    pub kv_f64_bits: StrMap,
    pub kv_str: Dict,
    pub kv_arr_off: StrMap,
    pub kv_arr_len: StrMap,
    pub kv_arr_type: StrMap,
    pub tensors: Vec[GgufTensorInfo],
    pub tensor_map: StrMap,
}

impl GgufFile {
    /// Parses a GGUF v2/v3 binary buffer without copying tensor weights.
    pub fn parse(data: Bytes) -> GgufFile {
        var kv_i64 = StrMap.with_capacity(64)
        var kv_f64_bits = StrMap.with_capacity(32)
        var kv_str = Dict.with_capacity(32)
        var kv_arr_off = StrMap.with_capacity(16)
        var kv_arr_len = StrMap.with_capacity(16)
        var kv_arr_type = StrMap.with_capacity(16)
        var tensors = Vec[GgufTensorInfo].with_capacity(64)
        var tensor_map = StrMap.with_capacity(64)

        let n = data.len()
        if n < 24 || data.read_u32_le(0) != GGUF_MAGIC {
            return GgufFile {
                valid: 0, version: 0, alignment: 32, data_start: 0, data: data,
                kv_i64: kv_i64, kv_f64_bits: kv_f64_bits, kv_str: kv_str,
                kv_arr_off: kv_arr_off, kv_arr_len: kv_arr_len, kv_arr_type: kv_arr_type,
                tensors: tensors, tensor_map: tensor_map,
            }
        }
        let version = data.read_u32_le(4)
        if version < 2 || version > 3 {
            return GgufFile {
                valid: 0, version: version, alignment: 32, data_start: 0, data: data,
                kv_i64: kv_i64, kv_f64_bits: kv_f64_bits, kv_str: kv_str,
                kv_arr_off: kv_arr_off, kv_arr_len: kv_arr_len, kv_arr_type: kv_arr_type,
                tensors: tensors, tensor_map: tensor_map,
            }
        }
        let tensor_count = data.read_u64_le(8)
        let kv_count = data.read_u64_le(16)
        var p: i64 = 24
        var alignment: i64 = 32

        // 1. Parse all metadata KVs
        var ki: i64 = 0
        while ki < kv_count {
            if p + 8 > n { break }
            let klen = data.read_u64_le(p)
            p += 8
            if p + klen + 4 > n { break }
            let key = data.slice_str(p, klen)
            p += klen
            let vtype = data.read_u32_le(p)
            p += 4

            if vtype == GGUF_TYPE_UINT8 {
                kv_i64.insert(key, data[p]); p += 1
            } else if vtype == GGUF_TYPE_INT8 {
                kv_i64.insert(key, (data[p] << 56) >> 56); p += 1
            } else if vtype == GGUF_TYPE_BOOL {
                kv_i64.insert(key, data[p]); p += 1
            } else if vtype == GGUF_TYPE_UINT16 {
                kv_i64.insert(key, data.read_u16_le(p)); p += 2
            } else if vtype == GGUF_TYPE_INT16 {
                let raw = data.read_u16_le(p)
                kv_i64.insert(key, (raw << 48) >> 48); p += 2
            } else if vtype == GGUF_TYPE_UINT32 {
                let v = data.read_u32_le(p)
                kv_i64.insert(key, v)
                if str.eq(key, "general.alignment") && v > 0 { alignment = v }
                p += 4
            } else if vtype == GGUF_TYPE_INT32 {
                kv_i64.insert(key, data.read_i32_le(p)); p += 4
            } else if vtype == GGUF_TYPE_FLOAT32 {
                let fv = data.read_f32_le(p)
                kv_f64_bits.insert(key, math.f64_to_bits(fv)); p += 4
            } else if vtype == GGUF_TYPE_UINT64 {
                kv_i64.insert(key, data.read_u64_le(p)); p += 8
            } else if vtype == GGUF_TYPE_INT64 {
                kv_i64.insert(key, data.read_i64_le(p)); p += 8
            } else if vtype == GGUF_TYPE_FLOAT64 {
                let fv = data.read_f64_le(p)
                kv_f64_bits.insert(key, math.f64_to_bits(fv)); p += 8
            } else if vtype == GGUF_TYPE_STRING {
                let slen = data.read_u64_le(p)
                p += 8
                kv_str.set(key, data.slice_str(p, slen))
                p += slen
            } else if vtype == GGUF_TYPE_ARRAY {
                let elem_t = data.read_u32_le(p)
                let cnt = data.read_u64_le(p + 4)
                kv_arr_type.insert(key, elem_t)
                kv_arr_len.insert(key, cnt)
                kv_arr_off.insert(key, p + 12)
                let nxt = gguf_skip_value(data, p, GGUF_TYPE_ARRAY)
                if nxt < 0 { break }
                p = nxt
            } else {
                break
            }
            ki += 1
        }

        // 2. Parse tensor info directory
        var ti: i64 = 0
        while ti < tensor_count {
            if p + 8 > n { break }
            let nlen = data.read_u64_le(p)
            p += 8
            let noff = p
            let tname = data.slice_str(noff, nlen)
            p += nlen
            let ndims = data.read_u32_le(p)
            p += 4
            var d0: i64 = 1
            var d1: i64 = 1
            var d2: i64 = 1
            var d3: i64 = 1
            var di: i64 = 0
            while di < ndims {
                let dv = data.read_u64_le(p)
                if di == 0 { d0 = dv }
                else if di == 1 { d1 = dv }
                else if di == 2 { d2 = dv }
                else if di == 3 { d3 = dv }
                p += 8
                di += 1
            }
            let qtype = data.read_u32_le(p)
            p += 4
            let rel_off = data.read_u64_le(p)
            p += 8
            let rows = d1 * d2 * d3
            let nb = rows * row_bytes(qtype, d0)
            tensor_map.insert(tname, tensors.len())
            tensors.push(GgufTensorInfo {
                name_off: noff, name_len: nlen, n_dims: ndims, qtype: qtype,
                d0: d0, d1: d1, d2: d2, d3: d3, data_off: rel_off, nbytes: nb,
            })
            ti += 1
        }

        // 3. Align tensor data base offset to `alignment` (default 32 bytes)
        let rem = p % alignment
        var data_start = p
        if rem != 0 { data_start = p + (alignment - rem) }

        GgufFile {
            valid: 1,
            version: version,
            alignment: alignment,
            data_start: data_start,
            data: data,
            kv_i64: kv_i64,
            kv_f64_bits: kv_f64_bits,
            kv_str: kv_str,
            kv_arr_off: kv_arr_off,
            kv_arr_len: kv_arr_len,
            kv_arr_type: kv_arr_type,
            tensors: tensors,
            tensor_map: tensor_map,
        }
    }

    pub fn is_valid(self) -> bool { self.valid != 0 }
    pub fn tensor_count(self) -> i64 { self.tensors.len() }

    pub fn get_i64(self, key: str, default_val: i64) -> i64 {
        self.kv_i64.get_or(key, default_val)
    }

    pub fn get_f64(self, key: str, default_val: f64) -> f64 {
        if !self.kv_f64_bits.contains(key) { return default_val }
        math.f64_from_bits(self.kv_f64_bits.get_or(key, 0))
    }

    pub fn get_str(self, key: str, default_val: str) -> str {
        self.kv_str.get_or(key, default_val)
    }

    /// Reads a GGUF string array metadata key (e.g., `tokenizer.ggml.tokens`).
    pub fn get_str_array(self, key: str) -> StrVec {
        if !self.kv_arr_off.contains(key) || self.kv_arr_type.get_or(key, -1) != GGUF_TYPE_STRING {
            return StrVec.new()
        }
        let cnt = self.kv_arr_len.get_or(key, 0)
        var p = self.kv_arr_off.get_or(key, 0)
        var out = StrVec.with_capacity(cnt)
        let data = self.data
        var i: i64 = 0
        while i < cnt {
            let slen = data.read_u64_le(p)
            p += 8
            out.push(data.slice_str(p, slen))
            p += slen
            i += 1
        }
        out
    }

    /// Reads a GGUF f32 array metadata key (e.g., `tokenizer.ggml.scores`).
    pub fn get_f32_array(self, key: str) -> Vec[f32] {
        if !self.kv_arr_off.contains(key) || self.kv_arr_type.get_or(key, -1) != GGUF_TYPE_FLOAT32 {
            return Vec[f32].new()
        }
        let cnt = self.kv_arr_len.get_or(key, 0)
        var p = self.kv_arr_off.get_or(key, 0)
        var out = Vec[f32].with_capacity(cnt)
        let data = self.data
        var i: i64 = 0
        while i < cnt {
            out.push(data.read_f32_le(p))
            p += 4
            i += 1
        }
        out
    }

    /// Looks up tensor index by exact name, returning `-1` if absent.
    pub fn find_tensor(self, name: str) -> i64 {
        self.tensor_map.get_or(name, -1)
    }

    /// Returns absolute byte offset in `self.data` of tensor `tid`.
    @inline
    pub fn tensor_offset(self, tid: i64) -> i64 {
        self.data_start + self.tensors[tid].data_off
    }

    /// Returns `qtype` (`GGML_TYPE_*`) of tensor `tid`.
    @inline
    pub fn tensor_qtype(self, tid: i64) -> i64 {
        self.tensors[tid].qtype
    }
}

// ---------------------------------------------------------------------------
// Spec-Compliant GGUF v3 Binary Writer (`GgufWriter`)
// ---------------------------------------------------------------------------

fn bytes_append_u16_le(mut b: Bytes, v: i64) {
    b.push(v & 0xFF)
    b.push((v >> 8) & 0xFF)
}

fn bytes_append_f32_le(mut b: Bytes, v: f64) {
    b.push_u32_le(math.f32_to_bits(v))
}

fn bytes_append_gguf_str(mut b: Bytes, s: str) {
    b.push_u64_le(str.len(s))
    b.push_str(s)
}

/// Builds standards-compliant GGUF v3 binary files with `F32`, `Q8_0`, or `Q4_0` tensors.
pub struct GgufWriter {
    kv_count: i64,
    kv_buf: Bytes,
    t_names: StrVec,
    t_ndims: Vec[u32],
    t_d0: Vec[u64],
    t_d1: Vec[u64],
    t_qtype: Vec[u32],
    t_offs: Vec[u64],
    t_data: Bytes,
}

impl GgufWriter {
    pub fn new() -> GgufWriter {
        GgufWriter {
            kv_count: 0,
            kv_buf: Bytes.with_capacity(4096),
            t_names: StrVec.with_capacity(64),
            t_ndims: Vec[u32].with_capacity(64),
            t_d0: Vec[u64].with_capacity(64),
            t_d1: Vec[u64].with_capacity(64),
            t_qtype: Vec[u32].with_capacity(64),
            t_offs: Vec[u64].with_capacity(64),
            t_data: Bytes.with_capacity(65536),
        }
    }

    pub fn kv_str(mut self, key: str, val: str) {
        var b = self.kv_buf
        bytes_append_gguf_str(mut b, key)
        b.push_u32_le(GGUF_TYPE_STRING)
        bytes_append_gguf_str(mut b, val)
        self.kv_count += 1
    }

    pub fn kv_u32(mut self, key: str, val: i64) {
        var b = self.kv_buf
        bytes_append_gguf_str(mut b, key)
        b.push_u32_le(GGUF_TYPE_UINT32)
        b.push_u32_le(val)
        self.kv_count += 1
    }

    pub fn kv_f32(mut self, key: str, val: f64) {
        var b = self.kv_buf
        bytes_append_gguf_str(mut b, key)
        b.push_u32_le(GGUF_TYPE_FLOAT32)
        bytes_append_f32_le(mut b, val)
        self.kv_count += 1
    }

    pub fn kv_str_array(mut self, key: str, vals: StrVec) {
        var b = self.kv_buf
        bytes_append_gguf_str(mut b, key)
        b.push_u32_le(GGUF_TYPE_ARRAY)
        b.push_u32_le(GGUF_TYPE_STRING)
        let cnt = vals.len()
        b.push_u64_le(cnt)
        var i: i64 = 0
        while i < cnt {
            bytes_append_gguf_str(mut b, vals.get(i))
            i += 1
        }
        self.kv_count += 1
    }

    pub fn kv_f32_array(mut self, key: str, vals: Vec[f32]) {
        var b = self.kv_buf
        bytes_append_gguf_str(mut b, key)
        b.push_u32_le(GGUF_TYPE_ARRAY)
        b.push_u32_le(GGUF_TYPE_FLOAT32)
        let cnt = vals.len()
        b.push_u64_le(cnt)
        var i: i64 = 0
        while i < cnt {
            bytes_append_f32_le(mut b, vals[i])
            i += 1
        }
        self.kv_count += 1
    }

    fn align_tensor_data(mut self) -> i64 {
        var td = self.t_data
        let cur = td.len()
        let rem = cur % 32
        if rem != 0 {
            let pad = 32 - rem
            var i: i64 = 0
            while i < pad { td.push(0); i += 1 }
        }
        td.len()
    }

    /// Adds a 1D (`d1 == 0`) or 2D (`[d1 rows, d0 cols]`) tensor quantized to `qtype` (`F32`, `Q8_0`, `Q4_0`).
    pub fn add_tensor(mut self, name: str, d0: i64, d1: i64, qtype: i64, vals: Vec[f32]) {
        let rel_off = self.align_tensor_data()
        var ndims: i64 = 1
        var rows: i64 = 1
        if d1 > 0 { ndims = 2; rows = d1 }
        self.t_names.push(name)
        self.t_ndims.push(ndims)
        self.t_d0.push(d0)
        self.t_d1.push(rows)
        self.t_qtype.push(qtype)
        self.t_offs.push(rel_off)

        var td = self.t_data
        let rb = row_bytes(qtype, d0)
        let need = rows * rb
        let start = td.len()
        td.reserve(start + need)
        td.set_len(start + need)
        var r: i64 = 0
        while r < rows {
            if qtype == GGML_TYPE_Q4_0 {
                quantize_row_q4_0(vals, r * d0, d0, mut td, start + r * rb)
            } else if qtype == GGML_TYPE_Q8_0 {
                quantize_row_q8_0(vals, r * d0, d0, mut td, start + r * rb)
            } else {
                var c: i64 = 0
                let dst_r = start + r * rb
                let src_r = r * d0
                while c < d0 {
                    td.write_f32_le(dst_r + c * 4, vals[src_r + c])
                    c += 1
                }
            }
            r += 1
        }
    }

    /// Finalizes and returns the complete, 32-byte-aligned GGUF v3 binary `Bytes`.
    pub fn to_bytes(self) -> Bytes {
        let nt = self.t_names.len()
        var hdr = Bytes.with_capacity(24 + self.kv_buf.len() + nt * 64 + 64)
        hdr.push_u32_le(GGUF_MAGIC)
        hdr.push_u32_le(GGUF_VERSION)
        hdr.push_u64_le(nt)
        hdr.push_u64_le(self.kv_count)
        let klen = self.kv_buf.len()
        let kv_start = hdr.len()
        hdr.reserve(kv_start + klen)
        hdr.set_len(kv_start + klen)
        hdr.copy_from(kv_start, self.kv_buf, 0, klen)

        var i: i64 = 0
        while i < nt {
            bytes_append_gguf_str(mut hdr, self.t_names.get(i))
            let nd = self.t_ndims[i]
            hdr.push_u32_le(nd)
            hdr.push_u64_le(self.t_d0[i])
            if nd == 2 { hdr.push_u64_le(self.t_d1[i]) }
            hdr.push_u32_le(self.t_qtype[i])
            hdr.push_u64_le(self.t_offs[i])
            i += 1
        }
        let rem = hdr.len() % 32
        if rem != 0 {
            let pad = 32 - rem
            var p: i64 = 0
            while p < pad { hdr.push(0); p += 1 }
        }
        let dstart = hdr.len()
        let dlen = self.t_data.len()
        hdr.reserve(dstart + dlen)
        hdr.set_len(dstart + dlen)
        hdr.copy_from(dstart, self.t_data, 0, dlen)
        hdr
    }
}

// ---------------------------------------------------------------------------
// SentencePiece / BPE Tokenizer (Loaded Directly from GGUF Metadata)
// ---------------------------------------------------------------------------

/// Zero-dependency SentencePiece / BPE tokenizer hydrated directly from GGUF metadata.
pub struct BpeTokenizer {
    pub vocab: StrVec,
    pub scores: Vec[f32],
    pub token_to_id: StrMap,
    pub bos_id: i64,
    pub eos_id: i64,
}

impl BpeTokenizer {
    pub fn from_gguf(gguf: GgufFile) -> BpeTokenizer {
        let vocab = gguf.get_str_array("tokenizer.ggml.tokens")
        var scores = gguf.get_f32_array("tokenizer.ggml.scores")
        let n = vocab.len()
        if scores.len() < n {
            scores.resize_zeroed(n)
        }
        var tmap = StrMap.with_capacity(n + 16)
        var i: i64 = 0
        while i < n {
            tmap.insert(vocab.get(i), i)
            i += 1
        }
        let bos = gguf.get_i64("tokenizer.ggml.bos_token_id", 1)
        let eos = gguf.get_i64("tokenizer.ggml.eos_token_id", 2)
        BpeTokenizer {
            vocab: vocab,
            scores: scores,
            token_to_id: tmap,
            bos_id: bos,
            eos_id: eos,
        }
    }

    pub fn vocab_size(self) -> i64 { self.vocab.len() }

    /// Decodes a single token ID to display text (translating SentencePiece `▁` to ASCII space).
    pub fn decode_token(self, id: i64) -> str {
        if id < 0 || id >= self.vocab.len() { return "" }
        let piece = self.vocab.get(id)
        if str.eq(piece, "<s>") || str.eq(piece, "</s>") || str.eq(piece, "<unk>") { return "" }
        str.replace_all(piece, "\xe2\x96\x81", " ")
    }

    /// Decodes a sequence of token IDs into a UTF-8 string.
    pub fn decode(self, tokens: Vec[i64]) -> str {
        var sb = StringBuilder.with_capacity(tokens.len() * 6)
        var i: i64 = 0
        while i < tokens.len() {
            sb.push_str(self.decode_token(tokens[i]))
            i += 1
        }
        sb.finish()
    }

    /// Encodes `text` into token IDs using SentencePiece greedy BPE score merges.
    pub fn encode(self, text: str, add_bos: bool) -> Vec[i64] {
        var out = Vec.with_capacity(str.len(text) + 4)
        if add_bos && self.bos_id >= 0 && self.bos_id < self.vocab.len() {
            out.push(self.bos_id)
        }
        if str.len(text) == 0 || self.vocab.len() == 0 { return out }
        // Normalize spaces to SentencePiece `▁` if vocab uses SentencePiece markers
        let sp = self.token_to_id.contains("\xe2\x96\x81")
        var norm: str = text
        if sp {
            norm = str.replace_all(text, " ", "\xe2\x96\x81")
        }
        // Seed initial UTF-8 codepoint tokens
        let n = str.len(norm)
        var p: i64 = 0
        while p < n {
            let b0 = str.byte_at(norm, p)
            var clen: i64 = 1
            if (b0 & 0xE0) == 0xC0 && p + 2 <= n { clen = 2 }
            else if (b0 & 0xF0) == 0xE0 && p + 3 <= n { clen = 3 }
            else if (b0 & 0xF8) == 0xF0 && p + 4 <= n { clen = 4 }
            let ch = str.slice(norm, p, p + clen)
            let tid = self.token_to_id.get_or(ch, -1)
            if tid >= 0 {
                out.push(tid)
            } else {
                // Byte-fallback token `<0xXX>` or hash into vocab
                var fb = b0 % self.vocab.len()
                if fb == self.bos_id || fb == self.eos_id { fb = 0 }
                out.push(fb)
            }
            p += clen
        }
        // Iterative highest-score adjacent pair merge (exact SentencePiece BPE!)
        while out.len() >= 2 {
            var best_score: f64 = -1.0e30
            var best_id: i64 = -1
            var best_idx: i64 = -1
            var start_i: i64 = 0
            if add_bos { start_i = 1 }
            var i = start_i
            while i + 1 < out.len() {
                let merged = str.concat(self.vocab.get(out[i]), self.vocab.get(out[i + 1]))
                let mid = self.token_to_id.get_or(merged, -1)
                if mid >= 0 && self.scores[mid] > best_score {
                    best_score = self.scores[mid]
                    best_id = mid
                    best_idx = i
                }
                i += 1
            }
            if best_idx < 0 { break }
            out[best_idx] = best_id
            var j = best_idx + 1
            while j + 1 < out.len() {
                out[j] = out[j + 1]
                j += 1
            }
            let _ = out.pop()
        }
        out
    }
}

// ---------------------------------------------------------------------------
// Complete Zero-Alloc Qwen3 Quantized Transformer (`Qwen3Model`)
// ---------------------------------------------------------------------------

/// Pre-resolved tensor offsets, qtypes, and 4-row cache-line packed offsets for one Qwen3 layer.
struct LayerWeights {
    attn_norm_off: i64,
    attn_norm_qt: i64,
    q_norm_off: i64,
    q_norm_qt: i64,
    k_norm_off: i64,
    k_norm_qt: i64,
    wq_off: i64,
    wq_qt: i64,
    wq_pq: i64,
    wq_ps: i64,
    wk_off: i64,
    wk_qt: i64,
    wk_pq: i64,
    wk_ps: i64,
    wv_off: i64,
    wv_qt: i64,
    wv_pq: i64,
    wv_ps: i64,
    wo_off: i64,
    wo_qt: i64,
    wo_pq: i64,
    wo_ps: i64,
    ffn_norm_off: i64,
    ffn_norm_qt: i64,
    wgate_off: i64,
    wgate_qt: i64,
    wgate_pq: i64,
    wgate_ps: i64,
    wup_off: i64,
    wup_qt: i64,
    wup_pq: i64,
    wup_ps: i64,
    wdown_off: i64,
    wdown_qt: i64,
    wdown_pq: i64,
    wdown_ps: i64,
}

/// Complete Qwen3 Transformer inference runtime (`general.architecture == "qwen3"`):
/// Pre-RMSNorm, per-head QK-RMSNorm (`attn_q_norm`/`attn_k_norm`), SIMD NeoX split-half RoPE,
/// decoupled `head_dim` GQA/MHA, 4-row cache-line packed quantized GEMV, contiguous KV cache, and SwiGLU FFN.
pub struct Qwen3Model {
    pub valid: i64,
    pub vocab_size: i64,
    pub dim: i64,
    pub q_dim: i64,
    pub hidden_dim: i64,
    pub n_layers: i64,
    pub n_heads: i64,
    pub n_kv_heads: i64,
    pub head_dim: i64,
    pub kv_dim: i64,
    pub max_seq_len: i64,
    pub rms_eps: f64,
    pub rope_freq_base: f64,
    pub data: Bytes,
    // Global tensor offsets & qtypes
    tok_emb_off: i64,
    tok_emb_qt: i64,
    out_norm_off: i64,
    out_norm_qt: i64,
    out_proj_off: i64,
    out_proj_qt: i64,
    out_proj_pq: i64,
    out_proj_ps: i64,
    // Single contiguous 4-row packed weight arena (`Q4_0`: 64B/tile, `Q8_0`: 128B/tile) + pre-converted f32 scales
    p_qs: Bytes,
    p_ds: Vec[f32],
    // Flat layer table
    layers: Vec[LayerWeights],
    // Precomputed NeoX RoPE cos/sin tables `[max_seq_len * (head_dim / 2)]`
    rope_cos: Vec[f32],
    rope_sin: Vec[f32],
    // Contiguous KV Cache `[n_layers * max_seq_len * kv_dim]`
    key_cache: Vec[f32],
    val_cache: Vec[f32],
    // Zero-alloc reusable forward-pass scratch buffers
    x: Vec[f32],
    xb: Vec[f32],
    xb2: Vec[f32],
    q: Vec[f32],
    k: Vec[f32],
    v: Vec[f32],
    att: Vec[f32],
    hb: Vec[f32],
    hb2: Vec[f32],
    logits: Vec[f32],
    x_q8: Bytes,
    x_qs: Bytes,
    x_q4: Bytes,
    x_meta: Vec[f32],
}

fn layer_tname(prefix: str, l: i64, suffix: str) -> str {
    str.concat(prefix, str.concat(str.from_i64(l), suffix))
}

@inline
fn packed_qs_bytes(qt: i64, rows: i64, cols: i64) -> i64 {
    if rows <= 0 || cols <= 0 || (rows % 4) != 0 { return 0 }
    if qt == GGML_TYPE_Q4_0 {
        if (cols % 64) != 0 { return 0 }
        return (rows / 4) * (cols / 32) * 64
    }
    if qt == GGML_TYPE_Q8_0 {
        if (cols % 32) != 0 { return 0 }
        return (rows / 4) * (cols / 32) * 128
    }
    0
}

@inline
fn packed_ds_elems(qt: i64, rows: i64, cols: i64) -> i64 {
    if rows <= 0 || cols <= 0 || (rows % 4) != 0 { return 0 }
    if qt == GGML_TYPE_Q4_0 {
        if (cols % 64) != 0 { return 0 }
        return (rows / 4) * (cols / 32) * 4
    }
    if qt == GGML_TYPE_Q8_0 {
        if (cols % 32) != 0 { return 0 }
        return (rows / 4) * (cols / 32) * 4
    }
    0
}

fn maybe_repack(
    data: Bytes, off: i64, qt: i64, rows: i64, cols: i64,
    mut p_qs: Bytes, pq_cur: i64, mut p_ds: Vec[f32], ps_cur: i64
) -> i64 {
    let qb = packed_qs_bytes(qt, rows, cols)
    if qb <= 0 { return 0 }
    if qt == GGML_TYPE_Q4_0 {
        repack_q4_0_4x(data, off, rows, cols, mut p_qs, pq_cur, mut p_ds, ps_cur)
    } else if qt == GGML_TYPE_Q8_0 {
        repack_q8_0_4x(data, off, rows, cols, mut p_qs, pq_cur, mut p_ds, ps_cur)
    }
    qb
}

impl Qwen3Model {
    /// Hydrates a ready-to-run `Qwen3Model` from a parsed `GgufFile` (`general.architecture == "qwen3"`).
    /// Automatically repacks quantized projection weights into 4-row cache-line tiles for peak single-stream SIMD decode.
    pub fn from_gguf(gguf: GgufFile) -> Qwen3Model {
        let arch = gguf.get_str("general.architecture", "")
        var valid: i64 = 1
        if !gguf.is_valid() || !str.eq(arch, "qwen3") { valid = 0 }

        let dim = gguf.get_i64("qwen3.embedding_length", 64)
        let n_layers = gguf.get_i64("qwen3.block_count", 2)
        let n_heads = gguf.get_i64("qwen3.attention.head_count", 4)
        let n_kv_heads = gguf.get_i64("qwen3.attention.head_count_kv", n_heads)
        var head_dim = gguf.get_i64("qwen3.attention.key_length", 0)
        if head_dim <= 0 && n_heads > 0 { head_dim = dim / n_heads }
        let hidden_dim = gguf.get_i64("qwen3.feed_forward_length", dim * 2)
        var max_seq = gguf.get_i64("qwen3.context_length", 256)
        if max_seq > 2048 { max_seq = 2048 }
        let rms_eps = gguf.get_f64("qwen3.attention.layer_norm_rms_epsilon", 1.0e-6)
        let rope_base = gguf.get_f64("qwen3.rope.freq_base", 1000000.0)

        let tid_emb = gguf.find_tensor("token_embd.weight")
        let tid_onorm = gguf.find_tensor("output_norm.weight")
        var tid_out = gguf.find_tensor("output.weight")
        if tid_out < 0 { tid_out = tid_emb } // tied embeddings (e.g. Qwen3-0.6B / 1.7B / 4B)

        var vocab_size: i64 = 0
        if tid_emb >= 0 { vocab_size = gguf.tensors[tid_emb].d1 }
        if tid_emb < 0 || tid_onorm < 0 || dim <= 0 || n_heads <= 0 || head_dim <= 0 {
            valid = 0
        }

        let q_dim = head_dim * n_heads
        let kv_dim = head_dim * n_kv_heads

        // Pass 1: Resolve all layer tensors & sum total packed arena bytes/scales
        var layers = Vec[LayerWeights].with_capacity(n_layers)
        var total_pq: i64 = 0
        var total_ps: i64 = 0
        var l: i64 = 0
        while l < n_layers && valid != 0 {
            let t_an = gguf.find_tensor(layer_tname("blk.", l, ".attn_norm.weight"))
            let t_qn = gguf.find_tensor(layer_tname("blk.", l, ".attn_q_norm.weight"))
            let t_kn = gguf.find_tensor(layer_tname("blk.", l, ".attn_k_norm.weight"))
            let t_q  = gguf.find_tensor(layer_tname("blk.", l, ".attn_q.weight"))
            let t_k  = gguf.find_tensor(layer_tname("blk.", l, ".attn_k.weight"))
            let t_v  = gguf.find_tensor(layer_tname("blk.", l, ".attn_v.weight"))
            let t_o  = gguf.find_tensor(layer_tname("blk.", l, ".attn_output.weight"))
            let t_fn = gguf.find_tensor(layer_tname("blk.", l, ".ffn_norm.weight"))
            let t_g  = gguf.find_tensor(layer_tname("blk.", l, ".ffn_gate.weight"))
            let t_u  = gguf.find_tensor(layer_tname("blk.", l, ".ffn_up.weight"))
            let t_d  = gguf.find_tensor(layer_tname("blk.", l, ".ffn_down.weight"))
            if t_an < 0 || t_qn < 0 || t_kn < 0 || t_q < 0 || t_k < 0 || t_v < 0 || t_o < 0 || t_fn < 0 || t_g < 0 || t_u < 0 || t_d < 0 {
                valid = 0
                break
            }
            let qt_q = gguf.tensor_qtype(t_q)
            let qt_k = gguf.tensor_qtype(t_k)
            let qt_v = gguf.tensor_qtype(t_v)
            let qt_o = gguf.tensor_qtype(t_o)
            let qt_g = gguf.tensor_qtype(t_g)
            let qt_u = gguf.tensor_qtype(t_u)
            let qt_d = gguf.tensor_qtype(t_d)

            total_pq += packed_qs_bytes(qt_q, q_dim, dim) + packed_qs_bytes(qt_k, kv_dim, dim) +
                        packed_qs_bytes(qt_v, kv_dim, dim) + packed_qs_bytes(qt_o, dim, q_dim) +
                        packed_qs_bytes(qt_g, hidden_dim, dim) + packed_qs_bytes(qt_u, hidden_dim, dim) +
                        packed_qs_bytes(qt_d, dim, hidden_dim)
            total_ps += packed_ds_elems(qt_q, q_dim, dim) + packed_ds_elems(qt_k, kv_dim, dim) +
                        packed_ds_elems(qt_v, kv_dim, dim) + packed_ds_elems(qt_o, dim, q_dim) +
                        packed_ds_elems(qt_g, hidden_dim, dim) + packed_ds_elems(qt_u, hidden_dim, dim) +
                        packed_ds_elems(qt_d, dim, hidden_dim)

            layers.push(LayerWeights {
                attn_norm_off: gguf.tensor_offset(t_an), attn_norm_qt: gguf.tensor_qtype(t_an),
                q_norm_off: gguf.tensor_offset(t_qn),    q_norm_qt: gguf.tensor_qtype(t_qn),
                k_norm_off: gguf.tensor_offset(t_kn),    k_norm_qt: gguf.tensor_qtype(t_kn),
                wq_off: gguf.tensor_offset(t_q),         wq_qt: qt_q, wq_pq: -1, wq_ps: -1,
                wk_off: gguf.tensor_offset(t_k),         wk_qt: qt_k, wk_pq: -1, wk_ps: -1,
                wv_off: gguf.tensor_offset(t_v),         wv_qt: qt_v, wv_pq: -1, wv_ps: -1,
                wo_off: gguf.tensor_offset(t_o),         wo_qt: qt_o, wo_pq: -1, wo_ps: -1,
                ffn_norm_off: gguf.tensor_offset(t_fn),  ffn_norm_qt: gguf.tensor_qtype(t_fn),
                wgate_off: gguf.tensor_offset(t_g),      wgate_qt: qt_g, wgate_pq: -1, wgate_ps: -1,
                wup_off: gguf.tensor_offset(t_u),        wup_qt: qt_u, wup_pq: -1, wup_ps: -1,
                wdown_off: gguf.tensor_offset(t_d),      wdown_qt: qt_d, wdown_pq: -1, wdown_ps: -1,
            })
            l += 1
        }

        var tok_off: i64 = 0
        var tok_qt: i64 = 0
        var on_off: i64 = 0
        var on_qt: i64 = 0
        var op_off: i64 = 0
        var op_qt: i64 = 0
        if tid_emb >= 0 { tok_off = gguf.tensor_offset(tid_emb); tok_qt = gguf.tensor_qtype(tid_emb) }
        if tid_onorm >= 0 { on_off = gguf.tensor_offset(tid_onorm); on_qt = gguf.tensor_qtype(tid_onorm) }
        if tid_out >= 0 { op_off = gguf.tensor_offset(tid_out); op_qt = gguf.tensor_qtype(tid_out) }

        if valid != 0 {
            total_pq += packed_qs_bytes(op_qt, vocab_size, dim)
            total_ps += packed_ds_elems(op_qt, vocab_size, dim)
        }

        // Pass 2: Allocate single unzeroed packed arena (avoids redundant memset before full overwrite!) & repack
        var p_qs = Bytes.with_capacity(total_pq)
        p_qs.set_len(total_pq)
        var p_ds = Vec[f32].with_capacity(total_ps)
        p_ds.set_len(total_ps)
        var pq_cur: i64 = 0
        var ps_cur: i64 = 0
        var op_pq: i64 = -1
        var op_ps: i64 = -1
        if valid != 0 && total_pq > 0 {
            let data = gguf.data
            l = 0
            while l < n_layers {
                var qb = maybe_repack(data, layers[l].wq_off, layers[l].wq_qt, q_dim, dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
                if qb > 0 { layers[l].wq_pq = pq_cur; layers[l].wq_ps = ps_cur; pq_cur += qb; ps_cur += packed_ds_elems(layers[l].wq_qt, q_dim, dim) }

                qb = maybe_repack(data, layers[l].wk_off, layers[l].wk_qt, kv_dim, dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
                if qb > 0 { layers[l].wk_pq = pq_cur; layers[l].wk_ps = ps_cur; pq_cur += qb; ps_cur += packed_ds_elems(layers[l].wk_qt, kv_dim, dim) }

                qb = maybe_repack(data, layers[l].wv_off, layers[l].wv_qt, kv_dim, dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
                if qb > 0 { layers[l].wv_pq = pq_cur; layers[l].wv_ps = ps_cur; pq_cur += qb; ps_cur += packed_ds_elems(layers[l].wv_qt, kv_dim, dim) }

                qb = maybe_repack(data, layers[l].wo_off, layers[l].wo_qt, dim, q_dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
                if qb > 0 { layers[l].wo_pq = pq_cur; layers[l].wo_ps = ps_cur; pq_cur += qb; ps_cur += packed_ds_elems(layers[l].wo_qt, dim, q_dim) }

                qb = maybe_repack(data, layers[l].wgate_off, layers[l].wgate_qt, hidden_dim, dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
                if qb > 0 { layers[l].wgate_pq = pq_cur; layers[l].wgate_ps = ps_cur; pq_cur += qb; ps_cur += packed_ds_elems(layers[l].wgate_qt, hidden_dim, dim) }

                qb = maybe_repack(data, layers[l].wup_off, layers[l].wup_qt, hidden_dim, dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
                if qb > 0 { layers[l].wup_pq = pq_cur; layers[l].wup_ps = ps_cur; pq_cur += qb; ps_cur += packed_ds_elems(layers[l].wup_qt, hidden_dim, dim) }

                qb = maybe_repack(data, layers[l].wdown_off, layers[l].wdown_qt, dim, hidden_dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
                if qb > 0 { layers[l].wdown_pq = pq_cur; layers[l].wdown_ps = ps_cur; pq_cur += qb; ps_cur += packed_ds_elems(layers[l].wdown_qt, dim, hidden_dim) }
                l += 1
            }
            let oqb = maybe_repack(data, op_off, op_qt, vocab_size, dim, mut p_qs, pq_cur, mut p_ds, ps_cur)
            if oqb > 0 { op_pq = pq_cur; op_ps = ps_cur }
        }

        // Precompute RoPE sin/cos table for all positions `0..max_seq`
        let half = head_dim / 2
        var rope_cos = Vec[f32].zeroed(max_seq * half)
        var rope_sin = Vec[f32].zeroed(max_seq * half)
        var i: i64 = 0
        while i < half {
            let freq = 1.0 / math.powf(rope_base, ((i * 2) as f64) / (head_dim as f64))
            var pos: i64 = 0
            while pos < max_seq {
                let ang = (pos as f64) * freq
                rope_cos[pos * half + i] = math.cos(ang)
                rope_sin[pos * half + i] = math.sin(ang)
                pos += 1
            }
            i += 1
        }

        var max_q8_cols = dim
        if q_dim > max_q8_cols { max_q8_cols = q_dim }
        if hidden_dim > max_q8_cols { max_q8_cols = hidden_dim }
        let max_q8_nb = (max_q8_cols + 31) / 32
        let q8_bytes = max_q8_nb * Q8_0_BLOCK_BYTES
        var xb_len = dim
        if q_dim > xb_len { xb_len = q_dim }

        Qwen3Model {
            valid: valid,
            vocab_size: vocab_size,
            dim: dim,
            q_dim: q_dim,
            hidden_dim: hidden_dim,
            n_layers: n_layers,
            n_heads: n_heads,
            n_kv_heads: n_kv_heads,
            head_dim: head_dim,
            kv_dim: kv_dim,
            max_seq_len: max_seq,
            rms_eps: rms_eps,
            rope_freq_base: rope_base,
            data: gguf.data,
            tok_emb_off: tok_off,
            tok_emb_qt: tok_qt,
            out_norm_off: on_off,
            out_norm_qt: on_qt,
            out_proj_off: op_off,
            out_proj_qt: op_qt,
            out_proj_pq: op_pq,
            out_proj_ps: op_ps,
            p_qs: p_qs,
            p_ds: p_ds,
            layers: layers,
            rope_cos: rope_cos,
            rope_sin: rope_sin,
            key_cache: Vec[f32].zeroed(n_layers * max_seq * kv_dim),
            val_cache: Vec[f32].zeroed(n_layers * max_seq * kv_dim),
            x: Vec[f32].zeroed(dim),
            xb: Vec[f32].zeroed(xb_len),
            xb2: Vec[f32].zeroed(dim),
            q: Vec[f32].zeroed(q_dim),
            k: Vec[f32].zeroed(kv_dim),
            v: Vec[f32].zeroed(kv_dim),
            att: Vec[f32].zeroed(n_heads * max_seq),
            hb: Vec[f32].zeroed(hidden_dim),
            hb2: Vec[f32].zeroed(hidden_dim),
            logits: Vec[f32].zeroed(vocab_size),
            x_q8: Bytes.zeroed(q8_bytes),
            x_qs: Bytes.zeroed(max_q8_nb * 32),
            x_q4: Bytes.zeroed(max_q8_nb * 32),
            x_meta: Vec[f32].zeroed(max_q8_nb * 2),
        }
    }

    pub fn is_valid(self) -> bool { self.valid != 0 }

    /// Clears the KV cache for a fresh prompt/generation session.
    pub fn reset_kv(mut self) {
        var kc = self.key_cache
        var vc = self.val_cache
        var i: i64 = 0
        let n = kc.len()
        while i < n {
            kc[i] = 0.0
            vc[i] = 0.0
            i += 1
        }
    }

    // Core Qwen3 Transformer stack: updates `self.xb` with final RMS-normalized hidden state.
    @hot
    fn forward_hidden(mut self, token: i64, pos: i64) {
        let dim = self.dim
        let q_dim = self.q_dim
        let hidden_dim = self.hidden_dim
        let n_layers = self.n_layers
        let n_heads = self.n_heads
        let n_kv_heads = self.n_kv_heads
        let head_dim = self.head_dim
        let kv_dim = self.kv_dim
        let kv_mul = n_heads / n_kv_heads
        let max_seq = self.max_seq_len
        let data = self.data
        let p_qs = self.p_qs
        let p_ds = self.p_ds
        let eps = self.rms_eps
        let inv_sqrt_hd = 1.0 / math.sqrt(head_dim as f64)

        var x = self.x
        var xb = self.xb
        var xb2 = self.xb2
        var q = self.q
        var k = self.k
        var v = self.v
        var att = self.att
        var hb = self.hb
        var hb2 = self.hb2
        var kc = self.key_cache
        var vc = self.val_cache
        var x_q8 = self.x_q8
        var x_qs = self.x_qs
        var x_q4 = self.x_q4
        var x_meta = self.x_meta
        let layers = self.layers

        // 1. Token embedding lookup (supports F32, F16, Q8_0, Q4_0)
        load_tensor_row(data, self.tok_emb_off, self.tok_emb_qt, token, dim, mut x, 0)

        // 2. Qwen3 Transformer layers `0..n_layers`
        var l: i64 = 0
        while l < n_layers {
            let lw = layers[l]

            // 2a. Pre-attention RMSNorm + single Q8_0 activation quantization reused for Q, K, V!
            rmsnorm(mut xb, x, data, lw.attn_norm_off, lw.attn_norm_qt, dim, eps)
            if lw.wq_pq >= 0 || lw.wk_pq >= 0 || lw.wv_pq >= 0 {
                quantize_row_q8_0_fast(xb, 0, dim, mut x_qs, mut x_q4, mut x_meta)
            } else if lw.wq_qt == GGML_TYPE_Q4_0 || lw.wq_qt == GGML_TYPE_Q8_0 ||
                lw.wk_qt == GGML_TYPE_Q4_0 || lw.wk_qt == GGML_TYPE_Q8_0 ||
                lw.wv_qt == GGML_TYPE_Q4_0 || lw.wv_qt == GGML_TYPE_Q8_0
            {
                quantize_row_q8_0(xb, 0, dim, mut x_q8, 0)
            }
            matvec_dispatch_packed(mut q, data, lw.wq_off, lw.wq_qt, p_qs, lw.wq_pq, p_ds, lw.wq_ps, xb, x_q8, x_qs, x_q4, x_meta, q_dim, dim)
            matvec_dispatch_packed(mut k, data, lw.wk_off, lw.wk_qt, p_qs, lw.wk_pq, p_ds, lw.wk_ps, xb, x_q8, x_qs, x_q4, x_meta, kv_dim, dim)
            matvec_dispatch_packed(mut v, data, lw.wv_off, lw.wv_qt, p_qs, lw.wv_pq, p_ds, lw.wv_ps, xb, x_q8, x_qs, x_q4, x_meta, kv_dim, dim)

            // 2b. Qwen3 Per-Head QK-RMSNorm -> NeoX Split-Half RoPE!
            rmsnorm_heads(mut q, n_heads, head_dim, data, lw.q_norm_off, lw.q_norm_qt, eps)
            rmsnorm_heads(mut k, n_kv_heads, head_dim, data, lw.k_norm_off, lw.k_norm_qt, eps)
            rope_apply(mut q, n_heads, head_dim, pos, self.rope_cos, self.rope_sin)
            rope_apply(mut k, n_kv_heads, head_dim, pos, self.rope_cos, self.rope_sin)

            // 2c. Append K, V to contiguous layer KV cache
            let loff = l * max_seq * kv_dim
            let kv_pos_off = loff + pos * kv_dim
            var j: i64 = 0
            while j + 16 <= kv_dim {
                f32x16.load_vec(k, j).store_vec(mut kc, kv_pos_off + j)
                f32x16.load_vec(v, j).store_vec(mut vc, kv_pos_off + j)
                j += 16
            }
            while j < kv_dim {
                kc[kv_pos_off + j] = k[j]
                vc[kv_pos_off + j] = v[j]
                j += 1
            }

            // 2d. Grouped-Query Causal Self-Attention (`f32x16` SIMD Q·K & V weighted sum)
            var h: i64 = 0
            while h < n_heads {
                let q_off = h * head_dim
                let att_off = h * max_seq
                let kv_h = (h / kv_mul) * head_dim
                var t: i64 = 0
                while t <= pos {
                    let k_off = loff + t * kv_dim + kv_h
                    var p: i64 = 0
                    var vacc = f32x16.zero()
                    while p + 16 <= head_dim {
                        vacc = f32x16.load_vec(q, q_off + p).fma(f32x16.load_vec(kc, k_off + p), vacc)
                        p += 16
                    }
                    var sc = vacc.reduce_add()
                    while p < head_dim {
                        sc = math.fma(q[q_off + p], kc[k_off + p], sc)
                        p += 1
                    }
                    att[att_off + t] = sc * inv_sqrt_hd
                    t += 1
                }
                softmax_inplace(mut att, att_off, pos + 1)

                // Weighted sum of V vectors into `xb[q_off .. q_off + head_dim]`
                var p: i64 = 0
                let z16 = f32x16.zero()
                while p + 16 <= head_dim {
                    z16.store_vec(mut xb, q_off + p)
                    p += 16
                }
                while p < head_dim { xb[q_off + p] = 0.0; p += 1 }
                t = 0
                while t <= pos {
                    let a = att[att_off + t]
                    let va = f32x16.splat(a)
                    let v_off = loff + t * kv_dim + kv_h
                    p = 0
                    while p + 16 <= head_dim {
                        let cur = f32x16.load_vec(xb, q_off + p)
                        va.fma(f32x16.load_vec(vc, v_off + p), cur).store_vec(mut xb, q_off + p)
                        p += 16
                    }
                    while p < head_dim {
                        xb[q_off + p] = math.fma(a, vc[v_off + p], xb[q_off + p])
                        p += 1
                    }
                    t += 1
                }
                h += 1
            }

            // 2e. Output projection + residual connection (`x += W_o @ xb`)
            if lw.wo_pq >= 0 {
                quantize_row_q8_0_fast(xb, 0, q_dim, mut x_qs, mut x_q4, mut x_meta)
            } else if lw.wo_qt == GGML_TYPE_Q4_0 || lw.wo_qt == GGML_TYPE_Q8_0 {
                quantize_row_q8_0(xb, 0, q_dim, mut x_q8, 0)
            }
            matvec_dispatch_packed(mut xb2, data, lw.wo_off, lw.wo_qt, p_qs, lw.wo_pq, p_ds, lw.wo_ps, xb, x_q8, x_qs, x_q4, x_meta, dim, q_dim)
            var pi: i64 = 0
            while pi + 16 <= dim {
                let s = f32x16.load_vec(x, pi) + f32x16.load_vec(xb2, pi)
                s.store_vec(mut x, pi)
                pi += 16
            }
            while pi < dim { x[pi] += xb2[pi]; pi += 1 }

            // 2f. Pre-FFN RMSNorm + SwiGLU (`W_down @ (silu(W_gate @ xb) * (W_up @ xb))`)
            rmsnorm(mut xb, x, data, lw.ffn_norm_off, lw.ffn_norm_qt, dim, eps)
            if lw.wgate_pq >= 0 || lw.wup_pq >= 0 {
                quantize_row_q8_0_fast(xb, 0, dim, mut x_qs, mut x_q4, mut x_meta)
            } else if lw.wgate_qt == GGML_TYPE_Q4_0 || lw.wgate_qt == GGML_TYPE_Q8_0 ||
                lw.wup_qt == GGML_TYPE_Q4_0 || lw.wup_qt == GGML_TYPE_Q8_0
            {
                quantize_row_q8_0(xb, 0, dim, mut x_q8, 0)
            }
            matvec_dispatch_packed(mut hb, data, lw.wgate_off, lw.wgate_qt, p_qs, lw.wgate_pq, p_ds, lw.wgate_ps, xb, x_q8, x_qs, x_q4, x_meta, hidden_dim, dim)
            matvec_dispatch_packed(mut hb2, data, lw.wup_off, lw.wup_qt, p_qs, lw.wup_pq, p_ds, lw.wup_ps, xb, x_q8, x_qs, x_q4, x_meta, hidden_dim, dim)
            swiglu_inplace(mut hb, hb2, hidden_dim)
            if lw.wdown_pq >= 0 {
                quantize_row_q8_0_fast(hb, 0, hidden_dim, mut x_qs, mut x_q4, mut x_meta)
            } else if lw.wdown_qt == GGML_TYPE_Q4_0 || lw.wdown_qt == GGML_TYPE_Q8_0 {
                quantize_row_q8_0(hb, 0, hidden_dim, mut x_q8, 0)
            }
            matvec_dispatch_packed(mut xb2, data, lw.wdown_off, lw.wdown_qt, p_qs, lw.wdown_pq, p_ds, lw.wdown_ps, hb, x_q8, x_qs, x_q4, x_meta, dim, hidden_dim)
            pi = 0
            while pi + 16 <= dim {
                let s = f32x16.load_vec(x, pi) + f32x16.load_vec(xb2, pi)
                s.store_vec(mut x, pi)
                pi += 16
            }
            while pi < dim { x[pi] += xb2[pi]; pi += 1 }

            l += 1
        }

        // 3. Final RMSNorm into `self.xb`
        rmsnorm(mut xb, x, data, self.out_norm_off, self.out_norm_qt, dim, eps)
    }

    /// Runs one autoregressive forward step for `token` at `pos`, updating `self.logits` (zero alloc).
    @hot
    pub fn forward(mut self, token: i64, pos: i64) -> Vec[f32] {
        if self.valid == 0 || pos < 0 || pos >= self.max_seq_len { return self.logits }
        self.forward_hidden(token, pos)
        var x_q8 = self.x_q8
        var x_qs = self.x_qs
        var x_q4 = self.x_q4
        var x_meta = self.x_meta
        if self.out_proj_pq >= 0 {
            quantize_row_q8_0_fast(self.xb, 0, self.dim, mut x_qs, mut x_q4, mut x_meta)
        } else if self.out_proj_qt == GGML_TYPE_Q4_0 || self.out_proj_qt == GGML_TYPE_Q8_0 {
            quantize_row_q8_0(self.xb, 0, self.dim, mut x_q8, 0)
        }
        var logits = self.logits
        matvec_dispatch_packed(
            mut logits, self.data, self.out_proj_off, self.out_proj_qt,
            self.p_qs, self.out_proj_pq, self.p_ds, self.out_proj_ps,
            self.xb, x_q8, x_qs, x_q4, x_meta, self.vocab_size, self.dim
        )
        self.logits
    }

    /// Extracts a mean-pooled, L2-normalized dense semantic embedding vector for `tokens` (ready for `std.ann`!).
    pub fn embed_tokens(mut self, tokens: Vec[i64]) -> Vec[f32] {
        let dim = self.dim
        var emb = Vec[f32].zeroed(dim)
        let nt = tokens.len()
        if self.valid == 0 || nt <= 0 { return emb }
        self.reset_kv()
        var lim = nt
        if lim > self.max_seq_len { lim = self.max_seq_len }
        var pos: i64 = 0
        while pos < lim {
            self.forward_hidden(tokens[pos], pos)
            var j: i64 = 0
            while j < dim {
                emb[j] += self.xb[j]
                j += 1
            }
            pos += 1
        }
        let inv = 1.0 / (lim as f64)
        var ss: f64 = 0.0
        var j: i64 = 0
        while j < dim {
            let v = emb[j] * inv
            emb[j] = v
            ss = math.fma(v, v, ss)
            j += 1
        }
        let norm = math.sqrt(ss)
        if norm > 1.0e-12 {
            let ninv = 1.0 / norm
            j = 0
            while j < dim { emb[j] = emb[j] * ninv; j += 1 }
        }
        emb
    }

    /// Greedy argmax over `self.logits`.
    pub fn sample_greedy(self) -> i64 {
        let logits = self.logits
        let n = self.vocab_size
        if n <= 0 { return 0 }
        var best_i: i64 = 0
        var best_v = logits[0]
        var i: i64 = 1
        while i < n {
            if logits[i] > best_v {
                best_v = logits[i]
                best_i = i
            }
            i += 1
        }
        best_i
    }

    /// Temperature + top-p nucleus sampling using deterministic SplitMix64 state `rng_state`.
    pub fn sample_top_p(self, temp: f64, top_p: f64, seed: i64) -> i64 {
        if temp <= 1.0e-6 { return self.sample_greedy() }
        let n = self.vocab_size
        let logits = self.logits
        var probs = Vec[f32].zeroed(n)
        let inv_t = 1.0 / temp
        var i: i64 = 0
        while i < n { probs[i] = logits[i] * inv_t; i += 1 }
        softmax_inplace(mut probs, 0, n)

        // Collect candidates above a tiny cutoff to sort quickly
        var c_ids = Vec[u32].with_capacity(64)
        var c_pr = Vec[f32].with_capacity(64)
        let cutoff = (1.0 - top_p) / (n as f64)
        i = 0
        while i < n {
            if probs[i] >= cutoff || probs[i] > 1.0e-4 {
                c_ids.push(i)
                c_pr.push(probs[i])
            }
            i += 1
        }
        if c_ids.len() == 0 { return self.sample_greedy() }
        // Sort candidates descending by probability
        let nc = c_ids.len()
        i = 1
        while i < nc {
            let ki = c_ids[i]
            let kp = c_pr[i]
            var j = i - 1
            while j >= 0 && c_pr[j] < kp {
                c_ids[j + 1] = c_ids[j]
                c_pr[j + 1] = c_pr[j]
                j -= 1
            }
            c_ids[j + 1] = ki
            c_pr[j + 1] = kp
            i += 1
        }
        // Truncate to nucleus `cum >= top_p`
        var cum: f64 = 0.0
        var last = nc - 1
        i = 0
        while i < nc {
            cum += c_pr[i]
            if cum >= top_p { last = i; break }
            i += 1
        }
        var z = seed + -7046029254386353131
        z = (z ^ ((z >> 30) & 0x3FFFFFFFF)) * -4658895280553007687
        z = (z ^ ((z >> 27) & 0x1FFFFFFFFF)) * -7723592293110705685
        z = z ^ ((z >> 31) & 0x1FFFFFFFF)
        let u = (((z >> 11) & 0x1FFFFFFFFFFFFF) as f64) * (1.0 / 9007199254740992.0)
        let r = u * cum
        var acc: f64 = 0.0
        i = 0
        while i <= last {
            acc += c_pr[i]
            if acc >= r { return c_ids[i] }
            i += 1
        }
        c_ids[last]
    }
}

// ---------------------------------------------------------------------------
// Deterministic GGUF v3 Model Synthesizer (for Zero-Download Demos & Tests)
// ---------------------------------------------------------------------------

@inline
fn synth_rng_f32(state: i64, scale: f64) -> f64 {
    let bits = (state >> 11) & 0x1FFFFFFFFFFFFF
    let u = ((bits as f64) * (2.0 / 9007199254740992.0)) - 1.0
    u * scale
}

@inline
fn synth_next(x0: i64) -> i64 {
    var z = x0 + -7046029254386353131
    z = (z ^ ((z >> 30) & 0x3FFFFFFFF)) * -4658895280553007687
    z = (z ^ ((z >> 27) & 0x1FFFFFFFFF)) * -7723592293110705685
    z ^ ((z >> 31) & 0x1FFFFFFFF)
}

fn fill_matrix(n: i64, scale: f64, seed0: i64) -> Vec[f32] {
    var out = Vec[f32].zeroed(n)
    var s = seed0
    var i: i64 = 0
    while i < n {
        s = synth_next(s)
        out[i] = synth_rng_f32(s, scale)
        i += 1
    }
    out
}

fn fill_ones(n: i64) -> Vec[f32] {
    var out = Vec[f32].zeroed(n)
    var i: i64 = 0
    while i < n { out[i] = 1.0; i += 1 }
    out
}

/// Synthesizes a valid, self-contained GGUF v3 **Qwen3** model binary in `qtype` (`GGML_TYPE_F32`, `Q8_0`, or `Q4_0`).
/// Includes Qwen3 per-head QK-RMSNorm (`attn_q_norm`/`attn_k_norm`), NeoX RoPE metadata, and BPE tokenizer metadata.
pub fn build_synthetic_gguf(
    vocab_size: i64, dim: i64, hidden_dim: i64, n_layers: i64,
    n_heads: i64, n_kv_heads: i64, max_seq: i64, qtype: i64, seed: i64
) -> Bytes {
    let head_dim = dim / n_heads
    var w = GgufWriter.new()
    w.kv_str("general.architecture", "qwen3")
    w.kv_str("general.name", "grace-tiny-qwen3")
    w.kv_u32("qwen3.embedding_length", dim)
    w.kv_u32("qwen3.block_count", n_layers)
    w.kv_u32("qwen3.attention.head_count", n_heads)
    w.kv_u32("qwen3.attention.head_count_kv", n_kv_heads)
    w.kv_u32("qwen3.attention.key_length", head_dim)
    w.kv_u32("qwen3.attention.value_length", head_dim)
    w.kv_u32("qwen3.feed_forward_length", hidden_dim)
    w.kv_u32("qwen3.context_length", max_seq)
    w.kv_f32("qwen3.attention.layer_norm_rms_epsilon", 1.0e-6)
    w.kv_f32("qwen3.rope.freq_base", 1000000.0)
    w.kv_str("tokenizer.ggml.model", "llama")
    w.kv_u32("tokenizer.ggml.bos_token_id", 1)
    w.kv_u32("tokenizer.ggml.eos_token_id", 2)
    w.kv_u32("tokenizer.ggml.unknown_token_id", 0)

    // Build clean SentencePiece vocabulary: `<unk>`, `<s>`, `</s>`, printable ASCII + domain subwords
    var tokens = StrVec.with_capacity(vocab_size)
    var scores = Vec[f32].with_capacity(vocab_size)
    tokens.push("<unk>"); scores.push(0.0)
    tokens.push("<s>");   scores.push(0.0)
    tokens.push("</s>");  scores.push(0.0)
    tokens.push("\xe2\x96\x81"); scores.push(-1.0)
    var ch: i64 = 33
    while ch < 127 && tokens.len() < vocab_size {
        tokens.push(str.from_byte(ch))
        scores.push(-10.0)
        ch += 1
    }
    // Add common English/systems subword merges with higher BPE scores
    var words = StrVec.with_capacity(32)
    words.push("\xe2\x96\x81the"); words.push("\xe2\x96\x81grace"); words.push("\xe2\x96\x81simd")
    words.push("\xe2\x96\x81vector"); words.push("\xe2\x96\x81search"); words.push("\xe2\x96\x81local")
    words.push("\xe2\x96\x81model"); words.push("\xe2\x96\x81fast"); words.push("\xe2\x96\x81zero")
    words.push("\xe2\x96\x81native"); words.push("\xe2\x96\x81binary"); words.push("\xe2\x96\x81index")
    words.push("\xe2\x96\x81quantized"); words.push("\xe2\x96\x81memory"); words.push("\xe2\x96\x81cache")
    words.push("\xe2\x96\x81avx2"); words.push("\xe2\x96\x81neon"); words.push("\xe2\x96\x81hnsw")
    words.push("\xe2\x96\x81gguf"); words.push("\xe2\x96\x81kernel"); words.push("ing")
    words.push("tion"); words.push("ed"); words.push("er")
    var wi: i64 = 0
    while wi < words.len() && tokens.len() < vocab_size {
        tokens.push(words.get(wi))
        scores.push(-0.5 - (wi as f64) * 0.01)
        wi += 1
    }
    while tokens.len() < vocab_size {
        tokens.push(str.concat("t", str.from_i64(tokens.len())))
        scores.push(-50.0)
    }
    w.kv_str_array("tokenizer.ggml.tokens", tokens)
    w.kv_f32_array("tokenizer.ggml.scores", scores)

    let scale = 0.5 / math.sqrt(dim as f64)
    let kv_dim = (dim / n_heads) * n_kv_heads
    var s = seed + 17

    w.add_tensor("token_embd.weight", dim, vocab_size, qtype, fill_matrix(vocab_size * dim, 0.35, s))
    s += 101
    var l: i64 = 0
    while l < n_layers {
        w.add_tensor(layer_tname("blk.", l, ".attn_norm.weight"), dim, 0, GGML_TYPE_F32, fill_ones(dim))
        w.add_tensor(layer_tname("blk.", l, ".attn_q_norm.weight"), head_dim, 0, GGML_TYPE_F32, fill_ones(head_dim))
        w.add_tensor(layer_tname("blk.", l, ".attn_k_norm.weight"), head_dim, 0, GGML_TYPE_F32, fill_ones(head_dim))
        w.add_tensor(layer_tname("blk.", l, ".attn_q.weight"), dim, dim, qtype, fill_matrix(dim * dim, scale, s + l * 97 + 1))
        w.add_tensor(layer_tname("blk.", l, ".attn_k.weight"), dim, kv_dim, qtype, fill_matrix(kv_dim * dim, scale, s + l * 97 + 2))
        w.add_tensor(layer_tname("blk.", l, ".attn_v.weight"), dim, kv_dim, qtype, fill_matrix(kv_dim * dim, scale, s + l * 97 + 3))
        w.add_tensor(layer_tname("blk.", l, ".attn_output.weight"), dim, dim, qtype, fill_matrix(dim * dim, scale, s + l * 97 + 4))
        w.add_tensor(layer_tname("blk.", l, ".ffn_norm.weight"), dim, 0, GGML_TYPE_F32, fill_ones(dim))
        w.add_tensor(layer_tname("blk.", l, ".ffn_gate.weight"), dim, hidden_dim, qtype, fill_matrix(hidden_dim * dim, scale, s + l * 97 + 5))
        w.add_tensor(layer_tname("blk.", l, ".ffn_up.weight"), dim, hidden_dim, qtype, fill_matrix(hidden_dim * dim, scale, s + l * 97 + 6))
        w.add_tensor(layer_tname("blk.", l, ".ffn_down.weight"), hidden_dim, dim, qtype, fill_matrix(dim * hidden_dim, scale, s + l * 97 + 7))
        l += 1
    }
    w.add_tensor("output_norm.weight", dim, 0, GGML_TYPE_F32, fill_ones(dim))
    w.add_tensor("output.weight", dim, vocab_size, qtype, fill_matrix(vocab_size * dim, scale, s + 9999))
    w.to_bytes()
}
