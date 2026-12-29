// bench/grace/bench_ai.grace — Pure-Grace Benchmark Harness for std.ann & std.gguf
//
// Modes:
//   hnsw  <dataset.bin> <queries.bin> <gt.bin> <N> <Q> <dim> <M> <ef_c> <ef_s>
//   ivfpq <dataset.bin> <queries.bin> <gt.bin> <N> <Q> <dim> <nlist> <pq_m> <ksub> <nprobe>
//   gguf  <model.gguf> <n_gen>
//   export_gguf <out_q4.gguf> <out_q8.gguf>
//   kernels

use std.str
use std.fs
use std.sys
use std.time
use std.math
use std.hint
use std.ann
use std.ann.{SearchHit, HnswIndex, IvfPqIndex}
use std.gguf
use std.gguf.{GgufFile, Qwen35Model}

fn load_f32_bin(path: str, count: i64) -> Vec[f32] with fs.Read {
    let raw = fs.read_bytes(path)
    var out = Vec[f32].zeroed(count)
    var i: i64 = 0
    while i < count && i * 4 + 4 <= raw.len() {
        out[i] = raw.read_f32_le(i * 4)
        i += 1
    }
    out
}

fn load_u32_bin(path: str, count: i64) -> Vec[u32] with fs.Read {
    let raw = fs.read_bytes(path)
    var out = Vec[u32].zeroed(count)
    var i: i64 = 0
    while i < count && i * 4 + 4 <= raw.len() {
        out[i] = raw.read_u32_le(i * 4)
        i += 1
    }
    out
}

fn recall_vs_gt(hits: Vec[SearchHit], gt: Vec[u32], q_idx: i64, k: i64) -> f64 {
    let base = q_idx * k
    var matched: i64 = 0
    var i: i64 = 0
    while i < hits.len() && i < k {
        let hid = hits[i].id
        var j: i64 = 0
        while j < k {
            if gt[base + j] == hid {
                matched += 1
                break
            }
            j += 1
        }
        i += 1
    }
    (matched as f64) / (k as f64)
}

fn run_hnsw(ds_path: str, q_path: str, gt_path: str, n: i64, nq: i64, dim: i64, m: i64, ef_c: i64, ef_s: i64) -> i64 with fs.Read {
    let vecs = load_f32_bin(ds_path, n * dim)
    let queries = load_f32_bin(q_path, nq * dim)
    let gt = load_u32_bin(gt_path, nq * 10)

    var idx = HnswIndex.new(dim, ann.METRIC_L2, m, ef_c)
    idx.reserve(n)

    let t_b0 = time.now_ns()
    var i: i64 = 0
    while i < n {
        let _ = idx.add(i, vecs, i * dim)
        i += 1
    }
    let build_ms = ((time.now_ns() - t_b0) as f64) / 1.0e6

    // Warmup 20 queries
    i = 0
    while i < 20 && i < nq {
        let _ = idx.search(queries, i * dim, 10, ef_s)
        i += 1
    }

    // Timed search over all `nq` queries (3 passes for stable low-jitter timing)
    let passes: i64 = 3
    let t_q0 = time.now_ns()
    var checksum: i64 = 0
    var p: i64 = 0
    while p < passes {
        var q: i64 = 0
        while q < nq {
            let hits = idx.search(queries, q * dim, 10, ef_s)
            if hits.len() > 0 { checksum += hits[0].id }
            q += 1
        }
        p += 1
    }
    let q_sec = ((time.now_ns() - t_q0) as f64) / 1.0e9
    let _ = hint.black_box(checksum)
    let qps = ((nq * passes) as f64) / q_sec
    let lat_us = (q_sec * 1.0e6) / ((nq * passes) as f64)

    // Compute exact Recall@10 across all `nq` queries
    var rec: f64 = 0.0
    var q: i64 = 0
    while q < nq {
        let hits = idx.search(queries, q * dim, 10, ef_s)
        rec += recall_vs_gt(hits, gt, q, 10)
        q += 1
    }
    let avg_rec = rec / (nq as f64)

    println("build_ms=" + str.from_f64(build_ms, 3) +
        " qps=" + str.from_f64(qps, 2) +
        " lat_us=" + str.from_f64(lat_us, 3) +
        " recall10=" + str.from_f64(avg_rec, 5) +
        " idx_kib=" + str.from_f64((idx.memory_bytes() as f64) / 1024.0, 2))
    0
}

fn run_ivfpq(ds_path: str, q_path: str, gt_path: str, n: i64, nq: i64, dim: i64, nlist: i64, pq_m: i64, ksub: i64, nprobe: i64) -> i64 with fs.Read {
    let vecs = load_f32_bin(ds_path, n * dim)
    let queries = load_f32_bin(q_path, nq * dim)
    let gt = load_u32_bin(gt_path, nq * 10)

    var idx = IvfPqIndex.new(dim, nlist, pq_m, ksub)
    let t_b0 = time.now_ns()
    var n_train = n
    if n_train > 4096 { n_train = 4096 }
    idx.train(vecs, n_train, 10)
    idx.add_batch(vecs, n)
    idx.compact()
    let build_ms = ((time.now_ns() - t_b0) as f64) / 1.0e6

    // Warmup
    var i: i64 = 0
    while i < 20 && i < nq {
        let _ = idx.search(queries, i * dim, 10, nprobe)
        i += 1
    }

    let passes: i64 = 3
    let t_q0 = time.now_ns()
    var checksum: i64 = 0
    var p: i64 = 0
    while p < passes {
        var q: i64 = 0
        while q < nq {
            let hits = idx.search(queries, q * dim, 10, nprobe)
            if hits.len() > 0 { checksum += hits[0].id }
            q += 1
        }
        p += 1
    }
    let q_sec = ((time.now_ns() - t_q0) as f64) / 1.0e9
    let _ = hint.black_box(checksum)
    let qps = ((nq * passes) as f64) / q_sec
    let lat_us = (q_sec * 1.0e6) / ((nq * passes) as f64)

    var rec_adc: f64 = 0.0
    var rec_rr: f64 = 0.0
    var q: i64 = 0
    while q < nq {
        let h_adc = idx.search(queries, q * dim, 10, nprobe)
        rec_adc += recall_vs_gt(h_adc, gt, q, 10)
        let h_rr = idx.search_rerank(queries, q * dim, 10, nprobe, 40, vecs)
        rec_rr += recall_vs_gt(h_rr, gt, q, 10)
        q += 1
    }

    println("build_ms=" + str.from_f64(build_ms, 3) +
        " qps=" + str.from_f64(qps, 2) +
        " lat_us=" + str.from_f64(lat_us, 3) +
        " recall10=" + str.from_f64(rec_adc / (nq as f64), 5) +
        " recall10_rr=" + str.from_f64(rec_rr / (nq as f64), 5) +
        " idx_kib=" + str.from_f64((idx.memory_bytes() as f64) / 1024.0, 2))
    0
}

fn run_gguf(model_path: str, n_gen: i64) -> i64 with fs.Read {
    let t_load0 = time.now_ns()
    let data = fs.read_bytes(model_path)
    let gf = GgufFile.parse(data)
    var model = Qwen35Model.from_gguf(gf)
    let load_ms = ((time.now_ns() - t_load0) as f64) / 1.0e6

    // Warmup + prompt eval (BOS=1, then 3 prompt tokens)
    let _ = model.forward(1, 0)
    let _ = model.forward(10, 1)
    let _ = model.forward(20, 2)
    let _ = model.forward(30, 3)
    var tok = model.sample_greedy()
    let first_tok = tok

    let t_gen0 = time.now_ns()
    var g: i64 = 0
    var pos: i64 = 4
    var tok_hash: i64 = first_tok
    while g < n_gen {
        let _ = model.forward(tok, pos)
        tok = model.sample_greedy()
        tok_hash = (tok_hash * 31 + tok) & 0x7FFFFFFF
        pos += 1
        g += 1
    }
    let gen_sec = ((time.now_ns() - t_gen0) as f64) / 1.0e9
    let tok_s = (n_gen as f64) / gen_sec
    let ms_tok = (gen_sec * 1000.0) / (n_gen as f64)

    println("load_ms=" + str.from_f64(load_ms, 3) +
        " tok_s=" + str.from_f64(tok_s, 2) +
        " ms_tok=" + str.from_f64(ms_tok, 3) +
        " first_tok=" + str.from_i64(first_tok) +
        " hash=" + str.from_i64(tok_hash))
    0
}

fn run_export_gguf(q4_path: str, q8_path: str) -> i64 with fs.Write {
    // 8-layer Qwen3.5 hybrid (6 Gated DeltaNet + 2 Gated Full Attn, exact 3:1 ratio), dim=512, hidden=1536, heads=8, kv=4, vocab=4096 (~31M params)
    let b_q4 = gguf.build_synthetic_gguf(4096, 512, 1536, 8, 8, 4, 256, gguf.GGML_TYPE_Q4_0, 2026)
    let b_q8 = gguf.build_synthetic_gguf(4096, 512, 1536, 8, 8, 4, 256, gguf.GGML_TYPE_Q8_0, 2026)
    let _ = fs.write_bytes(q4_path, b_q4)
    let _ = fs.write_bytes(q8_path, b_q8)
    println("q4_bytes=" + str.from_i64(b_q4.len()) + " q8_bytes=" + str.from_i64(b_q8.len()))
    0
}

fn run_kernels() -> i64 {
    let dim: i64 = 1024
    var a = Vec[f32].zeroed(dim)
    var b = Vec[f32].zeroed(dim)
    var i: i64 = 0
    while i < dim {
        a[i] = ((i % 17) - 8) as f64 * 0.125
        b[i] = ((i % 13) - 6) as f64 * 0.125
        i += 1
    }
    let reps: i64 = 500000
    var sink: f64 = 0.0
    var t0 = time.now_ns()
    i = 0
    while i < reps {
        sink += ann.dot_f32(a, 0, b, 0, dim)
        i += 1
    }
    let dot_ms = ((time.now_ns() - t0) as f64) / 1.0e6
    let _ = hint.black_box(math.f64_to_bits(sink))

    sink = 0.0
    t0 = time.now_ns()
    i = 0
    while i < reps {
        sink += ann.l2_sq_f32(a, 0, b, 0, dim)
        i += 1
    }
    let l2_ms = ((time.now_ns() - t0) as f64) / 1.0e6
    let _ = hint.black_box(math.f64_to_bits(sink))

    let rows: i64 = 2048
    let cols: i64 = 1024
    var mat = Vec[f32].zeroed(rows * cols)
    i = 0
    while i < rows * cols {
        mat[i] = (((i * 7) % 19) - 9) as f64 * 0.1
        i += 1
    }
    let q4_rb = gguf.row_bytes(gguf.GGML_TYPE_Q4_0, cols)
    let q8_rb = gguf.row_bytes(gguf.GGML_TYPE_Q8_0, cols)
    var w_q4 = Bytes.zeroed(rows * q4_rb)
    var w_q8 = Bytes.zeroed(rows * q8_rb)
    var x_q8 = Bytes.zeroed(q8_rb)
    gguf.quantize_row_q8_0(a, 0, cols, mut x_q8, 0)
    var r: i64 = 0
    while r < rows {
        gguf.quantize_row_q4_0(mat, r * cols, cols, mut w_q4, r * q4_rb)
        gguf.quantize_row_q8_0(mat, r * cols, cols, mut w_q8, r * q8_rb)
        r += 1
    }
    var out = Vec[f32].zeroed(rows)
    let mv_reps: i64 = 200
    gguf.matvec_q4_0(mut out, w_q4, 0, x_q8, rows, cols)
    t0 = time.now_ns()
    i = 0
    while i < mv_reps { gguf.matvec_q4_0(mut out, w_q4, 0, x_q8, rows, cols); i += 1 }
    let q4_ms = ((time.now_ns() - t0) as f64) / 1.0e6
    let _ = hint.black_box(math.f64_to_bits(out[0]))

    gguf.matvec_q8_0(mut out, w_q8, 0, x_q8, rows, cols)
    t0 = time.now_ns()
    i = 0
    while i < mv_reps { gguf.matvec_q8_0(mut out, w_q8, 0, x_q8, rows, cols); i += 1 }
    let q8_ms = ((time.now_ns() - t0) as f64) / 1.0e6
    let _ = hint.black_box(math.f64_to_bits(out[0]))

    let dot_gflops = ((reps * dim * 2) as f64) / (dot_ms / 1000.0) / 1.0e9
    let l2_gflops = ((reps * dim * 3) as f64) / (l2_ms / 1000.0) / 1.0e9
    let q4_gops = ((mv_reps * rows * cols * 2) as f64) / (q4_ms / 1000.0) / 1.0e9
    let q8_gops = ((mv_reps * rows * cols * 2) as f64) / (q8_ms / 1000.0) / 1.0e9

    println("dot_gflops=" + str.from_f64(dot_gflops, 2) +
        " l2_gflops=" + str.from_f64(l2_gflops, 2) +
        " q4_gops=" + str.from_f64(q4_gops, 2) +
        " q8_gops=" + str.from_f64(q8_gops, 2))
    0
}

pub fn main() -> i64 {
    if sys.argc() < 2 {
        eprintln("usage: bench_ai <hnsw|ivfpq|gguf|export_gguf|kernels> ...")
        return 2
    }
    let mode = sys.arg(1)
    if str.eq(mode, "hnsw") {
        return run_hnsw(
            sys.arg(2), sys.arg(3), sys.arg(4),
            str.parse_i64_or(sys.arg(5), 20000),
            str.parse_i64_or(sys.arg(6), 500),
            str.parse_i64_or(sys.arg(7), 128),
            str.parse_i64_or(sys.arg(8), 16),
            str.parse_i64_or(sys.arg(9), 100),
            str.parse_i64_or(sys.arg(10), 64)
        )
    }
    if str.eq(mode, "ivfpq") {
        return run_ivfpq(
            sys.arg(2), sys.arg(3), sys.arg(4),
            str.parse_i64_or(sys.arg(5), 20000),
            str.parse_i64_or(sys.arg(6), 500),
            str.parse_i64_or(sys.arg(7), 128),
            str.parse_i64_or(sys.arg(8), 64),
            str.parse_i64_or(sys.arg(9), 16),
            str.parse_i64_or(sys.arg(10), 64),
            str.parse_i64_or(sys.arg(11), 8)
        )
    }
    if str.eq(mode, "gguf") {
        return run_gguf(sys.arg(2), str.parse_i64_or(sys.arg(3), 64))
    }
    if str.eq(mode, "export_gguf") {
        return run_export_gguf(sys.arg(2), sys.arg(3))
    }
    if str.eq(mode, "kernels") {
        return run_kernels()
    }
    1
}
