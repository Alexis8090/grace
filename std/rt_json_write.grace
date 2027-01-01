// Shared byte-slice escaping and pre-encoded object keys for row writers.
// Callers supply a checked range from their string or database arena.
use std.bits
use std.hint
use std.rt_str.{rt_sb_tail, rt_sb_advance, rt_utf8_prefix_n, rt_utf8_lossy_n}

// Flag bytes below 0x20 or equal to a quote or backslash. A borrow can
// affect later bytes, so only the first set bit is reliable. Mask out
// high-bit bytes: callers check those separately with `rt_utf8_prefix_n`.
@inline
fn json_escape_mask(word: i64) -> i64 {
    let ctrl = bits.sub_wrap(word, 0x2020202020202020)
    let quote = bits.sub_wrap(word ^ 0x2222222222222222, 0x0101010101010101)
    let slash = bits.sub_wrap(word ^ 0x5c5c5c5c5c5c5c5c, 0x0101010101010101)
    (ctrl | quote | slash) & ~word & 0x8080808080808080
}

// Copy complete words while checking them for escapes. Overlap the final
// word with the preceding one so short tails never read past the slice.
// Only publish the new length if the whole string is clean, which includes
// being valid UTF-8 if any byte had its high bit set.
@inline
fn json_try_plain_text(mut sb: StringBuilder, buf: Bytes, off: i64, len: i64) -> bool {
    if len < 8 { return false }
    let dst = rt_sb_tail(mut sb, len + 2)
    if dst == 0 { return false }
    let last = len - 8
    var pos: i64 = 0
    var seen: i64 = 0
    while true {
        let word = buf.read_u64_le(off + pos)
        if json_escape_mask(word) != 0 { return false }
        seen = seen | word
        __mem.store_i64(dst + 1 + pos, word)
        if pos == last { break }
        pos += 8
        if pos > last { pos = last }
    }
    if (seen & 0x8080808080808080) != 0 && rt_utf8_prefix_n(dst + 1, len) != len { return false }
    __mem.store_u8(dst, 34)
    __mem.store_u8(dst + 1 + len, 34)
    rt_sb_advance(mut sb, len + 2)
    true
}

/// Copies `len` bytes at `src`, with U+FFFD for each byte that is not valid UTF-8.
/// JSON text must be UTF-8 (RFC 8259 section 8.1), but a `str` or a database cell may not be.
@cold
pub fn json_utf8_lossy(src: i64, len: i64) -> Bytes {
    let n = rt_utf8_lossy_n(src, len, 0, true)
    var out = Bytes.zeroed(n)
    let _ = rt_utf8_lossy_n(src, len, __mem.load_i64(__mem.ptr_of(out), 0), true)
    out
}

@hot
pub fn json_push_escaped(mut sb: StringBuilder, buf: Bytes, off: i64, len: i64) {
    if json_try_plain_text(mut sb, buf, off, len) { return }
    let src = __mem.load_i64(__mem.ptr_of(buf), 0) + off
    if hint.unlikely(len > 0 && rt_utf8_prefix_n(src, len) != len) {
        let clean = json_utf8_lossy(src, len)
        json_push_escaped(mut sb, clean, 0, clean.len())
        return
    }
    sb.push_byte(34)
    var start = off
    var p = off
    let end = off + len
    while p < end {
        if p + 8 <= end {
            let mask = json_escape_mask(buf.read_u64_le(p))
            if mask == 0 { p += 8; continue }
            p += bits.ctz(mask) >> 3
        }
        let c = buf[p]
        if hint.unlikely(c < 32 || c == 34 || c == 92) {
            if p > start { sb.push_bytes_slice(buf, start, p - start) }
            if c == 34 { sb.push_str("\\\"") }
            else if c == 92 { sb.push_str("\\\\") }
            else if c == 10 { sb.push_str("\\n") }
            else if c == 13 { sb.push_str("\\r") }
            else if c == 9 { sb.push_str("\\t") }
            else if c == 8 { sb.push_str("\\b") }
            else if c == 12 { sb.push_str("\\f") }
            else {
                sb.push_str("\\u00")
                let hi = (c >> 4) & 15
                let lo = c & 15
                sb.push_byte(if hi < 10 { 48 + hi } else { 87 + hi })
                sb.push_byte(if lo < 10 { 48 + lo } else { 87 + lo })
            }
            start = p + 1
        }
        p += 1
    }
    if end > start { sb.push_bytes_slice(buf, start, end - start) }
    sb.push_byte(34)
}

// Format the key prefixes once, using the same escaping as for text cells.
pub fn json_keys(names: StrVec, first: i64, count: i64, mut offsets: Vec) -> Bytes {
    var keys = StringBuilder.with_capacity(count * 16)
    var c: i64 = 0
    while c < count {
        offsets.push(keys.len())
        keys.push_byte(if c == 0 { 123 } else { 44 })
        let name = Bytes.from_str(names.get(first + c))
        json_push_escaped(mut keys, name, 0, name.len())
        keys.push_byte(58)
        c += 1
    }
    offsets.push(keys.len())
    var padded = Bytes.from_str(keys.finish())
    padded.push_u64_le(0)
    padded.push_u64_le(0)
    padded
}

// The padded key buffer and checked tail let us copy two words for any
// short prefix. Only the actual prefix bytes become part of the output.
@inline
pub fn json_push_key(mut sb: StringBuilder, keys: Bytes, start: i64, end: i64) {
    let n = end - start
    let out = rt_sb_tail(mut sb, 16)
    if n <= 16 && out != 0 {
        __mem.store_i64(out, keys.read_u64_le(start))
        __mem.store_i64(out + 8, keys.read_u64_le(start + 8))
        rt_sb_advance(mut sb, n)
    } else {
        sb.push_bytes_slice(keys, start, n)
    }
}
