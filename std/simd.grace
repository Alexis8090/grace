//! Grace Portable Hardware SIMD Vectors (`std.simd`).
//!
//! First-class SSA LLVM vector types lowering directly to native hardware SIMD:
//! - **x86-64 (`-march=x86-64-v3`)**: AVX2 256-bit YMM (`vmovdqu`, `vpcmpeqb`, `vpmovmskb`, `tzcnt`)
//! - **ARM64 / Apple Silicon**: NEON 128-bit Q (`ldp`/`ld1`, `cmeq`, `umaxv`, `rbit`+`clz`)
//!
//! All `.load` and `.store` methods are memory-safe by default and automatically
//! bounds-check-elided by Grace's DBM verifier inside loops like `while i + 32 <= n`.

/// 16-lane unsigned 8-bit vector (128-bit SSE2 / NEON).
pub struct u8x16
/// 32-lane unsigned 8-bit vector (256-bit AVX2 / 2x NEON).
pub struct u8x32
/// 4-lane signed 32-bit integer vector (128-bit).
pub struct i32x4
/// 8-lane signed 32-bit integer vector (256-bit).
pub struct i32x8
/// 16-lane signed 32-bit integer vector (512-bit AVX-512 / 2x AVX2 / 4x NEON).
pub struct i32x16
/// 2-lane signed 64-bit integer vector (128-bit).
pub struct i64x2
/// 4-lane signed 64-bit integer vector (256-bit).
pub struct i64x4
/// 4-lane 32-bit float vector (128-bit).
pub struct f32x4
/// 8-lane 32-bit float vector (256-bit).
pub struct f32x8
/// 16-lane 32-bit float vector (512-bit AVX-512 / 2x AVX2 / 4x NEON).
pub struct f32x16
/// 2-lane 64-bit float vector (128-bit).
pub struct f64x2
/// 4-lane 64-bit float vector (256-bit).
pub struct f64x4

/// 16-lane hardware comparison mask (`<16 x i1>`).
pub struct m8x16
/// 32-lane hardware comparison mask (`<32 x i1>`).
pub struct m8x32
/// 4-lane hardware comparison mask (`<4 x i1>`).
pub struct m32x4
/// 8-lane hardware comparison mask (`<8 x i1>`).
pub struct m32x8
/// 16-lane hardware comparison mask (`<16 x i1>`).
pub struct m32x16
/// 2-lane hardware comparison mask (`<2 x i1>`).
pub struct m64x2
/// 4-lane hardware comparison mask (`<4 x i1>`).
pub struct m64x4

impl u8x16 {
    /// Broadcasts scalar byte `v & 0xFF` to all 16 lanes.
    pub fn splat(v: i64) -> u8x16
    /// Returns an all-zero 16-byte vector.
    pub fn zero() -> u8x16
    /// Loads 16 unaligned bytes from `buf` at byte offset `off` (DBM bounds-elidable).
    pub fn load(buf: Bytes, off: i64) -> u8x16
    /// Loads 16 unaligned bytes from string `s` at byte offset `off`.
    pub fn load_str(s: str, off: i64) -> u8x16
    /// Stores 16 unaligned bytes into `buf` at byte offset `off` (DBM bounds-elidable).
    pub fn store(self, mut buf: Bytes, off: i64)
    /// Lane-wise equality comparison returning a hardware 16-bit mask.
    pub fn eq(self, other: u8x16) -> m8x16
    /// Lane-wise inequality comparison.
    pub fn ne(self, other: u8x16) -> m8x16
    /// Unsigned lane-wise `<` comparison.
    pub fn lt(self, other: u8x16) -> m8x16
    /// Unsigned lane-wise `<=` comparison.
    pub fn le(self, other: u8x16) -> m8x16
    /// Unsigned lane-wise `>` comparison.
    pub fn gt(self, other: u8x16) -> m8x16
    /// Unsigned lane-wise `>=` comparison.
    pub fn ge(self, other: u8x16) -> m8x16
    /// Extracts the MSB of each byte lane into a 16-bit integer mask (`pmovmskb`).
    pub fn movemask(self) -> i64
    /// Lane-wise unsigned minimum.
    pub fn min(self, other: u8x16) -> u8x16
    /// Lane-wise unsigned maximum.
    pub fn max(self, other: u8x16) -> u8x16
    /// Unsigned saturating lane-wise addition.
    pub fn sat_add(self, other: u8x16) -> u8x16
    /// Unsigned saturating lane-wise subtraction.
    pub fn sat_sub(self, other: u8x16) -> u8x16
    /// Sums all 16 lanes without 8-bit overflow (widened to 32-bit).
    pub fn reduce_add(self) -> i64
    /// Returns minimum byte across all 16 lanes.
    pub fn reduce_min(self) -> i64
    /// Returns maximum byte across all 16 lanes.
    pub fn reduce_max(self) -> i64
    /// Extracts byte at lane `idx` (0..15).
    pub fn lane(self, idx: i64) -> i64
    /// Returns a new vector with lane `idx` replaced by `val`.
    pub fn with_lane(self, idx: i64, val: i64) -> u8x16
    /// Signed 16-lane int8×int8 dot product (`sum(sext(self[i]) * sext(other[i]))`).
    pub fn dot_i8(self, other: u8x16) -> i64
    /// Concatenates `self` (low 16 bytes) and `hi` (high 16 bytes) into a `u8x32` (`vinserti128`).
    pub fn concat(self, hi: u8x16) -> u8x32
}

impl u8x32 {
    /// Broadcasts scalar byte `v & 0xFF` to all 32 lanes (`vpbroadcastb`).
    pub fn splat(v: i64) -> u8x32
    /// Returns an all-zero 32-byte vector.
    pub fn zero() -> u8x32
    /// Loads 32 unaligned bytes from `buf` at byte offset `off` (DBM bounds-elidable).
    pub fn load(buf: Bytes, off: i64) -> u8x32
    /// Loads 32 unaligned bytes from string `s` at byte offset `off`.
    pub fn load_str(s: str, off: i64) -> u8x32
    /// Stores 32 unaligned bytes into `buf` at byte offset `off` (DBM bounds-elidable).
    pub fn store(self, mut buf: Bytes, off: i64)
    /// Lane-wise equality comparison (`vpcmpeqb` / `cmeq`).
    pub fn eq(self, other: u8x32) -> m8x32
    /// Lane-wise inequality comparison.
    pub fn ne(self, other: u8x32) -> m8x32
    /// Unsigned lane-wise `<` comparison.
    pub fn lt(self, other: u8x32) -> m8x32
    /// Unsigned lane-wise `<=` comparison.
    pub fn le(self, other: u8x32) -> m8x32
    /// Unsigned lane-wise `>` comparison.
    pub fn gt(self, other: u8x32) -> m8x32
    /// Unsigned lane-wise `>=` comparison.
    pub fn ge(self, other: u8x32) -> m8x32
    /// Extracts the MSB of each byte lane into a 32-bit integer mask (`vpmovmskb`).
    pub fn movemask(self) -> i64
    /// Lane-wise unsigned minimum.
    pub fn min(self, other: u8x32) -> u8x32
    /// Lane-wise unsigned maximum.
    pub fn max(self, other: u8x32) -> u8x32
    /// Unsigned saturating lane-wise addition.
    pub fn sat_add(self, other: u8x32) -> u8x32
    /// Unsigned saturating lane-wise subtraction.
    pub fn sat_sub(self, other: u8x32) -> u8x32
    /// Sums all 32 lanes without 8-bit overflow (widened to 32-bit).
    pub fn reduce_add(self) -> i64
    /// Returns minimum byte across all 32 lanes.
    pub fn reduce_min(self) -> i64
    /// Returns maximum byte across all 32 lanes.
    pub fn reduce_max(self) -> i64
    /// Extracts byte at lane `idx` (0..31).
    pub fn lane(self, idx: i64) -> i64
    /// Returns a new vector with lane `idx` replaced by `val`.
    pub fn with_lane(self, idx: i64, val: i64) -> u8x32
    /// Packs four `i32x8` vectors (truncated to low 8 bits per lane) into 32 contiguous bytes.
    pub fn pack_i32x8(a: i32x8, b: i32x8, c: i32x8, d: i32x8) -> u8x32
    /// Signed sum of all 32 `i8` lanes.
    pub fn sum_i8(self) -> i64
    /// Signed 32-lane int8×int8 dot product (`sum(sext(self[i]) * sext(other[i]))` -> AVX2/AVX-512 `vpmaddwd` / NEON `sdot`).
    pub fn dot_i8(self, other: u8x32) -> i64
    /// Unsigned×signed 32-lane dot product (`sum(zext(self[i]) * sext(other[i]))` -> AVX-512 VNNI `vpdpbusd` / NEON `usdot`).
    pub fn dot_u8_i8(self, other: u8x32) -> i64
    /// Zero-hsum signed 32-lane dot product returning 8 partial `i32` sums (`i32x8`).
    pub fn dot_i8_vec(self, other: u8x32) -> i32x8
    /// Zero-hsum unsigned×signed 32-lane dot product returning 8 partial `i32` sums (`i32x8`).
    pub fn dot_u8_i8_vec(self, other: u8x32) -> i32x8
    /// Zero-hsum signed 32-lane pairwise dot product returning 16 `i32` partial sums (`i32x16` -> single AVX-512 `vpmaddwd zmm`).
    pub fn dot_i8_vec16(self, other: u8x32) -> i32x16
    /// Zero-hsum unsigned×signed 32-lane pairwise dot product returning 16 `i32` partial sums (`i32x16` -> single AVX-512 `vpmaddwd zmm`).
    pub fn dot_u8_i8_vec16(self, other: u8x32) -> i32x16
}

impl m8x32 {
    /// Packs all 32 comparison mask bits into a 32-bit integer (`vpmovmskb`).
    pub fn bitmask(self) -> i64
    /// Returns `true` if any lane is true (`umaxv` on ARM64 NEON, `vpmovmskb+test` on AVX2).
    pub fn any(self) -> bool
    /// Returns `true` if all 32 lanes are true.
    pub fn all(self) -> bool
    /// Returns `true` if no lane is true.
    pub fn none(self) -> bool
    /// Counts how many lanes are true (`popcnt`).
    pub fn count_ones(self) -> i64
    /// Returns index of the first true lane (`ctz`), or `-1` if none.
    pub fn first_set(self) -> i64
    /// Selects lane-wise from `a` where true, else `b`.
    pub fn select(self, a: u8x32, b: u8x32) -> u8x32
}

impl m8x16 {
    /// Packs all 16 comparison mask bits into a 16-bit integer.
    pub fn bitmask(self) -> i64
    /// Returns `true` if any lane is true.
    pub fn any(self) -> bool
    /// Returns `true` if all 16 lanes are true.
    pub fn all(self) -> bool
    /// Returns `true` if no lane is true.
    pub fn none(self) -> bool
    /// Counts how many lanes are true.
    pub fn count_ones(self) -> i64
    /// Returns index of the first true lane, or `-1` if none.
    pub fn first_set(self) -> i64
    /// Selects lane-wise from `a` where true, else `b`.
    pub fn select(self, a: u8x16, b: u8x16) -> u8x16
}

impl i32x4 {
    pub fn splat(v: i64) -> i32x4
    pub fn zero() -> i32x4
    pub fn load(buf: Bytes, off: i64) -> i32x4
    pub fn load_vec(v: Vec[i32], idx: i64) -> i32x4
    /// Loads 4 signed `i8` bytes from `buf` at `off` and sign-extends to `i32x4`.
    pub fn load_i8(buf: Bytes, off: i64) -> i32x4
    /// Loads 4 unsigned `u8` bytes from `buf` at `off` and zero-extends to `i32x4`.
    pub fn load_u8(buf: Bytes, off: i64) -> i32x4
    /// Loads 4 signed `i16` values from `buf` at `off` and sign-extends to `i32x4`.
    pub fn load_i16(buf: Bytes, off: i64) -> i32x4
    /// Loads 4 unsigned `u16` values from `buf` at `off` and zero-extends to `i32x4`.
    pub fn load_u16(buf: Bytes, off: i64) -> i32x4
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec[i32], idx: i64)
    /// Converts 4 signed `i32` lanes to `f32x4` (`cvtdq2ps` / `scvtf`).
    pub fn to_f32x4(self) -> f32x4
    pub fn eq(self, other: i32x4) -> m32x4
    pub fn lt(self, other: i32x4) -> m32x4
    pub fn gt(self, other: i32x4) -> m32x4
    pub fn min(self, other: i32x4) -> i32x4
    pub fn max(self, other: i32x4) -> i32x4
    pub fn reduce_add(self) -> i64
    pub fn reduce_min(self) -> i64
    pub fn reduce_max(self) -> i64
    pub fn lane(self, idx: i64) -> i64
    pub fn with_lane(self, idx: i64, val: i64) -> i32x4
}

impl i32x8 {
    pub fn splat(v: i64) -> i32x8
    pub fn zero() -> i32x8
    pub fn load(buf: Bytes, off: i64) -> i32x8
    pub fn load_vec(v: Vec[i32], idx: i64) -> i32x8
    /// Loads 8 signed `i8` bytes from `buf` at `off` and sign-extends to `i32x8` (`vpmovsxbd` / `sxtl`).
    pub fn load_i8(buf: Bytes, off: i64) -> i32x8
    /// Loads 8 unsigned `u8` bytes from `buf` at `off` and zero-extends to `i32x8` (`vpmovzxbd` / `uxtl`).
    pub fn load_u8(buf: Bytes, off: i64) -> i32x8
    /// Loads 8 signed `i16` values from `buf` at `off` and sign-extends to `i32x8` (`vpmovsxwd`).
    pub fn load_i16(buf: Bytes, off: i64) -> i32x8
    /// Loads 8 unsigned `u16` values from `buf` at `off` and zero-extends to `i32x8` (`vpmovzxwd`).
    pub fn load_u16(buf: Bytes, off: i64) -> i32x8
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec[i32], idx: i64)
    /// Converts 8 signed `i32` lanes to `f32x8` (`vcvtdq2ps` / `scvtf`).
    pub fn to_f32x8(self) -> f32x8
    pub fn eq(self, other: i32x8) -> m32x8
    pub fn lt(self, other: i32x8) -> m32x8
    pub fn gt(self, other: i32x8) -> m32x8
    pub fn min(self, other: i32x8) -> i32x8
    pub fn max(self, other: i32x8) -> i32x8
    pub fn reduce_add(self) -> i64
    pub fn reduce_min(self) -> i64
    pub fn reduce_max(self) -> i64
    pub fn lane(self, idx: i64) -> i64
    pub fn with_lane(self, idx: i64, val: i64) -> i32x8
}

impl i32x16 {
    pub fn splat(v: i64) -> i32x16
    pub fn zero() -> i32x16
    pub fn load(buf: Bytes, off: i64) -> i32x16
    pub fn load_vec(v: Vec[i32], idx: i64) -> i32x16
    pub fn load_i8(buf: Bytes, off: i64) -> i32x16
    pub fn load_u8(buf: Bytes, off: i64) -> i32x16
    pub fn load_i16(buf: Bytes, off: i64) -> i32x16
    pub fn load_u16(buf: Bytes, off: i64) -> i32x16
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec[i32], idx: i64)
    /// Converts 16 signed `i32` lanes to `f32x16` (`vcvtdq2ps zmm` / 2x AVX2).
    pub fn to_f32x16(self) -> f32x16
    /// Reinterprets the raw 32-bit patterns of 16 `i32` lanes as `f32x16` (zero-cost bitcast).
    pub fn as_f32x16(self) -> f32x16
    pub fn eq(self, other: i32x16) -> m32x16
    pub fn lt(self, other: i32x16) -> m32x16
    pub fn gt(self, other: i32x16) -> m32x16
    pub fn min(self, other: i32x16) -> i32x16
    pub fn max(self, other: i32x16) -> i32x16
    pub fn reduce_add(self) -> i64
    pub fn reduce_min(self) -> i64
    pub fn reduce_max(self) -> i64
    pub fn lane(self, idx: i64) -> i64
    pub fn with_lane(self, idx: i64, val: i64) -> i32x16
}

impl f32x4 {
    pub fn splat(v: f64) -> f32x4
    pub fn zero() -> f32x4
    pub fn load(buf: Bytes, off: i64) -> f32x4
    pub fn load_vec(v: Vec[f32], idx: i64) -> f32x4
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec[f32], idx: i64)
    /// Fused multiply-add `self * b + c` (`vfmadd231ps` / `fmla`).
    pub fn fma(self, b: f32x4, c: f32x4) -> f32x4
    /// Lane-wise square root (`sqrtps` / `fsqrt`).
    pub fn sqrt(self) -> f32x4
    /// Lane-wise absolute value.
    pub fn abs(self) -> f32x4
    /// Truncating conversion from `f32x4` to `i32x4`.
    pub fn to_i32x4(self) -> i32x4
    pub fn eq(self, other: f32x4) -> m32x4
    pub fn lt(self, other: f32x4) -> m32x4
    pub fn gt(self, other: f32x4) -> m32x4
    pub fn min(self, other: f32x4) -> f32x4
    pub fn max(self, other: f32x4) -> f32x4
    pub fn reduce_add(self) -> f64
    pub fn reduce_min(self) -> f64
    pub fn reduce_max(self) -> f64
    pub fn lane(self, idx: i64) -> f64
    pub fn with_lane(self, idx: i64, val: f64) -> f32x4
}

impl f32x8 {
    pub fn splat(v: f64) -> f32x8
    pub fn zero() -> f32x8
    pub fn load(buf: Bytes, off: i64) -> f32x8
    pub fn load_vec(v: Vec[f32], idx: i64) -> f32x8
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec[f32], idx: i64)
    /// Fused multiply-add `self * b + c` (`vfmadd231ps ymm` / 2x NEON `fmla`).
    pub fn fma(self, b: f32x8, c: f32x8) -> f32x8
    /// Lane-wise square root (`vsqrtps` / 2x NEON `fsqrt`).
    pub fn sqrt(self) -> f32x8
    /// Lane-wise absolute value.
    pub fn abs(self) -> f32x8
    /// Truncating conversion from `f32x8` to `i32x8` (`vcvttps2dq` / `fcvtzs`).
    pub fn to_i32x8(self) -> i32x8
    pub fn eq(self, other: f32x8) -> m32x8
    pub fn lt(self, other: f32x8) -> m32x8
    pub fn gt(self, other: f32x8) -> m32x8
    pub fn min(self, other: f32x8) -> f32x8
    pub fn max(self, other: f32x8) -> f32x8
    pub fn reduce_add(self) -> f64
    pub fn reduce_min(self) -> f64
    pub fn reduce_max(self) -> f64
    pub fn lane(self, idx: i64) -> f64
    pub fn with_lane(self, idx: i64, val: f64) -> f32x8
    /// Concatenates `self` (low 8 floats) and `hi` (high 8 floats) into a 16-lane `f32x16`.
    pub fn concat(self, hi: f32x8) -> f32x16
}

impl f32x16 {
    pub fn splat(v: f64) -> f32x16
    pub fn zero() -> f32x16
    pub fn load(buf: Bytes, off: i64) -> f32x16
    pub fn load_vec(v: Vec[f32], idx: i64) -> f32x16
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec[f32], idx: i64)
    /// Fused multiply-add `self * b + c` (`vfmadd231ps zmm` / 2x AVX2 / 4x NEON).
    pub fn fma(self, b: f32x16, c: f32x16) -> f32x16
    pub fn sqrt(self) -> f32x16
    pub fn abs(self) -> f32x16
    pub fn to_i32x16(self) -> i32x16
    pub fn eq(self, other: f32x16) -> m32x16
    pub fn lt(self, other: f32x16) -> m32x16
    pub fn gt(self, other: f32x16) -> m32x16
    pub fn min(self, other: f32x16) -> f32x16
    pub fn max(self, other: f32x16) -> f32x16
    pub fn reduce_add(self) -> f64
    pub fn reduce_min(self) -> f64
    pub fn reduce_max(self) -> f64
    pub fn lane(self, idx: i64) -> f64
    pub fn with_lane(self, idx: i64, val: f64) -> f32x16
}

impl m32x4 {
    pub fn bitmask(self) -> i64
    pub fn any(self) -> bool
    pub fn all(self) -> bool
    pub fn none(self) -> bool
    pub fn count_ones(self) -> i64
    pub fn first_set(self) -> i64
    pub fn select(self, a: f32x4, b: f32x4) -> f32x4
}

impl m32x8 {
    pub fn bitmask(self) -> i64
    pub fn any(self) -> bool
    pub fn all(self) -> bool
    pub fn none(self) -> bool
    pub fn count_ones(self) -> i64
    pub fn first_set(self) -> i64
    pub fn select(self, a: f32x8, b: f32x8) -> f32x8
}

impl m32x16 {
    pub fn bitmask(self) -> i64
    pub fn any(self) -> bool
    pub fn all(self) -> bool
    pub fn none(self) -> bool
    pub fn count_ones(self) -> i64
    pub fn first_set(self) -> i64
    pub fn select(self, a: f32x16, b: f32x16) -> f32x16
}

impl i64x4 {
    pub fn splat(v: i64) -> i64x4
    pub fn zero() -> i64x4
    pub fn load(buf: Bytes, off: i64) -> i64x4
    pub fn load_vec(v: Vec, idx: i64) -> i64x4
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec, idx: i64)
    pub fn eq(self, other: i64x4) -> m64x4
    pub fn lt(self, other: i64x4) -> m64x4
    pub fn gt(self, other: i64x4) -> m64x4
    pub fn min(self, other: i64x4) -> i64x4
    pub fn max(self, other: i64x4) -> i64x4
    pub fn reduce_add(self) -> i64
    pub fn reduce_min(self) -> i64
    pub fn reduce_max(self) -> i64
    pub fn lane(self, idx: i64) -> i64
    pub fn with_lane(self, idx: i64, val: i64) -> i64x4
}

impl f64x4 {
    pub fn splat(v: f64) -> f64x4
    pub fn zero() -> f64x4
    pub fn load(buf: Bytes, off: i64) -> f64x4
    pub fn load_vec(v: Vec[f64], idx: i64) -> f64x4
    pub fn store(self, mut buf: Bytes, off: i64)
    pub fn store_vec(self, mut v: Vec[f64], idx: i64)
    pub fn fma(self, b: f64x4, c: f64x4) -> f64x4
    pub fn sqrt(self) -> f64x4
    pub fn abs(self) -> f64x4
    pub fn eq(self, other: f64x4) -> m64x4
    pub fn lt(self, other: f64x4) -> m64x4
    pub fn gt(self, other: f64x4) -> m64x4
    pub fn min(self, other: f64x4) -> f64x4
    pub fn max(self, other: f64x4) -> f64x4
    pub fn reduce_add(self) -> f64
    pub fn reduce_min(self) -> f64
    pub fn reduce_max(self) -> f64
    pub fn lane(self, idx: i64) -> f64
    pub fn with_lane(self, idx: i64, val: f64) -> f64x4
}
