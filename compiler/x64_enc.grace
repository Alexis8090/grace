// compiler/x64_enc.grace — Complete, Spec-Accurate x86_64 Machine-Code Encoder.
//
// Zero external assemblers (`as`/`clang`/`llvm`): encodes x86_64 GPR (64/32/16/8),
// SIB & RIP-relative addressing, ALU/shift/bit/CRC32/atomics, scalar SSE2/SSE4.1/FMA3,
// VEX 128-bit & 256-bit AVX2/FMA3/F16C SIMD, and AES-NI/PCLMULQDQ/SHA-NI directly
// into a flat `Bytes` buffer with intra-function label patching and linker relocations.

// ---------------------------------------------------------------------------
// Register Constants
// ---------------------------------------------------------------------------

// General-Purpose Registers (64-bit)
pub const RAX: i64 = 0
pub const RCX: i64 = 1
pub const RDX: i64 = 2
pub const RBX: i64 = 3
pub const RSP: i64 = 4
pub const RBP: i64 = 5
pub const RSI: i64 = 6
pub const RDI: i64 = 7
pub const R8:  i64 = 8
pub const R9:  i64 = 9
pub const R10: i64 = 10
pub const R11: i64 = 11
pub const R12: i64 = 12
pub const R13: i64 = 13
pub const R14: i64 = 14
pub const R15: i64 = 15

// XMM (128-bit) Registers
pub const XMM0:  i64 = 0
pub const XMM1:  i64 = 1
pub const XMM2:  i64 = 2
pub const XMM3:  i64 = 3
pub const XMM4:  i64 = 4
pub const XMM5:  i64 = 5
pub const XMM6:  i64 = 6
pub const XMM7:  i64 = 7
pub const XMM8:  i64 = 8
pub const XMM9:  i64 = 9
pub const XMM10: i64 = 10
pub const XMM11: i64 = 11
pub const XMM12: i64 = 12
pub const XMM13: i64 = 13
pub const XMM14: i64 = 14
pub const XMM15: i64 = 15

// YMM (256-bit) Registers
pub const YMM0:  i64 = 0
pub const YMM1:  i64 = 1
pub const YMM2:  i64 = 2
pub const YMM3:  i64 = 3
pub const YMM4:  i64 = 4
pub const YMM5:  i64 = 5
pub const YMM6:  i64 = 6
pub const YMM7:  i64 = 7
pub const YMM8:  i64 = 8
pub const YMM9:  i64 = 9
pub const YMM10: i64 = 10
pub const YMM11: i64 = 11
pub const YMM12: i64 = 12
pub const YMM13: i64 = 13
pub const YMM14: i64 = 14
pub const YMM15: i64 = 15

// Condition Codes (matching x86_64 opcode low nibble)
pub const XCC_O:  i64 = 0
pub const XCC_NO: i64 = 1
pub const XCC_B:  i64 = 2
pub const XCC_C:  i64 = 2
pub const XCC_AE: i64 = 3
pub const XCC_NC: i64 = 3
pub const XCC_E:  i64 = 4
pub const XCC_Z:  i64 = 4
pub const XCC_NE: i64 = 5
pub const XCC_NZ: i64 = 5
pub const XCC_BE: i64 = 6
pub const XCC_A:  i64 = 7
pub const XCC_S:  i64 = 8
pub const XCC_NS: i64 = 9
pub const XCC_P:  i64 = 10
pub const XCC_NP: i64 = 11
pub const XCC_L:  i64 = 12
pub const XCC_GE: i64 = 13
pub const XCC_LE: i64 = 14
pub const XCC_G:  i64 = 15

// SSE4.1 ROUNDSD / VCVTPS2PH Rounding Modes (bit 3 = suppress precision exception)
pub const ROUND_NEAREST: i64 = 8
pub const ROUND_FLOOR:   i64 = 9
pub const ROUND_CEIL:    i64 = 10
pub const ROUND_TRUNC:   i64 = 11

// AVX VCMPPS / VCMPPD Predicates
pub const VCMP_EQ_OQ:    i64 = 0
pub const VCMP_LT_OS:    i64 = 1
pub const VCMP_LE_OS:    i64 = 2
pub const VCMP_UNORD_Q:  i64 = 3
pub const VCMP_NEQ_UQ:   i64 = 4
pub const VCMP_NLT_US:   i64 = 5
pub const VCMP_NLE_US:   i64 = 6
pub const VCMP_ORD_Q:    i64 = 7
pub const VCMP_GE_OS:    i64 = 13
pub const VCMP_GT_OS:    i64 = 14

// Relocation Kinds
pub const REL_PC32_FN:   i64 = 1   // 32-bit PC-rel call/jmp/lea to fn_id
pub const REL_PC32_RO:   i64 = 2   // 32-bit RIP-rel to rodata id + addend
pub const REL_PC32_GLOB: i64 = 3   // 32-bit RIP-rel to mutable global id + addend
pub const REL_PC32_EXT:  i64 = 4   // 32-bit PC-rel call/jmp to PLT entry of ext_sym_id
pub const REL_ABS64_FN:  i64 = 5   // 64-bit absolute vaddr of fn_id + addend
pub const REL_ABS64_RO:  i64 = 6   // 64-bit absolute vaddr of rodata id + addend

// ---------------------------------------------------------------------------
// Assembler State & Lifecycle Helpers
// ---------------------------------------------------------------------------

pub struct X64Asm {
    pub windows: bool,
    pub darwin: bool,
    pub darwin_tls_fn: i64,
    pub error: str,
    pub code: Bytes,
    pub lbl_pos: Vec[i64],
    pub fix_pos: Vec[i64],
    pub fix_lbl: Vec[i64],
    pub fix_is_rel8: Vec[i64],
    pub rel_pos: Vec[i64],
    pub rel_kind: Vec[i64],
    pub rel_sym: Vec[i64],
    pub rel_addend: Vec[i64],
    pub fn_offs: Vec[i64],
}

fn x64_take_bytes(take b: Bytes) -> Bytes { b }
pub fn x64_take_vec(take v: Vec[i64]) -> Vec[i64] { v }

impl X64Asm {
    pub fn __drop(mut self) {
        let _code = x64_take_bytes(take self.code)
        let _lbl_pos = x64_take_vec(take self.lbl_pos)
        let _fix_pos = x64_take_vec(take self.fix_pos)
        let _fix_lbl = x64_take_vec(take self.fix_lbl)
        let _fix_is_rel8 = x64_take_vec(take self.fix_is_rel8)
        let _rel_pos = x64_take_vec(take self.rel_pos)
        let _rel_kind = x64_take_vec(take self.rel_kind)
        let _rel_sym = x64_take_vec(take self.rel_sym)
        let _rel_addend = x64_take_vec(take self.rel_addend)
        let _fn_offs = x64_take_vec(take self.fn_offs)
    }
}

pub fn x64_new() -> X64Asm {
    X64Asm {
        windows: false,
        darwin: false,
        darwin_tls_fn: -1,
        error: "",
        code: Bytes.with_capacity(4096),
        lbl_pos: Vec.with_capacity(64),
        fix_pos: Vec.with_capacity(64),
        fix_lbl: Vec.with_capacity(64),
        fix_is_rel8: Vec.with_capacity(64),
        rel_pos: Vec.with_capacity(64),
        rel_kind: Vec.with_capacity(64),
        rel_sym: Vec.with_capacity(64),
        rel_addend: Vec.with_capacity(64),
        fn_offs: Vec.with_capacity(32),
    }
}

pub fn x64_pos(a: X64Asm) -> i64 {
    a.code.len()
}

pub fn x64_mark_fn(mut a: X64Asm, fid: i64) {
    while a.fn_offs.len() <= fid {
        a.fn_offs.push(-1)
    }
    a.fn_offs[fid] = a.code.len()
}

pub fn x64_new_label(mut a: X64Asm) -> i64 {
    let id = a.lbl_pos.len()
    a.lbl_pos.push(-1)
    id
}

pub fn x64_bind_label(mut a: X64Asm, lbl: i64) {
    while a.lbl_pos.len() <= lbl {
        a.lbl_pos.push(-1)
    }
    a.lbl_pos[lbl] = a.code.len()
}

pub fn x64_add_reloc(mut a: X64Asm, pos: i64, kind: i64, sym: i64, addend: i64) {
    a.rel_pos.push(pos)
    a.rel_kind.push(kind)
    a.rel_sym.push(sym)
    a.rel_addend.push(addend)
}

fn patch_u32_le(mut buf: Bytes, pos: i64, val: i64) {
    buf[pos]     = val & 0xFF
    buf[pos + 1] = (val >> 8) & 0xFF
    buf[pos + 2] = (val >> 16) & 0xFF
    buf[pos + 3] = (val >> 24) & 0xFF
}

pub fn x64_patch_labels(mut a: X64Asm) {
    let n = a.fix_pos.len()
    // Leave invalid fixups pending so the linker refuses to publish an
    // executable containing an unbound or truncated jump target.
    if a.fix_lbl.len() != n || a.fix_is_rel8.len() != n { return }
    var i: i64 = 0
    while i < n {
        let pos = a.fix_pos[i]
        let lbl = a.fix_lbl[i]
        if lbl < 0 || lbl >= a.lbl_pos.len() || pos < 0 { return }
        let target = a.lbl_pos[lbl]
        if target < 0 || target > a.code.len() { return }
        let kind = a.fix_is_rel8[i]
        if kind == 1 {
            let rel = target - (pos + 1)
            if pos >= a.code.len() || rel < -128 || rel > 127 { return }
            a.code[pos] = rel & 0xFF
        } else if kind == 0 {
            let rel = target - (pos + 4)
            if pos > a.code.len() - 4 || rel < -2147483648 || rel > 2147483647 { return }
            patch_u32_le(mut a.code, pos, rel)
        } else if kind < 0 {
            let base_lbl = -kind - 1
            if base_lbl < 0 || base_lbl >= a.lbl_pos.len() { return }
            let base_pos = a.lbl_pos[base_lbl]
            if base_pos < 0 || base_pos > a.code.len() { return }
            let rel = target - base_pos
            if pos > a.code.len() - 4 || rel < -2147483648 || rel > 2147483647 { return }
            patch_u32_le(mut a.code, pos, rel)
        } else {
            return
        }
        i += 1
    }
    a.lbl_pos.clear()
    a.fix_pos.clear()
    a.fix_lbl.clear()
    a.fix_is_rel8.clear()
}

fn emit_nop_seq(mut a: X64Asm, n: i64) {
    if n == 1 {
        a.code.push(0x90)
    } else if n == 2 {
        a.code.push(0x66); a.code.push(0x90)
    } else if n == 3 {
        a.code.push(0x0F); a.code.push(0x1F); a.code.push(0x00)
    } else if n == 4 {
        a.code.push(0x0F); a.code.push(0x1F); a.code.push(0x40); a.code.push(0x00)
    } else if n == 5 {
        a.code.push(0x0F); a.code.push(0x1F); a.code.push(0x44); a.code.push(0x00); a.code.push(0x00)
    } else if n == 6 {
        a.code.push(0x66); a.code.push(0x0F); a.code.push(0x1F); a.code.push(0x44); a.code.push(0x00); a.code.push(0x00)
    } else if n == 7 {
        a.code.push(0x0F); a.code.push(0x1F); a.code.push(0x80)
        a.code.push(0x00); a.code.push(0x00); a.code.push(0x00); a.code.push(0x00)
    } else if n == 8 {
        a.code.push(0x0F); a.code.push(0x1F); a.code.push(0x84); a.code.push(0x00)
        a.code.push(0x00); a.code.push(0x00); a.code.push(0x00); a.code.push(0x00)
    } else if n >= 9 {
        a.code.push(0x66); a.code.push(0x0F); a.code.push(0x1F); a.code.push(0x84); a.code.push(0x00)
        a.code.push(0x00); a.code.push(0x00); a.code.push(0x00); a.code.push(0x00)
    }
}

pub fn x64_align(mut a: X64Asm, align: i64) {
    if align <= 1 { return }
    let rem = a.code.len() % align
    if rem == 0 { return }
    var pad = align - rem
    while pad >= 9 {
        emit_nop_seq(mut a, 9)
        pad -= 9
    }
    if pad > 0 {
        emit_nop_seq(mut a, pad)
    }
}

// ---------------------------------------------------------------------------
// Internal Byte / REX / ModRM / SIB / VEX Encoding Primitives
// ---------------------------------------------------------------------------

fn emit_u8(mut a: X64Asm, v: i64) {
    a.code.push(v & 0xFF)
}

fn emit_u32(mut a: X64Asm, v: i64) {
    a.code.push_u32_le(v)
}

fn emit_u64(mut a: X64Asm, v: i64) {
    a.code.push_u64_le(v)
}

fn emit_rex(mut a: X64Asm, w: i64, r_reg: i64, x_reg: i64, b_reg: i64) {
    let rb = (r_reg >> 3) & 1
    let xb = (x_reg >> 3) & 1
    let bb = (b_reg >> 3) & 1
    a.code.push(0x40 | ((w & 1) << 3) | (rb << 2) | (xb << 1) | bb)
}

fn emit_rex_opt(mut a: X64Asm, w: i64, r_reg: i64, x_reg: i64, b_reg: i64, force_rex: bool) {
    let rb = (r_reg >> 3) & 1
    let xb = (x_reg >> 3) & 1
    let bb = (b_reg >> 3) & 1
    if w != 0 || rb != 0 || xb != 0 || bb != 0 || force_rex {
        a.code.push(0x40 | ((w & 1) << 3) | (rb << 2) | (xb << 1) | bb)
    }
}

fn emit_modrm_rr(mut a: X64Asm, reg: i64, rm: i64) {
    a.code.push(0xC0 | ((reg & 7) << 3) | (rm & 7))
}

// Encodes [base + disp] with exact handling of:
//   - RBP / R13 (base & 7 == 5) with disp == 0 -> mod=1, disp8=0
//   - RSP / R12 (base & 7 == 4) -> SIB byte 0x24 (scale=0, idx=4/none, base=4)
fn emit_modrm_mem(mut a: X64Asm, reg: i64, base: i64, disp: i64) {
    let reg_low = reg & 7
    let base_low = base & 7
    var m: i64 = 0
    if disp == 0 && base_low != 5 {
        m = 0
    } else if disp >= -128 && disp <= 127 {
        m = 1
    } else {
        m = 2
    }
    a.code.push((m << 6) | (reg_low << 3) | base_low)
    if base_low == 4 {
        a.code.push(0x24)
    }
    if m == 1 {
        a.code.push(disp & 0xFF)
    } else if m == 2 {
        emit_u32(mut a, disp)
    }
}

fn scale_bits(scale: i64) -> i64 {
    if scale == 2 { return 1 }
    if scale == 4 { return 2 }
    if scale == 8 { return 3 }
    0
}

// Encodes [base + idx*scale + disp] with full SIB rules:
//   - idx < 0: falls back to [base + disp]
//   - base < 0: encodes [idx*scale + disp32] (mod=0, SIB.base=5)
//   - RBP / R13 (base & 7 == 5) with disp == 0 -> mod=1, disp8=0
//   - R12 (idx == 12) is valid as index (REX.X=1, idx_low=4)
fn emit_modrm_sib(mut a: X64Asm, reg: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    if idx < 0 {
        emit_modrm_mem(mut a, reg, base, disp)
        return
    }
    let reg_low = reg & 7
    let ss = scale_bits(scale)
    let idx_low = idx & 7
    if base < 0 {
        a.code.push((reg_low << 3) | 4)
        a.code.push((ss << 6) | (idx_low << 3) | 5)
        emit_u32(mut a, disp)
        return
    }
    let base_low = base & 7
    var m: i64 = 0
    if disp == 0 && base_low != 5 {
        m = 0
    } else if disp >= -128 && disp <= 127 {
        m = 1
    } else {
        m = 2
    }
    a.code.push((m << 6) | (reg_low << 3) | 4)
    a.code.push((ss << 6) | (idx_low << 3) | base_low)
    if m == 1 {
        a.code.push(disp & 0xFF)
    } else if m == 2 {
        emit_u32(mut a, disp)
    }
}

fn emit_rip_reloc(mut a: X64Asm, reg: i64, rel_kind: i64, sym: i64, addend: i64) {
    // mod=0, rm=5 -> [rip + disp32]
    a.code.push(((reg & 7) << 3) | 5)
    let pos = a.code.len()
    x64_add_reloc(mut a, pos, rel_kind, sym, addend)
    emit_u32(mut a, 0)
}

// ---------------------------------------------------------------------------
// VEX Prefix Emitters (2-byte C5 and 3-byte C4)
// ---------------------------------------------------------------------------

// Emits optimal VEX prefix: 2-byte `C5` when map==1(0F) && W==0 && X==0 && B==0,
// else 3-byte `C4`.
//   map: 1=0F, 2=0F38, 3=0F3A
//   pp:  0=none, 1=66, 2=F3, 3=F2
//   l:   0=128-bit (XMM), 1=256-bit (YMM)
//   w:   0 or 1
//   r,x,b: 1-bit extension flags (0 or 1; inverted automatically in VEX bytes)
//   vvvv: 4-bit register index 0..15 (inverted automatically; 0 when unused)
pub fn vex3(mut a: X64Asm, map: i64, pp: i64, l: i64, w: i64, r: i64, x: i64, b: i64, vvvv: i64) {
    let rb = r & 1
    let xb = x & 1
    let bb = b & 1
    let wb = w & 1
    let lb = l & 1
    let inv_r = rb ^ 1
    let inv_vvvv = (vvvv & 15) ^ 15
    if map == 1 && wb == 0 && xb == 0 && bb == 0 {
        a.code.push(0xC5)
        a.code.push((inv_r << 7) | (inv_vvvv << 3) | (lb << 2) | (pp & 3))
    } else {
        let inv_x = xb ^ 1
        let inv_b = bb ^ 1
        a.code.push(0xC4)
        a.code.push((inv_r << 7) | (inv_x << 6) | (inv_b << 5) | (map & 31))
        a.code.push((wb << 7) | (inv_vvvv << 3) | (lb << 2) | (pp & 3))
    }
}

// Explicit 3-byte C4 VEX emitter (always emits 3 bytes).
pub fn vex3_c4(mut a: X64Asm, map: i64, pp: i64, l: i64, w: i64, r: i64, x: i64, b: i64, vvvv: i64) {
    let inv_r = (r & 1) ^ 1
    let inv_x = (x & 1) ^ 1
    let inv_b = (b & 1) ^ 1
    let inv_vvvv = (vvvv & 15) ^ 15
    a.code.push(0xC4)
    a.code.push((inv_r << 7) | (inv_x << 6) | (inv_b << 5) | (map & 31))
    a.code.push(((w & 1) << 7) | (inv_vvvv << 3) | ((l & 1) << 2) | (pp & 3))
}

fn emit_vex_rr(mut a: X64Asm, map: i64, pp: i64, l: i64, w: i64, reg: i64, vvvv: i64, rm: i64, op: i64) {
    vex3(mut a, map, pp, l, w, (reg >> 3) & 1, 0, (rm >> 3) & 1, vvvv)
    a.code.push(op & 0xFF)
    emit_modrm_rr(mut a, reg, rm)
}

fn emit_vex_rm(mut a: X64Asm, map: i64, pp: i64, l: i64, w: i64, reg: i64, vvvv: i64, base: i64, disp: i64, op: i64) {
    vex3(mut a, map, pp, l, w, (reg >> 3) & 1, 0, (base >> 3) & 1, vvvv)
    a.code.push(op & 0xFF)
    emit_modrm_mem(mut a, reg, base, disp)
}

fn emit_vex_rm_sib(
    mut a: X64Asm,
    map: i64,
    pp: i64,
    l: i64,
    w: i64,
    reg: i64,
    vvvv: i64,
    base: i64,
    idx: i64,
    scale: i64,
    disp: i64,
    op: i64,
) {
    let xb = if idx >= 0 { (idx >> 3) & 1 } else { 0 }
    let bb = if base >= 0 { (base >> 3) & 1 } else { 0 }
    vex3(mut a, map, pp, l, w, (reg >> 3) & 1, xb, bb, vvvv)
    a.code.push(op & 0xFF)
    emit_modrm_sib(mut a, reg, base, idx, scale, disp)
}

// ---------------------------------------------------------------------------
// GPR 64 / 32 / 16 / 8 Moves, Loads & Stores
// ---------------------------------------------------------------------------

pub fn mov_rr(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex(mut a, 1, src, 0, dst)
    a.code.push(0x89)
    emit_modrm_rr(mut a, src, dst)
}

pub fn mov_rr32(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex_opt(mut a, 0, src, 0, dst, false)
    a.code.push(0x89)
    emit_modrm_rr(mut a, src, dst)
}

// Optimal 64-bit immediate load:
//   0                -> xor r32, r32      (2-3 B)
//   1..0xFFFFFFFF    -> mov r32, imm32    (5-6 B, zero-extended to 64-bit)
//   -2^31..-1        -> mov r64, imm32    (7 B, sign-extended to 64-bit)
//   otherwise        -> movabs r64, imm64 (10 B)
pub fn mov_ri64(mut a: X64Asm, dst: i64, imm: i64) {
    if imm == 0 {
        emit_rex_opt(mut a, 0, dst, 0, dst, false)
        a.code.push(0x31)
        emit_modrm_rr(mut a, dst, dst)
    } else if imm > 0 && imm <= 0xFFFFFFFF {
        emit_rex_opt(mut a, 0, 0, 0, dst, false)
        a.code.push(0xB8 | (dst & 7))
        emit_u32(mut a, imm)
    } else if imm >= -2147483648 && imm < 0 {
        emit_rex(mut a, 1, 0, 0, dst)
        a.code.push(0xC7)
        emit_modrm_rr(mut a, 0, dst)
        emit_u32(mut a, imm)
    } else {
        emit_rex(mut a, 1, 0, 0, dst)
        a.code.push(0xB8 | (dst & 7))
        emit_u64(mut a, imm)
    }
}

// Same as `mov_ri64` except `imm == 0` uses `mov r32, 0` to preserve RFLAGS (for `cmov`).
pub fn mov_ri64_noflags(mut a: X64Asm, dst: i64, imm: i64) {
    if imm >= 0 && imm <= 0xFFFFFFFF {
        emit_rex_opt(mut a, 0, 0, 0, dst, false)
        a.code.push(0xB8 | (dst & 7))
        emit_u32(mut a, imm)
    } else {
        mov_ri64(mut a, dst, imm)
    }
}

// 64-bit absolute relocation loads (`movabs r64, imm64`)
pub fn mov_ri64_fn(mut a: X64Asm, dst: i64, fn_id: i64, addend: i64) {
    emit_rex(mut a, 1, 0, 0, dst)
    a.code.push(0xB8 | (dst & 7))
    let pos = a.code.len()
    x64_add_reloc(mut a, pos, REL_ABS64_FN, fn_id, addend)
    emit_u64(mut a, 0)
}

pub fn mov_ri64_ro(mut a: X64Asm, dst: i64, ro_id: i64, addend: i64) {
    emit_rex(mut a, 1, 0, 0, dst)
    a.code.push(0xB8 | (dst & 7))
    let pos = a.code.len()
    x64_add_reloc(mut a, pos, REL_ABS64_RO, ro_id, addend)
    emit_u64(mut a, 0)
}

// 64-bit Memory Loads & Stores
// Absolute disp32 SIB addressing with a GS segment override. The runtime
// owns GS, leaving the platform TLS register FS available for foreign calls.
pub fn mov_gs_disp(mut a: X64Asm, dst: i64, disp: i64) {
    a.code.push(0x65)
    emit_rex(mut a, 1, dst, 0, 0)
    a.code.push(0x8B)
    a.code.push(((dst & 7) << 3) | 4)
    a.code.push(0x25)
    emit_u32(mut a, disp)
}

pub fn mov_rm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex(mut a, 1, dst, 0, base)
    a.code.push(0x8B)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn mov_mr(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_rex(mut a, 1, src, 0, base)
    a.code.push(0x89)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn mov_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, dst, xb, bb)
    a.code.push(0x8B)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn mov_mr_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, src: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, src, xb, bb)
    a.code.push(0x89)
    emit_modrm_sib(mut a, src, base, idx, scale, disp)
}

fn alu_rm_sib(mut a: X64Asm, opcode: i64, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, dst, xb, bb)
    a.code.push(opcode)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn add_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) { alu_rm_sib(mut a, 0x03, dst, base, idx, scale, disp) }
pub fn or_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64)  { alu_rm_sib(mut a, 0x0B, dst, base, idx, scale, disp) }
pub fn and_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) { alu_rm_sib(mut a, 0x23, dst, base, idx, scale, disp) }
pub fn sub_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) { alu_rm_sib(mut a, 0x2B, dst, base, idx, scale, disp) }
pub fn xor_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) { alu_rm_sib(mut a, 0x33, dst, base, idx, scale, disp) }
pub fn cmp_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) { alu_rm_sib(mut a, 0x3B, dst, base, idx, scale, disp) }

pub fn imul_rm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, dst, xb, bb)
    a.code.push(0x0F); a.code.push(0xAF)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

// Sub-64-bit Loads ([base + disp])
pub fn movzx_r64_m8(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex_opt(mut a, 0, dst, 0, base, false)
    a.code.push(0x0F); a.code.push(0xB6)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn movsx_r64_m8(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex(mut a, 1, dst, 0, base)
    a.code.push(0x0F); a.code.push(0xBE)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn movzx_r64_m16(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex_opt(mut a, 0, dst, 0, base, false)
    a.code.push(0x0F); a.code.push(0xB7)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn movsx_r64_m16(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex(mut a, 1, dst, 0, base)
    a.code.push(0x0F); a.code.push(0xBF)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn mov_r32_m32(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex_opt(mut a, 0, dst, 0, base, false)
    a.code.push(0x8B)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn movsx_r64_m32(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex(mut a, 1, dst, 0, base)
    a.code.push(0x63)
    emit_modrm_mem(mut a, dst, base, disp)
}

// Sub-64-bit Stores ([base + disp])
pub fn mov_m8_r(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_rex_opt(mut a, 0, src, 0, base, src >= 4)
    a.code.push(0x88)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn mov_m16_r(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, src, 0, base, false)
    a.code.push(0x89)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn mov_m32_r(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_rex_opt(mut a, 0, src, 0, base, false)
    a.code.push(0x89)
    emit_modrm_mem(mut a, src, base, disp)
}

// Immediate Stores ([base + disp])
pub fn mov_m8_i(mut a: X64Asm, base: i64, disp: i64, imm: i64) {
    emit_rex_opt(mut a, 0, 0, 0, base, false)
    a.code.push(0xC6)
    emit_modrm_mem(mut a, 0, base, disp)
    a.code.push(imm & 0xFF)
}

pub fn mov_m64_i(mut a: X64Asm, base: i64, disp: i64, imm: i64) {
    emit_rex(mut a, 1, 0, 0, base)
    a.code.push(0xC7)
    emit_modrm_mem(mut a, 0, base, disp)
    emit_u32(mut a, imm)
}

// Sub-64-bit SIB Loads ([base + idx*scale + disp])
pub fn movzx_r64_m8_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex_opt(mut a, 0, dst, xb, bb, false)
    a.code.push(0x0F); a.code.push(0xB6)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn movsx_r64_m8_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, dst, xb, bb)
    a.code.push(0x0F); a.code.push(0xBE)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn movzx_r64_m16_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex_opt(mut a, 0, dst, xb, bb, false)
    a.code.push(0x0F); a.code.push(0xB7)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn movsx_r64_m16_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, dst, xb, bb)
    a.code.push(0x0F); a.code.push(0xBF)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn mov_r32_m32_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex_opt(mut a, 0, dst, xb, bb, false)
    a.code.push(0x8B)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn movsx_r64_m32_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, dst, xb, bb)
    a.code.push(0x63)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

// Sub-64-bit SIB Stores ([base + idx*scale + disp])
pub fn mov_m8_r_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, src: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex_opt(mut a, 0, src, xb, bb, src >= 4)
    a.code.push(0x88)
    emit_modrm_sib(mut a, src, base, idx, scale, disp)
}

pub fn mov_m16_r_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, src: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, src, xb, bb, false)
    a.code.push(0x89)
    emit_modrm_sib(mut a, src, base, idx, scale, disp)
}

pub fn mov_m32_r_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, src: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex_opt(mut a, 0, src, xb, bb, false)
    a.code.push(0x89)
    emit_modrm_sib(mut a, src, base, idx, scale, disp)
}

// Immediate SIB Stores ([base + idx*scale + disp], imm)
pub fn mov_m8_i_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, imm: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex_opt(mut a, 0, 0, xb, bb, false)
    a.code.push(0xC6)
    emit_modrm_sib(mut a, 0, base, idx, scale, disp)
    a.code.push(imm & 0xFF)
}

pub fn mov_m16_i_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, imm: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, 0, xb, bb, false)
    a.code.push(0xC7)
    emit_modrm_sib(mut a, 0, base, idx, scale, disp)
    a.code.push(imm & 0xFF)
    a.code.push((imm >> 8) & 0xFF)
}

pub fn mov_m32_i_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, imm: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex_opt(mut a, 0, 0, xb, bb, false)
    a.code.push(0xC7)
    emit_modrm_sib(mut a, 0, base, idx, scale, disp)
    emit_u32(mut a, imm)
}

pub fn mov_m64_i_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, imm: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, 0, xb, bb)
    a.code.push(0xC7)
    emit_modrm_sib(mut a, 0, base, idx, scale, disp)
    emit_u32(mut a, imm)
}

// Register-to-Register Sign/Zero Extensions
pub fn movzx_r64_r8(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex_opt(mut a, 0, dst, 0, src, src >= 4)
    a.code.push(0x0F); a.code.push(0xB6)
    emit_modrm_rr(mut a, dst, src)
}

pub fn movsx_r64_r8(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0xBE)
    emit_modrm_rr(mut a, dst, src)
}

pub fn movzx_r64_r16(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0xB7)
    emit_modrm_rr(mut a, dst, src)
}

pub fn movsx_r64_r16(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0xBF)
    emit_modrm_rr(mut a, dst, src)
}

pub fn movsx_r64_r32(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x63)
    emit_modrm_rr(mut a, dst, src)
}

// ---------------------------------------------------------------------------
// LEA & RIP-Relative Addressing
// ---------------------------------------------------------------------------

pub fn lea_rm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_rex(mut a, 1, dst, 0, base)
    a.code.push(0x8D)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn lea_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    let xb = if idx >= 0 { idx } else { 0 }
    let bb = if base >= 0 { base } else { 0 }
    emit_rex(mut a, 1, dst, xb, bb)
    a.code.push(0x8D)
    emit_modrm_sib(mut a, dst, base, idx, scale, disp)
}

pub fn lea_rip_ro(mut a: X64Asm, dst: i64, ro_id: i64, addend: i64) {
    emit_rex(mut a, 1, dst, 0, 0)
    a.code.push(0x8D)
    emit_rip_reloc(mut a, dst, REL_PC32_RO, ro_id, addend)
}

pub fn lea_rip_glob(mut a: X64Asm, dst: i64, glob_id: i64, addend: i64) {
    emit_rex(mut a, 1, dst, 0, 0)
    a.code.push(0x8D)
    emit_rip_reloc(mut a, dst, REL_PC32_GLOB, glob_id, addend)
}

pub fn lea_rip_fn(mut a: X64Asm, dst: i64, fn_id: i64) {
    emit_rex(mut a, 1, dst, 0, 0)
    a.code.push(0x8D)
    emit_rip_reloc(mut a, dst, REL_PC32_FN, fn_id, 0)
}

pub fn lea_rip_lbl(mut a: X64Asm, dst: i64, lbl: i64) {
    emit_rex(mut a, 1, dst, 0, 0)
    a.code.push(0x8D)
    a.code.push(((dst & 7) << 3) | 5)
    let pos = a.code.len()
    a.fix_pos.push(pos)
    a.fix_lbl.push(lbl)
    a.fix_is_rel8.push(0)
    emit_u32(mut a, 0)
}

pub fn emit_jtab_rel32(mut a: X64Asm, target_lbl: i64, base_lbl: i64) {
    let pos = a.code.len()
    a.fix_pos.push(pos)
    a.fix_lbl.push(target_lbl)
    a.fix_is_rel8.push(-base_lbl - 1)
    emit_u32(mut a, 0)
}

// ---------------------------------------------------------------------------
// Stack, System & Control Primitives
// ---------------------------------------------------------------------------

pub fn push_r(mut a: X64Asm, reg: i64) {
    if reg >= 8 { a.code.push(0x41) }
    a.code.push(0x50 | (reg & 7))
}

pub fn pop_r(mut a: X64Asm, reg: i64) {
    if reg >= 8 { a.code.push(0x41) }
    a.code.push(0x58 | (reg & 7))
}

pub fn ret(mut a: X64Asm)     { a.code.push(0xC3) }
pub fn nop(mut a: X64Asm)     { a.code.push(0x90) }
pub fn ud2(mut a: X64Asm)     { a.code.push(0x0F); a.code.push(0x0B) }
pub fn int3(mut a: X64Asm)    { a.code.push(0xCC) }
pub fn syscall(mut a: X64Asm) { a.code.push(0x0F); a.code.push(0x05) }
pub fn pause(mut a: X64Asm)   { a.code.push(0xF3); a.code.push(0x90) }
pub fn mfence(mut a: X64Asm)  { a.code.push(0x0F); a.code.push(0xAE); a.code.push(0xF0) }
pub fn rdtsc(mut a: X64Asm)   { a.code.push(0x0F); a.code.push(0x31) }
pub fn cpuid(mut a: X64Asm)   { a.code.push(0x0F); a.code.push(0xA2) }

// ---------------------------------------------------------------------------
// 64-Bit Integer ALU
// ---------------------------------------------------------------------------

fn alu_rr(mut a: X64Asm, op: i64, dst: i64, src: i64) {
    emit_rex(mut a, 1, src, 0, dst)
    a.code.push(op)
    emit_modrm_rr(mut a, src, dst)
}

fn alu_ri(mut a: X64Asm, ext: i64, dst: i64, imm: i64) {
    if imm >= -128 && imm <= 127 {
        emit_rex(mut a, 1, 0, 0, dst)
        a.code.push(0x83)
        emit_modrm_rr(mut a, ext, dst)
        a.code.push(imm & 0xFF)
    } else if dst == RAX {
        emit_rex(mut a, 1, 0, 0, 0)
        a.code.push((ext << 3) | 5)
        emit_u32(mut a, imm)
    } else {
        emit_rex(mut a, 1, 0, 0, dst)
        a.code.push(0x81)
        emit_modrm_rr(mut a, ext, dst)
        emit_u32(mut a, imm)
    }
}

pub fn add_rr(mut a: X64Asm, dst: i64, src: i64) { alu_rr(mut a, 0x01, dst, src) }
pub fn add_ri(mut a: X64Asm, dst: i64, imm: i64) { alu_ri(mut a, 0, dst, imm) }
pub fn or_rr(mut a: X64Asm, dst: i64, src: i64)  { alu_rr(mut a, 0x09, dst, src) }
pub fn or_ri(mut a: X64Asm, dst: i64, imm: i64)  { alu_ri(mut a, 1, dst, imm) }
pub fn and_rr(mut a: X64Asm, dst: i64, src: i64) { alu_rr(mut a, 0x21, dst, src) }
pub fn and_ri(mut a: X64Asm, dst: i64, imm: i64) {
    if imm >= 0 && imm <= 127 {
        emit_rex_opt(mut a, 0, 0, 0, dst, false)
        a.code.push(0x83)
        emit_modrm_rr(mut a, 4, dst)
        a.code.push(imm & 0xFF)
    } else if imm >= 0 && imm <= 2147483647 {
        emit_rex_opt(mut a, 0, 0, 0, dst, false)
        if dst == RAX {
            a.code.push(0x25)
        } else {
            a.code.push(0x81)
            emit_modrm_rr(mut a, 4, dst)
        }
        emit_u32(mut a, imm)
    } else {
        alu_ri(mut a, 4, dst, imm)
    }
}
pub fn sub_rr(mut a: X64Asm, dst: i64, src: i64) { alu_rr(mut a, 0x29, dst, src) }
pub fn sub_ri(mut a: X64Asm, dst: i64, imm: i64) { alu_ri(mut a, 5, dst, imm) }
pub fn xor_rr(mut a: X64Asm, dst: i64, src: i64) { alu_rr(mut a, 0x31, dst, src) }
pub fn xor_ri(mut a: X64Asm, dst: i64, imm: i64) { alu_ri(mut a, 6, dst, imm) }
pub fn cmp_rr(mut a: X64Asm, dst: i64, src: i64) { alu_rr(mut a, 0x39, dst, src) }
pub fn cmp_ri(mut a: X64Asm, dst: i64, imm: i64) { alu_ri(mut a, 7, dst, imm) }

pub fn test_rr(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex(mut a, 1, src, 0, dst)
    a.code.push(0x85)
    emit_modrm_rr(mut a, src, dst)
}

pub fn test_ri(mut a: X64Asm, dst: i64, imm: i64) {
    if dst == RAX {
        emit_rex(mut a, 1, 0, 0, 0)
        a.code.push(0xA9)
        emit_u32(mut a, imm)
    } else {
        emit_rex(mut a, 1, 0, 0, dst)
        a.code.push(0xF7)
        emit_modrm_rr(mut a, 0, dst)
        emit_u32(mut a, imm)
    }
}

pub fn neg_r(mut a: X64Asm, dst: i64) {
    emit_rex(mut a, 1, 0, 0, dst)
    a.code.push(0xF7)
    emit_modrm_rr(mut a, 3, dst)
}

pub fn not_r(mut a: X64Asm, dst: i64) {
    emit_rex(mut a, 1, 0, 0, dst)
    a.code.push(0xF7)
    emit_modrm_rr(mut a, 2, dst)
}

pub fn imul_rr(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0xAF)
    emit_modrm_rr(mut a, dst, src)
}

pub fn imul_rri(mut a: X64Asm, dst: i64, src: i64, imm: i64) {
    emit_rex(mut a, 1, dst, 0, src)
    if imm >= -128 && imm <= 127 {
        a.code.push(0x6B)
        emit_modrm_rr(mut a, dst, src)
        a.code.push(imm & 0xFF)
    } else {
        a.code.push(0x69)
        emit_modrm_rr(mut a, dst, src)
        emit_u32(mut a, imm)
    }
}

// One-operand signed multiply: RDX:RAX = signed(RAX * src)
pub fn imul_r(mut a: X64Asm, src: i64) {
    emit_rex(mut a, 1, 0, 0, src)
    a.code.push(0xF7)
    emit_modrm_rr(mut a, 5, src)
}

// One-operand unsigned 128-bit multiply: RDX:RAX = unsigned(RAX * src)
pub fn mul_r(mut a: X64Asm, src: i64) {
    emit_rex(mut a, 1, 0, 0, src)
    a.code.push(0xF7)
    emit_modrm_rr(mut a, 4, src)
}

// Sign-extend RAX into RDX:RAX
pub fn cqo(mut a: X64Asm) {
    a.code.push(0x48); a.code.push(0x99)
}

// Signed divide: RAX = quot(RDX:RAX / src), RDX = rem
pub fn idiv_r(mut a: X64Asm, src: i64) {
    emit_rex(mut a, 1, 0, 0, src)
    a.code.push(0xF7)
    emit_modrm_rr(mut a, 7, src)
}

// Unsigned divide: RAX = quot(RDX:RAX / src), RDX = rem
pub fn div_r(mut a: X64Asm, src: i64) {
    emit_rex(mut a, 1, 0, 0, src)
    a.code.push(0xF7)
    emit_modrm_rr(mut a, 6, src)
}

// ---------------------------------------------------------------------------
// Shifts & Rotates (64-bit)
// ---------------------------------------------------------------------------

fn shift_ri(mut a: X64Asm, ext: i64, dst: i64, imm: i64) {
    let cnt = imm & 63
    emit_rex(mut a, 1, 0, 0, dst)
    if cnt == 1 {
        a.code.push(0xD1)
        emit_modrm_rr(mut a, ext, dst)
    } else {
        a.code.push(0xC1)
        emit_modrm_rr(mut a, ext, dst)
        a.code.push(cnt)
    }
}

fn shift_cl(mut a: X64Asm, ext: i64, dst: i64) {
    emit_rex(mut a, 1, 0, 0, dst)
    a.code.push(0xD3)
    emit_modrm_rr(mut a, ext, dst)
}

pub fn rol_ri(mut a: X64Asm, dst: i64, imm: i64) { shift_ri(mut a, 0, dst, imm) }
pub fn ror_ri(mut a: X64Asm, dst: i64, imm: i64) { shift_ri(mut a, 1, dst, imm) }
pub fn shl_ri(mut a: X64Asm, dst: i64, imm: i64) { shift_ri(mut a, 4, dst, imm) }
pub fn shr_ri(mut a: X64Asm, dst: i64, imm: i64) { shift_ri(mut a, 5, dst, imm) }
pub fn sar_ri(mut a: X64Asm, dst: i64, imm: i64) { shift_ri(mut a, 7, dst, imm) }

pub fn rol_cl(mut a: X64Asm, dst: i64) { shift_cl(mut a, 0, dst) }
pub fn ror_cl(mut a: X64Asm, dst: i64) { shift_cl(mut a, 1, dst) }
pub fn shl_cl(mut a: X64Asm, dst: i64) { shift_cl(mut a, 4, dst) }
pub fn shr_cl(mut a: X64Asm, dst: i64) { shift_cl(mut a, 5, dst) }
pub fn sar_cl(mut a: X64Asm, dst: i64) { shift_cl(mut a, 7, dst) }

// BMI1 / BMI2 3-operand bit manipulation & flagless variable shifts (x86-64-v3)
pub fn blsi_rr(mut a: X64Asm, dst: i64, src: i64) {
    emit_vex_rr(mut a, 2, 0, 0, 1, 3, dst, src, 0xF3)
}

pub fn blsr_rr(mut a: X64Asm, dst: i64, src: i64) {
    emit_vex_rr(mut a, 2, 0, 0, 1, 1, dst, src, 0xF3)
}

pub fn shlx_rrr(mut a: X64Asm, dst: i64, src: i64, cnt: i64) {
    emit_vex_rr(mut a, 2, 1, 0, 1, dst, cnt, src, 0xF7)
}

pub fn sarx_rrr(mut a: X64Asm, dst: i64, src: i64, cnt: i64) {
    emit_vex_rr(mut a, 2, 2, 0, 1, dst, cnt, src, 0xF7)
}

pub fn shrx_rrr(mut a: X64Asm, dst: i64, src: i64, cnt: i64) {
    emit_vex_rr(mut a, 2, 3, 0, 1, dst, cnt, src, 0xF7)
}

pub fn rorx_rri(mut a: X64Asm, dst: i64, src: i64, imm8: i64) {
    emit_vex_rr(mut a, 3, 3, 0, 1, dst, 0, src, 0xF0)
    a.code.push(imm8 & 63)
}

// ---------------------------------------------------------------------------
// Bit Manipulation & Hardware CRC32C
// ---------------------------------------------------------------------------

pub fn lzcnt_rr(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0xF3)
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0xBD)
    emit_modrm_rr(mut a, dst, src)
}

pub fn tzcnt_rr(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0xF3)
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0xBC)
    emit_modrm_rr(mut a, dst, src)
}

pub fn popcnt_rr(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0xF3)
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0xB8)
    emit_modrm_rr(mut a, dst, src)
}

pub fn bswap_r64(mut a: X64Asm, reg: i64) {
    emit_rex(mut a, 1, 0, 0, reg)
    a.code.push(0x0F)
    a.code.push(0xC8 | (reg & 7))
}

pub fn bswap_r32(mut a: X64Asm, reg: i64) {
    emit_rex_opt(mut a, 0, 0, 0, reg, false)
    a.code.push(0x0F)
    a.code.push(0xC8 | (reg & 7))
}

pub fn crc32_r64_r64(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0xF2)
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xF1)
    emit_modrm_rr(mut a, dst, src)
}

pub fn crc32_r64_m64(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    a.code.push(0xF2)
    emit_rex(mut a, 1, dst, 0, base)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xF1)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn crc32_r64_r8(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0xF2)
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xF0)
    emit_modrm_rr(mut a, dst, src)
}

// ---------------------------------------------------------------------------
// Conditional Set & Move
// ---------------------------------------------------------------------------

pub fn setcc(mut a: X64Asm, cc: i64, dst: i64) {
    emit_rex_opt(mut a, 0, 0, 0, dst, dst >= 4)
    a.code.push(0x0F)
    a.code.push(0x90 | (cc & 15))
    emit_modrm_rr(mut a, 0, dst)
}

pub fn cmovcc_rr(mut a: X64Asm, cc: i64, dst: i64, src: i64) {
    emit_rex(mut a, 1, dst, 0, src)
    a.code.push(0x0F)
    a.code.push(0x40 | (cc & 15))
    emit_modrm_rr(mut a, dst, src)
}

// ---------------------------------------------------------------------------
// Branches & Calls
// ---------------------------------------------------------------------------

pub fn jmp_lbl(mut a: X64Asm, lbl: i64) {
    if lbl >= 0 && lbl < a.lbl_pos.len() && a.lbl_pos[lbl] >= 0 {
        let target = a.lbl_pos[lbl]
        let cur = a.code.len()
        let rel8 = target - (cur + 2)
        if rel8 >= -128 && rel8 <= 127 {
            a.code.push(0xEB)
            a.code.push(rel8 & 0xFF)
            return
        }
        a.code.push(0xE9)
        emit_u32(mut a, target - (cur + 5))
        return
    }
    a.code.push(0xE9)
    let pos = a.code.len()
    a.fix_pos.push(pos)
    a.fix_lbl.push(lbl)
    a.fix_is_rel8.push(0)
    emit_u32(mut a, 0)
}

pub fn jcc_lbl(mut a: X64Asm, cc: i64, lbl: i64) {
    let c = cc & 15
    if lbl >= 0 && lbl < a.lbl_pos.len() && a.lbl_pos[lbl] >= 0 {
        let target = a.lbl_pos[lbl]
        let cur = a.code.len()
        let rel8 = target - (cur + 2)
        if rel8 >= -128 && rel8 <= 127 {
            a.code.push(0x70 | c)
            a.code.push(rel8 & 0xFF)
            return
        }
        a.code.push(0x0F)
        a.code.push(0x80 | c)
        emit_u32(mut a, target - (cur + 6))
        return
    }
    a.code.push(0x0F)
    a.code.push(0x80 | c)
    let pos = a.code.len()
    a.fix_pos.push(pos)
    a.fix_lbl.push(lbl)
    a.fix_is_rel8.push(0)
    emit_u32(mut a, 0)
}

pub fn jmp_lbl_rel8(mut a: X64Asm, lbl: i64) {
    a.code.push(0xEB)
    let pos = a.code.len()
    a.fix_pos.push(pos)
    a.fix_lbl.push(lbl)
    a.fix_is_rel8.push(1)
    a.code.push(0)
}

pub fn jcc_lbl_rel8(mut a: X64Asm, cc: i64, lbl: i64) {
    a.code.push(0x70 | (cc & 15))
    let pos = a.code.len()
    a.fix_pos.push(pos)
    a.fix_lbl.push(lbl)
    a.fix_is_rel8.push(1)
    a.code.push(0)
}

pub fn jmp_fn(mut a: X64Asm, fid: i64) {
    a.code.push(0xE9)
    let pos = a.code.len()
    x64_add_reloc(mut a, pos, REL_PC32_FN, fid, 0)
    emit_u32(mut a, 0)
}

pub fn jmp_r(mut a: X64Asm, reg: i64) {
    emit_rex_opt(mut a, 0, 0, 0, reg, false)
    a.code.push(0xFF)
    emit_modrm_rr(mut a, 4, reg)
}

pub fn call_fn(mut a: X64Asm, fid: i64) {
    a.code.push(0xE8)
    let pos = a.code.len()
    x64_add_reloc(mut a, pos, REL_PC32_FN, fid, 0)
    emit_u32(mut a, 0)
}

pub fn call_ext(mut a: X64Asm, ext_id: i64) {
    a.code.push(0xE8)
    let pos = a.code.len()
    x64_add_reloc(mut a, pos, REL_PC32_EXT, ext_id, 0)
    emit_u32(mut a, 0)
}

pub fn call_r(mut a: X64Asm, reg: i64) {
    emit_rex_opt(mut a, 0, 0, 0, reg, false)
    a.code.push(0xFF)
    emit_modrm_rr(mut a, 2, reg)
}

// ---------------------------------------------------------------------------
// Memory Operations & Hardware Atomics
// ---------------------------------------------------------------------------

pub fn rep_movsb(mut a: X64Asm) { a.code.push(0xF3); a.code.push(0xA4) }
pub fn rep_stosb(mut a: X64Asm) { a.code.push(0xF3); a.code.push(0xAA) }

pub fn prefetcht0_m(mut a: X64Asm, base: i64, disp: i64) {
    emit_rex_opt(mut a, 0, 0, 0, base, false)
    a.code.push(0x0F); a.code.push(0x18)
    emit_modrm_mem(mut a, 1, base, disp)
}

pub fn lock_xadd_mr(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0xF0)
    emit_rex(mut a, 1, src, 0, base)
    a.code.push(0x0F); a.code.push(0xC1)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn xchg_mr(mut a: X64Asm, base: i64, disp: i64, reg: i64) {
    emit_rex(mut a, 1, reg, 0, base)
    a.code.push(0x87)
    emit_modrm_mem(mut a, reg, base, disp)
}

pub fn lock_cmpxchg_mr(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0xF0)
    emit_rex(mut a, 1, src, 0, base)
    a.code.push(0x0F); a.code.push(0xB1)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn lock_and_mr(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0xF0)
    emit_rex(mut a, 1, src, 0, base)
    a.code.push(0x21)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn lock_or_mr(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0xF0)
    emit_rex(mut a, 1, src, 0, base)
    a.code.push(0x09)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn lock_xor_mr(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0xF0)
    emit_rex(mut a, 1, src, 0, base)
    a.code.push(0x31)
    emit_modrm_mem(mut a, src, base, disp)
}

// ---------------------------------------------------------------------------
// Scalar SSE2 / SSE4.1 / FMA3 Floating-Point (f64 & f32)
// ---------------------------------------------------------------------------

// GPR -> XMM (64-bit)
pub fn movq_xr(mut a: X64Asm, dst_xmm: i64, src_gpr: i64) {
    a.code.push(0x66)
    emit_rex(mut a, 1, dst_xmm, 0, src_gpr)
    a.code.push(0x0F); a.code.push(0x6E)
    emit_modrm_rr(mut a, dst_xmm, src_gpr)
}

// XMM -> GPR (64-bit)
pub fn movq_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    a.code.push(0x66)
    emit_rex(mut a, 1, src_xmm, 0, dst_gpr)
    a.code.push(0x0F); a.code.push(0x7E)
    emit_modrm_rr(mut a, src_xmm, dst_gpr)
}

// GPR -> XMM (32-bit, zero-extended)
pub fn movd_xr(mut a: X64Asm, dst_xmm: i64, src_gpr: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, dst_xmm, 0, src_gpr, false)
    a.code.push(0x0F); a.code.push(0x6E)
    emit_modrm_rr(mut a, dst_xmm, src_gpr)
}

// XMM -> GPR (32-bit, zero-extended)
pub fn movd_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, src_xmm, 0, dst_gpr, false)
    a.code.push(0x0F); a.code.push(0x7E)
    emit_modrm_rr(mut a, src_xmm, dst_gpr)
}

pub fn movsd_xx(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0xF2)
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x10)
    emit_modrm_rr(mut a, dst, src)
}

pub fn movsd_xm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    a.code.push(0xF2)
    emit_rex_opt(mut a, 0, dst, 0, base, false)
    a.code.push(0x0F); a.code.push(0x10)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn movsd_mx(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0xF2)
    emit_rex_opt(mut a, 0, src, 0, base, false)
    a.code.push(0x0F); a.code.push(0x11)
    emit_modrm_mem(mut a, src, base, disp)
}

pub fn movss_xx(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0xF3)
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x10)
    emit_modrm_rr(mut a, dst, src)
}

pub fn movss_xm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    a.code.push(0xF3)
    emit_rex_opt(mut a, 0, dst, 0, base, false)
    a.code.push(0x0F); a.code.push(0x10)
    emit_modrm_mem(mut a, dst, base, disp)
}

pub fn movss_mx(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    a.code.push(0xF3)
    emit_rex_opt(mut a, 0, src, 0, base, false)
    a.code.push(0x0F); a.code.push(0x11)
    emit_modrm_mem(mut a, src, base, disp)
}

fn sse_rr(mut a: X64Asm, pfx: i64, op: i64, dst: i64, src: i64) {
    if pfx != 0 { a.code.push(pfx) }
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(op)
    emit_modrm_rr(mut a, dst, src)
}

pub fn addsd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF2, 0x58, dst, src) }
pub fn subsd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF2, 0x5C, dst, src) }
pub fn mulsd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF2, 0x59, dst, src) }
pub fn divsd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF2, 0x5E, dst, src) }
pub fn sqrtsd(mut a: X64Asm, dst: i64, src: i64)  { sse_rr(mut a, 0xF2, 0x51, dst, src) }
pub fn minsd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF2, 0x5D, dst, src) }
pub fn maxsd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF2, 0x5F, dst, src) }
pub fn ucomisd(mut a: X64Asm, lhs: i64, rhs: i64) { sse_rr(mut a, 0x66, 0x2E, lhs, rhs) }
pub fn xorpd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0x66, 0x57, dst, src) }
pub fn andpd(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0x66, 0x54, dst, src) }

pub fn addss(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF3, 0x58, dst, src) }
pub fn subss(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF3, 0x5C, dst, src) }
pub fn mulss(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF3, 0x59, dst, src) }
pub fn divss(mut a: X64Asm, dst: i64, src: i64)   { sse_rr(mut a, 0xF3, 0x5E, dst, src) }
pub fn sqrtss(mut a: X64Asm, dst: i64, src: i64)  { sse_rr(mut a, 0xF3, 0x51, dst, src) }
pub fn ucomiss(mut a: X64Asm, lhs: i64, rhs: i64) { sse_rr(mut a, 0x00, 0x2E, lhs, rhs) }

// SSE4.1 ROUNDSD (imm_mode: ROUND_NEAREST=8, ROUND_FLOOR=9, ROUND_CEIL=10, ROUND_TRUNC=11)
pub fn roundsd(mut a: X64Asm, dst: i64, src: i64, imm_mode: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x3A); a.code.push(0x0B)
    emit_modrm_rr(mut a, dst, src)
    a.code.push(imm_mode & 0xFF)
}

pub fn cvtsi2sd_xr(mut a: X64Asm, dst_xmm: i64, src_gpr: i64) {
    a.code.push(0xF2)
    emit_rex(mut a, 1, dst_xmm, 0, src_gpr)
    a.code.push(0x0F); a.code.push(0x2A)
    emit_modrm_rr(mut a, dst_xmm, src_gpr)
}

pub fn cvttsd2si_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    a.code.push(0xF2)
    emit_rex(mut a, 1, dst_gpr, 0, src_xmm)
    a.code.push(0x0F); a.code.push(0x2C)
    emit_modrm_rr(mut a, dst_gpr, src_xmm)
}

pub fn cvtsi2ss_xr(mut a: X64Asm, dst_xmm: i64, src_gpr: i64) {
    a.code.push(0xF3)
    emit_rex(mut a, 1, dst_xmm, 0, src_gpr)
    a.code.push(0x0F); a.code.push(0x2A)
    emit_modrm_rr(mut a, dst_xmm, src_gpr)
}

pub fn cvttss2si_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    a.code.push(0xF3)
    emit_rex(mut a, 1, dst_gpr, 0, src_xmm)
    a.code.push(0x0F); a.code.push(0x2C)
    emit_modrm_rr(mut a, dst_gpr, src_xmm)
}

pub fn cvtsd2ss(mut a: X64Asm, dst: i64, src: i64) { sse_rr(mut a, 0xF2, 0x5A, dst, src) }
pub fn cvtss2sd(mut a: X64Asm, dst: i64, src: i64) { sse_rr(mut a, 0xF3, 0x5A, dst, src) }

// Scalar FMA3: dst = src1 * src2 + dst
pub fn vfmadd231sd(mut a: X64Asm, dst: i64, src1: i64, src2: i64) {
    emit_vex_rr(mut a, 2, 1, 0, 1, dst, src1, src2, 0xB9)
}

pub fn vfmadd231ss(mut a: X64Asm, dst: i64, src1: i64, src2: i64) {
    emit_vex_rr(mut a, 2, 1, 0, 0, dst, src1, src2, 0xB9)
}

// ---------------------------------------------------------------------------
// AVX / AVX2 / FMA3 / F16C Loads & Stores (256-bit YMM & 128-bit XMM)
// ---------------------------------------------------------------------------

pub fn vmovdqu_ym(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 2, 1, 0, dst, 0, base, disp, 0x6F)
}

pub fn vmovdqu_my(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 2, 1, 0, src, 0, base, disp, 0x7F)
}

pub fn vmovups_ym(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 0, 1, 0, dst, 0, base, disp, 0x10)
}

pub fn vmovups_my(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 0, 1, 0, src, 0, base, disp, 0x11)
}

pub fn vmovdqu_xm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 2, 0, 0, dst, 0, base, disp, 0x6F)
}

pub fn vmovdqu_mx(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 2, 0, 0, src, 0, base, disp, 0x7F)
}

pub fn vmovups_xm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 0, 0, 0, dst, 0, base, disp, 0x10)
}

pub fn vmovups_mx(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 0, 0, 0, src, 0, base, disp, 0x11)
}

pub fn vmovdqu_yy(mut a: X64Asm, dst: i64, src: i64) { emit_vex_rr(mut a, 1, 2, 1, 0, dst, 0, src, 0x6F) }
pub fn vmovdqu_xx(mut a: X64Asm, dst: i64, src: i64) { emit_vex_rr(mut a, 1, 2, 0, 0, dst, 0, src, 0x6F) }
pub fn vmovups_yy(mut a: X64Asm, dst: i64, src: i64) { emit_vex_rr(mut a, 1, 0, 1, 0, dst, 0, src, 0x10) }
pub fn vmovups_xx(mut a: X64Asm, dst: i64, src: i64) { emit_vex_rr(mut a, 1, 0, 0, 0, dst, 0, src, 0x10) }

// ---------------------------------------------------------------------------
// AVX / FMA3 Packed Single-Precision Float (256-bit default + 128-bit `_128`)
// ---------------------------------------------------------------------------

pub fn vaddps(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0x58) }
pub fn vsubps(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0x5C) }
pub fn vmulps(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0x59) }
pub fn vdivps(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0x5E) }
pub fn vminps(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0x5D) }
pub fn vmaxps(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0x5F) }
pub fn vsqrtps(mut a: X64Asm, dst: i64, src: i64)            { emit_vex_rr(mut a, 1, 0, 1, 0, dst, 0, src, 0x51) }
pub fn vfmadd231ps(mut a: X64Asm, dst: i64, s1: i64, s2: i64){ emit_vex_rr(mut a, 2, 1, 1, 0, dst, s1, s2, 0xB8) }
pub fn vhaddps(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 1, 3, 1, 0, dst, s1, s2, 0x7C) }

pub fn vcmpps(mut a: X64Asm, dst: i64, s1: i64, s2: i64, pred: i64) {
    emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0xC2)
    a.code.push(pred & 0x1F)
}

pub fn vblendvps(mut a: X64Asm, dst: i64, s1: i64, s2: i64, mask: i64) {
    emit_vex_rr(mut a, 3, 1, 1, 0, dst, s1, s2, 0x4A)
    a.code.push((mask & 15) << 4)
}

pub fn vmovmskps(mut a: X64Asm, dst_gpr: i64, src_ymm: i64) {
    emit_vex_rr(mut a, 1, 0, 1, 0, dst_gpr, 0, src_ymm, 0x50)
}

pub fn vshufps(mut a: X64Asm, dst: i64, s1: i64, s2: i64, imm: i64) {
    emit_vex_rr(mut a, 1, 0, 1, 0, dst, s1, s2, 0xC6)
    a.code.push(imm & 0xFF)
}

// 128-bit VEX Packed Single-Precision Float
pub fn vaddps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 0, 0, dst, s1, s2, 0x58) }
pub fn vsubps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 0, 0, dst, s1, s2, 0x5C) }
pub fn vmulps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 0, 0, dst, s1, s2, 0x59) }
pub fn vdivps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 0, 0, dst, s1, s2, 0x5E) }
pub fn vminps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 0, 0, dst, s1, s2, 0x5D) }
pub fn vmaxps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 0, 0, 0, dst, s1, s2, 0x5F) }
pub fn vsqrtps_128(mut a: X64Asm, dst: i64, src: i64)            { emit_vex_rr(mut a, 1, 0, 0, 0, dst, 0, src, 0x51) }
pub fn vfmadd231ps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64){ emit_vex_rr(mut a, 2, 1, 0, 0, dst, s1, s2, 0xB8) }
pub fn vhaddps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x7C) }
pub fn vmovmskps_128(mut a: X64Asm, dst_gpr: i64, src_xmm: i64)  { emit_vex_rr(mut a, 1, 0, 0, 0, dst_gpr, 0, src_xmm, 0x50) }

pub fn vcmpps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64, pred: i64) {
    emit_vex_rr(mut a, 1, 0, 0, 0, dst, s1, s2, 0xC2)
    a.code.push(pred & 0x1F)
}

pub fn vblendvps_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64, mask: i64) {
    emit_vex_rr(mut a, 3, 1, 0, 0, dst, s1, s2, 0x4A)
    a.code.push((mask & 15) << 4)
}

pub fn vaddss(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, s2, 0x58)
}

// ---------------------------------------------------------------------------
// AVX 3-Address Scalar Floating-Point (f64 / f32) & Direct SIB Load/Store
// ---------------------------------------------------------------------------

pub fn vmovapd_xx(mut a: X64Asm, dst: i64, src: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 0, dst, 0, src, 0x28)
}

pub fn vxorpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x57)
}

pub fn vandpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x54)
}

pub fn vmovsd_xm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 3, 0, 0, dst, 0, base, disp, 0x10)
}

pub fn vmovsd_mx(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 3, 0, 0, src, 0, base, disp, 0x11)
}

pub fn vmovsd_xm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 3, 0, 0, dst, 0, base, idx, scale, disp, 0x10)
}

pub fn vmovsd_mx_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, src: i64) {
    emit_vex_rm_sib(mut a, 1, 3, 0, 0, src, 0, base, idx, scale, disp, 0x11)
}

pub fn vmovss_xm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 2, 0, 0, dst, 0, base, disp, 0x10)
}

pub fn vmovss_mx(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 2, 0, 0, src, 0, base, disp, 0x11)
}

pub fn vmovss_xm_sib(mut a: X64Asm, dst: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 2, 0, 0, dst, 0, base, idx, scale, disp, 0x10)
}

pub fn vmovss_mx_sib(mut a: X64Asm, base: i64, idx: i64, scale: i64, disp: i64, src: i64) {
    emit_vex_rm_sib(mut a, 1, 2, 0, 0, src, 0, base, idx, scale, disp, 0x11)
}

pub fn vaddsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x58) }
pub fn vsubsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x5C) }
pub fn vmulsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x59) }
pub fn vdivsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x5E) }
pub fn vminsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x5D) }
pub fn vmaxsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x5F) }
pub fn vsqrtsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, s2, 0x51) }

pub fn vsubss(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, s2, 0x5C) }
pub fn vmulss(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, s2, 0x59) }
pub fn vdivss(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, s2, 0x5E) }
pub fn vminss(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, s2, 0x5D) }
pub fn vmaxss(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, s2, 0x5F) }
pub fn vsqrtss(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, s2, 0x51) }

// Memory-operand & SIB AVX scalar floating-point arithmetic & FMA3
pub fn vaddsd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 3, 0, 0, dst, s1, base, disp, 0x58) }
pub fn vsubsd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 3, 0, 0, dst, s1, base, disp, 0x5C) }
pub fn vmulsd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 3, 0, 0, dst, s1, base, disp, 0x59) }
pub fn vdivsd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 3, 0, 0, dst, s1, base, disp, 0x5E) }
pub fn vminsd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 3, 0, 0, dst, s1, base, disp, 0x5D) }
pub fn vmaxsd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 3, 0, 0, dst, s1, base, disp, 0x5F) }
pub fn vucomisd_m(mut a: X64Asm, lhs: i64, base: i64, disp: i64)        { emit_vex_rm(mut a, 1, 1, 0, 0, lhs, 0, base, disp, 0x2E) }

pub fn vaddsd_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 3, 0, 0, dst, s1, base, idx, scale, disp, 0x58)
}
pub fn vsubsd_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 3, 0, 0, dst, s1, base, idx, scale, disp, 0x5C)
}
pub fn vmulsd_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 3, 0, 0, dst, s1, base, idx, scale, disp, 0x59)
}
pub fn vdivsd_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 3, 0, 0, dst, s1, base, idx, scale, disp, 0x5E)
}

pub fn vaddss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 2, 0, 0, dst, s1, base, disp, 0x58) }
pub fn vsubss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 2, 0, 0, dst, s1, base, disp, 0x5C) }
pub fn vmulss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 2, 0, 0, dst, s1, base, disp, 0x59) }
pub fn vdivss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 2, 0, 0, dst, s1, base, disp, 0x5E) }
pub fn vminss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 2, 0, 0, dst, s1, base, disp, 0x5D) }
pub fn vmaxss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 1, 2, 0, 0, dst, s1, base, disp, 0x5F) }
pub fn vucomiss_m(mut a: X64Asm, lhs: i64, base: i64, disp: i64)        { emit_vex_rm(mut a, 1, 0, 0, 0, lhs, 0, base, disp, 0x2E) }

pub fn vaddss_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 2, 0, 0, dst, s1, base, idx, scale, disp, 0x58)
}
pub fn vsubss_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 2, 0, 0, dst, s1, base, idx, scale, disp, 0x5C)
}
pub fn vmulss_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 2, 0, 0, dst, s1, base, idx, scale, disp, 0x59)
}
pub fn vdivss_sib(mut a: X64Asm, dst: i64, s1: i64, base: i64, idx: i64, scale: i64, disp: i64) {
    emit_vex_rm_sib(mut a, 1, 2, 0, 0, dst, s1, base, idx, scale, disp, 0x5E)
}

pub fn vfmadd213sd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 2, 1, 0, 1, dst, s1, s2, 0xA9) }
pub fn vfmadd213ss(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 2, 1, 0, 0, dst, s1, s2, 0xA9) }
pub fn vfmadd231sd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 1, dst, s1, base, disp, 0xB9) }
pub fn vfmadd213sd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 1, dst, s1, base, disp, 0xA9) }
pub fn vfmadd231ss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 0, dst, s1, base, disp, 0xB9) }
pub fn vfmadd213ss_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 0, dst, s1, base, disp, 0xA9) }
pub fn vfnmadd213sd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 2, 1, 0, 1, dst, s1, s2, 0xAD) }
pub fn vfnmadd231sd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 1, dst, s1, base, disp, 0xBD) }
pub fn vfnmadd213sd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 1, dst, s1, base, disp, 0xAD) }
pub fn vfmsub231sd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 2, 1, 0, 1, dst, s1, s2, 0xBB) }
pub fn vfmsub213sd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 2, 1, 0, 1, dst, s1, s2, 0xAB) }
pub fn vfmsub231sd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 1, dst, s1, base, disp, 0xBB) }
pub fn vfmsub213sd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) { emit_vex_rm(mut a, 2, 1, 0, 1, dst, s1, base, disp, 0xAB) }

pub fn vfmadd231pd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 2, 1, 1, 1, dst, s1, base, disp, 0xB8)
}

pub fn vfnmadd231pd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 2, 1, 1, 1, dst, s1, base, disp, 0xBC)
}

pub fn vmovupd_ym(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 1, 1, 0, dst, 0, base, disp, 0x10)
}

pub fn vmovupd_my(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 1, 1, 0, src, 0, base, disp, 0x11)
}

pub fn vmovupd_xm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 1, 0, 0, dst, 0, base, disp, 0x10)
}

pub fn vmovupd_mx(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_vex_rm(mut a, 1, 1, 0, 0, src, 0, base, disp, 0x11)
}

pub fn vbroadcastsd(mut a: X64Asm, dst: i64, src: i64) {
    emit_vex_rr(mut a, 2, 1, 1, 0, dst, 0, src, 0x19)
}

pub fn vbroadcastsd_ym(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 2, 1, 1, 0, dst, 0, base, disp, 0x19)
}

pub fn vmovddup_128(mut a: X64Asm, dst: i64, src: i64) {
    emit_vex_rr(mut a, 1, 3, 0, 0, dst, 0, src, 0x12)
}

pub fn vfnmadd231sd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_vex_rr(mut a, 2, 1, 0, 1, dst, s1, s2, 0xBD)
}

pub fn vfnmadd231pd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_vex_rr(mut a, 2, 1, 1, 1, dst, s1, s2, 0xBC)
}

pub fn vfnmadd231pd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_vex_rr(mut a, 2, 1, 0, 1, dst, s1, s2, 0xBC)
}

pub fn vcvtsi2sd_xr(mut a: X64Asm, dst_xmm: i64, s1_xmm: i64, src_gpr: i64) {
    emit_vex_rr(mut a, 1, 3, 0, 1, dst_xmm, s1_xmm, src_gpr, 0x2A)
}

pub fn vcvtsi2ss_xr(mut a: X64Asm, dst_xmm: i64, s1_xmm: i64, src_gpr: i64) {
    emit_vex_rr(mut a, 1, 2, 0, 1, dst_xmm, s1_xmm, src_gpr, 0x2A)
}

pub fn vcvttsd2si_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    emit_vex_rr(mut a, 1, 3, 0, 1, dst_gpr, 0, src_xmm, 0x2C)
}

pub fn vcvttss2si_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    emit_vex_rr(mut a, 1, 2, 0, 1, dst_gpr, 0, src_xmm, 0x2C)
}

pub fn vcvtsd2ss(mut a: X64Asm, dst: i64, s1: i64, src: i64) {
    emit_vex_rr(mut a, 1, 3, 0, 0, dst, s1, src, 0x5A)
}

pub fn vcvtss2sd(mut a: X64Asm, dst: i64, s1: i64, src: i64) {
    emit_vex_rr(mut a, 1, 2, 0, 0, dst, s1, src, 0x5A)
}

pub fn vucomisd(mut a: X64Asm, lhs: i64, rhs: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 0, lhs, 0, rhs, 0x2E)
}

pub fn vucomiss(mut a: X64Asm, lhs: i64, rhs: i64) {
    emit_vex_rr(mut a, 1, 0, 0, 0, lhs, 0, rhs, 0x2E)
}

pub fn vroundsd(mut a: X64Asm, dst: i64, s1: i64, src: i64, imm_mode: i64) {
    emit_vex_rr(mut a, 3, 1, 0, 0, dst, s1, src, 0x0B)
    a.code.push(imm_mode & 0xFF)
}

pub fn vmovq_xr(mut a: X64Asm, dst_xmm: i64, src_gpr: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 1, dst_xmm, 0, src_gpr, 0x6E)
}

pub fn vmovq_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 1, src_xmm, 0, dst_gpr, 0x7E)
}

pub fn vmovd_xr(mut a: X64Asm, dst_xmm: i64, src_gpr: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 0, dst_xmm, 0, src_gpr, 0x6E)
}

pub fn vmovd_rx(mut a: X64Asm, dst_gpr: i64, src_xmm: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 0, src_xmm, 0, dst_gpr, 0x7E)
}

// ---------------------------------------------------------------------------
// AVX / FMA3 Packed Double-Precision Float (256-bit default + 128-bit `_128`)
// ---------------------------------------------------------------------------

pub fn vaddpd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x58) }
pub fn vsubpd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x5C) }
pub fn vmulpd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x59) }
pub fn vmulpd_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 1, 1, 0, dst, s1, base, disp, 0x59)
}
pub fn vdivpd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x5E) }
pub fn vminpd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x5D) }
pub fn vmaxpd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x5F) }
pub fn vsqrtpd(mut a: X64Asm, dst: i64, src: i64)            { emit_vex_rr(mut a, 1, 1, 1, 0, dst, 0, src, 0x51) }
pub fn vfmadd231pd(mut a: X64Asm, dst: i64, s1: i64, s2: i64){ emit_vex_rr(mut a, 2, 1, 1, 1, dst, s1, s2, 0xB8) }

pub fn vaddpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x58) }
pub fn vsubpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x5C) }
pub fn vmulpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x59) }
pub fn vdivpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x5E) }
pub fn vminpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x5D) }
pub fn vmaxpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x5F) }
pub fn vsqrtpd_128(mut a: X64Asm, dst: i64, src: i64)            { emit_vex_rr(mut a, 1, 1, 0, 0, dst, 0, src, 0x51) }
pub fn vfmadd231pd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64){ emit_vex_rr(mut a, 2, 1, 0, 1, dst, s1, s2, 0xB8) }

pub fn vunpcklpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x14) }
pub fn vunpckhpd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)  { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x15) }
pub fn vinsertf128(mut a: X64Asm, dst_ymm: i64, s1_ymm: i64, s2_xmm: i64, lane: i64) {
    emit_vex_rr(mut a, 3, 1, 1, 0, dst_ymm, s1_ymm, s2_xmm, 0x18)
    a.code.push(lane & 1)
}

// ---------------------------------------------------------------------------
// AVX2 Packed Integer, Shuffle, Broadcast, Conversion & Lane Extraction
// ---------------------------------------------------------------------------

// VEX integer operations shared by the 128- and 256-bit selectors.
// `wide` controls VEX.L. The register forms have identical operand order.
pub fn vpcmpq(mut a: X64Asm, wide: bool, gt: bool, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 2, 1, if wide { 1 } else { 0 }, 0, dst, x, y, if gt { 0x37 } else { 0x29 })
}

pub fn vpcmpgtb(mut a: X64Asm, wide: bool, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, dst, x, y, 0x64)
}

pub fn vpaddusb(mut a: X64Asm, wide: bool, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, dst, x, y, 0xDC)
}

pub fn vpsubusb(mut a: X64Asm, wide: bool, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, dst, x, y, 0xD8)
}

pub fn vpmullw(mut a: X64Asm, wide: bool, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, dst, x, y, 0xD5)
}

pub fn vpmulhuw(mut a: X64Asm, wide: bool, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, dst, x, y, 0xE4)
}

pub fn vpshufd_128(mut a: X64Asm, dst: i64, src: i64, imm: i64) {
    emit_vex_rr(mut a, 1, 1, 0, 0, dst, 0, src, 0x70)
    a.code.push(imm & 0xFF)
}

pub fn vpalignr_128(mut a: X64Asm, dst: i64, hi: i64, lo: i64, imm: i64) {
    emit_vex_rr(mut a, 3, 1, 0, 0, dst, hi, lo, 0x0F)
    a.code.push(imm & 0xFF)
}

pub fn vpshiftw(mut a: X64Asm, wide: bool, left: bool, dst: i64, x: i64, bits: i64) {
    // The immediate-shift group encodes the destination in VEX.vvvv.
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, if left { 6 } else { 2 }, dst, x, 0x71)
    a.code.push(bits & 255)
}

// Immediate packed shifts: VPSLLD/VPSRLD/VPSRAD (0x72) and VPSLLQ/VPSRLQ (0x73).
pub fn vpshiftd_imm(mut a: X64Asm, wide: bool, left: bool, arith: bool, dst: i64, x: i64, bits: i64) {
    let ext = if left { 6 } else if arith { 4 } else { 2 }
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, ext, dst, x, 0x72)
    a.code.push(bits & 255)
}

pub fn vpshiftq_imm(mut a: X64Asm, wide: bool, left: bool, dst: i64, x: i64, bits: i64) {
    let ext = if left { 6 } else { 2 }
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, ext, dst, x, 0x73)
    a.code.push(bits & 255)
}

// Per-lane AVX2 shifts: VPSLLV{D,Q}, VPSRLV{D,Q}, VPSRAVD.
pub fn vpshiftv(mut a: X64Asm, wide: bool, qword: bool, left: bool, arith: bool,
                dst: i64, x: i64, counts: i64) {
    let opcode = if left { 0x47 } else if arith { 0x46 } else { 0x45 }
    emit_vex_rr(mut a, 2, 1, if wide { 1 } else { 0 }, if qword { 1 } else { 0 },
        dst, x, counts, opcode)
}

pub fn vmovmskpd(mut a: X64Asm, wide: bool, dst: i64, x: i64) {
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, dst, 0, x, 0x50)
}

pub fn vpmovwd(mut a: X64Asm, wide: bool, signed: bool, dst: i64, x: i64) {
    emit_vex_rr(mut a, 2, 1, if wide { 1 } else { 0 }, 0, dst, 0, x, if signed { 0x23 } else { 0x33 })
}

pub fn vpsadbw(mut a: X64Asm, wide: bool, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 1, 1, if wide { 1 } else { 0 }, 0, dst, x, y, 0xF6)
}

pub fn vpmovsxdq(mut a: X64Asm, dst: i64, src: i64) {
    emit_vex_rr(mut a, 2, 1, 1, 0, dst, 0, src, 0x25)
}

pub fn vpmovbw(mut a: X64Asm, signed: bool, dst: i64, x: i64) {
    emit_vex_rr(mut a, 2, 1, 1, 0, dst, 0, x, if signed { 0x20 } else { 0x30 })
}

pub fn vcvtdq2ps(mut a: X64Asm, wide: bool, dst: i64, x: i64) {
    emit_vex_rr(mut a, 1, 0, if wide { 1 } else { 0 }, 0, dst, 0, x, 0x5B)
}

pub fn vcvttps2dq(mut a: X64Asm, wide: bool, dst: i64, x: i64) {
    emit_vex_rr(mut a, 1, 2, if wide { 1 } else { 0 }, 0, dst, 0, x, 0x5B)
}

pub fn vinserti128(mut a: X64Asm, dst: i64, x: i64, y: i64, lane: i64) {
    emit_vex_rr(mut a, 3, 1, 1, 0, dst, x, y, 0x38)
    a.code.push(lane & 1)
}

pub fn vpackusdw(mut a: X64Asm, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 2, 1, 1, 0, dst, x, y, 0x2B)
}

pub fn vpackuswb(mut a: X64Asm, dst: i64, x: i64, y: i64) {
    emit_vex_rr(mut a, 1, 1, 1, 0, dst, x, y, 0x67)
}

pub fn vpermq(mut a: X64Asm, dst: i64, src: i64, imm: i64) {
    emit_vex_rr(mut a, 3, 1, 1, 1, dst, 0, src, 0)
    a.code.push(imm & 255)
}

pub fn vshufps_128(mut a: X64Asm, dst: i64, x: i64, y: i64, imm: i64) {
    emit_vex_rr(mut a, 1, 0, 0, 0, dst, x, y, 0xC6)
    a.code.push(imm & 255)
}

pub fn vpaddb(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xFC) }
pub fn vpaddd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xFE) }
pub fn vpaddq(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xD4) }
pub fn vpaddq_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 1, 1, 0, dst, s1, base, disp, 0xD4)
}
pub fn vpsubb(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xF8) }
pub fn vpsubd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xFA) }
pub fn vpsubq(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xFB) }
pub fn vpmulld(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 1, 0, dst, s1, s2, 0x40) }
pub fn vpand(mut a: X64Asm, dst: i64, s1: i64, s2: i64)      { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xDB) }
pub fn vpor(mut a: X64Asm, dst: i64, s1: i64, s2: i64)       { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xEB) }
pub fn vpxor(mut a: X64Asm, dst: i64, s1: i64, s2: i64)      { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xEF) }
pub fn vpcmpeqb(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x74) }
pub fn vpcmpeqd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x76) }
pub fn vpcmpgtd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0x66) }
pub fn vpminub(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xDA) }
pub fn vpmaxub(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xDE) }
pub fn vpminsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 1, 0, dst, s1, s2, 0x39) }
pub fn vpmaxsd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 1, 0, dst, s1, s2, 0x3D) }
pub fn vpmaddubsw(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 2, 1, 1, 0, dst, s1, s2, 0x04) }
pub fn vpmaddwd(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 1, 0, dst, s1, s2, 0xF5) }
pub fn vpshufb(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 1, 0, dst, s1, s2, 0x00) }
pub fn vpmovmskb(mut a: X64Asm, dst_gpr: i64, src_ymm: i64)  { emit_vex_rr(mut a, 1, 1, 1, 0, dst_gpr, 0, src_ymm, 0xD7) }

pub fn vpblendvb(mut a: X64Asm, dst: i64, s1: i64, s2: i64, mask: i64) {
    emit_vex_rr(mut a, 3, 1, 1, 0, dst, s1, s2, 0x4C)
    a.code.push((mask & 15) << 4)
}

pub fn vpbroadcastb(mut a: X64Asm, dst_ymm: i64, src_xmm: i64) { emit_vex_rr(mut a, 2, 1, 1, 0, dst_ymm, 0, src_xmm, 0x78) }
pub fn vpbroadcastd(mut a: X64Asm, dst_ymm: i64, src_xmm: i64) { emit_vex_rr(mut a, 2, 1, 1, 0, dst_ymm, 0, src_xmm, 0x58) }
pub fn vpbroadcastq(mut a: X64Asm, dst_ymm: i64, src_xmm: i64) { emit_vex_rr(mut a, 2, 1, 1, 0, dst_ymm, 0, src_xmm, 0x59) }
pub fn vbroadcastss(mut a: X64Asm, dst_ymm: i64, src_xmm: i64) { emit_vex_rr(mut a, 2, 1, 1, 0, dst_ymm, 0, src_xmm, 0x18) }
pub fn vbroadcastss_m(mut a: X64Asm, dst_ymm: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 2, 1, 1, 0, dst_ymm, 0, base, disp, 0x18)
}

pub fn vpmovsxbd(mut a: X64Asm, dst_ymm: i64, src_xmm: i64) { emit_vex_rr(mut a, 2, 1, 1, 0, dst_ymm, 0, src_xmm, 0x21) }
pub fn vpmovzxbd(mut a: X64Asm, dst_ymm: i64, src_xmm: i64) { emit_vex_rr(mut a, 2, 1, 1, 0, dst_ymm, 0, src_xmm, 0x31) }

// F16C Half-Precision Float Conversions (8 lanes for 256-bit)
pub fn vcvtph2ps(mut a: X64Asm, dst_ymm: i64, src_xmm: i64) {
    emit_vex_rr(mut a, 2, 1, 1, 0, dst_ymm, 0, src_xmm, 0x13)
}

pub fn vcvtps2ph(mut a: X64Asm, dst_xmm: i64, src_ymm: i64, imm_round: i64) {
    // MR encoding: ModRM.reg = src_ymm, ModRM.rm = dst_xmm
    emit_vex_rr(mut a, 3, 1, 1, 0, src_ymm, 0, dst_xmm, 0x1D)
    a.code.push(imm_round & 0xFF)
}

// 128-bit Lane Extraction from 256-bit YMM
pub fn vextracti128(mut a: X64Asm, dst_xmm: i64, src_ymm: i64, lane: i64) {
    // MR encoding: ModRM.reg = src_ymm, ModRM.rm = dst_xmm
    emit_vex_rr(mut a, 3, 1, 1, 0, src_ymm, 0, dst_xmm, 0x39)
    a.code.push(lane & 1)
}

pub fn vextracti128_m(mut a: X64Asm, base: i64, disp: i64, src_ymm: i64, lane: i64) {
    emit_vex_rm(mut a, 3, 1, 1, 0, src_ymm, 0, base, disp, 0x39)
    a.code.push(lane & 1)
}

pub fn vextractf128(mut a: X64Asm, dst_xmm: i64, src_ymm: i64, lane: i64) {
    // MR encoding: ModRM.reg = src_ymm, ModRM.rm = dst_xmm
    emit_vex_rr(mut a, 3, 1, 1, 0, src_ymm, 0, dst_xmm, 0x19)
    a.code.push(lane & 1)
}

pub fn vzeroupper(mut a: X64Asm) {
    a.code.push(0xC5); a.code.push(0xF8); a.code.push(0x77)
}

// 128-bit VEX Packed Integer & Conversion Counterparts
pub fn vpaddb_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xFC) }
pub fn vpaddd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xFE) }
pub fn vpaddd_128_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64) {
    emit_vex_rm(mut a, 1, 1, 0, 0, dst, s1, base, disp, 0xFE)
}
pub fn vpaddq_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xD4) }
pub fn vpsubb_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xF8) }
pub fn vpsubd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xFA) }
pub fn vpsubq_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)     { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xFB) }
pub fn vpmulld_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 0, 0, dst, s1, s2, 0x40) }
pub fn vpand_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)      { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xDB) }
pub fn vpor_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)       { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xEB) }
pub fn vpxor_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)      { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xEF) }
pub fn vpcmpeqb_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x74) }
pub fn vpcmpeqd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x76) }
pub fn vpcmpgtd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0x66) }
pub fn vpminub_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xDA) }
pub fn vpmaxub_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xDE) }
pub fn vpminsd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 0, 0, dst, s1, s2, 0x39) }
pub fn vpmaxsd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 0, 0, dst, s1, s2, 0x3D) }
pub fn vpmaddubsw_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64) { emit_vex_rr(mut a, 2, 1, 0, 0, dst, s1, s2, 0x04) }
pub fn vpmaddwd_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)   { emit_vex_rr(mut a, 1, 1, 0, 0, dst, s1, s2, 0xF5) }
pub fn vpshufb_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64)    { emit_vex_rr(mut a, 2, 1, 0, 0, dst, s1, s2, 0x00) }
pub fn vpmovmskb_128(mut a: X64Asm, dst_gpr: i64, src_xmm: i64)  { emit_vex_rr(mut a, 1, 1, 0, 0, dst_gpr, 0, src_xmm, 0xD7) }
pub fn vpbroadcastb_128(mut a: X64Asm, dst: i64, src: i64)       { emit_vex_rr(mut a, 2, 1, 0, 0, dst, 0, src, 0x78) }
pub fn vpbroadcastd_128(mut a: X64Asm, dst: i64, src: i64)       { emit_vex_rr(mut a, 2, 1, 0, 0, dst, 0, src, 0x58) }
pub fn vpbroadcastq_128(mut a: X64Asm, dst: i64, src: i64)       { emit_vex_rr(mut a, 2, 1, 0, 0, dst, 0, src, 0x59) }
pub fn vbroadcastss_128(mut a: X64Asm, dst: i64, src: i64)       { emit_vex_rr(mut a, 2, 1, 0, 0, dst, 0, src, 0x18) }
pub fn vpmovsxbd_128(mut a: X64Asm, dst: i64, src: i64)          { emit_vex_rr(mut a, 2, 1, 0, 0, dst, 0, src, 0x21) }
pub fn vpmovzxbd_128(mut a: X64Asm, dst: i64, src: i64)          { emit_vex_rr(mut a, 2, 1, 0, 0, dst, 0, src, 0x31) }
pub fn vcvtph2ps_128(mut a: X64Asm, dst: i64, src: i64)          { emit_vex_rr(mut a, 2, 1, 0, 0, dst, 0, src, 0x13) }

pub fn vpblendvb_128(mut a: X64Asm, dst: i64, s1: i64, s2: i64, mask: i64) {
    emit_vex_rr(mut a, 3, 1, 0, 0, dst, s1, s2, 0x4C)
    a.code.push((mask & 15) << 4)
}

pub fn vcvtps2ph_128(mut a: X64Asm, dst_xmm: i64, src_xmm: i64, imm_round: i64) {
    emit_vex_rr(mut a, 3, 1, 0, 0, src_xmm, 0, dst_xmm, 0x1D)
    a.code.push(imm_round & 0xFF)
}

// ---------------------------------------------------------------------------
// Hardware Crypto (128-bit XMM: AES-NI, PCLMULQDQ, SHA-NI)
// ---------------------------------------------------------------------------

pub fn aesenc(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xDC)
    emit_modrm_rr(mut a, dst, src)
}

pub fn aesenclast(mut a: X64Asm, dst: i64, src: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xDD)
    emit_modrm_rr(mut a, dst, src)
}

pub fn aeskeygenassist(mut a: X64Asm, dst: i64, src: i64, rcon: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x3A); a.code.push(0xDF)
    emit_modrm_rr(mut a, dst, src)
    a.code.push(rcon & 0xFF)
}

pub fn pclmulqdq(mut a: X64Asm, dst: i64, src: i64, imm8: i64) {
    a.code.push(0x66)
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x3A); a.code.push(0x44)
    emit_modrm_rr(mut a, dst, src)
    a.code.push(imm8 & 0xFF)
}

// SHA-NI (NP 0F 38 CB/CC/CD /r — NO 0x66 prefix!)
pub fn sha256rnds2(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xCB)
    emit_modrm_rr(mut a, dst, src)
}

pub fn sha256msg1(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xCC)
    emit_modrm_rr(mut a, dst, src)
}

pub fn sha256msg2(mut a: X64Asm, dst: i64, src: i64) {
    emit_rex_opt(mut a, 0, dst, 0, src, false)
    a.code.push(0x0F); a.code.push(0x38); a.code.push(0xCD)
    emit_modrm_rr(mut a, dst, src)
}

// ---------------------------------------------------------------------------
// XGETBV & AVX-512 EVEX 512-bit Primitives (runtime CPUID+XGETBV guarded)
// ---------------------------------------------------------------------------

pub fn xgetbv(mut a: X64Asm) {
    a.code.push(0x0F); a.code.push(0x01); a.code.push(0xD0)
}

fn emit_evex512(mut a: X64Asm, map: i64, pp: i64, w: i64, reg: i64, x_bit: i64, b_bit: i64, vvvv: i64) {
    let r = ((reg >> 3) & 1) ^ 1
    let rp = ((reg >> 4) & 1) ^ 1
    let x = (x_bit & 1) ^ 1
    let b = (b_bit & 1) ^ 1
    let vp = ((vvvv >> 4) & 1) ^ 1
    let vv = (vvvv & 15) ^ 15
    a.code.push(0x62)
    a.code.push((r << 7) | (x << 6) | (b << 5) | (rp << 4) | (map & 7))
    a.code.push(((w & 1) << 7) | (vv << 3) | 4 | (pp & 3))
    a.code.push((2 << 5) | (vp << 3))
}

fn emit_evex512_rr(mut a: X64Asm, map: i64, pp: i64, w: i64, reg: i64, vvvv: i64, rm: i64, op: i64) {
    emit_evex512(mut a, map, pp, w, reg, (rm >> 4) & 1, (rm >> 3) & 1, vvvv)
    a.code.push(op & 0xFF)
    emit_modrm_rr(mut a, reg, rm)
}

fn emit_evex512_rm(
    mut a: X64Asm,
    map: i64,
    pp: i64,
    w: i64,
    reg: i64,
    vvvv: i64,
    base: i64,
    disp: i64,
    op: i64,
    disp8_scale: i64,
) {
    emit_evex512(mut a, map, pp, w, reg, 0, (base >> 3) & 1, vvvv)
    a.code.push(op & 0xFF)
    let reg_low = reg & 7
    let base_low = base & 7
    if disp == 0 && base_low != 5 {
        a.code.push((reg_low << 3) | base_low)
        if base_low == 4 { a.code.push(0x24) }
    } else if (disp % disp8_scale == 0) && (disp / disp8_scale >= -128) && (disp / disp8_scale <= 127) {
        a.code.push(0x40 | (reg_low << 3) | base_low)
        if base_low == 4 { a.code.push(0x24) }
        a.code.push((disp / disp8_scale) & 0xFF)
    } else {
        a.code.push(0x80 | (reg_low << 3) | base_low)
        if base_low == 4 { a.code.push(0x24) }
        emit_u32(mut a, disp)
    }
}

pub fn z_vmovdqu64_rm(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_evex512_rm(mut a, 1, 2, 1, dst, 0, base, disp, 0x6F, 64)
}

pub fn z_vmovdqu64_mr(mut a: X64Asm, base: i64, disp: i64, src: i64) {
    emit_evex512_rm(mut a, 1, 2, 1, src, 0, base, disp, 0x7F, 64)
}

pub fn z_vmovdqu64_rr(mut a: X64Asm, dst: i64, src: i64) {
    emit_evex512_rr(mut a, 1, 2, 1, dst, 0, src, 0x6F)
}

pub fn z_vbroadcasti32x4_m(mut a: X64Asm, dst: i64, base: i64, disp: i64) {
    emit_evex512_rm(mut a, 2, 1, 0, dst, 0, base, disp, 0x5A, 16)
}

pub fn z_vpbroadcastd_r32(mut a: X64Asm, dst: i64, src_gpr: i64) {
    emit_evex512_rr(mut a, 2, 1, 0, dst, 0, src_gpr, 0x7C)
}

pub fn z_vpclmulqdq(mut a: X64Asm, dst: i64, s1: i64, s2: i64, imm: i64) {
    emit_evex512_rr(mut a, 3, 1, 0, dst, s1, s2, 0x44)
    a.code.push(imm & 0xFF)
}

pub fn z_vpternlogq_m(mut a: X64Asm, dst: i64, s1: i64, base: i64, disp: i64, imm: i64) {
    emit_evex512_rm(mut a, 3, 1, 1, dst, s1, base, disp, 0x25, 64)
    a.code.push(imm & 0xFF)
}

pub fn z_vpxorq(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_evex512_rr(mut a, 1, 1, 1, dst, s1, s2, 0xEF)
}

pub fn z_vpandq(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_evex512_rr(mut a, 1, 1, 1, dst, s1, s2, 0xDB)
}

pub fn z_vporq(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_evex512_rr(mut a, 1, 1, 1, dst, s1, s2, 0xEB)
}

pub fn z_vpermb(mut a: X64Asm, dst: i64, idx: i64, src: i64) {
    emit_evex512_rr(mut a, 2, 1, 0, dst, idx, src, 0x8D)
}

pub fn z_vpermi2b(mut a: X64Asm, dst_idx: i64, tbl0: i64, tbl1: i64) {
    emit_evex512_rr(mut a, 2, 1, 0, dst_idx, tbl0, tbl1, 0x75)
}

pub fn z_vpmulhuw(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_evex512_rr(mut a, 1, 1, 0, dst, s1, s2, 0xE4)
}

pub fn z_vpmullw(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_evex512_rr(mut a, 1, 1, 0, dst, s1, s2, 0xD5)
}

pub fn z_vpmaddubsw(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_evex512_rr(mut a, 2, 1, 0, dst, s1, s2, 0x04)
}

pub fn z_vpmaddwd(mut a: X64Asm, dst: i64, s1: i64, s2: i64) {
    emit_evex512_rr(mut a, 1, 1, 0, dst, s1, s2, 0xF5)
}

pub fn z_vpmovb2m(mut a: X64Asm, dst_k: i64, src_zmm: i64) {
    emit_evex512_rr(mut a, 2, 2, 0, dst_k, 0, src_zmm, 0x29)
}

pub fn kmovq_rk(mut a: X64Asm, dst_gpr: i64, src_k: i64) {
    vex3_c4(mut a, 1, 3, 0, 1, (dst_gpr >> 3) & 1, 0, (src_k >> 3) & 1, 0)
    a.code.push(0x93)
    emit_modrm_rr(mut a, dst_gpr, src_k)
}
