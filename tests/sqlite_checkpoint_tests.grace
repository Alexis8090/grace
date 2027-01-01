use std.sqlite.{Sqlite}
use std.fs
use std.sys
use std.str

test "checkpoint rows count verified commits and ignore incomplete frames" {
    let dir = fs.make_temp_dir("grace-checkpoint-")
    assert dir != ""
    defer { assert fs.remove_all(dir) }
    let path = fs.path_join(dir,"test.db")
    var db = Sqlite.open(path)
    let off = db.query("PRAGMA main.wal_checkpoint")
    assert off.len() == 1 && off.get_i64(0,"busy") == 0 && off.i64(0,1) == -1 && off.i64(0,2) == -1
    assert db.exec("CREATE TABLE t(v INT)") && db.wal_mode()
    assert db.query_i64("PRAGMA wal_autocheckpoint") == 1000
    assert db.exec("PRAGMA wal_autocheckpoint=0; INSERT INTO t VALUES(1); INSERT INTO t VALUES(2)")
    let before = fs.read_bytes(path)
    var log = fs.read_bytes(path+"-wal")
    let frames = (log.len()-32)/4120
    assert frames >= 4
    log.push_bytes_slice(log, 32, 4120)
    log.push(1)
    assert fs.write_bytes(path+"-wal",log)
    var ro = Sqlite.open_readonly(path)
    let status = ro.query("PRAGMA wal_checkpoint(NOOP)")
    assert status.len() == 1 && status.get_i64(0,"log") == frames && status.get_i64(0,"checkpointed") == 0
    assert fs.read_bytes(path).eq(before) && fs.read_bytes(path+"-wal").eq(log)
    ro.close()
    let full = db.query("PRAGMA wal_checkpoint(FULL)")
    assert full.len() == 1 && full.i64(0,0) == 0 && full.i64(0,1) == frames && full.i64(0,2) == frames
    assert !fs.exists(path+"-wal") && !fs.read_bytes(path).eq(before)
    assert db.exec("INSERT INTO t VALUES(3)")
    let truncated = db.query("PRAGMA wal_checkpoint(TRUNCATE)")
    assert truncated.len() == 1 && truncated.i64(0,0) == 0 && truncated.i64(0,1) == 0 && truncated.i64(0,2) == 0
    assert db.query_i64("SELECT sum(v) FROM t") == 6
    db.close()
}

test "automatic checkpoints honor connection-local thresholds and synchronization settings" {
    let dir = fs.make_temp_dir("grace-autocp-")
    assert dir != ""
    defer { assert fs.remove_all(dir) }
    let path = fs.path_join(dir,"auto.db")
    var db = Sqlite.open(path)
    assert db.exec("CREATE TABLE t(v TEXT)") && db.wal_mode()
    assert db.exec("PRAGMA synchronous=NORMAL; PRAGMA wal_autocheckpoint=0")
    assert db.query_i64("PRAGMA synchronous") == 1
    assert db.exec("INSERT INTO t VALUES('first')")
    let frames = db.query("PRAGMA wal_checkpoint(NOOP)").i64(0,1)
    assert frames >= 2
    var peer = Sqlite.open(path)
    assert peer.query_i64("PRAGMA synchronous") == 2 && peer.query_i64("PRAGMA wal_autocheckpoint") == 1000
    assert peer.query_str("SELECT v FROM t") == "first"
    // Incremental appends in the same WAL generation omit unchanged page 1 (2+ frames per commit).
    db.pragma_i64("wal_autocheckpoint", frames + 2)
    assert db.exec("INSERT INTO t VALUES('second')")
    assert !fs.exists(path+"-wal")
    assert peer.query_i64("SELECT count(*) FROM t") == 2
    assert db.exec("PRAGMA synchronous=EXTRA; PRAGMA wal_autocheckpoint=1")
    assert db.query_i64("PRAGMA synchronous") == 3
    assert db.begin() && !db.exec("PRAGMA synchronous=1") && db.rollback()
    assert db.query_i64("PRAGMA synchronous") == 3 && !db.exec("PRAGMA synchronous=OFF")
    var ins = db.prepare("INSERT INTO t VALUES(?)")
    assert ins.arg_str(str.repeat("abc",20000)).exec() == 1
    assert !fs.exists(path+"-wal") && peer.query_i64("SELECT count(*) FROM t") == 3
    peer.close()
    db.close()
    if sys.find_in_path("sqlite3") != "" {
        var args = StrVec.new()
        args.push(sys.find_in_path("sqlite3")); args.push(path)
        args.push("PRAGMA integrity_check; SELECT sum(length(v)) FROM t")
        assert sys.exec_capture(args) == 0 && str.trim(sys.last_stdout()) == "ok\n60011"
    }
}

test "competing writer returns checkpoint status without retiring the log" {
    let dir = fs.make_temp_dir("grace-checkpoint-lock-")
    assert dir != ""
    defer { assert fs.remove_all(dir) }
    let path = fs.path_join(dir,"shared.db")
    var db = Sqlite.open(path)
    assert db.exec("CREATE TABLE t(x)") && db.wal_mode() && db.exec("INSERT INTO t VALUES(1)")
    var peer = Sqlite.open(path)
    assert peer.begin_immediate()
    let blocked = db.query("PRAGMA wal_checkpoint(RESTART)")
    assert blocked.len() == 1 && blocked.i64(0,0) == 1 && blocked.i64(0,1) > 0 && blocked.i64(0,2) == 0
    let passive = db.query("PRAGMA wal_checkpoint")
    assert passive.len() == 1 && passive.i64(0,0) == 0 && passive.i64(0,2) == 0
    assert fs.exists(path+"-wal") && peer.rollback()
    assert db.checkpoint() && !fs.exists(path+"-wal")
    peer.close()
    db.close()
}

test "data_version observes external commits after a pinned read ends" {
    let dir = fs.make_temp_dir("grace-data-version-")
    assert dir != ""
    defer { assert fs.remove_all(dir) }
    let path = fs.path_join(dir, "events.db")
    var a = Sqlite.open(path)
    assert a.exec("CREATE TABLE t(x)")
    var b = Sqlite.open(path)
    for mode in 0..2 {
        if mode == 1 { assert a.wal_mode() }
        let own = a.query_i64("PRAGMA data_version")
        let previous = b.query_i64("PRAGMA data_version")
        assert b.begin()
        assert a.exec("INSERT INTO t VALUES(1)")
        assert a.query_i64("PRAGMA data_version") == own
        assert b.query_i64("PRAGMA data_version") == previous
        assert b.commit()
        let current = b.query_i64("PRAGMA data_version")
        assert current != previous
        assert a.checkpoint() && b.query_i64("PRAGMA data_version") == current
        assert a.exec("BEGIN; DELETE FROM t; ROLLBACK")
        assert b.query_i64("PRAGMA data_version") == current
    }
    a.close()
    b.close()
}
