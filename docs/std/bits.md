# `std.bits`

```grace
use std.bits
```

Grace Bitsets & Canonical Bit Codecs (`std.bits`).

- `BitSet`: dense 64-bit word bitset with hardware `popcnt` / `ctz` scanning
  (8x smaller than `Bytes` and 64x smaller than `Vec[i64]`).
- ZigZag & LEB128 varint helpers for compact binary framing.

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/bits.grace)

## Types & Structs

### `BitSet` · [L8](https://github.com/egoist/grace/blob/master/std/bits.grace#L8)

```grace
pub struct BitSet
```

Dense 64-bit word bitset with hardware `popcnt` and `ctz` scanning (RAII-freed at scope exit).

## Functions

### `zigzag_encode` · [L36](https://github.com/egoist/grace/blob/master/std/bits.grace#L36)

```grace
pub fn zigzag_encode(n: i64) -> i64
```

Maps signed 64-bit integer to unsigned ZigZag integer (`0 -> 0, -1 -> 1, 1 -> 2, -2 -> 3`).

### `zigzag_decode` · [L42](https://github.com/egoist/grace/blob/master/std/bits.grace#L42)

```grace
pub fn zigzag_decode(z: i64) -> i64
```

Inverse of `zigzag_encode`.

### `varint_len` · [L48](https://github.com/egoist/grace/blob/master/std/bits.grace#L48)

```grace
pub fn varint_len(v0: i64) -> i64
```

Returns the encoded byte length (1..=10) of an unsigned 64-bit LEB128 varint.

### `bswap64` · [L54](https://github.com/egoist/grace/blob/master/std/bits.grace#L54)

```grace
pub fn bswap64(x: i64) -> i64
```

Byte-swaps a 64-bit word (inline hardware `bswap` / `rev`).

### `bswap32` · [L60](https://github.com/egoist/grace/blob/master/std/bits.grace#L60)

```grace
pub fn bswap32(x: i64) -> i64
```

Byte-swaps the low 32 bits of `x` (inline hardware `bswap` / `rev32`).

### `bswap16` · [L66](https://github.com/egoist/grace/blob/master/std/bits.grace#L66)

```grace
pub fn bswap16(x: i64) -> i64
```

Byte-swaps the low 16 bits of `x`.

### `ctz` · [L72](https://github.com/egoist/grace/blob/master/std/bits.grace#L72)

```grace
pub fn ctz(x: i64) -> i64
```

Counts trailing zero bits in `x` (inline `tzcnt` / `rbit+clz`; returns 64 for 0).

### `clz` · [L78](https://github.com/egoist/grace/blob/master/std/bits.grace#L78)

```grace
pub fn clz(x: i64) -> i64
```

Counts leading zero bits in `x` (inline `lzcnt` / `clz`; returns 64 for 0).

### `popcnt` · [L84](https://github.com/egoist/grace/blob/master/std/bits.grace#L84)

```grace
pub fn popcnt(x: i64) -> i64
```

Counts set bits in `x` (inline hardware `popcnt` / `cnt`).

### `rotl` · [L90](https://github.com/egoist/grace/blob/master/std/bits.grace#L90)

```grace
pub fn rotl(x: i64, n: i64) -> i64
```

Rotates 64-bit `x` left by `n` bits (inline `rol` / `ror`).

### `rotr` · [L96](https://github.com/egoist/grace/blob/master/std/bits.grace#L96)

```grace
pub fn rotr(x: i64, n: i64) -> i64
```

Rotates 64-bit `x` right by `n` bits (inline `ror`).

### `blsr` · [L102](https://github.com/egoist/grace/blob/master/std/bits.grace#L102)

```grace
pub fn blsr(x: i64) -> i64
```

Clears the lowest set bit (`x & (x - 1)` — single `blsr` instruction on BMI1).

### `blsi` · [L108](https://github.com/egoist/grace/blob/master/std/bits.grace#L108)

```grace
pub fn blsi(x: i64) -> i64
```

Isolates the lowest set bit (`x & -x` — single `blsi` instruction on BMI1).

### `lshr` · [L114](https://github.com/egoist/grace/blob/master/std/bits.grace#L114)

```grace
pub fn lshr(x: i64, n: i64) -> i64
```

Unsigned logical right shift of 64-bit `x` by `n` bits (`lshr i64`).

### `add_wrap` · [L120](https://github.com/egoist/grace/blob/master/std/bits.grace#L120)

```grace
pub fn add_wrap(a: i64, b: i64) -> i64
```

Wrapping 64-bit integer addition (never traps even in checked debug mode).

### `sub_wrap` · [L126](https://github.com/egoist/grace/blob/master/std/bits.grace#L126)

```grace
pub fn sub_wrap(a: i64, b: i64) -> i64
```

Wrapping 64-bit integer subtraction (never traps even in checked debug mode).

### `mul_wrap` · [L132](https://github.com/egoist/grace/blob/master/std/bits.grace#L132)

```grace
pub fn mul_wrap(a: i64, b: i64) -> i64
```

Wrapping 64-bit integer multiplication (low 64 bits of `a * b`).

### `mul_u128_hi` · [L138](https://github.com/egoist/grace/blob/master/std/bits.grace#L138)

```grace
pub fn mul_u128_hi(a: i64, b: i64) -> i64
```

High 64 bits of unsigned 64x64->128-bit product `(u64(a) * u64(b)) >> 64` (hardware `mulx`/`umulh`).

### `ult` · [L144](https://github.com/egoist/grace/blob/master/std/bits.grace#L144)

```grace
pub fn ult(a: i64, b: i64) -> bool
```

Unsigned 64-bit less-than comparison (`icmp ult`).

### `ule` · [L150](https://github.com/egoist/grace/blob/master/std/bits.grace#L150)

```grace
pub fn ule(a: i64, b: i64) -> bool
```

Unsigned 64-bit less-than-or-equal comparison (`icmp ule`).

### `ugt` · [L156](https://github.com/egoist/grace/blob/master/std/bits.grace#L156)

```grace
pub fn ugt(a: i64, b: i64) -> bool
```

Unsigned 64-bit greater-than comparison (`icmp ugt`).

### `uge` · [L162](https://github.com/egoist/grace/blob/master/std/bits.grace#L162)

```grace
pub fn uge(a: i64, b: i64) -> bool
```

Unsigned 64-bit greater-than-or-equal comparison (`icmp uge`).

### `udiv` · [L168](https://github.com/egoist/grace/blob/master/std/bits.grace#L168)

```grace
pub fn udiv(a: i64, b: i64) -> i64
```

Unsigned 64-bit division (`udiv i64`).

### `urem` · [L174](https://github.com/egoist/grace/blob/master/std/bits.grace#L174)

```grace
pub fn urem(a: i64, b: i64) -> i64
```

Unsigned 64-bit remainder (`urem i64`).

### `rotl32` · [L180](https://github.com/egoist/grace/blob/master/std/bits.grace#L180)

```grace
pub fn rotl32(x: i64, n: i64) -> i64
```

Rotates the low 32 bits of `x` left by `n` bits.

### `rotr32` · [L186](https://github.com/egoist/grace/blob/master/std/bits.grace#L186)

```grace
pub fn rotr32(x: i64, n: i64) -> i64
```

Rotates the low 32 bits of `x` right by `n` bits.

### `varint_encode` · [L200](https://github.com/egoist/grace/blob/master/std/bits.grace#L200)

```grace
pub fn varint_encode(mut dst: Bytes, v: i64)
```

Appends the unsigned 64-bit LEB128 varint encoding of `v` (1..=10 bytes) to `dst`.

### `varint_decode` · [L211](https://github.com/egoist/grace/blob/master/std/bits.grace#L211)

```grace
pub fn varint_decode(src: Bytes, pos: i64, mut out_len: Vec) -> i64
```

Decodes an unsigned 64-bit LEB128 varint from `src` starting at byte offset `pos`.
Writes the number of bytes consumed (`1..=10`, or `0` on truncated/overflowing input) to `out_len[0]`.

### `svarint_encode` · [L232](https://github.com/egoist/grace/blob/master/std/bits.grace#L232)

```grace
pub fn svarint_encode(mut dst: Bytes, v: i64)
```

Appends the ZigZag-encoded signed 64-bit LEB128 varint of `v` (1..=10 bytes) to `dst`.

### `svarint_decode` · [L238](https://github.com/egoist/grace/blob/master/std/bits.grace#L238)

```grace
pub fn svarint_decode(src: Bytes, pos: i64, mut out_len: Vec) -> i64
```

Decodes a ZigZag-encoded signed 64-bit LEB128 varint from `src` starting at byte offset `pos`.
Writes the number of bytes consumed (`1..=10`, or `0` on truncated/overflowing input) to `out_len[0]`.

### `add_carry` · [L244](https://github.com/egoist/grace/blob/master/std/bits.grace#L244)

```grace
pub fn add_carry(a: i64, b: i64, carry_in: i64, mut out_carry: Vec) -> i64
```

Unsigned 64-bit addition with carry-in (`0` or `1`) for multi-limb arithmetic.
Returns `(a + b + carry_in) mod 2^64` and stores carry-out (`0` or `1`) in `out_carry[0]`.

### `sub_borrow` · [L256](https://github.com/egoist/grace/blob/master/std/bits.grace#L256)

```grace
pub fn sub_borrow(a: i64, b: i64, borrow_in: i64, mut out_borrow: Vec) -> i64
```

Unsigned 64-bit subtraction with borrow-in (`0` or `1`) for multi-limb arithmetic.
Returns `(a - b - borrow_in) mod 2^64` and stores borrow-out (`0` or `1`) in `out_borrow[0]`.

## Methods

### `BitSet.new` · [L12](https://github.com/egoist/grace/blob/master/std/bits.grace#L12)

```grace
pub fn new(nbits: i64) -> BitSet
```

Creates a zero-initialized bitset holding `nbits` bits.

### `BitSet.set` · [L14](https://github.com/egoist/grace/blob/master/std/bits.grace#L14)

```grace
pub fn set(mut self, idx: i64)
```

Sets bit `idx` to 1.

### `BitSet.clear` · [L16](https://github.com/egoist/grace/blob/master/std/bits.grace#L16)

```grace
pub fn clear(mut self, idx: i64)
```

Clears bit `idx` to 0.

### `BitSet.test` · [L18](https://github.com/egoist/grace/blob/master/std/bits.grace#L18)

```grace
pub fn test(self, idx: i64) -> bool
```

Returns `true` if bit `idx` is set.

### `BitSet.toggle` · [L20](https://github.com/egoist/grace/blob/master/std/bits.grace#L20)

```grace
pub fn toggle(mut self, idx: i64)
```

Flips bit `idx`.

### `BitSet.count` · [L22](https://github.com/egoist/grace/blob/master/std/bits.grace#L22)

```grace
pub fn count(self) -> i64
```

Returns total number of set bits (hardware `popcnt`).

### `BitSet.next_set` · [L24](https://github.com/egoist/grace/blob/master/std/bits.grace#L24)

```grace
pub fn next_set(self, from: i64) -> i64
```

Returns the index of the next set bit at or after `from`, or `-1` if none.

### `BitSet.clear_all` · [L26](https://github.com/egoist/grace/blob/master/std/bits.grace#L26)

```grace
pub fn clear_all(mut self)
```

Resets all bits in the set to 0.

### `BitSet.union_with` · [L28](https://github.com/egoist/grace/blob/master/std/bits.grace#L28)

```grace
pub fn union_with(mut self, other: BitSet)
```

Computes bitwise OR `self |= other` in place.

### `BitSet.intersect_with` · [L30](https://github.com/egoist/grace/blob/master/std/bits.grace#L30)

```grace
pub fn intersect_with(mut self, other: BitSet)
```

Computes bitwise AND `self &= other` in place.

### `BitSet.clone` · [L32](https://github.com/egoist/grace/blob/master/std/bits.grace#L32)

```grace
pub fn clone(self) -> BitSet
```

Returns an independent copy.

