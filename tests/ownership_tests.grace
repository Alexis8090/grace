// Every value is dropped once, by whoever owns it in the end, and programs where nobody could tell are rejected.

use std.fs
use std.str
use std.sys

const CASES: str = include_str("ownership_cases.txt")

fn grace_bin() -> str { sys.env("GRACE_TEST_BIN") ?? "./build/grace" }

fn run(args: StrVec) -> i64 {
    var argv = StrVec.new()
    argv.push(grace_bin())
    for a in args { argv.push(a) }
    sys.exec_capture(argv)
}

fn work_dir(name: str) -> str with fs.Write {
    let d = fs.path_join(sys.temp_dir(), "grace_ownership_" + name + "_" + str.from_i64(sys.pid()))
    assert fs.mkdir_all(d)
    d
}

fn code(column: str) -> str { str.replace_all(column, "\\n", "\n") }

const HEAD: str = "(pb: D, mut ps: S, pw: W) {\n"
// Calls it twice, as `c(i)` depends on `acc`
const CALL: str = "    for k in 0..2 { acc = k; let pb = mk(1000); var ps = S { d: mk(1001), k: 3 }; let pw = W { v: mkv(2) }; "
const DONE: str = "(pb, mut ps, pw); rd(pb); rds(ps); rdw(pw) }; if g_made != g_n { println(\"made \" + str.from_i64(g_made) + \" dropped \" + str.from_i64(g_n)) }; g_made = 0; g_n = 0\n"

test "every value is dropped once" {
    let d = work_dir("accepted")
    defer { let _ = fs.remove_all(d) }
    let cut = str.find(CASES, "// ---")
    assert cut > 0
    var src = StrVec.new()
    var calls = StrVec.new()
    src.push(str.slice(CASES, 0, cut))
    for line in str.lines(str.slice(CASES, cut, str.len(CASES))) {
        let col = str.split(line + " ## ", " ## ")
        if col.len() < 3 || col[0] != "ok" { continue }
        let name = "t_" + str.from_i64(calls.len())
        src.push(code(col[2]) + "\n// " + col[1] + "\n@noinline fn " + name + HEAD + code(col[1]) + "\n}\n")
        calls.push("    println(\"# " + name + "\")\n" + CALL + name + DONE)
    }
    assert calls.len() > 200
    let f = fs.path_join(d, "a.grace")
    assert fs.write_text(f, src.join("") + "fn main() {\n" + calls.join("") + "}\n")
    for level in ["-O0", "--release"] {
        let rc = run(["run", f, level])
        assert(rc == 0, level + ": " + sys.last_stdout() + sys.last_stderr())
        let got = str.split(sys.last_stdout(), "# ")
        assert got.len() == calls.len() + 1
        for i in 0..calls.len() { assert(str.trim(got[i + 1]) == "t_" + str.from_i64(i), level + ": " + got[i + 1]) }
    }
}

test "programs that could read or drop a value twice are rejected" {
    let d = work_dir("rejected")
    defer { let _ = fs.remove_all(d) }
    let cut = str.find(CASES, "// ---")
    assert cut > 0
    let f = fs.path_join(d, "a.grace")
    var n = 0
    for line in str.lines(str.slice(CASES, cut, str.len(CASES))) {
        let col = str.split(line + " ## ", " ## ")
        if col.len() < 3 || !str.starts_with(col[0], "error[") { continue }
        assert fs.write_text(f, str.slice(CASES, 0, cut) + code(col[2]) + "\nfn t" + HEAD + code(col[1]) + "\n}\nfn main() {}\n")
        let rc = run(["build", f, "-o", fs.path_join(d, "a")])
        let err = sys.last_stderr() + sys.last_stdout()
        assert(rc != 0 && str.contains(err, col[0]), col[1] + ": " + err)
        n += 1
    }
    assert n > 90
}

test "an error that `main` does not handle is reported after the cleanup" {
    let d = work_dir("uncaught")
    defer { let _ = fs.remove_all(d) }
    let f = fs.path_join(d, "a.grace")
    assert fs.write_text(f, "enum E { Bad(i64) }\nfn g(x: i64) throws E { if x > 1 { throw .Bad(x) } }\nfn main() throws E { defer println(\"cleanup\"); g(5)?; println(\"no\") }\n")
    assert run(["run", f]) != 0
    assert(sys.last_stdout() == "cleanup\n" && str.contains(sys.last_stderr(), "uncaught_error") && str.contains(sys.last_stderr(), "`E`"), sys.last_stdout() + sys.last_stderr())
}

test "the message of an assertion may be computed" {
    let d = work_dir("message")
    defer { let _ = fs.remove_all(d) }
    let f = fs.path_join(d, "a.grace")
    assert fs.write_text(f, "use std.str\nfn main() { let x = str.from_i64(5); assert(x == \"6\", \"x is \" + x) }\n")
    assert run(["run", f]) != 0
    assert(str.contains(sys.last_stderr(), "x is 5"), sys.last_stderr())
}
