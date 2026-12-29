// tests/ann_tests.grace — Comprehensive verification of Pure-Grace SIMD Vector Search (`std.ann`):
// - `@packed` cache-line structs (`SearchHit` 8B, `HnswNodeMeta` 16B, `AnnFileHeader` 32B)
// - 4x-unrolled `f32x8` FMA distance kernels (dot, L2², cosine, L2 normalize)
// - SQ8 symmetric int8 (`u8x32.dot_i8` -> AVX2 vpmaddwd / NEON sdot) & 1-bit POPCNT Hamming
// - Embeddable HNSW index (L2, Cosine, Dot, Recall@10 > 0.95, `.gann` binary round-trip)
// - Embeddable IVF-PQ index (k-means++ training, 32x compression, ADC LUT scan, rerank, `.gann` round-trip)

use std.math
use std.ann
use std.ann.{SearchHit, HnswNodeMeta, AnnFileHeader, HnswIndex, IvfPqIndex}

fn next_rng(s0: i64) -> i64 {
    var z = s0 + -7046029254386353131
    z = (z ^ ((z >> 30) & 0x3FFFFFFFF)) * -4658895280553007687
    z = (z ^ ((z >> 27) & 0x1FFFFFFFFF)) * -7723592293110705685
    z ^ ((z >> 31) & 0x1FFFFFFFF)
}

fn rng_f64(s: i64) -> f64 {
    let bits = (s >> 11) & 0x1FFFFFFFFFFFFF
    ((bits as f64) * (2.0 / 9007199254740992.0)) - 1.0
}

// Generates `n` realistic clustered embeddings in `dim` dimensions (`n_clusters` Gaussian-like clusters)
fn make_clustered_vectors(n: i64, dim: i64, n_clusters: i64, seed0: i64) -> Vec[f32] {
    var s = seed0
    var centers = Vec[f32].zeroed(n_clusters * dim)
    var c: i64 = 0
    while c < n_clusters {
        var j: i64 = 0
        while j < dim {
            s = next_rng(s)
            centers[c * dim + j] = rng_f64(s) * 2.0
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
            let noise = rng_f64(s) * 0.25
            out[i * dim + j] = centers[cid * dim + j] + noise
            j += 1
        }
        i += 1
    }
    out
}

test "std.ann @packed struct sizes and SIMD f32x8 / SQ8 / binary distance kernels" {
    assert(sizeof(SearchHit) == 8, "SearchHit must be packed 8 bytes")
    assert(alignof(SearchHit) == 1, "SearchHit alignof == 1")
    assert(sizeof(HnswNodeMeta) == 16, "HnswNodeMeta must be packed 16 bytes")
    assert(sizeof(AnnFileHeader) == 32, "AnnFileHeader must be packed 32 bytes")

    // Test non-multiple-of-32 dimension (75 = 2*32 + 8 + 3 tail) to exercise ALL SIMD + scalar paths
    let dim: i64 = 75
    var a = Vec[f32].zeroed(dim)
    var b = Vec[f32].zeroed(dim)
    var ref_dot: f64 = 0.0
    var ref_l2: f64 = 0.0
    var ref_na: f64 = 0.0
    var ref_nb: f64 = 0.0
    var i: i64 = 0
    while i < dim {
        let va = ((i % 13) - 6) as f64 * 0.25
        let vb = ((i % 11) - 5) as f64 * 0.30
        a[i] = va
        b[i] = vb
        ref_dot += va * vb
        let d = va - vb
        ref_l2 += d * d
        ref_na += va * va
        ref_nb += vb * vb
        i += 1
    }

    let got_dot = ann.dot_f32(a, 0, b, 0, dim)
    let got_l2 = ann.l2_sq_f32(a, 0, b, 0, dim)
    let got_cos = ann.cosine_dist_f32(a, 0, b, 0, dim)
    let ref_cos = 1.0 - ref_dot / math.sqrt(ref_na * ref_nb)

    assert(math.fabs(got_dot - ref_dot) < 1.0e-4, "f32x8 dot_f32 exactness")
    assert(math.fabs(got_l2 - ref_l2) < 1.0e-4, "f32x8 l2_sq_f32 exactness")
    assert(math.fabs(got_cos - ref_cos) < 1.0e-5, "f32x8 cosine_dist_f32 exactness")

    // L2 normalize in place
    var u = Vec[f32].zeroed(dim)
    i = 0
    while i < dim { u[i] = a[i]; i += 1 }
    let orig_norm = ann.l2_normalize_f32(mut u, 0, dim)
    assert(math.fabs(orig_norm - math.sqrt(ref_na)) < 1.0e-4, "l2_normalize returns original norm")
    assert(math.fabs(ann.l2_norm_f32(u, 0, dim) - 1.0) < 1.0e-5, "normalized vector has unit norm")

    // SQ8 symmetric int8 quantization + AVX2/NEON dot_sq8 (dim = 75 exercises u8x32 + u8x16 + scalar!)
    var qa = Bytes.zeroed(dim)
    var qb = Bytes.zeroed(dim)
    let sa = ann.quantize_sq8(a, 0, dim, mut qa, 0)
    let sb = ann.quantize_sq8(b, 0, dim, mut qb, 0)
    let sq8_dot = (ann.dot_sq8(qa, 0, qb, 0, dim) as f64) * sa * sb
    assert(math.fabs(sq8_dot - ref_dot) < 0.25, "SQ8 SIMD dot closely matches FP32 dot")

    // Binary quantization + hardware POPCNT Hamming
    var ba = Vec[u64].zeroed(2)
    var bb = Vec[u64].zeroed(2)
    ann.binarize_f32(a, 0, dim, mut ba, 0)
    ann.binarize_f32(b, 0, dim, mut bb, 0)
    let ham_self = ann.hamming_u64(ba, 0, ba, 0, 2)
    let ham_ab = ann.hamming_u64(ba, 0, bb, 0, 2)
    assert(ham_self == 0, "hamming distance to self is 0")
    assert(ham_ab > 0 && ham_ab <= dim, "hamming distance in valid range")
}

test "std.ann HnswIndex L2 & Cosine high Recall@10 and .gann binary persistence" {
    let n: i64 = 600
    let dim: i64 = 64
    let vecs = make_clustered_vectors(n, dim, 12, 0x12345678)

    // 1. L2 HNSW Index
    var idx = HnswIndex.new(dim, ann.METRIC_L2, 16, 80)
    idx.reserve(n)
    var i: i64 = 0
    while i < n {
        let _ = idx.add(1000 + i, vecs, i * dim)
        i += 1
    }
    assert(idx.len() == n, "HNSW count matches")
    assert(idx.dim() == dim, "HNSW dim matches")
    assert(idx.memory_bytes() > n * dim * 4, "HNSW memory accounting")

    // Verify exact top-1 self-retrieval + high Recall@10 across 25 queries
    var total_recall: f64 = 0.0
    let nq: i64 = 25
    var q: i64 = 0
    while q < nq {
        let target = q * 23
        let approx = idx.search(vecs, target * dim, 10, 64)
        let exact = idx.search_exact(vecs, target * dim, 10)
        assert(approx.len() == 10 && exact.len() == 10, "returns 10 hits")
        assert(approx[0].id == 1000 + target, "top-1 self-match exact external ID")
        assert(approx[0].dist < 1.0e-5, "self-match L2 distance is 0")
        total_recall += ann.recall_at_k(approx, exact, 10)
        q += 1
    }
    let avg_recall = total_recall / (nq as f64)
    assert(avg_recall >= 0.95, "HNSW L2 Recall@10 must be >= 95%")

    // 2. Binary .gann serialization & exact reload parity
    let blob = idx.to_bytes()
    assert(blob.len() > 48, ".gann blob non-empty")
    var loaded = HnswIndex.from_bytes(blob)
    assert(loaded.len() == idx.len() && loaded.dim() == idx.dim() && loaded.max_level() == idx.max_level(), "reloaded HNSW header matches")
    let h_orig = idx.search(vecs, 42 * dim, 10, 64)
    let h_load = loaded.search(vecs, 42 * dim, 10, 64)
    assert(h_orig.len() == h_load.len(), "reloaded hit count")
    i = 0
    while i < 10 {
        assert(h_orig[i].id == h_load[i].id, "bit-exact reloaded HNSW neighbor ID")
        assert(math.fabs(h_orig[i].dist - h_load[i].dist) < 1.0e-6, "bit-exact reloaded HNSW distance")
        i += 1
    }

    // 3. Cosine HNSW Index
    var cidx = HnswIndex.new(dim, ann.METRIC_COSINE, 16, 80)
    i = 0
    while i < 300 {
        let _ = cidx.add(i, vecs, i * dim)
        i += 1
    }
    var cos_rec: f64 = 0.0
    q = 0
    while q < 15 {
        let target = q * 17
        let a_hits = cidx.search(vecs, target * dim, 10, 64)
        let e_hits = cidx.search_exact(vecs, target * dim, 10)
        assert(a_hits[0].id == target && a_hits[0].dist < 1.0e-4, "cosine self-match")
        cos_rec += ann.recall_at_k(a_hits, e_hits, 10)
        q += 1
    }
    assert(cos_rec / 15.0 >= 0.95, "HNSW Cosine Recall@10 must be >= 95%")
}

test "std.ann IvfPqIndex 32x compression, ADC LUT search, reranking, and .gann round-trip" {
    let n: i64 = 800
    let dim: i64 = 64
    let vecs = make_clustered_vectors(n, dim, 16, 0xCAFEBABE)

    // 64-dim FP32 (256 bytes/vec) -> PQ8 (8 bytes/vec) = 32.0x compression!
    var ivf = IvfPqIndex.new(dim, 16, 8, 32)
    assert(math.fabs(ivf.compression_ratio() - 32.0) < 1.0e-6, "64D PQ8 compression ratio == 32x")
    ivf.train(vecs, n, 10)
    assert(ivf.is_trained(), "IVF-PQ marked trained")
    ivf.add_batch(vecs, n)
    assert(ivf.len() == n, "IVF-PQ vector count")

    // Exact ground truth reference using HnswIndex.search_exact
    var ref_idx = HnswIndex.new(dim, ann.METRIC_L2, 8, 16)
    var i: i64 = 0
    while i < n { let _ = ref_idx.add(i, vecs, i * dim); i += 1 }

    var adc_top1_hits: i64 = 0
    var rerank_recall: f64 = 0.0
    let nq: i64 = 20
    var q: i64 = 0
    while q < nq {
        let target = q * 37
        let exact = ref_idx.search_exact(vecs, target * dim, 10)
        let adc = ivf.search(vecs, target * dim, 10, 6)
        assert(adc.len() == 10, "IVF-PQ ADC returns 10 hits")
        // Target should be near the top of ADC results
        var found = false
        var j: i64 = 0
        while j < adc.len() {
            if adc[j].id == target { found = true; break }
            j += 1
        }
        if found { adc_top1_hits += 1 }

        // Two-stage ADC + exact f32x8 rerank over top 40 candidates
        let reranked = ivf.search_rerank(vecs, target * dim, 10, 6, 40, vecs)
        assert(reranked[0].id == target, "IVF-PQ + rerank recovers exact top-1")
        rerank_recall += ann.recall_at_k(reranked, exact, 10)
        q += 1
    }
    assert(adc_top1_hits >= 18, "IVF-PQ 32x compressed ADC finds target in top-10 >= 90% of queries")
    assert(rerank_recall / (nq as f64) >= 0.90, "IVF-PQ + f32x8 rerank Recall@10 >= 90%")

    // .gann binary round-trip for IVF-PQ
    let blob = ivf.to_bytes()
    var loaded = IvfPqIndex.from_bytes(blob)
    assert(loaded.len() == ivf.len() && loaded.dim() == ivf.dim() && loaded.is_trained(), "IVF-PQ reload header")
    let r1 = ivf.search(vecs, 15 * dim, 10, 6)
    let r2 = loaded.search(vecs, 15 * dim, 10, 6)
    i = 0
    while i < 10 {
        assert(r1[i].id == r2[i].id, "bit-exact reloaded IVF-PQ hit ID")
        assert(math.fabs(r1[i].dist - r2[i].dist) < 1.0e-5, "bit-exact reloaded IVF-PQ distance")
        i += 1
    }
}
