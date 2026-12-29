#ifndef _WIN32
#define _GNU_SOURCE
#define _XOPEN_SOURCE 700
#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#endif
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <direct.h>
#include <io.h>
#include <process.h>
#ifndef S_ISREG
#define S_ISREG(m) (((m) & _S_IFMT) == _S_IFREG)
#endif
#ifndef S_ISDIR
#define S_ISDIR(m) (((m) & _S_IFMT) == _S_IFDIR)
#endif
#else
#ifndef __wasm__
#include <sys/mman.h>
#include <pthread.h>
#if defined(__linux__) && defined(__GLIBC__)
#include <ucontext.h>
#else
#include <setjmp.h>
#endif
#endif
#include <unistd.h>
#endif
#if defined(__x86_64__) || defined(_M_X64)
#include <immintrin.h>
#if defined(__GNUC__) || defined(__clang__)
#include <cpuid.h>
#endif
#elif defined(__aarch64__) || defined(_M_ARM64)
#include <arm_neon.h>
#if defined(__has_include)
#if __has_include(<arm_acle.h>)
#include <arm_acle.h>
#endif
#elif defined(__GNUC__) || defined(__clang__)
#include <arm_acle.h>
#endif
#if defined(__APPLE__)
#include <sys/sysctl.h>
#elif defined(__linux__)
#include <sys/auxv.h>
#endif
#endif

/* Advise Transparent Huge Pages on interior 2 MiB-aligned spans of large buffers (>= 2 MiB).
 * Zero RSS overhead (never rounds up size), cuts 4 KiB page faults by 512x on Linux [madvise]. */
static inline void grace_hint_hugepage(void *p, size_t sz) {
#if defined(__linux__) && defined(MADV_HUGEPAGE)
    if (p && sz >= (2u << 20)) {
        uintptr_t lo = ((uintptr_t)p + ((2u << 20) - 1)) & ~((uintptr_t)(2u << 20) - 1);
        uintptr_t hi = ((uintptr_t)p + sz) & ~((uintptr_t)(2u << 20) - 1);
        if (hi > lo) madvise((void *)lo, hi - lo, MADV_HUGEPAGE);
    }
#else
    (void)p;
    (void)sz;
#endif
}

__attribute__((cold, noreturn))
void grace_trap(const char *kind, const char *msg) {
    fprintf(stderr, "grace trap [%s]: %s\n", kind ? kind : "trap", msg ? msg : "");
    exit(101);
}

void *grace_alloc(int64_t sz) {
    if (sz <= 0) sz = 1;
    void *p = malloc((size_t)sz);
    if (!p) grace_trap("oom", "failed to allocate memory");
    return p;
}

__attribute__((cold, noreturn))
void grace_assert_fail(const char *msg) {
    grace_trap("assertion_failed", msg ? msg : "assertion failed");
}

void grace_println_i64(int64_t v) {
    printf("%lld\n", (long long)v);
}

void grace_print_i64(int64_t v) {
    printf("%lld", (long long)v);
}

void grace_eprintln_i64(int64_t v) {
    fprintf(stderr, "%lld\n", (long long)v);
}

void grace_eprint_i64(int64_t v) {
    fprintf(stderr, "%lld", (long long)v);
}

void grace_println_f64(int64_t bits) {
    double d = 0.0;
    memcpy(&d, &bits, sizeof(double));
    printf("%.15g\n", d);
}

void grace_print_f64(int64_t bits) {
    double d = 0.0;
    memcpy(&d, &bits, sizeof(double));
    printf("%.15g", d);
}

void grace_eprintln_f64(int64_t bits) {
    double d = 0.0;
    memcpy(&d, &bits, sizeof(double));
    fprintf(stderr, "%.15g\n", d);
}

void grace_eprint_f64(int64_t bits) {
    double d = 0.0;
    memcpy(&d, &bits, sizeof(double));
    fprintf(stderr, "%.15g", d);
}

char *grace_str_from_f64(int64_t bits, int64_t prec) {
    double d = 0.0;
    memcpy(&d, &bits, sizeof(double));
    char buf[64];
    int n = 0;
    if (prec < 0) {
        n = snprintf(buf, sizeof(buf), "%.15g", d);
    } else {
        if (prec > 15) prec = 15;
        n = snprintf(buf, sizeof(buf), "%.*f", (int)prec, d);
    }
    if (n < 0) n = 0;
    char *out = (char *)malloc((size_t)n + 1);
    if (!out) grace_trap("oom", "failed to allocate f64 string");
    memcpy(out, buf, (size_t)n);
    out[n] = '\0';
    return out;
}

void grace_println_str(const char *s) {
    puts(s ? s : "");
}

void grace_print_str(const char *s) {
    if (s) fputs(s, stdout);
}

void grace_str_free(char *s) {
    free(s);
}

char *grace_str_dup(const char *s) {
    if (!s) {
        char *z = (char *)malloc(1);
        if (!z) grace_trap("oom", "failed to allocate str dup");
        z[0] = '\0';
        return z;
    }
    size_t n = strlen(s);
    char *out = (char *)malloc(n + 1);
    if (!out) grace_trap("oom", "failed to allocate str dup");
    memcpy(out, s, n + 1);
    return out;
}

typedef struct {
    void *fn;
    void *env;
} GraceClosure;

/* ---------- Growable Vec[i64] (24B header: data, len, cap) ---------- */

typedef struct {
    int64_t *data;
    int64_t len;
    int64_t cap;
} GraceVec;

/* Lock-free 1-slot buffer recycler for medium/large temporary Vecs (128 KiB .. 32 MiB).
 * Eliminates Linux mmap/munmap page-fault storms on repeated temporary Vecs with bounded
 * global memory (at most 1 cached buffer process-wide, zero per-thread leaks). */
static _Atomic int g_vec_rec_lock = 0;
static int64_t *g_vec_rec_ptr = NULL;
static int64_t g_vec_rec_cap = 0;

void grace_vec_init(GraceVec *v) {
    v->data = NULL;
    v->len = 0;
    v->cap = 0;
}

void grace_vec_init_cap(GraceVec *v, int64_t cap) {
    if (cap > 0) {
        if (cap >= 16384 && cap <= 4194304 &&
            !atomic_exchange_explicit(&g_vec_rec_lock, 1, memory_order_acquire)) {
            int64_t *p = g_vec_rec_ptr;
            int64_t rc = g_vec_rec_cap;
            if (p && rc >= cap && rc <= cap * 2) {
                g_vec_rec_ptr = NULL;
                g_vec_rec_cap = 0;
                atomic_store_explicit(&g_vec_rec_lock, 0, memory_order_release);
                v->data = p;
                v->cap = rc;
                v->len = 0;
                return;
            }
            atomic_store_explicit(&g_vec_rec_lock, 0, memory_order_release);
        }
        size_t bytes = (size_t)cap * sizeof(int64_t);
        v->data = (int64_t *)malloc(bytes);
        if (!v->data) grace_trap("oom", "failed to allocate Vec buffer");
        grace_hint_hugepage(v->data, bytes);
        v->cap = cap;
    } else {
        v->data = NULL;
        v->cap = 0;
    }
    v->len = 0;
}

void grace_vec_init_zeroed(GraceVec *v, int64_t n) {
    if (n > 0) {
        size_t bytes = (size_t)n * sizeof(int64_t);
        v->data = (int64_t *)calloc((size_t)n, sizeof(int64_t));
        if (!v->data) grace_trap("oom", "failed to allocate zeroed Vec");
        grace_hint_hugepage(v->data, bytes);
        v->len = n;
        v->cap = n;
    } else {
        v->data = NULL;
        v->len = 0;
        v->cap = 0;
    }
}

static inline void grace_vec_release_data(int64_t *data, int64_t cap) {
    if (!data) return;
    if (cap >= 16384 && cap <= 4194304 &&
        !atomic_exchange_explicit(&g_vec_rec_lock, 1, memory_order_acquire)) {
        int64_t *old = g_vec_rec_ptr;
        g_vec_rec_ptr = data;
        g_vec_rec_cap = cap;
        atomic_store_explicit(&g_vec_rec_lock, 0, memory_order_release);
        if (old) free(old);
        return;
    }
    free(data);
}

void grace_vec_drop_buf(GraceVec *v) {
    if (!v) return;
    grace_vec_release_data(v->data, v->cap);
    v->data = NULL;
    v->len = 0;
    v->cap = 0;
}

GraceVec *grace_vec_new(void) {
    GraceVec *v = (GraceVec *)calloc(1, sizeof(GraceVec));
    if (!v) grace_trap("oom", "failed to allocate Vec");
    return v;
}

GraceVec *grace_vec_with_capacity(int64_t cap) {
    GraceVec *v = (GraceVec *)malloc(sizeof(GraceVec));
    if (!v) grace_trap("oom", "failed to allocate Vec");
    grace_vec_init_cap(v, cap);
    return v;
}

GraceVec *grace_vec_zeroed(int64_t n) {
    GraceVec *v = (GraceVec *)malloc(sizeof(GraceVec));
    if (!v) grace_trap("oom", "failed to allocate Vec");
    grace_vec_init_zeroed(v, n);
    return v;
}

__attribute__((noinline, cold))
void grace_vec_grow(GraceVec *v, int64_t x) {
    int64_t new_cap = v->cap == 0 ? 8 : v->cap * 2;
    int64_t *nd = (int64_t *)realloc(v->data, (size_t)new_cap * sizeof(int64_t));
    if (!nd) grace_trap("oom", "failed to grow Vec");
    v->data = nd;
    v->cap = new_cap;
    v->data[v->len++] = x;
}

void grace_vec_push(GraceVec *v, int64_t x) {
    if (__builtin_expect(v->len >= v->cap, 0)) {
        grace_vec_grow(v, x);
        return;
    }
    v->data[v->len++] = x;
}

int64_t grace_vec_pop(GraceVec *v) {
    if (!v || v->len <= 0) return 0;
    return v->data[--v->len];
}

void grace_vec_clear(GraceVec *v) {
    if (v) v->len = 0;
}

int64_t grace_vec_len(GraceVec *v) {
    return v ? v->len : 0;
}

int64_t grace_vec_get_checked(GraceVec *v, int64_t idx) {
    if (!v || (uint64_t)idx >= (uint64_t)v->len) {
        grace_trap("bounds_check", "Vec index out of bounds");
    }
    return v->data[idx];
}

int64_t grace_vec_get_unchecked(GraceVec *v, int64_t idx) {
    return v->data[idx];
}

void grace_vec_free(GraceVec *v) {
    if (!v) return;
    grace_vec_release_data(v->data, v->cap);
    free(v);
}

/* ---------- Generic Stride-Typed Unboxed Contiguous Buffer (`Vec[T]`) ---------- */
/* Reuses the exact 24B `{ ptr data, int64_t len, int64_t cap }` layout, freed via
 * `grace_bytes_drop_buf` / `grace_bytes_free` (never touching the i64 recycler!). */

void grace_buf_init_cap(GraceVec *v, int64_t cap, int64_t elem_sz) {
    if (cap > 0 && elem_sz > 0) {
        size_t bytes = (size_t)cap * (size_t)elem_sz;
        v->data = (int64_t *)malloc(bytes);
        if (!v->data) grace_trap("oom", "failed to allocate typed Vec buffer");
        grace_hint_hugepage(v->data, bytes);
        v->cap = cap;
    } else {
        v->data = NULL;
        v->cap = 0;
    }
    v->len = 0;
}

void grace_buf_init_zeroed(GraceVec *v, int64_t n, int64_t elem_sz) {
    if (n > 0 && elem_sz > 0) {
        size_t bytes = (size_t)n * (size_t)elem_sz;
        v->data = (int64_t *)calloc((size_t)n, (size_t)elem_sz);
        if (!v->data) grace_trap("oom", "failed to allocate zeroed typed Vec");
        grace_hint_hugepage(v->data, bytes);
        v->len = n;
        v->cap = n;
    } else {
        v->data = NULL;
        v->len = 0;
        v->cap = 0;
    }
}

GraceVec *grace_buf_with_capacity(int64_t cap, int64_t elem_sz) {
    GraceVec *v = (GraceVec *)malloc(sizeof(GraceVec));
    if (!v) grace_trap("oom", "failed to allocate typed Vec");
    grace_buf_init_cap(v, cap, elem_sz);
    return v;
}

GraceVec *grace_buf_zeroed(int64_t n, int64_t elem_sz) {
    GraceVec *v = (GraceVec *)malloc(sizeof(GraceVec));
    if (!v) grace_trap("oom", "failed to allocate typed Vec");
    grace_buf_init_zeroed(v, n, elem_sz);
    return v;
}

__attribute__((noinline, cold))
void grace_buf_grow(GraceVec *v, int64_t elem_sz) {
    if (elem_sz <= 0) elem_sz = 1;
    int64_t new_cap = v->cap == 0 ? 16 : v->cap * 2;
    size_t bytes = (size_t)new_cap * (size_t)elem_sz;
    void *nd = realloc(v->data, bytes);
    if (!nd) grace_trap("oom", "failed to grow typed Vec");
    grace_hint_hugepage(nd, bytes);
    v->data = (int64_t *)nd;
    v->cap = new_cap;
}

void grace_buf_reserve(GraceVec *v, int64_t extra, int64_t elem_sz) {
    if (!v || extra <= 0) return;
    if (elem_sz <= 0) elem_sz = 1;
    int64_t need = v->len + extra;
    if (__builtin_expect(need <= v->cap, 1)) return;
    int64_t new_cap = v->cap == 0 ? 16 : v->cap;
    while (new_cap < need) new_cap *= 2;
    size_t bytes = (size_t)new_cap * (size_t)elem_sz;
    void *nd = realloc(v->data, bytes);
    if (!nd) grace_trap("oom", "failed to reserve typed Vec");
    grace_hint_hugepage(nd, bytes);
    v->data = (int64_t *)nd;
    v->cap = new_cap;
}

void grace_buf_resize_zeroed(GraceVec *v, int64_t new_len, int64_t elem_sz) {
    if (!v || new_len < 0) return;
    if (elem_sz <= 0) elem_sz = 1;
    if (new_len > v->cap) {
        grace_buf_reserve(v, new_len - v->len, elem_sz);
    }
    if (new_len > v->len) {
        memset((uint8_t *)v->data + (size_t)v->len * (size_t)elem_sz, 0,
               (size_t)(new_len - v->len) * (size_t)elem_sz);
    }
    v->len = new_len;
}

/* General O(log N) affine recurrence evaluator for `(s * a + c) & mask` where `mask = 2^w - 1`. */
int64_t grace_opt_affine_pow(int64_t n, int64_t state, int64_t a_s, int64_t c_s, int64_t mask_s) {
    if (n <= 0) return state;
    uint64_t mask = (uint64_t)mask_s;
    uint64_t cur_a = ((uint64_t)a_s) & mask;
    uint64_t cur_c = ((uint64_t)c_s) & mask;
    uint64_t res_a = 1;
    uint64_t res_c = 0;
    uint64_t rem = (uint64_t)n;
    while (rem > 0) {
        if (rem & 1ULL) {
            res_c = (res_c * cur_a + cur_c) & mask;
            res_a = (res_a * cur_a) & mask;
        }
        cur_c = (cur_c * cur_a + cur_c) & mask;
        cur_a = (cur_a * cur_a) & mask;
        rem >>= 1;
    }
    return (int64_t)((((uint64_t)state) * res_a + res_c) & mask);
}

/* ---------- Compact 1-Byte Buffer (Bytes: data, len, cap) ---------- */

typedef struct {
    uint8_t *data;
    int64_t len;
    int64_t cap;
} GraceBytes;

void grace_bytes_init(GraceBytes *b) {
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

void grace_bytes_init_cap(GraceBytes *b, int64_t cap) {
    if (cap > 0) {
        b->data = (uint8_t *)malloc((size_t)cap);
        if (!b->data) grace_trap("oom", "failed to allocate Bytes buffer");
        grace_hint_hugepage(b->data, (size_t)cap);
        b->cap = cap;
    } else {
        b->data = NULL;
        b->cap = 0;
    }
    b->len = 0;
}

void grace_bytes_init_zeroed(GraceBytes *b, int64_t n) {
    if (n > 0) {
        b->data = (uint8_t *)calloc((size_t)n, 1);
        if (!b->data) grace_trap("oom", "failed to allocate zeroed Bytes");
        grace_hint_hugepage(b->data, (size_t)n);
        b->len = n;
        b->cap = n;
    } else {
        b->data = NULL;
        b->len = 0;
        b->cap = 0;
    }
}

void grace_bytes_drop_buf(GraceBytes *b) {
    if (!b) return;
    free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
}

GraceBytes *grace_bytes_new(void) {
    GraceBytes *b = (GraceBytes *)calloc(1, sizeof(GraceBytes));
    if (!b) grace_trap("oom", "failed to allocate Bytes");
    return b;
}

GraceBytes *grace_bytes_with_capacity(int64_t cap) {
    GraceBytes *b = (GraceBytes *)malloc(sizeof(GraceBytes));
    if (!b) grace_trap("oom", "failed to allocate Bytes");
    grace_bytes_init_cap(b, cap);
    return b;
}

GraceBytes *grace_bytes_zeroed(int64_t n) {
    GraceBytes *b = (GraceBytes *)malloc(sizeof(GraceBytes));
    if (!b) grace_trap("oom", "failed to allocate Bytes");
    grace_bytes_init_zeroed(b, n);
    return b;
}

void grace_bytes_reserve(GraceBytes *b, int64_t extra) {
    if (!b || extra <= 0) return;
    int64_t need = b->len + extra;
    if (__builtin_expect(need <= b->cap, 1)) return;
    int64_t ncap = b->cap == 0 ? 32 : b->cap;
    while (ncap < need) ncap *= 2;
    uint8_t *nd = (uint8_t *)realloc(b->data, (size_t)ncap);
    if (!nd) grace_trap("oom", "failed to grow Bytes");
    grace_hint_hugepage(nd, (size_t)ncap);
    b->data = nd;
    b->cap = ncap;
}

__attribute__((noinline, cold))
void grace_bytes_grow(GraceBytes *b, int64_t byte) {
    grace_bytes_reserve(b, 1);
    b->data[b->len++] = (uint8_t)byte;
}

GraceBytes *grace_bytes_from_str(const char *s) {
    if (!s) return grace_bytes_new();
    int64_t n = (int64_t)strlen(s);
    GraceBytes *b = grace_bytes_with_capacity(n);
    if (n > 0) {
        memcpy(b->data, s, (size_t)n);
        b->len = n;
    }
    return b;
}

void grace_bytes_set_len(GraceBytes *b, int64_t new_len) {
    if (!b || new_len < 0 || new_len > b->cap) {
        grace_trap("bounds_check", "Bytes.set_len exceeds capacity");
    }
    b->len = new_len;
}

void grace_bytes_copy_from(GraceBytes *dst, int64_t dst_off, GraceBytes *src, int64_t src_off, int64_t len) {
    if (len <= 0) return;
    if (!dst || !src || dst_off < 0 || src_off < 0 ||
        dst_off + len > dst->len || src_off + len > src->len) {
        grace_trap("bounds_check", "Bytes.copy_from out of bounds");
    }
    memmove(dst->data + dst_off, src->data + src_off, (size_t)len);
}

int64_t grace_bytes_slice_eq(GraceBytes *a, int64_t a_off, int64_t len, GraceBytes *b, int64_t b_off) {
    if (len < 0 || !a || !b || a_off < 0 || b_off < 0 ||
        a_off + len > a->len || b_off + len > b->len) return 0;
    if (len == 0) return 1;
    return memcmp(a->data + a_off, b->data + b_off, (size_t)len) == 0 ? 1 : 0;
}

int64_t grace_bytes_slice_eq_str(GraceBytes *b, int64_t off, int64_t len, const char *s) {
    if (!b || !s || off < 0 || len < 0 || off + len > b->len) return 0;
    size_t slen = strlen(s);
    if ((int64_t)slen != len) return 0;
    if (len == 0) return 1;
    return memcmp(b->data + off, s, (size_t)len) == 0 ? 1 : 0;
}

char *grace_bytes_slice_str(GraceBytes *b, int64_t off, int64_t len) {
    if (!b || off < 0 || len <= 0 || off >= b->len) {
        char *e = (char *)malloc(1);
        if (!e) grace_trap("oom", "failed to allocate empty slice str");
        e[0] = '\0';
        return e;
    }
    if (off + len > b->len) len = b->len - off;
    char *out = (char *)malloc((size_t)len + 1);
    if (!out) grace_trap("oom", "failed to allocate slice str");
    memcpy(out, b->data + off, (size_t)len);
    out[len] = '\0';
    return out;
}

int64_t grace_bytes_slice_hash(GraceBytes *b, int64_t off, int64_t len) {
    if (!b || off < 0 || len <= 0 || off + len > b->len) return 0;
    const uint8_t *p = b->data + off;
    uint64_t h = 0x9e3779b97f4a7c15ULL ^ (uint64_t)len;
    int64_t i = 0;
    while (i + 8 <= len) {
        uint64_t w;
        memcpy(&w, p + i, 8);
        h = (h ^ w) * 0xbf58476d1ce4e5b9ULL;
        i += 8;
    }
    while (i < len) {
        h = (h ^ (uint64_t)p[i]) * 0x100000001b3ULL;
        i++;
    }
    h ^= h >> 30;
    h *= 0xbf58476d1ce4e5b9ULL;
    h ^= h >> 27;
    return (int64_t)h;
}

int64_t grace_bytes_slice_parse_i64(GraceBytes *b, int64_t off, int64_t len) {
    if (!b || off < 0 || len <= 0 || off + len > b->len) return 0;
    const uint8_t *p = b->data + off;
    int64_t i = 0;
    int neg = 0;
    if (p[0] == '-') { neg = 1; i = 1; }
    else if (p[0] == '+') { i = 1; }
    uint64_t acc = 0;
    for (; i < len; i++) {
        uint8_t c = p[i];
        if (c == '_') continue;
        if (c < '0' || c > '9') break;
        acc = acc * 10u + (uint64_t)(c - '0');
    }
    return neg ? -(int64_t)acc : (int64_t)acc;
}

void grace_bytes_push(GraceBytes *b, int64_t byte) {
    if (__builtin_expect(b->len >= b->cap, 0)) {
        grace_bytes_reserve(b, 1);
    }
    b->data[b->len++] = (uint8_t)byte;
}

void grace_bytes_push_str(GraceBytes *b, const char *s) {
    if (!b || !s) return;
    int64_t n = (int64_t)strlen(s);
    if (n == 0) return;
    grace_bytes_reserve(b, n);
    memcpy(b->data + b->len, s, (size_t)n);
    b->len += n;
}

void grace_bytes_push_u32_le(GraceBytes *b, int64_t v) {
    grace_bytes_reserve(b, 4);
    uint32_t u = (uint32_t)v;
    memcpy(b->data + b->len, &u, 4);
    b->len += 4;
}

void grace_bytes_push_u32_be(GraceBytes *b, int64_t v) {
    grace_bytes_reserve(b, 4);
    uint32_t u = __builtin_bswap32((uint32_t)v);
    memcpy(b->data + b->len, &u, 4);
    b->len += 4;
}

void grace_bytes_push_u64_le(GraceBytes *b, int64_t v) {
    grace_bytes_reserve(b, 8);
    uint64_t u = (uint64_t)v;
    memcpy(b->data + b->len, &u, 8);
    b->len += 8;
}

void grace_bytes_push_u64_be(GraceBytes *b, int64_t v) {
    grace_bytes_reserve(b, 8);
    uint64_t u = __builtin_bswap64((uint64_t)v);
    memcpy(b->data + b->len, &u, 8);
    b->len += 8;
}

int64_t grace_bytes_read_u32_le(GraceBytes *b, int64_t off) {
    if (!b || off < 0 || off + 4 > b->len) grace_trap("bounds_check", "Bytes.read_u32_le out of bounds");
    uint32_t u;
    memcpy(&u, b->data + off, 4);
    return (int64_t)u;
}

int64_t grace_bytes_read_u32_be(GraceBytes *b, int64_t off) {
    if (!b || off < 0 || off + 4 > b->len) grace_trap("bounds_check", "Bytes.read_u32_be out of bounds");
    uint32_t u;
    memcpy(&u, b->data + off, 4);
    return (int64_t)__builtin_bswap32(u);
}

int64_t grace_bytes_read_u64_le(GraceBytes *b, int64_t off) {
    if (!b || off < 0 || off + 8 > b->len) grace_trap("bounds_check", "Bytes.read_u64_le out of bounds");
    uint64_t u;
    memcpy(&u, b->data + off, 8);
    return (int64_t)u;
}

int64_t grace_bytes_read_u64_be(GraceBytes *b, int64_t off) {
    if (!b || off < 0 || off + 8 > b->len) grace_trap("bounds_check", "Bytes.read_u64_be out of bounds");
    uint64_t u;
    memcpy(&u, b->data + off, 8);
    return (int64_t)__builtin_bswap64(u);
}

int64_t grace_bytes_find_byte(GraceBytes *b, int64_t needle, int64_t from) {
    if (!b || from < 0 || from >= b->len) return -1;
    const uint8_t *p = (const uint8_t *)memchr(b->data + from, (int)(needle & 0xFF), (size_t)(b->len - from));
    return p ? (int64_t)(p - b->data) : -1;
}

static int64_t grace_count_byte_raw(const uint8_t *p, int64_t len, uint8_t needle) {
    int64_t count = 0;
    int64_t i = 0;
#if defined(__AVX2__)
    __m256i vneedle = _mm256_set1_epi8((char)needle);
    for (; i + 32 <= len; i += 32) {
        __m256i chunk = _mm256_loadu_si256((const __m256i *)(p + i));
        __m256i cmp = _mm256_cmpeq_epi8(chunk, vneedle);
        count += __builtin_popcount((unsigned int)_mm256_movemask_epi8(cmp));
    }
#elif defined(__SSE2__)
    __m128i vneedle = _mm_set1_epi8((char)needle);
    for (; i + 16 <= len; i += 16) {
        __m128i chunk = _mm_loadu_si128((const __m128i *)(p + i));
        __m128i cmp = _mm_cmpeq_epi8(chunk, vneedle);
        count += __builtin_popcount((unsigned int)_mm_movemask_epi8(cmp));
    }
#elif defined(__aarch64__) || defined(__ARM_NEON)
    uint8x16_t vneedle = vdupq_n_u8(needle);
    while (i + 16 <= len) {
        int64_t chunk_end = i + 255 * 16;
        if (chunk_end > len) chunk_end = len;
        uint8x16_t acc = vdupq_n_u8(0);
        for (; i + 16 <= chunk_end; i += 16) {
            uint8x16_t chunk = vld1q_u8(p + i);
            uint8x16_t eq = vceqq_u8(chunk, vneedle);
            acc = vsubq_u8(acc, eq);
        }
        count += (int64_t)vaddlvq_u8(acc);
    }
#endif
    for (; i < len; i++) {
        if (p[i] == needle) count++;
    }
    return count;
}

int64_t grace_bytes_count_byte(GraceBytes *b, int64_t needle) {
    if (!b || b->len <= 0) return 0;
    return grace_count_byte_raw(b->data, b->len, (uint8_t)(needle & 0xFF));
}

int64_t grace_bytes_eq(GraceBytes *a, GraceBytes *b) {
    if (a == b) return 1;
    if (!a || !b || a->len != b->len) return 0;
    if (a->len == 0) return 1;
    return memcmp(a->data, b->data, (size_t)a->len) == 0 ? 1 : 0;
}

void grace_bytes_fill(GraceBytes *b, int64_t val) {
    if (!b || b->len <= 0) return;
    memset(b->data, (int)(val & 0xFF), (size_t)b->len);
}

char *grace_bytes_to_str(GraceBytes *b) {
    int64_t n = b ? b->len : 0;
    char *s = (char *)malloc((size_t)n + 1);
    if (!s) grace_trap("oom", "failed to allocate str from Bytes");
    if (n > 0) memcpy(s, b->data, (size_t)n);
    s[n] = '\0';
    return s;
}

void grace_bytes_clear(GraceBytes *b) {
    if (b) b->len = 0;
}

int64_t grace_bytes_len(GraceBytes *b) {
    return b ? b->len : 0;
}

void grace_bytes_free(GraceBytes *b) {
    if (!b) return;
    free(b->data);
    free(b);
}

/* ---------- BitSet (64-bit word dense bitset with popcnt/ctz) ---------- */

typedef struct {
    uint64_t *words;
    int64_t nbits;
    int64_t nwords;
} GraceBitSet;

GraceBitSet *grace_bitset_new(int64_t nbits) {
    if (nbits < 0) nbits = 0;
    int64_t nw = (nbits + 63) >> 6;
    GraceBitSet *bs = (GraceBitSet *)malloc(sizeof(GraceBitSet));
    if (!bs) grace_trap("oom", "failed to allocate BitSet");
    bs->nbits = nbits;
    bs->nwords = nw;
    bs->words = nw > 0 ? (uint64_t *)calloc((size_t)nw, sizeof(uint64_t)) : NULL;
    if (nw > 0 && !bs->words) grace_trap("oom", "failed to allocate BitSet words");
    return bs;
}

void grace_bitset_set(GraceBitSet *bs, int64_t i) {
    if (!bs || (uint64_t)i >= (uint64_t)bs->nbits) grace_trap("bounds_check", "BitSet.set out of bounds");
    bs->words[i >> 6] |= (1ULL << (i & 63));
}

void grace_bitset_clear(GraceBitSet *bs, int64_t i) {
    if (!bs || (uint64_t)i >= (uint64_t)bs->nbits) grace_trap("bounds_check", "BitSet.clear out of bounds");
    bs->words[i >> 6] &= ~(1ULL << (i & 63));
}

int64_t grace_bitset_test(GraceBitSet *bs, int64_t i) {
    if (!bs || (uint64_t)i >= (uint64_t)bs->nbits) grace_trap("bounds_check", "BitSet.test out of bounds");
    return (int64_t)((bs->words[i >> 6] >> (i & 63)) & 1ULL);
}

void grace_bitset_toggle(GraceBitSet *bs, int64_t i) {
    if (!bs || (uint64_t)i >= (uint64_t)bs->nbits) grace_trap("bounds_check", "BitSet.toggle out of bounds");
    bs->words[i >> 6] ^= (1ULL << (i & 63));
}

int64_t grace_bitset_count(GraceBitSet *bs) {
    if (!bs) return 0;
    int64_t c = 0;
    for (int64_t w = 0; w < bs->nwords; w++) {
        c += __builtin_popcountll(bs->words[w]);
    }
    return c;
}

int64_t grace_bitset_next_set(GraceBitSet *bs, int64_t from) {
    if (!bs || from < 0) from = 0;
    if (from >= bs->nbits) return -1;
    int64_t w = from >> 6;
    uint64_t word = bs->words[w] & (~0ULL << (from & 63));
    while (1) {
        if (word != 0) {
            int64_t idx = (w << 6) + __builtin_ctzll(word);
            return idx < bs->nbits ? idx : -1;
        }
        w++;
        if (w >= bs->nwords) return -1;
        word = bs->words[w];
    }
}

void grace_bitset_clear_all(GraceBitSet *bs) {
    if (bs && bs->words && bs->nwords > 0) {
        memset(bs->words, 0, (size_t)bs->nwords * sizeof(uint64_t));
    }
}

void grace_bitset_union_with(GraceBitSet *dst, GraceBitSet *src) {
    if (!dst || !src) return;
    int64_t nw = dst->nwords < src->nwords ? dst->nwords : src->nwords;
    for (int64_t w = 0; w < nw; w++) dst->words[w] |= src->words[w];
}

void grace_bitset_intersect_with(GraceBitSet *dst, GraceBitSet *src) {
    if (!dst || !src) return;
    int64_t nw = dst->nwords < src->nwords ? dst->nwords : src->nwords;
    for (int64_t w = 0; w < nw; w++) dst->words[w] &= src->words[w];
    for (int64_t w = nw; w < dst->nwords; w++) dst->words[w] = 0;
}

void grace_bitset_free(GraceBitSet *bs) {
    if (!bs) return;
    free(bs->words);
    free(bs);
}

/* ---------- Deque (Power-of-2 Ring Buffer) ---------- */

typedef struct {
    int64_t *data;
    int64_t head;
    int64_t len;
    int64_t mask; /* cap - 1, or -1 if empty */
} GraceDeque;

static int64_t grace_next_pow2_i64(int64_t n) {
    if (n <= 8) return 8;
    uint64_t v = (uint64_t)(n - 1);
    v |= v >> 1; v |= v >> 2; v |= v >> 4; v |= v >> 8; v |= v >> 16; v |= v >> 32;
    return (int64_t)(v + 1);
}

GraceDeque *grace_deque_with_capacity(int64_t cap) {
    GraceDeque *d = (GraceDeque *)calloc(1, sizeof(GraceDeque));
    if (!d) grace_trap("oom", "failed to allocate Deque");
    if (cap > 0) {
        int64_t p = grace_next_pow2_i64(cap);
        d->data = (int64_t *)malloc((size_t)p * sizeof(int64_t));
        if (!d->data) grace_trap("oom", "failed to allocate Deque buffer");
        d->mask = p - 1;
    } else {
        d->mask = -1;
    }
    return d;
}

GraceDeque *grace_deque_new(void) {
    return grace_deque_with_capacity(0);
}

__attribute__((noinline, cold))
static void grace_deque_grow(GraceDeque *d) {
    int64_t old_cap = d->mask + 1;
    int64_t new_cap = old_cap == 0 ? 16 : old_cap * 2;
    int64_t *nd = (int64_t *)malloc((size_t)new_cap * sizeof(int64_t));
    if (!nd) grace_trap("oom", "failed to grow Deque");
    for (int64_t i = 0; i < d->len; i++) {
        nd[i] = d->data[(d->head + i) & d->mask];
    }
    free(d->data);
    d->data = nd;
    d->head = 0;
    d->mask = new_cap - 1;
}

void grace_deque_push_back(GraceDeque *d, int64_t x) {
    if (__builtin_expect(d->len > d->mask, 0)) grace_deque_grow(d);
    d->data[(d->head + d->len) & d->mask] = x;
    d->len++;
}

void grace_deque_push_front(GraceDeque *d, int64_t x) {
    if (__builtin_expect(d->len > d->mask, 0)) grace_deque_grow(d);
    d->head = (d->head - 1) & d->mask;
    d->data[d->head] = x;
    d->len++;
}

int64_t grace_deque_pop_back(GraceDeque *d) {
    if (!d || d->len <= 0) return 0;
    d->len--;
    return d->data[(d->head + d->len) & d->mask];
}

int64_t grace_deque_pop_front(GraceDeque *d) {
    if (!d || d->len <= 0) return 0;
    int64_t v = d->data[d->head];
    d->head = (d->head + 1) & d->mask;
    d->len--;
    return v;
}

int64_t grace_deque_peek_front(GraceDeque *d) {
    if (!d || d->len <= 0) return 0;
    return d->data[d->head];
}

int64_t grace_deque_peek_back(GraceDeque *d) {
    if (!d || d->len <= 0) return 0;
    return d->data[(d->head + d->len - 1) & d->mask];
}

int64_t grace_deque_len(GraceDeque *d) { return d ? d->len : 0; }
void grace_deque_clear(GraceDeque *d) { if (d) { d->head = 0; d->len = 0; } }
void grace_deque_free(GraceDeque *d) { if (!d) return; free(d->data); free(d); }

/* ---------- Cache-Friendly 4-ary Max-Heap (BinaryHeap) ---------- */

typedef struct {
    int64_t *data;
    int64_t len;
    int64_t cap;
} GraceHeap;

GraceHeap *grace_heap_with_capacity(int64_t cap) {
    GraceHeap *h = (GraceHeap *)calloc(1, sizeof(GraceHeap));
    if (!h) grace_trap("oom", "failed to allocate BinaryHeap");
    if (cap > 0) {
        size_t bytes = (size_t)cap * sizeof(int64_t);
        h->data = (int64_t *)malloc(bytes);
        if (!h->data) grace_trap("oom", "failed to allocate BinaryHeap buffer");
        grace_hint_hugepage(h->data, bytes);
        h->cap = cap;
    }
    return h;
}

GraceHeap *grace_heap_new(void) { return grace_heap_with_capacity(0); }

void grace_heap_push(GraceHeap *h, int64_t x) {
    if (__builtin_expect(h->len >= h->cap, 0)) {
        int64_t ncap = h->cap == 0 ? 16 : h->cap * 2;
        int64_t *nd = (int64_t *)realloc(h->data, (size_t)ncap * sizeof(int64_t));
        if (!nd) grace_trap("oom", "failed to grow BinaryHeap");
        h->data = nd;
        h->cap = ncap;
    }
    int64_t *d = h->data;
    int64_t i = h->len++;
    while (i > 0) {
        int64_t p = (i - 1) >> 2;
        int64_t pv = d[p];
        if (pv >= x) break;
        d[i] = pv;
        i = p;
    }
    d[i] = x;
}

int64_t grace_heap_pop(GraceHeap *h) {
    if (__builtin_expect(!h || h->len <= 0, 0)) return 0;
    int64_t *d = h->data;
    int64_t top = d[0];
    int64_t n = --h->len;
    if (__builtin_expect(n == 0, 0)) return top;
    int64_t x = d[n];
    int64_t i = 0;
    int64_t limit = (n - 1) >> 2;
    /* 4-ary Prefetched Bottom-Up Floyd Sift: branchless 4-way tournament + 2-level grandchild prefetch */
    while (i < limit) {
        int64_t c0 = (i << 2) + 1;
        int64_t gc = (c0 << 2) + 1;
        if (gc < n) {
            __builtin_prefetch(&d[gc], 0, 3);
            __builtin_prefetch(&d[gc + 8], 0, 3);
        }
        int64_t v0 = d[c0];
        int64_t v1 = d[c0 + 1];
        int64_t v2 = d[c0 + 2];
        int64_t v3 = d[c0 + 3];
        int64_t b01 = (v1 > v0) ? (c0 + 1) : c0;
        int64_t m01 = (v1 > v0) ? v1 : v0;
        int64_t b23 = (v3 > v2) ? (c0 + 3) : (c0 + 2);
        int64_t m23 = (v3 > v2) ? v3 : v2;
        int64_t best = (m23 > m01) ? b23 : b01;
        int64_t mv = (m23 > m01) ? m23 : m01;
        d[i] = mv;
        i = best;
    }
    int64_t c0 = (i << 2) + 1;
    if (c0 < n) {
        int64_t best = c0;
        int64_t best_v = d[c0];
        for (int64_t c = c0 + 1; c < n; c++) {
            if (d[c] > best_v) {
                best_v = d[c];
                best = c;
            }
        }
        d[i] = best_v;
        i = best;
    }
    while (i > 0) {
        int64_t p = (i - 1) >> 2;
        int64_t pv = d[p];
        if (pv >= x) break;
        d[i] = pv;
        i = p;
    }
    d[i] = x;
    return top;
}

int64_t grace_heap_peek(GraceHeap *h) { return (h && h->len > 0) ? h->data[0] : 0; }
int64_t grace_heap_len(GraceHeap *h) { return h ? h->len : 0; }
void grace_heap_clear(GraceHeap *h) { if (h) h->len = 0; }
void grace_heap_free(GraceHeap *h) { if (!h) return; free(h->data); free(h); }

/* ---------- Math, Bits, Xoshiro256++ PRNG, AtomicI64 ---------- */

int64_t grace_math_popcnt(int64_t x) { return (int64_t)__builtin_popcountll((uint64_t)x); }
int64_t grace_math_clz(int64_t x) { return x == 0 ? 64 : (int64_t)__builtin_clzll((uint64_t)x); }
int64_t grace_math_ctz(int64_t x) { return x == 0 ? 64 : (int64_t)__builtin_ctzll((uint64_t)x); }

int64_t grace_math_rotl(int64_t x, int64_t k) {
    uint64_t u = (uint64_t)x;
    unsigned r = (unsigned)k & 63u;
    return (int64_t)(r == 0 ? u : ((u << r) | (u >> (64u - r))));
}

int64_t grace_math_rotr(int64_t x, int64_t k) {
    uint64_t u = (uint64_t)x;
    unsigned r = (unsigned)k & 63u;
    return (int64_t)(r == 0 ? u : ((u >> r) | (u << (64u - r))));
}

int64_t grace_math_saturating_add(int64_t a, int64_t b) {
    int64_t out;
    if (__builtin_add_overflow(a, b, &out)) {
        return a >= 0 ? INT64_MAX : INT64_MIN;
    }
    return out;
}

int64_t grace_math_saturating_sub(int64_t a, int64_t b) {
    int64_t out;
    if (__builtin_sub_overflow(a, b, &out)) {
        return a >= 0 ? INT64_MAX : INT64_MIN;
    }
    return out;
}

int64_t grace_bits_zigzag_decode(int64_t z) {
    uint64_t u = (uint64_t)z;
    return (int64_t)((u >> 1) ^ (uint64_t)-(int64_t)(u & 1ULL));
}

int64_t grace_bits_varint_len(int64_t v) {
    uint64_t u = (uint64_t)v;
    int64_t n = 1;
    while (u >= 0x80ULL) { u >>= 7; n++; }
    return n;
}

int64_t grace_bits_bswap64(int64_t x) { return (int64_t)__builtin_bswap64((uint64_t)x); }
int64_t grace_bits_bswap32(int64_t x) { return (int64_t)__builtin_bswap32((uint32_t)x); }

int64_t grace_rand_splitmix64(int64_t x) {
    uint64_t z = (uint64_t)x + 0x9E3779B97F4A7C15ULL;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return (int64_t)(z ^ (z >> 31));
}

typedef struct { uint64_t s[4]; } GraceRng;

static inline uint64_t xoshiro_rotl(uint64_t x, int k) {
    return (x << k) | (x >> (64 - k));
}

GraceRng *grace_rng_seeded(int64_t seed) {
    GraceRng *r = (GraceRng *)malloc(sizeof(GraceRng));
    if (!r) grace_trap("oom", "failed to allocate Rng");
    uint64_t st = (uint64_t)seed;
    for (int i = 0; i < 4; i++) {
        st += 0x9E3779B97F4A7C15ULL;
        uint64_t z = st;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
        r->s[i] = z ^ (z >> 31);
    }
    return r;
}

static inline uint64_t grace_rng_next_u64_raw(GraceRng *r) {
    uint64_t res = xoshiro_rotl(r->s[0] + r->s[3], 23) + r->s[0];
    uint64_t t = r->s[1] << 17;
    r->s[2] ^= r->s[0];
    r->s[3] ^= r->s[1];
    r->s[1] ^= r->s[2];
    r->s[0] ^= r->s[3];
    r->s[2] ^= t;
    r->s[3] = xoshiro_rotl(r->s[3], 45);
    return res;
}

int64_t grace_rng_next_i64(GraceRng *r) {
    return (int64_t)grace_rng_next_u64_raw(r);
}

int64_t grace_rng_range(GraceRng *r, int64_t lo, int64_t hi) {
    if (hi <= lo) return lo;
    uint64_t span = (uint64_t)(hi - lo);
    /* Lemire's fast unbiased range reduction */
    __uint128_t m = (__uint128_t)grace_rng_next_u64_raw(r) * (__uint128_t)span;
    uint64_t l = (uint64_t)m;
    if (l < span) {
        uint64_t t = (uint64_t)(0ULL - span) % span;
        while (l < t) {
            m = (__uint128_t)grace_rng_next_u64_raw(r) * (__uint128_t)span;
            l = (uint64_t)m;
        }
    }
    return lo + (int64_t)(m >> 64);
}

void grace_rng_fill_bytes(GraceRng *r, GraceBytes *b) {
    if (!r || !b || b->len <= 0) return;
    int64_t i = 0;
    for (; i + 8 <= b->len; i += 8) {
        uint64_t v = grace_rng_next_u64_raw(r);
        memcpy(b->data + i, &v, 8);
    }
    if (i < b->len) {
        uint64_t v = grace_rng_next_u64_raw(r);
        memcpy(b->data + i, &v, (size_t)(b->len - i));
    }
}

void grace_rng_free(GraceRng *r) { free(r); }

typedef struct { _Atomic int64_t val; } GraceAtomicI64;

GraceAtomicI64 *grace_atomic_new(int64_t v) {
    GraceAtomicI64 *a = (GraceAtomicI64 *)malloc(sizeof(GraceAtomicI64));
    if (!a) grace_trap("oom", "failed to allocate AtomicI64");
    atomic_init(&a->val, v);
    return a;
}
int64_t grace_atomic_load(GraceAtomicI64 *a) { return atomic_load_explicit(&a->val, memory_order_acquire); }
void grace_atomic_store(GraceAtomicI64 *a, int64_t v) { atomic_store_explicit(&a->val, v, memory_order_release); }
int64_t grace_atomic_fetch_add(GraceAtomicI64 *a, int64_t d) { return atomic_fetch_add_explicit(&a->val, d, memory_order_acq_rel); }
int64_t grace_atomic_fetch_sub(GraceAtomicI64 *a, int64_t d) { return atomic_fetch_sub_explicit(&a->val, d, memory_order_acq_rel); }
int64_t grace_atomic_cas(GraceAtomicI64 *a, int64_t exp, int64_t desired) {
    int64_t e = exp;
    return atomic_compare_exchange_strong_explicit(&a->val, &e, desired, memory_order_acq_rel, memory_order_acquire) ? 1 : 0;
}
void grace_atomic_free(GraceAtomicI64 *a) { free(a); }

/* ---------- Chained-Slab Bump Arena (Inline Fast-Path Cursors) ---------- */

typedef struct GraceArenaSlab {
    struct GraceArenaSlab *next;
    uint8_t *buf;
    int64_t cap;
} GraceArenaSlab;

typedef struct GraceArena {
    struct GraceArena *parent;
    GraceArenaSlab *slabs;
    uint8_t *saved_cur;
    uint8_t *saved_end;
    int64_t next_slab_cap;
} GraceArena;

uint8_t *g_arena_cur = NULL;
uint8_t *g_arena_end = NULL;
static GraceArena *g_arena_top = NULL;

GraceArena *grace_arena_new(void) {
    GraceArena *a = (GraceArena *)calloc(1, sizeof(GraceArena));
    if (!a) grace_trap("oom", "failed to allocate Arena");
    a->next_slab_cap = 4096;
    return a;
}

static void grace_arena_add_slab(GraceArena *a, int64_t min_bytes) {
    int64_t cap = a->next_slab_cap;
    if (cap < min_bytes) cap = min_bytes;
    GraceArenaSlab *s = (GraceArenaSlab *)malloc(sizeof(GraceArenaSlab));
    uint8_t *buf = (uint8_t *)malloc((size_t)cap);
    if (!s || !buf) grace_trap("oom", "failed to allocate Arena slab");
    s->buf = buf;
    s->cap = cap;
    s->next = a->slabs;
    a->slabs = s;
    g_arena_cur = buf;
    g_arena_end = buf + cap;
    if (a->next_slab_cap < 4194304) a->next_slab_cap *= 2;
}

void grace_arena_push(void) {
    GraceArena *a = grace_arena_new();
    a->parent = g_arena_top;
    a->saved_cur = g_arena_cur;
    a->saved_end = g_arena_end;
    g_arena_top = a;
    g_arena_cur = NULL;
    g_arena_end = NULL;
}

void grace_arena_free(GraceArena *a) {
    if (!a) return;
    GraceArenaSlab *s = a->slabs;
    while (s) {
        GraceArenaSlab *nxt = s->next;
        free(s->buf);
        free(s);
        s = nxt;
    }
    free(a);
}

void grace_arena_pop(void) {
    GraceArena *a = g_arena_top;
    if (!a) return;
    g_arena_top = a->parent;
    g_arena_cur = a->saved_cur;
    g_arena_end = a->saved_end;
    grace_arena_free(a);
}

void *grace_arena_alloc(GraceArena *a, int64_t bytes) {
    int64_t aligned = (bytes + 7) & ~7LL;
    if (a == g_arena_top && g_arena_cur && g_arena_cur + aligned <= g_arena_end) {
        void *p = g_arena_cur;
        g_arena_cur += aligned;
        return p;
    }
    if (!a) return malloc((size_t)aligned);
    grace_arena_add_slab(a, aligned);
    void *p = g_arena_cur;
    g_arena_cur += aligned;
    return p;
}

__attribute__((noinline, cold))
void *grace_alloc_struct_slow(int64_t bytes) {
    int64_t aligned = (bytes + 7) & ~7LL;
    if (g_arena_top) {
        grace_arena_add_slab(g_arena_top, aligned);
        void *p = g_arena_cur;
        g_arena_cur += aligned;
        return p;
    }
    void *p = malloc((size_t)aligned);
    if (!p) grace_trap("oom", "failed to allocate struct");
    return p;
}

/* ---------- Native Deterministic Discrete-Event Fiber Runtime ---------- */

static int64_t g_sim_now_ns = 0;
static int g_sim_active = 0;

void grace_sim_enter(int64_t seed) { (void)seed; g_sim_now_ns = 0; g_sim_active = 1; }
void grace_sim_leave(void) { g_sim_active = 0; }
int64_t grace_clock_now_ns(void) { return g_sim_now_ns; }

typedef int64_t (*GraceFiberFn)(void);

#if defined(__wasm__)

void grace_task_sleep_ns(int64_t dur_ns) {
    if (g_sim_active) g_sim_now_ns += dur_ns;
}

int64_t grace_sim_race2(GraceFiberFn fn0, GraceFiberFn fn1) {
    (void)fn1;
    return fn0 ? fn0() : 0;
}

#elif defined(__linux__) && defined(__GLIBC__)

typedef struct {
    ucontext_t ctx;
    ucontext_t *sched_ctx;
    GraceFiberFn fn;
    int64_t wake_ns;
    int64_t result;
    int done;
    int sleeping;
    int cancelled;
    uint8_t *stack;
} GraceFiber;

static GraceFiber *g_cur_fiber = NULL;

static void fiber_trampoline(void) {
    GraceFiber *f = g_cur_fiber;
    f->result = f->fn();
    f->done = 1;
    setcontext(f->sched_ctx);
}

void grace_task_sleep_ns(int64_t dur_ns) {
    if (g_cur_fiber) {
        g_cur_fiber->wake_ns = g_sim_now_ns + dur_ns;
        g_cur_fiber->sleeping = 1;
        swapcontext(&g_cur_fiber->ctx, g_cur_fiber->sched_ctx);
    } else if (g_sim_active) {
        g_sim_now_ns += dur_ns;
    }
}

int64_t grace_sim_race2(GraceFiberFn fn0, GraceFiberFn fn1) {
    const size_t STACK_SZ = 65536;
    ucontext_t sched_ctx;
    GraceFiber fibers[2];
    memset(fibers, 0, sizeof(fibers));
    for (int i = 0; i < 2; i++) {
        fibers[i].stack = (uint8_t *)malloc(STACK_SZ);
        fibers[i].sched_ctx = &sched_ctx;
        fibers[i].fn = (i == 0) ? fn0 : fn1;
        fibers[i].wake_ns = g_sim_now_ns;
        getcontext(&fibers[i].ctx);
        fibers[i].ctx.uc_stack.ss_sp = fibers[i].stack;
        fibers[i].ctx.uc_stack.ss_size = STACK_SZ;
        fibers[i].ctx.uc_link = &sched_ctx;
        makecontext(&fibers[i].ctx, fiber_trampoline, 0);
    }
    int64_t winner_val = 0;
    int finished = 0;
    while (!finished) {
        int stepped = 0;
        for (int i = 0; i < 2; i++) {
            if (!fibers[i].done && !fibers[i].sleeping) {
                g_cur_fiber = &fibers[i];
                swapcontext(&sched_ctx, &fibers[i].ctx);
                g_cur_fiber = NULL;
                stepped = 1;
                if (fibers[i].done) {
                    winner_val = fibers[i].result;
                    finished = 1;
                    break;
                }
            }
        }
        if (finished) break;
        if (!stepped) {
            int best = (fibers[0].wake_ns <= fibers[1].wake_ns) ? 0 : 1;
            g_sim_now_ns = fibers[best].wake_ns;
            fibers[best].sleeping = 0;
        }
    }
    for (int i = 0; i < 2; i++) free(fibers[i].stack);
    return winner_val;
}

#elif defined(_WIN32)

/* Native Win32 user-space cooperative fiber scheduler (zero thread overhead!) */
typedef struct {
    LPVOID fiber;
    LPVOID sched_fiber;
    GraceFiberFn fn;
    int64_t wake_ns;
    int64_t result;
    int done;
    int sleeping;
} GraceFiber;

static GraceFiber *g_cur_fiber = NULL;

static VOID WINAPI grace_win_fiber_trampoline(LPVOID arg) {
    GraceFiber *f = (GraceFiber *)arg;
    f->result = f->fn();
    f->done = 1;
    SwitchToFiber(f->sched_fiber);
}

void grace_task_sleep_ns(int64_t dur_ns) {
    if (g_cur_fiber) {
        g_cur_fiber->wake_ns = g_sim_now_ns + dur_ns;
        g_cur_fiber->sleeping = 1;
        SwitchToFiber(g_cur_fiber->sched_fiber);
    } else if (g_sim_active) {
        g_sim_now_ns += dur_ns;
    }
}

int64_t grace_sim_race2(GraceFiberFn fn0, GraceFiberFn fn1) {
    int converted = 0;
    LPVOID sched = NULL;
    if (IsThreadAFiber()) {
        sched = GetCurrentFiber();
    } else {
        sched = ConvertThreadToFiber(NULL);
        converted = 1;
    }
    GraceFiber fibers[2];
    memset(fibers, 0, sizeof(fibers));
    for (int i = 0; i < 2; i++) {
        fibers[i].sched_fiber = sched;
        fibers[i].fn = (i == 0) ? fn0 : fn1;
        fibers[i].wake_ns = g_sim_now_ns;
        fibers[i].fiber = CreateFiber(65536, grace_win_fiber_trampoline, &fibers[i]);
    }
    int64_t winner_val = 0;
    int finished = 0;
    while (!finished) {
        int stepped = 0;
        for (int i = 0; i < 2; i++) {
            if (!fibers[i].done && !fibers[i].sleeping && fibers[i].fiber) {
                g_cur_fiber = &fibers[i];
                SwitchToFiber(fibers[i].fiber);
                g_cur_fiber = NULL;
                stepped = 1;
                if (fibers[i].done) {
                    winner_val = fibers[i].result;
                    finished = 1;
                    break;
                }
            }
        }
        if (finished) break;
        if (!stepped) {
            int best = (fibers[0].wake_ns <= fibers[1].wake_ns) ? 0 : 1;
            g_sim_now_ns = fibers[best].wake_ns;
            fibers[best].sleeping = 0;
        }
    }
    for (int i = 0; i < 2; i++) {
        if (fibers[i].fiber) DeleteFiber(fibers[i].fiber);
    }
    if (converted) ConvertFiberToThread();
    return winner_val;
}

#else

/* Portable lockstep cooperative fiber scheduler (macOS arm64/x86_64, musl Linux, BSD) */
typedef struct {
    pthread_t thread;
    pthread_mutex_t *mu;
    pthread_cond_t *cv;
    int *turn;
    int id;
    GraceFiberFn fn;
    int64_t wake_ns;
    int64_t result;
    int done;
    int sleeping;
    int cancelled;
    jmp_buf cancel_jmp;
} GraceFiber;

static GraceFiber *g_cur_fiber = NULL;

static void *fiber_thread_entry(void *arg) {
    GraceFiber *volatile f = (GraceFiber *)arg;
    pthread_mutex_lock(f->mu);
    while (*f->turn != f->id && !f->cancelled) {
        pthread_cond_wait(f->cv, f->mu);
    }
    if (!f->cancelled) {
        g_cur_fiber = (GraceFiber *)f;
        if (setjmp(f->cancel_jmp) == 0) {
            pthread_mutex_unlock(f->mu);
            int64_t res = f->fn();
            pthread_mutex_lock(f->mu);
            f->result = res;
            f->done = 1;
        }
        g_cur_fiber = NULL;
        *f->turn = -1;
        pthread_cond_broadcast(f->cv);
    }
    pthread_mutex_unlock(f->mu);
    return NULL;
}

void grace_task_sleep_ns(int64_t dur_ns) {
    if (g_cur_fiber) {
        GraceFiber *f = g_cur_fiber;
        pthread_mutex_lock(f->mu);
        f->wake_ns = g_sim_now_ns + dur_ns;
        f->sleeping = 1;
        g_cur_fiber = NULL;
        *f->turn = -1;
        pthread_cond_broadcast(f->cv);
        while (*f->turn != f->id && !f->cancelled) {
            pthread_cond_wait(f->cv, f->mu);
        }
        if (f->cancelled) {
            longjmp(f->cancel_jmp, 1);
        }
        g_cur_fiber = f;
        pthread_mutex_unlock(f->mu);
    } else if (g_sim_active) {
        g_sim_now_ns += dur_ns;
    }
}

int64_t grace_sim_race2(GraceFiberFn fn0, GraceFiberFn fn1) {
    pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
    int turn = -1;
    GraceFiber fibers[2];
    memset(fibers, 0, sizeof(fibers));
    for (int i = 0; i < 2; i++) {
        fibers[i].mu = &mu;
        fibers[i].cv = &cv;
        fibers[i].turn = &turn;
        fibers[i].id = i;
        fibers[i].fn = (i == 0) ? fn0 : fn1;
        fibers[i].wake_ns = g_sim_now_ns;
        pthread_create(&fibers[i].thread, NULL, fiber_thread_entry, &fibers[i]);
    }
    int64_t winner_val = 0;
    int finished = 0;
    pthread_mutex_lock(&mu);
    while (!finished) {
        int stepped = 0;
        for (int i = 0; i < 2; i++) {
            if (!fibers[i].done && !fibers[i].sleeping) {
                turn = i;
                pthread_cond_broadcast(&cv);
                while (turn != -1) {
                    pthread_cond_wait(&cv, &mu);
                }
                stepped = 1;
                if (fibers[i].done) {
                    winner_val = fibers[i].result;
                    finished = 1;
                    break;
                }
            }
        }
        if (finished) break;
        if (!stepped) {
            int best = (fibers[0].wake_ns <= fibers[1].wake_ns) ? 0 : 1;
            g_sim_now_ns = fibers[best].wake_ns;
            fibers[best].sleeping = 0;
        }
    }
    for (int i = 0; i < 2; i++) fibers[i].cancelled = 1;
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
    for (int i = 0; i < 2; i++) pthread_join(fibers[i].thread, NULL);
    pthread_mutex_destroy(&mu);
    pthread_cond_destroy(&cv);
    return winner_val;
}

#endif
