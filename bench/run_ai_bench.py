#!/usr/bin/env python3
"""Head-to-Head Industry Benchmark Suite: Pure-Grace (std.ann + std.gguf) vs Industry Leaders.

Compares 100% Pure-Grace 0.2.12 against:
  - Meta FAISS (IndexHNSWFlat + IndexIVFPQ)
  - hnswlib (Malkov reference C++ HNSW)
  - Unum USearch (SimSIMD C++ HNSW)
  - Upstream llama.cpp (Q4_0 & Q8_0 GGUF v3 inference on the EXACT SAME .gguf files)
  - NumPy (OpenBLAS/SIMD exact baseline)
  - Hand-tuned AVX2+FMA+F16C C (`clang -O3 -march=x86-64-v3`)

Methodology:
  - All engines forced single-threaded (`OMP_NUM_THREADS=1`, `threads=1`, `n_threads=1`) for apples-to-apples parity.
  - Exact same binary dataset (`20,000 x 128D` f32), exact same 500 queries, exact ground-truth Recall@10.
  - Python wrappers run batch C++ query loops (`index.search(queries, 10)`) so Python overhead is ZERO during search.
  - True isolated Peak RSS measured via minimal C `vfork() + execvp() + wait4()` harness (`bench/measure.c`).
  - Median of 3 timed runs after warmup.
"""

import json
import os
import statistics
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GRACE = str(ROOT / "build/grace")
PY_BENCH = os.environ.get("BENCH_PY", "/tmp/bench_ann_venv/bin/python")
WORK = Path("/tmp/grace_ai_bench")
WORK.mkdir(parents=True, exist_ok=True)
MEASURE_BIN = WORK / "measure"
CAPTURE_FILE = WORK / "child_stdout.txt"
GRACE_BIN_NAT = WORK / "bench_ai_grace_native"
GRACE_BIN_V3 = WORK / "bench_ai_grace_v3"
C_KERNELS_BIN = WORK / "bench_ai_c"
LOCAL_AI_BIN = WORK / "local_ai_stripped"

DATASET_BIN = WORK / "dataset.bin"
QUERIES_BIN = WORK / "queries.bin"
GT_BIN = WORK / "gt.bin"
MODEL_Q4 = WORK / "qwen35_31m_q4_0.gguf"
MODEL_Q8 = WORK / "qwen35_31m_q8_0.gguf"

N_VECS = 20_000
N_QUERIES = 500
DIM = 128
HNSW_M = 16
HNSW_EFC = 100
HNSW_EFS = 64
IVF_NLIST = 64
IVF_PQM = 16
IVF_KSUB = 64  # nbits = 6
IVF_NPROBE = 8
GGUF_NGEN = 64


def run_cmd(cmd, env=None):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
    if p.returncode != 0:
        raise RuntimeError(f"Failed ({p.returncode}): {' '.join(cmd)}\nSTDOUT:\n{p.stdout}\nSTDERR:\n{p.stderr}")
    return p.stdout.strip()


def run_measured(cmd, env=None):
    p = subprocess.run(
        [str(MEASURE_BIN), str(CAPTURE_FILE), *cmd],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env=env,
        check=True,
    )
    parts = p.stdout.strip().split()
    wall_ms = float(parts[0])
    rss_kib = int(parts[1])
    rc = int(parts[2])
    out = CAPTURE_FILE.read_text(errors="replace").strip() if CAPTURE_FILE.exists() else ""
    if rc != 0:
        raise RuntimeError(f"Child exited {rc}: {' '.join(cmd)}\nSTDOUT:\n{out}\nSTDERR:\n{p.stderr}")
    return wall_ms, rss_kib, out


def parse_kv(line):
    kv = {}
    for tok in line.splitlines()[-1].split():
        if "=" in tok:
            k, v = tok.split("=", 1)
            try:
                kv[k] = float(v)
            except ValueError:
                kv[k] = v
    return kv


def bench_abba_group(specs, env, runs=5, warmups=1):
    """ABBA-interleaved execution across all competitors to eliminate thermal/CPU drift."""
    walls = {name: [] for name, _ in specs}
    rsses = {name: [] for name, _ in specs}
    kvs = {name: [] for name, _ in specs}
    for _ in range(warmups):
        for name, cmd in specs:
            run_measured(cmd, env=env)
    for r in range(runs):
        order = specs if (r % 2 == 0) else list(reversed(specs))
        for name, cmd in order:
            w, rss, out = run_measured(cmd, env=env)
            walls[name].append(w)
            rsses[name].append(rss)
            kvs[name].append(parse_kv(out))
    out_map = {}
    for name, _ in specs:
        merged = {
            "wall_ms": round(statistics.median(walls[name]), 2),
            "peak_rss_mib": round(statistics.median(rsses[name]) / 1024.0, 2),
        }
        for k in kvs[name][0]:
            vals = [d[k] for d in kvs[name] if isinstance(d[k], (int, float))]
            merged[k] = round(statistics.median(vals), 4) if vals else kvs[name][0][k]
        out_map[name] = merged
    return out_map


def generate_dataset():
    script = f"""
import numpy as np
rng = np.random.default_rng(2026)
centers = rng.uniform(-2.0, 2.0, size=(32, {DIM})).astype(np.float32)
cids = np.arange({N_VECS}) % 32
vecs = (centers[cids] + rng.normal(0.0, 0.22, size=({N_VECS}, {DIM}))).astype(np.float32)
base_idx = (np.arange({N_QUERIES}) * 37) % {N_VECS}
queries = (vecs[base_idx] + rng.normal(0.0, 0.14, size=({N_QUERIES}, {DIM}))).astype(np.float32)

# Exact ground truth top-10 by squared L2
v2 = np.sum(vecs * vecs, axis=1)
q2 = np.sum(queries * queries, axis=1, keepdims=True)
dists = q2 + v2[None, :] - 2.0 * (queries @ vecs.T)
gt = np.argsort(dists, axis=1)[:, :10].astype(np.uint32)

vecs.tofile({str(DATASET_BIN)!r})
queries.tofile({str(QUERIES_BIN)!r})
gt.tofile({str(GT_BIN)!r})
print("dataset_ready", vecs.shape, queries.shape, gt.shape)
"""
    print("Generating shared 20,000 x 128D dataset + exact L2 ground truth...")
    print(" ", run_cmd([PY_BENCH, "-c", script]))


def write_py_runners():
    # 1. FAISS HNSW
    (WORK / "run_faiss_hnsw.py").write_text(f"""
import time, numpy as np, faiss
faiss.omp_set_num_threads(1)
vecs = np.fromfile({str(DATASET_BIN)!r}, dtype=np.float32).reshape({N_VECS}, {DIM})
queries = np.fromfile({str(QUERIES_BIN)!r}, dtype=np.float32).reshape({N_QUERIES}, {DIM})
gt = np.fromfile({str(GT_BIN)!r}, dtype=np.uint32).reshape({N_QUERIES}, 10)

idx = faiss.IndexHNSWFlat({DIM}, {HNSW_M})
idx.hnsw.efConstruction = {HNSW_EFC}
idx.hnsw.efSearch = {HNSW_EFS}
t0 = time.perf_counter()
idx.add(vecs)
build_ms = (time.perf_counter() - t0) * 1000.0

idx.search(queries[:20], 10)
passes = 3
t0 = time.perf_counter()
for _ in range(passes):
    D, I = idx.search(queries, 10)
q_sec = time.perf_counter() - t0
qps = ({N_QUERIES} * passes) / q_sec
lat_us = (q_sec * 1e6) / ({N_QUERIES} * passes)
rec = np.mean([len(set(I[i]).intersection(set(gt[i]))) / 10.0 for i in range({N_QUERIES})])
print(f"build_ms={{build_ms:.3f}} qps={{qps:.2f}} lat_us={{lat_us:.3f}} recall10={{rec:.5f}}")
""")

    # 2. hnswlib
    (WORK / "run_hnswlib.py").write_text(f"""
import time, numpy as np, hnswlib
vecs = np.fromfile({str(DATASET_BIN)!r}, dtype=np.float32).reshape({N_VECS}, {DIM})
queries = np.fromfile({str(QUERIES_BIN)!r}, dtype=np.float32).reshape({N_QUERIES}, {DIM})
gt = np.fromfile({str(GT_BIN)!r}, dtype=np.uint32).reshape({N_QUERIES}, 10)

p = hnswlib.Index(space='l2', dim={DIM})
p.set_num_threads(1)
p.init_index(max_elements={N_VECS}, ef_construction={HNSW_EFC}, M={HNSW_M}, random_seed=2026)
t0 = time.perf_counter()
p.add_items(vecs, np.arange({N_VECS}), num_threads=1)
build_ms = (time.perf_counter() - t0) * 1000.0

p.set_ef({HNSW_EFS})
p.knn_query(queries[:20], k=10, num_threads=1)
passes = 3
t0 = time.perf_counter()
for _ in range(passes):
    I, D = p.knn_query(queries, k=10, num_threads=1)
q_sec = time.perf_counter() - t0
qps = ({N_QUERIES} * passes) / q_sec
lat_us = (q_sec * 1e6) / ({N_QUERIES} * passes)
rec = np.mean([len(set(I[i]).intersection(set(gt[i]))) / 10.0 for i in range({N_QUERIES})])
print(f"build_ms={{build_ms:.3f}} qps={{qps:.2f}} lat_us={{lat_us:.3f}} recall10={{rec:.5f}}")
""")

    # 3. USearch
    (WORK / "run_usearch.py").write_text(f"""
import time, numpy as np
from usearch.index import Index
vecs = np.fromfile({str(DATASET_BIN)!r}, dtype=np.float32).reshape({N_VECS}, {DIM})
queries = np.fromfile({str(QUERIES_BIN)!r}, dtype=np.float32).reshape({N_QUERIES}, {DIM})
gt = np.fromfile({str(GT_BIN)!r}, dtype=np.uint32).reshape({N_QUERIES}, 10)

idx = Index(ndim={DIM}, metric='l2sq', dtype='f32', connectivity={HNSW_M}, expansion_add={HNSW_EFC}, expansion_search={HNSW_EFS})
keys = np.arange({N_VECS}, dtype=np.uint64)
t0 = time.perf_counter()
idx.add(keys, vecs, threads=1)
build_ms = (time.perf_counter() - t0) * 1000.0

idx.search(queries[:20], 10, threads=1)
passes = 3
t0 = time.perf_counter()
for _ in range(passes):
    matches = idx.search(queries, 10, threads=1)
q_sec = time.perf_counter() - t0
qps = ({N_QUERIES} * passes) / q_sec
lat_us = (q_sec * 1e6) / ({N_QUERIES} * passes)
I = matches.keys
rec = np.mean([len(set(I[i]).intersection(set(gt[i]))) / 10.0 for i in range({N_QUERIES})])
print(f"build_ms={{build_ms:.3f}} qps={{qps:.2f}} lat_us={{lat_us:.3f}} recall10={{rec:.5f}}")
""")

    # 4. NumPy Exact L2 (single-query latency & throughput baseline)
    (WORK / "run_numpy_exact.py").write_text(f"""
import time, numpy as np
vecs = np.fromfile({str(DATASET_BIN)!r}, dtype=np.float32).reshape({N_VECS}, {DIM})
queries = np.fromfile({str(QUERIES_BIN)!r}, dtype=np.float32).reshape({N_QUERIES}, {DIM})
gt = np.fromfile({str(GT_BIN)!r}, dtype=np.uint32).reshape({N_QUERIES}, 10)
v2 = np.sum(vecs * vecs, axis=1)

# Warmup
d = v2 - 2.0 * (vecs @ queries[0])
t0 = time.perf_counter()
I = np.empty(({N_QUERIES}, 10), dtype=np.uint32)
for i in range({N_QUERIES}):
    dists = v2 - 2.0 * (vecs @ queries[i])
    top = np.argpartition(dists, 10)[:10]
    I[i] = top[np.argsort(dists[top])]
q_sec = time.perf_counter() - t0
qps = {N_QUERIES} / q_sec
lat_us = (q_sec * 1e6) / {N_QUERIES}
rec = np.mean([len(set(I[i]).intersection(set(gt[i]))) / 10.0 for i in range({N_QUERIES})])
print(f"build_ms=0.000 qps={{qps:.2f}} lat_us={{lat_us:.3f}} recall10={{rec:.5f}}")
""")

    # 5. FAISS IVF-PQ (exact same nlist=64, M=16, nbits=6 (ksub=64), nprobe=8)
    (WORK / "run_faiss_ivfpq.py").write_text(f"""
import time, numpy as np, faiss
faiss.omp_set_num_threads(1)
vecs = np.fromfile({str(DATASET_BIN)!r}, dtype=np.float32).reshape({N_VECS}, {DIM})
queries = np.fromfile({str(QUERIES_BIN)!r}, dtype=np.float32).reshape({N_QUERIES}, {DIM})
gt = np.fromfile({str(GT_BIN)!r}, dtype=np.uint32).reshape({N_QUERIES}, 10)

quantizer = faiss.IndexFlatL2({DIM})
idx = faiss.IndexIVFPQ(quantizer, {DIM}, {IVF_NLIST}, {IVF_PQM}, 6)
idx.cp.niter = 10
idx.pq.cp.niter = 10
t0 = time.perf_counter()
idx.train(vecs[:4096])
idx.add(vecs)
build_ms = (time.perf_counter() - t0) * 1000.0

idx.nprobe = {IVF_NPROBE}
idx.search(queries[:20], 10)
passes = 3
t0 = time.perf_counter()
for _ in range(passes):
    D, I = idx.search(queries, 10)
q_sec = time.perf_counter() - t0
qps = ({N_QUERIES} * passes) / q_sec
lat_us = (q_sec * 1e6) / ({N_QUERIES} * passes)
rec = np.mean([len(set(I[i]).intersection(set(gt[i]))) / 10.0 for i in range({N_QUERIES})])
print(f"build_ms={{build_ms:.3f}} qps={{qps:.2f}} lat_us={{lat_us:.3f}} recall10={{rec:.5f}}")
""")

    # 6. llama.cpp GGUF Inference (exact same .gguf file, 1 thread, exact same prompt tokens [1,10,20,30] + 64 greedy decode steps!)
    (WORK / "run_llamacpp.py").write_text(f"""
import sys, time, numpy as np
import llama_cpp
from llama_cpp import Llama
model_path = sys.argv[1]
n_gen = int(sys.argv[2])

t_l0 = time.perf_counter()
llm = Llama(model_path=model_path, n_ctx=256, n_threads=1, n_threads_batch=1, verbose=False)
load_ms = (time.perf_counter() - t_l0) * 1000.0
n_vocab = llm.n_vocab()

def argmax_last():
    ptr = llama_cpp.llama_get_logits_ith(llm._ctx.ctx, -1)
    arr = np.ctypeslib.as_array(ptr, shape=(n_vocab,))
    return int(np.argmax(arr))

# Exact same 4-token prompt eval as Grace: [1, 10, 20, 30]
llm.eval([1, 10, 20, 30])
tok = argmax_last()
first_tok = tok

t_g0 = time.perf_counter()
tok_hash = first_tok
for _ in range(n_gen):
    llm.eval([tok])
    tok = argmax_last()
    tok_hash = (tok_hash * 31 + tok) & 0x7FFFFFFF
gen_sec = time.perf_counter() - t_g0
tok_s = n_gen / gen_sec
ms_tok = (gen_sec * 1000.0) / n_gen
print(f"load_ms={{load_ms:.3f}} tok_s={{tok_s:.2f}} ms_tok={{ms_tok:.3f}} first_tok={{first_tok}} hash={{tok_hash}}")
""")


def dir_size_mb(path):
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            p = os.path.join(root, f)
            if os.path.isfile(p) and not os.path.islink(p):
                total += os.path.getsize(p)
    return round(total / (1024 * 1024), 2)


def measure_runtime_footprints():
    sp = Path("/tmp/bench_ann_venv/lib")
    site_pkgs = next(sp.glob("python*/site-packages"))
    return {
        "grace_standalone_kb": round(LOCAL_AI_BIN.stat().st_size / 1024.0, 1),
        "faiss_pkg_mb": dir_size_mb(site_pkgs / "faiss"),
        "hnswlib_pkg_mb": round(sum(p.stat().st_size for p in site_pkgs.glob("hnswlib*")) / (1024 * 1024), 2),
        "usearch_pkg_mb": dir_size_mb(site_pkgs / "usearch"),
        "llama_cpp_pkg_mb": dir_size_mb(site_pkgs / "llama_cpp"),
        "numpy_pkg_mb": dir_size_mb(site_pkgs / "numpy"),
    }


def main():
    env = os.environ.copy()
    env["OMP_NUM_THREADS"] = "1"
    env["OPENBLAS_NUM_THREADS"] = "1"
    env["MKL_NUM_THREADS"] = "1"

    print("Compiling measurement harness, Grace benchmark binaries (native + x86-64-v3), and C -O3 reference...")
    build_env = env.copy()
    build_env["GRACE_NO_CACHE"] = "1"
    run_cmd(["clang", "-O2", str(ROOT / "bench/measure.c"), "-o", str(MEASURE_BIN)])
    run_cmd(["clang", "-O3", "-march=x86-64-v3", str(ROOT / "bench/c/bench_ai_kernels.c"), "-o", str(C_KERNELS_BIN)])
    run_cmd([GRACE, "build", str(ROOT / "bench/grace/bench_ai.grace"), "--release", "--cpu=native", "-o", str(GRACE_BIN_NAT)], env=build_env)
    run_cmd([GRACE, "build", str(ROOT / "bench/grace/bench_ai.grace"), "--release", "-o", str(GRACE_BIN_V3)], env=build_env)
    run_cmd([GRACE, "build", str(ROOT / "examples/local_ai_engine.grace"), "--release", "-o", str(LOCAL_AI_BIN)], env=build_env)
    run_cmd(["strip", str(LOCAL_AI_BIN)])

    generate_dataset()
    write_py_runners()

    print("Exporting shared 8L Qwen3.5 Hybrid (6 DeltaNet + 2 Gated Full Attn, 512D, ~31M params) Q4_0 & Q8_0 GGUF v3 models...")
    gguf_sz = parse_kv(run_cmd([str(GRACE_BIN_NAT), "export_gguf", str(MODEL_Q4), str(MODEL_Q8)]))
    print(f"  Q4_0 = {gguf_sz['q4_bytes']/1024/1024:.2f} MiB | Q8_0 = {gguf_sz['q8_bytes']/1024/1024:.2f} MiB")

    cpu = open("/proc/cpuinfo").read().split("model name")[1].split(":")[1].splitlines()[0].strip()
    grace_ver = run_cmd([GRACE, "--version"])
    vers = run_cmd([PY_BENCH, "-c",
        "import numpy, faiss, usearch, llama_cpp; print(numpy.__version__, faiss.__version__, usearch.__version__, llama_cpp.__version__)"
    ]).split()

    results = {
        "meta": {
            "cpu": cpu,
            "grace": grace_ver,
            "numpy": vers[0],
            "faiss": vers[1],
            "usearch": vers[2],
            "llama_cpp": vers[3],
            "threads": 1,
            "n_vecs": N_VECS,
            "n_queries": N_QUERIES,
            "dim": DIM,
            "q4_model_mib": round(gguf_sz["q4_bytes"] / (1024 * 1024), 2),
            "q8_model_mib": round(gguf_sz["q8_bytes"] / (1024 * 1024), 2),
        },
        "footprints": measure_runtime_footprints(),
        "hnsw": {},
        "ivfpq": {},
        "gguf_q4": {},
        "gguf_q8": {},
        "kernels": {},
    }

    print("\n=== [1/4] HNSW Vector Search (20,000 x 128D, L2, M=16, ef_c=100, ef_s=64, 1 thread, ABBA 5x) ===")
    hnsw_specs = [
        ("Grace std.ann", [str(GRACE_BIN_NAT), "hnsw", str(DATASET_BIN), str(QUERIES_BIN), str(GT_BIN),
                           str(N_VECS), str(N_QUERIES), str(DIM), str(HNSW_M), str(HNSW_EFC), str(HNSW_EFS)]),
        ("FAISS 1.16.1",  [PY_BENCH, str(WORK / "run_faiss_hnsw.py")]),
        ("hnswlib (C++)", [PY_BENCH, str(WORK / "run_hnswlib.py")]),
        ("USearch 2.26",  [PY_BENCH, str(WORK / "run_usearch.py")]),
        ("NumPy Exact",   [PY_BENCH, str(WORK / "run_numpy_exact.py")]),
    ]
    results["hnsw"] = bench_abba_group(hnsw_specs, env, runs=5, warmups=1)
    for name, _ in hnsw_specs:
        m = results["hnsw"][name]
        print(f"  {name:15s} | QPS={m['qps']:9.1f} | lat={m['lat_us']:6.1f} us | Recall@10={m['recall10']*100:5.2f}% | build={m['build_ms']:7.1f} ms | RSS={m['peak_rss_mib']:6.2f} MiB")

    print("\n=== [2/4] IVF-PQ 32x Compression (20,000 x 128D, nlist=64, PQ16x6b, nprobe=8, 1 thread, ABBA 5x) ===")
    ivf_specs = [
        ("Grace std.ann", [str(GRACE_BIN_NAT), "ivfpq", str(DATASET_BIN), str(QUERIES_BIN), str(GT_BIN),
                           str(N_VECS), str(N_QUERIES), str(DIM), str(IVF_NLIST), str(IVF_PQM), str(IVF_KSUB), str(IVF_NPROBE)]),
        ("FAISS 1.16.1",  [PY_BENCH, str(WORK / "run_faiss_ivfpq.py")]),
    ]
    results["ivfpq"] = bench_abba_group(ivf_specs, env, runs=5, warmups=1)
    for name, _ in ivf_specs:
        m = results["ivfpq"][name]
        print(f"  {name:15s} | QPS={m['qps']:9.1f} | lat={m['lat_us']:6.1f} us | Recall@10={m['recall10']*100:5.2f}% | build={m['build_ms']:7.1f} ms | RSS={m['peak_rss_mib']:6.2f} MiB")

    print("\n=== [3/4] Quantized GGUF v3 Qwen3.5 Hybrid Inference (8L: 6 DeltaNet + 2 Gated Full Attn, 512D, 64 tok, 1 thread, ABBA 5x) ===")
    q4_mb = results["meta"]["q4_model_mib"]
    q8_mb = results["meta"]["q8_model_mib"]
    for label, key, mpath in [(f"Q4_0 ({q4_mb:.2f} MiB)", "gguf_q4", MODEL_Q4), (f"Q8_0 ({q8_mb:.2f} MiB)", "gguf_q8", MODEL_Q8)]:
        print(f"  -- {label} --")
        specs = [
            ("Grace std.gguf", [str(GRACE_BIN_NAT), "gguf", str(mpath), str(GGUF_NGEN)]),
            ("llama.cpp 0.3",  [PY_BENCH, str(WORK / "run_llamacpp.py"), str(mpath), str(GGUF_NGEN)]),
        ]
        results[key] = bench_abba_group(specs, env, runs=5, warmups=1)
        for name, _ in specs:
            m = results[key][name]
            print(f"  {name:15s} | {m['tok_s']:7.2f} tok/s ({m['ms_tok']:5.2f} ms/tok) | load={m['load_ms']:6.2f} ms | wall={m['wall_ms']:7.1f} ms | RSS={m['peak_rss_mib']:6.2f} MiB | tok0={int(m['first_tok'])} hash={int(m['hash'])}")

    print("\n=== [4/4] Raw SIMD Kernels vs Hand-Tuned AVX2+FMA+F16C C (identical -march=x86-64-v3, ABBA 5x) ===")
    k_specs = [
        ("Grace Pure SIMD", [str(GRACE_BIN_V3), "kernels"]),
        ("Hand-Tuned C -O3", [str(C_KERNELS_BIN)]),
    ]
    results["kernels"] = bench_abba_group(k_specs, env, runs=5, warmups=1)
    for name, _ in k_specs:
        m = results["kernels"][name]
        print(f"  {name:17s} | dot_f32={m['dot_gflops']:6.2f} GF/s | l2_sq={m['l2_gflops']:6.2f} GF/s | Q4_0={m['q4_gops']:5.2f} GOP/s | Q8_0={m['q8_gops']:5.2f} GOP/s")

    out_json = ROOT / "bench/results_ai.json"
    out_json.write_text(json.dumps(results, indent=2) + "\n")
    print(f"\nSaved full benchmark results -> {out_json}")


if __name__ == "__main__":
    main()
