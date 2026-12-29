# Welcome to Grace

Grace is a **100% self-hosted, zero-GC systems and web programming language** compiled directly to native machine code via LLVM, zero-libc x86-64 ELF (`--supercompile`), and standalone WebAssembly (`wasm32`) without external JS or Rust toolchains.

It brings together the speed and predictable memory of C/Zig, lifetime-free references and split borrows, an integrated Octagon/DBM static verifier that elides bounds and division-by-zero checks at compile time, typed algebraic effects with native deterministic concurrency, compile-time `comptime` & tagged literals, and a 26-module SIMD standard library.

## Major Features at a Glance

Every core language and compiler feature has dedicated documentation:

| Feature | What It Gives You | Deep Dive |
|---|---|---|
| **Comptime & Metaprogramming** | `comptime fn`/`comptime {}`, `const` folding, `include_str` embedding, compile-time checked `re"..."` & `sql"..."`, static `html {}` folding, and staged reflection spec | [Comptime & Metaprogramming](./comptime.html) |
| **Ownership, Split Borrows & Arenas** | `let`/`var`, true zero-copy `&r` references, `ref T of(a, b)` provenance (zero `'a`), `self.{mut a, mut b}` split borrows, NLL drops & UAF checks, `must` obligations, O(1) `Arena.new()` | [Ownership, Borrows & Arenas](./ownership.html) |
| **Static Verification & DBM Prover** | Zero-SMT Octagon/DBM prover discharges `v[i]` bounds, `a / d` div-by-zero, `requires`/`ensures` contracts, and `check` guards directly in LLVM IR | [Static Verification & DBM](./verification.html) |
| **Algebraic Effects & Deterministic Concurrency** | Pure-by-default `with` capability firewall (`fs.Read`, `Clock`, `net.Listen`), custom `abort`/`sync`/`ctl` effects, typed `throws`/`defer`/`errdefer`, native `task.deterministic(seed)` | [Effects & Concurrency](./effects.html) |
| **Tail Calls, Traits, FFI & Wasm32** | Guaranteed O(1)-stack `become` (`musttail call fastcc`), `trait`/`impl`, `extern "C"` & raw/byte/C literals, direct ~0.3 ms `--target wasm32` emitter | [Tail Calls, Traits & FFI](./systems.html) |
| **Unified `html` & `ui` View DSL** | Compile-time `.rodata` SSR markup with auto-XSS escaping, diffable native `UiNode` widget trees, and zero-Node Wasm32 browser islands | [HTML / UI DSL & Islands](./guide-web-ui.html) |
| **142 B+ Supercompiler & Cross-Builds** | Effect-verified `--supercompile` zero-libc ELF, `.gmeta`+`.o` early-cutoff caching, parallel builds, and 8-target cross-compilation (Linux/macOS/Windows/Wasm32) | [Builds, Cache & Cross-Compile](./guide-build.html) |
| **26-Module SIMD Stdlib** | 1.55 GB/s `std.toml`, 1.21 GB/s `std.yaml`, flat-tape `std.json`, HTTP/1.1 server & client, Regex, CLI, and x86_64 + ARM64 SIMD crypto/hash/sort/SwissTable | [JSON, TOML, YAML & SIMD](./guide-data.html) |

## Install Grace

### Recommended: Install with `mise`

```bash
mise use -g github:egoist/grace
grace --version
```

### Prebuilt Binaries (Linux, macOS, Windows)

Download the latest standalone archive from [GitHub Releases](https://github.com/egoist/grace/releases/latest) (all 8 targets embed the 26-module standard library and 7 native C/SIMD runtime kernels — no external runtime files required):

| Platform | Target Archive |
|---|---|
| Linux x86_64 (glibc) | `grace-v0.2.11-x86_64-unknown-linux-gnu.tar.gz` |
| Linux x86_64 (static musl) | `grace-v0.2.11-x86_64-unknown-linux-musl.tar.gz` |
| Linux ARM64 (glibc) | `grace-v0.2.11-aarch64-unknown-linux-gnu.tar.gz` |
| Linux ARM64 (static musl) | `grace-v0.2.11-aarch64-unknown-linux-musl.tar.gz` |
| macOS Apple Silicon | `grace-v0.2.11-aarch64-apple-darwin.tar.gz` |
| macOS Intel | `grace-v0.2.11-x86_64-apple-darwin.tar.gz` |
| Windows x86_64 | `grace-v0.2.11-x86_64-pc-windows-gnu.zip` |
| Windows ARM64 | `grace-v0.2.11-aarch64-pc-windows-gnu.zip` |

> Note: Native compilation uses `clang` / `llc` (or `zig cc` for zero-setup cross-compilation). On Linux/macOS, ensure `clang` and `llc` are installed in your `PATH`.

### Bootstrap From Source (Zero Rust)

Grace bootstraps directly from its portable Stage-0 LLVM IR (`bootstrap/grace_stage0.ll.gz`) and verifies a bit-for-bit Stage-1 == Stage-2 fixed point:

```bash
git clone https://github.com/egoist/grace.git
cd grace
sh bootstrap/build.sh --verify
./build/grace --version
```

## Your First Project

Scaffold a new project (`package.grace` + `src/main.grace`) and run it immediately:

```bash
grace new hello
cd hello
grace run
```

Or create a single file `main.grace`:

```grace
use std.str

fn greet(name: str) -> str {
    "Hello, $name!"
}

fn main() -> i64 {
    let message = greet("Grace")
    println(message)
    0
}
```

Check, run, or compile an optimized standalone native executable:

```bash
grace check main.grace                        # Parse + type/borrow/effect + DBM verification
grace run main.grace                          # Fast dev compile (~15ms) and run
grace build main.grace --release -o app       # Standalone -O3 native executable
grace build main.grace --supercompile -o app  # Pure closed program -> 142 B+ zero-libc ELF
```

## Documentation Map

### Getting Started

- [Language Tour](./tour.html) — Complete single-page walkthrough of Grace from bindings and control flow through `comptime`, references, arenas, DBM proofs, effects, traits, data formats, and modules.

### Core Features

- [Comptime & Metaprogramming](./comptime.html) — `comptime fn`/`comptime {}`, `const` folding, `include_str`, compile-time `re"..."` & `sql"..."`, static `html {}` folding, `--supercompile`, and staged reflection spec.
- [Ownership, Borrows & Arenas](./ownership.html) — True `&r` references, `read`/`mut`/`take`, `ref T of(...)` provenance, modular `self.{mut ...}` split borrows, NLL UAF checks, `copy`/`Drop`/`must` tiers, and O(1) `Arena.new()`.
- [Static Verification & DBM](./verification.html) — Octagon/DBM bounds & div-by-zero elision, `requires`/`ensures` contracts, `check`/`assert` fact injection, sound invalidation, and `--checked-arith`.
- [Effects & Concurrency](./effects.html) — Capability firewall (`with`), custom `abort`/`sync`/`ctl` effects, `throws`/`?`/`catch`/`defer`/`errdefer`, native `task.deterministic(seed)`, and `grace audit`.
- [Tail Calls, Traits & FFI](./systems.html) — Guaranteed O(1)-stack `become` (`musttail`), `trait`/`impl`, `extern "C"`, raw/block/byte/C literals, and direct `--target wasm32`.

### Practical Guides

- [Packages & Third-Party Dependencies](./guide-packages.html) — `package.grace`, `grace.lock`, local path packages, GitHub/Git dependencies (`grace add` / `grace install`), and publishing libraries.
- [Data Formats (JSON, TOML, YAML) & SIMD Stdlib](./guide-data.html) — Zero-copy 1.55 GB/s `std.toml`, 1.21 GB/s `std.yaml`, flat-tape `std.json`, and x86_64 + ARM64 SIMD crypto, hash, sort & SwissTable.
- [Building Native CLI Tools](./guide-cli.html) — Declarative `Cli` flags/options, `Regex`, `fs.walk_dir`, TTY-aware ANSI styling, and CLI unit testing.
- [HTTP/1.1 Servers, JSON & Clients](./guide-http.html) — Multi-route `HttpServer`, capturing closures, `JsonDoc`/`JsonBuilder`, `Response`, CORS, and loopback tests.
- [Unified `html` & `ui` View DSL & Wasm32 Islands](./guide-web-ui.html) — Compile-time SSR markup, retained native `UiNode` trees, and zero-Node browser islands.
- [Native Cross-Platform Desktop & Web UI (`std.ui`)](./guide-native-ui.html) — GPU-accelerated Linux GDK 4 / GTK 4 / GSK, macOS AppKit / `WKWebView`, and `--target web` WebAssembly + Browser DOM apps with immutable `Style` & `Color` builders, Signals, 2D Canvas, and deterministic headless testing.
- [Testing, Diagnostics & `grace doc`](./guide-testing.html) — Native `grace test`, writing `//!`/`///` docs, generating searchable HTML/MD/JSON sites, `fmt`, `lint`, `audit`, and `lsp`.
- [Builds, Caching & Cross-Compilation](./guide-build.html) — `--supercompile` 142 B+ ELF, `.gmeta` + `.o` early-cutoff caching, `--target` cross-compilation (Linux/macOS/Windows/Wasm32), and portable IR.

### Reference

- [Standard Library API Reference](../std/index.html) — Full searchable API docs generated directly from `std/*.grace` by `grace doc`.
- [Standard Library Overview & Benchmarks](../stdlib.html) — Design choices and verified Grace vs Blood, Ichor, TOML & YAML numbers.
- [Architecture & Design Spec](../spec.html) — Deep architectural rationale (Blood vs Rust vs Grace).
- [Formal Specification & EBNF Grammar](../grammar.html) — Complete formal language grammar and semantics (`GRACE.md`).
