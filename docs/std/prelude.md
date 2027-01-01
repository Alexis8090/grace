# `std.prelude`

```grace
use std.prelude
```

Grace Standard Library Prelude (`std.prelude`).

Automatically available in every Grace module without an explicit `use`:
- Core containers & scoped region allocator: `Vec`, `Bytes`, `StrVec`, `StringBuilder`, `Arena`
- Core algebraic sum types: `Option`, `Result`, `Ordering`
- Core traits: `Eq`, `Ord`, `Hash`, `Display`, `Clone`, `Default`, `Close`

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/prelude.grace)

## Traits

### `Eq` · [L288](https://github.com/egoist/grace/blob/master/std/prelude.grace#L288)

```grace
pub trait Eq {
    fn eq(self, other: Self) -> bool
}
```

Structural value equality (`==` and `!=`).

### `Ord` · [L293](https://github.com/egoist/grace/blob/master/std/prelude.grace#L293)

```grace
pub trait Ord: Eq {
    fn cmp(self, other: Self) -> Ordering
}
```

Total ordering comparison (`<`, `<=`, `>`, `>=`).

### `Hash` · [L298](https://github.com/egoist/grace/blob/master/std/prelude.grace#L298)

```grace
pub trait Hash {
    fn hash_u64(self) -> u64
}
```

Deterministic 64-bit hashing for use as `HashMap` / `HashSet` keys.

### `Display` · [L303](https://github.com/egoist/grace/blob/master/std/prelude.grace#L303)

```grace
pub trait Display {
    fn fmt(self) -> str
}
```

User-facing string formatting for interpolation and printing.

### `Clone` · [L308](https://github.com/egoist/grace/blob/master/std/prelude.grace#L308)

```grace
pub trait Clone {
    fn clone(self) -> Self
}
```

Explicit value duplication (Grace never inserts hidden clones).

### `Default` · [L313](https://github.com/egoist/grace/blob/master/std/prelude.grace#L313)

```grace
pub trait Default {
    fn default() -> Self
}
```

Default zero/empty value constructor for a type.

### `Close` · [L318](https://github.com/egoist/grace/blob/master/std/prelude.grace#L318)

```grace
pub trait Close {
    fn close(take self)
}
```

Linear resource finalizer consumed by value (`take self`).

## Types & Structs

### `Vec` · [L9](https://github.com/egoist/grace/blob/master/std/prelude.grace#L9)

```grace
pub struct Vec[T]
```

Stack-unboxed 24-byte `{ ptr, len, cap }` growable array with RAII scope-exit drops and DBM bounds elision.

### `Bytes` · [L34](https://github.com/egoist/grace/blob/master/std/prelude.grace#L34)

```grace
pub struct Bytes
```

Compact owned byte buffer (`u8` elements) with SIMD scanning and binary endian codecs.

### `StrVec` · [L119](https://github.com/egoist/grace/blob/master/std/prelude.grace#L119)

```grace
pub struct StrVec
```

Owned growable vector of UTF-8 strings (`["a", "b"]` literal type, RAII-freed at scope exit).

### `StringBuilder` · [L149](https://github.com/egoist/grace/blob/master/std/prelude.grace#L149)

```grace
pub struct StringBuilder
```

Zero-churn mutable UTF-8 string builder (RAII-freed at scope exit).

### `Arena` · [L185](https://github.com/egoist/grace/blob/master/std/prelude.grace#L185)

```grace
pub struct Arena
```

Scoped bump-pointer memory arena (`with Arena.new() { ... }`), reclaimed in O(1) at scope exit.

## Enums

### `Option` · [L195](https://github.com/egoist/grace/blob/master/std/prelude.grace#L195)

```grace
pub enum Option[T] {
    None,
    Some(T),
}
```

Represents an optional value: either `Some(T)` or `None` (niche-optimized to a single pointer word).

### `Result` · [L238](https://github.com/egoist/grace/blob/master/std/prelude.grace#L238)

```grace
pub enum Result[T, E] {
    Ok(T),
    Err(E),
}
```

Represents either success (`Ok(T)`) or failure (`Err(E)`).

### `Ordering` · [L281](https://github.com/egoist/grace/blob/master/std/prelude.grace#L281)

```grace
pub copy enum Ordering {
    Less,
    Equal,
    Greater,
}
```

Result of a total ordering comparison between two values.

## Functions

### `identity_i64` · [L323](https://github.com/egoist/grace/blob/master/std/prelude.grace#L323)

```grace
pub fn identity_i64(x: i64) -> i64
```

Returns `x` unchanged (identity combinator for `i64`).

## Methods

### `Vec.new` · [L13](https://github.com/egoist/grace/blob/master/std/prelude.grace#L13)

```grace
pub fn new() -> Vec
```

Creates an empty `Vec`.

### `Vec.with_capacity` · [L15](https://github.com/egoist/grace/blob/master/std/prelude.grace#L15)

```grace
pub fn with_capacity(cap: i64) -> Vec
```

Creates an empty `Vec` pre-allocated for at least `cap` elements.

### `Vec.zeroed` · [L17](https://github.com/egoist/grace/blob/master/std/prelude.grace#L17)

```grace
pub fn zeroed(count: i64) -> Vec
```

Creates a `Vec` of `count` zero-initialized elements.

### `Vec.push` · [L19](https://github.com/egoist/grace/blob/master/std/prelude.grace#L19)

```grace
pub fn push(mut self, val: i64)
```

Appends `val` to the end of the vector (inline 6-instruction fast path).

### `Vec.pop` · [L21](https://github.com/egoist/grace/blob/master/std/prelude.grace#L21)

```grace
pub fn pop(mut self) -> i64
```

Removes and returns the last element (or `0` if empty).

### `Vec.len` · [L23](https://github.com/egoist/grace/blob/master/std/prelude.grace#L23)

```grace
pub fn len(self) -> i64
```

Returns the number of elements in the vector.

### `Vec.is_empty` · [L25](https://github.com/egoist/grace/blob/master/std/prelude.grace#L25)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if `len() == 0`.

### `Vec.clear` · [L27](https://github.com/egoist/grace/blob/master/std/prelude.grace#L27)

```grace
pub fn clear(mut self)
```

Clears all elements without freeing capacity.

### `Vec.clone` · [L30](https://github.com/egoist/grace/blob/master/std/prelude.grace#L30)

```grace
pub fn clone(self) -> Vec
```

Returns an independent copy. Elements that own memory are copied with their own `clone`, and an
element type that has none is rejected (`error[missing_clone]`).

### `Bytes.new` · [L38](https://github.com/egoist/grace/blob/master/std/prelude.grace#L38)

```grace
pub fn new() -> Bytes
```

Creates an empty `Bytes` buffer.

### `Bytes.with_capacity` · [L40](https://github.com/egoist/grace/blob/master/std/prelude.grace#L40)

```grace
pub fn with_capacity(cap: i64) -> Bytes
```

Creates an empty `Bytes` buffer pre-allocated for `cap` bytes.

### `Bytes.zeroed` · [L42](https://github.com/egoist/grace/blob/master/std/prelude.grace#L42)

```grace
pub fn zeroed(count: i64) -> Bytes
```

Creates a zeroed `Bytes` buffer of `count` bytes.

### `Bytes.push` · [L44](https://github.com/egoist/grace/blob/master/std/prelude.grace#L44)

```grace
pub fn push(mut self, b: i64)
```

Appends a single byte (`b & 0xFF`).

### `Bytes.push_byte` · [L46](https://github.com/egoist/grace/blob/master/std/prelude.grace#L46)

```grace
pub fn push_byte(mut self, b: i64)
```

Appends a single byte (`b & 0xFF`).

### `Bytes.push_str` · [L48](https://github.com/egoist/grace/blob/master/std/prelude.grace#L48)

```grace
pub fn push_str(mut self, s: str)
```

Appends all UTF-8 bytes of `s`.

### `Bytes.push_bytes` · [L50](https://github.com/egoist/grace/blob/master/std/prelude.grace#L50)

```grace
pub fn push_bytes(mut self, other: Bytes)
```

Appends all bytes of `other`.

### `Bytes.push_bytes_slice` · [L52](https://github.com/egoist/grace/blob/master/std/prelude.grace#L52)

```grace
pub fn push_bytes_slice(mut self, src: Bytes, off: i64, len: i64)
```

Appends `len` bytes starting at `off` from `src`.

### `Bytes.push_u16_le` · [L54](https://github.com/egoist/grace/blob/master/std/prelude.grace#L54)

```grace
pub fn push_u16_le(mut self, v: i64)
```

Appends a 16-bit little-endian integer.

### `Bytes.push_u16_be` · [L56](https://github.com/egoist/grace/blob/master/std/prelude.grace#L56)

```grace
pub fn push_u16_be(mut self, v: i64)
```

Appends a 16-bit big-endian integer.

### `Bytes.push_u24_be` · [L58](https://github.com/egoist/grace/blob/master/std/prelude.grace#L58)

```grace
pub fn push_u24_be(mut self, v: i64)
```

Appends a 24-bit big-endian integer.

### `Bytes.push_u32_le` · [L60](https://github.com/egoist/grace/blob/master/std/prelude.grace#L60)

```grace
pub fn push_u32_le(mut self, v: i64)
```

Appends a 32-bit little-endian integer.

### `Bytes.push_u32_be` · [L62](https://github.com/egoist/grace/blob/master/std/prelude.grace#L62)

```grace
pub fn push_u32_be(mut self, v: i64)
```

Appends a 32-bit big-endian integer.

### `Bytes.push_u64_le` · [L64](https://github.com/egoist/grace/blob/master/std/prelude.grace#L64)

```grace
pub fn push_u64_le(mut self, v: i64)
```

Appends a 64-bit little-endian integer.

### `Bytes.push_u64_be` · [L66](https://github.com/egoist/grace/blob/master/std/prelude.grace#L66)

```grace
pub fn push_u64_be(mut self, v: i64)
```

Appends a 64-bit big-endian integer.

### `Bytes.read_u16_le` · [L68](https://github.com/egoist/grace/blob/master/std/prelude.grace#L68)

```grace
pub fn read_u16_le(self, off: i64) -> i64
```

Reads a 16-bit little-endian unsigned integer at byte offset `off`.

### `Bytes.read_u16_be` · [L70](https://github.com/egoist/grace/blob/master/std/prelude.grace#L70)

```grace
pub fn read_u16_be(self, off: i64) -> i64
```

Reads a 16-bit big-endian unsigned integer at byte offset `off`.

### `Bytes.read_u32_le` · [L72](https://github.com/egoist/grace/blob/master/std/prelude.grace#L72)

```grace
pub fn read_u32_le(self, off: i64) -> i64
```

Reads a 32-bit little-endian unsigned integer at byte offset `off`.

### `Bytes.read_u32_be` · [L74](https://github.com/egoist/grace/blob/master/std/prelude.grace#L74)

```grace
pub fn read_u32_be(self, off: i64) -> i64
```

Reads a 32-bit big-endian unsigned integer at byte offset `off`.

### `Bytes.read_u64_le` · [L76](https://github.com/egoist/grace/blob/master/std/prelude.grace#L76)

```grace
pub fn read_u64_le(self, off: i64) -> i64
```

Reads a 64-bit little-endian integer at byte offset `off`.

### `Bytes.read_u64_be` · [L78](https://github.com/egoist/grace/blob/master/std/prelude.grace#L78)

```grace
pub fn read_u64_be(self, off: i64) -> i64
```

Reads a 64-bit big-endian integer at byte offset `off`.

### `Bytes.write_u16_le` · [L80](https://github.com/egoist/grace/blob/master/std/prelude.grace#L80)

```grace
pub fn write_u16_le(mut self, off: i64, v: i64)
```

Writes a 16-bit little-endian integer at byte offset `off`.

### `Bytes.write_u16_be` · [L82](https://github.com/egoist/grace/blob/master/std/prelude.grace#L82)

```grace
pub fn write_u16_be(mut self, off: i64, v: i64)
```

Writes a 16-bit big-endian integer at byte offset `off`.

### `Bytes.write_u32_le` · [L84](https://github.com/egoist/grace/blob/master/std/prelude.grace#L84)

```grace
pub fn write_u32_le(mut self, off: i64, v: i64)
```

Writes a 32-bit little-endian integer at byte offset `off`.

### `Bytes.write_u32_be` · [L86](https://github.com/egoist/grace/blob/master/std/prelude.grace#L86)

```grace
pub fn write_u32_be(mut self, off: i64, v: i64)
```

Writes a 32-bit big-endian integer at byte offset `off`.

### `Bytes.write_u64_le` · [L88](https://github.com/egoist/grace/blob/master/std/prelude.grace#L88)

```grace
pub fn write_u64_le(mut self, off: i64, v: i64)
```

Writes a 64-bit little-endian integer at byte offset `off`.

### `Bytes.write_u64_be` · [L90](https://github.com/egoist/grace/blob/master/std/prelude.grace#L90)

```grace
pub fn write_u64_be(mut self, off: i64, v: i64)
```

Writes a 64-bit big-endian integer at byte offset `off`.

### `Bytes.shift_front` · [L92](https://github.com/egoist/grace/blob/master/std/prelude.grace#L92)

```grace
pub fn shift_front(mut self, n: i64)
```

Removes the first `n` bytes in place, shifting remaining bytes to index 0.

### `Bytes.truncate` · [L94](https://github.com/egoist/grace/blob/master/std/prelude.grace#L94)

```grace
pub fn truncate(mut self, new_len: i64)
```

Truncates the buffer to at most `new_len` bytes.

### `Bytes.slice_copy` · [L96](https://github.com/egoist/grace/blob/master/std/prelude.grace#L96)

```grace
pub fn slice_copy(self, off: i64, len: i64) -> Bytes
```

Returns a newly owned `Bytes` copy of `[off..off+len]`.

### `Bytes.find_byte` · [L98](https://github.com/egoist/grace/blob/master/std/prelude.grace#L98)

```grace
pub fn find_byte(self, byte: i64, from: i64) -> i64
```

Finds first index `>= from` equal to `byte`, or `-1`.

### `Bytes.count_byte` · [L100](https://github.com/egoist/grace/blob/master/std/prelude.grace#L100)

```grace
pub fn count_byte(self, byte: i64) -> i64
```

Counts occurrences of `byte` using SIMD vector scans.

### `Bytes.fill` · [L102](https://github.com/egoist/grace/blob/master/std/prelude.grace#L102)

```grace
pub fn fill(mut self, byte: i64)
```

Fills every byte in the buffer with `byte`.

### `Bytes.to_str` · [L106](https://github.com/egoist/grace/blob/master/std/prelude.grace#L106)

```grace
pub fn to_str(self) -> str
```

Copies the buffer contents into a newly owned `str` without checking them.
The result is not valid UTF-8 if the bytes are not, and ends at the first NUL byte.
For bytes from outside the program use `bytes.to_str_checked(b)` or `to_str_lossy()`.

### `Bytes.to_str_lossy` · [L109](https://github.com/egoist/grace/blob/master/std/prelude.grace#L109)

```grace
pub fn to_str_lossy(self) -> str
```

Copies the buffer into a newly owned, always valid UTF-8 `str`: each NUL byte and each
byte that is not part of well-formed UTF-8 becomes U+FFFD.

### `Bytes.len` · [L111](https://github.com/egoist/grace/blob/master/std/prelude.grace#L111)

```grace
pub fn len(self) -> i64
```

Returns byte length.

### `Bytes.clear` · [L113](https://github.com/egoist/grace/blob/master/std/prelude.grace#L113)

```grace
pub fn clear(mut self)
```

Clears all bytes without releasing capacity.

### `Bytes.clone` · [L115](https://github.com/egoist/grace/blob/master/std/prelude.grace#L115)

```grace
pub fn clone(self) -> Bytes
```

Returns an independent copy of the whole buffer.

### `StrVec.new` · [L123](https://github.com/egoist/grace/blob/master/std/prelude.grace#L123)

```grace
pub fn new() -> StrVec
```

Creates an empty `StrVec`.

### `StrVec.with_capacity` · [L125](https://github.com/egoist/grace/blob/master/std/prelude.grace#L125)

```grace
pub fn with_capacity(cap: i64) -> StrVec
```

Creates an empty `StrVec` pre-allocated for `cap` strings.

### `StrVec.push` · [L127](https://github.com/egoist/grace/blob/master/std/prelude.grace#L127)

```grace
pub fn push(mut self, s: str)
```

Appends a copy of `s` to the end.

### `StrVec.get` · [L129](https://github.com/egoist/grace/blob/master/std/prelude.grace#L129)

```grace
pub fn get(self, idx: i64) -> str
```

Returns the string at `idx` (also accessible via `v[idx]`).

### `StrVec.set` · [L131](https://github.com/egoist/grace/blob/master/std/prelude.grace#L131)

```grace
pub fn set(mut self, idx: i64, s: str)
```

Replaces the string at `idx` with `s`.

### `StrVec.pop` · [L133](https://github.com/egoist/grace/blob/master/std/prelude.grace#L133)

```grace
pub fn pop(mut self) -> str
```

Removes and returns the last string.

### `StrVec.len` · [L135](https://github.com/egoist/grace/blob/master/std/prelude.grace#L135)

```grace
pub fn len(self) -> i64
```

Returns the number of strings.

### `StrVec.is_empty` · [L137](https://github.com/egoist/grace/blob/master/std/prelude.grace#L137)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if `len() == 0`.

### `StrVec.sort` · [L139](https://github.com/egoist/grace/blob/master/std/prelude.grace#L139)

```grace
pub fn sort(mut self)
```

Sorts all strings lexicographically in place.

### `StrVec.join` · [L141](https://github.com/egoist/grace/blob/master/std/prelude.grace#L141)

```grace
pub fn join(self, sep: str) -> str
```

Joins all strings with `sep` into a new `str`.

### `StrVec.clear` · [L143](https://github.com/egoist/grace/blob/master/std/prelude.grace#L143)

```grace
pub fn clear(mut self)
```

Clears all strings without releasing buffer capacity.

### `StrVec.clone` · [L145](https://github.com/egoist/grace/blob/master/std/prelude.grace#L145)

```grace
pub fn clone(self) -> StrVec
```

Returns an independent copy, with its own copy of every string.

### `StringBuilder.new` · [L153](https://github.com/egoist/grace/blob/master/std/prelude.grace#L153)

```grace
pub fn new() -> StringBuilder
```

Creates an empty `StringBuilder`.

### `StringBuilder.with_capacity` · [L155](https://github.com/egoist/grace/blob/master/std/prelude.grace#L155)

```grace
pub fn with_capacity(cap: i64) -> StringBuilder
```

Creates a `StringBuilder` pre-allocated with `cap` bytes.

### `StringBuilder.capacity` · [L157](https://github.com/egoist/grace/blob/master/std/prelude.grace#L157)

```grace
pub fn capacity(self) -> i64
```

Returns the current allocation in bytes, excluding the terminator.

### `StringBuilder.reserve` · [L159](https://github.com/egoist/grace/blob/master/std/prelude.grace#L159)

```grace
pub fn reserve(mut self, additional: i64)
```

Ensures room for `additional` more bytes without changing the string.

### `StringBuilder.push_bytes_slice` · [L161](https://github.com/egoist/grace/blob/master/std/prelude.grace#L161)

```grace
pub fn push_bytes_slice(mut self, src: Bytes, off: i64, len: i64)
```

Appends a UTF-8 byte range directly, clamped to the available input.

### `StringBuilder.push_str` · [L163](https://github.com/egoist/grace/blob/master/std/prelude.grace#L163)

```grace
pub fn push_str(mut self, s: str)
```

Appends string `s`.

### `StringBuilder.push_slice` · [L165](https://github.com/egoist/grace/blob/master/std/prelude.grace#L165)

```grace
pub fn push_slice(mut self, s: str, start: i64, end: i64)
```

Appends byte slice `s[start..end]`.

### `StringBuilder.push_byte` · [L167](https://github.com/egoist/grace/blob/master/std/prelude.grace#L167)

```grace
pub fn push_byte(mut self, b: i64)
```

Appends a single byte `b`.

### `StringBuilder.push_i64` · [L169](https://github.com/egoist/grace/blob/master/std/prelude.grace#L169)

```grace
pub fn push_i64(mut self, v: i64)
```

Appends decimal representation of `v`.

### `StringBuilder.push_u64` · [L171](https://github.com/egoist/grace/blob/master/std/prelude.grace#L171)

```grace
pub fn push_u64(mut self, v: u64)
```

Appends unsigned 64-bit decimal representation of `v`.

### `StringBuilder.push_f64` · [L173](https://github.com/egoist/grace/blob/master/std/prelude.grace#L173)

```grace
pub fn push_f64(mut self, v: f64)
```

Appends formatted `f64` representation of `v`.

### `StringBuilder.len` · [L175](https://github.com/egoist/grace/blob/master/std/prelude.grace#L175)

```grace
pub fn len(self) -> i64
```

Returns current byte length.

### `StringBuilder.clear` · [L177](https://github.com/egoist/grace/blob/master/std/prelude.grace#L177)

```grace
pub fn clear(mut self)
```

Resets builder length to 0 while retaining allocated buffer.

### `StringBuilder.finish` · [L179](https://github.com/egoist/grace/blob/master/std/prelude.grace#L179)

```grace
pub fn finish(self) -> str
```

Returns the built string as an owned `str`.

### `StringBuilder.clone` · [L181](https://github.com/egoist/grace/blob/master/std/prelude.grace#L181)

```grace
pub fn clone(self) -> StringBuilder
```

Returns an independent builder with the same text in it.

### `Arena.new` · [L189](https://github.com/egoist/grace/blob/master/std/prelude.grace#L189)

```grace
pub fn new() -> Arena
```

Creates a new slab-backed bump arena.

### `Arena.with_capacity` · [L191](https://github.com/egoist/grace/blob/master/std/prelude.grace#L191)

```grace
pub fn with_capacity(cap: i64) -> Arena
```

Creates a new bump arena sized for `cap` bytes.

### `Option.clone` · [L202](https://github.com/egoist/grace/blob/master/std/prelude.grace#L202)

```grace
pub fn clone(self) -> Option[T]
```

Returns an independent copy. The value is copied with its own `clone`.

### `Option.is_some` · [L208](https://github.com/egoist/grace/blob/master/std/prelude.grace#L208)

```grace
pub fn is_some(self) -> bool
```

### `Option.is_none` · [L214](https://github.com/egoist/grace/blob/master/std/prelude.grace#L214)

```grace
pub fn is_none(self) -> bool
```

### `Option.unwrap` · [L220](https://github.com/egoist/grace/blob/master/std/prelude.grace#L220)

```grace
pub fn unwrap(take self) -> T
```

### `Option.unwrap_or` · [L229](https://github.com/egoist/grace/blob/master/std/prelude.grace#L229)

```grace
pub fn unwrap_or(take self, take default: T) -> T
```

### `Result.clone` · [L245](https://github.com/egoist/grace/blob/master/std/prelude.grace#L245)

```grace
pub fn clone(self) -> Result[T, E]
```

Returns an independent copy. The value or error is copied with its own `clone`.

### `Result.is_ok` · [L251](https://github.com/egoist/grace/blob/master/std/prelude.grace#L251)

```grace
pub fn is_ok(self) -> bool
```

### `Result.is_err` · [L257](https://github.com/egoist/grace/blob/master/std/prelude.grace#L257)

```grace
pub fn is_err(self) -> bool
```

### `Result.unwrap` · [L263](https://github.com/egoist/grace/blob/master/std/prelude.grace#L263)

```grace
pub fn unwrap(take self) -> T
```

### `Result.unwrap_or` · [L272](https://github.com/egoist/grace/blob/master/std/prelude.grace#L272)

```grace
pub fn unwrap_or(take self, take default: T) -> T
```

