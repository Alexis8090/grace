// compiler/main.grace — Self-Hosted Grace Compiler & CLI Driver.
//
// 100% pure Grace + C/SIMD runtime, ZERO Rust dependencies.
// Commands:
//   new, check, test, run, build (--dev|--release|--target wasm32|--emit-ir|--portable-ir),
//   web build, web dev, fmt, lint, audit, repl, lsp, --version, --help.

use std.str
use std.io
use std.fs
use std.sys
use std.time
use std.bytes
use std.http
use compiler.embedded.*
use compiler.ast.*
use compiler.parser.*
use compiler.checker.*
use compiler.llvm_codegen.*
use compiler.wasm_codegen.*
use compiler.elf_direct.*
use compiler.build_pipe.*
use compiler.fmt_lint_lsp.*
use compiler.docgen.*
use compiler.pkg.*

fn print_version() {
    println(str.concat("grace ", str.concat(GRACE_VERSION, " (self-hosted, llvm, wasm32, dbm-verifier, algebraic-effects)")))
}

fn print_help() {
    println("Grace — Self-Hosted Systems & Web Language Compiler")
    println("")
    println("USAGE:")
    println("  grace <command> [options] [args...]")
    println("")
    println("COMMANDS:")
    println("  new [--lib] <name>       Create a new Grace app or library package (`package.grace`)")
    println("  add <spec> [flags]       Add local path, `github:owner/repo`, or git dependency")
    println("  install                  Install & lock all dependencies from `package.grace`")
    println("  remove <alias>           Remove a dependency from `package.grace` & `grace.lock`")
    println("  pkg <add|install|rm|ls>  Manage package dependencies")
    println("  check [file]             Parse, type/borrow/effect check & DBM verify")
    println("  test <file>              Compile & run all `test \"...\"` blocks natively")
    println("  run [file] [flags]       Compile & run a Grace program natively (or `--target web`)")
    println("  build [file] [flags]     Compile to native binary, web bundle, cross-target, LLVM IR, or Wasm32")
    println("    --dev / -O0              Fast dev build (~15 ms via llc -O0 + shared runtime)")
    println("    --release / -O3          Standalone optimized binary (~30 ms)")
    println("    --cpu=native             Tune host `-O3` codegen for local CPU (`-march=native`)")
    println("    --supercompile           Effect-verified pure-program residualizer (142 B+ zero-libc ELF)")
    println("    --target <target>        Target: web, linux-x64, linux-arm64, linux-x64-musl,")
    println("                             linux-arm64-musl, macos-arm64, macos-x64, windows-x64,")
    println("                             windows-arm64, wasm32, or any LLVM target triple")
    println("    --cc <compiler>          Override cross C compiler/linker (e.g. `zig cc`, `mingw32-gcc`)")
    println("    --sysroot <dir>          Explicit sysroot directory for cross-linking")
    println("    --emit-ir                Write LLVM IR (.ll) instead of linking")
    println("    --portable-ir            Omit target triple for cross-platform bootstrap")
    println("    --checked-arith          Enable signed integer overflow traps")
    println("    -o <path>                Output path")
    println("  web build <dir> [-o out] Build Grace static website & Wasm32 browser islands")
    println("  web dev <dir> [--port N] Build & serve Grace website locally")
    println("  doc [path] [flags]       Generate API docs from `//!` & `///` comments (HTML/MD/JSON)")
    println("    -o <dir>                 Output directory (default: docs)")
    println("    --format <html|md|json>  Output format (default: html)")
    println("    --title <title>          Package or site title")
    println("    --prefix <mod.>          Module name prefix (e.g. `std.`)")
    println("    --repo <url>             Source repository blob URL base")
    println("    --private                Include private items")
    println("    --serve [--port N]       Serve generated HTML docs locally")
    println("  fmt [--check] <file>     Format Grace source code")
    println("  lint <file>              Run static lints & semantic checks")
    println("  audit <file>             Audit effects, capabilities & extern FFI blocks")
    println("  repl                     Interactive native-compiled Grace REPL")
    println("  lsp                      Start Language Server Protocol (JSON-RPC 2.0)")
    println("  --version, -V            Print version")
    println("  --help, -h               Print this help")
}

fn format_ms_tenths(ns: i64) -> str {
    let tenths = ns / 100000
    let whole = tenths / 10
    let frac = tenths % 10
    var sb = StringBuilder.with_capacity(16)
    sb.push_i64(whole)
    sb.push_byte(46)
    sb.push_i64(frac)
    sb.push_str("ms")
    sb.finish()
}

fn cmd_check(path: str) -> i64 with fs.Read {
    if !fs.is_file(path) {
        io.eprintln(str.concat("error: cannot read `", str.concat(path, "`")))
        return 1
    }
    let t0 = time.now_ns()
    let src = fs.read_text(path)
    let mod_node = parse_program_cached(path, src, "check")
    let errs = check_module(mod_node)
    let rendered = diag_render_all(src, path)
    if str.len(rendered) > 0 { io.eprint(rendered) }
    if errs > 0 { return 1 }

    let dt = time.now_ns() - t0
    var sb = StringBuilder.with_capacity(128)
    sb.push_str("ok: ")
    sb.push_str(path)
    sb.push_str(" checked in ")
    sb.push_str(format_ms_tenths(dt))
    sb.push_str(" (")
    sb.push_i64(chk_checked_fn_count())
    sb.push_str(" checked | DBM proved: ")
    sb.push_i64(g_proved_bounds.len())
    sb.push_str(" bounds, ")
    sb.push_i64(g_proved_div0.len())
    sb.push_str(" div0, ")
    sb.push_i64(g_proved_preconds)
    sb.push_str(" preconditions, ")
    sb.push_i64(g_proved_refines)
    sb.push_str(" refinements)")
    println(sb.finish())
    0
}

fn cmd_test(path: str) -> i64 with fs.Read + fs.Write {
    if !fs.is_file(path) {
        io.eprintln(str.concat("error: cannot read `", str.concat(path, "`")))
        return 1
    }
    bp_set_cross_opts("native", "", "")
    bp_set_cpu_native(false)
    let src = fs.read_text(path)
    let use_sep = !sys.has_env("GRACE_MONOLITHIC")
    var mod_node: i64 = 0
    if use_sep { mod_node = parse_program_cached(path, src, bp_mode_key(0, false)) }
    else { mod_node = parse_program(path, src) }
    let errs = check_module(mod_node)
    let rendered = diag_render_all(src, path)
    if str.len(rendered) > 0 { io.eprint(rendered) }
    if errs > 0 { return 1 }

    var bin: str = ""
    if use_sep && g_mod_count >= 2 {
        bin = bp_compile_separate_to_cached_bin(mod_node, 0, false, true)
    } else {
        let ir = cg_emit_test_runner(mod_node)
        bin = bp_compile_ir_to_cached_bin(ir, 0, false)
    }
    if str.len(bin) == 0 {
        io.eprintln(bp_last_error())
        return 1
    }
    var argv = StrVec.with_capacity(1)
    argv.push(bin)
    sys.exec_argv(argv)
}

fn cmd_run(argc: i64) -> i64 with fs.Read + fs.Write + net.Listen {
    let t0 = time.now_ns()
    var path: str = ""
    var raw_target: str = "native"
    var web_port: i64 = 8080
    var opt_level: i64 = 0
    var checked_arith = false
    var cpu_native = false
    var prog_args = StrVec.with_capacity(8)
    var pass_through = false

    var i: i64 = 2
    while i < argc {
        let a = sys.arg(i)
        if pass_through {
            prog_args.push(a)
        } else if str.eq(a, "--") {
            pass_through = true
        } else if str.eq(a, "--target") {
            if i + 1 < argc { i += 1; raw_target = sys.arg(i) }
        } else if str.eq(a, "--port") {
            if i + 1 < argc { i += 1; web_port = str.parse_i64_or(sys.arg(i), 8080) }
        } else if str.eq(a, "--release") || str.eq(a, "-O3") {
            opt_level = 3
        } else if str.eq(a, "--dev") || str.eq(a, "-O0") || str.eq(a, "--native") {
            opt_level = 0
        } else if str.eq(a, "-O2") {
            opt_level = 2
        } else if str.eq(a, "--checked-arith") {
            checked_arith = true
        } else if str.eq(a, "--cpu=native") {
            cpu_native = true
        } else if str.len(path) == 0 && !str.starts_with(a, "-") {
            path = a
        } else {
            prog_args.push(a)
        }
        i += 1
    }

    if str.len(path) == 0 {
        path = pkg_resolve_default_entry(sys.cwd())
        if str.len(path) == 0 {
            io.eprintln("error: missing source file for `grace run` (no `package.grace` entry or `src/main.grace`)")
            return 1
        }
    }
    if !fs.is_file(path) {
        io.eprintln(str.concat("error: cannot read `", str.concat(path, "`")))
        return 1
    }

    let norm_target = bp_normalize_target(raw_target)
    if str.eq(norm_target, "web") {
        bp_set_cross_opts("wasm32-unknown-wasi", "", "")
        bp_set_cpu_native(false)
        let src = fs.read_text(path)
        let mod_node = parse_program(path, src)
        let errs = check_module(mod_node)
        let rendered = diag_render_all(src, path)
        if str.len(rendered) > 0 { io.eprint(rendered) }
        if errs > 0 { return 1 }

        let ir = cg_emit_module(mod_node, false, checked_arith)
        let cached_wasm = bp_compile_ir_to_cached_web_wasm(ir, opt_level, checked_arith)
        if str.len(cached_wasm) == 0 {
            io.eprintln(bp_last_error())
            return 1
        }
        let stem = fs.path_stem(path)
        let dev_dir = bp_web_dev_bundle_dir(cached_wasm, stem)
        if str.len(dev_dir) == 0 {
            io.eprintln(bp_last_error())
            return 1
        }
        let wsz = fs.file_size(cached_wasm)
        let dt = time.now_ns() - t0
        var sb = StringBuilder.with_capacity(128)
        sb.push_str("built web app (")
        sb.push_i64(wsz / 1024)
        sb.push_str(" KB wasm) in ")
        sb.push_str(format_ms_tenths(dt))
        sb.push_str(" -> http://127.0.0.1:")
        sb.push_i64(web_port)
        sb.push_str("/")
        println(sb.finish())
        return http.serve_dir(web_port, dev_dir)
    }

    bp_set_cross_opts("native", "", "")
    bp_set_cpu_native(cpu_native)
    let src = fs.read_text(path)
    let use_sep = !sys.has_env("GRACE_MONOLITHIC")
    var mod_node: i64 = 0
    if use_sep { mod_node = parse_program_cached(path, src, bp_mode_key(opt_level, checked_arith)) }
    else { mod_node = parse_program(path, src) }
    let errs = check_module(mod_node)
    let rendered = diag_render_all(src, path)
    if str.len(rendered) > 0 { io.eprint(rendered) }
    if errs > 0 { return 1 }

    var bin: str = ""
    if use_sep && g_mod_count >= 2 {
        bin = bp_compile_separate_to_cached_bin(mod_node, opt_level, checked_arith, false)
    } else {
        let ir = cg_emit_module(mod_node, false, checked_arith)
        bin = bp_compile_ir_to_cached_bin(ir, opt_level, checked_arith)
    }
    if str.len(bin) == 0 {
        io.eprintln(bp_last_error())
        return 1
    }

    var argv = StrVec.with_capacity(prog_args.len() + 1)
    argv.push(bin)
    i = 0
    while i < prog_args.len() {
        argv.push(prog_args.get(i))
        i += 1
    }
    sys.exec_argv(argv)
}

fn cmd_build(argc: i64) -> i64 with fs.Read + fs.Write {
    let t0 = time.now_ns()
    var path: str = ""
    var out_path: str = ""
    var raw_target: str = "native"
    var cc_override: str = ""
    var sysroot: str = ""
    var opt_level: i64 = 0
    var emit_ir = false
    var portable_ir = false
    var checked_arith = false
    var cpu_native = false
    var supercompile = false

    var i: i64 = 2
    while i < argc {
        let a = sys.arg(i)
        if str.eq(a, "--release") || str.eq(a, "-O3") { opt_level = 3 }
        else if str.eq(a, "--dev") || str.eq(a, "-O0") { opt_level = 0 }
        else if str.eq(a, "-O1") { opt_level = 1 }
        else if str.eq(a, "-O2") { opt_level = 2 }
        else if str.eq(a, "--emit-ir") { emit_ir = true }
        else if str.eq(a, "--portable-ir") { portable_ir = true }
        else if str.eq(a, "--checked-arith") { checked_arith = true }
        else if str.eq(a, "--cpu=native") { cpu_native = true }
        else if str.eq(a, "--supercompile") || str.eq(a, "--pe") { supercompile = true; opt_level = 3 }
        else if str.eq(a, "-o") || str.eq(a, "--output") {
            if i + 1 < argc { i += 1; out_path = sys.arg(i) }
        } else if str.eq(a, "--target") {
            if i + 1 < argc { i += 1; raw_target = sys.arg(i) }
        } else if str.eq(a, "--cc") {
            if i + 1 < argc { i += 1; cc_override = sys.arg(i) }
        } else if str.eq(a, "--sysroot") {
            if i + 1 < argc { i += 1; sysroot = sys.arg(i) }
        } else if str.len(path) == 0 && !str.starts_with(a, "-") {
            path = a
        }
        i += 1
    }

    if str.len(path) == 0 {
        path = pkg_resolve_default_entry(sys.cwd())
        if str.len(path) == 0 {
            io.eprintln("error: missing source file for `grace build` (no `package.grace` entry or `src/main.grace`)")
            return 1
        }
    }
    if !fs.is_file(path) {
        io.eprintln(str.concat("error: cannot read `", str.concat(path, "`")))
        return 1
    }

    let norm_target = bp_normalize_target(raw_target)
    if str.len(norm_target) == 0 {
        io.eprintln(str.concat("error: unknown target `", str.concat(raw_target, "`\n  supported: web, linux-x64, linux-arm64, linux-x64-musl, linux-arm64-musl, macos-arm64, macos-x64, windows-x64, windows-arm64, wasm32, or any LLVM triple")))
        return 1
    }

    let is_wasm = str.eq(norm_target, "wasm32")
    let is_web = str.eq(norm_target, "web")
    if is_wasm {
        bp_set_cross_opts("native", "", "")
        bp_set_cpu_native(false)
    } else if is_web {
        bp_set_cross_opts("wasm32-unknown-wasi", cc_override, sysroot)
        bp_set_cpu_native(false)
    } else {
        bp_set_cross_opts(norm_target, cc_override, sysroot)
        bp_set_cpu_native(cpu_native)
    }

    let src = fs.read_text(path)
    let want_sep = !emit_ir && !portable_ir && !is_wasm && !is_web && !supercompile && !sys.has_env("GRACE_MONOLITHIC")
    var mod_node: i64 = 0
    if want_sep { mod_node = parse_program_cached(path, src, bp_mode_key(opt_level, checked_arith)) }
    else { mod_node = parse_program(path, src) }
    let errs = check_module(mod_node)
    let rendered = diag_render_all(src, path)
    if str.len(rendered) > 0 { io.eprint(rendered) }
    if errs > 0 { return 1 }

    // Full Native UI Web Backend (`--target web` -> Wasm32 + zero-dependency Browser DOM host)
    if is_web && !emit_ir {
        let ir = cg_emit_module(mod_node, false, checked_arith)
        let cached_wasm = bp_compile_ir_to_cached_web_wasm(ir, opt_level, checked_arith)
        if str.len(cached_wasm) == 0 {
            io.eprintln(bp_last_error())
            return 1
        }
        let stem = fs.path_stem(path)
        if str.len(out_path) == 0 {
            out_path = str.concat(stem, "-web")
        }
        if !bp_write_web_bundle(cached_wasm, out_path, stem) {
            io.eprintln(bp_last_error())
            return 1
        }
        let wsz = fs.file_size(cached_wasm)
        let dt = time.now_ns() - t0
        var sb = StringBuilder.with_capacity(128)
        sb.push_str("built web bundle -> ")
        sb.push_str(out_path)
        sb.push_str(" (")
        sb.push_i64(wsz / 1024)
        sb.push_str(" KB wasm in ")
        sb.push_str(format_ms_tenths(dt))
        sb.push_str(")")
        println(sb.finish())
        return 0
    }

    // Direct zero-clang Wasm32 target
    if is_wasm {
        let wasm = wasm_emit_module(mod_node)
        let werr = wasm_last_error()
        if str.len(werr) > 0 {
            io.eprintln(werr)
            return 1
        }
        if str.len(out_path) == 0 {
            out_path = str.concat(fs.path_stem(path), ".wasm")
        }
        let parent = fs.path_parent(out_path)
        if str.len(parent) > 0 { let _ = fs.mkdir_all(parent) }
        if !fs.write_bytes(out_path, wasm) {
            io.eprintln(str.concat("error: cannot write ", out_path))
            return 1
        }
        let dt = time.now_ns() - t0
        var sb = StringBuilder.with_capacity(96)
        sb.push_str("built wasm32 -> ")
        sb.push_str(out_path)
        sb.push_str(" (")
        sb.push_i64(wasm.len())
        sb.push_str(" B in ")
        sb.push_str(format_ms_tenths(dt))
        sb.push_str(")")
        println(sb.finish())
        return 0
    }

    if emit_ir {
        let ir = cg_emit_module(mod_node, portable_ir, checked_arith)
        if str.len(out_path) == 0 {
            out_path = str.concat(fs.path_stem(path), ".ll")
        }
        let parent = fs.path_parent(out_path)
        if str.len(parent) > 0 { let _ = fs.mkdir_all(parent) }
        if !fs.write_text(out_path, ir) {
            io.eprintln(str.concat("error: cannot write ", out_path))
            return 1
        }
        let dt = time.now_ns() - t0
        var sb = StringBuilder.with_capacity(96)
        sb.push_str("emitted LLVM IR -> ")
        sb.push_str(out_path)
        sb.push_str(" (")
        sb.push_i64(str.len(ir))
        sb.push_str(" B in ")
        sb.push_str(format_ms_tenths(dt))
        sb.push_str(")")
        println(sb.finish())
        return 0
    }

    if str.len(out_path) == 0 {
        out_path = fs.path_stem(path)
        if bp_target_is_windows(norm_target) && !str.ends_with(out_path, ".exe") {
            out_path = str.concat(out_path, ".exe")
        }
    }

    // Sound Effect-Verified Pure-Program Supercompiler -> Direct Zero-Libc x86-64 ELF-64 (142 B+ payload)
    if supercompile && !emit_ir && !portable_ir && !is_wasm {
        let host_linux_x64 = str.eq(sys.os(), "linux") && str.eq(sys.arch(), "x86_64")
        let target_linux_x64 = !bp_is_cross_active() || str.eq(bp_effective_triple(), "x86_64-unknown-linux-gnu") || str.eq(bp_effective_triple(), "x86_64-unknown-linux-musl")
        if !host_linux_x64 || !target_linux_x64 {
            io.eprintln("note: --supercompile direct ELF currently requires Linux x86-64; falling back to native LLVM build")
        } else if !sc_is_program_pure_closed(mod_node) {
            io.eprintln(str.concat("note: --supercompile skipped (impure/open program: ", str.concat(sc_last_reject_reason(), "); building native LLVM binary")))
        } else {
            let ir = cg_emit_module(mod_node, false, checked_arith)
            let eval_bin = bp_compile_ir_to_cached_bin(ir, 3, checked_arith)
            if str.len(eval_bin) == 0 {
                io.eprintln(bp_last_error())
                return 1
            }
            var ev_argv = StrVec.with_capacity(1)
            ev_argv.push(eval_bin)
            let ev_rc = sys.exec_capture(ev_argv)
            let ev_out = sys.last_stdout()
            let ev_err = sys.last_stderr()
            if str.len(ev_err) == 0 && ev_rc >= 0 && ev_rc <= 125 {
                let elf_sz = elf_emit_x64_stdout(out_path, ev_out, ev_rc)
                if elf_sz > 0 {
                    let dt = time.now_ns() - t0
                    var sb = StringBuilder.with_capacity(128)
                    sb.push_str("supercompiled ")
                    sb.push_str(out_path)
                    sb.push_str(" (")
                    sb.push_i64(elf_sz)
                    sb.push_str(" B zero-libc x86-64 ELF, pure-effect verified) in ")
                    sb.push_str(format_ms_tenths(dt))
                    println(sb.finish())
                    return 0
                }
            }
            io.eprintln("note: --supercompile evaluation trapped or wrote stderr; falling back to native LLVM binary")
        }
    }

    var ok = false
    if want_sep && g_mod_count >= 2 {
        ok = bp_compile_separate_to_binary(mod_node, out_path, opt_level, checked_arith)
    } else {
        let ir = cg_emit_module(mod_node, portable_ir, checked_arith)
        ok = bp_compile_ir_to_binary(ir, out_path, opt_level, checked_arith)
    }
    if !ok {
        io.eprintln(bp_last_error())
        return 1
    }
    let dt = time.now_ns() - t0
    var sb = StringBuilder.with_capacity(160)
    sb.push_str("built ")
    sb.push_str(out_path)
    if bp_is_cross_active() {
        sb.push_str(" [")
        sb.push_str(bp_effective_triple())
        sb.push_byte(93)
    }
    sb.push_str(" (-O")
    sb.push_i64(opt_level)
    sb.push_str(") in ")
    sb.push_str(format_ms_tenths(dt))
    sb.push_str(" (elided ")
    sb.push_i64(cg_elided_bounds())
    sb.push_str(" bounds, ")
    sb.push_i64(cg_elided_div0())
    sb.push_str(" div0)")
    println(sb.finish())
    0
}

fn copy_dir_recursive(src_dir: str, dst_dir: str) -> i64 with fs.Read + fs.Write {
    if !fs.is_dir(src_dir) { return 0 }
    let _ = fs.mkdir_all(dst_dir)
    let entries = fs.list_dir(src_dir)
    var count: i64 = 0
    var i: i64 = 0
    while i < entries.len() {
        let name = entries.get(i)
        let sp = fs.path_join(src_dir, name)
        let dp = fs.path_join(dst_dir, name)
        if fs.is_dir(sp) {
            count += copy_dir_recursive(sp, dp)
        } else if fs.is_file(sp) {
            let _ = fs.copy_file(sp, dp)
            count += 1
        }
        i += 1
    }
    count
}

fn cmd_web_build(site_dir: str, out_dir: str) -> i64 with fs.Read + fs.Write {
    let t0 = time.now_ns()
    if !fs.mkdir_all(out_dir) {
        io.eprintln(str.concat("error: cannot create ", out_dir))
        return 1
    }

    // 1. If `<site_dir>/app.grace` exists, build the full `std.ui` WebAssembly app (`--target web --release`)
    let app_entry = fs.path_join(site_dir, "app.grace")
    var app_wasm_bytes: i64 = 0
    if fs.is_file(app_entry) {
        bp_set_cross_opts("wasm32-unknown-wasi", "", "")
        bp_set_cpu_native(false)
        let asrc = fs.read_text(app_entry)
        let amod = parse_program(app_entry, asrc)
        let aerrs = check_module(amod)
        let arendered = diag_render_all(asrc, app_entry)
        if str.len(arendered) > 0 { io.eprint(arendered) }
        if aerrs > 0 { return 1 }
        let air = cg_emit_module(amod, false, false)
        let cached_wasm = bp_compile_ir_to_cached_web_wasm(air, 3, false)
        if str.len(cached_wasm) == 0 {
            io.eprintln(bp_last_error())
            return 1
        }
        let app_title = if str.eq(site_dir, "site") {
            "Grace — A systems language that proves its own code"
        } else {
            fs.path_stem(app_entry)
        }
        if !bp_write_web_bundle(cached_wasm, out_dir, app_title) {
            io.eprintln(bp_last_error())
            return 1
        }
        app_wasm_bytes = fs.file_size(cached_wasm)
        var ln = StringBuilder.with_capacity(96)
        ln.push_str("  ui app  ")
        ln.push_str(app_entry)
        ln.push_str(" -> ")
        ln.push_str(out_dir)
        ln.push_str("/app.wasm (")
        ln.push_i64(app_wasm_bytes / 1024)
        ln.push_str(" KB)")
        println(ln.finish())
    }

    // 2. Compile any Wasm32 browser islands with direct pure-Grace Wasm emitter (zero clang/wasm-ld!)
    let islands_src = fs.path_join(site_dir, "islands")
    let islands_out = fs.path_join(out_dir, "islands")
    var island_count: i64 = 0
    var island_bytes: i64 = 0
    if fs.is_dir(islands_src) {
        let _ = fs.mkdir_all(islands_out)
        let files = fs.list_dir(islands_src)
        var i: i64 = 0
        while i < files.len() {
            let fname = files.get(i)
            if str.ends_with(fname, ".grace") {
                let ipath = fs.path_join(islands_src, fname)
                let isrc = fs.read_text(ipath)
                let imod = parse_program(ipath, isrc)
                let ierrs = check_module(imod)
                if ierrs > 0 {
                    io.eprint(diag_render_all(isrc, ipath))
                    return 1
                }
                let wbytes = wasm_emit_module(imod)
                let werr = wasm_last_error()
                if str.len(werr) > 0 {
                    io.eprintln(str.concat("wasm island error in ", str.concat(ipath, str.concat(": ", werr))))
                    return 1
                }
                let stem = fs.path_stem(fname)
                let dest = fs.path_join(islands_out, str.concat(stem, ".wasm"))
                if !fs.write_bytes(dest, wbytes) {
                    io.eprintln(str.concat("error writing ", dest))
                    return 1
                }
                var ln = StringBuilder.with_capacity(96)
                ln.push_str("  island  ")
                ln.push_str(ipath)
                ln.push_str(" -> ")
                ln.push_str(dest)
                ln.push_str(" (")
                ln.push_i64(wbytes.len())
                ln.push_str(" B)")
                println(ln.finish())
                island_count += 1
                island_bytes += wbytes.len()
            }
            i += 1
        }
    }

    // 3. Copy static assets from `<site_dir>/public/`
    let copied = copy_dir_recursive(fs.path_join(site_dir, "public"), out_dir)

    // 4. Compile & execute `<site_dir>/site.grace` if present (static companion pages / API docs / sitemap)
    let site_entry = fs.path_join(site_dir, "site.grace")
    if !fs.is_file(site_entry) {
        if app_wasm_bytes == 0 {
            io.eprintln(str.concat("error: missing `", str.concat(app_entry, str.concat("` or `", str.concat(site_entry, "`")))))
            return 1
        }
    } else {
        bp_set_cross_opts("native", "", "")
        let ssrc = fs.read_text(site_entry)
        let use_sep = !sys.has_env("GRACE_MONOLITHIC")
        var smod: i64 = 0
        if use_sep { smod = parse_program_cached(site_entry, ssrc, bp_mode_key(0, false)) }
        else { smod = parse_program(site_entry, ssrc) }
        let serrs = check_module(smod)
        if serrs > 0 {
            io.eprint(diag_render_all(ssrc, site_entry))
            return 1
        }
        var bin: str = ""
        if use_sep && g_mod_count >= 2 {
            bin = bp_compile_separate_to_cached_bin(smod, 0, false, false)
        } else {
            let ir = cg_emit_module(smod, false, false)
            bin = bp_compile_ir_to_cached_bin(ir, 0, false)
        }
        if str.len(bin) == 0 {
            io.eprintln(bp_last_error())
            return 1
        }

        let _ = sys.set_env("GRACE_WEB_OUT", out_dir)
        let self_bin = sys.arg(0)
        if str.len(self_bin) > 0 {
            let _ = sys.set_env("GRACE_BIN", fs.abs_path(self_bin))
        }
        var argv = StrVec.with_capacity(1)
        argv.push(bin)
        let rc = sys.exec_argv(argv)
        if rc != 0 { return rc }
    }

    let dt = time.now_ns() - t0
    var sum = StringBuilder.with_capacity(160)
    sum.push_str("built Grace site -> ")
    sum.push_str(out_dir)
    sum.push_str(" in ")
    sum.push_str(format_ms_tenths(dt))
    sum.push_str(" (")
    if app_wasm_bytes > 0 {
        sum.push_str("std.ui web app = ")
        sum.push_i64(app_wasm_bytes / 1024)
        sum.push_str(" KB wasm, ")
    }
    if island_count > 0 {
        sum.push_i64(island_count)
        sum.push_str(" wasm islands = ")
        sum.push_i64(island_bytes)
        sum.push_str(" B, ")
    }
    sum.push_i64(copied)
    sum.push_str(" static assets, zero Rust/Node/JS framework)")
    println(sum.finish())
    0
}

fn cmd_web(argc: i64) -> i64 with fs.Read + fs.Write + net.Listen {
    if argc < 3 {
        io.eprintln("usage: grace web <build|dev> [dir] [-o out_dir] [--port N]")
        return 1
    }
    let sub = sys.arg(2)
    var site_dir: str = "site"
    var out_dir: str = ""
    var port: i64 = 3000

    var i: i64 = 3
    while i < argc {
        let a = sys.arg(i)
        if str.eq(a, "-o") || str.eq(a, "--out") {
            if i + 1 < argc { i += 1; out_dir = sys.arg(i) }
        } else if str.eq(a, "--port") || str.eq(a, "-p") {
            if i + 1 < argc { i += 1; port = str.parse_i64_or(sys.arg(i), 3000) }
        } else if !str.starts_with(a, "-") {
            site_dir = a
        }
        i += 1
    }
    if str.len(out_dir) == 0 { out_dir = fs.path_join(site_dir, "dist") }

    if str.eq(sub, "build") {
        return cmd_web_build(site_dir, out_dir)
    }
    if str.eq(sub, "dev") {
        let rc = cmd_web_build(site_dir, out_dir)
        if rc != 0 { return rc }
        var msg = StringBuilder.with_capacity(64)
        msg.push_str("serving ")
        msg.push_str(out_dir)
        msg.push_str(" on http://127.0.0.1:")
        msg.push_i64(port)
        println(msg.finish())
        let _ = http.serve_dir(port, out_dir)
        return 0
    }
    io.eprintln(str.concat("error: unknown web subcommand `", str.concat(sub, "`")))
    1
}

fn main() -> i64 with fs.Read + fs.Write + net.Listen {
    let argc = sys.argc()
    if argc < 2 {
        print_help()
        return 0
    }
    let cmd = sys.arg(1)
    if str.eq(cmd, "--version") || str.eq(cmd, "-V") || str.eq(cmd, "version") {
        print_version()
        return 0
    }
    if str.eq(cmd, "--help") || str.eq(cmd, "-h") || str.eq(cmd, "help") {
        print_help()
        return 0
    }
    if str.eq(cmd, "new") {
        return cmd_pkg_new(argc)
    }
    if str.eq(cmd, "add") {
        return cmd_pkg_add(argc, 2)
    }
    if str.eq(cmd, "install") {
        return cmd_pkg_install(sys.cwd())
    }
    if str.eq(cmd, "remove") {
        if argc < 3 { io.eprintln("usage: grace remove <alias>"); return 1 }
        return cmd_pkg_remove(sys.arg(2))
    }
    if str.eq(cmd, "pkg") {
        return cmd_pkg(argc)
    }
    if str.eq(cmd, "check") {
        var cpath: str = ""
        if argc >= 3 { cpath = sys.arg(2) }
        else { cpath = pkg_resolve_default_entry(sys.cwd()) }
        if str.len(cpath) == 0 { io.eprintln("usage: grace check [file]"); return 1 }
        return cmd_check(cpath)
    }
    if str.eq(cmd, "test") {
        if argc < 3 { io.eprintln("usage: grace test <file>"); return 1 }
        return cmd_test(sys.arg(2))
    }
    if str.eq(cmd, "run") { return cmd_run(argc) }
    if str.eq(cmd, "build") { return cmd_build(argc) }
    if str.eq(cmd, "web") { return cmd_web(argc) }
    if str.eq(cmd, "doc") { return cmd_doc(argc) }
    if str.eq(cmd, "fmt") {
        var check_only = false
        var fpath: str = ""
        var i: i64 = 2
        while i < argc {
            let a = sys.arg(i)
            if str.eq(a, "--check") { check_only = true }
            else { fpath = a }
            i += 1
        }
        if str.len(fpath) == 0 { io.eprintln("usage: grace fmt [--check] <file>"); return 1 }
        return cmd_fmt(fpath, check_only)
    }
    if str.eq(cmd, "lint") {
        if argc < 3 { io.eprintln("usage: grace lint <file>"); return 1 }
        return cmd_lint(sys.arg(2))
    }
    if str.eq(cmd, "audit") {
        if argc < 3 { io.eprintln("usage: grace audit <file>"); return 1 }
        return cmd_audit(sys.arg(2))
    }
    if str.eq(cmd, "repl") { return cmd_repl() }
    if str.eq(cmd, "lsp") { return cmd_lsp() }

    io.eprintln(str.concat("error: unknown command `", str.concat(cmd, "` (run `grace --help`)")))
    1
}
