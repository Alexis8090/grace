// `.clone()` gives an independent copy of every type, whose parts are freed once. A type that owns something
// and has no `clone` is rejected.

use std.fs
use std.str
use std.sys

const CASES: str = include_str("clone_cases.txt")

fn grace_bin() -> str { sys.env("GRACE_TEST_BIN") ?? "./build/grace" }

fn run(args: StrVec) -> i64 {
    var argv = StrVec.new()
    argv.push(grace_bin())
    for a in args { argv.push(a) }
    sys.exec_capture(argv)
}

fn work_dir(name: str) -> str with fs.Write {
    let d = fs.path_join(sys.temp_dir(), "grace_clone_" + name + "_" + str.from_i64(sys.pid()))
    assert fs.mkdir_all(d)
    d
}

fn code(column: str) -> str { str.replace_all(column, "\\n", "\n") }

test "copies are independent, and everything is freed once" {
    let d = work_dir("accepted")
    defer { let _ = fs.remove_all(d) }
    let cut = str.find(CASES, "// ---")
    assert cut > 0
    var src = StrVec.new()
    var calls = StrVec.new()
    var want = StrVec.new()
    src.push(str.slice(CASES, 0, cut))
    for line in str.lines(str.slice(CASES, cut, str.len(CASES))) {
        let col = str.split(line + " ## ", " ## ")
        if col.len() < 4 || str.starts_with(col[0], "error[") { continue }
        src.push(code(col[3]) + "\n@noinline\nfn t_" + col[1] + "() {\n" + code(col[2]) + "\n}\n")
        calls.push("    println(\"# " + col[1] + "\"); made = 0; dropped = 0; t_" + col[1] + "(); if made != dropped { println(made); println(dropped) }\n")
        want.push("# " + col[1] + "\n" + str.replace_all(col[0], "|", "\n") + "\n")
    }
    assert want.len() > 70
    let f = fs.path_join(d, "a.grace")
    assert fs.write_text(f, src.join("") + "fn main() {\n" + calls.join("") + "}\n")
    for level in ["-O0", "--release"] {
        let rc = run(["run", f, level])
        assert(rc == 0, level + ": " + sys.last_stdout() + sys.last_stderr())
        let got = str.split(sys.last_stdout(), "# ")
        let exp = str.split(want.join(""), "# ")
        for i in 0..exp.len() { assert(i < got.len() && got[i] == exp[i], level + ": want " + exp[i] + "got " + (if i < got.len() { got[i] } else { "nothing" })) }
    }
}

test "a type that owns something and has no clone is rejected" {
    let d = work_dir("rejected")
    defer { let _ = fs.remove_all(d) }
    let cut = str.find(CASES, "// ---")
    let prelude = str.slice(CASES, 0, cut)
    let f = fs.path_join(d, "a.grace")
    var n = 0
    for line in str.lines(str.slice(CASES, cut, str.len(CASES))) {
        let col = str.split(line + " ## ", " ## ")
        if col.len() < 4 || !str.starts_with(col[0], "error[") { continue }
        assert fs.write_text(f, prelude + code(col[3]) + "\nfn main() { " + code(col[2]) + " }\n")
        let rc = run(["check", f])
        let err = sys.last_stderr() + sys.last_stdout()
        assert(rc != 0 && str.contains(err, col[0]), col[1] + ": " + err)
        if col[0] == "error[missing_clone]" { assert(str.contains(err, "cannot clone this: "), col[1] + ": " + err) }
        n += 1
    }
    assert n > 20
}

test "copying in a loop does not use more and more memory" {
    let d = work_dir("memory")
    defer { let _ = fs.remove_all(d) }
    let f = fs.path_join(d, "a.grace")
    assert fs.write_text(f, include_str("clone_memory.grace"))
    for level in ["-O0", "--release"] {
        let rc = run(["run", f, level])
        assert(rc == 0, level + ": " + sys.last_stdout() + sys.last_stderr())
    }
}
