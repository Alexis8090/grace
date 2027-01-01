// AArch64 little-endian instruction buffer and PC-relative relocation records.
// Local labels are resolved after each function, linker relocations are byte
// offsets within code and are applied once segment addresses are known.

use compiler.mir.*
use std.str

pub const A64_REL_CALL: i64 = 1
pub const A64_REL_FN: i64 = 2
pub const A64_REL_RO: i64 = 3
pub const A64_REL_GLOB: i64 = 4
pub const A64_REL_EXT: i64 = 5
// Linker-provided externals for traps even in modules without a runtime.
pub const A64_PE_EXIT: i64 = -1
pub const A64_IOS_EXIT: i64 = -2
pub const A64_IOS_WRITE: i64 = -3

pub struct Arm64Asm {
    pub code: Bytes,
    pub fn_offs: Vec[i64],
    pub rel_pos: Vec[i64],
    pub rel_kind: Vec[i64],
    pub rel_sym: Vec[i64],
    pub rel_addend: Vec[i64],
    pub error: str,
    pub dynamic_tls: bool, // executable TLS slot above the Linux libc TCB
    pub windows: bool,
    pub darwin: bool,
    pub ios: bool,
    pub android: bool,
    pub darwin_tls_fn: i64,
    pub entry_fn: i64,
    labels: Vec[i64],
    sites: Vec[i64],
    targets: Vec[i64],
}

fn take_code(take v: Bytes) -> Bytes { v }
fn take_vector(take v: Vec[i64]) -> Vec[i64] { v }

impl Arm64Asm {
    pub fn __drop(mut self) {
        let _code = take_code(take self.code)
        let _fn = take_vector(take self.fn_offs)
        let _p = take_vector(take self.rel_pos)
        let _k = take_vector(take self.rel_kind)
        let _s = take_vector(take self.rel_sym)
        let _a = take_vector(take self.rel_addend)
        let _l = take_vector(take self.labels)
        let _b = take_vector(take self.sites)
        let _t = take_vector(take self.targets)
    }
}

pub fn arm64_new() -> Arm64Asm {
    Arm64Asm {
        code: Bytes.with_capacity(4096),
        fn_offs: Vec[i64].with_capacity(64),
        rel_pos: Vec[i64].with_capacity(128),
        rel_kind: Vec[i64].with_capacity(128),
        rel_sym: Vec[i64].with_capacity(128),
        rel_addend: Vec[i64].with_capacity(128),
        error: "",
        dynamic_tls: false,
        windows: false,
        darwin: false,
        ios: false,
        android: false,
        darwin_tls_fn: -1,
        entry_fn: -1,
        labels: Vec[i64].with_capacity(64),
        sites: Vec[i64].with_capacity(64),
        targets: Vec[i64].with_capacity(64),
    }
}

@inline
pub fn a64_emit(mut a: Arm64Asm, word: i64) {
    a.code.push_u32_le(word)
}

@inline
pub fn a64_rr(mut a: Arm64Asm, op: i64, rd: i64, rn: i64) {
    a64_emit(mut a, op | (rn << 5) | rd)
}

@inline
pub fn a64_rrr(mut a: Arm64Asm, op: i64, rd: i64, rn: i64, rm: i64) {
    a64_emit(mut a, op | (rm << 16) | (rn << 5) | rd)
}

// Register 31 means XZR for this operation. Use a64_addr for SP.
pub fn a64_mov(mut a: Arm64Asm, rd: i64, rn: i64) {
    if rd != rn { a64_rrr(mut a, 0xAA000000, rd, 31, rn) }
}

pub fn a64_vmov(mut a: Arm64Asm, rd: i64, rn: i64) {
    if rd != rn { a64_rrr(mut a, 0x4EA01C00, rd, rn, rn) }
}

// Returns the N:immr:imms fields of a repeating bitmask immediate or -1.
// The element is a rotation of one nonempty run of ones and a run of zeros.
pub fn a64_logical_imm(x: i64) -> i64 {
    if x == 0 || x == -1 { return -1 }
    var bits = 64
    while bits > 2 {
        let half = bits >> 1
        let mask = (1 << half) - 1
        if (x & mask) != ((x >> half) & mask) { break }
        bits = half
    }
    var prev = (x >> (bits - 1)) & 1
    var start = -1
    var len = 0
    var i = 0
    while i < bits {
        let cur = (x >> i) & 1
        if cur != 0 {
            if prev == 0 {
                if start >= 0 { return -1 }
                start = i
            }
            len += 1
        }
        prev = cur
        i += 1
    }
    if start < 0 { return -1 }
    let n = if bits == 64 { 1 << 22 } else { 0 }
    let r = (bits - start) & (bits - 1)
    let s = ((-2 * bits) | (len - 1)) & 63
    n | (r << 16) | (s << 10)
}

pub fn a64_cmp_imm_fits(imm: i64) -> bool {
    if imm <= -16777216 || imm >= 16777216 { return false }
    let mag = if imm < 0 { -imm } else { imm }
    mag < 4096 || (mag & 4095) == 0
}

pub fn a64_imm_cost(value: i64) -> i64 {
    if value >= 0 && value <= 65535 { return 1 }
    if value < 0 && value >= -65536 { return 1 }
    if (value >> 16) == 65535 { return 1 }
    var zeros = 0
    var ones = 0
    var i = 0
    while i < 64 {
        let w = (value >> i) & 65535
        if w == 0 { zeros += 1 }
        if w == 65535 { ones += 1 }
        i += 16
    }
    let best = if ones > zeros { 4 - ones } else { 4 - zeros }
    if best <= 1 { return 1 }
    if a64_logical_imm(value) >= 0 { return 1 }
    best
}

// Choose MOVZ, MOVN, or single-instruction ORR bitmask immediate. The 32-bit
// MOVN variant zeroes the upper half and handles common 0xffffxxxx masks in one op.
pub fn a64_mov_imm(mut a: Arm64Asm, rd: i64, value: i64) {
    if value >= 0 && value <= 65535 {
        a64_emit(mut a, 0xD2800000 | (value << 5) | rd)
        return
    }
    if value < 0 && value >= -65536 {
        a64_emit(mut a, 0x92800000 | ((~value) << 5) | rd)
        return
    }
    if (value >> 16) == 65535 {
        a64_emit(mut a, 0x12800000 | (((~value) & 65535) << 5) | rd)
        return
    }
    var zeros = 0
    var ones = 0
    var i = 0
    while i < 64 {
        let w = (value >> i) & 65535
        if w == 0 { zeros += 1 }
        if w == 65535 { ones += 1 }
        i += 16
    }
    let best = if ones > zeros { 4 - ones } else { 4 - zeros }
    if best > 1 {
        let enc = a64_logical_imm(value)
        if enc >= 0 {
            a64_rr(mut a, 0xB2000000 | enc, rd, 31)
            return
        }
    }
    let skip = if ones > zeros { 65535 } else { 0 }
    var op = if ones > zeros { 0x92800000 } else { 0xD2800000 }
    i = 0
    while i < 64 {
        let w = (value >> i) & 65535
        if w != skip {
            let part = if op == 0x92800000 { w ^ 65535 } else { w }
            a64_emit(mut a, op | (i << 17) | (part << 5) | rd)
            op = 0xF2800000
        }
        i += 16
    }
}

pub fn a64_tbz_word(nz: bool, rt: i64, bit: i64) -> i64 {
    let b5 = (bit >> 5) & 1
    let b40 = bit & 31
    (b5 << 31) | (if nz { 0x37000000 } else { 0x36000000 }) | (b40 << 19) | rt
}

pub fn a64_neon_movi_fits(size: i64, imm: i64) -> bool {
    if size == 0 { return true }
    if size == 2 {
        let u = imm & 0xFFFFFFFF
        return u == 0 || u == 0xFFFFFFFF ||
               (u & 0xFFFFFF00) == 0 || (u & 0xFFFF00FF) == 0 ||
               (u & 0xFF00FFFF) == 0 || (u & 0x00FFFFFF) == 0
    }
    imm == 0 || imm == -1
}

pub fn a64_neon_movi(mut a: Arm64Asm, size: i64, rd: i64, imm: i64) -> bool {
    if size == 0 {
        let val = imm & 255
        a64_emit(mut a, 0x4F00E400 | (((val >> 5) & 7) << 16) | ((val & 31) << 5) | rd)
        return true
    }
    if size == 2 {
        let u = imm & 0xFFFFFFFF
        if u == 0 { a64_emit(mut a, 0x4F00E400 | rd); return true }
        if u == 0xFFFFFFFF { a64_emit(mut a, 0x4F07E7E0 | rd); return true }
        var cmode = -1
        var val = 0
        if (u & 0xFFFFFF00) == 0 { cmode = 0; val = u }
        else if (u & 0xFFFF00FF) == 0 { cmode = 2; val = (u >> 8) & 255 }
        else if (u & 0xFF00FFFF) == 0 { cmode = 4; val = (u >> 16) & 255 }
        else if (u & 0x00FFFFFF) == 0 { cmode = 6; val = (u >> 24) & 255 }
        if cmode < 0 { return false }
        a64_emit(mut a, 0x4F000400 | (cmode << 12) | (((val >> 5) & 7) << 16) | ((val & 31) << 5) | rd)
        return true
    }
    if imm == 0 { a64_emit(mut a, 0x4F00E400 | rd); return true }
    if imm == -1 { a64_emit(mut a, 0x4F07E7E0 | rd); return true }
    false
}

pub fn a64_neon_shl_imm(mut a: Arm64Asm, size: i64, rd: i64, rn: i64, k: i64) {
    let bits = 8 << size
    let shift = k & (bits - 1)
    if shift == 0 { a64_vmov(mut a, rd, rn); return }
    a64_rr(mut a, 0x4F005400 | ((bits + shift) << 16), rd, rn)
}

pub fn a64_neon_shr_imm(mut a: Arm64Asm, size: i64, signed: bool, rd: i64, rn: i64, k: i64) {
    let bits = 8 << size
    let shift = k & (bits - 1)
    if shift == 0 { a64_vmov(mut a, rd, rn); return }
    let base = if signed { 0x4F000400 } else { 0x6F000400 }
    a64_rr(mut a, base | ((2 * bits - shift) << 16), rd, rn)
}

// Base + displacement. x31 denotes SP, including for frame adjustment.
pub fn a64_addr(mut a: Arm64Asm, rd: i64, rn: i64, disp: i64) {
    if disp == 0 && rd == rn { return }
    if disp > -16777216 && disp < 16777216 {
        let op = if disp < 0 { 0xD1000000 } else { 0x91000000 }
        let mag = if disp < 0 { -disp } else { disp }
        let hi = mag >> 12
        let lo = mag & 4095
        if hi != 0 { a64_rr(mut a, op | 0x400000 | (hi << 10), rd, rn) }
        if lo != 0 || hi == 0 { a64_rr(mut a, op | (lo << 10), rd, if hi == 0 { rn } else { rd }) }
        return
    }
    let tmp = if rn == 17 { 16 } else { 17 }
    a64_mov_imm(mut a, tmp, disp)
    a64_rrr(mut a, 0x8B206000, rd, rn, tmp)
}

fn mem_opcode(store: bool, width: i64) -> i64 {
    var op = 0xF9000000
    if width == MW_U8 || width == MW_I8 { op = 0x39000000 }
    else if width == MW_U16 || width == MW_I16 { op = 0x79000000 }
    else if width == MW_U32 || width == MW_I32 { op = 0xB9000000 }
    else if width == MW_F32 { op = 0xBD000000 }
    else if width == MW_F64 { op = 0xFD000000 }
    else if width == MW_V128 { op = 0x3D800000 }
    if !store {
        if width == MW_I8 || width == MW_I16 || width == MW_I32 { op |= 0x800000 }
        else { op |= 0x400000 }
    }
    op
}

// Register offset, either unscaled bytes or scaled by the access width.
pub fn a64_mem_index(mut a: Arm64Asm, store: bool, width: i64, rt: i64, rn: i64, rm: i64, scaled: bool) {
    let op = (mem_opcode(store, width) & ~0x1000000) | 0x206800
    a64_rrr(mut a, if scaled { op | 0x1000 } else { op }, rt, rn, rm)
}

// Select scaled offset, signed unscaled offset, or explicit address formation.
// x17 is reserved by the selector for non-encodable displacements.
pub fn a64_mem(mut a: Arm64Asm, store: bool, width: i64, rt: i64, rn: i64, offset: i64) {
    if width == MW_V256 {
        if offset >= -1024 && offset < 1024 && (offset & 15) == 0 {
            let op = if store { 0xAD000000 } else { 0xAD400000 }
            a64_rr(mut a, op | ((offset & 2032) << 11) | ((rt + 1) << 10), rt, rn)
        } else {
            a64_mem(mut a, store, MW_V128, rt, rn, offset)
            a64_mem(mut a, store, MW_V128, rt + 1, rn, offset + 16)
        }
        return
    }
    let op = mem_opcode(store, width)
    let lg = if width == MW_V128 { 4 } else { op >> 30 }
    if offset >= 0 && (offset >> lg) < 4096 && (offset & ((1 << lg) - 1)) == 0 {
        a64_rr(mut a, op | ((offset >> lg) << 10), rt, rn)
    } else if offset >= -256 && offset < 256 {
        a64_rr(mut a, (op & ~0x1000000) | ((offset & 511) << 12), rt, rn)
    } else {
        a64_addr(mut a, 17, rn, offset)
        a64_rr(mut a, op, rt, 17)
    }
}

pub fn a64_label(mut a: Arm64Asm) -> i64 {
    let n = a.labels.len()
    a.labels.push(-1)
    n
}

pub fn a64_bind(mut a: Arm64Asm, label: i64) {
    if label < 0 || label >= a.labels.len() || a.labels[label] >= 0 {
        a.error = "invalid or duplicate AArch64 label"
        return
    }
    a.labels[label] = a.code.len()
}

// word is an unpatched B, BL, B.cond, CBZ, CBNZ, TBZ or TBNZ.
pub fn a64_branch(mut a: Arm64Asm, word: i64, label: i64) {
    a.sites.push(a.code.len())
    a.targets.push(label)
    a64_emit(mut a, word)
}

pub fn a64_fix_labels(mut a: Arm64Asm) -> bool {
    var i = 0
    while i < a.sites.len() {
        let label = a.targets[i]
        if label < 0 || label >= a.labels.len() || a.labels[label] < 0 {
            a.error = "unbound AArch64 label"
            return false
        }
        let pos = a.sites[i]
        let imm = (a.labels[label] - pos) >> 2
        let word = a.code.read_u32_le(pos)
        if (word & 0x7C000000) == 0x14000000 {
            if imm < -33554432 || imm >= 33554432 {
                a.error = "AArch64 branch exceeds 128 MiB"
                return false
            }
            a.code.write_u32_le(pos, word | (imm & 0x3FFFFFF))
        } else if (word & 0x7E000000) == 0x36000000 {
            if imm < -8192 || imm >= 8192 {
                a.error = "AArch64 test-bit branch exceeds 32 KiB"
                return false
            }
            a.code.write_u32_le(pos, word | ((imm & 0x3FFF) << 5))
        } else {
            if imm < -262144 || imm >= 262144 {
                a.error = "AArch64 conditional branch exceeds 1 MiB"
                return false
            }
            a.code.write_u32_le(pos, word | ((imm & 0x7FFFF) << 5))
        }
        i += 1
    }
    a.labels.clear()
    a.sites.clear()
    a.targets.clear()
    str.len(a.error) == 0
}

pub fn a64_reloc(mut a: Arm64Asm, kind: i64, sym: i64, addend: i64) {
    a.rel_pos.push(a.code.len())
    a.rel_kind.push(kind)
    a.rel_sym.push(sym)
    a.rel_addend.push(addend)
}

pub fn a64_symbol(mut a: Arm64Asm, rd: i64, kind: i64, sym: i64, addend: i64) {
    a64_reloc(mut a, kind, sym, addend)
    a64_emit(mut a, 0x90000000 | rd)
    a64_rr(mut a, 0x91000000, rd, rd)
}

pub fn a64_call(mut a: Arm64Asm, sym: i64, external: bool, tail: bool) {
    a64_reloc(mut a, if external { A64_REL_EXT } else { A64_REL_CALL }, sym, 0)
    a64_emit(mut a, if tail { 0x14000000 } else { 0x94000000 })
}

// target includes the relocation's byte addend. Validate range and opcode
// before touching either instruction in an address-materialization pair.
pub fn a64_patch_reloc(mut code: Bytes, pos: i64, kind: i64, pc: i64, target: i64) -> bool {
    if pos < 0 || pos > code.len() - 4 || (pc & 3) != 0 { return false }
    let word = code.read_u32_le(pos)
    if kind == A64_REL_CALL || kind == A64_REL_EXT {
        if (word & 0x7C000000) != 0x14000000 || (target & 3) != 0 { return false }
        let delta = target - pc
        if delta < -134217728 || delta >= 134217728 { return false }
        code.write_u32_le(pos, (word & 0xFC000000) | ((delta >> 2) & 0x3FFFFFF))
        return true
    }
    if kind < A64_REL_FN || kind > A64_REL_GLOB || pos > code.len() - 8 { return false }
    if (word & 0x9F000000) != 0x90000000 { return false }
    let add = code.read_u32_le(pos + 4)
    if (add & 0xFFC00000) != 0x91000000 || ((add >> 5) & 31) != (word & 31) { return false }
    let pages = (target >> 12) - (pc >> 12)
    if pages < -1048576 || pages >= 1048576 { return false }
    let adr = (word & 0x9F00001F) | ((pages & 3) << 29) | (((pages >> 2) & 0x7FFFF) << 5)
    code.write_u32_le(pos, adr)
    code.write_u32_le(pos + 4, (add & 0xFFC003FF) | ((target & 4095) << 10))
    true
}

pub fn a64_exit(mut a: Arm64Asm, status: i64) {
    a64_mov_imm(mut a, 0, status)
    if a.windows {
        a64_call(mut a, A64_PE_EXIT, true, false)
    } else if a.ios {
        a64_call(mut a, A64_IOS_EXIT, true, false)
    } else if a.darwin {
        a64_mov_imm(mut a, 16, 1)
        a64_emit(mut a, 0xD4001001) // svc #0x80
    } else {
        a64_mov_imm(mut a, 8, 94)   // exit_group
        a64_emit(mut a, 0xD4000001)
    }
    a64_emit(mut a, 0xD4200000)
}
