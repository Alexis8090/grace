# `std.wasm_sandbox`

```grace
use std.wasm_sandbox
```

Pure-Grace In-Process Wasm32 SFI Sandbox Runtime (`std.wasm_sandbox`).

Executes untrusted Wasm32 modules (such as `extern (sandbox: wasm)` foreign
libraries or compiled `--target wasm32` plugins) inside an isolated, strictly
bounds-checked linear memory sandbox. Out-of-bounds memory accesses, division
by zero, and `unreachable` instructions trap cleanly inside the sandbox and
can never read or corrupt the host Grace process's heap.

The sandbox runs what `grace build --target wasm32` emits, including `Vec`,
strings, floats and SIMD. Linear memory is limited to 64 MiB and one call to
20 million instructions. Three imports work: `grace_js_write` appends to
`output()`, `grace_js_random` returns random bytes, and `grace_js_exit` ends
the call as a trap. A call of any other import traps, so `dom`, `canvas` and
the clock are out of reach.

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace)

## Types & Structs

### `WasmSandbox` · [L370](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L370)

```grace
pub struct WasmSandbox {
    wasm: Bytes,
    // Parsed sections
    type_nparams: Vec[i64],
    type_nres: Vec[i64],
    imports: StrVec, // `module.name` of each imported function
    fn_type: Vec[i64], // imported functions come first
    fn_code_st: Vec[i64],
    fn_code_en: Vec[i64],
    fn_nlocals: Vec[i64],
    exports_fn: StrMap,
    table: Vec[i64], // function index, or -1
    // By position of the first instruction in a block: where it ends, and where
    // its `else` starts. Zero if unknown, or if there is none.
    block_end: Vec[i64],
    block_else: Vec[i64],
    // Isolated linear memory & globals
    mem: Bytes,
    mem_pages: i64,
    mem_max_pages: i64,
    globals: Vec[i64],
    // Locals and operands of every active call. `high` is the upper half of a v128.
    stack: Vec[i64],
    high: Vec[i64],
    floor: i64, // where the operands of the running function start
    // Four words for each open block: start of a loop or -1, end, height, arity
    control: Vec[i64],
    printed: Bytes,
    // Trap status (non-empty when sandbox trapped)
    trap_msg: str,
    stopped: bool,
    steps: i64,
    step_limit: i64,
}
```

Isolated in-process Wasm32 SFI sandbox instance.

## Methods

### `WasmSandbox.load` · [L408](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L408)

```grace
pub fn load(wasm_bytes: Bytes) -> WasmSandbox
```

Decodes and instantiates a Wasm32 binary module in an isolated SFI sandbox.
This runs the start function of the module, if it has one.

### `WasmSandbox.trapped` · [L585](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L585)

```grace
pub fn trapped(self) -> bool
```

Returns `true` if the last load or invocation trapped.

### `WasmSandbox.last_trap` · [L590](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L590)

```grace
pub fn last_trap(self) -> str
```

Returns the trap message from the last trap (or `""` if none).

### `WasmSandbox.mem_len` · [L595](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L595)

```grace
pub fn mem_len(self) -> i64
```

Returns the current isolated linear memory size in bytes.

### `WasmSandbox.read_mem` · [L600](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L600)

```grace
pub fn read_mem(self, off: i64, len: i64) -> Bytes
```

Copies bytes out of the sandbox's isolated linear memory (bounds-checked).

### `WasmSandbox.write_mem` · [L608](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L608)

```grace
pub fn write_mem(mut self, off: i64, data: Bytes) -> bool
```

Writes bytes into the sandbox's isolated linear memory (returns false if OOB).

### `WasmSandbox.output` · [L621](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L621)

```grace
pub fn output(mut self) -> str
```

Returns what the module printed since the last call of this method, to
standard output or standard error. At most 1 MiB is kept.

### `WasmSandbox.call` · [L630](https://github.com/egoist/grace/blob/master/std/wasm_sandbox.grace#L630)

```grace
pub fn call(mut self, name: str, args: Vec[i64]) -> i64
```

Invokes exported function `name` with `args` inside the SFI sandbox.
Returns the `i64`/`i32` result (or `0` on trap — inspect `.trapped()` / `.last_trap()`).
A float crosses as its bits, see `math.f64_to_bits` and `math.f64_from_bits`.

