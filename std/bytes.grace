//! Grace Dense Byte Buffers, Inline Wide Codecs & Zero-Copy Slices (`std.bytes`).
//!
//! `Bytes` is an owned, RAII-freed contiguous 1-byte buffer with:
//! - `Bytes.new()`, `Bytes.with_capacity(n)`, `Bytes.zeroed(n)`, `Bytes.from_str(s)`
//! - Inline 6-instruction `b.push(v)` fast path + DBM-elided `b[i]` / `b[i] = v`
//! - Inline unaligned wide loads/stores (`read_u16/32/64_le/be`, `read_f32/64_le`,
//!   `write_u16/32/64_le`, `write_f32/64_le`)
//! - Zero-copy slice helpers (`slice_eq`, `slice_eq_str`, `slice_hash`, `slice_parse_i64`, `slice_str`)
//! - First-class portable SIMD loads/stores via `std.simd` (`u8x32.load(b, off)`).

use std.prelude.{Option}
use std.str

/// Copies `b` into a new `str`, or returns `None` if `b` is not valid UTF-8 or contains a
/// NUL byte, which a `str` cannot hold. `b.to_str_lossy()` replaces such bytes instead,
/// and `b.to_str()` copies them unchecked.
pub fn to_str_checked(b: Bytes) -> Option[str] {
    let view = str.slice_from_bytes(b)
    if !view.is_valid_utf8() || view.count_byte(0) != 0 { return Option[str].None }
    Option[str].Some(b.to_str())
}

/// Finds the first index >= `from` of `needle` in `b`, or `-1` if absent.
pub fn find_byte(b: Bytes, needle: i64, from: i64) -> i64 {
    __rt.bytes_find_byte(b, needle, from)
}

/// Counts occurrences of byte `needle` in `b` using AVX2 32-byte SIMD lanes.
pub fn count_byte(b: Bytes, needle: i64) -> i64 {
    __rt.bytes_count_byte(b, needle)
}

/// Returns `true` if `a` and `b` contain identical bytes.
pub fn eq(a: Bytes, b: Bytes) -> bool {
    __rt.bytes_eq(a, b)
}

/// Fills all bytes in `b` with `val & 0xFF` (`memset`).
pub fn fill(mut b: Bytes, val: i64) {
    __rt.bytes_fill(b, val)
}
