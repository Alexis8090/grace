// UTF-8 at the `Bytes` -> `str` boundary and in JSON: nothing in std may turn
// invalid bytes into JSON text, or accept JSON text that holds them.
use std.prelude.{Option}
use std.bytes
use std.str
use std.json
use std.json.{JsonBuilder}
use std.json_pure
use std.log
use std.sqlite
use std.toml
use std.yaml

fn raw(a: i64, b: i64, c: i64, d: i64) -> Bytes {
    var out = Bytes.new()
    if a >= 0 { out.push(a) }
    if b >= 0 { out.push(b) }
    if c >= 0 { out.push(c) }
    if d >= 0 { out.push(d) }
    out
}

fn text_or(b: Bytes, fallback: str) -> str {
    match bytes.to_str_checked(b) {
        Option.Some(s) => str.concat(s, ""),
        Option.None => str.concat(fallback, ""),
    }
}

fn kv(v: str) -> str {
    var jb = JsonBuilder.new()
    jb.begin_obj()
    jb.kv_str("k", v)
    jb.end_obj()
    jb.finish()
}

test "bytes.to_str_checked accepts exactly valid UTF-8 without NUL" {
    assert(str.eq(text_or(Bytes.from_str("h\u{E9}llo \u{1F600}"), "bad"), "h\u{E9}llo \u{1F600}"))
    assert(str.eq(text_or(Bytes.new(), "bad"), ""))
    assert(str.eq(text_or(raw(97, 0xB7, 98, -1), "bad"), "bad"))      // Latin-1
    assert(str.eq(text_or(raw(0xE2, 0x80, -1, -1), "bad"), "bad"))    // cut off
    assert(str.eq(text_or(raw(0xC0, 0xAF, -1, -1), "bad"), "bad"))    // overlong
    assert(str.eq(text_or(raw(0xED, 0xA0, 0x80, -1), "bad"), "bad"))  // surrogate
    assert(str.eq(text_or(raw(0xF4, 0x90, 0x80, 0x80), "bad"), "bad")) // > U+10FFFF
    assert(str.eq(text_or(raw(97, 0, 98, -1), "bad"), "bad"))         // NUL ends a str
}

test "Bytes.to_str_lossy replaces each bad byte and NUL" {
    assert(str.eq(Bytes.from_str("h\u{E9}llo").to_str_lossy(), "h\u{E9}llo"))
    assert(str.eq(Bytes.new().to_str_lossy(), ""))
    assert(str.eq(raw(97, 0xB7, 98, -1).to_str_lossy(), "a\u{FFFD}b"))
    assert(str.eq(raw(97, 0xE2, 0x80, -1).to_str_lossy(), "a\u{FFFD}\u{FFFD}"))
    assert(str.eq(raw(97, 0, 98, -1).to_str_lossy(), "a\u{FFFD}b"))
    // UTF-16 text is valid UTF-8 with a NUL in every other byte
    var wide = Bytes.new()
    for _ in 0..50 { wide.push(65); wide.push(0) }
    wide.push(0xFF)
    assert(str.eq(wide.to_str_lossy(), str.concat(str.repeat("A\u{FFFD}", 50), "\u{FFFD}")))
    // a length past the cached-strlen threshold, and one bad byte at every position
    var at: i64 = 0
    while at < 70 {
        var b = Bytes.from_str(str.repeat("x", 70))
        b[at] = 0xFF
        let s = b.to_str_lossy()
        assert(str.len(s) == 72 && str.is_valid_utf8(s) && str.find(s, "\u{FFFD}") == at)
        at += 1
    }
}

test "JsonBuilder writes valid UTF-8 whatever the string holds" {
    assert(str.eq(kv(raw(97, 0xB7, 98, -1).to_str()), "{\"k\":\"a\u{FFFD}b\"}"))
    assert(str.eq(kv("\u{E9}\"\n"), "{\"k\":\"\u{E9}\\\"\\n\"}"))
    var n: i64 = 1
    while n < 80 {
        var b = Bytes.from_str(str.repeat("y", n))
        b[n - 1] = 0xB7
        let bad = b.to_str()
        var jb = JsonBuilder.new()
        jb.begin_obj()
        jb.key(bad)
        jb.begin_arr()
        jb.push_str(bad)
        jb.push_str(str.concat("\"", bad))
        jb.end_arr()
        jb.end_obj()
        let out = jb.finish()
        assert(str.is_valid_utf8(out) && json.validate(out))
        let doc = json.parse(out)
        assert(str.eq(doc.node_str(1), str.concat(str.repeat("y", n - 1), "\u{FFFD}")))
        n += 1
    }
}

test "json.parse and json.validate reject text that is not UTF-8" {
    let bad_s = raw(97, 0xB7, 98, -1).to_str()
    let small = "{\"k\":\"" + bad_s + "\"}"
    assert(!json.validate(small))
    assert(!json.parse(small).is_valid())
    let d = json_pure.parse(small)
    assert(!d.is_valid() && d.error_offset() == 7)
    assert(str.eq(d.error_msg(), "JSON text is not valid UTF-8"))
    // documents of 64 KiB and up take the lazy validating scanner
    let pad = str.repeat("z", 70000)
    let big = "{\"p\":\"" + pad + "\",\"k\":\"" + bad_s + "\"}"
    assert(!json.validate(big))
    assert(!json.parse(big).is_valid())
    let good = "{\"p\":\"" + pad + "\",\"k\":\"\u{1F600}\"}"
    assert(json.validate(good))
    assert(str.eq(json.parse(good).get_str("k"), "\u{1F600}"))
}

test "JSON log lines and database rows stay valid UTF-8" {
    var b = Bytes.from_str("caf")
    b.push(0xE9)
    var lg = log.Logger.new()
    lg.set_json(true)
    let line = lg.info(b.to_str()).format()
    assert(str.is_valid_utf8(line) && str.contains(line, "caf\u{FFFD}"))

    var db = sqlite.open(":memory:")
    assert(db.exec("CREATE TABLE t(a TEXT)"))
    assert(db.exec("INSERT INTO t VALUES (CAST(x'636166E9' AS TEXT)), (CAST(x'6162636465666768696AB7' AS TEXT))"))
    let rows = db.query_json("SELECT a FROM t ORDER BY rowid")
    assert(str.is_valid_utf8(rows) && json.validate(rows))
    assert(str.contains(rows, "caf\u{FFFD}") && str.contains(rows, "abcdefghij\u{FFFD}"))
}

test "TOML and YAML convert to valid UTF-8 JSON" {
    let bad = raw(97, 0xB7, 98, -1).to_str()
    let t = toml.parse("k = \"" + bad + "\"\n").to_json()
    assert(str.is_valid_utf8(t) && json.validate(t) && str.contains(t, "a\u{FFFD}b"))
    let y = yaml.parse("k: " + bad + "\n").to_json()
    assert(str.is_valid_utf8(y) && json.validate(y) && str.contains(y, "a\u{FFFD}b"))
}
