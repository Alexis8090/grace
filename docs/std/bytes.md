# `std.bytes`

```grace
use std.bytes
```

Grace Dense Byte Buffers, Inline Wide Codecs & Zero-Copy Slices (`std.bytes`).

`Bytes` is an owned, RAII-freed contiguous 1-byte buffer with:
- `Bytes.new()`, `Bytes.with_capacity(n)`, `Bytes.zeroed(n)`, `Bytes.from_str(s)`
- Inline 6-instruction `b.push(v)` fast path + DBM-elided `b[i]` / `b[i] = v`
- Inline unaligned wide loads/stores (`read_u16/32/64_le/be`, `read_f32/64_le`,
  `write_u16/32/64_le`, `write_f32/64_le`)
- Zero-copy slice helpers (`slice_eq`, `slice_eq_str`, `slice_hash`, `slice_parse_i64`, `slice_str`)
- First-class portable SIMD loads/stores via `std.simd` (`u8x32.load(b, off)`).

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/bytes.grace)

## Functions

### `to_str_checked` · [L17](https://github.com/egoist/grace/blob/master/std/bytes.grace#L17)

```grace
pub fn to_str_checked(b: Bytes) -> Option[str]
```

Copies `b` into a new `str`, or returns `None` if `b` is not valid UTF-8 or contains a
NUL byte, which a `str` cannot hold. `b.to_str_lossy()` replaces such bytes instead,
and `b.to_str()` copies them unchecked.

### `find_byte` · [L24](https://github.com/egoist/grace/blob/master/std/bytes.grace#L24)

```grace
pub fn find_byte(b: Bytes, needle: i64, from: i64) -> i64
```

Finds the first index >= `from` of `needle` in `b`, or `-1` if absent.

### `count_byte` · [L29](https://github.com/egoist/grace/blob/master/std/bytes.grace#L29)

```grace
pub fn count_byte(b: Bytes, needle: i64) -> i64
```

Counts occurrences of byte `needle` in `b` using AVX2 32-byte SIMD lanes.

### `eq` · [L34](https://github.com/egoist/grace/blob/master/std/bytes.grace#L34)

```grace
pub fn eq(a: Bytes, b: Bytes) -> bool
```

Returns `true` if `a` and `b` contain identical bytes.

### `fill` · [L39](https://github.com/egoist/grace/blob/master/std/bytes.grace#L39)

```grace
pub fn fill(mut b: Bytes, val: i64)
```

Fills all bytes in `b` with `val & 0xFF` (`memset`).

