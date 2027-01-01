// A value given to an enum variant, a `take` parameter or a container has one owner: the checker
// rejects every later use of it, and the programs it accepts free everything exactly once.

use std.fs
use std.str
use std.sys

const CASES: str = include_str("enum_move_cases.txt")

fn grace_bin() -> str { sys.env("GRACE_TEST_BIN") ?? "./build/grace" }

fn run(args: StrVec) -> i64 {
    var argv = StrVec.new()
    argv.push(grace_bin())
    for a in args { argv.push(a) }
    sys.exec_capture(argv)
}

fn work_dir(name: str) -> str with fs.Write {
    let d = fs.path_join(sys.temp_dir(), "grace_enum_move_" + name + "_" + str.from_i64(sys.pid()))
    assert fs.mkdir_all(d)
    d
}

fn rejected(want: str) -> bool { str.byte_at(want, 0) > 57 }

test "a value that was given away cannot be used again" {
    let d = work_dir("rejected")
    defer { let _ = fs.remove_all(d) }
    let cut = str.find(CASES, "// ---")
    assert cut > 0
    let prelude = str.slice(CASES, 0, cut)
    let f = fs.path_join(d, "a.grace")
    var n = 0
    for line in str.lines(str.slice(CASES, cut, str.len(CASES))) {
        let col = str.split(line + " ## ", " ## ")
        if col.len() < 4 || !rejected(col[0]) { continue }
        assert fs.write_text(f, prelude + col[3] + "\nfn main() { " + col[2] + " }\n")
        let rc = run(["check", f])
        let err = sys.last_stderr() + sys.last_stdout()
        assert(rc != 0 && str.contains(err, "error[" + col[0] + "]"), col[1] + ": " + err)
        n += 1
    }
    assert n > 90
}

test "accepted moves free every value exactly once" {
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
        if col.len() < 4 || rejected(col[0]) { continue }
        src.push(col[3] + "\n@noinline\nfn t_" + col[1] + "() { " + col[2] + " }\n")
        calls.push("    g_n = 0; g_sum = 0; t_" + col[1] + "(); report(\"" + col[1] + "\")\n")
        want.push(col[1] + " " + col[0] + "\n")
    }
    assert want.len() > 100
    let f = fs.path_join(d, "a.grace")
    assert fs.write_text(f, src.join("") + "fn report(name: str) { println(name + \" \" + str.from_i64(g_n) + \" \" + str.from_i64(g_sum)) }\nfn main() {\n" + calls.join("") + "}\n")
    for level in ["-O0", "--release"] {
        let rc = run(["run", f, level])
        assert(rc == 0, level + ": " + sys.last_stdout() + sys.last_stderr())
        assert(sys.last_stdout() == want.join(""), level + ": " + sys.last_stdout())
    }
}
