/* ==========================================================================
 * runtime/ui_core.c — Grace Native Cross-Platform UI Engine (`std.ui`)
 *
 * Platform-agnostic core powering Linux (GDK 4 / GTK 4 + GSK + WebKitGTK 6.0),
 * macOS (AppKit + QuartzCore + CoreText + WKWebView), and deterministic Headless mode:
 *   - Order-independent, zero-parsing `Style` & packed `Color` builder engine
 *     (with built-in hover/active/focus/dark/light overrides and per-frame sweep)
 *   - Multi-pass Flexbox + CSS Grid + ZStack + Absolute layout engine with intrinsic text measurement
 *   - Fine-grained reactive Signal & StrSignal dependency graph with batched dirty commits
 *   - Keyed / ID-based retained element reconciler (preserves native widgets, focus, scroll, animations)
 *   - Display-refresh spring physics + cubic-bezier easing animation engine
 *   - Front-to-back hit-testing, scroll physics, slider drag, keyboard & WebView IPC dispatch
 *   - Retained high-DPI 2D vector Canvas draw list (`UiCanvas`)
 *   - Deterministic headless runner, event simulator & JSON layout inspector for `grace test`
 * ========================================================================== */

#include <math.h>
#if !defined(_WIN32) && !defined(__wasm__)
#include <dlfcn.h>
#endif

/* ---------- Helpers for f64 <-> i64 bitcast ABI & math ---------- */

static inline double nui_bits_to_f64(int64_t bits) {
    double d = 0.0;
    memcpy(&d, &bits, sizeof(double));
    return d;
}

static inline int64_t nui_f64_to_bits(double d) {
    int64_t bits = 0;
    memcpy(&bits, &d, sizeof(double));
    return bits;
}

static inline double nui_clampd(double v, double lo, double hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline double nui_fmaxd(double a, double b) { return a > b ? a : b; }
static inline double nui_fmind(double a, double b) { return a < b ? a : b; }
static inline double nui_fabsd(double a) { return a < 0.0 ? -a : a; }

static char *nui_strdup(const char *s) {
    if (!s) {
        char *z = (char *)malloc(1);
        z[0] = '\0';
        return z;
    }
    size_t n = strlen(s);
    char *out = (char *)malloc(n + 1);
    memcpy(out, s, n + 1);
    return out;
}

static int nui_streq(const char *a, const char *b) {
    if (!a) a = "";
    if (!b) b = "";
    return strcmp(a, b) == 0;
}

static int nui_starts_with(const char *s, const char *pfx) {
    if (!s || !pfx) return 0;
    size_t n = strlen(pfx);
    return strncmp(s, pfx, n) == 0;
}

/* ---------- GraceClosure safe invocation helpers ---------- */

typedef int64_t (*NuiFn0)(void *env);
typedef int64_t (*NuiFn1)(void *env, int64_t a0);

static int64_t nui_call_closure0(GraceClosure *cl) {
    if (!cl || !cl->fn) return 0;
    return ((NuiFn0)cl->fn)(cl->env);
}

static int64_t nui_call_closure1(GraceClosure *cl, int64_t a0) {
    if (!cl || !cl->fn) return 0;
    return ((NuiFn1)cl->fn)(cl->env, a0);
}

static int64_t nui_call_fn_prop(GraceUiNode *node, const char *key, int64_t a0) {
    if (!node || !key) return 0;
    for (int64_t i = 0; i < node->fn_prop_len; i++) {
        if (strcmp(node->fn_props[i].key, key) == 0) {
            GraceClosure *cl = node->fn_props[i].closure;
            if (!cl || !cl->fn) return 0;
            if (node->fn_props[i].arity <= 0) return nui_call_closure0(cl);
            return nui_call_closure1(cl, a0);
        }
    }
    return 0;
}

static int nui_has_fn_prop(GraceUiNode *node, const char *key) {
    if (!node || !key) return 0;
    for (int64_t i = 0; i < node->fn_prop_len; i++) {
        if (strcmp(node->fn_props[i].key, key) == 0 && node->fn_props[i].closure) return 1;
    }
    return 0;
}

/* ---------- Packed Color Engine (`Color`) ---------- */

typedef struct NuiColor {
    float r, g, b, a;
    int set;
} NuiColor;

static inline NuiColor nui_rgba_f(float r, float g, float b, float a) {
    NuiColor c = { r, g, b, a, 1 };
    return c;
}

static inline NuiColor nui_hex_u32(uint32_t rgb, float a) {
    NuiColor c;
    c.r = (float)((rgb >> 16) & 0xFF) / 255.0f;
    c.g = (float)((rgb >> 8) & 0xFF) / 255.0f;
    c.b = (float)(rgb & 0xFF) / 255.0f;
    c.a = a;
    c.set = 1;
    return c;
}

/* Packed Color in int64_t: bit 32 = set flag, bits 24..31 = R, 16..23 = G, 8..15 = B, 0..7 = A */
static inline int64_t nui_color_pack_u8(int r, int g, int b, int a) {
    if (r < 0) r = 0; else if (r > 255) r = 255;
    if (g < 0) g = 0; else if (g > 255) g = 255;
    if (b < 0) b = 0; else if (b > 255) b = 255;
    if (a < 0) a = 0; else if (a > 255) a = 255;
    uint64_t v = ((uint64_t)1 << 32) | ((uint64_t)r << 24) | ((uint64_t)g << 16) | ((uint64_t)b << 8) | (uint64_t)a;
    return (int64_t)v;
}

static inline NuiColor nui_color_unpack(int64_t packed) {
    uint64_t v = (uint64_t)packed;
    if ((v & ((uint64_t)1 << 32)) == 0) {
        NuiColor empty = { 0.0f, 0.0f, 0.0f, 0.0f, 0 };
        return empty;
    }
    NuiColor c;
    c.r = (float)((v >> 24) & 0xFF) / 255.0f;
    c.g = (float)((v >> 16) & 0xFF) / 255.0f;
    c.b = (float)((v >> 8)  & 0xFF) / 255.0f;
    c.a = (float)(v & 0xFF) / 255.0f;
    c.set = 1;
    return c;
}

static int nui_hex_nibble(char ch) {
    if (ch >= '0' && ch <= '9') return ch - '0';
    if (ch >= 'a' && ch <= 'f') return 10 + (ch - 'a');
    if (ch >= 'A' && ch <= 'F') return 10 + (ch - 'A');
    return -1;
}

static int64_t nui_color_parse_str(const char *raw) {
    if (!raw) return 0;
    while (*raw == ' ' || *raw == '\t' || *raw == '\n' || *raw == '\r') raw++;
    if (!raw[0]) return 0;

    char buf[96];
    size_t len = strlen(raw);
    while (len > 0 && (raw[len - 1] == ' ' || raw[len - 1] == '\t' || raw[len - 1] == '\n' || raw[len - 1] == '\r')) {
        len--;
    }
    if (len == 0) return 0;
    if (len >= sizeof(buf)) len = sizeof(buf) - 1;
    memcpy(buf, raw, len);
    buf[len] = '\0';

    if (strcmp(buf, "transparent") == 0) return nui_color_pack_u8(0, 0, 0, 0);
    if (strcmp(buf, "white") == 0) return nui_color_pack_u8(255, 255, 255, 255);
    if (strcmp(buf, "black") == 0) return nui_color_pack_u8(0, 0, 0, 255);

    if (buf[0] == '#') {
        const char *h = buf + 1;
        size_t hl = strlen(h);
        if (hl == 3 || hl == 4) {
            int r = nui_hex_nibble(h[0]), g = nui_hex_nibble(h[1]), b = nui_hex_nibble(h[2]);
            int a = (hl == 4) ? nui_hex_nibble(h[3]) : 15;
            if (r >= 0 && g >= 0 && b >= 0 && a >= 0) {
                return nui_color_pack_u8(r * 17, g * 17, b * 17, a * 17);
            }
        } else if (hl == 6 || hl == 8) {
            int r0 = nui_hex_nibble(h[0]), r1 = nui_hex_nibble(h[1]);
            int g0 = nui_hex_nibble(h[2]), g1 = nui_hex_nibble(h[3]);
            int b0 = nui_hex_nibble(h[4]), b1 = nui_hex_nibble(h[5]);
            int a0 = (hl == 8) ? nui_hex_nibble(h[6]) : 15;
            int a1 = (hl == 8) ? nui_hex_nibble(h[7]) : 15;
            if (r0 >= 0 && r1 >= 0 && g0 >= 0 && g1 >= 0 && b0 >= 0 && b1 >= 0 && a0 >= 0 && a1 >= 0) {
                return nui_color_pack_u8((r0 << 4) | r1, (g0 << 4) | g1, (b0 << 4) | b1, (a0 << 4) | a1);
            }
        }
        return 0;
    }

    if (nui_starts_with(buf, "rgb(") || nui_starts_with(buf, "rgba(")) {
        const char *p = strchr(buf, '(');
        if (p) {
            double r = 0.0, g = 0.0, b = 0.0, a = 1.0;
            int cnt = sscanf(p + 1, " %lf , %lf , %lf , %lf", &r, &g, &b, &a);
            if (cnt >= 3) {
                int ai = (int)llround(nui_clampd(a, 0.0, 1.0) * 255.0);
                return nui_color_pack_u8((int)llround(r), (int)llround(g), (int)llround(b), ai);
            }
        }
    }
    return 0;
}

/* ---------- Style Model ---------- */

enum {
    NUI_DISPLAY_FLEX = 0,
    NUI_DISPLAY_GRID = 1,
    NUI_DISPLAY_NONE = 2
};

enum {
    NUI_DIR_COL   = 0,
    NUI_DIR_ROW   = 1,
    NUI_DIR_STACK = 2
};

enum {
    NUI_JUSTIFY_START   = 0,
    NUI_JUSTIFY_CENTER  = 1,
    NUI_JUSTIFY_END     = 2,
    NUI_JUSTIFY_BETWEEN = 3,
    NUI_JUSTIFY_AROUND  = 4,
    NUI_JUSTIFY_EVENLY  = 5
};

enum {
    NUI_ALIGN_STRETCH = 0,
    NUI_ALIGN_START   = 1,
    NUI_ALIGN_CENTER  = 2,
    NUI_ALIGN_END     = 3,
    NUI_ALIGN_AUTO    = 4
};

enum {
    NUI_DIM_AUTO = 0,
    NUI_DIM_PX   = 1,
    NUI_DIM_PCT  = 2
};

enum {
    NUI_OVERFLOW_VISIBLE = 0,
    NUI_OVERFLOW_HIDDEN  = 1,
    NUI_OVERFLOW_SCROLL  = 2
};

enum {
    NUI_POS_RELATIVE = 0,
    NUI_POS_ABSOLUTE = 1
};

enum {
    NUI_TEXT_LEFT   = 0,
    NUI_TEXT_CENTER = 1,
    NUI_TEXT_RIGHT  = 2
};

typedef struct NuiDim {
    int kind;
    double val;
} NuiDim;

typedef struct NuiStyle {
    int display;
    int dir;
    int wrap;
    int justify;
    int align_items;
    int align_self;
    int grid_cols;
    int position;
    int has_top, has_right, has_bottom, has_left;
    double top, right, bottom, left;
    int z_index;
    int overflow_x, overflow_y;
    int cursor_pointer;
    int pointer_none;

    double flex_grow;
    double flex_shrink;
    NuiDim flex_basis;

    NuiDim w, h, min_w, max_w, min_h, max_h;
    double pad[4];    /* top, right, bottom, left */
    double margin[4]; /* top, right, bottom, left */
    double gap_x, gap_y;

    NuiColor bg;
    NuiColor grad_from;
    NuiColor grad_to;
    double grad_angle;
    int has_grad;

    NuiColor border_color;
    double border_w[4]; /* top, right, bottom, left */
    double radius;
    int radius_full;

    int has_shadow;
    double shadow_x, shadow_y, shadow_blur, shadow_spread;
    NuiColor shadow_color;

    double opacity;
    double scale;
    double translate_x, translate_y;
    double rotate_deg;

    NuiColor color;
    double font_size;
    int font_size_set;
    int font_weight;
    int font_weight_set;
    int font_mono;
    int font_mono_set;
    int text_align;
    int text_align_set;
    double line_height;
    int truncate;

    double transition_ms;
    int use_spring;
    double spring_stiffness;
    double spring_damping;
} NuiStyle;

/* ---------- Immutable Order-Independent Style Builder (`Style`) ---------- */

enum {
    NUI_SB_HIDDEN        = 0,
    NUI_SB_DIR           = 1,
    NUI_SB_WRAP          = 2,
    NUI_SB_JUSTIFY       = 3,
    NUI_SB_ALIGN_ITEMS   = 4,
    NUI_SB_ALIGN_SELF    = 5,
    NUI_SB_POSITION      = 6,
    NUI_SB_TOP           = 7,
    NUI_SB_RIGHT         = 8,
    NUI_SB_BOTTOM        = 9,
    NUI_SB_LEFT          = 10,
    NUI_SB_Z_INDEX       = 11,
    NUI_SB_OVERFLOW      = 12,
    NUI_SB_CURSOR_PTR    = 13,
    NUI_SB_POINTER_NONE  = 14,
    NUI_SB_FLEX_GROW     = 15,
    NUI_SB_FLEX_SHRINK   = 16,
    NUI_SB_FLEX_BASIS    = 17,
    NUI_SB_W             = 18,
    NUI_SB_H             = 19,
    NUI_SB_MIN_W         = 20,
    NUI_SB_MAX_W         = 21,
    NUI_SB_MIN_H         = 22,
    NUI_SB_MAX_H         = 23,
    NUI_SB_PT            = 24,
    NUI_SB_PR            = 25,
    NUI_SB_PB            = 26,
    NUI_SB_PL            = 27,
    NUI_SB_MT            = 28,
    NUI_SB_MR            = 29,
    NUI_SB_MB            = 30,
    NUI_SB_ML            = 31,
    NUI_SB_GAP_X         = 32,
    NUI_SB_GAP_Y         = 33,
    NUI_SB_BG            = 34,
    NUI_SB_GRAD          = 35,
    NUI_SB_COLOR         = 36,
    NUI_SB_RADIUS        = 37,
    NUI_SB_BORDER_T      = 38,
    NUI_SB_BORDER_R      = 39,
    NUI_SB_BORDER_B      = 40,
    NUI_SB_BORDER_L      = 41,
    NUI_SB_BORDER_COLOR  = 42,
    NUI_SB_SHADOW        = 43,
    NUI_SB_FONT_SIZE     = 44,
    NUI_SB_FONT_WEIGHT   = 45,
    NUI_SB_FONT_MONO     = 46,
    NUI_SB_TEXT_ALIGN    = 47,
    NUI_SB_TRUNCATE      = 48,
    NUI_SB_OPACITY       = 49,
    NUI_SB_SCALE         = 50,
    NUI_SB_TRANSLATE     = 51,
    NUI_SB_ROTATE        = 52,
    NUI_SB_TRANSITION    = 53,
    NUI_SB_SPRING        = 54
};

#define NUI_SM(b) ((uint64_t)1ULL << (b))

enum {
    NUI_ST_HOVER        = 0,
    NUI_ST_ACTIVE       = 1,
    NUI_ST_FOCUS        = 2,
    NUI_ST_DARK         = 3,
    NUI_ST_LIGHT        = 4,
    NUI_ST_DARK_HOVER   = 5,
    NUI_ST_DARK_ACTIVE  = 6,
    NUI_ST_DARK_FOCUS   = 7,
    NUI_ST_LIGHT_HOVER  = 8,
    NUI_ST_LIGHT_ACTIVE = 9,
    NUI_ST_LIGHT_FOCUS  = 10,
    NUI_ST_COUNT        = 11
};

typedef struct NuiStyleBase {
    uint64_t mask;
    uint8_t hidden;
    uint8_t dir;
    uint8_t wrap;
    uint8_t justify;
    uint8_t align_items;
    uint8_t align_self;
    uint8_t position;
    uint8_t overflow_mode;
    uint8_t cursor_pointer;
    uint8_t pointer_none;
    uint8_t radius_full;
    uint8_t shadow_mode; /* 0=none, 1=sm, 2=md, 3=lg, 4=custom */
    uint8_t font_mono;
    uint8_t text_align;
    uint8_t truncate;
    uint8_t use_spring;
    int32_t z_index;
    int32_t font_weight;

    uint8_t flex_basis_kind;
    uint8_t w_kind, h_kind, min_w_kind, max_w_kind, min_h_kind, max_h_kind;
    float flex_grow, flex_shrink, flex_basis_val;
    float w_val, h_val, min_w_val, max_w_val, min_h_val, max_h_val;
    float top, right, bottom, left;
    float pad[4];
    float margin[4];
    float gap_x, gap_y;
    float grad_angle;
    float border_w[4];
    float radius;
    float shadow_x, shadow_y, shadow_blur;
    float font_size;
    float opacity;
    float scale;
    float translate_x, translate_y;
    float rotate_deg;
    float transition_ms;
    float spring_stiffness, spring_damping;

    int64_t bg;
    int64_t grad_from;
    int64_t grad_to;
    int64_t color;
    int64_t border_color;
    int64_t shadow_color;
} NuiStyleBase;

typedef struct NuiStyleSpec {
    NuiStyleBase base;
    NuiStyleBase *states[NUI_ST_COUNT];
} NuiStyleSpec;

static void nui_style_spec_destroy(NuiStyleSpec *spec) {
    if (!spec) return;
    for (int i = 0; i < NUI_ST_COUNT; i++) {
        free(spec->states[i]);
        spec->states[i] = NULL;
    }
    spec->base.mask = 0;
}

static void nui_style_spec_copy_into(NuiStyleSpec *dst, const NuiStyleSpec *src) {
    nui_style_spec_destroy(dst);
    if (!src) {
        memset(dst, 0, sizeof(*dst));
        return;
    }
    dst->base = src->base;
    for (int i = 0; i < NUI_ST_COUNT; i++) {
        if (src->states[i]) {
            dst->states[i] = (NuiStyleBase *)malloc(sizeof(NuiStyleBase));
            *dst->states[i] = *src->states[i];
        } else {
            dst->states[i] = NULL;
        }
    }
}

static void nui_style_base_merge(NuiStyleBase *dst, const NuiStyleBase *src) {
    if (!dst || !src || src->mask == 0) return;
    uint64_t m = src->mask;
    if (m & NUI_SM(NUI_SB_HIDDEN))       dst->hidden = src->hidden;
    if (m & NUI_SM(NUI_SB_DIR))          dst->dir = src->dir;
    if (m & NUI_SM(NUI_SB_WRAP))         dst->wrap = src->wrap;
    if (m & NUI_SM(NUI_SB_JUSTIFY))      dst->justify = src->justify;
    if (m & NUI_SM(NUI_SB_ALIGN_ITEMS))  dst->align_items = src->align_items;
    if (m & NUI_SM(NUI_SB_ALIGN_SELF))   dst->align_self = src->align_self;
    if (m & NUI_SM(NUI_SB_POSITION))     dst->position = src->position;
    if (m & NUI_SM(NUI_SB_TOP))          dst->top = src->top;
    if (m & NUI_SM(NUI_SB_RIGHT))        dst->right = src->right;
    if (m & NUI_SM(NUI_SB_BOTTOM))       dst->bottom = src->bottom;
    if (m & NUI_SM(NUI_SB_LEFT))         dst->left = src->left;
    if (m & NUI_SM(NUI_SB_Z_INDEX))      dst->z_index = src->z_index;
    if (m & NUI_SM(NUI_SB_OVERFLOW))     dst->overflow_mode = src->overflow_mode;
    if (m & NUI_SM(NUI_SB_CURSOR_PTR))   dst->cursor_pointer = src->cursor_pointer;
    if (m & NUI_SM(NUI_SB_POINTER_NONE)) dst->pointer_none = src->pointer_none;
    if (m & NUI_SM(NUI_SB_FLEX_GROW))    dst->flex_grow = src->flex_grow;
    if (m & NUI_SM(NUI_SB_FLEX_SHRINK))  dst->flex_shrink = src->flex_shrink;
    if (m & NUI_SM(NUI_SB_FLEX_BASIS))   { dst->flex_basis_kind = src->flex_basis_kind; dst->flex_basis_val = src->flex_basis_val; }
    if (m & NUI_SM(NUI_SB_W))            { dst->w_kind = src->w_kind; dst->w_val = src->w_val; }
    if (m & NUI_SM(NUI_SB_H))            { dst->h_kind = src->h_kind; dst->h_val = src->h_val; }
    if (m & NUI_SM(NUI_SB_MIN_W))        { dst->min_w_kind = src->min_w_kind; dst->min_w_val = src->min_w_val; }
    if (m & NUI_SM(NUI_SB_MAX_W))        { dst->max_w_kind = src->max_w_kind; dst->max_w_val = src->max_w_val; }
    if (m & NUI_SM(NUI_SB_MIN_H))        { dst->min_h_kind = src->min_h_kind; dst->min_h_val = src->min_h_val; }
    if (m & NUI_SM(NUI_SB_MAX_H))        { dst->max_h_kind = src->max_h_kind; dst->max_h_val = src->max_h_val; }
    if (m & NUI_SM(NUI_SB_PT))           dst->pad[0] = src->pad[0];
    if (m & NUI_SM(NUI_SB_PR))           dst->pad[1] = src->pad[1];
    if (m & NUI_SM(NUI_SB_PB))           dst->pad[2] = src->pad[2];
    if (m & NUI_SM(NUI_SB_PL))           dst->pad[3] = src->pad[3];
    if (m & NUI_SM(NUI_SB_MT))           dst->margin[0] = src->margin[0];
    if (m & NUI_SM(NUI_SB_MR))           dst->margin[1] = src->margin[1];
    if (m & NUI_SM(NUI_SB_MB))           dst->margin[2] = src->margin[2];
    if (m & NUI_SM(NUI_SB_ML))           dst->margin[3] = src->margin[3];
    if (m & NUI_SM(NUI_SB_GAP_X))        dst->gap_x = src->gap_x;
    if (m & NUI_SM(NUI_SB_GAP_Y))        dst->gap_y = src->gap_y;
    if (m & NUI_SM(NUI_SB_BG))           { dst->bg = src->bg; dst->mask &= ~NUI_SM(NUI_SB_GRAD); }
    if (m & NUI_SM(NUI_SB_GRAD))         { dst->grad_angle = src->grad_angle; dst->grad_from = src->grad_from; dst->grad_to = src->grad_to; dst->mask &= ~NUI_SM(NUI_SB_BG); }
    if (m & NUI_SM(NUI_SB_COLOR))        dst->color = src->color;
    if (m & NUI_SM(NUI_SB_RADIUS))       { dst->radius = src->radius; dst->radius_full = src->radius_full; }
    if (m & NUI_SM(NUI_SB_BORDER_T))     dst->border_w[0] = src->border_w[0];
    if (m & NUI_SM(NUI_SB_BORDER_R))     dst->border_w[1] = src->border_w[1];
    if (m & NUI_SM(NUI_SB_BORDER_B))     dst->border_w[2] = src->border_w[2];
    if (m & NUI_SM(NUI_SB_BORDER_L))     dst->border_w[3] = src->border_w[3];
    if (m & NUI_SM(NUI_SB_BORDER_COLOR)) dst->border_color = src->border_color;
    if (m & NUI_SM(NUI_SB_SHADOW))       { dst->shadow_mode = src->shadow_mode; dst->shadow_x = src->shadow_x; dst->shadow_y = src->shadow_y; dst->shadow_blur = src->shadow_blur; dst->shadow_color = src->shadow_color; }
    if (m & NUI_SM(NUI_SB_FONT_SIZE))    dst->font_size = src->font_size;
    if (m & NUI_SM(NUI_SB_FONT_WEIGHT))  dst->font_weight = src->font_weight;
    if (m & NUI_SM(NUI_SB_FONT_MONO))    dst->font_mono = src->font_mono;
    if (m & NUI_SM(NUI_SB_TEXT_ALIGN))   dst->text_align = src->text_align;
    if (m & NUI_SM(NUI_SB_TRUNCATE))     dst->truncate = src->truncate;
    if (m & NUI_SM(NUI_SB_OPACITY))      dst->opacity = src->opacity;
    if (m & NUI_SM(NUI_SB_SCALE))        dst->scale = src->scale;
    if (m & NUI_SM(NUI_SB_TRANSLATE))    { dst->translate_x = src->translate_x; dst->translate_y = src->translate_y; }
    if (m & NUI_SM(NUI_SB_ROTATE))       dst->rotate_deg = src->rotate_deg;
    if (m & NUI_SM(NUI_SB_TRANSITION))   dst->transition_ms = src->transition_ms;
    if (m & NUI_SM(NUI_SB_SPRING))       { dst->use_spring = src->use_spring; dst->spring_stiffness = src->spring_stiffness; dst->spring_damping = src->spring_damping; }
    dst->mask |= m;
}

typedef enum NuiKind {
    NUI_KIND_BOX = 0,
    NUI_KIND_TEXT,
    NUI_KIND_BUTTON,
    NUI_KIND_SCROLL,
    NUI_KIND_INPUT,
    NUI_KIND_TEXTAREA,
    NUI_KIND_CHECKBOX,
    NUI_KIND_SWITCH,
    NUI_KIND_SLIDER,
    NUI_KIND_PROGRESS,
    NUI_KIND_IMAGE,
    NUI_KIND_CANVAS,
    NUI_KIND_WEBVIEW,
    NUI_KIND_DIVIDER
} NuiKind;

/* ---------- Canvas 2D Vector Draw Command List ---------- */

typedef enum NuiCanvasOp {
    NUI_COP_CLEAR = 0,
    NUI_COP_FILL_RECT,
    NUI_COP_STROKE_RECT,
    NUI_COP_FILL_RRECT,
    NUI_COP_STROKE_RRECT,
    NUI_COP_FILL_CIRCLE,
    NUI_COP_STROKE_CIRCLE,
    NUI_COP_LINE,
    NUI_COP_FILL_GRAD_RECT,
    NUI_COP_FILL_TEXT,
    NUI_COP_BEGIN_PATH,
    NUI_COP_MOVE_TO,
    NUI_COP_LINE_TO,
    NUI_COP_CLOSE_PATH,
    NUI_COP_FILL_PATH,
    NUI_COP_STROKE_PATH,
    NUI_COP_SAVE,
    NUI_COP_RESTORE,
    NUI_COP_TRANSLATE,
    NUI_COP_SCALE,
    NUI_COP_ROTATE
} NuiCanvasOp;

typedef struct NuiCanvasCmd {
    NuiCanvasOp op;
    double a, b, c, d, e, f;
    NuiColor col1;
    NuiColor col2;
    char *text;
} NuiCanvasCmd;

typedef struct NuiCanvas {
    double width;
    double height;
    NuiCanvasCmd *cmds;
    int cmd_len;
    int cmd_cap;
} NuiCanvas;

#if defined(__linux__) || defined(__APPLE__) || defined(__wasm__)
static void nui_canvas_reset(NuiCanvas *cv, double w, double h) {
    for (int i = 0; i < cv->cmd_len; i++) {
        free(cv->cmds[i].text);
    }
    cv->cmd_len = 0;
    cv->width = w;
    cv->height = h;
}
#endif

static void nui_canvas_destroy(NuiCanvas *cv) {
    for (int i = 0; i < cv->cmd_len; i++) free(cv->cmds[i].text);
    free(cv->cmds);
    cv->cmds = NULL;
    cv->cmd_len = cv->cmd_cap = 0;
}

static NuiCanvasCmd *nui_canvas_push(NuiCanvas *cv, NuiCanvasOp op) {
    if (cv->cmd_len >= cv->cmd_cap) {
        cv->cmd_cap = cv->cmd_cap ? cv->cmd_cap * 2 : 32;
        cv->cmds = (NuiCanvasCmd *)realloc(cv->cmds, (size_t)cv->cmd_cap * sizeof(NuiCanvasCmd));
    }
    NuiCanvasCmd *cmd = &cv->cmds[cv->cmd_len++];
    memset(cmd, 0, sizeof(*cmd));
    cmd->op = op;
    return cmd;
}

/* ---------- Events ---------- */

typedef struct NuiEvent {
    char kind[32];
    char target_id[128];
    char key[64];
    char *text;
    double x, y, dx, dy;
    int64_t mods;
} NuiEvent;

/* ---------- Animated Property Channel ---------- */

typedef struct NuiAnimVal {
    double cur;
    double start;
    double target;
    double vel;
    double elapsed_ms;
    double duration_ms;
    int active;
    int spring;
    double stiffness;
    double damping;
    int inited;
} NuiAnimVal;

static void nui_anim_set_target(NuiAnimVal *av, double target, double dur_ms, int spring, double stiff, double damp) {
    if (!av->inited) {
        av->cur = av->start = av->target = target;
        av->vel = 0.0;
        av->active = 0;
        av->inited = 1;
        return;
    }
    if (nui_fabsd(av->target - target) < 1e-4) return;
    if (dur_ms <= 0.0 && !spring) {
        av->cur = av->start = av->target = target;
        av->vel = 0.0;
        av->active = 0;
        return;
    }
    av->start = av->cur;
    av->target = target;
    av->elapsed_ms = 0.0;
    av->duration_ms = dur_ms > 0.0 ? dur_ms : 180.0;
    av->spring = spring;
    av->stiffness = stiff > 0.0 ? stiff : 280.0;
    av->damping = damp > 0.0 ? damp : 24.0;
    av->active = 1;
}

static int nui_anim_step(NuiAnimVal *av, double dt_ms) {
    if (!av->active) return 0;
    if (av->spring) {
        /* Sub-step semi-implicit Euler spring integration for rock-solid stability */
        double dt = nui_fmind(dt_ms, 50.0) / 1000.0;
        int steps = (dt > 0.008) ? 2 : 1;
        double h = dt / (double)steps;
        for (int s = 0; s < steps; s++) {
            double disp = av->cur - av->target;
            double force = -av->stiffness * disp - av->damping * av->vel;
            av->vel += force * h;
            av->cur += av->vel * h;
        }
        if (nui_fabsd(av->cur - av->target) < 0.002 && nui_fabsd(av->vel) < 0.01) {
            av->cur = av->target;
            av->vel = 0.0;
            av->active = 0;
        }
        return 1;
    }
    av->elapsed_ms += dt_ms;
    double t = av->duration_ms > 0.0 ? (av->elapsed_ms / av->duration_ms) : 1.0;
    if (t >= 1.0) {
        av->cur = av->target;
        av->active = 0;
        return 1;
    }
    /* Smooth cubic ease-out: 1 - (1 - t)^3 */
    double inv = 1.0 - t;
    double ease = 1.0 - inv * inv * inv;
    av->cur = av->start + (av->target - av->start) * ease;
    return 1;
}

/* ---------- Retained Element Tree ---------- */

typedef struct NuiWindow NuiWindow;
typedef struct NuiApp NuiApp;

typedef struct NuiElem {
    uint64_t uid;
    NuiKind kind;
    char *tag;
    char *id;
    char *key;
    char *text;
    char *value;
    char *placeholder;
    char *url;
    char *html;
    char *src;
    char *aria_label;

    int disabled;
    int checked;
    int is_password;
    int webview_nav_gen;
    char *last_loaded_url;
    char *last_loaded_html;

    double slider_min;
    double slider_max;
    double slider_val;
    double progress_val;

    GraceUiNode *source;
    NuiStyleSpec style_spec;
    int has_style_spec;
    NuiStyle style;

    /* Computed layout geometry */
    double x, y, w, h;
    double abs_x, abs_y;
    double content_w, content_h;
    double scroll_x, scroll_y;
    uint32_t scroll_gen;
    double text_w, text_h;

    /* Interactive states */
    int hovered;
    int pressed;
    int focused;

    /* Animated channels */
    NuiAnimVal a_bg_r, a_bg_g, a_bg_b, a_bg_a;
    NuiAnimVal a_bd_r, a_bd_g, a_bd_b, a_bd_a;
    NuiAnimVal a_fg_r, a_fg_g, a_fg_b, a_fg_a;
    NuiAnimVal a_opacity;
    NuiAnimVal a_scale;
    NuiAnimVal a_tx, a_ty, a_rot;
    NuiAnimVal a_radius;
    NuiAnimVal a_thumb; /* Switch/Progress/Checkbox animation [0..1] */

    /* Native platform hosted widget (GtkEntry/GtkTextView/WebKitWebView or NSTextField/WKWebView) */
    void *native_widget;
    void *native_aux;
    int native_kind;

    /* Canvas drawing commands (for NUI_KIND_CANVAS) */
    NuiCanvas canvas;

    struct NuiElem *parent;
    struct NuiElem **children;
    int child_len;
    int child_cap;
} NuiElem;

/* ---------- Reactive Signals & Timers ---------- */

typedef struct NuiSignalSub {
    NuiWindow *win;
    GraceClosure *cb;
    int is_str;
} NuiSignalSub;

typedef struct NuiSignal {
    int is_str;
    int64_t i_val;
    char *s_val;
    NuiSignalSub *subs;
    int sub_len;
    int sub_cap;
} NuiSignal;

typedef struct NuiTimer {
    int64_t id;
    int64_t interval_ms;
    int64_t accum_ms;
    int repeating;
    int cancelled;
    GraceClosure *cb;
    NuiApp *app;
    void *plat_handle;
} NuiTimer;

struct NuiWindow {
    NuiApp *app;
    char *title;
    int64_t width;
    int64_t height;
    int64_t min_w, min_h;
    int64_t max_w, max_h;
    double scale;
    int resizable;
    int decorated;
    int titlebar_style; /* 0=default, 1=unified, 2=hidden */
    int theme_override; /* 0=system, 1=dark, 2=light */
    int closed;
    int dirty;
    int layout_dirty;
    int headless;
    int64_t render_count;

    GraceClosure *render_cb;
    GraceClosure *on_key_cb;
    GraceClosure *on_close_cb;

    NuiElem *root;
    NuiElem *hovered_el;
    NuiElem *pressed_el;
    NuiElem *focused_el;
    NuiElem *dragging_slider;

    void *plat_win;
    void *plat_view;
    void *plat_aux;
    int anim_tick_active;

    NuiStyleSpec **frame_styles;
    int frame_style_len;
    int frame_style_cap;
};

struct NuiApp {
    char *name;
    int theme_override; /* 0=system, 1=dark, 2=light */
    int running;
    int headless_only;
    int plat_inited;
    int64_t next_timer_id;

    NuiWindow **windows;
    int win_len;
    int win_cap;

    NuiTimer **timers;
    int timer_len;
    int timer_cap;

    char *headless_clipboard;
    void *plat_app;
};

/* ---------- Global Reactive Context ---------- */

static NuiWindow *g_nui_tracking_win = NULL;
static int g_nui_batch_depth = 0;
static int g_nui_batch_dirty = 0;
static uint64_t g_nui_next_uid = 1;
static NuiApp *g_nui_active_app = NULL;

/* ---------- Platform Backend Forward Hooks ---------- */

enum {
    NUI_WV_LOAD_URL   = 1,
    NUI_WV_LOAD_HTML  = 2,
    NUI_WV_EVAL_JS    = 3,
    NUI_WV_GO_BACK    = 4,
    NUI_WV_GO_FORWARD = 5,
    NUI_WV_RELOAD     = 6
};

static const char *nui_plat_name(void);
static int nui_plat_webview_available(void);
static int nui_plat_app_init(NuiApp *app);
static int nui_plat_app_run(NuiApp *app);
static void nui_plat_app_quit(NuiApp *app);
static int nui_plat_is_dark(NuiApp *app);
static char *nui_plat_clipboard_get(NuiApp *app);
static void nui_plat_clipboard_set(NuiApp *app, const char *text);
static int nui_plat_open_url(const char *url);
#if defined(__linux__) || defined(__APPLE__) || defined(__wasm__)
static void nui_plat_win_create(NuiWindow *win);
#endif
static void nui_plat_win_update_meta(NuiWindow *win);
static void nui_plat_win_request_redraw(NuiWindow *win);
static void nui_plat_win_ensure_anim(NuiWindow *win);
static void nui_plat_win_close(NuiWindow *win);
static void nui_plat_win_sync_natives(NuiWindow *win);
static void nui_plat_destroy_native(NuiWindow *win, NuiElem *el);
static void nui_plat_measure_text(NuiWindow *win, const char *text, double font_size, int weight, int mono, double max_w, double *out_w, double *out_h);
static void nui_plat_webview_cmd(NuiWindow *win, NuiElem *el, int cmd, const char *a, const char *b);
static char *nui_plat_file_dialog(NuiWindow *win, int save_mode, const char *title, const char *arg);
static int nui_plat_win_screenshot(NuiWindow *win, const char *path);
static void nui_plat_schedule_timer(NuiApp *app, NuiTimer *t);
static void nui_plat_cancel_timer(NuiApp *app, NuiTimer *t);

/* Fallback stubs for non-Linux / non-macOS / non-WASM targets (e.g. Windows cross-compile) */
#if !defined(__linux__) && !defined(__APPLE__) && !defined(__wasm__)
static const char *nui_plat_name(void) { return "headless"; }
static int nui_plat_webview_available(void) { return 0; }
static int nui_plat_app_init(NuiApp *app) { (void)app; return 0; }
static int nui_plat_app_run(NuiApp *app) { (void)app; return 0; }
static void nui_plat_app_quit(NuiApp *app) { (void)app; }
static int nui_plat_is_dark(NuiApp *app) { (void)app; return 1; }
static char *nui_plat_clipboard_get(NuiApp *app) { return nui_strdup(app && app->headless_clipboard ? app->headless_clipboard : ""); }
static void nui_plat_clipboard_set(NuiApp *app, const char *text) { if (app) { free(app->headless_clipboard); app->headless_clipboard = nui_strdup(text); } }
static int nui_plat_open_url(const char *url) { (void)url; return 0; }
static void nui_plat_win_update_meta(NuiWindow *win) { (void)win; }
static void nui_plat_win_request_redraw(NuiWindow *win) { (void)win; }
static void nui_plat_win_ensure_anim(NuiWindow *win) { (void)win; }
static void nui_plat_win_close(NuiWindow *win) { (void)win; }
static void nui_plat_win_sync_natives(NuiWindow *win) { (void)win; }
static void nui_plat_destroy_native(NuiWindow *win, NuiElem *el) { (void)win; (void)el; }
static void nui_plat_measure_text(NuiWindow *win, const char *text, double font_size, int weight, int mono, double max_w, double *out_w, double *out_h) {
    (void)win; (void)text; (void)font_size; (void)weight; (void)mono; (void)max_w;
    if (out_w) *out_w = 0;
    if (out_h) *out_h = 0;
}
static void nui_plat_webview_cmd(NuiWindow *win, NuiElem *el, int cmd, const char *a, const char *b) { (void)win; (void)el; (void)cmd; (void)a; (void)b; }
static char *nui_plat_file_dialog(NuiWindow *win, int save_mode, const char *title, const char *arg) { (void)win; (void)save_mode; (void)title; (void)arg; return nui_strdup(""); }
static int nui_plat_win_screenshot(NuiWindow *win, const char *path) { (void)win; (void)path; return 0; }
static void nui_plat_schedule_timer(NuiApp *app, NuiTimer *t) { (void)app; (void)t; }
static void nui_plat_cancel_timer(NuiApp *app, NuiTimer *t) { (void)app; (void)t; }
#endif

/* ---------- Zero-Parsing Order-Independent Style Resolver ---------- */

static NuiKind nui_kind_from_tag(const char *tag) {
    if (!tag) return NUI_KIND_BOX;
    if (strcmp(tag, "#text") == 0 || strcmp(tag, "Text") == 0 || strcmp(tag, "Label") == 0 ||
        strcmp(tag, "H1") == 0 || strcmp(tag, "H2") == 0 || strcmp(tag, "H3") == 0 ||
        strcmp(tag, "P") == 0 || strcmp(tag, "Span") == 0 || strcmp(tag, "Code") == 0)
        return NUI_KIND_TEXT;
    if (strcmp(tag, "Button") == 0) return NUI_KIND_BUTTON;
    if (strcmp(tag, "ScrollView") == 0) return NUI_KIND_SCROLL;
    if (strcmp(tag, "Input") == 0 || strcmp(tag, "TextField") == 0 || strcmp(tag, "PasswordInput") == 0)
        return NUI_KIND_INPUT;
    if (strcmp(tag, "TextArea") == 0) return NUI_KIND_TEXTAREA;
    if (strcmp(tag, "Checkbox") == 0) return NUI_KIND_CHECKBOX;
    if (strcmp(tag, "Switch") == 0 || strcmp(tag, "Toggle") == 0) return NUI_KIND_SWITCH;
    if (strcmp(tag, "Slider") == 0) return NUI_KIND_SLIDER;
    if (strcmp(tag, "Progress") == 0) return NUI_KIND_PROGRESS;
    if (strcmp(tag, "Image") == 0) return NUI_KIND_IMAGE;
    if (strcmp(tag, "Canvas") == 0) return NUI_KIND_CANVAS;
    if (strcmp(tag, "WebView") == 0) return NUI_KIND_WEBVIEW;
    if (strcmp(tag, "Divider") == 0 || strcmp(tag, "Separator") == 0) return NUI_KIND_DIVIDER;
    return NUI_KIND_BOX;
}

static void nui_style_init_defaults(NuiStyle *st, const char *tag, NuiKind kind, int is_dark, const NuiStyle *parent_st) {
    memset(st, 0, sizeof(*st));
    st->display = NUI_DISPLAY_FLEX;
    st->dir = NUI_DIR_COL;
    st->align_items = NUI_ALIGN_STRETCH;
    st->align_self = NUI_ALIGN_AUTO;
    st->flex_shrink = 1.0;
    st->opacity = 1.0;
    st->scale = 1.0;
    st->line_height = 1.35;
    st->spring_stiffness = 280.0;
    st->spring_damping = 24.0;
    st->grad_angle = 135.0;

    /* Inherit typography from parent */
    if (parent_st) {
        st->color = parent_st->color;
        st->font_size = parent_st->font_size;
        st->font_weight = parent_st->font_weight;
        st->font_mono = parent_st->font_mono;
        st->text_align = parent_st->text_align;
    } else {
        st->color = is_dark ? nui_hex_u32(0xf4f4f5, 1.0f) : nui_hex_u32(0x18181b, 1.0f);
        st->font_size = 14.0;
        st->font_weight = 400;
        st->font_mono = 0;
        st->text_align = NUI_TEXT_LEFT;
    }

    if (tag && strcmp(tag, "HStack") == 0) {
        st->dir = NUI_DIR_ROW;
    } else if (tag && strcmp(tag, "ZStack") == 0) {
        st->dir = NUI_DIR_STACK;
    } else if (tag && strcmp(tag, "Grid") == 0) {
        st->display = NUI_DISPLAY_GRID;
        st->grid_cols = 2;
    } else if (tag && strcmp(tag, "Spacer") == 0) {
        st->flex_grow = 1.0;
    } else if (tag && strcmp(tag, "H1") == 0) {
        st->font_size = 28.0; st->font_weight = 700;
    } else if (tag && strcmp(tag, "H2") == 0) {
        st->font_size = 22.0; st->font_weight = 700;
    } else if (tag && strcmp(tag, "H3") == 0) {
        st->font_size = 18.0; st->font_weight = 600;
    } else if (tag && strcmp(tag, "Code") == 0) {
        st->font_mono = 1;
    } else if (tag && (strcmp(tag, "Badge") == 0 || strcmp(tag, "Pill") == 0)) {
        st->dir = NUI_DIR_ROW;
        st->align_items = NUI_ALIGN_CENTER;
        st->justify = NUI_JUSTIFY_CENTER;
        st->pad[0] = st->pad[2] = 3.0;
        st->pad[1] = st->pad[3] = 8.0;
        st->radius_full = 1;
        st->font_size = 12.0;
        st->font_weight = 600;
        st->align_self = NUI_ALIGN_START;
    } else if (tag && strcmp(tag, "Card") == 0) {
        st->bg = is_dark ? nui_hex_u32(0x18181b, 1.0f) : nui_hex_u32(0xffffff, 1.0f);
        st->border_color = is_dark ? nui_hex_u32(0x27272a, 1.0f) : nui_hex_u32(0xe4e4e7, 1.0f);
        st->border_w[0] = st->border_w[1] = st->border_w[2] = st->border_w[3] = 1.0;
        st->radius = 12.0;
        st->pad[0] = st->pad[1] = st->pad[2] = st->pad[3] = 16.0;
    }

    if (kind == NUI_KIND_BUTTON) {
        st->dir = NUI_DIR_ROW;
        st->justify = NUI_JUSTIFY_CENTER;
        st->align_items = NUI_ALIGN_CENTER;
        st->cursor_pointer = 1;
        st->pad[0] = st->pad[2] = 8.0;
        st->pad[1] = st->pad[3] = 14.0;
        st->radius = 8.0;
        st->font_weight = 500;
        st->transition_ms = 120.0;
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_SCROLL) {
        st->overflow_y = NUI_OVERFLOW_SCROLL;
        st->flex_grow = 1.0;
        st->min_h.kind = NUI_DIM_PX;
        st->min_h.val = 0.0;
    } else if (kind == NUI_KIND_INPUT) {
        st->h.kind = NUI_DIM_PX; st->h.val = 38.0;
        st->min_w.kind = NUI_DIM_PX; st->min_w.val = 120.0;
        st->pad[0] = st->pad[2] = 6.0;
        st->pad[1] = st->pad[3] = 10.0;
        st->radius = 8.0;
        st->bg = is_dark ? nui_hex_u32(0x18181b, 1.0f) : nui_hex_u32(0xffffff, 1.0f);
        st->border_color = is_dark ? nui_hex_u32(0x3f3f46, 1.0f) : nui_hex_u32(0xd4d4d8, 1.0f);
        st->border_w[0] = st->border_w[1] = st->border_w[2] = st->border_w[3] = 1.0;
        st->transition_ms = 120.0;
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_TEXTAREA) {
        st->h.kind = NUI_DIM_PX; st->h.val = 110.0;
        st->min_w.kind = NUI_DIM_PX; st->min_w.val = 160.0;
        st->pad[0] = st->pad[1] = st->pad[2] = st->pad[3] = 8.0;
        st->radius = 8.0;
        st->bg = is_dark ? nui_hex_u32(0x18181b, 1.0f) : nui_hex_u32(0xffffff, 1.0f);
        st->border_color = is_dark ? nui_hex_u32(0x3f3f46, 1.0f) : nui_hex_u32(0xd4d4d8, 1.0f);
        st->border_w[0] = st->border_w[1] = st->border_w[2] = st->border_w[3] = 1.0;
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_SWITCH) {
        st->w.kind = NUI_DIM_PX; st->w.val = 44.0;
        st->h.kind = NUI_DIM_PX; st->h.val = 24.0;
        st->radius_full = 1;
        st->cursor_pointer = 1;
        st->transition_ms = 160.0;
        st->use_spring = 1;
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_CHECKBOX) {
        st->w.kind = NUI_DIM_PX; st->w.val = 20.0;
        st->h.kind = NUI_DIM_PX; st->h.val = 20.0;
        st->radius = 5.0;
        st->cursor_pointer = 1;
        st->transition_ms = 120.0;
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_SLIDER) {
        st->h.kind = NUI_DIM_PX; st->h.val = 24.0;
        st->min_w.kind = NUI_DIM_PX; st->min_w.val = 120.0;
        st->cursor_pointer = 1;
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_PROGRESS) {
        st->h.kind = NUI_DIM_PX; st->h.val = 8.0;
        st->min_w.kind = NUI_DIM_PX; st->min_w.val = 80.0;
        st->radius_full = 1;
        st->bg = is_dark ? nui_hex_u32(0x27272a, 1.0f) : nui_hex_u32(0xe4e4e7, 1.0f);
        st->transition_ms = 180.0;
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_DIVIDER) {
        st->h.kind = NUI_DIM_PX; st->h.val = 1.0;
        st->bg = is_dark ? nui_hex_u32(0x27272a, 1.0f) : nui_hex_u32(0xe4e4e7, 1.0f);
        st->flex_shrink = 0.0;
    } else if (kind == NUI_KIND_WEBVIEW) {
        st->min_h.kind = NUI_DIM_PX; st->min_h.val = 160.0;
        st->overflow_x = NUI_OVERFLOW_HIDDEN;
        st->overflow_y = NUI_OVERFLOW_HIDDEN;
    } else if (kind == NUI_KIND_CANVAS) {
        st->min_h.kind = NUI_DIM_PX; st->min_h.val = 64.0;
        st->overflow_x = NUI_OVERFLOW_HIDDEN;
        st->overflow_y = NUI_OVERFLOW_HIDDEN;
    }
}

static void nui_style_apply_base(NuiStyle *st, const NuiStyleBase *src, int is_dark) {
    if (!st || !src || src->mask == 0) return;
    uint64_t m = src->mask;

    if (m & NUI_SM(NUI_SB_HIDDEN)) {
        if (src->hidden) st->display = NUI_DISPLAY_NONE;
        else if (st->display == NUI_DISPLAY_NONE) st->display = (st->grid_cols > 0) ? NUI_DISPLAY_GRID : NUI_DISPLAY_FLEX;
    }
    if (m & NUI_SM(NUI_SB_DIR))          st->dir = src->dir;
    if (m & NUI_SM(NUI_SB_WRAP))         st->wrap = src->wrap;
    if (m & NUI_SM(NUI_SB_JUSTIFY))      st->justify = src->justify;
    if (m & NUI_SM(NUI_SB_ALIGN_ITEMS))  st->align_items = src->align_items;
    if (m & NUI_SM(NUI_SB_ALIGN_SELF))   st->align_self = src->align_self;
    if (m & NUI_SM(NUI_SB_POSITION))     st->position = src->position;
    if (m & NUI_SM(NUI_SB_TOP))          { st->has_top = 1; st->top = src->top; }
    if (m & NUI_SM(NUI_SB_RIGHT))        { st->has_right = 1; st->right = src->right; }
    if (m & NUI_SM(NUI_SB_BOTTOM))       { st->has_bottom = 1; st->bottom = src->bottom; }
    if (m & NUI_SM(NUI_SB_LEFT))         { st->has_left = 1; st->left = src->left; }
    if (m & NUI_SM(NUI_SB_Z_INDEX))      st->z_index = src->z_index;
    if (m & NUI_SM(NUI_SB_OVERFLOW)) {
        if (src->overflow_mode == 1) {
            st->overflow_x = NUI_OVERFLOW_HIDDEN;
            st->overflow_y = NUI_OVERFLOW_HIDDEN;
        } else if (src->overflow_mode == 2) {
            st->overflow_x = NUI_OVERFLOW_HIDDEN;
            st->overflow_y = NUI_OVERFLOW_SCROLL;
        } else {
            st->overflow_x = NUI_OVERFLOW_VISIBLE;
            st->overflow_y = NUI_OVERFLOW_VISIBLE;
        }
    }
    if (m & NUI_SM(NUI_SB_CURSOR_PTR))   st->cursor_pointer = src->cursor_pointer;
    if (m & NUI_SM(NUI_SB_POINTER_NONE)) st->pointer_none = src->pointer_none;
    if (m & NUI_SM(NUI_SB_FLEX_GROW))    st->flex_grow = src->flex_grow;
    if (m & NUI_SM(NUI_SB_FLEX_SHRINK))  st->flex_shrink = src->flex_shrink;
    if (m & NUI_SM(NUI_SB_FLEX_BASIS))   { st->flex_basis.kind = src->flex_basis_kind; st->flex_basis.val = src->flex_basis_val; }
    if (m & NUI_SM(NUI_SB_W))            { st->w.kind = src->w_kind; st->w.val = src->w_val; }
    if (m & NUI_SM(NUI_SB_H))            { st->h.kind = src->h_kind; st->h.val = src->h_val; }
    if (m & NUI_SM(NUI_SB_MIN_W))        { st->min_w.kind = src->min_w_kind; st->min_w.val = src->min_w_val; }
    if (m & NUI_SM(NUI_SB_MAX_W))        { st->max_w.kind = src->max_w_kind; st->max_w.val = src->max_w_val; }
    if (m & NUI_SM(NUI_SB_MIN_H))        { st->min_h.kind = src->min_h_kind; st->min_h.val = src->min_h_val; }
    if (m & NUI_SM(NUI_SB_MAX_H))        { st->max_h.kind = src->max_h_kind; st->max_h.val = src->max_h_val; }
    if (m & NUI_SM(NUI_SB_PT))           st->pad[0] = src->pad[0];
    if (m & NUI_SM(NUI_SB_PR))           st->pad[1] = src->pad[1];
    if (m & NUI_SM(NUI_SB_PB))           st->pad[2] = src->pad[2];
    if (m & NUI_SM(NUI_SB_PL))           st->pad[3] = src->pad[3];
    if (m & NUI_SM(NUI_SB_MT))           st->margin[0] = src->margin[0];
    if (m & NUI_SM(NUI_SB_MR))           st->margin[1] = src->margin[1];
    if (m & NUI_SM(NUI_SB_MB))           st->margin[2] = src->margin[2];
    if (m & NUI_SM(NUI_SB_ML))           st->margin[3] = src->margin[3];
    if (m & NUI_SM(NUI_SB_GAP_X))        st->gap_x = src->gap_x;
    if (m & NUI_SM(NUI_SB_GAP_Y))        st->gap_y = src->gap_y;
    if (m & NUI_SM(NUI_SB_BG)) {
        NuiColor c = nui_color_unpack(src->bg);
        if (c.set) { st->bg = c; st->has_grad = 0; }
    }
    if (m & NUI_SM(NUI_SB_GRAD)) {
        NuiColor c1 = nui_color_unpack(src->grad_from);
        NuiColor c2 = nui_color_unpack(src->grad_to);
        if (c1.set && c2.set) {
            st->grad_angle = src->grad_angle;
            st->grad_from = c1;
            st->grad_to = c2;
            st->has_grad = 1;
        }
    }
    if (m & NUI_SM(NUI_SB_COLOR)) {
        NuiColor c = nui_color_unpack(src->color);
        if (c.set) st->color = c;
    }
    if (m & NUI_SM(NUI_SB_RADIUS)) {
        st->radius = src->radius;
        st->radius_full = src->radius_full;
    }
    if (m & NUI_SM(NUI_SB_BORDER_T))     st->border_w[0] = src->border_w[0];
    if (m & NUI_SM(NUI_SB_BORDER_R))     st->border_w[1] = src->border_w[1];
    if (m & NUI_SM(NUI_SB_BORDER_B))     st->border_w[2] = src->border_w[2];
    if (m & NUI_SM(NUI_SB_BORDER_L))     st->border_w[3] = src->border_w[3];
    if (m & NUI_SM(NUI_SB_BORDER_COLOR)) {
        NuiColor c = nui_color_unpack(src->border_color);
        if (c.set) st->border_color = c;
    }
    if (m & NUI_SM(NUI_SB_SHADOW)) {
        if (src->shadow_mode == 0) {
            st->has_shadow = 0;
        } else if (src->shadow_mode == 1) {
            st->has_shadow = 1; st->shadow_x = 0; st->shadow_y = 1; st->shadow_blur = 3; st->shadow_spread = 0;
            st->shadow_color = nui_rgba_f(0, 0, 0, is_dark ? 0.40f : 0.12f);
        } else if (src->shadow_mode == 2) {
            st->has_shadow = 1; st->shadow_x = 0; st->shadow_y = 4; st->shadow_blur = 10; st->shadow_spread = 0;
            st->shadow_color = nui_rgba_f(0, 0, 0, is_dark ? 0.50f : 0.16f);
        } else if (src->shadow_mode == 3) {
            st->has_shadow = 1; st->shadow_x = 0; st->shadow_y = 10; st->shadow_blur = 22; st->shadow_spread = 0;
            st->shadow_color = nui_rgba_f(0, 0, 0, is_dark ? 0.58f : 0.20f);
        } else if (src->shadow_mode == 4) {
            NuiColor c = nui_color_unpack(src->shadow_color);
            st->has_shadow = 1;
            st->shadow_x = src->shadow_x;
            st->shadow_y = src->shadow_y;
            st->shadow_blur = src->shadow_blur;
            st->shadow_spread = 0;
            st->shadow_color = c.set ? c : nui_rgba_f(0, 0, 0, is_dark ? 0.50f : 0.16f);
        }
    }
    if (m & NUI_SM(NUI_SB_FONT_SIZE))   { st->font_size = src->font_size; st->font_size_set = 1; }
    if (m & NUI_SM(NUI_SB_FONT_WEIGHT)) { st->font_weight = src->font_weight; st->font_weight_set = 1; }
    if (m & NUI_SM(NUI_SB_FONT_MONO))   { st->font_mono = src->font_mono; st->font_mono_set = 1; }
    if (m & NUI_SM(NUI_SB_TEXT_ALIGN))  { st->text_align = src->text_align; st->text_align_set = 1; }
    if (m & NUI_SM(NUI_SB_TRUNCATE))    st->truncate = src->truncate;
    if (m & NUI_SM(NUI_SB_OPACITY))     st->opacity = nui_clampd(src->opacity, 0.0, 1.0);
    if (m & NUI_SM(NUI_SB_SCALE))       st->scale = src->scale;
    if (m & NUI_SM(NUI_SB_TRANSLATE))   { st->translate_x = src->translate_x; st->translate_y = src->translate_y; }
    if (m & NUI_SM(NUI_SB_ROTATE))      st->rotate_deg = src->rotate_deg;
    if (m & NUI_SM(NUI_SB_TRANSITION))  st->transition_ms = src->transition_ms;
    if (m & NUI_SM(NUI_SB_SPRING)) {
        st->use_spring = src->use_spring;
        st->spring_stiffness = src->spring_stiffness;
        st->spring_damping = src->spring_damping;
    }
}

static void nui_style_apply_spec(NuiStyle *st, const NuiStyleSpec *spec, int is_dark, int is_hovered, int is_pressed, int is_focused) {
    if (!st || !spec) return;
    nui_style_apply_base(st, &spec->base, is_dark);
    if (is_dark && spec->states[NUI_ST_DARK])  nui_style_apply_base(st, spec->states[NUI_ST_DARK], is_dark);
    if (!is_dark && spec->states[NUI_ST_LIGHT]) nui_style_apply_base(st, spec->states[NUI_ST_LIGHT], is_dark);
    if (is_hovered) {
        if (spec->states[NUI_ST_HOVER]) nui_style_apply_base(st, spec->states[NUI_ST_HOVER], is_dark);
        if (is_dark && spec->states[NUI_ST_DARK_HOVER]) nui_style_apply_base(st, spec->states[NUI_ST_DARK_HOVER], is_dark);
        if (!is_dark && spec->states[NUI_ST_LIGHT_HOVER]) nui_style_apply_base(st, spec->states[NUI_ST_LIGHT_HOVER], is_dark);
    }
    if (is_pressed) {
        if (spec->states[NUI_ST_ACTIVE]) nui_style_apply_base(st, spec->states[NUI_ST_ACTIVE], is_dark);
        if (is_dark && spec->states[NUI_ST_DARK_ACTIVE]) nui_style_apply_base(st, spec->states[NUI_ST_DARK_ACTIVE], is_dark);
        if (!is_dark && spec->states[NUI_ST_LIGHT_ACTIVE]) nui_style_apply_base(st, spec->states[NUI_ST_LIGHT_ACTIVE], is_dark);
    }
    if (is_focused) {
        if (spec->states[NUI_ST_FOCUS]) nui_style_apply_base(st, spec->states[NUI_ST_FOCUS], is_dark);
        if (is_dark && spec->states[NUI_ST_DARK_FOCUS]) nui_style_apply_base(st, spec->states[NUI_ST_DARK_FOCUS], is_dark);
        if (!is_dark && spec->states[NUI_ST_LIGHT_FOCUS]) nui_style_apply_base(st, spec->states[NUI_ST_LIGHT_FOCUS], is_dark);
    }
}

/* Container-only layout ergonomics (`VStack(gap: 12)`, `Grid(cols: 3, gap: 14)`) */
static void nui_apply_container_props(NuiStyle *st, GraceUiNode *node) {
    if (!st || !node) return;
    for (int64_t i = 0; i < node->prop_len; i++) {
        const char *k = node->props[i].key;
        const char *v = node->props[i].val;
        if (!k || !v) continue;
        if (strcmp(k, "gap") == 0) {
            st->gap_x = st->gap_y = strtod(v, NULL);
        } else if (strcmp(k, "gap_x") == 0) {
            st->gap_x = strtod(v, NULL);
        } else if (strcmp(k, "gap_y") == 0) {
            st->gap_y = strtod(v, NULL);
        } else if (strcmp(k, "cols") == 0) {
            int c = atoi(v);
            if (c >= 1) {
                st->display = NUI_DISPLAY_GRID;
                st->grid_cols = c;
            }
        }
    }
}

/* Generational frame-arena tracking for transient `Style` values built inside `render()` */
static void nui_track_frame_style(NuiStyleSpec *spec) {
    NuiWindow *win = g_nui_tracking_win;
    if (!win || !spec) return;
    if (win->frame_style_len >= win->frame_style_cap) {
        win->frame_style_cap = win->frame_style_cap ? win->frame_style_cap * 2 : 64;
        win->frame_styles = (NuiStyleSpec **)realloc(
            win->frame_styles, (size_t)win->frame_style_cap * sizeof(NuiStyleSpec *)
        );
    }
    win->frame_styles[win->frame_style_len++] = spec;
}

static void nui_win_sweep_frame_styles(NuiWindow *win, int keep_len) {
    if (!win) return;
    for (int i = keep_len; i < win->frame_style_len; i++) {
        nui_style_spec_destroy(win->frame_styles[i]);
        free(win->frame_styles[i]);
    }
    win->frame_style_len = keep_len;
}

/* ---------- Retained Element Lifecycle & Reconciler ---------- */

static const char *nui_node_prop_ref(GraceUiNode *n, const char *key) {
    if (!n || !key) return NULL;
    for (int64_t i = 0; i < n->prop_len; i++) {
        if (strcmp(n->props[i].key, key) == 0) return n->props[i].val;
    }
    return NULL;
}

static void nui_elem_destroy(NuiWindow *win, NuiElem *el) {
    if (!el) return;
    if (win) {
        if (win->hovered_el == el) win->hovered_el = NULL;
        if (win->pressed_el == el) win->pressed_el = NULL;
        if (win->focused_el == el) win->focused_el = NULL;
        if (win->dragging_slider == el) win->dragging_slider = NULL;
    }
    for (int i = 0; i < el->child_len; i++) {
        nui_elem_destroy(win, el->children[i]);
    }
    free(el->children);
    if (el->native_widget) {
        nui_plat_destroy_native(win, el);
        el->native_widget = NULL;
        el->native_aux = NULL;
    }
    nui_canvas_destroy(&el->canvas);
    nui_style_spec_destroy(&el->style_spec);
    if (el->source) grace_ui_free(el->source);
    free(el->tag);
    free(el->id);
    free(el->key);
    free(el->text);
    free(el->value);
    free(el->placeholder);
    free(el->url);
    free(el->html);
    free(el->src);
    free(el->aria_label);
    free(el->last_loaded_url);
    free(el->last_loaded_html);
    free(el);
}

static NuiElem *nui_elem_new(void) {
    NuiElem *el = (NuiElem *)calloc(1, sizeof(NuiElem));
    el->uid = g_nui_next_uid++;
    el->slider_max = 100.0;
    return el;
}

static void nui_set_str(char **dst, const char *val) {
    const char *v = val ? val : "";
    if (*dst && strcmp(*dst, v) == 0) return;
    free(*dst);
    *dst = nui_strdup(v);
}

static void nui_sync_anim_targets(NuiElem *el) {
    const NuiStyle *st = &el->style;
    double dur = st->transition_ms;
    int spr = st->use_spring;
    double k = st->spring_stiffness, d = st->spring_damping;

    NuiColor bg = st->bg;
    if (!bg.set) bg = nui_rgba_f(0, 0, 0, 0);
    nui_anim_set_target(&el->a_bg_r, bg.r, dur, spr, k, d);
    nui_anim_set_target(&el->a_bg_g, bg.g, dur, spr, k, d);
    nui_anim_set_target(&el->a_bg_b, bg.b, dur, spr, k, d);
    nui_anim_set_target(&el->a_bg_a, bg.a, dur, spr, k, d);

    NuiColor bd = st->border_color;
    if (!bd.set) bd = nui_rgba_f(0, 0, 0, 0);
    nui_anim_set_target(&el->a_bd_r, bd.r, dur, spr, k, d);
    nui_anim_set_target(&el->a_bd_g, bd.g, dur, spr, k, d);
    nui_anim_set_target(&el->a_bd_b, bd.b, dur, spr, k, d);
    nui_anim_set_target(&el->a_bd_a, bd.a, dur, spr, k, d);

    NuiColor fg = st->color;
    if (!fg.set) fg = nui_rgba_f(1, 1, 1, 1);
    nui_anim_set_target(&el->a_fg_r, fg.r, dur, spr, k, d);
    nui_anim_set_target(&el->a_fg_g, fg.g, dur, spr, k, d);
    nui_anim_set_target(&el->a_fg_b, fg.b, dur, spr, k, d);
    nui_anim_set_target(&el->a_fg_a, fg.a, dur, spr, k, d);

    nui_anim_set_target(&el->a_opacity, st->opacity, dur, spr, k, d);
    nui_anim_set_target(&el->a_scale, st->scale, dur, spr, k, d);
    nui_anim_set_target(&el->a_tx, st->translate_x, dur, spr, k, d);
    nui_anim_set_target(&el->a_ty, st->translate_y, dur, spr, k, d);
    nui_anim_set_target(&el->a_rot, st->rotate_deg, dur, spr, k, d);
    nui_anim_set_target(&el->a_radius, st->radius, dur, spr, k, d);

    double thumb_target = 0.0;
    if (el->kind == NUI_KIND_SWITCH || el->kind == NUI_KIND_CHECKBOX) {
        thumb_target = el->checked ? 1.0 : 0.0;
    } else if (el->kind == NUI_KIND_PROGRESS) {
        thumb_target = nui_clampd(el->progress_val, 0.0, 1.0);
    } else if (el->kind == NUI_KIND_SLIDER) {
        double span = el->slider_max - el->slider_min;
        thumb_target = span > 1e-9 ? nui_clampd((el->slider_val - el->slider_min) / span, 0.0, 1.0) : 0.0;
    }
    nui_anim_set_target(&el->a_thumb, thumb_target, dur > 0.0 ? dur : 160.0, spr, k, d);
}

static int nui_win_effective_dark(NuiWindow *win) {
    if (!win) return 1;
    if (win->theme_override == 1) return 1;
    if (win->theme_override == 2) return 0;
    if (win->app) {
        if (win->app->theme_override == 1) return 1;
        if (win->app->theme_override == 2) return 0;
        return nui_plat_is_dark(win->app);
    }
    return 1;
}

static void nui_resolve_elem_style(NuiWindow *win, NuiElem *el, const NuiStyle *parent_st) {
    int is_dark = nui_win_effective_dark(win);
    nui_style_init_defaults(&el->style, el->tag, el->kind, is_dark, parent_st);
    if (el->has_style_spec) {
        nui_style_apply_spec(&el->style, &el->style_spec, is_dark, el->hovered, el->pressed, el->focused);
    }
    nui_apply_container_props(&el->style, el->source);
    if (el->disabled) el->style.opacity *= 0.5;
    nui_sync_anim_targets(el);
}

static void nui_resolve_tree_styles(NuiWindow *win, NuiElem *el, const NuiStyle *parent_st) {
    if (!el) return;
    nui_resolve_elem_style(win, el, parent_st);
    for (int i = 0; i < el->child_len; i++) {
        nui_resolve_tree_styles(win, el->children[i], &el->style);
    }
}

static int nui_can_reuse(NuiElem *old_el, GraceUiNode *node) {
    if (!old_el || !node) return 0;
    if (!nui_streq(old_el->tag, node->tag)) return 0;
    const char *nk = nui_node_prop_ref(node, "key");
    if (nk && nk[0]) return old_el->key && strcmp(old_el->key, nk) == 0;
    if (old_el->key && old_el->key[0]) return 0;
    if (node->id && node->id[0]) return old_el->id && strcmp(old_el->id, node->id) == 0;
    if (old_el->id && old_el->id[0]) return 0;
    return 1;
}

static NuiElem *nui_reconcile(NuiWindow *win, NuiElem *old_el, GraceUiNode *node, NuiElem *parent, const NuiStyle *parent_st) {
    if (!node) {
        if (old_el) nui_elem_destroy(win, old_el);
        return NULL;
    }

    NuiElem *el = NULL;
    if (nui_can_reuse(old_el, node)) {
        el = old_el;
    } else {
        if (old_el) nui_elem_destroy(win, old_el);
        el = nui_elem_new();
    }

    el->parent = parent;
    el->kind = nui_kind_from_tag(node->tag);
    nui_set_str(&el->tag, node->tag);
    nui_set_str(&el->id, node->id);
    nui_set_str(&el->key, nui_node_prop_ref(node, "key"));
    if (node->style) {
        nui_style_spec_copy_into(&el->style_spec, (const NuiStyleSpec *)node->style);
        el->has_style_spec = 1;
    } else {
        nui_style_spec_destroy(&el->style_spec);
        el->has_style_spec = 0;
    }
    nui_set_str(&el->aria_label, nui_node_prop_ref(node, "aria-label"));
    nui_set_str(&el->placeholder, nui_node_prop_ref(node, "placeholder"));
    nui_set_str(&el->src, nui_node_prop_ref(node, "src"));
    nui_set_str(&el->url, nui_node_prop_ref(node, "url"));
    nui_set_str(&el->html, nui_node_prop_ref(node, "html"));

    const char *val_p = nui_node_prop_ref(node, "value");
    if (val_p) nui_set_str(&el->value, val_p);
    else if (!el->value) el->value = nui_strdup("");

    const char *dis_p = nui_node_prop_ref(node, "disabled");
    el->disabled = (dis_p && strcmp(dis_p, "true") == 0) ? 1 : 0;

    const char *chk_p = nui_node_prop_ref(node, "checked");
    if (chk_p) el->checked = (strcmp(chk_p, "true") == 0 || strcmp(chk_p, "1") == 0) ? 1 : 0;
    else if ((el->kind == NUI_KIND_SWITCH || el->kind == NUI_KIND_CHECKBOX) && nui_has_fn_prop(node, "on_toggle")) {
        el->checked = 0;
    }

    el->is_password = (strcmp(node->tag, "PasswordInput") == 0) ||
        (nui_node_prop_ref(node, "password") && strcmp(nui_node_prop_ref(node, "password"), "true") == 0);

    if (el->kind == NUI_KIND_SLIDER) {
        const char *pmin = nui_node_prop_ref(node, "min");
        const char *pmax = nui_node_prop_ref(node, "max");
        const char *pval = nui_node_prop_ref(node, "value");
        el->slider_min = pmin ? strtod(pmin, NULL) : 0.0;
        el->slider_max = pmax ? strtod(pmax, NULL) : 100.0;
        if (el->slider_max <= el->slider_min) el->slider_max = el->slider_min + 1.0;
        if (pval) el->slider_val = nui_clampd(strtod(pval, NULL), el->slider_min, el->slider_max);
    } else if (el->kind == NUI_KIND_PROGRESS) {
        const char *pval = nui_node_prop_ref(node, "value");
        const char *pmax = nui_node_prop_ref(node, "max");
        double v = pval ? strtod(pval, NULL) : 0.0;
        double m = pmax ? strtod(pmax, NULL) : (v > 1.0 ? 100.0 : 1.0);
        el->progress_val = m > 0.0 ? nui_clampd(v / m, 0.0, 1.0) : 0.0;
    }

    if (el->source != node) {
        if (el->source) grace_ui_free(el->source);
        el->source = grace_ui_retain(node);
    }

    /* Collapse text children on leaf text-bearing nodes (`Text`, `Button`, `Badge`, `#text`) */
    int has_elem_children = 0;
    for (int64_t i = 0; i < node->child_len; i++) {
        if (strcmp(node->children[i]->tag, "#text") != 0) { has_elem_children = 1; break; }
    }
    if (el->kind == NUI_KIND_TEXT || (el->kind == NUI_KIND_BUTTON && !has_elem_children)) {
        char *txt = grace_ui_text(node);
        nui_set_str(&el->text, txt);
        free(txt);
    } else {
        nui_set_str(&el->text, node->text);
    }

    /* Resolve style & animation targets */
    nui_resolve_elem_style(win, el, parent_st);

    /* Reconcile children (for non-leaf elements) */
    int want_children = (!has_elem_children && (el->kind == NUI_KIND_TEXT || el->kind == NUI_KIND_BUTTON)) ? 0 : (int)node->child_len;

    NuiElem **old_kids = el->children;
    int old_n = el->child_len;
    unsigned char *used = old_n > 0 ? (unsigned char *)calloc((size_t)old_n, 1) : NULL;

    NuiElem **new_kids = want_children > 0 ? (NuiElem **)calloc((size_t)want_children, sizeof(NuiElem *)) : NULL;
    for (int i = 0; i < want_children; i++) {
        GraceUiNode *cn = node->children[i];
        int match = -1;
        /* 1. Try exact key/id match first */
        const char *ckey = nui_node_prop_ref(cn, "key");
        const char *cid = cn->id;
        if ((ckey && ckey[0]) || (cid && cid[0])) {
            for (int j = 0; j < old_n; j++) {
                if (!used[j] && nui_can_reuse(old_kids[j], cn)) { match = j; break; }
            }
        }
        /* 2. Fall back to positional match */
        if (match < 0 && i < old_n && !used[i] && nui_can_reuse(old_kids[i], cn)) {
            match = i;
        }
        NuiElem *prev = NULL;
        if (match >= 0) {
            used[match] = 1;
            prev = old_kids[match];
        }
        new_kids[i] = nui_reconcile(win, prev, cn, el, &el->style);
    }

    for (int j = 0; j < old_n; j++) {
        if (!used[j]) nui_elem_destroy(win, old_kids[j]);
    }
    free(used);
    free(old_kids);
    el->children = new_kids;
    el->child_len = want_children;
    el->child_cap = want_children;
    return el;
}

/* ---------- Text Measurement (Platform Pango/CoreText + Headless Fallback) ---------- */

static void nui_measure_text_fallback(const char *text, double font_size, int weight, int mono, double max_w, double *out_w, double *out_h) {
    double lh_mul = font_size >= 48.0 ? 1.04 : 1.35;
    if (!text || !text[0]) {
        if (out_w) *out_w = 0.0;
        if (out_h) *out_h = font_size * lh_mul;
        return;
    }
    double avg_cw = font_size * (mono ? 0.60 : (weight >= 600 ? 0.56 : 0.53));
    double line_h = font_size * lh_mul;
    double cur_w = 0.0, max_line_w = 0.0;
    int lines = 1;
    const unsigned char *p = (const unsigned char *)text;
    while (*p) {
        if (*p == '\n') {
            if (cur_w > max_line_w) max_line_w = cur_w;
            cur_w = 0.0;
            lines++;
            p++;
            continue;
        }
        /* Advance one UTF-8 codepoint */
        double cw = avg_cw;
        if (*p < 0x80) {
            if (*p == 'i' || *p == 'l' || *p == 'I' || *p == '.' || *p == ',' || *p == ':') cw = mono ? avg_cw : avg_cw * 0.52;
            else if (*p == 'W' || *p == 'M' || *p == 'm' || *p == 'w') cw = mono ? avg_cw : avg_cw * 1.32;
            else if (*p == ' ') cw = avg_cw * 0.65;
            p++;
        } else if ((*p & 0xE0) == 0xC0) { p += 2; }
        else if ((*p & 0xF0) == 0xE0) { cw = font_size * 0.95; p += 3; } /* CJK/symbols */
        else if ((*p & 0xF8) == 0xF0) { cw = font_size * 1.05; p += 4; } /* Emoji */
        else { p++; }

        if (max_w > 0.0 && cur_w > 0.0 && cur_w + cw > max_w) {
            if (cur_w > max_line_w) max_line_w = cur_w;
            cur_w = cw;
            lines++;
        } else {
            cur_w += cw;
        }
    }
    if (cur_w > max_line_w) max_line_w = cur_w;
    if (out_w) *out_w = max_w > 0.0 ? nui_fmind(max_line_w, max_w) : max_line_w;
    if (out_h) *out_h = (double)lines * line_h;
}

static void nui_measure_text(NuiWindow *win, const char *text, double font_size, int weight, int mono, double max_w, double *out_w, double *out_h) {
    double w = 0.0, h = 0.0;
    if (win && !win->headless) {
        nui_plat_measure_text(win, text, font_size, weight, mono, max_w, &w, &h);
    }
    if (w <= 0.0 && h <= 0.0) {
        nui_measure_text_fallback(text, font_size, weight, mono, max_w, &w, &h);
    }
    if (out_w) *out_w = w;
    if (out_h) *out_h = h;
}

/* ---------- Flexbox + CSS Grid + ZStack Layout Engine ---------- */

static double nui_resolve_dim(NuiDim d, double parent_size, double fallback) {
    if (d.kind == NUI_DIM_PX) return d.val;
    if (d.kind == NUI_DIM_PCT && parent_size >= 0.0) return parent_size * (d.val / 100.0);
    return fallback;
}

static double nui_clamp_size(double v, NuiDim mn, NuiDim mx, double parent_size) {
    if (mn.kind != NUI_DIM_AUTO) {
        double lo = nui_resolve_dim(mn, parent_size, 0.0);
        if (v < lo) v = lo;
    }
    if (mx.kind != NUI_DIM_AUTO) {
        double hi = nui_resolve_dim(mx, parent_size, 1e9);
        if (v > hi) v = hi;
    }
    return v < 0.0 ? 0.0 : v;
}

static void nui_measure_intrinsic(NuiWindow *win, NuiElem *el, double avail_w, double avail_h, double *out_w, double *out_h) {
    const NuiStyle *st = &el->style;
    if (st->display == NUI_DISPLAY_NONE) {
        *out_w = 0.0; *out_h = 0.0; return;
    }
    double pad_h = st->pad[1] + st->pad[3];
    double pad_v = st->pad[0] + st->pad[2];
    double bdr_h = st->border_w[1] + st->border_w[3];
    double bdr_v = st->border_w[0] + st->border_w[2];
    double explicit_w = nui_resolve_dim(st->w, avail_w, -1.0);
    double explicit_h = nui_resolve_dim(st->h, avail_h, -1.0);

    if (el->kind == NUI_KIND_TEXT) {
        double max_tw = -1.0;
        if (explicit_w >= 0.0) max_tw = nui_fmaxd(0.0, explicit_w - pad_h - bdr_h);
        else if (st->max_w.kind != NUI_DIM_AUTO) max_tw = nui_fmaxd(0.0, nui_resolve_dim(st->max_w, avail_w, avail_w) - pad_h - bdr_h);
        else if (avail_w > 0.0) max_tw = nui_fmaxd(0.0, avail_w - pad_h - bdr_h);
        double tw = 0.0, th = 0.0;
        nui_measure_text(win, el->text, st->font_size, st->font_weight, st->font_mono, st->truncate ? -1.0 : max_tw, &tw, &th);
        el->text_w = tw;
        el->text_h = th;
        double w = explicit_w >= 0.0 ? explicit_w : (tw + pad_h + bdr_h);
        double h = explicit_h >= 0.0 ? explicit_h : (th + pad_v + bdr_v);
        *out_w = nui_clamp_size(w, st->min_w, st->max_w, avail_w);
        *out_h = nui_clamp_size(h, st->min_h, st->max_h, avail_h);
        return;
    }

    if (el->kind == NUI_KIND_BUTTON && el->child_len == 0) {
        double tw = 0.0, th = 0.0;
        nui_measure_text(win, el->text, st->font_size, st->font_weight, st->font_mono, -1.0, &tw, &th);
        el->text_w = tw;
        el->text_h = th;
        double w = explicit_w >= 0.0 ? explicit_w : (tw + pad_h + bdr_h);
        double h = explicit_h >= 0.0 ? explicit_h : (th + pad_v + bdr_v);
        *out_w = nui_clamp_size(w, st->min_w, st->max_w, avail_w);
        *out_h = nui_clamp_size(h, st->min_h, st->max_h, avail_h);
        return;
    }

    if (el->kind == NUI_KIND_INPUT || el->kind == NUI_KIND_TEXTAREA ||
        el->kind == NUI_KIND_SWITCH || el->kind == NUI_KIND_CHECKBOX ||
        el->kind == NUI_KIND_SLIDER || el->kind == NUI_KIND_PROGRESS ||
        el->kind == NUI_KIND_DIVIDER || el->kind == NUI_KIND_CANVAS ||
        el->kind == NUI_KIND_WEBVIEW || el->kind == NUI_KIND_IMAGE) {
        double w = explicit_w >= 0.0 ? explicit_w : (st->min_w.kind == NUI_DIM_PX ? st->min_w.val : 0.0);
        double h = explicit_h >= 0.0 ? explicit_h : (st->min_h.kind == NUI_DIM_PX ? st->min_h.val : 0.0);
        *out_w = nui_clamp_size(w, st->min_w, st->max_w, avail_w);
        *out_h = nui_clamp_size(h, st->min_h, st->max_h, avail_h);
        return;
    }

    /* Container intrinsic measurement (clamp width/height by min/max BEFORE measuring children!) */
    double eff_w = explicit_w >= 0.0
        ? nui_clamp_size(explicit_w, st->min_w, st->max_w, avail_w)
        : (avail_w >= 0.0 && st->max_w.kind != NUI_DIM_AUTO ? nui_fmind(avail_w, nui_resolve_dim(st->max_w, avail_w, avail_w)) : avail_w);
    double eff_h = explicit_h >= 0.0
        ? nui_clamp_size(explicit_h, st->min_h, st->max_h, avail_h)
        : avail_h;
    double inner_avail_w = eff_w >= 0.0 ? nui_fmaxd(0.0, eff_w - pad_h) : -1.0;
    double inner_avail_h = eff_h >= 0.0 ? nui_fmaxd(0.0, eff_h - pad_v) : -1.0;
    double cw = 0.0, ch = 0.0;

    if (st->display == NUI_DISPLAY_GRID) {
        int cols = st->grid_cols > 0 ? st->grid_cols : 1;
        double col_w = inner_avail_w > 0.0 ? nui_fmaxd(0.0, (inner_avail_w - st->gap_x * (cols - 1)) / (double)cols) : -1.0;
        int flow_idx = 0;
        double row_h = 0.0;
        for (int i = 0; i < el->child_len; i++) {
            NuiElem *c = el->children[i];
            if (c->style.display == NUI_DISPLAY_NONE || c->style.position == NUI_POS_ABSOLUTE) continue;
            double mw = 0, mh = 0;
            nui_measure_intrinsic(win, c, col_w, inner_avail_h, &mw, &mh);
            mw += c->style.margin[1] + c->style.margin[3];
            mh += c->style.margin[0] + c->style.margin[2];
            if (mh > row_h) row_h = mh;
            if ((flow_idx % cols) == cols - 1 || i == el->child_len - 1) {
                if (ch > 0.0) ch += st->gap_y;
                ch += row_h;
                row_h = 0.0;
            }
            flow_idx++;
        }
        cw = inner_avail_w > 0.0 ? inner_avail_w : 0.0;
    } else if (st->dir == NUI_DIR_ROW && inner_avail_w > 0.0 && !st->wrap) {
        /* 2-pass row intrinsic measurement: measure fixed items first so flex_grow items wrap to their real column width */
        int flow_count = 0;
        double fixed_w = 0.0, total_grow = 0.0;
        for (int i = 0; i < el->child_len; i++) {
            NuiElem *c = el->children[i];
            if (c->style.display == NUI_DISPLAY_NONE || c->style.position == NUI_POS_ABSOLUTE) continue;
            flow_count++;
            if (c->style.flex_grow > 0.0 && c->style.w.kind == NUI_DIM_AUTO) {
                total_grow += c->style.flex_grow;
                fixed_w += c->style.margin[1] + c->style.margin[3];
            } else {
                double mw = 0, mh = 0;
                nui_measure_intrinsic(win, c, inner_avail_w, inner_avail_h, &mw, &mh);
                mw += c->style.margin[1] + c->style.margin[3];
                mh += c->style.margin[0] + c->style.margin[2];
                fixed_w += mw;
                if (mh > ch) ch = mh;
            }
        }
        double total_gaps = flow_count > 1 ? st->gap_x * (double)(flow_count - 1) : 0.0;
        double rem_w = nui_fmaxd(0.0, inner_avail_w - fixed_w - total_gaps);
        cw = fixed_w + total_gaps;
        if (total_grow > 0.0) {
            for (int i = 0; i < el->child_len; i++) {
                NuiElem *c = el->children[i];
                if (c->style.display == NUI_DISPLAY_NONE || c->style.position == NUI_POS_ABSOLUTE) continue;
                if (c->style.flex_grow > 0.0 && c->style.w.kind == NUI_DIM_AUTO) {
                    double share_w = rem_w * (c->style.flex_grow / total_grow);
                    share_w = nui_clamp_size(share_w, c->style.min_w, c->style.max_w, inner_avail_w);
                    double mw = 0, mh = 0;
                    nui_measure_intrinsic(win, c, share_w, inner_avail_h, &mw, &mh);
                    mh += c->style.margin[0] + c->style.margin[2];
                    if (mh > ch) ch = mh;
                    cw += share_w;
                }
            }
        }
    } else {
        int flow_count = 0;
        for (int i = 0; i < el->child_len; i++) {
            NuiElem *c = el->children[i];
            if (c->style.display == NUI_DISPLAY_NONE || c->style.position == NUI_POS_ABSOLUTE) continue;
            int is_flex_zero = (c->style.flex_grow > 0.0 && c->style.flex_basis.kind == NUI_DIM_PX && c->style.flex_basis.val == 0.0);
            double mw = 0, mh = 0;
            nui_measure_intrinsic(win, c, inner_avail_w, inner_avail_h, &mw, &mh);
            if (st->dir == NUI_DIR_ROW && is_flex_zero && c->style.w.kind == NUI_DIM_AUTO) {
                mw = nui_resolve_dim(c->style.min_w, inner_avail_w, 0.0);
            } else if (st->dir == NUI_DIR_COL && is_flex_zero && c->style.h.kind == NUI_DIM_AUTO) {
                mh = nui_resolve_dim(c->style.min_h, inner_avail_h, 0.0);
            }
            mw += c->style.margin[1] + c->style.margin[3];
            mh += c->style.margin[0] + c->style.margin[2];
            if (st->dir == NUI_DIR_ROW) {
                if (flow_count > 0) cw += st->gap_x;
                cw += mw;
                if (mh > ch) ch = mh;
            } else if (st->dir == NUI_DIR_COL) {
                if (flow_count > 0) ch += st->gap_y;
                ch += mh;
                if (mw > cw) cw = mw;
            } else {
                if (mw > cw) cw = mw;
                if (mh > ch) ch = mh;
            }
            flow_count++;
        }
    }

    double w = explicit_w >= 0.0 ? explicit_w : (cw + pad_h);
    double h = explicit_h >= 0.0 ? explicit_h : (ch + pad_v);
    *out_w = nui_clamp_size(w, st->min_w, st->max_w, avail_w);
    *out_h = nui_clamp_size(h, st->min_h, st->max_h, avail_h);
}

static void nui_layout_elem(NuiWindow *win, NuiElem *el, double x, double y, double w, double h, double parent_abs_x, double parent_abs_y) {
    el->x = x;
    el->y = y;
    el->w = w < 0.0 ? 0.0 : w;
    el->h = h < 0.0 ? 0.0 : h;
    el->abs_x = parent_abs_x + x;
    el->abs_y = parent_abs_y + y;

    const NuiStyle *st = &el->style;
    if (st->display == NUI_DISPLAY_NONE) return;

    double pad_t = st->pad[0], pad_r = st->pad[1], pad_b = st->pad[2], pad_l = st->pad[3];
    double inner_w = nui_fmaxd(0.0, el->w - pad_l - pad_r);
    double inner_h = nui_fmaxd(0.0, el->h - pad_t - pad_b);

    if (el->kind == NUI_KIND_TEXT || (el->kind == NUI_KIND_BUTTON && el->child_len == 0)) {
        nui_measure_text(win, el->text, st->font_size, st->font_weight, st->font_mono,
                         st->truncate ? -1.0 : inner_w, &el->text_w, &el->text_h);
        el->content_w = el->text_w + pad_l + pad_r;
        el->content_h = el->text_h + pad_t + pad_b;
        return;
    }

    int n = el->child_len;
    if (n == 0) {
        el->content_w = el->w;
        el->content_h = el->h;
        return;
    }

    double child_origin_abs_x = el->abs_x - el->scroll_x;
    double child_origin_abs_y = el->abs_y - el->scroll_y;

    /* Separate normal-flow children from absolute-positioned children */
    int *flow = (int *)malloc((size_t)n * sizeof(int));
    int nf = 0;
    for (int i = 0; i < n; i++) {
        NuiElem *c = el->children[i];
        if (c->style.display == NUI_DISPLAY_NONE) {
            c->x = c->y = c->w = c->h = 0.0;
            continue;
        }
        if (c->style.position == NUI_POS_ABSOLUTE) {
            double cw = nui_resolve_dim(c->style.w, el->w, -1.0);
            double ch = nui_resolve_dim(c->style.h, el->h, -1.0);
            if (cw < 0.0 && c->style.has_left && c->style.has_right) cw = nui_fmaxd(0.0, el->w - c->style.left - c->style.right);
            if (ch < 0.0 && c->style.has_top && c->style.has_bottom) ch = nui_fmaxd(0.0, el->h - c->style.top - c->style.bottom);
            double iw = 0, ih = 0;
            if (cw < 0.0 || ch < 0.0) nui_measure_intrinsic(win, c, cw >= 0.0 ? cw : el->w, ch >= 0.0 ? ch : el->h, &iw, &ih);
            if (cw < 0.0) cw = iw;
            if (ch < 0.0) ch = ih;
            cw = nui_clamp_size(cw, c->style.min_w, c->style.max_w, el->w);
            ch = nui_clamp_size(ch, c->style.min_h, c->style.max_h, el->h);
            double cx = c->style.has_left ? c->style.left : (c->style.has_right ? el->w - c->style.right - cw : 0.0);
            double cy = c->style.has_top  ? c->style.top  : (c->style.has_bottom ? el->h - c->style.bottom - ch : 0.0);
            nui_layout_elem(win, c, cx, cy, cw, ch, el->abs_x, el->abs_y);
        } else {
            flow[nf++] = i;
        }
    }

    double max_content_x = pad_l + pad_r;
    double max_content_y = pad_t + pad_b;

    if (nf > 0 && st->display == NUI_DISPLAY_GRID) {
        int cols = st->grid_cols > 0 ? st->grid_cols : 1;
        double col_w = nui_fmaxd(0.0, (inner_w - st->gap_x * (cols - 1)) / (double)cols);
        int rows = (nf + cols - 1) / cols;
        double cur_y = pad_t;
        for (int r = 0; r < rows; r++) {
            double row_h = 0.0;
            for (int c_idx = 0; c_idx < cols; c_idx++) {
                int fi = r * cols + c_idx;
                if (fi >= nf) break;
                NuiElem *c = el->children[flow[fi]];
                double mw = 0, mh = 0;
                double avail_cw = nui_fmaxd(0.0, col_w - c->style.margin[1] - c->style.margin[3]);
                nui_measure_intrinsic(win, c, avail_cw, inner_h, &mw, &mh);
                double total_h = mh + c->style.margin[0] + c->style.margin[2];
                if (total_h > row_h) row_h = total_h;
            }
            for (int c_idx = 0; c_idx < cols; c_idx++) {
                int fi = r * cols + c_idx;
                if (fi >= nf) break;
                NuiElem *c = el->children[flow[fi]];
                double cx = pad_l + (double)c_idx * (col_w + st->gap_x) + c->style.margin[3];
                double cy = cur_y + c->style.margin[0];
                double cw = nui_fmaxd(0.0, col_w - c->style.margin[1] - c->style.margin[3]);
                double ch = nui_fmaxd(0.0, row_h - c->style.margin[0] - c->style.margin[2]);
                nui_layout_elem(win, c, cx, cy, cw, ch, child_origin_abs_x, child_origin_abs_y);
                if (cx + cw + pad_r > max_content_x) max_content_x = cx + cw + pad_r;
                if (cy + ch + pad_b > max_content_y) max_content_y = cy + ch + pad_b;
            }
            cur_y += row_h + st->gap_y;
        }
    } else if (nf > 0 && st->dir == NUI_DIR_STACK) {
        /* ZStack: overlay all flow children inside container bounds */
        for (int fi = 0; fi < nf; fi++) {
            NuiElem *c = el->children[flow[fi]];
            double cw = nui_resolve_dim(c->style.w, inner_w, -1.0);
            double ch = nui_resolve_dim(c->style.h, inner_h, -1.0);
            double iw = 0, ih = 0;
            if (cw < 0.0 || ch < 0.0) nui_measure_intrinsic(win, c, inner_w, inner_h, &iw, &ih);
            int al = (c->style.align_self != NUI_ALIGN_AUTO) ? c->style.align_self : st->align_items;
            if (cw < 0.0) cw = (al == NUI_ALIGN_STRETCH) ? inner_w : iw;
            if (ch < 0.0) ch = (al == NUI_ALIGN_STRETCH) ? inner_h : ih;
            cw = nui_clamp_size(cw, c->style.min_w, c->style.max_w, inner_w);
            ch = nui_clamp_size(ch, c->style.min_h, c->style.max_h, inner_h);
            double cx = pad_l + c->style.margin[3];
            double cy = pad_t + c->style.margin[0];
            if (st->justify == NUI_JUSTIFY_CENTER) cx = pad_l + (inner_w - cw) * 0.5;
            else if (st->justify == NUI_JUSTIFY_END) cx = pad_l + inner_w - cw - c->style.margin[1];
            if (al == NUI_ALIGN_CENTER) cy = pad_t + (inner_h - ch) * 0.5;
            else if (al == NUI_ALIGN_END) cy = pad_t + inner_h - ch - c->style.margin[2];
            nui_layout_elem(win, c, cx, cy, cw, ch, child_origin_abs_x, child_origin_abs_y);
            if (cx + cw + pad_r > max_content_x) max_content_x = cx + cw + pad_r;
            if (cy + ch + pad_b > max_content_y) max_content_y = cy + ch + pad_b;
        }
    } else if (nf > 0) {
        /* Flexbox Row / Column layout (supports grow, shrink, wrap, justify, align, gap, scroll!) */
        int is_row = (st->dir == NUI_DIR_ROW);
        double main_avail = is_row ? inner_w : inner_h;
        double cross_avail = is_row ? inner_h : inner_w;
        double main_gap = is_row ? st->gap_x : st->gap_y;
        double cross_gap = is_row ? st->gap_y : st->gap_x;
        int scrollable_main = is_row ? (st->overflow_x == NUI_OVERFLOW_SCROLL) : (st->overflow_y == NUI_OVERFLOW_SCROLL);

        double *base_main = (double *)calloc((size_t)nf, sizeof(double));
        double *base_cross = (double *)calloc((size_t)nf, sizeof(double));
        double *margin_main = (double *)calloc((size_t)nf, sizeof(double));
        double *margin_cross = (double *)calloc((size_t)nf, sizeof(double));

        for (int fi = 0; fi < nf; fi++) {
            NuiElem *c = el->children[flow[fi]];
            double mw = 0, mh = 0;
            double pass_w = is_row ? inner_w : nui_fmaxd(0.0, inner_w - c->style.margin[1] - c->style.margin[3]);
            double pass_h = is_row ? nui_fmaxd(0.0, inner_h - c->style.margin[0] - c->style.margin[2]) : inner_h;
            nui_measure_intrinsic(win, c, pass_w, pass_h, &mw, &mh);
            if (is_row) {
                double b = nui_resolve_dim(c->style.flex_basis, main_avail, -1.0);
                base_main[fi] = (b >= 0.0 && c->style.w.kind == NUI_DIM_AUTO) ? b : mw;
                base_cross[fi] = mh;
                margin_main[fi] = c->style.margin[1] + c->style.margin[3];
                margin_cross[fi] = c->style.margin[0] + c->style.margin[2];
            } else {
                double b = nui_resolve_dim(c->style.flex_basis, main_avail, -1.0);
                base_main[fi] = (b >= 0.0 && c->style.h.kind == NUI_DIM_AUTO) ? b : mh;
                base_cross[fi] = mw;
                margin_main[fi] = c->style.margin[0] + c->style.margin[2];
                margin_cross[fi] = c->style.margin[1] + c->style.margin[3];
            }
        }

        /* Partition into flex lines (single line unless `flex-wrap`) */
        int line_start = 0;
        double cross_cursor = is_row ? pad_t : pad_l;

        while (line_start < nf) {
            int line_end = line_start + 1;
            double line_used = base_main[line_start] + margin_main[line_start];
            if (st->wrap) {
                while (line_end < nf) {
                    double next_sz = base_main[line_end] + margin_main[line_end] + main_gap;
                    if (line_used + next_sz > main_avail + 0.5) break;
                    line_used += next_sz;
                    line_end++;
                }
            } else {
                while (line_end < nf) {
                    line_used += base_main[line_end] + margin_main[line_end] + main_gap;
                    line_end++;
                }
            }

            int lcount = line_end - line_start;
            double free_space = main_avail - line_used;
            double *final_main = (double *)malloc((size_t)lcount * sizeof(double));
            for (int k = 0; k < lcount; k++) final_main[k] = base_main[line_start + k];

            if (free_space > 0.0) {
                double total_grow = 0.0;
                for (int k = 0; k < lcount; k++) total_grow += el->children[flow[line_start + k]]->style.flex_grow;
                if (total_grow > 0.0) {
                    for (int k = 0; k < lcount; k++) {
                        NuiElem *c = el->children[flow[line_start + k]];
                        if (c->style.flex_grow > 0.0) {
                            final_main[k] += free_space * (c->style.flex_grow / total_grow);
                            final_main[k] = is_row
                                ? nui_clamp_size(final_main[k], c->style.min_w, c->style.max_w, main_avail)
                                : nui_clamp_size(final_main[k], c->style.min_h, c->style.max_h, main_avail);
                        }
                    }
                }
            } else if (free_space < 0.0 && !scrollable_main) {
                double total_shrink_w = 0.0;
                for (int k = 0; k < lcount; k++) {
                    NuiElem *c = el->children[flow[line_start + k]];
                    total_shrink_w += c->style.flex_shrink * nui_fmaxd(1.0, final_main[k]);
                }
                if (total_shrink_w > 0.0) {
                    double deficit = -free_space;
                    for (int k = 0; k < lcount; k++) {
                        NuiElem *c = el->children[flow[line_start + k]];
                        double w_factor = c->style.flex_shrink * nui_fmaxd(1.0, final_main[k]);
                        if (w_factor > 0.0) {
                            final_main[k] -= deficit * (w_factor / total_shrink_w);
                            final_main[k] = is_row
                                ? nui_clamp_size(final_main[k], c->style.min_w, c->style.max_w, main_avail)
                                : nui_clamp_size(final_main[k], c->style.min_h, c->style.max_h, main_avail);
                        }
                    }
                }
            }

            /* Recompute remaining space & line cross size */
            double used_after = (double)(lcount - 1) * main_gap;
            double line_cross = 0.0;
            for (int k = 0; k < lcount; k++) {
                NuiElem *c = el->children[flow[line_start + k]];
                used_after += final_main[k] + margin_main[line_start + k];
                double cc = base_cross[line_start + k];
                /* Re-measure wrapped text or container height if width changed in row */
                if (is_row && c->style.h.kind == NUI_DIM_AUTO) {
                    if (c->kind == NUI_KIND_TEXT) {
                        double tw = 0, th = 0;
                        double inner_tw = nui_fmaxd(0.0, final_main[k] - c->style.pad[1] - c->style.pad[3]);
                        nui_measure_text(win, c->text, c->style.font_size, c->style.font_weight, c->style.font_mono, inner_tw, &tw, &th);
                        cc = th + c->style.pad[0] + c->style.pad[2];
                        base_cross[line_start + k] = cc;
                    } else if (c->child_len > 0 && nui_fabsd(final_main[k] - base_main[line_start + k]) > 1.0) {
                        double rw = 0, rh = 0;
                        nui_measure_intrinsic(win, c, final_main[k], inner_h, &rw, &rh);
                        cc = rh;
                        base_cross[line_start + k] = cc;
                    }
                }
                double total_c = cc + margin_cross[line_start + k];
                if (total_c > line_cross) line_cross = total_c;
            }
            if (!st->wrap) {
                /* Single-line flex container cross size is bounded by container's cross_avail */
                if (cross_avail > 0.0) line_cross = cross_avail;
            }

            double rem = nui_fmaxd(0.0, main_avail - used_after);
            double main_cursor = is_row ? pad_l : pad_t;
            double extra_gap = 0.0;
            if (st->justify == NUI_JUSTIFY_CENTER) { main_cursor += rem * 0.5; }
            else if (st->justify == NUI_JUSTIFY_END) { main_cursor += rem; }
            else if (st->justify == NUI_JUSTIFY_BETWEEN && lcount > 1) { extra_gap = rem / (double)(lcount - 1); }
            else if (st->justify == NUI_JUSTIFY_AROUND && lcount > 0) { extra_gap = rem / (double)lcount; main_cursor += extra_gap * 0.5; }
            else if (st->justify == NUI_JUSTIFY_EVENLY && lcount > 0) { extra_gap = rem / (double)(lcount + 1); main_cursor += extra_gap; }

            for (int k = 0; k < lcount; k++) {
                NuiElem *c = el->children[flow[line_start + k]];
                int al = (c->style.align_self != NUI_ALIGN_AUTO) ? c->style.align_self : st->align_items;
                double cm = final_main[k];
                double cc = base_cross[line_start + k];
                int cross_auto = is_row ? (c->style.h.kind == NUI_DIM_AUTO) : (c->style.w.kind == NUI_DIM_AUTO);
                if (al == NUI_ALIGN_STRETCH && cross_auto) {
                    cc = nui_fmaxd(0.0, line_cross - margin_cross[line_start + k]);
                    cc = is_row
                        ? nui_clamp_size(cc, c->style.min_h, c->style.max_h, cross_avail)
                        : nui_clamp_size(cc, c->style.min_w, c->style.max_w, cross_avail);
                }

                double cross_off = 0.0;
                double avail_for_item = nui_fmaxd(0.0, line_cross - margin_cross[line_start + k]);
                if (al == NUI_ALIGN_CENTER) cross_off = (avail_for_item - cc) * 0.5;
                else if (al == NUI_ALIGN_END) cross_off = avail_for_item - cc;

                double cx, cy, cw, ch;
                if (is_row) {
                    cx = main_cursor + c->style.margin[3];
                    cy = cross_cursor + c->style.margin[0] + cross_off;
                    cw = cm;
                    ch = cc;
                    main_cursor += cm + margin_main[line_start + k] + main_gap + extra_gap;
                } else {
                    cx = cross_cursor + c->style.margin[3] + cross_off;
                    cy = main_cursor + c->style.margin[0];
                    cw = cc;
                    ch = cm;
                    main_cursor += cm + margin_main[line_start + k] + main_gap + extra_gap;
                }

                nui_layout_elem(win, c, cx, cy, cw, ch, child_origin_abs_x, child_origin_abs_y);
                if (cx + cw + pad_r > max_content_x) max_content_x = cx + cw + pad_r;
                if (cy + ch + pad_b > max_content_y) max_content_y = cy + ch + pad_b;
            }

            cross_cursor += line_cross + cross_gap;
            free(final_main);
            line_start = line_end;
        }

        free(base_main);
        free(base_cross);
        free(margin_main);
        free(margin_cross);
    }

    free(flow);
    el->content_w = nui_fmaxd(el->w, max_content_x);
    el->content_h = nui_fmaxd(el->h, max_content_y);
    double max_sx = nui_fmaxd(0.0, el->content_w - el->w);
    double max_sy = nui_fmaxd(0.0, el->content_h - el->h);
    el->scroll_x = nui_clampd(el->scroll_x, 0.0, max_sx);
    el->scroll_y = nui_clampd(el->scroll_y, 0.0, max_sy);
}

static void nui_win_perform_layout(NuiWindow *win) {
    if (!win || !win->root) return;
    nui_layout_elem(win, win->root, 0.0, 0.0, (double)win->width, (double)win->height, 0.0, 0.0);
    win->layout_dirty = 0;
    if (!win->headless) nui_plat_win_sync_natives(win);
}

/* ---------- Animation Stepping ---------- */

static int nui_step_elem_anims(NuiElem *el, double dt_ms) {
    if (!el) return 0;
    int any = 0;
    any |= nui_anim_step(&el->a_bg_r, dt_ms);
    any |= nui_anim_step(&el->a_bg_g, dt_ms);
    any |= nui_anim_step(&el->a_bg_b, dt_ms);
    any |= nui_anim_step(&el->a_bg_a, dt_ms);
    any |= nui_anim_step(&el->a_bd_r, dt_ms);
    any |= nui_anim_step(&el->a_bd_g, dt_ms);
    any |= nui_anim_step(&el->a_bd_b, dt_ms);
    any |= nui_anim_step(&el->a_bd_a, dt_ms);
    any |= nui_anim_step(&el->a_fg_r, dt_ms);
    any |= nui_anim_step(&el->a_fg_g, dt_ms);
    any |= nui_anim_step(&el->a_fg_b, dt_ms);
    any |= nui_anim_step(&el->a_fg_a, dt_ms);
    any |= nui_anim_step(&el->a_opacity, dt_ms);
    any |= nui_anim_step(&el->a_scale, dt_ms);
    any |= nui_anim_step(&el->a_tx, dt_ms);
    any |= nui_anim_step(&el->a_ty, dt_ms);
    any |= nui_anim_step(&el->a_rot, dt_ms);
    any |= nui_anim_step(&el->a_radius, dt_ms);
    any |= nui_anim_step(&el->a_thumb, dt_ms);
    for (int i = 0; i < el->child_len; i++) {
        any |= nui_step_elem_anims(el->children[i], dt_ms);
    }
    return any;
}

static int64_t nui_count_active_anims(NuiElem *el) {
    if (!el) return 0;
    int64_t c = el->a_bg_r.active + el->a_bg_g.active + el->a_bg_b.active + el->a_bg_a.active +
                el->a_bd_r.active + el->a_bd_g.active + el->a_bd_b.active + el->a_bd_a.active +
                el->a_fg_r.active + el->a_fg_g.active + el->a_fg_b.active + el->a_fg_a.active +
                el->a_opacity.active + el->a_scale.active + el->a_tx.active + el->a_ty.active +
                el->a_rot.active + el->a_radius.active + el->a_thumb.active;
    for (int i = 0; i < el->child_len; i++) c += nui_count_active_anims(el->children[i]);
    return c;
}

/* ---------- Reactive Re-Render Pipeline ---------- */

static void nui_win_rebuild(NuiWindow *win) {
    if (!win || !win->render_cb) return;
    win->render_count++;
    int style_mark = win->frame_style_len;
    NuiWindow *prev_track = g_nui_tracking_win;
    g_nui_tracking_win = win;
    int64_t raw = nui_call_closure0(win->render_cb);
    g_nui_tracking_win = prev_track;

    GraceUiNode *tree = (GraceUiNode *)(uintptr_t)raw;
    win->dirty = 0;
    win->root = nui_reconcile(win, win->root, tree, NULL, NULL);
    if (tree) grace_ui_free(tree);
    nui_win_sweep_frame_styles(win, style_mark);
    nui_win_perform_layout(win);
    if (!win->headless) {
        if (nui_count_active_anims(win->root) > 0) nui_plat_win_ensure_anim(win);
        nui_plat_win_request_redraw(win);
    }
}

static void nui_win_mark_dirty(NuiWindow *win) {
    if (!win || win->closed) return;
    win->dirty = 1;
    if (g_nui_batch_depth > 0) {
        g_nui_batch_dirty = 1;
        return;
    }
    if (!win->headless && win->plat_win) {
        nui_plat_win_request_redraw(win);
    }
}

/* Called right before painting a frame (by GTK4/AppKit or headless step) */
static void nui_win_prepare_frame(NuiWindow *win) {
    if (!win) return;
    if (win->dirty && win->render_cb) {
        nui_win_rebuild(win);
    } else if (win->layout_dirty && win->root) {
        nui_win_perform_layout(win);
    }
}

/* Called from platform frame clock (`dt_ms`) */
static int nui_win_tick_animations(NuiWindow *win, double dt_ms) {
    if (!win) return 0;
    if (win->dirty && win->render_cb) nui_win_rebuild(win);
    int still = nui_step_elem_anims(win->root, dt_ms);
    if (still && !win->headless) nui_plat_win_request_redraw(win);
    return still || (nui_count_active_anims(win->root) > 0);
}

/* ---------- Tree Lookup & Canvas Recording ---------- */

static NuiElem *nui_find_by_id(NuiElem *el, const char *id) {
    if (!el || !id || !id[0]) return NULL;
    if (el->id && strcmp(el->id, id) == 0) return el;
    for (int i = 0; i < el->child_len; i++) {
        NuiElem *f = nui_find_by_id(el->children[i], id);
        if (f) return f;
    }
    return NULL;
}

static int64_t nui_count_nodes(NuiElem *el) {
    if (!el) return 0;
    int64_t c = 1;
    for (int i = 0; i < el->child_len; i++) c += nui_count_nodes(el->children[i]);
    return c;
}

#if defined(__linux__) || defined(__APPLE__) || defined(__wasm__)
static void nui_record_canvas(NuiElem *el) {
    if (!el || el->kind != NUI_KIND_CANVAS) return;
    nui_canvas_reset(&el->canvas, el->w, el->h);
    if (el->source && nui_has_fn_prop(el->source, "on_draw")) {
        nui_call_fn_prop(el->source, "on_draw", (int64_t)(uintptr_t)&el->canvas);
    }
}
#endif

/* ---------- Hit Testing & Input Dispatch ---------- */

static NuiElem *nui_hit_test_rec(NuiElem *el, double x, double y) {
    if (!el || el->style.display == NUI_DISPLAY_NONE || el->style.pointer_none) return NULL;
    int inside = (x >= el->abs_x && x <= el->abs_x + el->w && y >= el->abs_y && y <= el->abs_y + el->h);
    if (!inside && (el->style.overflow_x != NUI_OVERFLOW_VISIBLE || el->style.overflow_y != NUI_OVERFLOW_VISIBLE)) {
        return NULL;
    }

    /* Search children front-to-back (highest z_index / later sibling first) */
    NuiElem *best = NULL;
    int best_z = -2147483647;
    for (int i = el->child_len - 1; i >= 0; i--) {
        NuiElem *c = el->children[i];
        NuiElem *hit = nui_hit_test_rec(c, x, y);
        if (hit && c->style.z_index >= best_z) {
            best = hit;
            best_z = c->style.z_index;
        }
    }
    if (best) return best;
    return inside ? el : NULL;
}

static NuiElem *nui_find_clickable(NuiElem *el) {
    while (el) {
        if (el->disabled) return NULL;
        if (el->kind == NUI_KIND_BUTTON || el->kind == NUI_KIND_SWITCH ||
            el->kind == NUI_KIND_CHECKBOX || el->kind == NUI_KIND_SLIDER ||
            el->kind == NUI_KIND_INPUT || el->kind == NUI_KIND_TEXTAREA ||
            (el->source && (nui_has_fn_prop(el->source, "on_click") || nui_has_fn_prop(el->source, "on_press") ||
                            nui_has_fn_prop(el->source, "on_toggle") || nui_has_fn_prop(el->source, "on_slide")))) {
            return el;
        }
        el = el->parent;
    }
    return NULL;
}

static void nui_update_slider_from_x(NuiWindow *win, NuiElem *el, double x) {
    if (!el || el->kind != NUI_KIND_SLIDER || el->w <= 1.0) return;
    double pad = 8.0;
    double t = nui_clampd((x - (el->abs_x + pad)) / nui_fmaxd(1.0, el->w - pad * 2.0), 0.0, 1.0);
    double v = el->slider_min + t * (el->slider_max - el->slider_min);
    el->slider_val = v;
    nui_sync_anim_targets(el);
    if (el->source && nui_has_fn_prop(el->source, "on_slide")) {
        nui_call_fn_prop(el->source, "on_slide", nui_f64_to_bits(v));
    }
    if (!win->headless) nui_plat_win_request_redraw(win);
}

static void nui_dispatch_hover(NuiWindow *win, double x, double y) {
    if (!win || !win->root) return;
    nui_win_prepare_frame(win);
    if (win->dragging_slider) {
        nui_update_slider_from_x(win, win->dragging_slider, x);
        return;
    }
    NuiElem *hit = nui_hit_test_rec(win->root, x, y);
    NuiElem *target = nui_find_clickable(hit);
    if (!target) target = hit;

    if (win->hovered_el != target) {
        NuiElem *old = win->hovered_el;
        win->hovered_el = target;
        if (old) {
            old->hovered = 0;
            nui_resolve_elem_style(win, old, old->parent ? &old->parent->style : NULL);
            if (old->source && nui_has_fn_prop(old->source, "on_hover")) {
                nui_call_fn_prop(old->source, "on_hover", 0);
            }
        }
        if (target) {
            target->hovered = 1;
            nui_resolve_elem_style(win, target, target->parent ? &target->parent->style : NULL);
            if (target->source && nui_has_fn_prop(target->source, "on_hover")) {
                nui_call_fn_prop(target->source, "on_hover", 1);
            }
        }
        if (!win->headless) {
            if (nui_count_active_anims(win->root) > 0) nui_plat_win_ensure_anim(win);
            nui_plat_win_request_redraw(win);
        }
    }
}

static void nui_dispatch_pointer_down(NuiWindow *win, double x, double y) {
    if (!win || !win->root) return;
    nui_win_prepare_frame(win);
    NuiElem *hit = nui_hit_test_rec(win->root, x, y);
    NuiElem *target = nui_find_clickable(hit);
    win->pressed_el = target;
    if (target) {
        target->pressed = 1;
        nui_resolve_elem_style(win, target, target->parent ? &target->parent->style : NULL);
        if (target->kind == NUI_KIND_SLIDER) {
            win->dragging_slider = target;
            nui_update_slider_from_x(win, target, x);
        }
        if (!win->headless) {
            if (nui_count_active_anims(win->root) > 0) nui_plat_win_ensure_anim(win);
            nui_plat_win_request_redraw(win);
        }
    }
}

static int nui_dispatch_pointer_up(NuiWindow *win, double x, double y) {
    if (!win || !win->root) return 0;
    win->dragging_slider = NULL;
    NuiElem *pressed = win->pressed_el;
    win->pressed_el = NULL;
    if (pressed) {
        pressed->pressed = 0;
        nui_resolve_elem_style(win, pressed, pressed->parent ? &pressed->parent->style : NULL);
    }

    NuiElem *hit = nui_hit_test_rec(win->root, x, y);
    NuiElem *target = nui_find_clickable(hit);
    if (!target || (pressed && pressed != target)) {
        if (!win->headless) nui_plat_win_request_redraw(win);
        return 0;
    }

    /* Update focus */
    if (win->focused_el != target) {
        if (win->focused_el) {
            win->focused_el->focused = 0;
            nui_resolve_elem_style(win, win->focused_el, win->focused_el->parent ? &win->focused_el->parent->style : NULL);
        }
        win->focused_el = target;
        target->focused = 1;
        nui_resolve_elem_style(win, target, target->parent ? &target->parent->style : NULL);
    }

    /* Built-in toggle controls */
    if (target->kind == NUI_KIND_SWITCH || target->kind == NUI_KIND_CHECKBOX) {
        target->checked = !target->checked;
        nui_sync_anim_targets(target);
        if (target->source && nui_has_fn_prop(target->source, "on_toggle")) {
            nui_call_fn_prop(target->source, "on_toggle", target->checked ? 1 : 0);
        }
    }

    NuiEvent ev;
    memset(&ev, 0, sizeof(ev));
    snprintf(ev.kind, sizeof(ev.kind), "click");
    snprintf(ev.target_id, sizeof(ev.target_id), "%s", target->id ? target->id : "");
    ev.x = x;
    ev.y = y;

    if (target->source && nui_has_fn_prop(target->source, "on_click")) {
        nui_call_fn_prop(target->source, "on_click", (int64_t)(uintptr_t)&ev);
    } else if (target->source && nui_has_fn_prop(target->source, "on_press")) {
        nui_call_fn_prop(target->source, "on_press", (int64_t)(uintptr_t)&ev);
    }

    if (win->dirty && win->render_cb) nui_win_rebuild(win);
    else if (!win->headless) {
        if (nui_count_active_anims(win->root) > 0) nui_plat_win_ensure_anim(win);
        nui_plat_win_request_redraw(win);
    }
    return 1;
}

static void nui_dispatch_scroll(NuiWindow *win, double x, double y, double dx, double dy) {
    if (!win || !win->root) return;
    nui_win_prepare_frame(win);
    NuiElem *hit = nui_hit_test_rec(win->root, x, y);
    while (hit) {
        int can_y = (hit->style.overflow_y == NUI_OVERFLOW_SCROLL) && (hit->content_h > hit->h + 0.5);
        int can_x = (hit->style.overflow_x == NUI_OVERFLOW_SCROLL) && (hit->content_w > hit->w + 0.5);
        if (can_y || can_x) {
            if (can_y) hit->scroll_y = nui_clampd(hit->scroll_y + dy, 0.0, nui_fmaxd(0.0, hit->content_h - hit->h));
            if (can_x) hit->scroll_x = nui_clampd(hit->scroll_x + dx, 0.0, nui_fmaxd(0.0, hit->content_w - hit->w));
            win->layout_dirty = 1;
            nui_win_perform_layout(win);
            if (hit->source && nui_has_fn_prop(hit->source, "on_scroll")) {
                nui_call_fn_prop(hit->source, "on_scroll", nui_f64_to_bits(hit->scroll_y));
            }
            if (!win->headless) nui_plat_win_request_redraw(win);
            return;
        }
        hit = hit->parent;
    }
}

static void nui_dispatch_key(NuiWindow *win, const char *key, const char *text, int64_t mods, int is_down) {
    if (!win) return;
    NuiEvent ev;
    memset(&ev, 0, sizeof(ev));
    snprintf(ev.kind, sizeof(ev.kind), "%s", is_down ? "keydown" : "keyup");
    snprintf(ev.key, sizeof(ev.key), "%s", key ? key : "");
    ev.text = (char *)(text ? text : "");
    ev.mods = mods;
    if (win->focused_el && win->focused_el->id) {
        snprintf(ev.target_id, sizeof(ev.target_id), "%s", win->focused_el->id);
    }
    if (win->focused_el && win->focused_el->source && nui_has_fn_prop(win->focused_el->source, "on_key")) {
        nui_call_fn_prop(win->focused_el->source, "on_key", (int64_t)(uintptr_t)&ev);
    }
    if (win->on_key_cb) {
        nui_call_closure1(win->on_key_cb, (int64_t)(uintptr_t)&ev);
    }
    if (win->dirty && win->render_cb) nui_win_rebuild(win);
}

static void nui_dispatch_input_change(NuiWindow *win, NuiElem *el, const char *new_text) {
    if (!win || !el) return;
    nui_set_str(&el->value, new_text);
    if (el->source) {
        if (nui_has_fn_prop(el->source, "on_change")) {
            nui_call_fn_prop(el->source, "on_change", (int64_t)(uintptr_t)el->value);
        }
        if (nui_has_fn_prop(el->source, "on_input")) {
            nui_call_fn_prop(el->source, "on_input", (int64_t)(uintptr_t)el->value);
        }
    }
    if (win->dirty && win->render_cb) nui_win_rebuild(win);
}

static void nui_dispatch_input_submit(NuiWindow *win, NuiElem *el) {
    if (!win || !el) return;
    if (el->source && nui_has_fn_prop(el->source, "on_submit")) {
        nui_call_fn_prop(el->source, "on_submit", (int64_t)(uintptr_t)(el->value ? el->value : ""));
    }
    if (win->dirty && win->render_cb) nui_win_rebuild(win);
}

static void nui_dispatch_webview_message(NuiWindow *win, NuiElem *el, const char *msg) {
    if (!win || !el) return;
    const char *m = msg ? msg : "";
    if (el->source && nui_has_fn_prop(el->source, "on_message")) {
        nui_call_fn_prop(el->source, "on_message", (int64_t)(uintptr_t)m);
    }
    if (win->dirty && win->render_cb) nui_win_rebuild(win);
}

/* ---------- JSON Layout Dump for Inspector & Tests ---------- */

static void nui_write_layout_json(NuiElem *el, GraceStrBuilder *sb) {
    if (!el) { grace_sb_push_mem(sb, "null", 4); return; }
    grace_sb_push_mem(sb, "{\"tag\":", 7);
    grace_ui_push_json_str(sb, el->tag);
    if (el->id && el->id[0]) {
        grace_sb_push_mem(sb, ",\"id\":", 6);
        grace_ui_push_json_str(sb, el->id);
    }
    char num[160];
    snprintf(num, sizeof(num), ",\"x\":%.2f,\"y\":%.2f,\"w\":%.2f,\"h\":%.2f,\"scroll_y\":%.2f,\"opacity\":%.3f,\"scale\":%.3f",
             el->abs_x, el->abs_y, el->w, el->h, el->scroll_y,
             el->a_opacity.inited ? el->a_opacity.cur : el->style.opacity,
             el->a_scale.inited ? el->a_scale.cur : el->style.scale);
    grace_sb_push_str(sb, num);
    if (el->text && el->text[0]) {
        grace_sb_push_mem(sb, ",\"text\":", 8);
        grace_ui_push_json_str(sb, el->text);
    }
    if (el->child_len > 0) {
        grace_sb_push_mem(sb, ",\"children\":[", 13);
        for (int i = 0; i < el->child_len; i++) {
            if (i > 0) grace_sb_push_byte(sb, ',');
            nui_write_layout_json(el->children[i], sb);
        }
        grace_sb_push_byte(sb, ']');
    }
    grace_sb_push_byte(sb, '}');
}

/* ==========================================================================
 * Public Grace Runtime C ABI (`grace_nui_*`)
 * ========================================================================== */

char *grace_nui_default_backend(void) {
    return nui_strdup(nui_plat_name());
}

void grace_nui_batch(int64_t cb_i64) {
    GraceClosure *cl = (GraceClosure *)(uintptr_t)cb_i64;
    g_nui_batch_depth++;
    nui_call_closure0(cl);
    g_nui_batch_depth--;
    if (g_nui_batch_depth == 0 && g_nui_batch_dirty && g_nui_active_app) {
        g_nui_batch_dirty = 0;
        for (int i = 0; i < g_nui_active_app->win_len; i++) {
            NuiWindow *w = g_nui_active_app->windows[i];
            if (w && w->dirty && !w->headless && w->plat_win) {
                nui_plat_win_request_redraw(w);
            }
        }
    }
}

/* ---------- Color C ABI (`Color`) ---------- */

int64_t grace_nui_color_hex(int64_t rgb) {
    uint32_t u = (uint32_t)rgb;
    return nui_color_pack_u8((int)((u >> 16) & 0xFF), (int)((u >> 8) & 0xFF), (int)(u & 0xFF), 255);
}

int64_t grace_nui_color_hexa(int64_t rgba) {
    uint32_t u = (uint32_t)rgba;
    return nui_color_pack_u8((int)((u >> 24) & 0xFF), (int)((u >> 16) & 0xFF), (int)((u >> 8) & 0xFF), (int)(u & 0xFF));
}

int64_t grace_nui_color_rgb(int64_t r, int64_t g, int64_t b) {
    return nui_color_pack_u8((int)r, (int)g, (int)b, 255);
}

int64_t grace_nui_color_rgba(int64_t r, int64_t g, int64_t b, int64_t a_bits) {
    int a = (int)llround(nui_clampd(nui_bits_to_f64(a_bits), 0.0, 1.0) * 255.0);
    return nui_color_pack_u8((int)r, (int)g, (int)b, a);
}

int64_t grace_nui_color_parse(const char *s) {
    return nui_color_parse_str(s);
}

int64_t grace_nui_color_alpha(int64_t color, int64_t a_bits) {
    uint64_t v = (uint64_t)color;
    int r = (int)((v >> 24) & 0xFF);
    int g = (int)((v >> 16) & 0xFF);
    int b = (int)((v >> 8)  & 0xFF);
    int a = (int)llround(nui_clampd(nui_bits_to_f64(a_bits), 0.0, 1.0) * 255.0);
    return nui_color_pack_u8(r, g, b, a);
}

/* ---------- Immutable Style Builder C ABI (`Style`) ---------- */

static NuiStyleSpec *nui_style_clone(void *sp) {
    NuiStyleSpec *out = (NuiStyleSpec *)calloc(1, sizeof(NuiStyleSpec));
    if (sp) nui_style_spec_copy_into(out, (const NuiStyleSpec *)sp);
    nui_track_frame_style(out);
    return out;
}

static uint8_t nui_parse_justify_str(const char *mode) {
    if (!mode) return NUI_JUSTIFY_START;
    if (strcmp(mode, "center") == 0)  return NUI_JUSTIFY_CENTER;
    if (strcmp(mode, "end") == 0)     return NUI_JUSTIFY_END;
    if (strcmp(mode, "between") == 0) return NUI_JUSTIFY_BETWEEN;
    if (strcmp(mode, "around") == 0)  return NUI_JUSTIFY_AROUND;
    if (strcmp(mode, "evenly") == 0)  return NUI_JUSTIFY_EVENLY;
    return NUI_JUSTIFY_START;
}

static uint8_t nui_parse_align_str(const char *mode, uint8_t fallback) {
    if (!mode) return fallback;
    if (strcmp(mode, "start") == 0)   return NUI_ALIGN_START;
    if (strcmp(mode, "center") == 0)  return NUI_ALIGN_CENTER;
    if (strcmp(mode, "end") == 0)     return NUI_ALIGN_END;
    if (strcmp(mode, "stretch") == 0) return NUI_ALIGN_STRETCH;
    if (strcmp(mode, "auto") == 0)    return NUI_ALIGN_AUTO;
    return fallback;
}

static void nui_style_merge_state_slot(NuiStyleSpec *out, int slot, const NuiStyleBase *src) {
    if (!out || !src || src->mask == 0 || slot < 0 || slot >= NUI_ST_COUNT) return;
    if (!out->states[slot]) {
        out->states[slot] = (NuiStyleBase *)calloc(1, sizeof(NuiStyleBase));
    }
    nui_style_base_merge(out->states[slot], src);
}

void *grace_nui_style_new(void) {
    return nui_style_clone(NULL);
}

void *grace_nui_style_merge(void *a_p, void *b_p) {
    NuiStyleSpec *out = nui_style_clone(a_p);
    const NuiStyleSpec *b = (const NuiStyleSpec *)b_p;
    if (b) {
        nui_style_base_merge(&out->base, &b->base);
        for (int i = 0; i < NUI_ST_COUNT; i++) {
            if (b->states[i]) nui_style_merge_state_slot(out, i, b->states[i]);
        }
    }
    return out;
}

void *grace_nui_style_w(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.w_kind = NUI_DIM_PX; out->base.w_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_W);
    return out;
}

void *grace_nui_style_h(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.h_kind = NUI_DIM_PX; out->base.h_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_H);
    return out;
}

void *grace_nui_style_size(void *sp, int64_t w_bits, int64_t h_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.w_kind = NUI_DIM_PX; out->base.w_val = (float)nui_bits_to_f64(w_bits);
    out->base.h_kind = NUI_DIM_PX; out->base.h_val = (float)nui_bits_to_f64(h_bits);
    out->base.mask |= NUI_SM(NUI_SB_W) | NUI_SM(NUI_SB_H);
    return out;
}

void *grace_nui_style_w_pct(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.w_kind = NUI_DIM_PCT; out->base.w_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_W);
    return out;
}

void *grace_nui_style_h_pct(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.h_kind = NUI_DIM_PCT; out->base.h_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_H);
    return out;
}

void *grace_nui_style_w_full(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.w_kind = NUI_DIM_PCT; out->base.w_val = 100.0f;
    out->base.mask |= NUI_SM(NUI_SB_W);
    return out;
}

void *grace_nui_style_h_full(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.h_kind = NUI_DIM_PCT; out->base.h_val = 100.0f;
    out->base.mask |= NUI_SM(NUI_SB_H);
    return out;
}

void *grace_nui_style_fill(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.w_kind = NUI_DIM_PCT; out->base.w_val = 100.0f;
    out->base.h_kind = NUI_DIM_PCT; out->base.h_val = 100.0f;
    out->base.mask |= NUI_SM(NUI_SB_W) | NUI_SM(NUI_SB_H);
    return out;
}

void *grace_nui_style_min_w(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.min_w_kind = NUI_DIM_PX; out->base.min_w_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_MIN_W);
    return out;
}

void *grace_nui_style_max_w(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.max_w_kind = NUI_DIM_PX; out->base.max_w_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_MAX_W);
    return out;
}

void *grace_nui_style_min_h(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.min_h_kind = NUI_DIM_PX; out->base.min_h_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_MIN_H);
    return out;
}

void *grace_nui_style_max_h(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.max_h_kind = NUI_DIM_PX; out->base.max_h_val = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_MAX_H);
    return out;
}

void *grace_nui_style_p(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.pad[0] = out->base.pad[1] = out->base.pad[2] = out->base.pad[3] = v;
    out->base.mask |= NUI_SM(NUI_SB_PT) | NUI_SM(NUI_SB_PR) | NUI_SM(NUI_SB_PB) | NUI_SM(NUI_SB_PL);
    return out;
}

void *grace_nui_style_px(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.pad[1] = out->base.pad[3] = v;
    out->base.mask |= NUI_SM(NUI_SB_PR) | NUI_SM(NUI_SB_PL);
    return out;
}

void *grace_nui_style_py(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.pad[0] = out->base.pad[2] = v;
    out->base.mask |= NUI_SM(NUI_SB_PT) | NUI_SM(NUI_SB_PB);
    return out;
}

void *grace_nui_style_pt(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.pad[0] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_PT);
    return out;
}

void *grace_nui_style_pr(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.pad[1] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_PR);
    return out;
}

void *grace_nui_style_pb(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.pad[2] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_PB);
    return out;
}

void *grace_nui_style_pl(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.pad[3] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_PL);
    return out;
}

void *grace_nui_style_m(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.margin[0] = out->base.margin[1] = out->base.margin[2] = out->base.margin[3] = v;
    out->base.mask |= NUI_SM(NUI_SB_MT) | NUI_SM(NUI_SB_MR) | NUI_SM(NUI_SB_MB) | NUI_SM(NUI_SB_ML);
    return out;
}

void *grace_nui_style_mx(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.margin[1] = out->base.margin[3] = v;
    out->base.mask |= NUI_SM(NUI_SB_MR) | NUI_SM(NUI_SB_ML);
    return out;
}

void *grace_nui_style_my(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.margin[0] = out->base.margin[2] = v;
    out->base.mask |= NUI_SM(NUI_SB_MT) | NUI_SM(NUI_SB_MB);
    return out;
}

void *grace_nui_style_mt(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.margin[0] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_MT);
    return out;
}

void *grace_nui_style_mr(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.margin[1] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_MR);
    return out;
}

void *grace_nui_style_mb(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.margin[2] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_MB);
    return out;
}

void *grace_nui_style_ml(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.margin[3] = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_ML);
    return out;
}

void *grace_nui_style_gap(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.gap_x = out->base.gap_y = v;
    out->base.mask |= NUI_SM(NUI_SB_GAP_X) | NUI_SM(NUI_SB_GAP_Y);
    return out;
}

void *grace_nui_style_gap_xy(void *sp, int64_t gx_bits, int64_t gy_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.gap_x = (float)nui_bits_to_f64(gx_bits);
    out->base.gap_y = (float)nui_bits_to_f64(gy_bits);
    out->base.mask |= NUI_SM(NUI_SB_GAP_X) | NUI_SM(NUI_SB_GAP_Y);
    return out;
}

void *grace_nui_style_flex(void *sp, int64_t g_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float g = (float)nui_bits_to_f64(g_bits);
    out->base.flex_grow = g;
    out->base.flex_shrink = g > 0.0f ? 1.0f : 0.0f;
    out->base.flex_basis_kind = NUI_DIM_PX;
    out->base.flex_basis_val = 0.0f;
    out->base.mask |= NUI_SM(NUI_SB_FLEX_GROW) | NUI_SM(NUI_SB_FLEX_SHRINK) | NUI_SM(NUI_SB_FLEX_BASIS);
    return out;
}

void *grace_nui_style_grow(void *sp, int64_t g_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.flex_grow = (float)nui_bits_to_f64(g_bits);
    out->base.mask |= NUI_SM(NUI_SB_FLEX_GROW);
    return out;
}

void *grace_nui_style_shrink(void *sp, int64_t g_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.flex_shrink = (float)nui_bits_to_f64(g_bits);
    out->base.mask |= NUI_SM(NUI_SB_FLEX_SHRINK);
    return out;
}

void *grace_nui_style_dir(void *sp, int64_t dir) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.dir = (uint8_t)dir;
    out->base.mask |= NUI_SM(NUI_SB_DIR);
    return out;
}

void *grace_nui_style_wrap(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.wrap = 1;
    out->base.mask |= NUI_SM(NUI_SB_WRAP);
    return out;
}

void *grace_nui_style_justify(void *sp, const char *mode) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.justify = nui_parse_justify_str(mode);
    out->base.mask |= NUI_SM(NUI_SB_JUSTIFY);
    return out;
}

void *grace_nui_style_items(void *sp, const char *mode) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.align_items = nui_parse_align_str(mode, NUI_ALIGN_STRETCH);
    out->base.mask |= NUI_SM(NUI_SB_ALIGN_ITEMS);
    return out;
}

void *grace_nui_style_align_self(void *sp, const char *mode) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.align_self = nui_parse_align_str(mode, NUI_ALIGN_AUTO);
    out->base.mask |= NUI_SM(NUI_SB_ALIGN_SELF);
    return out;
}

void *grace_nui_style_center(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.justify = NUI_JUSTIFY_CENTER;
    out->base.align_items = NUI_ALIGN_CENTER;
    out->base.mask |= NUI_SM(NUI_SB_JUSTIFY) | NUI_SM(NUI_SB_ALIGN_ITEMS);
    return out;
}

void *grace_nui_style_pos(void *sp, int64_t pos) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.position = pos ? NUI_POS_ABSOLUTE : NUI_POS_RELATIVE;
    out->base.mask |= NUI_SM(NUI_SB_POSITION);
    return out;
}

void *grace_nui_style_top(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.top = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_TOP);
    return out;
}

void *grace_nui_style_right(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.right = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_RIGHT);
    return out;
}

void *grace_nui_style_bottom(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.bottom = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_BOTTOM);
    return out;
}

void *grace_nui_style_left(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.left = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_LEFT);
    return out;
}

void *grace_nui_style_inset(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float v = (float)nui_bits_to_f64(v_bits);
    out->base.top = out->base.right = out->base.bottom = out->base.left = v;
    out->base.mask |= NUI_SM(NUI_SB_TOP) | NUI_SM(NUI_SB_RIGHT) | NUI_SM(NUI_SB_BOTTOM) | NUI_SM(NUI_SB_LEFT);
    return out;
}

void *grace_nui_style_z_index(void *sp, int64_t z) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.z_index = (int32_t)z;
    out->base.mask |= NUI_SM(NUI_SB_Z_INDEX);
    return out;
}

void *grace_nui_style_hidden(void *sp, int64_t v) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.hidden = v ? 1 : 0;
    out->base.mask |= NUI_SM(NUI_SB_HIDDEN);
    return out;
}

void *grace_nui_style_overflow(void *sp, int64_t mode) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.overflow_mode = (uint8_t)mode;
    out->base.mask |= NUI_SM(NUI_SB_OVERFLOW);
    return out;
}

void *grace_nui_style_cursor_pointer(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.cursor_pointer = 1;
    out->base.mask |= NUI_SM(NUI_SB_CURSOR_PTR);
    return out;
}

void *grace_nui_style_pointer_none(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.pointer_none = 1;
    out->base.mask |= NUI_SM(NUI_SB_POINTER_NONE);
    return out;
}

void *grace_nui_style_bg(void *sp, int64_t col) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.bg = col;
    out->base.mask = (out->base.mask & ~NUI_SM(NUI_SB_GRAD)) | NUI_SM(NUI_SB_BG);
    return out;
}

void *grace_nui_style_bg_gradient(void *sp, int64_t angle_bits, int64_t c1, int64_t c2) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.grad_angle = (float)nui_bits_to_f64(angle_bits);
    out->base.grad_from = c1;
    out->base.grad_to = c2;
    out->base.mask = (out->base.mask & ~NUI_SM(NUI_SB_BG)) | NUI_SM(NUI_SB_GRAD);
    return out;
}

void *grace_nui_style_color(void *sp, int64_t col) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.color = col;
    out->base.mask |= NUI_SM(NUI_SB_COLOR);
    return out;
}

void *grace_nui_style_radius(void *sp, int64_t r_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.radius = (float)nui_bits_to_f64(r_bits);
    out->base.radius_full = 0;
    out->base.mask |= NUI_SM(NUI_SB_RADIUS);
    return out;
}

void *grace_nui_style_radius_full(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.radius_full = 1;
    out->base.mask |= NUI_SM(NUI_SB_RADIUS);
    return out;
}

void *grace_nui_style_border(void *sp, int64_t w_bits, int64_t col) {
    NuiStyleSpec *out = nui_style_clone(sp);
    float w = (float)nui_bits_to_f64(w_bits);
    out->base.border_w[0] = out->base.border_w[1] = out->base.border_w[2] = out->base.border_w[3] = w;
    out->base.border_color = col;
    out->base.mask |= NUI_SM(NUI_SB_BORDER_T) | NUI_SM(NUI_SB_BORDER_R) | NUI_SM(NUI_SB_BORDER_B) |
                      NUI_SM(NUI_SB_BORDER_L) | NUI_SM(NUI_SB_BORDER_COLOR);
    return out;
}

void *grace_nui_style_border_side(void *sp, int64_t side, int64_t w_bits, int64_t col) {
    NuiStyleSpec *out = nui_style_clone(sp);
    if (side >= 0 && side <= 3) {
        out->base.border_w[side] = (float)nui_bits_to_f64(w_bits);
        out->base.border_color = col;
        out->base.mask |= NUI_SM(NUI_SB_BORDER_T + (int)side) | NUI_SM(NUI_SB_BORDER_COLOR);
    }
    return out;
}

void *grace_nui_style_border_color(void *sp, int64_t col) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.border_color = col;
    out->base.mask |= NUI_SM(NUI_SB_BORDER_COLOR);
    return out;
}

void *grace_nui_style_shadow(void *sp, int64_t x_bits, int64_t y_bits, int64_t blur_bits, int64_t col) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.shadow_mode = 4;
    out->base.shadow_x = (float)nui_bits_to_f64(x_bits);
    out->base.shadow_y = (float)nui_bits_to_f64(y_bits);
    out->base.shadow_blur = (float)nui_bits_to_f64(blur_bits);
    out->base.shadow_color = col;
    out->base.mask |= NUI_SM(NUI_SB_SHADOW);
    return out;
}

void *grace_nui_style_shadow_preset(void *sp, int64_t preset) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.shadow_mode = (uint8_t)(preset < 0 ? 0 : (preset > 3 ? 3 : preset));
    out->base.mask |= NUI_SM(NUI_SB_SHADOW);
    return out;
}

void *grace_nui_style_font_size(void *sp, int64_t px_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.font_size = (float)nui_bits_to_f64(px_bits);
    out->base.mask |= NUI_SM(NUI_SB_FONT_SIZE);
    return out;
}

void *grace_nui_style_font_weight(void *sp, int64_t w) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.font_weight = (int32_t)w;
    out->base.mask |= NUI_SM(NUI_SB_FONT_WEIGHT);
    return out;
}

void *grace_nui_style_font_mono(void *sp, int64_t mono) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.font_mono = mono ? 1 : 0;
    out->base.mask |= NUI_SM(NUI_SB_FONT_MONO);
    return out;
}

void *grace_nui_style_text_align(void *sp, const char *align) {
    NuiStyleSpec *out = nui_style_clone(sp);
    if (align && strcmp(align, "center") == 0) out->base.text_align = NUI_TEXT_CENTER;
    else if (align && strcmp(align, "right") == 0) out->base.text_align = NUI_TEXT_RIGHT;
    else out->base.text_align = NUI_TEXT_LEFT;
    out->base.mask |= NUI_SM(NUI_SB_TEXT_ALIGN);
    return out;
}

void *grace_nui_style_truncate(void *sp) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.truncate = 1;
    out->base.mask |= NUI_SM(NUI_SB_TRUNCATE);
    return out;
}

void *grace_nui_style_opacity(void *sp, int64_t a_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.opacity = (float)nui_clampd(nui_bits_to_f64(a_bits), 0.0, 1.0);
    out->base.mask |= NUI_SM(NUI_SB_OPACITY);
    return out;
}

void *grace_nui_style_scale(void *sp, int64_t v_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.scale = (float)nui_bits_to_f64(v_bits);
    out->base.mask |= NUI_SM(NUI_SB_SCALE);
    return out;
}

void *grace_nui_style_translate(void *sp, int64_t x_bits, int64_t y_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.translate_x = (float)nui_bits_to_f64(x_bits);
    out->base.translate_y = (float)nui_bits_to_f64(y_bits);
    out->base.mask |= NUI_SM(NUI_SB_TRANSLATE);
    return out;
}

void *grace_nui_style_rotate(void *sp, int64_t deg_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.rotate_deg = (float)nui_bits_to_f64(deg_bits);
    out->base.mask |= NUI_SM(NUI_SB_ROTATE);
    return out;
}

void *grace_nui_style_transition(void *sp, int64_t ms_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.transition_ms = (float)nui_bits_to_f64(ms_bits);
    out->base.mask |= NUI_SM(NUI_SB_TRANSITION);
    return out;
}

void *grace_nui_style_spring(void *sp, int64_t stiff_bits, int64_t damp_bits) {
    NuiStyleSpec *out = nui_style_clone(sp);
    out->base.use_spring = 1;
    out->base.spring_stiffness = (float)nui_bits_to_f64(stiff_bits);
    out->base.spring_damping = (float)nui_bits_to_f64(damp_bits);
    out->base.mask |= NUI_SM(NUI_SB_SPRING);
    return out;
}

void *grace_nui_style_state(void *sp, int64_t kind, void *sub_p) {
    NuiStyleSpec *out = nui_style_clone(sp);
    const NuiStyleSpec *sub = (const NuiStyleSpec *)sub_p;
    if (!sub || kind < 0 || kind > 4) return out;
    nui_style_merge_state_slot(out, (int)kind, &sub->base);
    if (kind == NUI_ST_DARK) {
        if (sub->states[NUI_ST_HOVER])  nui_style_merge_state_slot(out, NUI_ST_DARK_HOVER,  sub->states[NUI_ST_HOVER]);
        if (sub->states[NUI_ST_ACTIVE]) nui_style_merge_state_slot(out, NUI_ST_DARK_ACTIVE, sub->states[NUI_ST_ACTIVE]);
        if (sub->states[NUI_ST_FOCUS])  nui_style_merge_state_slot(out, NUI_ST_DARK_FOCUS,  sub->states[NUI_ST_FOCUS]);
    } else if (kind == NUI_ST_LIGHT) {
        if (sub->states[NUI_ST_HOVER])  nui_style_merge_state_slot(out, NUI_ST_LIGHT_HOVER,  sub->states[NUI_ST_HOVER]);
        if (sub->states[NUI_ST_ACTIVE]) nui_style_merge_state_slot(out, NUI_ST_LIGHT_ACTIVE, sub->states[NUI_ST_ACTIVE]);
        if (sub->states[NUI_ST_FOCUS])  nui_style_merge_state_slot(out, NUI_ST_LIGHT_FOCUS,  sub->states[NUI_ST_FOCUS]);
    }
    return out;
}

/* ---------- App ---------- */

void *grace_nui_app_new(const char *name) {
    NuiApp *app = (NuiApp *)calloc(1, sizeof(NuiApp));
    app->name = nui_strdup(name && name[0] ? name : "Grace App");
    app->next_timer_id = 1;
    g_nui_active_app = app;
    return app;
}

void *grace_nui_app_window(void *app_p, const char *title, int64_t w, int64_t h) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return NULL;
    NuiWindow *win = (NuiWindow *)calloc(1, sizeof(NuiWindow));
    win->app = app;
    win->title = nui_strdup(title && title[0] ? title : app->name);
    win->width = w > 0 ? w : 960;
    win->height = h > 0 ? h : 640;
    win->scale = 1.0;
    win->resizable = 1;
    win->decorated = 1;
    win->dirty = 1;
    if (app->win_len >= app->win_cap) {
        app->win_cap = app->win_cap ? app->win_cap * 2 : 4;
        app->windows = (NuiWindow **)realloc(app->windows, (size_t)app->win_cap * sizeof(NuiWindow *));
    }
    app->windows[app->win_len++] = win;
    return win;
}

void grace_nui_app_set_theme(void *app_p, const char *mode) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app || !mode) return;
    if (strcmp(mode, "dark") == 0) app->theme_override = 1;
    else if (strcmp(mode, "light") == 0) app->theme_override = 2;
    else app->theme_override = 0;
    for (int i = 0; i < app->win_len; i++) {
        if (app->windows[i]) {
            nui_win_mark_dirty(app->windows[i]);
            if (app->windows[i]->root) nui_resolve_tree_styles(app->windows[i], app->windows[i]->root, NULL);
        }
    }
}

int64_t grace_nui_app_is_dark(void *app_p) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return 1;
    if (app->theme_override == 1) return 1;
    if (app->theme_override == 2) return 0;
    return nui_plat_is_dark(app) ? 1 : 0;
}

char *grace_nui_app_clipboard_get(void *app_p) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return nui_strdup("");
    if (app->headless_only) return nui_strdup(app->headless_clipboard ? app->headless_clipboard : "");
    return nui_plat_clipboard_get(app);
}

void grace_nui_app_clipboard_set(void *app_p, const char *text) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return;
    free(app->headless_clipboard);
    app->headless_clipboard = nui_strdup(text);
    if (!app->headless_only) nui_plat_clipboard_set(app, text ? text : "");
}

int64_t grace_nui_app_open_url(void *app_p, const char *url) {
    (void)app_p;
    if (!url || !url[0]) return 0;
    return nui_plat_open_url(url) ? 1 : 0;
}

char *grace_nui_app_backend(void *app_p) {
    NuiApp *app = (NuiApp *)app_p;
    if (app && app->headless_only) return nui_strdup("headless");
    return nui_strdup(nui_plat_name());
}

int64_t grace_nui_app_is_webview_available(void *app_p) {
    (void)app_p;
    return nui_plat_webview_available() ? 1 : 0;
}

static int64_t nui_app_add_timer(NuiApp *app, int64_t ms, int64_t cb_i64, int repeating) {
    if (!app || !cb_i64) return 0;
    NuiTimer *t = (NuiTimer *)calloc(1, sizeof(NuiTimer));
    t->id = app->next_timer_id++;
    t->interval_ms = ms > 0 ? ms : 1;
    t->repeating = repeating;
    t->cb = (GraceClosure *)(uintptr_t)cb_i64;
    t->app = app;
    if (app->timer_len >= app->timer_cap) {
        app->timer_cap = app->timer_cap ? app->timer_cap * 2 : 8;
        app->timers = (NuiTimer **)realloc(app->timers, (size_t)app->timer_cap * sizeof(NuiTimer *));
    }
    app->timers[app->timer_len++] = t;
    if (app->plat_inited && !app->headless_only) nui_plat_schedule_timer(app, t);
    return t->id;
}

int64_t grace_nui_app_on_interval(void *app_p, int64_t ms, int64_t cb_i64) {
    return nui_app_add_timer((NuiApp *)app_p, ms, cb_i64, 1);
}

int64_t grace_nui_app_after(void *app_p, int64_t ms, int64_t cb_i64) {
    return nui_app_add_timer((NuiApp *)app_p, ms, cb_i64, 0);
}

void grace_nui_app_cancel_timer(void *app_p, int64_t id) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return;
    for (int i = 0; i < app->timer_len; i++) {
        if (app->timers[i] && app->timers[i]->id == id) {
            app->timers[i]->cancelled = 1;
            nui_plat_cancel_timer(app, app->timers[i]);
        }
    }
}

int64_t grace_nui_app_run(void *app_p) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return 1;
    app->running = 1;
    if (!app->plat_inited) {
        if (!nui_plat_app_init(app)) {
            app->headless_only = 1;
            for (int i = 0; i < app->win_len; i++) {
                if (app->windows[i]) {
                    app->windows[i]->headless = 1;
                    nui_win_prepare_frame(app->windows[i]);
                }
            }
            return 0;
        }
        app->plat_inited = 1;
    }
    for (int i = 0; i < app->timer_len; i++) {
        if (app->timers[i] && !app->timers[i]->cancelled && !app->timers[i]->plat_handle) {
            nui_plat_schedule_timer(app, app->timers[i]);
        }
    }
    return (int64_t)nui_plat_app_run(app);
}

int64_t grace_nui_app_run_frames(void *app_p, int64_t frames, int64_t dt_ms) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return 0;
    app->headless_only = 1;
    for (int i = 0; i < app->win_len; i++) {
        if (app->windows[i]) {
            app->windows[i]->headless = 1;
            nui_win_prepare_frame(app->windows[i]);
        }
    }
    int64_t step_ms = dt_ms > 0 ? dt_ms : 16;
    for (int64_t f = 0; f < frames; f++) {
        for (int ti = 0; ti < app->timer_len; ti++) {
            NuiTimer *t = app->timers[ti];
            if (!t || t->cancelled) continue;
            t->accum_ms += step_ms;
            if (t->accum_ms >= t->interval_ms) {
                t->accum_ms -= t->interval_ms;
                if (!t->repeating) t->cancelled = 1;
                nui_call_closure0(t->cb);
            }
        }
        for (int wi = 0; wi < app->win_len; wi++) {
            NuiWindow *w = app->windows[wi];
            if (w && !w->closed) {
                nui_win_prepare_frame(w);
                nui_win_tick_animations(w, (double)step_ms);
            }
        }
    }
    return frames;
}

void grace_nui_app_quit(void *app_p) {
    NuiApp *app = (NuiApp *)app_p;
    if (!app) return;
    app->running = 0;
    if (!app->headless_only) nui_plat_app_quit(app);
}

/* ---------- Window ---------- */

void grace_nui_win_set_title(void *win_p, const char *title) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    nui_set_str(&win->title, title);
    if (!win->headless && win->plat_win) nui_plat_win_update_meta(win);
}

void grace_nui_win_set_size(void *win_p, int64_t w, int64_t h) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    if (w > 0) win->width = w;
    if (h > 0) win->height = h;
    win->layout_dirty = 1;
    if (!win->headless && win->plat_win) nui_plat_win_update_meta(win);
    else if (win->root) nui_win_perform_layout(win);
}

void grace_nui_win_min_size(void *win_p, int64_t w, int64_t h) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    win->min_w = w; win->min_h = h;
    if (!win->headless && win->plat_win) nui_plat_win_update_meta(win);
}

void grace_nui_win_max_size(void *win_p, int64_t w, int64_t h) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    win->max_w = w; win->max_h = h;
    if (!win->headless && win->plat_win) nui_plat_win_update_meta(win);
}

void grace_nui_win_set_resizable(void *win_p, int64_t v) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    win->resizable = v ? 1 : 0;
    if (!win->headless && win->plat_win) nui_plat_win_update_meta(win);
}

void grace_nui_win_set_decorated(void *win_p, int64_t v) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    win->decorated = v ? 1 : 0;
    if (!win->headless && win->plat_win) nui_plat_win_update_meta(win);
}

void grace_nui_win_set_titlebar_style(void *win_p, const char *style) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || !style) return;
    if (strcmp(style, "unified") == 0) win->titlebar_style = 1;
    else if (strcmp(style, "hidden") == 0) win->titlebar_style = 2;
    else win->titlebar_style = 0;
    if (!win->headless && win->plat_win) nui_plat_win_update_meta(win);
}

int64_t grace_nui_win_width(void *win_p) { return win_p ? ((NuiWindow *)win_p)->width : 0; }
int64_t grace_nui_win_height(void *win_p) { return win_p ? ((NuiWindow *)win_p)->height : 0; }
int64_t grace_nui_win_scale(void *win_p) { return nui_f64_to_bits(win_p ? ((NuiWindow *)win_p)->scale : 1.0); }
int64_t grace_nui_win_is_dark(void *win_p) { return nui_win_effective_dark((NuiWindow *)win_p) ? 1 : 0; }

void grace_nui_win_set_theme(void *win_p, const char *mode) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || !mode) return;
    if (strcmp(mode, "dark") == 0) win->theme_override = 1;
    else if (strcmp(mode, "light") == 0) win->theme_override = 2;
    else win->theme_override = 0;
    nui_win_mark_dirty(win);
    if (win->root) nui_resolve_tree_styles(win, win->root, NULL);
}

void grace_nui_win_render(void *win_p, int64_t builder_cb) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    win->render_cb = (GraceClosure *)(uintptr_t)builder_cb;
    win->dirty = 1;
    if (!win->headless && win->plat_win) nui_plat_win_request_redraw(win);
}

void grace_nui_win_invalidate(void *win_p) {
    nui_win_mark_dirty((NuiWindow *)win_p);
}

void grace_nui_win_set_focus(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || !win->root) return;
    NuiElem *el = nui_find_by_id(win->root, id);
    if (win->focused_el && win->focused_el != el) {
        win->focused_el->focused = 0;
        nui_resolve_elem_style(win, win->focused_el, win->focused_el->parent ? &win->focused_el->parent->style : NULL);
    }
    win->focused_el = el;
    if (el) {
        el->focused = 1;
        nui_resolve_elem_style(win, el, el->parent ? &el->parent->style : NULL);
    }
    if (!win->headless) nui_plat_win_request_redraw(win);
}

void grace_nui_win_scroll_to(void *win_p, const char *id, int64_t x_bits, int64_t y_bits) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || !win->root) return;
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return;
    el->scroll_x = nui_clampd(nui_bits_to_f64(x_bits), 0.0, nui_fmaxd(0.0, el->content_w - el->w));
    el->scroll_y = nui_clampd(nui_bits_to_f64(y_bits), 0.0, nui_fmaxd(0.0, el->content_h - el->h));
    el->scroll_gen++;
    nui_win_perform_layout(win);
    if (!win->headless) nui_plat_win_request_redraw(win);
}

void grace_nui_win_webview_load_url(void *win_p, const char *id, const char *url) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return;
    nui_set_str(&el->url, url);
    nui_set_str(&el->last_loaded_url, url);
    if (!win->headless) nui_plat_webview_cmd(win, el, NUI_WV_LOAD_URL, url ? url : "", "");
}

void grace_nui_win_webview_load_html(void *win_p, const char *id, const char *html, const char *base) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return;
    nui_set_str(&el->html, html);
    nui_set_str(&el->last_loaded_html, html);
    if (!win->headless) nui_plat_webview_cmd(win, el, NUI_WV_LOAD_HTML, html ? html : "", base ? base : "");
}

void grace_nui_win_webview_eval_js(void *win_p, const char *id, const char *js) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el || win->headless) return;
    nui_plat_webview_cmd(win, el, NUI_WV_EVAL_JS, js ? js : "", "");
}

void grace_nui_win_webview_go_back(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || win->headless) return;
    NuiElem *el = nui_find_by_id(win->root, id);
    if (el) nui_plat_webview_cmd(win, el, NUI_WV_GO_BACK, "", "");
}

void grace_nui_win_webview_go_forward(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || win->headless) return;
    NuiElem *el = nui_find_by_id(win->root, id);
    if (el) nui_plat_webview_cmd(win, el, NUI_WV_GO_FORWARD, "", "");
}

void grace_nui_win_webview_reload(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || win->headless) return;
    NuiElem *el = nui_find_by_id(win->root, id);
    if (el) nui_plat_webview_cmd(win, el, NUI_WV_RELOAD, "", "");
}

char *grace_nui_win_open_file_dialog(void *win_p, const char *title, const char *filters) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || win->headless) return nui_strdup("");
    return nui_plat_file_dialog(win, 0, title ? title : "Open File", filters ? filters : "");
}

char *grace_nui_win_save_file_dialog(void *win_p, const char *title, const char *def_name) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || win->headless) return nui_strdup("");
    return nui_plat_file_dialog(win, 1, title ? title : "Save File", def_name ? def_name : "");
}

void grace_nui_win_on_key(void *win_p, int64_t cb_i64) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (win) win->on_key_cb = (GraceClosure *)(uintptr_t)cb_i64;
}

void grace_nui_win_on_close(void *win_p, int64_t cb_i64) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (win) win->on_close_cb = (GraceClosure *)(uintptr_t)cb_i64;
}

int64_t grace_nui_win_screenshot(void *win_p, const char *path) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || !path || !path[0] || win->headless) return 0;
    nui_win_prepare_frame(win);
    return nui_plat_win_screenshot(win, path) ? 1 : 0;
}

void grace_nui_win_close(void *win_p) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win || win->closed) return;
    win->closed = 1;
    if (!win->headless && win->plat_win) nui_plat_win_close(win);
}

void grace_nui_win_mount_headless(void *win_p) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    win->headless = 1;
    if (win->app) win->app->headless_only = 1;
    win->dirty = 1;
    nui_win_prepare_frame(win);
}

void grace_nui_win_step(void *win_p, int64_t dt_ms) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return;
    nui_win_prepare_frame(win);
    nui_win_tick_animations(win, (double)(dt_ms > 0 ? dt_ms : 16));
    if (win->dirty) nui_win_prepare_frame(win);
}

int64_t grace_nui_win_click_id(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return 0;
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return 0;
    double cx = el->abs_x + el->w * 0.5;
    double cy = el->abs_y + el->h * 0.5;
    nui_dispatch_pointer_down(win, cx, cy);
    return nui_dispatch_pointer_up(win, cx, cy) ? 1 : 0;
}

int64_t grace_nui_win_click_at(void *win_p, int64_t x_bits, int64_t y_bits) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return 0;
    double x = nui_bits_to_f64(x_bits), y = nui_bits_to_f64(y_bits);
    nui_dispatch_pointer_down(win, x, y);
    return nui_dispatch_pointer_up(win, x, y) ? 1 : 0;
}

void grace_nui_win_hover_at(void *win_p, int64_t x_bits, int64_t y_bits) {
    nui_dispatch_hover((NuiWindow *)win_p, nui_bits_to_f64(x_bits), nui_bits_to_f64(y_bits));
}

void grace_nui_win_scroll_at(void *win_p, int64_t x_bits, int64_t y_bits, int64_t dx_bits, int64_t dy_bits) {
    nui_dispatch_scroll((NuiWindow *)win_p, nui_bits_to_f64(x_bits), nui_bits_to_f64(y_bits),
                        nui_bits_to_f64(dx_bits), nui_bits_to_f64(dy_bits));
}

int64_t grace_nui_win_type_into(void *win_p, const char *id, const char *text) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return 0;
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return 0;
    nui_dispatch_input_change(win, el, text ? text : "");
    return 1;
}

int64_t grace_nui_win_submit_id(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return 0;
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return 0;
    nui_dispatch_input_submit(win, el);
    return 1;
}

int64_t grace_nui_win_send_webview_msg(void *win_p, const char *id, const char *msg) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return 0;
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return 0;
    nui_dispatch_webview_message(win, el, msg ? msg : "");
    return 1;
}

void grace_nui_win_press_key(void *win_p, const char *key, int64_t mods) {
    nui_dispatch_key((NuiWindow *)win_p, key ? key : "", key ? key : "", mods, 1);
}

int64_t grace_nui_win_box_x(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return nui_f64_to_bits(0.0);
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    return nui_f64_to_bits(el ? el->abs_x : 0.0);
}

int64_t grace_nui_win_box_y(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return nui_f64_to_bits(0.0);
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    return nui_f64_to_bits(el ? el->abs_y : 0.0);
}

int64_t grace_nui_win_box_w(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return nui_f64_to_bits(0.0);
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    return nui_f64_to_bits(el ? el->w : 0.0);
}

int64_t grace_nui_win_box_h(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return nui_f64_to_bits(0.0);
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    return nui_f64_to_bits(el ? el->h : 0.0);
}

char *grace_nui_win_node_text(void *win_p, const char *id) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return nui_strdup("");
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el) return nui_strdup("");
    if (el->kind == NUI_KIND_INPUT || el->kind == NUI_KIND_TEXTAREA) return nui_strdup(el->value);
    return el->source ? grace_ui_text(el->source) : nui_strdup(el->text);
}

char *grace_nui_win_node_prop(void *win_p, const char *id, const char *key) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return nui_strdup("");
    nui_win_prepare_frame(win);
    NuiElem *el = nui_find_by_id(win->root, id);
    if (!el || !el->source) return nui_strdup("");
    return grace_ui_prop(el->source, key);
}

int64_t grace_nui_win_node_count(void *win_p) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return 0;
    nui_win_prepare_frame(win);
    return nui_count_nodes(win->root);
}

int64_t grace_nui_win_render_count(void *win_p) {
    return win_p ? ((NuiWindow *)win_p)->render_count : 0;
}

int64_t grace_nui_win_active_animations(void *win_p) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return 0;
    return nui_count_active_anims(win->root);
}

char *grace_nui_win_layout_json(void *win_p) {
    NuiWindow *win = (NuiWindow *)win_p;
    if (!win) return nui_strdup("null");
    nui_win_prepare_frame(win);
    GraceStrBuilder *sb = grace_sb_with_capacity(512);
    nui_write_layout_json(win->root, sb);
    return grace_html_into_str(sb);
}

/* ---------- Signals ---------- */

static void nui_sig_subscribe_active(NuiSignal *s) {
    if (!s || !g_nui_tracking_win) return;
    for (int i = 0; i < s->sub_len; i++) {
        if (s->subs[i].win == g_nui_tracking_win) return;
    }
    if (s->sub_len >= s->sub_cap) {
        s->sub_cap = s->sub_cap ? s->sub_cap * 2 : 4;
        s->subs = (NuiSignalSub *)realloc(s->subs, (size_t)s->sub_cap * sizeof(NuiSignalSub));
    }
    s->subs[s->sub_len].win = g_nui_tracking_win;
    s->subs[s->sub_len].cb = NULL;
    s->subs[s->sub_len].is_str = s->is_str;
    s->sub_len++;
}

static void nui_sig_notify(NuiSignal *s) {
    if (!s) return;
    for (int i = 0; i < s->sub_len; i++) {
        if (s->subs[i].win) nui_win_mark_dirty(s->subs[i].win);
        if (s->subs[i].cb) {
            if (s->is_str) nui_call_closure1(s->subs[i].cb, (int64_t)(uintptr_t)(s->s_val ? s->s_val : ""));
            else nui_call_closure1(s->subs[i].cb, s->i_val);
        }
    }
}

void *grace_nui_sig_new(int64_t init) {
    NuiSignal *s = (NuiSignal *)calloc(1, sizeof(NuiSignal));
    s->is_str = 0;
    s->i_val = init;
    return s;
}

int64_t grace_nui_sig_get(void *sp) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s) return 0;
    nui_sig_subscribe_active(s);
    return s->i_val;
}

int64_t grace_nui_sig_get_bool(void *sp) {
    return grace_nui_sig_get(sp) != 0 ? 1 : 0;
}

void grace_nui_sig_set(void *sp, int64_t val) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s || s->i_val == val) return;
    s->i_val = val;
    nui_sig_notify(s);
}

int64_t grace_nui_sig_add(void *sp, int64_t delta) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s) return 0;
    s->i_val += delta;
    if (delta != 0) nui_sig_notify(s);
    return s->i_val;
}

int64_t grace_nui_sig_toggle(void *sp) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s) return 0;
    s->i_val = s->i_val ? 0 : 1;
    nui_sig_notify(s);
    return s->i_val;
}

int64_t grace_nui_sig_peek(void *sp) {
    return sp ? ((NuiSignal *)sp)->i_val : 0;
}

void grace_nui_sig_on_change(void *sp, int64_t cb_i64) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s || !cb_i64) return;
    if (s->sub_len >= s->sub_cap) {
        s->sub_cap = s->sub_cap ? s->sub_cap * 2 : 4;
        s->subs = (NuiSignalSub *)realloc(s->subs, (size_t)s->sub_cap * sizeof(NuiSignalSub));
    }
    s->subs[s->sub_len].win = NULL;
    s->subs[s->sub_len].cb = (GraceClosure *)(uintptr_t)cb_i64;
    s->subs[s->sub_len].is_str = s->is_str;
    s->sub_len++;
}

void *grace_nui_strsig_new(const char *init) {
    NuiSignal *s = (NuiSignal *)calloc(1, sizeof(NuiSignal));
    s->is_str = 1;
    s->s_val = nui_strdup(init);
    return s;
}

char *grace_nui_strsig_get(void *sp) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s) return nui_strdup("");
    nui_sig_subscribe_active(s);
    return nui_strdup(s->s_val);
}

void grace_nui_strsig_set(void *sp, const char *val) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s) return;
    const char *v = val ? val : "";
    if (s->s_val && strcmp(s->s_val, v) == 0) return;
    free(s->s_val);
    s->s_val = nui_strdup(v);
    nui_sig_notify(s);
}

char *grace_nui_strsig_peek(void *sp) {
    NuiSignal *s = (NuiSignal *)sp;
    return nui_strdup(s ? s->s_val : "");
}

int64_t grace_nui_strsig_len(void *sp) {
    NuiSignal *s = (NuiSignal *)sp;
    if (!s) return 0;
    nui_sig_subscribe_active(s);
    return (int64_t)strlen(s->s_val ? s->s_val : "");
}

void grace_nui_strsig_on_change(void *sp, int64_t cb_i64) {
    grace_nui_sig_on_change(sp, cb_i64);
}

/* ---------- UiCanvas C ABI ---------- */

int64_t grace_nui_canvas_width(void *cp) { return nui_f64_to_bits(cp ? ((NuiCanvas *)cp)->width : 0.0); }
int64_t grace_nui_canvas_height(void *cp) { return nui_f64_to_bits(cp ? ((NuiCanvas *)cp)->height : 0.0); }

void grace_nui_canvas_clear(void *cp, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_CLEAR);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_fill_rect(void *cp, int64_t x, int64_t y, int64_t w, int64_t h, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_FILL_RECT);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
    cmd->c = nui_bits_to_f64(w); cmd->d = nui_bits_to_f64(h);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_stroke_rect(void *cp, int64_t x, int64_t y, int64_t w, int64_t h, int64_t lw, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_STROKE_RECT);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
    cmd->c = nui_bits_to_f64(w); cmd->d = nui_bits_to_f64(h);
    cmd->e = nui_bits_to_f64(lw);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_fill_rrect(void *cp, int64_t x, int64_t y, int64_t w, int64_t h, int64_t r, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_FILL_RRECT);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
    cmd->c = nui_bits_to_f64(w); cmd->d = nui_bits_to_f64(h);
    cmd->e = nui_bits_to_f64(r);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_stroke_rrect(void *cp, int64_t x, int64_t y, int64_t w, int64_t h, int64_t r, int64_t lw, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_STROKE_RRECT);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
    cmd->c = nui_bits_to_f64(w); cmd->d = nui_bits_to_f64(h);
    cmd->e = nui_bits_to_f64(r); cmd->f = nui_bits_to_f64(lw);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_fill_circle(void *cp, int64_t cx, int64_t cy, int64_t r, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_FILL_CIRCLE);
    cmd->a = nui_bits_to_f64(cx); cmd->b = nui_bits_to_f64(cy); cmd->c = nui_bits_to_f64(r);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_stroke_circle(void *cp, int64_t cx, int64_t cy, int64_t r, int64_t lw, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_STROKE_CIRCLE);
    cmd->a = nui_bits_to_f64(cx); cmd->b = nui_bits_to_f64(cy);
    cmd->c = nui_bits_to_f64(r); cmd->d = nui_bits_to_f64(lw);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_line(void *cp, int64_t x1, int64_t y1, int64_t x2, int64_t y2, int64_t lw, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_LINE);
    cmd->a = nui_bits_to_f64(x1); cmd->b = nui_bits_to_f64(y1);
    cmd->c = nui_bits_to_f64(x2); cmd->d = nui_bits_to_f64(y2);
    cmd->e = nui_bits_to_f64(lw);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_fill_grad_rect(void *cp, int64_t x, int64_t y, int64_t w, int64_t h, int64_t r, int64_t c1, int64_t c2, int64_t angle) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_FILL_GRAD_RECT);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
    cmd->c = nui_bits_to_f64(w); cmd->d = nui_bits_to_f64(h);
    cmd->e = nui_bits_to_f64(r); cmd->f = nui_bits_to_f64(angle);
    cmd->col1 = nui_color_unpack(c1);
    cmd->col2 = nui_color_unpack(c2);
}

void grace_nui_canvas_fill_text(void *cp, int64_t x, int64_t y, const char *text, int64_t fs, int64_t color) {
    NuiCanvas *cv = (NuiCanvas *)cp;
    if (!cv) return;
    NuiCanvasCmd *cmd = nui_canvas_push(cv, NUI_COP_FILL_TEXT);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
    cmd->c = nui_bits_to_f64(fs);
    cmd->text = nui_strdup(text);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_begin_path(void *cp) { if (cp) nui_canvas_push((NuiCanvas *)cp, NUI_COP_BEGIN_PATH); }
void grace_nui_canvas_close_path(void *cp) { if (cp) nui_canvas_push((NuiCanvas *)cp, NUI_COP_CLOSE_PATH); }
void grace_nui_canvas_save(void *cp)       { if (cp) nui_canvas_push((NuiCanvas *)cp, NUI_COP_SAVE); }
void grace_nui_canvas_restore(void *cp)    { if (cp) nui_canvas_push((NuiCanvas *)cp, NUI_COP_RESTORE); }

void grace_nui_canvas_move_to(void *cp, int64_t x, int64_t y) {
    if (!cp) return;
    NuiCanvasCmd *cmd = nui_canvas_push((NuiCanvas *)cp, NUI_COP_MOVE_TO);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
}

void grace_nui_canvas_line_to(void *cp, int64_t x, int64_t y) {
    if (!cp) return;
    NuiCanvasCmd *cmd = nui_canvas_push((NuiCanvas *)cp, NUI_COP_LINE_TO);
    cmd->a = nui_bits_to_f64(x); cmd->b = nui_bits_to_f64(y);
}

void grace_nui_canvas_fill_path(void *cp, int64_t color) {
    if (!cp) return;
    NuiCanvasCmd *cmd = nui_canvas_push((NuiCanvas *)cp, NUI_COP_FILL_PATH);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_stroke_path(void *cp, int64_t lw, int64_t color) {
    if (!cp) return;
    NuiCanvasCmd *cmd = nui_canvas_push((NuiCanvas *)cp, NUI_COP_STROKE_PATH);
    cmd->a = nui_bits_to_f64(lw);
    cmd->col1 = nui_color_unpack(color);
}

void grace_nui_canvas_translate(void *cp, int64_t dx, int64_t dy) {
    if (!cp) return;
    NuiCanvasCmd *cmd = nui_canvas_push((NuiCanvas *)cp, NUI_COP_TRANSLATE);
    cmd->a = nui_bits_to_f64(dx); cmd->b = nui_bits_to_f64(dy);
}

void grace_nui_canvas_scale(void *cp, int64_t sx, int64_t sy) {
    if (!cp) return;
    NuiCanvasCmd *cmd = nui_canvas_push((NuiCanvas *)cp, NUI_COP_SCALE);
    cmd->a = nui_bits_to_f64(sx); cmd->b = nui_bits_to_f64(sy);
}

void grace_nui_canvas_rotate(void *cp, int64_t rad) {
    if (!cp) return;
    NuiCanvasCmd *cmd = nui_canvas_push((NuiCanvas *)cp, NUI_COP_ROTATE);
    cmd->a = nui_bits_to_f64(rad);
}

/* ---------- UiEvent C ABI ---------- */

char *grace_nui_ev_kind(void *ep)      { return nui_strdup(ep ? ((NuiEvent *)ep)->kind : ""); }
char *grace_nui_ev_target_id(void *ep) { return nui_strdup(ep ? ((NuiEvent *)ep)->target_id : ""); }
char *grace_nui_ev_key(void *ep)       { return nui_strdup(ep ? ((NuiEvent *)ep)->key : ""); }
char *grace_nui_ev_text(void *ep)      { return nui_strdup(ep && ((NuiEvent *)ep)->text ? ((NuiEvent *)ep)->text : ""); }
int64_t grace_nui_ev_x(void *ep)       { return nui_f64_to_bits(ep ? ((NuiEvent *)ep)->x : 0.0); }
int64_t grace_nui_ev_y(void *ep)       { return nui_f64_to_bits(ep ? ((NuiEvent *)ep)->y : 0.0); }
int64_t grace_nui_ev_dx(void *ep)      { return nui_f64_to_bits(ep ? ((NuiEvent *)ep)->dx : 0.0); }
int64_t grace_nui_ev_dy(void *ep)      { return nui_f64_to_bits(ep ? ((NuiEvent *)ep)->dy : 0.0); }
int64_t grace_nui_ev_mods(void *ep)    { return ep ? ((NuiEvent *)ep)->mods : 0; }
int64_t grace_nui_ev_ctrl(void *ep)    { return ep && (((NuiEvent *)ep)->mods & 2) ? 1 : 0; }
int64_t grace_nui_ev_shift(void *ep)   { return ep && (((NuiEvent *)ep)->mods & 1) ? 1 : 0; }
int64_t grace_nui_ev_alt(void *ep)     { return ep && (((NuiEvent *)ep)->mods & 4) ? 1 : 0; }
int64_t grace_nui_ev_meta(void *ep)    { return ep && (((NuiEvent *)ep)->mods & 8) ? 1 : 0; }
