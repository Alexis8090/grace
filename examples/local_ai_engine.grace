// examples/local_ai_engine.grace — Pure-Grace SIMD Vector Search & Local GGUF AI Engine
//
// A complete, embeddable local AI engine compiled to a single ~100 KB native binary
// with ZERO Python, ZERO C++ runtime, ZERO libm, and ZERO custom C code:
//   - `std.ann`: AVX2/NEON `f32x8` FMA HNSW & 32x-compressed IVF-PQ vector search
//   - `std.gguf`: Zero-copy GGUF v3 parser/writer & `Q4_0`/`Q8_0` SIMD Qwen3.5 Hybrid Transformer
//   - `@packed` hardware-exact structs (`SearchHit` 8B, `HnswNodeMeta` 16B, `BlockQ4_0` 18B, `BlockQ8_0` 34B)
//
// Usage:
//   grace build examples/local_ai_engine.grace --release -o local-ai
//   ./local-ai                          # End-to-end showcase (GGUF Q4_0/Q8_0 + HNSW + IVF-PQ)
//   ./local-ai --bench                  # Full SIMD, GEMV, 10k-vec HNSW/IVF-PQ & Transformer benchmarks
//   ./local-ai --run-gguf model.gguf --prompt "Once upon a time" --tokens 32
//   ./local-ai --export-gguf tiny_q4.gguf

use std.str
use std.fs
use std.sys
use std.cli
use std.cli.{Cli}
use std.time
use std.math
use std.hint
use std.ann
use std.ann.{SearchHit, HnswNodeMeta, AnnFileHeader, HnswIndex, IvfPqIndex}
use std.gguf
use std.gguf.{GgufHeader, BlockQ4_0, BlockQ8_0, GgufTensorInfo, GgufFile, BpeTokenizer, Qwen35Model}

fn next_rng(s0: i64) -> i64 {
    var z = s0 + -7046029254386353131
    z = (z ^ ((z >> 30) & 0x3FFFFFFFF)) * -4658895280553007687
    z = (z ^ ((z >> 27) & 0x1FFFFFFFFF)) * -7723592293110705685
    z ^ ((z >> 31) & 0x1FFFFFFFF)
}

fn rng_unit(s: i64) -> f64 {
    (((s >> 11) & 0x1FFFFFFFFFFFFF) as f64) * (2.0 / 9007199254740992.0) - 1.0
}

fn fmt2(x: f64) -> str { str.from_f64(x, 2) }
fn fmt3(x: f64) -> str { str.from_f64(x, 3) }

fn make_clustered(n: i64, dim: i64, n_clusters: i64, seed0: i64) -> Vec[f32] {
    var s = seed0
    var centers = Vec[f32].zeroed(n_clusters * dim)
    var c: i64 = 0
    while c < n_clusters {
        var j: i64 = 0
        while j < dim {
            s = next_rng(s)
            centers[c * dim + j] = rng_unit(s) * 2.0
            j += 1
        }
        c += 1
    }
    var out = Vec[f32].zeroed(n * dim)
    var i: i64 = 0
    while i < n {
        let cid = i % n_clusters
        var j: i64 = 0
        while j < dim {
            s = next_rng(s)
            out[i * dim + j] = centers[cid * dim + j] + rng_unit(s) * 0.25
            j += 1
        }
        i += 1
    }
    out
}

fn run_demo() -> i64 {
    println(cli.bold("Grace Pure-SIMD Vector Search & Local GGUF AI Engine"))
    println("  zero Python · zero C++ runtime · 100% pure Grace AVX2/NEON SIMD")
    println("")

    // 1. Verify @packed struct hardware layouts
    println(cli.cyan("[1/4] @packed Hardware Struct Layouts"))
    println("  SearchHit      = " + str.from_i64(sizeof(SearchHit)) + " B (align " + str.from_i64(alignof(SearchHit)) + ")  — 8 hits / 64B cache line")
    println("  HnswNodeMeta   = " + str.from_i64(sizeof(HnswNodeMeta)) + " B (align " + str.from_i64(alignof(HnswNodeMeta)) + ")  — 4 nodes / 64B cache line")
    println("  BlockQ4_0      = " + str.from_i64(sizeof(BlockQ4_0)) + " B (align " + str.from_i64(alignof(BlockQ4_0)) + ")  — exact llama.cpp Q4_0 (32 weights, 4.5 bpw)")
    println("  BlockQ8_0      = " + str.from_i64(sizeof(BlockQ8_0)) + " B (align " + str.from_i64(alignof(BlockQ8_0)) + ")  — exact llama.cpp Q8_0 (32 weights, 8.5 bpw)")
    println("  GgufHeader     = " + str.from_i64(sizeof(GgufHeader)) + " B (align " + str.from_i64(alignof(GgufHeader)) + ")  — GGUF v3 binary header")
    println("  GgufTensorInfo = " + str.from_i64(sizeof(GgufTensorInfo)) + " B (align " + str.from_i64(alignof(GgufTensorInfo)) + ")  — 1 tensor entry / 64B cache line")
    println("")

    // 2. Quantized GGUF v3 Qwen3.5 Hybrid Model (3:1 Gated DeltaNet + Gated Full Attention, F32 vs Q8_0 vs Q4_0)
    println(cli.cyan("[2/4] Zero-Copy GGUF v3 Quantized Qwen3.5 Hybrid (4L: 3 DeltaNet + 1 Gated Full Attn, dim=128)"))
    let vocab: i64 = 256
    let dim: i64 = 128
    let hidden: i64 = 256
    let layers: i64 = 4
    let bin_f32 = gguf.build_synthetic_gguf(vocab, dim, hidden, layers, 4, 2, 128, gguf.GGML_TYPE_F32, 777)
    let bin_q8  = gguf.build_synthetic_gguf(vocab, dim, hidden, layers, 4, 2, 128, gguf.GGML_TYPE_Q8_0, 777)
    let bin_q4  = gguf.build_synthetic_gguf(vocab, dim, hidden, layers, 4, 2, 128, gguf.GGML_TYPE_Q4_0, 777)

    let f32_kb = (bin_f32.len() as f64) / 1024.0
    let q8_kb  = (bin_q8.len() as f64) / 1024.0
    let q4_kb  = (bin_q4.len() as f64) / 1024.0
    println("  GGUF v3 sizes  : F32=" + fmt2(f32_kb) + " KiB | Q8_0=" + fmt2(q8_kb) + " KiB (" + fmt2(f32_kb / q8_kb) + "x) | Q4_0=" + fmt2(q4_kb) + " KiB (" + fmt2(f32_kb / q4_kb) + "x)")

    let gf_f32 = GgufFile.parse(bin_f32)
    let gf_q8  = GgufFile.parse(bin_q8)
    let gf_q4  = GgufFile.parse(bin_q4)
    let tok = BpeTokenizer.from_gguf(gf_q4)

    var m_f32 = Qwen35Model.from_gguf(gf_f32)
    var m_q8  = Qwen35Model.from_gguf(gf_q8)
    var m_q4  = Qwen35Model.from_gguf(gf_q4)

    let prompt_ids = tok.encode(" grace simd local vector search", true)
    var pos: i64 = 0
    while pos < prompt_ids.len() {
        let _ = m_f32.forward(prompt_ids[pos], pos)
        let _ = m_q8.forward(prompt_ids[pos], pos)
        let _ = m_q4.forward(prompt_ids[pos], pos)
        pos += 1
    }
    let cos_q8 = 1.0 - ann.cosine_dist_f32(m_f32.logits, 0, m_q8.logits, 0, vocab)
    let cos_q4 = 1.0 - ann.cosine_dist_f32(m_f32.logits, 0, m_q4.logits, 0, vocab)

    // Timed 32-token autoregressive KV-cached generation in Q4_0
    let t0 = time.now_ns()
    var cur_tok = m_q4.sample_greedy()
    var gen_n: i64 = 32
    var g: i64 = 0
    while g < gen_n {
        let _ = m_q4.forward(cur_tok, pos + g)
        cur_tok = m_q4.sample_greedy()
        g += 1
    }
    let dt_ms = ((time.now_ns() - t0) as f64) / 1.0e6
    let tok_s = (gen_n as f64) / (dt_ms / 1000.0)
    println("  Logit fidelity : Q8_0 cosine=" + fmt3(cos_q8) + " | Q4_0 cosine=" + fmt3(cos_q4) + " (vs F32)")
    println("  Q4_0 generate  : " + str.from_i64(gen_n) + " tokens in " + fmt2(dt_ms) + " ms (" + fmt2(tok_s) + " tok/s)")
    println("")

    // 3. End-to-End Local Semantic Search (Q4_0 Transformer Embeddings -> HNSW Cosine Index)
    println(cli.cyan("[3/4] Local Semantic Search (Q4_0 Embeddings -> Pure-Grace HNSW + .gann Round-Trip)"))
    var corpus = StrVec.new()
    corpus.push(" grace simd avx2 neon vector search")
    corpus.push(" quantized gguf model inference kernel")
    corpus.push(" hnsw graph index memory cache")
    corpus.push(" ivf pq compressed lookup table")
    corpus.push(" native zero binary fast local")
    corpus.push(" rope attention kv cache swiglu")
    corpus.push(" packed struct cache line layout")
    corpus.push(" dbm static bounds check elision")

    var hnsw = HnswIndex.new(dim, ann.METRIC_COSINE, 16, 64)
    var d: i64 = 0
    while d < corpus.len() {
        let emb = m_q4.embed_tokens(tok.encode(corpus.get(d), true))
        let _ = hnsw.add(d, emb, 0)
        d += 1
    }
    let gann_blob = hnsw.to_bytes()
    var reloaded = HnswIndex.from_bytes(gann_blob)

    let q_text = " quantized gguf model inference"
    let q_emb = m_q4.embed_tokens(tok.encode(q_text, true))
    let hits = reloaded.search(q_emb, 0, 3, 32)
    println("  Query          : \"" + str.trim(q_text) + "\" (.gann size: " + str.from_i64(gann_blob.len()) + " B)")
    var hi: i64 = 0
    while hi < hits.len() {
        let sim = 1.0 - hits[hi].dist
        println("    #" + str.from_i64(hi + 1) + " [id=" + str.from_i64(hits[hi].id) + ", sim=" + fmt3(sim) + "] " + str.trim(corpus.get(hits[hi].id)))
        hi += 1
    }
    println("")

    // 4. IVF-PQ 32x Compression Demo (1,000 × 128-dim vectors)
    println(cli.cyan("[4/4] IVF-PQ 32x Memory Compression (1,000 x 128-dim FP32 -> 16 B/vec)"))
    let ivf_n: i64 = 1000
    let ivf_vecs = make_clustered(ivf_n, dim, 16, 0x55AA1234)
    var ivf = IvfPqIndex.new(dim, 16, 16, 32)
    ivf.train(ivf_vecs, ivf_n, 8)
    ivf.add_batch(ivf_vecs, ivf_n)
    let raw_kb = ((ivf_n * dim * 4) as f64) / 1024.0
    let pq_kb = ((ivf_n * 16) as f64) / 1024.0
    let rr = ivf.search_rerank(ivf_vecs, 77 * dim, 5, 6, 32, ivf_vecs)
    println("  Raw FP32       : " + fmt2(raw_kb) + " KiB -> PQ16 codes: " + fmt2(pq_kb) + " KiB (" + fmt2(ivf.compression_ratio()) + "x compression)")
    println("  Query vec #77  : top-1 id=" + str.from_i64(rr[0].id) + " (L2²=" + fmt3(rr[0].dist) + ")")
    0
}

fn run_bench() -> i64 {
    println(cli.bold("Grace Pure-SIMD Vector Search & Quantized GGUF Benchmarks"))
    println("  arch=" + sys.arch() + " os=" + sys.os() + " (100% pure Grace, zero custom C)")
    println("")

    // 1. f32x8 FMA dot_f32 & l2_sq_f32 throughput (dim=1024, 500k iterations)
    let ddim: i64 = 1024
    let a = make_clustered(1, ddim, 1, 101)
    let b = make_clustered(1, ddim, 1, 202)
    let reps: i64 = 500000
    var sink: f64 = 0.0
    var t0 = time.now_ns()
    var i: i64 = 0
    while i < reps {
        sink += ann.dot_f32(a, 0, b, 0, ddim)
        i += 1
    }
    var dt = ((time.now_ns() - t0) as f64) / 1.0e9
    let dot_gflops = ((reps * ddim * 2) as f64) / dt / 1.0e9
    let dot_gbs = ((reps * ddim * 8) as f64) / dt / 1.0e9
    let _ = hint.black_box(math.f64_to_bits(sink))
    println("  f32x8 FMA dot_f32 (1024D)      : " + fmt2(dot_gflops) + " GFLOP/s  | " + fmt2(dot_gbs) + " GB/s (" + fmt2(dt * 1000.0) + " ms)")

    sink = 0.0
    t0 = time.now_ns()
    i = 0
    while i < reps {
        sink += ann.l2_sq_f32(a, 0, b, 0, ddim)
        i += 1
    }
    dt = ((time.now_ns() - t0) as f64) / 1.0e9
    let l2_gflops = ((reps * ddim * 3) as f64) / dt / 1.0e9
    let l2_gbs = ((reps * ddim * 8) as f64) / dt / 1.0e9
    let _ = hint.black_box(math.f64_to_bits(sink))
    println("  f32x8 FMA l2_sq_f32 (1024D)    : " + fmt2(l2_gflops) + " GFLOP/s  | " + fmt2(l2_gbs) + " GB/s (" + fmt2(dt * 1000.0) + " ms)")

    // 2. Quantized GEMV (2048 x 1024) Q4_0 x Q8_0 and Q8_0 x Q8_0 (200 iterations)
    let mrows: i64 = 2048
    let mcols: i64 = 1024
    let mat_f32 = make_clustered(mrows, mcols, 8, 303)
    let q4_rb = gguf.row_bytes(gguf.GGML_TYPE_Q4_0, mcols)
    let q8_rb = gguf.row_bytes(gguf.GGML_TYPE_Q8_0, mcols)
    var w_q4 = Bytes.zeroed(mrows * q4_rb)
    var w_q8 = Bytes.zeroed(mrows * q8_rb)
    var x_q8 = Bytes.zeroed(q8_rb)
    gguf.quantize_row_q8_0(a, 0, mcols, mut x_q8, 0)
    var r: i64 = 0
    while r < mrows {
        gguf.quantize_row_q4_0(mat_f32, r * mcols, mcols, mut w_q4, r * q4_rb)
        gguf.quantize_row_q8_0(mat_f32, r * mcols, mcols, mut w_q8, r * q8_rb)
        r += 1
    }
    var mout = Vec[f32].zeroed(mrows)
    let mv_iters: i64 = 200

    // Warmup
    gguf.matvec_q4_0(mut mout, w_q4, 0, x_q8, mrows, mcols)
    t0 = time.now_ns()
    i = 0
    while i < mv_iters {
        gguf.matvec_q4_0(mut mout, w_q4, 0, x_q8, mrows, mcols)
        i += 1
    }
    dt = ((time.now_ns() - t0) as f64) / 1.0e9
    let q4_gops = ((mv_iters * mrows * mcols * 2) as f64) / dt / 1.0e9
    let q4_gbs = ((mv_iters * mrows * q4_rb) as f64) / dt / 1.0e9
    let _ = hint.black_box(math.f64_to_bits(mout[0]))
    println("  Q4_0 x Q8_0 GEMV (2048x1024)   : " + fmt2(q4_gops) + " GOP/s    | " + fmt2(q4_gbs) + " GB/s weights (" + fmt2(dt * 1000.0 / (mv_iters as f64)) + " ms/call)")

    gguf.matvec_q8_0(mut mout, w_q8, 0, x_q8, mrows, mcols)
    t0 = time.now_ns()
    i = 0
    while i < mv_iters {
        gguf.matvec_q8_0(mut mout, w_q8, 0, x_q8, mrows, mcols)
        i += 1
    }
    dt = ((time.now_ns() - t0) as f64) / 1.0e9
    let q8_gops = ((mv_iters * mrows * mcols * 2) as f64) / dt / 1.0e9
    let q8_gbs = ((mv_iters * mrows * q8_rb) as f64) / dt / 1.0e9
    let _ = hint.black_box(math.f64_to_bits(mout[0]))
    println("  Q8_0 x Q8_0 GEMV (2048x1024)   : " + fmt2(q8_gops) + " GOP/s    | " + fmt2(q8_gbs) + " GB/s weights (" + fmt2(dt * 1000.0 / (mv_iters as f64)) + " ms/call)")

    // 3. HNSW 10,000 x 128-dim build & query QPS + Recall@10 (in-distribution noisy queries)
    let nvec: i64 = 10000
    let vdim: i64 = 128
    let vecs = make_clustered(nvec, vdim, 32, 0x99887766)
    var queries = Vec[f32].zeroed(100 * vdim)
    var qs: i64 = 0x11223344
    var qi: i64 = 0
    while qi < 100 {
        let base_idx = (qi * 97) % nvec
        var qj: i64 = 0
        while qj < vdim {
            qs = next_rng(qs)
            queries[qi * vdim + qj] = vecs[base_idx * vdim + qj] + rng_unit(qs) * 0.15
            qj += 1
        }
        qi += 1
    }
    var hnsw = HnswIndex.new(vdim, ann.METRIC_L2, 16, 100)
    hnsw.reserve(nvec)
    t0 = time.now_ns()
    i = 0
    while i < nvec {
        let _ = hnsw.add(i, vecs, i * vdim)
        i += 1
    }
    let build_ms = ((time.now_ns() - t0) as f64) / 1.0e6

    // Measure QPS over 500 searches + Recall@10 over 25 queries
    let q_reps: i64 = 500
    t0 = time.now_ns()
    var qsum: i64 = 0
    i = 0
    while i < q_reps {
        let hits = hnsw.search(queries, (i % 100) * vdim, 10, 64)
        qsum += hits[0].id
        i += 1
    }
    let q_sec = ((time.now_ns() - t0) as f64) / 1.0e9
    let _ = hint.black_box(qsum)
    var rec_sum: f64 = 0.0
    i = 0
    while i < 25 {
        let approx = hnsw.search(queries, i * vdim, 10, 64)
        let exact = hnsw.search_exact(queries, i * vdim, 10)
        rec_sum += ann.recall_at_k(approx, exact, 10)
        i += 1
    }
    println("  HNSW 10k x 128D (M=16,ef=64)   : build=" + fmt2(build_ms) + " ms | " + fmt2((q_reps as f64) / q_sec) + " QPS | Recall@10=" + fmt2(rec_sum / 25.0 * 100.0) + "%")

    // 4. IVF-PQ 10,000 x 128-dim (32x compression: PQ16)
    var ivf = IvfPqIndex.new(vdim, 64, 16, 64)
    t0 = time.now_ns()
    ivf.train(vecs, 2048, 8)
    ivf.add_batch(vecs, nvec)
    ivf.compact()
    let ivf_build_ms = ((time.now_ns() - t0) as f64) / 1.0e6
    t0 = time.now_ns()
    qsum = 0
    i = 0
    while i < q_reps {
        let hits = ivf.search(queries, (i % 100) * vdim, 10, 8)
        qsum += hits[0].id
        i += 1
    }
    let ivf_q_sec = ((time.now_ns() - t0) as f64) / 1.0e9
    let _ = hint.black_box(qsum)
    println("  IVF-PQ 10k x 128D (32x,PQ16)   : build=" + fmt2(ivf_build_ms) + " ms | " + fmt2((q_reps as f64) / ivf_q_sec) + " QPS | RAM=" + fmt2((ivf.memory_bytes() as f64) / 1024.0) + " KiB")

    // 5. End-to-End 4-Layer Q4_0 Qwen3.5 Hybrid (3 DeltaNet + 1 Gated Full Attn, dim=256, hidden=512, vocab=2048)
    let m_bin = gguf.build_synthetic_gguf(2048, 256, 512, 4, 4, 2, 128, gguf.GGML_TYPE_Q4_0, 42)
    let gf = GgufFile.parse(m_bin)
    var model = Qwen35Model.from_gguf(gf)
    let _ = model.forward(1, 0)
    t0 = time.now_ns()
    var tok_id: i64 = 1
    let n_gen: i64 = 64
    i = 1
    while i <= n_gen {
        let _ = model.forward(tok_id, i)
        tok_id = model.sample_greedy()
        i += 1
    }
    let gen_sec = ((time.now_ns() - t0) as f64) / 1.0e9
    println("  Qwen3.5-Q4_0 (4L,256D,2K vocab): " + fmt2((n_gen as f64) / gen_sec) + " tok/s (" + fmt2(gen_sec * 1000.0 / (n_gen as f64)) + " ms/tok, model=" + fmt2((m_bin.len() as f64) / 1024.0) + " KiB)")
    0
}

fn run_gguf_file(path: str, prompt: str, max_tokens: i64, temp: f64, top_p: f64) -> i64 with fs.Read {
    if !fs.exists(path) {
        eprintln("error: GGUF file not found: " + path)
        return 1
    }
    let t_load = time.now_ns()
    let data = fs.read_bytes(path)
    let gf = GgufFile.parse(data)
    if !gf.is_valid() {
        eprintln("error: invalid GGUF v2/v3 file: " + path)
        return 1
    }
    let tok = BpeTokenizer.from_gguf(gf)
    var model = Qwen35Model.from_gguf(gf)
    if !model.is_valid() {
        eprintln("error: unsupported GGUF tensor layout (expected Qwen3.5 architecture)")
        return 1
    }
    let load_ms = ((time.now_ns() - t_load) as f64) / 1.0e6
    println("loaded " + path + " (" + fmt2((data.len() as f64) / 1024.0) + " KiB, " +
        str.from_i64(model.n_layers) + "L dim=" + str.from_i64(model.dim) +
        " heads=" + str.from_i64(model.n_heads) + "/" + str.from_i64(model.n_kv_heads) +
        " vocab=" + str.from_i64(model.vocab_size) + ") in " + fmt2(load_ms) + " ms")

    let prompt_ids = tok.encode(prompt, true)
    let t0 = time.now_ns()
    var pos: i64 = 0
    while pos < prompt_ids.len() && pos < model.max_seq_len {
        let _ = model.forward(prompt_ids[pos], pos)
        pos += 1
    }
    var out_sb = StringBuilder.with_capacity(256)
    var gen: i64 = 0
    var next_tok: i64 = 0
    if temp <= 1.0e-6 { next_tok = model.sample_greedy() }
    else { next_tok = model.sample_top_p(temp, top_p, 0xCAFE + pos) }
    while gen < max_tokens && pos < model.max_seq_len {
        if next_tok == tok.eos_id { break }
        out_sb.push_str(tok.decode_token(next_tok))
        let _ = model.forward(next_tok, pos)
        pos += 1
        gen += 1
        if temp <= 1.0e-6 { next_tok = model.sample_greedy() }
        else { next_tok = model.sample_top_p(temp, top_p, 0xCAFE + pos * 31) }
    }
    let elapsed = ((time.now_ns() - t0) as f64) / 1.0e9
    println("prompt : " + prompt)
    println("output : " + out_sb.finish())
    println("speed  : " + str.from_i64(gen) + " generated + " + str.from_i64(prompt_ids.len()) + " prompt tokens in " +
        fmt2(elapsed * 1000.0) + " ms (" + fmt2(((gen + prompt_ids.len()) as f64) / elapsed) + " tok/s)")
    0
}

pub fn main() -> i64 {
    var app = Cli.new("local-ai", "0.2.12", "Pure-Grace SIMD Vector Search (std.ann) & GGUF Inference Engine (std.gguf)")
    app.flag("bench", "b", "Run full SIMD, Q4_0/Q8_0 GEMV, 10k-vector HNSW/IVF-PQ & Transformer benchmarks")
    app.opt("run-gguf", "m", "", "Load and run a Qwen3.5-architecture GGUF v2/v3 model file")
    app.opt("export-gguf", "e", "", "Export a valid synthetic Q4_0 GGUF v3 model to disk")
    app.opt("prompt", "p", " grace simd local", "Prompt text for --run-gguf")
    app.opt("tokens", "n", "32", "Max tokens to generate for --run-gguf")
    app.opt("temp", "t", "0.0", "Sampling temperature (0.0 = greedy)")
    let _ = app.parse()

    if app.wants_help() {
        println(app.help_text())
        return 0
    }
    let export_path = app.get("export-gguf")
    if str.len(export_path) > 0 {
        let blob = gguf.build_synthetic_gguf(256, 128, 256, 4, 4, 2, 128, gguf.GGML_TYPE_Q4_0, 777)
        if !fs.write_bytes(export_path, blob) {
            eprintln("error: failed to write " + export_path)
            return 1
        }
        println("exported Q4_0 GGUF v3 model -> " + export_path + " (" + str.from_i64(blob.len()) + " bytes)")
        return 0
    }
    let gguf_path = app.get("run-gguf")
    if str.len(gguf_path) > 0 {
        let ntok = str.parse_i64_or(app.get("tokens"), 32)
        let temp = str.parse_f64_or(app.get("temp"), 0.0)
        return run_gguf_file(gguf_path, app.get("prompt"), ntok, temp, 0.9)
    }
    if app.has("bench") {
        return run_bench()
    }
    run_demo()
}
