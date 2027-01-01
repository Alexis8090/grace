# `std.bigint`

```grace
use std.bigint
```

Grace Arbitrary-Precision Signed Integers (`std.bigint`).

Arbitrary-precision arithmetic implemented in Grace.
- Base `2^30` (`1_073_741_824`) little-endian limb representation: every limb product
  `(2^30 - 1)^2 < 2^60` fits comfortably inside signed `i64` with zero overflow.
- Schoolbook multiplication for `< 32` limbs and zero-copy slice **Karatsuba**
  recursion for `>= 32` limbs.
- Normalized base-`2^30` **Knuth Algorithm D** long division (`O(N * M)`) with
  O(N) fast path for single-limb divisors.
- Fast chunked base-`10^9` decimal parsing and formatting, O(N) hex/binary/bytes codecs.
- Binary exponentiation (`pow`), modular exponentiation (`mod_pow`), Euclidean `gcd`/`lcm`,
  and two's-complement bitwise operations (`shl`, `shr`, `bit_and`, `bit_or`, `bit_xor`).

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/bigint.grace)

## Types & Structs

### `BigInt` · [L30](https://github.com/egoist/grace/blob/master/std/bigint.grace#L30)

```grace
pub struct BigInt {
    pub neg: bool,
    pub limbs: Vec[i64],
}
```

Arbitrary-precision signed integer stored in canonical base-`2^30` sign-magnitude form.

Invariants:
- `limbs` are stored least-significant limb first, each in `0 .. 2^30 - 1`.
- No trailing zero limbs (`limbs.len() == 0` or `limbs[limbs.len() - 1] > 0`).
- Zero is always represented as `neg == false` and `limbs.len() == 0`.

### `DivRem` · [L36](https://github.com/egoist/grace/blob/master/std/bigint.grace#L36)

```grace
pub struct DivRem {
    pub quot: BigInt,
    pub rem: BigInt,
}
```

Quotient and remainder pair returned by `BigInt.div_rem`.

## Functions

### `zero` · [L1389](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1389)

```grace
pub fn zero() -> BigInt
```

Returns `BigInt.zero()`.

### `one` · [L1392](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1392)

```grace
pub fn one() -> BigInt
```

Returns `BigInt.one()`.

### `from_i64` · [L1395](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1395)

```grace
pub fn from_i64(v: i64) -> BigInt
```

Constructs a `BigInt` from `i64`.

### `from_str` · [L1398](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1398)

```grace
pub fn from_str(s: str) -> BigInt
```

Parses a `BigInt` from decimal, `0x` hex, `0b` binary, or `0o` octal string.

### `from_be_bytes` · [L1401](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1401)

```grace
pub fn from_be_bytes(b: Bytes) -> BigInt
```

Constructs an unsigned `BigInt` from big-endian bytes.

### `gcd` · [L1404](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1404)

```grace
pub fn gcd(a: BigInt, b: BigInt) -> BigInt
```

Computes `gcd(|a|, |b|)`.

### `add` · [L1407](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1407)

```grace
pub fn add(a: BigInt, b: BigInt) -> BigInt
```

Returns `a + b` (module-level helper usable on immutable `let` bindings).

### `sub` · [L1412](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1412)

```grace
pub fn sub(a: BigInt, b: BigInt) -> BigInt
```

Returns `a - b`.

### `mul` · [L1415](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1415)

```grace
pub fn mul(a: BigInt, b: BigInt) -> BigInt
```

Returns `a * b`.

## Methods

### `BigInt.zero` · [L717](https://github.com/egoist/grace/blob/master/std/bigint.grace#L717)

```grace
pub fn zero() -> BigInt
```

Returns `0`.

### `BigInt.one` · [L722](https://github.com/egoist/grace/blob/master/std/bigint.grace#L722)

```grace
pub fn one() -> BigInt
```

Returns `1`.

### `BigInt.from_i64` · [L730](https://github.com/egoist/grace/blob/master/std/bigint.grace#L730)

```grace
pub fn from_i64(v: i64) -> BigInt
```

Constructs a `BigInt` from a signed 64-bit integer (handles full `i64` range including `i64::MIN`).

### `BigInt.from_str` · [L757](https://github.com/egoist/grace/blob/master/std/bigint.grace#L757)

```grace
pub fn from_str(s: str) -> BigInt
```

Parses a `BigInt` from decimal, `0x`/`0X` hex, `0b`/`0B` binary, or `0o`/`0O` octal string.
Accepts surrounding whitespace, an optional sign, and single `_` separators between digits.
Empty or malformed input returns zero.

### `BigInt.from_be_bytes` · [L879](https://github.com/egoist/grace/blob/master/std/bigint.grace#L879)

```grace
pub fn from_be_bytes(b: Bytes) -> BigInt
```

Constructs a non-negative `BigInt` from unsigned big-endian bytes in O(N) time.

### `BigInt.clone` · [L914](https://github.com/egoist/grace/blob/master/std/bigint.grace#L914)

```grace
pub fn clone(self) -> BigInt
```

Returns a deep copy of this `BigInt`.

### `BigInt.is_zero` · [L928](https://github.com/egoist/grace/blob/master/std/bigint.grace#L928)

```grace
pub fn is_zero(self) -> bool
```

Returns `true` if `self == 0`.

### `BigInt.is_neg` · [L933](https://github.com/egoist/grace/blob/master/std/bigint.grace#L933)

```grace
pub fn is_neg(self) -> bool
```

Returns `true` if `self < 0`.

### `BigInt.is_pos` · [L938](https://github.com/egoist/grace/blob/master/std/bigint.grace#L938)

```grace
pub fn is_pos(self) -> bool
```

Returns `true` if `self > 0`.

### `BigInt.is_even` · [L943](https://github.com/egoist/grace/blob/master/std/bigint.grace#L943)

```grace
pub fn is_even(self) -> bool
```

Returns `true` if `self` is even (`0` is even).

### `BigInt.is_odd` · [L948](https://github.com/egoist/grace/blob/master/std/bigint.grace#L948)

```grace
pub fn is_odd(self) -> bool
```

Returns `true` if `self` is odd.

### `BigInt.signum` · [L953](https://github.com/egoist/grace/blob/master/std/bigint.grace#L953)

```grace
pub fn signum(self) -> i64
```

Returns `-1` if negative, `0` if zero, or `1` if positive.

### `BigInt.bit_len` · [L959](https://github.com/egoist/grace/blob/master/std/bigint.grace#L959)

```grace
pub fn bit_len(self) -> i64
```

Returns the number of significant bits in `|self|` (`0` for `0`).

### `BigInt.to_i64` · [L967](https://github.com/egoist/grace/blob/master/std/bigint.grace#L967)

```grace
pub fn to_i64(self) -> i64
```

Converts to signed `i64` (exact for all `i64` values; saturates outside `[i64::MIN, i64::MAX]`).

### `BigInt.to_str` · [L981](https://github.com/egoist/grace/blob/master/std/bigint.grace#L981)

```grace
pub fn to_str(self) -> str
```

Formats `self` as a base-10 decimal string using fast chunked base-`10^9` conversion.

### `BigInt.to_hex` · [L1018](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1018)

```grace
pub fn to_hex(self) -> str
```

Formats `self` as a lowercase hexadecimal string without `"0x"` prefix (leading `"-"` if negative).

### `BigInt.to_be_bytes` · [L1052](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1052)

```grace
pub fn to_be_bytes(self) -> Bytes
```

Serializes the magnitude `|self|` as minimal unsigned big-endian bytes (`[0]` for zero).

### `BigInt.abs` · [L1083](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1083)

```grace
pub fn abs(self) -> BigInt
```

Returns `|self|`.

### `BigInt.negate` · [L1090](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1090)

```grace
pub fn negate(self) -> BigInt
```

Returns `-self`.

### `BigInt.cmp` · [L1097](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1097)

```grace
pub fn cmp(self, other: BigInt) -> i64
```

Three-way comparison: returns `-1` (`self < other`), `0` (`self == other`), or `1` (`self > other`).

### `BigInt.eq` · [L1109](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1109)

```grace
pub fn eq(self, other: BigInt) -> bool
```

Returns `true` if `self == other`.

### `BigInt.ne` · [L1112](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1112)

```grace
pub fn ne(self, other: BigInt) -> bool
```

Returns `true` if `self != other`.

### `BigInt.lt` · [L1115](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1115)

```grace
pub fn lt(self, other: BigInt) -> bool
```

Returns `true` if `self < other`.

### `BigInt.le` · [L1118](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1118)

```grace
pub fn le(self, other: BigInt) -> bool
```

Returns `true` if `self <= other`.

### `BigInt.gt` · [L1121](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1121)

```grace
pub fn gt(self, other: BigInt) -> bool
```

Returns `true` if `self > other`.

### `BigInt.ge` · [L1124](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1124)

```grace
pub fn ge(self, other: BigInt) -> bool
```

Returns `true` if `self >= other`.

### `BigInt.add` · [L1128](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1128)

```grace
pub fn add(self, other: BigInt) -> BigInt
```

Returns `self + other`. For an immutable binding, use `bigint.add(a, b)`
with compilers that classify all methods named `add` as mutating.

### `BigInt.sub` · [L1133](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1133)

```grace
pub fn sub(self, other: BigInt) -> BigInt
```

Returns `self - other`.

### `BigInt.mul` · [L1138](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1138)

```grace
pub fn mul(self, other: BigInt) -> BigInt
```

Returns `self * other` (uses schoolbook for `< 32` limbs and Karatsuba for `>= 32` limbs).

### `BigInt.div_rem` · [L1154](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1154)

```grace
pub fn div_rem(self, other: BigInt) -> DivRem
```

Truncated division returning both quotient and remainder (`self == quot * other + rem`, `|rem| < |other|`).
Traps if `other == 0`.

### `BigInt.div` · [L1173](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1173)

```grace
pub fn div(self, other: BigInt) -> BigInt
```

Returns truncated quotient `self / other` (rounded toward zero). Traps if `other == 0`.

### `BigInt.rem` · [L1179](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1179)

```grace
pub fn rem(self, other: BigInt) -> BigInt
```

Returns truncated remainder `self % other` (same sign as `self`). Traps if `other == 0`.

### `BigInt.pow` · [L1185](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1185)

```grace
pub fn pow(self, exp: i64) -> BigInt
```

Returns `self ^ exp` using binary exponentiation (`exp < 0` returns `0`; `0^0 == 1`).

### `BigInt.mod_pow` · [L1206](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1206)

```grace
pub fn mod_pow(self, exp: BigInt, modulus: BigInt) -> BigInt
```

Computes modular exponentiation `(self ^ exp) mod modulus` in `[0, modulus - 1]`.
Requires `modulus > 0` and `exp >= 0`.

### `BigInt.gcd` · [L1236](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1236)

```grace
pub fn gcd(self, other: BigInt) -> BigInt
```

Returns the non-negative greatest common divisor `gcd(|self|, |other|)`.

### `BigInt.lcm` · [L1248](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1248)

```grace
pub fn lcm(self, other: BigInt) -> BigInt
```

Returns the non-negative least common multiple `lcm(|self|, |other|)` (`0` if either is `0`).

### `BigInt.bit_at` · [L1257](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1257)

```grace
pub fn bit_at(self, idx: i64) -> i64
```

Returns bit `idx` (`0` or `1`) of `|self|` (`0` if `idx < 0` or `idx >= bit_len()`).

### `BigInt.shl` · [L1266](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1266)

```grace
pub fn shl(self, shift_bits: i64) -> BigInt
```

Shifts `self` left by `shift_bits` bits (`self * 2^shift_bits`).

### `BigInt.shr` · [L1305](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1305)

```grace
pub fn shr(self, shift_bits: i64) -> BigInt
```

Arithmetic shift right by `shift_bits` bits (`floor(self / 2^shift_bits)`).

### `BigInt.bit_and` · [L1369](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1369)

```grace
pub fn bit_and(self, other: BigInt) -> BigInt
```

Bitwise AND (`self & other`) with two's-complement semantics for negative integers.

### `BigInt.bit_or` · [L1374](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1374)

```grace
pub fn bit_or(self, other: BigInt) -> BigInt
```

Bitwise OR (`self | other`) with two's-complement semantics for negative integers.

### `BigInt.bit_xor` · [L1379](https://github.com/egoist/grace/blob/master/std/bigint.grace#L1379)

```grace
pub fn bit_xor(self, other: BigInt) -> BigInt
```

Bitwise XOR (`self ^ other`) with two's-complement semantics for negative integers.

