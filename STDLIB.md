# Grace Standard Library (`std`)

Grace ships a cohesive, zero-hidden-copy, capability-safe standard library (**30 embedded modules**) compiled directly into the self-hosted `grace` binary — zero external package manager or C dependencies required.

Modules are real isolated namespaces with strict `pub` visibility:

```grace
use std.fs                      // fs.read_lines("README.md"), fs.write_text(...)
use std.math as m               // m.gcd(24, 36), m.popcnt(x)
use std.str.{trim, from_i64}    // selective symbol import
use std.cli.*                   // glob import (only public items)
```

## Design Principles

1. **Zero Hidden Allocation & Deterministic RAII**:
   - Non-escaping `Vec` and `Bytes` headers are stack-unboxed (`alloca %GraceVec`), eliminating heap header indirection.
   - All owned containers (`Vec`, `Bytes`, `HashMap`, `SecureMap`, `HashSet`, `StrMap`, `Dict`, `BitSet`, `Deque`, `BinaryHeap`, `StringBuilder`, `StrVec`, `JsonDoc`, `JsonBuilder`, `Regex`, `Cli`, `HttpServer`, `Response`, `HttpResp`, `Rng`, `AtomicI64`) and heap-allocated strings (`OwnedStr`) are deterministically freed via **non-lexical last-use drops (NLL drops)** right after their final reference, minimizing Peak RSS without a garbage collector.
   - Unused stdlib kernels are dead-stripped via `-ffunction-sections -fdata-sections -Wl,--gc-sections` (`-Wl,-dead_strip` on macOS).
2. **Explicit Capabilities & Effects**:
   - Pure computation (`math`, `bits`, `bytes`, `str`, `collections`, `sort`, `hash`, `crypto`, `enc`, `json`) has zero ambient authority.
   - Effectful modules (`io`, `fs`, `time`, `rand`, `sync`) declare algebraic capabilities (`io.Stdout`, `fs.Read`, `fs.Write`, `time.Clock`, `rand.Entropy`) enforced statically by Grace's effect checker.
3. **Hardware-Accelerated Systems Kernels**:
   - **SSE2 SwissTable** (`HashMap`, `SecureMap`, `HashSet`, `StrMap`) with single-cache-line AoS `GraceMapEntry` layout and Lemire `fastrange` exact multiple-of-16 capacity sizing (35% lower memory than power-of-2 tables, fitting 1M entries inside L3).
   - **Hybrid IPS4o + L2-Hot Multi-Pass LSD Radix Sort** (`std.sort`) with O(n) presorted/constant-high-byte detection and Branchless Block-pdqsort fallback (`<= 512 KiB` bounded scratch).
   - **SHA-NI** runtime-dispatched SHA-256 & HMAC-SHA256 (`std.crypto`) + RFC 8439 ChaCha20 + constant-time equality.
   - **SSE4.2** hardware CRC-32C (`_mm_crc32_u64`), WyHash, SipHash-1-3, and FNV-1a (`std.hash`).
   - **Muła & Lemire AVX2** Base64 encoder & decoder (`std.enc`).
   - **8-byte Compact Flat-Tape Iterative SSE2/NEON RFC 8259 JSON Parser** (`std.json`) with register-cached tape state and zero source copying.
   - **16-byte Flat-Node Zero-Copy SIMD TOML v1.0.0 & YAML 1.2 Parsers** (`std.toml`, `std.yaml`) with AVX2/SSE2 + ARM64 NEON lexing, lazy O(1) large-table indexing, streaming builders, and `> 1.2–1.55 GB/s` pure parse throughput (`2.48×` input RSS).
   - **Zero-Ceiling Pure-Grace Systems Core** (`std.simd`, `std.hint`, `@packed` / C-ABI struct layouts, unboxed contiguous `Vec[T]`, `sizeof`/`alignof`, inline hardware bit-ops & unaligned `Bytes` codecs, `@inline`/`@cold`/`@hot`): user-written pure-Grace programs compile directly to native AVX2/BMI1/NEON with DBM-elided bounds checks — matching and beating hand-tuned C `-O3` (`1.27 GB/s` pure-Grace SIMD TOML parser in [examples/simd_toml_parser.grace](examples/simd_toml_parser.grace)).
   - **Transparent Huge Page Hints (`MADV_HUGEPAGE`)** on interior 2 MiB-aligned spans of large buffers (`>= 2 MiB`) with zero RSS rounding overhead.

---

## Module Catalog (30 Embedded Modules)

| Module | File | Key Types & APIs | Notes |
|---|---|---|---|
| `std.prelude` | [std/prelude.grace](std/prelude.grace) | Core traits (`Eq`, `Ord`, `Hash`, `Close`, `Display`), `Option`, `Result` | Auto-available core abstractions |
| `std.effects` | [std/effects.grace](std/effects.grace) | `io`, `fs`, `time`, `rand`, `env`, `task` capability signatures | Algebraic effect definitions |
| `std.mem` | [std/mem.grace](std/mem.grace) | `mem.align_up`, `mem.is_aligned`, `mem.is_power_of_two`, `mem.next_power_of_two` | DBM-proved alignment contracts |
| `std.math` | [std/math.grace](std/math.grace) | `math.abs/min/max/clamp/gcd/lcm/isqrt/pow`, bit ops, hardware `sqrt`/`fabs`/`fma`/`f16_to_f32`/`f32_to_f16`, zero-libm `exp`/`log`/`sin`/`cos`/`tanh`/`powf`/`sigmoid`/`silu`/`gelu` | Hardware bit/F16C/FMA intrinsics + pure IEEE-754 transcendentals |
| `std.bits` | [std/bits.grace](std/bits.grace) | `BitSet`, `bits.ctz`, `bits.clz`, `bits.popcnt`, `bits.rotl`, `bits.rotr`, `bits.blsr`, `bits.blsi`, `bits.bswap16/32/64`, `bits.zigzag_encode/decode`, `bits.varint_len` | Single-instruction LLVM bit intrinsics + 64-bit `BitSet` |
| `std.simd` | [std/simd.grace](std/simd.grace) | `u8x16`, `u8x32`, `i32x4`, `i32x8`, `i32x16`, `i64x2`, `i64x4`, `f32x4`, `f32x8`, `f32x16`, `f64x2`, `f64x4`, hardware masks (`m8x16`..`m32x16`), `.fma/.sqrt/.abs/.load_i8/.to_f32x8/.to_f32x16/.concat/.dot_i8/.dot_i8_vec/.dot_u8_i8_vec/.dot_i8_vec16/.dot_u8_i8_vec16/.reduce_add` | Portable AVX-512 / AVX2+FMA / SSE2 / ARM64 NEON vectors with DBM span proofs |
| `std.hint` | [std/hint.grace](std/hint.grace) | `hint.likely`, `hint.unlikely`, `hint.assume`, `hint.black_box`, `hint.prefetch_read/write`, `hint.prefetch_vec_f32/u32/i64`, `hint.spin_loop` | Zero-cost `@llvm.expect`, `!prof`, `@llvm.assume` & prefetch hints |
| `std.ann` | [std/ann.grace](std/ann.grace) | `HnswIndex`, `IvfPqIndex`, `@packed SearchHit` (8B), `HnswNodeMeta` (16B), `ann.dot_f32`, `l2_sq_f32`, `cosine_dist_f32`, `quantize_sq8`/`dot_sq8`, `binarize_f32`/`hamming_u64`, `.gann` binary I/O | 100% pure-Grace AVX-512/AVX2/NEON HNSW & 32x-compressed IVF-PQ vector search (zero C) |
| `std.gguf` | [std/gguf.grace](std/gguf.grace) | `GgufFile`, `GgufWriter`, `Qwen35Model`, `BpeTokenizer`, `@packed BlockQ4_0` (18B) & `BlockQ8_0` (34B), `quantize_row_q4_0/q8_0`, `matvec_q4_0/q8_0/f32`, `rmsnorm`, `rmsnorm_heads`, `rope_apply_partial` (IMRoPE), `embed_tokens` | 100% pure-Grace GGUF v3 parser/writer & quantized **Qwen3.5** hybrid inference (3:1 Gated DeltaNet + Gated Full Attention, QK-RMSNorm, partial IMRoPE, SwiGLU; zero C/C++) |
| `std.bytes` | [std/bytes.grace](std/bytes.grace) | `Bytes` (`with_capacity`, `zeroed`, `from_str`, `reserve`, `set_len`, `cap`, `copy_from`, inline `push`, inline `read_u16/32/64_le/be`, `write_u16/32/64_le`, zero-copy `slice_eq/slice_eq_str/slice_str/slice_hash/slice_parse_i64`), `bytes.find_byte`, `bytes.count_byte`, `bytes.eq`, `bytes.fill` | Compact 1-byte buffer + inline wide codecs + SIMD scans |
| `std.str` | [std/str.grace](std/str.grace) | `StringBuilder`, `StrVec`, native `str` ops (`==`, `!=`, `<`, `+`, `+=`) & methods (`.split`, `.lines`, `.contains`, `.replace`, `.to_lower/upper`, `.slice`, `.strip_prefix/suffix`, `.repeat`, `.find/rfind`, `.parse_i64/f64`), `str.from_i64/f64`, `str.parse_i64_or/f64_or`, `str.pad_left/right` | UTF-8 validator + zero-churn builder |
| `std.collections` | [std/collections.grace](std/collections.grace) | `Vec`, `HashMap`, `SecureMap`, `HashSet`, `StrMap`, `Dict` (`str -> str`), `Deque`, `BinaryHeap`, `collections.sum_i64/min_i64/max_i64/reverse` | AoS fastrange SwissTable, 4-ary max-heap, pow2 ring deque, smart `[]` indexing |
| `std.sort` | [std/sort.grace](std/sort.grace) | `sort.asc`, `sort.desc`, `sort.nth_element`, `sort.is_sorted`, `sort.binary_search`, `sort.lower_bound`, `sort.upper_bound` | Hybrid IPS4o+LSD Radix & Block-pdqsort |
| `std.hash` | [std/hash.grace](std/hash.grace) | `hash.wyhash_u64/bytes/str`, `hash.crc32c_bytes/str`, `hash.siphash13_bytes`, `hash.fnv1a_bytes` | SSE4.2 hardware CRC-32C + DoS-safe SipHash-1-3 |
| `std.crypto` | [std/crypto.grace](std/crypto.grace) | `crypto.sha256_str/bytes/raw`, `crypto.hmac_sha256_str`, `crypto.chacha20_xor`, `crypto.ct_eq_bytes/str` | NIST FIPS 180-4 / RFC 4231 / RFC 8439 verified |
| `std.enc` | [std/enc.grace](std/enc.grace) | `enc.hex_encode_bytes/str`, `enc.hex_decode`, `enc.base64_encode_bytes/str`, `enc.base64url_encode_bytes`, `enc.base64_decode` | Muła-Lemire AVX2 24↔32B codecs |
| `std.json` | [std/json.grace](std/json.grace) | `JsonDoc` (`parse`, `is_valid`, `has_key`, `get_i64/bool/str`, `get_path`, `get_path_i64`, `at_i64/str`), `JsonBuilder` (`begin_obj/arr`, `kv_str/i64/f64/bool/null/raw`, `push_*`, `finish`), `json.parse`, `json.validate`, `json.minify`, `json.builder` | 8B flat-tape iterative SSE2/NEON RFC 8259 parser + streaming escaped builder |
| `std.toml` | [std/toml.grace](std/toml.grace) | `TomlDoc` (`parse`, `is_valid`, `has_key`, `get_str/i64/f64/bool`, `get_path*`, `path_len/kind`, `keys`, `to_json`), `TomlBuilder` (`table`, `array_table`, `kv_*`, `comment`, `finish`), `toml.parse`, `toml.validate`, `toml.to_json`, `toml.builder` | 16B flat-node zero-copy SIMD TOML v1.0.0 parser (`1.55 GB/s`, `2.49×` RSS) + streaming builder |
| `std.yaml` | [std/yaml.grace](std/yaml.grace) | `YamlDoc` (`parse`, `is_valid`, `root_kind`, `has_key`, `get_str/i64/f64/bool`, `get_path*`, `at_i64/str`, `keys`, `to_json`), `YamlBuilder` (`begin_map/seq`, `kv_*`, `item_*`, `finish`), `yaml.parse`, `yaml.validate`, `yaml.to_json`, `yaml.builder` | 16B flat-node zero-copy SIMD YAML 1.2 parser (`1.21 GB/s`, `2.49×` RSS, anchors/merges/blocks) + builder |
| `std.io` | [std/io.grace](std/io.grace) | `io.print`, `io.println`, `io.eprint`, `io.eprintln`, `io.flush` + built-in `print`/`println`/`eprint`/`eprintln` | Capability-checked stdio |
| `std.fs` | [std/fs.grace](std/fs.grace) | `fs.read_text/bytes/lines`, `fs.write_text/bytes`, `fs.append_text`, `fs.walk_dir`, `fs.list_dir`, `fs.glob_match`, `fs.abs_path`, `fs.mkdir_all`, `fs.copy_file`, `fs.rename`, `fs.remove_all`, `fs.path_join/parent/stem/ext` | Direct POSIX FS + recursive walker & glob matcher |
| `std.sys` | [std/sys.grace](std/sys.grace) | `sys.argc/arg`, `sys.env/has_env/set_env/unset_env`, `sys.cwd/chdir/home_dir/temp_dir`, `sys.find_in_path`, `sys.exec_argv/capture/capture_stdin`, `sys.read_stdin_line/bytes/all`, `sys.pid/arch/os/exit` | Full POSIX OS, process capture, and stdio |
| `std.time` | [std/time.grace](std/time.grace) | `time.now_ns`, `time.unix_sec`, `time.unix_ms`, `time.format_iso8601`, `time.format_http_date`, `time.sleep_ms` | Monotonic + UTC wall-clock + ISO-8601 & RFC 7231 |
| `std.rand` | [std/rand.grace](std/rand.grace) | `Rng.seeded`, `next_i64`, `range`, `fill_bytes`, `rand.splitmix64`, `rand.shuffle_vec` | Xoshiro256++ deterministic PRNG |
| `std.sync` | [std/sync.grace](std/sync.grace) | `AtomicI64` (`new`, `load`, `store`, `fetch_add`, `fetch_sub`, `cas`), `sync.atomic_inc/dec` | Lock-free `stdatomic` sequentially consistent atomics |
| `std.test` | [std/test.grace](std/test.grace) | `test.assert_eq`, `test.assert_ne`, `test.assert_lt`, `test.assert_le`, `test.assert_true`, `test.assert_false` | Zero-dependency assertion helpers |
| `std.web` | [std/web.grace](std/web.grace) | `Html` builder, `UiNode`, `web.escape_html`, `web.minify_css`, `web.highlight_grace`, `web.markdown_to_html`, `web.document`, `web.islands_runtime_js` | Zero-Node SSR + auto-XSS + pure-Grace Wasm32 islands |
| `std.http` | [std/http.grace](std/http.grace) | `HttpServer` (`.get/post/put/patch/delete/any/route`, `:param`, `*wild`, `.cors`, `.logger`, `.static_dir`, `.listen_host`, `.start_bg`, `.stop`), `Request`, `Response`, `HttpResp`, `http.get/post/post_json/request`, `http.url_encode/decode` | Zero-dependency concurrent POSIX HTTP/1.1 server & client with capturing closures |
| `std.cli` | [std/cli.grace](std/cli.grace) | `Cli` (`.flag`, `.opt`, `.parse`, `.parse_args`, `.has`, `.get`, `.get_i64`, `.subcommand`, `.pos`, `.help_text`), `cli.is_tty/term_width/color_enabled`, `cli.bold/dim/red/green/yellow/blue/cyan/gray/strip_ansi`, `cli.prompt/confirm` | Declarative CLI parser + TTY/NO_COLOR-aware ANSI styling |
| `std.regex` | [std/regex.grace](std/regex.grace) | `Regex.compile`, `.is_valid/is_match/find/find_start/find_end/group/find_all/replace_all`, `regex.compile/is_match/find/replace_all` | Zero-dependency POSIX ERE engine with RAII `regfree` |

---

## Verified Benchmark Results vs Blood `v0.0.25`

Measured on **AMD Ryzen 7 9700X (Linux x86_64)** using `bench/run_stdlib.py`:
- **Methodology**: ABBA-interleaved execution (1 warmup + 5 timed runs, median reported), native `--release` binaries for both Grace (`grace build --release`) and Blood (`blood build --release`), using Blood's fastest idiomatic stdlib APIs (`std.slice.sort_unstable`, `std.Map`, `std.BinaryHeap`, `std.crypto.sha256`, `std.hash.crc32c`, `std.enc.base64_encode_into`/`base64_decode_vec`, `std.json.Doc.parse_bytes`).
- **Peak RSS**: Exact per-process `wait4().ru_maxrss` via minimal C `vfork()+execvp()` harness (`bench/measure.c`) — zero parent-RSS inflation.
- **Correctness**: Bit-for-bit identical stdout checksums verified on every single run.

| Workload | Grace std (median) | Blood `v0.0.25` (median) | Speedup | Grace Peak RSS | Blood Peak RSS |
|---|---:|---:|---:|---:|---:|
| **`std.hash.crc32c`** (100 MB) | **12.58 ms** | 37.76 ms | **3.00× faster** | **96.79 MiB** | 97.34 MiB |
| **`std.enc.base64`** (32 MiB enc + dec) | **9.43 ms** | 19.32 ms | **2.05× faster** | **76.19 MiB** | 76.57 MiB |
| **`std.sort`** (2M `i64`) | **11.67 ms** | 21.03 ms | **1.80× faster** | **16.78 MiB** | 17.20 MiB |
| **`std.collections.HashMap`** (1M ins + 1M get + 500k del) | **13.55 ms** | 22.40 ms | **1.65× faster** | **20.18 MiB** | 31.05 MiB (**-35% RAM**) |
| **`std.collections.BinaryHeap`** (1M push + 1M pop) | **44.09 ms** | 68.93 ms | **1.56× faster** | **9.04 MiB** | 9.51 MiB |
| **`std.crypto.sha256`** (64 MiB digest) | **27.75 ms** | 38.31 ms | **1.38× faster** | **65.44 MiB** | 65.82 MiB |
| **`std.json.parse`** (100k objects, 7.8 MB) | **5.56 ms** | 7.00 ms | **1.26× faster** | **20.66 MiB** | 21.79 MiB |
| **`Vec` 4.0 GB Heap Churn** (500 × 1M push) | **259.08 ms** | 319.19 ms *(257.66 ms `@overflow(wrap)`)* | **1.23× faster** *(1.00× vs wrap)* | **9.37 MiB** | 9.57 MiB |

> **Honest note on `churn`**: Blood enables signed integer overflow checks by default (`319.19 ms`); when opting out via `@overflow(wrap)`, Blood achieves `257.66 ms` (`9.54 MiB`) — virtually identical to Grace's `259.08 ms` (`9.37 MiB`), while Grace also supports `--checked-arith` when overflow trapping is desired.

## Verified `std.toml` & `std.yaml` Benchmarks (Ryzen 7 9700X, End-to-End `wait4()`)

7.17 MiB TOML (50,000 `[[services]]` tables) and 7.12 MiB YAML (50,000 service entries), isolated C `vfork()+execvp()+wait4()` harness including full file read, strict validation, DOM build, and path query:

| Parser | End-to-End (median) | Pure Parse | Speedup | Peak RSS | Memory vs Grace |
|---|---:|---:|---:|---:|---:|
| **Grace `std.toml` (`-O3`)** | **6.77 ms** (1,058 MiB/s) | **4.84 ms (1.55 GB/s)** | **1.00×** | **17.86 MiB** (2.49×) | **1.00×** |
| Bun `Bun.TOML.parse` (Zig) | 81.33 ms (88 MiB/s) | — | **12.01× faster** | 145.08 MiB (20.25×) | **8.12× less RAM** |
| Python 3.14 `tomllib` | 783.40 ms (9 MiB/s) | — | **115.6× faster** | 77.50 MiB (10.81×) | **4.34× less RAM** |
| **Grace `std.yaml` (`-O3`)** | **7.62 ms** (934 MiB/s) | **6.15 ms (1.21 GB/s)** | **1.00×** | **17.73 MiB** (2.49×) | **1.00×** |
| Bun `Bun.YAML.parse` (Zig) | 99.44 ms (72 MiB/s) | — | **13.05× faster** | 147.98 MiB (20.79×) | **8.35× less RAM** |
| Pure C `libyaml` (`clang -O3`) | 130.90 ms (54 MiB/s) | — | **17.18× faster** | 155.25 MiB (21.81×) | **8.76× less RAM** |
| Pure C++ `yaml-cpp` (`clang++ -O3`) | 879.09 ms (8 MiB/s) | — | **115.4× faster** | 415.76 MiB (58.4×) | **23.45× less RAM** |
| Python `yaml.CSafeLoader` | 2,628.10 ms (3 MiB/s) | — | **344.9× faster** | 421.30 MiB (59.2×) | **23.76× less RAM** |

### Zero-Ceiling Proof: 100% Pure-Grace SIMD TOML Parser vs Hand-Tuned C `-O3`

[examples/simd_toml_parser.grace](examples/simd_toml_parser.grace) implements a complete, zero-copy, 16-byte flat-node (`sizeof(CfgNode) == 16`) TOML parser in **100% pure user Grace** (using `Vec[CfgNode]`, `u8x32` SIMD scanning, `std.hint`, `@inline`/`@hot`/`@cold`, and DBM-elided bounds checks — ZERO `std.toml` calls and ZERO custom C). On 50,000 `[[services]]` tables (`6.21 MB`, `500,004` DOM nodes, 5-run median, Ryzen 7 9700X):

| Implementation | Pure Parse (median) | Throughput | End-to-End (`wait4()`) | Peak RSS |
|---|---:|---:|---:|---:|
| **Pure Grace (`examples/simd_toml_parser.grace`, zero C)** | **4.88 ms** | **1.273 GB/s** | **6.94 ms** | **16.03 MiB** |
| Hand-tuned C (`runtime/toml_yaml.c`, `clang -O3 -march=x86-64-v3`) | 4.98 ms | 1.247 GB/s | 6.85 ms | 15.78 MiB |

### Pure-Grace SIMD Vector Search & Local GGUF AI Engine (`std.ann` + `std.gguf`)

[examples/local_ai_engine.grace](examples/local_ai_engine.grace) compiles the entire HNSW + 32×-compressed IVF-PQ vector engine, GGUF v3 parser/writer, SentencePiece BPE tokenizer, and `Q4_0`/`Q8_0` quantized **Qwen3.5** hybrid runtime (`general.architecture == "qwen35"` — 3:1 Gated DeltaNet recurrent linear attention with tap-major SIMD Conv1D + L2-norm + single-pass register-resident recurrence + gated RMSNorm, interleaved with Gated Full Attention with QK-RMSNorm + partial IMRoPE + sigmoid output gate, SwiGLU FFN, and 4-row cache-line repacked GEMV) into a **266.4 KB stripped standalone native binary** (linked only to `libc.so.6` — zero Python, zero C++ runtime, zero libm, zero custom C, 511 DBM-elided bounds checks).

#### Head-to-Head vs Industry Leaders (`bench/run_ai_bench.py`, Ryzen 7 9700X, 1 thread, ABBA 5× median, `wait4()` RSS)

End-to-end benchmarks compile Grace with `--release --cpu=native` for fair AVX-512 ISA parity with FAISS (`AVX512_VPOPCNT`), `hnswlib` (`AVX-512`), USearch (`genoa`), and `llama.cpp` (`AVX512_VNNI + REPACK`). Raw SIMD kernel benchmarks compile **both** Grace and hand-tuned C with identical `-march=x86-64-v3` (portable AVX2+FMA+F16C).

| Workload | Pure Grace 0.2.12 | Industry Alternative | Speedup | Grace Peak RSS | Alt Peak RSS |
|---|---:|---:|---:|---:|---:|
| **HNSW L2** (20k×128D, M=16, ef=64) | **69,874 QPS** (99.70% R@10, **353.5 ms** build) | FAISS 1.16.1: 53,798 QPS (99.64%, 538.9 ms) | **1.30× QPS / 1.52× build** | **26.70 MiB** | 68.03 MiB (**2.55×↓**) |
| **HNSW L2** (vs `hnswlib` / USearch) | **69,874 QPS** (99.70% R@10, **353.5 ms** build) | hnswlib 54,720 (487.5 ms) / USearch 34,693 (752.4 ms) | **1.28×–2.01× QPS / 1.38×–2.13× build** | **26.70 MiB** | 56.6 / 65.5 MiB (**2.1–2.5×↓**) |
| **IVF-PQ 32×** (20k×128D, PQ16×6b) | **55,746 QPS** (34.20% R@10, **81.1 ms** build) | FAISS 1.16.1: 15,467 QPS (32.24%, 125.1 ms) | **3.60× QPS / 1.54× build** | **21.11 MiB** | 68.63 MiB (**3.25×↓**) |
| **GGUF Qwen3.5 Q4_0** (8L Hybrid/512D, 64 tok) | **2,172 tok/s** (**4.56 ms** load, **37.0 ms** wall) | llama.cpp 0.3.38: 1,650 tok/s (7.93 ms, 116.1 ms) | **1.32× decode / 3.14× wall** | **37.87 MiB** | 80.02 MiB (**2.11×↓**) |
| **GGUF Qwen3.5 Q8_0** (8L Hybrid/512D, 64 tok) | **1,582 tok/s** (9.61 ms load, **54.2 ms** wall) | llama.cpp 0.3.38: 1,095 tok/s (4.32 ms, 136.3 ms) | **1.45× decode / 2.52× wall** | **67.06 MiB** | 80.34 MiB (**1.20×↓**) |
| **`dot_f32` / `l2_sq_f32`** (1024D, `x86-64-v3`) | **70.55 / 106.15 GFLOP/s** | Hand-tuned AVX2 C `-O3`: 69.66 / 106.12 | **1.01× faster than C** | **12.89 MiB** | 5.05 MiB |
| **`Q4_0` / `Q8_0` GEMV** (2048×1024, `x86-64-v3`) | **74.61 / 74.45 GOP/s** | Hand-tuned AVX2+F16C C `-O3`: 57.51 / 61.47 | **1.30× / 1.21× faster than C** | **12.89 MiB** | 5.05 MiB |
| **Standalone Footprint** | **266.4 KB** (`libc` only) | FAISS + llama.cpp + NumPy: 92.4 MB + Py | **355× smaller** | — | — |

### Reproduce Benchmarks

```bash
sh bootstrap/build.sh --verify
python3 bench/run_stdlib.py
python3 bench/run_ai_bench.py
```
