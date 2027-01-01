//! Regression tests for:
//!   1. Plain struct locals passed to calls, method receivers, or returned from match arms
//!      must not be stack-allocated when a callee can store their pointer (use-after-return soundness).
//!   2. Indexing `Vec[T]` (both struct fields and locals) resolves element types for downstream
//!      field access and type checking (`self.children[0].id` -> `i64`, not `TY_ANY`).
//!   3. Concurrent `PRAGMA journal_mode = WAL` transitions serialize under `pager_reserve`
//!      and respect `busy_timeout` instead of failing with `SQLITE_BUSY`.

use std.str
use std.fs
use std.sys
use std.thread
use std.sqlite
use std.sync.{AtomicI64, Shared}

struct Inner {
    pub a: str,
    pub b: str,
}

struct Outer {
    pub inner: Inner,
}

struct Holder {
    pub items: Vec[Outer],
}

impl Holder {
    fn add(mut self, x: Inner) {
        self.items.push(Outer { inner: x })
    }
}

fn add_one(mut h: Holder) {
    let i = Inner { a: "hello", b: "world" }
    h.add(i)
}

fn clobber_stack(x: i64, y: i64, z: i64) -> i64 {
    let a = Inner { a: "clobbered_a", b: "clobbered_b" }
    let b = Inner { a: "clobbered_c", b: "clobbered_d" }
    x + y + z + str.len(a.a) + str.len(b.b)
}

fn match_return_plain(flag: i64) -> Inner {
    let p = Inner { a: "match_ok", b: "second" }
    let q = Inner { a: "other", b: "alt" }
    match flag {
        1 => p,
        _ => q,
    }
}

struct RecvEsc {
    pub tag: str,
    pub n: i64,
}

struct RecvHolder {
    pub items: Vec[RecvEsc],
}

impl RecvEsc {
    fn register(self, mut out: RecvHolder) {
        out.items.push(self)
    }
}

fn register_one(mut out: RecvHolder) {
    let r = RecvEsc { tag: "recv_ok", n: 99 }
    r.register(mut out)
}

test "plain struct passed to call or method receiver or returned from match arm does not dangle" {
    var h = Holder { items: Vec.new() }
    add_one(mut h)
    let _ = clobber_stack(1, 2, 3)
    assert str.eq(h.items[0].inner.a, "hello")
    assert str.eq(h.items[0].inner.b, "world")

    let m = match_return_plain(1)
    let _ = clobber_stack(4, 5, 6)
    assert str.eq(m.a, "match_ok")
    assert str.eq(m.b, "second")

    var rh = RecvHolder { items: Vec.new() }
    register_one(mut rh)
    let _ = clobber_stack(7, 8, 9)
    assert str.eq(rh.items[0].tag, "recv_ok")
    assert rh.items[0].n == 99
}

fn resolve_grace_bin() -> str with fs.Read {
    let cwd = sys.cwd()
    let b1 = fs.path_join(cwd, "build/grace")
    if fs.exists(b1) { return b1 }
    let b2 = fs.path_join(cwd, "build/grace.exe")
    if fs.exists(b2) { return b2 }
    "grace"
}

test "indexing Vec[Struct] resolves field types and catches type mismatches" {
    let gbin = resolve_grace_bin()
    let bad_src = "use std.str\nstruct Child { pub id: i64, pub sid: str }\nstruct K { pub children: Vec[Child] }\nimpl K {\n    pub fn bad(self, s: str) -> bool { str.eq(self.children[0].id, s) }\n}\npub fn main() {}\n"
    let ok_src = "use std.str\nstruct Child { pub id: i64, pub sid: str }\nstruct K { pub children: Vec[Child] }\nimpl K {\n    pub fn ok(self, s: str) -> bool { str.eq(self.children[0].sid, s) }\n}\npub fn main() {}\n"
    let bad_loc = "use std.str\nstruct Child { pub id: i64, pub sid: str }\nfn bad(v: Vec[Child], s: str) -> bool { str.eq(v[0].id, s) }\npub fn main() {}\n"

    let p1 = fs.path_join(sys.temp_dir(), "grace_vec_idx_bad1.grace")
    let p2 = fs.path_join(sys.temp_dir(), "grace_vec_idx_ok1.grace")
    let p3 = fs.path_join(sys.temp_dir(), "grace_vec_idx_bad2.grace")
    let _ = fs.write_text(p1, bad_src)
    let _ = fs.write_text(p2, ok_src)
    let _ = fs.write_text(p3, bad_loc)

    var a1 = StrVec.new(); a1.push(gbin); a1.push("check"); a1.push(p1)
    let rc1 = sys.exec_capture(a1)
    let err1 = sys.last_stderr()
    let _ = fs.remove(p1)
    assert rc1 != 0 && str.contains(err1, "type_mismatch")

    var a2 = StrVec.new(); a2.push(gbin); a2.push("check"); a2.push(p2)
    let rc2 = sys.exec_capture(a2)
    let _ = fs.remove(p2)
    assert rc2 == 0

    var a3 = StrVec.new(); a3.push(gbin); a3.push("check"); a3.push(p3)
    let rc3 = sys.exec_capture(a3)
    let err3 = sys.last_stderr()
    let _ = fs.remove(p3)
    assert rc3 != 0 && str.contains(err3, "type_mismatch")
}

fn spawn_wal_worker(db_path: str, ctr: Shared[AtomicI64]) -> i64 with fs.Read + fs.Write {
    var db = sqlite.open(db_path)
    if db.is_valid() && db.exec("PRAGMA busy_timeout = 5000; PRAGMA journal_mode = WAL;") {
        let _ = ctr.get().fetch_add(1)
    }
    db.close()
    0
}

test "concurrent PRAGMA journal_mode = WAL succeeds cleanly across connections" {
    let dir = fs.path_join(sys.temp_dir(), "grace_wal_race_" + str.from_i64(sys.pid()))
    let _ = fs.mkdir_all(dir)
    let db_path = fs.path_join(dir, "race.db")
    let _ = fs.remove(db_path)
    let _ = fs.remove(db_path + "-wal")
    let _ = fs.remove(db_path + "-shm")

    let ok_count = Shared.new(AtomicI64.new(0))
    let p1 = str.concat(db_path, ""); let c1 = ok_count.clone()
    let p2 = str.concat(db_path, ""); let c2 = ok_count.clone()
    let p3 = str.concat(db_path, ""); let c3 = ok_count.clone()
    let p4 = str.concat(db_path, ""); let c4 = ok_count.clone()
    var h1 = thread.spawn(|| spawn_wal_worker(p1, c1))
    var h2 = thread.spawn(|| spawn_wal_worker(p2, c2))
    var h3 = thread.spawn(|| spawn_wal_worker(p3, c3))
    var h4 = thread.spawn(|| spawn_wal_worker(p4, c4))
    let _ = h1.join()
    let _ = h2.join()
    let _ = h3.join()
    let _ = h4.join()
    assert ok_count.get().load() == 4
    let _ = fs.remove(db_path)
    let _ = fs.remove(db_path + "-wal")
    let _ = fs.remove(db_path + "-shm")
    let _ = fs.remove(dir)
}
