//! PostgreSQL client using the version 3 wire protocol over std.net and std.tls.
//!
//! The client supports prepared statements, binary parameters and result
//! decoding (scalars, NUMERIC, UUID, JSONB, temporal, network, geometric,
//! ranges, multiranges and multidimensional binary arrays), streaming cursors,
//! pipelining, typed binary COPY IN/OUT, LISTEN/NOTIFY, server notices, TLS 1.3
//! with optional mTLS client certificates and SCRAM-SHA-256-PLUS channel
//! binding, dual-stack IPv4/IPv6 DNS, TCP keepalives, `.pgpass` lookup and
//! connection pooling with idle/lifetime eviction and optional session reset.
//! Configure connections using a URL or keyword/value parameters. Check
//! is_valid() and last_error() before using a connection, then close it
//! after use. For authenticated TLS select sslmode=verify-full.

use std.str
use std.rt_fs_sys_time.{fs_read_regular_text}
use std.rt_str.{rt_strvec_append_u32_be}
use std.json
use std.rt_json_write.{json_push_escaped, json_keys, json_push_key}
use std.math
use std.bits
use std.hint
use std.enc
use std.crypto
use std.sys
use std.time
use std.datetime.{DateTime}
use std.sync.{RawMutex}
use std.net
use std.net.{TcpStream}
use std.tls
use std.tls.{TlsConfig, TlsStream}
use std.collections.{StrMap, Dict, HashSet}

// ===========================================================================
// 1. Public Constants: Value Tags, PostgreSQL OIDs & SSL Modes
// ===========================================================================

/// PostgreSQL decoded value tags (matching `std.sqlite` conventions).
pub const PG_NULL: i64  = 0
pub const PG_INT: i64   = 1
pub const PG_FLOAT: i64 = 2
pub const PG_BOOL: i64  = 3
pub const PG_TEXT: i64  = 4
pub const PG_BYTES: i64 = 5

/// Standard PostgreSQL built-in scalar type OIDs.
pub const OID_BOOL: i64             = 16
pub const OID_BYTEA: i64            = 17
pub const OID_CHAR: i64             = 18
pub const OID_NAME: i64             = 19
pub const OID_INT8: i64             = 20
pub const OID_INT2: i64             = 21
pub const OID_INT4: i64             = 23
pub const OID_TEXT: i64             = 25
pub const OID_OID: i64              = 26
pub const OID_JSON: i64             = 114
pub const OID_XML: i64              = 142
pub const OID_POINT: i64            = 600
pub const OID_LSEG: i64             = 601
pub const OID_PATH: i64             = 602
pub const OID_BOX: i64              = 603
pub const OID_POLYGON: i64          = 604
pub const OID_LINE: i64             = 628
pub const OID_CIDR: i64             = 650
pub const OID_FLOAT4: i64           = 700
pub const OID_FLOAT8: i64           = 701
pub const OID_CIRCLE: i64           = 718
pub const OID_MACADDR8: i64         = 774
pub const OID_MONEY: i64            = 790
pub const OID_MACADDR: i64          = 829
pub const OID_INET: i64             = 869
pub const OID_BPCHAR: i64           = 1042
pub const OID_VARCHAR: i64          = 1043
pub const OID_DATE: i64             = 1082
pub const OID_TIME: i64             = 1083
pub const OID_TIMESTAMP: i64        = 1114
pub const OID_TIMESTAMPTZ: i64      = 1184
pub const OID_INTERVAL: i64         = 1186
pub const OID_TIMETZ: i64           = 1266
pub const OID_BIT: i64              = 1560
pub const OID_VARBIT: i64           = 1562
pub const OID_NUMERIC: i64          = 1700
pub const OID_UUID: i64             = 2950
pub const OID_JSONB: i64            = 3802
pub const OID_INT4RANGE: i64        = 3904
pub const OID_NUMRANGE: i64         = 3906
pub const OID_TSRANGE: i64          = 3908
pub const OID_TSTZRANGE: i64        = 3910
pub const OID_DATERANGE: i64        = 3912
pub const OID_INT8RANGE: i64        = 3926
pub const OID_INT4MULTIRANGE: i64   = 4451
pub const OID_NUMMULTIRANGE: i64    = 4532
pub const OID_TSMULTIRANGE: i64     = 4533
pub const OID_TSTZMULTIRANGE: i64   = 4534
pub const OID_DATEMULTIRANGE: i64   = 4535
pub const OID_INT8MULTIRANGE: i64   = 4536

/// Standard PostgreSQL built-in array type OIDs.
pub const OID_XML_ARRAY: i64         = 143
pub const OID_JSON_ARRAY: i64        = 199
pub const OID_LINE_ARRAY: i64        = 629
pub const OID_CIDR_ARRAY: i64        = 651
pub const OID_CIRCLE_ARRAY: i64      = 719
pub const OID_MACADDR8_ARRAY: i64    = 775
pub const OID_MONEY_ARRAY: i64       = 791
pub const OID_BOOL_ARRAY: i64        = 1000
pub const OID_BYTEA_ARRAY: i64       = 1001
pub const OID_CHAR_ARRAY: i64        = 1002
pub const OID_NAME_ARRAY: i64        = 1003
pub const OID_INT2_ARRAY: i64        = 1005
pub const OID_INT4_ARRAY: i64        = 1007
pub const OID_TEXT_ARRAY: i64        = 1009
pub const OID_BPCHAR_ARRAY: i64      = 1014
pub const OID_VARCHAR_ARRAY: i64     = 1015
pub const OID_INT8_ARRAY: i64        = 1016
pub const OID_POINT_ARRAY: i64       = 1017
pub const OID_LSEG_ARRAY: i64        = 1018
pub const OID_PATH_ARRAY: i64        = 1019
pub const OID_BOX_ARRAY: i64         = 1020
pub const OID_FLOAT4_ARRAY: i64      = 1021
pub const OID_FLOAT8_ARRAY: i64      = 1022
pub const OID_POLYGON_ARRAY: i64     = 1027
pub const OID_OID_ARRAY: i64         = 1028
pub const OID_MACADDR_ARRAY: i64     = 1040
pub const OID_INET_ARRAY: i64        = 1041
pub const OID_TIMESTAMP_ARRAY: i64   = 1115
pub const OID_DATE_ARRAY: i64        = 1182
pub const OID_TIME_ARRAY: i64        = 1183
pub const OID_TIMESTAMPTZ_ARRAY: i64 = 1185
pub const OID_INTERVAL_ARRAY: i64    = 1187
pub const OID_NUMERIC_ARRAY: i64     = 1231
pub const OID_TIMETZ_ARRAY: i64      = 1270
pub const OID_BIT_ARRAY: i64         = 1561
pub const OID_VARBIT_ARRAY: i64      = 1563
pub const OID_UUID_ARRAY: i64        = 2951
pub const OID_JSONB_ARRAY: i64       = 3807
pub const OID_INT4RANGE_ARRAY: i64   = 3905
pub const OID_NUMRANGE_ARRAY: i64    = 3907
pub const OID_TSRANGE_ARRAY: i64     = 3909
pub const OID_TSTZRANGE_ARRAY: i64   = 3911
pub const OID_DATERANGE_ARRAY: i64   = 3913
pub const OID_INT8RANGE_ARRAY: i64   = 3927

/// SSL connection modes (`sslmode=...`).
pub const SSL_DISABLE: i64     = 0
pub const SSL_PREFER: i64      = 1
pub const SSL_REQUIRE: i64     = 2
pub const SSL_VERIFY_CA: i64   = 3
pub const SSL_VERIFY_FULL: i64 = 4

// Compact per-column binary decoder tags (ordered with hottest column types first!)
const DEC_TEXT_RAW: i64   = 0
const DEC_INT4: i64       = 1
const DEC_FLOAT8: i64     = 2
const DEC_BOOL: i64       = 3
const DEC_INT8: i64       = 4
const DEC_INT2: i64       = 5
const DEC_FLOAT4: i64     = 6
const DEC_OID: i64        = 7
const DEC_BYTEA: i64      = 8
const DEC_UUID: i64       = 9
const DEC_JSONB: i64      = 10
const DEC_NUMERIC: i64    = 11
const DEC_TIME: i64       = 12
const DEC_TIMETZ: i64     = 13
const DEC_INTERVAL: i64   = 14
const DEC_INET: i64       = 15
const DEC_MACADDR: i64    = 16
const DEC_MACADDR8: i64   = 17
const DEC_BIT: i64        = 18
const DEC_GEOM: i64       = 19
const DEC_RANGE: i64      = 20
const DEC_BIN_ARRAY: i64  = 21
const DEC_TEXT_PARSE: i64 = 22

// Lengths are non-negative signed 32-bit wire values. The remaining
// 33 bits address bytes in the owned parameter or result arena.
const PG_SLAB_LEN_BITS: i64 = 31
const PG_SLAB_LEN_MASK: i64 = 0x7FFFFFFF

@inline
fn pg_pack_ref(off: i64, len: i64) -> i64 {
    assert(off >= 0 && off <= 0x1FFFFFFFF && len >= 0 && len <= PG_SLAB_LEN_MASK, "PostgreSQL value exceeds arena limits")
    (off << PG_SLAB_LEN_BITS) | len
}

@inline
fn pg_ref_off(v: i64) -> i64 { bits.lshr(v, PG_SLAB_LEN_BITS) }

@inline
fn pg_ref_len(v: i64) -> i64 { v & PG_SLAB_LEN_MASK }

fn pg_range_element(oid: i64) -> i64 {
    if oid == OID_INT4RANGE { return OID_INT4 }
    if oid == OID_INT8RANGE { return OID_INT8 }
    if oid == OID_NUMRANGE { return OID_NUMERIC }
    if oid == OID_TSRANGE { return OID_TIMESTAMP }
    if oid == OID_TSTZRANGE { return OID_TIMESTAMPTZ }
    if oid == OID_DATERANGE { return OID_DATE }
    0
}

fn pg_oid_dec_tag(oid: i64, fmt: i64) -> i64 {
    if fmt == 0 { return DEC_TEXT_PARSE }
    if oid == OID_INT4 || oid == OID_DATE { return DEC_INT4 }
    if oid == OID_TEXT || oid == OID_VARCHAR || oid == OID_BPCHAR || oid == OID_NAME ||
       oid == OID_JSON || oid == OID_XML || oid == OID_CHAR { return DEC_TEXT_RAW }
    if oid == OID_FLOAT8 { return DEC_FLOAT8 }
    if oid == OID_BOOL { return DEC_BOOL }
    if oid == OID_INT8 || oid == OID_TIMESTAMP || oid == OID_TIMESTAMPTZ { return DEC_INT8 }
    if oid == OID_INT2 { return DEC_INT2 }
    if oid == OID_FLOAT4 { return DEC_FLOAT4 }
    if oid == OID_OID { return DEC_OID }
    if oid == OID_BYTEA { return DEC_BYTEA }
    if oid == OID_UUID { return DEC_UUID }
    if oid == OID_JSONB { return DEC_JSONB }
    if oid == OID_NUMERIC { return DEC_NUMERIC }
    if oid == OID_TIME { return DEC_TIME }
    if oid == OID_TIMETZ { return DEC_TIMETZ }
    if oid == OID_INTERVAL { return DEC_INTERVAL }
    if oid == OID_INET || oid == OID_CIDR { return DEC_INET }
    if oid == OID_MACADDR { return DEC_MACADDR }
    if oid == OID_MACADDR8 { return DEC_MACADDR8 }
    if oid == OID_BIT || oid == OID_VARBIT { return DEC_BIT }
    if oid == OID_POINT || oid == OID_LSEG || oid == OID_PATH || oid == OID_BOX ||
       oid == OID_POLYGON || oid == OID_LINE || oid == OID_CIRCLE { return DEC_GEOM }
    if pg_range_element(oid) != 0 { return DEC_RANGE }
    if pg_array_element(oid) != 0 { return DEC_BIN_ARRAY }
    DEC_TEXT_RAW
}

@inline
fn pg_oid_binary_fmt(oid: i64) -> i64 {
    if oid == OID_BOOL || oid == OID_BYTEA || oid == OID_INT8 || oid == OID_INT2 ||
       oid == OID_INT4 || oid == OID_OID || oid == OID_FLOAT4 || oid == OID_FLOAT8 ||
       oid == OID_TEXT || oid == OID_VARCHAR || oid == OID_BPCHAR || oid == OID_NAME ||
       oid == OID_CHAR || oid == OID_XML || oid == OID_JSON || oid == OID_JSONB ||
       oid == OID_UUID || oid == OID_DATE || oid == OID_TIME || oid == OID_TIMETZ ||
       oid == OID_TIMESTAMP || oid == OID_TIMESTAMPTZ || oid == OID_INTERVAL ||
       oid == OID_NUMERIC || oid == OID_INET || oid == OID_CIDR ||
       oid == OID_MACADDR || oid == OID_MACADDR8 || oid == OID_BIT || oid == OID_VARBIT ||
       oid == OID_POINT || oid == OID_LSEG || oid == OID_PATH || oid == OID_BOX ||
       oid == OID_POLYGON || oid == OID_LINE || oid == OID_CIRCLE ||
       pg_range_element(oid) != 0
    {
        return 1
    }
    let elem = pg_array_element(oid)
    if elem != 0 && elem != OID_MONEY { return 1 }
    0
}

@inline
fn pg_dec_is_fixed(dec: i64) -> bool {
    dec >= DEC_INT4 && dec <= DEC_OID
}

// ===========================================================================
// 2. Wire Formatting, Fast Unchecked Primitives & Binary Type Codecs
// ===========================================================================

@inline
fn pg_raw_u16_be(base: i64, off: i64) -> i64 {
    (__mem.load_u8(base, off) << 8) | __mem.load_u8(base, off + 1)
}

@inline
fn pg_raw_u32_be(base: i64, off: i64) -> i64 {
    __cpu.bswap32(__mem.load_u32(base, off)) & 0xFFFFFFFF
}

@inline
fn pg_raw_i32_be(base: i64, off: i64) -> i64 {
    let v = __cpu.bswap32(__mem.load_u32(base, off)) & 0xFFFFFFFF
    if v >= 0x80000000 { v - 0x100000000 } else { v }
}

@inline
fn pg_raw_u64_be(base: i64, off: i64) -> i64 {
    __cpu.bswap64(__mem.load_i64(base, off))
}

@inline
fn pg_wire_push_len_u32_be(mut b: Bytes, v: i64) {
    let bp = __mem.ptr_of(b)
    let len = __mem.load_i64(bp, 8)
    if hint.unlikely(__mem.load_i64(bp, 16) - len < 8) { b.reserve(8) }
    let data = __mem.load_i64(bp, 0)
    __mem.store_u32(data, len, 0x04000000)
    __mem.store_u32(data, len + 4, __cpu.bswap32(v & 0xFFFFFFFF))
    __mem.store_i64(bp, 8, len + 8)
}

@inline
fn pg_wire_push_len_u64_be(mut b: Bytes, v: i64) {
    let bp = __mem.ptr_of(b)
    let len = __mem.load_i64(bp, 8)
    if hint.unlikely(__mem.load_i64(bp, 16) - len < 12) { b.reserve(12) }
    let data = __mem.load_i64(bp, 0)
    __mem.store_u32(data, len, 0x08000000)
    __mem.store_i64(data, len + 4, __cpu.bswap64(v))
    __mem.store_i64(bp, 8, len + 12)
}

@inline
fn pg_wire_push_len_u8(mut b: Bytes, byte: i64) {
    let bp = __mem.ptr_of(b)
    let len = __mem.load_i64(bp, 8)
    if hint.unlikely(__mem.load_i64(bp, 16) - len < 5) { b.reserve(5) }
    let data = __mem.load_i64(bp, 0)
    __mem.store_u32(data, len, 0x01000000)
    __mem.store_u8(data, len + 4, byte & 0xFF)
    __mem.store_i64(bp, 8, len + 5)
}

@inline
fn pg_wire_push_len_str(mut b: Bytes, s: str, n: i64) {
    let bp = __mem.ptr_of(b)
    let len = __mem.load_i64(bp, 8)
    let need = 4 + n
    if hint.unlikely(__mem.load_i64(bp, 16) - len < need) { b.reserve(need) }
    let data = __mem.load_i64(bp, 0)
    __mem.store_u32(data, len, __cpu.bswap32(n & 0xFFFFFFFF))
    if n > 0 { __mem.memcpy(data + len + 4, __mem.ptr_of(s), n) }
    __mem.store_i64(bp, 8, len + need)
}

@inline
fn pg_bytes_push_str_len(mut b: Bytes, s: str, n: i64) {
    if n <= 0 { return }
    let bp = __mem.ptr_of(b)
    let len = __mem.load_i64(bp, 8)
    if hint.unlikely(__mem.load_i64(bp, 16) - len < n) { b.reserve(n) }
    __mem.memcpy(__mem.load_i64(bp, 0) + len, __mem.ptr_of(s), n)
    __mem.store_i64(bp, 8, len + n)
}

fn pg_push_2d(mut dst: Bytes, v: i64) {
    dst.push(48 + (v / 10) % 10)
    dst.push(48 + v % 10)
}

fn pg_push_4d(mut dst: Bytes, v: i64) {
    dst.push(48 + (v / 1000) % 10)
    dst.push(48 + (v / 100) % 10)
    dst.push(48 + (v / 10) % 10)
    dst.push(48 + v % 10)
}

fn pg_push_u_i64(mut dst: Bytes, v: i64) {
    if v < 0 {
        dst.push(45)
        if v == -9223372036854775807 - 1 { dst.push_str("9223372036854775808"); return }
        pg_push_u_i64(mut dst, 0 - v)
        return
    }
    if v < 10 { dst.push(48 + v); return }
    let s = str.from_i64(v)
    pg_bytes_push_str_len(mut dst, s, str.len(s))
}

fn pg_push_frac_us(mut dst: Bytes, us: i64) {
    if us <= 0 { return }
    dst.push(46)
    var d = Vec.zeroed(6)
    var x = us
    var i: i64 = 5
    while i >= 0 { d[i] = x % 10; x /= 10; i -= 1 }
    var last: i64 = 5
    while last > 0 && d[last] == 0 { last -= 1 }
    for j in 0..(last + 1) { dst.push(48 + d[j]) }
}

fn pg_format_date_into(days: i64, mut dst: Bytes) {
    if days == -2147483648 { dst.push_str("-infinity"); return }
    if days == 2147483647 { dst.push_str("infinity"); return }
    let dt = DateTime.from_unix_sec(946684800 + days * 86400)
    var y = dt.year
    var bc = false
    if y <= 0 { bc = true; y = 1 - y }
    if y < 10000 { pg_push_4d(mut dst, y) } else { pg_push_u_i64(mut dst, y) }
    dst.push(45); pg_push_2d(mut dst, dt.month); dst.push(45); pg_push_2d(mut dst, dt.day)
    if bc { dst.push_str(" BC") }
}

fn pg_format_timestamp_into(us: i64, utc: bool, mut dst: Bytes) {
    if us == -9223372036854775807 - 1 { dst.push_str("-infinity"); return }
    if us == 9223372036854775807 { dst.push_str("infinity"); return }
    var secs = us / 1000000
    var micros = us % 1000000
    if micros < 0 { secs -= 1; micros += 1000000 }
    let dt = DateTime.from_unix_sec(946684800 + secs)
    var y = dt.year
    var bc = false
    if y <= 0 { bc = true; y = 1 - y }
    if y < 10000 { pg_push_4d(mut dst, y) } else { pg_push_u_i64(mut dst, y) }
    dst.push(45); pg_push_2d(mut dst, dt.month); dst.push(45); pg_push_2d(mut dst, dt.day)
    dst.push(84) // 'T'
    pg_push_2d(mut dst, dt.hour); dst.push(58); pg_push_2d(mut dst, dt.minute); dst.push(58); pg_push_2d(mut dst, dt.second)
    pg_push_frac_us(mut dst, micros)
    if utc { dst.push(90) } // 'Z'
    if bc { dst.push_str(" BC") }
}

fn pg_format_date_str(days: i64) -> str {
    var b = Bytes.with_capacity(20)
    pg_format_date_into(days, mut b)
    b.to_str()
}

fn pg_format_timestamp_str(us: i64, utc: bool) -> str {
    var b = Bytes.with_capacity(36)
    pg_format_timestamp_into(us, utc, mut b)
    b.to_str()
}

fn pg_format_time_into(us: i64, mut dst: Bytes) {
    let neg = us < 0
    let a = if neg { 0 - us } else { us }
    if neg { dst.push(45) }
    let secs = a / 1000000
    let micros = a % 1000000
    let h = secs / 3600
    let m = (secs % 3600) / 60
    let s = secs % 60
    if h < 100 { pg_push_2d(mut dst, h) } else { pg_push_u_i64(mut dst, h) }
    dst.push(58); pg_push_2d(mut dst, m); dst.push(58); pg_push_2d(mut dst, s)
    pg_push_frac_us(mut dst, micros)
}

fn pg_format_timetz_into(buf: Bytes, off: i64, flen: i64, mut dst: Bytes) {
    if flen != 12 { return }
    let us = buf.read_u64_be(off)
    var tz_west = buf.read_u32_be(off + 8)
    if tz_west >= 0x80000000 { tz_west -= 0x100000000 }
    pg_format_time_into(us, mut dst)
    let east = 0 - tz_west
    dst.push(if east >= 0 { 43 } else { 45 })
    let ae = if east < 0 { 0 - east } else { east }
    pg_push_2d(mut dst, ae / 3600)
    dst.push(58)
    pg_push_2d(mut dst, (ae % 3600) / 60)
    if ae % 60 != 0 { dst.push(58); pg_push_2d(mut dst, ae % 60) }
}

fn pg_format_interval_into(buf: Bytes, off: i64, flen: i64, mut dst: Bytes) {
    if flen != 16 { return }
    let us = buf.read_u64_be(off)
    var days = buf.read_u32_be(off + 8)
    if days >= 0x80000000 { days -= 0x100000000 }
    var months = buf.read_u32_be(off + 12)
    if months >= 0x80000000 { months -= 0x100000000 }
    let years = months / 12
    let mons = months % 12
    var wrote = false
    if years != 0 {
        pg_push_u_i64(mut dst, years)
        dst.push_str(if years == 1 || years == -1 { " year" } else { " years" })
        wrote = true
    }
    if mons != 0 {
        if wrote { dst.push(32) }
        pg_push_u_i64(mut dst, mons)
        dst.push_str(if mons == 1 || mons == -1 { " mon" } else { " mons" })
        wrote = true
    }
    if days != 0 {
        if wrote { dst.push(32) }
        pg_push_u_i64(mut dst, days)
        dst.push_str(if days == 1 || days == -1 { " day" } else { " days" })
        wrote = true
    }
    if us != 0 || !wrote {
        if wrote { dst.push(32) }
        pg_format_time_into(us, mut dst)
    }
}

fn pg_format_numeric_into(buf: Bytes, off: i64, flen: i64, mut dst: Bytes) {
    if flen < 8 { return }
    let ndigits = buf.read_u16_be(off)
    var weight = buf.read_u16_be(off + 2)
    if weight >= 32768 { weight -= 65536 }
    let sign = buf.read_u16_be(off + 4)
    let dscale = buf.read_u16_be(off + 6) & 0x3FFF
    if sign == 0xC000 { dst.push_str("NaN"); return }
    if sign == 0xD000 { dst.push_str("Infinity"); return }
    if sign == 0xF000 { dst.push_str("-Infinity"); return }
    if flen < 8 + ndigits * 2 { return }
    if sign == 0x4000 { dst.push(45) }
    if ndigits == 0 || weight < 0 {
        dst.push(48)
    } else {
        for i in 0..(weight + 1) {
            let dig = if i < ndigits { buf.read_u16_be(off + 8 + i * 2) } else { 0 }
            if i == 0 {
                pg_push_u_i64(mut dst, dig)
            } else {
                pg_push_4d(mut dst, dig)
            }
        }
    }
    if dscale > 0 {
        dst.push(46)
        var rem = dscale
        var di = weight + 1
        while rem > 0 {
            let dig = if di >= 0 && di < ndigits { buf.read_u16_be(off + 8 + di * 2) } else { 0 }
            dst.push(48 + (dig / 1000) % 10); rem -= 1
            if rem > 0 { dst.push(48 + (dig / 100) % 10); rem -= 1 }
            if rem > 0 { dst.push(48 + (dig / 10) % 10); rem -= 1 }
            if rem > 0 { dst.push(48 + dig % 10); rem -= 1 }
            di += 1
        }
    }
}

fn pg_floor_div4(a: i64) -> i64 {
    let q = a / 4
    let r = a % 4
    if r < 0 { q - 1 } else { q }
}

fn pg_encode_numeric_binary(raw: str, mut dst: Bytes) -> bool {
    let s = str.trim(raw)
    let n = str.len(s)
    if n == 0 { return false }
    let low = str.to_lower(s)
    if low == "nan" {
        dst.push_u16_be(0); dst.push_u16_be(0); dst.push_u16_be(0xC000); dst.push_u16_be(0)
        return true
    }
    if low == "infinity" || low == "+infinity" || low == "inf" || low == "+inf" {
        dst.push_u16_be(0); dst.push_u16_be(0); dst.push_u16_be(0xD000); dst.push_u16_be(0)
        return true
    }
    if low == "-infinity" || low == "-inf" {
        dst.push_u16_be(0); dst.push_u16_be(0); dst.push_u16_be(0xF000); dst.push_u16_be(0)
        return true
    }
    var i: i64 = 0
    var neg = false
    if s[i] == 45 { neg = true; i += 1 }
    else if s[i] == 43 { i += 1 }
    var digits = Bytes.with_capacity(n)
    var seen_dot = false
    var frac_count: i64 = 0
    while i < n {
        let ch = s[i]
        if ch >= 48 && ch <= 57 {
            digits.push(ch - 48)
            if seen_dot { frac_count += 1 }
            i += 1
        } else if ch == 46 && !seen_dot {
            seen_dot = true
            i += 1
        } else if ch == 101 || ch == 69 {
            break
        } else {
            return false
        }
    }
    let m = digits.len()
    if m == 0 { return false }
    var exp: i64 = 0
    if i < n && (s[i] == 101 || s[i] == 69) {
        i += 1
        var exp_neg = false
        if i < n && s[i] == 45 { exp_neg = true; i += 1 }
        else if i < n && s[i] == 43 { i += 1 }
        if i >= n { return false }
        while i < n {
            let ch = s[i]
            if ch < 48 || ch > 57 { return false }
            exp = exp * 10 + (ch - 48)
            if exp > 131072 { return false }
            i += 1
        }
        if exp_neg { exp = 0 - exp }
    }
    var dscale = frac_count - exp
    if dscale < 0 { dscale = 0 }
    if dscale > 0x3FFF { return false }
    var lo: i64 = 0
    while lo < m && digits[lo] == 0 { lo += 1 }
    if lo == m {
        dst.push_u16_be(0); dst.push_u16_be(0); dst.push_u16_be(0); dst.push_u16_be(dscale)
        return true
    }
    var hi = m - 1
    while hi > lo && digits[hi] == 0 { hi -= 1 }
    let base_pow = m - frac_count - 1 + exp
    let p_hi = base_pow - lo
    let p_lo = base_pow - hi
    let weight = pg_floor_div4(p_hi)
    let low_g = pg_floor_div4(p_lo)
    let ndigits = weight - low_g + 1
    if weight < -32768 || weight > 32767 || ndigits < 0 || ndigits > 65535 { return false }
    dst.push_u16_be(ndigits)
    dst.push_u16_be(weight & 0xFFFF)
    dst.push_u16_be(if neg { 0x4000 } else { 0 })
    dst.push_u16_be(dscale)
    var g = weight
    while g >= low_g {
        var val: i64 = 0
        var sub: i64 = 3
        while sub >= 0 {
            let idx = base_pow - (g * 4 + sub)
            let d = if idx >= lo && idx <= hi { digits[idx] } else { 0 }
            val = val * 10 + d
            sub -= 1
        }
        dst.push_u16_be(val)
        g -= 1
    }
    true
}

fn pg_parse_uuid_bytes(s: str, mut dst: Bytes) -> bool {
    let n = str.len(s)
    var start: i64 = 0
    var end = n
    if n >= 2 && s[0] == 123 && s[n - 1] == 125 { start = 1; end = n - 1 }
    var hex = Bytes.with_capacity(32)
    var i = start
    while i < end {
        let ch = s[i]
        if ch == 45 { i += 1; continue }
        let v = pg_config_hex(ch)
        if v < 0 { return false }
        hex.push(v)
        i += 1
    }
    if hex.len() != 32 { return false }
    for j in 0..16 {
        dst.push((hex[j * 2] << 4) | hex[j * 2 + 1])
    }
    true
}

fn pg_format_inet_into(buf: Bytes, off: i64, flen: i64, mut dst: Bytes) {
    if flen < 4 { return }
    let family = buf[off]
    let bits_len = buf[off + 1]
    let is_cidr = buf[off + 2]
    let nb = buf[off + 3]
    if flen != 4 + nb { return }
    if family == 2 && nb == 4 {
        for i in 0..4 {
            if i > 0 { dst.push(46) }
            pg_push_u_i64(mut dst, buf[off + 4 + i])
        }
        if is_cidr != 0 || bits_len != 32 {
            dst.push(47)
            pg_push_u_i64(mut dst, bits_len)
        }
    } else if family == 3 && nb == 16 {
        var words = Vec.zeroed(8)
        for i in 0..8 { words[i] = buf.read_u16_be(off + 4 + i * 2) }
        var best_start: i64 = -1
        var best_len: i64 = 1
        var cur_start: i64 = -1
        var cur_len: i64 = 0
        for i in 0..8 {
            if words[i] == 0 {
                if cur_start < 0 { cur_start = i; cur_len = 1 } else { cur_len += 1 }
                if cur_len > best_len { best_start = cur_start; best_len = cur_len }
            } else { cur_start = -1; cur_len = 0 }
        }
        var i: i64 = 0
        while i < 8 {
            if i == best_start {
                dst.push(58); dst.push(58)
                i += best_len
                continue
            }
            if i > 0 && i != best_start + best_len { dst.push(58) }
            let w = words[i]
            var started = false
            var shift: i64 = 12
            while shift >= 0 {
                let nib = (w >> shift) & 15
                if nib != 0 || started || shift == 0 {
                    dst.push(pg_hex_digit(nib))
                    started = true
                }
                shift -= 4
            }
            i += 1
        }
        if is_cidr != 0 || bits_len != 128 {
            dst.push(47)
            pg_push_u_i64(mut dst, bits_len)
        }
    }
}

fn pg_format_macaddr_into(buf: Bytes, off: i64, flen: i64, mut dst: Bytes) {
    for i in 0..flen {
        if i > 0 { dst.push(58) }
        let b = buf[off + i]
        dst.push(pg_hex_digit((b >> 4) & 15))
        dst.push(pg_hex_digit(b & 15))
    }
}

fn pg_format_bit_into(buf: Bytes, off: i64, flen: i64, mut dst: Bytes) {
    if flen < 4 { return }
    let nbits = buf.read_u32_be(off)
    let nbytes = (nbits + 7) / 8
    if nbits < 0 || flen < 4 + nbytes { return }
    for i in 0..nbits {
        let byte = buf[off + 4 + (i / 8)]
        let bit = (byte >> (7 - (i % 8))) & 1
        dst.push(if bit != 0 { 49 } else { 48 })
    }
}

fn pg_push_f64_str(mut dst: Bytes, v: f64) {
    let s = str.from_f64(v, -1)
    pg_bytes_push_str_len(mut dst, s, str.len(s))
}

fn pg_format_point_into(buf: Bytes, off: i64, mut dst: Bytes) {
    dst.push(40)
    pg_push_f64_str(mut dst, math.f64_from_bits(buf.read_u64_be(off)))
    dst.push(44)
    pg_push_f64_str(mut dst, math.f64_from_bits(buf.read_u64_be(off + 8)))
    dst.push(41)
}

fn pg_format_geom_into(buf: Bytes, off: i64, flen: i64, oid: i64, mut dst: Bytes) {
    if oid == OID_POINT && flen == 16 {
        pg_format_point_into(buf, off, mut dst)
    } else if oid == OID_LSEG && flen == 32 {
        dst.push(91)
        pg_format_point_into(buf, off, mut dst); dst.push(44); pg_format_point_into(buf, off + 16, mut dst)
        dst.push(93)
    } else if oid == OID_BOX && flen == 32 {
        pg_format_point_into(buf, off, mut dst); dst.push(44); pg_format_point_into(buf, off + 16, mut dst)
    } else if oid == OID_LINE && flen == 24 {
        dst.push(123)
        pg_push_f64_str(mut dst, math.f64_from_bits(buf.read_u64_be(off))); dst.push(44)
        pg_push_f64_str(mut dst, math.f64_from_bits(buf.read_u64_be(off + 8))); dst.push(44)
        pg_push_f64_str(mut dst, math.f64_from_bits(buf.read_u64_be(off + 16)))
        dst.push(125)
    } else if oid == OID_CIRCLE && flen == 24 {
        dst.push(60)
        pg_format_point_into(buf, off, mut dst); dst.push(44)
        pg_push_f64_str(mut dst, math.f64_from_bits(buf.read_u64_be(off + 16)))
        dst.push(62)
    } else if oid == OID_PATH && flen >= 5 {
        let closed = buf[off] != 0
        let npts = buf.read_u32_be(off + 1)
        if flen != 5 + npts * 16 { return }
        dst.push(if closed { 40 } else { 91 })
        for i in 0..npts {
            if i > 0 { dst.push(44) }
            pg_format_point_into(buf, off + 5 + i * 16, mut dst)
        }
        dst.push(if closed { 41 } else { 93 })
    } else if oid == OID_POLYGON && flen >= 4 {
        let npts = buf.read_u32_be(off)
        if flen != 4 + npts * 16 { return }
        dst.push(40)
        for i in 0..npts {
            if i > 0 { dst.push(44) }
            pg_format_point_into(buf, off + 4 + i * 16, mut dst)
        }
        dst.push(41)
    }
}

fn pg_format_binary_elem_text(buf: Bytes, off: i64, flen: i64, oid: i64, mut dst: Bytes) {
    if oid == OID_INT4 && flen == 4 {
        var v = buf.read_u32_be(off)
        if v >= 0x80000000 { v -= 0x100000000 }
        pg_push_u_i64(mut dst, v)
    } else if oid == OID_INT8 && flen == 8 {
        pg_push_u_i64(mut dst, buf.read_u64_be(off))
    } else if oid == OID_INT2 && flen == 2 {
        var v = buf.read_u16_be(off)
        if v >= 32768 { v -= 65536 }
        pg_push_u_i64(mut dst, v)
    } else if oid == OID_OID && flen == 4 {
        pg_push_u_i64(mut dst, buf.read_u32_be(off))
    } else if oid == OID_FLOAT8 && flen == 8 {
        pg_push_f64_str(mut dst, math.f64_from_bits(buf.read_u64_be(off)))
    } else if oid == OID_FLOAT4 && flen == 4 {
        pg_push_f64_str(mut dst, math.f32_from_bits(buf.read_u32_be(off)))
    } else if oid == OID_BOOL && flen >= 1 {
        dst.push(if buf[off] != 0 { 116 } else { 102 })
    } else if oid == OID_UUID && flen == 16 {
        pg_format_uuid_into(buf, off, mut dst)
    } else if oid == OID_JSONB && flen >= 1 {
        if flen > 1 { dst.push_bytes_slice(buf, off + 1, flen - 1) }
    } else if oid == OID_NUMERIC {
        pg_format_numeric_into(buf, off, flen, mut dst)
    } else if oid == OID_DATE && flen == 4 {
        var v = buf.read_u32_be(off)
        if v >= 0x80000000 { v -= 0x100000000 }
        pg_format_date_into(v, mut dst)
    } else if oid == OID_TIME && flen == 8 {
        pg_format_time_into(buf.read_u64_be(off), mut dst)
    } else if oid == OID_TIMETZ {
        pg_format_timetz_into(buf, off, flen, mut dst)
    } else if oid == OID_TIMESTAMP && flen == 8 {
        pg_format_timestamp_into(buf.read_u64_be(off), false, mut dst)
    } else if oid == OID_TIMESTAMPTZ && flen == 8 {
        pg_format_timestamp_into(buf.read_u64_be(off), true, mut dst)
    } else if oid == OID_INTERVAL {
        pg_format_interval_into(buf, off, flen, mut dst)
    } else if oid == OID_INET || oid == OID_CIDR {
        pg_format_inet_into(buf, off, flen, mut dst)
    } else if oid == OID_MACADDR || oid == OID_MACADDR8 {
        pg_format_macaddr_into(buf, off, flen, mut dst)
    } else if oid == OID_BIT || oid == OID_VARBIT {
        pg_format_bit_into(buf, off, flen, mut dst)
    } else if oid == OID_POINT || oid == OID_LSEG || oid == OID_PATH || oid == OID_BOX ||
              oid == OID_POLYGON || oid == OID_LINE || oid == OID_CIRCLE {
        pg_format_geom_into(buf, off, flen, oid, mut dst)
    } else if pg_range_element(oid) != 0 {
        pg_format_range_into(buf, off, flen, oid, mut dst)
    } else if flen > 0 {
        dst.push_bytes_slice(buf, off, flen)
    }
}

fn pg_format_range_into(buf: Bytes, off: i64, flen: i64, oid: i64, mut dst: Bytes) {
    if flen < 1 { return }
    let elem = pg_range_element(oid)
    let flags = buf[off]
    if (flags & 1) != 0 { dst.push_str("empty"); return }
    let lb_inc = (flags & 2) != 0
    let ub_inc = (flags & 4) != 0
    let lb_inf = (flags & 8) != 0
    let ub_inf = (flags & 16) != 0
    var p = off + 1
    let end = off + flen
    dst.push(if lb_inc { 91 } else { 40 })
    if !lb_inf && p + 4 <= end {
        let ln = buf.read_u32_be(p); p += 4
        if p + ln <= end {
            let need_q = elem == OID_TIMESTAMP || elem == OID_TIMESTAMPTZ
            if need_q { dst.push(34) }
            pg_format_binary_elem_text(buf, p, ln, elem, mut dst)
            if need_q { dst.push(34) }
            p += ln
        }
    }
    dst.push(44)
    if !ub_inf && p + 4 <= end {
        let un = buf.read_u32_be(p); p += 4
        if p + un <= end {
            let need_q = elem == OID_TIMESTAMP || elem == OID_TIMESTAMPTZ
            if need_q { dst.push(34) }
            pg_format_binary_elem_text(buf, p, un, elem, mut dst)
            if need_q { dst.push(34) }
        }
    }
    dst.push(if ub_inc { 93 } else { 41 })
}

fn pg_bytes_xor(a: Bytes, b: Bytes) -> Bytes {
    let n = if a.len() < b.len() { a.len() } else { b.len() }
    var out = Bytes.zeroed(n)
    var i: i64 = 0
    while i < n { out[i] = a[i] ^ b[i]; i += 1 }
    out
}

fn pg_hex_digit(v: i64) -> i64 {
    if v < 10 { return 48 + v }
    87 + v
}

// Formats a 16-byte binary UUID from `buf[off..off+16]` into `dst` (36 bytes)
fn pg_format_uuid_into(buf: Bytes, off: i64, mut dst: Bytes) {
    var i: i64 = 0
    while i < 16 {
        if i == 4 || i == 6 || i == 8 || i == 10 { dst.push(45) }
        let b = buf[off + i]
        dst.push(pg_hex_digit((b >> 4) & 15))
        dst.push(pg_hex_digit(b & 15))
        i += 1
    }
}

fn pg_config_space(c: i64) -> bool {
    c == 32 || (c >= 9 && c <= 13)
}

fn pg_config_text(s: str) -> bool {
    str.count_byte(s, 0) == 0 && str.is_valid_utf8(s)
}

// Check bounds as digits arrive so arbitrarily long input cannot wrap.
fn pg_config_uint(s: str, limit: i64) -> i64 {
    if str.len(s) == 0 { return -1 }
    var v: i64 = 0
    var i: i64 = 0
    while i < str.len(s) {
        if s[i] < 48 || s[i] > 57 { return -1 }
        v = v * 10 + s[i] - 48
        if v > limit { return -1 }
        i += 1
    }
    v
}

fn pg_config_hex(c: i64) -> i64 {
    if c >= 48 && c <= 57 { return c - 48 }
    if c >= 65 && c <= 70 { return c - 55 }
    if c >= 97 && c <= 102 { return c - 87 }
    -1
}

fn pg_sdup(s: str) -> str {
    if str.len(s) == 0 { return "" }
    str.concat(s, "")
}

// Decode individual components only after splitting URI delimiters. '+' is literal.
fn pg_url_decode(mut cfg: PgConfig, s: str) -> str {
    let n = str.len(s)
    if str.find(s, "%") < 0 { return pg_sdup(s) }
    var sb = StringBuilder.with_capacity(n)
    var i: i64 = 0
    while i < n {
        if s[i] == 37 {
            if i + 2 >= n { cfg.parse_error = "pg_invalid_url_encoding"; return "" }
            let hi = pg_config_hex(s[i + 1])
            let lo = pg_config_hex(s[i + 2])
            if hi < 0 || lo < 0 || (hi == 0 && lo == 0) {
                cfg.parse_error = "pg_invalid_url_encoding"
                return ""
            }
            sb.push_byte(hi * 16 + lo)
            i += 3
        } else {
            sb.push_byte(s[i])
            i += 1
        }
    }
    let decoded = sb.finish()
    if !str.is_valid_utf8(decoded) { cfg.parse_error = "pg_invalid_url_encoding"; return "" }
    decoded
}

// ===========================================================================
// 3. Connection Configuration & URI / Conninfo Parser (`PgConfig`)
// ===========================================================================

struct PgEndpoint {
    host: str,
    addr: str,
    port: i64,
}

fn pg_valid_host(s: str, numeric: bool) -> bool {
    if !pg_config_text(s) || s == "" { return false }
    if str.starts_with(s, "/") { return !numeric }
    if str.contains(s, ":") {
        if str.contains(s, "[") || str.contains(s, "]") { return false }
        return net.is_ipv6_literal(s)
    }
    if numeric { return net.is_ipv4_literal(s) }
    let n = str.len(s)
    if n > 254 { return false }
    var dotted = true
    var label = 0
    for i in 0..n {
        let ch = s[i]
        if ch == 46 {
            if label == 0 { return false }
            label = 0
        } else {
            if ch < 48 || ch > 57 {
                if !(ch >= 65 && ch <= 90) && !(ch >= 97 && ch <= 122) && ch != 45 && ch != 95 {
                    return false
                }
                dotted = false
            }
            label += 1
            if label > 63 { return false }
        }
    }
    !dotted || net.is_ipv4_literal(s)
}

fn pg_endpoint_error(host: str, addr: str, port: i64) -> str {
    if port < 1 || port > 65535 { return "pg_invalid_port" }
    if !pg_valid_host(host, false) { return "pg_invalid_host" }
    if addr != "" && (str.starts_with(host, "/") || !pg_valid_host(addr, true)) { return "pg_invalid_hostaddr" }
    ""
}

/// PostgreSQL connection configuration parsed from a `postgres://` URI, libpq conninfo,
/// or `PG*` environment variables.
pub struct PgConfig {
    pub host: str,
    pub hostaddr: str,
    pub port: i64,
    pub target_session_attrs: str,
    alternates: Vec[PgEndpoint],
    port_list: str,
    pub user: str,
    pub password: str,
    pub database: str,
    pub sslmode: i64,
    pub ssl_direct: bool,
    /// SCRAM channel binding policy: "disable", "prefer" (default), or "require".
    pub channel_binding: str,
    /// Path to PEM CA certificate bundle (`sslrootcert` / `PGSSLROOTCERT`). Ignored when `sslmode=disable`.
    pub sslrootcert: str,
    /// Path to client PEM certificate bundle (`sslcert` / `PGSSLCERT`). Ignored when `sslmode=disable`.
    pub sslcert: str,
    /// Path to client PEM private key (`sslkey` / `PGSSLKEY`). Ignored when `sslmode=disable`.
    pub sslkey: str,
    /// Path to `.pgpass` password file (`passfile` / `PGPASSFILE`).
    pub passfile: str,
    /// Server command-line options passed in StartupMessage (`options` / `PGOPTIONS`).
    pub options: str,
    /// GSSAPI encryption preference: "disable" or "prefer" (default).
    pub gssencmode: str,
    /// TCP keepalive enable (1 = on, 0 = off).
    pub keepalives: i64,
    /// TCP keepalive idle time in seconds (0 = OS default).
    pub keepalives_idle: i64,
    /// TCP keepalive probe interval in seconds (0 = OS default).
    pub keepalives_interval: i64,
    /// TCP keepalive probe count before dropping (0 = OS default).
    pub keepalives_count: i64,
    /// Multi-host load balancing: "disable" (default) or "random".
    pub load_balance_hosts: str,
    pub timeout_ms: i64,
    pub app_name: str,
    pub tls_cfg: TlsConfig,
    parse_error: str,
}

fn pg_parse_sslmode(v: str) -> i64 {
    let low = str.to_lower(str.trim(v))
    if str.eq(low, "disable") { return SSL_DISABLE }
    if str.eq(low, "allow") || str.eq(low, "prefer") { return SSL_PREFER }
    if str.eq(low, "require") { return SSL_REQUIRE }
    if str.eq(low, "verify-ca") { return SSL_VERIFY_CA }
    if str.eq(low, "verify-full") { return SSL_VERIFY_FULL }
    -1
}

fn pg_pgpass_match(pat: str, val: str, is_host: bool) -> bool {
    if pat == "*" || pat == val { return true }
    if is_host && str.starts_with(val, "/") && pat == "localhost" { return true }
    false
}

fn pg_lookup_pgpass(cfg: PgConfig) -> str {
    var path = cfg.passfile
    if path == "" { path = sys.env("PGPASSFILE") }
    if path == "" {
        let home = sys.env("HOME")
        if home != "" { path = str.concat(home, "/.pgpass") }
    }
    if path == "" { return "" }
    let text = fs_read_regular_text(path, 1048576, true)
    if text == "" { return "" }
    let port_s = str.from_i64(cfg.port)
    let lines = str.split(text, "\n")
    for li in 0..lines.len() {
        var line = lines.get(li)
        let ln = str.len(line)
        if ln > 0 && line[ln - 1] == 13 { line = str.slice(line, 0, ln - 1) }
        if str.len(line) == 0 || line[0] == 35 { continue }
        var fields = StrVec.with_capacity(5)
        var cur = StringBuilder.with_capacity(32)
        var i: i64 = 0
        let n = str.len(line)
        while i < n {
            let ch = line[i]
            if ch == 92 && i + 1 < n {
                cur.push_byte(line[i + 1])
                i += 2
            } else if ch == 58 && fields.len() < 4 {
                fields.push(cur.finish())
                cur = StringBuilder.with_capacity(32)
                i += 1
            } else {
                cur.push_byte(ch)
                i += 1
            }
        }
        fields.push(cur.finish())
        if fields.len() == 5 {
            if pg_pgpass_match(fields.get(0), cfg.host, true) &&
               pg_pgpass_match(fields.get(1), port_s, false) &&
               pg_pgpass_match(fields.get(2), cfg.database, false) &&
               pg_pgpass_match(fields.get(3), cfg.user, false) {
                return fields.get(4)
            }
        }
    }
    ""
}

impl PgConfig {
    // Resolve host lists only after explicit options have overridden defaults.
    fn defaults() -> PgConfig {
        let host = sys.env("PGHOST")
        let addr = sys.env("PGHOSTADDR")
        let target = sys.env("PGTARGETSESSIONATTRS")
        let binding = sys.env("PGCHANNELBINDING")
        let sslrootcert = sys.env("PGSSLROOTCERT")
        let sslcert = sys.env("PGSSLCERT")
        let sslkey = sys.env("PGSSLKEY")
        let passfile = sys.env("PGPASSFILE")
        let options = sys.env("PGOPTIONS")
        let gss = sys.env("PGGSSENCMODE")
        let lb = sys.env("PGLOADBALANCEHOSTS")
        var port: i64 = 5432
        var ports = ""
        if sys.has_env("PGPORT") {
            let raw = sys.env("PGPORT")
            if str.contains(raw, ",") { ports = raw }
            else { port = pg_config_uint(raw, 65535) }
        }
        var user = "postgres"
        if sys.has_env("PGUSER") && str.len(sys.env("PGUSER")) > 0 { user = sys.env("PGUSER") }
        else if sys.has_env("USER") && str.len(sys.env("USER")) > 0 { user = sys.env("USER") }
        var password = ""
        if sys.has_env("PGPASSWORD") { password = sys.env("PGPASSWORD") }
        var database = user
        if sys.has_env("PGDATABASE") && str.len(sys.env("PGDATABASE")) > 0 { database = sys.env("PGDATABASE") }
        var sslmode = SSL_PREFER
        if sys.has_env("PGSSLMODE") { sslmode = pg_parse_sslmode(sys.env("PGSSLMODE")) }
        PgConfig {
            host: host, hostaddr: addr, port: port, user: user, password: password, database: database,
            target_session_attrs: if target == "" { "any" } else { target },
            channel_binding: if binding == "" { "prefer" } else { binding },
            sslrootcert: sslrootcert, sslcert: sslcert, sslkey: sslkey,
            passfile: passfile, options: options,
            gssencmode: if gss == "" { "prefer" } else { gss },
            keepalives: 1, keepalives_idle: 0, keepalives_interval: 0, keepalives_count: 0,
            load_balance_hosts: if lb == "" { "disable" } else { lb },
            alternates: Vec[PgEndpoint].new(), port_list: ports,
            sslmode: sslmode, ssl_direct: false, timeout_ms: 10000, app_name: "grace",
            tls_cfg: TlsConfig.with_alpn(""), parse_error: "",
        }
    }

    /// Creates a configuration from PostgreSQL environment variables.
    pub fn from_env() -> PgConfig {
        var cfg = PgConfig.defaults()
        cfg.resolve_hosts()
        cfg
    }

    /// Number of endpoints in connection order. Index zero is the primary host field.
    pub fn host_count(self) -> i64 { self.alternates.len() + 1 }

    pub fn host_at(self, i: i64) -> ref str of(self) {
        if i == 0 { return self.host }
        if i < 1 || i > self.alternates.len() { return "" }
        self.alternates[i - 1].host
    }

    pub fn hostaddr_at(self, i: i64) -> ref str of(self) {
        if i == 0 { return self.hostaddr }
        if i < 1 || i > self.alternates.len() { return "" }
        self.alternates[i - 1].addr
    }

    pub fn port_at(self, i: i64) -> i64 {
        if i == 0 { return self.port }
        if i < 1 || i > self.alternates.len() { return 0 }
        self.alternates[i - 1].port
    }

    fn resolve_hosts(mut self) {
        if self.parse_error != "" { return }
        if self.host == "" { self.host = if self.hostaddr != "" { self.hostaddr } else { "127.0.0.1" } }
        if !str.contains(self.host, ",") && !str.contains(self.hostaddr, ",") && self.port_list == "" {
            return
        }
        let names = str.split(self.host, ",")
        let addresses = str.split(self.hostaddr, ",")
        let ports = str.split(self.port_list, ",")
        let count = names.len()
        if self.hostaddr != "" && addresses.len() != count {
            self.parse_error = "pg_hostaddr_count_mismatch"
            return
        }
        if self.port_list != "" && ports.len() != count {
            self.parse_error = "pg_port_count_mismatch"
            return
        }
        let shared = self.port
        let has_addresses = self.hostaddr != ""
        for i in 0..count {
            var host = names.get(i)
            let addr = if has_addresses { addresses.get(i) } else { "" }
            if host == "" { host = if addr != "" { addr } else { "127.0.0.1" } }
            var port = shared
            if self.port_list != "" {
                let item = ports.get(i)
                port = if item == "" { 5432 } else { pg_config_uint(item, 65535) }
            }
            if i == 0 {
                self.host = host
                self.hostaddr = addr
                self.port = port
            } else {
                self.alternates.push(PgEndpoint { host: host, addr: addr, port: port })
            }
        }
        self.port_list = ""
    }

    /// A stable diagnostic with no connection values, or "" for a usable configuration.
    pub fn validation_error(self) -> str {
        if self.parse_error != "" { return pg_sdup(self.parse_error) }
        let target = self.target_session_attrs
        if target != "any" && target != "read-write" && target != "read-only" &&
           target != "primary" && target != "standby" && target != "prefer-standby" {
            return "pg_invalid_target_session_attrs"
        }
        let first = pg_endpoint_error(self.host, self.hostaddr, self.port)
        if first != "" { return first }
        for e in self.alternates {
            let err = pg_endpoint_error(e.host, e.addr, e.port)
            if err != "" { return err }
        }
        if self.sslmode < SSL_DISABLE || self.sslmode > SSL_VERIFY_FULL { return "pg_invalid_sslmode" }
        if self.channel_binding != "disable" && self.channel_binding != "prefer" && self.channel_binding != "require" {
            return "pg_invalid_channel_binding"
        }
        if self.gssencmode != "disable" && self.gssencmode != "prefer" {
            if self.gssencmode == "require" { return "pg_gssapi_unsupported" }
            return "pg_invalid_gssencmode"
        }
        if self.load_balance_hosts != "disable" && self.load_balance_hosts != "random" {
            return "pg_invalid_load_balance_hosts"
        }
        if self.keepalives < 0 || self.keepalives > 1 || self.keepalives_idle < 0 ||
           self.keepalives_interval < 0 || self.keepalives_count < 0 {
            return "pg_invalid_keepalives"
        }
        if self.timeout_ms < 0 || self.timeout_ms > 2147483647 { return "pg_invalid_connect_timeout" }
        if !pg_config_text(self.user) || !pg_config_text(self.password) ||
           !pg_config_text(self.database) || !pg_config_text(self.app_name) ||
           !pg_config_text(self.sslrootcert) || !pg_config_text(self.sslcert) ||
           !pg_config_text(self.sslkey) || !pg_config_text(self.passfile) ||
           !pg_config_text(self.options) { return "pg_invalid_conninfo" }
        if self.sslmode != SSL_DISABLE {
            let has_cert_path = self.sslcert != ""
            let has_key_path = self.sslkey != ""
            if has_cert_path != has_key_path { return "pg_incomplete_client_cert" }
            if !has_cert_path {
                let terr = self.tls_cfg.client_cert_error()
                if terr != "" { return terr }
                if (self.tls_cfg.client_cert_pem != "") != (self.tls_cfg.client_key_pem != "") {
                    return "pg_incomplete_client_cert"
                }
            }
        }
        ""
    }

    pub fn is_valid(self) -> bool { self.validation_error() == "" }

    fn option(mut self, key: str, v: str) {
        if self.parse_error != "" { return }
        let k = str.to_lower(key)
        if k == "host" { self.host = v }
        else if k == "hostaddr" { self.hostaddr = v }
        else if k == "target_session_attrs" { self.target_session_attrs = v }
        else if k == "channel_binding" { self.channel_binding = v }
        else if k == "user" { self.user = v }
        else if k == "password" { self.password = v }
        else if k == "dbname" || k == "database" { self.database = v }
        else if k == "application_name" { self.app_name = v }
        else if k == "passfile" { self.passfile = v }
        else if k == "options" { self.options = v }
        else if k == "gssencmode" {
            let mode = str.to_lower(v)
            if mode == "require" { self.parse_error = "pg_gssapi_unsupported"; return }
            if mode != "disable" && mode != "prefer" { self.parse_error = "pg_invalid_gssencmode"; return }
            self.gssencmode = mode
        } else if k == "load_balance_hosts" {
            let mode = str.to_lower(v)
            if mode != "disable" && mode != "random" { self.parse_error = "pg_invalid_load_balance_hosts"; return }
            self.load_balance_hosts = mode
        } else if k == "keepalives" {
            let flag = pg_config_uint(v, 1)
            if flag < 0 { self.parse_error = "pg_invalid_keepalives"; return }
            self.keepalives = flag
        } else if k == "keepalives_idle" {
            let secs = pg_config_uint(v, 2147483647)
            if secs < 0 { self.parse_error = "pg_invalid_keepalives"; return }
            self.keepalives_idle = secs
        } else if k == "keepalives_interval" {
            let secs = pg_config_uint(v, 2147483647)
            if secs < 0 { self.parse_error = "pg_invalid_keepalives"; return }
            self.keepalives_interval = secs
        } else if k == "keepalives_count" {
            let cnt = pg_config_uint(v, 2147483647)
            if cnt < 0 { self.parse_error = "pg_invalid_keepalives"; return }
            self.keepalives_count = cnt
        } else if k == "port" {
            if str.contains(v, ",") { self.port_list = v; return }
            self.port_list = ""
            self.port = pg_config_uint(v, 65535)
            if self.port < 1 { self.parse_error = "pg_invalid_port" }
        } else if k == "sslmode" {
            self.sslmode = pg_parse_sslmode(v)
            if self.sslmode < 0 { self.parse_error = "pg_invalid_sslmode" }
        } else if k == "sslnegotiation" {
            let mode = str.to_lower(v)
            if mode != "postgres" && mode != "direct" { self.parse_error = "pg_invalid_sslnegotiation" }
            self.ssl_direct = mode == "direct"
        } else if k == "sslrootcert" { self.sslrootcert = v }
        else if k == "sslcert" { self.sslcert = v }
        else if k == "sslkey" { self.sslkey = v }
        else if k == "connect_timeout" {
            let secs = pg_config_uint(v, 2147483)
            if secs < 0 { self.parse_error = "pg_invalid_connect_timeout" }
            self.timeout_ms = secs * 1000
        } else { self.parse_error = "pg_unknown_conninfo_option" }
    }

    fn parse_keywords(mut self, s: str) {
        let n = str.len(s)
        var i: i64 = 0
        while i < n {
            while i < n && pg_config_space(s[i]) { i += 1 }
            if i == n { return }
            let start = i
            while i < n && s[i] != 61 && !pg_config_space(s[i]) { i += 1 }
            let key = str.slice(s, start, i)
            while i < n && pg_config_space(s[i]) { i += 1 }
            if str.len(key) == 0 || i == n || s[i] != 61 { self.parse_error = "pg_invalid_conninfo"; return }
            i += 1
            while i < n && pg_config_space(s[i]) { i += 1 }
            let quoted = i < n && s[i] == 39
            if quoted { i += 1 }
            var value = StringBuilder.with_capacity(32)
            while i < n {
                if quoted && s[i] == 39 { break }
                if !quoted && pg_config_space(s[i]) { break }
                if s[i] == 92 {
                    i += 1
                    if i == n { self.parse_error = "pg_invalid_conninfo"; return }
                }
                value.push_byte(s[i])
                i += 1
            }
            if quoted {
                if i == n { self.parse_error = "pg_invalid_conninfo"; return }
                i += 1
                if i < n && !pg_config_space(s[i]) { self.parse_error = "pg_invalid_conninfo"; return }
            }
            self.option(key, value.finish())
            if self.parse_error != "" { return }
        }
    }

    fn uri_endpoint(mut self, hp: str) {
        let n = str.len(hp)
        var colon = str.find(hp, ":")
        var host = hp
        if str.starts_with(hp, "[") {
            let rb = str.find(hp, "]")
            if rb <= 1 || (rb + 1 < n && hp[rb + 1] != 58) { self.parse_error = "pg_invalid_uri"; return }
            host = str.slice(hp, 1, rb)
            if !str.contains(host, ":") { self.parse_error = "pg_invalid_uri"; return }
            colon = if rb + 1 < n { rb + 1 } else { -1 }
        } else {
            if str.contains(hp, "[") || str.contains(hp, "]") || colon != str.rfind(hp, ":") {
                self.parse_error = "pg_invalid_uri"
                return
            }
            if colon >= 0 { host = str.slice(hp, 0, colon) }
        }
        if str.len(host) > 0 {
            let decoded = pg_url_decode(mut self, host)
            if str.contains(decoded, ",") { self.parse_error = "pg_invalid_uri"; return }
            self.host = decoded
        }
        if colon >= 0 {
            let port = pg_url_decode(mut self, str.slice(hp, colon + 1, n))
            if str.contains(port, ",") { self.parse_error = "pg_invalid_port"; return }
            self.option("port", port)
        }
    }

    fn parse_uri(mut self, uri: str) {
        if str.contains(uri, "#") { self.parse_error = "pg_invalid_uri"; return }
        let qm = str.find(uri, "?")
        let end = if qm < 0 { str.len(uri) } else { qm }
        let path = str.slice(uri, 0, end)
        let slash = str.find(path, "/")
        let authority = if slash < 0 { path } else { str.slice(path, 0, slash) }
        if slash >= 0 && slash + 1 < end {
            let db = pg_url_decode(mut self, str.slice(path, slash + 1, end))
            self.database = db
        }
        let at = str.find(authority, "@")
        var hp = authority
        if at >= 0 {
            let info = str.slice(authority, 0, at)
            hp = str.slice(authority, at + 1, str.len(authority))
            if str.contains(hp, "@") { self.parse_error = "pg_invalid_uri"; return }
            let colon = str.find(info, ":")
            let name = if colon < 0 { info } else { str.slice(info, 0, colon) }
            if str.len(name) > 0 {
                let user = pg_url_decode(mut self, name)
                self.user = user
            }
            if colon >= 0 {
                let pass = pg_url_decode(mut self, str.slice(info, colon + 1, str.len(info)))
                self.password = pass
            }
        }
        // Separate raw authority pairs before decoding. In particular a
        // percent-escaped delimiter must not introduce an extra destination.
        if str.contains(hp, ",") {
            let items = str.split(hp, ",")
            var hosts = StringBuilder.with_capacity(str.len(hp))
            var ports = StringBuilder.with_capacity(items.len() * 6)
            for i in 0..items.len() {
                self.host = ""
                self.port = 5432
                self.uri_endpoint(items.get(i))
                if self.parse_error != "" { return }
                if i > 0 { hosts.push_byte(44); ports.push_byte(44) }
                hosts.push_str(self.host)
                ports.push_i64(self.port)
            }
            self.host = hosts.finish()
            self.port_list = ports.finish()
        } else { self.uri_endpoint(hp) }
        if qm < 0 || qm + 1 == str.len(uri) || self.parse_error != "" { return }
        let pairs = str.split(str.slice(uri, qm + 1, str.len(uri)), "&")
        var i: i64 = 0
        while i < pairs.len() {
            let pair = pairs.get(i)
            let eq = str.find(pair, "=")
            if eq <= 0 { self.parse_error = "pg_invalid_uri"; return }
            let key = pg_url_decode(mut self, str.slice(pair, 0, eq))
            let value = pg_url_decode(mut self, str.slice(pair, eq + 1, str.len(pair)))
            self.option(key, value)
            if self.parse_error != "" { return }
            i += 1
        }
    }

    /// Parses a PostgreSQL URI or libpq keyword string. Check is_valid() before use.
    pub fn parse(conn_str: str) -> PgConfig {
        var cfg = PgConfig.defaults()
        if !pg_config_text(conn_str) { cfg.parse_error = "pg_invalid_conninfo"; return cfg }
        let s = str.trim(conn_str)
        if str.starts_with(s, "postgres://") || str.starts_with(s, "postgresql://") {
            let prefix = if str.starts_with(s, "postgresql://") { 13 } else { 11 }
            cfg.parse_uri(str.slice(s, prefix, str.len(s)))
        } else {
            // Do not trim an escaped trailing space in an unquoted password.
            cfg.parse_keywords(conn_str)
        }
        cfg.resolve_hosts()
        cfg
    }

    /// Sets custom TLS configuration (e.g. custom CA PEM or client certificates).
    /// Non-empty CA or client credentials on `tls_cfg` override `PGSSLROOTCERT` / `PGSSLCERT` / `PGSSLKEY`.
    pub fn with_tls(take self, tls_cfg: TlsConfig) -> PgConfig {
        self.tls_cfg = tls_cfg.copy()
        if str.len(tls_cfg.ca_pem) > 0 { self.sslrootcert = "" }
        if str.len(tls_cfg.client_cert_pem) > 0 || str.len(tls_cfg.client_key_pem) > 0 ||
           str.len(tls_cfg.client_cert_error()) > 0 {
            self.sslcert = ""
            self.sslkey = ""
        }
        self
    }

    /// Sets the PEM root CA file path (`sslrootcert`) used to verify the server certificate.
    pub fn with_sslrootcert(take self, path: str) -> PgConfig {
        self.sslrootcert = pg_sdup(path)
        self
    }

    /// Configures mutual TLS client certificate and private key file paths (`sslcert` and `sslkey`).
    /// Ignored when `sslmode=disable`. On Unix, the key file must have private permissions (`0600`, or `0640` if owned by root).
    pub fn with_client_cert(take self, cert_path: str, key_path: str) -> PgConfig {
        self.sslcert = pg_sdup(cert_path)
        self.sslkey = pg_sdup(key_path)
        self.tls_cfg = self.tls_cfg.copy().with_client_cert_pem("", "")
        self
    }

    /// Configures mutual TLS client certificate chain and private key directly from PEM strings.
    /// Overrides any `sslcert`/`sslkey` file paths or `PGSSLCERT`/`PGSSLKEY` environment variables.
    pub fn with_client_cert_pem(take self, cert_pem: str, key_pem: str) -> PgConfig {
        self.sslcert = ""
        self.sslkey = ""
        self.tls_cfg = self.tls_cfg.copy().with_client_cert_pem(cert_pem, key_pem)
        self
    }

    /// Sets connection timeout in milliseconds.
    pub fn with_timeout_ms(take self, ms: i64) -> PgConfig {
        self.timeout_ms = ms
        self
    }

    /// Sets `sslmode` (`SSL_DISABLE`, `SSL_PREFER`, `SSL_REQUIRE`, `SSL_VERIFY_CA`, `SSL_VERIFY_FULL`).
    pub fn with_sslmode(take self, mode: i64) -> PgConfig {
        self.sslmode = mode
        self
    }

    /// Sets the SCRAM channel binding policy ("disable", "prefer", or "require").
    pub fn with_channel_binding(take self, policy: str) -> PgConfig {
        self.channel_binding = pg_sdup(policy)
        self
    }

    /// Sets the `.pgpass` file path (`passfile`).
    pub fn with_passfile(take self, path: str) -> PgConfig {
        self.passfile = pg_sdup(path)
        self
    }

    /// Sets PostgreSQL server startup options (`options` / `PGOPTIONS`).
    pub fn with_options(take self, opts: str) -> PgConfig {
        self.options = pg_sdup(opts)
        self
    }

    /// Configures TCP keepalives (`enable`, `idle_sec`, `interval_sec`, `count`).
    pub fn with_keepalives(take self, enable: bool, idle_sec: i64, interval_sec: i64, count: i64) -> PgConfig {
        self.keepalives = if enable { 1 } else { 0 }
        self.keepalives_idle = idle_sec
        self.keepalives_interval = interval_sec
        self.keepalives_count = count
        self
    }

    /// Sets multi-host load balancing mode ("disable" or "random").
    pub fn with_load_balance_hosts(take self, mode: str) -> PgConfig {
        self.load_balance_hosts = pg_sdup(mode)
        self
    }
}

// ===========================================================================
// 4. Flat-Arena Result Set (`PgRows`), Notifications & Server Notices
// ===========================================================================

/// Asynchronous PostgreSQL `NoticeResponse` (`RAISE NOTICE`, warnings, info).
pub struct PgNotice {
    pub valid: bool,
    pub sev: str,
    pub code: str,
    pub msg: str,
    pub det: str,
    pub hnt: str,
}

impl PgNotice {
    pub fn is_valid(self) -> bool { self.valid }
    pub fn severity(self) -> ref str of(self) { self.sev }
    pub fn sqlstate(self) -> ref str of(self) { self.code }
    pub fn message(self) -> ref str of(self) { self.msg }
    pub fn detail(self) -> ref str of(self) { self.det }
    pub fn hint(self) -> ref str of(self) { self.hnt }
}

fn pg_notice_empty() -> PgNotice {
    PgNotice { valid: false, sev: "", code: "", msg: "", det: "", hnt: "" }
}

/// Real-time PostgreSQL `LISTEN` / `NOTIFY` asynchronous notification payload.
pub struct PgNotify {
    pub valid: bool,
    pub backend_pid: i64,
    pub chan: str,
    pub data: str,
}

impl PgNotify {
    pub fn is_valid(self) -> bool { self.valid }
    pub fn pid(self) -> i64 { self.backend_pid }
    pub fn channel(self) -> ref str of(self) { self.chan }
    pub fn payload(self) -> ref str of(self) { self.data }
}

fn pg_notify_empty() -> PgNotify {
    PgNotify { valid: false, backend_pid: 0, chan: "", data: "" }
}

/// Materialized flat-arena PostgreSQL result set (3 contiguous buffers for all rows & cells,
/// binary-decoded straight from wire frames with zero per-row or per-cell heap allocations).
pub struct PgRows {
    pub nrows: i64,
    pub ncols: i64,
    pub affected: i64,
    pub col_names: StrVec,
    pub col_oids: Vec[i64],
    pub col_name_map: StrMap,
    pub vals: Vec[i64],
    pub tags: Bytes,
    pub slab: Bytes,
}

fn pg_rows_empty() -> PgRows {
    PgRows {
        nrows: 0, ncols: 0, affected: 0,
        col_names: StrVec.new(), col_oids: Vec.new(), col_name_map: StrMap.new(),
        vals: Vec.new(), tags: Bytes.new(), slab: Bytes.new(),
    }
}

fn pg_rows_with_meta(names: StrVec, oids: Vec[i64], cap_rows: i64) -> PgRows {
    let nc = names.len()
    var own_names = StrVec.with_capacity(nc)
    var own_oids = Vec.with_capacity(nc)
    var cmap = StrMap.with_capacity(if nc < 8 { 8 } else { nc * 2 })
    var i: i64 = 0
    while i < nc {
        let nm = names.get(i)
        own_names.push(nm)
        own_oids.push(if i < oids.len() { oids[i] } else { 0 })
        let low = str.to_lower(nm)
        if !cmap.contains(low) { cmap.insert(low, i) }
        i += 1
    }
    let cr = if cap_rows < 4 { 4 } else { cap_rows }
    let cells = cr * (if nc > 0 { nc } else { 1 })
    PgRows {
        nrows: 0, ncols: nc, affected: 0,
        col_names: own_names, col_oids: own_oids, col_name_map: cmap,
        vals: Vec.with_capacity(cells),
        tags: Bytes.with_capacity(cells),
        slab: Bytes.with_capacity(cr * 16),
    }
}

fn pg_array_element(oid: i64) -> i64 {
    if oid == OID_INT4_ARRAY { return OID_INT4 }
    if oid == OID_TEXT_ARRAY { return OID_TEXT }
    if oid == OID_INT8_ARRAY { return OID_INT8 }
    if oid == OID_INT2_ARRAY { return OID_INT2 }
    if oid == OID_BOOL_ARRAY { return OID_BOOL }
    if oid == OID_BYTEA_ARRAY { return OID_BYTEA }
    if oid == OID_CHAR_ARRAY { return OID_CHAR }
    if oid == OID_NAME_ARRAY { return OID_NAME }
    if oid == OID_BPCHAR_ARRAY { return OID_BPCHAR }
    if oid == OID_VARCHAR_ARRAY { return OID_VARCHAR }
    if oid == OID_FLOAT4_ARRAY { return OID_FLOAT4 }
    if oid == OID_FLOAT8_ARRAY { return OID_FLOAT8 }
    if oid == OID_OID_ARRAY { return OID_OID }
    if oid == OID_NUMERIC_ARRAY { return OID_NUMERIC }
    if oid == OID_UUID_ARRAY { return OID_UUID }
    if oid == OID_JSON_ARRAY { return OID_JSON }
    if oid == OID_JSONB_ARRAY { return OID_JSONB }
    if oid == OID_DATE_ARRAY { return OID_DATE }
    if oid == OID_TIME_ARRAY { return OID_TIME }
    if oid == OID_TIMESTAMP_ARRAY { return OID_TIMESTAMP }
    if oid == OID_TIMESTAMPTZ_ARRAY { return OID_TIMESTAMPTZ }
    if oid == OID_INTERVAL_ARRAY { return OID_INTERVAL }
    if oid == OID_TIMETZ_ARRAY { return OID_TIMETZ }
    if oid == OID_INET_ARRAY { return OID_INET }
    if oid == OID_CIDR_ARRAY { return OID_CIDR }
    if oid == OID_MACADDR_ARRAY { return OID_MACADDR }
    if oid == OID_MACADDR8_ARRAY { return OID_MACADDR8 }
    if oid == OID_MONEY_ARRAY { return OID_MONEY }
    if oid == OID_BIT_ARRAY { return OID_BIT }
    if oid == OID_VARBIT_ARRAY { return OID_VARBIT }
    if oid == OID_XML_ARRAY { return OID_XML }
    if oid == OID_POINT_ARRAY { return OID_POINT }
    if oid == OID_LSEG_ARRAY { return OID_LSEG }
    if oid == OID_PATH_ARRAY { return OID_PATH }
    if oid == OID_BOX_ARRAY { return OID_BOX }
    if oid == OID_POLYGON_ARRAY { return OID_POLYGON }
    if oid == OID_LINE_ARRAY { return OID_LINE }
    if oid == OID_CIRCLE_ARRAY { return OID_CIRCLE }
    if oid == OID_INT4RANGE_ARRAY { return OID_INT4RANGE }
    if oid == OID_NUMRANGE_ARRAY { return OID_NUMRANGE }
    if oid == OID_TSRANGE_ARRAY { return OID_TSRANGE }
    if oid == OID_TSTZRANGE_ARRAY { return OID_TSTZRANGE }
    if oid == OID_DATERANGE_ARRAY { return OID_DATERANGE }
    if oid == OID_INT8RANGE_ARRAY { return OID_INT8RANGE }
    0
}

/// Owned array in row-major order. Accessors take zero-based flat indexes.
/// dimensions and lower_bounds retain the original PostgreSQL subscripts.
pub struct PgArray {
    pub element_oid: i64,
    pub dimensions: Vec[i64],
    pub lower_bounds: Vec[i64],
    refs: Vec[i64],
    data: Bytes,
    raw_bytea: bool,
}

impl PgArray {
    /// Construct an empty array using an element OID such as OID_TEXT.
    pub fn new(element_oid: i64) -> PgArray {
        var a = pg_empty_array()
        a.element_oid = element_oid
        a
    }

    fn grow(mut self) -> bool {
        if !self.is_valid() || self.dimensions.len() > 1 || self.len() >= 0x07ffffff { return false }
        if !pg_array_shape(self.dimensions, self.lower_bounds, self.len()) { return false }
        if self.dimensions.len() == 1 && self.lower_bounds[0] >= 2147483647 - self.len() { return false }
        if self.dimensions.len() == 0 {
            self.dimensions.push(0)
            self.lower_bounds.push(1)
        }
        self.dimensions[0] += 1
        true
    }

    /// Append a non-null element in its PostgreSQL text representation.
    /// Build values in row-major order before calling reshape().
    pub fn push_str(mut self, value: str) -> bool {
        let n = str.len(value)
        if n > PG_BIND_LIMIT - self.data.len() || !str.is_valid_utf8(value) || !self.grow() { return false }
        if self.raw_bytea && self.element_oid == OID_BYTEA {
            let raw = pg_bytea_text(Bytes.from_str(value), 0, n)
            let off = self.data.len()
            self.data.push_bytes(raw)
            self.refs.push(pg_pack_ref(off, raw.len()))
            return true
        }
        self.refs.push(pg_pack_ref(self.data.len(), n))
        pg_bytes_push_str_len(mut self.data, value, n)
        true
    }

    /// Append a non-null integer element.
    pub fn push_i64(mut self, value: i64) -> bool {
        self.push_str(str.from_i64(value))
    }

    /// Append a non-null floating-point element.
    pub fn push_f64(mut self, value: f64) -> bool {
        if math.is_nan(value) { return self.push_str("NaN") }
        if math.is_inf(value) { return self.push_str(if value < 0.0 { "-Infinity" } else { "Infinity" }) }
        self.push_str(str.from_f64(value, -1))
    }

    /// Append a non-null boolean element.
    pub fn push_bool(mut self, value: bool) -> bool {
        self.push_str(if value { "t" } else { "f" })
    }

    /// Append a non-null binary BYTEA element directly without hex escaping.
    pub fn push_bytes(mut self, value: Bytes) -> bool {
        if self.element_oid == OID_BYTEA && self.len() == 0 { self.raw_bytea = true }
        if self.raw_bytea && self.element_oid == OID_BYTEA {
            let n = value.len()
            if n > PG_BIND_LIMIT - self.data.len() || !self.grow() { return false }
            let off = self.data.len()
            self.data.push_bytes(value)
            self.refs.push(pg_pack_ref(off, n))
            return true
        }
        self.push_str(str.concat("\\x", enc.hex_encode_bytes(value)))
    }

    /// Append a non-null DateTime element formatted for DATE, TIMESTAMP or TIMESTAMPTZ.
    pub fn push_datetime(mut self, dt: DateTime) -> bool {
        if !dt.is_valid() { return false }
        if self.element_oid == OID_DATE { return self.push_str(dt.to_date_str()) }
        var sb = Bytes.with_capacity(36)
        var secs = dt.to_unix_sec() - 946684800
        if self.element_oid != OID_TIMESTAMPTZ { secs += dt.offset_secs }
        let us = secs * 1000000 + (dt.nanos / 1000)
        pg_format_timestamp_into(us, self.element_oid == OID_TIMESTAMPTZ, mut sb)
        self.push_str(sb.to_str())
    }

    pub fn push_null(mut self) -> bool {
        if !self.grow() { return false }
        self.refs.push(-1)
        true
    }

    /// Change dimensions and lower bounds without changing the flat values.
    /// Invalid sizes leave the shape unchanged.
    pub fn reshape(mut self, sizes: Vec[i64], lower: Vec[i64]) -> bool {
        if !self.is_valid() || !pg_array_shape(sizes, lower, self.len()) { return false }
        var dims = Vec.with_capacity(sizes.len())
        var bounds = Vec.with_capacity(lower.len())
        for i in 0..sizes.len() { dims.push(sizes[i]); bounds.push(lower[i]) }
        self.dimensions = take dims
        self.lower_bounds = take bounds
        true
    }

    /// False for NULL, unsupported types and malformed arrays. '{}' is valid.
    pub fn is_valid(self) -> bool { self.element_oid != 0 }
    pub fn len(self) -> i64 { self.refs.len() }
    pub fn is_null(self, i: i64) -> bool {
        i < 0 || i >= self.refs.len() || self.refs[i] == -1
    }
    /// Exact text after array unescaping. Use is_null to distinguish empty strings.
    pub fn str(self, i: i64) -> str {
        if self.is_null(i) { return "" }
        let v = self.refs[i]
        if self.raw_bytea && self.element_oid == OID_BYTEA {
            return str.concat("\\x", enc.hex_encode_bytes(self.data.slice_copy(pg_ref_off(v), pg_ref_len(v))))
        }
        self.data.slice_str(pg_ref_off(v), pg_ref_len(v))
    }
    /// Raw bytes for BYTEA elements, otherwise the UTF-8 text bytes.
    pub fn bytes(self, i: i64) -> Bytes {
        if self.is_null(i) { return Bytes.new() }
        let v = self.refs[i]
        if self.element_oid == OID_BYTEA && !self.raw_bytea {
            return pg_bytea_text(self.data, pg_ref_off(v), pg_ref_len(v))
        }
        self.data.slice_copy(pg_ref_off(v), pg_ref_len(v))
    }
    pub fn i64(self, i: i64) -> i64 {
        if self.is_null(i) { return 0 }
        let v = self.refs[i]
        self.data.slice_parse_i64(pg_ref_off(v), pg_ref_len(v))
    }
    pub fn f64(self, i: i64) -> f64 { str.parse_f64_or(self.str(i), 0.0) }
    pub fn bool(self, i: i64) -> bool {
        let s = self.str(i)
        s == "t" || s == "true" || s == "1"
    }
}

fn pg_array_shape(sizes: Vec[i64], lower: Vec[i64], count: i64) -> bool {
    if sizes.len() > 6 || sizes.len() != lower.len() { return false }
    if sizes.len() == 0 { return count == 0 }
    var cells = 1
    for i in 0..sizes.len() {
        let n = sizes[i]
        if n <= 0 || n > count / cells || lower[i] < -2147483648 || lower[i] > 2147483647 - n { return false }
        cells *= n
    }
    cells == count
}

// PostgreSQL array_in accepts quoted elements for every supported type.
// Always quote non-NULL values so delimiters and the string "NULL" survive.
fn pg_array_write(mut out: Bytes, a: PgArray, depth: i64, start: i64, limit: i64) -> i64 {
    if out.len() > limit - 2 { return -1 }
    out.push(123)
    var pos = start
    let n = if depth < a.dimensions.len() { a.dimensions[depth] } else { 0 }
    for i in 0..n {
        if i > 0 { out.push(44) }
        if depth + 1 < a.dimensions.len() {
            pos = pg_array_write(mut out, a, depth + 1, pos, limit)
            if pos < 0 { return -1 }
        } else {
            let v = a.refs[pos]
            if v == -1 { out.push_str("NULL") }
            else {
                let off = pg_ref_off(v)
                let end = off + pg_ref_len(v)
                if pg_ref_len(v) > limit - out.len() - 2 { return -1 }
                out.push(34)
                var run = off
                for j in off..end {
                    let ch = a.data[j]
                    if ch == 34 || ch == 92 {
                        out.push_bytes_slice(a.data, run, j - run)
                        if out.len() > limit - (end - j) - 2 { return -1 }
                        out.push(92)
                        run = j
                    }
                }
                out.push_bytes_slice(a.data, run, end - run)
                out.push(34)
            }
            pos += 1
        }
        if out.len() >= limit { return -1 }
    }
    out.push(125)
    pos
}

fn pg_empty_array() -> PgArray {
    PgArray { element_oid: 0, dimensions: Vec.new(), lower_bounds: Vec.new(),
              refs: Vec.new(), data: Bytes.new(), raw_bytea: false }
}

// Decode PostgreSQL binary array wire format (`ndim`, `has_null`, `elem_oid`, dims, elems).
fn pg_read_binary_array(b: Bytes, start: i64, n: i64) -> PgArray {
    if n < 12 || start < 0 || start + n > b.len() { return pg_empty_array() }
    let ndim = b.read_u32_be(start)
    let elem = b.read_u32_be(start + 8)
    if ndim > 6 || elem == 0 { return pg_empty_array() }
    let hdr_end = start + 12 + ndim * 8
    let end = start + n
    if hdr_end > end { return pg_empty_array() }
    var a = pg_empty_array()
    a.element_oid = elem
    a.raw_bytea = elem == OID_BYTEA
    if ndim == 0 {
        return if hdr_end == end { a } else { pg_empty_array() }
    }
    var total: i64 = 1
    for d in 0..ndim {
        var dim = b.read_u32_be(start + 12 + d * 8)
        if dim >= 0x80000000 { dim -= 0x100000000 }
        var lb = b.read_u32_be(start + 16 + d * 8)
        if lb >= 0x80000000 { lb -= 0x100000000 }
        if dim <= 0 || dim > 0x07ffffff / total { return pg_empty_array() }
        a.dimensions.push(dim)
        a.lower_bounds.push(lb)
        total *= dim
    }
    if !pg_array_shape(a.dimensions, a.lower_bounds, total) { return pg_empty_array() }
    a.refs = Vec.with_capacity(total)
    a.data = Bytes.with_capacity(if end - hdr_end > 64 { end - hdr_end } else { 64 })
    var p = hdr_end
    for i in 0..total {
        if p + 4 > end { return pg_empty_array() }
        let elen = b.read_u32_be(p)
        p += 4
        if elen == 0xffffffff {
            a.refs.push(-1)
        } else {
            if elen > end - p { return pg_empty_array() }
            let off = a.data.len()
            if a.raw_bytea {
                if elen > 0 { a.data.push_bytes_slice(b, p, elen) }
            } else {
                pg_format_binary_elem_text(b, p, elen, elem, mut a.data)
            }
            a.refs.push(pg_pack_ref(off, a.data.len() - off))
            p += elen
        }
    }
    if p != end { return pg_empty_array() }
    a
}

fn pg_array_to_text_str(a: PgArray) -> str {
    if !a.is_valid() { return "" }
    var out = Bytes.with_capacity(a.data.len() + a.len() * 4 + 16)
    var explicit = false
    for lo in a.lower_bounds { if lo != 1 { explicit = true; break } }
    if explicit {
        for i in 0..a.dimensions.len() {
            let lo = a.lower_bounds[i]
            out.push(91)
            pg_push_u_i64(mut out, lo)
            out.push(58)
            pg_push_u_i64(mut out, lo + a.dimensions[i] - 1)
            out.push(93)
        }
        out.push(61)
    }
    if pg_array_write(mut out, a, 0, 0, PG_BIND_LIMIT) < 0 { return "" }
    out.to_str()
}

fn pg_binary_elem_json(mut sb: StringBuilder, b: Bytes, p: i64, n: i64, oid: i64, mut tmp: Bytes) {
    if oid == OID_INT4 && n == 4 {
        var v = b.read_u32_be(p)
        if v >= 0x80000000 { v -= 0x100000000 }
        sb.push_i64(v)
    } else if oid == OID_INT8 && n == 8 {
        sb.push_i64(b.read_u64_be(p))
    } else if oid == OID_INT2 && n == 2 {
        var v = b.read_u16_be(p)
        if v >= 32768 { v -= 65536 }
        sb.push_i64(v)
    } else if oid == OID_OID && n == 4 {
        sb.push_i64(b.read_u32_be(p))
    } else if oid == OID_FLOAT8 && n == 8 {
        json.write_f64(mut sb, math.f64_from_bits(b.read_u64_be(p)))
    } else if oid == OID_FLOAT4 && n == 4 {
        json.write_f64(mut sb, math.f32_from_bits(b.read_u32_be(p)))
    } else if oid == OID_BOOL && n >= 1 {
        sb.push_str(if b[p] != 0 { "true" } else { "false" })
    } else if oid == OID_JSON {
        sb.push_bytes_slice(b, p, n)
    } else if oid == OID_JSONB && n >= 1 {
        sb.push_bytes_slice(b, p + 1, n - 1)
    } else if oid == OID_BYTEA {
        sb.push_byte(34)
        sb.push_str(enc.base64_encode_bytes(b.slice_copy(p, n)))
        sb.push_byte(34)
    } else if oid == OID_NUMERIC {
        if n >= 6 && b.read_u16_be(p + 4) >= 0xC000 {
            sb.push_str("null")
        } else {
            tmp.clear()
            pg_format_numeric_into(b, p, n, mut tmp)
            sb.push_bytes_slice(tmp, 0, tmp.len())
        }
    } else if oid == OID_TEXT || oid == OID_VARCHAR || oid == OID_BPCHAR || oid == OID_NAME || oid == OID_XML || oid == OID_CHAR {
        json_push_escaped(mut sb, b, p, n)
    } else {
        tmp.clear()
        pg_format_binary_elem_text(b, p, n, oid, mut tmp)
        json_push_escaped(mut sb, tmp, 0, tmp.len())
    }
}

fn pg_binary_array_json_level(mut sb: StringBuilder, b: Bytes, dims: Vec[i64], depth: i64, mut pos: i64, end: i64, elem: i64, mut tmp: Bytes) -> i64 {
    sb.push_byte(91)
    let cnt = dims[depth]
    var p = pos
    for i in 0..cnt {
        if i > 0 { sb.push_byte(44) }
        if depth + 1 < dims.len() {
            p = pg_binary_array_json_level(mut sb, b, dims, depth + 1, mut p, end, elem, mut tmp)
            if p < 0 { return -1 }
        } else {
            if p + 4 > end { return -1 }
            let elen = b.read_u32_be(p); p += 4
            if elen == 0xffffffff {
                sb.push_str("null")
            } else {
                if elen > end - p { return -1 }
                pg_binary_elem_json(mut sb, b, p, elen, elem, mut tmp)
                p += elen
            }
        }
    }
    sb.push_byte(93)
    p
}

fn pg_binary_array_json(mut sb: StringBuilder, b: Bytes, start: i64, n: i64) {
    if n < 12 || start < 0 || start + n > b.len() { sb.push_str("null"); return }
    let ndim = b.read_u32_be(start)
    let elem = b.read_u32_be(start + 8)
    if ndim == 0 { sb.push_str("[]"); return }
    if ndim > 6 || 12 + ndim * 8 > n { sb.push_str("null"); return }
    var dims = Vec.with_capacity(ndim)
    for d in 0..ndim {
        let dim = b.read_u32_be(start + 12 + d * 8)
        if dim == 0 || dim >= 0x80000000 { sb.push_str("null"); return }
        dims.push(dim)
    }
    var tmp = Bytes.with_capacity(64)
    var pos = start + 12 + ndim * 8
    let _ = pg_binary_array_json_level(mut sb, b, dims, 0, mut pos, start + n, elem, mut tmp)
}

// Parse canonical array_out output. PostgreSQL permits at most six dimensions.
fn pg_array_level(mut a: PgArray, b: Bytes, start: i64, end: i64, depth: i64) -> i64 {
    if depth >= 6 || start >= end || b[start] != 123 { return -1 }
    var p = start + 1
    if p >= end { return -1 }
    if depth == 0 && b[p] == 125 { return p + 1 }
    if depth == a.dimensions.len() { a.dimensions.push(0) }
    let nested = b[p] == 123
    var count: i64 = 0
    while p < end {
        if nested {
            p = pg_array_level(mut a, b, p, end, depth + 1)
            if p < 0 { return -1 }
        } else {
            if depth + 1 != a.dimensions.len() || b[p] == 123 { return -1 }
            let off = a.data.len()
            let quoted = b[p] == 34
            if quoted { p += 1 }
            while p < end {
                let ch = b[p]
                if quoted && ch == 34 { break }
                if !quoted && (ch == 44 || ch == 125) { break }
                if ch == 92 {
                    p += 1
                    if p >= end { return -1 }
                }
                a.data.push(b[p])
                p += 1
            }
            if quoted { p += 1 }
            let n = a.data.len() - off
            if !quoted && n == 0 { return -1 }
            if !quoted && n == 4 && a.data.slice_eq_str(off, n, "NULL") {
                a.data.truncate(off)
                a.refs.push(-1)
            } else {
                a.refs.push(pg_pack_ref(off, n))
            }
        }
        count += 1
        if p >= end { return -1 }
        if b[p] == 125 {
            if a.dimensions[depth] != 0 && a.dimensions[depth] != count { return -1 }
            a.dimensions[depth] = count
            return p + 1
        }
        if b[p] != 44 { return -1 }
        p += 1
    }
    -1
}

fn pg_read_array(b: Bytes, start: i64, n: i64, elem: i64) -> PgArray {
    var a = pg_empty_array()
    let end = start + n
    var p = start
    var sizes = Vec.new()
    while p < end && b[p] == 91 {
        if sizes.len() >= 6 { return pg_empty_array() }
        p += 1
        let lo = p
        if p < end && b[p] == 45 { p += 1 }
        let digits = p
        while p < end && b[p] >= 48 && b[p] <= 57 { p += 1 }
        if p == digits || p - digits > 10 || p >= end || b[p] != 58 { return pg_empty_array() }
        let lower = b.slice_parse_i64(lo, p - lo)
        if lower < -2147483648 || lower > 2147483647 { return pg_empty_array() }
        p += 1
        let hi = p
        if p < end && b[p] == 45 { p += 1 }
        let upper_digits = p
        while p < end && b[p] >= 48 && b[p] <= 57 { p += 1 }
        if p == upper_digits || p - upper_digits > 10 || p >= end || b[p] != 93 { return pg_empty_array() }
        sizes.push(b.slice_parse_i64(hi, p - hi) - lower + 1)
        a.lower_bounds.push(lower)
        p += 1
    }
    if sizes.len() > 0 {
        if p >= end || b[p] != 61 { return pg_empty_array() }
        p += 1
    }
    if pg_array_level(mut a, b, p, end, 0) != end { return pg_empty_array() }
    if sizes.len() > 0 && sizes.len() != a.dimensions.len() { return pg_empty_array() }
    var i: i64 = 0
    var total: i64 = 1
    while i < a.dimensions.len() {
        if sizes.len() == 0 { a.lower_bounds.push(1) }
        else if sizes[i] != a.dimensions[i] { return pg_empty_array() }
        total *= a.dimensions[i]
        if total > a.len() { return pg_empty_array() }
        i += 1
    }
    if !pg_array_shape(a.dimensions, a.lower_bounds, a.len()) { return pg_empty_array() }
    a.element_oid = elem
    a
}

fn pg_array_json(mut sb: StringBuilder, a: PgArray, depth: i64, start: i64) -> i64 {
    sb.push_byte(91)
    var pos = start
    var i: i64 = 0
    while depth < a.dimensions.len() && i < a.dimensions[depth] {
        if i > 0 { sb.push_byte(44) }
        if depth + 1 < a.dimensions.len() {
            pos = pg_array_json(mut sb, a, depth + 1, pos)
        } else {
            let v = a.refs[pos]
            if v == -1 { sb.push_str("null") }
            else if a.raw_bytea && a.element_oid == OID_BYTEA {
                sb.push_byte(34)
                sb.push_str(enc.base64_encode_bytes(a.data.slice_copy(pg_ref_off(v), pg_ref_len(v))))
                sb.push_byte(34)
            } else {
                pg_scalar_json(mut sb, a.data, pg_ref_off(v), pg_ref_len(v), a.element_oid)
            }
            pos += 1
        }
        i += 1
    }
    sb.push_byte(93)
    pos
}

// bytea_output is a session setting. The escape format doubles backslashes
// and represents non-printable bytes with three octal digits.
fn pg_bytea_text(b: Bytes, start: i64, n: i64) -> Bytes {
    if n >= 2 && b[start] == 92 && b[start + 1] == 120 {
        return enc.hex_decode(b.slice_str(start + 2, n - 2))
    }
    var out = Bytes.with_capacity(n)
    var p = start
    let end = start + n
    while p < end {
        if b[p] != 92 {
            out.push(b[p])
        } else if p + 1 < end && b[p + 1] == 92 {
            out.push(92)
            p += 1
        } else if p + 3 < end && b[p + 1] >= 48 && b[p + 1] <= 51 &&
                  b[p + 2] >= 48 && b[p + 2] <= 55 && b[p + 3] >= 48 && b[p + 3] <= 55 {
            out.push((b[p + 1] - 48) * 64 + (b[p + 2] - 48) * 8 + b[p + 3] - 48)
            p += 3
        } else { return Bytes.new() }
        p += 1
    }
    out
}

fn pg_scalar_json(mut sb: StringBuilder, b: Bytes, p: i64, n: i64, oid: i64) {
    if oid == OID_NUMERIC || oid == OID_FLOAT4 || oid == OID_FLOAT8 {
        // Finite server decimals are already valid JSON numbers, including scale.
        if n == 0 || b[p] == 78 || b[p] == 73 || (n > 1 && b[p] == 45 && b[p + 1] == 73) {
            sb.push_str("null")
        } else { sb.push_bytes_slice(b, p, n) }
    } else if oid == OID_INT8 || oid == OID_INT4 || oid == OID_INT2 || oid == OID_OID || oid == OID_JSON || oid == OID_JSONB {
        sb.push_bytes_slice(b, p, n)
    } else if oid == OID_BOOL {
        sb.push_str(if n > 0 && b[p] == 116 { "true" } else { "false" })
    } else if oid == OID_BYTEA {
        sb.push_byte(34)
        sb.push_str(enc.base64_encode_bytes(pg_bytea_text(b, p, n)))
        sb.push_byte(34)
    } else {
        json_push_escaped(mut sb, b, p, n)
    }
}

fn pg_text_json(mut sb: StringBuilder, b: Bytes, p: i64, n: i64, oid: i64) {
    if oid == OID_TEXT || oid == OID_VARCHAR || oid == OID_BPCHAR || oid == OID_NAME || oid == OID_UUID {
        json_push_escaped(mut sb, b, p, n)
        return
    }
    let elem = pg_array_element(oid)
    if elem == 0 { pg_scalar_json(mut sb, b, p, n, oid); return }
    let a = pg_read_array(b, p, n, elem)
    if !a.is_valid() { sb.push_str("null"); return }
    let _ = pg_array_json(mut sb, a, 0, 0)
}

impl PgRows {
    /// Returns the number of rows returned by the query.
    @inline
    pub fn len(self) -> i64 { self.nrows }

    /// Returns `true` if zero rows were returned.
    @inline
    pub fn is_empty(self) -> bool { self.nrows == 0 }

    /// Returns the number of columns per row.
    @inline
    pub fn col_count(self) -> i64 { self.ncols }

    /// Returns affected row count reported by `CommandComplete` (e.g. `INSERT 0 5` -> `5`).
    @inline
    pub fn rows_affected(self) -> i64 { self.affected }

    /// Returns column name at 0-based index `col`.
    pub fn col_name(self, col: i64) -> str {
        if col < 0 || col >= self.ncols { return "" }
        self.col_names.get(col)
    }

    /// Returns PostgreSQL type OID of column `col`.
    @inline
    pub fn col_oid(self, col: i64) -> i64 {
        if col < 0 || col >= self.col_oids.len() { return 0 }
        self.col_oids[col]
    }

    /// Returns the 0-based index of the first column matching `name` (ASCII case-insensitive), or `-1`.
    pub fn col_index(self, name: str) -> i64 {
        let low = str.to_lower(name)
        if self.col_name_map.len() > 0 {
            return self.col_name_map.get_or(low, -1)
        }
        // Small prepared results skip the map. PostgreSQL usually sends lowercase names.
        let n = str.len(low)
        var i: i64 = 0
        while i < self.ncols {
            let col = self.col_names.get(i)
            if str.len(col) == n && (str.eq(col, low) || str.eq(str.to_lower(col), low)) { return i }
            i += 1
        }
        -1
    }

    /// Returns decoded value type tag (`PG_NULL..PG_BYTES`) at `(row, col)`.
    @inline
    pub fn col_type(self, row: i64, col: i64) -> i64 {
        if hint.unlikely(row < 0 || row >= self.nrows || col < 0 || col >= self.ncols) { return PG_NULL }
        self.tags[row * self.ncols + col]
    }

    /// Returns `true` if cell `(row, col)` is `NULL`.
    @inline
    pub fn is_null(self, row: i64, col: i64) -> bool {
        self.col_type(row, col) == PG_NULL
    }

    /// Reads cell `(row, col)` as `i64` (1-load fast path for binary `INT2/4/8`/`OID`/`TIMESTAMP`!).
    @inline
    pub fn i64(self, row: i64, col: i64) -> i64 {
        if hint.unlikely(row < 0 || row >= self.nrows || col < 0 || col >= self.ncols) { return 0 }
        let idx = row * self.ncols + col
        let t = self.tags[idx]
        if hint.likely(t == PG_INT || t == PG_BOOL) { return self.vals[idx] }
        if t == PG_FLOAT { return math.f64_from_bits(self.vals[idx]) as i64 }
        if t == PG_TEXT {
            let v = self.vals[idx]
            return self.slab.slice_parse_i64(pg_ref_off(v), pg_ref_len(v))
        }
        0
    }

    /// Alias for `rows.i64(row, col)`.
    @inline
    pub fn at_i64(self, row: i64, col: i64) -> i64 { self.i64(row, col) }

    /// Reads cell `(row, col)` as `f64` (1-load fast path for binary `FLOAT4/8`!).
    @inline
    pub fn f64(self, row: i64, col: i64) -> f64 {
        if hint.unlikely(row < 0 || row >= self.nrows || col < 0 || col >= self.ncols) { return 0.0 }
        let idx = row * self.ncols + col
        let t = self.tags[idx]
        if hint.likely(t == PG_FLOAT) { return math.f64_from_bits(self.vals[idx]) }
        if t == PG_INT { return self.vals[idx] as f64 }
        if t == PG_TEXT {
            let v = self.vals[idx]
            return str.parse_f64_or(self.slab.slice_str(pg_ref_off(v), pg_ref_len(v)), 0.0)
        }
        0.0
    }

    /// Alias for `rows.f64(row, col)`.
    @inline
    pub fn at_f64(self, row: i64, col: i64) -> f64 { self.f64(row, col) }

    /// Reads cell `(row, col)` as `bool`.
    @inline
    pub fn bool(self, row: i64, col: i64) -> bool {
        if hint.unlikely(row < 0 || row >= self.nrows || col < 0 || col >= self.ncols) { return false }
        let idx = row * self.ncols + col
        let t = self.tags[idx]
        if t == PG_BOOL || t == PG_INT { return self.vals[idx] != 0 }
        if t == PG_TEXT {
            let v = self.vals[idx]
            let off = pg_ref_off(v); let ln = pg_ref_len(v)
            if ln > 0 {
                let c0 = self.slab[off]
                return c0 == 116 || c0 == 84 || c0 == 49 // 't', 'T', '1'
            }
        }
        false
    }

    /// Alias for `rows.bool(row, col)`.
    @inline
    pub fn at_bool(self, row: i64, col: i64) -> bool { self.bool(row, col) }

    /// Reads cell `(row, col)` as UTF-8 `str`.
    pub fn str(self, row: i64, col: i64) -> str {
        if hint.unlikely(row < 0 || row >= self.nrows || col < 0 || col >= self.ncols) { return "" }
        let idx = row * self.ncols + col
        let t = self.tags[idx]
        if t == PG_TEXT {
            let v = self.vals[idx]
            return self.slab.slice_str(pg_ref_off(v), pg_ref_len(v))
        }
        if t == PG_BYTES {
            let v = self.vals[idx]
            let oid = self.col_oid(col)
            if pg_array_element(oid) != 0 {
                return pg_array_to_text_str(pg_read_binary_array(self.slab, pg_ref_off(v), pg_ref_len(v)))
            }
            return self.slab.slice_str(pg_ref_off(v), pg_ref_len(v))
        }
        if t == PG_INT {
            let v = self.vals[idx]
            let oid = self.col_oid(col)
            if oid == OID_DATE { return pg_format_date_str(v) }
            if oid == OID_TIMESTAMP { return pg_format_timestamp_str(v, false) }
            if oid == OID_TIMESTAMPTZ { return pg_format_timestamp_str(v, true) }
            return str.from_i64(v)
        }
        if t == PG_FLOAT { return str.from_f64(math.f64_from_bits(self.vals[idx]), -1) }
        if t == PG_BOOL { return if self.vals[idx] != 0 { "true" } else { "false" } }
        ""
    }

    /// Alias for `rows.str(row, col)`.
    pub fn at_str(self, row: i64, col: i64) -> str { self.str(row, col) }

    /// Exact NUMERIC text, including trailing zeros and nonfinite values.
    /// Returns "" for NULL or non-NUMERIC cells.
    pub fn numeric(self, row: i64, col: i64) -> str {
        if self.col_oid(col) != OID_NUMERIC { return "" }
        self.str(row, col)
    }

    pub fn get_numeric(self, row: i64, name: str) -> str {
        self.numeric(row, self.col_index(name))
    }

    /// Decode a built-in array on demand, preserving SQL NULL elements.
    pub fn array(self, row: i64, col: i64) -> PgArray {
        let t = self.col_type(row, col)
        let elem = pg_array_element(self.col_oid(col))
        if elem == 0 { return pg_empty_array() }
        if t == PG_BYTES {
            let v = self.vals[row * self.ncols + col]
            return pg_read_binary_array(self.slab, pg_ref_off(v), pg_ref_len(v))
        }
        if t == PG_TEXT {
            let v = self.vals[row * self.ncols + col]
            return pg_read_array(self.slab, pg_ref_off(v), pg_ref_len(v), elem)
        }
        pg_empty_array()
    }

    pub fn get_array(self, row: i64, name: str) -> PgArray {
        self.array(row, self.col_index(name))
    }

    /// DATE at midnight, TIMESTAMP as wall time or TIMESTAMPTZ in UTC.
    /// Text queries require ISO DateStyle. NULL and infinities return invalid.
    pub fn datetime(self, row: i64, col: i64) -> DateTime {
        let oid = self.col_oid(col)
        if oid != OID_DATE && oid != OID_TIMESTAMP && oid != OID_TIMESTAMPTZ { return DateTime.invalid() }
        if self.is_null(row, col) { return DateTime.invalid() }
        if self.col_type(row, col) == PG_TEXT {
            return DateTime.parse_iso8601(self.str(row, col)).to_utc()
        }
        let v = self.i64(row, col)
        // PostgreSQL's epoch is 2000-01-01, 946684800 seconds after Unix.
        if oid == OID_DATE {
            if v == -2147483648 || v == 2147483647 { return DateTime.invalid() }
            return DateTime.from_unix_sec(946684800 + v * 86400)
        }
        if v == -9223372036854775807 - 1 || v == 9223372036854775807 { return DateTime.invalid() }
        var secs = v / 1000000
        var micros = v % 1000000
        if micros < 0 { secs -= 1; micros += 1000000 }
        var dt = DateTime.from_unix_sec(946684800 + secs)
        dt.nanos = micros * 1000
        dt
    }

    pub fn get_datetime(self, row: i64, name: str) -> DateTime {
        self.datetime(row, self.col_index(name))
    }

    /// Zero-allocation string equality comparison against cell `(row, col)`.
    @inline
    pub fn str_eq(self, row: i64, col: i64, expected: str) -> bool {
        if hint.unlikely(row < 0 || row >= self.nrows || col < 0 || col >= self.ncols) { return false }
        let idx = row * self.ncols + col
        let t = self.tags[idx]
        if t != PG_TEXT && t != PG_BYTES { return false }
        let v = self.vals[idx]
        self.slab.slice_eq_str(pg_ref_off(v), pg_ref_len(v), expected)
    }

    /// Reads cell `(row, col)` as owned `Bytes` (`BYTEA` raw bytes or UTF-8 bytes).
    pub fn bytes(self, row: i64, col: i64) -> Bytes {
        if hint.unlikely(row < 0 || row >= self.nrows || col < 0 || col >= self.ncols) { return Bytes.new() }
        let idx = row * self.ncols + col
        let t = self.tags[idx]
        if t == PG_BYTES || t == PG_TEXT {
            let v = self.vals[idx]
            return self.slab.slice_copy(pg_ref_off(v), pg_ref_len(v))
        }
        Bytes.new()
    }

    /// Reads `i64` by column name (case-insensitive).
    pub fn get_i64(self, row: i64, name: str) -> i64 {
        let c = self.col_index(name)
        if c < 0 { return 0 }
        self.i64(row, c)
    }

    /// Reads `f64` by column name (case-insensitive).
    pub fn get_f64(self, row: i64, name: str) -> f64 {
        let c = self.col_index(name)
        if c < 0 { return 0.0 }
        self.f64(row, c)
    }

    /// Reads `bool` by column name (case-insensitive).
    pub fn get_bool(self, row: i64, name: str) -> bool {
        let c = self.col_index(name)
        if c < 0 { return false }
        self.bool(row, c)
    }

    /// Reads `str` by column name (case-insensitive).
    pub fn get_str(self, row: i64, name: str) -> str {
        let c = self.col_index(name)
        if c < 0 { return "" }
        self.str(row, c)
    }

    /// Reads `Bytes` by column name (case-insensitive).
    pub fn get_bytes(self, row: i64, name: str) -> Bytes {
        let c = self.col_index(name)
        if c < 0 { return Bytes.new() }
        self.bytes(row, c)
    }

    /// Returns `true` if named column in `row` is `NULL`.
    pub fn get_is_null(self, row: i64, name: str) -> bool {
        let c = self.col_index(name)
        if c < 0 { return true }
        self.is_null(row, c)
    }

    /// Extracts an entire `i64` column into a contiguous `Vec[i64]`.
    pub fn col_i64_vec(self, col: i64) -> Vec[i64] {
        var out = Vec.with_capacity(self.nrows)
        if col < 0 || col >= self.ncols { return out }
        let nc = self.ncols
        var r: i64 = 0
        while r < self.nrows {
            let idx = r * nc + col
            if hint.likely(self.tags[idx] == PG_INT) { out.push(self.vals[idx]) }
            else { out.push(self.i64(r, col)) }
            r += 1
        }
        out
    }

    /// Extracts an entire string column into a `StrVec`.
    pub fn col_str_vec(self, col: i64) -> StrVec {
        var out = StrVec.with_capacity(self.nrows)
        if col < 0 || col >= self.ncols { return out }
        var r: i64 = 0
        while r < self.nrows { out.push(self.str(r, col)); r += 1 }
        out
    }

    /// Directly streams all rows into a compact RFC 8259 JSON array of objects (`[{...},...]`)
    /// with pre-formatted key prefixes and chunked zero-copy string escaping.
    @hot
    pub fn to_json(self) -> str {
        let nr = self.nrows
        let nc = self.ncols
        var koff = Vec.with_capacity(nc + 1)
        let kbuf = json_keys(self.col_names, 0, nc, mut koff)
        var sb = StringBuilder.with_capacity(nr * nc * 18 + 32)
        var dt_tmp = Bytes.with_capacity(36)
        sb.push_byte(91) // [
        var r: i64 = 0
        while r < nr {
            if r > 0 { sb.push_byte(44) }
            let base = r * nc
            var c: i64 = 0
            while c < nc {
                json_push_key(mut sb, kbuf, koff[c], koff[c + 1])
                let idx = base + c
                let t = self.tags[idx]
                if t == PG_INT {
                    let oid = if c < self.col_oids.len() { self.col_oids[c] } else { 0 }
                    if hint.likely(oid != OID_DATE && oid != OID_TIMESTAMP && oid != OID_TIMESTAMPTZ) {
                        sb.push_i64(self.vals[idx])
                    } else {
                        dt_tmp.clear()
                        if oid == OID_DATE { pg_format_date_into(self.vals[idx], mut dt_tmp) }
                        else { pg_format_timestamp_into(self.vals[idx], oid == OID_TIMESTAMPTZ, mut dt_tmp) }
                        sb.push_byte(34); sb.push_bytes_slice(dt_tmp, 0, dt_tmp.len()); sb.push_byte(34)
                    }
                } else if t == PG_FLOAT {
                    json.write_f64(mut sb, math.f64_from_bits(self.vals[idx]))
                } else if t == PG_BOOL {
                    sb.push_str(if self.vals[idx] != 0 { "true" } else { "false" })
                } else if t == PG_TEXT {
                    let v = self.vals[idx]
                    let oid = if c < self.col_oids.len() { self.col_oids[c] } else { 0 }
                    pg_text_json(mut sb, self.slab, pg_ref_off(v), pg_ref_len(v), oid)
                } else if t == PG_BYTES {
                    let v = self.vals[idx]
                    let oid = if c < self.col_oids.len() { self.col_oids[c] } else { 0 }
                    if pg_array_element(oid) != 0 {
                        pg_binary_array_json(mut sb, self.slab, pg_ref_off(v), pg_ref_len(v))
                    } else {
                        let b = self.slab.slice_copy(pg_ref_off(v), pg_ref_len(v))
                        sb.push_byte(34); sb.push_str(enc.base64_encode_bytes(b)); sb.push_byte(34)
                    }
                } else {
                    sb.push_str("null")
                }
                c += 1
            }
            if nc == 0 { sb.push_byte(123) }
            sb.push_byte(125) // }
            r += 1
        }
        sb.push_byte(93) // ]
        sb.finish()
    }
}

// ===========================================================================
// 5. PostgreSQL Connection & Zero-Copy Wire Protocol Engine (`PgConn`)
// ===========================================================================

// Immutable cached column metadata shared across prepared `PgRows` instances (zero per-query metadata alloc!).
struct PgRowMeta {
    pub names: StrVec,
    pub oids: Vec[i64],
    pub name_map: StrMap,
    pub dec_tags: Bytes,
    pub has_varlen: bool,
    pub empty_slab: Bytes,
    pub json_kbuf: Bytes,
    pub json_koff: Vec[i64],
}

fn pg_row_meta_build(c: PgConn, cstart: i64, ccnt: i64) -> PgRowMeta {
    var names = StrVec.with_capacity(ccnt)
    var oids = Vec.with_capacity(ccnt)
    var cmap = StrMap.with_capacity(if ccnt > 16 { ccnt * 2 } else { 0 })
    var dec_tags = Bytes.with_capacity(ccnt)
    var has_varlen = false
    for ci in 0..ccnt {
        let nm = c.stmt_col_names.get(cstart + ci)
        let oid = c.stmt_col_oids[cstart + ci]
        let fmt = c.stmt_col_fmts[cstart + ci]
        let dec = pg_oid_dec_tag(oid, fmt)
        names.push(nm)
        oids.push(oid)
        dec_tags.push(dec)
        if !pg_dec_is_fixed(dec) { has_varlen = true }
        if ccnt > 16 {
            let low = str.to_lower(nm)
            if !cmap.contains(low) { cmap.insert(low, ci) }
        }
    }
    PgRowMeta {
        names: names, oids: oids, name_map: cmap, dec_tags: dec_tags,
        has_varlen: has_varlen, empty_slab: Bytes.new(), json_kbuf: Bytes.new(), json_koff: Vec.new(),
    }
}

/// Live PostgreSQL v3.0 wire-protocol connection with optional pure-Grace TLS 1.3,
/// persistent zero-copy RX/TX buffers, prepared statement cache, pipelining, COPY IN/OUT, and LISTEN/NOTIFY.
pub struct PgConn {
    pub valid: bool,
    pub closed: bool,
    pub is_tls: bool,
    channel_bound: bool,
    pub sock: TcpStream,
    pub tls: TlsStream,
    pub cfg: PgConfig,

    // Persistent wire buffers (zero per-query malloc!)
    pub rx_buf: Bytes,
    pub rx_pos: i64,
    pub tx_buf: Bytes,

    // Backend state & rich error diagnostics
    pub tx_state: i64,       // 'I'=73 (idle), 'T'=84 (in tx), 'E'=69 (failed tx)
    pub backend_pid: i64,
    pub secret_key: i64,
    pub server_params: Dict,
    pub last_ok: bool,
    pub last_err: str,
    pub last_sqlstate: str,
    pub last_detail: str,
    pub last_hint: str,
    pub last_constraint: str,
    pub last_severity: str,
    pub last_where: str,
    pub last_position: i64,
    pub last_schema: str,
    pub last_table: str,
    pub last_column: str,
    pub last_affected: i64,

    // Connection-level Prepared Statement Cache (SoA!)
    pub stmt_seq: i64,
    pub stmt_epoch: i64,
    pub invalidate_on_ready: bool,
    pub stmt_sql_map: StrMap,     // sql -> sid (0-based)
    pub stmt_names: StrVec,       // server statement name ("g1", "g2", ...)
    pub stmt_p_start: Vec[i64],   // param_oids slice start
    pub stmt_p_count: Vec[i64],   // param count
    pub stmt_param_oids: Vec[i64],
    pub stmt_c_start: Vec[i64],   // col_names/oids/fmts slice start
    pub stmt_c_count: Vec[i64],   // col count
    pub stmt_col_names: StrVec,
    pub stmt_col_oids: Vec[i64],
    pub stmt_col_fmts: Vec[i64],
    pub stmt_generation: Vec[i64],
    pub stmt_last_rows: Vec[i64],
    stmt_last_slab: Vec[i64],
    stmt_row_meta: Vec[PgRowMeta],
    pub tmp_meta: Vec[i64],

    // Queued asynchronous LISTEN/NOTIFY notifications
    pub notify_pids: Vec[i64],
    pub notify_chans: StrVec,
    pub notify_payloads: StrVec,
    pub notify_head: i64,

    // Queued asynchronous NoticeResponse messages (bounded to 256)
    notice_sevs: StrVec,
    notice_codes: StrVec,
    notice_msgs: StrVec,
    notice_dets: StrVec,
    notice_hints: StrVec,
    notice_head: i64,

    // COPY direction and frontend message type for protocol recovery.
    pub in_copy: bool,
    pub out_copy: bool,
    pub copy_request: i64,
    copy_epoch: i64,
    pub copy_completed: bool,
    // The pipeline owns the next backend messages until ReadyForQuery.
    pub active_pipeline: bool,
    open_portals: i64,
}

fn pg_conn_empty(take cfg: PgConfig) -> PgConn {
    pg_conn_init(take cfg, true)
}

// A failed pool checkout still has a normal, inspectable connection object,
// but it never needs space for network traffic or prepared statements.
fn pg_conn_init(take cfg: PgConfig, reserve: bool) -> PgConn {
    let statements = if reserve { 32 } else { 0 }
    let columns = if reserve { 128 } else { 0 }
    PgConn {
        valid: false, closed: true, is_tls: false, channel_bound: false,
        sock: TcpStream.from_fd(-1),
        tls: TlsStream.empty(),
        cfg: take cfg,
        rx_buf: Bytes.with_capacity(if reserve { 262144 } else { 0 }),
        rx_pos: 0,
        tx_buf: Bytes.with_capacity(if reserve { 32768 } else { 0 }),
        tx_state: 73,
        backend_pid: 0, secret_key: 0,
        server_params: Dict.with_capacity(if reserve { 16 } else { 0 }),
        last_ok: false, last_err: "", last_sqlstate: "", last_detail: "",
        last_hint: "", last_constraint: "", last_severity: "", last_where: "",
        last_position: 0, last_schema: "", last_table: "", last_column: "", last_affected: 0,
        stmt_seq: 0, stmt_epoch: 0, invalidate_on_ready: false,
        stmt_sql_map: StrMap.with_capacity(statements),
        stmt_names: StrVec.with_capacity(statements),
        stmt_p_start: Vec.with_capacity(statements),
        stmt_p_count: Vec.with_capacity(statements),
        stmt_param_oids: Vec.with_capacity(if reserve { 64 } else { 0 }),
        stmt_c_start: Vec.with_capacity(statements),
        stmt_c_count: Vec.with_capacity(statements),
        stmt_col_names: StrVec.with_capacity(columns),
        stmt_col_oids: Vec.with_capacity(columns),
        stmt_col_fmts: Vec.with_capacity(columns),
        stmt_generation: Vec.with_capacity(statements),
        stmt_last_rows: Vec.with_capacity(statements),
        stmt_last_slab: Vec.with_capacity(statements),
        stmt_row_meta: Vec[PgRowMeta].with_capacity(statements),
        tmp_meta: Vec.zeroed(if reserve { 2 } else { 0 }),
        notify_pids: Vec.new(), notify_chans: StrVec.new(), notify_payloads: StrVec.new(), notify_head: 0,
        notice_sevs: StrVec.new(), notice_codes: StrVec.new(), notice_msgs: StrVec.new(),
        notice_dets: StrVec.new(), notice_hints: StrVec.new(), notice_head: 0,
        in_copy: false, out_copy: false, copy_request: 0, copy_epoch: 0, copy_completed: false, active_pipeline: false, open_portals: 0,
    }
}

@inline
fn pg_clear_err(mut c: PgConn) {
    c.last_ok = true
    c.last_err = ""
    c.last_sqlstate = ""
    c.last_detail = ""
    c.last_hint = ""
    c.last_constraint = ""
    c.last_severity = ""
    c.last_where = ""
    c.last_position = 0
    c.last_schema = ""
    c.last_table = ""
    c.last_column = ""
    c.last_affected = 0
}

fn pg_set_err(mut c: PgConn, msg: str) {
    c.last_ok = false
    c.last_err = msg
}

// Low-level buffered I/O (zero shift_front per message!)
@inline
fn pg_flush_tx(mut c: PgConn) -> bool {
    let n = c.tx_buf.len()
    if n == 0 { return true }
    let request = c.tx_buf[0]
    // A suspended portal owns the wire until close and Sync. Only its
    // Execute, Close Portal, error recovery and Terminate can run here.
    if hint.unlikely(c.open_portals > 0 && request != 69 && request != 88 &&
        request != 83 && request != 102 && !(request == 67 && n > 5 && c.tx_buf[5] == 80)) {
        c.tx_buf.clear()
        pg_set_err(mut c, "close the active PostgreSQL cursor before sending another command")
        return false
    }
    // Terminate and recovery from unexpected COPY IN remain legal.
    if hint.unlikely(c.active_pipeline && request != 88 && request != 102) {
        c.tx_buf.clear()
        pg_set_err(mut c, "drain the active PostgreSQL pipeline before sending another command")
        return false
    }
    if hint.unlikely((c.in_copy || c.out_copy) && request != 88 && !(c.in_copy && request == 100)) {
        c.tx_buf.clear()
        pg_set_err(mut c, "COPY in progress")
        return false
    }
    c.copy_completed = false
    if request != 100 && request != 99 && request != 102 { c.copy_request = request }
    let ok = if c.is_tls {
        c.tls.write_all(c.tx_buf)
    } else {
        c.sock.write_all(c.tx_buf)
    }
    c.tx_buf.clear()
    if !ok {
        c.in_copy = false
        c.out_copy = false
        pg_set_err(mut c, "pg_write_failed")
        c.valid = false
    }
    ok
}

@hot
fn pg_ensure_rx(mut c: PgConn, need: i64) -> bool {
    // Called only for incomplete headers or bodies. Keep the common path
    // entirely in the message reader.
    if c.rx_pos > 0 {
        let rem = c.rx_buf.len() - c.rx_pos
        if rem == 0 {
            c.rx_buf.clear()
            c.rx_pos = 0
        } else if c.rx_pos >= 131072 || c.rx_pos + need > 262144 {
            c.rx_buf.shift_front(c.rx_pos)
            c.rx_pos = 0
        }
    }
    while c.rx_buf.len() - c.rx_pos < need {
        let chunk = if c.is_tls { 65536 } else {
            let free = c.rx_buf.cap() - c.rx_buf.len()
            if free >= 65536 { free } else { 262144 }
        }
        let got = if c.is_tls {
            c.tls.read_into(mut c.rx_buf, chunk)
        } else {
            c.sock.read_into(mut c.rx_buf, chunk)
        }
        if got <= 0 {
            if got < 0 && c.is_tls && str.len(c.tls.last_error()) > 0 {
                pg_set_err(mut c, str.concat("pg_read_error: ", c.tls.last_error()))
            } else {
                pg_set_err(mut c, if got == 0 { "pg_connection_closed" } else { "pg_read_error" })
            }
            c.valid = false
            return false
        }
    }
    true
}

// Reads one complete PG v3 backend message header + body into `c.rx_buf`.
// Returns message type byte (`'D'`, `'C'`, `'Z'`, `'E'`, ...), or `-1` on transport error.
// Writes body start offset into `out_meta[0]` and body length (`len - 4`) into `out_meta[1]`.
@hot
@inline
fn pg_read_msg(mut c: PgConn, mut out_meta: Vec) -> i64 {
    let mtype = pg_read_msg_raw(mut c)
    if mtype < 0 { return -1 }
    out_meta[0] = c.tmp_meta[0]
    out_meta[1] = c.tmp_meta[1]
    if hint.unlikely(mtype == 71 || mtype == 72 || mtype == 87) {
        return c.copy_finish(mtype, false)
    }
    mtype
}

// Same as `pg_read_msg`, storing `(body_off, body_len)` directly in `c.tmp_meta` (zero allocation!).
@hot
@inline
fn pg_read_msg_fast(mut c: PgConn) -> i64 {
    let mtype = pg_read_msg_raw(mut c)
    if hint.unlikely(mtype == 71 || mtype == 72 || mtype == 87) {
        return c.copy_finish(mtype, false)
    }
    mtype
}

@hot
@inline
fn pg_read_msg_raw(mut c: PgConn) -> i64 {
    if hint.unlikely(c.rx_buf.len() - c.rx_pos < 5) {
        if !pg_ensure_rx(mut c, 5) { return -1 }
    }
    let p = c.rx_pos
    let mtype = c.rx_buf[p]
    let mlen = c.rx_buf.read_u32_be(p + 1)
    if hint.unlikely(mlen < 4 || mlen > 0x7FFFFFFF) {
        pg_set_err(mut c, "pg_malformed_frame")
        c.valid = false
        return -1
    }
    let total = 1 + mlen
    if hint.unlikely(c.rx_buf.len() - p < total) {
        if !pg_ensure_rx(mut c, total) { return -1 }
    }
    let p2 = c.rx_pos
    c.tmp_meta[0] = p2 + 5
    c.tmp_meta[1] = mlen - 4
    c.rx_pos = p2 + total
    // CommandComplete can arrive on a simple query, a bound statement,
    // a portal, or inside a pipeline. Retain all metadata for decoding the
    // rest of this batch, then invalidate handles at ReadyForQuery.
    if hint.unlikely(mtype == 67 && mlen > 5 && c.rx_buf[p2 + 5] == 68) {
        c.observe_command(p2 + 5, mlen - 4)
    } else if hint.unlikely(mtype == 90 && c.invalidate_on_ready) {
        c.invalidate_statements()
    }
    mtype
}

// Parse ErrorResponse ('E') or NoticeResponse ('N') fields
fn pg_parse_error_fields(mut c: PgConn, body_off: i64, body_len: i64, is_err: bool) {
    var sev = ""
    var sev_v = ""
    var code = ""
    var msg = ""
    var det = ""
    var hnt = ""
    var constr = ""
    var whr = ""
    var pos: i64 = 0
    var sch = ""
    var tbl = ""
    var col = ""
    var p = body_off
    let end = body_off + body_len
    while p < end {
        let fc = c.rx_buf[p]
        p += 1
        if fc == 0 { break }
        let nul = c.rx_buf.find_byte(0, p)
        if nul < 0 || nul > end { break }
        let val = c.rx_buf.slice_str(p, nul - p)
        if fc == 77 { msg = val }                  // 'M' message
        else if fc == 67 { code = val }            // 'C' SQLSTATE
        else if fc == 68 { det = val }             // 'D' detail
        else if fc == 72 { hnt = val }             // 'H' hint
        else if fc == 110 { constr = val }         // 'n' constraint name
        else if fc == 86 { sev_v = val }           // 'V' non-localized severity
        else if fc == 83 { sev = val }             // 'S' severity
        else if fc == 87 { whr = val }             // 'W' where
        else if fc == 80 { pos = c.rx_buf.slice_parse_i64(p, nul - p) } // 'P' position
        else if fc == 115 { sch = val }            // 's' schema
        else if fc == 116 { tbl = val }            // 't' table
        else if fc == 99 { col = val }             // 'c' column
        p = nul + 1
    }
    let final_sev = if str.len(sev_v) > 0 { sev_v } else { sev }
    if !is_err {
        // Bound unconsumed notice queue to 256 entries so long-lived connections never OOM.
        if c.notice_msgs.len() - c.notice_head >= 256 {
            c.notice_head += 1
            if c.notice_head >= 128 && c.notice_head * 2 >= c.notice_msgs.len() {
                var ns = StrVec.with_capacity(256)
                var nc = StrVec.with_capacity(256)
                var nm = StrVec.with_capacity(256)
                var nd = StrVec.with_capacity(256)
                var nh = StrVec.with_capacity(256)
                for i in c.notice_head..c.notice_msgs.len() {
                    ns.push(c.notice_sevs.get(i))
                    nc.push(c.notice_codes.get(i))
                    nm.push(c.notice_msgs.get(i))
                    nd.push(c.notice_dets.get(i))
                    nh.push(c.notice_hints.get(i))
                }
                c.notice_sevs = take ns; c.notice_codes = take nc; c.notice_msgs = take nm
                c.notice_dets = take nd; c.notice_hints = take nh; c.notice_head = 0
            }
        }
        c.notice_sevs.push(final_sev)
        c.notice_codes.push(code)
        c.notice_msgs.push(msg)
        c.notice_dets.push(det)
        c.notice_hints.push(hnt)
        return
    }
    c.last_ok = false
    c.last_err = if str.len(msg) > 0 { msg } else { "postgresql error" }
    c.last_sqlstate = code
    c.last_detail = det
    c.last_hint = hnt
    c.last_constraint = constr
    c.last_severity = final_sev
    c.last_where = whr
    c.last_position = pos
    c.last_schema = sch
    c.last_table = tbl
    c.last_column = col
}

// Handle async background messages (`'S'` ParameterStatus, `'A'` NotificationResponse, `'N'` NoticeResponse)
fn pg_handle_async_msg(mut c: PgConn, mtype: i64, boff: i64, blen: i64) -> bool {
    if mtype == 83 { // 'S' ParameterStatus
        let n1 = c.rx_buf.find_byte(0, boff)
        if n1 > boff {
            let k = c.rx_buf.slice_str(boff, n1 - boff)
            let n2 = c.rx_buf.find_byte(0, n1 + 1)
            if n2 >= n1 + 1 {
                let v = c.rx_buf.slice_str(n1 + 1, n2 - (n1 + 1))
                c.server_params.set(k, v)
            }
        }
        return true
    }
    if mtype == 65 { // 'A' NotificationResponse
        if blen >= 6 {
            let pid = c.rx_buf.read_u32_be(boff)
            let n1 = c.rx_buf.find_byte(0, boff + 4)
            if n1 >= boff + 4 {
                let ch = c.rx_buf.slice_str(boff + 4, n1 - (boff + 4))
                let n2 = c.rx_buf.find_byte(0, n1 + 1)
                let pay = if n2 >= n1 + 1 { c.rx_buf.slice_str(n1 + 1, n2 - (n1 + 1)) } else { "" }
                c.notify_pids.push(pid)
                c.notify_chans.push(ch)
                c.notify_payloads.push(pay)
            }
        }
        return true
    }
    if mtype == 78 { // 'N' NoticeResponse
        pg_parse_error_fields(mut c, boff, blen, false)
        return true
    }
    false
}

// Parse CommandComplete tag (`"INSERT 0 5"`, `"UPDATE 3"`, `"DELETE 1"`, `"SELECT 10"`, `"COPY 100"`)
@inline
fn pg_parse_cmd_tag_count(buf: Bytes, boff: i64, blen: i64) -> i64 {
    // Strip trailing NUL
    var end = boff + blen
    while end > boff && buf[end - 1] == 0 { end -= 1 }
    // Scan backwards from end for last space; if trailing token is digits, parse it!
    var p = end - 1
    while p >= boff && buf[p] >= 48 && buf[p] <= 57 { p -= 1 }
    if p < end - 1 && (p < boff || buf[p] == 32) {
        return buf.slice_parse_i64(p + 1, end - (p + 1))
    }
    0
}

// Decode a single wire cell from `rx_buf[p..p+flen]` into `PgRows` using `(oid, fmt)`!
@hot
@inline
fn pg_decode_cell_into(buf: Bytes, p: i64, flen: i64, oid: i64, fmt: i64, mut rows: PgRows) {
    if flen < 0 {
        rows.tags.push(PG_NULL); rows.vals.push(0); return
    }
    if fmt == 1 {
        let dec = pg_oid_dec_tag(oid, 1)
        if dec == DEC_INT4 {
            var v = if flen == 4 { buf.read_u32_be(p) } else { 0 }
            if v >= 0x80000000 { v -= 0x100000000 }
            rows.tags.push(PG_INT); rows.vals.push(v); return
        }
        if dec == DEC_TEXT_RAW {
            let off = rows.slab.len()
            if flen > 0 { rows.slab.push_bytes_slice(buf, p, flen) }
            rows.tags.push(PG_TEXT); rows.vals.push(pg_pack_ref(off, flen)); return
        }
        if dec == DEC_FLOAT8 {
            rows.tags.push(PG_FLOAT)
            rows.vals.push(if flen == 8 { buf.read_u64_be(p) } else { 0 })
            return
        }
        if dec == DEC_BOOL {
            rows.tags.push(PG_BOOL)
            rows.vals.push(if flen >= 1 && buf[p] != 0 { 1 } else { 0 })
            return
        }
        if dec == DEC_INT8 {
            rows.tags.push(PG_INT)
            rows.vals.push(if flen == 8 { buf.read_u64_be(p) } else { 0 })
            return
        }
        if dec == DEC_INT2 {
            var v = if flen == 2 { buf.read_u16_be(p) } else { 0 }
            if v >= 32768 { v -= 65536 }
            rows.tags.push(PG_INT); rows.vals.push(v); return
        }
        if dec == DEC_FLOAT4 {
            let f32b = if flen == 4 { buf.read_u32_be(p) } else { 0 }
            rows.tags.push(PG_FLOAT)
            rows.vals.push(math.f64_to_bits(math.f32_from_bits(f32b)))
            return
        }
        if dec == DEC_OID {
            rows.tags.push(PG_INT)
            rows.vals.push(if flen == 4 { buf.read_u32_be(p) } else { 0 })
            return
        }
        if dec == DEC_BYTEA || dec == DEC_BIN_ARRAY {
            let off = rows.slab.len()
            if flen > 0 { rows.slab.push_bytes_slice(buf, p, flen) }
            rows.tags.push(PG_BYTES); rows.vals.push(pg_pack_ref(off, flen)); return
        }
        if dec == DEC_UUID && flen == 16 {
            let off = rows.slab.len()
            pg_format_uuid_into(buf, p, mut rows.slab)
            rows.tags.push(PG_TEXT); rows.vals.push(pg_pack_ref(off, 36)); return
        }
        if dec == DEC_JSONB && flen >= 1 {
            let off = rows.slab.len()
            let jlen = flen - 1
            if jlen > 0 { rows.slab.push_bytes_slice(buf, p + 1, jlen) }
            rows.tags.push(PG_TEXT); rows.vals.push(pg_pack_ref(off, jlen)); return
        }
        let off = rows.slab.len()
        pg_format_binary_elem_text(buf, p, flen, oid, mut rows.slab)
        rows.tags.push(PG_TEXT); rows.vals.push(pg_pack_ref(off, rows.slab.len() - off))
        return
    }

    // Text wire format (Simple Query or exotic OIDs)
    if oid == OID_INT8 || oid == OID_INT4 || oid == OID_INT2 || oid == OID_OID {
        rows.tags.push(PG_INT)
        rows.vals.push(buf.slice_parse_i64(p, flen))
        return
    }
    if oid == OID_FLOAT8 || oid == OID_FLOAT4 {
        let fv = str.parse_f64_or(buf.slice_str(p, flen), 0.0)
        rows.tags.push(PG_FLOAT)
        rows.vals.push(math.f64_to_bits(fv))
        return
    }
    if oid == OID_BOOL {
        let bv = if flen >= 1 && (buf[p] == 116 || buf[p] == 84 || buf[p] == 49) { 1 } else { 0 }
        rows.tags.push(PG_BOOL); rows.vals.push(bv); return
    }
    if oid == OID_BYTEA {
        let dec = pg_bytea_text(buf, p, flen)
        let off = rows.slab.len()
        if dec.len() > 0 { rows.slab.push_bytes(dec) }
        rows.tags.push(PG_BYTES); rows.vals.push(pg_pack_ref(off, dec.len())); return
    }
    let off = rows.slab.len()
    if flen > 0 { rows.slab.push_bytes_slice(buf, p, flen) }
    rows.tags.push(PG_TEXT); rows.vals.push(pg_pack_ref(off, flen))
}

fn pg_bad_row(mut c: PgConn) -> bool {
    pg_set_err(mut c, "pg_malformed_data_row")
    c.valid = false
    false
}

// Slow-path cell decoder for rare binary/text types, returning packed `(tag, val)` via `out_val`
// while writing any variable-length bytes into `rows.slab`.
fn pg_decode_slow_cell(buf: Bytes, p: i64, flen: i64, oid: i64, dec: i64, mut rows: PgRows, mut out_val: i64) -> i64 {
    if dec == DEC_INT2 {
        var v = if flen == 2 { buf.read_u16_be(p) } else { 0 }
        if v >= 32768 { v -= 65536 }
        out_val = v; return PG_INT
    }
    if dec == DEC_FLOAT4 {
        let f32b = if flen == 4 { buf.read_u32_be(p) } else { 0 }
        out_val = math.f64_to_bits(math.f32_from_bits(f32b)); return PG_FLOAT
    }
    if dec == DEC_OID {
        out_val = if flen == 4 { buf.read_u32_be(p) } else { 0 }; return PG_INT
    }
    if dec == DEC_BYTEA || dec == DEC_BIN_ARRAY {
        let off = rows.slab.len()
        if flen > 0 { rows.slab.push_bytes_slice(buf, p, flen) }
        out_val = pg_pack_ref(off, flen); return PG_BYTES
    }
    if dec == DEC_UUID && flen == 16 {
        let off = rows.slab.len()
        pg_format_uuid_into(buf, p, mut rows.slab)
        out_val = pg_pack_ref(off, 36); return PG_TEXT
    }
    if dec == DEC_JSONB && flen >= 1 {
        let off = rows.slab.len()
        let jlen = flen - 1
        if jlen > 0 { rows.slab.push_bytes_slice(buf, p + 1, jlen) }
        out_val = pg_pack_ref(off, jlen); return PG_TEXT
    }
    if dec != DEC_TEXT_PARSE {
        let off = rows.slab.len()
        pg_format_binary_elem_text(buf, p, flen, oid, mut rows.slab)
        out_val = pg_pack_ref(off, rows.slab.len() - off); return PG_TEXT
    }
    // Text wire format
    if oid == OID_INT8 || oid == OID_INT4 || oid == OID_INT2 || oid == OID_OID {
        out_val = buf.slice_parse_i64(p, flen); return PG_INT
    }
    if oid == OID_FLOAT8 || oid == OID_FLOAT4 {
        out_val = math.f64_to_bits(str.parse_f64_or(buf.slice_str(p, flen), 0.0)); return PG_FLOAT
    }
    if oid == OID_BOOL {
        out_val = if flen >= 1 && (buf[p] == 116 || buf[p] == 84 || buf[p] == 49) { 1 } else { 0 }
        return PG_BOOL
    }
    if oid == OID_BYTEA {
        let raw = pg_bytea_text(buf, p, flen)
        let off = rows.slab.len()
        if raw.len() > 0 { rows.slab.push_bytes(raw) }
        out_val = pg_pack_ref(off, raw.len()); return PG_BYTES
    }
    let off = rows.slab.len()
    if flen > 0 { rows.slab.push_bytes_slice(buf, p, flen) }
    out_val = pg_pack_ref(off, flen)
    PG_TEXT
}

// Fast prepared DataRow decoder: validates bounds once, uses precomputed `meta.dec_tags`,
// writes directly into pre-reserved `tags`/`vals`, and publishes atomically on completion.
@hot
fn pg_decode_datarow_fast(buf: Bytes, boff: i64, blen: i64, meta: PgRowMeta, mut rows: PgRows) -> bool {
    let nc = rows.ncols
    let bptr = __mem.ptr_of(buf)
    if hint.unlikely(blen < 2 || boff < 0 || boff + blen > __mem.load_i64(bptr, 8)) { return false }
    let base = __mem.load_i64(bptr, 0)
    if hint.unlikely(pg_raw_u16_be(base, boff) != nc) { return false }
    let tptr = __mem.ptr_of(rows.tags)
    let vptr = __mem.ptr_of(rows.vals)
    let t0 = __mem.load_i64(tptr, 8)
    let v0 = __mem.load_i64(vptr, 8)
    if hint.unlikely(__mem.load_i64(tptr, 16) - t0 < nc) { rows.tags.reserve(nc) }
    if hint.unlikely(__mem.load_i64(vptr, 16) - v0 < nc) { rows.vals.reserve(nc) }
    let tdata = __mem.load_i64(tptr, 0) + t0
    let vdata = __mem.load_i64(vptr, 0) + v0 * 8
    let dptr = __mem.load_i64(__mem.ptr_of(meta.dec_tags), 0)
    let slab_mark = rows.slab.len()
    var p = boff + 2
    let end = boff + blen
    var ci: i64 = 0
    while ci < nc {
        if hint.unlikely(end - p < 4) { rows.slab.truncate(slab_mark); return false }
        let flen = pg_raw_u32_be(base, p)
        p += 4
        if flen == 0xffffffff {
            __mem.store_u8(tdata, ci, PG_NULL)
            __mem.store_i64(vdata, ci * 8, 0)
        } else {
            if hint.unlikely(flen > end - p) { rows.slab.truncate(slab_mark); return false }
            let dec = __mem.load_u8(dptr, ci)
            if dec == DEC_INT4 {
                let v = if hint.likely(flen == 4) { pg_raw_i32_be(base, p) } else { 0 }
                __mem.store_u8(tdata, ci, PG_INT)
                __mem.store_i64(vdata, ci * 8, v)
            } else if dec == DEC_TEXT_RAW {
                let sptr = __mem.ptr_of(rows.slab)
                let off = __mem.load_i64(sptr, 8)
                if flen > 0 {
                    if hint.unlikely(__mem.load_i64(sptr, 16) - off < flen) { rows.slab.reserve(flen) }
                    __mem.memcpy(__mem.load_i64(sptr, 0) + off, base + p, flen)
                    __mem.store_i64(sptr, 8, off + flen)
                }
                __mem.store_u8(tdata, ci, PG_TEXT)
                __mem.store_i64(vdata, ci * 8, pg_pack_ref(off, flen))
            } else if dec == DEC_FLOAT8 {
                let v = if hint.likely(flen == 8) { pg_raw_u64_be(base, p) } else { 0 }
                __mem.store_u8(tdata, ci, PG_FLOAT)
                __mem.store_i64(vdata, ci * 8, v)
            } else if dec == DEC_BOOL {
                let v = if hint.likely(flen >= 1) && __mem.load_u8(base, p) != 0 { 1 } else { 0 }
                __mem.store_u8(tdata, ci, PG_BOOL)
                __mem.store_i64(vdata, ci * 8, v)
            } else if dec == DEC_INT8 {
                let v = if hint.likely(flen == 8) { pg_raw_u64_be(base, p) } else { 0 }
                __mem.store_u8(tdata, ci, PG_INT)
                __mem.store_i64(vdata, ci * 8, v)
            } else {
                var sval: i64 = 0
                let stag = pg_decode_slow_cell(buf, p, flen, meta.oids[ci], dec, mut rows, mut sval)
                __mem.store_u8(tdata, ci, stag)
                __mem.store_i64(vdata, ci * 8, sval)
            }
            p += flen
        }
        ci += 1
    }
    if hint.unlikely(p != end) { rows.slab.truncate(slab_mark); return false }
    __mem.store_i64(tptr, 8, t0 + nc)
    __mem.store_i64(vptr, 8, v0 + nc)
    rows.nrows += 1
    true
}

// Publish a row only after every field fits the declared frame. A broken
// frame invalidates the connection, leaving earlier complete rows readable.
@hot
fn pg_decode_datarow(buf: Bytes, boff: i64, blen: i64, col_oids: Vec[i64], col_fmts: Vec[i64], cstart: i64, mut rows: PgRows) -> bool {
    if hint.unlikely(blen < 2 || buf.read_u16_be(boff) != rows.ncols) { return false }
    var p = boff + 2
    let end = boff + blen
    var ci = 0
    while ci < rows.ncols {
        if hint.unlikely(end - p < 4) { return false }
        let flen = buf.read_u32_be(p)
        p += 4
        if flen == 0xffffffff {
            rows.tags.push(PG_NULL); rows.vals.push(0)
        } else {
            if hint.unlikely(flen > end - p) { return false }
            pg_decode_cell_into(buf, p, flen, col_oids[cstart + ci], col_fmts[cstart + ci], mut rows)
            p += flen
        }
        ci += 1
    }
    if hint.unlikely(p != end) { return false }
    rows.nrows += 1
    true
}

// Decodes first cell of a DataRow in-place as `i64` (ZERO PgRows allocation!)
@hot
@inline
fn pg_decode_scalar_i64_inplace(buf: Bytes, boff: i64, blen: i64, oid: i64, fmt: i64) -> i64 {
    if blen < 6 { return 0 }
    let nfields = buf.read_u16_be(boff)
    if nfields < 1 { return 0 }
    var flen = buf.read_u32_be(boff + 2)
    if flen >= 0x80000000 { flen -= 0x100000000 }
    if flen <= 0 || boff + 6 + flen > boff + blen { return 0 }
    let p = boff + 6
    if fmt == 1 {
        if oid == OID_INT8 || oid == OID_TIMESTAMP || oid == OID_TIMESTAMPTZ {
            return if flen == 8 { buf.read_u64_be(p) } else { 0 }
        }
        if oid == OID_INT4 || oid == OID_DATE {
            var v = if flen == 4 { buf.read_u32_be(p) } else { 0 }
            if v >= 0x80000000 { v -= 0x100000000 }
            return v
        }
        if oid == OID_INT2 {
            var v = if flen == 2 { buf.read_u16_be(p) } else { 0 }
            if v >= 32768 { v -= 65536 }
            return v
        }
        if oid == OID_BOOL { return if buf[p] != 0 { 1 } else { 0 } }
        if oid == OID_OID { return if flen == 4 { buf.read_u32_be(p) } else { 0 } }
        if oid == OID_FLOAT8 && flen == 8 { return math.f64_from_bits(buf.read_u64_be(p)) as i64 }
        if oid == OID_FLOAT4 && flen == 4 { return math.f32_from_bits(buf.read_u32_be(p)) as i64 }
    }
    buf.slice_parse_i64(p, flen)
}

// Startup + Unix Socket / TCP + SSLRequest/Direct TLS 1.3 + Authentication Handshake
fn pg_dial_transport(cfg: PgConfig) -> TcpStream {
    if str.starts_with(cfg.host, "/") {
        let upath = if str.contains(cfg.host, ".s.PGSQL.") {
            cfg.host
        } else {
            str.concat(cfg.host, str.concat("/.s.PGSQL.", str.from_i64(cfg.port)))
        }
        return TcpStream.connect_unix(upath, cfg.timeout_ms)
    }
    // A numeric address bypasses DNS. TLS still verifies the paired name.
    let address = if cfg.hostaddr == "" { cfg.host } else { cfg.hostaddr }
    let sock = TcpStream.connect_timeout(address, cfg.port, cfg.timeout_ms)
    if sock.is_valid() {
        sock.set_nodelay(true)
        sock.set_timeout_ms(cfg.timeout_ms)
        sock.set_keepalive(cfg.keepalives != 0, cfg.keepalives_idle, cfg.keepalives_interval, cfg.keepalives_count)
    }
    sock
}

const PG_CA_FILE_LIMIT: i64   = 4194304
const PG_CERT_FILE_LIMIT: i64 = 1048576
const PG_KEY_FILE_LIMIT: i64  = 65536

struct PgTlsPrepared {
    ok: bool,
    err: str,
    cfg: TlsConfig,
}

fn pg_prepare_tls(cfg: PgConfig) -> PgTlsPrepared {
    var tcfg = cfg.tls_cfg.copy()
    tcfg.verify_peer = cfg.sslmode >= SSL_VERIFY_CA
    tcfg.verify_hostname = cfg.sslmode >= SSL_VERIFY_FULL
    tcfg.alpn_csv = if cfg.ssl_direct { "postgresql" }
        else if tcfg.alpn_csv == "http/1.1" { "" }
        else { tcfg.alpn_csv }
    if cfg.timeout_ms > 0 { tcfg.timeout_ms = cfg.timeout_ms }

    if cfg.sslmode >= SSL_VERIFY_CA && cfg.sslrootcert != "" {
        let ca_pem = fs_read_regular_text(cfg.sslrootcert, PG_CA_FILE_LIMIT, false)
        if ca_pem == "" {
            return PgTlsPrepared { ok: false, err: "failed to load PostgreSQL sslrootcert", cfg: tcfg }
        }
        if !tls.has_valid_pem_cert(ca_pem) {
            return PgTlsPrepared { ok: false, err: "invalid PostgreSQL sslrootcert PEM certificate", cfg: tcfg }
        }
        tcfg.ca_pem = ca_pem
    }

    if cfg.sslcert != "" || cfg.sslkey != "" {
        if cfg.sslcert == "" || cfg.sslkey == "" {
            return PgTlsPrepared { ok: false, err: "pg_incomplete_client_cert", cfg: tcfg }
        }
        let cert_pem = fs_read_regular_text(cfg.sslcert, PG_CERT_FILE_LIMIT, false)
        if cert_pem == "" {
            return PgTlsPrepared { ok: false, err: "failed to load PostgreSQL sslcert", cfg: tcfg }
        }
        let key_pem = fs_read_regular_text(cfg.sslkey, PG_KEY_FILE_LIMIT, true)
        if key_pem == "" {
            return PgTlsPrepared {
                ok: false,
                err: "failed to load PostgreSQL sslkey (unreadable or unsafe file permissions)",
                cfg: tcfg,
            }
        }
        tcfg = tcfg.with_client_cert_pem(cert_pem, key_pem)
    }

    let cerr = tls.validate_client_cert(tcfg)
    if cerr != "" {
        return PgTlsPrepared {
            ok: false,
            err: str.concat("PostgreSQL client TLS certificate error: ", cerr),
            cfg: tcfg,
        }
    }
    PgTlsPrepared { ok: true, err: "", cfg: tcfg }
}

const PG_SCRAM_PLUS_HEADER: str = "p=tls-server-end-point,,"

// Select from the complete, zero-terminated SASL mechanism list, independent
// of server preference order. The same GS2 header goes into both SCRAM messages.
fn pg_scram_header(mut c: PgConn, off: i64, len: i64, have_endpoint: bool) -> str {
    var plain = false
    var plus = false
    var pos = off
    let end = off + len
    while pos < end - 1 {
        let nul = c.rx_buf.find_byte(0, pos)
        if nul <= pos || nul >= end - 1 { break }
        if c.rx_buf.slice_eq_str(pos, nul - pos, "SCRAM-SHA-256") { plain = true }
        if c.rx_buf.slice_eq_str(pos, nul - pos, "SCRAM-SHA-256-PLUS") { plus = true }
        pos = nul + 1
    }
    if pos != end - 1 || c.rx_buf[pos] != 0 {
        pg_set_err(mut c, "malformed PostgreSQL SASL mechanism list")
        return ""
    }
    let policy = c.cfg.channel_binding
    if plus && !c.is_tls {
        pg_set_err(mut c, "server offered SCRAM-SHA-256-PLUS without TLS")
        return ""
    }
    if plus && policy != "disable" {
        if have_endpoint { return PG_SCRAM_PLUS_HEADER }
        pg_set_err(mut c, "TLS certificate does not support tls-server-end-point channel binding")
        return ""
    }
    if policy == "require" {
        pg_set_err(mut c, "channel binding required but server did not offer SCRAM-SHA-256-PLUS")
        return ""
    }
    if !plain {
        pg_set_err(mut c, "server did not offer SCRAM-SHA-256 SASL mechanism")
        return ""
    }
    // Signal binding support on TLS when PLUS was omitted so a supporting
    // server can reject a downgraded mechanism list (RFC 5802 §6).
    if c.is_tls && policy != "disable" { return "y,," }
    "n,,"
}

fn pg_do_handshake(mut c: PgConn, mut auth_failed: bool) -> bool {
    let cfg = c.cfg
    let is_unix = str.starts_with(cfg.host, "/")
    let require_binding = cfg.channel_binding == "require"
    if require_binding && (is_unix || cfg.sslmode == SSL_DISABLE) {
        pg_set_err(mut c, "channel binding required but TLS is disabled")
        return false
    }
    var tls_prep = PgTlsPrepared { ok: true, err: "", cfg: cfg.tls_cfg }
    if !is_unix && cfg.sslmode != SSL_DISABLE {
        tls_prep = pg_prepare_tls(cfg)
        if !tls_prep.ok {
            auth_failed = true
            pg_set_err(mut c, tls_prep.err)
            return false
        }
    }
    let sock = pg_dial_transport(cfg)
    if !sock.is_valid() {
        pg_set_err(mut c, "failed to connect to PostgreSQL")
        return false
    }
    c.sock = sock
    c.closed = false

    // 1. Optional TLS 1.3 upgrade (PostgreSQL 17+ direct ALPN "postgresql" OR classic SSLRequest)
    var endpoint = Bytes.new()
    if !is_unix && cfg.sslmode != SSL_DISABLE {
        var upgrade = cfg.ssl_direct
        if !cfg.ssl_direct {
            var ssl_req = Bytes.with_capacity(8)
            ssl_req.push_u32_be(8)
            ssl_req.push_u32_be(80877103) // 0x04D2162F
            if !c.sock.write_all(ssl_req) {
                pg_set_err(mut c, "failed to send PostgreSQL SSLRequest")
                c.sock.close(); c.closed = true
                return false
            }
            var resp = Bytes.with_capacity(4)
            let got = c.sock.read_into(mut resp, 1)
            if got != 1 {
                pg_set_err(mut c, "failed to read PostgreSQL SSLRequest response")
                c.sock.close(); c.closed = true
                return false
            }
            if resp[0] == 83 { // 'S'
                upgrade = true
            } else if resp[0] == 78 { // 'N' -> server declined SSL
                if require_binding || cfg.sslmode >= SSL_REQUIRE {
                    pg_set_err(mut c, if require_binding { "channel binding required but PostgreSQL server does not support SSL" }
                        else { "PostgreSQL server does not support SSL (required by sslmode)" })
                    c.sock.close(); c.closed = true
                    return false
                }
            } else {
                pg_set_err(mut c, "unexpected SSLRequest response byte from PostgreSQL")
                c.sock.close(); c.closed = true
                return false
            }
        }
        if upgrade {
            let tcfg = tls_prep.cfg
            let sock = TcpStream.from_fd(c.sock.fd)
            c.sock.fd = -1
            let ts = if cfg.channel_binding == "disable" { TlsStream.wrap_client(take sock, cfg.host, tcfg) }
                else { TlsStream.wrap_client_bound(take sock, cfg.host, tcfg, mut endpoint) }
            if !ts.is_valid() {
                let prefix = if cfg.ssl_direct { "PostgreSQL direct TLS 1.3 handshake failed: " }
                    else { "PostgreSQL TLS 1.3 handshake failed: " }
                pg_set_err(mut c, str.concat(prefix, ts.last_error()))
                c.closed = true
                return false
            }
            c.tls = ts
            c.is_tls = true
        }
    }

    // 2. Send StartupMessage (protocol 3.0 = 0x00030000)
    let eff_password = if str.len(cfg.password) > 0 { cfg.password } else { pg_lookup_pgpass(cfg) }
    c.tx_buf.clear()
    c.tx_buf.push_u32_be(0) // length placeholder
    c.tx_buf.push_u32_be(196608) // 3 << 16
    c.tx_buf.push_str("user"); c.tx_buf.push(0); c.tx_buf.push_str(cfg.user); c.tx_buf.push(0)
    c.tx_buf.push_str("database"); c.tx_buf.push(0); c.tx_buf.push_str(cfg.database); c.tx_buf.push(0)
    c.tx_buf.push_str("client_encoding"); c.tx_buf.push(0); c.tx_buf.push_str("UTF8"); c.tx_buf.push(0)
    if str.len(cfg.app_name) > 0 {
        c.tx_buf.push_str("application_name"); c.tx_buf.push(0); c.tx_buf.push_str(cfg.app_name); c.tx_buf.push(0)
    }
    if str.len(cfg.options) > 0 {
        c.tx_buf.push_str("options"); c.tx_buf.push(0); c.tx_buf.push_str(cfg.options); c.tx_buf.push(0)
    }
    c.tx_buf.push(0)
    c.tx_buf.write_u32_be(0, c.tx_buf.len())
    if !pg_flush_tx(mut c) { return false }

    // 3. Process Auth & Startup messages until ReadyForQuery ('Z')
    var scram_nonce = ""
    var scram_client_first_bare = ""
    var scram_plus = false
    var scram_cbind = ""
    var scram_salted_pw = Bytes.new()
    var scram_auth_msg = ""
    // Start, password sent, SASL initiated, proof sent, server verified, authenticated.
    var auth_stage = 0

    while true {
        let mt = pg_read_msg_fast(mut c)
        if mt < 0 { return false }
        let boff = c.tmp_meta[0]; let blen = c.tmp_meta[1]

        if mt == 82 { // 'R' Authentication
            // Never forward credentials to a later host after a rejected
            // password, broken exchange, or failed server verification.
            auth_failed = true
            if blen < 4 { pg_set_err(mut c, "short auth message"); return false }
            let auth_type = c.rx_buf.read_u32_be(boff)
            // Enforce the policy before a password can be sent, and again
            // on AuthenticationOk, even when the server skipped challenges.
            if require_binding && ((auth_type == 0 && (!scram_plus || auth_stage != 4)) ||
               (auth_type != 0 && auth_type != 10 && auth_type != 11 && auth_type != 12)) {
                pg_set_err(mut c, "channel binding required but server did not authenticate with SCRAM-SHA-256-PLUS")
                return false
            }
            if (auth_stage != 0 && auth_type != 0 && auth_type != 11 && auth_type != 12) ||
               (auth_type == 11 && auth_stage != 2) || (auth_type == 12 && auth_stage != 3) {
                pg_set_err(mut c, "unexpected PostgreSQL authentication message")
                return false
            }
            if auth_type == 0 {
                if blen != 4 || (auth_stage != 0 && auth_stage != 1 && auth_stage != 4) {
                    pg_set_err(mut c, "incomplete PostgreSQL authentication exchange")
                    return false
                }
                auth_stage = 5
                auth_failed = false
            } else if auth_type == 3 {
                auth_stage = 1
                // AuthenticationCleartextPassword
                c.tx_buf.clear()
                c.tx_buf.push(112) // 'p'
                c.tx_buf.push_u32_be(4 + str.len(eff_password) + 1)
                c.tx_buf.push_str(eff_password)
                c.tx_buf.push(0)
                if !pg_flush_tx(mut c) { return false }
            } else if auth_type == 5 && blen >= 8 {
                auth_stage = 1
                // AuthenticationMD5Password: "md5" + hex(md5(hex(md5(password + user)) + salt4))
                let salt4 = c.rx_buf.slice_copy(boff + 4, 4)
                let h1 = crypto.md5_str(str.concat(eff_password, cfg.user))
                var m2 = Bytes.with_capacity(36)
                m2.push_str(h1)
                m2.push_bytes(salt4)
                let resp_pw = str.concat("md5", crypto.md5_bytes(m2))
                c.tx_buf.clear()
                c.tx_buf.push(112) // 'p'
                c.tx_buf.push_u32_be(4 + str.len(resp_pw) + 1)
                c.tx_buf.push_str(resp_pw)
                c.tx_buf.push(0)
                if !pg_flush_tx(mut c) { return false }
            } else if auth_type == 10 {
                auth_stage = 2
                let header = pg_scram_header(mut c, boff + 4, blen - 4, endpoint.len() > 0)
                if header == "" { return false }
                scram_plus = header == PG_SCRAM_PLUS_HEADER
                var binding = Bytes.from_str(header)
                if scram_plus { binding.push_bytes(endpoint) }
                scram_cbind = enc.base64_encode_bytes(binding)
                scram_nonce = enc.base64_encode_bytes(crypto.random_bytes(18))
                if str.len(scram_nonce) != 24 { pg_set_err(mut c, "failed to generate SCRAM nonce"); return false }
                scram_client_first_bare = str.concat("n=,r=", scram_nonce)
                let client_first = str.concat(header, scram_client_first_bare)
                let mech = if scram_plus { "SCRAM-SHA-256-PLUS" } else { "SCRAM-SHA-256" }
                c.tx_buf.clear()
                c.tx_buf.push(112) // 'p' SASLInitialResponse
                c.tx_buf.push_u32_be(4 + str.len(mech) + 1 + 4 + str.len(client_first))
                c.tx_buf.push_str(mech); c.tx_buf.push(0)
                c.tx_buf.push_u32_be(str.len(client_first))
                c.tx_buf.push_str(client_first)
                if !pg_flush_tx(mut c) { return false }
            } else if auth_type == 11 {
                // AuthenticationSASLContinue: parse `r=<srv_nonce>,s=<b64_salt>,i=<iters>`
                let srv_first = c.rx_buf.slice_str(boff + 4, blen - 4)
                let parts = str.split(srv_first, ",")
                var srv_r = ""; var srv_s = ""; var srv_i: i64 = 0
                var pi: i64 = 0
                while pi < parts.len() {
                    let pt = parts.get(pi)
                    if str.starts_with(pt, "r=") { srv_r = str.slice(pt, 2, str.len(pt)) }
                    else if str.starts_with(pt, "s=") { srv_s = str.slice(pt, 2, str.len(pt)) }
                    else if str.starts_with(pt, "i=") { srv_i = pg_config_uint(str.slice(pt, 2, str.len(pt)), 2147483647) }
                    pi += 1
                }
                if !str.starts_with(srv_r, scram_nonce) || str.len(srv_r) <= str.len(scram_nonce) || srv_i <= 0 {
                    pg_set_err(mut c, "invalid SCRAM-SHA-256 server-first-message")
                    return false
                }
                let salt_bytes = enc.base64_decode(srv_s)
                if salt_bytes.len() == 0 { pg_set_err(mut c, "invalid SCRAM salt"); return false }
                auth_stage = 3
                scram_salted_pw = crypto.pbkdf2_hmac_sha256(Bytes.from_str(eff_password), salt_bytes, srv_i, 32)
                let client_key = crypto.hmac_sha256_raw(scram_salted_pw, Bytes.from_str("Client Key"))
                let stored_key = crypto.sha256_raw(client_key)
                let client_final_no_proof = "c=" + scram_cbind + ",r=" + srv_r
                scram_auth_msg = str.concat(scram_client_first_bare, str.concat(",", str.concat(srv_first, str.concat(",", client_final_no_proof))))
                let client_sig = crypto.hmac_sha256_raw(stored_key, Bytes.from_str(scram_auth_msg))
                let proof_b64 = enc.base64_encode_bytes(pg_bytes_xor(client_key, client_sig))
                let client_final = str.concat(client_final_no_proof, str.concat(",p=", proof_b64))
                c.tx_buf.clear()
                c.tx_buf.push(112) // 'p' SASLResponse
                c.tx_buf.push_u32_be(4 + str.len(client_final))
                c.tx_buf.push_str(client_final)
                if !pg_flush_tx(mut c) { return false }
            } else if auth_type == 12 {
                // AuthenticationSASLFinal: verify server signature `v=<b64>` in constant time!
                let srv_final = c.rx_buf.slice_str(boff + 4, blen - 4)
                if !str.starts_with(srv_final, "v=") {
                    pg_set_err(mut c, "missing SCRAM server verification")
                    return false
                } else {
                    let got_v = enc.base64_decode(str.slice(srv_final, 2, str.len(srv_final)))
                    let server_key = crypto.hmac_sha256_raw(scram_salted_pw, Bytes.from_str("Server Key"))
                    let exp_sig = crypto.hmac_sha256_raw(server_key, Bytes.from_str(scram_auth_msg))
                    if got_v.len() != 32 || !crypto.ct_eq_bytes(got_v, exp_sig) {
                        pg_set_err(mut c, "SCRAM-SHA-256 server signature verification failed")
                        return false
                    }
                    auth_stage = 4
                }
            } else {
                pg_set_err(mut c, str.concat("unsupported PostgreSQL auth method: ", str.from_i64(auth_type)))
                return false
            }
        } else if mt == 75 { // 'K' BackendKeyData
            if blen >= 8 {
                c.backend_pid = c.rx_buf.read_u32_be(boff)
                c.secret_key = c.rx_buf.read_u32_be(boff + 4)
            }
        } else if mt == 69 { // 'E' ErrorResponse
            pg_parse_error_fields(mut c, boff, blen, true)
            if str.starts_with(c.last_sqlstate, "28") { auth_failed = true }
            if auth_failed || (eff_password != "" && (str.contains(c.last_err, eff_password) ||
                str.contains(c.last_detail, eff_password) || str.contains(c.last_hint, eff_password) ||
                str.contains(c.last_constraint, eff_password))) {
                c.last_err = if auth_failed { "PostgreSQL authentication failed" } else { "PostgreSQL startup failed" }
                c.last_detail = ""
                c.last_hint = ""
                c.last_constraint = ""
            }
            return false
        } else if mt == 90 { // 'Z' ReadyForQuery
            if auth_stage != 5 || blen != 1 {
                pg_set_err(mut c, "incomplete PostgreSQL startup")
                return false
            }
            c.tx_state = c.rx_buf[boff]
            c.channel_bound = scram_plus
            c.valid = true
            c.last_ok = true
            if c.rx_pos == c.rx_buf.len() { c.rx_buf.clear(); c.rx_pos = 0 }
            return true
        } else {
            let _ = pg_handle_async_msg(mut c, mt, boff, blen)
        }
    }
    false
}

// Keep only the selected endpoint on a connected handle so cancellation
// always uses that endpoint, even when the original configuration is reused.
fn pg_endpoint_config(cfg: PgConfig, i: i64) -> PgConfig {
    PgConfig {
        host: pg_sdup(cfg.host_at(i)), hostaddr: pg_sdup(cfg.hostaddr_at(i)), port: cfg.port_at(i),
        target_session_attrs: pg_sdup(cfg.target_session_attrs),
        channel_binding: pg_sdup(cfg.channel_binding),
        sslrootcert: pg_sdup(cfg.sslrootcert), sslcert: pg_sdup(cfg.sslcert), sslkey: pg_sdup(cfg.sslkey),
        passfile: pg_sdup(cfg.passfile), options: pg_sdup(cfg.options), gssencmode: pg_sdup(cfg.gssencmode),
        keepalives: cfg.keepalives, keepalives_idle: cfg.keepalives_idle,
        keepalives_interval: cfg.keepalives_interval, keepalives_count: cfg.keepalives_count,
        load_balance_hosts: pg_sdup(cfg.load_balance_hosts),
        alternates: Vec[PgEndpoint].new(), port_list: "",
        user: pg_sdup(cfg.user), password: pg_sdup(cfg.password), database: pg_sdup(cfg.database),
        sslmode: cfg.sslmode, ssl_direct: cfg.ssl_direct, timeout_ms: cfg.timeout_ms,
        app_name: pg_sdup(cfg.app_name), tls_cfg: cfg.tls_cfg.copy(), parse_error: "",
    }
}

fn pg_config_clone(cfg: PgConfig) -> PgConfig {
    var alts = Vec[PgEndpoint].with_capacity(cfg.alternates.len())
    for e in cfg.alternates {
        alts.push(PgEndpoint { host: pg_sdup(e.host), addr: pg_sdup(e.addr), port: e.port })
    }
    PgConfig {
        host: pg_sdup(cfg.host), hostaddr: pg_sdup(cfg.hostaddr), port: cfg.port,
        target_session_attrs: pg_sdup(cfg.target_session_attrs),
        channel_binding: pg_sdup(cfg.channel_binding),
        sslrootcert: pg_sdup(cfg.sslrootcert), sslcert: pg_sdup(cfg.sslcert), sslkey: pg_sdup(cfg.sslkey),
        passfile: pg_sdup(cfg.passfile), options: pg_sdup(cfg.options), gssencmode: pg_sdup(cfg.gssencmode),
        keepalives: cfg.keepalives, keepalives_idle: cfg.keepalives_idle,
        keepalives_interval: cfg.keepalives_interval, keepalives_count: cfg.keepalives_count,
        load_balance_hosts: pg_sdup(cfg.load_balance_hosts),
        alternates: take alts, port_list: pg_sdup(cfg.port_list),
        user: pg_sdup(cfg.user), password: pg_sdup(cfg.password), database: pg_sdup(cfg.database),
        sslmode: cfg.sslmode, ssl_direct: cfg.ssl_direct, timeout_ms: cfg.timeout_ms,
        app_name: pg_sdup(cfg.app_name), tls_cfg: cfg.tls_cfg.copy(), parse_error: pg_sdup(cfg.parse_error),
    }
}

// Prefer startup ParameterStatus values. Older servers may omit a status,
// in which case use a read-only probe without preparing a cached statement.
fn pg_session_matches(mut c: PgConn, target: str) -> bool {
    if target == "any" { return true }
    let mode = target == "read-only" || target == "read-write"
    let standby = c.server_param("in_hot_standby")
    var status = standby
    if mode && standby != "on" {
        status = if standby == "off" { c.server_param("default_transaction_read_only") } else { "" }
    }
    if status != "on" && status != "off" {
        let sql_text = if mode { "SHOW transaction_read_only" }
            else { "SELECT CASE WHEN pg_catalog.pg_is_in_recovery() THEN 'on' ELSE 'off' END" }
        let result = c.query_simple(sql_text)
        if !c.ok() { return false }
        status = result.str(0, 0)
    }
    let wanted = if target == "read-only" || target == "standby" { "on" } else { "off" }
    if status != wanted {
        pg_set_err(mut c, "PostgreSQL server does not satisfy target_session_attrs")
        return false
    }
    pg_clear_err(mut c)
    true
}

// Attempts share the wire buffers but no authentication, status or unread
// messages from a failed peer. Each transport is closed before the next dial.
fn pg_next_endpoint(mut c: PgConn, take peer: PgConfig) {
    c.cfg = take peer
    c.is_tls = false
    c.channel_bound = false
    c.backend_pid = 0
    c.secret_key = 0
    c.tx_state = 73
    c.rx_pos = 0
    c.rx_buf.clear()
    c.tx_buf.clear()
    c.server_params.clear()
    c.notify_pids.clear()
    c.notify_chans.clear()
    c.notify_payloads.clear()
    c.notify_head = 0
    c.notice_sevs.clear()
    c.notice_codes.clear()
    c.notice_msgs.clear()
    c.notice_dets.clear()
    c.notice_hints.clear()
    c.notice_head = 0
    pg_clear_err(mut c)
}

// ===========================================================================
// 6. Wire Message Builders (Extended Query, Prepared Cache & Binary Params)
// ===========================================================================

// Appends a `Parse` ('P') message to `c.tx_buf`
fn pg_write_parse(mut c: PgConn, sname: str, sql: str) {
    let start = c.tx_buf.len()
    c.tx_buf.push(80) // 'P'
    c.tx_buf.push_u32_be(0)
    c.tx_buf.push_str(sname); c.tx_buf.push(0)
    c.tx_buf.push_str(sql); c.tx_buf.push(0)
    c.tx_buf.push_u16_be(0) // let server infer parameter OIDs
    c.tx_buf.write_u32_be(start + 1, c.tx_buf.len() - start - 1)
}

// Appends a `Describe` ('D') message for statement ('S') or portal ('P')
fn pg_write_describe(mut c: PgConn, kind_byte: i64, name: str) {
    let start = c.tx_buf.len()
    c.tx_buf.push(68) // 'D'
    c.tx_buf.push_u32_be(0)
    c.tx_buf.push(kind_byte)
    c.tx_buf.push_str(name); c.tx_buf.push(0)
    c.tx_buf.write_u32_be(start + 1, c.tx_buf.len() - start - 1)
}

// Appends a `Sync` ('S') message
@inline
fn pg_write_sync(mut c: PgConn) {
    c.tx_buf.push(83) // 'S'
    c.tx_buf.push_u32_be(4)
}

// Appends an `Execute` ('E') message for unnamed portal (`""`) with `max_rows` (0 = unlimited)
@inline
fn pg_write_execute(mut c: PgConn, max_rows: i64) {
    c.tx_buf.push(69) // 'E'
    c.tx_buf.push_u32_be(9)
    c.tx_buf.push(0) // portal ""
    c.tx_buf.push_u32_be(max_rows)
}

// PostgreSQL rejects oversized Bind frames at the protocol layer before
// returning a query error (PQ_LARGE_MESSAGE_LIMIT = MaxAllocSize - 1).
const PG_BIND_LIMIT: i64 = 0x3FFFFFFE

// Reserved prefix inside `PgParams.wire` so `pg_send_stmt_exec` can write the
// Bind header in-place before the parameters and send in ONE zero-copy syscall.
const PG_WIRE_PAD: i64 = 32

// Ordered binary arguments are already a complete sequence of length-prefixed
// wire values. Only a rebind, a gap or a text conversion needs a slot index.
struct PgParams {
    result_formats: i64,
    pub oids: Vec[i64],
    pub wire: Bytes,
    pub slots: Vec[i64], // -1 for omitted, otherwise (wire offset << 1) | binary
    pub discarded: i64,
    pub error: str,
}

fn pg_params_new(c: PgConn, sid: i64, n: i64) -> PgParams {
    // Snapshot the description so a statement can still be bound safely
    // after its connection clears or grows the prepared statement cache.
    var oids = Vec.with_capacity(n)
    var formats = 0
    if sid >= 0 {
        // The protocol permits one code for all binary columns and no
        // codes for all text. Only mixed results need per-column codes.
        let cols = c.stmt_c_count[sid]
        if cols > 0 {
            let first = c.stmt_c_start[sid]
            formats = c.stmt_col_fmts[first]
            for i in 1..cols {
                if c.stmt_col_fmts[first + i] != formats { formats = cols; break }
            }
        }
        let start = c.stmt_p_start[sid]
        for i in 0..n { oids.push(c.stmt_param_oids[start + i]) }
    }
    var w = Bytes.with_capacity(PG_WIRE_PAD + 32 + 12 * n)
    w.set_len(PG_WIRE_PAD)
    PgParams {
        result_formats: formats, oids: oids, wire: w,
        slots: Vec.new(), discarded: 0, error: "",
    }
}

@inline
fn pg_value_span(data: Bytes, offset: i64) -> i64 {
    let len = data.read_u32_be(offset)
    if len == 0xFFFFFFFF { return 4 }
    4 + len
}

// Rebinding a non-tail slot leaves its old value unreachable. Reclaim this
// space in batches so repeated replacements cannot grow the buffer forever.
fn pg_compact_params(mut p: PgParams) {
    var compact = Bytes.with_capacity(p.wire.len() - p.discarded)
    compact.set_len(PG_WIRE_PAD)
    for i in 0..p.slots.len() {
        let entry = p.slots[i]
        if entry < 0 { continue }
        let off = entry >> 1
        p.slots[i] = (compact.len() << 1) | (entry & 1)
        compact.push_bytes_slice(p.wire, off, pg_value_span(p.wire, off))
    }
    p.wire = take compact
    p.discarded = 0
}

fn pg_index_param(mut p: PgParams, bound: i64, idx: i64, binary: bool) {
    if p.slots.len() == 0 {
        var off: i64 = PG_WIRE_PAD
        for i in 0..bound {
            p.slots.push((off << 1) | 1)
            off += pg_value_span(p.wire, off)
        }
        while p.slots.len() < p.oids.len() { p.slots.push(-1) }
    }
    let prev = p.slots[idx - 1]
    if prev >= 0 {
        let off = prev >> 1
        let span = pg_value_span(p.wire, off)
        if off + span == p.wire.len() {
            p.wire.truncate(off)
        } else {
            p.slots[idx - 1] = -1
            p.discarded += span
            if p.discarded >= 4096 && p.discarded * 2 >= (p.wire.len() - PG_WIRE_PAD) {
                pg_compact_params(mut p)
            }
        }
    }
    p.slots[idx - 1] = (p.wire.len() << 1) | (if binary { 1 } else { 0 })
}

// Validate before touching the shared send buffer. A pipeline may already
// contain previously queued messages when an invalid binding is discovered.
@hot
fn pg_write_bind(mut c: PgConn, sid: i64, params: PgParams, bound: i64, portal: str) -> bool {
    if hint.unlikely(params.error != "") {
        pg_set_err(mut c, params.error)
        return false
    }
    let nparams = params.oids.len()
    if hint.unlikely(sid < 0 || sid >= c.stmt_p_count.len() || c.stmt_p_count[sid] != nparams ||
                     bound < 0 || bound > nparams) {
        pg_set_err(mut c, "invalid PostgreSQL statement parameters")
        return false
    }
    let sname = c.stmt_names.get(sid)
    let cstart = c.stmt_c_start[sid]
    let sc_cnt = params.result_formats
    let indexed = params.slots.len() != 0
    let formats = if indexed { nparams } else if nparams == 0 { 0 } else { 1 }
    let payload_len = params.wire.len() - PG_WIRE_PAD
    var size = 12 + str.len(sname) + str.len(portal) + 2 * (formats + sc_cnt) +
               payload_len - params.discarded
    if indexed {
        for i in 0..nparams { if params.slots[i] < 0 { size += 4 } }
    } else {
        size += 4 * (nparams - bound)
    }
    if hint.unlikely(size > PG_BIND_LIMIT) {
        pg_set_err(mut c, "PostgreSQL Bind message exceeds the wire length limit")
        return false
    }
    c.tx_buf.reserve(size + 1)
    c.tx_buf.push(66)
    c.tx_buf.push_u32_be(size)
    if portal != "" { pg_bytes_push_str_len(mut c.tx_buf, portal, str.len(portal)) }
    c.tx_buf.push(0)
    pg_bytes_push_str_len(mut c.tx_buf, sname, str.len(sname))
    c.tx_buf.push(0)
    if !indexed {
        // A single binary format code covers every parameter, including NULLs.
        if nparams > 0 { c.tx_buf.push_u32_be(0x00010001) }
        else { c.tx_buf.push_u16_be(0) }
        c.tx_buf.push_u16_be(nparams)
        if payload_len > 0 { c.tx_buf.push_bytes_slice(params.wire, PG_WIRE_PAD, payload_len) }
        for i in bound..nparams { c.tx_buf.push_u32_be(-1) }
    } else {
        c.tx_buf.push_u16_be(nparams)
        for i in 0..nparams { c.tx_buf.push_u16_be(params.slots[i] & 1) }
        c.tx_buf.push_u16_be(nparams)
        for i in 0..nparams {
            let entry = params.slots[i]
            if entry < 0 {
                c.tx_buf.push_u32_be(-1)
            } else {
                let off = entry >> 1
                c.tx_buf.push_bytes_slice(params.wire, off, pg_value_span(params.wire, off))
            }
        }
    }
    c.tx_buf.push_u16_be(sc_cnt)
    for i in 0..sc_cnt { c.tx_buf.push_u16_be(c.stmt_col_fmts[cstart + i]) }
    true
}

// Zero-copy fast path for sending `Bind + Execute(0) + Sync` directly out of `params.wire`
// without copying large parameter payloads into `c.tx_buf`! Falls back to `pg_write_bind`
// for indexed/sparse parameters or oversized statement names.
@hot
fn pg_send_stmt_exec(mut c: PgConn, sid: i64, mut params: PgParams, bound: i64) -> bool {
    if hint.unlikely(params.error != "") {
        pg_set_err(mut c, params.error)
        return false
    }
    let nparams = params.oids.len()
    if hint.likely(params.slots.len() == 0 && bound == nparams &&
                   sid >= 0 && sid < c.stmt_p_count.len() && c.stmt_p_count[sid] == nparams &&
                   c.open_portals == 0 && !c.active_pipeline && !c.in_copy && !c.out_copy) {
        let sname = c.stmt_names.get(sid)
        let sn = str.len(sname)
        let fmt_bytes = if nparams > 0 { 4 } else { 2 }
        let hdr_len = 9 + sn + fmt_bytes
        let sc_cnt = params.result_formats
        let payload_len = params.wire.len() - PG_WIRE_PAD
        let bind_size = (hdr_len - 1) + payload_len + 2 + 2 * sc_cnt
        if hint.likely(hdr_len <= PG_WIRE_PAD && bind_size <= PG_BIND_LIMIT) {
            let hdr_start = PG_WIRE_PAD - hdr_len
            let saved_len = params.wire.len()
            let tail_len = 2 + 2 * sc_cnt + 15
            params.wire.reserve(tail_len)
            let wp = __mem.ptr_of(params.wire)
            let data = __mem.load_i64(wp, 0)
            var pos = hdr_start
            __mem.store_u8(data, pos, 66); pos += 1
            __mem.store_u32(data, pos, __cpu.bswap32(bind_size & 0xFFFFFFFF)); pos += 4
            __mem.store_u8(data, pos, 0); pos += 1 // unnamed portal ""
            if sn > 0 { __mem.memcpy(data + pos, __mem.ptr_of(sname), sn); pos += sn }
            __mem.store_u8(data, pos, 0); pos += 1
            if nparams > 0 {
                __mem.store_u32(data, pos, __cpu.bswap32(0x00010001)); pos += 4
            } else {
                __mem.store_u8(data, pos, 0); __mem.store_u8(data, pos + 1, 0); pos += 2
            }
            __mem.store_u8(data, pos, (nparams >> 8) & 0xFF)
            __mem.store_u8(data, pos + 1, nparams & 0xFF)

            // Append result format codes + Execute(0) + Sync directly after parameters
            var tp = saved_len
            __mem.store_u8(data, tp, (sc_cnt >> 8) & 0xFF)
            __mem.store_u8(data, tp + 1, sc_cnt & 0xFF)
            tp += 2
            if sc_cnt == 1 {
                let f0 = c.stmt_col_fmts[c.stmt_c_start[sid]]
                __mem.store_u8(data, tp, (f0 >> 8) & 0xFF)
                __mem.store_u8(data, tp + 1, f0 & 0xFF)
                tp += 2
            } else if sc_cnt > 1 {
                let cstart = c.stmt_c_start[sid]
                for i in 0..sc_cnt {
                    let fi = c.stmt_col_fmts[cstart + i]
                    __mem.store_u8(data, tp, (fi >> 8) & 0xFF)
                    __mem.store_u8(data, tp + 1, fi & 0xFF)
                    tp += 2
                }
            }
            // Execute ('E', len=9, portal="", max_rows=0)
            __mem.store_u8(data, tp, 69); tp += 1
            __mem.store_u32(data, tp, 0x09000000); tp += 4
            __mem.store_u8(data, tp, 0); tp += 1
            __mem.store_u32(data, tp, 0); tp += 4
            // Sync ('S', len=4)
            __mem.store_u8(data, tp, 83); tp += 1
            __mem.store_u32(data, tp, 0x04000000); tp += 4
            __mem.store_i64(wp, 8, tp)

            c.copy_completed = false
            c.copy_request = 66
            let total = tp - hdr_start
            let ok = if c.is_tls {
                c.tls.write_all_slice(params.wire, hdr_start, total)
            } else {
                c.sock.write_all_slice(params.wire, hdr_start, total)
            }
            __mem.store_i64(wp, 8, saved_len)
            if !ok {
                c.in_copy = false
                c.out_copy = false
                pg_set_err(mut c, "pg_write_failed")
                c.valid = false
            }
            return ok
        }
    }
    c.tx_buf.clear()
    if !pg_write_bind(mut c, sid, params, bound, "") { return false }
    pg_write_execute(mut c, 0)
    pg_write_sync(mut c)
    pg_flush_tx(mut c)
}

// Prepares (or hits connection cache for!) `sql`. Returns cached `sid >= 0`, or `-1` on error.
fn pg_prepare_cached(mut c: PgConn, sql: str) -> i64 {
    if !c.valid { pg_set_err(mut c, "connection is not valid"); return -1 }
    let cached = c.stmt_sql_map.get_or(sql, -1)
    if hint.likely(cached >= 0) { return cached }

    pg_clear_err(mut c)
    c.stmt_seq += 1
    let sname = str.concat("g", str.from_i64(c.stmt_seq))

    // Send Parse + Describe('S') + Sync in ONE write_all()!
    c.tx_buf.clear()
    pg_write_parse(mut c, sname, sql)
    pg_write_describe(mut c, 83, sname) // 'S'
    pg_write_sync(mut c)
    if !pg_flush_tx(mut c) { return -1 }

    let pstart = c.stmt_param_oids.len()
    var pcnt: i64 = 0
    let cstart = c.stmt_col_names.len()
    var ccnt: i64 = 0
    var had_err = false

    while true {
        let mt = pg_read_msg_fast(mut c)
        if mt < 0 { return -1 }
        let boff = c.tmp_meta[0]; let blen = c.tmp_meta[1]
        if mt == 49 { // '1' ParseComplete
        } else if mt == 116 { // 't' ParameterDescription
            if blen >= 2 {
                pcnt = c.rx_buf.read_u16_be(boff)
                var pi: i64 = 0
                while pi < pcnt && boff + 2 + pi * 4 + 4 <= boff + blen {
                    c.stmt_param_oids.push(c.rx_buf.read_u32_be(boff + 2 + pi * 4))
                    pi += 1
                }
            }
        } else if mt == 84 { // 'T' RowDescription
            if blen >= 2 {
                ccnt = c.rx_buf.read_u16_be(boff)
                var p = boff + 2
                let end = boff + blen
                var ci: i64 = 0
                while ci < ccnt && p < end {
                    let nul = c.rx_buf.find_byte(0, p)
                    if nul < 0 || nul + 19 > end { break }
                    c.stmt_col_names.push(c.rx_buf.slice_str(p, nul - p))
                    let oid = c.rx_buf.read_u32_be(nul + 7)
                    c.stmt_col_oids.push(oid)
                    c.stmt_col_fmts.push(pg_oid_binary_fmt(oid))
                    p = nul + 19
                    ci += 1
                }
            }
        } else if mt == 110 { // 'n' NoData
            ccnt = 0
        } else if mt == 69 { // 'E' ErrorResponse
            pg_parse_error_fields(mut c, boff, blen, true)
            had_err = true
        } else if mt == 90 { // 'Z' ReadyForQuery
            if blen >= 1 { c.tx_state = c.rx_buf[boff] }
            if c.rx_pos == c.rx_buf.len() { c.rx_buf.clear(); c.rx_pos = 0 }
            break
        } else {
            let _ = pg_handle_async_msg(mut c, mt, boff, blen)
        }
    }

    if !had_err && (pcnt != c.stmt_param_oids.len() - pstart || ccnt != c.stmt_col_names.len() - cstart) {
        pg_set_err(mut c, "incomplete PostgreSQL statement metadata")
        had_err = true
    }
    if had_err {
        c.stmt_param_oids.set_len(pstart)
        while c.stmt_col_names.len() > cstart { let _ = c.stmt_col_names.pop() }
        c.stmt_col_oids.set_len(cstart)
        c.stmt_col_fmts.set_len(cstart)
        return -1
    }

    let sid = c.stmt_names.len()
    c.stmt_names.push(sname)
    c.stmt_p_start.push(pstart)
    c.stmt_p_count.push(pcnt)
    c.stmt_c_start.push(cstart)
    c.stmt_c_count.push(ccnt)
    c.stmt_generation.push(c.stmt_seq)
    c.stmt_last_rows.push(16)
    c.stmt_last_slab.push(0)
    c.stmt_row_meta.push(pg_row_meta_build(c, cstart, ccnt))
    c.stmt_sql_map.insert(sql, sid)
    sid
}

// ===========================================================================
// 7. Prepared Statement (`PgStmt`) — Fluent Binary Binding & Zero-Alloc Paths
// ===========================================================================

/// Cached server-side PostgreSQL prepared statement with automatic binary wire encoding,
/// fluent chainable binding, and zero-allocation scalar/exec fast paths.
pub struct PgStmt {
    pub conn: PgConn,
    pub sid: i64,
    generation: i64,
    epoch: i64,
    pub sql: str,
    pub params: PgParams,
    pub next_bind: i64,
    pub bound_count: i64,
}

// Drain consecutive complete DataRows already in the buffer with hoisted buffer
// pointers and capacities. Partial frames and non-row messages stay with the
// regular reader for refill and dispatch.
@hot
fn pg_prepared_data(mut c: PgConn, boff: i64, blen: i64, meta: PgRowMeta, mut rows: PgRows) -> bool {
    let buf = c.rx_buf
    let bptr = __mem.ptr_of(buf)
    let buf_end = __mem.load_i64(bptr, 8)
    let base = __mem.load_i64(bptr, 0)
    let nc = rows.ncols
    let dptr = __mem.load_i64(__mem.ptr_of(meta.dec_tags), 0)
    let tptr = __mem.ptr_of(rows.tags)
    let vptr = __mem.ptr_of(rows.vals)
    let sptr = __mem.ptr_of(rows.slab)
    var tlen = __mem.load_i64(tptr, 8)
    var tcap = __mem.load_i64(tptr, 16)
    var tbase = __mem.load_i64(tptr, 0)
    var vlen = __mem.load_i64(vptr, 8)
    var vcap = __mem.load_i64(vptr, 16)
    var vbase = __mem.load_i64(vptr, 0)
    var slen = __mem.load_i64(sptr, 8)
    var scap = __mem.load_i64(sptr, 16)
    var sbase = __mem.load_i64(sptr, 0)
    var nrows = rows.nrows

    var cur_off = boff
    var cur_len = blen
    var pos = c.rx_pos
    while true {
        if hint.unlikely(cur_len < 2 || cur_off < 0 || cur_off + cur_len > buf_end || pg_raw_u16_be(base, cur_off) != nc) {
            __mem.store_i64(tptr, 8, tlen)
            __mem.store_i64(vptr, 8, vlen)
            __mem.store_i64(sptr, 8, slen)
            rows.nrows = nrows
            c.rx_pos = pos
            return pg_bad_row(mut c)
        }
        if hint.unlikely(tcap - tlen < nc) {
            __mem.store_i64(tptr, 8, tlen)
            rows.tags.reserve(if nc > 64 { nc } else { nc * 64 })
            tcap = __mem.load_i64(tptr, 16)
            tbase = __mem.load_i64(tptr, 0)
        }
        if hint.unlikely(vcap - vlen < nc) {
            __mem.store_i64(vptr, 8, vlen)
            rows.vals.reserve(if nc > 64 { nc } else { nc * 64 })
            vcap = __mem.load_i64(vptr, 16)
            vbase = __mem.load_i64(vptr, 0)
        }
        let tdata = tbase + tlen
        let vdata = vbase + vlen * 8
        let slab_mark = slen
        var p = cur_off + 2
        let rend = cur_off + cur_len
        var ci: i64 = 0
        var ok = true
        while ci < nc {
            if hint.unlikely(rend - p < 4) { ok = false; break }
            let flen = pg_raw_u32_be(base, p)
            p += 4
            if flen == 0xffffffff {
                __mem.store_u8(tdata, ci, PG_NULL)
                __mem.store_i64(vdata, ci * 8, 0)
            } else {
                if hint.unlikely(flen > rend - p) { ok = false; break }
                let dec = __mem.load_u8(dptr, ci)
                if dec == DEC_INT4 {
                    let v = if hint.likely(flen == 4) { pg_raw_i32_be(base, p) } else { 0 }
                    __mem.store_u8(tdata, ci, PG_INT)
                    __mem.store_i64(vdata, ci * 8, v)
                } else if dec == DEC_TEXT_RAW {
                    let off = slen
                    if flen > 0 {
                        if hint.unlikely(scap - off < flen) {
                            __mem.store_i64(sptr, 8, off)
                            rows.slab.reserve(if flen > 4096 { flen } else { 4096 })
                            scap = __mem.load_i64(sptr, 16)
                            sbase = __mem.load_i64(sptr, 0)
                        }
                        __mem.memcpy(sbase + off, base + p, flen)
                        slen = off + flen
                    }
                    __mem.store_u8(tdata, ci, PG_TEXT)
                    __mem.store_i64(vdata, ci * 8, pg_pack_ref(off, flen))
                } else if dec == DEC_FLOAT8 {
                    let v = if hint.likely(flen == 8) { pg_raw_u64_be(base, p) } else { 0 }
                    __mem.store_u8(tdata, ci, PG_FLOAT)
                    __mem.store_i64(vdata, ci * 8, v)
                } else if dec == DEC_BOOL {
                    let v = if hint.likely(flen >= 1) && __mem.load_u8(base, p) != 0 { 1 } else { 0 }
                    __mem.store_u8(tdata, ci, PG_BOOL)
                    __mem.store_i64(vdata, ci * 8, v)
                } else if dec == DEC_INT8 {
                    let v = if hint.likely(flen == 8) { pg_raw_u64_be(base, p) } else { 0 }
                    __mem.store_u8(tdata, ci, PG_INT)
                    __mem.store_i64(vdata, ci * 8, v)
                } else {
                    __mem.store_i64(sptr, 8, slen)
                    var sval: i64 = 0
                    let stag = pg_decode_slow_cell(buf, p, flen, meta.oids[ci], dec, mut rows, mut sval)
                    slen = __mem.load_i64(sptr, 8)
                    scap = __mem.load_i64(sptr, 16)
                    sbase = __mem.load_i64(sptr, 0)
                    __mem.store_u8(tdata, ci, stag)
                    __mem.store_i64(vdata, ci * 8, sval)
                }
                p += flen
            }
            ci += 1
        }
        if hint.unlikely(!ok || p != rend) {
            __mem.store_i64(tptr, 8, tlen)
            __mem.store_i64(vptr, 8, vlen)
            __mem.store_i64(sptr, 8, slab_mark)
            rows.nrows = nrows
            c.rx_pos = pos
            return pg_bad_row(mut c)
        }
        tlen += nc
        vlen += nc
        nrows += 1

        if buf_end - pos < 5 || __mem.load_u8(base, pos) != 68 { break }
        let mlen = pg_raw_u32_be(base, pos + 1)
        if mlen < 4 || mlen > 0x7FFFFFFF || mlen >= buf_end - pos { break }
        cur_off = pos + 5
        cur_len = mlen - 4
        pos += mlen + 1
    }
    __mem.store_i64(tptr, 8, tlen)
    __mem.store_i64(vptr, 8, vlen)
    __mem.store_i64(sptr, 8, slen)
    rows.nrows = nrows
    c.rx_pos = pos
    true
}

// Row metadata stays readable while a result is decoded, even if the server invalidates the statement meanwhile
@inline
fn pg_row_meta(c: PgConn, sid: i64) -> PgRowMeta { __mem.ptr_of(c.stmt_row_meta[sid]) as PgRowMeta }

// Share immutable prepared column metadata (names, OIDs, name index) across results
// and omit slab allocation entirely for fixed-width projections (0 metadata allocs!).
@inline
fn pg_prepared_rows(c: PgConn, sid: i64) -> PgRows {
    let meta = pg_row_meta(c, sid)
    let ccnt = meta.oids.len()
    var est = c.stmt_last_rows[sid]
    if est < 1 { est = 1 }
    if est > 65536 { est = 65536 }
    let cells = est * (if ccnt > 0 { ccnt } else { 1 })
    let slab = if meta.has_varlen {
        var scap = c.stmt_last_slab[sid]
        if scap < est * 16 { scap = est * 16 }
        if scap > 16777216 { scap = 16777216 }
        Bytes.with_capacity(scap)
    } else {
        __mem.ptr_of(meta.empty_slab) as Bytes
    }
    PgRows {
        nrows: 0, ncols: ccnt, affected: 0,
        col_names: (__mem.ptr_of(meta.names) as StrVec), col_oids: (__mem.ptr_of(meta.oids) as Vec), col_name_map: (__mem.ptr_of(meta.name_map) as StrMap),
        vals: Vec.with_capacity(cells),
        tags: Bytes.with_capacity(cells),
        slab: slab,
    }
}

impl PgStmt {
    /// Returns `true` if the statement prepared successfully on the server.
    @inline
    pub fn is_valid(self) -> bool { self.conn.valid && self.epoch == self.conn.stmt_epoch && self.sid >= 0 &&
        self.sid < self.conn.stmt_p_count.len() && self.conn.stmt_p_count[self.sid] >= 0 && self.conn.stmt_generation[self.sid] == self.generation }

    @inline
    fn usable(mut self) -> bool {
        if self.is_valid() { return true }
        if self.sid >= 0 || self.conn.last_ok { pg_set_err(mut self.conn, "closed or stale prepared statement") }
        false
    }

    /// Returns `true` if the statement and last execution succeeded.
    @inline
    pub fn ok(self) -> bool { self.is_valid() && self.params.error == "" && self.conn.last_ok }

    /// Returns the last error message.
    pub fn last_error(self) -> ref str of(self) {
        if self.params.error != "" { return self.params.error }
        self.conn.last_err
    }

    /// Returns the expected parameter count inferred by PostgreSQL `ParameterDescription`.
    @inline
    pub fn param_count(self) -> i64 {
        if !self.is_valid() { return 0 }
        self.conn.stmt_p_count[self.sid]
    }

    /// Returns the output column count inferred by PostgreSQL `RowDescription`.
    @inline
    pub fn col_count(self) -> i64 {
        if !self.is_valid() { return 0 }
        self.conn.stmt_c_count[self.sid]
    }

    /// Clears all slots to NULL, rewinds the argument cursor and clears binding errors.
    @inline
    pub fn reset(mut self) -> ref mut PgStmt of(self) {
        self.next_bind = 1
        self.bound_count = 0
        self.params.wire.set_len(PG_WIRE_PAD)
        self.params.slots.clear()
        self.params.discarded = 0
        if self.params.error != "" {
            if self.conn.last_err == self.params.error { pg_clear_err(mut self.conn) }
            self.params.error = ""
        }
        self
    }

    pub fn clear_bindings(mut self) -> ref mut PgStmt of(self) { self.reset() }

    fn bind_error(mut self, msg: str) {
        self.params.error = msg
        pg_clear_err(mut self.conn)
        pg_set_err(mut self.conn, msg)
    }

    @inline
    fn param_oid(mut self, idx: i64) -> i64 {
        if hint.unlikely(idx <= 0 || idx > self.params.oids.len()) {
            if self.sid >= 0 { self.bind_error("PostgreSQL parameter index out of range") }
            return -1
        }
        self.params.oids[idx - 1]
    }

    @inline
    fn start_param(mut self, idx: i64, binary: bool) {
        if hint.unlikely(!binary || idx != self.bound_count + 1 || self.params.slots.len() != 0) {
            pg_index_param(mut self.params, self.bound_count, idx, binary)
        }
        if idx > self.bound_count { self.bound_count = idx }
    }

    @hot
    @inline
    fn text_param(mut self, idx: i64, s: str, binary: bool) {
        let n = str.len(s)
        self.start_param(idx, binary)
        if hint.unlikely(n > PG_BIND_LIMIT - 4 - (self.params.wire.len() - PG_WIRE_PAD - self.params.discarded)) {
            self.params.wire.push_u32_be(-1)
            self.bind_error("PostgreSQL string exceeds the wire length limit")
            return
        }
        pg_wire_push_len_str(mut self.params.wire, s, n)
    }

    /// Bind an integer to one-based $idx. Values outside a binary type's
    /// range go through PostgreSQL's parser so overflow cannot silently wrap.
    @hot
    @inline
    pub fn bind_i64(mut self, idx: i64, v: i64) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if hint.unlikely(oid < 0) { return self }
        if ((oid == OID_INT4 || oid == OID_DATE) && v >= -2147483648 && v <= 2147483647) ||
           (oid == OID_OID && v >= 0 && v <= 4294967295) {
            self.start_param(idx, true)
            pg_wire_push_len_u32_be(mut self.params.wire, v)
        } else if oid == OID_INT8 || oid == OID_TIMESTAMP || oid == OID_TIMESTAMPTZ {
            self.start_param(idx, true)
            pg_wire_push_len_u64_be(mut self.params.wire, v)
        } else if oid == OID_INT2 && v >= -32768 && v <= 32767 {
            self.start_param(idx, true)
            self.params.wire.push_u32_be(2)
            self.params.wire.push_u16_be(v)
        } else if oid == OID_FLOAT8 {
            self.start_param(idx, true)
            pg_wire_push_len_u64_be(mut self.params.wire, math.f64_to_bits(v as f64))
        } else {
            self.text_param(idx, str.from_i64(v), false)
        }
        self
    }

    /// Bind DATE and TIMESTAMP in local calendar time, TIMESTAMPTZ as a UTC
    /// instant. Sub-microsecond precision is truncated on the wire.
    pub fn bind_datetime(mut self, idx: i64, dt: DateTime) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if !dt.is_valid() || dt.year < -4713 || dt.year > 5874897 ||
           dt.nanos < 0 || dt.nanos >= 1000000000 || dt.offset_secs < -86400 || dt.offset_secs > 86400 ||
           !DateTime.from_ymd_hms(dt.year, dt.month, dt.day, dt.hour, dt.minute, dt.second).is_valid() {
            self.bind_error("invalid PostgreSQL date or timestamp")
            return self
        }
        var seconds = dt.to_unix_sec() - 946684800
        if oid != OID_TIMESTAMPTZ { seconds += dt.offset_secs }
        if oid == OID_DATE {
            var days = seconds / 86400
            if seconds % 86400 < 0 { days -= 1 }
            return self.bind_i64(idx, days)
        }
        if oid != OID_TIMESTAMP && oid != OID_TIMESTAMPTZ {
            self.bind_error("expected date, timestamp or timestamptz parameter")
            return self
        }
        let sub = dt.nanos / 1000
        if seconds > 9223372036854 || (seconds == 9223372036854 && sub >= 775807) {
            self.bind_error("PostgreSQL timestamp out of range")
            return self
        }
        self.bind_i64(idx, seconds * 1000000 + sub)
    }

    pub fn arg_datetime(mut self, dt: DateTime) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_datetime(idx, dt)
    }

    /// Bind a floating-point number in the server's declared precision.
    @hot
    @inline
    pub fn bind_f64(mut self, idx: i64, v: f64) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if hint.unlikely(oid < 0) { return self }
        if oid == OID_FLOAT8 {
            self.start_param(idx, true)
            pg_wire_push_len_u64_be(mut self.params.wire, math.f64_to_bits(v))
        } else if oid == OID_FLOAT4 {
            self.start_param(idx, true)
            pg_wire_push_len_u32_be(mut self.params.wire, math.f32_to_bits(v))
        } else {
            self.text_param(idx, str.from_f64(v, -1), false)
        }
        self
    }

    /// Bind a boolean to one-based $idx.
    @hot
    @inline
    pub fn bind_bool(mut self, idx: i64, v: bool) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if hint.unlikely(oid < 0) { return self }
        let binary = oid == OID_BOOL || oid == 0
        self.start_param(idx, binary)
        pg_wire_push_len_u8(mut self.params.wire, if binary { if v { 1 } else { 0 } } else { if v { 116 } else { 102 } })
        self
    }

    /// Copy a UTF-8 string into the statement at one-based $idx, using binary wire encoding
    /// automatically for TEXT, VARCHAR, BPCHAR, NAME, JSON, JSONB, XML and UUID parameters.
    @hot
    @inline
    pub fn bind_str(mut self, idx: i64, s: str) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if hint.unlikely(oid < 0) { return self }
        if hint.likely(oid == OID_TEXT || oid == OID_VARCHAR || oid == OID_BPCHAR || oid == OID_NAME || oid == OID_JSON || oid == OID_XML || oid == OID_CHAR) {
            self.text_param(idx, s, true)
            return self
        }
        if oid == OID_JSONB {
            let n = str.len(s)
            self.start_param(idx, true)
            if n > PG_BIND_LIMIT - 5 - (self.params.wire.len() - PG_WIRE_PAD - self.params.discarded) {
                self.params.wire.push_u32_be(-1)
                self.bind_error("PostgreSQL JSONB parameter exceeds the wire length limit")
                return self
            }
            self.params.wire.reserve(5 + n)
            self.params.wire.push_u32_be(1 + n)
            self.params.wire.push(1) // JSONB wire format version 1
            pg_bytes_push_str_len(mut self.params.wire, s, n)
            return self
        }
        if oid == OID_UUID {
            var u16 = Bytes.with_capacity(16)
            if pg_parse_uuid_bytes(s, mut u16) {
                self.start_param(idx, true)
                self.params.wire.push_u32_be(16)
                self.params.wire.push_bytes(u16)
                return self
            }
        }
        self.text_param(idx, s, false)
        self
    }

    /// Bind a UUID string in binary 16-byte wire format.
    pub fn bind_uuid(mut self, idx: i64, s: str) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if oid != OID_UUID && oid != 0 {
            self.bind_error("expected a PostgreSQL uuid parameter")
            return self
        }
        var u16 = Bytes.with_capacity(16)
        if !pg_parse_uuid_bytes(s, mut u16) {
            self.bind_error("invalid PostgreSQL UUID string")
            return self
        }
        self.start_param(idx, true)
        self.params.wire.push_u32_be(16)
        self.params.wire.push_bytes(u16)
        self
    }

    pub fn arg_uuid(mut self, s: str) -> ref mut PgStmt of(self) {
        let idx = self.next_bind; self.next_bind += 1
        self.bind_uuid(idx, s)
    }

    /// Bind a JSON/JSONB UTF-8 document in binary wire format (`0x01` + UTF-8 for JSONB).
    pub fn bind_jsonb(mut self, idx: i64, s: str) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if oid == OID_JSON { return self.bind_str(idx, s) }
        if oid != OID_JSONB && oid != 0 {
            self.bind_error("expected a PostgreSQL json or jsonb parameter")
            return self
        }
        let n = str.len(s)
        self.start_param(idx, true)
        if n > PG_BIND_LIMIT - 5 - (self.params.wire.len() - PG_WIRE_PAD - self.params.discarded) {
            self.params.wire.push_u32_be(-1)
            self.bind_error("PostgreSQL JSONB parameter exceeds the wire length limit")
            return self
        }
        self.params.wire.reserve(5 + n)
        self.params.wire.push_u32_be(1 + n)
        self.params.wire.push(1)
        pg_bytes_push_str_len(mut self.params.wire, s, n)
        self
    }

    pub fn arg_jsonb(mut self, s: str) -> ref mut PgStmt of(self) {
        let idx = self.next_bind; self.next_bind += 1
        self.bind_jsonb(idx, s)
    }

    /// Bind an exact decimal string (`"123.4500"`, `"NaN"`, `"Infinity"`, `"-Infinity"`) in PostgreSQL binary NUMERIC format.
    pub fn bind_numeric(mut self, idx: i64, s: str) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if oid != OID_NUMERIC && oid != 0 {
            self.bind_error("expected a PostgreSQL numeric parameter")
            return self
        }
        var enc_buf = Bytes.with_capacity(32)
        if !pg_encode_numeric_binary(s, mut enc_buf) {
            self.bind_error("invalid PostgreSQL numeric value")
            return self
        }
        self.start_param(idx, true)
        self.params.wire.push_u32_be(enc_buf.len())
        self.params.wire.push_bytes(enc_buf)
        self
    }

    pub fn arg_numeric(mut self, s: str) -> ref mut PgStmt of(self) {
        let idx = self.next_bind; self.next_bind += 1
        self.bind_numeric(idx, s)
    }

    /// Copy raw binary data (e.g. BYTEA) into the statement at one-based $idx.
    @inline
    pub fn bind_bytes(mut self, idx: i64, b: Bytes) -> ref mut PgStmt of(self) {
        if self.param_oid(idx) < 0 { return self }
        self.start_param(idx, true)
        if b.len() > PG_BIND_LIMIT - 4 - (self.params.wire.len() - PG_WIRE_PAD - self.params.discarded) {
            self.params.wire.push_u32_be(-1)
            self.bind_error("PostgreSQL binary parameter exceeds the wire length limit")
            return self
        }
        self.params.wire.push_u32_be(b.len())
        self.params.wire.push_bytes(b)
        self
    }

    // A binary array starts with dimension count, NULL flag and element OID.
    // Nonempty vectors have one dimension with lower bound 1. Empty arrays
    // use PostgreSQL's zero-dimensional representation.
    fn start_array(mut self, idx: i64, elem: i64, count: i64, width: i64) -> i64 {
        // PostgreSQL's MaxArraySize is MaxAllocSize / sizeof(Datum).
        if count < 0 || count > 0x07FFFFFF {
            self.bind_error("PostgreSQL array exceeds the element count limit")
            return -1
        }
        self.start_param(idx, true)
        let pos = self.params.wire.len()
        let size = if count == 0 { 12 } else { 20 + count * (4 + width) }
        if size > PG_BIND_LIMIT - 4 - (pos - PG_WIRE_PAD - self.params.discarded) {
            self.params.wire.push_u32_be(-1)
            self.bind_error("PostgreSQL array exceeds the wire length limit")
            return -1
        }
        self.params.wire.reserve(size + 4)
        self.params.wire.push_u32_be(size)
        self.params.wire.push_u32_be(if count == 0 { 0 } else { 1 })
        self.params.wire.push_u32_be(0)
        self.params.wire.push_u32_be(elem)
        if count > 0 {
            self.params.wire.push_u32_be(count)
            self.params.wire.push_u32_be(1)
            if width != 0 { self.params.wire.set_len(pos + 4 + size) }
        }
        pos
    }

    // Preserve a valid length prefix for indexed replacements even when a
    // later element fails. The binding error prevents execution until reset.
    fn array_error(mut self, pos: i64, msg: str) -> ref mut PgStmt of(self) {
        self.params.wire.truncate(pos)
        self.params.wire.push_u32_be(-1)
        self.bind_error(msg)
        self
    }

    /// Bind an owned snapshot of a smallint[], integer[], bigint[] or oid[].
    /// Reject elements outside the declared PostgreSQL type's range.
    @hot
    pub fn bind_i64_array(mut self, idx: i64, values: Vec[i64]) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        let elem = pg_array_element(oid)
        if elem != OID_INT2 && elem != OID_INT4 && elem != OID_INT8 && elem != OID_OID {
            self.bind_error("expected a PostgreSQL integer or oid array parameter")
            return self
        }
        let width = if elem == OID_INT8 { 8 } else if elem == OID_INT2 { 2 } else { 4 }
        let start = self.start_array(idx, elem, values.len(), width)
        if start < 0 { return self }
        var pos = start + 24
        if width == 8 {
            for i in 0..values.len() {
                self.params.wire.write_u32_be(pos, 8)
                self.params.wire.write_u64_be(pos + 4, values[i])
                pos += 12
            }
        } else if width == 4 {
            let min = if elem == OID_OID { 0 } else { -2147483648 }
            let max = if elem == OID_OID { 4294967295 } else { 2147483647 }
            for i in 0..values.len() {
                let v = values[i]
                if hint.unlikely(v < min || v > max) {
                    return self.array_error(start, "PostgreSQL integer or oid array element out of range")
                }
                self.params.wire.write_u64_be(pos, (4 << 32) | (v & 0xFFFFFFFF))
                pos += 8
            }
        } else {
            for i in 0..values.len() {
                let v = values[i]
                if hint.unlikely(v < -32768 || v > 32767) {
                    return self.array_error(start, "PostgreSQL smallint array element out of range")
                }
                self.params.wire.write_u32_be(pos, 2)
                self.params.wire.write_u16_be(pos + 4, v)
                pos += 6
            }
        }
        self
    }

    /// Bind real[] or double precision[]. Reject finite values that would
    /// overflow real or round a nonzero value to zero.
    @hot
    pub fn bind_f64_array(mut self, idx: i64, values: Vec[f64]) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        let elem = pg_array_element(oid)
        if elem != OID_FLOAT4 && elem != OID_FLOAT8 {
            self.bind_error("expected a PostgreSQL floating-point array parameter")
            return self
        }
        let width = if elem == OID_FLOAT4 { 4 } else { 8 }
        let start = self.start_array(idx, elem, values.len(), width)
        if start < 0 { return self }
        var pos = start + 24
        if width == 8 {
            for i in 0..values.len() {
                self.params.wire.write_u32_be(pos, 8)
                self.params.wire.write_u64_be(pos + 4, math.f64_to_bits(values[i]))
                pos += 12
            }
        } else {
            for i in 0..values.len() {
                let v = values[i]
                let bits = math.f32_to_bits(v) & 0xFFFFFFFF
                let magnitude = bits & 0x7FFFFFFF
                if hint.unlikely((magnitude == 0x7F800000 && math.is_finite(v)) ||
                                 (magnitude == 0 && v != 0.0)) {
                    return self.array_error(start, "PostgreSQL real array element out of range")
                }
                self.params.wire.write_u64_be(pos, (4 << 32) | bits)
                pos += 8
            }
        }
        self
    }

    /// Bind boolean[] in binary wire format (pass `Bytes` with 0/1 flags or `Vec[i64]` via `bind_bool_array`).
    pub fn bind_bool_array(mut self, idx: i64, values: Vec[bool]) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if pg_array_element(oid) != OID_BOOL {
            self.bind_error("expected a PostgreSQL boolean array parameter")
            return self
        }
        let start = self.start_array(idx, OID_BOOL, values.len(), 1)
        if start < 0 { return self }
        var pos = start + 24
        for i in 0..values.len() {
            self.params.wire.write_u32_be(pos, 1)
            self.params.wire[pos + 4] = if values[i] { 1 } else { 0 }
            pos += 5
        }
        self
    }

    /// Bind bytea[] in binary wire format.
    pub fn bind_bytes_array(mut self, idx: i64, values: Vec[Bytes]) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if pg_array_element(oid) != OID_BYTEA {
            self.bind_error("expected a PostgreSQL bytea array parameter")
            return self
        }
        let start = self.start_array(idx, OID_BYTEA, values.len(), 0)
        if start < 0 || values.len() == 0 { return self }
        let limit = PG_BIND_LIMIT + PG_WIRE_PAD + self.params.discarded
        for i in 0..values.len() {
            let item: Bytes = values[i]
            let n = item.len()
            if n > limit - self.params.wire.len() - 4 {
                return self.array_error(start, "PostgreSQL bytea array exceeds the wire length limit")
            }
            self.params.wire.push_u32_be(n)
            self.params.wire.push_bytes(item)
        }
        self.params.wire.write_u32_be(start, self.params.wire.len() - start - 4)
        self
    }

    /// Bind uuid[] in binary 16-byte-per-element wire format.
    pub fn bind_uuid_array(mut self, idx: i64, values: StrVec) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if pg_array_element(oid) != OID_UUID {
            self.bind_error("expected a PostgreSQL uuid array parameter")
            return self
        }
        let start = self.start_array(idx, OID_UUID, values.len(), 0)
        if start < 0 || values.len() == 0 { return self }
        var u16 = Bytes.with_capacity(16)
        for i in 0..values.len() {
            u16.clear()
            if !pg_parse_uuid_bytes(values.get(i), mut u16) {
                return self.array_error(start, "invalid UUID in PostgreSQL uuid array")
            }
            self.params.wire.push_u32_be(16)
            self.params.wire.push_bytes(u16)
        }
        self.params.wire.write_u32_be(start, self.params.wire.len() - start - 4)
        self
    }

    /// Bind UTF-8 text[], varchar[] or character[] without SQL or array-literal escaping.
    pub fn bind_str_array(mut self, idx: i64, values: StrVec) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        let elem = pg_array_element(oid)
        if elem != OID_TEXT && elem != OID_VARCHAR && elem != OID_BPCHAR && elem != OID_NAME && elem != OID_JSON && elem != OID_XML {
            self.bind_error("expected a PostgreSQL text, varchar or character array parameter")
            return self
        }
        let start = self.start_array(idx, elem, values.len(), 0)
        if start < 0 || values.len() == 0 { return self }
        let limit = PG_BIND_LIMIT - (self.params.wire.len() - PG_WIRE_PAD - self.params.discarded)
        if !rt_strvec_append_u32_be(mut self.params.wire, values, limit) {
            return self.array_error(start, "invalid UTF-8 or oversized PostgreSQL string array")
        }
        self.params.wire.write_u32_be(start, self.params.wire.len() - start - 4)
        self
    }

    // Binary matrix encoder for rectangular `PgArray` of TEXT, BYTEA, BOOL, UUID, JSONB, NUMERIC, etc.
    fn bind_binary_matrix(mut self, idx: i64, a: PgArray) -> ref mut PgStmt of(self) {
        self.start_param(idx, true)
        let start = self.params.wire.len()
        let dims = a.dimensions.len()
        let elem = a.element_oid
        let hdr_size = 12 + 8 * dims
        let limit = PG_BIND_LIMIT + PG_WIRE_PAD + self.params.discarded
        if hdr_size > limit - start - 4 {
            return self.array_error(start, "PostgreSQL array exceeds the wire length limit")
        }
        self.params.wire.reserve(hdr_size + 4 + a.len() * 8)
        self.params.wire.push_u32_be(0)
        self.params.wire.push_u32_be(dims)
        self.params.wire.push_u32_be(0)
        self.params.wire.push_u32_be(elem)
        for i in 0..dims {
            self.params.wire.push_u32_be(a.dimensions[i])
            self.params.wire.push_u32_be(a.lower_bounds[i])
        }
        var has_null = false
        var tmp = Bytes.with_capacity(32)
        for i in 0..a.refs.len() {
            let rf = a.refs[i]
            if rf == -1 {
                self.params.wire.push_u32_be(-1)
                has_null = true
                continue
            }
            let off = pg_ref_off(rf); let ln = pg_ref_len(rf)
            if elem == OID_TEXT || elem == OID_VARCHAR || elem == OID_BPCHAR || elem == OID_NAME || elem == OID_JSON || elem == OID_XML || elem == OID_CHAR {
                if ln > limit - self.params.wire.len() - 4 { return self.array_error(start, "PostgreSQL array exceeds the wire length limit") }
                self.params.wire.push_u32_be(ln)
                self.params.wire.push_bytes_slice(a.data, off, ln)
            } else if elem == OID_BYTEA {
                if a.raw_bytea {
                    if ln > limit - self.params.wire.len() - 4 { return self.array_error(start, "PostgreSQL array exceeds the wire length limit") }
                    self.params.wire.push_u32_be(ln)
                    self.params.wire.push_bytes_slice(a.data, off, ln)
                } else {
                    let dec = pg_bytea_text(a.data, off, ln)
                    if dec.len() > limit - self.params.wire.len() - 4 { return self.array_error(start, "PostgreSQL array exceeds the wire length limit") }
                    self.params.wire.push_u32_be(dec.len())
                    self.params.wire.push_bytes(dec)
                }
            } else if elem == OID_BOOL {
                let b = if ln > 0 && (a.data[off] == 116 || a.data[off] == 84 || a.data[off] == 49) { 1 } else { 0 }
                pg_wire_push_len_u8(mut self.params.wire, b)
            } else if elem == OID_JSONB {
                if ln > limit - self.params.wire.len() - 5 { return self.array_error(start, "PostgreSQL array exceeds the wire length limit") }
                self.params.wire.push_u32_be(1 + ln)
                self.params.wire.push(1)
                self.params.wire.push_bytes_slice(a.data, off, ln)
            } else if elem == OID_UUID {
                tmp.clear()
                if !pg_parse_uuid_bytes(a.data.slice_str(off, ln), mut tmp) {
                    return self.array_error(start, "invalid UUID element in PostgreSQL array")
                }
                self.params.wire.push_u32_be(16)
                self.params.wire.push_bytes(tmp)
            } else if elem == OID_NUMERIC {
                tmp.clear()
                if !pg_encode_numeric_binary(a.data.slice_str(off, ln), mut tmp) {
                    return self.array_error(start, "invalid numeric element in PostgreSQL array")
                }
                self.params.wire.push_u32_be(tmp.len())
                self.params.wire.push_bytes(tmp)
            }
            if self.params.wire.len() > limit {
                return self.array_error(start, "PostgreSQL array exceeds the wire length limit")
            }
        }
        if has_null { self.params.wire.write_u32_be(start + 8, 1) }
        self.params.wire.write_u32_be(start, self.params.wire.len() - start - 4)
        self
    }

    /// Bind a rectangular PostgreSQL array, preserving NULLs and lower bounds.
    pub fn bind_array(mut self, idx: i64, a: PgArray) -> ref mut PgStmt of(self) {
        let oid = self.param_oid(idx)
        if oid < 0 { return self }
        if !a.is_valid() || pg_array_element(oid) != a.element_oid ||
           !pg_array_shape(a.dimensions, a.lower_bounds, a.len()) {
            self.bind_error("invalid PostgreSQL array shape or element type")
            return self
        }
        let elem = a.element_oid
        if elem == OID_TEXT || elem == OID_VARCHAR || elem == OID_BPCHAR || elem == OID_NAME ||
           elem == OID_JSON || elem == OID_XML || elem == OID_CHAR || elem == OID_BYTEA ||
           elem == OID_BOOL || elem == OID_JSONB || elem == OID_UUID || elem == OID_NUMERIC {
            return self.bind_binary_matrix(idx, a)
        }
        self.start_param(idx, false)
        let start = self.params.wire.len()
        let limit = PG_BIND_LIMIT + PG_WIRE_PAD + self.params.discarded
        self.params.wire.push_u32_be(0)
        var explicit = false
        for lo in a.lower_bounds { if lo != 1 { explicit = true; break } }
        if explicit {
            for i in 0..a.dimensions.len() {
                let lo = a.lower_bounds[i]
                self.params.wire.push(91)
                self.params.wire.push_str(str.from_i64(lo))
                self.params.wire.push(58)
                self.params.wire.push_str(str.from_i64(lo + a.dimensions[i] - 1))
                self.params.wire.push(93)
            }
            self.params.wire.push(61)
        }
        if pg_array_write(mut self.params.wire, a, 0, 0, limit) < 0 {
            return self.array_error(start, "PostgreSQL array exceeds the wire length limit")
        }
        self.params.wire.write_u32_be(start, self.params.wire.len() - start - 4)
        self
    }

    /// Bind the next parameter from an owned array.
    pub fn arg_array(mut self, values: PgArray) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_array(idx, values)
    }

    /// Bind the next parameter as a PostgreSQL integer array.
    @inline
    pub fn arg_i64_array(mut self, values: Vec[i64]) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_i64_array(idx, values)
    }

    /// Bind the next parameter as a PostgreSQL floating-point array.
    @inline
    pub fn arg_f64_array(mut self, values: Vec[f64]) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_f64_array(idx, values)
    }

    /// Bind the next parameter as a PostgreSQL boolean array.
    @inline
    pub fn arg_bool_array(mut self, values: Vec[bool]) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_bool_array(idx, values)
    }

    /// Bind the next parameter as a PostgreSQL bytea array.
    @inline
    pub fn arg_bytes_array(mut self, values: Vec[Bytes]) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_bytes_array(idx, values)
    }

    /// Bind the next parameter as a PostgreSQL uuid array.
    @inline
    pub fn arg_uuid_array(mut self, values: StrVec) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_uuid_array(idx, values)
    }

    /// Bind the next parameter as a PostgreSQL string array.
    @inline
    pub fn arg_str_array(mut self, values: StrVec) -> ref mut PgStmt of(self) {
        let idx = self.next_bind
        self.next_bind += 1
        self.bind_str_array(idx, values)
    }

    /// Bind NULL to one-based $idx.
    @inline
    pub fn bind_null(mut self, idx: i64) -> ref mut PgStmt of(self) {
        if self.param_oid(idx) < 0 { return self }
        self.start_param(idx, true)
        self.params.wire.push_u32_be(-1)
        self
    }

    /// Auto-positional fluent binding (`$1`, `$2`, ...): `stmt.reset().arg_i64(1).arg_str("alice")`.
    @hot
    @inline
    pub fn arg_i64(mut self, v: i64) -> ref mut PgStmt of(self) {
        let i = self.next_bind; self.next_bind = i + 1
        self.bind_i64(i, v)
    }

    @hot
    @inline
    pub fn arg_f64(mut self, v: f64) -> ref mut PgStmt of(self) {
        let i = self.next_bind; self.next_bind = i + 1
        self.bind_f64(i, v)
    }

    @hot
    @inline
    pub fn arg_bool(mut self, v: bool) -> ref mut PgStmt of(self) {
        let i = self.next_bind; self.next_bind = i + 1
        self.bind_bool(i, v)
    }

    @hot
    @inline
    pub fn arg_str(mut self, s: str) -> ref mut PgStmt of(self) {
        let i = self.next_bind; self.next_bind = i + 1
        self.bind_str(i, s)
    }

    @inline
    pub fn arg_bytes(mut self, b: Bytes) -> ref mut PgStmt of(self) {
        let i = self.next_bind; self.next_bind = i + 1
        self.bind_bytes(i, b)
    }

    @inline
    pub fn arg_null(mut self) -> ref mut PgStmt of(self) {
        let i = self.next_bind; self.next_bind = i + 1
        self.bind_null(i)
    }

    @inline
    fn eff_nparams(self) -> i64 {
        self.bound_count
    }

    /// Executes the prepared statement (`Bind + Execute + Sync` in 1 zero-copy syscall!) and returns
    /// affected rows (or `-1` on error) with ZERO `PgRows` heap allocation.
    @hot
    pub fn exec(mut self) -> i64 {
        if hint.unlikely(!self.usable()) { return -1 }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return -1 }

        var affected: i64 = 0
        var had_err = false
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { return -1 }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 67 { // 'C' CommandComplete
                affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
            } else if mt == 69 { // 'E' ErrorResponse
                pg_parse_error_fields(mut self.conn, boff, blen, true)
                had_err = true
            } else if mt == 90 { // 'Z' ReadyForQuery
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 68 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if had_err { return -1 }
        self.conn.last_affected = affected
        affected
    }

    /// Executes the prepared statement and returns `true` iff it succeeded.
    @inline
    pub fn run(mut self) -> bool { self.exec() >= 0 }

    /// Executes the prepared statement (`Bind + Execute + Sync` in 1 zero-copy syscall!) and decodes
    /// all binary/text wire rows directly into a flat-arena `PgRows`.
    @hot
    pub fn query(mut self) -> PgRows {
        if hint.unlikely(!self.usable()) { return pg_rows_empty() }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return pg_rows_empty() }

        let meta = pg_row_meta(self.conn, self.sid)
        var rows = pg_prepared_rows(self.conn, self.sid)

        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { return rows }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if hint.likely(mt == 68) { // 'D' DataRow
                if !pg_prepared_data(mut self.conn, boff, blen, meta, mut rows) { return rows }
            } else if mt == 67 { // 'C' CommandComplete
                rows.affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
                self.conn.last_affected = rows.affected
            } else if mt == 69 { // 'E' ErrorResponse
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 { // 'Z' ReadyForQuery
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if self.epoch == self.conn.stmt_epoch {
            self.conn.stmt_last_rows[self.sid] = rows.nrows
            if meta.has_varlen { self.conn.stmt_last_slab[self.sid] = rows.slab.len() }
        }
        rows
    }

    /// Zero-allocation repeated query path: clears and reuses the caller's `PgRows` buffers!
    /// Returns `true` on success.
    @hot
    pub fn query_into(mut self, mut rows: PgRows) -> bool {
        rows.nrows = 0
        rows.affected = 0
        rows.vals.clear()
        rows.tags.clear()
        rows.slab.clear()
        if hint.unlikely(!self.usable()) { return false }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return false }

        let meta = pg_row_meta(self.conn, self.sid)
        rows.ncols = meta.oids.len()
        rows.col_names = (__mem.ptr_of(meta.names) as StrVec)
        rows.col_oids = (__mem.ptr_of(meta.oids) as Vec)
        rows.col_name_map = (__mem.ptr_of(meta.name_map) as StrMap)

        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { return false }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if hint.likely(mt == 68) {
                if !pg_prepared_data(mut self.conn, boff, blen, meta, mut rows) { return false }
            } else if mt == 67 {
                rows.affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
                self.conn.last_affected = rows.affected
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        self.conn.last_ok
    }

    /// Alias for `stmt.query()`.
    pub fn all(mut self) -> PgRows { self.query() }

    /// Zero-allocation scalar fast path: decodes first row's first column as `i64` directly out of `rx_buf`!
    @hot
    pub fn query_i64(mut self) -> i64 {
        if hint.unlikely(!self.usable()) { return 0 }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return 0 }

        let cstart = self.conn.stmt_c_start[self.sid]
        let oid = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_oids[cstart] } else { OID_INT8 }
        let fmt = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_fmts[cstart] } else { 1 }
        var got_val = false
        var res: i64 = 0

        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { return 0 }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 68 && !got_val {
                res = pg_decode_scalar_i64_inplace(self.conn.rx_buf, boff, blen, oid, fmt)
                got_val = true
            } else if mt == 67 {
                self.conn.last_affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 68 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if self.conn.last_ok { res } else { 0 }
    }

    /// Zero-`PgRows`-allocation scalar fast path: decodes first cell as `f64` straight from `rx_buf`.
    @hot
    pub fn query_f64(mut self) -> f64 {
        if hint.unlikely(!self.usable()) { return 0.0 }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return 0.0 }

        let cstart = self.conn.stmt_c_start[self.sid]
        let oid = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_oids[cstart] } else { OID_FLOAT8 }
        let fmt = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_fmts[cstart] } else { 1 }
        var got_val = false
        var res: f64 = 0.0
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { return 0.0 }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 68 && !got_val {
                got_val = true
                if blen >= 6 && self.conn.rx_buf.read_u16_be(boff) >= 1 {
                    let flen = self.conn.rx_buf.read_u32_be(boff + 2)
                    if flen != 0xffffffff && boff + 6 + flen <= boff + blen {
                        let p = boff + 6
                        if fmt == 1 && oid == OID_FLOAT8 && flen == 8 { res = math.f64_from_bits(self.conn.rx_buf.read_u64_be(p)) }
                        else if fmt == 1 && oid == OID_FLOAT4 && flen == 4 { res = math.f32_from_bits(self.conn.rx_buf.read_u32_be(p)) }
                        else if fmt == 1 && (oid == OID_INT4 || oid == OID_INT8 || oid == OID_INT2 || oid == OID_OID) {
                            res = pg_decode_scalar_i64_inplace(self.conn.rx_buf, boff, blen, oid, fmt) as f64
                        } else if fmt == 1 && oid == OID_NUMERIC {
                            var tmp = Bytes.with_capacity(32)
                            pg_format_numeric_into(self.conn.rx_buf, p, flen, mut tmp)
                            res = str.parse_f64_or(tmp.to_str(), 0.0)
                        } else {
                            res = str.parse_f64_or(self.conn.rx_buf.slice_str(p, flen), 0.0)
                        }
                    }
                }
            } else if mt == 67 {
                self.conn.last_affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 68 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if self.conn.last_ok { res } else { 0.0 }
    }

    /// Zero-`PgRows`-allocation scalar fast path: decodes first cell as `str` straight from `rx_buf`.
    @hot
    pub fn query_str(mut self) -> str {
        if hint.unlikely(!self.usable()) { return "" }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return "" }

        let cstart = self.conn.stmt_c_start[self.sid]
        let oid = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_oids[cstart] } else { OID_TEXT }
        let fmt = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_fmts[cstart] } else { 1 }
        var got_val = false
        var res = ""
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { return "" }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 68 && !got_val {
                got_val = true
                if blen >= 6 && self.conn.rx_buf.read_u16_be(boff) >= 1 {
                    let flen = self.conn.rx_buf.read_u32_be(boff + 2)
                    if flen != 0xffffffff && boff + 6 + flen <= boff + blen {
                        let p = boff + 6
                        if fmt == 0 || oid == OID_TEXT || oid == OID_VARCHAR || oid == OID_BPCHAR || oid == OID_NAME || oid == OID_JSON || oid == OID_XML || oid == OID_CHAR {
                            res = self.conn.rx_buf.slice_str(p, flen)
                        } else if pg_array_element(oid) != 0 {
                            res = pg_array_to_text_str(pg_read_binary_array(self.conn.rx_buf, p, flen))
                        } else {
                            var tmp = Bytes.with_capacity(64)
                            pg_format_binary_elem_text(self.conn.rx_buf, p, flen, oid, mut tmp)
                            res = tmp.to_str()
                        }
                    }
                }
            } else if mt == 67 {
                self.conn.last_affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 68 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if self.conn.last_ok { res } else { "" }
    }

    /// Zero-`PgRows`-allocation scalar fast path: decodes first cell as `bool` straight from `rx_buf`.
    @hot
    pub fn query_bool(mut self) -> bool {
        if hint.unlikely(!self.usable()) { return false }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return false }

        let cstart = self.conn.stmt_c_start[self.sid]
        let oid = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_oids[cstart] } else { OID_BOOL }
        let fmt = if self.conn.stmt_c_count[self.sid] > 0 { self.conn.stmt_col_fmts[cstart] } else { 1 }
        var got_val = false
        var res = false
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { return false }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 68 && !got_val {
                got_val = true
                if blen >= 6 && self.conn.rx_buf.read_u16_be(boff) >= 1 {
                    let flen = self.conn.rx_buf.read_u32_be(boff + 2)
                    if flen != 0xffffffff && flen >= 1 && boff + 6 + flen <= boff + blen {
                        let p = boff + 6
                        if fmt == 1 && oid == OID_BOOL { res = self.conn.rx_buf[p] != 0 }
                        else if fmt == 1 && (oid == OID_INT4 || oid == OID_INT8 || oid == OID_INT2) {
                            res = pg_decode_scalar_i64_inplace(self.conn.rx_buf, boff, blen, oid, fmt) != 0
                        } else {
                            let c0 = self.conn.rx_buf[p]
                            res = c0 == 116 || c0 == 84 || c0 == 49
                        }
                    }
                }
            } else if mt == 67 {
                self.conn.last_affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 68 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if self.conn.last_ok { res } else { false }
    }

    /// Executes the prepared statement and streams binary/text wire frames STRAIGHT to compact RFC 8259 JSON
    /// with ZERO intermediate `PgRows` allocation!
    @hot
    pub fn to_json(mut self) -> str {
        if hint.unlikely(!self.usable()) { return "[]" }
        pg_clear_err(mut self.conn)
        if !pg_send_stmt_exec(mut self.conn, self.sid, mut self.params, self.eff_nparams()) { return "[]" }

        let cstart = self.conn.stmt_c_start[self.sid]
        let ccnt = self.conn.stmt_c_count[self.sid]
        var meta = pg_row_meta(self.conn, self.sid)
        if meta.json_koff.len() == 0 && ccnt > 0 {
            var koff = Vec.with_capacity(ccnt + 1)
            let kbuf = json_keys(meta.names, 0, ccnt, mut koff)
            meta.json_kbuf = kbuf
            meta.json_koff = koff
        }
        let kbuf = meta.json_kbuf
        let koff = meta.json_koff
        let dptr = __mem.load_i64(__mem.ptr_of(meta.dec_tags), 0)
        var est = self.conn.stmt_last_rows[self.sid]
        if est < 16 { est = 16 }
        if est > 65536 { est = 65536 }
        var sb = StringBuilder.with_capacity(est * ccnt * 18 + 32)
        sb.push_byte(91) // [
        var nrows: i64 = 0
        var tmp_buf = Bytes.with_capacity(64)

        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { break }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if hint.likely(mt == 68) { // 'D' DataRow — drain all consecutive buffered rows directly to JSON!
                let buf = self.conn.rx_buf
                let buf_end = buf.len()
                let base = __mem.load_i64(__mem.ptr_of(buf), 0)
                var row_off = boff
                var row_len = blen
                var cur_pos = self.conn.rx_pos
                while true {
                    if nrows > 0 { sb.push_byte(44) }
                    let nfields = if row_len >= 2 { pg_raw_u16_be(base, row_off) } else { 0 }
                    var p = row_off + 2
                    let end = row_off + row_len
                    var ci: i64 = 0
                    if hint.unlikely(row_len < 2 || nfields != ccnt) { let _ = pg_bad_row(mut self.conn); return "[]" }
                    while ci < nfields && p + 4 <= end {
                        json_push_key(mut sb, kbuf, koff[ci], koff[ci + 1])
                        let flen = pg_raw_u32_be(base, p)
                        p += 4
                        if flen == 0xffffffff {
                            sb.push_str("null")
                        } else {
                            if hint.unlikely(flen > end - p) { let _ = pg_bad_row(mut self.conn); return "[]" }
                            let dec = __mem.load_u8(dptr, ci)
                            let oid = meta.oids[ci]
                            if dec == DEC_INT4 {
                                let v = if flen == 4 { pg_raw_i32_be(base, p) } else { 0 }
                                if hint.likely(oid == OID_INT4) {
                                    sb.push_i64(v)
                                } else {
                                    tmp_buf.clear()
                                    pg_format_date_into(v, mut tmp_buf)
                                    sb.push_byte(34); sb.push_bytes_slice(tmp_buf, 0, tmp_buf.len()); sb.push_byte(34)
                                }
                            } else if dec == DEC_TEXT_RAW {
                                if oid == OID_JSON { sb.push_bytes_slice(buf, p, flen) }
                                else { json_push_escaped(mut sb, buf, p, flen) }
                            } else if dec == DEC_FLOAT8 {
                                json.write_f64(mut sb, math.f64_from_bits(if flen == 8 { pg_raw_u64_be(base, p) } else { 0 }))
                            } else if dec == DEC_BOOL {
                                sb.push_str(if flen >= 1 && __mem.load_u8(base, p) != 0 { "true" } else { "false" })
                            } else if dec == DEC_INT8 {
                                let v = if flen == 8 { pg_raw_u64_be(base, p) } else { 0 }
                                if hint.likely(oid == OID_INT8) {
                                    sb.push_i64(v)
                                } else {
                                    tmp_buf.clear()
                                    pg_format_timestamp_into(v, oid == OID_TIMESTAMPTZ, mut tmp_buf)
                                    sb.push_byte(34); sb.push_bytes_slice(tmp_buf, 0, tmp_buf.len()); sb.push_byte(34)
                                }
                            } else if dec == DEC_INT2 {
                                var v = if flen == 2 { pg_raw_u16_be(base, p) } else { 0 }
                                if v >= 32768 { v -= 65536 }
                                sb.push_i64(v)
                            } else if dec == DEC_OID {
                                sb.push_i64(if flen == 4 { pg_raw_u32_be(base, p) } else { 0 })
                            } else if dec == DEC_FLOAT4 {
                                json.write_f64(mut sb, math.f32_from_bits(if flen == 4 { pg_raw_u32_be(base, p) } else { 0 }))
                            } else if dec == DEC_JSONB && flen >= 1 {
                                sb.push_bytes_slice(buf, p + 1, flen - 1)
                            } else if dec == DEC_UUID && flen == 16 {
                                tmp_buf.clear()
                                pg_format_uuid_into(buf, p, mut tmp_buf)
                                sb.push_byte(34); sb.push_bytes_slice(tmp_buf, 0, 36); sb.push_byte(34)
                            } else if dec == DEC_BYTEA {
                                sb.push_byte(34); sb.push_str(enc.base64_encode_bytes(buf.slice_copy(p, flen))); sb.push_byte(34)
                            } else if dec == DEC_NUMERIC {
                                if flen >= 6 && buf.read_u16_be(p + 4) >= 0xC000 {
                                    sb.push_str("null")
                                } else {
                                    tmp_buf.clear()
                                    pg_format_numeric_into(buf, p, flen, mut tmp_buf)
                                    sb.push_bytes_slice(tmp_buf, 0, tmp_buf.len())
                                }
                            } else if dec == DEC_BIN_ARRAY {
                                pg_binary_array_json(mut sb, buf, p, flen)
                            } else if dec == DEC_TEXT_PARSE {
                                pg_text_json(mut sb, buf, p, flen, oid)
                            } else {
                                tmp_buf.clear()
                                pg_format_binary_elem_text(buf, p, flen, oid, mut tmp_buf)
                                json_push_escaped(mut sb, tmp_buf, 0, tmp_buf.len())
                            }
                            p += flen
                        }
                        ci += 1
                    }
                    if hint.unlikely(ci != ccnt || p != end) { let _ = pg_bad_row(mut self.conn); return "[]" }
                    if ccnt == 0 { sb.push_byte(123) }
                    sb.push_byte(125) // }
                    nrows += 1
                    if buf_end - cur_pos < 5 || __mem.load_u8(base, cur_pos) != 68 { break }
                    let next_len = pg_raw_u32_be(base, cur_pos + 1)
                    if next_len < 4 || next_len > 0x7FFFFFFF || next_len >= buf_end - cur_pos { break }
                    row_off = cur_pos + 5
                    row_len = next_len - 4
                    cur_pos += next_len + 1
                }
                self.conn.rx_pos = cur_pos
            } else if mt == 67 {
                self.conn.last_affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
                if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                break
            } else if mt != 50 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if self.epoch == self.conn.stmt_epoch { self.conn.stmt_last_rows[self.sid] = nrows }
        sb.push_byte(93) // ]
        sb.finish()
    }

    /// Opens a streaming PostgreSQL Extended Query portal cursor for bounded-memory batch fetching
    /// (`while cursor.fetch(1000) { let batch = cursor.rows(); ... }`).
    pub fn open_cursor(mut self) -> PgCursor of(self) {
        if !self.usable() {
            return PgCursor { conn: self.conn, generation: self.generation, epoch: self.epoch, sid: -1, portal: "", done: true, cur_rows: pg_rows_empty() }
        }
        pg_clear_err(mut self.conn)
        self.conn.stmt_seq += 1
        let portal = str.concat("p", str.from_i64(self.conn.stmt_seq))
        // Bind named portal + Flush ('H') so portal stays open across fetch calls!
        self.conn.tx_buf.clear()
        if !pg_write_bind(mut self.conn, self.sid, self.params, self.eff_nparams(), portal) {
            return PgCursor { conn: self.conn, generation: self.generation, epoch: self.epoch, sid: -1, portal: "", done: true, cur_rows: pg_rows_empty() }
        }
        // Flush ('H')
        self.conn.tx_buf.push(72); self.conn.tx_buf.push_u32_be(4)
        if !pg_flush_tx(mut self.conn) {
            return PgCursor { conn: self.conn, generation: self.generation, epoch: self.epoch, sid: -1, portal: "", done: true, cur_rows: pg_rows_empty() }
        }
        var meta = Vec.zeroed(2)
        while true {
            let mt = pg_read_msg(mut self.conn, mut meta)
            if mt < 0 { return PgCursor { conn: self.conn, generation: self.generation, epoch: self.epoch, sid: -1, portal: "", done: true, cur_rows: pg_rows_empty() } }
            if mt == 50 { break } // '2' BindComplete
            if mt == 69 {
                pg_parse_error_fields(mut self.conn, meta[0], meta[1], true)
                self.conn.tx_buf.clear(); pg_write_sync(mut self.conn); let _ = pg_flush_tx(mut self.conn)
                while true {
                    let m2 = pg_read_msg(mut self.conn, mut meta)
                    if m2 < 0 { break }
                    if m2 == 90 {
                        if meta[1] == 1 { self.conn.tx_state = self.conn.rx_buf[meta[0]] }
                        break
                    }
                }
                return PgCursor { conn: self.conn, generation: self.generation, epoch: self.epoch, sid: -1, portal: "", done: true, cur_rows: pg_rows_empty() }
            }
            let _ = pg_handle_async_msg(mut self.conn, mt, meta[0], meta[1])
        }
        self.conn.open_portals = 1
        PgCursor { conn: self.conn, generation: self.generation, epoch: self.epoch, sid: self.sid, portal: portal, done: false, cur_rows: pg_rows_empty() }
    }

    /// Close the cached server statement and invalidate its other handles.
    pub fn close(mut self) {
        if !self.is_valid() { return }
        self.conn.tx_buf.clear()
        pg_queue_close(mut self.conn, self.sid)
        if !pg_finish_closes(mut self.conn, 1) { return }
        let _ = self.conn.stmt_sql_map.remove(self.sql)
        self.conn.stmt_p_count[self.sid] = -1
        self.sid = -1
        pg_trim_statements(mut self.conn)
    }
}

// Statement IDs index contiguous metadata. Keep live IDs stable and return
// a closed suffix to the allocator, including earlier holes it uncovered.
// Generation checks keep aliases and unsent binds from reusing a recycled ID.
fn pg_trim_statements(mut c: PgConn) {
    var n = c.stmt_names.len()
    while n > 0 && c.stmt_p_count[n - 1] < 0 { n -= 1 }
    if n == c.stmt_names.len() { return }
    let columns = c.stmt_c_start[n]
    c.stmt_param_oids.set_len(c.stmt_p_start[n])
    while c.stmt_col_names.len() > columns { let _ = c.stmt_col_names.pop() }
    c.stmt_col_oids.set_len(columns)
    c.stmt_col_fmts.set_len(columns)
    while c.stmt_names.len() > n { let _ = c.stmt_names.pop() }
    c.stmt_p_start.set_len(n)
    c.stmt_p_count.set_len(n)
    c.stmt_c_start.set_len(n)
    c.stmt_c_count.set_len(n)
    c.stmt_last_rows.set_len(n)
    c.stmt_last_slab.set_len(n)
    c.stmt_row_meta.set_len(n)
    c.stmt_generation.set_len(n)
}

fn pg_queue_close(mut c: PgConn, sid: i64) {
    let name = c.stmt_names.get(sid)
    c.tx_buf.push(67)
    c.tx_buf.push_u32_be(6 + str.len(name))
    c.tx_buf.push(83)
    c.tx_buf.push_str(name)
    c.tx_buf.push(0)
}

fn pg_finish_closes(mut c: PgConn, expected: i64) -> bool {
    pg_write_sync(mut c)
    if !pg_flush_tx(mut c) { return false }
    pg_clear_err(mut c)
    var completed: i64 = 0
    while true {
        let mt = pg_read_msg_fast(mut c)
        if mt < 0 { return false }
        let off = c.tmp_meta[0]
        let n = c.tmp_meta[1]
        if mt == 51 && n == 0 { completed += 1 }
        else if mt == 69 { pg_parse_error_fields(mut c, off, n, true) }
        else if mt == 90 {
            if n == 1 { c.tx_state = c.rx_buf[off] }
            if c.rx_pos == c.rx_buf.len() { c.rx_buf.clear(); c.rx_pos = 0 }
            if n == 1 && completed == expected && c.last_ok { return true }
            // A partially executed batch cannot be reused safely.
            if c.last_ok { pg_set_err(mut c, "incomplete PostgreSQL statement close") }
            c.invalidate_statements()
            return false
        } else if !pg_handle_async_msg(mut c, mt, off, n) {
            pg_set_err(mut c, "unexpected PostgreSQL statement close response")
        }
    }
    false
}

/// Streaming PostgreSQL Extended Query portal cursor for bounded-memory batch fetching.
pub struct PgCursor {
    pub conn: PgConn,
    pub sid: i64,
    generation: i64,
    epoch: i64,
    pub portal: str,
    pub done: bool,
    pub cur_rows: PgRows,
}

impl PgCursor {
    /// Returns `true` if the portal cursor was opened cleanly.
    @inline
    pub fn is_valid(self) -> bool {
        self.sid >= 0 && self.conn.valid && self.epoch == self.conn.stmt_epoch &&
            self.sid < self.conn.stmt_p_count.len() && self.conn.stmt_p_count[self.sid] >= 0 && self.conn.stmt_generation[self.sid] == self.generation
    }

    /// Fetches up to `batch_size` rows from the open portal (`Execute(portal, batch_size) + Flush`).
    /// Returns `true` if one or more rows were fetched into `cursor.rows()`.
    pub fn fetch(mut self, batch_size: i64) -> bool {
        if self.done || !self.is_valid() { return false }
        if self.conn.active_pipeline { pg_set_err(mut self.conn, "pipeline in progress"); return false }
        if batch_size > 2147483647 {
            pg_set_err(mut self.conn, "cursor batch size exceeds PostgreSQL protocol limit")
            return false
        }
        pg_clear_err(mut self.conn)
        let lim = if batch_size <= 0 { 1000 } else { batch_size }
        self.conn.tx_buf.clear()
        self.conn.tx_buf.push(69) // 'E' Execute
        self.conn.tx_buf.push_u32_be(4 + str.len(self.portal) + 1 + 4)
        self.conn.tx_buf.push_str(self.portal); self.conn.tx_buf.push(0)
        self.conn.tx_buf.push_u32_be(lim)
        self.conn.tx_buf.push(72); self.conn.tx_buf.push_u32_be(4) // 'H' Flush
        if !pg_flush_tx(mut self.conn) { self.done = true; return false }

        let meta = pg_row_meta(self.conn, self.sid)
        var rows = PgRows {
            nrows: 0, ncols: meta.oids.len(), affected: 0,
            col_names: (__mem.ptr_of(meta.names) as StrVec), col_oids: (__mem.ptr_of(meta.oids) as Vec), col_name_map: (__mem.ptr_of(meta.name_map) as StrMap),
            vals: Vec.with_capacity((if lim > 1024 { 1024 } else { lim }) * (if meta.oids.len() > 0 { meta.oids.len() } else { 1 })),
            tags: Bytes.with_capacity((if lim > 1024 { 1024 } else { lim }) * (if meta.oids.len() > 0 { meta.oids.len() } else { 1 })),
            slab: if meta.has_varlen { Bytes.with_capacity((if lim > 1024 { 1024 } else { lim }) * 16) } else { Bytes.new() },
        }
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { self.conn.open_portals = 0; self.done = true; self.cur_rows = rows; return false }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 68 { // 'D' DataRow
                if !pg_decode_datarow_fast(self.conn.rx_buf, boff, blen, meta, mut rows) {
                    self.done = true
                    return pg_bad_row(mut self.conn)
                }
            } else if mt == 115 { // 's' PortalSuspended (more rows available!)
                break
            } else if mt == 67 || mt == 73 { // 'C' CommandComplete (exhausted!)
                self.close()
                break
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
                self.close()
                self.cur_rows = rows
                return false
            } else {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        let any = rows.nrows > 0
        self.cur_rows = rows
        any
    }

    /// Returns the batch fetched by the last `fetch()` call.
    pub fn rows(self) -> ref PgRows of(self) { self.cur_rows }

    /// Closes the portal and sends `Sync` to restore connection ReadyForQuery state.
    pub fn close(mut self) {
        if self.done { return }
        if self.conn.active_pipeline { pg_set_err(mut self.conn, "pipeline in progress"); return }
        self.done = true
        if !self.is_valid() { return }
        self.conn.open_portals = 0
        self.conn.tx_buf.clear()
        self.conn.tx_buf.push(67) // 'C' Close portal
        self.conn.tx_buf.push_u32_be(4 + 1 + str.len(self.portal) + 1)
        self.conn.tx_buf.push(80) // 'P'
        self.conn.tx_buf.push_str(self.portal); self.conn.tx_buf.push(0)
        pg_write_sync(mut self.conn)
        if pg_flush_tx(mut self.conn) {
            while true {
                let mt = pg_read_msg_fast(mut self.conn)
                if mt < 0 || mt == 90 {
                    if mt == 90 && self.conn.tmp_meta[1] >= 1 { self.conn.tx_state = self.conn.rx_buf[self.conn.tmp_meta[0]] }
                    if self.conn.rx_pos == self.conn.rx_buf.len() { self.conn.rx_buf.clear(); self.conn.rx_pos = 0 }
                    break
                }
            }
        }
    }
}

// ===========================================================================
// 8. True Wire-Level Pipelining (`PgPipeline`) — 1 Syscall For N Queries!
// ===========================================================================

/// Batch bound statements behind one Sync. After flushing, drain all results
/// before using the connection for another command.
pub struct PgPipeline {
    pub conn: PgConn,
    pub sids: Vec[i64],
    generations: Vec[i64],
    pub flushed: bool,
    pub read_idx: i64,
    pub cur_rows: PgRows,
    pub cur_scalar_i64: i64,
    pub cur_affected: i64,
    // Keep queued wire bytes separate from the connection's scratch buffer.
    // Preparing another statement before sync must not discard earlier binds.
    pending: Bytes,
    epoch: i64,
    failed: bool,
}

impl PgPipeline {
    /// Queue a snapshot of the bound statement. Invalid input cancels the batch.
    @hot
    pub fn push_stmt(mut self, stmt: PgStmt) -> ref mut PgPipeline of(self) {
        if self.flushed || self.failed { return self }
        if self.epoch != self.conn.stmt_epoch || !stmt.is_valid() || stmt.conn != self.conn ||
           self.conn.in_copy || self.conn.out_copy {
            self.failed = true
            self.pending.clear()
            if self.conn.last_ok || stmt.conn != self.conn {
                pg_clear_err(mut self.conn)
                pg_set_err(mut self.conn, "invalid statement or connection for pipeline")
            }
            return self
        }
        if self.sids.len() == 0 { pg_clear_err(mut self.conn) }
        let scratch = self.conn.tx_buf
        self.conn.tx_buf = (__mem.ptr_of(self.pending) as Bytes)
        let ok = pg_write_bind(mut self.conn, stmt.sid, stmt.params, stmt.eff_nparams(), "")
        if ok { pg_write_execute(mut self.conn, 0) }
        self.conn.tx_buf = scratch
        if !ok {
            self.pending.clear()
            self.failed = true
            return self
        }
        self.sids.push(stmt.sid)
        self.generations.push(stmt.generation)
        self
    }

    /// Returns the number of statements queued in this pipeline.
    @inline
    pub fn len(self) -> i64 { self.sids.len() }

    /// Flush the entire batch with a single trailing Sync.
    pub fn sync(mut self) -> bool {
        if self.failed { return false }
        if self.flushed {
            if self.read_idx >= self.sids.len() { return true }
            if !self.conn.is_valid() || self.epoch != self.conn.stmt_epoch || !self.conn.active_pipeline {
                self.failed = true
                return false
            }
            // A refused interleaved operation may have set a local error.
            if !self.conn.last_ok { pg_clear_err(mut self.conn) }
            return true
        }
        self.flushed = true
        if self.sids.len() == 0 { return true }
        if !self.conn.is_valid() || self.conn.in_copy || self.conn.out_copy || self.conn.active_pipeline {
            pg_set_err(mut self.conn, "connection unavailable for pipeline")
            self.failed = true
            return false
        }
        // A statement may have been closed or deallocated after queueing.
        for index in 0..self.sids.len() {
            let sid = self.sids[index]
            if self.epoch != self.conn.stmt_epoch || sid < 0 || sid >= self.conn.stmt_p_count.len() ||
               self.conn.stmt_p_count[sid] < 0 || self.conn.stmt_generation[sid] != self.generations[index] {
                pg_set_err(mut self.conn, "closed or stale pipeline statement")
                self.failed = true
                return false
            }
        }
        pg_clear_err(mut self.conn)
        let scratch = self.conn.tx_buf
        self.conn.tx_buf = (__mem.ptr_of(self.pending) as Bytes)
        pg_write_sync(mut self.conn)
        self.failed = !pg_flush_tx(mut self.conn)
        self.conn.tx_buf = scratch
        self.conn.active_pipeline = !self.failed
        !self.failed
    }

    fn ready(mut self, boff: i64, blen: i64) {
        self.conn.active_pipeline = false
        if blen >= 1 { self.conn.tx_state = self.conn.rx_buf[boff] }
        if self.conn.rx_pos == self.conn.rx_buf.len() {
            self.conn.rx_buf.clear()
            self.conn.rx_pos = 0
        }
        self.read_idx = self.sids.len()
        self.failed = !self.conn.last_ok
    }

    // PostgreSQL skips all operations up to Sync on error. Even after the
    // final CommandComplete, implicit commit can still raise an error.
    fn drain(mut self) -> i64 {
        var affected: i64 = 0
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { self.conn.active_pipeline = false; self.failed = true; return -1 }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 67 {
                affected += pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen)
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                self.ready(boff, blen)
                break
            } else if mt != 50 && mt != 68 && mt != 73 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        if self.failed { -1 } else { affected }
    }

    /// Drain remaining commands and return their combined affected rows, or -1 on error.
    @hot
    pub fn exec_all(mut self) -> i64 {
        if !self.sync() { return -1 }
        if self.read_idx >= self.sids.len() { return 0 }
        let total = self.drain()
        if total >= 0 { self.conn.last_affected = total }
        total
    }

    /// Return the first column of each remaining completed command, or zero for an empty result.
    /// On error, check the connection diagnostics before using any preceding results.
    @hot
    pub fn query_all_i64(mut self) -> Vec[i64] {
        let total_q = self.sids.len()
        if !self.sync() || self.read_idx >= total_q { return Vec.new() }
        var out = Vec.with_capacity(total_q - self.read_idx)
        var cur_q = self.read_idx
        var got_row = false
        var cur_val: i64 = 0
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { self.conn.active_pipeline = false; self.failed = true; break }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 68 {
                if !got_row && cur_q < total_q {
                    let sid = self.sids[cur_q]
                    if self.conn.stmt_c_count[sid] > 0 {
                        let col = self.conn.stmt_c_start[sid]
                        cur_val = pg_decode_scalar_i64_inplace(self.conn.rx_buf, boff, blen, self.conn.stmt_col_oids[col], self.conn.stmt_col_fmts[col])
                    }
                    got_row = true
                }
            } else if mt == 67 || mt == 73 {
                out.push(cur_val)
                cur_q += 1
                got_row = false
                cur_val = 0
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
            } else if mt == 90 {
                self.ready(boff, blen)
                break
            } else if mt != 50 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        out
    }

    /// Advance to the next result, consuming ReadyForQuery after the last command or error.
    @hot
    pub fn next(mut self) -> bool {
        if self.failed || self.read_idx >= self.sids.len() { return false }
        if !self.sync() { return false }
        let sid = self.sids[self.read_idx]
        let meta = pg_row_meta(self.conn, sid)
        var rows = pg_prepared_rows(self.conn, sid)
        self.cur_affected = 0
        while true {
            let mt = pg_read_msg_fast(mut self.conn)
            if mt < 0 { self.conn.active_pipeline = false; self.failed = true; return false }
            let boff = self.conn.tmp_meta[0]; let blen = self.conn.tmp_meta[1]
            if mt == 68 {
                if !pg_prepared_data(mut self.conn, boff, blen, meta, mut rows) { self.failed = true; self.conn.active_pipeline = false; return false }
            } else if mt == 67 || mt == 73 {
                if mt == 67 { rows.affected = pg_parse_cmd_tag_count(self.conn.rx_buf, boff, blen) }
                self.read_idx += 1
                if self.read_idx == self.sids.len() && self.drain() < 0 { return false }
                if self.epoch == self.conn.stmt_epoch {
                    self.conn.stmt_last_rows[sid] = rows.nrows
                    if meta.has_varlen { self.conn.stmt_last_slab[sid] = rows.slab.len() }
                }
                self.cur_affected = rows.affected
                self.cur_rows = rows
                return true
            } else if mt == 69 {
                pg_parse_error_fields(mut self.conn, boff, blen, true)
                let _ = self.drain()
                return false
            } else if mt == 90 {
                pg_set_err(mut self.conn, "pipeline ended before command completion")
                self.ready(boff, blen)
                return false
            } else if mt != 50 && mt != 115 {
                let _ = pg_handle_async_msg(mut self.conn, mt, boff, blen)
            }
        }
        false
    }

    /// Reuses this pipeline's buffers for a fresh batch once the previous batch has been drained.
    /// Returns `false` if the pipeline still has unread results on the wire.
    pub fn reset(mut self) -> bool {
        if self.conn.active_pipeline { return false }
        self.sids.clear()
        self.generations.clear()
        self.pending.clear()
        self.flushed = false
        self.failed = false
        self.read_idx = 0
        self.cur_affected = 0
        self.cur_scalar_i64 = 0
        self.epoch = self.conn.stmt_epoch
        true
    }

    /// Returns the `PgRows` from the most recent `pipe.next()` result.
    pub fn rows(self) -> ref PgRows of(self) { self.cur_rows }

    /// Returns affected row count from the most recent `pipe.next()` result.
    @inline
    pub fn affected(self) -> i64 { self.cur_affected }
}

// Count nonempty statements only outside PostgreSQL lexical delimiters.
fn pg_has_batch(sql: str, standard: bool) -> bool {
    let n = str.len(sql)
    var i: i64 = 0
    var content = false
    var ended = false
    while i < n {
        let c = str.byte_at(sql, i)
        let next = if i + 1 < n { str.byte_at(sql, i + 1) } else { 0 }
        if c == 32 || (c >= 9 && c <= 13) { i += 1; continue }
        if c == 45 && next == 45 {
            i += 2
            while i < n && str.byte_at(sql, i) != 10 && str.byte_at(sql, i) != 13 { i += 1 }
            continue
        }
        if c == 47 && next == 42 {
            i += 2
            var depth: i64 = 1
            while i + 1 < n && depth > 0 {
                let a = str.byte_at(sql, i)
                let b = str.byte_at(sql, i + 1)
                if a == 47 && b == 42 { depth += 1; i += 2 }
                else if a == 42 && b == 47 { depth -= 1; i += 2 }
                else { i += 1 }
            }
            continue
        }
        if c == 59 { ended = content; i += 1; continue }
        if ended { return true }
        content = true
        let escape = (c == 69 || c == 101) && next == 39
        if c == 39 || c == 34 || escape {
            let quote = if escape { 39 } else { c }
            if escape { i += 1 }
            i += 1
            while i < n {
                let b = str.byte_at(sql, i)
                i += 1
                if b == 92 && (escape || (!standard && quote == 39)) { i += 1 }
                else if b == quote {
                    if i >= n || str.byte_at(sql, i) != quote { break }
                    i += 1
                }
            }
            continue
        }
        if c == 36 {
            var j = i + 1
            while j < n {
                let b = str.byte_at(sql, j)
                if b == 36 {
                    let tag = str.slice(sql, i, j + 1)
                    let offset = str.find(str.slice(sql, j + 1, n), tag)
                    if offset < 0 { return false }
                    i = j + 1 + offset + str.len(tag) - 1
                    break
                }
                if !pg_ident_start(b) && !(j > i + 1 && b >= 48 && b <= 57) { break }
                j += 1
            }
        } else if pg_ident_start(c) {
            while i + 1 < n {
                let b = str.byte_at(sql, i + 1)
                if !pg_ident_start(b) && b != 36 && (b < 48 || b > 57) { break }
                i += 1
            }
        }
        i += 1
    }
    false
}

fn pg_ident_start(b: i64) -> bool {
    b == 95 || b >= 128 || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
}

// Double-quotes a PostgreSQL SQL identifier (PQescapeIdentifier semantics), escaping `"` as `""`.
fn pg_quote_ident(ident: str) -> str {
    let n = str.len(ident)
    var sb = StringBuilder.with_capacity(n + 4)
    sb.push_byte(34)
    var i: i64 = 0
    while i < n {
        let c = str.byte_at(ident, i)
        if c == 34 { sb.push_byte(34) }
        sb.push_byte(c)
        i += 1
    }
    sb.push_byte(34)
    sb.finish()
}

// ===========================================================================
// 9. Public `PgConn` API (Queries, Tx, Savepoints, COPY IN, LISTEN/NOTIFY)
// ===========================================================================

// CopyInResponse and CopyOutResponse carry format flags but no type OIDs.
fn pg_binary_fields(c: PgConn) -> i64 {
    let off = c.tmp_meta[0]
    let size = c.tmp_meta[1]
    if size < 3 || c.rx_buf[off] != 1 { return -1 }
    let count = c.rx_buf.read_u16_be(off + 1)
    if size != 3 + count * 2 || count > 32767 { return -1 }
    for i in 0..count {
        if c.rx_buf.read_u16_be(off + 3 + i * 2) != 1 { return -1 }
    }
    count
}

/// Row-oriented binary COPY TO STDOUT. Advance with next(), then read the
/// current fields by zero-based index. finish() drains an early exit.
pub struct PgBinaryReader {
    conn: PgConn,
    epoch: i64,
    fields: i64,
    buf: Bytes,
    data: Bytes,
    data_ptr: i64,
    pos: i64,
    refs: Vec[i64],
    refs_ptr: i64,
    count: i64,
    done: bool,
    result: i64,
}

impl PgBinaryReader {
    /// True while this reader owns the active COPY stream.
    @inline
    pub fn is_valid(self) -> bool {
        !self.done && self.conn.valid && self.conn.out_copy && self.epoch == self.conn.copy_epoch
    }

    pub fn col_count(self) -> i64 { self.fields }

    fn complete(mut self, result: i64) {
        if self.done { return }
        self.done = true
        self.result = result
        // data may borrow the connection's receive buffer. Only the frame
        // assembler and fixed field index are owned by this reader.
        __rt.bytes_drop_buf(self.buf)
        __rt.vec_drop_buf(self.refs)
    }

    @cold
    fn fail(mut self, reason: str) -> bool {
        if self.is_valid() { let _ = self.conn.copy_out_end() }
        self.complete(-1)
        if self.epoch == self.conn.copy_epoch && self.conn.last_ok { pg_set_err(mut self.conn, reason) }
        false
    }

    // A header or a field may span multiple CopyData messages. Append only
    // available bytes and never reserve from an untrusted field length.
    @inline
    fn need(mut self, n: i64) -> bool {
        while self.buf.len() - self.pos < n {
            let got = self.conn.copy_next()
            if got <= 0 { return self.fail("incomplete binary COPY stream") }
            self.buf.push_bytes_slice(self.conn.rx_buf, self.conn.tmp_meta[0], got)
        }
        true
    }

    fn header(mut self) -> bool {
        if !self.need(19) { return false }
        if !self.buf.slice_eq_str(0, 6, "PGCOPY") || self.buf[6] != 10 || self.buf[7] != 255 ||
           self.buf[8] != 13 || self.buf[9] != 10 || self.buf[10] != 0 {
            return self.fail("invalid binary COPY signature")
        }
        if self.buf.read_u16_be(11) != 0 { return self.fail("unsupported binary COPY flags") }
        let ext = self.buf.read_u32_be(15)
        if ext > 2147483647 { return self.fail("invalid binary COPY extension length") }
        self.pos = 19
        if !self.need(ext) { return false }
        self.pos += ext
        true
    }

    // PostgreSQL normally sends exactly one tuple per CopyData. Read it
    // directly from the connection buffer, leaving it pinned until next().
    // A split record or several records per frame use the assembler below.
    @hot
    @inline
    fn buffered_row(mut self) -> bool {
        let buf = self.conn.rx_buf
        let bptr = __mem.ptr_of(buf)
        var start = self.conn.rx_pos
        if hint.unlikely(__mem.load_i64(bptr, 8) - start < 5) {
            if !pg_ensure_rx(mut self.conn, 5) { return false }
            start = self.conn.rx_pos
        }
        var base = __mem.load_i64(bptr, 0)
        if hint.unlikely(__mem.load_u8(base, start) != 100) { return false }
        let len = pg_raw_u32_be(base, start + 1)
        let nf = self.fields
        if hint.unlikely(len < 6 + 4 * nf || len > 0x7fffffff) { return false }
        // A split TCP read is still one CopyData message. The connection
        // owns the complete frame after refill, even when it had to compact.
        if hint.unlikely(len >= __mem.load_i64(bptr, 8) - start) {
            if !pg_ensure_rx(mut self.conn, len + 1) { return false }
            start = self.conn.rx_pos
            base = __mem.load_i64(bptr, 0)
        }
        if hint.unlikely(pg_raw_u16_be(base, start + 5) != nf) { return false }
        let end = start + len + 1
        var p = start + 7
        let rdata = self.refs_ptr
        var i: i64 = 0
        while i < nf {
            if hint.unlikely(p + 4 > end) { return false }
            let n = pg_raw_u32_be(base, p)
            p += 4
            if n == 0xffffffff {
                __mem.store_i64(rdata, i * 8, -1)
            } else {
                if hint.unlikely(n > end - p || n > 1073741823) { return false }
                __mem.store_i64(rdata, i * 8, (p << PG_SLAB_LEN_BITS) | n)
                p += n
            }
            i += 1
        }
        if hint.unlikely(p != end) { return false }
        self.conn.rx_pos = end
        self.data = (__mem.ptr_of(buf) as Bytes)
        self.data_ptr = base
        self.count += 1
        true
    }

    /// Read one complete record. Check finish() for the final server status.
    @hot
    pub fn next(mut self) -> bool {
        if hint.unlikely(!self.is_valid()) { return false }
        if hint.likely(self.pos == self.buf.len()) {
            if hint.likely(self.buffered_row()) { return true }
            if !self.conn.valid {
                self.conn.out_copy = false
                self.complete(-1)
                return false
            }
        }
        self.assembled_row()
    }

    // Keep the framing fallback independent of the per-record fast path.
    @cold
    fn assembled_row(mut self) -> bool {
        if self.pos == self.buf.len() {
            self.buf.clear()
            self.pos = 0
        } else if self.pos >= 65536 && self.pos >= self.buf.len() / 2 {
            self.buf.shift_front(self.pos)
            self.pos = 0
        }
        self.data = (__mem.ptr_of(self.buf) as Bytes)
        if !self.need(2) { return false }
        let n = self.buf.read_u16_be(self.pos)
        self.pos += 2
        if n == 65535 {
            if self.pos != self.buf.len() || self.conn.copy_next() != 0 {
                return self.fail("unexpected data after binary COPY trailer")
            }
            if self.conn.last_affected != self.count {
                return self.fail("binary COPY row count mismatch")
            }
            self.complete(self.count)
            return false
        }
        if n != self.fields { return self.fail("binary COPY row has wrong field count") }
        for col in 0..n {
            if !self.need(4) { return false }
            let size = self.buf.read_u32_be(self.pos)
            self.pos += 4
            if size == 0xffffffff {
                self.refs[col] = -1
            } else {
                if size > 1073741823 || self.pos > 0x1ffffffff { return self.fail("invalid binary COPY field length") }
                if !self.need(size) { return false }
                self.refs[col] = pg_pack_ref(self.pos, size)
                self.pos += size
            }
        }
        self.data_ptr = __mem.load_i64(__mem.ptr_of(self.buf), 0)
        self.count += 1
        true
    }

    /// Return the server row count, discarding unread rows, or -1 on failure.
    pub fn finish(mut self) -> i64 {
        if self.done { return self.result }
        if !self.is_valid() { self.complete(-1); return -1 }
        self.complete(self.conn.copy_out_end())
        self.result
    }

    @inline
    fn field_ref(self, col: i64) -> i64 {
        if hint.unlikely(self.done || self.count == 0 || col < 0 || col >= self.fields ||
                         !self.conn.valid || !self.conn.out_copy || self.epoch != self.conn.copy_epoch) {
            return -1
        }
        __mem.load_i64(self.refs_ptr, col * 8)
    }

    @inline
    pub fn is_null(self, col: i64) -> bool { self.field_ref(col) == -1 }

    /// Raw byte length, or -1 for a NULL or absent field.
    @inline
    pub fn size(self, col: i64) -> i64 {
        let field = self.field_ref(col)
        if field == -1 { return -1 }
        pg_ref_len(field)
    }

    /// Signed int2, int4 and int8 values. Other widths return zero.
    @hot
    @inline
    pub fn i64(self, col: i64) -> i64 {
        let field = self.field_ref(col)
        if hint.unlikely(field == -1) { return 0 }
        let n = pg_ref_len(field)
        let p = pg_ref_off(field)
        if hint.likely(n == 4) { return pg_raw_i32_be(self.data_ptr, p) }
        if n == 8 { return pg_raw_u64_be(self.data_ptr, p) }
        if n == 2 {
            let v = pg_raw_u16_be(self.data_ptr, p)
            return if v >= 32768 { v - 65536 } else { v }
        }
        0
    }

    /// Unsigned 32-bit value (e.g. OID).
    @inline
    pub fn u32(self, col: i64) -> i64 {
        let field = self.field_ref(col)
        if field == -1 || pg_ref_len(field) != 4 { return 0 }
        pg_raw_u32_be(self.data_ptr, pg_ref_off(field))
    }

    @inline
    pub fn f64(self, col: i64) -> f64 {
        let field = self.field_ref(col)
        if hint.unlikely(field == -1) { return 0.0 }
        let n = pg_ref_len(field)
        let p = pg_ref_off(field)
        if hint.likely(n == 8) { return math.f64_from_bits(pg_raw_u64_be(self.data_ptr, p)) }
        if n == 4 { return math.f32_from_bits(pg_raw_u32_be(self.data_ptr, p)) }
        0.0
    }

    @hot
    @inline
    pub fn bool(self, col: i64) -> bool {
        let field = self.field_ref(col)
        field != -1 && pg_ref_len(field) == 1 && __mem.load_u8(self.data_ptr, pg_ref_off(field)) != 0
    }

    pub fn str(self, col: i64) -> str {
        let field = self.field_ref(col)
        if field == -1 { return "" }
        self.data.slice_str(pg_ref_off(field), pg_ref_len(field))
    }

    /// Decode a 4-byte binary DATE column into a `DateTime` (midnight UTC).
    pub fn date(self, col: i64) -> DateTime {
        let field = self.field_ref(col)
        if field == -1 || pg_ref_len(field) != 4 { return DateTime.invalid() }
        let days = pg_raw_i32_be(self.data_ptr, pg_ref_off(field))
        if days == -2147483648 || days == 2147483647 { return DateTime.invalid() }
        DateTime.from_unix_sec(946684800 + days * 86400)
    }

    /// Decode an 8-byte binary TIMESTAMP or TIMESTAMPTZ column into a `DateTime`.
    pub fn timestamp(self, col: i64) -> DateTime {
        let field = self.field_ref(col)
        if field == -1 || pg_ref_len(field) != 8 { return DateTime.invalid() }
        let v = pg_raw_u64_be(self.data_ptr, pg_ref_off(field))
        if v == -9223372036854775807 - 1 || v == 9223372036854775807 { return DateTime.invalid() }
        var secs = v / 1000000
        var micros = v % 1000000
        if micros < 0 { secs -= 1; micros += 1000000 }
        var dt = DateTime.from_unix_sec(946684800 + secs)
        dt.nanos = micros * 1000
        dt
    }

    /// Alias for `timestamp(col)` returning a UTC instant for TIMESTAMPTZ columns.
    pub fn timestamptz(self, col: i64) -> DateTime { self.timestamp(col) }

    /// Decode a 16-byte binary UUID column into its canonical hyphenated string.
    pub fn uuid(self, col: i64) -> str {
        let field = self.field_ref(col)
        if field == -1 || pg_ref_len(field) != 16 { return "" }
        var out = Bytes.with_capacity(36)
        pg_format_uuid_into(self.data, pg_ref_off(field), mut out)
        out.to_str()
    }

    /// Decode a binary JSONB column (stripping the leading 1-byte version prefix).
    pub fn jsonb(self, col: i64) -> str {
        let field = self.field_ref(col)
        if field == -1 { return "" }
        let n = pg_ref_len(field)
        if n < 1 { return "" }
        self.data.slice_str(pg_ref_off(field) + 1, n - 1)
    }

    /// Decode a binary NUMERIC column into its exact decimal string.
    pub fn numeric(self, col: i64) -> str {
        let field = self.field_ref(col)
        if field == -1 { return "" }
        var out = Bytes.with_capacity(32)
        pg_format_numeric_into(self.data, pg_ref_off(field), pg_ref_len(field), mut out)
        out.to_str()
    }

    /// Decode a binary PostgreSQL array column into a `PgArray`.
    pub fn array(self, col: i64) -> PgArray {
        let field = self.field_ref(col)
        if field == -1 { return pg_empty_array() }
        pg_read_binary_array(self.data, pg_ref_off(field), pg_ref_len(field))
    }

    /// Copy a field into owned storage that survives the next row.
    pub fn bytes(self, col: i64) -> Bytes {
        let field = self.field_ref(col)
        if field == -1 { return Bytes.new() }
        self.data.slice_copy(pg_ref_off(field), pg_ref_len(field))
    }
}

/// Buffered binary COPY FROM STDIN writer. Start each record with row(),
/// then supply fields in server order and finish() once for the whole stream.
/// Choose the exact PostgreSQL wire width for each field.
pub struct PgBinaryCopy {
    conn: PgConn,
    epoch: i64,
    fields: i64,
    remaining: i64,
    buf: Bytes,
    flushed_first: bool,
    done: bool,
}

impl PgBinaryCopy {
    @inline
    pub fn is_valid(self) -> bool {
        !self.done && self.conn.valid && self.conn.in_copy && self.conn.copy_epoch == self.epoch
    }

    // Transfer the ordinary connection buffer back after a terminal write.
    // Keep up to one full 256 KiB chunk after crossing a row boundary. An
    // unusually large row should not pin its allocation for the entire connection.
    fn release_frame(mut self, owned: bool) {
        if self.done { return }
        self.done = true
        if owned && self.buf.cap() <= 294912 && self.buf.cap() >= self.conn.tx_buf.cap() {
            let scratch = self.conn.tx_buf
            self.buf.clear()
            self.conn.tx_buf = (__mem.ptr_of(self.buf) as Bytes)
            self.buf = scratch
        }
        __rt.bytes_drop_buf(self.buf)
    }

    @cold
    fn fail(mut self, reason: str) {
        let active = self.is_valid()
        self.release_frame(active)
        if active {
            self.conn.copy_abort(reason)
            if self.conn.valid { pg_set_err(mut self.conn, reason) }
        }
    }

    /// Cancel the entire stream, including rows already sent to the server.
    pub fn abort(mut self) { self.fail("binary COPY cancelled") }

    // Frame the buffer in place. The final write also carries CopyDone.
    fn send(mut self, final_chunk: bool) -> bool {
        self.buf.write_u32_be(1, self.buf.len() - 1)
        if final_chunk {
            self.buf.push(99)
            self.buf.push_u32_be(4)
        }
        let scratch = self.conn.tx_buf
        self.conn.tx_buf = (__mem.ptr_of(self.buf) as Bytes)
        let ok = pg_flush_tx(mut self.conn)
        self.conn.tx_buf = scratch
        if ok && !final_chunk {
            self.buf.push(100)
            self.buf.push_u32_be(0)
        }
        ok
    }

    /// Start a row. A short previous row aborts the stream.
    @hot
    @inline
    pub fn row(mut self) -> ref mut PgBinaryCopy of(self) {
        if hint.unlikely(!self.is_valid()) { return self }
        if hint.unlikely(self.remaining != 0) { self.fail("binary COPY row missing fields"); return self }
        let threshold = if self.flushed_first { 32768 } else { 8192 }
        if hint.unlikely(self.buf.len() >= threshold) {
            self.flushed_first = true
            if !self.send(false) { self.release_frame(false); return self }
        }
        let bp = __mem.ptr_of(self.buf)
        let len = __mem.load_i64(bp, 8)
        if hint.unlikely(__mem.load_i64(bp, 16) - len < 2) { self.buf.reserve(64) }
        let data = __mem.load_i64(bp, 0)
        __mem.store_u8(data, len, (self.fields >> 8) & 0xFF)
        __mem.store_u8(data, len + 1, self.fields & 0xFF)
        __mem.store_i64(bp, 8, len + 2)
        self.remaining = self.fields
        self
    }

    @inline
    fn field(mut self, size: i64) -> bool {
        if hint.unlikely(self.done) { return false }
        if hint.unlikely(self.remaining <= 0) { self.fail("binary COPY field outside row"); return false }
        if hint.unlikely(size > 1073741823 || size > 2147483635 - self.buf.len()) {
            self.fail("binary COPY row too large")
            return false
        }
        self.remaining -= 1
        true
    }

    @inline
    pub fn null(mut self) -> ref mut PgBinaryCopy of(self) {
        if self.field(-1) { self.buf.push_u32_be(-1) }
        self
    }

    @inline
    pub fn i16(mut self, v: i64) -> ref mut PgBinaryCopy of(self) {
        if hint.unlikely(v < -32768 || v > 32767) { self.fail("binary COPY int2 out of range") }
        else if self.field(2) { self.buf.push_u32_be(2); self.buf.push_u16_be(v) }
        self
    }

    @hot
    @inline
    pub fn i32(mut self, v: i64) -> ref mut PgBinaryCopy of(self) {
        if hint.unlikely(v < -2147483648 || v > 2147483647) { self.fail("binary COPY int4 out of range") }
        else if hint.likely(self.field(4)) { pg_wire_push_len_u32_be(mut self.buf, v) }
        self
    }

    @hot
    @inline
    pub fn i64(mut self, v: i64) -> ref mut PgBinaryCopy of(self) {
        if hint.likely(self.field(8)) { pg_wire_push_len_u64_be(mut self.buf, v) }
        self
    }

    @inline
    pub fn f32(mut self, v: f64) -> ref mut PgBinaryCopy of(self) {
        if self.field(4) { pg_wire_push_len_u32_be(mut self.buf, math.f32_to_bits(v)) }
        self
    }

    @hot
    @inline
    pub fn f64(mut self, v: f64) -> ref mut PgBinaryCopy of(self) {
        if hint.likely(self.field(8)) { pg_wire_push_len_u64_be(mut self.buf, math.f64_to_bits(v)) }
        self
    }

    @hot
    @inline
    pub fn bool(mut self, v: bool) -> ref mut PgBinaryCopy of(self) {
        if hint.likely(self.field(1)) { pg_wire_push_len_u8(mut self.buf, if v { 1 } else { 0 }) }
        self
    }

    @hot
    @inline
    pub fn str(mut self, v: str) -> ref mut PgBinaryCopy of(self) {
        let n = str.len(v)
        if hint.likely(self.field(n)) { pg_wire_push_len_str(mut self.buf, v, n) }
        self
    }

    /// Write a DATE column in 4-byte binary format.
    pub fn date(mut self, dt: DateTime) -> ref mut PgBinaryCopy of(self) {
        if !dt.is_valid() { self.fail("invalid binary COPY date"); return self }
        let seconds = dt.to_unix_sec() - 946684800 + dt.offset_secs
        var days = seconds / 86400
        if seconds % 86400 < 0 { days -= 1 }
        self.i32(days)
    }

    /// Write a TIMESTAMP column (wall calendar time) in 8-byte binary format.
    pub fn timestamp(mut self, dt: DateTime) -> ref mut PgBinaryCopy of(self) {
        if !dt.is_valid() { self.fail("invalid binary COPY timestamp"); return self }
        let seconds = dt.to_unix_sec() - 946684800 + dt.offset_secs
        self.i64(seconds * 1000000 + dt.nanos / 1000)
    }

    /// Write a TIMESTAMPTZ column (UTC instant) in 8-byte binary format.
    pub fn timestamptz(mut self, dt: DateTime) -> ref mut PgBinaryCopy of(self) {
        if !dt.is_valid() { self.fail("invalid binary COPY timestamptz"); return self }
        let seconds = dt.to_unix_sec() - 946684800
        self.i64(seconds * 1000000 + dt.nanos / 1000)
    }

    /// Write a UUID column in 16-byte binary format.
    pub fn uuid(mut self, s: str) -> ref mut PgBinaryCopy of(self) {
        var u16 = Bytes.with_capacity(16)
        if !pg_parse_uuid_bytes(s, mut u16) { self.fail("invalid binary COPY UUID"); return self }
        if self.field(16) { self.buf.push_u32_be(16); self.buf.push_bytes(u16) }
        self
    }

    /// Write a JSONB column in binary format (`0x01` + UTF-8 JSON).
    pub fn jsonb(mut self, s: str) -> ref mut PgBinaryCopy of(self) {
        let n = str.len(s)
        if self.field(1 + n) {
            self.buf.reserve(5 + n)
            self.buf.push_u32_be(1 + n)
            self.buf.push(1)
            pg_bytes_push_str_len(mut self.buf, s, n)
        }
        self
    }

    /// Write a NUMERIC column in PostgreSQL binary numeric format.
    pub fn numeric(mut self, s: str) -> ref mut PgBinaryCopy of(self) {
        var enc_buf = Bytes.with_capacity(32)
        if !pg_encode_numeric_binary(s, mut enc_buf) { self.fail("invalid binary COPY numeric"); return self }
        if self.field(enc_buf.len()) { self.buf.push_u32_be(enc_buf.len()); self.buf.push_bytes(enc_buf) }
        self
    }

    /// Write a 1-D integer/oid array column (`elem_oid`: `OID_INT2`, `OID_INT4`, `OID_INT8`, or `OID_OID`).
    pub fn i64_array(mut self, elem_oid: i64, values: Vec[i64]) -> ref mut PgBinaryCopy of(self) {
        if elem_oid != OID_INT2 && elem_oid != OID_INT4 && elem_oid != OID_INT8 && elem_oid != OID_OID {
            self.fail("invalid binary COPY integer array element OID"); return self
        }
        let width = if elem_oid == OID_INT8 { 8 } else if elem_oid == OID_INT2 { 2 } else { 4 }
        let count = values.len()
        let size = if count == 0 { 12 } else { 20 + count * (4 + width) }
        if !self.field(size) { return self }
        self.buf.reserve(4 + size)
        self.buf.push_u32_be(size)
        self.buf.push_u32_be(if count == 0 { 0 } else { 1 })
        self.buf.push_u32_be(0)
        self.buf.push_u32_be(elem_oid)
        if count > 0 {
            self.buf.push_u32_be(count)
            self.buf.push_u32_be(1)
            for i in 0..count {
                let v = values[i]
                if width == 8 { pg_wire_push_len_u64_be(mut self.buf, v) }
                else if width == 4 { pg_wire_push_len_u32_be(mut self.buf, v) }
                else { self.buf.push_u32_be(2); self.buf.push_u16_be(v) }
            }
        }
        self
    }

    /// Write a 1-D floating-point array column (`elem_oid`: `OID_FLOAT4` or `OID_FLOAT8`).
    pub fn f64_array(mut self, elem_oid: i64, values: Vec[f64]) -> ref mut PgBinaryCopy of(self) {
        if elem_oid != OID_FLOAT4 && elem_oid != OID_FLOAT8 {
            self.fail("invalid binary COPY float array element OID"); return self
        }
        let width = if elem_oid == OID_FLOAT4 { 4 } else { 8 }
        let count = values.len()
        let size = if count == 0 { 12 } else { 20 + count * (4 + width) }
        if !self.field(size) { return self }
        self.buf.reserve(4 + size)
        self.buf.push_u32_be(size)
        self.buf.push_u32_be(if count == 0 { 0 } else { 1 })
        self.buf.push_u32_be(0)
        self.buf.push_u32_be(elem_oid)
        if count > 0 {
            self.buf.push_u32_be(count)
            self.buf.push_u32_be(1)
            for i in 0..count {
                if width == 8 { pg_wire_push_len_u64_be(mut self.buf, math.f64_to_bits(values[i])) }
                else { pg_wire_push_len_u32_be(mut self.buf, math.f32_to_bits(values[i])) }
            }
        }
        self
    }

    /// Write a 1-D UTF-8 text/varchar array column (`elem_oid`: `OID_TEXT`, `OID_VARCHAR`, etc.).
    pub fn str_array(mut self, elem_oid: i64, values: StrVec) -> ref mut PgBinaryCopy of(self) {
        let count = values.len()
        var total_bytes: i64 = 0
        for i in 0..count { total_bytes += 4 + str.len(values.get(i)) }
        let size = if count == 0 { 12 } else { 20 + total_bytes }
        if !self.field(size) { return self }
        self.buf.reserve(4 + size)
        self.buf.push_u32_be(size)
        self.buf.push_u32_be(if count == 0 { 0 } else { 1 })
        self.buf.push_u32_be(0)
        self.buf.push_u32_be(elem_oid)
        if count > 0 {
            self.buf.push_u32_be(count)
            self.buf.push_u32_be(1)
            for i in 0..count {
                let s = values.get(i)
                pg_wire_push_len_str(mut self.buf, s, str.len(s))
            }
        }
        self
    }

    /// Raw bytea data or a custom type's binary wire representation.
    @inline
    pub fn bytes(mut self, v: Bytes) -> ref mut PgBinaryCopy of(self) {
        let n = v.len()
        if self.field(n) { self.buf.push_u32_be(n); self.buf.push_bytes(v) }
        self
    }

    /// Returns the server's COPY row count, or -1 on failure.
    pub fn finish(mut self) -> i64 {
        if !self.is_valid() { self.release_frame(false); return -1 }
        if self.remaining != 0 { self.fail("binary COPY row missing fields"); return -1 }
        self.buf.push_u16_be(65535)
        let sent = self.send(true)
        self.release_frame(sent)
        if !sent { return -1 }
        self.conn.in_copy = false
        pg_clear_err(mut self.conn)
        let mt = pg_read_msg_raw(mut self.conn)
        self.conn.copy_finish(mt, true)
    }
}

impl PgConn {
    /// Connects to PostgreSQL using a `postgres://...` URI, libpq conninfo string, or `PG*` env vars.
    pub fn connect(conn_str: str) -> PgConn {
        PgConn.connect_config(PgConfig.parse(conn_str))
    }

    /// Connects with an explicit timeout in milliseconds.
    pub fn connect_timeout(conn_str: str, timeout_ms: i64) -> PgConn {
        var cfg = PgConfig.parse(conn_str)
        cfg.timeout_ms = timeout_ms
        PgConn.connect_config(cfg)
    }

    /// Connects with a custom `TlsConfig` (e.g. custom CA PEM for `verify-ca`/`verify-full`).
    pub fn connect_tls(conn_str: str, tls_cfg: TlsConfig) -> PgConn {
        var cfg = PgConfig.parse(conn_str).with_tls(tls_cfg)
        if cfg.sslmode == SSL_DISABLE || cfg.sslmode == SSL_PREFER { cfg.sslmode = SSL_REQUIRE }
        PgConn.connect_config(cfg)
    }

    /// Connects using a fully configured `PgConfig`.
    pub fn connect_config(cfg: PgConfig) -> PgConn {
        let err = cfg.validation_error()
        if err != "" {
            var invalid = pg_conn_init(pg_config_clone(cfg), false)
            pg_set_err(mut invalid, err)
            return invalid
        }
        let count = cfg.host_count()
        var order = Vec.with_capacity(count)
        for i in 0..count { order.push(i) }
        if count > 1 && cfg.load_balance_hosts == "random" {
            let rnd = crypto.random_bytes(count * 4)
            if rnd.len() >= count * 4 {
                var i = count - 1
                while i > 0 {
                    let r = rnd.read_u32_be(i * 4) % (i + 1)
                    let tmp = order[i]
                    order[i] = order[r]
                    order[r] = tmp
                    i -= 1
                }
            }
        }
        var c = pg_conn_empty(if count == 1 { pg_config_clone(cfg) } else { pg_endpoint_config(cfg, order[0]) })
        let prefer = cfg.target_session_attrs == "prefer-standby"
        let passes = if prefer && count > 1 { 2 } else { 1 }
        for pass in 0..passes {
            let target = if !prefer { cfg.target_session_attrs }
                else if pass == 0 && count > 1 { "standby" } else { "any" }
            for idx in 0..count {
                let i = order[idx]
                if pass > 0 || idx > 0 { pg_next_endpoint(mut c, pg_endpoint_config(cfg, i)) }
                var auth_failed = false
                if pg_do_handshake(mut c, mut auth_failed) && pg_session_matches(mut c, target) { return c }
                c.close()
                if auth_failed { return c }
            }
        }
        c
    }

    /// Returns `true` if connected and healthy.
    @inline
    pub fn is_valid(self) -> bool { self.valid && !self.closed }

    /// Returns `true` if the connection is using TLS 1.3 encryption.
    @inline
    pub fn is_tls(self) -> bool { self.is_tls }

    /// True only on a live connection authenticated with SCRAM-SHA-256-PLUS.
    @inline
    pub fn is_channel_bound(self) -> bool { self.is_valid() && self.channel_bound }

    /// Returns `true` if the most recent query/command succeeded.
    @inline
    pub fn ok(self) -> bool { self.valid && self.last_ok }

    /// Returns the last PostgreSQL error message (or `""`).
    pub fn last_error(self) -> ref str of(self) { self.last_err }

    /// Returns the 5-character PostgreSQL SQLSTATE error code (e.g. `"23505"` unique violation).
    pub fn sqlstate(self) -> ref str of(self) { self.last_sqlstate }

    /// Returns the PostgreSQL `DETAIL` error field (or `""`).
    pub fn error_detail(self) -> ref str of(self) { self.last_detail }

    /// Returns the PostgreSQL `HINT` error field (or `""`).
    pub fn error_hint(self) -> ref str of(self) { self.last_hint }

    /// Returns the violated PostgreSQL constraint name (or `""`).
    pub fn error_constraint(self) -> ref str of(self) { self.last_constraint }

    /// Returns the non-localized error severity (`"ERROR"`, `"FATAL"`, etc.) or `""`.
    pub fn error_severity(self) -> ref str of(self) { self.last_severity }

    /// Returns the PostgreSQL `WHERE` context of the last error (or `""`).
    pub fn error_where(self) -> ref str of(self) { self.last_where }

    /// Returns the 1-based SQL character position of the last error (or `0`).
    pub fn error_position(self) -> i64 { self.last_position }

    /// Returns the PostgreSQL schema name associated with the last error (or `""`).
    pub fn error_schema(self) -> ref str of(self) { self.last_schema }

    /// Returns the PostgreSQL table name associated with the last error (or `""`).
    pub fn error_table(self) -> ref str of(self) { self.last_table }

    /// Returns the PostgreSQL column name associated with the last error (or `""`).
    pub fn error_column(self) -> ref str of(self) { self.last_column }

    /// Returns `true` if any server `NoticeResponse` messages (`RAISE NOTICE`, etc.) are queued.
    pub fn has_pending_notice(self) -> bool {
        self.notice_head < self.notice_msgs.len()
    }

    /// Pops the next queued server `PgNotice` (or an invalid `PgNotice` if none pending).
    pub fn pop_notice(mut self) -> PgNotice {
        if !self.has_pending_notice() { return pg_notice_empty() }
        let idx = self.notice_head
        self.notice_head += 1
        let n = PgNotice {
            valid: true,
            sev: self.notice_sevs.get(idx),
            code: self.notice_codes.get(idx),
            msg: self.notice_msgs.get(idx),
            det: self.notice_dets.get(idx),
            hnt: self.notice_hints.get(idx),
        }
        if self.notice_head == self.notice_msgs.len() { self.clear_notices() }
        n
    }

    /// Discards all queued server notices.
    pub fn clear_notices(mut self) {
        self.notice_sevs.clear()
        self.notice_codes.clear()
        self.notice_msgs.clear()
        self.notice_dets.clear()
        self.notice_hints.clear()
        self.notice_head = 0
    }

    /// Returns affected row count of the most recent command.
    @inline
    pub fn rows_affected(self) -> i64 { self.last_affected }

    /// Returns current transaction status byte: `'I'` (73, idle), `'T'` (84, in tx), `'E'` (69, failed tx).
    @inline
    pub fn tx_status(self) -> i64 { self.tx_state }

    /// Returns `true` if currently inside a transaction block.
    @inline
    pub fn in_transaction(self) -> bool { self.tx_state == 84 || self.tx_state == 69 }

    /// Returns the server backend process ID.
    @inline
    pub fn backend_pid(self) -> i64 { self.backend_pid }

    /// Returns a server startup parameter (e.g. `"server_version"`, `"TimeZone"`, `"server_encoding"`).
    pub fn server_param(self, key: str) -> str {
        if !self.is_valid() { return "" }
        self.server_params.get(key)
    }

    /// Returns the PostgreSQL server version string (e.g. `"17.12"`).
    pub fn server_version(self) -> str { self.server_param("server_version") }

    /// Returns the numeric PostgreSQL server version (e.g. `170012` for `"17.12"`, `90624` for `"9.6.24"`, `180000` for `"18beta1"`).
    pub fn server_version_num(self) -> i64 {
        let sv = self.server_version()
        let n = str.len(sv)
        if n == 0 { return 0 }
        var major: i64 = 0
        var minor: i64 = 0
        var patch: i64 = 0
        var i: i64 = 0
        while i < n {
            let b = str.byte_at(sv, i)
            if b >= 48 && b <= 57 { major = major * 10 + (b - 48); i += 1 }
            else { break }
        }
        if i < n && str.byte_at(sv, i) == 46 {
            i += 1
            while i < n {
                let b = str.byte_at(sv, i)
                if b >= 48 && b <= 57 { minor = minor * 10 + (b - 48); i += 1 }
                else { break }
            }
            if i < n && str.byte_at(sv, i) == 46 {
                i += 1
                while i < n {
                    let b = str.byte_at(sv, i)
                    if b >= 48 && b <= 57 { patch = patch * 10 + (b - 48); i += 1 }
                    else { break }
                }
                return major * 10000 + minor * 100 + patch
            }
        }
        if major < 10 { return major * 10000 + minor * 100 }
        major * 10000 + minor
    }

    /// Verifies connection liveness with a minimal round-trip.
    pub fn ping(mut self) -> bool {
        self.exec("SELECT 1")
    }

    /// Sends an out-of-band PostgreSQL `CancelRequest` (`80877102`) to abort a running query on this backend.
    pub fn cancel(self) -> bool {
        if !self.is_valid() || self.backend_pid == 0 { return false }
        var csock = pg_dial_transport(self.cfg)
        if !csock.is_valid() { return false }
        var req = Bytes.with_capacity(16)
        req.push_u32_be(16)
        req.push_u32_be(80877102) // CancelRequest code (1234 << 16 | 5678)
        req.push_u32_be(self.backend_pid)
        req.push_u32_be(self.secret_key)
        let ok = csock.write_all(req)
        csock.close()
        ok
    }

    /// Deallocates all server-side cached prepared statements and clears the local statement cache.
    pub fn deallocate_all(mut self) -> bool {
        self.exec("DEALLOCATE ALL")
    }

    fn observe_command(mut self, off: i64, size: i64) {
        let n = size - 1
        if self.rx_buf.slice_eq_str(off, n, "DEALLOCATE ALL") ||
           self.rx_buf.slice_eq_str(off, n, "DISCARD ALL") ||
           self.rx_buf.slice_eq_str(off, n, "DEALLOCATE") {
            self.invalidate_on_ready = true
        }
    }

    fn invalidate_statements(mut self) {
        self.invalidate_on_ready = false
        self.stmt_epoch += 1
        self.stmt_sql_map.clear()
        self.stmt_names.clear()
        self.stmt_p_start.clear()
        self.stmt_p_count.clear()
        self.stmt_param_oids.clear()
        self.stmt_c_start.clear()
        self.stmt_c_count.clear()
        self.stmt_col_names.clear()
        self.stmt_col_oids.clear()
        self.stmt_col_fmts.clear()
        self.stmt_generation.clear()
        self.stmt_last_rows.clear()
        self.stmt_last_slab.clear()
        self.stmt_row_meta.clear()
    }

    /// Number of live prepared statements owned by this connection.
    pub fn cached_statements(self) -> i64 { self.stmt_sql_map.len() }

    /// Close all driver-owned statements in one round trip. SQL PREPARE
    /// statements created by the caller are left alone.
    pub fn clear_statement_cache(mut self) -> bool {
        if !self.valid { pg_set_err(mut self, "connection is not valid"); return false }
        let count = self.cached_statements()
        if count == 0 { return true }
        self.tx_buf.clear()
        for sid in 0..self.stmt_names.len() {
            if self.stmt_p_count[sid] >= 0 { pg_queue_close(mut self, sid) }
        }
        if !pg_finish_closes(mut self, count) { return false }
        self.invalidate_statements()
        true
    }

    /// Prepares (or returns cached!) server-side prepared statement with binary codecs.
    pub fn prepare(mut self, sql: str) -> PgStmt of(self) {
        let sid = pg_prepare_cached(mut self, sql)
        let pcnt = if sid >= 0 { self.stmt_p_count[sid] } else { 0 }
        PgStmt {
            conn: self,
            sid: sid, generation: if sid < 0 { -1 } else { self.stmt_generation[sid] }, epoch: self.stmt_epoch,
            sql: pg_sdup(sql),
            params: pg_params_new(self, sid, pcnt),
            next_bind: 1,
            bound_count: 0,
        }
    }

    /// Starts a true wire-level pipeline batch (`PgPipeline`) over this connection!
    pub fn pipeline(self) -> PgPipeline of(self) {
        PgPipeline {
            conn: self,
            sids: Vec.with_capacity(128), generations: Vec.with_capacity(128),
            pending: Bytes.with_capacity(4096),
            epoch: self.stmt_epoch,
            failed: false,
            flushed: false,
            read_idx: 0,
            cur_rows: pg_rows_empty(),
            cur_scalar_i64: 0,
            cur_affected: 0,
        }
    }

    /// Executes one or more SQL statements via Simple Query protocol (`'Q'`). Returns `true` iff ok.
    pub fn exec(mut self, sql: str) -> bool {
        if !self.valid { pg_set_err(mut self, "connection is closed"); return false }
        pg_clear_err(mut self)
        self.tx_buf.clear()
        self.tx_buf.push(81) // 'Q' Simple Query
        let slen = str.len(sql)
        self.tx_buf.push_u32_be(4 + slen + 1)
        pg_bytes_push_str_len(mut self.tx_buf, sql, slen); self.tx_buf.push(0)
        if !pg_flush_tx(mut self) { return false }

        var had_err = false
        while true {
            let mt = pg_read_msg_fast(mut self)
            if mt < 0 { return false }
            let boff = self.tmp_meta[0]; let blen = self.tmp_meta[1]
            if mt == 67 { // 'C' CommandComplete
                self.last_affected = pg_parse_cmd_tag_count(self.rx_buf, boff, blen)
            } else if mt == 69 { // 'E' ErrorResponse
                pg_parse_error_fields(mut self, boff, blen, true)
                had_err = true
            } else if mt == 90 { // 'Z' ReadyForQuery
                if blen >= 1 { self.tx_state = self.rx_buf[boff] }
                if self.rx_pos == self.rx_buf.len() { self.rx_buf.clear(); self.rx_pos = 0 }
                break
            } else if mt != 84 && mt != 68 && mt != 73 {
                let _ = pg_handle_async_msg(mut self, mt, boff, blen)
            }
        }
        !had_err
    }

    /// Executes `sql` (parameterless) using the cached binary Extended Query protocol when possible,
    /// returning all rows in a flat-arena `PgRows`.
    pub fn query(mut self, sql: str) -> PgRows {
        if !self.valid { pg_set_err(mut self, "connection is closed"); return pg_rows_empty() }
        // Fast path: use cached prepared statement with binary codecs if single statement!
        if str.find(sql, ";") < 0 || !pg_has_batch(sql, self.server_params.get("standard_conforming_strings") != "off") {
            var st = self.prepare(sql)
            if st.is_valid() { return st.query() }
            return pg_rows_empty()
        }
        self.query_simple(sql)
    }

    /// Sends a Simple Query without preparing it. Returns the last row set in text format.
    pub fn query_simple(mut self, sql: str) -> PgRows {
        if !self.valid { pg_set_err(mut self, "connection is closed"); return pg_rows_empty() }
        pg_clear_err(mut self)
        self.tx_buf.clear()
        self.tx_buf.push(81)
        let slen = str.len(sql)
        self.tx_buf.push_u32_be(4 + slen + 1)
        pg_bytes_push_str_len(mut self.tx_buf, sql, slen); self.tx_buf.push(0)
        if !pg_flush_tx(mut self) { return pg_rows_empty() }

        var rows = pg_rows_empty()
        var oids = Vec.new()
        var fmts = Vec.new()
        while true {
            let mt = pg_read_msg_fast(mut self)
            if mt < 0 { return rows }
            let boff = self.tmp_meta[0]; let blen = self.tmp_meta[1]
            if mt == 84 { // 'T' RowDescription
                let ccnt = if blen >= 2 { self.rx_buf.read_u16_be(boff) } else { 0 }
                var names = StrVec.with_capacity(ccnt)
                oids = Vec.with_capacity(ccnt)
                fmts = Vec.with_capacity(ccnt)
                var p = boff + 2
                let end = boff + blen
                var ci: i64 = 0
                while ci < ccnt && p < end {
                    let nul = self.rx_buf.find_byte(0, p)
                    if nul < 0 || nul + 19 > end { break }
                    names.push(self.rx_buf.slice_str(p, nul - p))
                    oids.push(self.rx_buf.read_u32_be(nul + 7))
                    fmts.push(0)
                    p = nul + 19
                    ci += 1
                }
                if blen < 2 || ci != ccnt || p != end {
                    let _ = pg_bad_row(mut self)
                    return pg_rows_empty()
                }
                rows = pg_rows_with_meta(names, oids, 16)
            } else if mt == 68 { // 'D' DataRow
                if !pg_decode_datarow(self.rx_buf, boff, blen, oids, fmts, 0, mut rows) {
                    let _ = pg_bad_row(mut self)
                    return rows
                }
            } else if mt == 67 {
                rows.affected = pg_parse_cmd_tag_count(self.rx_buf, boff, blen)
                self.last_affected = rows.affected
            } else if mt == 69 {
                pg_parse_error_fields(mut self, boff, blen, true)
            } else if mt == 90 {
                if blen >= 1 { self.tx_state = self.rx_buf[boff] }
                if self.rx_pos == self.rx_buf.len() { self.rx_buf.clear(); self.rx_pos = 0 }
                break
            } else if mt != 73 {
                let _ = pg_handle_async_msg(mut self, mt, boff, blen)
            }
        }
        rows
    }

    /// Alias for `pg.query(sql)`.
    pub fn query_all(mut self, sql: str) -> PgRows { self.query(sql) }

    /// One-liner scalar `i64` query (zero `PgRows` allocation via cached binary statement!).
    pub fn query_i64(mut self, sql: str) -> i64 {
        var st = self.prepare(sql)
        if !st.is_valid() { return 0 }
        st.query_i64()
    }

    /// One-liner scalar `f64` query (zero `PgRows` allocation via cached binary statement!).
    pub fn query_f64(mut self, sql: str) -> f64 {
        var st = self.prepare(sql)
        if !st.is_valid() { return 0.0 }
        st.query_f64()
    }

    /// One-liner scalar `str` query (zero `PgRows` allocation via cached binary statement!).
    pub fn query_str(mut self, sql: str) -> str {
        var st = self.prepare(sql)
        if !st.is_valid() { return "" }
        st.query_str()
    }

    /// One-liner scalar `bool` query (zero `PgRows` allocation via cached binary statement!).
    pub fn query_bool(mut self, sql: str) -> bool {
        var st = self.prepare(sql)
        if !st.is_valid() { return false }
        st.query_bool()
    }

    /// One-liner JSON export directly from binary/text wire rows (`[{...},...]`).
    pub fn query_json(mut self, sql: str) -> str {
        self.query(sql).to_json()
    }

    // ---- Transactions & Savepoints ----

    pub fn begin(mut self) -> bool { self.exec("BEGIN") }

    pub fn begin_isolation(mut self, level: str) -> bool {
        let mode = str.to_upper(str.trim(level))
        if mode != "READ UNCOMMITTED" && mode != "READ COMMITTED" &&
           mode != "REPEATABLE READ" && mode != "SERIALIZABLE" {
            pg_set_err(mut self, "invalid transaction isolation level")
            return false
        }
        self.exec(str.concat("BEGIN ISOLATION LEVEL ", mode))
    }

    pub fn commit(mut self) -> bool { self.exec("COMMIT") }

    pub fn rollback(mut self) -> bool { self.exec("ROLLBACK") }

    pub fn savepoint(mut self, name: str) -> bool {
        if str.len(name) == 0 {
            pg_set_err(mut self, "invalid empty savepoint identifier")
            return false
        }
        self.exec(str.concat("SAVEPOINT ", pg_quote_ident(name)))
    }

    pub fn release(mut self, name: str) -> bool {
        if str.len(name) == 0 {
            pg_set_err(mut self, "invalid empty savepoint identifier")
            return false
        }
        self.exec(str.concat("RELEASE SAVEPOINT ", pg_quote_ident(name)))
    }

    pub fn rollback_to(mut self, name: str) -> bool {
        if str.len(name) == 0 {
            pg_set_err(mut self, "invalid empty savepoint identifier")
            return false
        }
        self.exec(str.concat("ROLLBACK TO SAVEPOINT ", pg_quote_ident(name)))
    }

    /// Runs `body` inside an automatic ACID transaction: commits if `body()` returns `true`
    /// and the connection is healthy, otherwise rolls back automatically.
    pub fn transaction(mut self, body: fn() -> bool) -> bool {
        let nested = self.in_transaction()
        var name = ""
        if nested {
            self.stmt_seq += 1
            name = str.concat("grace_tx_", str.from_i64(self.stmt_seq))
            if !self.savepoint(name) { return false }
        } else if !self.begin() { return false }
        let ok = body()
        if ok && self.last_ok && self.tx_state == 84 {
            if nested { return self.release(name) }
            return self.commit()
        }
        // A successful rollback must not erase the failing statement's diagnostics.
        let failed = !self.last_ok
        let err = self.last_err
        let state = self.last_sqlstate
        let detail = self.last_detail
        let suggestion = self.last_hint
        let constraint = self.last_constraint
        if nested {
            if !self.rollback_to(name) || !self.release(name) { return false }
        } else if !self.rollback() { return false }
        if failed {
            pg_set_err(mut self, err)
            self.last_sqlstate = state
            self.last_detail = detail
            self.last_hint = suggestion
            self.last_constraint = constraint
        }
        false
    }

    // ---- Streaming COPY over the simple query protocol ----

    fn copy_fail(mut self, reason: str, sync: bool) -> bool {
        self.tx_buf.clear()
        self.tx_buf.push(102) // CopyFail
        self.tx_buf.push_u32_be(5 + str.len(reason))
        self.tx_buf.push_str(reason)
        self.tx_buf.push(0)
        // During extended COPY IN the server discards the original Sync.
        if sync { pg_write_sync(mut self) }
        pg_flush_tx(mut self)
    }

    // Consume through ReadyForQuery, including any further commands in the
    // same query string. Never wait for a server that is waiting for input.
    fn copy_finish(mut self, first: i64, expected: bool) -> i64 {
        self.in_copy = false
        self.out_copy = false
        var mt = first
        var copied: i64 = -1
        var failed = !expected
        while mt >= 0 {
            let off = self.tmp_meta[0]
            let n = self.tmp_meta[1]
            if mt == 90 {
                if n != 1 {
                    pg_set_err(mut self, "malformed ReadyForQuery during COPY")
                    self.valid = false
                    return -1
                }
                self.tx_state = self.rx_buf[off]
                if failed || copied < 0 {
                    if self.last_ok { pg_set_err(mut self, "unexpected COPY response") }
                    return -1
                }
                pg_clear_err(mut self)
                self.last_affected = copied
                return copied
            } else if mt == 69 {
                pg_parse_error_fields(mut self, off, n, true)
                failed = true
            } else if mt == 71 {
                failed = true
                if !self.copy_fail("use copy_begin for COPY FROM STDIN", self.copy_request != 81) { return -1 }
            } else if mt == 72 {
                failed = true
                // Execute + Flush (cursor) has no trailing Sync.
                if self.copy_request == 69 {
                    pg_write_sync(mut self)
                    if !pg_flush_tx(mut self) { return -1 }
                }
            } else if mt == 87 {
                pg_set_err(mut self, "COPY BOTH is unsupported")
                self.valid = false
                return -1
            } else if mt == 67 {
                if copied < 0 { copied = pg_parse_cmd_tag_count(self.rx_buf, off, n) }
            } else if mt != 100 && mt != 99 && mt != 84 && mt != 68 && mt != 73 && mt != 50 {
                // Other commands can produce row descriptions, data, empty
                // results, or BindComplete in an extended query pipeline.
                if !pg_handle_async_msg(mut self, mt, off, n) {
                    pg_set_err(mut self, "unknown backend message during COPY")
                    self.valid = false
                    return -1
                }
            }
            mt = pg_read_msg_raw(mut self)
        }
        -1
    }

    fn copy_start(mut self, sql: str, output: bool) -> bool {
        if !self.valid { return false }
        if self.in_copy || self.out_copy {
            pg_set_err(mut self, "COPY already in progress")
            return false
        }
        pg_clear_err(mut self)
        self.tx_buf.clear()
        self.tx_buf.push(81)
        self.tx_buf.push_u32_be(5 + str.len(sql))
        self.tx_buf.push_str(sql)
        self.tx_buf.push(0)
        if !pg_flush_tx(mut self) { return false }
        while true {
            let mt = pg_read_msg_raw(mut self)
            if mt < 0 { return false }
            if (mt == 71 && !output) || (mt == 72 && output) {
                self.copy_epoch += 1
                self.in_copy = !output
                self.out_copy = output
                return true
            }
            if !pg_handle_async_msg(mut self, mt, self.tmp_meta[0], self.tmp_meta[1]) {
                let _ = self.copy_finish(mt, false)
                return false
            }
        }
        false
    }

    /// Open COPY ... TO STDOUT (FORMAT binary) and consume its file header.
    pub fn copy_binary_out(mut self, sql: str) -> PgBinaryReader of(self) {
        let active = self.copy_out_begin(sql)
        let n = if active { pg_binary_fields(self) } else { -1 }
        let rvec = Vec.zeroed(if n >= 0 { n } else { 0 })
        let rptr = __mem.load_i64(__mem.ptr_of(rvec), 0)
        var reader = PgBinaryReader {
            conn: self, epoch: self.copy_epoch, fields: if n >= 0 { n } else { 0 },
            buf: Bytes.new(), data: Bytes.new(), data_ptr: 0, pos: 0, refs: take rvec,
            refs_ptr: rptr,
            count: 0, done: !active, result: -1,
        }
        if active {
            if n < 0 { let _ = reader.fail("binary COPY requires FORMAT binary") }
            else { let _ = reader.header() }
        }
        reader
    }

    /// Start a typed writer with COPY ... FROM STDIN (FORMAT binary).
    pub fn copy_binary(mut self, sql: str) -> PgBinaryCopy of(self) {
        let active = self.copy_begin(sql)
        // Keep the partially encoded frame separate from commands rejected
        // while COPY is active. No large allocation is needed to start COPY.
        let frame = if active { (__mem.ptr_of(self.tx_buf) as Bytes) } else { Bytes.new() }
        if active { self.tx_buf = Bytes.new() }
        var writer = PgBinaryCopy {
            conn: self, epoch: self.copy_epoch, fields: 0, remaining: 0,
            buf: take frame, flushed_first: false, done: !active,
        }
        if !active { return writer }
        writer.fields = pg_binary_fields(self)
        if writer.fields < 0 {
            writer.fail("binary COPY requires FORMAT binary")
            return writer
        }
        writer.buf.push(100)
        writer.buf.push_u32_be(0)
        writer.buf.push_str("PGCOPY")
        writer.buf.push(10); writer.buf.push(255); writer.buf.push(13); writer.buf.push(10)
        writer.buf.push(0)
        writer.buf.push_u64_be(0)
        writer
    }

    /// Starts COPY FROM STDIN. Send text or binary chunks, then call copy_end or copy_abort.
    pub fn copy_begin(mut self, copy_sql: str) -> bool {
        self.copy_start(copy_sql, false)
    }

    /// Starts COPY TO STDOUT. The SQL selects text, CSV, or binary format.
    pub fn copy_out_begin(mut self, copy_sql: str) -> bool {
        self.copy_start(copy_sql, true)
    }

    // Leave the payload in the receive buffer until the caller consumes it.
    fn copy_next(mut self) -> i64 {
        if !self.valid { return -1 }
        if self.copy_completed { return 0 }
        if !self.out_copy { return -1 }
        while true {
            let mt = pg_read_msg_raw(mut self)
            if mt == 100 {
                if self.tmp_meta[1] > 0 { return self.tmp_meta[1] }
            } else if !pg_handle_async_msg(mut self, mt, self.tmp_meta[0], self.tmp_meta[1]) {
                let count = self.copy_finish(mt, mt == 99)
                if count < 0 { return -1 }
                self.copy_completed = true
                return 0
            }
        }
        -1
    }

    /// Replace chunk with one CopyData payload. Returns its size, 0 at EOF
    /// (last_affected holds the row count), or -1 on error. Reuses capacity.
    pub fn copy_read_into(mut self, mut chunk: Bytes) -> i64 {
        chunk.clear()
        let n = self.copy_next()
        if n > 0 { chunk.push_bytes_slice(self.rx_buf, self.tmp_meta[0], n) }
        n
    }

    /// Returns an owned payload, empty at EOF or error. Check last_ok.
    pub fn copy_read_bytes(mut self) -> Bytes {
        let n = self.copy_next()
        if n <= 0 { return Bytes.new() }
        self.rx_buf.slice_copy(self.tmp_meta[0], n)
    }

    /// Reads a text or CSV payload, empty at EOF or error. Check last_ok.
    pub fn copy_read_str(mut self) -> str {
        let n = self.copy_next()
        if n <= 0 { return "" }
        self.rx_buf.slice_str(self.tmp_meta[0], n)
    }

    /// Discard unread output and return total rows, or -1 on error.
    pub fn copy_out_end(mut self) -> i64 {
        if !self.valid { return -1 }
        if self.copy_completed { return self.last_affected }
        if !self.out_copy { return -1 }
        while self.copy_next() > 0 {}
        if self.copy_completed { return self.last_affected }
        -1
    }

    /// Streams a raw byte chunk (`CopyData` `'d'`) during an active `COPY FROM STDIN`.
    pub fn copy_write_bytes(mut self, data: Bytes) -> bool {
        if !self.in_copy || !self.valid { return false }
        if data.len() == 0 { return true }
        self.tx_buf.clear()
        self.tx_buf.push(100) // 'd' CopyData
        self.tx_buf.push_u32_be(4 + data.len())
        self.tx_buf.push_bytes(data)
        pg_flush_tx(mut self)
    }

    /// Streams a UTF-8 CSV/TSV text chunk during an active `COPY FROM STDIN`.
    pub fn copy_write_str(mut self, chunk: str) -> bool {
        if !self.in_copy || !self.valid { return false }
        let n = str.len(chunk)
        if n == 0 { return true }
        self.tx_buf.clear()
        self.tx_buf.push(100) // 'd' CopyData
        self.tx_buf.push_u32_be(4 + n)
        self.tx_buf.push_str(chunk)
        pg_flush_tx(mut self)
    }

    /// Finishes COPY FROM STDIN and returns total copied rows or -1 on error.
    pub fn copy_end(mut self) -> i64 {
        if !self.in_copy || !self.valid { return -1 }
        self.in_copy = false
        pg_clear_err(mut self)
        self.tx_buf.clear()
        self.tx_buf.push(99)
        self.tx_buf.push_u32_be(4)
        if !pg_flush_tx(mut self) { return -1 }
        let mt = pg_read_msg_raw(mut self)
        self.copy_finish(mt, true)
    }

    /// Abort COPY FROM STDIN and retain the server's diagnostics.
    pub fn copy_abort(mut self, reason: str) {
        if !self.in_copy || !self.valid { return }
        self.in_copy = false
        if !self.copy_fail(reason, false) { return }
        let mt = pg_read_msg_raw(mut self)
        let _ = self.copy_finish(mt, false)
    }

    // ---- Real-Time LISTEN / NOTIFY ----

    /// Subscribes to PostgreSQL notification channel `channel`.
    pub fn listen(mut self, channel: str) -> bool {
        if str.len(channel) == 0 {
            pg_set_err(mut self, "invalid empty LISTEN channel identifier")
            return false
        }
        self.exec(str.concat("LISTEN ", pg_quote_ident(channel)))
    }

    /// Unsubscribes from PostgreSQL notification channel `channel` (or `"*"` for all channels).
    pub fn unlisten(mut self, channel: str) -> bool {
        if str.len(channel) == 0 {
            pg_set_err(mut self, "invalid empty UNLISTEN channel identifier")
            return false
        }
        if str.eq(str.trim(channel), "*") {
            return self.exec("UNLISTEN *")
        }
        self.exec(str.concat("UNLISTEN ", pg_quote_ident(channel)))
    }

    /// Sends a PostgreSQL `NOTIFY` message on `channel` with `payload` (parameterized via `pg_notify`).
    pub fn notify(mut self, channel: str, payload: str) -> bool {
        var st = self.prepare("SELECT pg_notify($1, $2)")
        if !st.is_valid() { return false }
        st.arg_str(channel).arg_str(payload).run()
    }

    /// Returns `true` if any asynchronous `NOTIFY` messages are already queued.
    pub fn has_pending_notify(self) -> bool {
        self.is_valid() && self.notify_head < self.notify_pids.len()
    }

    /// Pops the next queued asynchronous `PgNotify` (or invalid `PgNotify` if queue is empty).
    pub fn pop_notify(mut self) -> PgNotify {
        if !self.has_pending_notify() { return pg_notify_empty() }
        let idx = self.notify_head
        self.notify_head += 1
        let n = PgNotify {
            valid: true,
            backend_pid: self.notify_pids[idx],
            chan: self.notify_chans.get(idx),
            data: self.notify_payloads.get(idx),
        }
        if self.notify_head == self.notify_pids.len() {
            self.notify_pids.clear()
            self.notify_chans.clear()
            self.notify_payloads.clear()
            self.notify_head = 0
        }
        n
    }

    /// Waits up to `timeout_ms` ms using OS `poll()` / `WSAPoll()` for an incoming `NOTIFY` message
    /// (draining queued ones first, without mutating socket timeouts!).
    pub fn poll_notify(mut self, timeout_ms: i64) -> PgNotify {
        if !self.is_valid() { return pg_notify_empty() }
        if self.in_copy || self.out_copy || self.active_pipeline || self.open_portals > 0 { return self.pop_notify() }
        if self.has_pending_notify() { return self.pop_notify() }
        let wait_ms = if timeout_ms < 0 { 0 } else { timeout_ms }
        if self.rx_buf.len() - self.rx_pos < 5 {
            let ready = if self.is_tls {
                self.tls.has_buffered() || net.fd_poll_readable(self.tls.fd(), wait_ms)
            } else {
                self.sock.poll_readable(wait_ms)
            }
            if !ready { return pg_notify_empty() }
            let got = if self.is_tls {
                self.tls.read_into(mut self.rx_buf, 4096)
            } else {
                self.sock.read_into(mut self.rx_buf, 4096)
            }
            if got <= 0 { return pg_notify_empty() }
        }
        while self.rx_buf.len() - self.rx_pos >= 5 {
            let mt = pg_read_msg_fast(mut self)
            if mt < 0 { break }
            let _ = pg_handle_async_msg(mut self, mt, self.tmp_meta[0], self.tmp_meta[1])
            if self.has_pending_notify() { return self.pop_notify() }
        }
        self.pop_notify()
    }

    /// Gracefully sends `Terminate` (`'X'`) and closes the TCP / TLS socket.
    pub fn close(mut self) {
        if !self.closed {
            if self.valid {
                self.tx_buf.clear()
                self.tx_buf.push(88) // 'X' Terminate
                self.tx_buf.push_u32_be(4)
                let _ = pg_flush_tx(mut self)
            }
            if self.is_tls { self.tls.close() }
            else { self.sock.close() }
            self.valid = false
            self.closed = true
            self.active_pipeline = false
            self.open_portals = 0
            self.in_copy = false
            self.out_copy = false
        }
    }
}

// ===========================================================================
// 10. Thread-Safe Unlimited-Capacity Warm Connection Pool (`PgPool`)
// ===========================================================================

// Idle pool entry tracking session creation and last-use timestamps for eviction.
struct PgConnSlot {
    pub conn: PgConn,
    pub created_ns: i64,
    pub last_used_ns: i64,
}

// A returned or failed lease must not retain mutable access to the pool's
// connection settings, including its credentials and TLS configuration.
fn pg_inactive_config() -> PgConfig {
    PgConfig {
        host: "", hostaddr: "", port: 0, user: "", password: "", database: "",
        target_session_attrs: "any", alternates: Vec[PgEndpoint].new(), port_list: "",
        channel_binding: "disable",
        sslrootcert: "", sslcert: "", sslkey: "",
        passfile: "", options: "", gssencmode: "disable",
        keepalives: 0, keepalives_idle: 0, keepalives_interval: 0, keepalives_count: 0,
        load_balance_hosts: "disable",
        sslmode: SSL_DISABLE, ssl_direct: false, timeout_ms: 0, app_name: "",
        tls_cfg: TlsConfig.default(), parse_error: "pg_inactive_pool_lease",
    }
}

// A pool lease is identified by its handle, not by the socket. Move the
// authenticated session to a fresh handle before putting it on the idle list.
// The old handle and all its aliases stay closed across subsequent checkouts.
fn pg_transfer(mut source: PgConn) -> PgConn {
    let next = PgConn {
        valid: true, closed: false, is_tls: source.is_tls, channel_bound: source.channel_bound,
        sock: (__mem.ptr_of(source.sock) as TcpStream), tls: (__mem.ptr_of(source.tls) as TlsStream),
        cfg: pg_config_clone(source.cfg),
        rx_buf: (__mem.ptr_of(source.rx_buf) as Bytes), rx_pos: source.rx_pos,
        tx_buf: (__mem.ptr_of(source.tx_buf) as Bytes),
        tx_state: source.tx_state, backend_pid: source.backend_pid, secret_key: source.secret_key,
        server_params: (__mem.ptr_of(source.server_params) as Dict),
        last_ok: true, last_err: "", last_sqlstate: "", last_detail: "",
        last_hint: "", last_constraint: "", last_severity: "", last_where: "",
        last_position: 0, last_schema: "", last_table: "", last_column: "", last_affected: 0,
        stmt_seq: source.stmt_seq, stmt_epoch: source.stmt_epoch, invalidate_on_ready: false,
        stmt_sql_map: (__mem.ptr_of(source.stmt_sql_map) as StrMap),
        stmt_names: (__mem.ptr_of(source.stmt_names) as StrVec),
        stmt_p_start: (__mem.ptr_of(source.stmt_p_start) as Vec),
        stmt_p_count: (__mem.ptr_of(source.stmt_p_count) as Vec),
        stmt_param_oids: (__mem.ptr_of(source.stmt_param_oids) as Vec),
        stmt_c_start: (__mem.ptr_of(source.stmt_c_start) as Vec),
        stmt_c_count: (__mem.ptr_of(source.stmt_c_count) as Vec),
        stmt_col_names: (__mem.ptr_of(source.stmt_col_names) as StrVec),
        stmt_col_oids: (__mem.ptr_of(source.stmt_col_oids) as Vec),
        stmt_col_fmts: (__mem.ptr_of(source.stmt_col_fmts) as Vec),
        stmt_generation: (__mem.ptr_of(source.stmt_generation) as Vec),
        stmt_last_rows: (__mem.ptr_of(source.stmt_last_rows) as Vec),
        stmt_last_slab: (__mem.ptr_of(source.stmt_last_slab) as Vec),
        stmt_row_meta: (__mem.ptr_of(source.stmt_row_meta) as Vec[PgRowMeta]),
        tmp_meta: (__mem.ptr_of(source.tmp_meta) as Vec),
        notify_pids: (__mem.ptr_of(source.notify_pids) as Vec),
        notify_chans: (__mem.ptr_of(source.notify_chans) as StrVec),
        notify_payloads: (__mem.ptr_of(source.notify_payloads) as StrVec),
        notify_head: source.notify_head,
        notice_sevs: StrVec.new(), notice_codes: StrVec.new(), notice_msgs: StrVec.new(),
        notice_dets: StrVec.new(), notice_hints: StrVec.new(), notice_head: 0,
        in_copy: false, out_copy: false, copy_request: 0, copy_epoch: source.copy_epoch,
        copy_completed: false, active_pipeline: false, open_portals: 0,
    }
    source.valid = false
    source.closed = true
    source.backend_pid = 0
    source.secret_key = 0
    source.sock = TcpStream.from_fd(-1)
    if source.is_tls { source.tls = TlsStream.empty() }
    source.is_tls = false
    source.channel_bound = false
    source.copy_completed = false
    source.rx_pos = 0
    source.notify_head = 0
    source.notice_head = 0
    // Detach the public containers without clearing the transferred session
    // or reserving another pair of large receive and transmit buffers.
    source.rx_buf = Bytes.new()
    source.tx_buf = Bytes.new()
    source.server_params = Dict.new()
    source.stmt_sql_map = StrMap.new()
    source.stmt_names = StrVec.new()
    source.stmt_p_start = Vec.new()
    source.stmt_p_count = Vec.new()
    source.stmt_param_oids = Vec.new()
    source.stmt_c_start = Vec.new()
    source.stmt_c_count = Vec.new()
    source.stmt_col_names = StrVec.new()
    source.stmt_col_oids = Vec.new()
    source.stmt_col_fmts = Vec.new()
    source.stmt_generation = Vec.new()
    source.stmt_last_rows = Vec.new()
    source.stmt_last_slab = Vec.new()
    source.stmt_row_meta = Vec[PgRowMeta].new()
    source.tmp_meta = Vec.new()
    source.notify_pids = Vec.new()
    source.notify_chans = StrVec.new()
    source.notify_payloads = StrVec.new()
    source.notice_sevs = StrVec.new()
    source.notice_codes = StrVec.new()
    source.notice_msgs = StrVec.new()
    source.notice_dets = StrVec.new()
    source.notice_hints = StrVec.new()
    pg_clear_err(mut source)
    pg_set_err(mut source, "PostgreSQL connection returned to pool")
    next
}

/// Thread-safe (`RawMutex`-protected) unlimited-capacity PostgreSQL connection pool reusing
/// authenticated connections and warm server-side prepared statement caches across requests.
pub struct PgPool {
    pub cfg: PgConfig,
    pub max_conns: i64,
    pub active: i64,
    pub max_idle_ms: i64,
    pub max_lifetime_ms: i64,
    pub reset_on_release: bool,
    pub closed: bool,
    pub mu: RawMutex,
    pub idle: Vec[PgConnSlot],
    leased: HashSet,
    leased_created: Vec[i64], // pairs of (conn_ptr, created_ns)
}

fn pg_pool_take_created(mut pairs: Vec[i64], ptr: i64) -> i64 {
    var i: i64 = 0
    let n = pairs.len()
    while i + 1 < n {
        if pairs[i] == ptr {
            let ts = pairs[i + 1]
            let last = n - 2
            if i < last { pairs[i] = pairs[last]; pairs[i + 1] = pairs[last + 1] }
            pairs.set_len(last)
            return ts
        }
        i += 2
    }
    time.now_ns()
}

fn pg_conn_peer_alive(mut c: PgConn) -> bool {
    if !c.is_valid() { return false }
    let fd = if c.is_tls { c.tls.fd() } else { c.sock.fd }
    let st = net.fd_peek_status(fd)
    if st == 0 { return true }
    if st == 1 { return false }
    // Unread bytes on an idle connection may be a server FATAL ('E' from
    // pg_terminate_backend / shutdown), a TLS close_notify alert, or async NOTIFY.
    let got = if c.is_tls {
        c.tls.read_into(mut c.rx_buf, 4096)
    } else {
        c.sock.read_into(mut c.rx_buf, 4096)
    }
    if got <= 0 { return false }
    while c.rx_buf.len() - c.rx_pos >= 5 {
        let p = c.rx_pos
        let mtype = c.rx_buf[p]
        if mtype == 69 { return false } // 'E' asynchronous FATAL/ErrorResponse
        let mlen = c.rx_buf.read_u32_be(p + 1)
        if mlen < 4 || c.rx_buf.len() - p < 1 + mlen { break }
        let mt = pg_read_msg_fast(mut c)
        if mt < 0 || !pg_handle_async_msg(mut c, mt, c.tmp_meta[0], c.tmp_meta[1]) {
            return false
        }
    }
    net.fd_peek_status(fd) != 1
}

impl PgPool {
    /// Creates a thread-safe connection pool for `conn_str` holding up to `max_conns` warm connections.
    pub fn connect(conn_str: str, max_conns: i64) -> PgPool {
        PgPool.connect_config(PgConfig.parse(conn_str), max_conns)
    }

    /// Creates a thread-safe connection pool from a `PgConfig` (preserving TLS & client cert settings).
    pub fn connect_config(cfg: PgConfig, max_conns: i64) -> PgPool {
        let cap = if max_conns < 1 { 1 } else { max_conns }
        PgPool {
            cfg: pg_config_clone(cfg),
            max_conns: cap,
            active: 0,
            max_idle_ms: 0,
            max_lifetime_ms: 0,
            reset_on_release: false,
            closed: false,
            mu: RawMutex.new(),
            leased: HashSet.new(),
            leased_created: Vec.with_capacity(if cap < 16 { cap * 2 } else { 32 }),
            idle: Vec[PgConnSlot].with_capacity(if cap < 16 { cap } else { 16 }),
        }
    }

    /// Evicts idle connections that have been unused for longer than `ms` milliseconds (`0` = disabled).
    pub fn with_max_idle_ms(take self, ms: i64) -> PgPool {
        self.max_idle_ms = if ms < 0 { 0 } else { ms }
        self
    }

    /// Evicts connections older than `ms` milliseconds since initial connect (`0` = disabled).
    pub fn with_max_lifetime_ms(take self, ms: i64) -> PgPool {
        self.max_lifetime_ms = if ms < 0 { 0 } else { ms }
        self
    }

    /// When enabled, runs `DISCARD ALL` and clears pending notifications on every `release()`
    /// to ensure full session isolation between tenants.
    pub fn with_reset_on_release(take self, enable: bool) -> PgPool {
        self.reset_on_release = enable
        self
    }

    /// Acquires a warm idle connection from the pool (or dials a fresh one up to `max_conns`).
    pub fn acquire(mut self) -> PgConn {
        let max_wait = if self.cfg.timeout_ms > 0 { self.cfg.timeout_ms } else { 10000 }
        self.acquire_timeout(max_wait)
    }

    /// Opens or borrows a connection without waiting for a busy pool.
    pub fn try_acquire(mut self) -> PgConn { self.acquire_timeout(0) }

    /// Bounds time waiting for a free slot. Dialing uses the connection timeout.
    pub fn acquire_timeout(mut self, max_wait: i64) -> PgConn {
        let started = time.now_ns()
        while true {
            self.mu.lock()
            if self.closed {
                self.mu.unlock()
                var failed = pg_conn_init(pg_inactive_config(), false)
                pg_set_err(mut failed, "pg_pool_closed: pool has been closed")
                return failed
            }
            let now = time.now_ns()
            while self.idle.len() > 0 {
                let slot = self.idle.pop()
                var c = slot.conn
                let idle_expired = self.max_idle_ms > 0 && time.ns_to_millis(now - slot.last_used_ns) >= self.max_idle_ms
                let life_expired = self.max_lifetime_ms > 0 && time.ns_to_millis(now - slot.created_ns) >= self.max_lifetime_ms
                if !idle_expired && !life_expired && pg_conn_peer_alive(mut c) {
                    let ptr = __mem.ptr_of(c)
                    let _ = self.leased.insert(ptr)
                    self.leased_created.push(ptr)
                    self.leased_created.push(slot.created_ns)
                    self.active += 1
                    self.mu.unlock()
                    return c
                }
                c.close()
            }
            if self.active < self.max_conns {
                self.active += 1
                self.mu.unlock()
                var conn = PgConn.connect_config(self.cfg)
                if !conn.is_valid() { conn.cfg = pg_inactive_config() }
                let created = time.now_ns()
                self.mu.lock()
                if conn.is_valid() && !self.closed {
                    let ptr = __mem.ptr_of(conn)
                    let _ = self.leased.insert(ptr)
                    self.leased_created.push(ptr)
                    self.leased_created.push(created)
                } else {
                    self.active -= 1
                    if conn.is_valid() {
                        conn.close()
                        conn.cfg = pg_inactive_config()
                        pg_set_err(mut conn, "pg_pool_closed: pool has been closed")
                    }
                }
                self.mu.unlock()
                return conn
            }
            self.mu.unlock()
            if time.ns_to_millis(time.now_ns() - started) >= max_wait {
                var failed = pg_conn_init(pg_inactive_config(), false)
                pg_set_err(mut failed, "pg_pool_exhausted: timed out waiting for available connection")
                return failed
            }
            time.sleep_ms(1)
        }
        pg_conn_init(pg_inactive_config(), false)
    }

    /// Return a session to the pool, invalidating the handle and its aliases.
    /// Roll back an unfinished transaction and discard sessions with unread results.
    pub fn release(mut self, mut conn: PgConn) {
        let ptr = __mem.ptr_of(conn)
        self.mu.lock()
        let owned = self.leased.remove(ptr)
        let created_ns = if owned { pg_pool_take_created(mut self.leased_created, ptr) } else { 0 }
        let is_closed = self.closed
        let do_reset = self.reset_on_release
        let max_life = self.max_lifetime_ms
        self.mu.unlock()
        if !owned { return }
        // Reserve the slot during cleanup, without holding the pool mutex over I/O.
        conn.stmt_epoch += 1
        let now = time.now_ns()
        var reusable = !is_closed && conn.is_valid() && !conn.in_copy && !conn.out_copy &&
            !conn.active_pipeline && conn.open_portals == 0 &&
            !(max_life > 0 && time.ns_to_millis(now - created_ns) >= max_life)
        if reusable && conn.in_transaction() { reusable = conn.rollback() }
        if reusable && do_reset {
            reusable = conn.exec("DISCARD ALL")
            conn.notify_pids.clear()
            conn.notify_chans.clear()
            conn.notify_payloads.clear()
            conn.notify_head = 0
            conn.clear_notices()
        }
        if !reusable {
            conn.close()
            conn.cfg = pg_inactive_config()
            self.mu.lock()
            self.active -= 1
            self.mu.unlock()
            return
        }
        var idle = pg_transfer(mut conn)
        conn.cfg = pg_inactive_config()
        self.mu.lock()
        self.active -= 1
        if !self.closed {
            self.idle.push(PgConnSlot { conn: take idle, created_ns: created_ns, last_used_ns: now })
        } else {
            idle.close()
        }
        self.mu.unlock()
    }

    /// Returns the number of currently idle warm connections in the pool.
    pub fn idle_count(self) -> i64 {
        self.mu.lock()
        let n = self.idle.len()
        self.mu.unlock()
        n
    }

    /// Returns the number of currently checked-out active connections.
    pub fn active_count(self) -> i64 {
        self.mu.lock()
        let n = self.active
        self.mu.unlock()
        n
    }

    /// Returns `true` if the pool is initialized and not closed.
    @inline
    pub fn is_valid(self) -> bool { self.max_conns > 0 && !self.closed }

    /// Gracefully closes all idle connections held by the pool and marks it closed.
    pub fn close_all(mut self) {
        self.mu.lock()
        self.closed = true
        while self.idle.len() > 0 {
            let slot = self.idle.pop()
            var c = slot.conn
            c.close()
        }
        self.mu.unlock()
    }

    /// Alias for `close_all()`.
    pub fn close(mut self) { self.close_all() }
}

// ===========================================================================
// 11. Module-Level Convenience Constructors
// ===========================================================================

/// Connects to PostgreSQL using a `postgres://...` URI, libpq conninfo, or `PG*` env vars.
pub fn connect(conn_str: str) -> PgConn { PgConn.connect(conn_str) }

/// Connects to PostgreSQL with an explicit timeout in milliseconds.
pub fn connect_timeout(conn_str: str, timeout_ms: i64) -> PgConn { PgConn.connect_timeout(conn_str, timeout_ms) }

/// Connects to PostgreSQL using custom `TlsConfig`.
pub fn connect_tls(conn_str: str, tls_cfg: TlsConfig) -> PgConn { PgConn.connect_tls(conn_str, tls_cfg) }

/// Parses a PostgreSQL URI or conninfo string into a `PgConfig`.
pub fn parse_config(conn_str: str) -> PgConfig { PgConfig.parse(conn_str) }

/// Creates a warm PostgreSQL connection pool with up to `max_conns` idle connections.
pub fn pool(conn_str: str, max_conns: i64) -> PgPool { PgPool.connect(conn_str, max_conns) }
