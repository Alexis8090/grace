/* ============================================================================
 * Grace Standard Library Web & HTTP Native Runtime (`std.web`, `std.http`, `std.fs`)
 * ============================================================================
 * - Zero-churn auto-XSS-escaped Html builder (`GraceHtml`)
 * - Fast HTML/Attr escaper, CSS minifier, Grace lexical syntax highlighter
 * - CommonMark/GFM Markdown -> semantic HTML renderer (headings, tables, lists, code)
 * - Ultra-compact (~3 KiB) zero-dependency `<grace-island>` WASM hydration runtime
 * - Native POSIX HTTP/1.1 multi-route + static file server (`GraceHttpServer`)
 */

#include <ctype.h>
#include <errno.h>
#if defined(__wasm__)
typedef int grace_sock_t;
#define GRACE_INVALID_SOCK (-1)
static inline int grace_sock_valid(grace_sock_t s) { return s >= 0; }
static inline void grace_sock_close(grace_sock_t s) { (void)s; }
static inline void grace_sock_shutdown(grace_sock_t s) { (void)s; }
static inline void grace_net_init(void) {}
static inline void grace_sock_set_timeout_sec(grace_sock_t s, int sec) { (void)s; (void)sec; }
#elif !defined(_WIN32)
#include <signal.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/time.h>
typedef int grace_sock_t;
#define GRACE_INVALID_SOCK (-1)
static inline int grace_sock_valid(grace_sock_t s) { return s >= 0; }
static inline void grace_sock_close(grace_sock_t s) { close(s); }
static inline void grace_sock_shutdown(grace_sock_t s) { shutdown(s, SHUT_RDWR); }
static inline void grace_net_init(void) { signal(SIGPIPE, SIG_IGN); }
static inline void grace_sock_set_timeout_sec(grace_sock_t s, int sec) {
    struct timeval tv;
    tv.tv_sec = sec;
    tv.tv_usec = 0;
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
}
#else
#include <signal.h>
typedef SOCKET grace_sock_t;
#define GRACE_INVALID_SOCK INVALID_SOCKET
static inline int grace_sock_valid(grace_sock_t s) { return s != INVALID_SOCKET; }
static inline void grace_sock_close(grace_sock_t s) { closesocket(s); }
static inline void grace_sock_shutdown(grace_sock_t s) { shutdown(s, SD_BOTH); }
static atomic_int g_grace_wsa_inited = 0;
static inline void grace_net_init(void) {
    if (atomic_exchange(&g_grace_wsa_inited, 1) == 0) {
        WSADATA wsa;
        (void)WSAStartup(MAKEWORD(2, 2), &wsa);
    }
}
static inline void grace_sock_set_timeout_sec(grace_sock_t s, int sec) {
    DWORD ms = (DWORD)(sec * 1000);
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (const char *)&ms, (int)sizeof(ms));
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, (const char *)&ms, (int)sizeof(ms));
}
#endif

/* ---------- Extended FS helpers (`mkdir_all`, `copy_file`) ---------- */

int64_t grace_fs_mkdir_all(const char *path) {
    if (!path || !path[0]) return 0;
    size_t len = strlen(path);
    char *tmp = (char *)malloc(len + 2);
    if (!tmp) return 0;
    memcpy(tmp, path, len + 1);
    while (len > 1 && (tmp[len - 1] == '/' || tmp[len - 1] == '\\')) {
        if (len == 3 && tmp[1] == ':') break;
        tmp[--len] = '\0';
    }
    size_t start = 1;
#ifdef _WIN32
    if (len >= 2 && tmp[1] == ':') start = 3;
#endif
    for (size_t i = start; i < len; i++) {
        if (tmp[i] == '/' || tmp[i] == '\\') {
            char saved = tmp[i];
            tmp[i] = '\0';
#ifdef _WIN32
            if (_mkdir(tmp) != 0 && errno != EEXIST) { free(tmp); return 0; }
#else
            if (mkdir(tmp, 0755) != 0 && errno != EEXIST) { free(tmp); return 0; }
#endif
            tmp[i] = saved;
        }
    }
#ifdef _WIN32
    int ok = (_mkdir(tmp) == 0 || errno == EEXIST) ? 1 : 0;
#else
    int ok = (mkdir(tmp, 0755) == 0 || errno == EEXIST) ? 1 : 0;
#endif
    free(tmp);
    return ok;
}

int64_t grace_fs_copy_file(const char *src, const char *dst) {
    if (!src || !dst) return 0;
    FILE *in_f = fopen(src, "rb");
    if (!in_f) return 0;
    FILE *out_f = fopen(dst, "wb");
    if (!out_f) { fclose(in_f); return 0; }
    uint8_t buf[65536];
    int64_t ok = 1;
    while (1) {
        size_t n = fread(buf, 1, sizeof(buf), in_f);
        if (n == 0) {
            if (ferror(in_f)) ok = 0;
            break;
        }
        if (fwrite(buf, 1, n, out_f) != n) { ok = 0; break; }
    }
    fclose(in_f);
    fclose(out_f);
    return ok;
}

/* ---------- Auto-XSS-Escaped HTML Builder (`Html`) ---------- */

typedef GraceStrBuilder GraceHtml;

static void grace_sb_push_escaped_html(GraceStrBuilder *sb, const char *s, size_t len) {
    if (!sb || !s || len == 0) return;
    size_t start = 0;
    for (size_t i = 0; i < len; i++) {
        const char *rep = NULL;
        size_t rlen = 0;
        switch (s[i]) {
            case '&':  rep = "&amp;";  rlen = 5; break;
            case '<':  rep = "&lt;";   rlen = 4; break;
            case '>':  rep = "&gt;";   rlen = 4; break;
            case '"':  rep = "&quot;"; rlen = 6; break;
            case '\'': rep = "&#39;";  rlen = 5; break;
            default: break;
        }
        if (rep) {
            if (i > start) grace_sb_push_mem(sb, s + start, i - start);
            grace_sb_push_mem(sb, rep, rlen);
            start = i + 1;
        }
    }
    if (len > start) grace_sb_push_mem(sb, s + start, len - start);
}

GraceHtml *grace_html_new(void) { return grace_sb_with_capacity(256); }
GraceHtml *grace_html_with_capacity(int64_t cap) { return grace_sb_with_capacity(cap > 0 ? cap : 256); }
void grace_html_free(GraceHtml *h) { grace_sb_free(h); }
int64_t grace_html_len(GraceHtml *h) { return grace_sb_len(h); }
void grace_html_clear(GraceHtml *h) { grace_sb_clear(h); }
char *grace_html_finish(GraceHtml *h) { return grace_sb_finish(h); }

char *grace_html_into_str(GraceHtml *h) {
    if (!h) { char *z = (char *)malloc(1); z[0] = '\0'; return z; }
    if (!h->data) { free(h); char *z = (char *)malloc(1); z[0] = '\0'; return z; }
    if (h->len + 1 > h->cap) {
        grace_sb_push_byte(h, '\0');
        h->len--;
    } else {
        h->data[h->len] = '\0';
    }
    char *out = (char *)h->data;
    free(h);
    return out;
}

void grace_html_raw(GraceHtml *h, const char *s) {
    if (h && s) grace_sb_push_str(h, s);
}

void grace_html_raw_len(GraceHtml *h, const char *s, int64_t len) {
    if (h && s && len > 0) grace_sb_push_mem(h, s, (size_t)len);
}

void grace_html_text(GraceHtml *h, const char *s) {
    if (h && s) grace_sb_push_escaped_html(h, s, strlen(s));
}

void grace_html_i64(GraceHtml *h, int64_t v) {
    if (h) grace_sb_push_i64(h, v);
}

void grace_html_bool(GraceHtml *h, int64_t v) {
    if (!h) return;
    if (v) grace_sb_push_mem(h, "true", 4);
    else grace_sb_push_mem(h, "false", 5);
}

/* ---------- Declarative Native UI Retained Tree (`UiNode`, `ui { ... }`) ---------- */

typedef struct GraceUiProp {
    char *key;
    char *val;
} GraceUiProp;

typedef struct GraceUiFnProp {
    char *key;
    GraceClosure *closure;
    int64_t arity;
} GraceUiFnProp;

typedef struct GraceUiNode {
    int64_t rc;
    char *tag;
    char *id;
    char *cls;
    char *text;
    GraceUiProp *props;
    int64_t prop_len;
    int64_t prop_cap;
    GraceUiFnProp *fn_props;
    int64_t fn_prop_len;
    int64_t fn_prop_cap;
    void *style;
    struct GraceUiNode **children;
    int64_t child_len;
    int64_t child_cap;
} GraceUiNode;

static char *grace_ui_strdup(const char *s) {
    if (!s) { char *z = (char *)malloc(1); z[0] = '\0'; return z; }
    size_t n = strlen(s);
    char *out = (char *)malloc(n + 1);
    memcpy(out, s, n + 1);
    return out;
}

GraceUiNode *grace_ui_elem(const char *tag, const char *id, const char *cls) {
    GraceUiNode *n = (GraceUiNode *)calloc(1, sizeof(GraceUiNode));
    n->rc = 1;
    n->tag = grace_ui_strdup(tag ? tag : "div");
    n->id = grace_ui_strdup(id ? id : "");
    n->cls = grace_ui_strdup(cls ? cls : "");
    n->text = grace_ui_strdup("");
    return n;
}

GraceUiNode *grace_ui_fragment(void) {
    return grace_ui_elem("fragment", "", "");
}

GraceUiNode *grace_ui_text_node(const char *text) {
    GraceUiNode *n = grace_ui_elem("#text", "", "");
    free(n->text);
    n->text = grace_ui_strdup(text ? text : "");
    return n;
}

GraceUiNode *grace_ui_retain(GraceUiNode *n) {
    if (n) n->rc++;
    return n;
}

void grace_ui_free(GraceUiNode *n) {
    if (!n) return;
    if (--n->rc > 0) return;
    free(n->tag);
    free(n->id);
    free(n->cls);
    free(n->text);
    for (int64_t i = 0; i < n->prop_len; i++) {
        free(n->props[i].key);
        free(n->props[i].val);
    }
    free(n->props);
    for (int64_t i = 0; i < n->fn_prop_len; i++) {
        free(n->fn_props[i].key);
    }
    free(n->fn_props);
    for (int64_t i = 0; i < n->child_len; i++) {
        grace_ui_free(n->children[i]);
    }
    free(n->children);
    free(n);
}

void grace_ui_set_prop_str(GraceUiNode *n, const char *key, const char *val) {
    if (!n || !key) return;
    const char *v = val ? val : "";
    if (strcmp(key, "id") == 0) {
        free(n->id);
        n->id = grace_ui_strdup(v);
        return;
    }
    if (strcmp(key, "class") == 0) {
        if (n->cls && n->cls[0] && v[0]) {
            size_t a = strlen(n->cls), b = strlen(v);
            char *m = (char *)malloc(a + 1 + b + 1);
            memcpy(m, n->cls, a);
            m[a] = ' ';
            memcpy(m + a + 1, v, b + 1);
            free(n->cls);
            n->cls = m;
        } else if (v[0]) {
            free(n->cls);
            n->cls = grace_ui_strdup(v);
        }
        return;
    }
    for (int64_t i = 0; i < n->prop_len; i++) {
        if (strcmp(n->props[i].key, key) == 0) {
            free(n->props[i].val);
            n->props[i].val = grace_ui_strdup(v);
            return;
        }
    }
    if (n->prop_len >= n->prop_cap) {
        n->prop_cap = n->prop_cap ? n->prop_cap * 2 : 4;
        n->props = (GraceUiProp *)realloc(n->props, (size_t)n->prop_cap * sizeof(GraceUiProp));
    }
    n->props[n->prop_len].key = grace_ui_strdup(key);
    n->props[n->prop_len].val = grace_ui_strdup(v);
    n->prop_len++;
}

void grace_ui_set_prop_i64(GraceUiNode *n, const char *key, int64_t val) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%lld", (long long)val);
    grace_ui_set_prop_str(n, key, buf);
}

void grace_ui_set_prop_bool(GraceUiNode *n, const char *key, int64_t val) {
    if (val) grace_ui_set_prop_str(n, key, "true");
}

void grace_ui_set_prop_f64(GraceUiNode *n, const char *key, int64_t f64_bits) {
    double d = 0.0;
    memcpy(&d, &f64_bits, sizeof(double));
    char buf[64];
    snprintf(buf, sizeof(buf), "%.6g", d);
    grace_ui_set_prop_str(n, key, buf);
}

void grace_ui_set_prop_fn(GraceUiNode *n, const char *key, int64_t closure_i64, int64_t arity) {
    if (!n || !key || !closure_i64) return;
    GraceClosure *cl = (GraceClosure *)(uintptr_t)closure_i64;
    for (int64_t i = 0; i < n->fn_prop_len; i++) {
        if (strcmp(n->fn_props[i].key, key) == 0) {
            n->fn_props[i].closure = cl;
            n->fn_props[i].arity = arity;
            return;
        }
    }
    if (n->fn_prop_len >= n->fn_prop_cap) {
        n->fn_prop_cap = n->fn_prop_cap ? n->fn_prop_cap * 2 : 4;
        n->fn_props = (GraceUiFnProp *)realloc(
            n->fn_props, (size_t)n->fn_prop_cap * sizeof(GraceUiFnProp)
        );
    }
    n->fn_props[n->fn_prop_len].key = grace_ui_strdup(key);
    n->fn_props[n->fn_prop_len].closure = cl;
    n->fn_props[n->fn_prop_len].arity = arity;
    n->fn_prop_len++;
}

int64_t grace_ui_prop_f64(GraceUiNode *n, const char *key, int64_t def_bits) {
    double d = 0.0;
    memcpy(&d, &def_bits, sizeof(double));
    if (n && key) {
        for (int64_t i = 0; i < n->prop_len; i++) {
            if (strcmp(n->props[i].key, key) == 0 && n->props[i].val) {
                char *end = NULL;
                double parsed = strtod(n->props[i].val, &end);
                if (end != n->props[i].val) d = parsed;
                break;
            }
        }
    }
    int64_t out = 0;
    memcpy(&out, &d, sizeof(double));
    return out;
}

void grace_ui_set_style(GraceUiNode *n, void *style) {
    if (n) n->style = style;
}

void grace_ui_append_child(GraceUiNode *parent, GraceUiNode *child) {
    if (!parent || !child) return;
    if (strcmp(child->tag, "fragment") == 0 && child->id[0] == '\0' && child->cls[0] == '\0') {
        for (int64_t i = 0; i < child->child_len; i++) {
            grace_ui_append_child(parent, child->children[i]);
        }
        return;
    }
    if (parent->child_len >= parent->child_cap) {
        parent->child_cap = parent->child_cap ? parent->child_cap * 2 : 4;
        parent->children = (GraceUiNode **)realloc(
            parent->children, (size_t)parent->child_cap * sizeof(GraceUiNode *)
        );
    }
    parent->children[parent->child_len++] = grace_ui_retain(child);
}

void grace_ui_append_text(GraceUiNode *parent, const char *s) {
    if (!parent || !s || !s[0]) return;
    GraceUiNode *tn = grace_ui_text_node(s);
    grace_ui_append_child(parent, tn);
    grace_ui_free(tn);
}

void grace_ui_append_i64(GraceUiNode *parent, int64_t v) {
    char buf[32];
    snprintf(buf, sizeof(buf), "%lld", (long long)v);
    grace_ui_append_text(parent, buf);
}

void grace_ui_append_bool(GraceUiNode *parent, int64_t v) {
    grace_ui_append_text(parent, v ? "true" : "false");
}

char *grace_ui_tag(GraceUiNode *n) { return grace_ui_strdup(n ? n->tag : ""); }
char *grace_ui_id(GraceUiNode *n) { return grace_ui_strdup(n ? n->id : ""); }
char *grace_ui_class(GraceUiNode *n) { return grace_ui_strdup(n ? n->cls : ""); }

static void grace_ui_collect_text(GraceUiNode *n, GraceStrBuilder *sb) {
    if (!n) return;
    if (n->text && n->text[0]) grace_sb_push_str(sb, n->text);
    for (int64_t i = 0; i < n->child_len; i++) {
        grace_ui_collect_text(n->children[i], sb);
    }
}

char *grace_ui_text(GraceUiNode *n) {
    GraceStrBuilder *sb = grace_sb_with_capacity(64);
    grace_ui_collect_text(n, sb);
    return grace_html_into_str(sb);
}

char *grace_ui_prop(GraceUiNode *n, const char *key) {
    if (!n || !key) return grace_ui_strdup("");
    if (strcmp(key, "id") == 0) return grace_ui_strdup(n->id);
    if (strcmp(key, "class") == 0) return grace_ui_strdup(n->cls);
    for (int64_t i = 0; i < n->prop_len; i++) {
        if (strcmp(n->props[i].key, key) == 0) return grace_ui_strdup(n->props[i].val);
    }
    return grace_ui_strdup("");
}

int64_t grace_ui_has_prop(GraceUiNode *n, const char *key) {
    if (!n || !key) return 0;
    if (strcmp(key, "id") == 0) return n->id[0] != '\0';
    if (strcmp(key, "class") == 0) return n->cls[0] != '\0';
    for (int64_t i = 0; i < n->prop_len; i++) {
        if (strcmp(n->props[i].key, key) == 0) return 1;
    }
    return 0;
}

int64_t grace_ui_child_count(GraceUiNode *n) { return n ? n->child_len : 0; }

GraceUiNode *grace_ui_child(GraceUiNode *n, int64_t idx) {
    if (!n || idx < 0 || idx >= n->child_len) return grace_ui_fragment();
    return grace_ui_retain(n->children[idx]);
}

static GraceUiNode *grace_ui_find_id_rec(GraceUiNode *n, const char *id) {
    if (!n || !id) return NULL;
    if (n->id && strcmp(n->id, id) == 0) return n;
    for (int64_t i = 0; i < n->child_len; i++) {
        GraceUiNode *found = grace_ui_find_id_rec(n->children[i], id);
        if (found) return found;
    }
    return NULL;
}

GraceUiNode *grace_ui_find_id(GraceUiNode *n, const char *id) {
    GraceUiNode *found = grace_ui_find_id_rec(n, id);
    return found ? grace_ui_retain(found) : grace_ui_fragment();
}

static void grace_ui_push_json_str(GraceStrBuilder *sb, const char *s) {
    grace_sb_push_byte(sb, '"');
    if (s) {
        for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
            if (*p == '"') grace_sb_push_mem(sb, "\\\"", 2);
            else if (*p == '\\') grace_sb_push_mem(sb, "\\\\", 2);
            else if (*p == '\n') grace_sb_push_mem(sb, "\\n", 2);
            else if (*p == '\r') grace_sb_push_mem(sb, "\\r", 2);
            else if (*p == '\t') grace_sb_push_mem(sb, "\\t", 2);
            else grace_sb_push_byte(sb, (char)*p);
        }
    }
    grace_sb_push_byte(sb, '"');
}

static void grace_ui_write_json(GraceUiNode *n, GraceStrBuilder *sb) {
    if (!n) { grace_sb_push_mem(sb, "null", 4); return; }
    if (strcmp(n->tag, "#text") == 0) {
        grace_sb_push_mem(sb, "{\"text\":", 8);
        grace_ui_push_json_str(sb, n->text);
        grace_sb_push_byte(sb, '}');
        return;
    }
    grace_sb_push_mem(sb, "{\"tag\":", 7);
    grace_ui_push_json_str(sb, n->tag);
    if (n->id[0]) {
        grace_sb_push_mem(sb, ",\"id\":", 6);
        grace_ui_push_json_str(sb, n->id);
    }
    if (n->cls[0]) {
        grace_sb_push_mem(sb, ",\"class\":", 9);
        grace_ui_push_json_str(sb, n->cls);
    }
    if (n->prop_len > 0) {
        grace_sb_push_mem(sb, ",\"props\":{", 10);
        for (int64_t i = 0; i < n->prop_len; i++) {
            if (i > 0) grace_sb_push_byte(sb, ',');
            grace_ui_push_json_str(sb, n->props[i].key);
            grace_sb_push_byte(sb, ':');
            grace_ui_push_json_str(sb, n->props[i].val);
        }
        grace_sb_push_byte(sb, '}');
    }
    if (n->child_len > 0) {
        grace_sb_push_mem(sb, ",\"children\":[", 13);
        for (int64_t i = 0; i < n->child_len; i++) {
            if (i > 0) grace_sb_push_byte(sb, ',');
            grace_ui_write_json(n->children[i], sb);
        }
        grace_sb_push_byte(sb, ']');
    }
    grace_sb_push_byte(sb, '}');
}

char *grace_ui_to_json(GraceUiNode *n) {
    GraceStrBuilder *sb = grace_sb_with_capacity(256);
    grace_ui_write_json(n, sb);
    return grace_html_into_str(sb);
}

static void grace_ui_write_html(GraceUiNode *n, GraceStrBuilder *sb) {
    if (!n) return;
    if (strcmp(n->tag, "#text") == 0) {
        grace_sb_push_escaped_html(sb, n->text, strlen(n->text));
        return;
    }
    int is_frag = (strcmp(n->tag, "fragment") == 0);
    if (!is_frag) {
        grace_sb_push_byte(sb, '<');
        grace_sb_push_str(sb, n->tag);
        if (n->id[0]) {
            grace_sb_push_mem(sb, " id=\"", 5);
            grace_sb_push_escaped_html(sb, n->id, strlen(n->id));
            grace_sb_push_byte(sb, '"');
        }
        if (n->cls[0]) {
            grace_sb_push_mem(sb, " class=\"", 8);
            grace_sb_push_escaped_html(sb, n->cls, strlen(n->cls));
            grace_sb_push_byte(sb, '"');
        }
        for (int64_t i = 0; i < n->prop_len; i++) {
            grace_sb_push_byte(sb, ' ');
            grace_sb_push_str(sb, n->props[i].key);
            grace_sb_push_mem(sb, "=\"", 2);
            grace_sb_push_escaped_html(sb, n->props[i].val, strlen(n->props[i].val));
            grace_sb_push_byte(sb, '"');
        }
        grace_sb_push_byte(sb, '>');
    }
    for (int64_t i = 0; i < n->child_len; i++) {
        grace_ui_write_html(n->children[i], sb);
    }
    if (!is_frag) {
        grace_sb_push_mem(sb, "</", 2);
        grace_sb_push_str(sb, n->tag);
        grace_sb_push_byte(sb, '>');
    }
}

char *grace_ui_to_html(GraceUiNode *n) {
    GraceStrBuilder *sb = grace_sb_with_capacity(256);
    grace_ui_write_html(n, sb);
    return grace_html_into_str(sb);
}

int64_t grace_ui_diff_count(GraceUiNode *a, GraceUiNode *b) {
    if (a == b) return 0;
    if (!a || !b) return 1;
    int64_t diffs = 0;
    if (strcmp(a->tag, b->tag) != 0) diffs++;
    if (strcmp(a->id, b->id) != 0) diffs++;
    if (strcmp(a->cls, b->cls) != 0) diffs++;
    if (strcmp(a->text, b->text) != 0) diffs++;
    if (a->prop_len != b->prop_len) {
        diffs += (a->prop_len > b->prop_len) ? (a->prop_len - b->prop_len) : (b->prop_len - a->prop_len);
    }
    int64_t mp = (a->prop_len < b->prop_len) ? a->prop_len : b->prop_len;
    for (int64_t i = 0; i < mp; i++) {
        if (strcmp(a->props[i].key, b->props[i].key) != 0 || strcmp(a->props[i].val, b->props[i].val) != 0) {
            diffs++;
        }
    }
    int64_t mc = (a->child_len < b->child_len) ? a->child_len : b->child_len;
    for (int64_t i = 0; i < mc; i++) {
        diffs += grace_ui_diff_count(a->children[i], b->children[i]);
    }
    if (a->child_len != b->child_len) {
        diffs += (a->child_len > b->child_len) ? (a->child_len - b->child_len) : (b->child_len - a->child_len);
    }
    return diffs;
}

void grace_html_open(GraceHtml *h, const char *tag, const char *cls) {
    if (!h || !tag) return;
    grace_sb_push_byte(h, '<');
    grace_sb_push_str(h, tag);
    if (cls && cls[0]) {
        grace_sb_push_mem(h, " class=\"", 8);
        grace_sb_push_escaped_html(h, cls, strlen(cls));
        grace_sb_push_byte(h, '"');
    }
    grace_sb_push_byte(h, '>');
}

void grace_html_open_id(GraceHtml *h, const char *tag, const char *id, const char *cls) {
    if (!h || !tag) return;
    grace_sb_push_byte(h, '<');
    grace_sb_push_str(h, tag);
    if (id && id[0]) {
        grace_sb_push_mem(h, " id=\"", 5);
        grace_sb_push_escaped_html(h, id, strlen(id));
        grace_sb_push_byte(h, '"');
    }
    if (cls && cls[0]) {
        grace_sb_push_mem(h, " class=\"", 8);
        grace_sb_push_escaped_html(h, cls, strlen(cls));
        grace_sb_push_byte(h, '"');
    }
    grace_sb_push_byte(h, '>');
}

void grace_html_open_attrs(GraceHtml *h, const char *tag, const char *attrs) {
    if (!h || !tag) return;
    grace_sb_push_byte(h, '<');
    grace_sb_push_str(h, tag);
    if (attrs && attrs[0]) {
        grace_sb_push_byte(h, ' ');
        grace_sb_push_str(h, attrs);
    }
    grace_sb_push_byte(h, '>');
}

void grace_html_close(GraceHtml *h, const char *tag) {
    if (!h || !tag) return;
    grace_sb_push_mem(h, "</", 2);
    grace_sb_push_str(h, tag);
    grace_sb_push_byte(h, '>');
}

void grace_html_elem(GraceHtml *h, const char *tag, const char *cls, const char *text) {
    grace_html_open(h, tag, cls);
    if (text) grace_sb_push_escaped_html(h, text, strlen(text));
    grace_html_close(h, tag);
}

void grace_html_link(GraceHtml *h, const char *cls, const char *href, const char *text) {
    if (!h) return;
    grace_sb_push_mem(h, "<a", 2);
    if (cls && cls[0]) {
        grace_sb_push_mem(h, " class=\"", 8);
        grace_sb_push_escaped_html(h, cls, strlen(cls));
        grace_sb_push_byte(h, '"');
    }
    grace_sb_push_mem(h, " href=\"", 7);
    if (href) grace_sb_push_escaped_html(h, href, strlen(href));
    grace_sb_push_mem(h, "\">", 2);
    if (text) grace_sb_push_escaped_html(h, text, strlen(text));
    grace_sb_push_mem(h, "</a>", 4);
}

/* ---------- Grace Lexical Syntax Highlighter ---------- */

static int grace_is_ident_start(uint8_t c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static int grace_is_ident_cont(uint8_t c) {
    return grace_is_ident_start(c) || (c >= '0' && c <= '9');
}

static int grace_is_keyword(const char *s, size_t n) {
    static const char *const KWS[] = {
        "fn","pub","priv","let","var","mut","take","move","struct","enum","trait","impl",
        "effect","with","throws","throw","return","if","else","match","while","for","in",
        "loop","break","continue","become","assert","check","requires","ensures","true",
        "false","use","const","type","comptime","test","sync","abort","ctl","where","as","self","Self","html","ui","island"
    };
    for (size_t i = 0; i < sizeof(KWS) / sizeof(KWS[0]); i++) {
        if (strlen(KWS[i]) == n && memcmp(s, KWS[i], n) == 0) return 1;
    }
    return 0;
}

static int grace_is_builtin_type(const char *s, size_t n) {
    static const char *const TYS[] = {
        "i8","i16","i32","i64","u8","u16","u32","u64","f32","f64","bool","str","char","never",
        "Vec","Bytes","Arena","HashMap","SecureMap","HashSet","StrMap","BitSet","Deque",
        "BinaryHeap","StringBuilder","Html","UiNode","JsonDoc","Rng","AtomicI64","Duration","Option","Result","HttpServer"
    };
    for (size_t i = 0; i < sizeof(TYS) / sizeof(TYS[0]); i++) {
        if (strlen(TYS[i]) == n && memcmp(s, TYS[i], n) == 0) return 1;
    }
    return 0;
}

static void grace_highlight_into(GraceStrBuilder *sb, const char *code, size_t len) {
    size_t i = 0;
    while (i < len) {
        char c = code[i];
        /* Line comment */
        if (c == '/' && i + 1 < len && code[i + 1] == '/') {
            size_t st = i;
            while (i < len && code[i] != '\n') i++;
            grace_sb_push_mem(sb, "<span class=\"tok-cm\">", 21);
            grace_sb_push_escaped_html(sb, code + st, i - st);
            grace_sb_push_mem(sb, "</span>", 7);
            continue;
        }
        /* Nestable block comment */
        if (c == '/' && i + 1 < len && code[i + 1] == '*') {
            size_t st = i;
            int depth = 1;
            i += 2;
            while (i < len && depth > 0) {
                if (code[i] == '/' && i + 1 < len && code[i + 1] == '*') { depth++; i += 2; }
                else if (code[i] == '*' && i + 1 < len && code[i + 1] == '/') { depth--; i += 2; }
                else i++;
            }
            grace_sb_push_mem(sb, "<span class=\"tok-cm\">", 21);
            grace_sb_push_escaped_html(sb, code + st, i - st);
            grace_sb_push_mem(sb, "</span>", 7);
            continue;
        }
        /* String literal */
        if (c == '"') {
            size_t st = i++;
            while (i < len && code[i] != '"') {
                if (code[i] == '\\' && i + 1 < len) i += 2;
                else i++;
            }
            if (i < len) i++;
            grace_sb_push_mem(sb, "<span class=\"tok-str\">", 22);
            grace_sb_push_escaped_html(sb, code + st, i - st);
            grace_sb_push_mem(sb, "</span>", 7);
            continue;
        }
        /* Attribute `@...` */
        if (c == '@' && i + 1 < len && grace_is_ident_start((uint8_t)code[i + 1])) {
            size_t st = i++;
            while (i < len && grace_is_ident_cont((uint8_t)code[i])) i++;
            grace_sb_push_mem(sb, "<span class=\"tok-at\">", 21);
            grace_sb_push_escaped_html(sb, code + st, i - st);
            grace_sb_push_mem(sb, "</span>", 7);
            continue;
        }
        /* Number */
        if (c >= '0' && c <= '9') {
            size_t st = i++;
            while (i < len && (grace_is_ident_cont((uint8_t)code[i]) || (code[i] == '.' && i + 1 < len && code[i + 1] >= '0' && code[i + 1] <= '9'))) {
                i++;
            }
            grace_sb_push_mem(sb, "<span class=\"tok-num\">", 22);
            grace_sb_push_escaped_html(sb, code + st, i - st);
            grace_sb_push_mem(sb, "</span>", 7);
            continue;
        }
        /* Identifier / keyword / type / function call */
        if (grace_is_ident_start((uint8_t)c)) {
            size_t st = i++;
            while (i < len && grace_is_ident_cont((uint8_t)code[i])) i++;
            size_t n = i - st;
            const char *cls = NULL;
            if (grace_is_keyword(code + st, n)) cls = "tok-kw";
            else if (grace_is_builtin_type(code + st, n) || (code[st] >= 'A' && code[st] <= 'Z')) cls = "tok-ty";
            else if (i < len && code[i] == '(') cls = "tok-fn";
            if (cls) {
                grace_sb_push_mem(sb, "<span class=\"", 13);
                grace_sb_push_str(sb, cls);
                grace_sb_push_mem(sb, "\">", 2);
                grace_sb_push_escaped_html(sb, code + st, n);
                grace_sb_push_mem(sb, "</span>", 7);
            } else {
                grace_sb_push_escaped_html(sb, code + st, n);
            }
            continue;
        }
        /* Single character */
        grace_sb_push_escaped_html(sb, code + i, 1);
        i++;
    }
}

void grace_html_code_grace(GraceHtml *h, const char *code) {
    if (!h) return;
    grace_sb_push_mem(h, "<pre class=\"gr-code\"><code>", 27);
    if (code) grace_highlight_into(h, code, strlen(code));
    grace_sb_push_mem(h, "</code></pre>", 13);
}

void grace_html_island(GraceHtml *h, const char *name, const char *wasm_url, const char *trigger, const char *props, const char *ssr_html) {
    if (!h) return;
    grace_sb_push_mem(h, "<grace-island data-island=\"", 27);
    if (name) grace_sb_push_escaped_html(h, name, strlen(name));
    grace_sb_push_mem(h, "\" data-wasm=\"", 13);
    if (wasm_url) grace_sb_push_escaped_html(h, wasm_url, strlen(wasm_url));
    grace_sb_push_mem(h, "\" data-trigger=\"", 16);
    if (trigger && trigger[0]) grace_sb_push_escaped_html(h, trigger, strlen(trigger));
    else grace_sb_push_mem(h, "visible", 7);
    if (props && props[0]) {
        grace_sb_push_mem(h, "\" data-props=\"", 14);
        grace_sb_push_escaped_html(h, props, strlen(props));
    }
    grace_sb_push_mem(h, "\">", 2);
    if (ssr_html) grace_sb_push_str(h, ssr_html);
    grace_sb_push_mem(h, "</grace-island>", 15);
}

/* ---------- Standalone `std.web` Helpers ---------- */

char *grace_web_escape_html(const char *s) {
    GraceStrBuilder *sb = grace_sb_with_capacity(s ? (int64_t)strlen(s) + 16 : 16);
    if (s) grace_sb_push_escaped_html(sb, s, strlen(s));
    char *out = grace_sb_finish(sb);
    grace_sb_free(sb);
    return out;
}

char *grace_web_escape_attr(const char *s) { return grace_web_escape_html(s); }

char *grace_web_slugify(const char *s) {
    if (!s) { char *z = (char *)malloc(1); z[0] = '\0'; return z; }
    size_t len = strlen(s);
    char *out = (char *)malloc(len + 1);
    size_t o = 0;
    int prev_dash = 1;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = (uint8_t)s[i];
        if (c >= 'A' && c <= 'Z') { out[o++] = (char)(c + 32); prev_dash = 0; }
        else if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) { out[o++] = (char)c; prev_dash = 0; }
        else if (!prev_dash) { out[o++] = '-'; prev_dash = 1; }
    }
    while (o > 0 && out[o - 1] == '-') o--;
    out[o] = '\0';
    return out;
}

char *grace_web_minify_css(const char *css) {
    if (!css) { char *z = (char *)malloc(1); z[0] = '\0'; return z; }
    size_t len = strlen(css);
    char *out = (char *)malloc(len + 1);
    size_t i = 0, o = 0;
    char quote = 0;
    int pending_sp = 0;
    while (i < len) {
        char c = css[i];
        if (quote) {
            out[o++] = c;
            if (c == '\\' && i + 1 < len) { out[o++] = css[++i]; }
            else if (c == quote) quote = 0;
            i++;
            continue;
        }
        if (c == '/' && i + 1 < len && css[i + 1] == '*') {
            i += 2;
            while (i + 1 < len && !(css[i] == '*' && css[i + 1] == '/')) i++;
            if (i + 1 < len) i += 2;
            continue;
        }
        if (c == '"' || c == '\'') {
            if (pending_sp && o > 0 && out[o - 1] != '{' && out[o - 1] != ':' && out[o - 1] != ';' && out[o - 1] != ',' && out[o - 1] != '(') {
                out[o++] = ' ';
            }
            pending_sp = 0;
            quote = c;
            out[o++] = c;
            i++;
            continue;
        }
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
            pending_sp = 1;
            i++;
            continue;
        }
        if (c == '{' || c == '}' || c == ';' || c == ',' || c == '>' || c == '~') {
            pending_sp = 0;
            out[o++] = c;
            i++;
            continue;
        }
        if (pending_sp && o > 0) {
            char prev = out[o - 1];
            if (prev != '{' && prev != '}' && prev != ';' && prev != ',' && prev != ':' && prev != '(' && prev != '>' && prev != '~') {
                out[o++] = ' ';
            }
        }
        pending_sp = 0;
        out[o++] = c;
        i++;
    }
    out[o] = '\0';
    return out;
}

char *grace_web_highlight_grace(const char *code) {
    GraceStrBuilder *sb = grace_sb_with_capacity(code ? (int64_t)strlen(code) * 2 + 64 : 16);
    if (code) grace_highlight_into(sb, code, strlen(code));
    char *out = grace_sb_finish(sb);
    grace_sb_free(sb);
    return out;
}

/* ---------- CommonMark/GFM Markdown -> Semantic HTML ---------- */

static void md_render_inline(GraceStrBuilder *sb, const char *s, size_t len) {
    size_t i = 0;
    while (i < len) {
        /* Inline code `...` */
        if (s[i] == '`') {
            size_t j = i + 1;
            while (j < len && s[j] != '`') j++;
            if (j < len) {
                grace_sb_push_mem(sb, "<code>", 6);
                grace_sb_push_escaped_html(sb, s + i + 1, j - (i + 1));
                grace_sb_push_mem(sb, "</code>", 7);
                i = j + 1;
                continue;
            }
        }
        /* Bold **...** */
        if (i + 3 < len && s[i] == '*' && s[i + 1] == '*') {
            size_t j = i + 2;
            while (j + 1 < len && !(s[j] == '*' && s[j + 1] == '*')) j++;
            if (j + 1 < len) {
                grace_sb_push_mem(sb, "<strong>", 8);
                md_render_inline(sb, s + i + 2, j - (i + 2));
                grace_sb_push_mem(sb, "</strong>", 9);
                i = j + 2;
                continue;
            }
        }
        /* Italic *...* */
        if (s[i] == '*' && i + 2 < len && s[i + 1] != ' ' && s[i + 1] != '*') {
            size_t j = i + 1;
            while (j < len && s[j] != '*') j++;
            if (j < len) {
                grace_sb_push_mem(sb, "<em>", 4);
                md_render_inline(sb, s + i + 1, j - (i + 1));
                grace_sb_push_mem(sb, "</em>", 5);
                i = j + 1;
                continue;
            }
        }
        /* Link [text](url) */
        if (s[i] == '[') {
            size_t close_b = i + 1;
            while (close_b < len && s[close_b] != ']') close_b++;
            if (close_b + 2 < len && s[close_b + 1] == '(') {
                size_t close_p = close_b + 2;
                while (close_p < len && s[close_p] != ')') close_p++;
                if (close_p < len) {
                    grace_sb_push_mem(sb, "<a href=\"", 9);
                    grace_sb_push_escaped_html(sb, s + close_b + 2, close_p - (close_b + 2));
                    grace_sb_push_mem(sb, "\">", 2);
                    md_render_inline(sb, s + i + 1, close_b - (i + 1));
                    grace_sb_push_mem(sb, "</a>", 4);
                    i = close_p + 1;
                    continue;
                }
            }
        }
        grace_sb_push_escaped_html(sb, s + i, 1);
        i++;
    }
}

static int md_is_table_sep(const char *line, size_t len) {
    if (len < 3 || line[0] != '|') return 0;
    int dashes = 0;
    for (size_t i = 0; i < len; i++) {
        char c = line[i];
        if (c == '-') dashes++;
        else if (c != '|' && c != ':' && c != ' ' && c != '\t') return 0;
    }
    return dashes >= 2;
}

static void md_emit_table_row(GraceStrBuilder *sb, const char *line, size_t len, const char *cell_tag) {
    grace_sb_push_mem(sb, "<tr>", 4);
    size_t i = 0;
    if (i < len && line[i] == '|') i++;
    size_t end = len;
    while (end > i && (line[end - 1] == ' ' || line[end - 1] == '\t')) end--;
    if (end > i && line[end - 1] == '|') end--;
    while (i <= end) {
        size_t j = i;
        while (j < end && line[j] != '|') j++;
        size_t a = i, b = j;
        while (a < b && (line[a] == ' ' || line[a] == '\t')) a++;
        while (b > a && (line[b - 1] == ' ' || line[b - 1] == '\t')) b--;
        grace_sb_push_byte(sb, '<');
        grace_sb_push_str(sb, cell_tag);
        grace_sb_push_byte(sb, '>');
        md_render_inline(sb, line + a, b - a);
        grace_sb_push_mem(sb, "</", 2);
        grace_sb_push_str(sb, cell_tag);
        grace_sb_push_byte(sb, '>');
        if (j >= end) break;
        i = j + 1;
    }
    grace_sb_push_mem(sb, "</tr>\n", 6);
}

char *grace_web_markdown_to_html(const char *md) {
    if (!md) { char *z = (char *)malloc(1); z[0] = '\0'; return z; }
    size_t len = strlen(md);
    GraceStrBuilder *sb = grace_sb_with_capacity((int64_t)len * 2 + 256);
    size_t pos = 0;
    int in_ul = 0, in_ol = 0, in_bq = 0;

    while (pos < len) {
        size_t lstart = pos;
        while (pos < len && md[pos] != '\n') pos++;
        size_t lend = pos;
        if (lend > lstart && md[lend - 1] == '\r') lend--;
        if (pos < len && md[pos] == '\n') pos++;
        const char *line = md + lstart;
        size_t llen = lend - lstart;

        /* Skip leading whitespace for blank check */
        size_t lead = 0;
        while (lead < llen && (line[lead] == ' ' || line[lead] == '\t')) lead++;
        if (lead == llen) {
            if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
            if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
            if (in_bq) { grace_sb_push_mem(sb, "</blockquote>\n", 14); in_bq = 0; }
            continue;
        }

        /* Fenced code block ```lang */
        if (llen - lead >= 3 && memcmp(line + lead, "```", 3) == 0) {
            if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
            if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
            if (in_bq) { grace_sb_push_mem(sb, "</blockquote>\n", 14); in_bq = 0; }
            const char *lang = line + lead + 3;
            size_t lang_len = llen - lead - 3;
            while (lang_len > 0 && (lang[lang_len - 1] == ' ' || lang[lang_len - 1] == '\t')) lang_len--;
            int is_grace = (lang_len == 5 && memcmp(lang, "grace", 5) == 0);
            size_t cstart = pos;
            size_t cend = pos;
            while (pos < len) {
                size_t nl = pos;
                while (pos < len && md[pos] != '\n') pos++;
                size_t ne = pos;
                if (ne > nl && md[ne - 1] == '\r') ne--;
                if (pos < len && md[pos] == '\n') pos++;
                size_t cl = 0;
                while (cl < ne - nl && (md[nl + cl] == ' ' || md[nl + cl] == '\t')) cl++;
                if (ne - nl - cl >= 3 && memcmp(md + nl + cl, "```", 3) == 0) {
                    cend = nl;
                    break;
                }
                cend = pos;
            }
            if (cend > cstart && md[cend - 1] == '\n') cend--;
            grace_sb_push_mem(sb, "<pre class=\"gr-code\"><code>", 27);
            if (is_grace) grace_highlight_into(sb, md + cstart, cend - cstart);
            else grace_sb_push_escaped_html(sb, md + cstart, cend - cstart);
            grace_sb_push_mem(sb, "</code></pre>\n", 14);
            continue;
        }

        /* Headings #..#### */
        if (line[lead] == '#') {
            if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
            if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
            if (in_bq) { grace_sb_push_mem(sb, "</blockquote>\n", 14); in_bq = 0; }
            size_t h = 0;
            while (lead + h < llen && line[lead + h] == '#' && h < 4) h++;
            if (lead + h < llen && line[lead + h] == ' ') {
                const char *htxt = line + lead + h + 1;
                size_t hlen = llen - (lead + h + 1);
                char *hdup = (char *)malloc(hlen + 1);
                memcpy(hdup, htxt, hlen); hdup[hlen] = '\0';
                char *slug = grace_web_slugify(hdup);
                free(hdup);
                char tag[4] = {'h', (char)('0' + h), '\0', '\0'};
                grace_sb_push_byte(sb, '<');
                grace_sb_push_str(sb, tag);
                grace_sb_push_mem(sb, " id=\"", 5);
                grace_sb_push_str(sb, slug);
                grace_sb_push_mem(sb, "\">", 2);
                free(slug);
                md_render_inline(sb, htxt, hlen);
                grace_sb_push_mem(sb, "</", 2);
                grace_sb_push_str(sb, tag);
                grace_sb_push_mem(sb, ">\n", 2);
                continue;
            }
        }

        /* Horizontal rule --- */
        if (llen - lead >= 3 && memcmp(line + lead, "---", 3) == 0) {
            if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
            if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
            if (in_bq) { grace_sb_push_mem(sb, "</blockquote>\n", 14); in_bq = 0; }
            grace_sb_push_mem(sb, "<hr>\n", 5);
            continue;
        }

        /* Blockquote > ... */
        if (line[lead] == '>' && (lead + 1 == llen || line[lead + 1] == ' ')) {
            if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
            if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
            if (!in_bq) { grace_sb_push_mem(sb, "<blockquote><p>", 15); in_bq = 1; }
            else grace_sb_push_byte(sb, ' ');
            size_t off = lead + 1 + (lead + 1 < llen && line[lead + 1] == ' ' ? 1 : 0);
            md_render_inline(sb, line + off, llen - off);
            continue;
        } else if (in_bq) {
            grace_sb_push_mem(sb, "</p></blockquote>\n", 18);
            in_bq = 0;
        }

        /* GFM Pipe Table */
        if (line[lead] == '|') {
            /* Peek next line for |---| separator */
            size_t p2 = pos;
            while (p2 < len && md[p2] != '\n') p2++;
            size_t p2e = (p2 > pos && md[p2 - 1] == '\r') ? p2 - 1 : p2;
            if (pos < len && md_is_table_sep(md + pos, p2e - pos)) {
                if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
                if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
                grace_sb_push_mem(sb, "<div class=\"gr-table-wrap\"><table><thead>\n", 42);
                md_emit_table_row(sb, line + lead, llen - lead, "th");
                grace_sb_push_mem(sb, "</thead><tbody>\n", 16);
                pos = (p2 < len && md[p2] == '\n') ? p2 + 1 : p2;
                while (pos < len) {
                    size_t rs = pos;
                    while (pos < len && md[pos] != '\n') pos++;
                    size_t re = (pos > rs && md[pos - 1] == '\r') ? pos - 1 : pos;
                    if (re <= rs || md[rs] != '|') { pos = rs; break; }
                    if (pos < len && md[pos] == '\n') pos++;
                    md_emit_table_row(sb, md + rs, re - rs, "td");
                }
                grace_sb_push_mem(sb, "</tbody></table></div>\n", 23);
                continue;
            }
        }

        /* Unordered list - / * */
        if ((line[lead] == '-' || line[lead] == '*') && lead + 1 < llen && line[lead + 1] == ' ') {
            if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
            if (!in_ul) { grace_sb_push_mem(sb, "<ul>\n", 5); in_ul = 1; }
            grace_sb_push_mem(sb, "<li>", 4);
            md_render_inline(sb, line + lead + 2, llen - (lead + 2));
            grace_sb_push_mem(sb, "</li>\n", 6);
            continue;
        }

        /* Ordered list 1. ... */
        size_t d = lead;
        while (d < llen && line[d] >= '0' && line[d] <= '9') d++;
        if (d > lead && d + 1 < llen && line[d] == '.' && line[d + 1] == ' ') {
            if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
            if (!in_ol) {
                int64_t start_num = 0;
                for (size_t k = lead; k < d; k++) start_num = start_num * 10 + (line[k] - '0');
                if (start_num > 1) {
                    grace_sb_push_mem(sb, "<ol start=\"", 11);
                    grace_sb_push_i64(sb, start_num);
                    grace_sb_push_mem(sb, "\">\n", 3);
                } else {
                    grace_sb_push_mem(sb, "<ol>\n", 5);
                }
                in_ol = 1;
            }
            grace_sb_push_mem(sb, "<li>", 4);
            md_render_inline(sb, line + d + 2, llen - (d + 2));
            grace_sb_push_mem(sb, "</li>\n", 6);
            continue;
        }

        if (in_ul) { grace_sb_push_mem(sb, "</ul>\n", 6); in_ul = 0; }
        if (in_ol) { grace_sb_push_mem(sb, "</ol>\n", 6); in_ol = 0; }
        grace_sb_push_mem(sb, "<p>", 3);
        md_render_inline(sb, line + lead, llen - lead);
        grace_sb_push_mem(sb, "</p>\n", 5);
    }

    if (in_ul) grace_sb_push_mem(sb, "</ul>\n", 6);
    if (in_ol) grace_sb_push_mem(sb, "</ol>\n", 6);
    if (in_bq) grace_sb_push_mem(sb, "</p></blockquote>\n", 18);
    char *out = grace_sb_finish(sb);
    grace_sb_free(sb);
    return out;
}

/* ---------- Full HTML5 Document & <grace-island> 2.8 KiB Runtime ---------- */

char *grace_web_document(const char *title, const char *desc, const char *css, const char *body, const char *scripts) {
    GraceStrBuilder *sb = grace_sb_with_capacity(
        (css ? (int64_t)strlen(css) : 0) + (body ? (int64_t)strlen(body) : 0) + 1024);
    grace_sb_push_str(sb, "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n"
                          "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n"
                          "<meta name=\"theme-color\" content=\"#f6f3ec\">\n<title>");
    if (title) grace_sb_push_escaped_html(sb, title, strlen(title));
    grace_sb_push_str(sb, "</title>\n");
    if (desc && desc[0]) {
        grace_sb_push_str(sb, "<meta name=\"description\" content=\"");
        grace_sb_push_escaped_html(sb, desc, strlen(desc));
        grace_sb_push_str(sb, "\">\n<meta property=\"og:title\" content=\"");
        if (title) grace_sb_push_escaped_html(sb, title, strlen(title));
        grace_sb_push_str(sb, "\">\n<meta property=\"og:description\" content=\"");
        grace_sb_push_escaped_html(sb, desc, strlen(desc));
        grace_sb_push_str(sb, "\">\n<meta property=\"og:type\" content=\"website\">\n"
                              "<meta name=\"twitter:card\" content=\"summary_large_image\">\n");
    }
    if (css && css[0]) {
        char *min = grace_web_minify_css(css);
        grace_sb_push_str(sb, "<style>");
        grace_sb_push_str(sb, min);
        grace_sb_push_str(sb, "</style>\n");
        free(min);
    }
    grace_sb_push_str(sb, "</head>\n<body>\n");
    if (body) grace_sb_push_str(sb, body);
    if (scripts && scripts[0]) {
        grace_sb_push_byte(sb, '\n');
        grace_sb_push_str(sb, scripts);
    }
    grace_sb_push_str(sb, "\n</body>\n</html>\n");
    char *out = grace_sb_finish(sb);
    grace_sb_free(sb);
    return out;
}

char *grace_web_island_tag(const char *name, const char *wasm_url, const char *trigger, const char *props, const char *ssr_html) {
    GraceHtml *h = grace_html_with_capacity(ssr_html ? (int64_t)strlen(ssr_html) + 128 : 128);
    grace_html_island(h, name, wasm_url, trigger, props, ssr_html);
    char *out = grace_html_finish(h);
    grace_html_free(h);
    return out;
}

static const char GRACE_ISLANDS_JS[] =
"// Grace Islands Runtime v0.1 (~3 KiB, zero dependencies)\n"
"const td=new TextDecoder(),modCache=new Map();\n"
"async function loadMod(u){if(!modCache.has(u))modCache.set(u,fetch(u).then(r=>r.arrayBuffer()).then(b=>WebAssembly.compile(b)));return modCache.get(u);}\n"
"async function mountIsland(root){\n"
"  if(root.dataset.hydrated)return;\n"
"  const url=root.dataset.wasm;if(!url)return;\n"
"  let mem,ctx=null,cv=root.querySelector('canvas');\n"
"  const s=(p,l)=>td.decode(new Uint8Array(mem.buffer,p,l));\n"
"  const q=(p,l)=>{const sel=s(p,l);return sel?root.querySelector(sel):root;};\n"
"  const ensureCtx=(w,h)=>{\n"
"    if(!cv)cv=root.querySelector('canvas');if(!cv)return null;\n"
"    const dpr=Math.min(window.devicePixelRatio||1,2);\n"
"    const tw=Math.round(Number(w)*dpr),th=Math.round(Number(h)*dpr);\n"
"    if(cv.width!==tw||cv.height!==th){cv.width=tw;cv.height=th;}\n"
"    if(!ctx)ctx=cv.getContext('2d');\n"
"    ctx.setTransform(dpr,0,0,dpr,0,0);\n"
"    return ctx;\n"
"  };\n"
"  const env={\n"
"    dom_set_text:(sp,sl,tp,tl)=>{const e=q(sp,sl);if(e)e.textContent=s(tp,tl);},\n"
"    dom_set_html:(sp,sl,hp,hl)=>{const e=q(sp,sl);if(e)e.innerHTML=s(hp,hl);},\n"
"    dom_set_i64:(sp,sl,v)=>{const e=q(sp,sl);if(e)e.textContent=v.toString();},\n"
"    dom_set_fixed1:(sp,sl,v,up,ul)=>{const e=q(sp,sl);if(e){const n=Number(v);e.textContent=(n/10).toFixed(1)+s(up,ul);}},\n"
"    dom_set_attr:(sp,sl,ap,al,vp,vl)=>{const e=q(sp,sl);if(e)e.setAttribute(s(ap,al),s(vp,vl));},\n"
"    dom_set_style:(sp,sl,pp,pl,vp,vl)=>{const e=q(sp,sl);if(e)e.style.setProperty(s(pp,pl),s(vp,vl));},\n"
"    dom_set_width_pct:(sp,sl,px10)=>{const e=q(sp,sl);if(e)e.style.width=(Number(px10)/10).toFixed(1)+'%';},\n"
"    dom_set_class:(sp,sl,cp,cl,on)=>{const e=q(sp,sl);if(e)e.classList.toggle(s(cp,cl),on!==0n);},\n"
"    canvas_clear:(w,h,cp,cl)=>{const c=ensureCtx(w,h);if(!c)return;c.fillStyle=s(cp,cl);c.fillRect(0,0,Number(w),Number(h));},\n"
"    canvas_rect:(x,y,w,h,cp,cl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.fillRect(Number(x),Number(y),Number(w),Number(h));},\n"
"    canvas_round_rect:(x,y,w,h,r,cp,cl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.beginPath();ctx.roundRect(Number(x),Number(y),Number(w),Number(h),Number(r));ctx.fill();},\n"
"    canvas_stroke_rect:(x,y,w,h,lw,cp,cl)=>{if(!ctx)return;ctx.strokeStyle=s(cp,cl);ctx.lineWidth=Number(lw);ctx.strokeRect(Number(x)+0.5,Number(y)+0.5,Number(w)-1,Number(h)-1);},\n"
"    canvas_circle:(x,y,r,cp,cl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.beginPath();ctx.arc(Number(x),Number(y),Number(r),0,Math.PI*2);ctx.fill();},\n"
"    canvas_glow:(x,y,r,ap,cp,cl)=>{if(!ctx)return;const nx=Number(x),ny=Number(y),nr=Math.max(1,Number(r));const g=ctx.createRadialGradient(nx,ny,0,nx,ny,nr);ctx.save();ctx.globalAlpha=Math.max(0,Math.min(1,Number(ap)/100));g.addColorStop(0,s(cp,cl));g.addColorStop(0.45,s(cp,cl)+'55');g.addColorStop(1,'rgba(0,0,0,0)');ctx.fillStyle=g;ctx.fillRect(nx-nr,ny-nr,nr*2,nr*2);ctx.restore();},\n"
"    canvas_alpha_rect:(x,y,w,h,ap,cp,cl)=>{if(!ctx)return;ctx.save();ctx.globalAlpha=Math.max(0,Math.min(1,Number(ap)/100));ctx.fillStyle=s(cp,cl);ctx.fillRect(Number(x),Number(y),Number(w),Number(h));ctx.restore();},\n"
"    canvas_line:(x1,y1,x2,y2,lw,cp,cl)=>{if(!ctx)return;ctx.strokeStyle=s(cp,cl);ctx.lineWidth=Number(lw);ctx.beginPath();ctx.moveTo(Number(x1),Number(y1));ctx.lineTo(Number(x2),Number(y2));ctx.stroke();},\n"
"    canvas_text:(x,y,sz,cp,cl,tp,tl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.font='600 '+Number(sz)+'px \"JetBrains Mono\",ui-monospace,monospace';ctx.textAlign='left';ctx.fillText(s(tp,tl),Number(x),Number(y));},\n"
"    canvas_text_right:(x,y,sz,cp,cl,tp,tl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.font='700 '+Number(sz)+'px \"JetBrains Mono\",ui-monospace,monospace';ctx.textAlign='right';ctx.fillText(s(tp,tl),Number(x),Number(y));},\n"
"    canvas_text_i64:(x,y,sz,cp,cl,v)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.font='700 '+Number(sz)+'px \"JetBrains Mono\",ui-monospace,monospace';ctx.textAlign='left';ctx.fillText(v.toString(),Number(x),Number(y));},\n"
"    log_i64:(v)=>console.log('[grace]',v.toString()),\n"
"    now_ms:()=>BigInt(Math.round(performance.now())),\n"
"  };\n"
"  const mod=await loadMod(url);\n"
"  const inst=await WebAssembly.instantiate(mod,{env});\n"
"  const ex=inst.exports;mem=ex.memory;\n"
"  if(typeof ex.mount==='function')ex.mount();\n"
"  if(typeof ex.on_uv==='function'){\n"
"    const syncUv=()=>ex.on_uv(document.documentElement.dataset.uv==='1'?1n:0n);\n"
"    window.addEventListener('grace:uv',syncUv);syncUv();\n"
"  }\n"
"  if(cv&&(typeof ex.on_pointer==='function'||typeof ex.on_down==='function')){\n"
"    const mapPt=ev=>{const r=cv.getBoundingClientRect(),bw=Number(cv.getAttribute('width')||r.width),bh=Number(cv.getAttribute('height')||r.height);return[BigInt(Math.round((ev.clientX-r.left)*bw/Math.max(1,r.width))),BigInt(Math.round((ev.clientY-r.top)*bh/Math.max(1,r.height)))];};\n"
"    if(typeof ex.on_pointer==='function')root.addEventListener('pointermove',ev=>{const[x,y]=mapPt(ev);ex.on_pointer(x,y);});\n"
"    if(typeof ex.on_down==='function')root.addEventListener('pointerdown',ev=>{const[x,y]=mapPt(ev);ex.on_down(x,y);});\n"
"  }\n"
"  root.addEventListener('click',ev=>{\n"
"    const t=ev.target.closest('[data-on-click]');if(!t||!root.contains(t))return;\n"
"    const fn=ex[t.dataset.onClick];if(typeof fn==='function')fn(BigInt(t.dataset.arg||0));\n"
"  });\n"
"  const onVal=ev=>{\n"
"    const t=ev.target.closest('[data-on-input],[data-on-change]');if(!t||!root.contains(t))return;\n"
"    const name=ev.type==='input'?t.dataset.onInput:(t.dataset.onChange||t.dataset.onInput);\n"
"    if(!name)return;const fn=ex[name];if(typeof fn==='function')fn(BigInt(Math.round(Number(t.value||0))));\n"
"  };\n"
"  root.addEventListener('input',onVal);root.addEventListener('change',onVal);\n"
"  if(typeof ex.on_frame==='function'){\n"
"    let vis=true,t0=performance.now();\n"
"    const io=new IntersectionObserver(es=>{vis=es[0].isIntersecting;});io.observe(root);\n"
"    const tick=now=>{if(vis&&!document.hidden)ex.on_frame(BigInt(Math.round(now-t0)));requestAnimationFrame(tick);};\n"
"    requestAnimationFrame(tick);\n"
"  }\n"
"  root.dataset.hydrated='1';\n"
"}\n"
"const io=new IntersectionObserver(es=>{for(const e of es)if(e.isIntersecting){io.unobserve(e.target);mountIsland(e.target);}},{rootMargin:'120px'});\n"
"for(const el of document.querySelectorAll('grace-island')){\n"
"  const tr=el.dataset.trigger||'visible';\n"
"  if(tr==='load')mountIsland(el);\n"
"  else if(tr==='idle')(window.requestIdleCallback||setTimeout)(()=>mountIsland(el));\n"
"  else io.observe(el);\n"
"}\n";

char *grace_web_islands_runtime_js(void) {
    size_t n = sizeof(GRACE_ISLANDS_JS) - 1;
    char *out = (char *)malloc(n + 1);
    memcpy(out, GRACE_ISLANDS_JS, n + 1);
    return out;
}

/* ---------- Native Zero-Dependency POSIX HTTP/1.1 Server & Client (`std.http`) ---------- */

static const char *grace_mime_type(const char *path) {
    const char *dot = strrchr(path, '.');
    if (!dot) return "application/octet-stream";
    if (strcmp(dot, ".html") == 0 || strcmp(dot, ".htm") == 0) return "text/html; charset=utf-8";
    if (strcmp(dot, ".css") == 0) return "text/css; charset=utf-8";
    if (strcmp(dot, ".js") == 0 || strcmp(dot, ".mjs") == 0) return "application/javascript; charset=utf-8";
    if (strcmp(dot, ".wasm") == 0) return "application/wasm";
    if (strcmp(dot, ".svg") == 0) return "image/svg+xml";
    if (strcmp(dot, ".png") == 0) return "image/png";
    if (strcmp(dot, ".jpg") == 0 || strcmp(dot, ".jpeg") == 0) return "image/jpeg";
    if (strcmp(dot, ".webp") == 0) return "image/webp";
    if (strcmp(dot, ".json") == 0) return "application/json; charset=utf-8";
    if (strcmp(dot, ".xml") == 0) return "application/xml; charset=utf-8";
    if (strcmp(dot, ".txt") == 0) return "text/plain; charset=utf-8";
    if (strcmp(dot, ".woff2") == 0) return "font/woff2";
    return "application/octet-stream";
}

static const char *grace_http_status_text(int64_t code) {
    switch (code) {
        case 200: return "OK";
        case 201: return "Created";
        case 202: return "Accepted";
        case 204: return "No Content";
        case 301: return "Moved Permanently";
        case 302: return "Found";
        case 304: return "Not Modified";
        case 307: return "Temporary Redirect";
        case 308: return "Permanent Redirect";
        case 400: return "Bad Request";
        case 401: return "Unauthorized";
        case 403: return "Forbidden";
        case 404: return "Not Found";
        case 405: return "Method Not Allowed";
        case 409: return "Conflict";
        case 413: return "Payload Too Large";
        case 422: return "Unprocessable Entity";
        case 429: return "Too Many Requests";
        case 500: return "Internal Server Error";
        case 502: return "Bad Gateway";
        case 503: return "Service Unavailable";
        default: return (code >= 200 && code < 300) ? "OK" : (code >= 400 && code < 500) ? "Client Error" : "Server Error";
    }
}

static int grace_ascii_ieq(const char *a, const char *b) {
    if (!a || !b) return 0;
    while (*a && *b) {
        unsigned char ca = (unsigned char)*a++;
        unsigned char cb = (unsigned char)*b++;
        if (ca >= 'A' && ca <= 'Z') ca += 32;
        if (cb >= 'A' && cb <= 'Z') cb += 32;
        if (ca != cb) return 0;
    }
    return *a == '\0' && *b == '\0';
}

static char *grace_http_dup_n(const char *s, size_t n) {
    char *out = (char *)malloc(n + 1);
    if (!out) grace_trap("oom", "failed to allocate http string");
    if (n > 0 && s) memcpy(out, s, n);
    out[n] = '\0';
    return out;
}

static char *grace_http_dup(const char *s) {
    return s ? grace_http_dup_n(s, strlen(s)) : grace_http_dup_n("", 0);
}

char *grace_url_encode(const char *s) {
    if (!s) return grace_http_dup_n("", 0);
    static const char HEX[] = "0123456789ABCDEF";
    size_t len = strlen(s);
    GraceStrBuilder *sb = grace_sb_with_capacity((int64_t)(len * 3 + 1));
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)s[i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '-' || c == '_' || c == '.' || c == '~') {
            grace_sb_push_byte(sb, c);
        } else {
            char buf[3] = {'%', HEX[c >> 4], HEX[c & 15]};
            grace_sb_push_mem(sb, buf, 3);
        }
    }
    char *out = grace_sb_finish(sb);
    grace_sb_free(sb);
    return out;
}

static char *grace_url_decode_inner(const char *s, size_t len, int plus_as_space) {
    char *out = (char *)malloc(len + 1);
    if (!out) grace_trap("oom", "failed to allocate url decode");
    size_t o = 0;
    for (size_t i = 0; i < len; i++) {
        if (s[i] == '%' && i + 2 < len) {
            int hi = hex_nibble((uint8_t)s[i + 1]);
            int lo = hex_nibble((uint8_t)s[i + 2]);
            if (hi >= 0 && lo >= 0) {
                out[o++] = (char)((hi << 4) | lo);
                i += 2;
                continue;
            }
        } else if (plus_as_space && s[i] == '+') {
            out[o++] = ' ';
            continue;
        }
        out[o++] = s[i];
    }
    out[o] = '\0';
    return out;
}

char *grace_url_decode(const char *s) {
    if (!s) return grace_http_dup_n("", 0);
    return grace_url_decode_inner(s, strlen(s), 1);
}

typedef struct {
    char *k;
    char *v;
} GraceHttpKV;

static void grace_http_kv_push(GraceHttpKV **arr, size_t *len, size_t *cap, const char *k, const char *v) {
    if (*len >= *cap) {
        size_t nc = (*cap == 0) ? 8 : (*cap * 2);
        *arr = (GraceHttpKV *)realloc(*arr, nc * sizeof(GraceHttpKV));
        *cap = nc;
    }
    (*arr)[*len].k = grace_http_dup(k);
    (*arr)[*len].v = grace_http_dup(v);
    (*len)++;
}

static void grace_http_kv_free(GraceHttpKV *arr, size_t len) {
    for (size_t i = 0; i < len; i++) {
        free(arr[i].k);
        free(arr[i].v);
    }
    free(arr);
}

/* ---------- HTTP Request (`Request`) ---------- */

typedef struct {
    char *method;
    char *path;
    char *raw_query;
    char *body;
    size_t body_len;
    char *remote_addr;
    GraceHttpKV *headers; size_t hlen, hcap;
    GraceHttpKV *params;  size_t plen, pcap;
    GraceHttpKV *queries; size_t qlen, qcap;
} GraceHttpReq;

static void grace_http_req_free(GraceHttpReq *r) {
    if (!r) return;
    free(r->method);
    free(r->path);
    free(r->raw_query);
    free(r->body);
    free(r->remote_addr);
    grace_http_kv_free(r->headers, r->hlen);
    grace_http_kv_free(r->params, r->plen);
    grace_http_kv_free(r->queries, r->qlen);
}

char *grace_http_req_method(GraceHttpReq *r)      { return grace_http_dup(r ? r->method : ""); }
char *grace_http_req_path(GraceHttpReq *r)        { return grace_http_dup(r ? r->path : ""); }
char *grace_http_req_raw_query(GraceHttpReq *r)   { return grace_http_dup(r ? r->raw_query : ""); }
char *grace_http_req_body(GraceHttpReq *r)        { return grace_http_dup_n(r ? r->body : "", r ? r->body_len : 0); }
char *grace_http_req_remote_addr(GraceHttpReq *r) { return grace_http_dup(r ? r->remote_addr : ""); }

char *grace_http_req_param(GraceHttpReq *r, const char *name) {
    if (!r || !name) return grace_http_dup_n("", 0);
    for (size_t i = 0; i < r->plen; i++) {
        if (strcmp(r->params[i].k, name) == 0) return grace_http_dup(r->params[i].v);
    }
    return grace_http_dup_n("", 0);
}

char *grace_http_req_query(GraceHttpReq *r, const char *name) {
    if (!r || !name) return grace_http_dup_n("", 0);
    for (size_t i = 0; i < r->qlen; i++) {
        if (strcmp(r->queries[i].k, name) == 0) return grace_http_dup(r->queries[i].v);
    }
    return grace_http_dup_n("", 0);
}

char *grace_http_req_query_or(GraceHttpReq *r, const char *name, const char *def) {
    if (!r || !name) return grace_http_dup(def);
    for (size_t i = 0; i < r->qlen; i++) {
        if (strcmp(r->queries[i].k, name) == 0) return grace_http_dup(r->queries[i].v);
    }
    return grace_http_dup(def);
}

int64_t grace_http_req_query_i64(GraceHttpReq *r, const char *name, int64_t def) {
    if (!r || !name) return def;
    for (size_t i = 0; i < r->qlen; i++) {
        if (strcmp(r->queries[i].k, name) == 0) {
            const char *v = r->queries[i].v;
            if (!v || !v[0]) return def;
            char *end = NULL;
            long long val = strtoll(v, &end, 10);
            if (end == v) return def;
            return (int64_t)val;
        }
    }
    return def;
}

char *grace_http_req_header(GraceHttpReq *r, const char *name) {
    if (!r || !name) return grace_http_dup_n("", 0);
    for (size_t i = 0; i < r->hlen; i++) {
        if (grace_ascii_ieq(r->headers[i].k, name)) return grace_http_dup(r->headers[i].v);
    }
    return grace_http_dup_n("", 0);
}

char *grace_http_req_cookie(GraceHttpReq *r, const char *name) {
    if (!r || !name || !name[0]) return grace_http_dup_n("", 0);
    size_t nlen = strlen(name);
    for (size_t i = 0; i < r->hlen; i++) {
        if (!grace_ascii_ieq(r->headers[i].k, "cookie")) continue;
        const char *p = r->headers[i].v;
        while (*p) {
            while (*p == ' ' || *p == ';' || *p == '\t') p++;
            if (!*p) break;
            const char *semi = strchr(p, ';');
            const char *end = semi ? semi : (p + strlen(p));
            const char *eq = (const char *)memchr(p, '=', (size_t)(end - p));
            if (eq) {
                size_t klen = (size_t)(eq - p);
                while (klen > 0 && (p[klen - 1] == ' ' || p[klen - 1] == '\t')) klen--;
                if (klen == nlen && memcmp(p, name, nlen) == 0) {
                    const char *vs = eq + 1;
                    while (vs < end && (*vs == ' ' || *vs == '\t')) vs++;
                    const char *ve = end;
                    while (ve > vs && (ve[-1] == ' ' || ve[-1] == '\t')) ve--;
                    return grace_http_dup_n(vs, (size_t)(ve - vs));
                }
            }
            if (!semi) break;
            p = semi + 1;
        }
    }
    return grace_http_dup_n("", 0);
}

GraceJsonDoc *grace_http_req_json(GraceHttpReq *r) {
    return grace_json_parse((r && r->body) ? r->body : "");
}

/* ---------- HTTP Response Builder (`Response`) ---------- */

typedef struct {
    int64_t status;
    char *ctype;
    char *body;
    size_t body_len;
    GraceHttpKV *headers;
    size_t hlen, hcap;
} GraceHttpResp;

GraceHttpResp *grace_http_resp_new(int64_t status, const char *ctype, const char *body) {
    GraceHttpResp *r = (GraceHttpResp *)calloc(1, sizeof(GraceHttpResp));
    if (!r) grace_trap("oom", "failed to allocate HttpResp");
    r->status = status > 0 ? status : 200;
    r->ctype = grace_http_dup(ctype ? ctype : "text/plain; charset=utf-8");
    r->body = grace_http_dup(body ? body : "");
    r->body_len = strlen(r->body);
    return r;
}

GraceHttpResp *grace_http_resp_html(int64_t status, const char *body) {
    return grace_http_resp_new(status, "text/html; charset=utf-8", body);
}

GraceHttpResp *grace_http_resp_json(int64_t status, const char *body) {
    return grace_http_resp_new(status, "application/json; charset=utf-8", body);
}

GraceHttpResp *grace_http_resp_text(int64_t status, const char *body) {
    return grace_http_resp_new(status, "text/plain; charset=utf-8", body);
}

GraceHttpResp *grace_http_resp_empty(int64_t status) {
    return grace_http_resp_new(status > 0 ? status : 204, "", "");
}

GraceHttpResp *grace_http_resp_redirect(const char *location, int64_t status) {
    GraceHttpResp *r = grace_http_resp_new(status > 0 ? status : 302, "text/plain; charset=utf-8", "");
    if (location && location[0]) {
        grace_http_kv_push(&r->headers, &r->hlen, &r->hcap, "Location", location);
    }
    return r;
}

GraceHttpResp *grace_http_resp_set_status(GraceHttpResp *r, int64_t status) {
    if (r && status > 0) r->status = status;
    return r;
}

GraceHttpResp *grace_http_resp_header(GraceHttpResp *r, const char *k, const char *v) {
    if (r && k && k[0]) {
        grace_http_kv_push(&r->headers, &r->hlen, &r->hcap, k, v ? v : "");
    }
    return r;
}

GraceHttpResp *grace_http_resp_cookie(GraceHttpResp *r, const char *k, const char *v) {
    if (r && k && k[0]) {
        GraceStrBuilder *sb = grace_sb_with_capacity(64);
        grace_sb_push_str(sb, k);
        grace_sb_push_byte(sb, '=');
        grace_sb_push_str(sb, v ? v : "");
        grace_sb_push_str(sb, "; Path=/; HttpOnly; SameSite=Lax");
        char *val = grace_sb_finish(sb);
        grace_sb_free(sb);
        grace_http_kv_push(&r->headers, &r->hlen, &r->hcap, "Set-Cookie", val);
        free(val);
    }
    return r;
}

void grace_http_resp_free(GraceHttpResp *r) {
    if (!r) return;
    free(r->ctype);
    free(r->body);
    grace_http_kv_free(r->headers, r->hlen);
    free(r);
}

/* ---------- Socket Send & Dynamic Router ---------- */

static void grace_http_send_all(grace_sock_t fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t off = 0;
    while (off < len) {
#ifdef __wasm__
    (void)fd; (void)p; (void)len;
    off = len;
    (void)off;
#elif defined(_WIN32)
        int chunk = (len - off > 65536u) ? 65536 : (int)(len - off);
        int n = send(fd, (const char *)(p + off), chunk, 0);
        if (n <= 0) break;
        off += (size_t)n;
#else
        ssize_t n = send(fd, p + off, len - off, 0);
        if (n <= 0) {
            if (n < 0 && errno == EINTR) continue;
            break;
        }
        off += (size_t)n;
#endif
    }
}

static void grace_http_send_full(
    grace_sock_t fd, int64_t status, const char *ctype,
    const GraceHttpKV *extra_hdrs, size_t extra_n,
    const char *cors_origin, int keep_alive,
    const void *body, size_t blen, int head_only
) {
    GraceStrBuilder *sb = grace_sb_with_capacity(512);
    char head[128];
    int n = snprintf(head, sizeof(head), "HTTP/1.1 %lld %s\r\n", (long long)status, grace_http_status_text(status));
    if (n > 0) grace_sb_push_mem(sb, head, (size_t)n);
    if (ctype && ctype[0]) {
        grace_sb_push_str(sb, "Content-Type: ");
        grace_sb_push_str(sb, ctype);
        grace_sb_push_mem(sb, "\r\n", 2);
    }
    grace_sb_push_str(sb, "Content-Length: ");
    grace_sb_push_i64(sb, (int64_t)blen);
    grace_sb_push_mem(sb, "\r\n", 2);
    grace_sb_push_str(sb, "X-Powered-By: Grace/0.2.9\r\n");
    if (cors_origin && cors_origin[0]) {
        grace_sb_push_str(sb, "Access-Control-Allow-Origin: ");
        grace_sb_push_str(sb, cors_origin);
        grace_sb_push_str(sb, "\r\nAccess-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE, OPTIONS\r\n"
                              "Access-Control-Allow-Headers: Content-Type, Authorization, X-Requested-With\r\n");
    }
    for (size_t i = 0; i < extra_n; i++) {
        grace_sb_push_str(sb, extra_hdrs[i].k);
        grace_sb_push_mem(sb, ": ", 2);
        grace_sb_push_str(sb, extra_hdrs[i].v);
        grace_sb_push_mem(sb, "\r\n", 2);
    }
    grace_sb_push_str(sb, keep_alive ? "Connection: keep-alive\r\n\r\n" : "Connection: close\r\n\r\n");
    grace_http_send_all(fd, sb->data, (size_t)sb->len);
    grace_sb_free(sb);
    if (!head_only && body && blen > 0) {
        grace_http_send_all(fd, body, blen);
    }
}

typedef int64_t (*GraceHttpClosureFn)(void *, int64_t);

typedef struct {
    char *method; /* "*" matches any */
    char *pattern;
    char *ctype;
    char *body;
    size_t blen;
    GraceClosure *closure; /* NULL for static inline route */
} GraceHttpRoute;

typedef struct {
    GraceHttpRoute *routes;
    size_t rlen;
    size_t rcap;
    char *static_dir;
    char *cors_origin;
    int logger_enabled;
    grace_sock_t listen_fd;
    int64_t bound_port;
    atomic_int stop_flag;
    atomic_int active_conns;
    int bg_running;
#ifdef __wasm__
    int bg_thread;
#elif defined(_WIN32)
    HANDLE bg_thread;
#else
    pthread_t bg_thread;
#endif
} GraceHttpServer;

GraceHttpServer *grace_http_new(void) {
    GraceHttpServer *s = (GraceHttpServer *)calloc(1, sizeof(GraceHttpServer));
    if (!s) grace_trap("oom", "failed to allocate HttpServer");
    s->listen_fd = GRACE_INVALID_SOCK;
    return s;
}

static GraceHttpRoute *grace_http_alloc_route(GraceHttpServer *s) {
    if (s->rlen >= s->rcap) {
        size_t ncap = s->rcap == 0 ? 16 : s->rcap * 2;
        s->routes = (GraceHttpRoute *)realloc(s->routes, ncap * sizeof(GraceHttpRoute));
        s->rcap = ncap;
    }
    GraceHttpRoute *r = &s->routes[s->rlen++];
    memset(r, 0, sizeof(*r));
    return r;
}

void grace_http_route(GraceHttpServer *s, const char *method, const char *pattern, int64_t handler_fn) {
    if (!s || !pattern) return;
    GraceHttpRoute *r = grace_http_alloc_route(s);
    r->method = grace_http_dup((method && method[0]) ? method : "*");
    r->pattern = grace_http_dup(pattern);
    r->closure = (GraceClosure *)(uintptr_t)handler_fn;
}

void grace_http_add_route(GraceHttpServer *s, const char *path, const char *ctype, const char *body) {
    if (!s || !path) return;
    GraceHttpRoute *r = grace_http_alloc_route(s);
    r->method = grace_http_dup("GET");
    r->pattern = grace_http_dup(path);
    r->ctype = grace_http_dup(ctype ? ctype : "text/plain; charset=utf-8");
    r->body = grace_http_dup(body ? body : "");
    r->blen = strlen(r->body);
}

void grace_http_get_html(GraceHttpServer *s, const char *path, const char *body) {
    grace_http_add_route(s, path, "text/html; charset=utf-8", body);
}

void grace_http_get_json(GraceHttpServer *s, const char *path, const char *body) {
    grace_http_add_route(s, path, "application/json; charset=utf-8", body);
}

void grace_http_get_text(GraceHttpServer *s, const char *path, const char *body) {
    grace_http_add_route(s, path, "text/plain; charset=utf-8", body);
}

void grace_http_static_dir(GraceHttpServer *s, const char *dir) {
    if (!s || !dir) return;
    free(s->static_dir);
    s->static_dir = grace_http_dup(dir);
}

void grace_http_cors(GraceHttpServer *s, const char *allow_origin) {
    if (!s) return;
    free(s->cors_origin);
    s->cors_origin = (allow_origin && allow_origin[0]) ? grace_http_dup(allow_origin) : NULL;
}

void grace_http_logger(GraceHttpServer *s, int64_t enabled) {
    if (s) s->logger_enabled = enabled ? 1 : 0;
}

static int grace_http_match_pattern(const char *pat, const char *path, GraceHttpReq *req) {
    if (strcmp(pat, path) == 0) return 1;
    const char *pp = pat;
    const char *rp = path;
    if (*pp == '/') pp++;
    if (*rp == '/') rp++;
    size_t saved_plen = req->plen;
    while (*pp || *rp) {
        const char *ps = strchr(pp, '/');
        size_t plen = ps ? (size_t)(ps - pp) : strlen(pp);
        if (plen > 0 && pp[0] == '*') {
            /* Wildcard consumes remainder of path */
            char *k = grace_http_dup_n(pp + 1, plen - 1);
            char *v = grace_url_decode_inner(rp, strlen(rp), 0);
            grace_http_kv_push(&req->params, &req->plen, &req->pcap, k, v);
            free(k);
            free(v);
            return 1;
        }
        if (!*pp || !*rp) {
            while (req->plen > saved_plen) {
                req->plen--;
                free(req->params[req->plen].k);
                free(req->params[req->plen].v);
            }
            return 0;
        }
        const char *rs = strchr(rp, '/');
        size_t rlen = rs ? (size_t)(rs - rp) : strlen(rp);
        if (plen > 0 && pp[0] == ':') {
            char *k = grace_http_dup_n(pp + 1, plen - 1);
            char *v = grace_url_decode_inner(rp, rlen, 0);
            grace_http_kv_push(&req->params, &req->plen, &req->pcap, k, v);
            free(k);
            free(v);
        } else if (plen != rlen || memcmp(pp, rp, plen) != 0) {
            while (req->plen > saved_plen) {
                req->plen--;
                free(req->params[req->plen].k);
                free(req->params[req->plen].v);
            }
            return 0;
        }
        pp = ps ? (ps + 1) : (pp + plen);
        rp = rs ? (rs + 1) : (rp + rlen);
    }
    return 1;
}

static void grace_http_parse_query(const char *qs, GraceHttpReq *req) {
    if (!qs || !qs[0]) return;
    const char *p = qs;
    while (*p) {
        const char *amp = strchr(p, '&');
        size_t slen = amp ? (size_t)(amp - p) : strlen(p);
        if (slen > 0) {
            const char *eq = (const char *)memchr(p, '=', slen);
            if (eq) {
                char *k = grace_url_decode_inner(p, (size_t)(eq - p), 1);
                char *v = grace_url_decode_inner(eq + 1, slen - (size_t)(eq - p) - 1, 1);
                grace_http_kv_push(&req->queries, &req->qlen, &req->qcap, k, v);
                free(k);
                free(v);
            } else {
                char *k = grace_url_decode_inner(p, slen, 1);
                grace_http_kv_push(&req->queries, &req->qlen, &req->qcap, k, "");
                free(k);
            }
        }
        if (!amp) break;
        p = amp + 1;
    }
}

static void grace_http_serve_file_path(grace_sock_t client, const char *full_path, int64_t status, const char *cors_origin, int keep_alive, int head_only) {
    FILE *f = fopen(full_path, "rb");
    if (!f) return;
    struct stat st;
    if (stat(full_path, &st) != 0 || !S_ISREG(st.st_mode)) { fclose(f); return; }
    size_t sz = (size_t)st.st_size;
    uint8_t *buf = (uint8_t *)malloc(sz ? sz : 1);
    size_t off = sz > 0 ? fread(buf, 1, sz, f) : 0;
    fclose(f);
    grace_http_send_full(client, status, grace_mime_type(full_path), NULL, 0, cors_origin, keep_alive, buf, off, head_only);
    free(buf);
}

#ifdef __wasm__
int64_t grace_http_listen_host(GraceHttpServer *s, const char *host, int64_t port) { (void)s; (void)host; (void)port; return 1; }
int64_t grace_http_listen(GraceHttpServer *s, int64_t port) { (void)s; (void)port; return 1; }
int64_t grace_http_start_bg(GraceHttpServer *s, int64_t port) { (void)s; (void)port; return -1; }
int64_t grace_http_bound_port(GraceHttpServer *s) { return s ? s->bound_port : 0; }
void grace_http_stop(GraceHttpServer *s) { if (s) atomic_store(&s->stop_flag, 1); }
void grace_http_free(GraceHttpServer *s) {
    if (!s) return;
    for (size_t i = 0; i < s->rlen; i++) {
        free(s->routes[i].method); free(s->routes[i].pattern);
        free(s->routes[i].ctype);  free(s->routes[i].body);
    }
    free(s->routes); free(s->static_dir); free(s->cors_origin); free(s);
}
int64_t grace_http_serve_dir(int64_t port, const char *root_dir) { (void)port; (void)root_dir; return 1; }
typedef struct {
    int64_t status;
    char *body;
    size_t body_len;
    GraceHttpKV *headers;
    size_t hlen, hcap;
} GraceHttpClientResp;
GraceHttpClientResp *grace_http_client_request(const char *m, const char *u, const char *b, const char *c, const char *e) {
    (void)m; (void)u; (void)b; (void)c; (void)e;
    GraceHttpClientResp *res = (GraceHttpClientResp *)calloc(1, sizeof(GraceHttpClientResp));
    res->body = grace_http_dup_n("", 0);
    return res;
}
#else
typedef struct {
    GraceHttpServer *srv;
    grace_sock_t client_fd;
    char remote_ip[64];
} GraceHttpConnTask;

static void grace_http_conn_worker_impl(GraceHttpConnTask *task) {
    GraceHttpServer *s = task->srv;
    grace_sock_t client = task->client_fd;
    char remote_ip[64];
    memcpy(remote_ip, task->remote_ip, sizeof(remote_ip));
    free(task);

    grace_sock_set_timeout_sec(client, 5);

    size_t buf_cap = 8192;
    size_t buf_len = 0;
    char *buf = (char *)malloc(buf_cap + 1);
    if (!buf) { grace_sock_close(client); atomic_fetch_sub(&s->active_conns, 1); return; }

    int max_reqs = 64;
    while (max_reqs-- > 0 && !atomic_load(&s->stop_flag)) {
        /* Read until \r\n\r\n */
        char *hdr_end = NULL;
        while (!hdr_end) {
            for (size_t i = 0; i + 3 < buf_len; i++) {
                if (buf[i] == '\r' && buf[i+1] == '\n' && buf[i+2] == '\r' && buf[i+3] == '\n') {
                    hdr_end = buf + i;
                    break;
                }
            }
            if (hdr_end) break;
            if (buf_len >= 65536) {
                grace_http_send_full(client, 431, "text/plain", NULL, 0, s->cors_origin, 0, "Headers Too Large\n", 18, 0);
                goto done;
            }
            if (buf_len + 4096 > buf_cap) {
                buf_cap *= 2;
                buf = (char *)realloc(buf, buf_cap + 1);
            }
#ifdef _WIN32
            int n = recv(client, buf + buf_len, (int)(buf_cap - buf_len), 0);
#else
            ssize_t n = recv(client, buf + buf_len, buf_cap - buf_len, 0);
#endif
            if (n <= 0) goto done;
            buf_len += (size_t)n;
            buf[buf_len] = '\0';
        }

        int64_t t0 = s->logger_enabled ? grace_time_now_ns() : 0;
        size_t hdr_bytes = (size_t)(hdr_end - buf) + 4;

        /* Parse request line */
        char *line_end = strstr(buf, "\r\n");
        if (!line_end || line_end > hdr_end) {
            grace_http_send_full(client, 400, "text/plain", NULL, 0, s->cors_origin, 0, "Bad Request\n", 12, 0);
            goto done;
        }
        char method[16] = {0}, target[2048] = {0}, version[16] = {0};
        *line_end = '\0';
        int parts = sscanf(buf, "%15s %2047s %15s", method, target, version);
        *line_end = '\r';
        if (parts < 2) {
            grace_http_send_full(client, 400, "text/plain", NULL, 0, s->cors_origin, 0, "Bad Request\n", 12, 0);
            goto done;
        }

        GraceHttpReq req;
        memset(&req, 0, sizeof(req));
        req.method = grace_http_dup(method);
        req.remote_addr = grace_http_dup(remote_ip);

        char *qmark = strchr(target, '?');
        if (qmark) {
            *qmark = '\0';
            req.raw_query = grace_http_dup(qmark + 1);
            grace_http_parse_query(req.raw_query, &req);
        } else {
            req.raw_query = grace_http_dup_n("", 0);
        }
        req.path = grace_url_decode_inner(target, strlen(target), 0);

        /* Parse headers */
        size_t content_len = 0;
        int keep_alive = (strcmp(version, "HTTP/1.0") != 0);
        const char *hp = line_end + 2;
        while (hp < hdr_end) {
            const char *nl = strstr(hp, "\r\n");
            if (!nl || nl > hdr_end) break;
            const char *col = (const char *)memchr(hp, ':', (size_t)(nl - hp));
            if (col) {
                char *k = grace_http_dup_n(hp, (size_t)(col - hp));
                const char *vs = col + 1;
                while (vs < nl && (*vs == ' ' || *vs == '\t')) vs++;
                const char *ve = nl;
                while (ve > vs && (ve[-1] == ' ' || ve[-1] == '\t')) ve--;
                char *v = grace_http_dup_n(vs, (size_t)(ve - vs));
                if (grace_ascii_ieq(k, "content-length")) {
                    long long cl = strtoll(v, NULL, 10);
                    if (cl > 0) content_len = (size_t)cl;
                } else if (grace_ascii_ieq(k, "connection")) {
                    if (grace_ascii_ieq(v, "close")) keep_alive = 0;
                    else if (grace_ascii_ieq(v, "keep-alive")) keep_alive = 1;
                }
                grace_http_kv_push(&req.headers, &req.hlen, &req.hcap, k, v);
                free(k);
                free(v);
            }
            hp = nl + 2;
        }

        if (content_len > 16u * 1024u * 1024u) {
            grace_http_send_full(client, 413, "text/plain", NULL, 0, s->cors_origin, 0, "Payload Too Large\n", 18, 0);
            grace_http_req_free(&req);
            goto done;
        }

        /* Read remaining body bytes if needed */
        size_t total_need = hdr_bytes + content_len;
        if (total_need > buf_cap) {
            buf_cap = total_need + 1024;
            buf = (char *)realloc(buf, buf_cap + 1);
        }
        while (buf_len < total_need) {
#ifdef _WIN32
            size_t rem_b = total_need - buf_len;
            int n = recv(client, buf + buf_len, rem_b > 65536u ? 65536 : (int)rem_b, 0);
#else
            ssize_t n = recv(client, buf + buf_len, total_need - buf_len, 0);
#endif
            if (n <= 0) { grace_http_req_free(&req); goto done; }
            buf_len += (size_t)n;
        }
        req.body = grace_http_dup_n(buf + hdr_bytes, content_len);
        req.body_len = content_len;

        /* Shift any pipelined bytes for next keep-alive request */
        size_t rem = buf_len - total_need;
        if (rem > 0) memmove(buf, buf + total_need, rem);
        buf_len = rem;
        buf[buf_len] = '\0';

        int head_only = (strcmp(req.method, "HEAD") == 0);
        int64_t resp_status = 404;

        /* Path traversal guard */
        if (strstr(req.path, "..") != NULL) {
            resp_status = 403;
            grace_http_send_full(client, 403, "text/plain", NULL, 0, s->cors_origin, keep_alive, "Forbidden\n", 10, head_only);
        } else if (s->cors_origin && strcmp(req.method, "OPTIONS") == 0) {
            resp_status = 204;
            grace_http_send_full(client, 204, "", NULL, 0, s->cors_origin, keep_alive, "", 0, 1);
        } else {
            int handled = 0;
            for (size_t i = 0; i < s->rlen; i++) {
                GraceHttpRoute *rt = &s->routes[i];
                int method_ok = (strcmp(rt->method, "*") == 0) ||
                                (strcmp(rt->method, req.method) == 0) ||
                                (head_only && strcmp(rt->method, "GET") == 0);
                if (!method_ok) continue;
                if (grace_http_match_pattern(rt->pattern, req.path, &req)) {
                    if (rt->closure && rt->closure->fn) {
                        GraceHttpClosureFn fn = (GraceHttpClosureFn)rt->closure->fn;
                        int64_t raw_resp = fn(rt->closure->env, (int64_t)(uintptr_t)&req);
                        GraceHttpResp *resp = (GraceHttpResp *)(uintptr_t)raw_resp;
                        if (resp) {
                            resp_status = resp->status;
                            grace_http_send_full(client, resp->status, resp->ctype,
                                                 resp->headers, resp->hlen, s->cors_origin,
                                                 keep_alive, resp->body, resp->body_len, head_only);
                            grace_http_resp_free(resp);
                        } else {
                            resp_status = 204;
                            grace_http_send_full(client, 204, "", NULL, 0, s->cors_origin, keep_alive, "", 0, 1);
                        }
                    } else {
                        resp_status = 200;
                        grace_http_send_full(client, 200, rt->ctype, NULL, 0, s->cors_origin,
                                             keep_alive, rt->body, rt->blen, head_only);
                    }
                    handled = 1;
                    break;
                }
            }
            if (!handled && s->static_dir && (strcmp(req.method, "GET") == 0 || head_only)) {
                char full[2048];
                if (strcmp(req.path, "/") == 0) {
                    snprintf(full, sizeof(full), "%s/index.html", s->static_dir);
                } else {
                    snprintf(full, sizeof(full), "%s%s", s->static_dir, req.path);
                }
                struct stat st;
                if (stat(full, &st) == 0 && S_ISDIR(st.st_mode)) {
                    size_t fl = strlen(full);
                    snprintf(full + fl, sizeof(full) - fl, "/index.html");
                }
                if (stat(full, &st) == 0 && S_ISREG(st.st_mode)) {
                    resp_status = 200;
                    grace_http_serve_file_path(client, full, 200, s->cors_origin, keep_alive, head_only);
                    handled = 1;
                } else {
                    snprintf(full, sizeof(full), "%s/404.html", s->static_dir);
                    if (stat(full, &st) == 0 && S_ISREG(st.st_mode)) {
                        resp_status = 404;
                        grace_http_serve_file_path(client, full, 404, s->cors_origin, keep_alive, head_only);
                        handled = 1;
                    }
                }
            }
            if (!handled) {
                resp_status = 404;
                grace_http_send_full(client, 404, "text/plain; charset=utf-8", NULL, 0, s->cors_origin,
                                     keep_alive, "404 Not Found\n", 14, head_only);
            }
        }

        if (s->logger_enabled) {
            double ms = (double)(grace_time_now_ns() - t0) / 1e6;
            fprintf(stderr, "[HTTP] %s %s -> %lld (%.2f ms)\n", req.method, req.path, (long long)resp_status, ms);
        }

        grace_http_req_free(&req);
        if (!keep_alive) break;
    }

done:
    free(buf);
    grace_sock_close(client);
    atomic_fetch_sub(&s->active_conns, 1);
}

#ifdef _WIN32
static DWORD WINAPI grace_http_conn_worker(LPVOID arg) {
    grace_http_conn_worker_impl((GraceHttpConnTask *)arg);
    return 0;
}
#else
static void *grace_http_conn_worker(void *arg) {
    grace_http_conn_worker_impl((GraceHttpConnTask *)arg);
    return NULL;
}
#endif

static int grace_http_bind_socket(GraceHttpServer *s, const char *host, int64_t port) {
    grace_net_init();
    grace_sock_t srv = socket(AF_INET, SOCK_STREAM, 0);
    if (!grace_sock_valid(srv)) return -1;
    int yes = 1;
    setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, (const char *)&yes, (int)sizeof(yes));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    if (!host || !host[0] || strcmp(host, "127.0.0.1") == 0 || strcmp(host, "localhost") == 0) {
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    } else if (strcmp(host, "0.0.0.0") == 0) {
        addr.sin_addr.s_addr = htonl(INADDR_ANY);
    } else if (inet_pton(AF_INET, host, &addr.sin_addr) != 1) {
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    }
    addr.sin_port = htons((uint16_t)port);
    if (bind(srv, (struct sockaddr *)&addr, (int)sizeof(addr)) != 0) { grace_sock_close(srv); return -1; }
    if (listen(srv, 128) != 0) { grace_sock_close(srv); return -1; }
    struct sockaddr_in bound;
    socklen_t blen = (socklen_t)sizeof(bound);
    if (getsockname(srv, (struct sockaddr *)&bound, &blen) == 0) {
        s->bound_port = (int64_t)ntohs(bound.sin_port);
    } else {
        s->bound_port = port;
    }
    s->listen_fd = srv;
    atomic_store(&s->stop_flag, 0);
    return 0;
}

static void grace_http_accept_loop(GraceHttpServer *s) {
    while (!atomic_load(&s->stop_flag)) {
        struct sockaddr_in caddr;
        socklen_t clen = (socklen_t)sizeof(caddr);
        grace_sock_t client = accept(s->listen_fd, (struct sockaddr *)&caddr, &clen);
        if (!grace_sock_valid(client)) {
            if (atomic_load(&s->stop_flag)) break;
#ifndef _WIN32
            if (errno == EINTR) continue;
#endif
            break;
        }
        GraceHttpConnTask *task = (GraceHttpConnTask *)calloc(1, sizeof(GraceHttpConnTask));
        if (!task) { grace_sock_close(client); continue; }
        task->srv = s;
        task->client_fd = client;
        if (!inet_ntop(AF_INET, &caddr.sin_addr, task->remote_ip, sizeof(task->remote_ip))) {
            snprintf(task->remote_ip, sizeof(task->remote_ip), "127.0.0.1");
        }
        atomic_fetch_add(&s->active_conns, 1);
#ifdef _WIN32
        HANDLE th = CreateThread(NULL, 0, grace_http_conn_worker, task, 0, NULL);
        if (th) CloseHandle(th);
        else grace_http_conn_worker_impl(task);
#else
        pthread_t th;
        if (pthread_create(&th, NULL, grace_http_conn_worker, task) == 0) {
            pthread_detach(th);
        } else {
            grace_http_conn_worker_impl(task);
        }
#endif
    }
}

#ifdef _WIN32
static DWORD WINAPI grace_http_bg_main(LPVOID arg) {
    grace_http_accept_loop((GraceHttpServer *)arg);
    return 0;
}
#else
static void *grace_http_bg_main(void *arg) {
    grace_http_accept_loop((GraceHttpServer *)arg);
    return NULL;
}
#endif

int64_t grace_http_listen_host(GraceHttpServer *s, const char *host, int64_t port) {
    if (!s) return 1;
    if (grace_http_bind_socket(s, host, port) < 0) return 1;
    const char *disp = (host && host[0]) ? host : "127.0.0.1";
    printf("Grace HTTP server listening on http://%s:%lld\n", disp, (long long)s->bound_port);
    fflush(stdout);
    grace_http_accept_loop(s);
    if (grace_sock_valid(s->listen_fd)) { grace_sock_close(s->listen_fd); s->listen_fd = GRACE_INVALID_SOCK; }
    return 0;
}

int64_t grace_http_listen(GraceHttpServer *s, int64_t port) {
    return grace_http_listen_host(s, "127.0.0.1", port);
}

int64_t grace_http_start_bg(GraceHttpServer *s, int64_t port) {
    if (!s) return -1;
    if (grace_http_bind_socket(s, "127.0.0.1", port) < 0) return -1;
#ifdef _WIN32
    s->bg_thread = CreateThread(NULL, 0, grace_http_bg_main, s, 0, NULL);
    if (!s->bg_thread) {
        grace_sock_close(s->listen_fd);
        s->listen_fd = GRACE_INVALID_SOCK;
        return -1;
    }
#else
    if (pthread_create(&s->bg_thread, NULL, grace_http_bg_main, s) != 0) {
        grace_sock_close(s->listen_fd);
        s->listen_fd = GRACE_INVALID_SOCK;
        return -1;
    }
#endif
    s->bg_running = 1;
    return s->bound_port;
}

int64_t grace_http_bound_port(GraceHttpServer *s) {
    return s ? s->bound_port : 0;
}

void grace_http_stop(GraceHttpServer *s) {
    if (!s) return;
    atomic_store(&s->stop_flag, 1);
    if (grace_sock_valid(s->listen_fd)) {
        grace_sock_shutdown(s->listen_fd);
        grace_sock_close(s->listen_fd);
        s->listen_fd = GRACE_INVALID_SOCK;
    }
    if (s->bg_running) {
#ifdef _WIN32
        WaitForSingleObject(s->bg_thread, INFINITE);
        CloseHandle(s->bg_thread);
        s->bg_thread = NULL;
#else
        pthread_join(s->bg_thread, NULL);
#endif
        s->bg_running = 0;
    }
    /* Wait briefly for detached worker threads to finish */
    for (int i = 0; i < 100 && atomic_load(&s->active_conns) > 0; i++) {
        grace_time_sleep_ms(5);
    }
}

void grace_http_free(GraceHttpServer *s) {
    if (!s) return;
    grace_http_stop(s);
    for (size_t i = 0; i < s->rlen; i++) {
        free(s->routes[i].method);
        free(s->routes[i].pattern);
        free(s->routes[i].ctype);
        free(s->routes[i].body);
    }
    free(s->routes);
    free(s->static_dir);
    free(s->cors_origin);
    free(s);
}

int64_t grace_http_serve_dir(int64_t port, const char *root_dir) {
    GraceHttpServer *s = grace_http_new();
    grace_http_static_dir(s, root_dir ? root_dir : ".");
    int64_t rc = grace_http_listen(s, port);
    grace_http_free(s);
    return rc;
}

/* ---------- Zero-Dependency POSIX HTTP/1.1 Client (`HttpResp`) ---------- */

typedef struct {
    int64_t status;
    char *body;
    size_t body_len;
    GraceHttpKV *headers;
    size_t hlen, hcap;
} GraceHttpClientResp;

static char *grace_http_dechunk(const char *src, size_t len, size_t *out_len) {
    GraceStrBuilder *sb = grace_sb_with_capacity((int64_t)len);
    size_t pos = 0;
    while (pos < len) {
        size_t nl = pos;
        while (nl + 1 < len && !(src[nl] == '\r' && src[nl + 1] == '\n')) nl++;
        if (nl + 1 >= len) break;
        size_t chunk_sz = 0;
        for (size_t i = pos; i < nl; i++) {
            int nib = hex_nibble((uint8_t)src[i]);
            if (nib < 0) break;
            chunk_sz = (chunk_sz << 4) | (size_t)nib;
        }
        pos = nl + 2;
        if (chunk_sz == 0) break;
        if (pos + chunk_sz > len) chunk_sz = len - pos;
        grace_sb_push_mem(sb, src + pos, chunk_sz);
        pos += chunk_sz;
        if (pos + 2 <= len && src[pos] == '\r' && src[pos + 1] == '\n') pos += 2;
    }
    *out_len = (size_t)sb->len;
    char *out = grace_sb_finish(sb);
    grace_sb_free(sb);
    return out;
}

GraceHttpClientResp *grace_http_client_request(
    const char *method, const char *url, const char *body, const char *ctype, const char *extra_hdrs
) {
    GraceHttpClientResp *res = (GraceHttpClientResp *)calloc(1, sizeof(GraceHttpClientResp));
    if (!res) grace_trap("oom", "failed to allocate HttpClientResp");
    if (!url || strncmp(url, "http://", 7) != 0) {
        res->body = grace_http_dup_n("", 0);
        return res;
    }
    grace_net_init();

    const char *p = url + 7;
    const char *slash = strchr(p, '/');
    const char *host_end = slash ? slash : (p + strlen(p));
    const char *colon = (const char *)memchr(p, ':', (size_t)(host_end - p));
    char host[256];
    char port_str[16] = "80";
    if (colon) {
        size_t hl = (size_t)(colon - p);
        if (hl >= sizeof(host)) hl = sizeof(host) - 1;
        memcpy(host, p, hl); host[hl] = '\0';
        size_t pl = (size_t)(host_end - (colon + 1));
        if (pl > 0 && pl < sizeof(port_str)) {
            memcpy(port_str, colon + 1, pl); port_str[pl] = '\0';
        }
    } else {
        size_t hl = (size_t)(host_end - p);
        if (hl >= sizeof(host)) hl = sizeof(host) - 1;
        memcpy(host, p, hl); host[hl] = '\0';
    }
    const char *req_path = slash ? slash : "/";

    struct addrinfo hints, *ai = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host, port_str, &hints, &ai) != 0 || !ai) {
        res->body = grace_http_dup_n("", 0);
        return res;
    }
    grace_sock_t fd = GRACE_INVALID_SOCK;
    for (struct addrinfo *cur = ai; cur; cur = cur->ai_next) {
        fd = socket(cur->ai_family, cur->ai_socktype, cur->ai_protocol);
        if (!grace_sock_valid(fd)) continue;
        grace_sock_set_timeout_sec(fd, 10);
        if (connect(fd, cur->ai_addr, (int)cur->ai_addrlen) == 0) break;
        grace_sock_close(fd); fd = GRACE_INVALID_SOCK;
    }
    freeaddrinfo(ai);
    if (!grace_sock_valid(fd)) {
        res->body = grace_http_dup_n("", 0);
        return res;
    }

    size_t blen = body ? strlen(body) : 0;
    GraceStrBuilder *req_sb = grace_sb_with_capacity((int64_t)blen + 256);
    grace_sb_push_str(req_sb, (method && method[0]) ? method : "GET");
    grace_sb_push_byte(req_sb, ' ');
    grace_sb_push_str(req_sb, req_path);
    grace_sb_push_str(req_sb, " HTTP/1.1\r\nHost: ");
    grace_sb_push_str(req_sb, host);
    if (strcmp(port_str, "80") != 0) {
        grace_sb_push_byte(req_sb, ':');
        grace_sb_push_str(req_sb, port_str);
    }
    grace_sb_push_str(req_sb, "\r\nUser-Agent: Grace/0.2.9\r\nConnection: close\r\n");
    if (ctype && ctype[0]) {
        grace_sb_push_str(req_sb, "Content-Type: ");
        grace_sb_push_str(req_sb, ctype);
        grace_sb_push_mem(req_sb, "\r\n", 2);
    }
    if (blen > 0 || (method && (strcmp(method, "POST") == 0 || strcmp(method, "PUT") == 0 || strcmp(method, "PATCH") == 0))) {
        grace_sb_push_str(req_sb, "Content-Length: ");
        grace_sb_push_i64(req_sb, (int64_t)blen);
        grace_sb_push_mem(req_sb, "\r\n", 2);
    }
    if (extra_hdrs && extra_hdrs[0]) {
        grace_sb_push_str(req_sb, extra_hdrs);
        size_t ehl = strlen(extra_hdrs);
        if (ehl < 2 || extra_hdrs[ehl - 2] != '\r' || extra_hdrs[ehl - 1] != '\n') {
            grace_sb_push_mem(req_sb, "\r\n", 2);
        }
    }
    grace_sb_push_mem(req_sb, "\r\n", 2);
    if (blen > 0) grace_sb_push_mem(req_sb, body, blen);
    grace_http_send_all(fd, req_sb->data, (size_t)req_sb->len);
    grace_sb_free(req_sb);

    GraceStrBuilder *raw = grace_sb_with_capacity(4096);
    char chunk[4096];
    for (;;) {
#ifdef _WIN32
        int n = recv(fd, chunk, (int)sizeof(chunk), 0);
        if (n > 0) grace_sb_push_mem(raw, chunk, (size_t)n);
        else break;
#else
        ssize_t n = recv(fd, chunk, sizeof(chunk), 0);
        if (n > 0) grace_sb_push_mem(raw, chunk, (size_t)n);
        else if (n < 0 && errno == EINTR) continue;
        else break;
#endif
    }
    grace_sock_close(fd);

    char *data = grace_sb_finish(raw);
    size_t dlen = (size_t)raw->len;
    grace_sb_free(raw);

    const char *hdr_end = NULL;
    for (size_t i = 0; i + 3 < dlen; i++) {
        if (data[i] == '\r' && data[i+1] == '\n' && data[i+2] == '\r' && data[i+3] == '\n') {
            hdr_end = data + i;
            break;
        }
    }
    if (!hdr_end) {
        free(data);
        res->body = grace_http_dup_n("", 0);
        return res;
    }

    int st_code = 0;
    sscanf(data, "HTTP/%*d.%*d %d", &st_code);
    res->status = (int64_t)st_code;

    int is_chunked = 0;
    const char *line = strstr(data, "\r\n");
    if (line && line < hdr_end) {
        const char *hp = line + 2;
        while (hp < hdr_end) {
            const char *nl = strstr(hp, "\r\n");
            if (!nl || nl > hdr_end) break;
            const char *col = (const char *)memchr(hp, ':', (size_t)(nl - hp));
            if (col) {
                char *k = grace_http_dup_n(hp, (size_t)(col - hp));
                const char *vs = col + 1;
                while (vs < nl && (*vs == ' ' || *vs == '\t')) vs++;
                const char *ve = nl;
                while (ve > vs && (ve[-1] == ' ' || ve[-1] == '\t')) ve--;
                char *v = grace_http_dup_n(vs, (size_t)(ve - vs));
                if (grace_ascii_ieq(k, "transfer-encoding") && strstr(v, "chunked")) {
                    is_chunked = 1;
                }
                grace_http_kv_push(&res->headers, &res->hlen, &res->hcap, k, v);
                free(k);
                free(v);
            }
            hp = nl + 2;
        }
    }

    const char *body_start = hdr_end + 4;
    size_t raw_blen = dlen - (size_t)(body_start - data);
    if (is_chunked) {
        res->body = grace_http_dechunk(body_start, raw_blen, &res->body_len);
    } else {
        res->body = grace_http_dup_n(body_start, raw_blen);
        res->body_len = raw_blen;
    }
    free(data);
    return res;
}
#endif

int64_t grace_http_cresp_status(GraceHttpClientResp *r) { return r ? r->status : 0; }
int64_t grace_http_cresp_ok(GraceHttpClientResp *r)     { return (r && r->status >= 200 && r->status < 300) ? 1 : 0; }
char *grace_http_cresp_body(GraceHttpClientResp *r)     { return grace_http_dup_n(r ? r->body : "", r ? r->body_len : 0); }

char *grace_http_cresp_header(GraceHttpClientResp *r, const char *name) {
    if (!r || !name) return grace_http_dup_n("", 0);
    for (size_t i = 0; i < r->hlen; i++) {
        if (grace_ascii_ieq(r->headers[i].k, name)) return grace_http_dup(r->headers[i].v);
    }
    return grace_http_dup_n("", 0);
}

GraceJsonDoc *grace_http_cresp_json(GraceHttpClientResp *r) {
    return grace_json_parse((r && r->body) ? r->body : "");
}

void grace_http_cresp_free(GraceHttpClientResp *r) {
    if (!r) return;
    free(r->body);
    grace_http_kv_free(r->headers, r->hlen);
    free(r);
}
