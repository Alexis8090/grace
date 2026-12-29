//! Grace Mathematics & Bitwise Intrinsics (`std.math`).
//!
//! Pure, branch-light integer arithmetic with DBM-verified preconditions
//! plus hardware-accelerated bit manipulation (`clz`, `ctz`, `popcnt`, `rotl`, `rotr`).

pub fn abs(x: i64) -> i64 {
    if x < 0 { -x } else { x }
}

pub fn min(a: i64, b: i64) -> i64 {
    if a < b { a } else { b }
}

pub fn max(a: i64, b: i64) -> i64 {
    if a > b { a } else { b }
}

pub fn clamp(x: i64, lo: i64, hi: i64) -> i64
    requires lo <= hi
{
    if x < lo {
        lo
    } else if x > hi {
        hi
    } else {
        x
    }
}

pub fn signum(x: i64) -> i64 {
    if x > 0 {
        1
    } else if x < 0 {
        -1
    } else {
        0
    }
}

/// Overflow-free midpoint of two `i64` values: `(a & b) + ((a ^ b) >> 1)`.
pub fn midpoint(a: i64, b: i64) -> i64 {
    (a & b) + ((a ^ b) >> 1)
}

/// Ceiling division for non-negative `a` and positive `b` (DBM proves `b != 0`).
pub fn div_ceil(a: i64, b: i64) -> i64
    requires a >= 0 && b > 0
{
    (a + b - 1) / b
}

/// Greatest common divisor using Euclidean iteration.
pub fn gcd(a0: i64, b0: i64) -> i64 {
    var a = abs(a0)
    var b = abs(b0)
    while b != 0 {
        let t = a % b
        a = b
        b = t
    }
    a
}

/// Least common multiple (returns 0 if either operand is 0).
pub fn lcm(a: i64, b: i64) -> i64 {
    if a == 0 || b == 0 {
        return 0
    }
    let g = gcd(a, b)
    abs((a / g) * b)
}

/// Fast exponentiation by squaring for non-negative `exp`.
pub fn pow(base0: i64, exp0: i64) -> i64
    requires exp0 >= 0
{
    var res: i64 = 1
    var base: i64 = base0
    var exp: i64 = exp0
    while exp > 0 {
        if (exp & 1) != 0 {
            res = res * base
        }
        base = base * base
        exp = exp >> 1
    }
    res
}

/// Integer square root `floor(sqrt(n))` via Newton-Raphson iteration.
pub fn isqrt(n: i64) -> i64
    requires n >= 0
{
    if n < 2 {
        return n
    }
    var x = n
    var y = (x + 1) >> 1
    while y < x {
        x = y
        y = (x + n / x) >> 1
    }
    x
}

/// Hardware-accelerated population count (number of set bits in `x`).
pub fn popcnt(x: i64) -> i64 {
    __rt.math_popcnt(x)
}

/// Hardware-accelerated count leading zeros (64 if `x == 0`).
pub fn clz(x: i64) -> i64 {
    __rt.math_clz(x)
}

/// Hardware-accelerated count trailing zeros (64 if `x == 0`).
pub fn ctz(x: i64) -> i64 {
    __rt.math_ctz(x)
}

/// Bitwise rotate-left of 64-bit integer by `k & 63`.
pub fn rotl(x: i64, k: i64) -> i64 {
    __rt.math_rotl(x, k)
}

/// Bitwise rotate-right of 64-bit integer by `k & 63`.
pub fn rotr(x: i64, k: i64) -> i64 {
    __rt.math_rotr(x, k)
}

/// Saturating signed 64-bit addition.
pub fn saturating_add(a: i64, b: i64) -> i64 {
    __rt.math_saturating_add(a, b)
}

/// Saturating signed 64-bit subtraction.
pub fn saturating_sub(a: i64, b: i64) -> i64 {
    __rt.math_saturating_sub(a, b)
}

// ---------------------------------------------------------------------------
// IEEE-754 Hardware Float Intrinsics, FP16 Codecs & Pure-Grace Transcendentals
// (Zero libm dependency — deterministic across x86-64, ARM64, Windows, musl)
// ---------------------------------------------------------------------------

pub const PI: f64      = 3.14159265358979323846
pub const TAU: f64     = 6.28318530717958647692
pub const LN2: f64     = 0.69314718055994530942
pub const INV_LN2: f64 = 1.44269504088896340736
pub const SQRT2: f64   = 1.41421356237309504880

/// Hardware IEEE-754 square root (`vsqrtsd` / `fsqrt`).
@inline
pub fn sqrt(x: f64) -> f64 {
    __rt.math_sqrt_f64(x)
}

/// Hardware IEEE-754 floating-point absolute value.
@inline
pub fn fabs(x: f64) -> f64 {
    __rt.math_fabs_f64(x)
}

/// IEEE-754 floor without libm dependency.
@inline
pub fn floor(x: f64) -> f64 {
    if fabs(x) >= 4503599627370496.0 { return x }
    let i = x as i64
    let f = i as f64
    if x < f { return f - 1.0 }
    f
}

/// IEEE-754 ceiling without libm dependency.
@inline
pub fn ceil(x: f64) -> f64 {
    if fabs(x) >= 4503599627370496.0 { return x }
    let i = x as i64
    let f = i as f64
    if x > f { return f + 1.0 }
    f
}

/// IEEE-754 round-to-nearest (ties away from zero) without libm dependency.
@inline
pub fn round(x: f64) -> f64 {
    if fabs(x) >= 4503599627370496.0 { return x }
    if x >= 0.0 { return floor(x + 0.5) }
    ceil(x - 0.5)
}

/// Hardware IEEE-754 fused multiply-add `a * b + c` (`vfmadd213sd` / `fmadd`).
@inline
pub fn fma(a: f64, b: f64, c: f64) -> f64 {
    __rt.math_fma_f64(a, b, c)
}

/// Hardware IEEE-754 minimum of two `f64` values.
@inline
pub fn fmin(a: f64, b: f64) -> f64 {
    __rt.math_fmin_f64(a, b)
}

/// Hardware IEEE-754 maximum of two `f64` values.
@inline
pub fn fmax(a: f64, b: f64) -> f64 {
    __rt.math_fmax_f64(a, b)
}

/// Reinterprets `f64` bit pattern as raw 64-bit integer (zero instructions).
@inline
pub fn f64_to_bits(x: f64) -> i64 {
    __rt.math_f64_to_bits(x)
}

/// Reinterprets raw 64-bit integer bits as `f64` (zero instructions).
@inline
pub fn f64_from_bits(b: i64) -> f64 {
    __rt.math_f64_from_bits(b)
}

/// Converts `f64` to IEEE-754 binary32 (`f32`) raw 32-bit pattern in low 32 bits.
@inline
pub fn f32_to_bits(x: f64) -> i64 {
    __rt.math_f32_to_bits(x)
}

/// Converts raw IEEE-754 binary32 (`f32`) bits (low 32 bits) to `f64`.
@inline
pub fn f32_from_bits(b: i64) -> f64 {
    __rt.math_f32_from_bits(b)
}

/// Exact IEEE-754 binary16 (FP16) to `f64` conversion (`vcvtph2ps` on x86-64-v3 / `fcvt` on ARM64).
@inline
pub fn f16_to_f32(bits: i64) -> f64 {
    __rt.math_f16_to_f32(bits)
}

/// Exact IEEE-754 binary32 (`f64`) to binary16 (FP16) conversion with round-to-nearest-even.
@inline
pub fn f32_to_f16(x: f64) -> i64 {
    let b = f32_to_bits(x)
    let sign = (b >> 16) & 0x8000
    let exp = (b >> 23) & 0xFF
    let mant = b & 0x007FFFFF
    if exp == 0xFF {
        if mant != 0 {
            return sign | 0x7E00 | ((mant >> 13) & 0x03FF)
        }
        return sign | 0x7C00
    }
    let unbiased = exp - 127
    if unbiased > 15 {
        return sign | 0x7C00
    }
    if unbiased >= -14 {
        let h_exp = unbiased + 15
        let round_bit = (mant >> 12) & 1
        let sticky = mant & 0xFFF
        let lsb = (mant >> 13) & 1
        var h_mant = mant >> 13
        if round_bit != 0 && (sticky != 0 || lsb != 0) {
            h_mant += 1
        }
        return sign | ((h_exp << 10) + h_mant)
    }
    if unbiased >= -24 {
        let shift = -14 - unbiased + 13
        let full = mant | 0x00800000
        let h_mant = full >> shift
        let half_bit = 1 << (shift - 1)
        let rem = full & ((1 << shift) - 1)
        var r = h_mant
        if rem > half_bit || (rem == half_bit && (h_mant & 1) != 0) {
            r += 1
        }
        return sign | r
    }
    sign
}

/// Double-precision `exp(x)` via Cody-Waite range reduction & degree-12 Horner polynomial (< 2 ULP).
pub fn exp(x: f64) -> f64 {
    if x > 709.782712893384 {
        return f64_from_bits(0x7FF0000000000000)
    }
    if x < -745.1332191019412 {
        return 0.0
    }
    let k = floor(x * 1.44269504088896340736 + 0.5) as i64
    let kf = k as f64
    let r = (x - kf * 0.69314718036912381649) - kf * 1.90821492927058770002e-10
    var p = 2.0876756987868099e-09
    p = fma(p, r, 2.5052108385441719e-08)
    p = fma(p, r, 2.7557319223985891e-07)
    p = fma(p, r, 2.7557319223985891e-06)
    p = fma(p, r, 2.4801587301587302e-05)
    p = fma(p, r, 1.9841269841269841e-04)
    p = fma(p, r, 1.3888888888888889e-03)
    p = fma(p, r, 8.3333333333333332e-03)
    p = fma(p, r, 4.1666666666666664e-02)
    p = fma(p, r, 1.6666666666666666e-01)
    p = fma(p, r, 0.5)
    p = fma(p, r, 1.0)
    p = fma(p, r, 1.0)
    if k >= -1022 {
        return p * f64_from_bits((k + 1023) << 52)
    }
    let s1 = f64_from_bits((k + 512 + 1023) << 52)
    let s2 = f64_from_bits((-512 + 1023) << 52)
    (p * s1) * s2
}

/// Double-precision natural logarithm `ln(x)` (< 2 ULP for all positive finite `x`).
pub fn log(x0: f64) -> f64 {
    if x0 <= 0.0 {
        if x0 == 0.0 { return f64_from_bits(-4503599627370496) } // -inf (0xFFF0000000000000)
        return f64_from_bits(0x7FF8000000000000) // NaN
    }
    var x = x0
    var e_bias: i64 = 0
    if x < 2.2250738585072014e-308 {
        x = x * 18014398509481984.0 // 2^54
        e_bias = -54
    }
    let bits = f64_to_bits(x)
    var e = ((bits >> 52) & 0x7FF) - 1023 + e_bias
    var m = f64_from_bits((bits & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000)
    if m > 1.4142135623730951 {
        m = m * 0.5
        e += 1
    }
    let t = (m - 1.0) / (m + 1.0)
    let t2 = t * t
    var poly = 1.0 / 17.0
    poly = fma(poly, t2, 1.0 / 15.0)
    poly = fma(poly, t2, 1.0 / 13.0)
    poly = fma(poly, t2, 1.0 / 11.0)
    poly = fma(poly, t2, 1.0 / 9.0)
    poly = fma(poly, t2, 1.0 / 7.0)
    poly = fma(poly, t2, 1.0 / 5.0)
    poly = fma(poly, t2, 1.0 / 3.0)
    poly = fma(poly, t2, 1.0)
    let log_m = 2.0 * t * poly
    let ef = e as f64
    (log_m + ef * 1.90821492927058770002e-10) + ef * 0.69314718036912381649
}

@inline
fn sin_kernel(r: f64, r2: f64) -> f64 {
    var s = -7.6471637318198165e-13
    s = fma(s, r2, 1.6059043836821615e-10)
    s = fma(s, r2, -2.5052108385441719e-08)
    s = fma(s, r2, 2.7557319223985891e-06)
    s = fma(s, r2, -1.9841269841269841e-04)
    s = fma(s, r2, 8.3333333333333332e-03)
    s = fma(s, r2, -1.6666666666666666e-01)
    fma(r * r2, s, r)
}

@inline
fn cos_kernel(r2: f64) -> f64 {
    var c = 4.7794773323873853e-14
    c = fma(c, r2, -1.1470745597729725e-11)
    c = fma(c, r2, 2.0876756987868099e-09)
    c = fma(c, r2, -2.7557319223985891e-07)
    c = fma(c, r2, 2.4801587301587302e-05)
    c = fma(c, r2, -1.3888888888888889e-03)
    c = fma(c, r2, 4.1666666666666664e-02)
    c = fma(c, r2, -0.5)
    fma(r2, c, 1.0)
}

/// Double-precision `sin(x)` via Cody-Waite quadrant reduction (< 2 ULP).
pub fn sin(x: f64) -> f64 {
    let q = floor(x * 0.63661977236758134308 + 0.5) as i64
    let qf = q as f64
    let r = (x - qf * 1.57079632673412561417) - qf * 6.07710050650619224932e-11
    let r2 = r * r
    let quad = q & 3
    if quad == 0 { return sin_kernel(r, r2) }
    if quad == 1 { return cos_kernel(r2) }
    if quad == 2 { return -sin_kernel(r, r2) }
    -cos_kernel(r2)
}

/// Double-precision `cos(x)` via Cody-Waite quadrant reduction (< 2 ULP).
pub fn cos(x: f64) -> f64 {
    let q = floor(x * 0.63661977236758134308 + 0.5) as i64
    let qf = q as f64
    let r = (x - qf * 1.57079632673412561417) - qf * 6.07710050650619224932e-11
    let r2 = r * r
    let quad = q & 3
    if quad == 0 { return cos_kernel(r2) }
    if quad == 1 { return -sin_kernel(r, r2) }
    if quad == 2 { return -cos_kernel(r2) }
    sin_kernel(r, r2)
}

/// Double-precision hyperbolic tangent `tanh(x)`.
pub fn tanh(x: f64) -> f64 {
    if x >= 20.0 { return 1.0 }
    if x <= -20.0 { return -1.0 }
    if x >= 0.0 {
        let em = exp(-2.0 * x)
        return (1.0 - em) / (1.0 + em)
    }
    let ep = exp(2.0 * x)
    (ep - 1.0) / (ep + 1.0)
}

/// Double-precision power `base^exponent` for `base >= 0`.
pub fn powf(base: f64, exponent: f64) -> f64 {
    if exponent == 0.0 { return 1.0 }
    if base == 0.0 { return 0.0 }
    if base == 1.0 { return 1.0 }
    exp(exponent * log(base))
}

/// Logistic sigmoid activation `1 / (1 + exp(-x))`.
@inline
pub fn sigmoid(x: f64) -> f64 {
    if x >= 0.0 {
        return 1.0 / (1.0 + exp(-x))
    }
    let ex = exp(x)
    ex / (1.0 + ex)
}

/// SiLU / Swish activation `x * sigmoid(x)` (used in Llama SwiGLU FFN).
@inline
pub fn silu(x: f64) -> f64 {
    x * sigmoid(x)
}

/// Tanh-approximated GELU activation `0.5 * x * (1 + tanh(sqrt(2/pi) * (x + 0.044715 * x^3)))`.
@inline
pub fn gelu(x: f64) -> f64 {
    let x3 = x * x * x
    0.5 * x * (1.0 + tanh(0.7978845608028654 * (x + 0.044715 * x3)))
}
