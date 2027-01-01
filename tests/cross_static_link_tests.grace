// tests/cross_static_link_tests.grace — Tests for direct static `.o`/`.obj`/`.a`/`.lib`
// linking across ELF-64 (x86-64 & AArch64), Mach-O 64-bit (ARM64 & x86-64), and
// PE32+/COFF (Windows x64 & ARM64), including:
//   - Corrupt/mismatched object rejection across all three readers
//   - Selective archive extraction, static data/bss, jump tables, libm/UCRT
//   - 16-byte `extern "C" struct` pass/return by value & `extern "C" fn` / `@export`
//     callbacks (including Win64 <-> SysV ABI trampolines on Windows x64)
//   - `{target}` path substitution in `@link("...{target}...")` and `-l`

use std.str
use std.fs
use std.io
use std.sys
use std.time
use compiler.elf_obj.*
use compiler.macho_obj.*
use compiler.coff_obj.*
use compiler.arm64_enc.*
use compiler.arm64_elf.*
use compiler.macho_linker.*
use compiler.x64_enc.*
use compiler.pe_linker.*
use compiler.arm64_pe.*
use compiler.mir.*

fn test_grace_bin() -> str {
    sys.env("GRACE_TEST_BIN") ?? "./build/grace"
}

fn has_tool(name: str) -> bool {
    var args = StrVec.new()
    args.push(name)
    args.push("--version")
    sys.exec_capture(args) == 0
}

fn tmp_dir(tag: str) -> str with fs.Write {
    let d = fs.path_join(
        sys.temp_dir(),
        "grace_xstatic_" + tag + "_" + str.from_i64(sys.pid()) + "_" + str.from_i64(time.now_ns()),
    )
    assert fs.mkdir_all(d)
    d
}

fn run_ok(args: StrVec) {
    let rc = sys.exec_capture(args)
    if rc != 0 {
        io.eprintln(sys.last_stdout())
        io.eprintln(sys.last_stderr())
    }
    assert rc == 0
}

test "ELF AArch64, Mach-O, and COFF static object readers reject corrupt or wrong-machine blobs" {
    var junk = Bytes.new()
    junk.push_str("definitely not a valid object or archive file")
    var offs = Vec[i64].new()
    var lens = Vec[i64].new()
    offs.push(0)
    lens.push(junk.len())

    assert !elf_resolve_static_blobs_for(junk, offs, lens, StrVec.new(), StrVec.new(), ELF_EM_AARCH64).ok
    assert !macho_resolve_static_blobs(junk, offs, lens, StrVec.new(), StrVec.new(), MACH_CPU_ARM64).ok
    assert !macho_resolve_static_blobs(junk, offs, lens, StrVec.new(), StrVec.new(), MACH_CPU_X86_64).ok
    assert !coff_resolve_static_blobs(junk, offs, lens, StrVec.new(), StrVec.new(), COFF_MACHINE_AMD64).ok
    assert !coff_resolve_static_blobs(junk, offs, lens, StrVec.new(), StrVec.new(), COFF_MACHINE_ARM64).ok

    // Linkers cleanly return empty Bytes (with diagnostic) on corrupt static blobs
    var m = mir_new()
    let entry = mir_add_fn(mut m, "main", 0, MT_I64, 0)

    var a64 = arm64_new()
    a64.fn_offs.push(0)
    a64_mov_imm(mut a64, 0, 0)
    a64_emit(mut a64, 0xD65F03C0)
    assert arm64_elf_link_bytes_link(m, mut a64, entry, -1, false, false, StrVec.new(), Vec.new(), junk, offs, lens).len() == 0

    var m64 = arm64_new()
    m64.fn_offs.push(0)
    a64_mov_imm(mut m64, 0, 0)
    a64_emit(mut m64, 0xD65F03C0)
    assert macho_link_bytes_for_link(m, mut m64, entry, -1, MACH_PLATFORM_MACOS, StrVec.new(), Vec.new(), junk, offs, lens).len() == 0

    var p64 = arm64_new()
    p64.fn_offs.push(0)
    a64_mov_imm(mut p64, 0, 0)
    a64_emit(mut p64, 0xD65F03C0)
    assert arm64_pe_link_bytes_link(m, mut p64, entry, -1, junk, offs, lens).len() == 0

    var px = x64_new()
    x64_mark_fn(mut px, 0)
    xor_rr(mut px, RAX, RAX)
    ret(mut px)
    assert pe_link_bytes_link(m, mut px, entry, -1, junk, offs, lens).len() == 0

    // Path helper recognizes .o, .a, .obj, and .lib
    assert elf_is_static_path("foo/bar.o")
    assert elf_is_static_path("foo/libbar.a")
    assert elf_is_static_path("foo/bar.obj")
    assert elf_is_static_path("foo/bar.lib")
    assert !elf_is_static_path("libm.so.6")
}

test "native host direct static .a linking supports structs, callbacks, jump tables, and {target} paths" {
    let os = sys.os()
    let arch = sys.arch()
    let host_target = if str.eq(os, "linux") && str.eq(arch, "x86_64") { "linux-x64" }
        else if str.eq(os, "linux") && (str.eq(arch, "aarch64") || str.eq(arch, "arm64")) { "linux-arm64" }
        else if str.eq(os, "macos") && (str.eq(arch, "aarch64") || str.eq(arch, "arm64")) { "macos-arm64" }
        else if str.eq(os, "windows") && str.eq(arch, "x86_64") { "windows-x64" }
        else if str.eq(os, "windows") && (str.eq(arch, "aarch64") || str.eq(arch, "arm64")) { "windows-arm64" }
        else { "" }
    if str.len(host_target) == 0 { return }

    let cc_tool = if has_tool("cc") { "cc" } else if has_tool("clang") { "clang" } else { "" }
    let ar_tool = if has_tool("ar") { "ar" } else if has_tool("llvm-ar") { "llvm-ar" } else { "" }
    if str.len(cc_tool) == 0 || str.len(ar_tool) == 0 { return }

    let tmp = tmp_dir("host_" + host_target)
    let lib_dir = fs.path_join(tmp, fs.path_join("libs", host_target))
    assert fs.mkdir_all(lib_dir)

    let c1 = """#include <stdint.h>
#include <math.h>

typedef struct { int64_t u; int64_t tag; } Pair16;
typedef Pair16 (*PairCb)(int64_t ctx, Pair16 v, int32_t argc, int64_t argv, int32_t magic, int64_t op);

extern int64_t grace_cb_triple(int64_t x);
extern int64_t c_trans_helper(int64_t x);

static int64_t g_data_cnt = 10;
static int64_t g_bss_sum;

static int64_t fn_inc(int64_t x) { return x + 1; }
static int64_t fn_dbl(int64_t x) { return x * 2; }
static int64_t (*const g_fn_tbl[2])(int64_t) = { fn_inc, fn_dbl };

int64_t c_mix_compute(int64_t sel, int64_t x) {
    int64_t base = g_fn_tbl[sel & 1](x);
    int64_t sw = 0;
    switch (sel) {
        case 0: sw = 100; break;
        case 1: sw = 200; break;
        case 2: sw = 300; break;
        case 3: sw = 400; break;
        case 4: sw = 500; break;
        case 5: sw = 600; break;
        default: sw = 700; break;
    }
    g_data_cnt += 1;
    g_bss_sum += base;
    return grace_cb_triple(c_trans_helper(base + sw)) + g_data_cnt + g_bss_sum;
}

int64_t c_sqrt_trunc(double v) {
    return (int64_t)sqrt(v);
}

Pair16 c_pair_callback(int64_t ctx, Pair16 a, Pair16 b, PairCb cb, int32_t magic) {
    Pair16 sum;
    sum.u = a.u + b.u + ctx;
    sum.tag = a.tag + b.tag;
#if defined(__aarch64__)
    volatile uint64_t saved = 0;
    volatile uint64_t after = 0;
    __asm__ volatile("str x28, %0\n\tmov x28, #-1" : "=m"(saved) :: "x28");
    Pair16 r = cb(ctx, sum, 7, 1234, magic, 99);
    __asm__ volatile("str x28, %0\n\tldr x28, %1" : "=m"(after) : "m"(saved) : "x28");
    if (after != UINT64_MAX) { r.u = -999999; }
    return r;
#elif defined(__x86_64__)
    volatile uint64_t saved = 0;
    volatile uint64_t after = 0;
    __asm__ volatile("movq %%r15, %0\n\tmovq $-1, %%r15" : "=m"(saved) :: "r15");
    Pair16 r = cb(ctx, sum, 7, 1234, magic, 99);
    __asm__ volatile("movq %%r15, %0\n\tmovq %1, %%r15" : "=m"(after) : "m"(saved) : "r15");
    if (after != UINT64_MAX) { r.u = -999999; }
    return r;
#else
    return cb(ctx, sum, 7, 1234, magic, 99);
#endif
}
"""
    let c2 = """#include <stdint.h>
int64_t c_trans_helper(int64_t x) { return x + 5; }
"""
    let c3 = """#include <stdint.h>
extern int64_t unresolved_unused_archive_member_sym(int64_t);
int64_t dead_archive_fn(int64_t x) { return unresolved_unused_archive_member_sym(x); }
"""

    assert fs.write_text(fs.path_join(tmp, "m1.c"), c1)
    assert fs.write_text(fs.path_join(tmp, "m2.c"), c2)
    assert fs.write_text(fs.path_join(tmp, "m3.c"), c3)

    let is_win = str.eq(os, "windows")
    var names = StrVec.new()
    names.push("m1")
    names.push("m2")
    names.push("m3")
    for nm in names {
        var cc_args = StrVec.new()
        cc_args.push(cc_tool)
        cc_args.push("-c")
        cc_args.push("-O2")
        cc_args.push("-fno-stack-protector")
        if !is_win {
            cc_args.push("-fPIC")
        } else {
            cc_args.push("-mno-stack-arg-probe")
        }
        cc_args.push(fs.path_join(tmp, nm + ".c"))
        cc_args.push("-o")
        cc_args.push(fs.path_join(tmp, nm + ".o"))
        run_ok(cc_args)
    }

    let ar_path = fs.path_join(lib_dir, "libxmix.a")
    var ar_args = StrVec.new()
    ar_args.push(ar_tool)
    ar_args.push("rcs")
    ar_args.push(ar_path)
    ar_args.push(fs.path_join(tmp, "m1.o"))
    ar_args.push(fs.path_join(tmp, "m2.o"))
    ar_args.push(fs.path_join(tmp, "m3.o"))
    run_ok(ar_args)

    // Use `{target}` placeholder inside `@link(...)` to verify per-target archive resolution
    let g_src = """use std.str

pub extern "C" struct Pair16 {
    pub u: i64,
    pub tag: i64,
}

@link("libs/{target}/libxmix.a")
@link("m")
extern "C" {
    fn c_mix_compute(sel: i64, x: i64) -> i64
    fn c_sqrt_trunc(v: f64) -> i64
    fn c_pair_callback(
        ctx: i64,
        a: Pair16,
        b: Pair16,
        cb: extern "C" fn(i64, Pair16, i32, i64, i32, i64) -> Pair16,
        magic: i32,
    ) -> Pair16
}

@export
pub fn grace_cb_triple(x: i64) -> i64 {
    x * 3
}

extern "C" fn pair_cb(ctx: i64, v: Pair16, argc: i32, argv: i64, magic: i32, op: i64) -> Pair16 {
    // Exercise both thread-local arena bump allocation and heap allocation inside a C callback
    // while the C caller holds a sentinel value in x28 (ARM64) / R15 (x64).
    var buf = Bytes.with_capacity(64)
    buf.push_str("cb:" + str.from_i64(ctx) + ":" + str.from_i64(v.u))
    let extra = if buf.len() > 0 { 0 } else { -10000 }
    Pair16 {
        u: v.u * 2 + ctx + (argc as i64) + argv + (magic as i64) + op + extra,
        tag: v.tag + 100,
    }
}

fn main() -> i64 {
    assert c_mix_compute(1, 4) == 658
    assert c_mix_compute(2, 5) == 959
    assert c_sqrt_trunc(81.0) == 9
    let p = c_pair_callback(10, Pair16 { u: 20, tag: 3 }, Pair16 { u: 5, tag: 4 }, pair_cb, 11)
    assert p.u == 1431 && p.tag == 107
    println("HOST_STATIC_OK")
    0
}
"""
    let g_path = fs.path_join(tmp, "app.grace")
    let bin_path = fs.path_join(tmp, if is_win { "app.exe" } else { "app" })
    assert fs.write_text(g_path, g_src)

    var mode = 0
    while mode < 2 {
        var bargs = StrVec.new()
        bargs.push(test_grace_bin())
        bargs.push("build")
        bargs.push(g_path)
        if mode == 1 { bargs.push("--release") }
        bargs.push("-o")
        bargs.push(bin_path)
        run_ok(bargs)

        var rargs = StrVec.new()
        rargs.push(bin_path)
        run_ok(rargs)
        assert str.eq(str.trim(sys.last_stdout()), "HOST_STATIC_OK")
        mode += 1
    }

    let _ = fs.remove_all(tmp)
}
