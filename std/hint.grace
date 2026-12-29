//! Grace Optimizer & Hardware Execution Hints (`std.hint`).
//!
//! Zero-cost LLVM intrinsics for branch prediction, invariant propagation,
//! software cache prefetching, and benchmark barrier fencing.

/// Marks `cond` as expected to be `true` (`@llvm.expect.i1` + `!prof !1`).
@inline
pub fn likely(cond: bool) -> bool {
    __rt.hint_likely(cond)
}

/// Marks `cond` as expected to be `false` (`@llvm.expect.i1` + `!prof !0`).
@inline
pub fn unlikely(cond: bool) -> bool {
    __rt.hint_unlikely(cond)
}

/// Informs the LLVM optimizer that `cond` is guaranteed true (`@llvm.assume`).
@inline
pub fn assume(cond: bool) {
    __rt.hint_assume(cond)
}

/// Prevents the optimizer from constant-folding or eliminating `x` in benchmarks.
@inline
pub fn black_box(x: i64) -> i64 {
    __rt.hint_black_box(x)
}

/// Issues a non-faulting read cache prefetch for `buf` at byte offset `off`.
@inline
pub fn prefetch_read(buf: Bytes, off: i64) {
    __rt.hint_prefetch_read(buf, off)
}

/// Issues a non-faulting write cache prefetch for `buf` at byte offset `off`.
@inline
pub fn prefetch_write(buf: Bytes, off: i64) {
    __rt.hint_prefetch_write(buf, off)
}

/// Issues a non-faulting read cache prefetch for `Vec[f32]` at element index `idx`.
@inline
pub fn prefetch_vec_f32(v: Vec[f32], idx: i64) {
    __rt.hint_prefetch_vec_f32(v, idx)
}

/// Issues a non-faulting read cache prefetch for `Vec[u32]` at element index `idx`.
@inline
pub fn prefetch_vec_u32(v: Vec[u32], idx: i64) {
    __rt.hint_prefetch_vec_u32(v, idx)
}

/// Issues a non-faulting read cache prefetch for `Vec[i64]` at element index `idx`.
@inline
pub fn prefetch_vec_i64(v: Vec[i64], idx: i64) {
    __rt.hint_prefetch_vec_i64(v, idx)
}

/// Signals a busy-wait spin loop iteration.
@inline
pub fn spin_loop() {
    __rt.hint_spin_loop()
}
