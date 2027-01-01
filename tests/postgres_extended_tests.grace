use std.datetime.{DateTime}
use std.fs
use std.json.{JsonDoc}
use std.postgres
use std.postgres.{PgArray, PgConfig, PgConn, PgPool}
use std.str
use std.sys
use std.time

test "postgres extended: config options (.pgpass, options, gssencmode, keepalives, load_balance_hosts)" {
    let cfg = PgConfig.parse("postgres://alice@localhost:5432/appdb?options=-c%20work_mem%3D16MB&gssencmode=disable&keepalives=1&keepalives_idle=30&keepalives_interval=10&keepalives_count=3&load_balance_hosts=random&sslmode=disable")
    assert(cfg.is_valid(), cfg.validation_error())
    assert(cfg.host == "localhost", "localhost preserved for dual-stack resolution")
    assert(cfg.options == "-c work_mem=16MB", "options decoded")
    assert(cfg.gssencmode == "disable", "gssencmode")
    assert(cfg.keepalives == 1 && cfg.keepalives_idle == 30 && cfg.keepalives_interval == 10 && cfg.keepalives_count == 3, "keepalives")
    assert(cfg.load_balance_hosts == "random", "load_balance_hosts")

    let gss_req = PgConfig.parse("host=127.0.0.1 gssencmode=require")
    assert(!gss_req.is_valid() && gss_req.validation_error() == "pg_gssapi_unsupported", "gssencmode=require rejected")
    let bad_lb = PgConfig.parse("host=127.0.0.1 load_balance_hosts=roundrobin")
    assert(!bad_lb.is_valid() && bad_lb.validation_error() == "pg_invalid_load_balance_hosts", "invalid load_balance_hosts")
    let bad_ka = PgConfig.parse("host=127.0.0.1 keepalives=2")
    assert(!bad_ka.is_valid() && bad_ka.validation_error() == "pg_invalid_keepalives", "invalid keepalives")

    // Verify server_version_num parsing across 2-part, 3-part and beta formats.
    var mock = PgConn.connect("host=/dev/null sslmode=disable")
    mock.valid = true
    mock.closed = false
    mock.server_params.set("server_version", "17.12 (Debian 17.12-1)")
    assert(mock.server_version_num() == 170012, "17.12")
    mock.server_params.set("server_version", "9.6.24")
    assert(mock.server_version_num() == 90624, "9.6.24")
    mock.server_params.set("server_version", "18beta1")
    assert(mock.server_version_num() == 180000, "18beta1")
}

test "postgres extended: binary codecs for time, interval, network, mac, bit, geom, range, numeric, uuid, jsonb" {
    let uri = sys.env("GRACE_DB_TEST_URL")
    if str.len(uri) == 0 { return }
    var pg = PgConn.connect(uri)
    assert(pg.is_valid(), pg.last_error())
    defer { pg.close() }

    assert(pg.server_version_num() >= 140000, "live PG version num")

    let q = sql"SELECT
        TIME '13:45:09.125000' AS t,
        TIMETZ '08:15:30.5+05:30' AS tz,
        INTERVAL '2 years 3 mons 4 days 05:06:07.25' AS iv,
        INET '192.168.1.42/24' AS ip4,
        INET '10.0.0.1' AS ip4_host,
        INET '2001:db8::1/64' AS ip6,
        CIDR '10.20.0.0/16' AS net4,
        MACADDR '08:00:2b:01:02:03' AS mac6,
        MACADDR8 '08:00:2b:01:02:03:04:05' AS mac8,
        B'101101'::bit(6) AS bits,
        B'110010101'::varbit AS vbits,
        '<item id=\"1\">ok</item>'::xml AS xdoc,
        POINT '(1.5, -2.25)' AS pt,
        LSEG '[(0,0),(3,4)]' AS ls,
        BOX '(4,5),(1,2)' AS bx,
        PATH '[(0,0),(1,1),(2,0)]' AS pth,
        POLYGON '((0,0),(1,0),(0,1))' AS poly,
        LINE '{1,-1,0}' AS ln,
        CIRCLE '<(1,2),3.5>' AS cir,
        int4range(1, 10, '[)') AS r4,
        int8range(NULL, 100, '(]') AS r8,
        daterange(DATE '2025-01-01', DATE '2025-02-01', '[)') AS rd,
        numrange(1.25, 9.50, '[]') AS rn,
        int4range(5, 5, '()') AS rempty,
        '$12.34'::money AS mny"
    var st = pg.prepare(q)
    assert(st.is_valid(), pg.last_error())
    let r = st.query()
    assert(r.len() == 1 && pg.ok(), pg.last_error())
    assert(r.get_str(0, "t") == "13:45:09.125", r.get_str(0, "t"))
    assert(r.get_str(0, "tz") == "08:15:30.5+05:30", r.get_str(0, "tz"))
    assert(r.get_str(0, "iv") == "2 years 3 mons 4 days 05:06:07.25", r.get_str(0, "iv"))
    assert(r.get_str(0, "ip4") == "192.168.1.42/24", r.get_str(0, "ip4"))
    assert(r.get_str(0, "ip4_host") == "10.0.0.1", r.get_str(0, "ip4_host"))
    assert(r.get_str(0, "ip6") == "2001:db8::1/64", r.get_str(0, "ip6"))
    assert(r.get_str(0, "net4") == "10.20.0.0/16", r.get_str(0, "net4"))
    assert(r.get_str(0, "mac6") == "08:00:2b:01:02:03", r.get_str(0, "mac6"))
    assert(r.get_str(0, "mac8") == "08:00:2b:01:02:03:04:05", r.get_str(0, "mac8"))
    assert(r.get_str(0, "bits") == "101101", r.get_str(0, "bits"))
    assert(r.get_str(0, "vbits") == "110010101", r.get_str(0, "vbits"))
    assert(r.get_str(0, "xdoc") == "<item id=\"1\">ok</item>", r.get_str(0, "xdoc"))
    assert(r.get_str(0, "pt") == "(1.5,-2.25)", r.get_str(0, "pt"))
    assert(r.get_str(0, "ls") == "[(0,0),(3,4)]", r.get_str(0, "ls"))
    assert(r.get_str(0, "bx") == "(4,5),(1,2)", r.get_str(0, "bx"))
    assert(r.get_str(0, "pth") == "[(0,0),(1,1),(2,0)]", r.get_str(0, "pth"))
    assert(r.get_str(0, "poly") == "((0,0),(1,0),(0,1))", r.get_str(0, "poly"))
    assert(r.get_str(0, "ln") == "{1,-1,0}", r.get_str(0, "ln"))
    assert(r.get_str(0, "cir") == "<(1,2),3.5>", r.get_str(0, "cir"))
    assert(r.get_str(0, "r4") == "[1,10)", r.get_str(0, "r4"))
    assert(r.get_str(0, "r8") == "(,101)", r.get_str(0, "r8"))
    assert(r.get_str(0, "rd") == "[2025-01-01,2025-02-01)", r.get_str(0, "rd"))
    assert(r.get_str(0, "rn") == "[1.25,9.50]", r.get_str(0, "rn"))
    assert(r.get_str(0, "rempty") == "empty", r.get_str(0, "rempty"))
    assert(str.contains(r.get_str(0, "mny"), "12.34"), r.get_str(0, "mny"))
    assert(st.to_json() == r.to_json(), "direct and materialized JSON match on extended types")

    // Binary parameter binding for UUID, JSONB, NUMERIC (including edge cases!)
    var bp = pg.prepare(sql"SELECT $1::uuid, $2::jsonb, $3::numeric, $4::numeric, $5::numeric, $6::numeric, $7::uuid, $8::jsonb")
    assert(bp.is_valid(), pg.last_error())
    let br = bp.arg_uuid("550e8400-e29b-41d4-a716-446655440000")
               .arg_jsonb("{\"k\":[1,true,\"雪\"]}")
               .arg_numeric("12345678901234567890.001200")
               .arg_numeric("-0.0000100")
               .arg_numeric("NaN")
               .arg_numeric("-Infinity")
               .arg_str("6ba7b810-9dad-11d1-80b4-00c04fd430c8")
               .arg_str("{\"auto\":42}")
               .all()
    assert(br.len() == 1 && pg.ok(), pg.last_error())
    assert(br.str(0, 0) == "550e8400-e29b-41d4-a716-446655440000", "binary uuid")
    assert(br.str(0, 2) == "12345678901234567890.001200", br.str(0, 2))
    assert(br.str(0, 3) == "-0.0000100", br.str(0, 3))
    assert(br.str(0, 4) == "NaN" && br.str(0, 5) == "-Infinity", "special numerics")
    assert(br.str(0, 6) == "6ba7b810-9dad-11d1-80b4-00c04fd430c8", "auto-binary uuid via bind_str")
    let bj = JsonDoc.parse(br.to_json())
    assert(bj.is_valid() && bj.get_path_i64("0.jsonb.k.0") == 1, br.to_json())
    assert(!bp.reset().arg_uuid("not-a-uuid").run(), "invalid uuid rejected locally")
    assert(!bp.reset().bind_numeric(3, "12.3.4").run(), "invalid numeric rejected locally")
}

test "postgres extended: binary typed arrays, ISO-8601 JSON dates, binary COPY types" {
    let uri = sys.env("GRACE_DB_TEST_URL")
    if str.len(uri) == 0 { return }
    var pg = PgConn.connect(uri)
    assert(pg.is_valid(), pg.last_error())
    defer { pg.close() }

    // Typed array binds: bool[], bytea[], uuid[], and PgArray typed pushers
    var aq = pg.prepare(sql"SELECT $1::bool[], $2::bytea[], $3::uuid[], $4::numeric[], $5::jsonb[]")
    assert(aq.is_valid(), pg.last_error())
    var bv = Vec[bool].new()
    bv.push(true); bv.push(false); bv.push(true)
    var byv = Vec[Bytes].new()
    var b1 = Bytes.zeroed(2); b1[0] = 0xCA; b1[1] = 0xFE
    byv.push(b1.slice_copy(0, 2)); byv.push(Bytes.from_str("hi"))
    var uv = StrVec.new()
    uv.push("550e8400-e29b-41d4-a716-446655440000")
    uv.push("6ba7b810-9dad-11d1-80b4-00c04fd430c8")
    var na = PgArray.new(postgres.OID_NUMERIC)
    assert(na.push_str("10.50") && na.push_null() && na.push_str("-0.0025"))
    var ja = PgArray.new(postgres.OID_JSONB)
    assert(ja.push_str("{\"x\":1}") && ja.push_null())
    let ar = aq.arg_bool_array(bv).arg_bytes_array(byv).arg_uuid_array(uv).arg_array(na).arg_array(ja).all()
    assert(ar.len() == 1 && pg.ok(), pg.last_error())
    assert(ar.array(0, 0).len() == 3 && ar.array(0, 0).bool(0) && !ar.array(0, 0).bool(1), "bool[]")
    assert(ar.array(0, 1).bytes(0)[0] == 0xCA && ar.array(0, 1).bytes(1).to_str() == "hi", "bytea[]")
    assert(ar.array(0, 2).str(1) == "6ba7b810-9dad-11d1-80b4-00c04fd430c8", "uuid[]")
    assert(ar.array(0, 3).str(0) == "10.50" && ar.array(0, 3).is_null(1) && ar.array(0, 3).str(2) == "-0.0025", "numeric[]")
    assert(ar.array(0, 4).str(0) == "{\"x\": 1}" && ar.array(0, 4).is_null(1), "jsonb[]")

    // PgArray typed pushers
    var pb = PgArray.new(postgres.OID_BYTEA)
    assert(pb.push_bytes(b1) && pb.push_null())
    var bq = pg.prepare(sql"SELECT $1::bytea[]")
    let pbr = bq.arg_array(pb).all().array(0, 0)
    assert(pbr.bytes(0)[1] == 0xFE && pbr.is_null(1), "PgArray.push_bytes binary round-trip")

    // ISO-8601 DATE/TIMESTAMP/TIMESTAMPTZ in to_json() & str()
    var dq = pg.prepare(sql"SELECT DATE '2025-03-01' AS d, TIMESTAMP '1999-12-31 23:59:59.125' AS ts, TIMESTAMPTZ '2025-03-01 00:00:00+00' AS tz, DATE 'infinity' AS inf")
    let dr = dq.all()
    let dj1 = dr.to_json()
    let dj2 = dq.to_json()
    assert(dj1 == dj2, "date JSON matches between PgRows and PgStmt")
    assert(dj1 == "[{\"d\":\"2025-03-01\",\"ts\":\"1999-12-31T23:59:59.125\",\"tz\":\"2025-03-01T00:00:00Z\",\"inf\":\"infinity\"}]", dj1)
    assert(dr.str(0, 0) == "2025-03-01" && dr.str(0, 1) == "1999-12-31T23:59:59.125" && dr.str(0, 2) == "2025-03-01T00:00:00Z", "rows.str ISO dates")

    // Extended PgBinaryCopy & PgBinaryReader
    assert(pg.exec(sql"CREATE TEMP TABLE ext_copy (d date, ts timestamp, tz timestamptz, u uuid, j jsonb, n numeric, ia int[], fa float8[], sa text[], o oid)"), pg.last_error())
    var cw = pg.copy_binary("COPY ext_copy FROM STDIN (FORMAT binary)")
    assert(cw.is_valid(), pg.last_error())
    let dt = DateTime.parse_iso8601("2025-06-15T12:30:45.250000Z")
    var iv = Vec[i64].new(); iv.push(10); iv.push(-20)
    var fv = Vec[f64].new(); fv.push(1.5); fv.push(-3.25)
    var sv = StrVec.new(); sv.push("alpha"); sv.push("雪")
    let _ = cw.row().date(dt).timestamp(dt).timestamptz(dt)
              .uuid("550e8400-e29b-41d4-a716-446655440000")
              .jsonb("{\"ok\":true}")
              .numeric("9876543210.0500")
              .i64_array(postgres.OID_INT4, iv)
              .f64_array(postgres.OID_FLOAT8, fv)
              .str_array(postgres.OID_TEXT, sv)
              .i32(-2147483648) // unsigned OID 2147483648!
    assert(cw.finish() == 1, pg.last_error())

    var cr = pg.copy_binary_out("COPY ext_copy TO STDOUT (FORMAT binary)")
    assert(cr.is_valid() && cr.next(), pg.last_error())
    assert(cr.date(0).year == 2025 && cr.date(0).month == 6 && cr.date(0).day == 15, "reader.date")
    assert(cr.timestamp(1).hour == 12 && cr.timestamp(1).nanos == 250000000, "reader.timestamp")
    assert(cr.timestamptz(2).minute == 30, "reader.timestamptz")
    assert(cr.uuid(3) == "550e8400-e29b-41d4-a716-446655440000", "reader.uuid")
    assert(cr.jsonb(4) == "{\"ok\": true}", cr.jsonb(4))
    assert(cr.numeric(5) == "9876543210.0500", cr.numeric(5))
    let ria = cr.array(6)
    assert(ria.is_valid() && ria.len() == 2 && ria.i64(0) == 10 && ria.i64(1) == -20, "reader.array int[]")
    let rsa = cr.array(8)
    assert(rsa.is_valid() && rsa.str(1) == "雪", "reader.array text[]")
    assert(cr.u32(9) == 2147483648, "reader.u32 unsigned OID")
    assert(!cr.next() && cr.finish() == 1, pg.last_error())
}

test "postgres extended: notices, rich error fields, query_into, pipeline.reset, options, .pgpass, pool lifecycle" {
    let uri = sys.env("GRACE_DB_TEST_URL")
    if str.len(uri) == 0 { return }
    var pg = PgConn.connect(uri)
    assert(pg.is_valid(), pg.last_error())

    // 1. NoticeResponse capture
    pg.clear_notices()
    assert(pg.exec("DO \$\$ BEGIN RAISE NOTICE 'hello from notice %', 42 USING DETAIL = 'det1', HINT = 'hnt1'; END \$\$;"), pg.last_error())
    assert(pg.has_pending_notice(), "notice captured")
    let nt = pg.pop_notice()
    assert(nt.is_valid() && nt.severity() == "NOTICE" && nt.message() == "hello from notice 42", nt.message())
    assert(nt.detail() == "det1" && nt.hint() == "hnt1", "notice detail & hint")
    assert(!pg.has_pending_notice(), "notice queue drained")

    // 2. Rich ErrorResponse fields (severity, position, schema, table, column)
    assert(!pg.exec("SELECT 1 + nonexistent_col"), "undefined column error expected")
    assert(pg.error_severity() == "ERROR" && pg.error_position() > 0, "error severity and position")
    assert(pg.exec(sql"CREATE TEMP TABLE err_tbl (x int NOT NULL)"), pg.last_error())
    assert(!pg.exec(sql"INSERT INTO pg_temp.err_tbl (x) VALUES (NULL)"), "not-null violation")
    assert(pg.sqlstate() == "23502" && pg.error_table() == "err_tbl" && pg.error_column() == "x", "error table & column")

    // 3. Zero-alloc query_into, query_f64, query_str, query_bool & PgPipeline.reset()
    var q = pg.prepare(sql"SELECT $1::int, $2::text")
    var buf_rows = q.reset().arg_i64(1).arg_str("first").all()
    assert(buf_rows.len() == 1 && buf_rows.i64(0, 0) == 1 && buf_rows.str(0, 1) == "first", "initial rows")
    assert(q.reset().arg_i64(2).arg_str("second").query_into(mut buf_rows), pg.last_error())
    assert(buf_rows.len() == 1 && buf_rows.i64(0, 0) == 2 && buf_rows.str(0, 1) == "second", "query_into reuse")
    assert(pg.query_f64("SELECT 3.25::float8") == 3.25, "query_f64")
    assert(pg.query_str("SELECT 'hello_str'::text") == "hello_str", "query_str")
    assert(pg.query_bool("SELECT true"), "query_bool")

    var q1 = pg.prepare(sql"SELECT $1::int * 10")
    var pipe = pg.pipeline()
    let _ = pipe.push_stmt(q1.reset().arg_i64(3))
    let v1 = pipe.query_all_i64()
    assert(v1.len() == 1 && v1[0] == 30, "pipeline batch 1")
    assert(pipe.reset(), "pipeline reset")
    let _ = pipe.push_stmt(q1.reset().arg_i64(7))
    let v2 = pipe.query_all_i64()
    assert(v2.len() == 1 && v2[0] == 70, "pipeline batch 2 after reset")

    // 4. Startup `options` & `.pgpass` authentication
    var parsed = PgConfig.parse(uri)
    var opt_cfg = PgConfig.parse(uri).with_options("-c work_mem=16MB")
    var opt_conn = PgConn.connect_config(opt_cfg)
    assert(opt_conn.is_valid(), opt_conn.last_error())
    assert(opt_conn.query_str("SHOW work_mem") == "16MB", "PGOPTIONS applied")
    opt_conn.close()

    let pgpass_path = "/tmp/grace_test_pgpass_" + str.from_i64(pg.backend_pid())
    let pgpass_line = parsed.host + ":" + str.from_i64(parsed.port) + ":" + parsed.database + ":" + parsed.user + ":" + parsed.password + "\n"
    assert(fs.write_text(pgpass_path, pgpass_line), "write pgpass")
    var ch_argv = StrVec.new()
    ch_argv.push("chmod"); ch_argv.push("600"); ch_argv.push(pgpass_path)
    assert(sys.exec_argv(ch_argv) == 0, "chmod 0600")
    var pass_cfg = PgConfig.parse(uri)
    pass_cfg.password = ""
    pass_cfg.passfile = pgpass_path
    var pass_conn = PgConn.connect_config(pass_cfg)
    assert(pass_conn.is_valid() && pass_conn.ping(), pass_conn.last_error())
    pass_conn.close()
    // World-readable .pgpass must be ignored on Unix!
    var ch_bad = StrVec.new()
    ch_bad.push("chmod"); ch_bad.push("644"); ch_bad.push(pgpass_path)
    assert(sys.exec_argv(ch_bad) == 0, "chmod 0644")
    var bad_pass_conn = PgConn.connect_config(pass_cfg)
    assert(!bad_pass_conn.is_valid(), "unsafe 0644 pgpass must be ignored")
    let _ = fs.remove(pgpass_path)

    // 5. PgPool: reset_on_release, dead-peer detection, max_idle_ms, close_all
    var pool = PgPool.connect(uri, 2).with_reset_on_release(true)
    var c1 = pool.acquire()
    assert(c1.is_valid(), c1.last_error())
    let pid1 = c1.backend_pid()
    assert(c1.exec("CREATE TEMP TABLE pool_leak (x int)"), c1.last_error())
    assert(c1.listen("pool_ch") && c1.notify("pool_ch", "stale"), c1.last_error())
    pool.release(mut c1)
    var c2 = pool.acquire()
    assert(c2.is_valid() && c2.backend_pid() == pid1, "reused clean session")
    assert(!c2.has_pending_notify(), "reset_on_release cleared stale NOTIFY")
    assert(!c2.exec("SELECT * FROM pg_temp.pool_leak"), "reset_on_release dropped temp table")
    let pid2 = c2.backend_pid()
    pool.release(mut c2)
    // Kill idle backend from admin connection; pool must detect dead socket & reconnect!
    assert(pg.exec("SELECT pg_terminate_backend(" + str.from_i64(pid2) + ")"), pg.last_error())
    time.sleep_ms(30)
    var c3 = pool.acquire()
    assert(c3.is_valid() && c3.backend_pid() != pid2 && c3.ping(), "pool evicted dead peer & dialed fresh")
    pool.release(mut c3)
    pool.close_all()
    assert(!pool.is_valid(), "closed pool invalid")
    let after_close = pool.acquire()
    assert(!after_close.is_valid() && str.contains(after_close.last_error(), "pg_pool_closed"), after_close.last_error())

    // Idle eviction via max_idle_ms
    var ipool = PgPool.connect(uri, 1).with_max_idle_ms(20)
    var ic1 = ipool.acquire()
    let ipid = ic1.backend_pid()
    ipool.release(mut ic1)
    time.sleep_ms(35)
    var ic2 = ipool.acquire()
    assert(ic2.is_valid() && ic2.backend_pid() != ipid && ic2.ping(), "evicted idle-expired connection")
    ipool.release(mut ic2)
    ipool.close_all()

    pg.close()
    println("  verified extended PostgreSQL completeness")
}
