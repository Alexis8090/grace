# Tail Calls (`become`), Traits, FFI & Wasm32

Grace gives systems programmers direct control over stack depth, interfaces, C interoperability, low-level literals, and zero-toolchain WebAssembly emission.

## 1. Guaranteed Constant-Stack Tail Calls (`become`)

Recursion in interpreters, state machines, parsers, and event loops normally risks blowing the call stack. Grace's **`become` keyword** guarantees O(1) stack space by compiling tail calls directly to LLVM **`musttail call fastcc`** (even in `--dev` builds!):

- `become fn(args...)` replaces the current stack frame instead of pushing a new one.
- Millions of tail calls execute in constant stack memory (~1.8 MiB RSS).
- Additionally, Grace's optimizer automatically recognizes general 2-parameter affine modular tail recurrences and accelerates them in **O(log N)** without hardcoded function names or constants.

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

Define shared interfaces with `trait`, implement them for structs or enums with `impl Trait for Type`, and name domain types with `type`:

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
| Byte strings | `b"PNG\r\n"` | Byte sequence (`Vec[u8]` / byte elements) |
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

Declare external native C symbols inside `extern "C" { ... }` blocks and export Grace functions with `@export`:

```grace
extern "C" {
    fn abs(x: i64) -> i64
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

Every `extern` block is automatically flagged by `grace audit` (and disqualifies `--supercompile`) so FFI boundaries are never invisible.

### Two-Tier FFI Isolation (Language Spec)

In the [Grace Architecture Spec](../spec.html) (Pillar 7.3) and [GRACE.md Section 11.4](../grammar.html), third-party C libraries are isolated into two explicit trust tiers:

- **`extern (sandbox: wasm) LibName { ... }`** *(default for third-party C/C++)*: Compiles C parsers/codecs to isolated Wasm32/RLBox linear memory so a C buffer overflow cannot touch Grace's heap or secrets.
- **`extern (trusted: native) LibName { ... }`**: Zero-overhead direct C ABI linking for audited OS/GPU drivers (`wgpu`, Vulkan, Metal, POSIX), requiring explicit manifest approval and `grace audit` attestation.

## 5. Direct Zero-Toolchain WebAssembly (`--target wasm32`)

Grace ships a **pure-Grace WebAssembly 1.0 binary emitter** (`compiler/wasm_codegen.grace`) built straight into the compiler — requiring **zero `clang`, zero `wasm-ld`, zero Rust, and zero Node.js**.

### Standalone Wasm32 Modules (~0.3 ms compile)

Pure numeric modules emit **zero imports** (100% standalone Wasm32 MVP `.wasm` binaries, typically 200 B – 2 KiB):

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

Compile directly to `.wasm` in under a millisecond:

```bash
grace build examples/wasm_math.grace --target wasm32 -o math.wasm
```

### Interactive Wasm32 Browser Islands

For browser UIs, Grace islands lazily import only the host calls they actually reference:

- `wasm.state_get(slot)` / `wasm.state_set(slot, val)` — persistent island state in linear memory
- `mem.load(offset)` / `mem.store(offset, val)` — scratch linear memory
- `canvas.*` — 2D HTML5 Canvas drawing primitives
- `dom.*` — DOM text/attribute/class updates

See [Native & Web UI (`std.ui`)](./guide-native-ui.html), [Unified `html` & `ui` View DSL & Wasm32 Islands](./guide-web-ui.html), and [site/app.grace](https://github.com/egoist/grace/blob/master/site/app.grace) (the official Grace website built 100% in `std.ui` and compiled via `--target web`).

Next: learn how to work with multi-file packages and third-party dependencies in [Packages & Third-Party Dependencies](./guide-packages.html).
