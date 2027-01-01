//! Regression tests for `std.fs.read_head` and incremental in-place SQLite
//! B-tree INSERT + UPDATE patching (including leaf splits, overflow chains,
//! multi-column/DESC/NOCASE/RTRIM indexes, and `sqlite3 PRAGMA integrity_check`).

use std.fs
use std.str
use std.sys
use std.sqlite
use std.memfs

fn cleanup_db(path: str) with fs.Write {
    let _ = fs.remove(path)
    let _ = fs.remove(path + "-wal")
    let _ = fs.remove(path + "-shm")
    let _ = fs.remove(path + "-journal")
}

test "std.fs.read_head reads bounded prefix on disk and in fs.memory" {
    let tmp = fs.make_temp_dir("grace_read_head_")
    assert(str.len(tmp) > 0)
    defer { let _ = fs.remove_all(tmp) }

    // 1. Large binary file with NUL byte at offset 4 (200 KiB)
    var big = Bytes.with_capacity(204800)
    big.push(0x1f); big.push(0x8b); big.push(0x08); big.push(0x00)
    var i: i64 = 4
    while i < 204800 { big.push((i & 0x7f) + 1); i += 1 }
    let big_path = fs.path_join(tmp, "blob.bin")
    assert(fs.write_bytes(big_path, big))

    let h8 = fs.read_head(big_path, 8192)
    assert(h8.len() == 8192)
    assert(h8[0] == 0x1f && h8[1] == 0x8b && h8[2] == 0x08 && h8[3] == 0x00)
    assert(h8.find_byte(0, 0) == 3)

    // 2. Small text file shorter than max_bytes, exact-size, and empty file
    let small_path = fs.path_join(tmp, "small.txt")
    assert(fs.write_text(small_path, "hello grace"))
    let hs = fs.read_head(small_path, 8192)
    assert(hs.len() == 11 && str.eq(hs.to_str(), "hello grace"))
    let heq = fs.read_head(small_path, 11)
    assert(heq.len() == 11 && str.eq(heq.to_str(), "hello grace"))
    let empty_path = fs.path_join(tmp, "empty.txt")
    assert(fs.write_text(empty_path, ""))
    assert(fs.read_head(empty_path, 8192).len() == 0)

    // 3. Zero/negative max_bytes and missing file
    assert(fs.read_head(small_path, 0).len() == 0)
    assert(fs.read_head(small_path, -5).len() == 0)
    assert(fs.read_head(fs.path_join(tmp, "missing"), 64).len() == 0)

    // 4. Effect-handled `with m { ... }` (`MemFs`)
    var m = memfs.MemFs.new()
    m.set("/virtual.txt", "0123456789abcdef")
    let mem_head = with m {
        fs.read_head("/virtual.txt", 6)
    }
    assert(mem_head.len() == 6 && str.eq(mem_head.to_str(), "012345"))
}

test "std.sqlite incremental B-tree insert + update stays compact and passes integrity_check" {
    let tmp = fs.make_temp_dir("grace_sqlite_inc_")
    assert(str.len(tmp) > 0)
    defer { let _ = fs.remove_all(tmp) }
    let dbp = fs.path_join(tmp, "inc.db")
    cleanup_db(dbp)

    var db = sqlite.open(dbp)
    assert(db.is_valid())
    assert(db.exec("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;"))
    assert(db.exec(
        "BEGIN;" +
        "CREATE TABLE sessions (id TEXT PRIMARY KEY, head TEXT, title TEXT NOT NULL DEFAULT '');" +
        "CREATE TABLE events (id TEXT PRIMARY KEY, parent_id TEXT REFERENCES events(id), session_id TEXT NOT NULL, seq INTEGER NOT NULL, tag TEXT, payload BLOB NOT NULL);" +
        "CREATE INDEX idx_ev_sess ON events(session_id, id);" +
        "CREATE INDEX idx_ev_desc ON events(seq DESC, tag COLLATE NOCASE);" +
        "CREATE INDEX idx_ev_rtrim ON events(tag COLLATE RTRIM);" +
        "CREATE TABLE blobs (hash TEXT PRIMARY KEY, data BLOB NOT NULL);" +
        "COMMIT;"
    ))

    // Insert session and 120 incremental transactions (forcing table + index splits + overflow rows)
    assert(db.exec("INSERT INTO sessions(id, head, title) VALUES ('s_01', NULL, 'bench')"))
    var big_chunk = StringBuilder.with_capacity(5000)
    var bi: i64 = 0
    while bi < 5000 { big_chunk.push_byte(65 + (bi % 26)); bi += 1 }
    let big_str = big_chunk.finish()

    var prev = ""
    var i: i64 = 0
    while i < 120 {
        let num = str.from_i64(10000 + i)
        let eid = "e_" + num
        let tag = if (i % 3) == 0 { "Alpha  " } else if (i % 3) == 1 { "alpha" } else { "BETA " }
        // Mix normal rows and >4 KiB overflow rows to exercise both inline and overflow append paths
        let payload = if (i % 15) == 7 { big_str + ":" + num } else { "{\"step\":" + num + ",\"msg\":\"incremental btree insert payload test\"}" }
        assert(db.exec("BEGIN IMMEDIATE"))
        var st = db.prepare("INSERT INTO events(id, parent_id, session_id, seq, tag, payload) VALUES (?, ?, 's_01', ?, ?, ?)")
        let _ = st.arg_str(eid)
        if str.len(prev) > 0 { let _ = st.arg_str(prev) } else { let _ = st.arg_null() }
        let _ = st.arg_i64(i).arg_str(tag).arg_bytes(Bytes.from_str(payload))
        assert(st.run())
        var su = db.prepare("UPDATE sessions SET head = ? WHERE id = 's_01'")
        let _ = su.arg_str(eid)
        assert(su.run())
        // Also insert pseudo-random key into `blobs` (exercises non-monotonic index leaf splits)
        let hval = str.from_i64((i * 2654435761) & 0x7fffffff) + "_" + num
        var sb_st = db.prepare("INSERT INTO blobs(hash, data) VALUES (?, ?)")
        let _ = sb_st.arg_str(hval).arg_bytes(Bytes.from_str("blob_" + num + "_" + tag))
        assert(sb_st.run())
        assert(db.exec("COMMIT"))
        prev = eid
        i += 1
    }

    // Verify WAL size stayed dramatically smaller than O(N^2) full-DB rebuilds!
    // 120 transactions on ~100 KiB DB would blow up > 12 MiB on full rebuild; incremental stays < 3 MiB.
    let wal_sz = fs.file_size(dbp + "-wal")
    assert(wal_sz > 0 && wal_sz < 4000000)
    db.close()

    // Re-open existing DB and commit more rows (exercises commit #1 + commit #2+ after open)
    var db2 = sqlite.open(dbp)
    assert(db2.is_valid())
    assert(db2.exec("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;"))
    var j: i64 = 120
    while j < 150 {
        let num = str.from_i64(10000 + j)
        let eid = "e_" + num
        assert(db2.exec("BEGIN IMMEDIATE"))
        var st = db2.prepare("INSERT INTO events(id, parent_id, session_id, seq, tag, payload) VALUES (?, ?, 's_01', ?, 'gamma', ?)")
        let _ = st.arg_str(eid).arg_str(prev).arg_i64(j).arg_bytes(Bytes.from_str("reopen_" + num))
        assert(st.run())
        var su = db2.prepare("UPDATE sessions SET head = ? WHERE id = 's_01'")
        let _ = su.arg_str(eid)
        assert(su.run())
        assert(db2.exec("COMMIT"))
        prev = eid
        j += 1
    }

    // Query back via indexes and verify exact counts and head
    let r_cnt = db2.query("SELECT COUNT(*) FROM events")
    assert(r_cnt.len() == 1 && r_cnt.i64(0, 0) == 150)
    let r_head = db2.query("SELECT head FROM sessions WHERE id = 's_01'")
    assert(r_head.len() == 1 && str.eq(r_head.str(0, 0), "e_10149"))
    let r_ovfl = db2.query("SELECT LENGTH(payload) FROM events WHERE id = 'e_10007'")
    assert(r_ovfl.len() == 1 && r_ovfl.i64(0, 0) == 5006)
    let r_desc = db2.query("SELECT seq FROM events ORDER BY seq DESC LIMIT 3")
    assert(r_desc.len() == 3 && r_desc.i64(0, 0) == 149 && r_desc.i64(1, 0) == 148 && r_desc.i64(2, 0) == 147)
    db2.close()

    // External `sqlite3` CLI verification (PRAGMA integrity_check + row count)
    let cli = sys.find_in_path("sqlite3")
    if str.len(cli) > 0 {
        var args = StrVec.new()
        args.push(cli); args.push(dbp); args.push("PRAGMA integrity_check; SELECT COUNT(*) FROM events; SELECT COUNT(*) FROM blobs;")
        assert(sys.exec_capture(args) == 0, "sqlite3 failed: " + sys.last_stderr())
        let out = sys.last_stdout()
        assert(str.contains(out, "ok"), "integrity_check failed: " + out)
        assert(str.contains(out, "150"))
        assert(str.contains(out, "120"))
    }
}

test "std.sqlite incremental insert works in rollback DELETE mode and falls back safely on DELETE" {
    let tmp = fs.make_temp_dir("grace_sqlite_inc_del_")
    assert(str.len(tmp) > 0)
    defer { let _ = fs.remove_all(tmp) }
    let dbp = fs.path_join(tmp, "del.db")
    cleanup_db(dbp)

    var db = sqlite.open(dbp)
    assert(db.is_valid())
    assert(db.exec("CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT, n INTEGER); CREATE INDEX idx_kv_n ON kv(n);"))
    var i: i64 = 0
    while i < 80 {
        var st = db.prepare("INSERT INTO kv(k, v, n) VALUES (?, ?, ?)")
        let _ = st.arg_str("k_" + str.from_i64(1000 + i)).arg_str("val_" + str.from_i64(i)).arg_i64(80 - i)
        assert(st.run())
        i += 1
    }
    // Exercise DELETE fallback + subsequent incremental INSERT
    assert(db.exec("DELETE FROM kv WHERE n > 70"))
    assert(db.exec("INSERT INTO kv(k, v, n) VALUES ('k_9999', 'after_del', 999)"))
    db.close()

    var db2 = sqlite.open_readonly(dbp)
    assert(db2.is_valid())
    let r = db2.query("SELECT COUNT(*) FROM kv")
    assert(r.len() == 1 && r.i64(0, 0) == 71)
    let r2 = db2.query("SELECT v FROM kv WHERE k = 'k_9999'")
    assert(r2.len() == 1 && str.eq(r2.str(0, 0), "after_del"))
    db2.close()

    let cli = sys.find_in_path("sqlite3")
    if str.len(cli) > 0 {
        var args = StrVec.new()
        args.push(cli); args.push(dbp); args.push("PRAGMA integrity_check;")
        assert(sys.exec_capture(args) == 0, "sqlite3 failed: " + sys.last_stderr())
        assert(str.contains(sys.last_stdout(), "ok"), "integrity_check failed: " + sys.last_stdout())
    }
}

test "std.sqlite WAL synchronous=NORMAL publish + passive checkpoint retires WAL cleanly" {
    let tmp = fs.make_temp_dir("grace_sqlite_wal_norm_")
    assert(str.len(tmp) > 0)
    defer { let _ = fs.remove_all(tmp) }
    let dbp = fs.path_join(tmp, "norm.db")
    cleanup_db(dbp)

    var db = sqlite.open(dbp)
    assert(db.is_valid())
    assert(db.exec("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;"))
    assert(db.exec("CREATE TABLE t (k TEXT PRIMARY KEY, v TEXT);"))
    assert(db.exec("INSERT INTO t VALUES ('a', '1');"))
    assert(db.exec("INSERT INTO t VALUES ('b', '2');"))
    assert(fs.exists(dbp + "-wal"))
    let ck = db.query("PRAGMA wal_checkpoint(PASSIVE)")
    assert(ck.len() == 1 && ck.i64(0, 0) == 0)
    assert(!fs.exists(dbp + "-wal"))
    db.close()

    var ro = sqlite.open_readonly(dbp)
    assert(ro.is_valid())
    let r = ro.query("SELECT COUNT(*) FROM t")
    assert(r.len() == 1 && r.i64(0, 0) == 2)
    ro.close()

    let cli = sys.find_in_path("sqlite3")
    if str.len(cli) > 0 {
        var args = StrVec.new()
        args.push(cli); args.push(dbp); args.push("PRAGMA integrity_check;")
        assert(sys.exec_capture(args) == 0, "sqlite3 failed: " + sys.last_stderr())
        assert(str.contains(sys.last_stdout(), "ok"), "integrity_check failed: " + sys.last_stdout())
    }
}

test "std.sqlite.open_snapshot captures consistent WAL/checkpointed point-in-time snapshot" {
    let tmp = fs.make_temp_dir("grace_sqlite_snap_")
    assert(str.len(tmp) > 0)
    defer { let _ = fs.remove_all(tmp) }
    let dbp = fs.path_join(tmp, "snap.db")
    cleanup_db(dbp)

    // Missing file fails cleanly
    var bad = sqlite.open_snapshot(dbp)
    assert(!bad.is_valid())
    bad.close()

    var rw = sqlite.open(dbp)
    assert(rw.is_valid())
    assert(rw.exec("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;"))
    assert(rw.exec("CREATE TABLE items (id TEXT PRIMARY KEY, val TEXT);"))
    assert(rw.exec("INSERT INTO items VALUES ('k1', 'v1');"))
    assert(rw.exec("INSERT INTO items VALUES ('k2', 'v2');"))

    // Open snapshot while WAL has uncheckpointed frames
    var snap = sqlite.open_snapshot(dbp)
    assert(snap.is_valid())
    assert(!snap.exec("INSERT INTO items VALUES ('k3', 'v3');"))

    // Mutate DB via rw AFTER snapshot was opened
    assert(rw.exec("INSERT INTO items VALUES ('k3', 'v3');"))
    let _ = rw.query("PRAGMA wal_checkpoint(PASSIVE)")
    rw.close()

    // Snapshot remains isolated at point-in-time (sees 2 rows, never re-reads disk)
    let r1 = snap.query("SELECT COUNT(*) FROM items")
    assert(r1.len() == 1 && r1.i64(0, 0) == 2)
    let r2 = snap.query("SELECT val FROM items WHERE id = 'k2'")
    assert(r2.len() == 1 && str.eq(r2.str(0, 0), "v2"))
    snap.close()

    // Fresh snapshot after checkpoint sees all 3 rows
    var snap2 = sqlite.open_snapshot(dbp)
    assert(snap2.is_valid())
    let r3 = snap2.query("SELECT COUNT(*) FROM items")
    assert(r3.len() == 1 && r3.i64(0, 0) == 3)
    snap2.close()
}
