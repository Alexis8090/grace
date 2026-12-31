use std.crypto
use std.enc
use std.fs
use std.sqlite
use std.sqlite.{Sqlite}
use std.str
use std.sys

fn temp_db() -> str {
    fs.path_join(sys.temp_dir(), "grace-sqlite-integrity-" + enc.hex_encode_bytes(crypto.random_bytes(16)) + ".db")
}

fn assert_unchanged(path: str, original: Bytes) with fs.Read {
    let after = fs.read_bytes(path)
    assert(original.len() == after.len() && after.slice_eq(0, after.len(), original, 0), "database bytes preserved")
}

fn run_sqlite(path: str, sql: str) -> str {
    var argv = StrVec.new()
    argv.push(sys.find_in_path("sqlite3"))
    argv.push(path)
    argv.push(sql)
    let status = sys.exec_capture(argv)
    assert(status == 0, "SQLite CLI: " + sys.last_stderr())
    str.trim(sys.last_stdout())
}

fn expect_invalid(data: Bytes) {
    var db = Sqlite.from_bytes(data)
    assert(!db.is_valid() && str.len(db.last_error()) > 0, "invalid image must report an error")
    assert(!db.exec("CREATE TABLE overwrite(x)") && db.to_bytes().len() == 0, "invalid handle rejects writes")
}

test "SQLite rejects malformed records, page pointers, cycles and truncation" {
    var db = Sqlite.open_memory()
    assert(db.exec("CREATE TABLE t(id INTEGER PRIMARY KEY, value TEXT); INSERT INTO t VALUES (1,'abc')"), "fixture")
    let data = db.to_bytes()
    assert(Sqlite.from_bytes(data).is_valid(), "valid image")
    expect_invalid(data.slice_copy(0, 100))
    expect_invalid(data.slice_copy(0, 4096))
    expect_invalid(data.slice_copy(0, data.len() - 1))
    var damaged = data.slice_copy(0, data.len())
    damaged.write_u16_be(16, 513)
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged.write_u16_be(103, 65535)
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged.write_u16_be(108, 65535)
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged[100] = 5
    damaged.write_u16_be(103, 0)
    damaged.write_u32_be(108, 1)
    expect_invalid(damaged)
    let cell = 4096 + data.read_u16_be(4096 + 8)
    damaged = data.slice_copy(0, data.len())
    damaged.write_u16_be(4099, 0)
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged[cell] = 127
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged[cell + 2] = 127
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged[cell + 4] = 7
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged[cell + 4] = 11
    expect_invalid(damaged)
    damaged = data.slice_copy(0, data.len())
    damaged.write_u16_be(4104, 4095)
    damaged[8191] = 128
    expect_invalid(damaged)
    var ins = db.prepare("INSERT INTO t(value) VALUES (?)")
    assert(ins.arg_bytes(Bytes.zeroed(15000)).exec() == 1, "overflow fixture")
    damaged = db.to_bytes()
    assert(Sqlite.from_bytes(damaged).is_valid(), "valid overflow")
    damaged.write_u32_be(8192, 3)
    expect_invalid(damaged)

    let path = temp_db()
    assert(fs.write_bytes(path, damaged), "write corrupt fixture")
    var bad = Sqlite.open(path)
    assert(!bad.is_valid() && !bad.flush() && !bad.save(), "invalid file cannot be flushed")
    assert(!bad.backup_to(path + ".copy") && !fs.exists(path + ".copy"), "cannot back up invalid data")
    bad.close()
    assert_unchanged(path, damaged)
    assert(fs.remove(path), "remove fixture")
}

test "SQLite rollback, savepoints and close never publish uncommitted data" {
    let path = temp_db()
    var db = Sqlite.open(path)
    assert(db.exec("CREATE TABLE t(id INTEGER PRIMARY KEY,v TEXT UNIQUE); INSERT INTO t VALUES(-2,'a'); PRAGMA user_version=7"), "seed")
    let original = fs.read_bytes(path)
    assert(db.begin() && db.exec("DELETE FROM t; INSERT INTO t VALUES(3,'b'); PRAGMA user_version=8"), "pending changes")
    assert(!db.save() && !db.flush() && !db.backup_to(path + ".copy"), "no uncommitted snapshot")
    db.optimize()
    assert_unchanged(path, original)
    assert(db.rollback() && db.query_str("SELECT v FROM t WHERE id=-2") == "a", "negative rowid restored")
    assert(db.query_i64("PRAGMA user_version") == 7, "header restored")
    assert(db.begin() && db.savepoint("s"), "savepoint")
    assert(db.exec("ALTER TABLE t ADD COLUMN active INTEGER NOT NULL DEFAULT 1; CREATE TABLE transient(x); DROP TABLE t; PRAGMA application_id=42"), "DDL and pragma")
    assert(db.rollback_to("s") && db.release("s") && db.commit(), "revert DDL")
    assert(!db.has_table("transient") && db.has_table("t") && db.query("PRAGMA table_info(t)").len() == 2, "schema restored")
    assert(db.query_i64("PRAGMA application_id") == 0, "savepoint restores application_id")
    assert(!db.exec("INSERT INTO t VALUES (5,'b'), (6,'a')") && db.row_count("t") == 1, "failed statement rolls back")
    assert(db.exec("BEGIN; UPDATE t SET v='c'; PRAGMA application_id=55"), "uncommitted changes")
    db.close()
    assert_unchanged(path, original)
    assert(!db.save() && !db.exec("DROP TABLE t"), "closed handle")
    var buffered = Sqlite.open_fast(path)
    assert(buffered.exec("INSERT INTO t VALUES(4,'d'); BEGIN; DELETE FROM t"), "buffered changes")
    buffered.close()
    var ro = Sqlite.open_readonly(path)
    assert(ro.is_valid() && ro.row_count("t") == 2, "only earlier buffered writes persisted")
    assert(!ro.exec("PRAGMA user_version=9") && ro.last_code() == sqlite.SQLITE_READONLY && !ro.save(), "readonly header")
    assert(ro.query_i64("PRAGMA user_version") == 7, "persisted header")
    ro.close()
    assert(fs.remove(path), "remove fixture")
}

test "SQLite reports unsupported settings and leaves failed commits recoverable" {
    let path = temp_db()
    var db = Sqlite.open(path)
    assert(!db.exec("PRAGMA journal_mode=OFF"), "do not silently disable recovery")
    assert(db.query_str("PRAGMA journal_mode") == "delete", "rollback journal default")
    assert(db.exec("PRAGMA synchronous=FULL") && db.query_i64("PRAGMA synchronous") == 2, "full sync")
    assert(db.exec("PRAGMA foreign_keys=ON") && db.query_i64("PRAGMA foreign_keys") == 1, "foreign key enforcement")
    assert(db.exec("PRAGMA busy_timeout=100") && db.query_i64("PRAGMA busy_timeout") == 100 && !db.exec("PRAGMA page_size=513"), "timeout and invalid page size")
    assert(!db.exec("CREATE TABLE bad(id INT PRIMARY KEY AUTOINCREMENT)") && !fs.exists(path), "unsupported DDL")
    assert(db.exec("CREATE TABLE t(id INTEGER PRIMARY KEY,v TEXT)"), "table")
    let original = fs.read_bytes(path)
    assert(db.begin() && db.exec("INSERT INTO t VALUES (1,'pending')"), "pending write")
    assert(fs.write_text(path + "-wal", "fixture"), "sidecar")
    assert(!db.commit() && db.in_transaction(), "failed commit keeps undo")
    assert(db.rollback() && db.row_count("t") == 0, "failed commit can be rolled back")
    var ins = db.prepare("INSERT INTO t VALUES (?,?)")
    assert(ins.arg_i64(2).arg_str("failed").exec() == -1 && db.row_count("t") == 0, "prepared autocommit failure")
    assert(!Sqlite.open_readonly(path).is_valid(), "sidecar prevents open")
    assert_unchanged(path, original)
    assert(fs.remove(path + "-wal"), "remove sidecar")
    assert(db.savepoint("s") && db.exec("INSERT INTO t VALUES (3,'retry')"), "implicit transaction")
    assert(fs.write_text(path + "-journal", "fixture"), "journal")
    assert(!db.release("s") && db.in_transaction(), "failed release keeps savepoint")
    assert(fs.remove(path + "-journal") && db.release("s"), "retry commit")
    var stale = Sqlite.open(path)
    assert stale.begin()
    assert(db.exec("INSERT INTO t VALUES (4,'newer')"), "other writer")
    let newer = fs.read_bytes(path)
    assert(stale.exec("DELETE FROM t") && !stale.commit() && stale.last_code() == sqlite.SQLITE_BUSY, "stale snapshot cannot overwrite newer data")
    assert stale.rollback() && stale.query_i64("SELECT count(*) FROM t") == 2
    stale.close()
    assert_unchanged(path, newer)
    assert(fs.mkdir_all(path + ".dir"), "destination directory")
    assert(!db.backup_to(path + ".dir") && fs.is_dir(path + ".dir"), "rename failure")
    assert(fs.remove_all(path + ".dir"), "remove directory")
    db.close()
    assert(fs.remove(path), "remove fixture")
}

test "SQLite CLI row_number view reads and survives Grace publication" {
    if str.len(sys.find_in_path("sqlite3")) > 0 {
        let path = temp_db()
        let _ = run_sqlite(path, "CREATE TABLE t(id INTEGER PRIMARY KEY); CREATE VIEW v AS SELECT row_number() OVER () FROM t; INSERT INTO t VALUES(2),(7)")
        var db = Sqlite.open(path)
        assert(db.is_valid(),db.last_error())
        let r = db.query("SELECT * FROM v")
        assert r.len() == 2 && r.i64(0,0) == 1 && r.i64(1,0) == 2
        assert db.exec("INSERT INTO t VALUES(9)")
        db.close()
        assert run_sqlite(path, "SELECT * FROM v; PRAGMA integrity_check") == "1\n2\n3\nok"
        assert fs.remove(path)
    }
}

test "SQLite CLI unsupported databases fail without changing any bytes" {
    if str.len(sys.find_in_path("sqlite3")) > 0 {
        var fixtures = StrVec.new()
        fixtures.push("CREATE TABLE t(id INTEGER); CREATE INDEX by_id ON t(id); CREATE VIEW v AS SELECT id FROM t INDEXED BY by_id")
        fixtures.push("CREATE TABLE t(x CHECK(random() IS NOT NULL))")
        var i: i64 = 0
        while i < fixtures.len() {
            let path = temp_db()
            let sql = fixtures.get(i)
            let _ = run_sqlite(path, sql)
            let original = fs.read_bytes(path)
            var db = Sqlite.open_fast(path)
            assert(!db.is_valid() && str.len(db.last_error()) > 0, "must reject " + sql)
            assert(!db.exec("CREATE TABLE another(x)") && !db.save(), "invalid handle cannot modify " + sql)
            db.close()
            assert_unchanged(path, original)
            assert(fs.remove(path), "remove unsupported fixture")
            i += 1
        }
    }
}

test "SQLite CLI round trip preserves schema constraints, overflow values and header fields" {
    if str.len(sys.find_in_path("sqlite3")) > 0 {
        let path = temp_db()
        let _ = run_sqlite(path, "PRAGMA page_size=512; PRAGMA user_version=-3; PRAGMA application_id=71;
            CREATE TABLE Items(id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, body BLOB);
            CREATE INDEX By_Body ON items(body);
            CREATE TABLE empty(k INT PRIMARY KEY);
            CREATE TABLE spare(v TEXT);
            WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<80)
            INSERT INTO items SELECT i,printf('name%d',i),zeroblob(5000+i) FROM seq;
            INSERT INTO spare VALUES(zeroblob(9000)); DROP TABLE spare;")
        var db = Sqlite.open(path)
        assert(db.is_valid(), "load SQLite CLI fixture: " + db.last_error())
        assert(db.row_count("items") == 80 && db.query_i64("PRAGMA page_size") == 512, "multi-level tree")
        assert(db.query_i64("PRAGMA user_version") == -3 && db.query_i64("PRAGMA application_id") == 71, "signed fields")
        assert(db.exec("ALTER TABLE items ADD COLUMN active INTEGER NOT NULL DEFAULT 1"), "persist ALTER")
        assert(db.query_i64("SELECT SUM(active) FROM items") == 80, "default on existing rows")
        assert(!db.exec("INSERT INTO items(code) VALUES ('name1')"), "constraint index restored")
        assert(db.exec("PRAGMA user_version=9") && db.query_i64("PRAGMA page_size") == 512, "preserve page size across flush")
        assert(db.backup_to(path + ".backup"), "snapshot")
        let result = run_sqlite(path, "PRAGMA integrity_check; PRAGMA page_size; PRAGMA user_version; PRAGMA application_id; SELECT count(*),sum(length(body)),sum(active) FROM items")
        assert(run_sqlite(path, "SELECT name FROM sqlite_schema WHERE name IN ('Items','By_Body') ORDER BY name") == "By_Body\nItems", "preserve object names")
        assert(result == "ok\n512\n9\n71\n80|403240|80", "SQLite checks rewritten file: " + result)
        db.close()
        var backup = Sqlite.open(path + ".backup")
        assert(backup.is_valid(), "reopen backup: " + backup.last_error())
        assert(backup.exec("INSERT INTO items(code) VALUES ('new')"), "insert after reopen")
        assert(backup.query_i64("SELECT active FROM items WHERE id=81") == 1, "default persisted")
        backup.close()
        assert(run_sqlite(path + ".backup", "PRAGMA integrity_check") == "ok", "check backup")
        assert(fs.remove(path) && fs.remove(path + ".backup"), "remove interop fixtures")
    }
}

// The shell exposes SQLITE_FCNTL_RESERVE_BYTES on recent SQLite builds.
// Note: sqlite3 exits 0 even on "Error: unknown file-control: reserve_bytes",
// so check both empty stderr and the echoed reservation count.
fn has_reserve_bytes() -> bool {
    let cli = sys.find_in_path("sqlite3")
    if str.len(cli) == 0 { return false }
    var argv = StrVec.new()
    argv.push(cli)
    argv.push(":memory:")
    argv.push(".filectrl reserve_bytes 12")
    sys.exec_capture(argv) == 0 && str.len(str.trim(sys.last_stderr())) == 0 && str.trim(sys.last_stdout()) == "12"
}

fn reserved_fixture(size: i64, reserved: i64) -> str with fs.Read {
    let path = temp_db()
    // 1. Populate the database with the requested page size and auto_vacuum disabled.
    var argv1 = StrVec.new()
    argv1.push(sys.find_in_path("sqlite3"))
    argv1.push(path)
    argv1.push("PRAGMA auto_vacuum=NONE; PRAGMA page_size=" + str.from_i64(size) + ";
        CREATE TABLE t(id INTEGER PRIMARY KEY, body BLOB);
        CREATE INDEX by_body ON t(body);
        WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<24)
        INSERT INTO t SELECT i,randomblob(5000+i) FROM seq;
        CREATE TABLE keep(v TEXT UNIQUE); INSERT INTO keep VALUES('untouched');")
    assert(sys.exec_capture(argv1) == 0, "reserve fixture init: " + sys.last_stderr())
    // 2. Apply SQLITE_FCNTL_RESERVE_BYTES via VACUUM (required by SQLite <3.45),
    //    then allocate and drop a spare table so the database carries a non-empty freelist.
    var argv2 = StrVec.new()
    argv2.push(sys.find_in_path("sqlite3"))
    argv2.push("-cmd")
    argv2.push(".filectrl reserve_bytes " + str.from_i64(reserved))
    argv2.push(path)
    argv2.push("VACUUM;
        CREATE TABLE spare(v); INSERT INTO spare VALUES(zeroblob(12000)); DROP TABLE spare;")
    assert(sys.exec_capture(argv2) == 0, "reserve fixture vacuum: " + sys.last_stderr())
    let image = fs.read_bytes(path)
    let got_size = image.read_u16_be(16)
    let got_res = image[20]
    let got_free = image.read_u32_be(36)
    if got_size != size || got_res != reserved || got_free <= 0 {
        println("reserve_fixture mismatch: size=" + str.from_i64(got_size) +
            " reserved=" + str.from_i64(got_res) +
            " freelist=" + str.from_i64(got_free) +
            " stdout=" + sys.last_stdout() +
            " stderr=" + sys.last_stderr())
    }
    assert(got_size == size && got_res == reserved && got_free > 0, "page layout")
    path
}

test "SQLite empty 12-byte page trailers survive table and index overflow rewrites" {
    if has_reserve_bytes() {
        var size: i64 = 512
        while size <= 4096 {
            let path = reserved_fixture(size, 12)
            let sql = "SELECT lower(hex(body)) FROM t WHERE id=19"
            let expected = run_sqlite(path, sql)
            var db = Sqlite.open(path)
            assert(db.is_valid() && db.row_count("t") == 24, "reserved pages: " + db.last_error())
            let row = db.query("SELECT body FROM t WHERE id=19")
            assert(enc.hex_encode_bytes(row.bytes(0, 0)) == expected, "read through overflow pages")
            assert(db.exec("DELETE FROM t WHERE id=1"), "rewrite with reservation")
            db.close()
            let after = fs.read_bytes(path)
            assert(after.read_u16_be(16) == size && after[20] == 12, "page size and reservation retained")
            assert(run_sqlite(path, "PRAGMA integrity_check; SELECT count(*) FROM t; SELECT v FROM keep") == "ok\n23\nuntouched", "SQLite verifies rewrite")
            assert(run_sqlite(path, sql) == expected, "preserve full blob")
            var reopened = Sqlite.open(path)
            assert(reopened.is_valid() && reopened.save(), "all rewritten trailers remain empty")
            reopened.close()
            assert(fs.remove(path), "remove reserved fixture")
            size *= 8
        }
    }
}

test "SQLite validates usable page limits and preserves unknown extension data" {
    if has_reserve_bytes() {
        let path = reserved_fixture(512, 12)
        var data = fs.read_bytes(path)
        let trunk = data.read_u32_be(32) * 512 - 512
        var damaged = data.slice_copy(0, data.len())
        damaged[20] = 33 // fewer than 480 usable bytes
        expect_invalid(damaged)
        damaged = data.slice_copy(0, data.len())
        damaged.write_u16_be(105, 501) // content area starts inside the trailer
        expect_invalid(damaged)
        damaged = data.slice_copy(0, data.len())
        damaged.write_u16_be(108, 499)
        damaged[499] = 128 // varint continues into reserved space
        expect_invalid(damaged)
        damaged = data.slice_copy(0, data.len())
        damaged.write_u32_be(trunk + 4, 124) // last pointer would be in the trailer
        expect_invalid(damaged)

        // A single nonzero byte on a free page prevents a destructive rebuild.
        data[trunk + 511] = 42
        assert(fs.write_bytes(path, data), "add extension metadata")
        var db = Sqlite.open_fast(path)
        assert(db.is_valid() && db.row_count("t") == 24, "read extension database")
        assert(!db.exec("DELETE FROM t") && db.last_code() == sqlite.SQLITE_READONLY, "reject buffered write")
        assert(!db.save() && db.backup_to(path + ".copy"), "only exact backup allowed")
        db.close()
        assert_unchanged(path, data)
        assert_unchanged(path + ".copy", data)
        assert(fs.remove(path) && fs.remove(path + ".copy"), "remove extension fixtures")

        let other = reserved_fixture(512, 32)
        let image = fs.read_bytes(other)
        var memory = Sqlite.from_bytes(image)
        assert(memory.is_valid() && memory.row_count("t") == 24, "480 usable bytes")
        assert(!memory.exec("PRAGMA user_version=9") && memory.last_code() == sqlite.SQLITE_READONLY, "unknown layout")
        let snapshot = memory.to_bytes()
        assert(snapshot.len() == image.len() && snapshot.slice_eq(0, image.len(), image, 0), "exact extension snapshot")
        assert(fs.remove(other), "remove minimum-size fixture")
    }
}

test "SQLite schema metadata and indexed updates survive rollback and reload" {
    var db = Sqlite.open_memory()
    assert(db.exec("/* schema */ CREATE TABLE IF NOT EXISTS t(id INTEGER PRIMARY KEY, v VARCHAR(40) UNIQUE DEFAULT 'hi')"), "normalized CREATE")
    assert(db.exec("CREATE INDEX IF NOT EXISTS ix ON t(id); INSERT INTO t VALUES(1,'a'),(2,'b')"), "schema and rows")
    assert(db.exec("BEGIN; UPDATE t SET v='c' WHERE id=1; ROLLBACK; UPDATE t SET v='c' WHERE id=1"), "reuse rolled-back key")
    assert(db.query("SELECT id FROM t WHERE v='c'").len() == 1, "no duplicate index entry")
    assert(!db.exec("INSERT INTO t VALUES(1,'other') ON CONFLICT(id) DO UPDATE SET v='b'"), "upsert cannot break unique index")
    assert(db.exec("BEGIN; DROP INDEX ix; DROP TABLE t; CREATE TABLE t(other); ROLLBACK"), "recreate and roll back")
    assert(db.exec("ALTER TABLE t ADD COLUMN n INT NOT NULL DEFAULT 12"), "add column")
    var loaded = Sqlite.from_bytes(db.to_bytes())
    assert(loaded.is_valid(), "reopen schema: " + loaded.last_error())
    let info = loaded.query("PRAGMA table_info(t)")
    assert(info.len() == 3 && info.str(1,2) == "VARCHAR(40)" && info.str(1,4) == "'hi'", "declared type and default")
    assert(info.str(2,2) == "INT" && info.i64(2,3) == 1 && info.str(2,4) == "12", "added column declaration")
    assert(loaded.query_str("SELECT v FROM t WHERE id=1") == "c", "index lookup")
    assert(loaded.exec("DROP INDEX ix"), "index restored")
    assert(loaded.exec("INSERT INTO t(id) VALUES(9223372036854775807)"), "maximum rowid")
    assert(!loaded.exec("INSERT INTO t(v) VALUES('next')"), "no rowid wrap")
    assert(Sqlite.from_bytes(loaded.to_bytes()).is_valid(), "maximum rowid round trip")
}

test "SQLite preserves variable page sizes 512..65536 and supports VACUUM / VACUUM INTO" {
    if str.len(sys.find_in_path("sqlite3")) > 0 {
        var sizes = Vec.new()
        sizes.push(512); sizes.push(1024); sizes.push(2048); sizes.push(4096)
        sizes.push(8192); sizes.push(16384); sizes.push(32768); sizes.push(65536)
        for ps in sizes {
            let path = temp_db()
            var db = Sqlite.open(path)
            assert(db.is_valid(), db.last_error())
            assert(db.exec("PRAGMA page_size=" + str.from_i64(ps)), "set page_size")
            assert(db.query_i64("PRAGMA page_size") == ps, "read page_size")
            assert(db.exec("CREATE TABLE t(id INTEGER PRIMARY KEY, code TEXT UNIQUE, body BLOB); CREATE INDEX by_code ON t(code)"), "schema")
            assert(db.begin(), "begin")
            var ins = db.prepare("INSERT INTO t VALUES(?,?,?)")
            var k: i64 = 1
            while k <= 60 {
                assert(ins.reset().arg_i64(k).arg_str("k_" + str.from_i64(k)).arg_bytes(Bytes.zeroed(if k % 15 == 0 { 5000 } else { 40 })).exec() == 1, "ins")
                k += 1
            }
            assert(db.commit(), "commit")
            assert(db.exec("UPDATE t SET code='k_1' WHERE id=1"), "in-place patch")
            db.close()
            let raw = fs.read_bytes(path)
            let hdr_ps = raw.read_u16_be(16)
            assert((ps == 65536 && hdr_ps == 1) || (ps != 65536 && hdr_ps == ps), "header page size")
            let cli = run_sqlite(path, "PRAGMA integrity_check; PRAGMA page_size; SELECT count(*), sum(length(body)) FROM t")
            assert(cli == "ok\n" + str.from_i64(ps) + "\n60|22240", "cli verify ps=" + str.from_i64(ps) + ": " + cli)
            assert(fs.remove(path), "cleanup")
        }

        // Test PRAGMA page_size + VACUUM + VACUUM INTO + WAL on 65536
        let path = temp_db()
        let out_path = path + ".vac"
        var db = Sqlite.open(path)
        assert(db.exec("PRAGMA page_size=1024; CREATE TABLE items(id INTEGER PRIMARY KEY, v TEXT); INSERT INTO items VALUES(1,'alpha'),(2,'beta')"), "seed 1024")
        assert(db.query_i64("PRAGMA page_size") == 1024, "is 1024")
        assert(db.exec("PRAGMA page_size=65536"), "queue 65536")
        assert(db.query_i64("PRAGMA page_size") == 65536, "shows pending 65536")
        assert(db.exec("VACUUM INTO '" + out_path + "'"), "vacuum into: " + db.last_error())
        assert(!db.exec("VACUUM INTO '" + out_path + "'"), "reject existing vacuum into target")
        assert(run_sqlite(out_path, "PRAGMA integrity_check; PRAGMA page_size; SELECT id, v FROM items ORDER BY id") == "ok\n65536\n1|alpha\n2|beta", "cli vacuum into")
        assert(db.query_i64("PRAGMA page_size") == 1024, "orig unchanged")
        assert(db.exec("PRAGMA page_size=65536; VACUUM"), "vacuum in place: " + db.last_error())
        assert(db.wal_mode(), "wal on 65536: " + db.last_error())
        assert(db.exec("INSERT INTO items VALUES(3,'gamma'); UPDATE items SET v='ALPHA' WHERE id=1"), "wal write 65536")
        assert(db.checkpoint(), "checkpoint 65536: " + db.last_error())
        db.close()
        assert(run_sqlite(path, "PRAGMA integrity_check; PRAGMA page_size; PRAGMA journal_mode; SELECT id, v FROM items ORDER BY id") == "ok\n65536\nwal\n1|ALPHA\n2|beta\n3|gamma", "cli 65536 wal")
        assert(fs.remove(path) && fs.remove(out_path), "cleanup vacuum")
    }
}

test "SQLite auto-vacuum FULL and INCREMENTAL read, write, pointer maps and corruption checks" {
    if str.len(sys.find_in_path("sqlite3")) > 0 {
        // 1. Read SQLite-created FULL and INCREMENTAL auto-vacuum DBs (multi-level + overflow + dropped)
        for mode in 1..3 {
            let mode_name = if mode == 1 { "FULL" } else { "INCREMENTAL" }
            let path = temp_db()
            let _ = run_sqlite(path, "PRAGMA page_size=512; PRAGMA auto_vacuum=" + mode_name + ";
                CREATE TABLE t1(id INTEGER PRIMARY KEY, tag TEXT UNIQUE, data BLOB);
                CREATE TABLE t2(id INTEGER PRIMARY KEY, v TEXT);
                CREATE INDEX idx_t1_tag ON t1(tag);
                WITH RECURSIVE s(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM s WHERE i<60)
                INSERT INTO t1 SELECT i, printf('t%03d', i), zeroblob(1500 + i) FROM s;
                INSERT INTO t2 VALUES(1,'keep'),(2,'stay');
                CREATE TABLE dropme(x); INSERT INTO dropme VALUES(zeroblob(4000)); DROP TABLE dropme;")
            var db = Sqlite.open(path)
            assert(db.is_valid(), "open auto_vacuum " + mode_name + ": " + db.last_error())
            assert(db.query_i64("PRAGMA auto_vacuum") == mode, "read auto_vacuum mode")
            assert(db.query_i64("PRAGMA page_size") == 512, "read page_size")
            assert(db.row_count("t1") == 60 && db.row_count("t2") == 2, "row counts")
            assert(db.exec("INSERT INTO t1 VALUES(61, 't061', zeroblob(2000)); DELETE FROM t1 WHERE id <= 5; UPDATE t2 SET v='kept' WHERE id=1"), "mutate auto_vacuum")
            if mode == 2 { assert(db.exec("PRAGMA incremental_vacuum(2)"), "incremental_vacuum") }
            db.close()
            let cli = run_sqlite(path, "PRAGMA integrity_check; PRAGMA auto_vacuum; PRAGMA page_size; SELECT count(*) FROM t1; SELECT v FROM t2 WHERE id=1")
            assert(cli == "ok\n" + str.from_i64(mode) + "\n512\n56\nkept", "cli auto_vacuum " + mode_name + ": " + cli)

            // Corrupt a pointer map entry on page 2 and verify Grace rejects it!
            var raw = fs.read_bytes(path)
            let prev = raw[512]
            raw[512] = if prev == 1 { 5 } else { 1 }
            expect_invalid(raw)
            assert(fs.remove(path), "cleanup av")
        }

        // 2. Grace creates an auto_vacuum=FULL DB from scratch and toggles via VACUUM
        let path = temp_db()
        var db = Sqlite.open(path)
        assert(db.exec("PRAGMA page_size=1024; PRAGMA auto_vacuum=FULL;
            CREATE TABLE a(id INTEGER PRIMARY KEY, x TEXT UNIQUE, b BLOB);
            INSERT INTO a VALUES(1,'one',zeroblob(3000)),(2,'two',zeroblob(3000))"), "create av full")
        assert(db.query_i64("PRAGMA auto_vacuum") == 1, "is full")
        db.close()
        assert(run_sqlite(path, "PRAGMA integrity_check; PRAGMA auto_vacuum; PRAGMA page_size; SELECT count(*) FROM a") == "ok\n1\n1024\n2", "grace-created av full")

        // Switch from FULL to NONE via VACUUM
        var db2 = Sqlite.open(path)
        assert(db2.is_valid(), db2.last_error())
        assert(db2.exec("PRAGMA auto_vacuum=NONE"), "queue none")
        assert(db2.query_i64("PRAGMA auto_vacuum") == 1, "still 1 before vacuum")
        assert(db2.exec("VACUUM"), "vacuum to none")
        assert(db2.query_i64("PRAGMA auto_vacuum") == 0, "now 0")
        db2.close()
        assert(run_sqlite(path, "PRAGMA integrity_check; PRAGMA auto_vacuum; SELECT count(*) FROM a") == "ok\n0\n2", "switched to none")
        assert(fs.remove(path), "cleanup av2")
    }
}
