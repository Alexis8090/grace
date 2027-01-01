# Tail Calls (`become`), Traits, FFI & Wasm32

Grace gives systems programmers direct control over stack depth, interfaces, C interoperability, low-level literals, and zero-toolchain WebAssembly emission.

## 1. Explicit Tail Calls (`become`)

A `become` statement transfers control to another Grace function in tail position. The compiler evaluates the arguments, runs pending cleanup and emits a MIR tail call, including in `--dev` builds.

On x86-64 and ARM64, the native backend can tear down the current frame and jump directly to the callee when its arguments fit the available registers and incoming stack argument area. The self-recursive examples below use constant stack space. A call that requires a larger outgoing stack area can fall back to a regular call and return.

```grace
fn eval_loop(pc: i64, acc: i64) -> i64 {
    if pc <= 0 { return acc }
    become eval_loop(pc - 1, acc + (pc & 7))
}

fn lcg_step(n: i64, state: i64) -> i64 {
    if n <= 0 { return state }
    let next = (state * 1103515245 + 12345) & 2147483647
    become lcg_step(n - 1, next)
}

fn main() -> i64 {
    // 5,000,000 recursive calls in constant O(1) stack!
    assert eval_loop(5_000_000, 0) == 17_500_000
    assert lcg_step(1_000_000, 42) > 0
    0
}
```

See the full runnable example in [examples/tailcall_vm.grace](https://github.com/egoist/grace/blob/master/examples/tailcall_vm.grace).

## 2. Traits, `impl Trait for Type` & Type Aliases

Define shared interfaces with `trait`, implement them for structs or enums with `impl Trait for Type`, and name domain types with `type`.

```grace
trait Scorable {
    fn score(self) -> i64
}

struct Player {
    pub name: str,
    pub points: i64,
}

impl Scorable for Player {
    fn score(self) -> i64 {
        self.points
    }
}

fn main() -> i64 {
    let p = Player { name: "Grace", points: 42 }
    assert p.score() == 42
    0
}
```

> In the [Grace Language Specification](../grammar.html) (Section 5.2), traits also support default methods, associated types/constants, blanket implementations (`impl[T: Display] ToString for T`), behavioral `requires` / `ensures` contracts, and fat-pointer dynamic dispatch (`ref dyn Trait`, `Box[dyn Trait]`).

## 3. Literals: Raw, Block, Byte, C Strings & Radices

Grace provides ergonomic literals for low-level systems code, protocols, templates, and C interop:

| Kind | Syntax | Notes |
|---|---|---|
| Integer radices | `0xFF`, `0o755`, `0b1010_0101`, `1_000_000` | Underscore separators allowed anywhere |
| Raw strings | `r"no \escapes"`, `r#"quotes "ok" $literal"#` | Verbatim UTF-8, no escapes or `$` interpolation |
| Block strings | `"""\n...\n"""` | Multi-line string literal |
| Byte strings | `b"PNG\r\n"` | A `Bytes` value, or the contents of a `[u8; N]`; `\0` and `\xFF` are allowed |
| C strings | `c"hello"` | Null-terminated C string literal for FFI |
| Tagged literals | `re"^[a-z]+$"`, `sql"SELECT ... $1"` | Compile-time validated ([Comptime & Metaprogramming](./comptime.html)) |

```grace
fn main() -> i64 {
    assert 0xFF == 255
    assert 0o755 == 493
    assert 0b1010_0101 == 165

    let raw = r#"path = "C:\grace\$literal""#
    assert raw.contains("$$literal")

    let multi = """
line 1
line 2
"""
    assert multi.contains("line 2")

    let magic = b"GRAC"
    assert magic.len() == 4 && magic[0] == 71

    let c_name = c"grace"
    assert c_name.len() == 5
    0
}
```

## 4. C FFI (`extern`), `@export` & Sandboxed FFI Architecture

The compiler and runtime are written in Grace. Use `extern "C" { ... }` to declare platform functions with the C calling convention. The target linker must be able to resolve any symbols you call. The `@export` attribute gives a function an externally visible name for targets that support exports.

```grace
extern "C" {
    fn abs(x: i32) -> i32
}

@export
pub fn add_exported(a: i64, b: i64) -> i64 {
    a + b
}

fn main() -> i64 {
    assert add_exported(19, 23) == 42
    0
}
```

Run `grace audit app.grace` to list external declarations and effects. A user module with an `extern` block is ineligible for `--supercompile`.

### C ABI Struct Pass-by-Value, Defined `extern "C" fn` & Direct Static `.o`/`.a` Linking

Integer-only `extern "C" struct` values up to 16 bytes (including `@packed` and nested inline `extern "C" struct` / `[u8; N]` integer fields) are passed and returned by value according to the platform C ABI (SysV AMD64 `RAX`/`RDX` and GPR argument packing with `R9` non-splitting; AAPCS64 `X0`/`X1` and `X7` non-splitting; Win64 x64 hidden `sret` and 16-byte struct pointer thunks + Win64-to-SysV callback trampolines) across:

- Imported `extern "C" { fn ... }` declarations (e.g. libc `div` / `ldiv`, QuickJS `JSValue`)
- Defined Grace functions written with `extern "C" fn name(...) -> Struct { ... }` (usable directly or passed to C as callbacks)
- Indirect `extern "C" fn(...) -> Struct` function pointers and struct callback fields

Static C/Rust/Zig object files (`.o`, `.obj`) and static archives (`.a`, `.lib`) can be linked directly without an external linker via `@link(...)`, `package.grace` `libs: [...]`, or `-l` on Linux/Android ELF (x86-64 & ARM64), macOS/iOS Mach-O (ARM64 & x86-64), and Windows PE/COFF (x86-64 & ARM64). Use `{target}` inside a static path (for example `@link("build/qjs/{target}/libquickjs.a")`) to select the matching archive automatically during cross-compilation (`linux-x64`, `linux-arm64`, `macos-arm64`, `windows-x64`, `windows-arm64`, etc.).

```grace
extern "C" struct DivT { quot: i32, rem: i32 }
extern "C" struct JSValue { u: i64, tag: i64 }

extern "C" {
    fn div(numer: i32, denom: i32) -> DivT
}

extern "C" fn js_add_tag(v: JSValue, delta: i64) -> JSValue {
    JSValue { u: v.u, tag: v.tag + delta }
}
```

### Two-Tier FFI Isolation & Safe ABI (`std.ffi`, `std.wasm_sandbox`)

Grace supports two explicit FFI isolation tiers enforced by `package.grace`'s `ffi:` policy (`.Deny`, `.SandboxWasm`, `.TrustedNative([...])`, failing with `error[ffi_policy_denied]` on violation):

- **`extern (sandbox: wasm) "plugin" { ... }`** — isolated sandbox tier backed by the pure-Grace bounds-checked Wasm32 SFI runtime in `std.wasm_sandbox` (`WasmSandbox.load`, `.call`, `.read_mem`, `.write_mem`, `.trapped()`, `.last_trap()`). Out-of-bounds linear memory accesses, division by zero, and `unreachable` instructions trap safely inside the sandbox without touching Grace's heap.
- **`extern (trusted: native) "libc" { ... }`** (and `extern "C" { ... }`) — zero-overhead direct C ABI linking for audited OS/GPU libraries, flagged explicitly in `grace audit` (use `grace audit --strict-ffi` in CI to require explicit trust-tier annotations on every `extern` block).
- **`std.ffi`** provides null-checked `NonNullPtr[T]` / `NonNullMut[T]`, interior-NUL-checked `CStr` (`from_str` / `from_bytes`), and linear `must struct PinnedBuf` guards that guarantee buffers stay pinned until `.unpin()` is called.

## 5. Standalone WebAssembly (`--target wasm32`)

`--target wasm32` writes a WebAssembly module that needs no browser and no packaging. It supports the same language as `--target web`: `Vec`, strings, enums, structs, closures, destructors, SIMD and the allocator. Both targets use the backend in `compiler/mir_wasm.grace`. The module contains only the parts of the runtime that the program uses, so the numeric example below is under 320 bytes and has no imports.

```grace
pub fn fib(n: i64) -> i64 {
    var a: i64 = 0
    var b: i64 = 1
    var i: i64 = 0
    while i < n {
        let next = a + b
        a = b
        b = next
        i += 1
    }
    a
}

pub fn gcd(a: i64, b: i64) -> i64 {
    var x = a
    var y = b
    while y != 0 {
        let r = x % y
        x = y
        y = r
    }
    x
}

test "standalone wasm32 math exports" {
    assert fib(10) == 55
    assert gcd(48, 18) == 6
}
```

Build the repository example and call it from JavaScript.

```bash
grace build examples/wasm_math.grace --target wasm32 -o math.wasm
```

```js
const { instance } = await WebAssembly.instantiate(await readFile("math.wasm"));
instance.exports.fib(50n); // 12586269025n
```

### Exports

The module exports `memory`, every `pub fn` of the entry file, every `@export fn` and `main` if there is one. A `pub fn` of an imported file is not exported, and neither is a generic function. A program does not need a `main`. The runtime is set up when the module is instantiated, so exports can be called in any order and any number of times.

| Grace type | WebAssembly type |
| --- | --- |
| integers, `usize`, `bool` | `i64` (a `BigInt` in JavaScript, `0n` or `1n` for `bool`) |
| `f64`, `f32` | `f64`, `f32` |
| `str` | `i64`, the address in `memory` of NUL-terminated UTF-8 |
| no result | no result |

Other types cross as an `i64` address in Grace's own layout, which can change between versions. If an exported function has a `str` parameter or result, the module also exports `grace_alloc(size)` and `grace_free(address)`. The caller allocates and frees each argument, and frees each result.

```js
const { memory, greet, grace_alloc, grace_free } = instance.exports;
const text = Buffer.from("Ada\0");
const arg = grace_alloc(BigInt(text.length));
text.copy(Buffer.from(memory.buffer), Number(arg));
const result = greet(arg); // pub fn greet(name: str) -> str
const bytes = Buffer.from(memory.buffer);
console.log(bytes.toString("utf8", Number(result), bytes.indexOf(0, Number(result))));
grace_free(arg);
grace_free(result);
```

An error that an exported function throws does not reach the host. Handle it in the function and return a value for it.

### Imports

A module lists an import only if the program can reach a use of it. These come from the import object `grace`. Addresses and lengths are `i64`.

| Import | Used by |
| --- | --- |
| `grace_js_write(fd, address, length)` returns `length` | `println`, `eprintln` |
| `grace_js_random(address, length)` returns `length` | hash maps and sets, `std.crypto`, `std.rand` |
| `grace_js_exit(code)` | `sys.exit` |
| `grace_js_monotonic_ns()`, `grace_js_unix_ms()` | `std.time` |
| `grace_js_read(key, address, capacity)` | `sys.env` |

A function that the program declares in `extern "C"` is also imported from `grace`.

### Traps

A failed check (an index out of bounds, a division by zero, a failed `assert`) is a WebAssembly trap, which JavaScript sees as a `WebAssembly.RuntimeError`. The instance can still be used afterwards. A program that prints also writes the reason to file descriptor 2. In any other program the message would be the only reason for an import, so the compiler leaves it out.

Files, processes, threads, blocking waits and `ctl` effects are not available on `wasm32` or `web`. `std.ui` needs `--target web`.

### Interactive Wasm32 Browser Islands

These names are available to a standalone module without a `use`, unless the program gives the name another meaning. The functions that need a host are imported from `env`, which `web.islands_runtime_js()` provides.

- `wasm.state_get(slot)` / `wasm.state_set(slot, val)` — state that lasts between calls, slots 0 to 1023
- `mem.load(slot)` / `mem.store(slot, val)` — scratch memory, slots 0 to 12287
- `wasm.now_ms()` / `wasm.log_i64(val)` — page clock and console
- `canvas.*` — 2D HTML5 Canvas drawing primitives
- `dom.*` — DOM text/attribute/class updates

An island can also use `Vec`, strings and the rest of the language. That adds the allocator, about 10 KB.

For a full `std.ui` browser application, use `--target web`. That target adds the UI runtime and packages a JavaScript DOM host. See [Native & Web UI (`std.ui`)](./guide-native-ui.html), [Unified `html` & `ui` View DSL & Wasm32 Islands](./guide-web-ui.html), and [site/app.grace](https://github.com/egoist/grace/blob/master/site/app.grace) (the official Grace website built 100% in `std.ui` and compiled via `--target web`).

Next: learn how to work with multi-file packages and third-party dependencies in [Packages & Third-Party Dependencies](./guide-packages.html).
