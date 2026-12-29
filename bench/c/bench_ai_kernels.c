/* bench/c/bench_ai_kernels.c — Hand-Tuned AVX2+FMA+F16C C Reference (`clang -O3 -march=x86-64-v3`)
 *
 * Uses compiler memory barrier (`asm volatile("" : "+r"(ptr) :: "memory")`) so clang
 * cannot hoist read-only calls out of benchmark loops — ensuring 100% honest parity!
 */
#include <immintrin.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

typedef struct __attribute__((packed)) {
    uint16_t d;
    uint8_t qs[16];
} block_q4_0;

typedef struct __attribute__((packed)) {
    uint16_t d;
    int8_t qs[32];
} block_q8_0;

static inline float hsum256(__m256 v) {
    __m128 hi = _mm256_extractf128_ps(v, 1);
    __m128 s = _mm_add_ps(_mm256_castps256_ps128(v), hi);
    s = _mm_hadd_ps(s, s);
    s = _mm_hadd_ps(s, s);
    return _mm_cvtss_f32(s);
}

__attribute__((noinline))
static double dot_f32_c(const float *a, const float *b, int n) {
    __m256 a0 = _mm256_setzero_ps(), a1 = a0, a2 = a0, a3 = a0;
    for (int i = 0; i < n; i += 32) {
        a0 = _mm256_fmadd_ps(_mm256_loadu_ps(a + i),      _mm256_loadu_ps(b + i),      a0);
        a1 = _mm256_fmadd_ps(_mm256_loadu_ps(a + i + 8),  _mm256_loadu_ps(b + i + 8),  a1);
        a2 = _mm256_fmadd_ps(_mm256_loadu_ps(a + i + 16), _mm256_loadu_ps(b + i + 16), a2);
        a3 = _mm256_fmadd_ps(_mm256_loadu_ps(a + i + 24), _mm256_loadu_ps(b + i + 24), a3);
    }
    return (double)hsum256(_mm256_add_ps(_mm256_add_ps(a0, a1), _mm256_add_ps(a2, a3)));
}

__attribute__((noinline))
static double l2_sq_f32_c(const float *a, const float *b, int n) {
    __m256 a0 = _mm256_setzero_ps(), a1 = a0, a2 = a0, a3 = a0;
    for (int i = 0; i < n; i += 32) {
        __m256 d0 = _mm256_sub_ps(_mm256_loadu_ps(a + i),      _mm256_loadu_ps(b + i));
        __m256 d1 = _mm256_sub_ps(_mm256_loadu_ps(a + i + 8),  _mm256_loadu_ps(b + i + 8));
        __m256 d2 = _mm256_sub_ps(_mm256_loadu_ps(a + i + 16), _mm256_loadu_ps(b + i + 16));
        __m256 d3 = _mm256_sub_ps(_mm256_loadu_ps(a + i + 24), _mm256_loadu_ps(b + i + 24));
        a0 = _mm256_fmadd_ps(d0, d0, a0);
        a1 = _mm256_fmadd_ps(d1, d1, a1);
        a2 = _mm256_fmadd_ps(d2, d2, a2);
        a3 = _mm256_fmadd_ps(d3, d3, a3);
    }
    return (double)hsum256(_mm256_add_ps(_mm256_add_ps(a0, a1), _mm256_add_ps(a2, a3)));
}

static inline int32_t dot_i8x32_avx2(__m256i a, __m256i b) {
    __m256i a_lo = _mm256_cvtepi8_epi16(_mm256_castsi256_si128(a));
    __m256i b_lo = _mm256_cvtepi8_epi16(_mm256_castsi256_si128(b));
    __m256i a_hi = _mm256_cvtepi8_epi16(_mm256_extracti128_si256(a, 1));
    __m256i b_hi = _mm256_cvtepi8_epi16(_mm256_extracti128_si256(b, 1));
    __m256i p = _mm256_add_epi32(_mm256_madd_epi16(a_lo, b_lo), _mm256_madd_epi16(a_hi, b_hi));
    __m128i s = _mm_add_epi32(_mm256_castsi256_si128(p), _mm256_extracti128_si256(p, 1));
    s = _mm_add_epi32(s, _mm_shuffle_epi32(s, _MM_SHUFFLE(1, 0, 3, 2)));
    s = _mm_add_epi32(s, _mm_shuffle_epi32(s, _MM_SHUFFLE(2, 3, 0, 1)));
    return _mm_cvtsi128_si32(s);
}

__attribute__((noinline))
static void matvec_q4_0_c(float *out, const block_q4_0 *w, const block_q8_0 *x, int rows, int cols) {
    int nb = cols / 32;
    const __m128i m15 = _mm_set1_epi8(15);
    const __m128i m8 = _mm_set1_epi8(8);
    for (int r = 0; r < rows; r += 4) {
        const block_q4_0 *w0 = w + r * nb, *w1 = w0 + nb, *w2 = w1 + nb, *w3 = w2 + nb;
        float s0 = 0, s1 = 0, s2 = 0, s3 = 0;
        for (int b = 0; b < nb; b++) {
            float dx = _cvtsh_ss(x[b].d);
            __m256i xv = _mm256_loadu_si256((const __m256i *)x[b].qs);

            __m128i r0 = _mm_loadu_si128((const __m128i *)w0[b].qs);
            __m256i q0 = _mm256_set_m128i(_mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(r0, 4), m15), m8), _mm_sub_epi8(_mm_and_si128(r0, m15), m8));
            s0 += _cvtsh_ss(w0[b].d) * dx * (float)dot_i8x32_avx2(q0, xv);

            __m128i r1 = _mm_loadu_si128((const __m128i *)w1[b].qs);
            __m256i q1 = _mm256_set_m128i(_mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(r1, 4), m15), m8), _mm_sub_epi8(_mm_and_si128(r1, m15), m8));
            s1 += _cvtsh_ss(w1[b].d) * dx * (float)dot_i8x32_avx2(q1, xv);

            __m128i r2 = _mm_loadu_si128((const __m128i *)w2[b].qs);
            __m256i q2 = _mm256_set_m128i(_mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(r2, 4), m15), m8), _mm_sub_epi8(_mm_and_si128(r2, m15), m8));
            s2 += _cvtsh_ss(w2[b].d) * dx * (float)dot_i8x32_avx2(q2, xv);

            __m128i r3 = _mm_loadu_si128((const __m128i *)w3[b].qs);
            __m256i q3 = _mm256_set_m128i(_mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(r3, 4), m15), m8), _mm_sub_epi8(_mm_and_si128(r3, m15), m8));
            s3 += _cvtsh_ss(w3[b].d) * dx * (float)dot_i8x32_avx2(q3, xv);
        }
        out[r] = s0; out[r + 1] = s1; out[r + 2] = s2; out[r + 3] = s3;
    }
}

__attribute__((noinline))
static void matvec_q8_0_c(float *out, const block_q8_0 *w, const block_q8_0 *x, int rows, int cols) {
    int nb = cols / 32;
    for (int r = 0; r < rows; r += 4) {
        const block_q8_0 *w0 = w + r * nb, *w1 = w0 + nb, *w2 = w1 + nb, *w3 = w2 + nb;
        float s0 = 0, s1 = 0, s2 = 0, s3 = 0;
        for (int b = 0; b < nb; b++) {
            float dx = _cvtsh_ss(x[b].d);
            __m256i xv = _mm256_loadu_si256((const __m256i *)x[b].qs);
            s0 += _cvtsh_ss(w0[b].d) * dx * (float)dot_i8x32_avx2(_mm256_loadu_si256((const __m256i *)w0[b].qs), xv);
            s1 += _cvtsh_ss(w1[b].d) * dx * (float)dot_i8x32_avx2(_mm256_loadu_si256((const __m256i *)w1[b].qs), xv);
            s2 += _cvtsh_ss(w2[b].d) * dx * (float)dot_i8x32_avx2(_mm256_loadu_si256((const __m256i *)w2[b].qs), xv);
            s3 += _cvtsh_ss(w3[b].d) * dx * (float)dot_i8x32_avx2(_mm256_loadu_si256((const __m256i *)w3[b].qs), xv);
        }
        out[r] = s0; out[r + 1] = s1; out[r + 2] = s2; out[r + 3] = s3;
    }
}

int main(void) {
    const int dim = 1024;
    const int reps = 500000;
    float *a = calloc(dim, sizeof(float));
    float *b = calloc(dim, sizeof(float));
    for (int i = 0; i < dim; i++) {
        a[i] = (float)((i % 17) - 8) * 0.125f;
        b[i] = (float)((i % 13) - 6) * 0.125f;
    }

    double sink = 0.0;
    double t0 = now_sec();
    for (int i = 0; i < reps; i++) {
        asm volatile("" : "+r"(a), "+r"(b) :: "memory");
        sink += dot_f32_c(a, b, dim);
    }
    double dot_s = now_sec() - t0;

    t0 = now_sec();
    for (int i = 0; i < reps; i++) {
        asm volatile("" : "+r"(a), "+r"(b) :: "memory");
        sink += l2_sq_f32_c(a, b, dim);
    }
    double l2_s = now_sec() - t0;

    const int rows = 2048, cols = 1024, nb = cols / 32, mv_reps = 200;
    block_q4_0 *wq4 = calloc((size_t)rows * nb, sizeof(block_q4_0));
    block_q8_0 *wq8 = calloc((size_t)rows * nb, sizeof(block_q8_0));
    block_q8_0 *xq8 = calloc((size_t)nb, sizeof(block_q8_0));
    for (size_t i = 0; i < (size_t)rows * nb; i++) {
        wq4[i].d = 0x3C00;
        wq8[i].d = 0x3C00;
        for (int j = 0; j < 16; j++) wq4[i].qs[j] = (uint8_t)((i + j) & 0xFF);
        for (int j = 0; j < 32; j++) wq8[i].qs[j] = (int8_t)(((i + j) % 19) - 9);
    }
    for (int i = 0; i < nb; i++) {
        xq8[i].d = 0x3C00;
        for (int j = 0; j < 32; j++) xq8[i].qs[j] = (int8_t)(((i + j) % 15) - 7);
    }
    float *out = calloc(rows, sizeof(float));

    matvec_q4_0_c(out, wq4, xq8, rows, cols);
    t0 = now_sec();
    for (int i = 0; i < mv_reps; i++) {
        asm volatile("" : "+r"(wq4), "+r"(xq8), "+r"(out) :: "memory");
        matvec_q4_0_c(out, wq4, xq8, rows, cols);
    }
    double q4_s = now_sec() - t0;

    matvec_q8_0_c(out, wq8, xq8, rows, cols);
    t0 = now_sec();
    for (int i = 0; i < mv_reps; i++) {
        asm volatile("" : "+r"(wq8), "+r"(xq8), "+r"(out) :: "memory");
        matvec_q8_0_c(out, wq8, xq8, rows, cols);
    }
    double q8_s = now_sec() - t0;

    volatile double keep = sink + out[0];
    (void)keep;
    printf("dot_gflops=%.2f l2_gflops=%.2f q4_gops=%.2f q8_gops=%.2f\n",
           ((double)reps * dim * 2.0) / dot_s / 1e9,
           ((double)reps * dim * 3.0) / l2_s / 1e9,
           ((double)mv_reps * rows * cols * 2.0) / q4_s / 1e9,
           ((double)mv_reps * rows * cols * 2.0) / q8_s / 1e9);
    return 0;
}
