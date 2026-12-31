// Tests for AArch64 register-allocation and instruction-selection optimizations.
// Verifies exact emitted AArch64 instruction encodings on every host and executes
// generated ELF binaries on Linux ARM64 or via qemu-aarch64-static when present.
use std.fs
use std.str
use std.sys
use std.time
use compiler.mir.*
use compiler.arm64_enc.*
use compiler.arm64_regalloc.*
use compiler.arm64_isel.*
use compiler.arm64_elf.*

fn emit_v(mut m: MirMod, bb: i64, op: i64, ty: i64, sub: i64,
          a: i64, b: i64, c: i64, imm: i64) -> i64 {
    let v = mir_new_vreg(mut m, ty)
    let _ = mir_emit(mut m, bb, op, ty, sub, v, a, b, c, imm)
    v
}

fn ci64(mut m: MirMod, bb: i64, n: i64) -> i64 {
    emit_v(mut m, bb, MOP_CONST_I64, MT_I64, 0, -1, -1, -1, n)
}

fn bin(mut m: MirMod, bb: i64, op: i64, a: i64, b: i64) -> i64 {
    emit_v(mut m, bb, op, MT_I64, 0, a, b, -1, 0)
}

fn ret_v(mut m: MirMod, bb: i64, v: i64) {
    let _ = mir_emit(mut m, bb, MOP_RET, MT_VOID, 0, -1, v, -1, -1, 0)
}

fn require_eq(mut m: MirMod, bb: i64, got: i64, want: i64) -> i64 {
    let fail = mir_add_bb(mut m, m.bb_fn[bb])
    let next = mir_add_bb(mut m, m.bb_fn[bb])
    let exp = ci64(mut m, bb, want)
    let _ = mir_emit(mut m, bb, MOP_BR_ICMP, MT_VOID, CC_EQ, -1, got, exp, -1, mir_pack_bb_pair(next, fail))
    ret_v(mut m, fail, ci64(mut m, fail, fail))
    next
}

fn has_word_masked(a: Arm64Asm, start: i64, stop: i64, mask: i64, expect: i64) -> bool {
    var pos = start
    while pos + 4 <= stop {
        if (a.code.read_u32_le(pos) & mask) == expect { return true }
        pos += 4
    }
    false
}

fn count_word_masked(a: Arm64Asm, start: i64, stop: i64, mask: i64, expect: i64) -> i64 {
    var n = 0
    var pos = start
    while pos + 4 <= stop {
        if (a.code.read_u32_le(pos) & mask) == expect { n += 1 }
        pos += 4
    }
    n
}

fn run_elf(m: MirMod, entry: i64, expected: i64) with fs.Write {
    let err = mir_verify(m)
    assert(str.len(err) == 0, err)
    var darwin = arm64_new()
    assert(arm64_codegen(mut darwin, m, true), darwin.error)
    var code = arm64_new()
    assert(arm64_codegen(mut code, m, false), code.error)
    let image = arm64_elf_link_bytes(m, mut code, entry, -1)
    assert(image.len() > 0, code.error)
    var argv = StrVec.new()
    if sys.os() != "linux" || sys.arch() != "aarch64" {
        var emu = sys.find_in_path("qemu-aarch64-static")
        if emu == "" { emu = sys.find_in_path("qemu-aarch64") }
        if emu == "" {
            println("  skipped execution (qemu-aarch64 unavailable)")
            return
        }
        argv.push(emu)
    }
    let path = fs.path_join(sys.temp_dir(), "grace_a64_isel_" + str.from_i64(sys.pid()) + "_" + str.from_i64(time.now_ns()))
    assert fs.write_bytes(path, image)
    defer { let _ = fs.remove(path) }
    assert fs.chmod_exec(path)
    argv.push(path)
    let rc = sys.exec_capture(argv)
    if rc != expected { println("unexpected AArch64 exit " + str.from_i64(rc) + " expected " + str.from_i64(expected)) }
    assert rc == expected
}

test "arm64 regalloc zero-copy PHI back-edge coalescing, loop constant hoisting, and MADD fusion" {
    var m = mir_new()
    let fid = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    let entry = mir_add_bb(mut m, fid)
    let hdr = mir_add_bb(mut m, fid)
    let body = mir_add_bb(mut m, fid)
    let done = mir_add_bb(mut m, fid)

    let init_n = ci64(mut m, entry, 10)
    let init_s = ci64(mut m, entry, 42)
    let mult = ci64(mut m, entry, 1103515245)
    let addend = ci64(mut m, entry, 12345)
    let mask31 = ci64(mut m, entry, 0x7fffffff)
    let zero = ci64(mut m, entry, 0)
    let one = ci64(mut m, entry, 1)
    let _ = mir_emit(mut m, entry, MOP_JMP, MT_VOID, 0, -1, -1, -1, -1, hdr)

    let n_phi = mir_new_vreg(mut m, MT_I64)
    let s_phi = mir_new_vreg(mut m, MT_I64)
    let n_next = mir_new_vreg(mut m, MT_I64)
    let s_next = mir_new_vreg(mut m, MT_I64)
    var preds = Vec[i64].new()
    preds.push(entry)
    preds.push(body)
    var n_vals = Vec[i64].new()
    n_vals.push(init_n)
    n_vals.push(n_next)
    let _ = mir_emit_phi(mut m, hdr, MT_I64, n_phi, preds, n_vals)
    var s_vals = Vec[i64].new()
    s_vals.push(init_s)
    s_vals.push(s_next)
    let _ = mir_emit_phi(mut m, hdr, MT_I64, s_phi, preds, s_vals)
    let _ = mir_emit(mut m, hdr, MOP_BR_ICMP, MT_VOID, CC_SGT, -1, n_phi, zero, -1, mir_pack_bb_pair(body, done))

    let prod = bin(mut m, body, MOP_MUL, s_phi, mult)
    let sum = bin(mut m, body, MOP_ADD, prod, addend)
    let _ = mir_emit(mut m, body, MOP_AND, MT_I64, 0, s_next, sum, mask31, -1, 0)
    let _ = mir_emit(mut m, body, MOP_SUB, MT_I64, 0, n_next, n_phi, one, -1, 0)
    let _ = mir_emit(mut m, body, MOP_JMP, MT_VOID, 0, -1, -1, -1, -1, hdr)

    let res = bin(mut m, done, MOP_AND, s_phi, ci64(mut m, done, 127))
    ret_v(mut m, done, res)

    let cfg = mir_analyze_cfg(m, fid, CFG_LOOPS)
    var ra = arm64_regalloc_new(m)
    arm64_regalloc_into(m, cfg, mut ra)
    // Back-edge values must reuse their PHI registers directly (zero back-edge MOVs)
    assert ra.reg[n_phi] >= 9 && ra.reg[n_next] == ra.reg[n_phi]
    assert ra.reg[s_phi] >= 9 && ra.reg[s_next] == ra.reg[s_phi]
    // Hoisted non-foldable loop constants stay in registers with zero spills
    assert ra.reg[mult] >= 9 && ra.reg[addend] >= 9
    assert ra.frame_size == 0

    var a = arm64_new()
    assert(arm64_codegen(mut a, m, false), a.error)
    // Frameless leaf (no STP x29, x30, [sp, #-16]!)
    assert !has_word_masked(a, 0, a.code.len(), 0xFFFFFFFF, 0xA9BF7BFD)
    // MUL + ADD fused into MADD (opcode 0x9B000000 with Ra != 31)
    assert has_word_masked(a, 0, a.code.len(), 0xFFE08000, 0x9B000000)

    var expect = 42
    var step = 0
    while step < 10 {
        expect = (expect * 1103515245 + 12345) & 0x7fffffff
        step += 1
    }
    run_elf(m, fid, expect & 127)
}

test "arm64 TST+CSEL, ICMP+SELECT chain with XZR, CBZ/CBNZ, and TBZ/TBNZ fusion" {
    var m = mir_new()
    let fid = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    var bb = mir_add_bb(mut m, fid)

    // 1. Collatz-style `MOP_AND(x, 1)` + `MOP_ICMP(0, CC_EQ)` + `MOP_SELECT` -> TST + CSEL
    let x = bin(mut m, bb, MOP_ADD, ci64(mut m, bb, 26), ci64(mut m, bb, 1)) // 27 (odd)
    let even_v = bin(mut m, bb, MOP_ASHR, x, ci64(mut m, bb, 1))
    let odd_v = bin(mut m, bb, MOP_ADD, bin(mut m, bb, MOP_MUL, x, ci64(mut m, bb, 3)), ci64(mut m, bb, 1))
    let bit0 = bin(mut m, bb, MOP_AND, x, ci64(mut m, bb, 1))
    let is_even = emit_v(mut m, bb, MOP_ICMP, MT_BOOL, CC_EQ, bit0, ci64(mut m, bb, 0), -1, 0)
    let next_x = emit_v(mut m, bb, MOP_SELECT, MT_I64, 0, is_even, even_v, odd_v, 0)
    bb = require_eq(mut m, bb, next_x, 82)

    // 2. `MOP_ICMP` + consecutive 2-SELECT chain (including constant 0 -> XZR!)
    let c = emit_v(mut m, bb, MOP_ICMP, MT_BOOL, CC_SGT, next_x, ci64(mut m, bb, 50), -1, 0)
    let s1 = emit_v(mut m, bb, MOP_SELECT, MT_I64, 0, c, ci64(mut m, bb, 19), ci64(mut m, bb, 0), 0)
    let s2 = emit_v(mut m, bb, MOP_SELECT, MT_I64, 0, c, ci64(mut m, bb, 0), ci64(mut m, bb, 99), 0)
    bb = require_eq(mut m, bb, s1, 19)
    bb = require_eq(mut m, bb, s2, 0)

    // 3. `MOP_AND(v, 1 << 5)` + `MOP_BR_ICMP(0, CC_NE)` -> TBNZ #5
    let bit5 = bin(mut m, bb, MOP_AND, ci64(mut m, bb, 0x24), ci64(mut m, bb, 32))
    let hit = mir_add_bb(mut m, fid)
    let miss = mir_add_bb(mut m, fid)
    let _ = mir_emit(mut m, bb, MOP_BR_ICMP, MT_VOID, CC_NE, -1, bit5, ci64(mut m, bb, 0), -1, mir_pack_bb_pair(hit, miss))
    ret_v(mut m, miss, ci64(mut m, miss, 99))

    // 4. `MOP_BR_ICMP(s2, 0, CC_EQ)` -> CBZ
    let ok = mir_add_bb(mut m, fid)
    let bad = mir_add_bb(mut m, fid)
    let _ = mir_emit(mut m, hit, MOP_BR_ICMP, MT_VOID, CC_EQ, -1, s2, ci64(mut m, hit, 0), -1, mir_pack_bb_pair(ok, bad))
    ret_v(mut m, bad, ci64(mut m, bad, 98))
    ret_v(mut m, ok, ci64(mut m, ok, 42))

    var a = arm64_new()
    assert(arm64_codegen(mut a, m, false), a.error)
    // TST x, #1 (ANDS xzr, x, #1 -> 0xF240001F with rn bits masked)
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFC1F, 0xF240001F)
    // Zero CSET instructions emitted (0x9A9F07E0 with cond+rd masked)
    assert count_word_masked(a, 0, a.code.len(), 0xFFFF0FE0, 0x9A9F07E0) == 0
    // TBZ/TBNZ emitted for bit 5
    assert has_word_masked(a, 0, a.code.len(), 0x7E000000, 0x36000000)
    // CBZ/CBNZ emitted for s2 == 0
    assert has_word_masked(a, 0, a.code.len(), 0x7E000000, 0x34000000)

    run_elf(m, fid, 42)
}

test "arm64 NEON immediate shifts, MOVI splats, zero-fold VBLEND/VCMP, and direct TBL" {
    var m = mir_new()
    let fid = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    var bb = mir_add_bb(mut m, fid)

    // Constant splat using MOVI
    let base = emit_v(mut m, bb, MOP_VSPLAT, MT_V256, VSUB_I32X8, ci64(mut m, bb, 0x0F00), -1, -1, 0)
    // Shift counts that must fold completely into SHL/SSHR/USHR imm (dead vsplats!)
    let sh4 = emit_v(mut m, bb, MOP_VSPLAT, MT_V256, VSUB_I32X8, ci64(mut m, bb, 4), -1, -1, 0)
    let sh8 = emit_v(mut m, bb, MOP_VSPLAT, MT_V256, VSUB_I32X8, ci64(mut m, bb, 8), -1, -1, 0)
    let shifted_r = emit_v(mut m, bb, MOP_VSHR, MT_V256, VSUB_I32X8, base, sh8, -1, 0)   // USHR #8 -> 15
    let shifted_l = emit_v(mut m, bb, MOP_VSHL, MT_V256, VSUB_I32X8, shifted_r, sh4, -1, 0) // SHL #4 -> 240
    let neg_v = emit_v(mut m, bb, MOP_VSPLAT, MT_V128, VSUB_I32X4, ci64(mut m, bb, -1), -1, -1, 0)
    let sh2 = emit_v(mut m, bb, MOP_VSPLAT, MT_V128, VSUB_I32X4, ci64(mut m, bb, 2), -1, -1, 0)
    let sar_v = emit_v(mut m, bb, MOP_VSHR, MT_V128, VSUB_I32X4, neg_v, sh2, -1, 1)      // SSHR #2 -> -1

    // Zero-fold VCMP (`CMEQ #0`) and VBLEND (`AND` / `BIC`)
    let v0 = emit_v(mut m, bb, MOP_VSPLAT, MT_V128, VSUB_U8X16, ci64(mut m, bb, 0), -1, -1, 0)
    let v7 = emit_v(mut m, bb, MOP_VSPLAT, MT_V128, VSUB_U8X16, ci64(mut m, bb, 7), -1, -1, 0)
    let v13 = emit_v(mut m, bb, MOP_VSPLAT, MT_V128, VSUB_U8X16, ci64(mut m, bb, 13), -1, -1, 0)
    let m_eq0 = emit_v(mut m, bb, MOP_VCMP, MT_V128, VSUB_U8X16, v7, v0, -1, CC_EQ)
    let b_and = emit_v(mut m, bb, MOP_VBLEND, MT_V128, VSUB_U8X16, m_eq0, v13, v0, 0) // 0
    let b_bic = emit_v(mut m, bb, MOP_VBLEND, MT_V128, VSUB_U8X16, m_eq0, v0, v13, 0) // 13

    // Direct TBL shuffle when index is masked by splat(15)
    let v15 = emit_v(mut m, bb, MOP_VSPLAT, MT_V128, VSUB_U8X16, ci64(mut m, bb, 15), -1, -1, 0)
    let idx = emit_v(mut m, bb, MOP_VAND, MT_V128, VSUB_U8X16, b_bic, v15, -1, 0)
    let tbl_res = emit_v(mut m, bb, MOP_VSHUF, MT_V128, VSUB_U8X16, v7, idx, -1, 0)

    let l0 = emit_v(mut m, bb, MOP_VEXTRACT, MT_I64, VSUB_I32X8, shifted_l, -1, -1, 7)
    bb = require_eq(mut m, bb, l0, 240)
    let l1 = emit_v(mut m, bb, MOP_VEXTRACT, MT_I64, VSUB_I32X4, sar_v, -1, -1, 0)
    bb = require_eq(mut m, bb, l1, -1)
    let l2 = emit_v(mut m, bb, MOP_VEXTRACT, MT_I64, VSUB_U8X16, b_and, -1, -1, 0)
    bb = require_eq(mut m, bb, l2, 0)
    let l3 = emit_v(mut m, bb, MOP_VEXTRACT, MT_I64, VSUB_U8X16, b_bic, -1, -1, 0)
    bb = require_eq(mut m, bb, l3, 13)
    let l4 = emit_v(mut m, bb, MOP_VEXTRACT, MT_I64, VSUB_U8X16, tbl_res, -1, -1, 0)
    bb = require_eq(mut m, bb, l4, 7)
    ret_v(mut m, bb, ci64(mut m, bb, 55))

    let cfg = mir_analyze_cfg(m, fid, CFG_LOOPS)
    var ra = arm64_regalloc_new(m)
    arm64_regalloc_into(m, cfg, mut ra)
    // Folded shift splats and zero splat must be dead (zero reg, zero spill)
    assert ra.vreg_flags[sh4] == A64_VF_DEAD_VSPLAT
    assert ra.vreg_flags[sh8] == A64_VF_DEAD_VSPLAT
    assert ra.vreg_flags[sh2] == A64_VF_DEAD_VSPLAT
    assert ra.vreg_flags[v0] == A64_VF_DEAD_VSPLAT

    var a = arm64_new()
    assert(arm64_codegen(mut a, m, false), a.error)
    // Immediate USHR/SSHR/SHL emitted, and ZERO variable SSHL/USHL (0x4E204400 / 0x6E204400)
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFC00, 0x6F380400) // USHR .4s, #8
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFC00, 0x4F245400) // SHL .4s, #4
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFC00, 0x4F3E0400) // SSHR .4s, #2
    assert count_word_masked(a, 0, a.code.len(), 0xDF20FC00, 0x4E204400) == 0
    // CMEQ #0 emitted, BIC emitted, direct TBL emitted with zero MOVI #0x8f (0x4F04E5E0)
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFC00, 0x4E209800) // CMEQ .16b, #0
    assert has_word_masked(a, 0, a.code.len(), 0xFFE0FC00, 0x4E601C00) // BIC .16b
    assert count_word_masked(a, 0, a.code.len(), 0xFFFFFFFF, 0x4F04E5E0) == 0

    run_elf(m, fid, 55)
}

test "arm64 NEON fast u8x16 movemask and fused SHRN+FMOV+CBZ .any()/.none()" {
    var m = mir_new()
    let fid = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    var bb = mir_add_bb(mut m, fid)

    // 1. Standalone u8x16 movemask uses INS v0.b[1], v0.b[8] (0x6E034400)
    let v_zero = emit_v(mut m, bb, MOP_VSPLAT, MT_V128, VSUB_U8X16, ci64(mut m, bb, 0), -1, -1, 0)
    let v_one = emit_v(mut m, bb, MOP_VINSERT, MT_V128, VSUB_U8X16, v_zero, ci64(mut m, bb, 0x80), -1, 9)
    let v_two = emit_v(mut m, bb, MOP_VINSERT, MT_V128, VSUB_U8X16, v_one, ci64(mut m, bb, 0x80), -1, 2)
    let bm = emit_v(mut m, bb, MOP_VMOVEMASK, MT_I64, VSUB_U8X16, v_two, -1, -1, 0)
    bb = require_eq(mut m, bb, bm, (1 << 2) | (1 << 9))

    // 2. Fused VCMP + VMOVEMASK + BR_ICMP(0) -> SHRN + FMOV + CBZ/CBNZ (no USRA)
    let cmp_v = emit_v(mut m, bb, MOP_VCMP, MT_V128, VSUB_U8X16, v_two, v_zero, -1, CC_EQ)
    let bm_any = emit_v(mut m, bb, MOP_VMOVEMASK, MT_I64, VSUB_U8X16, cmp_v, -1, -1, 0)
    let next1 = mir_add_bb(mut m, fid)
    let fail1 = mir_add_bb(mut m, fid)
    let _ = mir_emit(mut m, bb, MOP_BR_ICMP, MT_VOID, CC_NE, -1, bm_any, ci64(mut m, bb, 0), -1, mir_pack_bb_pair(next1, fail1))
    ret_v(mut m, fail1, ci64(mut m, fail1, 91))

    // 3. Non-VCMP vector with low bit 0x01 set (MSB=0) must report movemask == 0!
    let low_only = emit_v(mut m, next1, MOP_VSPLAT, MT_V128, VSUB_U8X16, ci64(mut m, next1, 1), -1, -1, 0)
    let bm_low = emit_v(mut m, next1, MOP_VMOVEMASK, MT_I64, VSUB_U8X16, low_only, -1, -1, 0)
    let ok = mir_add_bb(mut m, fid)
    let fail2 = mir_add_bb(mut m, fid)
    let _ = mir_emit(mut m, next1, MOP_BR_ICMP, MT_VOID, CC_EQ, -1, bm_low, ci64(mut m, next1, 0), -1, mir_pack_bb_pair(ok, fail2))
    ret_v(mut m, fail2, ci64(mut m, fail2, 92))
    ret_v(mut m, ok, ci64(mut m, ok, 66))

    var a = arm64_new()
    assert(arm64_codegen(mut a, m, false), a.error)
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFFFF, 0x6E034400) // INS v0.b[1], v0.b[8]
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFC1F, 0x0F0C8400) // SHRN v0.8b, vN.8h, #4
    assert has_word_masked(a, 0, a.code.len(), 0xFFFFFC1F, 0x4E20A800) // CMLT v0.16b, vN.16b, #0

    run_elf(m, fid, 66)
}

test "arm64 shrink-wrapped zero-prologue early return through entry->jmp hdr" {
    var m = mir_new()
    // Recursive post-accum-TCO function: sum_down(n) = if n == 0 { acc + 1 } else { sum_down(n - 1) }
    let rec = mir_add_fn(mut m, "sum_down", 1, MT_I64, 0)
    let entry = mir_add_bb(mut m, rec)
    let hdr = mir_add_bb(mut m, rec)
    let body = mir_add_bb(mut m, rec)
    let ret_bb = mir_add_bb(mut m, rec)

    let arg0 = emit_v(mut m, entry, MOP_ARG, MT_I64, 0, -1, -1, -1, 0)
    let z0 = ci64(mut m, entry, 0)
    let _ = mir_emit(mut m, entry, MOP_JMP, MT_VOID, 0, -1, -1, -1, -1, hdr)

    let n_phi = mir_new_vreg(mut m, MT_I64)
    let acc_phi = mir_new_vreg(mut m, MT_I64)
    let n_next = mir_new_vreg(mut m, MT_I64)
    let acc_next = mir_new_vreg(mut m, MT_I64)
    var preds = Vec[i64].new()
    preds.push(entry)
    preds.push(body)
    var n_in = Vec[i64].new(); n_in.push(arg0); n_in.push(n_next)
    var a_in = Vec[i64].new(); a_in.push(z0); a_in.push(acc_next)
    let _ = mir_emit_phi(mut m, hdr, MT_I64, n_phi, preds, n_in)
    let _ = mir_emit_phi(mut m, hdr, MT_I64, acc_phi, preds, a_in)
    let _ = mir_emit(mut m, hdr, MOP_BR_ICMP, MT_VOID, CC_EQ, -1, n_phi, ci64(mut m, hdr, 0), -1, mir_pack_bb_pair(ret_bb, body))

    // Call self on n-1 so the function has a call frame (making shrink-wrapping kick in)
    let nm1 = bin(mut m, body, MOP_SUB, n_phi, ci64(mut m, body, 1))
    var cargs = Vec[i64].new(); cargs.push(z0) // calls sum_down(0) -> exercises fast early return!
    let r0 = mir_new_vreg(mut m, MT_I64)
    let _ = mir_emit_call(mut m, body, MOP_CALL, MT_I64, r0, -1, rec, cargs)
    let _ = mir_emit(mut m, body, MOP_ADD, MT_I64, 0, acc_next, acc_phi, r0, -1, 0)
    let _ = mir_emit(mut m, body, MOP_COPY, MT_I64, 0, n_next, nm1, -1, -1, 0)
    let _ = mir_emit(mut m, body, MOP_JMP, MT_VOID, 0, -1, -1, -1, -1, hdr)

    let out = bin(mut m, ret_bb, MOP_ADD, acc_phi, ci64(mut m, ret_bb, 1))
    ret_v(mut m, ret_bb, out)

    let main_fn = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    var mbb = mir_add_bb(mut m, main_fn)
    var a0 = Vec[i64].new(); a0.push(ci64(mut m, mbb, 0))
    let f0 = mir_new_vreg(mut m, MT_I64)
    let _ = mir_emit_call(mut m, mbb, MOP_CALL, MT_I64, f0, -1, rec, a0)
    mbb = require_eq(mut m, mbb, f0, 1)
    var a5 = Vec[i64].new(); a5.push(ci64(mut m, mbb, 5))
    let f5 = mir_new_vreg(mut m, MT_I64)
    let _ = mir_emit_call(mut m, mbb, MOP_CALL, MT_I64, f5, -1, rec, a5)
    mbb = require_eq(mut m, mbb, f5, 6)
    ret_v(mut m, mbb, f5)

    var a = arm64_new()
    assert(arm64_codegen(mut a, m, false), a.error)
    let off = a.fn_offs[rec]
    // First 3 instructions of `sum_down` must be: CBNZ x0, +12; MOV x0, #1; RET
    assert a.code.read_u32_le(off) == 0xB5000060
    assert a.code.read_u32_le(off + 4) == 0xD2800020
    assert a.code.read_u32_le(off + 8) == 0xD65F03C0

    run_elf(m, main_fn, 6)
}

test "arm64 MSUB, shifted-reg ALU, BIC/ORN/EON, scaled-index load, SMULH, and bitmask ORR" {
    // Check 1-instruction ORR bitmask imm and safe INT64_MIN cmp_imm_fits
    assert !a64_cmp_imm_fits(1 << 63)
    assert a64_cmp_imm_fits(0x4000)
    assert a64_cmp_imm_fits(-0x4000)
    var enc = arm64_new()
    a64_mov_imm(mut enc, 9, 0x7fffffff)
    a64_mov_imm(mut enc, 10, 0x0f0f0f0f0f0f0f0f)
    assert enc.code.len() == 8 // 1 instruction each!
    let w0 = enc.code.read_u32_le(0) & 0xFF8003E0
    let w1 = enc.code.read_u32_le(4) & 0xFF8003E0
    assert w0 == 0xB20003E0 // ORR x9, xzr, #...
    assert w1 == 0xB20003E0 // ORR x10, xzr, #...

    var m = mir_new()
    let fid = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    var bb = mir_add_bb(mut m, fid)

    let a_v = bin(mut m, bb, MOP_ADD, ci64(mut m, bb, 10), ci64(mut m, bb, 3)) // 13
    let b_v = bin(mut m, bb, MOP_ADD, ci64(mut m, bb, 4), ci64(mut m, bb, 1))  // 5
    let c_v = bin(mut m, bb, MOP_ADD, ci64(mut m, bb, 100), ci64(mut m, bb, 0)) // 100

    // MSUB: 100 - 13 * 5 = 35
    let ms = bin(mut m, bb, MOP_SUB, c_v, bin(mut m, bb, MOP_MUL, a_v, b_v))
    bb = require_eq(mut m, bb, ms, 35)

    // Shifted-reg ADD & EOR: 100 + (13 << 3) = 204; 204 ^ (13 >> 1) = 204 ^ 6 = 202
    let sh_add = bin(mut m, bb, MOP_ADD, c_v, bin(mut m, bb, MOP_SHL, a_v, ci64(mut m, bb, 3)))
    bb = require_eq(mut m, bb, sh_add, 204)
    let sh_eor = bin(mut m, bb, MOP_XOR, sh_add, bin(mut m, bb, MOP_ASHR, a_v, ci64(mut m, bb, 1)))
    bb = require_eq(mut m, bb, sh_eor, 202)

    // BIC: 0xFF & ~5 = 0xFA (250)
    let bic_v = bin(mut m, bb, MOP_AND, ci64(mut m, bb, 255), emit_v(mut m, bb, MOP_NOT, MT_I64, 0, b_v, -1, -1, 0))
    bb = require_eq(mut m, bb, bic_v, 250)

    // Scaled-index load: `MOP_SHL(idx, 2)` + `MOP_LOAD_IDX(buf, shl, scale=1)` -> `ldr w, [buf, idx, lsl #2]`
    let buf = emit_v(mut m, bb, MOP_ALLOCA, MT_PTR, 16, -1, -1, -1, 32)
    let _ = mir_emit(mut m, bb, MOP_STORE, MT_VOID, MW_U32, -1, buf, ci64(mut m, bb, 0x12345678), -1, 20)
    let idx_shl = bin(mut m, bb, MOP_SHL, b_v, ci64(mut m, bb, 2))
    let loaded = emit_v(mut m, bb, MOP_LOAD_IDX, MT_I64, MW_U32, buf, idx_shl, 1, 0)
    bb = require_eq(mut m, bb, loaded, 0x12345678)

    // Signed SMULH (`sub=1`) vs Unsigned UMULH (`sub=0`)
    let neg2 = bin(mut m, bb, MOP_SUB, ci64(mut m, bb, 0), ci64(mut m, bb, 2))
    let big = ci64(mut m, bb, 0x4000000000000000)
    let smulh = emit_v(mut m, bb, MOP_MULHI_U, MT_I64, 1, neg2, big, -1, 0) // (-2 * 2^62) >> 64 = -1
    let umulh = emit_v(mut m, bb, MOP_MULHI_U, MT_I64, 0, neg2, big, -1, 0) // ((2^64-2) * 2^62) >> 64 = 2^62 - 1
    bb = require_eq(mut m, bb, smulh, -1)
    bb = require_eq(mut m, bb, umulh, 0x3fffffffffffffff)

    ret_v(mut m, bb, ci64(mut m, bb, 77))

    var a = arm64_new()
    assert(arm64_codegen(mut a, m, false), a.error)
    assert has_word_masked(a, 0, a.code.len(), 0xFFE08000, 0x9B008000) // MSUB
    assert has_word_masked(a, 0, a.code.len(), 0xFFE0FC00, 0x8B000C00) // ADD lsl #3
    assert has_word_masked(a, 0, a.code.len(), 0xFFE0FC00, 0xCA800400) // EOR asr #1
    assert has_word_masked(a, 0, a.code.len(), 0xFFE0FC00, 0x8A200000) // BIC
    assert has_word_masked(a, 0, a.code.len(), 0xFFE0FC00, 0xB8607800) // LDR w, [xN, xM, lsl #2]
    assert has_word_masked(a, 0, a.code.len(), 0xFFE0FC00, 0x9B407C00) // SMULH
    assert has_word_masked(a, 0, a.code.len(), 0xFFE0FC00, 0x9BC07C00) // UMULH

    run_elf(m, fid, 77)
}

test "arm64 variadic C ABI uses registers on Linux AAPCS64 and stack slots on Darwin" {
    var m = mir_new()
    let ext = mir_add_ext_sym(mut m, "snprintf")
    let fid = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    let bb = mir_add_bb(mut m, fid)

    var args = Vec[i64].new()
    args.push(ci64(mut m, bb, 1))
    args.push(ci64(mut m, bb, 2))
    args.push(ci64(mut m, bb, 3))
    args.push(ci64(mut m, bb, 7)) // first variadic arg (idx=3)
    let rv = mir_new_vreg(mut m, MT_I64)
    let call_iid = mir_emit_call(mut m, bb, MOP_CALL_EXT, MT_I64, rv, -1, ext, args)
    m.in_sub[call_iid] = 4 // var_start = 3 (3 fixed args)
    ret_v(mut m, bb, rv)

    // Linux AAPCS64 (`darwin = false`): arg 3 (`7`) goes into x3 (`MOVZ x3, #7` = 0xD28000E3), no `STR xN, [sp, #0]`
    var a_linux = arm64_new()
    assert(arm64_codegen(mut a_linux, m, false), a_linux.error)
    assert has_word_masked(a_linux, 0, a_linux.code.len(), 0xFFFFFFFF, 0xD28000E3)
    assert count_word_masked(a_linux, 0, a_linux.code.len(), 0xFFFFFFE0, 0xF90003E0) == 0

    // Apple ARM64 (`darwin = true`): arg 3 (`7`) is stored onto `[sp, #0]` (`STR xN, [sp, #0]` = 0xF90003E0)
    var a_darwin = arm64_new()
    assert(arm64_codegen(mut a_darwin, m, true), a_darwin.error)
    assert has_word_masked(a_darwin, 0, a_darwin.code.len(), 0xFFFFFFE0, 0xF90003E0)
    assert count_word_masked(a_darwin, 0, a_darwin.code.len(), 0xFFFFFFFF, 0xD28000E3) == 0
}
