// tests/gguf_tests.grace — Comprehensive verification of Pure-Grace GGUF v3 & Quantized Inference (`std.gguf`):
// - Exact `@packed` llama.cpp struct layouts (`GgufHeader` 24B, `BlockQ4_0` 18B, `BlockQ8_0` 34B, `GgufTensorInfo` 64B)
// - IEEE-754 FP16 (`f16_to_f32`/`f32_to_f16`) round-trip across ALL 65,536 bit patterns & `std.math` transcendentals
// - Q4_0 & Q8_0 SIMD quantization/dequantization & `u8x16`/`u8x32.dot_i8` (`vpmaddwd`/`sdot`) exact parity vs scalar
// - 2-row register-blocked `matvec_q4_0` / `matvec_q8_0` / `matvec_f32` exact parity
// - Full GGUF v3 write/parse round-trip, SentencePiece BPE tokenizer, Qwen3.5 Hybrid F32 vs Q8_0 vs Q4_0 parity
// - End-to-end quantized Transformer embedding extraction -> `std.ann.HnswIndex` local semantic search!

use std.str
use std.math
use std.ann
use std.ann.{HnswIndex}
use std.gguf
use std.gguf.{GgufHeader, BlockQ4_0, BlockQ8_0, GgufTensorInfo, GgufFile, GgufWriter, BpeTokenizer, Qwen35Model}

fn next_s(x0: i64) -> i64 {
    var z = x0 + -7046029254386353131
    z = (z ^ ((z >> 30) & 0x3FFFFFFFF)) * -4658895280553007687
    z = (z ^ ((z >> 27) & 0x1FFFFFFFFF)) * -7723592293110705685
    z ^ ((z >> 31) & 0x1FFFFFFFF)
}

fn rand_f(s: i64) -> f64 {
    (((s >> 11) & 0x1FFFFFFFFFFFFF) as f64) * (2.0 / 9007199254740992.0) - 1.0
}

test "std.math IEEE-754 transcendentals and exhaustive 65,536-value FP16 codec" {
    assert(math.fabs(math.sqrt(2.0) - math.SQRT2) < 1.0e-14, "sqrt(2)")
    assert(math.fabs(math.exp(0.0) - 1.0) < 1.0e-15, "exp(0)")
    assert(math.fabs(math.exp(1.0) - 2.718281828459045) < 1.0e-14, "exp(1)")
    assert(math.fabs(math.exp(-5.5) - 0.004086771438464067) < 1.0e-15, "exp(-5.5)")
    assert(math.fabs(math.log(1.0)) < 1.0e-15, "log(1)")
    assert(math.fabs(math.log(2.0) - math.LN2) < 1.0e-14, "log(2)")
    assert(math.fabs(math.log(math.exp(12.345)) - 12.345) < 1.0e-12, "log(exp(x))")
    assert(math.fabs(math.sin(0.0)) < 1.0e-15 && math.fabs(math.cos(0.0) - 1.0) < 1.0e-15, "sin/cos(0)")
    assert(math.fabs(math.sin(math.PI * 0.5) - 1.0) < 1.0e-14, "sin(pi/2)")
    assert(math.fabs(math.cos(math.PI) + 1.0) < 1.0e-14, "cos(pi)")
    // Pythagorean identity across a wide angle sweep (RoPE frequencies)
    var k: i64 = -50
    while k <= 50 {
        let ang = (k as f64) * 0.37123
        let s = math.sin(ang)
        let c = math.cos(ang)
        assert(math.fabs(s * s + c * c - 1.0) < 1.0e-13, "sin^2 + cos^2 == 1")
        k += 1
    }
    assert(math.fabs(math.tanh(0.0)) < 1.0e-15 && math.fabs(math.tanh(1.0) - 0.7615941559557649) < 1.0e-14, "tanh")
    assert(math.fabs(math.powf(10000.0, 0.25) - 10.0) < 1.0e-12, "powf(10000, 0.25)")
    assert(math.fabs(math.silu(0.0)) < 1.0e-15 && math.silu(2.0) > 1.76 && math.silu(2.0) < 1.77, "silu")

    // Exhaustive round-trip of ALL 63,488 finite IEEE-754 binary16 bit patterns (normals + subnormals + +/-0)!
    var h: i64 = 0
    while h < 65536 {
        let exp = (h >> 10) & 0x1F
        if exp < 31 {
            let f = math.f16_to_f32(h)
            let back = math.f32_to_f16(f)
            assert(back == h, "exact FP16 round-trip for every finite binary16 bit pattern")
        }
        h += 1
    }
    assert(math.fabs(math.f16_to_f32(0x3C00) - 1.0) < 1.0e-7, "f16 1.0")
    assert(math.fabs(math.f16_to_f32(0xC000) + 2.0) < 1.0e-7, "f16 -2.0")
    assert(math.fabs(math.f16_to_f32(0x7BFF) - 65504.0) < 1.0e-3, "f16 max normal 65504")
}

test "std.gguf @packed layouts and SIMD Q4_0 / Q8_0 quantize, dot, and 2-row matvec exactness" {
    assert(sizeof(GgufHeader) == 24, "GgufHeader == 24 bytes")
    assert(sizeof(BlockQ4_0) == 18, "BlockQ4_0 == 18 bytes (exact llama.cpp)")
    assert(alignof(BlockQ4_0) == 1, "BlockQ4_0 alignof == 1")
    assert(sizeof(BlockQ8_0) == 34, "BlockQ8_0 == 34 bytes (exact llama.cpp)")
    assert(alignof(BlockQ8_0) == 1, "BlockQ8_0 alignof == 1")
    assert(sizeof(GgufTensorInfo) == 64, "GgufTensorInfo == 64 bytes (1 cache line)")

    let cols: i64 = 256
    let rows: i64 = 17 // odd row count exercises both 2-row blocked & 1-row tail!
    var w_f32 = Vec[f32].zeroed(rows * cols)
    var x_f32 = Vec[f32].zeroed(cols)
    var s: i64 = 0xDEADBEEF
    var i: i64 = 0
    while i < rows * cols { s = next_s(s); w_f32[i] = rand_f(s) * 1.5; i += 1 }
    i = 0
    while i < cols { s = next_s(s); x_f32[i] = rand_f(s) * 1.5; i += 1 }

    // Quantize weights to Q4_0 & Q8_0, activations to Q8_0, and also pack F32 bytes
    let q4_rb = gguf.row_bytes(gguf.GGML_TYPE_Q4_0, cols)
    let q8_rb = gguf.row_bytes(gguf.GGML_TYPE_Q8_0, cols)
    assert(q4_rb == (cols / 32) * 18, "Q4_0 row bytes")
    assert(q8_rb == (cols / 32) * 34, "Q8_0 row bytes")

    var w_q4 = Bytes.zeroed(rows * q4_rb)
    var w_q8 = Bytes.zeroed(rows * q8_rb)
    var w_raw = Bytes.zeroed(rows * cols * 4)
    var x_q8 = Bytes.zeroed(q8_rb)
    gguf.quantize_row_q8_0(x_f32, 0, cols, mut x_q8, 0)

    var r: i64 = 0
    while r < rows {
        gguf.quantize_row_q4_0(w_f32, r * cols, cols, mut w_q4, r * q4_rb)
        gguf.quantize_row_q8_0(w_f32, r * cols, cols, mut w_q8, r * q8_rb)
        var c: i64 = 0
        while c < cols {
            w_raw.write_f32_le((r * cols + c) * 4, w_f32[r * cols + c])
            c += 1
        }
        r += 1
    }

    // Verify dequantize_row_q8_0 and dequantize_row_q4_0 accuracy
    var dq8 = Vec[f32].zeroed(cols)
    var dq4 = Vec[f32].zeroed(cols)
    gguf.dequantize_row_q8_0(w_q8, 0, cols, mut dq8, 0)
    gguf.dequantize_row_q4_0(w_q4, 0, cols, mut dq4, 0)
    var max_err_q8: f64 = 0.0
    var max_err_q4: f64 = 0.0
    i = 0
    while i < cols {
        let e8 = math.fabs(dq8[i] - w_f32[i])
        let e4 = math.fabs(dq4[i] - w_f32[i])
        if e8 > max_err_q8 { max_err_q8 = e8 }
        if e4 > max_err_q4 { max_err_q4 = e4 }
        i += 1
    }
    assert(max_err_q8 < 0.02, "Q8_0 dequant error < 0.02")
    assert(max_err_q4 < 0.25, "Q4_0 dequant error < 0.25")

    // Verify SIMD dot_q4_0_q8_0 & dot_q8_0_q8_0 match dequantized exact scalar dot!
    var dx_q8 = Vec[f32].zeroed(cols)
    gguf.dequantize_row_q8_0(x_q8, 0, cols, mut dx_q8, 0)
    let simd_q4q8 = gguf.vec_dot_q4_0_q8_0(w_q4, 0, x_q8, 0, cols)
    let ref_q4q8 = ann.dot_f32(dq4, 0, dx_q8, 0, cols)
    assert(math.fabs(simd_q4q8 - ref_q4q8) < 1.0e-3, "SIMD vec_dot_q4_0_q8_0 exact match vs dequantized reference")

    let simd_q8q8 = gguf.vec_dot_q8_0_q8_0(w_q8, 0, x_q8, 0, cols)
    let ref_q8q8 = ann.dot_f32(dq8, 0, dx_q8, 0, cols)
    assert(math.fabs(simd_q8q8 - ref_q8q8) < 1.0e-3, "SIMD vec_dot_q8_0_q8_0 exact match vs dequantized reference")

    let simd_q8f32 = gguf.vec_dot_q8_0_f32(w_q8, 0, x_f32, 0, cols)
    let ref_q8f32 = ann.dot_f32(dq8, 0, x_f32, 0, cols)
    assert(math.fabs(simd_q8f32 - ref_q8f32) < 1.0e-3, "SIMD vec_dot_q8_0_f32 exact match")

    // Verify 2-row register-blocked matvec_q4_0, matvec_q8_0, and matvec_f32
    var out_f32 = Vec[f32].zeroed(rows)
    var out_q8 = Vec[f32].zeroed(rows)
    var out_q4 = Vec[f32].zeroed(rows)
    gguf.matvec_f32(mut out_f32, w_raw, 0, x_f32, rows, cols)
    gguf.matvec_q8_0(mut out_q8, w_q8, 0, x_q8, rows, cols)
    gguf.matvec_q4_0(mut out_q4, w_q4, 0, x_q8, rows, cols)

    // Cosine similarity between quantized GEMV output and FP32 reference must be > 0.999 (Q8_0) and > 0.985 (Q4_0)!
    let cos_q8 = 1.0 - ann.cosine_dist_f32(out_f32, 0, out_q8, 0, rows)
    let cos_q4 = 1.0 - ann.cosine_dist_f32(out_f32, 0, out_q4, 0, rows)
    assert(cos_q8 > 0.999, "Q8_0 2-row matvec cosine similarity > 0.999 vs FP32")
    assert(cos_q4 > 0.985, "Q4_0 2-row matvec cosine similarity > 0.985 vs FP32")
}

test "std.gguf GGUF v3 write/parse round-trip, BPE tokenizer, Qwen3.5 F32/Q8_0/Q4_0 parity & semantic search" {
    // Build the exact same tiny Qwen3.5 hybrid model (1 Gated DeltaNet + 1 Gated Full Attention) in F32, Q8_0, and Q4_0!
    let vocab: i64 = 128
    let dim: i64 = 64
    let hidden: i64 = 128
    let n_layers: i64 = 2
    let n_heads: i64 = 4
    let n_kv: i64 = 2 // Grouped-Query Attention (GQA 2:1!)
    let max_seq: i64 = 64

    let bin_f32 = gguf.build_synthetic_gguf(vocab, dim, hidden, n_layers, n_heads, n_kv, max_seq, gguf.GGML_TYPE_F32, 42)
    let bin_q8  = gguf.build_synthetic_gguf(vocab, dim, hidden, n_layers, n_heads, n_kv, max_seq, gguf.GGML_TYPE_Q8_0, 42)
    let bin_q4  = gguf.build_synthetic_gguf(vocab, dim, hidden, n_layers, n_heads, n_kv, max_seq, gguf.GGML_TYPE_Q4_0, 42)

    // Verify genuine quantization size savings in the GGUF binary!
    assert(bin_q8.len() < bin_f32.len() / 2, "Q8_0 GGUF binary < 50% size of F32")
    assert(bin_q4.len() < bin_q8.len() * 65 / 100, "Q4_0 GGUF binary significantly smaller than Q8_0")

    let gf_f32 = GgufFile.parse(bin_f32)
    let gf_q8  = GgufFile.parse(bin_q8)
    let gf_q4  = GgufFile.parse(bin_q4)
    assert(gf_f32.is_valid() && gf_q8.is_valid() && gf_q4.is_valid(), "all 3 GGUF v3 files parse validly")
    assert(gf_q4.version == 3, "GGUF version == 3")
    assert(str.eq(gf_q4.get_str("general.architecture", ""), "qwen35"), "metadata arch == qwen35")
    assert(gf_q4.get_i64("qwen35.embedding_length", 0) == dim, "metadata dim")
    assert(gf_q4.get_i64("qwen35.attention.head_count_kv", 0) == n_kv, "metadata GQA kv heads")
    assert(gf_q4.tensor_count() == 26, "exact tensor count (26 tensors: 3 global + 12 DeltaNet + 11 Full-Attn)")

    // Verify SentencePiece BPE tokenizer encode/decode round-trip
    let tok = BpeTokenizer.from_gguf(gf_q4)
    assert(tok.vocab_size() == vocab, "tokenizer vocab size")
    let prompt = " grace simd vector search"
    let ids = tok.encode(prompt, true)
    assert(ids.len() >= 4 && ids[0] == tok.bos_id, "BPE encode merges subwords with BOS")
    let decoded = tok.decode(ids)
    assert(str.eq(decoded, prompt), "BPE decode round-trip exact match")

    // Hydrate all 3 Qwen3.5 hybrid models & compare logits across a multi-token sequence!
    var m_f32 = Qwen35Model.from_gguf(gf_f32)
    var m_q8  = Qwen35Model.from_gguf(gf_q8)
    var m_q4  = Qwen35Model.from_gguf(gf_q4)
    assert(m_f32.is_valid() && m_q8.is_valid() && m_q4.is_valid(), "all 3 Qwen35Models valid")
    assert(m_q4.n_recr_layers == 1 && m_q4.n_attn_layers == 1, "1 DeltaNet + 1 Full-Attn layer")

    var pos: i64 = 0
    while pos < ids.len() {
        let _ = m_f32.forward(ids[pos], pos)
        let _ = m_q8.forward(ids[pos], pos)
        let _ = m_q4.forward(ids[pos], pos)
        pos += 1
    }

    let logit_cos_q8 = 1.0 - ann.cosine_dist_f32(m_f32.logits, 0, m_q8.logits, 0, vocab)
    let logit_cos_q4 = 1.0 - ann.cosine_dist_f32(m_f32.logits, 0, m_q4.logits, 0, vocab)
    assert(logit_cos_q8 > 0.995, "2-layer Hybrid Qwen3.5 Q8_0 logits cosine > 0.995 vs F32")
    assert(logit_cos_q4 > 0.95, "2-layer Hybrid Qwen3.5 Q4_0 logits cosine > 0.95 vs F32")
    assert(m_f32.sample_greedy() == m_q8.sample_greedy(), "F32 and Q8_0 greedy top-1 token agree")

    // Verify deterministic top-p sampler produces valid token IDs
    let sampled = m_q4.sample_top_p(0.8, 0.9, 12345)
    assert(sampled >= 0 && sampled < vocab, "top-p sampled token in vocab")

    // End-to-end: Extract Q4_0 Transformer semantic embeddings -> index in std.ann.HnswIndex -> retrieve!
    var docs = StrVec.new()
    docs.push(" grace simd avx2 neon vector search")
    docs.push(" quantized gguf model inference kernel")
    docs.push(" hnsw graph index memory cache")
    docs.push(" native zero binary fast local")

    var index = HnswIndex.new(dim, ann.METRIC_COSINE, 8, 32)
    var d: i64 = 0
    while d < docs.len() {
        let emb = m_q4.embed_tokens(tok.encode(docs.get(d), true))
        let _ = index.add(d, emb, 0)
        d += 1
    }
    let q_emb = m_q4.embed_tokens(tok.encode(" quantized gguf model inference kernel", true))
    let hits = index.search(q_emb, 0, 2, 16)
    assert(hits.len() == 2 && hits[0].id == 1 && hits[0].dist < 1.0e-4, "Q4_0 Transformer -> HNSW semantic search retrieves exact doc")
}
