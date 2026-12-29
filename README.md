# Grace

**Effortless speed. Modular safety. Unified effects. 100% self-hosted.**

Grace is a compiled, zero-GC, capability-tracked systems and web programming language with a **100% self-hosted compiler written in pure Grace** (`compiler/*.grace`) plus a lean C/SIMD runtime (`runtime/*.c`) — zero Rust, zero Node, zero `wasm-ld`.

- **Live Website:** [grace.egoist.dev](https://grace.egoist.dev)
- **User Documentation & Language Tour:** [grace.egoist.dev/docs](https://grace.egoist.dev/docs/) ([`docs/`](docs/))
- **Searchable Stdlib API Reference (26 modules):** [grace.egoist.dev/std](https://grace.egoist.dev/std/)
- **Specification & Full EBNF Grammar:** [GRACE.md](GRACE.md) ([grace.egoist.dev/grammar.html](https://grace.egoist.dev/grammar.html))
- **Standard Library Reference & Benchmarks:** [STDLIB.md](STDLIB.md)
- **Architectural Comparison (Blood vs. Rust vs. Grace):** [DESIGN.md](DESIGN.md)
- **Runnable Examples:** [`examples/`](examples/) (`native_ui_studio.grace`, `web_api_server.grace`, `cli_grep_tool.grace`, `ui_and_web_dsl.grace`, `deterministic_sim.grace`, `tailcall_vm.grace`, `wasm_math.grace`)

---

## Documentation & Core Features

| Topic | Documentation |
|---|---|
| **Overview & Install** | [docs/index.md](docs/index.md) |
| **Language Tour (Single Page)** | [docs/tour.md](docs/tour.md) |
| **Comptime, `include_str` & Tagged Literals (`re"..."`, `sql"..."`)** | [docs/comptime.md](docs/comptime.md) |
| **Ownership, Split Borrows, Provenance, Arenas & `must`** | [docs/ownership.md](docs/ownership.md) |
| **Static Verification, Octagon/DBM Prover & `requires` Contracts** | [docs/verification.md](docs/verification.md) |
| **Algebraic Effects (`abort`/`sync`/`ctl`), Errors & Deterministic Concurrency** | [docs/effects.md](docs/effects.md) |
| **Tail Calls (`become`), Traits, C FFI (`extern`) & Standalone Wasm32** | [docs/systems.md](docs/systems.md) |
| **Packages & Third-Party Dependencies (`package.grace` + `grace.lock`)** | [docs/guide-packages.md](docs/guide-packages.md) |
| **Data Formats (`std.json`, `std.toml`, `std.yaml`) & SIMD Stdlib** | [docs/guide-data.md](docs/guide-data.md) |
| **Native CLI Tools, HTTP/1.1 Servers, `html`/`ui` DSL, Desktop UI & Builds** | [guide-cli.md](docs/guide-cli.md) · [guide-http.md](docs/guide-http.md) · [guide-web-ui.md](docs/guide-web-ui.md) · [guide-native-ui.md](docs/guide-native-ui.md) · [guide-testing.md](docs/guide-testing.md) · [guide-build.md](docs/guide-build.md) |

---

## Core Innovations

1. **Comptime, `include_str` & Compile-Time Validated Tagged Literals ([docs/comptime.md](docs/comptime.md)):** Pure `comptime fn`/`comptime {}` syntax, compile-time `const` folding, `.rodata` `include_str("...")` embedding with `.gmeta` hash tracking, static regex & SQL injection validation (`re"..."` -> `invalid_regex`, `sql"..."` -> `sql_injection`), and pure-static `html { ... }` folding.
2. **Lifetime-Free Modular Provenance & Split Borrows ([docs/ownership.md](docs/ownership.md)):** True zero-copy `&r` references (`ref T of(a, b)`), modular split-borrow projections (`self.{mut rx_bytes, mut frames}`), and NLL active-borrow UAF protection — full memory safety without `'a` lifetime syntax or hidden body inference.
3. **Unified Typed Algebraic Effects & Deterministic Concurrency ([docs/effects.md](docs/effects.md)):** One orthogonal primitive (`abort`, `sync`, `ctl`) for typed errors, explicit capabilities (`with fs.Read + fs.Write`), scoped arenas (`with Arena.new()`), and native virtual-time deterministic concurrency (`with task.deterministic(seed)`).
4. **Affine RAII + `must` Obligations + Non-Lexical Last-Use Drops ([docs/ownership.md](docs/ownership.md)):** Deterministic drops at last use (zero GC pauses, minimal Peak RSS), stack-unboxed `Vec`/`Bytes`, niche-optimized recursive enums, and statically checked `must` obligations.
5. **Octagon/DBM Static Relational Verifier ([docs/verification.md](docs/verification.md)):** Statically proves slice/Vec bounds, non-zero divisors, `requires`/`ensures` contracts, and `check` guards in microseconds without an SMT solver — with sound flow-sensitive invalidation and direct LLVM IR check elision.
6. **Effect-Verified Supercompiler (`--supercompile`, [docs/guide-build.md](docs/guide-build.md)):** When Grace's effect checker proves a program is pure and closed, `compiler/elf_direct.grace` emits a **142 B+ zero-libc static x86-64 ELF** directly from pure Grace (impure programs safely fall back to native LLVM `-O3`).
7. **Guaranteed Constant-Stack Tail Calls (`become`, [docs/systems.md](docs/systems.md)):** Lowers to `musttail call fastcc` on LLVM for unbounded VMs/state machines in O(1) stack, plus general O(log N) affine recurrence lowering.
8. **Unified Compile-Time View DSL (`html { ... }` & `ui { ... }`, [docs/guide-web-ui.md](docs/guide-web-ui.md)):** Pure-static `html { ... }` folds to zero-alloc `.rodata`; dynamic HTML auto-XSS escapes and desugars `island` tags into `<grace-island>` Wasm32 hydration mounts; `ui { ... }` builds retained diffable native widget trees.
9. **26-Module SIMD Standard Library (`x86_64` + `ARM64`, [docs/guide-data.md](docs/guide-data.md)):** Zero-copy 16B flat-node SIMD `std.toml` (1.55 GB/s) & `std.yaml` (1.21 GB/s), 8B flat-tape `std.json`, runtime-dispatched 4-way CRC-32C / SHA-256 / AVX2+NEON Base64 / SwissTable / IPS4o+LSD Sort / Floyd `BinaryHeap`, POSIX+Winsock2 HTTP/1.1 server & client (`std.http`), POSIX `Regex`, and declarative `Cli` + ANSI styling (`std.cli`).
10. **Parallel `.gmeta` + `.o` Caching, 8-Target Cross-Compilation & Direct Wasm32 ([docs/guide-build.md](docs/guide-build.md)):** Per-module separate compilation with transitive early-cutoff ABI hashing, multi-core parallel builds, first-class cross-compilation (`--target windows-x64|windows-arm64|linux-arm64|linux-x64-musl|linux-arm64-musl|macos-arm64|macos-x64|wasm32|<triple>`), direct zero-clang WebAssembly 1.0 emission (~0.3 ms), and 100% self-hosted zero-Rust Stage-1 == Stage-2 fixed-point bootstrap.

---

## Quick Start

### Install via [mise](https://mise.jdx.dev)

```sh
mise use -g github:egoist/grace
grace --version
```

### Build from source (requires only `clang` and `gzip` — zero Rust!)

```sh
sh bootstrap/build.sh --verify
export PATH="$PWD/build:$PATH"

# Create and run a new Grace project
grace new hello && cd hello
grace check src/main.grace
grace run src/main.grace
grace build src/main.grace --release -o hello
grace build src/main.grace --supercompile -o hello-tiny

# Run the full Grace-native test suites
GRACE_TEST_BIN="$PWD/build/grace" grace test tests/compiler_tests.grace
grace test tests/stdlib_tests.grace
grace test tests/view_dsl_tests.grace
grace test tests/toml_yaml_tests.grace
GRACE_TEST_BIN="$PWD/build/grace" grace test tests/day_to_day_tests.grace

# Generate searchable HTML / Markdown / JSON API docs from `//!` & `///` comments
grace doc std -o docs --prefix std. --title "Grace Standard Library"
grace doc src -o docs --serve --port 4000

# Cross-compile natively to Windows, Linux ARM64/musl, or macOS (auto-uses `zig cc`, macOS `clang -arch`, or `--cc`/`--sysroot`)
grace build src/main.grace --target windows-x64 --release -o hello.exe
grace build src/main.grace --target linux-arm64-musl --release -o hello-arm64
grace build src/main.grace --target macos-arm64 --release -o hello-macos

# Run a real REST JSON + SSR web server (or its built-in live TCP self-test)
grace run examples/web_api_server.grace -- --self-test
grace run examples/web_api_server.grace -- --port 8080

# Run a native POSIX regex CLI search tool (file walk or piped stdin)
grace run examples/cli_grep_tool.grace -- -g "*.grace" -n "pub fn" std

# Build the Grace website + 4 Wasm32 browser islands (~4.3 ms warm, zero Node/wasm-ld)
grace web build site -o site/dist

# Emit standalone WebAssembly directly (0.3 ms, zero wasm-ld)
grace build examples/wasm_math.grace --target wasm32 -o math.wasm
```

---

## Self-Hosted Compiler Layout

| File | Responsibility |
|---|---|
| `compiler/tokens.grace`, `compiler/lexer.grace` | UTF-8 lexer, nestable `/* */`, interpolation (`$x`, `${e}`, `$$`), `r#"..."#`, `"""`, `b"..."`, `c"..."`, `re"..."`/`sql"..."` |
| `compiler/ast.grace` | Data-Oriented SoA flat `Vec`/`StrVec` AST, canonical module symbol mangling, diagnostics, and DBM proof pools |
| `compiler/gmeta.grace` | Per-module `.gmeta` export interface serializer/hydrator with transitive early-cutoff ABI & `include_str` hashing |
| `compiler/parser.grace` | Recursive-descent + Pratt parser, unified View DSL parser, cache-aware `.gmeta` module linker, `include_str` tracker |
| `compiler/view_dsl.grace` | Compile-time HTML static chunk coalescer, XSS escaper, `island` desugarer, void-element validator |
| `compiler/checker.grace` | Immutability, move/`take`, `must`, provenance escape, split-borrow, NLL UAF, algebraic effects, `re`/`sql`, & Octagon/DBM prover |
| `compiler/llvm_runtime.grace`, `compiler/llvm_codegen.grace` | Native LLVM IR emitter (entry-block `alloca` hoisting, stack-unboxed `Vec`/`Bytes`, NLL early drops, inline Arena bump, niche enums, `musttail`, DBM elision, `--portable-ir`) |
| `compiler/elf_direct.grace` | Effect-verified whole-program purity verifier & direct 142 B+ zero-libc Linux x86-64 ELF-64 emitter (`--supercompile`) |
| `compiler/build_pipe.grace` | Precompiled runtime cache, per-module `.o` cache with parallel `llc`/`clang -c` workers, deterministic linking, binary cache |
| `compiler/wasm_codegen.grace` | Direct pure-Grace WebAssembly 1.0 binary emitter (`--target wasm32` & browser islands) |
| `compiler/docgen.grace` | Built-in `grace doc` API documentation generator (`//!` & `///` extractor, HTML/Markdown/JSON renderer, instant search index, effect pills) |
| `compiler/pkg.grace` | Declarative `package.grace` manifest, `grace.lock` lockfile, local & Git/GitHub dependency manager (`new`, `add`, `install`, `remove`, `pkg`) |
| `compiler/fmt_lint_lsp.grace`, `compiler/main.grace` | CLI driver (`new`, `add`, `install`, `remove`, `pkg`, `check`, `test`, `run`, `build`, `web`, `doc`, `fmt`, `lint`, `audit`, `repl`, `lsp`) |
| `compiler/embedded.grace` | Compile-time `include_str` embedding of all 26 `std/*.grace` modules & 7 `runtime/*.c` kernels |
| `std/*.grace` | 26-module Grace standard library (collections, SIMD crypto/enc/hash/sort, flat-tape JSON/TOML/YAML, HTTP/1.1 server & client, Regex, CLI & ANSI, Web/UI) |
| `runtime/*.c` | SIMD-accelerated C runtime (x86_64 + ARM64 SwissTable, Base64/UTF-8, SHA-256, 4-way CRC-32C, Flat-Tape JSON/TOML/YAML, Arena, Fibers, Web/UI/HTTP, POSIX/Win32 CLI) |
| `bootstrap/` | Portable `grace_stage0.ll.gz` seed & zero-Rust `build.sh` fixed-point bootstrap script |
