// compiler/build_pipe.grace — Ultra-Fast Cached Native & Cross-Target LLVM Pipeline.
//
// Delivers Go/Odin-fast incremental & cross-target builds with ZERO redundant compilation:
// - Per-module `.gmeta` + `.o` caching keyed by target triple + build mode (zero cross-target collision)
// - Precompiled `-O3` runtime cache per target (`rt/grace_rt_<target>_<hash>.o` or `.so`/`.dylib`)
// - Parallel multi-core `llc`/`clang -c` compilation via `sys.exec_parallel`
// - First-class cross-compilation (`--target linux-x64|linux-arm64|linux-*-musl|macos-arm64|macos-x64|windows-x64|windows-arm64|<triple>`)
//   auto-discovering `zig cc`, macOS `clang -arch`, cross-`gcc` (mingw/linux-gnu/musl), or `--cc`/`--sysroot`
// - Content-addressed binary cache (`bin/<sha256>[.exe]`) with atomic `hard_link`/rename placement

use std.str
use std.fs
use std.sys
use std.crypto
use std.enc
use compiler.embedded.*
use compiler.ast.*
use compiler.gmeta.*
use compiler.llvm_codegen.*

static mut g_bp_seq: i64 = 0
static mut g_bp_err: str = ""
static mut g_bp_cached_clang_sig: str = ""
static mut g_bp_has_llc: i64 = -1
static mut g_bp_has_zig: i64 = -1
static mut g_bp_zig_bin: str = ""
static mut g_bp_fast_ld: str = ""
static mut g_bp_fast_ld_checked: i64 = 0
static mut g_bp_mod_cached: i64 = 0
static mut g_bp_mod_total: i64 = 0

// Active cross-compilation options (set via `bp_set_cross_opts` before parse/build)
static mut g_bp_target: str = "native"
static mut g_bp_cc: str = ""
static mut g_bp_sysroot: str = ""
static mut g_bp_cpu_native: i64 = 0

const DRV_NATIVE: i64        = 0
const DRV_ZIG: i64           = 1
const DRV_MACOS_CLANG: i64   = 2
const DRV_CROSS_GCC: i64     = 3
const DRV_CLANG_SYSROOT: i64 = 4

static mut g_drv_kind: i64 = 0
static mut g_drv_bin: str = ""
static mut g_drv_sig: str = ""

pub fn bp_last_error() -> str { g_bp_err }
pub fn bp_last_mod_cached() -> i64 { g_bp_mod_cached }
pub fn bp_last_mod_total() -> i64 { g_bp_mod_total }

// ---------------------------------------------------------------------------
// Target Triple Normalization & Queries
// ---------------------------------------------------------------------------
pub fn bp_host_triple() -> str {
    let arch = sys.arch()
    let os = sys.os()
    if str.eq(os, "linux") {
        if str.eq(arch, "aarch64") { return "aarch64-unknown-linux-gnu" }
        return "x86_64-unknown-linux-gnu"
    }
    if str.eq(os, "macos") {
        if str.eq(arch, "aarch64") { return "aarch64-apple-darwin" }
        return "x86_64-apple-darwin"
    }
    if str.eq(os, "windows") {
        if str.eq(arch, "aarch64") { return "aarch64-pc-windows-gnu" }
        return "x86_64-pc-windows-gnu"
    }
    str.concat(arch, str.concat("-unknown-", os))
}

/// Normalizes short target aliases (`windows-x64`, `linux-arm64-musl`, `macos-arm64`, ...)
/// or full LLVM triples into a canonical triple. Returns `""` on unrecognized short names.
pub fn bp_normalize_target(raw: str) -> str {
    let t = str.to_lower(str.trim(raw))
    if str.len(t) == 0 || str.eq(t, "native") || str.eq(t, "host") { return "native" }
    if str.eq(t, "wasm32") || str.eq(t, "wasm") { return "wasm32" }
    if str.eq(t, "web") || str.eq(t, "browser") || str.eq(t, "wasm32-wasi") || str.eq(t, "wasm-web") { return "web" }

    if str.eq(t, "linux-x64") || str.eq(t, "linux-x86_64") || str.eq(t, "linux-amd64") ||
        str.eq(t, "x86_64-linux") || str.eq(t, "x86_64-linux-gnu") ||
        str.eq(t, "x86_64-unknown-linux-gnu") || str.eq(t, "x86_64-pc-linux-gnu")
    {
        return "x86_64-unknown-linux-gnu"
    }
    if str.eq(t, "linux-x64-musl") || str.eq(t, "linux-x86_64-musl") || str.eq(t, "linux-amd64-musl") ||
        str.eq(t, "x86_64-linux-musl") || str.eq(t, "x86_64-unknown-linux-musl")
    {
        return "x86_64-unknown-linux-musl"
    }
    if str.eq(t, "linux-arm64") || str.eq(t, "linux-aarch64") ||
        str.eq(t, "aarch64-linux") || str.eq(t, "aarch64-linux-gnu") ||
        str.eq(t, "aarch64-unknown-linux-gnu")
    {
        return "aarch64-unknown-linux-gnu"
    }
    if str.eq(t, "linux-arm64-musl") || str.eq(t, "linux-aarch64-musl") ||
        str.eq(t, "aarch64-linux-musl") || str.eq(t, "aarch64-unknown-linux-musl")
    {
        return "aarch64-unknown-linux-musl"
    }
    if str.eq(t, "macos-arm64") || str.eq(t, "macos-aarch64") || str.eq(t, "darwin-arm64") ||
        str.eq(t, "arm64-apple-darwin") || str.eq(t, "aarch64-apple-darwin") || str.eq(t, "aarch64-macos")
    {
        return "aarch64-apple-darwin"
    }
    if str.eq(t, "macos-x64") || str.eq(t, "macos-x86_64") || str.eq(t, "macos-amd64") ||
        str.eq(t, "darwin-x64") || str.eq(t, "x86_64-apple-darwin") || str.eq(t, "x86_64-macos")
    {
        return "x86_64-apple-darwin"
    }
    if str.eq(t, "windows-x64") || str.eq(t, "windows-x86_64") || str.eq(t, "windows-amd64") ||
        str.eq(t, "win-x64") || str.eq(t, "win64") || str.eq(t, "windows") ||
        str.eq(t, "x86_64-windows-gnu") || str.eq(t, "x86_64-pc-windows-gnu") || str.eq(t, "x86_64-w64-mingw32")
    {
        return "x86_64-pc-windows-gnu"
    }
    if str.eq(t, "windows-x64-msvc") || str.eq(t, "x86_64-windows-msvc") || str.eq(t, "x86_64-pc-windows-msvc") {
        return "x86_64-pc-windows-msvc"
    }
    if str.eq(t, "windows-arm64") || str.eq(t, "windows-aarch64") || str.eq(t, "win-arm64") ||
        str.eq(t, "aarch64-windows-gnu") || str.eq(t, "aarch64-pc-windows-gnu") || str.eq(t, "aarch64-w64-mingw32")
    {
        return "aarch64-pc-windows-gnu"
    }
    if str.eq(t, "windows-arm64-msvc") || str.eq(t, "aarch64-windows-msvc") || str.eq(t, "aarch64-pc-windows-msvc") {
        return "aarch64-pc-windows-msvc"
    }

    // Pass through arbitrary custom LLVM triples (`arch-vendor-os[-abi]`)
    if str.find(t, "-") > 0 { return t }
    ""
}

pub fn bp_target_is_windows(triple: str) -> bool {
    if str.eq(triple, "native") || str.len(triple) == 0 {
        return str.eq(sys.os(), "windows")
    }
    str.contains(triple, "windows") || str.contains(triple, "mingw")
}

pub fn bp_target_is_macos(triple: str) -> bool {
    if str.eq(triple, "native") || str.len(triple) == 0 {
        return str.eq(sys.os(), "macos")
    }
    str.contains(triple, "darwin") || str.contains(triple, "macos")
}

pub fn bp_target_is_msvc(triple: str) -> bool {
    str.contains(triple, "msvc")
}

pub fn bp_target_is_web(triple: str) -> bool {
    str.eq(triple, "web") || str.eq(triple, "wasm32-unknown-wasi")
}

pub fn bp_target_arch(triple: str) -> str {
    if str.eq(triple, "native") || str.len(triple) == 0 { return sys.arch() }
    if str.starts_with(triple, "aarch64") || str.starts_with(triple, "arm64") { return "aarch64" }
    if str.starts_with(triple, "x86_64") { return "x86_64" }
    let dash = str.find(triple, "-")
    if dash > 0 { return str.slice(triple, 0, dash) }
    triple
}

pub fn bp_is_cross_active() -> bool {
    if str.len(g_bp_cc) > 0 || str.len(g_bp_sysroot) > 0 { return true }
    if str.len(g_bp_target) == 0 || str.eq(g_bp_target, "native") { return false }
    !str.eq(g_bp_target, bp_host_triple())
}

pub fn bp_effective_triple() -> str {
    if str.len(g_bp_target) == 0 || str.eq(g_bp_target, "native") {
        return bp_host_triple()
    }
    g_bp_target
}

pub fn bp_set_cpu_native(enabled: bool) {
    if enabled { g_bp_cpu_native = 1 } else { g_bp_cpu_native = 0 }
}

fn bp_use_cpu_native() -> bool {
    if bp_is_cross_active() { return false }
    g_bp_cpu_native != 0 || sys.has_env("GRACE_CPU_NATIVE")
}

fn bp_host_cpu_flag() -> str {
    let arch = sys.arch()
    if bp_use_cpu_native() {
        if str.eq(arch, "aarch64") { return "-mcpu=native" }
        return "-march=native"
    }
    if str.eq(arch, "x86_64") { return "-march=x86-64-v3" }
    if str.eq(arch, "aarch64") && str.eq(sys.os(), "macos") { return "-mcpu=apple-m1" }
    ""
}

/// Sets active target triple, C compiler override (`--cc` / `GRACE_CC`), and sysroot
/// (`--sysroot` / `GRACE_SYSROOT`) for both `.gmeta` lookup and native/cross compilation.
pub fn bp_set_cross_opts(norm_target: str, cc_override: str, sysroot: str) {
    if str.len(norm_target) == 0 { g_bp_target = "native" }
    else { g_bp_target = norm_target }

    if str.len(cc_override) > 0 { g_bp_cc = cc_override }
    else if sys.has_env("GRACE_CC") { g_bp_cc = sys.env("GRACE_CC") }
    else { g_bp_cc = "" }

    if str.len(sysroot) > 0 { g_bp_sysroot = sysroot }
    else if sys.has_env("GRACE_SYSROOT") { g_bp_sysroot = sys.env("GRACE_SYSROOT") }
    else { g_bp_sysroot = "" }

    if bp_is_cross_active() {
        cg_set_target_triple(bp_effective_triple())
    } else {
        cg_set_target_triple("")
    }
}

fn bp_zig_target(triple: str) -> str {
    if str.eq(triple, "x86_64-unknown-linux-gnu") { return "x86_64-linux-gnu" }
    if str.eq(triple, "x86_64-unknown-linux-musl") { return "x86_64-linux-musl" }
    if str.eq(triple, "aarch64-unknown-linux-gnu") { return "aarch64-linux-gnu" }
    if str.eq(triple, "aarch64-unknown-linux-musl") { return "aarch64-linux-musl" }
    if str.eq(triple, "aarch64-apple-darwin") { return "aarch64-macos" }
    if str.eq(triple, "x86_64-apple-darwin") { return "x86_64-macos" }
    if str.eq(triple, "x86_64-pc-windows-gnu") { return "x86_64-windows-gnu" }
    if str.eq(triple, "aarch64-pc-windows-gnu") { return "aarch64-windows-gnu" }
    if str.eq(triple, "x86_64-pc-windows-msvc") { return "x86_64-windows-msvc" }
    if str.eq(triple, "aarch64-pc-windows-msvc") { return "aarch64-windows-msvc" }
    triple
}

fn bp_target_slug(triple: str) -> str {
    let n = str.len(triple)
    var sb = StringBuilder.with_capacity(n)
    var i: i64 = 0
    while i < n {
        let b = str.byte_at(triple, i)
        if (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95 { sb.push_byte(b) }
        else { sb.push_byte(95) }
        i += 1
    }
    sb.finish()
}

/// Returns canonical build-mode cache key shared between `.gmeta` lookup and per-module `.o` cache.
/// - Native host builds: `<opt>_<checked>_<fast_dev>` (100% compatible with existing host cache).
/// - Cross-target builds: `<opt>_<checked>_x_<target>[|<cc>][|<sysroot>]` (fully isolated per target!).
pub fn bp_mode_key(opt_level: i64, checked_arith: bool) -> str {
    let is_cross = bp_is_cross_active()
    let os = sys.os()
    let use_fast_dev = !is_cross && opt_level == 0 && !str.eq(os, "windows") && bp_has_llc()
    var sb = StringBuilder.with_capacity(48)
    sb.push_i64(opt_level)
    sb.push_byte(95)
    if checked_arith { sb.push_byte(49) } else { sb.push_byte(48) }
    sb.push_byte(95)
    if is_cross {
        sb.push_str("x_")
        sb.push_str(bp_effective_triple())
        if str.len(g_bp_cc) > 0 { sb.push_byte(124); sb.push_str(g_bp_cc) }
        if str.len(g_bp_sysroot) > 0 { sb.push_byte(124); sb.push_str(g_bp_sysroot) }
    } else {
        if use_fast_dev { sb.push_byte(49) } else { sb.push_byte(48) }
        if bp_use_cpu_native() && opt_level >= 3 { sb.push_str("_nat") }
    }
    sb.finish()
}

fn bp_cache_dir() -> str with fs.Read + fs.Write {
    if sys.has_env("GRACE_CACHE_DIR") {
        let d = sys.env("GRACE_CACHE_DIR")
        if str.len(d) > 0 && fs.mkdir_all(d) { return d }
    }
    if sys.has_env("XDG_CACHE_HOME") {
        let xdg = sys.env("XDG_CACHE_HOME")
        if str.len(xdg) > 0 {
            let d = fs.path_join(xdg, "grace")
            if fs.mkdir_all(d) { return d }
        }
    }
    if sys.has_env("HOME") {
        let home = sys.env("HOME")
        if str.len(home) > 0 {
            let d = fs.path_join(fs.path_join(home, ".cache"), "grace")
            if fs.mkdir_all(d) { return d }
        }
    }
    if sys.has_env("LOCALAPPDATA") {
        let lap = sys.env("LOCALAPPDATA")
        if str.len(lap) > 0 {
            let d = fs.path_join(lap, "grace")
            if fs.mkdir_all(d) { return d }
        }
    }
    if sys.has_env("USERPROFILE") {
        let up = sys.env("USERPROFILE")
        if str.len(up) > 0 {
            let d = fs.path_join(fs.path_join(up, ".cache"), "grace")
            if fs.mkdir_all(d) { return d }
        }
    }
    let fb = fs.path_join(sys.temp_dir(), "grace-cache")
    let _ = fs.mkdir_all(fb)
    fb
}

fn bp_clang_version_sig(cache_dir: str) -> str with fs.Read + fs.Write {
    if str.len(g_bp_cached_clang_sig) > 0 { return g_bp_cached_clang_sig }
    let sig_file = fs.path_join(cache_dir, "clang_sig.txt")
    let cpath = sys.find_in_path("clang")
    var stamp: str = ""
    if str.len(cpath) > 0 {
        let sz = fs.file_size(cpath)
        let mt = fs.mtime_sec(cpath)
        var sb = StringBuilder.with_capacity(96)
        sb.push_str(cpath)
        sb.push_byte(124)
        sb.push_i64(sz)
        sb.push_byte(124)
        sb.push_i64(mt)
        stamp = sb.finish()
        if fs.is_file(sig_file) {
            let cached = fs.read_text(sig_file)
            let nl = str.find(cached, "\n")
            if nl > 0 {
                let s1 = str.slice(cached, 0, nl)
                if str.eq(s1, stamp) {
                    let rest = str.trim(str.slice(cached, nl + 1, str.len(cached)))
                    if str.len(rest) > 0 {
                        g_bp_cached_clang_sig = rest
                        return rest
                    }
                }
            }
        }
    }
    var argv = StrVec.with_capacity(2)
    argv.push("clang")
    argv.push("--version")
    let _ = sys.exec_capture(argv)
    let out = sys.last_stdout()
    let nl = str.find(out, "\n")
    var ver: str = "clang-unknown"
    if nl > 0 { ver = str.trim(str.slice(out, 0, nl)) }
    else if str.len(out) > 0 { ver = str.trim(out) }
    if str.len(stamp) > 0 {
        let _ = fs.write_text(sig_file, str.concat(stamp, str.concat("\n", str.concat(ver, "\n"))))
    }
    g_bp_cached_clang_sig = ver
    ver
}

fn bp_has_llc() -> bool {
    if g_bp_has_llc < 0 {
        if str.len(sys.find_in_path("llc")) > 0 { g_bp_has_llc = 1 }
        else { g_bp_has_llc = 0 }
    }
    g_bp_has_llc == 1
}

fn bp_try_zig_candidate(cand: str) -> bool {
    if str.len(cand) == 0 { return false }
    var argv = StrVec.with_capacity(2)
    argv.push(cand)
    argv.push("version")
    sys.exec_capture(argv) == 0
}

fn bp_zig_bin() -> str {
    if g_bp_has_zig < 0 {
        g_bp_has_zig = 0
        g_bp_zig_bin = ""
        if str.len(sys.find_in_path("zig")) > 0 && bp_try_zig_candidate("zig") {
            g_bp_has_zig = 1
            g_bp_zig_bin = "zig"
        } else if sys.has_env("HOME") {
            let home = sys.env("HOME")
            let c1 = fs.path_join(home, ".local/share/mise/installs/zig/latest/zig")
            let c2 = fs.path_join(home, ".local/share/mise/installs/zig/latest/bin/zig")
            if bp_try_zig_candidate(c1) {
                g_bp_has_zig = 1
                g_bp_zig_bin = c1
            } else if bp_try_zig_candidate(c2) {
                g_bp_has_zig = 1
                g_bp_zig_bin = c2
            }
        }
    }
    g_bp_zig_bin
}

fn bp_has_working_zig() -> bool {
    let _ = bp_zig_bin()
    g_bp_has_zig == 1
}

fn bp_fast_linker() -> str {
    if g_bp_fast_ld_checked == 0 {
        g_bp_fast_ld_checked = 1
        let os = sys.os()
        if !str.eq(os, "macos") && !str.eq(os, "windows") {
            if str.len(sys.find_in_path("mold")) > 0 {
                g_bp_fast_ld = "-fuse-ld=mold"
            } else if str.len(sys.find_in_path("ld.lld")) > 0 {
                g_bp_fast_ld = "-fuse-ld=lld"
            }
        }
    }
    g_bp_fast_ld
}

fn bp_cc_linker() -> str {
    if str.len(sys.find_in_path("cc")) > 0 { return "cc" }
    "clang"
}

// ---------------------------------------------------------------------------
// Cross-Toolchain Auto-Discovery & Invocation Helpers
// ---------------------------------------------------------------------------
fn bp_resolve_driver(cache_dir: str) -> bool with fs.Read + fs.Write {
    if !bp_is_cross_active() {
        g_drv_kind = DRV_NATIVE
        g_drv_bin = "clang"
        g_drv_sig = bp_clang_version_sig(cache_dir)
        return true
    }

    let triple = bp_effective_triple()
    let os = sys.os()
    let tarch = bp_target_arch(triple)

    // 1. Explicit `--cc <driver>` / `GRACE_CC`
    if str.len(g_bp_cc) > 0 {
        if str.eq(g_bp_cc, "zig cc") || str.eq(g_bp_cc, "zig") {
            if !bp_has_working_zig() {
                g_bp_err = "requested `--cc zig cc` but working `zig` was not found in PATH"
                return false
            }
            g_drv_kind = DRV_ZIG
            g_drv_bin = "zig"
            g_drv_sig = str.concat("zig-cc|", bp_zig_target(triple))
            return true
        }
        g_drv_kind = DRV_CROSS_GCC
        g_drv_bin = g_bp_cc
        g_drv_sig = str.concat("cc:", str.concat(g_bp_cc, str.concat("|", g_bp_sysroot)))
        return true
    }

    // 2. macOS host -> macOS universal SDK (`clang -arch arm64|x86_64`)
    if str.eq(os, "macos") && bp_target_is_macos(triple) {
        g_drv_kind = DRV_MACOS_CLANG
        g_drv_bin = "clang"
        g_drv_sig = str.concat(bp_clang_version_sig(cache_dir), str.concat("|macos-arch:", tarch))
        return true
    }

    // 3. Explicit `--sysroot <dir>` / `GRACE_SYSROOT` with host `clang --target=...`
    if str.len(g_bp_sysroot) > 0 {
        g_drv_kind = DRV_CLANG_SYSROOT
        g_drv_bin = "clang"
        g_drv_sig = str.concat(bp_clang_version_sig(cache_dir), str.concat("|sysroot:", g_bp_sysroot))
        return true
    }

    // 4. Auto-detect `zig cc` (zero-config cross-compilation for Linux glibc/musl, Windows, macOS!)
    if bp_has_working_zig() {
        g_drv_kind = DRV_ZIG
        g_drv_bin = "zig"
        g_drv_sig = str.concat("zig-cc|", bp_zig_target(triple))
        return true
    }

    // 5. Auto-detect installed cross-GCC toolchains (MinGW / Linux cross-gcc)
    if bp_target_is_windows(triple) && !bp_target_is_msvc(triple) {
        let mingw = str.concat(tarch, "-w64-mingw32-gcc")
        if str.len(sys.find_in_path(mingw)) > 0 {
            g_drv_kind = DRV_CROSS_GCC
            g_drv_bin = mingw
            g_drv_sig = str.concat("mingw:", mingw)
            return true
        }
    }
    if str.contains(triple, "linux-gnu") {
        let cgcc = str.concat(tarch, "-linux-gnu-gcc")
        if str.len(sys.find_in_path(cgcc)) > 0 {
            g_drv_kind = DRV_CROSS_GCC
            g_drv_bin = cgcc
            g_drv_sig = str.concat("gcc:", cgcc)
            return true
        }
    }
    if str.contains(triple, "linux-musl") {
        let mgcc = str.concat(tarch, "-linux-musl-gcc")
        if str.len(sys.find_in_path(mgcc)) > 0 {
            g_drv_kind = DRV_CROSS_GCC
            g_drv_bin = mgcc
            g_drv_sig = str.concat("musl:", mgcc)
            return true
        }
        if str.eq(tarch, sys.arch()) && str.len(sys.find_in_path("musl-gcc")) > 0 {
            g_drv_kind = DRV_CROSS_GCC
            g_drv_bin = "musl-gcc"
            g_drv_sig = "musl-gcc"
            return true
        }
    }

    var em = StringBuilder.with_capacity(256)
    em.push_str("cannot cross-compile to `")
    em.push_str(triple)
    em.push_str("`: no cross C compiler/sysroot found in PATH.\n")
    em.push_str("  hint: install Zig (`mise use -g zig`) for zero-config cross-compilation to Linux/macOS/Windows,\n")
    em.push_str("        or pass `--cc <cross-compiler>` / `--sysroot <target-sysroot>`.")
    g_bp_err = em.finish()
    false
}

fn bp_push_drv_prefix(mut argv: StrVec, triple: str) {
    if g_drv_kind == DRV_ZIG {
        argv.push(bp_zig_bin())
        argv.push("cc")
        argv.push("-target")
        argv.push(bp_zig_target(triple))
        if str.len(g_bp_sysroot) > 0 { argv.push(str.concat("--sysroot=", g_bp_sysroot)) }
        return
    }
    if g_drv_kind == DRV_MACOS_CLANG {
        argv.push("clang")
        argv.push("-arch")
        if str.eq(bp_target_arch(triple), "aarch64") { argv.push("arm64") }
        else { argv.push("x86_64") }
        return
    }
    if g_drv_kind == DRV_CLANG_SYSROOT {
        argv.push("clang")
        argv.push(str.concat("--target=", triple))
        if str.len(g_bp_sysroot) > 0 { argv.push(str.concat("--sysroot=", g_bp_sysroot)) }
        return
    }
    if g_drv_kind == DRV_CROSS_GCC {
        let parts = str.split(g_drv_bin, " ")
        var i: i64 = 0
        while i < parts.len() {
            let p = str.trim(parts.get(i))
            if str.len(p) > 0 { argv.push(p) }
            i += 1
        }
        if str.contains(g_drv_bin, "clang") {
            argv.push(str.concat("--target=", triple))
        }
        if str.len(g_bp_sysroot) > 0 { argv.push(str.concat("--sysroot=", g_bp_sysroot)) }
        return
    }
    argv.push("clang")
}

fn bp_push_ir_obj_cmd(mut cmd_sb: StringBuilder, opt_level: i64, use_fast_dev: bool, is_cross: bool, triple: str, tmp_ll: str, tmp_o: str) {
    if !is_cross && use_fast_dev {
        cmd_sb.push_str("llc\n-O0\n-relocation-model=pic\n-filetype=obj\n-o\n")
        cmd_sb.push_str(tmp_o)
        cmd_sb.push_byte(10)
        cmd_sb.push_str(tmp_ll)
        return
    }
    if is_cross {
        if g_drv_kind == DRV_MACOS_CLANG {
            cmd_sb.push_str("clang\n-arch\n")
            if str.eq(bp_target_arch(triple), "aarch64") { cmd_sb.push_str("arm64") }
            else { cmd_sb.push_str("x86_64") }
        } else if str.len(sys.find_in_path("clang")) > 0 {
            cmd_sb.push_str("clang\n--target=")
            cmd_sb.push_str(triple)
        } else {
            cmd_sb.push_str(bp_zig_bin())
            cmd_sb.push_str("\ncc\n-target\n")
            cmd_sb.push_str(bp_zig_target(triple))
        }
        cmd_sb.push_str("\n-O")
        cmd_sb.push_i64(opt_level)
        if !bp_target_is_msvc(triple) {
            cmd_sb.push_str("\n-ffunction-sections\n-fdata-sections")
        }
        cmd_sb.push_str("\n-Wno-override-module\n-c\n")
        cmd_sb.push_str(tmp_ll)
        cmd_sb.push_str("\n-o\n")
        cmd_sb.push_str(tmp_o)
        return
    }
    cmd_sb.push_str("clang\n-O")
    cmd_sb.push_i64(opt_level)
    if opt_level >= 3 {
        let cf = bp_host_cpu_flag()
        if str.len(cf) > 0 { cmd_sb.push_byte(10); cmd_sb.push_str(cf) }
    }
    if !bp_target_is_msvc(triple) {
        cmd_sb.push_str("\n-ffunction-sections\n-fdata-sections")
    }
    cmd_sb.push_str("\n-Wno-override-module\n-c\n")
    cmd_sb.push_str(tmp_ll)
    cmd_sb.push_str("\n-o\n")
    cmd_sb.push_str(tmp_o)
}

fn bp_ensure_runtime(rt_dir: str, cache_dir: str, shared: bool, pid: i64, seq: i64) -> str with fs.Read + fs.Write {
    let rt_src = embedded_full_runtime_c()
    let is_cross = bp_is_cross_active()
    let triple = bp_effective_triple()
    let target_is_win = bp_target_is_windows(triple)
    let target_is_mac = bp_target_is_macos(triple)

    var key_sb = StringBuilder.with_capacity(str.len(rt_src) + 192)
    key_sb.push_str("grace-rt-v4|")
    key_sb.push_str(triple)
    key_sb.push_byte(124)
    key_sb.push_str(g_drv_sig)
    key_sb.push_byte(124)
    if shared { key_sb.push_str("so|") } else { key_sb.push_str("obj|") }
    if bp_use_cpu_native() { key_sb.push_str("nat|") }
    key_sb.push_str(rt_src)
    let full_hash = crypto.sha256_str(key_sb.finish())
    let short_h = str.slice(full_hash, 0, 24)

    var fname: str = ""
    if shared {
        if target_is_mac {
            fname = str.concat("libgrace_rt_", str.concat(short_h, ".dylib"))
        } else {
            fname = str.concat("libgrace_rt_", str.concat(short_h, ".so"))
        }
    } else if is_cross {
        fname = str.concat("grace_rt_", str.concat(bp_target_slug(triple), str.concat("_", str.concat(short_h, ".o"))))
    } else {
        fname = str.concat("grace_rt_", str.concat(short_h, ".o"))
    }
    let dest = fs.path_join(rt_dir, fname)
    if !sys.has_env("GRACE_NO_RT_CACHE") && fs.is_file(dest) {
        return dest
    }

    var tmp_sb = StringBuilder.with_capacity(64)
    tmp_sb.push_str("rt_")
    tmp_sb.push_str(short_h)
    tmp_sb.push_str(".tmp.")
    tmp_sb.push_i64(pid)
    tmp_sb.push_byte(46)
    tmp_sb.push_i64(seq)
    let tmp_out = fs.path_join(rt_dir, tmp_sb.finish())

    var argv = StrVec.with_capacity(20)
    bp_push_drv_prefix(argv, triple)
    argv.push("-O3")
    if !is_cross {
        let cf = bp_host_cpu_flag()
        if str.len(cf) > 0 { argv.push(cf) }
    }
    if !target_is_win { argv.push("-fPIC") }
    if shared {
        if target_is_mac {
            argv.push("-dynamiclib")
            argv.push("-install_name")
            argv.push(dest)
        } else {
            argv.push("-shared")
        }
        if !target_is_win {
            argv.push("-pthread")
            if !target_is_mac {
                argv.push("-ldl")
                argv.push("-lm")
            }
        }
    } else {
        if !bp_target_is_msvc(triple) {
            argv.push("-ffunction-sections")
            argv.push("-fdata-sections")
        }
        argv.push("-c")
    }

    var rc: i64 = 0
    if is_cross {
        // Write temp `.c` file for universal compatibility with zig cc / mingw / cross-gcc
        let tmp_c = str.concat(tmp_out, ".c")
        if !fs.write_text(tmp_c, rt_src) {
            g_bp_err = str.concat("failed to write temp runtime C source ", tmp_c)
            return ""
        }
        argv.push(tmp_c)
        argv.push("-o")
        argv.push(tmp_out)
        rc = sys.exec_capture(argv)
        let _ = fs.remove(tmp_c)
    } else {
        argv.push("-x")
        argv.push("c")
        argv.push("-")
        argv.push("-o")
        argv.push(tmp_out)
        rc = sys.exec_capture_stdin(argv, rt_src)
    }

    if rc != 0 {
        let _ = fs.remove(tmp_out)
        g_bp_err = str.concat("C runtime compilation failed for `", str.concat(triple, str.concat("`:\n", sys.last_stderr())))
        return ""
    }
    if !fs.rename(tmp_out, dest) {
        if fs.is_file(dest) {
            let _ = fs.remove(tmp_out)
        } else {
            return tmp_out
        }
    }
    dest
}

fn bp_push_link_tail(mut link_argv: StrVec, is_cross: bool, triple: str, fast_ld: str, use_fast_dev: bool, rt_dir: str) {
    let target_is_win = bp_target_is_windows(triple)
    let target_is_mac = bp_target_is_macos(triple)
    let target_is_msvc = bp_target_is_msvc(triple)

    if !use_fast_dev {
        if !is_cross && str.len(fast_ld) > 0 { link_argv.push(fast_ld) }
        if target_is_mac { link_argv.push("-Wl,-dead_strip") }
        else if !target_is_msvc { link_argv.push("-Wl,--gc-sections") }
    }
    if target_is_win {
        link_argv.push("-lws2_32")
    } else {
        link_argv.push("-pthread")
        if !target_is_mac {
            link_argv.push("-ldl")
            link_argv.push("-lm")
        }
        if use_fast_dev && !target_is_mac {
            link_argv.push(str.concat("-Wl,-rpath,", rt_dir))
        }
    }
}

/// Compiles monolithic `ir` to a content-addressed cached native/cross executable,
/// returning its path (or `""` on error, with details in `bp_last_error()`).
pub fn bp_compile_ir_to_cached_bin(ir: str, opt_level: i64, checked_arith: bool) -> str with fs.Read + fs.Write {
    g_bp_err = ""
    g_bp_seq += 1
    let seq = g_bp_seq
    let pid = sys.pid()
    let os = sys.os()
    let arch = sys.arch()

    let cache_dir = bp_cache_dir()
    let rt_dir = fs.path_join(cache_dir, "rt")
    let bin_dir = fs.path_join(cache_dir, "bin")
    let _ = fs.mkdir_all(rt_dir)
    let _ = fs.mkdir_all(bin_dir)

    if !bp_resolve_driver(cache_dir) { return "" }

    let is_cross = bp_is_cross_active()
    let triple = bp_effective_triple()
    let target_is_win = bp_target_is_windows(triple)
    let no_cache = sys.has_env("GRACE_NO_CACHE")
    let use_fast_dev = !is_cross && opt_level == 0 && !str.eq(os, "windows") && bp_has_llc()
    let fast_ld = bp_fast_linker()
    let rt_art = bp_ensure_runtime(rt_dir, cache_dir, use_fast_dev, pid, seq)
    if str.len(rt_art) == 0 { return "" }

    // Content-addressed binary cache key (target-isolated!)
    var key_sb = StringBuilder.with_capacity(str.len(ir) + 192)
    key_sb.push_str("grace-bin-v3|")
    key_sb.push_str(triple)
    key_sb.push_byte(124)
    key_sb.push_str(g_drv_sig)
    key_sb.push_byte(124)
    key_sb.push_str(rt_art)
    key_sb.push_byte(124)
    key_sb.push_i64(opt_level)
    key_sb.push_byte(124)
    if checked_arith { key_sb.push_byte(49) } else { key_sb.push_byte(48) }
    key_sb.push_byte(124)
    if use_fast_dev { key_sb.push_byte(49) } else { key_sb.push_byte(48) }
    key_sb.push_byte(124)
    if bp_use_cpu_native() && opt_level >= 3 { key_sb.push_str("nat|") }
    key_sb.push_str(fast_ld)
    key_sb.push_byte(124)
    key_sb.push_str(ir)
    let bin_hash = crypto.sha256_str(key_sb.finish())
    var bin_name = str.slice(bin_hash, 0, 32)
    if target_is_win { bin_name = str.concat(bin_name, ".exe") }
    let cached_bin = fs.path_join(bin_dir, bin_name)

    if !no_cache && fs.is_file(cached_bin) {
        return cached_bin
    }

    var tb_sb = StringBuilder.with_capacity(64)
    tb_sb.push_str(str.slice(bin_hash, 0, 16))
    tb_sb.push_str(".tmp.")
    tb_sb.push_i64(pid)
    tb_sb.push_byte(46)
    tb_sb.push_i64(seq)
    if target_is_win { tb_sb.push_str(".exe") }
    let tmp_bin = fs.path_join(bin_dir, tb_sb.finish())

    if is_cross {
        // Cross single-module path: compile `.ll` -> `.o` via target clang/zig, then link with cross driver + target `rt_art`
        let tmp_ll = str.concat(tmp_bin, ".ll")
        let tmp_o = str.concat(tmp_bin, ".o")
        if !fs.write_text(tmp_ll, ir) {
            g_bp_err = str.concat("failed to write temp IR ", tmp_ll)
            return ""
        }
        var cmd_sb = StringBuilder.with_capacity(192)
        bp_push_ir_obj_cmd(cmd_sb, opt_level, false, true, triple, tmp_ll, tmp_o)
        let obj_argv = str.split(cmd_sb.finish(), "\n")
        let orc = sys.exec_capture(obj_argv)
        let _ = fs.remove(tmp_ll)
        if orc != 0 {
            let _ = fs.remove(tmp_o)
            g_bp_err = str.concat("cross object compilation failed:\n", sys.last_stderr())
            return ""
        }

        var link_argv = StrVec.with_capacity(18)
        bp_push_drv_prefix(link_argv, triple)
        link_argv.push(tmp_o)
        link_argv.push(rt_art)
        bp_push_link_tail(link_argv, true, triple, "", false, rt_dir)
        link_argv.push("-o")
        link_argv.push(tmp_bin)
        let krc = sys.exec_capture(link_argv)
        let _ = fs.remove(tmp_o)
        if krc != 0 {
            let _ = fs.remove(tmp_bin)
            g_bp_err = str.concat("cross linker failed:\n", sys.last_stderr())
            return ""
        }
    } else if use_fast_dev {
        let tmp_obj = str.concat(tmp_bin, ".o")
        var llc_argv = StrVec.with_capacity(8)
        llc_argv.push("llc")
        llc_argv.push("-O0")
        llc_argv.push("-relocation-model=pic")
        llc_argv.push("-filetype=obj")
        llc_argv.push("-o")
        llc_argv.push(tmp_obj)
        let lrc = sys.exec_capture_stdin(llc_argv, ir)
        if lrc != 0 {
            let _ = fs.remove(tmp_obj)
            g_bp_err = str.concat("llc failed:\n", sys.last_stderr())
            return ""
        }

        var link_argv = StrVec.with_capacity(12)
        link_argv.push(bp_cc_linker())
        if str.len(fast_ld) > 0 { link_argv.push(fast_ld) }
        link_argv.push(tmp_obj)
        link_argv.push(rt_art)
        bp_push_link_tail(link_argv, false, triple, fast_ld, true, rt_dir)
        link_argv.push("-o")
        link_argv.push(tmp_bin)
        let krc = sys.exec_capture(link_argv)
        let _ = fs.remove(tmp_obj)
        if krc != 0 {
            let _ = fs.remove(tmp_bin)
            g_bp_err = str.concat("linker failed:\n", sys.last_stderr())
            return ""
        }
    } else {
        var argv = StrVec.with_capacity(20)
        argv.push("clang")
        argv.push(str.concat("-O", str.from_i64(opt_level)))
        if opt_level >= 3 {
            let cf = bp_host_cpu_flag()
            if str.len(cf) > 0 { argv.push(cf) }
        }
        if str.len(fast_ld) > 0 { argv.push(fast_ld) }
        if bp_target_is_macos(triple) { argv.push("-Wl,-dead_strip") }
        else if !bp_target_is_msvc(triple) { argv.push("-Wl,--gc-sections") }
        if target_is_win { argv.push("-lws2_32") }
        else {
            argv.push("-pthread")
            if !bp_target_is_macos(triple) {
                argv.push("-ldl")
                argv.push("-lm")
            }
        }
        argv.push("-Wno-override-module")
        argv.push("-x")
        argv.push("ir")
        argv.push("-")
        argv.push("-x")
        argv.push("none")
        argv.push(rt_art)
        argv.push("-o")
        argv.push(tmp_bin)
        let crc = sys.exec_capture_stdin(argv, ir)
        if crc != 0 {
            let _ = fs.remove(tmp_bin)
            g_bp_err = str.concat("clang failed:\n", sys.last_stderr())
            return ""
        }
    }

    if no_cache { return tmp_bin }
    if !fs.rename(tmp_bin, cached_bin) {
        if fs.is_file(cached_bin) {
            let _ = fs.remove(tmp_bin)
        } else {
            return tmp_bin
        }
    }
    cached_bin
}

fn bp_place_cached_bin(cached: str, output_bin: str) -> bool with fs.Read + fs.Write {
    let parent = fs.path_parent(output_bin)
    if str.len(parent) > 0 { let _ = fs.mkdir_all(parent) }

    if sys.has_env("GRACE_NO_CACHE") {
        if !fs.rename(cached, output_bin) {
            let _ = fs.remove(output_bin)
            if !fs.copy_file(cached, output_bin) {
                g_bp_err = str.concat("failed to write ", output_bin)
                return false
            }
            let _ = fs.chmod_exec(output_bin)
            let _ = fs.remove(cached)
        }
        return true
    }

    g_bp_seq += 1
    var tmp_sb = StringBuilder.with_capacity(str.len(output_bin) + 32)
    tmp_sb.push_str(output_bin)
    tmp_sb.push_str(".tmp.")
    tmp_sb.push_i64(sys.pid())
    tmp_sb.push_byte(46)
    tmp_sb.push_i64(g_bp_seq)
    let tmp_out = tmp_sb.finish()
    let _ = fs.remove(tmp_out)

    if !fs.hard_link(cached, tmp_out) {
        if !fs.copy_file(cached, tmp_out) {
            g_bp_err = str.concat("failed to copy cached binary to ", output_bin)
            return false
        }
        let _ = fs.chmod_exec(tmp_out)
    }
    if !fs.rename(tmp_out, output_bin) {
        let _ = fs.remove(output_bin)
        if !fs.rename(tmp_out, output_bin) {
            let _ = fs.remove(tmp_out)
            g_bp_err = str.concat("failed to place ", output_bin)
            return false
        }
    }
    true
}

/// Compiles `ir` to `output_bin` via content-addressed cache + atomic hard_link/rename.
pub fn bp_compile_ir_to_binary(ir: str, output_bin: str, opt_level: i64, checked_arith: bool) -> bool with fs.Read + fs.Write {
    let cached = bp_compile_ir_to_cached_bin(ir, opt_level, checked_arith)
    if str.len(cached) == 0 { return false }
    bp_place_cached_bin(cached, output_bin)
}

fn bp_run_par_cmds(cmds: StrVec) -> i64 {
    sys.exec_parallel(cmds, 0)
}

/// Compiles a multi-module Grace program using per-module `.gmeta` + `.o` caching
/// with transitive early-cutoff ABI hashing, target-isolated `.o`/runtime caches,
/// and parallel `llc`/`clang -c` workers (works identically for host & cross builds!).
pub fn bp_compile_separate_to_cached_bin(
    mod_node: i64, opt_level: i64, checked_arith: bool, is_test_runner: bool
) -> str with fs.Read + fs.Write {
    g_bp_err = ""
    g_bp_mod_cached = 0
    g_bp_mod_total = 0
    g_bp_seq += 1
    let seq = g_bp_seq
    let pid = sys.pid()
    let os = sys.os()
    let no_cache = sys.has_env("GRACE_NO_CACHE")

    let cache_dir = bp_cache_dir()
    let rt_dir = fs.path_join(cache_dir, "rt")
    let bin_dir = fs.path_join(cache_dir, "bin")
    let obj_dir = fs.path_join(cache_dir, "obj")
    let _ = fs.mkdir_all(rt_dir)
    let _ = fs.mkdir_all(bin_dir)
    let _ = fs.mkdir_all(obj_dir)

    if !bp_resolve_driver(cache_dir) { return "" }

    let is_cross = bp_is_cross_active()
    let triple = bp_effective_triple()
    let target_is_win = bp_target_is_windows(triple)
    let use_fast_dev = !is_cross && opt_level == 0 && !str.eq(os, "windows") && bp_has_llc()
    let mode_key = bp_mode_key(opt_level, checked_arith)
    let fast_ld = bp_fast_linker()

    // 1. Prescan once, compute transitive early-cutoff ABI hashes, and save `.gmeta` files
    cg_prepare_separate(mod_node, checked_arith, !no_cache)

    let rt_art = bp_ensure_runtime(rt_dir, cache_dir, use_fast_dev, pid, seq)
    if str.len(rt_art) == 0 { return "" }

    // 2. Deterministic module link order: module 0 (`main`) first, then sorted by canonical key
    var ord = Vec.with_capacity(g_mod_count)
    ord.push(0)
    var sub_keys = StrVec.with_capacity(g_mod_count)
    var mi: i64 = 1
    while mi < g_mod_count {
        sub_keys.push(g_mod_key.get(mi))
        mi += 1
    }
    sub_keys.sort()
    mi = 0
    while mi < sub_keys.len() {
        let mid = g_mod_by_key.get_or(sub_keys.get(mi), -1)
        if mid > 0 { ord.push(mid) }
        mi += 1
    }
    let nmods = ord.len()
    g_bp_mod_total = nmods

    // 3. Compute target-isolated content-addressed `.o` hash for every module & binary cache key
    var obj_paths = StrVec.with_capacity(nmods)
    var obj_hashes = StrVec.with_capacity(nmods)
    var obj_is_tmp = Vec.zeroed(nmods)
    var dirty_ord = Vec.with_capacity(nmods)

    var bin_key_sb = StringBuilder.with_capacity(320 + nmods * 72)
    bin_key_sb.push_str("grace-sepbin-v2|")
    bin_key_sb.push_str(triple)
    bin_key_sb.push_byte(124)
    bin_key_sb.push_str(g_drv_sig)
    bin_key_sb.push_byte(124)
    bin_key_sb.push_str(rt_art)
    bin_key_sb.push_byte(124)
    bin_key_sb.push_str(mode_key)
    bin_key_sb.push_byte(124)
    bin_key_sb.push_str(fast_ld)
    bin_key_sb.push_byte(124)
    if is_test_runner { bin_key_sb.push_byte(49) } else { bin_key_sb.push_byte(48) }

    var oi: i64 = 0
    while oi < nmods {
        let m: i64 = ord[oi]
        let mkey = g_mod_key.get(m)
        var mk_m = mode_key
        if is_test_runner && m == 0 { mk_m = str.concat(mode_key, "|test") }
        let oh = gmeta_compute_obj_hash(
            mkey, g_mod_src_hash.get(m), g_mod_incs_str.get(m), g_mod_deps_str.get(m), mk_m
        )
        let opath = gmeta_obj_path(mkey, oh)
        obj_hashes.push(oh)
        obj_paths.push(opath)
        bin_key_sb.push_byte(124)
        bin_key_sb.push_str(mkey)
        bin_key_sb.push_byte(61)
        bin_key_sb.push_str(oh)
        if !no_cache && fs.is_file(opath) {
            g_bp_mod_cached += 1
        } else {
            dirty_ord.push(oi)
        }
        oi += 1
    }

    let bin_hash = crypto.sha256_str(bin_key_sb.finish())
    var bin_name = str.slice(bin_hash, 0, 32)
    if target_is_win { bin_name = str.concat(bin_name, ".exe") }
    let cached_bin = fs.path_join(bin_dir, bin_name)

    // Fast warm-cache hit: every module `.o` hash matches and linked binary already exists!
    if !no_cache && fs.is_file(cached_bin) {
        g_bp_mod_cached = nmods
        return cached_bin
    }

    // 4. Emit standalone LLVM IR for dirty modules only & compile them in parallel!
    let ndirty = dirty_ord.len()
    if ndirty > 0 {
        var par_cmds = StrVec.with_capacity(ndirty)
        var tmp_lls = StrVec.with_capacity(ndirty)
        var tmp_objs = StrVec.with_capacity(ndirty)

        var di: i64 = 0
        while di < ndirty {
            let idx: i64 = dirty_ord[di]
            let m: i64 = ord[idx]
            let oh = obj_hashes.get(idx)
            var pfx = mod_sym_prefix(g_mod_key.get(m))
            if str.len(pfx) == 0 { pfx = "gm_main" }

            var stem_sb = StringBuilder.with_capacity(64)
            stem_sb.push_str(pfx)
            stem_sb.push_byte(95)
            stem_sb.push_str(str.slice(oh, 0, 16))
            stem_sb.push_str(".tmp.")
            stem_sb.push_i64(pid)
            stem_sb.push_byte(46)
            stem_sb.push_i64(seq)
            stem_sb.push_byte(46)
            stem_sb.push_i64(m)
            let stem = stem_sb.finish()

            let tmp_ll = fs.path_join(obj_dir, str.concat(stem, ".ll"))
            let tmp_o = fs.path_join(obj_dir, str.concat(stem, ".o"))
            let ir = cg_emit_one_module(mod_node, m, checked_arith, is_test_runner)
            if !fs.write_text(tmp_ll, ir) {
                var ci: i64 = 0
                while ci < tmp_lls.len() { let _ = fs.remove(tmp_lls.get(ci)); ci += 1 }
                g_bp_err = str.concat("failed to write temporary IR ", tmp_ll)
                return ""
            }
            tmp_lls.push(tmp_ll)
            tmp_objs.push(tmp_o)

            var cmd_sb = StringBuilder.with_capacity(224)
            bp_push_ir_obj_cmd(cmd_sb, opt_level, use_fast_dev, is_cross, triple, tmp_ll, tmp_o)
            par_cmds.push(cmd_sb.finish())
            di += 1
        }

        let crc = bp_run_par_cmds(par_cmds)
        di = 0
        while di < tmp_lls.len() {
            let _ = fs.remove(tmp_lls.get(di))
            di += 1
        }
        if crc != 0 {
            di = 0
            while di < tmp_objs.len() { let _ = fs.remove(tmp_objs.get(di)); di += 1 }
            g_bp_err = str.concat("module compilation failed:\n", sys.last_stderr())
            return ""
        }

        // Atomically commit compiled `.o` files into `$CACHE_DIR/obj/`
        di = 0
        while di < ndirty {
            let idx: i64 = dirty_ord[di]
            let tmp_o = tmp_objs.get(di)
            let dest_o = obj_paths.get(idx)
            if no_cache {
                obj_paths.set(idx, tmp_o)
                obj_is_tmp[idx] = 1
            } else if !fs.rename(tmp_o, dest_o) {
                if fs.is_file(dest_o) {
                    let _ = fs.remove(tmp_o)
                } else {
                    obj_paths.set(idx, tmp_o)
                    obj_is_tmp[idx] = 1
                }
            }
            di += 1
        }
    }

    // 5. Link all module `.o` files (in deterministic order) + target cached runtime
    var tb_sb = StringBuilder.with_capacity(64)
    tb_sb.push_str(str.slice(bin_hash, 0, 16))
    tb_sb.push_str(".tmp.")
    tb_sb.push_i64(pid)
    tb_sb.push_byte(46)
    tb_sb.push_i64(seq)
    if target_is_win { tb_sb.push_str(".exe") }
    let tmp_bin = fs.path_join(bin_dir, tb_sb.finish())

    var link_argv = StrVec.with_capacity(nmods + 16)
    if use_fast_dev {
        link_argv.push(bp_cc_linker())
        if str.len(fast_ld) > 0 { link_argv.push(fast_ld) }
        oi = 0
        while oi < nmods { link_argv.push(obj_paths.get(oi)); oi += 1 }
        link_argv.push(rt_art)
        bp_push_link_tail(link_argv, false, triple, fast_ld, true, rt_dir)
        link_argv.push("-o")
        link_argv.push(tmp_bin)
    } else {
        bp_push_drv_prefix(link_argv, triple)
        oi = 0
        while oi < nmods { link_argv.push(obj_paths.get(oi)); oi += 1 }
        link_argv.push(rt_art)
        bp_push_link_tail(link_argv, is_cross, triple, fast_ld, false, rt_dir)
        link_argv.push("-o")
        link_argv.push(tmp_bin)
    }

    let krc = sys.exec_capture(link_argv)
    oi = 0
    while oi < nmods {
        if obj_is_tmp[oi] != 0 { let _ = fs.remove(obj_paths.get(oi)) }
        oi += 1
    }
    if krc != 0 {
        let _ = fs.remove(tmp_bin)
        g_bp_err = str.concat("linker failed:\n", sys.last_stderr())
        return ""
    }

    if no_cache { return tmp_bin }
    if !fs.rename(tmp_bin, cached_bin) {
        if fs.is_file(cached_bin) {
            let _ = fs.remove(tmp_bin)
        } else {
            return tmp_bin
        }
    }
    cached_bin
}

/// Compiles a multi-module Grace program to `output_bin` via per-module `.o` + `.gmeta` caching.
pub fn bp_compile_separate_to_binary(
    mod_node: i64, output_bin: str, opt_level: i64, checked_arith: bool
) -> bool with fs.Read + fs.Write {
    let cached = bp_compile_separate_to_cached_bin(mod_node, opt_level, checked_arith, false)
    if str.len(cached) == 0 { return false }
    bp_place_cached_bin(cached, output_bin)
}

// ---------------------------------------------------------------------------
// Native UI Web Backend (`--target web`: LLVM IR + C UI Runtime -> Wasm32 + Browser DOM)
// ---------------------------------------------------------------------------

fn bp_ensure_web_runtime(rt_dir: str, zig_bin: str, pid: i64, seq: i64) -> str with fs.Read + fs.Write {
    let rt_src = embedded_full_runtime_c()
    var key_sb = StringBuilder.with_capacity(str.len(rt_src) + 96)
    key_sb.push_str("grace-web-rt-v1|wasm32-wasi|")
    key_sb.push_str(zig_bin)
    key_sb.push_byte(124)
    key_sb.push_str(rt_src)
    let short_h = str.slice(crypto.sha256_str(key_sb.finish()), 0, 24)
    let dest = fs.path_join(rt_dir, str.concat("grace_rt_web_", str.concat(short_h, ".o")))
    if !sys.has_env("GRACE_NO_RT_CACHE") && fs.is_file(dest) {
        return dest
    }

    var tmp_sb = StringBuilder.with_capacity(64)
    tmp_sb.push_str("rt_web_")
    tmp_sb.push_str(short_h)
    tmp_sb.push_str(".tmp.")
    tmp_sb.push_i64(pid)
    tmp_sb.push_byte(46)
    tmp_sb.push_i64(seq)
    let tmp_out = fs.path_join(rt_dir, tmp_sb.finish())
    let tmp_c = str.concat(tmp_out, ".c")
    if !fs.write_text(tmp_c, rt_src) {
        g_bp_err = str.concat("failed to write temp web runtime C source ", tmp_c)
        return ""
    }

    var argv = StrVec.with_capacity(14)
    argv.push(zig_bin)
    argv.push("cc")
    argv.push("-target")
    argv.push("wasm32-wasi")
    argv.push("-Os")
    argv.push("-ffunction-sections")
    argv.push("-fdata-sections")
    argv.push("-c")
    argv.push(tmp_c)
    argv.push("-o")
    argv.push(tmp_out)
    let rc = sys.exec_capture(argv)
    let _ = fs.remove(tmp_c)
    if rc != 0 {
        let _ = fs.remove(tmp_out)
        g_bp_err = str.concat("web runtime C compilation failed (wasm32-wasi):\n", sys.last_stderr())
        return ""
    }
    if !fs.rename(tmp_out, dest) {
        if fs.is_file(dest) { let _ = fs.remove(tmp_out) }
        else { return tmp_out }
    }
    dest
}

/// Compiles full Grace LLVM IR (with `wasm32-unknown-wasi` triple) + C UI web runtime
/// into a stripped, GC'd `.wasm` reactor cached in `$CACHE_DIR/bin/`.
pub fn bp_compile_ir_to_cached_web_wasm(ir: str, opt_level: i64, checked_arith: bool) -> str with fs.Read + fs.Write {
    g_bp_err = ""
    g_bp_seq += 1
    let seq = g_bp_seq
    let pid = sys.pid()
    let no_cache = sys.has_env("GRACE_NO_CACHE")

    let zig_bin = bp_zig_bin()
    if str.len(zig_bin) == 0 {
        g_bp_err = "cannot build `--target web`: `zig` (with wasm32-wasi libc/lld) was not found in PATH.\n  hint: install Zig (`mise use -g zig`) for zero-config WebAssembly + browser DOM builds."
        return ""
    }

    let cache_dir = bp_cache_dir()
    let rt_dir = fs.path_join(cache_dir, "rt")
    let bin_dir = fs.path_join(cache_dir, "bin")
    let _ = fs.mkdir_all(rt_dir)
    let _ = fs.mkdir_all(bin_dir)

    let rt_art = bp_ensure_web_runtime(rt_dir, zig_bin, pid, seq)
    if str.len(rt_art) == 0 { return "" }

    var key_sb = StringBuilder.with_capacity(str.len(ir) + 160)
    key_sb.push_str("grace-web-wasm-v1|")
    key_sb.push_str(zig_bin)
    key_sb.push_byte(124)
    key_sb.push_str(rt_art)
    key_sb.push_byte(124)
    key_sb.push_i64(opt_level)
    key_sb.push_byte(124)
    if checked_arith { key_sb.push_byte(49) } else { key_sb.push_byte(48) }
    key_sb.push_byte(124)
    key_sb.push_str(ir)
    let whash = crypto.sha256_str(key_sb.finish())
    let cached_wasm = fs.path_join(bin_dir, str.concat(str.slice(whash, 0, 32), ".wasm"))
    if !no_cache && fs.is_file(cached_wasm) {
        return cached_wasm
    }

    var tb_sb = StringBuilder.with_capacity(64)
    tb_sb.push_str(str.slice(whash, 0, 16))
    tb_sb.push_str(".tmp.")
    tb_sb.push_i64(pid)
    tb_sb.push_byte(46)
    tb_sb.push_i64(seq)
    let tmp_base = fs.path_join(bin_dir, tb_sb.finish())
    let tmp_ll = str.concat(tmp_base, ".ll")
    let tmp_o = str.concat(tmp_base, ".o")
    let tmp_wasm = str.concat(tmp_base, ".wasm")

    if !fs.write_text(tmp_ll, ir) {
        g_bp_err = str.concat("failed to write temp web IR ", tmp_ll)
        return ""
    }

    var opt_flag = "-Os"
    if opt_level == 0 { opt_flag = "-O0" }
    else if opt_level == 1 { opt_flag = "-O1" }
    else if opt_level == 2 { opt_flag = "-O2" }

    var obj_argv = StrVec.with_capacity(14)
    obj_argv.push(zig_bin)
    obj_argv.push("cc")
    obj_argv.push("-target")
    obj_argv.push("wasm32-wasi")
    obj_argv.push(opt_flag)
    obj_argv.push("-ffunction-sections")
    obj_argv.push("-fdata-sections")
    obj_argv.push("-Wno-override-module")
    obj_argv.push("-c")
    obj_argv.push(tmp_ll)
    obj_argv.push("-o")
    obj_argv.push(tmp_o)
    let orc = sys.exec_capture(obj_argv)
    let _ = fs.remove(tmp_ll)
    if orc != 0 {
        let _ = fs.remove(tmp_o)
        g_bp_err = str.concat("web wasm32 object compilation failed:\n", sys.last_stderr())
        return ""
    }

    var link_argv = StrVec.with_capacity(16)
    link_argv.push(zig_bin)
    link_argv.push("cc")
    link_argv.push("-target")
    link_argv.push("wasm32-wasi")
    link_argv.push(opt_flag)
    link_argv.push("-mexec-model=reactor")
    link_argv.push("-Wl,--gc-sections")
    link_argv.push("-Wl,--strip-all")
    link_argv.push(tmp_o)
    link_argv.push(rt_art)
    link_argv.push("-o")
    link_argv.push(tmp_wasm)
    let krc = sys.exec_capture(link_argv)
    let _ = fs.remove(tmp_o)
    if krc != 0 {
        let _ = fs.remove(tmp_wasm)
        g_bp_err = str.concat("web wasm32 linker failed:\n", sys.last_stderr())
        return ""
    }

    if no_cache { return tmp_wasm }
    if !fs.rename(tmp_wasm, cached_wasm) {
        if fs.is_file(cached_wasm) { let _ = fs.remove(tmp_wasm) }
        else { return tmp_wasm }
    }
    cached_wasm
}

fn bp_web_html_shell(title: str, inline_js: bool, wasm_b64: str) -> str {
    var sb = StringBuilder.with_capacity(16384 + str.len(wasm_b64))
    sb.push_str("<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n")
    sb.push_str("<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n")
    sb.push_str("<meta name=\"theme-color\" content=\"#050505\">\n")
    sb.push_str("<link rel=\"icon\" type=\"image/svg+xml\" href=\"./favicon.svg\">\n")
    sb.push_str("<title>")
    sb.push_str(title)
    sb.push_str("</title>\n<style>\n")
    sb.push_str("*,*::before,*::after{box-sizing:border-box}\n")
    sb.push_str("html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:#050505;")
    sb.push_str("font-family:-apple-system,BlinkMacSystemFont,'Inter','Segoe UI',Roboto,Helvetica,Arial,sans-serif;")
    sb.push_str("-webkit-font-smoothing:antialiased;-moz-osx-font-smoothing:grayscale}\n")
    sb.push_str("::-webkit-scrollbar{width:8px;height:8px}::-webkit-scrollbar-track{background:transparent}")
    sb.push_str("::-webkit-scrollbar-thumb{background:rgba(140,137,130,0.35);border-radius:9999px}\n")
    sb.push_str("</style>\n</head>\n<body>\n<div id=\"grace-root\"></div>\n")
    if inline_js {
        sb.push_str("<script>\n")
        sb.push_str(embedded_ui_web_host_js())
        sb.push_str("\nwindow.__graceBootWeb({wasmBase64:\"")
        sb.push_str(wasm_b64)
        sb.push_str("\"});\n</script>\n")
    } else {
        sb.push_str("<script src=\"./grace_web.js\"></script>\n")
        sb.push_str("<script>window.__graceBootWeb({wasmUrl:\"./app.wasm\"});</script>\n")
    }
    sb.push_str("</body>\n</html>\n")
    sb.finish()
}

/// Writes a deployable browser bundle from `cached_wasm`:
/// - If `out_path` ends with `.html`: writes a single self-contained standalone `.html` (inline WASM + JS).
/// - Otherwise: writes directory `out_path/` containing `index.html`, `grace_web.js`, and `app.wasm`.
pub fn bp_write_web_bundle(cached_wasm: str, out_path: str, title: str) -> bool with fs.Read + fs.Write {
    if str.ends_with(out_path, ".html") || str.ends_with(out_path, ".htm") {
        let parent = fs.path_parent(out_path)
        if str.len(parent) > 0 { let _ = fs.mkdir_all(parent) }
        let wbytes = fs.read_bytes(cached_wasm)
        let b64 = enc.base64_encode_bytes(wbytes)
        let html = bp_web_html_shell(title, true, b64)
        if !fs.write_text(out_path, html) {
            g_bp_err = str.concat("failed to write standalone HTML ", out_path)
            return false
        }
        return true
    }
    if !fs.mkdir_all(out_path) {
        g_bp_err = str.concat("failed to create web output directory ", out_path)
        return false
    }
    let wasm_dest = fs.path_join(out_path, "app.wasm")
    let js_dest = fs.path_join(out_path, "grace_web.js")
    let html_dest = fs.path_join(out_path, "index.html")
    if !fs.copy_file(cached_wasm, wasm_dest) {
        g_bp_err = str.concat("failed to copy wasm to ", wasm_dest)
        return false
    }
    if !fs.write_text(js_dest, embedded_ui_web_host_js()) {
        g_bp_err = str.concat("failed to write ", js_dest)
        return false
    }
    if !fs.write_text(html_dest, bp_web_html_shell(title, false, "")) {
        g_bp_err = str.concat("failed to write ", html_dest)
        return false
    }
    true
}

/// Returns a cache directory ready to serve a live web app via `grace run --target web`.
pub fn bp_web_dev_bundle_dir(cached_wasm: str, title: str) -> str with fs.Read + fs.Write {
    let cache_dir = bp_cache_dir()
    let dev_dir = fs.path_join(cache_dir, "web_dev")
    let _ = fs.mkdir_all(dev_dir)
    if !bp_write_web_bundle(cached_wasm, dev_dir, title) { return "" }
    dev_dir
}
