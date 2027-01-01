//! Pure-Grace In-Process Wasm32 SFI Sandbox Runtime (`std.wasm_sandbox`).
//!
//! Executes untrusted Wasm32 modules (such as `extern (sandbox: wasm)` foreign
//! libraries or compiled `--target wasm32` plugins) inside an isolated, strictly
//! bounds-checked linear memory sandbox. Out-of-bounds memory accesses, division
//! by zero, and `unreachable` instructions trap cleanly inside the sandbox and
//! can never read or corrupt the host Grace process's heap.
//!
//! The sandbox runs what `grace build --target wasm32` emits, including `Vec`,
//! strings, floats and SIMD. Linear memory is limited to 64 MiB and one call to
//! 20 million instructions. Three imports work: `grace_js_write` appends to
//! `output()`, `grace_js_random` returns random bytes, and `grace_js_exit` ends
//! the call as a trap. A call of any other import traps, so `dom`, `canvas` and
//! the clock are out of reach.

use std.bits
use std.collections.{StrMap}
use std.crypto
use std.math
use std.str

const WASM_PAGE_SIZE: i64 = 65536
const WASM_MAX_PAGES: i64 = 1024
const WASM_MAX_STEPS: i64 = 20000000
const WASM_MAX_DEPTH: i64 = 512
const WASM_MAX_STACK: i64 = 1000000 // values, locals included
const WASM_MAX_OUTPUT: i64 = 1048576
const I64_MIN: i64 = -9223372036854775807 - 1

struct WasmReader {
    buf: Bytes,
    pos: i64,
    end: i64,
}

fn wr_u8(mut r: WasmReader) -> i64 {
    if r.pos >= r.end { return 0 }
    let b = r.buf[r.pos]
    r.pos += 1
    b
}

fn wr_leb_u32(mut r: WasmReader) -> i64 {
    var res: i64 = 0
    var sh: i64 = 0
    while r.pos < r.end && sh < 35 {
        let b = r.buf[r.pos]
        r.pos += 1
        res = res | ((b & 0x7F) << sh)
        if (b & 0x80) == 0 { break }
        sh += 7
    }
    res
}

fn wr_leb_i64(mut r: WasmReader) -> i64 {
    var res: i64 = 0
    var sh: i64 = 0
    var b: i64 = 0
    while r.pos < r.end && sh < 70 {
        b = r.buf[r.pos]
        r.pos += 1
        res = res | ((b & 0x7F) << sh)
        sh += 7
        if (b & 0x80) == 0 { break }
    }
    if sh < 64 && (b & 0x40) != 0 {
        res = res | (-1 << sh)
    }
    res
}

fn wr_str(mut r: WasmReader) -> str {
    let n = wr_leb_u32(mut r)
    if n <= 0 || r.pos + n > r.end {
        r.pos = r.end
        return ""
    }
    var sb = StringBuilder.with_capacity(n)
    var i: i64 = 0
    while i < n {
        sb.push_byte(r.buf[r.pos + i])
        i += 1
    }
    r.pos += n
    sb.finish()
}

fn i32_trunc(v: i64) -> i64 {
    let u = v & 0xFFFFFFFF
    if (u & 0x80000000) != 0 { u - 4294967296 } else { u }
}

fn u32_trunc(v: i64) -> i64 {
    v & 0xFFFFFFFF
}


// Reads the instruction after `op` up to the next one.
fn skip_immediate(mut r: WasmReader, op: i64) {
    if (op >= 0x02 && op <= 0x04) || op == 0x42 || op == 0x41 { let _ = wr_leb_i64(mut r) }
    else if op == 0x0C || op == 0x0D || op == 0x10 || op == 0x12 || (op >= 0x20 && op <= 0x26) || op == 0x3F || op == 0x40 || op == 0xD2 {
        let _ = wr_leb_u32(mut r)
    } else if op == 0x11 || op == 0x13 || (op >= 0x28 && op <= 0x3E) {
        let _ = wr_leb_u32(mut r)
        let _ = wr_leb_u32(mut r)
    } else if op == 0x0E {
        var n = wr_leb_u32(mut r)
        while n >= 0 && r.pos < r.end { let _ = wr_leb_u32(mut r); n -= 1 }
    } else if op == 0x1C { r.pos += wr_leb_u32(mut r) }
    else if op == 0x43 { r.pos += 4 }
    else if op == 0x44 { r.pos += 8 }
    else if op == 0xFC {
        let sub = wr_leb_u32(mut r)
        if sub == 10 || sub == 8 || sub == 12 || sub == 14 { let _ = wr_leb_u32(mut r) }
        if sub >= 8 { let _ = wr_leb_u32(mut r) }
    } else if op == 0xFD {
        let sub = wr_leb_u32(mut r)
        if sub <= 11 || (sub >= 84 && sub <= 93) { let _ = wr_leb_u32(mut r); let _ = wr_leb_u32(mut r) }
        if sub == 12 || sub == 13 { r.pos += 16 }
        if (sub >= 21 && sub <= 34) || (sub >= 84 && sub <= 91) { r.pos += 1 }
    }
}

// ---------------------------------------------------------------------------
// Numbers. A value is an i64: an i32 is sign-extended, a float is its bits and
// an f32 takes the low half.
// ---------------------------------------------------------------------------

fn sign_extend(v: i64, width: i64) -> i64 {
    if width >= 64 { return v }
    (v << (64 - width)) >> (64 - width)
}

fn flag(b: bool) -> i64 { if b { 1 } else { 0 } }

fn to_float(v: i64, single: bool) -> f64 {
    if single { math.f32_from_bits(v & 0xFFFFFFFF) } else { math.f64_from_bits(v) }
}

fn from_float(x: f64, single: bool) -> i64 {
    if single { i32_trunc(math.f32_to_bits(x)) } else { math.f64_to_bits(x) }
}

// eq ne lt_s lt_u gt_s gt_u le_s le_u ge_s ge_u, in the order of the opcodes.
// Sign extension keeps the unsigned order of narrower values.
fn int_compare(k: i64, a: i64, b: i64) -> bool {
    match k {
        0 => a == b,
        1 => a != b,
        2 => a < b,
        3 => bits.ult(a, b),
        4 => a > b,
        5 => bits.ult(b, a),
        6 => a <= b,
        7 => !bits.ult(b, a),
        8 => a >= b,
        _ => !bits.ult(a, b),
    }
}

// eq ne lt gt le ge
fn float_compare(k: i64, a: f64, b: f64) -> bool {
    if math.is_nan(a) || math.is_nan(b) { return k == 1 }
    match k {
        0 => a == b,
        1 => a != b,
        2 => a < b,
        3 => a > b,
        4 => a <= b,
        _ => a >= b,
    }
}

fn round_even(x: f64) -> f64 {
    let low = math.floor(x)
    let rest = x - low
    let up = rest > 0.5 || (rest == 0.5 && math.floor(low / 2.0) * 2.0 != low)
    math.copysign(if up { low + 1.0 } else { low }, x)
}

// ceil floor trunc nearest
fn float_round(k: i64, x: f64) -> f64 {
    if math.is_nan(x) || math.fabs(x) >= 4503599627370496.0 { return x }
    match k {
        0 => math.copysign(math.ceil(x), x),
        1 => math.copysign(math.floor(x), x),
        2 => math.copysign(math.trunc(x), x),
        _ => round_even(x),
    }
}

// abs neg ceil floor trunc nearest sqrt
fn float_unary(k: i64, v: i64, single: bool) -> i64 {
    let sign = if single { 0x80000000 } else { I64_MIN }
    if k == 0 { return if single { v & 0x7FFFFFFF } else { v & ~sign } }
    if k == 1 { return if single { i32_trunc(v ^ sign) } else { v ^ sign } }
    let x = to_float(v, single)
    from_float(if k == 6 { math.sqrt(x) } else { float_round(k - 2, x) }, single)
}

// add sub mul div min max copysign. The result of an f32 operation in f64 is
// the f32 result once it is rounded.
fn float_binary(k: i64, va: i64, vb: i64, single: bool) -> i64 {
    let a = to_float(va, single)
    let b = to_float(vb, single)
    if k == 6 {
        let sign = if single { 0x80000000 } else { I64_MIN }
        let v = (va & ~sign) | (vb & sign)
        return if single { i32_trunc(v) } else { v }
    }
    if k == 4 || k == 5 {
        if math.is_nan(a) || math.is_nan(b) { return from_float(a + b, single) }
        if a == b { return if k == 4 { va | vb } else { va & vb } } // orders the zeros
        return if (a < b) == (k == 4) { va } else { vb }
    }
    from_float(match k { 0 => a + b, 1 => a - b, 2 => a * b, _ => a / b }, single)
}

// Whether the integer part of `x` is an integer of `width` bits.
fn float_fits(x: f64, width: i64, signed: bool) -> bool {
    if math.is_nan(x) { return false }
    let limit = if width == 32 { 4294967296.0 } else { 18446744073709551616.0 }
    if !signed { return x > -1.0 && x < limit }
    let half = limit / 2.0
    if width == 32 { x > -half - 1.0 && x < half } else { x >= -half && x < half }
}

fn float_to_int(x: f64, width: i64, signed: bool) -> i64 {
    if !float_fits(x, width, signed) {
        if math.is_nan(x) || (!signed && x < 0.0) { return 0 }
        if !signed { return -1 }
        let low = if width == 32 { -2147483648 } else { I64_MIN }
        return if x < 0.0 { low } else { ~low }
    }
    if width == 64 && !signed && x >= 9223372036854775808.0 {
        return ((x - 9223372036854775808.0) as i64) ^ I64_MIN
    }
    sign_extend(x as i64, width)
}

fn int_to_float(v: i64, signed: bool, single: bool) -> f64 {
    if !signed && v < 0 {
        return int_to_float(bits.lshr(v, 1) | (v & 1), true, single) * 2.0
    }
    // f32 has fewer digits than the f64 in between. Keep a digit that says
    // whether any were cut off, so that the number is not rounded twice.
    let low = v & 0x7FF
    if single && low != 0 && (v > 9007199254740992 || v < -9007199254740992) {
        return ((v - low) | 0x800) as f64
    }
    v as f64
}

// ---------------------------------------------------------------------------
// Vectors. A v128 is two words, and lane 0 is in the low bits of the first.
// ---------------------------------------------------------------------------

struct V128 {
    lo: i64,
    hi: i64,
}

fn lane(v: V128, width: i64, i: i64) -> i64 {
    let at = i * width
    let word = if at < 64 { v.lo } else { v.hi }
    sign_extend(bits.lshr(word, at & 63), width)
}

fn lane_unsigned(v: V128, width: i64, i: i64) -> i64 {
    let x = lane(v, width, i)
    if width == 64 { x } else { x & ((1 << width) - 1) }
}

fn with_lane(v: V128, width: i64, i: i64, x: i64) -> V128 {
    let at = (i * width) & 63
    let mask = if width == 64 { -1 } else { ((1 << width) - 1) << at }
    let part = (x << at) & mask
    if i * width < 64 { V128 { lo: (v.lo & ~mask) | part, hi: v.hi } }
    else { V128 { lo: v.lo, hi: (v.hi & ~mask) | part } }
}

fn splat(width: i64, x: i64) -> V128 {
    var v = V128 { lo: 0, hi: 0 }
    for i in 0..128 / width { v = with_lane(v, width, i, x) }
    v
}

fn clamp_lane(x: i64, width: i64, signed: bool) -> i64 {
    if signed { math.clamp(x, -(1 << (width - 1)), (1 << (width - 1)) - 1) } else { math.clamp(x, 0, (1 << width) - 1) }
}

const V_COMPARE: i64 = 32 // + the code of int_compare
const V_FCOMPARE: i64 = 48 // + the code of float_compare
const V_FLOAT: i64 = 64 // + the code of float_binary
const V_PMIN: i64 = 72
const V_PMAX: i64 = 73

// The lane operation of a binary instruction and its lane width, as
// `code * 128 + width`, or -1. Integer arithmetic has the code that
// `i8x16`..`i64x2` share: the distance from the first opcode of that shape.
fn vector_binary(op: i64) -> i64 {
    if op >= 35 && op <= 64 {
        let i = op - 35
        return (V_COMPARE + i % 10) * 128 + (8 << (i / 10))
    }
    if op >= 65 && op <= 70 { return (V_FCOMPARE + op - 65) * 128 + 32 }
    if op >= 71 && op <= 76 { return (V_FCOMPARE + op - 71) * 128 + 64 }
    if op >= 214 && op <= 219 {
        let i = op - 214
        return (V_COMPARE + if i < 2 { i } else { 2 * i - 2 }) * 128 + 64
    }
    if op >= 224 {
        let i = if op < 236 { op - 224 } else { op - 236 }
        let width = if op < 236 { 32 } else { 64 }
        if i >= 4 && i <= 9 { return (V_FLOAT + i - 4) * 128 + width }
        if i == 10 || i == 11 { return (V_PMIN + i - 10) * 128 + width }
        return -1
    }
    if op < 96 { return -1 }
    let i = op & 31
    let shape = (op - 96) / 32
    let k = i
    if k == 14 || k == 17 || (k == 21 && shape > 0) || (k >= 22 && k <= 25 && shape < 3) ||
       (shape < 2 && (k == 15 || k == 16 || k == 18 || k == 19 || k == 27)) { return k * 128 + (8 << shape) }
    -1
}

fn lane_binary(code: i64, width: i64, a: i64, b: i64) -> i64 {
    let single = width == 32
    if code == V_PMIN { return if float_compare(2, to_float(b, single), to_float(a, single)) { b } else { a } }
    if code == V_PMAX { return if float_compare(2, to_float(a, single), to_float(b, single)) { b } else { a } }
    if code >= V_FLOAT { return float_binary(code - V_FLOAT, a, b, single) }
    if code >= V_FCOMPARE { return -flag(float_compare(code - V_FCOMPARE, to_float(a, single), to_float(b, single))) }
    if code >= V_COMPARE { return -flag(int_compare(code - V_COMPARE, a, b)) }
    let mask = if width == 64 { -1 } else { (1 << width) - 1 }
    match code {
        14 => bits.add_wrap(a, b),
        15 => clamp_lane(a + b, width, true),
        16 => clamp_lane((a & mask) + (b & mask), width, false),
        17 => bits.sub_wrap(a, b),
        18 => clamp_lane(a - b, width, true),
        19 => clamp_lane((a & mask) - (b & mask), width, false),
        21 => bits.mul_wrap(a, b),
        22 => if a < b { a } else { b },
        23 => if bits.ult(a, b) { a } else { b },
        24 => if a > b { a } else { b },
        25 => if bits.ult(b, a) { a } else { b },
        _ => ((a & mask) + (b & mask) + 1) >> 1,
    }
}

// The float rounding instructions are spread over the integer shapes:
// `code * 128 + width` with the code of float_round, or -1.
fn vector_round(op: i64) -> i64 {
    match op {
        103 => 32,
        104 => 128 + 32,
        105 => 256 + 32,
        106 => 384 + 32,
        116 => 64,
        117 => 128 + 64,
        122 => 256 + 64,
        148 => 384 + 64,
        _ => -1,
    }
}

/// Isolated in-process Wasm32 SFI sandbox instance.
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

impl WasmSandbox {
    /// Decodes and instantiates a Wasm32 binary module in an isolated SFI sandbox.
    /// This runs the start function of the module, if it has one.
    pub fn load(wasm_bytes: Bytes) -> WasmSandbox {
        let n = wasm_bytes.len()
        var sb = WasmSandbox {
            wasm: wasm_bytes.slice_copy(0, n),
            type_nparams: Vec[i64].new(),
            type_nres: Vec[i64].new(),
            imports: StrVec.new(),
            fn_type: Vec[i64].new(),
            fn_code_st: Vec[i64].new(),
            fn_code_en: Vec[i64].new(),
            fn_nlocals: Vec[i64].new(),
            exports_fn: StrMap.new(),
            table: Vec[i64].new(),
            block_end: Vec[i64].zeroed(n + 1),
            block_else: Vec[i64].zeroed(n + 1),
            mem: Bytes.new(),
            mem_pages: 0,
            mem_max_pages: WASM_MAX_PAGES,
            globals: Vec[i64].new(),
            stack: Vec[i64].with_capacity(256),
            high: Vec[i64].with_capacity(256),
            floor: 0,
            control: Vec[i64].with_capacity(64),
            printed: Bytes.new(),
            trap_msg: "",
            stopped: false,
            steps: 0,
            step_limit: WASM_MAX_STEPS,
        }
        if n < 8 || wasm_bytes[0] != 0 || wasm_bytes[1] != 97 || wasm_bytes[2] != 115 || wasm_bytes[3] != 109 {
            sb.trap_msg = "wasm_load_error: invalid wasm magic header"
            return sb
        }
        var start = -1
        var r = WasmReader { buf: wasm_bytes, pos: 8, end: n }
        while r.pos < n {
            r.end = n
            let sec_id = wr_u8(mut r)
            let sec_len = wr_leb_u32(mut r)
            let sec_end = r.pos + sec_len
            if sec_end > n {
                sb.trap_msg = "wasm_load_error: truncated section"
                return sb
            }
            r.end = sec_end
            if sec_id == 5 { sb.load_memory(mut r) }
            else if sec_id == 8 { start = wr_leb_u32(mut r) }
            else { sb.load_section(mut r, sec_id) }
            r.pos = sec_end
        }
        if start >= 0 { sb.start_call(start, []) }
        sb
    }

    fn load_memory(mut self, mut r: WasmReader) {
        if wr_leb_u32(mut r) < 1 { return }
        let flags = wr_u8(mut r)
        let init_p = wr_leb_u32(mut r)
        if (flags & 1) != 0 { self.mem_max_pages = math.min(wr_leb_u32(mut r), WASM_MAX_PAGES) }
        self.mem_pages = math.min(init_p, WASM_MAX_PAGES)
        self.mem = Bytes.zeroed(self.mem_pages * WASM_PAGE_SIZE)
    }

    // The value of an initializer. It is a constant in every module Grace emits.
    fn load_const(mut self, mut r: WasmReader) -> i64 {
        var v = 0
        while r.pos < r.end {
            let op = wr_u8(mut r)
            if op == 0x0B { break }
            if op == 0x41 || op == 0x42 { v = wr_leb_i64(mut r) }
            else if op == 0x23 { let g = wr_leb_u32(mut r); v = if g < self.globals.len() { self.globals[g] } else { 0 } }
            else if op == 0x43 && r.pos + 4 <= r.end { v = i32_trunc(r.buf.read_u32_le(r.pos)); r.pos += 4 }
            else if op == 0x44 && r.pos + 8 <= r.end { v = r.buf.read_u64_le(r.pos); r.pos += 8 }
            else { skip_immediate(mut r, op) }
        }
        v
    }

    fn load_section(mut self, mut r: WasmReader, sec_id: i64) {
        if sec_id == 0 || sec_id > 11 { return }
        let count = wr_leb_u32(mut r)
        var i = 0
        while i < count && r.pos < r.end {
            if sec_id == 1 {
                let _form = wr_u8(mut r)
                let np = wr_leb_u32(mut r)
                r.pos += np
                let nr = wr_leb_u32(mut r)
                r.pos += nr
                self.type_nparams.push(np)
                self.type_nres.push(nr)
            } else if sec_id == 2 {
                let from = wr_str(mut r)
                let name = wr_str(mut r)
                let kind = wr_u8(mut r)
                if kind == 0 {
                    self.imports.push(from + "." + name)
                    self.fn_type.push(wr_leb_u32(mut r))
                } else {
                    self.trap_msg = "wasm_load_error: cannot import `" + from + "." + name + "`"
                    return
                }
            } else if sec_id == 3 {
                self.fn_type.push(wr_leb_u32(mut r))
            } else if sec_id == 4 {
                let _ty = wr_u8(mut r)
                let flags = wr_leb_u32(mut r)
                let size = wr_leb_u32(mut r)
                if (flags & 1) != 0 { let _max = wr_leb_u32(mut r) }
                while self.table.len() < size && self.table.len() < WASM_MAX_STACK { self.table.push(-1) }
            } else if sec_id == 6 {
                let _ty = wr_u8(mut r)
                let _mut = wr_u8(mut r)
                let v = self.load_const(mut r)
                self.globals.push(v)
            } else if sec_id == 7 {
                let name = wr_str(mut r)
                let kind = wr_u8(mut r)
                let idx = wr_leb_u32(mut r)
                if kind == 0 { self.exports_fn.insert(name, idx) }
            } else if sec_id == 9 {
                let flags = wr_leb_u32(mut r)
                if flags != 0 { self.trap_msg = "wasm_load_error: unsupported element segment"; return }
                var at = u32_trunc(self.load_const(mut r))
                var left = wr_leb_u32(mut r)
                while left > 0 && r.pos < r.end {
                    let f = wr_leb_u32(mut r)
                    if at < self.table.len() { self.table[at] = f }
                    at += 1
                    left -= 1
                }
            } else if sec_id == 10 {
                let size = wr_leb_u32(mut r)
                let end = math.min(r.pos + size, r.end)
                var groups = wr_leb_u32(mut r)
                var locals = 0
                while groups > 0 && r.pos < end {
                    locals += wr_leb_u32(mut r)
                    let _ty = wr_u8(mut r)
                    groups -= 1
                }
                self.fn_code_st.push(r.pos)
                self.fn_code_en.push(end)
                self.fn_nlocals.push(locals)
                self.find_blocks(r.pos, end)
                r.pos = end
            } else if sec_id == 11 {
                let flags = wr_leb_u32(mut r)
                let off = if flags == 0 { u32_trunc(self.load_const(mut r)) } else { 0 }
                let len = wr_leb_u32(mut r)
                if flags == 0 {
                    if off + len > self.mem.len() || r.pos + len > r.end {
                        self.trap_msg = "wasm_load_error: data segment out of bounds"
                        return
                    }
                    if len > 0 { self.mem.copy_from(off, r.buf, r.pos, len) }
                }
                r.pos += len
            }
            i += 1
        }
    }

    // Matches every block of a body with its `else` and `end` in one pass.
    fn find_blocks(mut self, start: i64, end: i64) {
        var open = Vec[i64].new()
        var r = WasmReader { buf: self.wasm, pos: start, end: end }
        while r.pos < end {
            let op = wr_u8(mut r)
            skip_immediate(mut r, op)
            if op >= 0x02 && op <= 0x04 { open.push(math.min(r.pos, end)) }
            else if op == 0x05 && open.len() > 0 { self.block_else[open[open.len() - 1]] = r.pos }
            else if op == 0x0B && open.len() > 0 { self.block_end[open.pop()] = r.pos }
        }
    }

    /// Returns `true` if the last load or invocation trapped.
    pub fn trapped(self) -> bool {
        str.len(self.trap_msg) > 0
    }

    /// Returns the trap message from the last trap (or `""` if none).
    pub fn last_trap(self) -> str {
        str.concat("", self.trap_msg)
    }

    /// Returns the current isolated linear memory size in bytes.
    pub fn mem_len(self) -> i64 {
        self.mem.len()
    }

    /// Copies bytes out of the sandbox's isolated linear memory (bounds-checked).
    pub fn read_mem(self, off: i64, len: i64) -> Bytes {
        if off < 0 || len <= 0 || off + len > self.mem.len() {
            return Bytes.new()
        }
        self.mem.slice_copy(off, len)
    }

    /// Writes bytes into the sandbox's isolated linear memory (returns false if OOB).
    pub fn write_mem(mut self, off: i64, data: Bytes) -> bool {
        let n = data.len()
        if off < 0 || off + n > self.mem.len() { return false }
        var i: i64 = 0
        while i < n {
            self.mem[off + i] = data[i]
            i += 1
        }
        true
    }

    /// Returns what the module printed since the last call of this method, to
    /// standard output or standard error. At most 1 MiB is kept.
    pub fn output(mut self) -> str {
        let text = self.printed.to_str()
        self.printed = Bytes.new()
        text
    }

    /// Invokes exported function `name` with `args` inside the SFI sandbox.
    /// Returns the `i64`/`i32` result (or `0` on trap — inspect `.trapped()` / `.last_trap()`).
    /// A float crosses as its bits, see `math.f64_to_bits` and `math.f64_from_bits`.
    pub fn call(mut self, name: str, args: Vec[i64]) -> i64 {
        self.trap_msg = ""
        let fidx = self.exports_fn.get_or(name, -1)
        if fidx < 0 {
            self.trap_msg = str.concat("wasm_trap: unknown export `", str.concat(name, "`"))
            return 0
        }
        self.start_call(fidx, args)
        if self.stopped || self.stack.len() == 0 { 0 } else { self.stack[self.stack.len() - 1] }
    }

    fn start_call(mut self, fidx: i64, args: Vec[i64]) {
        self.stack.set_len(0)
        self.high.set_len(0)
        self.control.set_len(0)
        self.floor = 0
        self.stopped = false
        self.steps = 0
        let t = if fidx < self.fn_type.len() { self.fn_type[fidx] } else { -1 }
        if t < 0 || t >= self.type_nparams.len() { self.trap("invalid_function_index"); return }
        for i in 0..math.min(self.type_nparams[t], WASM_MAX_STACK) { self.push(if i < args.len() { args[i] } else { 0 }) }
        self.run(fidx, 0)
    }

    fn trap(mut self, why: str) {
        if !self.stopped { self.trap_msg = "wasm_trap: " + why }
        self.stopped = true
    }

    fn push(mut self, v: i64) {
        self.stack.push(v)
        self.high.push(0)
    }

    fn push_v(mut self, v: V128) {
        self.stack.push(v.lo)
        self.high.push(v.hi)
    }

    // A module is not validated, so it can take more than it put there.
    fn pop(mut self) -> i64 {
        if self.stack.len() <= self.floor { self.trap("stack_underflow"); return 0 }
        let _ = self.high.pop()
        self.stack.pop()
    }

    fn pop_v(mut self) -> V128 {
        if self.stack.len() <= self.floor { self.trap("stack_underflow"); return V128 { lo: 0, hi: 0 } }
        let hi = self.high.pop()
        V128 { lo: self.stack.pop(), hi: hi }
    }

    // Moves the top `count` values down to `height` and drops what was between.
    fn unwind(mut self, height: i64, count: i64) {
        let from = self.stack.len() - count
        if from < height { self.trap("stack_underflow"); return }
        if from == height { return }
        for i in 0..count {
            self.stack[height + i] = self.stack[from + i]
            self.high[height + i] = self.high[from + i]
        }
        self.stack.set_len(height + count)
        self.high.set_len(height + count)
    }

    // Runs `entry` with the arguments on the stack and leaves the results there.
    // A tail call takes another turn instead of a deeper one.
    fn run(mut self, entry: i64, depth: i64) {
        if depth > WASM_MAX_DEPTH { self.trap("call_stack_exhausted"); return }
        var fidx = entry
        let caller = self.floor
        while fidx >= 0 && !self.stopped {
            let t = if fidx < self.fn_type.len() { self.fn_type[fidx] } else { -1 }
            let code = fidx - self.imports.len()
            if t < 0 || t >= self.type_nparams.len() || code >= self.fn_code_st.len() { self.trap("invalid_function_index"); return }
            let base = self.stack.len() - self.type_nparams[t]
            if base < caller { self.trap("stack_underflow"); return }
            if code < 0 { self.call_host(fidx, base, self.type_nres[t]); return }
            if self.stack.len() + self.fn_nlocals[code] > WASM_MAX_STACK { self.trap("call_stack_exhausted"); return }
            for _ in 0..self.fn_nlocals[code] { self.push(0) }
            let blocks = self.control.len()
            self.floor = self.stack.len()
            fidx = self.run_body(code, base, depth)
            self.control.set_len(blocks)
            let operands = self.stack.len() - self.floor
            self.floor = caller
            if self.stopped { return }
            var keep = self.type_nres[t]
            if fidx >= 0 {
                let next = if fidx < self.fn_type.len() { self.fn_type[fidx] } else { -1 }
                if next < 0 || next >= self.type_nparams.len() { self.trap("invalid_function_index"); return }
                keep = self.type_nparams[next]
            }
            if keep > operands { self.trap("stack_underflow"); return }
            self.unwind(base, keep)
        }
    }

    fn call_host(mut self, fidx: i64, base: i64, results: i64) {
        let name = self.imports.get(fidx)
        let args = self.stack.len() - base
        let a = if args > 0 { self.stack[base] } else { 0 }
        let b = if args > 1 { self.stack[base + 1] } else { 0 }
        let c = if args > 2 { self.stack[base + 2] } else { 0 }
        var result = 0
        if name == "grace.grace_js_write" && args == 3 {
            let at = self.address(b, 0, c)
            if at < 0 { return }
            if c > 0 && self.printed.len() + c <= WASM_MAX_OUTPUT { self.printed.push_bytes_slice(self.mem, at, c) }
            result = c
        } else if name == "grace.grace_js_random" && args == 2 {
            let at = self.address(a, 0, b)
            if at < 0 { return }
            if b > 0 { self.mem.copy_from(at, crypto.random_bytes(b), 0, b) }
            result = b
        } else if name == "grace.grace_js_exit" {
            self.trap("exit_" + str.from_i64(a))
            return
        } else {
            self.trap("unresolved_import `" + name + "`")
            return
        }
        self.stack.set_len(base)
        self.high.set_len(base)
        for _ in 0..results { self.push(result) }
    }

    // The host offset of `size` bytes, or -1 after a trap if any is out of bounds.
    fn address(mut self, base: i64, off: i64, size: i64) -> i64 {
        let at = u32_trunc(base) + off
        if size < 0 || at + size > self.mem.len() {
            self.trap("out_of_bounds_memory_access")
            return -1
        }
        at
    }

    fn enter(mut self, mut r: WasmReader, op: i64) {
        let ty = wr_leb_i64(mut r)
        var params = 0
        var results = if ty == -64 { 0 } else { 1 }
        if ty >= 0 {
            if ty >= self.type_nparams.len() { self.trap("invalid_block_type"); return }
            params = self.type_nparams[ty]
            results = self.type_nres[ty]
        }
        let start = r.pos
        let end = if start < self.block_end.len() { self.block_end[start] } else { 0 }
        if end == 0 { self.trap("unclosed_block"); return }
        if op == 0x04 && self.pop() == 0 {
            let other = self.block_else[start]
            r.pos = if other > 0 { other } else { end }
            if other == 0 { return }
        }
        if self.stack.len() - params < self.floor { self.trap("stack_underflow"); return }
        self.control.push(if op == 0x03 { start } else { -1 })
        self.control.push(end)
        self.control.push(self.stack.len() - params)
        self.control.push(if op == 0x03 { params } else { results })
    }

    // Returns false if the branch leaves the function.
    fn branch(mut self, mut r: WasmReader, label: i64, outer: i64) -> bool {
        let top = self.control.len() - 4 * (label + 1)
        if top < outer { return false }
        self.unwind(self.control[top + 2], self.control[top + 3])
        if self.control[top] >= 0 {
            r.pos = self.control[top]
            self.control.set_len(top + 4)
        } else {
            r.pos = self.control[top + 1]
            self.control.set_len(top)
        }
        true
    }

    // The function that a table entry names, or -1 after a trap.
    fn table_entry(mut self, mut r: WasmReader) -> i64 {
        let ty = wr_leb_u32(mut r)
        let _table = wr_leb_u32(mut r)
        let i = u32_trunc(self.pop())
        let f = if i < self.table.len() { self.table[i] } else { -1 }
        if f < 0 || f >= self.fn_type.len() { self.trap("undefined_element"); return -1 }
        // Types are unique in the modules that Grace emits
        if self.fn_type[f] != ty { self.trap("indirect_call_type_mismatch"); return -1 }
        f
    }

    // Returns the function of a tail call, whose arguments are on the stack, or -1.
    fn run_body(mut self, code: i64, base: i64, depth: i64) -> i64 {
        let end = self.fn_code_en[code]
        let locals = self.stack.len() - base
        let outer = self.control.len()
        var r = WasmReader { buf: self.wasm, pos: self.fn_code_st[code], end: end }
        while r.pos < end && !self.stopped {
            self.steps += 1
            if self.steps > self.step_limit || self.stack.len() > WASM_MAX_STACK {
                self.trap(if self.steps > self.step_limit { "step_budget_exceeded" } else { "call_stack_exhausted" })
                return -1
            }
            let op = wr_u8(mut r)
            if op >= 0x20 && op <= 0x24 {
                let i = wr_leb_u32(mut r)
                if i >= if op < 0x23 { locals } else { self.globals.len() } { self.trap("invalid_index"); return -1 }
                if op == 0x20 { self.push_v(V128 { lo: self.stack[base + i], hi: self.high[base + i] }) }
                else if op == 0x23 { self.push(self.globals[i]) }
                else if op == 0x24 { self.globals[i] = self.pop() }
                else {
                    let v = self.pop_v()
                    self.stack[base + i] = v.lo
                    self.high[base + i] = v.hi
                    if op == 0x22 { self.push_v(v) }
                }
            } else if op == 0x41 { self.push(i32_trunc(wr_leb_i64(mut r))) }
            else if op == 0x42 { self.push(wr_leb_i64(mut r)) }
            else if op >= 0x28 && op <= 0x3E { self.access(mut r, op) }
            else if op >= 0x45 && op <= 0xC4 { self.numeric(op) }
            else if op >= 0x02 && op <= 0x04 { self.enter(mut r, op) }
            else if op == 0x05 { // the end of the first branch of an `if`
                if self.control.len() == outer { break }
                r.pos = self.control[self.control.len() - 3]
                self.control.set_len(self.control.len() - 4)
            } else if op == 0x0B {
                if self.control.len() == outer { break }
                self.control.set_len(self.control.len() - 4)
            } else if op == 0x0C || op == 0x0D {
                let label = wr_leb_u32(mut r)
                if op == 0x0D && self.pop() == 0 { continue }
                if !self.branch(mut r, label, outer) { break }
            } else if op == 0x0E {
                let count = wr_leb_u32(mut r)
                let pick = math.min(u32_trunc(self.pop()), count)
                var i = 0
                while i < pick && r.pos < end { let _ = wr_leb_u32(mut r); i += 1 }
                let label = wr_leb_u32(mut r)
                if !self.branch(mut r, label, outer) { break }
            } else if op == 0x0F { break }
            else if op == 0x10 { self.run(wr_leb_u32(mut r), depth + 1) }
            else if op == 0x11 {
                let f = self.table_entry(mut r)
                if f >= 0 { self.run(f, depth + 1) }
            } else if op == 0x12 { return wr_leb_u32(mut r) }
            else if op == 0x13 { return self.table_entry(mut r) }
            else if op == 0x1A { let _ = self.pop_v() }
            else if op == 0x1B {
                let pick = self.pop()
                let b = self.pop_v()
                let a = self.pop_v()
                self.push_v(if pick != 0 { a } else { b })
            } else if op == 0x43 && r.pos + 4 <= end { self.push(i32_trunc(r.buf.read_u32_le(r.pos))); r.pos += 4 }
            else if op == 0x44 && r.pos + 8 <= end { self.push(r.buf.read_u64_le(r.pos)); r.pos += 8 }
            else if op == 0x3F { let _ = wr_u8(mut r); self.push(self.mem_pages) }
            else if op == 0x40 { let _ = wr_u8(mut r); self.grow() }
            else if op == 0xFC { self.bulk(mut r) }
            else if op == 0xFD { self.vector(mut r) }
            else if op == 0x00 { self.trap("unreachable") }
            else if op != 0x01 { self.trap("unsupported_opcode_" + str.from_i64(op)) }
        }
        -1
    }

    fn grow(mut self) {
        let delta = u32_trunc(self.pop())
        if self.mem_pages + delta > self.mem_max_pages { self.push(-1); return }
        self.push(self.mem_pages)
        self.mem_pages += delta
        self.mem.push_bytes(Bytes.zeroed(delta * WASM_PAGE_SIZE))
    }

    // Loads and stores. Every access is checked against the bounds of the memory.
    fn access(mut self, mut r: WasmReader, op: i64) {
        let _align = wr_leb_u32(mut r)
        let off = wr_leb_u32(mut r)
        let size = match op {
            0x29 | 0x2B | 0x37 | 0x39 => 8,
            0x28 | 0x2A | 0x34 | 0x35 | 0x36 | 0x38 | 0x3E => 4,
            0x2E | 0x2F | 0x32 | 0x33 | 0x3B | 0x3D => 2,
            _ => 1,
        }
        if op >= 0x36 {
            let v = self.pop()
            let at = self.address(self.pop(), off, size)
            if at < 0 { return }
            if size == 8 { self.mem.write_u64_le(at, v) }
            else if size == 4 { self.mem.write_u32_le(at, v & 0xFFFFFFFF) }
            else if size == 2 { self.mem.write_u16_le(at, v & 0xFFFF) }
            else { self.mem[at] = v & 255 }
            return
        }
        let at = self.address(self.pop(), off, size)
        if at < 0 { return }
        if size == 8 { self.push(self.mem.read_u64_le(at)); return }
        let v = if size == 4 { self.mem.read_u32_le(at) } else if size == 2 { self.mem.read_u16_le(at) } else { self.mem[at] }
        let unsigned = op == 0x2D || op == 0x2F || op == 0x31 || op == 0x33 || op == 0x35
        self.push(if unsigned { v } else { sign_extend(v, 8 * size) })
    }

    // Instructions without immediates that only use the operand stack.
    fn numeric(mut self, op: i64) {
        if op == 0x45 || op == 0x50 { self.push(flag(self.pop() == 0)) }
        else if op <= 0x66 {
            let b = self.pop()
            let a = self.pop()
            self.push(flag(
                if op < 0x50 { int_compare(op - 0x46, a, b) }
                else if op < 0x5B { int_compare(op - 0x51, a, b) }
                else if op < 0x61 { float_compare(op - 0x5B, to_float(a, true), to_float(b, true)) }
                else { float_compare(op - 0x61, to_float(a, false), to_float(b, false)) }
            ))
        } else if op <= 0x69 {
            let v = u32_trunc(self.pop())
            self.push(if op == 0x67 { bits.clz(v) - 32 } else if op == 0x68 { bits.ctz(v | 0x100000000) } else { bits.popcnt(v) })
        } else if op <= 0x78 { self.integer(op - 0x6A, 32) }
        else if op <= 0x7B {
            let v = self.pop()
            self.push(if op == 0x7B { bits.popcnt(v) } else if v == 0 { 64 } else if op == 0x79 { bits.clz(v) } else { bits.ctz(v) })
        } else if op <= 0x8A { self.integer(op - 0x7C, 64) }
        else if op <= 0xA6 {
            let single = op < 0x99
            let k = op - if single { 0x8B } else { 0x99 }
            let v = self.pop()
            self.push(if k < 7 { float_unary(k, v, single) } else { float_binary(k - 7, self.pop(), v, single) })
        } else { self.convert(op) }
    }

    // add sub mul div_s div_u rem_s rem_u and or xor shl shr_s shr_u rotl rotr
    fn integer(mut self, k: i64, width: i64) {
        let b = self.pop()
        let a = self.pop()
        if k >= 3 && k <= 6 {
            if b == 0 { self.trap("integer_divide_by_zero"); return }
            if b == -1 && (k == 3 || k == 5) {
                if k == 3 && a == if width == 32 { -2147483648 } else { I64_MIN } { self.trap("integer_overflow"); return }
                self.push(if k == 3 { -a } else { 0 })
                return
            }
        }
        let ua = if width == 32 { u32_trunc(a) } else { a }
        let ub = if width == 32 { u32_trunc(b) } else { b }
        let n = b & (width - 1)
        let v = match k {
            0 => bits.add_wrap(a, b),
            1 => bits.sub_wrap(a, b),
            2 => bits.mul_wrap(a, b),
            3 => a / b,
            4 => bits.udiv(ua, ub),
            5 => a % b,
            6 => bits.urem(ua, ub),
            7 => a & b,
            8 => a | b,
            9 => a ^ b,
            10 => a << n,
            11 => a >> n,
            12 => bits.lshr(ua, n),
            13 => if width == 32 { (ua << n) | (ua >> (32 - n)) } else { bits.rotl(a, n) },
            _ => if width == 32 { (ua >> n) | (ua << (32 - n)) } else { bits.rotr(a, n) },
        }
        self.push(if width == 32 { i32_trunc(v) } else { v })
    }

    fn convert(mut self, op: i64) {
        let v = self.pop()
        if (op >= 0xA8 && op <= 0xAB) || (op >= 0xAE && op <= 0xB1) {
            let wide = op >= 0xAE
            let k = op - if wide { 0xAE } else { 0xA8 }
            let x = to_float(v, k < 2)
            let width = if wide { 64 } else { 32 }
            if !float_fits(x, width, (k & 1) == 0) {
                self.trap(if math.is_nan(x) { "invalid_conversion_to_integer" } else { "integer_overflow" })
                return
            }
            self.push(float_to_int(x, width, (k & 1) == 0))
            return
        }
        self.push(match op {
            0xA7 | 0xAC => i32_trunc(v),
            0xAD => u32_trunc(v),
            0xB2 | 0xB4 => from_float(int_to_float(v, true, true), true),
            0xB3 => from_float(u32_trunc(v) as f64, true),
            0xB5 => from_float(int_to_float(v, false, true), true),
            0xB6 => from_float(to_float(v, false), true),
            0xB7 | 0xB9 => from_float(int_to_float(v, true, false), false),
            0xB8 => from_float(u32_trunc(v) as f64, false),
            0xBA => from_float(int_to_float(v, false, false), false),
            0xBB => from_float(to_float(v, true), false),
            0xC0 | 0xC2 => sign_extend(v, 8),
            0xC1 | 0xC3 => sign_extend(v, 16),
            0xC4 => sign_extend(v, 32),
            _ => v, // reinterpretation
        })
    }

    // Saturating conversions, memory.copy and memory.fill
    fn bulk(mut self, mut r: WasmReader) {
        let op = wr_leb_u32(mut r)
        if op < 8 {
            let x = to_float(self.pop(), (op & 2) == 0)
            self.push(float_to_int(x, if op < 4 { 32 } else { 64 }, (op & 1) == 0))
            return
        }
        if op != 10 && op != 11 { self.trap("unsupported_opcode_252_" + str.from_i64(op)); return }
        let _memory = wr_u8(mut r)
        if op == 10 { let _from = wr_u8(mut r) }
        let n = u32_trunc(self.pop())
        let from = self.pop()
        let to = self.address(self.pop(), 0, n)
        if to < 0 { return }
        self.steps += n / 64
        if op == 11 {
            var i = 0
            let word = splat(8, from).lo
            while i + 8 <= n { self.mem.write_u64_le(to + i, word); i += 8 }
            while i < n { self.mem[to + i] = from & 255; i += 1 }
            return
        }
        let at = self.address(from, 0, n)
        if at >= 0 && n > 0 { self.mem.copy_from(to, self.mem.slice_copy(at, n), 0, n) }
    }

    fn vector(mut self, mut r: WasmReader) {
        let op = wr_leb_u32(mut r)
        if op <= 11 || op == 92 || op == 93 {
            let _align = wr_leb_u32(mut r)
            let off = wr_leb_u32(mut r)
            if op == 11 {
                let v = self.pop_v()
                let at = self.address(self.pop(), off, 16)
                if at >= 0 { self.mem.write_u64_le(at, v.lo); self.mem.write_u64_le(at + 8, v.hi) }
                return
            }
            let size = match op { 0 => 16, 7 => 1, 8 => 2, 9 | 92 => 4, _ => 8 }
            let at = self.address(self.pop(), off, size)
            if at < 0 { return }
            if op == 0 { self.push_v(V128 { lo: self.mem.read_u64_le(at), hi: self.mem.read_u64_le(at + 8) }); return }
            let v = if size == 8 { self.mem.read_u64_le(at) } else if size == 4 { self.mem.read_u32_le(at) }
                    else if size == 2 { self.mem.read_u16_le(at) } else { self.mem[at] }
            if op >= 92 { self.push(v) }
            else if op >= 7 { self.push_v(splat(8 * size, v)) }
            else {
                // Loads 8 bytes and doubles the width of each lane
                let width = 8 << ((op - 1) / 2)
                self.push_v(extend(V128 { lo: v, hi: 0 }, width, 0, (op & 1) == 1))
            }
            return
        }
        if op == 12 {
            if r.pos + 16 > r.end { self.trap("truncated_instruction"); return }
            self.push_v(V128 { lo: r.buf.read_u64_le(r.pos), hi: r.buf.read_u64_le(r.pos + 8) })
            r.pos += 16
            return
        }
        if op == 13 || op == 14 {
            if op == 13 && r.pos + 16 > r.end { self.trap("truncated_instruction"); return }
            let b = self.pop_v()
            let a = self.pop_v()
            var v = V128 { lo: 0, hi: 0 }
            for i in 0..16 {
                let from = if op == 13 { r.buf[r.pos + i] & 31 } else { lane_unsigned(b, 8, i) }
                let x = if from < 16 { lane(a, 8, from) } else if op == 13 { lane(b, 8, from - 16) } else { 0 }
                v = with_lane(v, 8, i, x)
            }
            if op == 13 { r.pos += 16 }
            self.push_v(v)
            return
        }
        if op >= 15 && op <= 20 {
            let x = self.pop()
            self.push_v(splat(match op { 15 => 8, 16 => 16, 17 | 19 => 32, _ => 64 }, x))
            return
        }
        if op >= 21 && op <= 34 {
            let width = match op { 21 | 22 | 23 => 8, 24 | 25 | 26 => 16, 27 | 28 | 31 | 32 => 32, _ => 64 }
            let i = wr_u8(mut r) % (128 / width)
            if op == 23 || op == 26 || (op >= 28 && (op & 1) == 0) {
                let x = self.pop()
                self.push_v(with_lane(self.pop_v(), width, i, x))
            } else {
                let v = self.pop_v()
                self.push(if op == 22 || op == 25 { lane_unsigned(v, width, i) } else { lane(v, width, i) })
            }
            return
        }
        self.vector_numeric(op)
    }

    fn vector_numeric(mut self, op: i64) {
        let binary = vector_binary(op)
        if binary >= 0 {
            let width = binary & 127
            let b = self.pop_v()
            let a = self.pop_v()
            var v = V128 { lo: 0, hi: 0 }
            for i in 0..128 / width { v = with_lane(v, width, i, lane_binary(binary / 128, width, lane(a, width, i), lane(b, width, i))) }
            self.push_v(v)
            return
        }
        if op >= 78 && op <= 81 {
            let b = self.pop_v()
            let a = self.pop_v()
            self.push_v(match op {
                78 => V128 { lo: a.lo & b.lo, hi: a.hi & b.hi },
                79 => V128 { lo: a.lo & ~b.lo, hi: a.hi & ~b.hi },
                80 => V128 { lo: a.lo | b.lo, hi: a.hi | b.hi },
                _ => V128 { lo: a.lo ^ b.lo, hi: a.hi ^ b.hi },
            })
            return
        }
        if op == 82 {
            let c = self.pop_v()
            let b = self.pop_v()
            let a = self.pop_v()
            self.push_v(V128 { lo: (a.lo & c.lo) | (b.lo & ~c.lo), hi: (a.hi & c.hi) | (b.hi & ~c.hi) })
            return
        }
        let shape = if op >= 96 && op < 224 { (op - 96) / 32 } else { -1 }
        let width = 8 << math.max(shape, 0)
        let k = op & 31
        if shape >= 0 && k >= 11 && k <= 13 {
            let n = self.pop() & (width - 1)
            let a = self.pop_v()
            var v = V128 { lo: 0, hi: 0 }
            for i in 0..128 / width {
                let x = if k == 11 { lane(a, width, i) << n } else if k == 12 { lane(a, width, i) >> n } else { bits.lshr(lane_unsigned(a, width, i), n) }
                v = with_lane(v, width, i, x)
            }
            self.push_v(v)
            return
        }
        if op == 186 || op == 101 || op == 102 || op == 133 || op == 134 {
            let b = self.pop_v()
            let a = self.pop_v()
            self.push_v(if op == 186 { dot(a, b) } else { narrow(a, b, width, (k & 1) == 1) })
            return
        }
        let a = self.pop_v()
        if op == 77 { self.push_v(V128 { lo: ~a.lo, hi: ~a.hi }); return }
        if op == 83 { self.push(flag((a.lo | a.hi) != 0)); return }
        if shape >= 0 && (k == 3 || k == 4) {
            var all = 1
            var mask = 0
            for i in 0..128 / width {
                let x = lane(a, width, i)
                if x == 0 { all = 0 }
                if x < 0 { mask |= 1 << i }
            }
            self.push(if k == 3 { all } else { mask })
            return
        }
        if shape >= 1 && k >= 7 && k <= 10 {
            self.push_v(extend(a, width / 2, if (k & 1) == 1 { 0 } else { 64 / (width / 2) }, k < 9))
            return
        }
        let rounding = vector_round(op)
        var v = V128 { lo: 0, hi: 0 }
        if rounding >= 0 || (op >= 224 && op <= 247) {
            let w = if rounding >= 0 { rounding & 127 } else if op < 236 { 32 } else { 64 }
            let f = if rounding >= 0 { 2 + rounding / 128 } else if op < 236 { op - 224 } else { op - 236 }
            if f == 2 && rounding < 0 || f > 5 { self.trap("unsupported_opcode_253_" + str.from_i64(op)); return }
            for i in 0..128 / w { v = with_lane(v, w, i, float_unary(if rounding < 0 && f == 3 { 6 } else { f }, lane(a, w, i), w == 32)) }
        } else if shape >= 0 && (k <= 1 || op == 98) {
            for i in 0..128 / width {
                let x = lane(a, width, i)
                v = with_lane(v, width, i, if k == 2 { bits.popcnt(x & 255) } else if k == 1 || x < 0 { bits.sub_wrap(0, x) } else { x })
            }
        } else if op >= 248 && op <= 255 || op == 94 || op == 95 {
            for i in 0..if op < 252 && op >= 248 { 4 } else { 2 } {
                let x = lane(a, 32, i)
                let d = lane(a, 64, i & 1)
                match op {
                    94 => { v = with_lane(v, 32, i, from_float(to_float(d, false), true)) },
                    95 => { v = with_lane(v, 64, i, from_float(to_float(x, true), false)) },
                    248 | 249 => { v = with_lane(v, 32, i, float_to_int(to_float(x, true), 32, op == 248)) },
                    250 => { v = with_lane(v, 32, i, from_float(x as f64, true)) },
                    251 => { v = with_lane(v, 32, i, from_float(u32_trunc(x) as f64, true)) },
                    252 | 253 => { v = with_lane(v, 32, i, float_to_int(to_float(d, false), 32, op == 252)) },
                    _ => { v = with_lane(v, 64, i, from_float(if op == 254 { x as f64 } else { u32_trunc(x) as f64 }, false)) },
                }
            }
        } else {
            self.trap("unsupported_opcode_253_" + str.from_i64(op))
            return
        }
        self.push_v(v)
    }
}

// Doubles the width of the lanes from `first` on.
fn extend(a: V128, width: i64, first: i64, signed: bool) -> V128 {
    var v = V128 { lo: 0, hi: 0 }
    for i in 0..64 / width {
        v = with_lane(v, 2 * width, i, if signed { lane(a, width, first + i) } else { lane_unsigned(a, width, first + i) })
    }
    v
}

// Halves the width of the lanes of `a` and then `b` to `width`, with saturation.
fn narrow(a: V128, b: V128, width: i64, signed: bool) -> V128 {
    let n = 64 / width
    var v = V128 { lo: 0, hi: 0 }
    for i in 0..2 * n {
        let x = if i < n { lane(a, 2 * width, i) } else { lane(b, 2 * width, i - n) }
        v = with_lane(v, width, i, clamp_lane(x, width, signed))
    }
    v
}

// Adds neighboring products of 16-bit lanes.
fn dot(a: V128, b: V128) -> V128 {
    var v = V128 { lo: 0, hi: 0 }
    for i in 0..4 {
        v = with_lane(v, 32, i, lane(a, 16, 2 * i) * lane(b, 16, 2 * i) + lane(a, 16, 2 * i + 1) * lane(b, 16, 2 * i + 1))
    }
    v
}
