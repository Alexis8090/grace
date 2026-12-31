//! Regression tests for nested cross-module generic instantiations such as
//! `Shared[Mutex[LocalStruct]]` defined inside imported modules, including
//! same-named structs across distinct imported modules.

use std.fs
use std.str
use std.sys
use std.time

fn test_grace_bin() -> str {
    sys.env("GRACE_TEST_BIN") ?? "./build/grace"
}

fn tmp_dir(tag: str) -> str with fs.Write {
    let d = fs.path_join(sys.temp_dir(), "grace_xmod_gen_" + tag + "_" + str.from_i64(sys.pid()) + "_" + str.from_i64(time.now_ns()))
    let _ = fs.mkdir_all(d)
    d
}

test "imported modules with Shared[Mutex[LocalStruct]] and same-named structs compile and run" {
    let dir = tmp_dir("nested")
    defer { let _ = fs.remove_all(dir) }

    let mod_a = "use std.sync.{Mutex, Shared}\n" +
        "pub struct State {\n" +
        "    pub count: i64,\n" +
        "    pub tag: str,\n" +
        "}\n" +
        "pub struct BoxA {\n" +
        "    pub inner: Shared[Mutex[State]],\n" +
        "}\n" +
        "pub fn make_a(v: i64) -> BoxA {\n" +
        "    BoxA { inner: Shared.new(Mutex.new(State { count: v, tag: \"alpha\" })) }\n" +
        "}\n" +
        "pub fn bump_a(b: BoxA, d: i64) -> i64 {\n" +
        "    var g = b.inner.get().lock()\n" +
        "    defer { g.unlock() }\n" +
        "    g.get_mut().count += d\n" +
        "    g.get().count\n" +
        "}\n"

    let mod_b = "use std.str\n" +
        "use std.sync.{Mutex, Shared}\n" +
        "pub struct State {\n" +
        "    pub label: str,\n" +
        "    pub flag: bool,\n" +
        "}\n" +
        "pub struct BoxB {\n" +
        "    pub inner: Shared[Mutex[State]],\n" +
        "}\n" +
        "pub fn make_b(lbl: str) -> BoxB {\n" +
        "    let s = Shared.new(Mutex.new(State { label: str.slice(lbl, 0, str.len(lbl)), flag: true }))\n" +
        "    BoxB { inner: s }\n" +
        "}\n" +
        "pub fn read_b(b: BoxB) -> str {\n" +
        "    var g = b.inner.get().lock()\n" +
        "    defer { g.unlock() }\n" +
        "    let s = g.get().label\n" +
        "    if g.get().flag { str.slice(s, 0, str.len(s)) } else { \"\" }\n" +
        "}\n"

    let main_src = "use std.str\n" +
        "use mod_a\n" +
        "use mod_b\n" +
        "test \"cross-module nested Shared[Mutex[State]]\" {\n" +
        "    let a = mod_a.make_a(10)\n" +
        "    let b = mod_b.make_b(\"beta\")\n" +
        "    assert mod_a.bump_a(a, 5) == 15\n" +
        "    assert str.eq(mod_b.read_b(b), \"beta\")\n" +
        "}\n"

    assert fs.write_text(fs.path_join(dir, "mod_a.grace"), mod_a)
    assert fs.write_text(fs.path_join(dir, "mod_b.grace"), mod_b)
    let main_path = fs.path_join(dir, "main.grace")
    assert fs.write_text(main_path, main_src)

    let r = sys.exec_argv([test_grace_bin(), "test", main_path])
    assert r == 0
}

test "Bytes.pop removes and returns trailing bytes and returns 0 when empty" {
    var b = Bytes.with_capacity(4)
    b.push(65)
    b.push(0xFF)
    b.push(66)
    assert b.len() == 3
    assert b.pop() == 66
    assert b.pop() == 255
    assert b.pop() == 65
    assert b.len() == 0
    assert b.pop() == 0
    assert b.len() == 0
}
