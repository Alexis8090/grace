// tests/include_bytes_tests.grace — Tests for compile-time `include_bytes("path")`.

use std.fs
use std.str
use std.sys
use std.time
use std.crypto
use compiler.embedded.{GRACE_VERSION}
use compiler.gmeta.{gmeta_validate_header, gmeta_escape, GMETA_SCHEMA}

const EMBEDDED_MANIFEST: Bytes = include_bytes("../package.grace")

fn test_grace_bin() -> str {
    sys.env("GRACE_TEST_BIN") ?? "./build/grace"
}

fn tmp_dir(tag: str) -> str with fs.Write {
    let d = fs.path_join(sys.temp_dir(), "grace_inc_bytes_" + tag + "_" + str.from_i64(sys.pid()) + "_" + str.from_i64(time.now_ns()))
    let _ = fs.mkdir_all(d)
    d
}

test "include_bytes embeds const and inline Bytes matching disk content" {
    let inline_b = include_bytes("../package.grace")
    let disk_b = fs.read_bytes("package.grace")
    assert EMBEDDED_MANIFEST.len() == disk_b.len()
    assert inline_b.len() == disk_b.len()
    assert crypto.sha256_bytes(EMBEDDED_MANIFEST) == crypto.sha256_bytes(disk_b)
    assert crypto.sha256_bytes(inline_b) == crypto.sha256_bytes(disk_b)
}

test "include_bytes preserves NUL bytes, arbitrary binary data, and invalidates cache on edit" {
    let dir = tmp_dir("bin")
    defer { let _ = fs.remove_all(dir) }

    let bin_path = fs.path_join(dir, "payload.bin")
    let src_path = fs.path_join(dir, "main.grace")
    let out_path = fs.path_join(dir, "app")
    let cache_dir = fs.path_join(dir, "cache")

    var b1 = Bytes.new()
    b1.push(0x1F)
    b1.push(0x8B)
    b1.push(0x00)
    b1.push(0xFF)
    b1.push(0x00)
    b1.push(0x42)
    assert fs.write_bytes(bin_path, b1)

    let src = """
use std.str

const DATA: Bytes = include_bytes("payload.bin")

fn main() -> i64 {
    let b = include_bytes("payload.bin")
    assert DATA.len() == 6
    assert b.len() == 6
    assert b[0] == 0x1F && b[1] == 0x8B && b[2] == 0 && b[3] == 0xFF && b[4] == 0 && b[5] == DATA[5]
    println(str.from_i64(b[5]))
    0
}
"""
    assert fs.write_text(src_path, src)

    let prev_cache = sys.env("GRACE_CACHE_DIR")
    let had_cache = sys.has_env("GRACE_CACHE_DIR")
    let _ = sys.set_env("GRACE_CACHE_DIR", cache_dir)
    defer {
        if had_cache { let _ = sys.set_env("GRACE_CACHE_DIR", prev_cache) }
        else { let _ = sys.unset_env("GRACE_CACHE_DIR") }
    }

    var cmd = StrVec.new()
    cmd.push(test_grace_bin())
    cmd.push("build")
    cmd.push(src_path)
    cmd.push("--release")
    cmd.push("-o")
    cmd.push(out_path)
    assert sys.exec_capture(cmd) == 0, sys.last_stderr()

    var run1 = StrVec.new()
    run1.push(out_path)
    assert sys.exec_capture(run1) == 0
    assert str.trim(sys.last_stdout()) == "66"

    // Mutate one byte (same file length!) and verify executable cache invalidates
    b1[5] = 0x77
    assert fs.write_bytes(bin_path, b1)
    assert sys.exec_capture(cmd) == 0, sys.last_stderr()
    assert sys.exec_capture(run1) == 0
    assert str.trim(sys.last_stdout()) == "119"
}

test "include_bytes reports include_bytes_missing on absent file" {
    let dir = tmp_dir("missing")
    defer { let _ = fs.remove_all(dir) }

    let src_path = fs.path_join(dir, "bad.grace")
    assert fs.write_text(src_path, "fn main() -> i64 { let _ = include_bytes(\"does_not_exist.bin\"); 0 }\n")

    var cmd = StrVec.new()
    cmd.push(test_grace_bin())
    cmd.push("check")
    cmd.push(src_path)
    let rc = sys.exec_capture(cmd)
    assert rc != 0
    assert str.contains(sys.last_stderr(), "include_bytes_missing")
}

test "include_bytes gmeta header validates NUL-bearing binary assets" {
    let dir = tmp_dir("gmeta")
    defer { let _ = fs.remove_all(dir) }

    let bin_path = fs.path_join(dir, "blob.bin")
    var b = Bytes.new()
    b.push(0x1F)
    b.push(0x00)
    b.push(0x8B)
    b.push(0x42)
    assert fs.write_bytes(bin_path, b)

    let hash = crypto.sha256_bytes(b)
    let meta = "GMETA\t" + GMETA_SCHEMA + "\t" + GRACE_VERSION +
        "\nKEY\tassets\nSRC\tdeadbeef\nABI\tdeadbeef" +
        "\nINC\t" + gmeta_escape(bin_path) + "\t" + hash +
        "\n---BODY---\n"
    var deps = StrVec.new()
    assert gmeta_validate_header(meta, "assets", "deadbeef", mut deps)

    // Mutate a byte AFTER the embedded NUL: gmeta validation must invalidate
    b[3] = 0x99
    assert fs.write_bytes(bin_path, b)
    assert !gmeta_validate_header(meta, "assets", "deadbeef", mut deps)
}
