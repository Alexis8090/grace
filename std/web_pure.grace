//! Grace 100% Pure-Grace SSR HTML, CSS, Markdown, Syntax Highlighting,
//! Retained UI Tree & WASM Islands (`std.web_pure`).
//!
//! Zero C web/HTML/UI runtime (`__rt.html_*`, `__rt.ui_*`, `__rt.web_*`) — 100% pure Grace:
//! - Auto-XSS-escaped `PureHtml` builder with chunked slice escaping & RAII `__drop`
//! - Retained declarative `PureUiNode` tree stored in a compact Structure-of-Arrays (SoA)
//!   arena with fragment flattening, ID search, JSON/HTML rendering, structural diffing,
//!   and deterministic RAII `__drop`
//! - Fast HTML/attribute escaping, URL slugification, quote/comment-aware CSS minifier
//! - Lexical Grace syntax highlighter (keywords, types, calls, attributes, strings,
//!   line comments, nestable block comments, numeric literals)
//! - CommonMark / GFM Markdown-to-HTML renderer (headings with auto-slug IDs, bold/italic/code,
//!   links, unordered/ordered lists, fenced code blocks with `grace` highlighting, blockquotes,
//!   horizontal rules, paragraphs, and pipe tables)
//! - Full HTML5 document wrapper & `< 3 KiB` zero-dependency `<grace-island>` hydration runtime
//!
//! NOTE (staging names): `PureHtml` and `PureUiNode` avoid colliding with the active compiler's
//! legacy `LK_HTML` / `LK_UINODE` hooks while staged in `std/web_pure.grace`. On cutover to
//! `std/web.grace`, rename `PureHtml` -> `Html` and `PureUiNode` -> `UiNode`.

use std.str
use std.bits
use std.rt_str.{rt_utf8_prefix_n}
use std.rt_json_write.{json_utf8_lossy}

// ===========================================================================
// 1. HTML Escaping & Shared Character Classification Helpers
// ===========================================================================

const UI_LEN_MASK: i64 = 0x0FFFFFFF
const JSON_HEX: str    = "0123456789abcdef"

@inline
fn ui_pack(off: i64, slen: i64) -> i64 {
    (off << 28) | (slen & UI_LEN_MASK)
}

@inline
fn ui_off(w: i64) -> i64 {
    bits.lshr(w, 28)
}

@inline
fn ui_len(w: i64) -> i64 {
    w & UI_LEN_MASK
}

@inline
fn is_ident_start(c: i64) -> bool {
    (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95
}

@inline
fn is_ident_cont(c: i64) -> bool {
    is_ident_start(c) || (c >= 48 && c <= 57)
}

@inline
fn is_ascii_digit(c: i64) -> bool {
    c >= 48 && c <= 57
}

@inline
fn is_space_or_tab(c: i64) -> bool {
    c == 32 || c == 9
}

fn push_escaped_html_byte(mut sb: StringBuilder, c: i64) {
    if c == 38 { sb.push_str("&amp;") }
    else if c == 60 { sb.push_str("&lt;") }
    else if c == 62 { sb.push_str("&gt;") }
    else if c == 34 { sb.push_str("&quot;") }
    else if c == 39 { sb.push_str("&#39;") }
    else { sb.push_byte(c) }
}

fn push_escaped_html_slice(mut sb: StringBuilder, s: str, start0: i64, end0: i64) {
    let n = str.len(s)
    let start = if start0 < 0 { 0 } else { start0 }
    let end = if end0 > n { n } else { end0 }
    if end <= start { return }
    let p = __mem.ptr_of(s)
    var i: i64 = start
    while i < end {
        push_escaped_html_byte(mut sb, __mem.load_u8(p, i))
        i += 1
    }
}

fn push_escaped_html_str(mut sb: StringBuilder, s: str) {
    let n = str.len(s)
    if n > 0 { push_escaped_html_slice(mut sb, s, 0, n) }
}

fn push_escaped_html_bytes(mut sb: StringBuilder, b: Bytes, off: i64, slen: i64) {
    if slen <= 0 { return }
    let end = off + slen
    var seg: i64 = off
    var i: i64 = off
    while i < end {
        let c = b[i]
        if c == 38 {
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("&amp;")
            seg = i + 1
        } else if c == 60 {
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("&lt;")
            seg = i + 1
        } else if c == 62 {
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("&gt;")
            seg = i + 1
        } else if c == 34 {
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("&quot;")
            seg = i + 1
        } else if c == 39 {
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("&#39;")
            seg = i + 1
        }
        i += 1
    }
    if end > seg { sb.push_bytes_slice(b, seg, end - seg) }
}

fn push_json_escaped_bytes(mut sb: StringBuilder, b: Bytes, off: i64, slen: i64) {
    let src = __mem.load_i64(__mem.ptr_of(b), 0) + off
    if slen > 0 && rt_utf8_prefix_n(src, slen) != slen {
        let clean = json_utf8_lossy(src, slen)
        push_json_escaped_bytes(mut sb, clean, 0, clean.len())
        return
    }
    sb.push_byte(34) // '"'
    let end = off + slen
    var seg: i64 = off
    var i: i64 = off
    while i < end {
        let c = b[i]
        if c == 34 { // '"'
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("\\\"")
            seg = i + 1
        } else if c == 92 { // '\\'
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("\\\\")
            seg = i + 1
        } else if c == 10 { // '\n'
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("\\n")
            seg = i + 1
        } else if c == 13 { // '\r'
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("\\r")
            seg = i + 1
        } else if c == 9 { // '\t'
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("\\t")
            seg = i + 1
        } else if c < 32 {
            if i > seg { sb.push_bytes_slice(b, seg, i - seg) }
            sb.push_str("\\u00")
            sb.push_byte(JSON_HEX[(c >> 4) & 15])
            sb.push_byte(JSON_HEX[c & 15])
            seg = i + 1
        }
        i += 1
    }
    if end > seg { sb.push_bytes_slice(b, seg, end - seg) }
    sb.push_byte(34) // '"'
}

fn seg_eq(s: str, start: i64, slen: i64, target: str) -> bool {
    let tlen = str.len(target)
    if slen != tlen { return false }
    let sp = __mem.ptr_of(s)
    let tp = __mem.ptr_of(target)
    var i: i64 = 0
    while i < slen {
        if __mem.load_u8(sp, start + i) != __mem.load_u8(tp, i) { return false }
        i += 1
    }
    true
}

// ===========================================================================
// 2. Grace Lexical Syntax Highlighter
// ===========================================================================

fn is_grace_keyword(s: str, st: i64, n: i64) -> bool {
    if n < 2 || n > 8 { return false }
    let c0 = __mem.load_u8(__mem.ptr_of(s), st)
    if n == 2 {
        return seg_eq(s, st, n, "fn") || seg_eq(s, st, n, "if") ||
            seg_eq(s, st, n, "in") || seg_eq(s, st, n, "as") ||
            seg_eq(s, st, n, "ui")
    }
    if n == 3 {
        return seg_eq(s, st, n, "pub") || seg_eq(s, st, n, "let") ||
            seg_eq(s, st, n, "var") || seg_eq(s, st, n, "mut") ||
            seg_eq(s, st, n, "for") || seg_eq(s, st, n, "use") ||
            seg_eq(s, st, n, "ctl")
    }
    if n == 4 {
        if c0 == 112 { return seg_eq(s, st, n, "priv") }
        if c0 == 116 { return seg_eq(s, st, n, "take") || seg_eq(s, st, n, "true") || seg_eq(s, st, n, "type") || seg_eq(s, st, n, "test") }
        if c0 == 109 { return seg_eq(s, st, n, "move") }
        if c0 == 101 { return seg_eq(s, st, n, "enum") || seg_eq(s, st, n, "else") }
        if c0 == 105 { return seg_eq(s, st, n, "impl") }
        if c0 == 119 { return seg_eq(s, st, n, "with") }
        if c0 == 108 { return seg_eq(s, st, n, "loop") }
        if c0 == 115 { return seg_eq(s, st, n, "sync") || seg_eq(s, st, n, "self") }
        if c0 == 83  { return seg_eq(s, st, n, "Self") }
        if c0 == 104 { return seg_eq(s, st, n, "html") }
        return false
    }
    if n == 5 {
        return seg_eq(s, st, n, "trait") || seg_eq(s, st, n, "throw") ||
            seg_eq(s, st, n, "match") || seg_eq(s, st, n, "while") ||
            seg_eq(s, st, n, "break") || seg_eq(s, st, n, "check") ||
            seg_eq(s, st, n, "false") || seg_eq(s, st, n, "const") ||
            seg_eq(s, st, n, "abort") || seg_eq(s, st, n, "where")
    }
    if n == 6 {
        return seg_eq(s, st, n, "struct") || seg_eq(s, st, n, "effect") ||
            seg_eq(s, st, n, "throws") || seg_eq(s, st, n, "return") ||
            seg_eq(s, st, n, "become") || seg_eq(s, st, n, "assert") ||
            seg_eq(s, st, n, "island")
    }
    if n == 7 {
        return seg_eq(s, st, n, "ensures")
    }
    // n == 8
    seg_eq(s, st, n, "continue") || seg_eq(s, st, n, "requires") || seg_eq(s, st, n, "comptime")
}

fn is_grace_builtin_type(s: str, st: i64, n: i64) -> bool {
    if n < 2 || n > 13 { return false }
    if n == 2 {
        return seg_eq(s, st, n, "i8") || seg_eq(s, st, n, "u8")
    }
    if n == 3 {
        return seg_eq(s, st, n, "i16") || seg_eq(s, st, n, "i32") ||
            seg_eq(s, st, n, "i64") || seg_eq(s, st, n, "u16") ||
            seg_eq(s, st, n, "u32") || seg_eq(s, st, n, "u64") ||
            seg_eq(s, st, n, "f32") || seg_eq(s, st, n, "f64") ||
            seg_eq(s, st, n, "str") || seg_eq(s, st, n, "Vec") ||
            seg_eq(s, st, n, "Rng")
    }
    if n == 4 {
        return seg_eq(s, st, n, "bool") || seg_eq(s, st, n, "char") || seg_eq(s, st, n, "Html")
    }
    if n == 5 {
        return seg_eq(s, st, n, "never") || seg_eq(s, st, n, "Bytes") ||
            seg_eq(s, st, n, "Arena") || seg_eq(s, st, n, "Deque")
    }
    if n == 6 {
        return seg_eq(s, st, n, "StrMap") || seg_eq(s, st, n, "BitSet") ||
            seg_eq(s, st, n, "UiNode") || seg_eq(s, st, n, "Option") ||
            seg_eq(s, st, n, "Result")
    }
    if n == 7 {
        return seg_eq(s, st, n, "HashMap") || seg_eq(s, st, n, "HashSet") || seg_eq(s, st, n, "JsonDoc")
    }
    if n == 8 {
        return seg_eq(s, st, n, "Duration")
    }
    if n == 9 {
        return seg_eq(s, st, n, "SecureMap") || seg_eq(s, st, n, "AtomicI64")
    }
    if n == 10 {
        return seg_eq(s, st, n, "BinaryHeap") || seg_eq(s, st, n, "HttpServer")
    }
    if n == 13 {
        return seg_eq(s, st, n, "StringBuilder")
    }
    false
}

fn push_escaped_ptr(mut sb: StringBuilder, p: i64, start: i64, end: i64) {
    var i: i64 = start
    while i < end {
        push_escaped_html_byte(mut sb, __mem.load_u8(p, i))
        i += 1
    }
}

fn highlight_grace_into(mut sb: StringBuilder, code: str, start0: i64, end0: i64) {
    let clen = str.len(code)
    let start = if start0 < 0 { 0 } else { start0 }
    let end = if end0 > clen { clen } else { end0 }
    let p = __mem.ptr_of(code)
    var i: i64 = start
    while i < end {
        let c = __mem.load_u8(p, i)
        // Line comment `//...`
        if c == 47 && i + 1 < end && __mem.load_u8(p, i + 1) == 47 {
            let st = i
            while i < end && __mem.load_u8(p, i) != 10 { i += 1 }
            sb.push_str("<span class=\"tok-cm\">")
            push_escaped_ptr(mut sb, p, st, i)
            sb.push_str("</span>")
            continue
        }
        // Nestable block comment `/* ... */`
        if c == 47 && i + 1 < end && __mem.load_u8(p, i + 1) == 42 {
            let st = i
            var depth: i64 = 1
            i += 2
            while i < end && depth > 0 {
                if __mem.load_u8(p, i) == 47 && i + 1 < end && __mem.load_u8(p, i + 1) == 42 {
                    depth += 1
                    i += 2
                } else if __mem.load_u8(p, i) == 42 && i + 1 < end && __mem.load_u8(p, i + 1) == 47 {
                    depth -= 1
                    i += 2
                } else {
                    i += 1
                }
            }
            sb.push_str("<span class=\"tok-cm\">")
            push_escaped_ptr(mut sb, p, st, i)
            sb.push_str("</span>")
            continue
        }
        // String literal `"..."`
        if c == 34 {
            let st = i
            i += 1
            while i < end && __mem.load_u8(p, i) != 34 {
                if __mem.load_u8(p, i) == 92 && i + 1 < end {
                    i += 2
                } else {
                    i += 1
                }
            }
            if i < end { i += 1 }
            sb.push_str("<span class=\"tok-str\">")
            push_escaped_ptr(mut sb, p, st, i)
            sb.push_str("</span>")
            continue
        }
        // Attribute `@ident`
        if c == 64 && i + 1 < end && is_ident_start(__mem.load_u8(p, i + 1)) {
            let st = i
            i += 1
            while i < end && is_ident_cont(__mem.load_u8(p, i)) { i += 1 }
            sb.push_str("<span class=\"tok-at\">")
            push_escaped_ptr(mut sb, p, st, i)
            sb.push_str("</span>")
            continue
        }
        // Numeric literal
        if is_ascii_digit(c) {
            let st = i
            i += 1
            while i < end {
                let nc = __mem.load_u8(p, i)
                if is_ident_cont(nc) {
                    i += 1
                } else if nc == 46 && i + 1 < end && is_ascii_digit(__mem.load_u8(p, i + 1)) {
                    i += 1
                } else {
                    break
                }
            }
            sb.push_str("<span class=\"tok-num\">")
            push_escaped_ptr(mut sb, p, st, i)
            sb.push_str("</span>")
            continue
        }
        // Identifier / keyword / type / function call
        if is_ident_start(c) {
            let st = i
            i += 1
            while i < end && is_ident_cont(__mem.load_u8(p, i)) { i += 1 }
            let n = i - st
            if is_grace_keyword(code, st, n) {
                sb.push_str("<span class=\"tok-kw\">")
                push_escaped_ptr(mut sb, p, st, i)
                sb.push_str("</span>")
            } else if is_grace_builtin_type(code, st, n) || (__mem.load_u8(p, st) >= 65 && __mem.load_u8(p, st) <= 90) {
                sb.push_str("<span class=\"tok-ty\">")
                push_escaped_ptr(mut sb, p, st, i)
                sb.push_str("</span>")
            } else if i < end && __mem.load_u8(p, i) == 40 { // '('
                sb.push_str("<span class=\"tok-fn\">")
                push_escaped_ptr(mut sb, p, st, i)
                sb.push_str("</span>")
            } else {
                push_escaped_ptr(mut sb, p, st, i)
            }
            continue
        }
        // Single character
        push_escaped_html_byte(mut sb, c)
        i += 1
    }
}

// ===========================================================================
// 3. Auto-XSS-Escaped HTML5 Builder (`PureHtml`)
// ===========================================================================

/// Auto-escaping HTML5 document/fragment builder (RAII-freed at scope exit).
/// Staging name `PureHtml` -> cutover name `Html`.
pub struct PureHtml {
    sb: StringBuilder,
}

impl PureHtml {
    /// Creates an empty HTML builder.
    pub fn new() -> PureHtml {
        PureHtml { sb: StringBuilder.with_capacity(256) }
    }

    /// Creates an HTML builder pre-allocated for `cap` bytes.
    pub fn with_capacity(cap: i64) -> PureHtml {
        let c = if cap > 0 { cap } else { 256 }
        PureHtml { sb: StringBuilder.with_capacity(c) }
    }

    pub fn __drop(mut self) {
        __rt.sb_free(self.sb)
    }

    /// Returns current buffered byte length.
    pub fn len(self) -> i64 {
        self.sb.len()
    }

    /// Resets the builder to empty while preserving capacity.
    pub fn clear(mut self) {
        var sb = self.sb
        sb.clear()
    }

    /// Returns a copy of the built HTML string.
    pub fn finish(self) -> str {
        self.sb.finish()
    }

    /// Consumes/finishes the builder and returns the built HTML string.
    pub fn into_str(self) -> str {
        self.sb.finish()
    }

    /// Appends trusted raw HTML without escaping.
    pub fn raw(mut self, html: str) {
        var sb = self.sb
        sb.push_str(html)
    }

    /// Appends up to `n` bytes of trusted raw HTML without escaping.
    pub fn raw_len(mut self, html: str, n: i64) {
        if n <= 0 { return }
        let sl = str.len(html)
        let take_n = if n < sl { n } else { sl }
        if take_n > 0 {
            var sb = self.sb
            sb.push_slice(html, 0, take_n)
        }
    }

    /// Appends XSS-escaped HTML text content.
    pub fn text(mut self, s: str) {
        var sb = self.sb
        push_escaped_html_str(mut sb, s)
    }

    /// Appends a base-10 signed 64-bit integer.
    pub fn i64(mut self, n: i64) {
        var sb = self.sb
        sb.push_i64(n)
    }

    /// Appends `"true"` or `"false"`.
    pub fn bool(mut self, v: bool) {
        var sb = self.sb
        if v { sb.push_str("true") } else { sb.push_str("false") }
    }

    /// Appends an opening tag `<tag class="...">` (omitting `class` if empty).
    pub fn open(mut self, tag: str, class_name: str) {
        var sb = self.sb
        sb.push_byte(60) // '<'
        sb.push_str(tag)
        if str.len(class_name) > 0 {
            sb.push_str(" class=\"")
            push_escaped_html_str(mut sb, class_name)
            sb.push_byte(34)
        }
        sb.push_byte(62) // '>'
    }

    /// Appends an opening tag `<tag id="..." class="...">` (omitting empty attrs).
    pub fn open_id(mut self, tag: str, id: str, class_name: str) {
        var sb = self.sb
        sb.push_byte(60) // '<'
        sb.push_str(tag)
        if str.len(id) > 0 {
            sb.push_str(" id=\"")
            push_escaped_html_str(mut sb, id)
            sb.push_byte(34)
        }
        if str.len(class_name) > 0 {
            sb.push_str(" class=\"")
            push_escaped_html_str(mut sb, class_name)
            sb.push_byte(34)
        }
        sb.push_byte(62) // '>'
    }

    /// Appends an opening tag `<tag attrs>` with raw attribute fragment.
    pub fn open_attrs(mut self, tag: str, attrs: str) {
        var sb = self.sb
        sb.push_byte(60) // '<'
        sb.push_str(tag)
        if str.len(attrs) > 0 {
            sb.push_byte(32)
            sb.push_str(attrs)
        }
        sb.push_byte(62) // '>'
    }

    /// Appends a closing tag `</tag>`.
    pub fn close(mut self, tag: str) {
        var sb = self.sb
        sb.push_str("</")
        sb.push_str(tag)
        sb.push_byte(62) // '>'
    }

    /// Appends `<tag class="...">escaped_text</tag>`.
    pub fn elem(mut self, tag: str, class_name: str, text: str) {
        self.open(tag, class_name)
        self.text(text)
        self.close(tag)
    }

    /// Appends `<a class="..." href="...">escaped_text</a>`.
    pub fn link(mut self, class_name: str, href: str, text: str) {
        var sb = self.sb
        sb.push_str("<a")
        if str.len(class_name) > 0 {
            sb.push_str(" class=\"")
            push_escaped_html_str(mut sb, class_name)
            sb.push_byte(34)
        }
        sb.push_str(" href=\"")
        push_escaped_html_str(mut sb, href)
        sb.push_str("\">")
        push_escaped_html_str(mut sb, text)
        sb.push_str("</a>")
    }

    /// Appends syntax-highlighted Grace source inside `<pre class="gr-code"><code>`.
    pub fn code_grace(mut self, code: str) {
        var sb = self.sb
        sb.push_str("<pre class=\"gr-code\"><code>")
        highlight_grace_into(mut sb, code, 0, str.len(code))
        sb.push_str("</code></pre>")
    }

    /// Appends a `<grace-island>` Wasm32 hydration mount element.
    pub fn island(mut self, name: str, wasm_url: str, trigger: str, props: str, ssr_html: str) {
        var sb = self.sb
        sb.push_str("<grace-island data-island=\"")
        push_escaped_html_str(mut sb, name)
        sb.push_str("\" data-wasm=\"")
        push_escaped_html_str(mut sb, wasm_url)
        sb.push_str("\" data-trigger=\"")
        if str.len(trigger) > 0 {
            push_escaped_html_str(mut sb, trigger)
        } else {
            sb.push_str("visible")
        }
        if str.len(props) > 0 {
            sb.push_str("\" data-props=\"")
            push_escaped_html_str(mut sb, props)
        }
        sb.push_str("\">")
        if str.len(ssr_html) > 0 {
            sb.push_str(ssr_html)
        }
        sb.push_str("</grace-island>")
    }
}

// ===========================================================================
// 4. Retained Declarative UI Tree (`PureUiNode`)
// ===========================================================================

/// Target-agnostic retained declarative UI tree node (RAII-freed at scope exit).
/// Staging name `PureUiNode` -> cutover name `UiNode`.
pub struct PureUiNode {
    // Borrowed traversals share the owner's slab and arrays.
    pub root: i64, pub borrowed: bool,
    pub slab: Bytes,
    // Per-node SoA arrays (node 0 is always the tree root)
    pub n_tag: Vec,
    pub n_id: Vec,
    pub n_cls: Vec,
    pub n_text: Vec,
    pub n_style: Vec,
    pub n_phead: Vec,
    pub n_ptail: Vec,
    pub n_plen: Vec,
    pub n_fhead: Vec,
    pub n_ftail: Vec,
    pub n_chead: Vec,
    pub n_ctail: Vec,
    pub n_clen: Vec,
    // String properties linked-list pool
    pub p_key: Vec,
    pub p_val: Vec,
    pub p_next: Vec,
    // Callback/fn properties linked-list pool
    pub f_key: Vec,
    pub f_clo: Vec,
    pub f_arity: Vec,
    pub f_next: Vec,
    // Child edge linked-list pool
    pub e_child: Vec,
    pub e_next: Vec,
}

fn ui_new_empty() -> PureUiNode {
    PureUiNode {
        root: 0, borrowed: false,
        slab: Bytes.with_capacity(64),
        n_tag: Vec.with_capacity(4),
        n_id: Vec.with_capacity(4),
        n_cls: Vec.with_capacity(4),
        n_text: Vec.with_capacity(4),
        n_style: Vec.with_capacity(4),
        n_phead: Vec.with_capacity(4),
        n_ptail: Vec.with_capacity(4),
        n_plen: Vec.with_capacity(4),
        n_fhead: Vec.with_capacity(4),
        n_ftail: Vec.with_capacity(4),
        n_chead: Vec.with_capacity(4),
        n_ctail: Vec.with_capacity(4),
        n_clen: Vec.with_capacity(4),
        p_key: Vec.new(),
        p_val: Vec.new(),
        p_next: Vec.new(),
        f_key: Vec.new(),
        f_clo: Vec.new(),
        f_arity: Vec.new(),
        f_next: Vec.new(),
        e_child: Vec.new(),
        e_next: Vec.new(),
    }
}

fn ui_slab_push(mut slab: Bytes, s: str) -> i64 {
    let n = str.len(s)
    if n <= 0 { return 0 }
    let off = slab.len()
    slab.push_str(s)
    ui_pack(off, n)
}

fn ui_slab_copy_ref(mut dst: Bytes, src: Bytes, w: i64) -> i64 {
    let n = ui_len(w)
    if n <= 0 { return 0 }
    let off = dst.len()
    dst.push_bytes_slice(src, ui_off(w), n)
    ui_pack(off, n)
}

fn ui_slab_str(slab: Bytes, w: i64) -> str {
    let n = ui_len(w)
    if n <= 0 { return str.concat("", "") }
    slab.slice_str(ui_off(w), n)
}

pub fn ui_slab_eq_str(slab: Bytes, w: i64, s: str) -> bool {
    let n = ui_len(w)
    if n != str.len(s) { return false }
    if n == 0 { return true }
    slab.slice_eq_str(ui_off(w), n, s)
}

fn ui_slab_eq_w(a: Bytes, wa: i64, b: Bytes, wb: i64) -> bool {
    let la = ui_len(wa)
    let lb = ui_len(wb)
    if la != lb { return false }
    if la == 0 { return true }
    a.slice_eq(ui_off(wa), la, b, ui_off(wb))
}

fn ui_alloc_node_raw(mut u: PureUiNode, tag_w: i64, id_w: i64, cls_w: i64, txt_w: i64, style_ptr: i64) -> i64 {
    var nt = u.n_tag
    let idx = nt.len()
    nt.push(tag_w)
    var ni = u.n_id
    ni.push(id_w)
    var nc = u.n_cls
    nc.push(cls_w)
    var nx = u.n_text
    nx.push(txt_w)
    var ns = u.n_style
    ns.push(style_ptr)
    var nph = u.n_phead
    nph.push(-1)
    var npt = u.n_ptail
    npt.push(-1)
    var npl = u.n_plen
    npl.push(0)
    var nfh = u.n_fhead
    nfh.push(-1)
    var nft = u.n_ftail
    nft.push(-1)
    var nch = u.n_chead
    nch.push(-1)
    var nct = u.n_ctail
    nct.push(-1)
    var ncl = u.n_clen
    ncl.push(0)
    idx
}

fn ui_link_child(mut u: PureUiNode, parent_idx: i64, child_idx: i64) {
    var ec = u.e_child
    let eidx = ec.len()
    ec.push(child_idx)
    var en = u.e_next
    en.push(-1)
    var nch = u.n_chead
    var nct = u.n_ctail
    var ncl = u.n_clen
    let tail = nct[parent_idx]
    if tail < 0 {
        nch[parent_idx] = eidx
        nct[parent_idx] = eidx
    } else {
        en[tail] = eidx
        nct[parent_idx] = eidx
    }
    ncl[parent_idx] = ncl[parent_idx] + 1
}

fn ui_push_prop_raw(mut u: PureUiNode, node_idx: i64, kw: i64, vw: i64) {
    var pk = u.p_key
    let pidx = pk.len()
    pk.push(kw)
    var pv = u.p_val
    pv.push(vw)
    var pn = u.p_next
    pn.push(-1)
    var nph = u.n_phead
    var npt = u.n_ptail
    var npl = u.n_plen
    let tail = npt[node_idx]
    if tail < 0 {
        nph[node_idx] = pidx
        npt[node_idx] = pidx
    } else {
        pn[tail] = pidx
        npt[node_idx] = pidx
    }
    npl[node_idx] = npl[node_idx] + 1
}

fn ui_push_fn_raw(mut u: PureUiNode, node_idx: i64, kw: i64, clo: i64, arity: i64) {
    var fk = u.f_key
    let fidx = fk.len()
    fk.push(kw)
    var fc = u.f_clo
    fc.push(clo)
    var fa = u.f_arity
    fa.push(arity)
    var fnx = u.f_next
    fnx.push(-1)
    var nfh = u.n_fhead
    var nft = u.n_ftail
    let tail = nft[node_idx]
    if tail < 0 {
        nfh[node_idx] = fidx
        nft[node_idx] = fidx
    } else {
        fnx[tail] = fidx
        nft[node_idx] = fidx
    }
}

fn ui_is_plain_fragment(u: PureUiNode, idx: i64) -> bool {
    if idx < 0 || idx >= u.n_tag.len() { return false }
    ui_slab_eq_str(u.slab, u.n_tag[idx], "fragment") &&
        ui_len(u.n_id[idx]) == 0 &&
        ui_len(u.n_cls[idx]) == 0
}

pub fn ui_copy_subtree(mut dst: PureUiNode, src: PureUiNode, src_idx: i64) -> i64 {
    var dslab = dst.slab
    let tag_w = ui_slab_copy_ref(mut dslab, src.slab, src.n_tag[src_idx])
    let id_w  = ui_slab_copy_ref(mut dslab, src.slab, src.n_id[src_idx])
    let cls_w = ui_slab_copy_ref(mut dslab, src.slab, src.n_cls[src_idx])
    let txt_w = ui_slab_copy_ref(mut dslab, src.slab, src.n_text[src_idx])
    let new_idx = ui_alloc_node_raw(mut dst, tag_w, id_w, cls_w, txt_w, src.n_style[src_idx])

    // Copy string props in order
    var p = src.n_phead[src_idx]
    while p >= 0 {
        let kw = ui_slab_copy_ref(mut dslab, src.slab, src.p_key[p])
        let vw = ui_slab_copy_ref(mut dslab, src.slab, src.p_val[p])
        ui_push_prop_raw(mut dst, new_idx, kw, vw)
        p = src.p_next[p]
    }

    // Copy fn props in order
    var f = src.n_fhead[src_idx]
    while f >= 0 {
        let kw = ui_slab_copy_ref(mut dslab, src.slab, src.f_key[f])
        ui_push_fn_raw(mut dst, new_idx, kw, src.f_clo[f], src.f_arity[f])
        f = src.f_next[f]
    }

    // Recursively copy children in order
    var e = src.n_chead[src_idx]
    while e >= 0 {
        let ci = src.e_child[e]
        let new_ci = ui_copy_subtree(mut dst, src, ci)
        ui_link_child(mut dst, new_idx, new_ci)
        e = src.e_next[e]
    }
    new_idx
}

fn ui_append_from(mut dst: PureUiNode, parent_idx: i64, src: PureUiNode, src_idx: i64) {
    if src_idx < 0 || src_idx >= src.n_tag.len() { return }
    if ui_is_plain_fragment(src, src_idx) {
        var e = src.n_chead[src_idx]
        while e >= 0 {
            ui_append_from(mut dst, parent_idx, src, src.e_child[e])
            e = src.e_next[e]
        }
        return
    }
    let ci = ui_copy_subtree(mut dst, src, src_idx)
    ui_link_child(mut dst, parent_idx, ci)
}

fn ui_collect_text(u: PureUiNode, idx: i64, mut sb: StringBuilder) {
    let tw = u.n_text[idx]
    let tl = ui_len(tw)
    if tl > 0 {
        sb.push_bytes_slice(u.slab, ui_off(tw), tl)
    }
    var e = u.n_chead[idx]
    while e >= 0 {
        ui_collect_text(u, u.e_child[e], mut sb)
        e = u.e_next[e]
    }
}

fn ui_find_id_rec(u: PureUiNode, idx: i64, target_id: str) -> i64 {
    if ui_slab_eq_str(u.slab, u.n_id[idx], target_id) {
        return idx
    }
    var e = u.n_chead[idx]
    while e >= 0 {
        let found = ui_find_id_rec(u, u.e_child[e], target_id)
        if found >= 0 { return found }
        e = u.e_next[e]
    }
    -1
}

fn ui_write_json(u: PureUiNode, idx: i64, mut sb: StringBuilder) {
    let tag_w = u.n_tag[idx]
    if ui_slab_eq_str(u.slab, tag_w, "#text") {
        sb.push_str("{\"text\":")
        let tw = u.n_text[idx]
        push_json_escaped_bytes(mut sb, u.slab, ui_off(tw), ui_len(tw))
        sb.push_byte(125) // '}'
        return
    }
    sb.push_str("{\"tag\":")
    push_json_escaped_bytes(mut sb, u.slab, ui_off(tag_w), ui_len(tag_w))
    let id_w = u.n_id[idx]
    if ui_len(id_w) > 0 {
        sb.push_str(",\"id\":")
        push_json_escaped_bytes(mut sb, u.slab, ui_off(id_w), ui_len(id_w))
    }
    let cls_w = u.n_cls[idx]
    if ui_len(cls_w) > 0 {
        sb.push_str(",\"class\":")
        push_json_escaped_bytes(mut sb, u.slab, ui_off(cls_w), ui_len(cls_w))
    }
    if u.n_plen[idx] > 0 {
        sb.push_str(",\"props\":{")
        var p = u.n_phead[idx]
        var first = true
        while p >= 0 {
            if !first { sb.push_byte(44) }
            first = false
            let kw = u.p_key[p]
            let vw = u.p_val[p]
            push_json_escaped_bytes(mut sb, u.slab, ui_off(kw), ui_len(kw))
            sb.push_byte(58) // ':'
            push_json_escaped_bytes(mut sb, u.slab, ui_off(vw), ui_len(vw))
            p = u.p_next[p]
        }
        sb.push_byte(125) // '}'
    }
    if u.n_clen[idx] > 0 {
        sb.push_str(",\"children\":[")
        var e = u.n_chead[idx]
        var first = true
        while e >= 0 {
            if !first { sb.push_byte(44) }
            first = false
            ui_write_json(u, u.e_child[e], mut sb)
            e = u.e_next[e]
        }
        sb.push_byte(93) // ']'
    }
    sb.push_byte(125) // '}'
}

fn ui_write_html(u: PureUiNode, idx: i64, mut sb: StringBuilder) {
    let tag_w = u.n_tag[idx]
    if ui_slab_eq_str(u.slab, tag_w, "#text") {
        let tw = u.n_text[idx]
        push_escaped_html_bytes(mut sb, u.slab, ui_off(tw), ui_len(tw))
        return
    }
    let is_frag = ui_slab_eq_str(u.slab, tag_w, "fragment")
    if !is_frag {
        sb.push_byte(60) // '<'
        sb.push_bytes_slice(u.slab, ui_off(tag_w), ui_len(tag_w))
        let id_w = u.n_id[idx]
        if ui_len(id_w) > 0 {
            sb.push_str(" id=\"")
            push_escaped_html_bytes(mut sb, u.slab, ui_off(id_w), ui_len(id_w))
            sb.push_byte(34)
        }
        let cls_w = u.n_cls[idx]
        if ui_len(cls_w) > 0 {
            sb.push_str(" class=\"")
            push_escaped_html_bytes(mut sb, u.slab, ui_off(cls_w), ui_len(cls_w))
            sb.push_byte(34)
        }
        var p = u.n_phead[idx]
        while p >= 0 {
            let kw = u.p_key[p]
            let vw = u.p_val[p]
            sb.push_byte(32)
            sb.push_bytes_slice(u.slab, ui_off(kw), ui_len(kw))
            sb.push_str("=\"")
            push_escaped_html_bytes(mut sb, u.slab, ui_off(vw), ui_len(vw))
            sb.push_byte(34)
            p = u.p_next[p]
        }
        sb.push_byte(62) // '>'
    }
    var e = u.n_chead[idx]
    while e >= 0 {
        ui_write_html(u, u.e_child[e], mut sb)
        e = u.e_next[e]
    }
    if !is_frag {
        sb.push_str("</")
        sb.push_bytes_slice(u.slab, ui_off(tag_w), ui_len(tag_w))
        sb.push_byte(62) // '>'
    }
}

fn ui_diff_nodes(a: PureUiNode, ai: i64, b: PureUiNode, bi: i64) -> i64 {
    var diffs: i64 = 0
    if !ui_slab_eq_w(a.slab, a.n_tag[ai], b.slab, b.n_tag[bi]) { diffs += 1 }
    if !ui_slab_eq_w(a.slab, a.n_id[ai], b.slab, b.n_id[bi]) { diffs += 1 }
    if !ui_slab_eq_w(a.slab, a.n_cls[ai], b.slab, b.n_cls[bi]) { diffs += 1 }
    if !ui_slab_eq_w(a.slab, a.n_text[ai], b.slab, b.n_text[bi]) { diffs += 1 }

    let ap = a.n_plen[ai]
    let bp = b.n_plen[bi]
    if ap != bp {
        diffs += if ap > bp { ap - bp } else { bp - ap }
    }
    var pa = a.n_phead[ai]
    var pb = b.n_phead[bi]
    while pa >= 0 && pb >= 0 {
        if !ui_slab_eq_w(a.slab, a.p_key[pa], b.slab, b.p_key[pb]) ||
            !ui_slab_eq_w(a.slab, a.p_val[pa], b.slab, b.p_val[pb])
        {
            diffs += 1
        }
        pa = a.p_next[pa]
        pb = b.p_next[pb]
    }

    var ea = a.n_chead[ai]
    var eb = b.n_chead[bi]
    while ea >= 0 && eb >= 0 {
        diffs += ui_diff_nodes(a, a.e_child[ea], b, b.e_child[eb])
        ea = a.e_next[ea]
        eb = b.e_next[eb]
    }
    let ac = a.n_clen[ai]
    let bc = b.n_clen[bi]
    if ac != bc {
        diffs += if ac > bc { ac - bc } else { bc - ac }
    }
    diffs
}

impl PureUiNode {
    /// Creates an element node with `tag`, `id`, and space-separated `cls`.
    pub fn elem(tag: str, id: str, cls: str) -> PureUiNode {
        var u = ui_new_empty()
        var sl = u.slab
        let t_str = if str.len(tag) > 0 { tag } else { "div" }
        let tw = ui_slab_push(mut sl, t_str)
        let iw = ui_slab_push(mut sl, id)
        let cw = ui_slab_push(mut sl, cls)
        let _ = ui_alloc_node_raw(mut u, tw, iw, cw, 0, 0)
        u
    }

    /// Creates an empty transparent fragment node.
    pub fn fragment() -> PureUiNode {
        PureUiNode.elem("fragment", "", "")
    }

    /// Creates a `#text` node holding `text`.
    pub fn text_node(text: str) -> PureUiNode {
        var u = ui_new_empty()
        var sl = u.slab
        let tw = ui_slab_push(mut sl, "#text")
        let xw = ui_slab_push(mut sl, text)
        let _ = ui_alloc_node_raw(mut u, tw, 0, 0, xw, 0)
        u
    }

    pub fn __drop(mut self) {
        if self.borrowed { return }
        __rt.bytes_free(self.slab)
        __rt.vec_free(self.n_tag)
        __rt.vec_free(self.n_id)
        __rt.vec_free(self.n_cls)
        __rt.vec_free(self.n_text)
        __rt.vec_free(self.n_style)
        __rt.vec_free(self.n_phead)
        __rt.vec_free(self.n_ptail)
        __rt.vec_free(self.n_plen)
        __rt.vec_free(self.n_fhead)
        __rt.vec_free(self.n_ftail)
        __rt.vec_free(self.n_chead)
        __rt.vec_free(self.n_ctail)
        __rt.vec_free(self.n_clen)
        __rt.vec_free(self.p_key)
        __rt.vec_free(self.p_val)
        __rt.vec_free(self.p_next)
        __rt.vec_free(self.f_key)
        __rt.vec_free(self.f_clo)
        __rt.vec_free(self.f_arity)
        __rt.vec_free(self.f_next)
        __rt.vec_free(self.e_child)
        __rt.vec_free(self.e_next)
    }

    /// Sets string property `key` to `val` (merges `"class"`, updates `"id"` or existing prop).
    pub fn set_prop_str(mut self, key: str, val: str) {
        if self.n_tag.len() == 0 || str.len(key) == 0 { return }
        if str.eq(key, "id") {
            var sl = self.slab
            var ni = self.n_id
            ni[self.root] = ui_slab_push(mut sl, val)
            return
        }
        if str.eq(key, "class") {
            let vlen = str.len(val)
            if vlen == 0 { return }
            let old_w = self.n_cls[self.root]
            let old_len = ui_len(old_w)
            var nc = self.n_cls
            if old_len > 0 {
                let prev = self.slab.slice_str(ui_off(old_w), old_len)
                var sl = self.slab
                let off = sl.len()
                sl.push_str(prev)
                sl.push(32)
                sl.push_str(val)
                nc[self.root] = ui_pack(off, old_len + 1 + vlen)
            } else {
                var sl = self.slab
                nc[self.root] = ui_slab_push(mut sl, val)
            }
            return
        }
        var p = self.n_phead[self.root]
        while p >= 0 {
            if ui_slab_eq_str(self.slab, self.p_key[p], key) {
                var sl = self.slab
                var pv = self.p_val
                pv[p] = ui_slab_push(mut sl, val)
                return
            }
            p = self.p_next[p]
        }
        var sl = self.slab
        let kw = ui_slab_push(mut sl, key)
        let vw = ui_slab_push(mut sl, val)
        ui_push_prop_raw(mut self, self.root, kw, vw)
    }

    /// Sets integer property `key` to base-10 string of `val`.
    pub fn set_prop_i64(mut self, key: str, val: i64) {
        let text = str.from_i64(val)
        self.set_prop_str(key, text)
    }

    /// Sets boolean property `key` to `"true"` when `val` is `true` (omits when `false`).
    pub fn set_prop_bool(mut self, key: str, val: bool) {
        if val { self.set_prop_str(key, "true") }
    }

    /// Sets floating-point property `key` formatted compactly as decimal text.
    pub fn set_prop_f64(mut self, key: str, val: f64) {
        let text = str.from_f64(val, -1)
        self.set_prop_str(key, text)
    }

    /// Attaches an event/callback closure handle `(closure_i64, arity)` under `key`.
    pub fn set_prop_fn(mut self, key: str, closure_i64: i64, arity: i64) {
        if self.n_tag.len() == 0 || str.len(key) == 0 || closure_i64 == 0 { return }
        var f = self.n_fhead[self.root]
        while f >= 0 {
            if ui_slab_eq_str(self.slab, self.f_key[f], key) {
                var fc = self.f_clo
                var fa = self.f_arity
                fc[f] = closure_i64
                fa[f] = arity
                return
            }
            f = self.f_next[f]
        }
        var sl = self.slab
        let kw = ui_slab_push(mut sl, key)
        ui_push_fn_raw(mut self, self.root, kw, closure_i64, arity)
    }

    /// Attaches a style handle/pointer to the root node.
    pub fn set_style(mut self, style_ptr: i64) {
        if self.n_style.len() == 0 { return }
        var ns = self.n_style
        ns[self.root] = style_ptr
    }

    /// Returns the attached style handle/pointer (0 if unset).
    pub fn style(self) -> i64 {
        if self.n_style.len() == 0 { return 0 }
        self.n_style[self.root]
    }

    /// Returns `true` if a callback/fn prop named `key` is attached.
    pub fn has_fn_prop(self, key: str) -> bool {
        if self.n_tag.len() == 0 || str.len(key) == 0 { return false }
        var f = self.n_fhead[self.root]
        while f >= 0 {
            if ui_slab_eq_str(self.slab, self.f_key[f], key) { return true }
            f = self.f_next[f]
        }
        false
    }

    /// Returns the stored closure handle for fn prop `key`, or `0`.
    pub fn fn_prop_closure(self, key: str) -> i64 {
        if self.n_tag.len() == 0 || str.len(key) == 0 { return 0 }
        var f = self.n_fhead[self.root]
        while f >= 0 {
            if ui_slab_eq_str(self.slab, self.f_key[f], key) { return self.f_clo[f] }
            f = self.f_next[f]
        }
        0
    }

    /// Returns the stored arity for fn prop `key`, or `0`.
    pub fn fn_prop_arity(self, key: str) -> i64 {
        if self.n_tag.len() == 0 || str.len(key) == 0 { return 0 }
        var f = self.n_fhead[self.root]
        while f >= 0 {
            if ui_slab_eq_str(self.slab, self.f_key[f], key) { return self.f_arity[f] }
            f = self.f_next[f]
        }
        0
    }

    /// Enter a new child while building in preorder, avoiding a temporary
    /// subtree allocation and copy. Restore the returned parent with end_child.
    pub fn begin_child(mut self, tag: str, id: str, cls: str) -> i64 {
        let parent = self.root
        var sl = self.slab
        let tw = ui_slab_push(mut sl, tag)
        let iw = ui_slab_push(mut sl, id)
        let cw = ui_slab_push(mut sl, cls)
        let idx = ui_alloc_node_raw(mut self, tw, iw, cw, 0, 0)
        ui_link_child(mut self, parent, idx)
        self.root = idx
        parent
    }

    pub fn end_child(mut self, parent: i64) { self.root = parent }

    /// Appends `child` subtree (flattening transparent `fragment` nodes).
    pub fn append_child(mut self, child: PureUiNode) {
        if self.n_tag.len() == 0 || child.n_tag.len() == 0 { return }
        ui_append_from(mut self, self.root, child, child.root)
    }

    /// Appends a `#text` child node when `s` is non-empty.
    pub fn append_text(mut self, s: str) {
        if self.n_tag.len() == 0 || str.len(s) == 0 { return }
        var sl = self.slab
        let tw = ui_slab_push(mut sl, "#text")
        let xw = ui_slab_push(mut sl, s)
        let ci = ui_alloc_node_raw(mut self, tw, 0, 0, xw, 0)
        ui_link_child(mut self, self.root, ci)
    }

    /// Appends a `#text` child containing base-10 integer `v`.
    pub fn append_i64(mut self, v: i64) {
        let text = str.from_i64(v)
        self.append_text(text)
    }

    /// Appends a `#text` child containing `"true"` or `"false"`.
    pub fn append_bool(mut self, v: bool) {
        self.append_text(if v { "true" } else { "false" })
    }

    /// Compare a tag without constructing a temporary string.
    pub fn tag_is(self, name: str) -> bool {
        self.n_tag.len() > 0 && ui_slab_eq_str(self.slab, self.n_tag[self.root], name)
    }

    /// Write a text leaf directly to the parent render buffer.
    pub fn write_leaf_html(self, mut out: StringBuilder) {
        let word = self.n_text[self.root]
        push_escaped_html_bytes(mut out, self.slab, ui_off(word), ui_len(word))
    }

    /// Count code points in a text leaf without concatenating a subtree.
    pub fn leaf_chars(self) -> i64 {
        let word = self.n_text[self.root]
        var i = ui_off(word)
        let end = i + ui_len(word)
        var chars = 0
        while i < end {
            if (self.slab[i] & 192) != 128 { chars += 1 }
            i += 1
        }
        chars
    }

    /// Returns the element tag name (e.g. `"VStack"`, `"Button"`, `"#text"`).
    pub fn tag(self) -> str {
        if self.n_tag.len() == 0 { return str.concat("", "") }
        ui_slab_str(self.slab, self.n_tag[self.root])
    }

    /// Returns the node's `id` property, or `""`.
    pub fn id(self) -> str {
        if self.n_id.len() == 0 { return str.concat("", "") }
        ui_slab_str(self.slab, self.n_id[self.root])
    }

    /// Returns the node's `class` property, or `""`.
    pub fn class(self) -> str {
        if self.n_cls.len() == 0 { return str.concat("", "") }
        ui_slab_str(self.slab, self.n_cls[self.root])
    }

    /// Returns the node's concatenated pre-order text content.
    pub fn text(self) -> str {
        var sb = StringBuilder.with_capacity(64)
        if self.n_tag.len() > 0 {
            ui_collect_text(self, self.root, mut sb)
        }
        sb.finish()
    }

    /// Returns the value of property `name`, or `""` if absent.
    pub fn prop(self, name: str) -> str {
        if self.n_tag.len() == 0 || str.len(name) == 0 { return str.concat("", "") }
        if str.eq(name, "id") { return ui_slab_str(self.slab, self.n_id[self.root]) }
        if str.eq(name, "class") { return ui_slab_str(self.slab, self.n_cls[self.root]) }
        var p = self.n_phead[self.root]
        while p >= 0 {
            if ui_slab_eq_str(self.slab, self.p_key[p], name) {
                return ui_slab_str(self.slab, self.p_val[p])
            }
            p = self.p_next[p]
        }
        str.concat("", "")
    }

    /// Parses numeric property `name` as `f64`, falling back to `default_val`.
    pub fn prop_f64(self, name: str, default_val: f64) -> f64 {
        if self.n_tag.len() == 0 || str.len(name) == 0 { return default_val }
        var p = self.n_phead[self.root]
        while p >= 0 {
            if ui_slab_eq_str(self.slab, self.p_key[p], name) {
                let vw = self.p_val[p]
                if ui_len(vw) == 0 { return default_val }
                let s = self.slab.slice_str(ui_off(vw), ui_len(vw))
                return str.parse_f64_or(s, default_val)
            }
            p = self.p_next[p]
        }
        default_val
    }

    /// Returns `true` if property `name` is present on this node.
    pub fn has_prop(self, name: str) -> bool {
        if self.n_tag.len() == 0 || str.len(name) == 0 { return false }
        if str.eq(name, "id") { return ui_len(self.n_id[self.root]) > 0 }
        if str.eq(name, "class") { return ui_len(self.n_cls[self.root]) > 0 }
        var p = self.n_phead[self.root]
        while p >= 0 {
            if ui_slab_eq_str(self.slab, self.p_key[p], name) { return true }
            p = self.p_next[p]
        }
        false
    }

    /// Return a borrowed cursor into this tree. A cursor does not own the
    /// slab, and may only be used while the tree that created it is alive.
    pub fn view(self, index: i64) -> PureUiNode of(self) {
        PureUiNode {
            root: index, borrowed: true, slab: self.slab,
            n_tag: self.n_tag, n_id: self.n_id, n_cls: self.n_cls, n_text: self.n_text,
            n_style: self.n_style, n_phead: self.n_phead, n_ptail: self.n_ptail,
            n_plen: self.n_plen, n_fhead: self.n_fhead, n_ftail: self.n_ftail,
            n_chead: self.n_chead, n_ctail: self.n_ctail, n_clen: self.n_clen,
            p_key: self.p_key, p_val: self.p_val, p_next: self.p_next,
            f_key: self.f_key, f_clo: self.f_clo, f_arity: self.f_arity, f_next: self.f_next,
            e_child: self.e_child, e_next: self.e_next,
        }
    }

    /// Edge handles support linear traversal even for a wide tree.
    pub fn node_index(self) -> i64 { self.root }
    pub fn node_slots(self) -> i64 { self.n_tag.len() }
    pub fn first_edge(self) -> i64 { self.n_chead[self.root] }
    pub fn next_edge(self, edge: i64) -> i64 { self.e_next[edge] }
    pub fn child_view(self, edge: i64) -> PureUiNode of(self) { self.view(self.e_child[edge]) }

    /// Returns the number of direct child nodes.
    pub fn child_count(self) -> i64 {
        if self.n_clen.len() == 0 { return 0 }
        self.n_clen[self.root]
    }

    /// Returns an independent copy of the direct child subtree at 0-based `idx`, or an empty fragment.
    pub fn child(self, idx: i64) -> PureUiNode {
        if self.n_clen.len() == 0 || idx < 0 || idx >= self.n_clen[self.root] {
            return PureUiNode.fragment()
        }
        var e = self.n_chead[self.root]
        var k: i64 = 0
        while e >= 0 && k < idx {
            e = self.e_next[e]
            k += 1
        }
        if e < 0 { return PureUiNode.fragment() }
        var out = ui_new_empty()
        let _ = ui_copy_subtree(mut out, self, self.e_child[e])
        out
    }

    /// Recursively searches descendants for the first node with matching `id`, or an empty fragment.
    pub fn find_id(self, id: str) -> PureUiNode {
        if self.n_tag.len() == 0 { return PureUiNode.fragment() }
        let found = ui_find_id_rec(self, self.root, id)
        if found < 0 { return PureUiNode.fragment() }
        var out = ui_new_empty()
        let _ = ui_copy_subtree(mut out, self, found)
        out
    }

    /// Serializes the UI subtree to a compact JSON representation.
    pub fn to_json(self) -> str {
        var sb = StringBuilder.with_capacity(256)
        if self.n_tag.len() == 0 {
            sb.push_str("null")
        } else {
            ui_write_json(self, self.root, mut sb)
        }
        sb.finish()
    }

    /// Renders the UI subtree to escaped HTML5 markup.
    pub fn to_html(self) -> str {
        var sb = StringBuilder.with_capacity(256)
        if self.n_tag.len() > 0 {
            ui_write_html(self, self.root, mut sb)
        }
        sb.finish()
    }

    /// Counts structural and property differences between `self` and `other`.
    pub fn diff_count(self, other: PureUiNode) -> i64 {
        let a_empty = self.n_tag.len() == 0
        let b_empty = other.n_tag.len() == 0
        if a_empty && b_empty { return 0 }
        if a_empty || b_empty { return 1 }
        ui_diff_nodes(self, self.root, other, other.root)
    }
}

// ===========================================================================
// 5. Standalone Web Helpers: Escaping, Slugify, CSS Minifier, Highlighting
// ===========================================================================

/// Escapes `&`, `<`, `>`, `"`, and `'` for safe HTML text interpolation.
pub fn escape_html(s: str) -> str {
    let n = str.len(s)
    var sb = StringBuilder.with_capacity(n + 16)
    if n > 0 { push_escaped_html_slice(mut sb, s, 0, n) }
    sb.finish()
}

/// Escapes `s` for safe inclusion inside double-quoted HTML attribute values.
pub fn escape_attr(s: str) -> str {
    escape_html(s)
}

/// Converts heading or title text `s` into a lowercase URL-friendly hyphenated slug.
pub fn slugify(s: str) -> str {
    let n = str.len(s)
    var out = Bytes.with_capacity(n + 1)
    var prev_dash = true
    var i: i64 = 0
    while i < n {
        let c = s[i]
        if c >= 65 && c <= 90 { // 'A'..'Z'
            out.push(c + 32)
            prev_dash = false
        } else if (c >= 97 && c <= 122) || (c >= 48 && c <= 57) { // 'a'..'z' | '0'..'9'
            out.push(c)
            prev_dash = false
        } else if !prev_dash {
            out.push(45) // '-'
            prev_dash = true
        }
        i += 1
    }
    while out.len() > 0 && out[out.len() - 1] == 45 {
        out.truncate(out.len() - 1)
    }
    out.to_str()
}

/// Minifies CSS source `css` by stripping comments and redundant whitespace.
pub fn minify_css(css: str) -> str {
    let n = str.len(css)
    var out = Bytes.with_capacity(n + 1)
    var i: i64 = 0
    var quote: i64 = 0
    var pending_sp = false
    while i < n {
        let c = css[i]
        if quote != 0 {
            out.push(c)
            if c == 92 && i + 1 < n { // '\\'
                i += 1
                out.push(css[i])
            } else if c == quote {
                quote = 0
            }
            i += 1
            continue
        }
        // Strip CSS block comments `/* ... */`
        if c == 47 && i + 1 < n && css[i + 1] == 42 {
            i += 2
            while i + 1 < n && !(css[i] == 42 && css[i + 1] == 47) {
                i += 1
            }
            if i + 1 < n {
                i += 2
            } else {
                i = n
            }
            continue
        }
        // Quoted string literal
        if c == 34 || c == 39 {
            if pending_sp && out.len() > 0 {
                let prev = out[out.len() - 1]
                if prev != 123 && prev != 58 && prev != 59 && prev != 44 && prev != 40 {
                    out.push(32)
                }
            }
            pending_sp = false
            quote = c
            out.push(c)
            i += 1
            continue
        }
        // Whitespace
        if c == 32 || c == 9 || c == 10 || c == 13 {
            pending_sp = true
            i += 1
            continue
        }
        // Delimiters that never need leading space: { } ; , > ~
        if c == 123 || c == 125 || c == 59 || c == 44 || c == 62 || c == 126 {
            pending_sp = false
            out.push(c)
            i += 1
            continue
        }
        if pending_sp && out.len() > 0 {
            let prev = out[out.len() - 1]
            if prev != 123 && prev != 125 && prev != 59 && prev != 44 &&
                prev != 58 && prev != 40 && prev != 62 && prev != 126
            {
                out.push(32)
            }
        }
        pending_sp = false
        out.push(c)
        i += 1
    }
    out.to_str()
}

/// Highlights Grace source code `code` into semantic `<span class="tok-*">` HTML.
pub fn highlight_grace(code: str) -> str {
    let n = str.len(code)
    var sb = StringBuilder.with_capacity(n * 2 + 64)
    if n > 0 { highlight_grace_into(mut sb, code, 0, n) }
    sb.finish()
}

// ===========================================================================
// 6. CommonMark / GFM Markdown -> Semantic HTML
// ===========================================================================

fn md_render_inline_ptr(mut sb: StringBuilder, p: i64, start: i64, end: i64) {
    var i: i64 = start
    while i < end {
        let c = __mem.load_u8(p, i)
        // Inline code `...`
        if c == 96 { // '`'
            var j = i + 1
            while j < end && __mem.load_u8(p, j) != 96 { j += 1 }
            if j < end {
                sb.push_str("<code>")
                push_escaped_ptr(mut sb, p, i + 1, j)
                sb.push_str("</code>")
                i = j + 1
                continue
            }
        }
        // Bold **...**
        if c == 42 && i + 3 < end && __mem.load_u8(p, i + 1) == 42 {
            var j = i + 2
            while j + 1 < end && !(__mem.load_u8(p, j) == 42 && __mem.load_u8(p, j + 1) == 42) { j += 1 }
            if j + 1 < end {
                sb.push_str("<strong>")
                md_render_inline_ptr(mut sb, p, i + 2, j)
                sb.push_str("</strong>")
                i = j + 2
                continue
            }
        }
        // Italic *...*
        if c == 42 && i + 2 < end && __mem.load_u8(p, i + 1) != 32 && __mem.load_u8(p, i + 1) != 42 {
            var j = i + 1
            while j < end && __mem.load_u8(p, j) != 42 { j += 1 }
            if j < end {
                sb.push_str("<em>")
                md_render_inline_ptr(mut sb, p, i + 1, j)
                sb.push_str("</em>")
                i = j + 1
                continue
            }
        }
        // Link [text](url)
        if c == 91 { // '['
            var close_b = i + 1
            while close_b < end && __mem.load_u8(p, close_b) != 93 { close_b += 1 }
            if close_b + 2 < end && __mem.load_u8(p, close_b + 1) == 40 { // '('
                var close_p = close_b + 2
                while close_p < end && __mem.load_u8(p, close_p) != 41 { close_p += 1 }
                if close_p < end {
                    sb.push_str("<a href=\"")
                    push_escaped_ptr(mut sb, p, close_b + 2, close_p)
                    sb.push_str("\">")
                    md_render_inline_ptr(mut sb, p, i + 1, close_b)
                    sb.push_str("</a>")
                    i = close_p + 1
                    continue
                }
            }
        }
        push_escaped_html_byte(mut sb, c)
        i += 1
    }
}

fn md_is_table_sep(p: i64, start: i64, end: i64) -> bool {
    var lead = start
    while lead < end && is_space_or_tab(__mem.load_u8(p, lead)) { lead += 1 }
    if end - lead < 3 || __mem.load_u8(p, lead) != 124 { return false } // '|'
    var dashes: i64 = 0
    var i = lead
    while i < end {
        let c = __mem.load_u8(p, i)
        if c == 45 {
            dashes += 1
        } else if c != 124 && c != 58 && c != 32 && c != 9 { // '|' ':' ' ' '\t'
            return false
        }
        i += 1
    }
    dashes >= 2
}

fn md_emit_table_row(mut sb: StringBuilder, p: i64, start: i64, end_in: i64, cell_tag: str) {
    sb.push_str("<tr>")
    var i = start
    while i < end_in && is_space_or_tab(__mem.load_u8(p, i)) { i += 1 }
    if i < end_in && __mem.load_u8(p, i) == 124 { i += 1 }
    var end = end_in
    while end > i && is_space_or_tab(__mem.load_u8(p, end - 1)) { end -= 1 }
    if end > i && __mem.load_u8(p, end - 1) == 124 { end -= 1 }
    while i <= end {
        var j = i
        while j < end && __mem.load_u8(p, j) != 124 { j += 1 }
        var a = i
        var b = j
        while a < b && is_space_or_tab(__mem.load_u8(p, a)) { a += 1 }
        while b > a && is_space_or_tab(__mem.load_u8(p, b - 1)) { b -= 1 }
        sb.push_byte(60) // '<'
        sb.push_str(cell_tag)
        sb.push_byte(62) // '>'
        md_render_inline_ptr(mut sb, p, a, b)
        sb.push_str("</")
        sb.push_str(cell_tag)
        sb.push_byte(62) // '>'
        if j >= end { break }
        i = j + 1
    }
    sb.push_str("</tr>\n")
}

/// Renders CommonMark / GFM Markdown `md` (headings, tables, lists, fenced code,
/// blockquotes, horizontal rules, inline emphasis/code/links) to semantic HTML.
pub fn markdown_to_html(md: str) -> str {
    let n = str.len(md)
    let p = __mem.ptr_of(md)
    var sb = StringBuilder.with_capacity(n * 2 + 256)
    var pos: i64 = 0
    var in_ul = false
    var in_ol = false
    var in_bq = false

    while pos < n {
        let lstart = pos
        while pos < n && __mem.load_u8(p, pos) != 10 { pos += 1 }
        var lend = pos
        if lend > lstart && __mem.load_u8(p, lend - 1) == 13 { lend -= 1 }
        if pos < n && __mem.load_u8(p, pos) == 10 { pos += 1 }

        // Leading whitespace
        var lead = lstart
        while lead < lend && is_space_or_tab(__mem.load_u8(p, lead)) { lead += 1 }
        if lead == lend {
            if in_ul { sb.push_str("</ul>\n"); in_ul = false }
            if in_ol { sb.push_str("</ol>\n"); in_ol = false }
            if in_bq { sb.push_str("</p></blockquote>\n"); in_bq = false }
            continue
        }

        // Fenced code block ```lang
        if lend - lead >= 3 && __mem.load_u8(p, lead) == 96 && __mem.load_u8(p, lead + 1) == 96 && __mem.load_u8(p, lead + 2) == 96 {
            if in_ul { sb.push_str("</ul>\n"); in_ul = false }
            if in_ol { sb.push_str("</ol>\n"); in_ol = false }
            if in_bq { sb.push_str("</p></blockquote>\n"); in_bq = false }
            var lang_end = lend
            while lang_end > lead + 3 && is_space_or_tab(__mem.load_u8(p, lang_end - 1)) { lang_end -= 1 }
            let is_grace = seg_eq(md, lead + 3, lang_end - (lead + 3), "grace")
            let cstart = pos
            var cend = pos
            while pos < n {
                let nl = pos
                while pos < n && __mem.load_u8(p, pos) != 10 { pos += 1 }
                var ne = pos
                if ne > nl && __mem.load_u8(p, ne - 1) == 13 { ne -= 1 }
                if pos < n && __mem.load_u8(p, pos) == 10 { pos += 1 }
                var cl = nl
                while cl < ne && is_space_or_tab(__mem.load_u8(p, cl)) { cl += 1 }
                if ne - cl >= 3 && __mem.load_u8(p, cl) == 96 && __mem.load_u8(p, cl + 1) == 96 && __mem.load_u8(p, cl + 2) == 96 {
                    cend = nl
                    break
                }
                cend = pos
            }
            if cend > cstart && __mem.load_u8(p, cend - 1) == 10 { cend -= 1 }
            if cend > cstart && __mem.load_u8(p, cend - 1) == 13 { cend -= 1 }
            sb.push_str("<pre class=\"gr-code\"><code>")
            if is_grace {
                highlight_grace_into(mut sb, md, cstart, cend)
            } else {
                push_escaped_ptr(mut sb, p, cstart, cend)
            }
            sb.push_str("</code></pre>\n")
            continue
        }

        // Headings `#`..`######`
        if __mem.load_u8(p, lead) == 35 { // '#'
            if in_ul { sb.push_str("</ul>\n"); in_ul = false }
            if in_ol { sb.push_str("</ol>\n"); in_ol = false }
            if in_bq { sb.push_str("</p></blockquote>\n"); in_bq = false }
            var h: i64 = 0
            while lead + h < lend && __mem.load_u8(p, lead + h) == 35 && h < 6 { h += 1 }
            if lead + h < lend && __mem.load_u8(p, lead + h) == 32 {
                let hstart = lead + h + 1
                var slug_sb = StringBuilder.with_capacity(lend - hstart + 4)
                var prev_dash = false
                var si = hstart
                while si < lend {
                    var sc = __mem.load_u8(p, si)
                    if sc >= 65 && sc <= 90 { sc = sc + 32 }
                    if (sc >= 97 && sc <= 122) || (sc >= 48 && sc <= 57) {
                        slug_sb.push_byte(sc)
                        prev_dash = false
                    } else if !prev_dash && slug_sb.len() > 0 {
                        slug_sb.push_byte(45)
                        prev_dash = true
                    }
                    si += 1
                }
                let slug = slug_sb.finish()
                var slug_len = str.len(slug)
                while slug_len > 0 && __mem.load_u8(__mem.ptr_of(slug), slug_len - 1) == 45 { slug_len -= 1 }
                sb.push_str("<h")
                sb.push_byte(48 + h)
                sb.push_str(" id=\"")
                var sk: i64 = 0
                let slug_p = __mem.ptr_of(slug)
                while sk < slug_len { sb.push_byte(__mem.load_u8(slug_p, sk)); sk += 1 }
                sb.push_str("\">")
                md_render_inline_ptr(mut sb, p, hstart, lend)
                sb.push_str("</h")
                sb.push_byte(48 + h)
                sb.push_str(">\n")
                continue
            }
        }

        // Horizontal rule `---`
        if lend - lead >= 3 && __mem.load_u8(p, lead) == 45 && __mem.load_u8(p, lead + 1) == 45 && __mem.load_u8(p, lead + 2) == 45 {
            if in_ul { sb.push_str("</ul>\n"); in_ul = false }
            if in_ol { sb.push_str("</ol>\n"); in_ol = false }
            if in_bq { sb.push_str("</p></blockquote>\n"); in_bq = false }
            sb.push_str("<hr>\n")
            continue
        }

        // Blockquote `> ...`
        if __mem.load_u8(p, lead) == 62 && (lead + 1 == lend || __mem.load_u8(p, lead + 1) == 32) {
            if in_ul { sb.push_str("</ul>\n"); in_ul = false }
            if in_ol { sb.push_str("</ol>\n"); in_ol = false }
            if !in_bq {
                sb.push_str("<blockquote><p>")
                in_bq = true
            } else {
                sb.push_byte(32)
            }
            var off = lead + 1
            if off < lend && __mem.load_u8(p, off) == 32 { off += 1 }
            md_render_inline_ptr(mut sb, p, off, lend)
            continue
        } else if in_bq {
            sb.push_str("</p></blockquote>\n")
            in_bq = false
        }

        // GFM Pipe Table
        if __mem.load_u8(p, lead) == 124 { // '|'
            var p2 = pos
            while p2 < n && __mem.load_u8(p, p2) != 10 { p2 += 1 }
            var p2e = p2
            if p2e > pos && __mem.load_u8(p, p2e - 1) == 13 { p2e -= 1 }
            if pos < n && md_is_table_sep(p, pos, p2e) {
                if in_ul { sb.push_str("</ul>\n"); in_ul = false }
                if in_ol { sb.push_str("</ol>\n"); in_ol = false }
                sb.push_str("<div class=\"gr-table-wrap\"><table><thead>\n")
                md_emit_table_row(mut sb, p, lead, lend, "th")
                sb.push_str("</thead><tbody>\n")
                pos = if p2 < n && __mem.load_u8(p, p2) == 10 { p2 + 1 } else { p2 }
                while pos < n {
                    let rs = pos
                    while pos < n && __mem.load_u8(p, pos) != 10 { pos += 1 }
                    var re = pos
                    if re > rs && __mem.load_u8(p, re - 1) == 13 { re -= 1 }
                    var rlead = rs
                    while rlead < re && is_space_or_tab(__mem.load_u8(p, rlead)) { rlead += 1 }
                    if rlead >= re || __mem.load_u8(p, rlead) != 124 {
                        pos = rs
                        break
                    }
                    if pos < n && __mem.load_u8(p, pos) == 10 { pos += 1 }
                    md_emit_table_row(mut sb, p, rlead, re, "td")
                }
                sb.push_str("</tbody></table></div>\n")
                continue
            }
        }

        // Unordered list `- ` or `* `
        if (__mem.load_u8(p, lead) == 45 || __mem.load_u8(p, lead) == 42) && lead + 1 < lend && __mem.load_u8(p, lead + 1) == 32 {
            if in_ol { sb.push_str("</ol>\n"); in_ol = false }
            if !in_ul {
                sb.push_str("<ul>\n")
                in_ul = true
            }
            sb.push_str("<li>")
            md_render_inline_ptr(mut sb, p, lead + 2, lend)
            sb.push_str("</li>\n")
            continue
        }

        // Ordered list `1. ...`
        var d = lead
        while d < lend && is_ascii_digit(__mem.load_u8(p, d)) { d += 1 }
        if d > lead && d + 1 < lend && __mem.load_u8(p, d) == 46 && __mem.load_u8(p, d + 1) == 32 {
            if in_ul { sb.push_str("</ul>\n"); in_ul = false }
            if !in_ol {
                var start_num: i64 = 0
                var k = lead
                while k < d {
                    start_num = start_num * 10 + (__mem.load_u8(p, k) - 48)
                    k += 1
                }
                if start_num > 1 {
                    sb.push_str("<ol start=\"")
                    sb.push_i64(start_num)
                    sb.push_str("\">\n")
                } else {
                    sb.push_str("<ol>\n")
                }
                in_ol = true
            }
            sb.push_str("<li>")
            md_render_inline_ptr(mut sb, p, d + 2, lend)
            sb.push_str("</li>\n")
            continue
        }

        // Paragraph
        if in_ul { sb.push_str("</ul>\n"); in_ul = false }
        if in_ol { sb.push_str("</ol>\n"); in_ol = false }
        sb.push_str("<p>")
        md_render_inline_ptr(mut sb, p, lead, lend)
        sb.push_str("</p>\n")
    }

    if in_ul { sb.push_str("</ul>\n") }
    if in_ol { sb.push_str("</ol>\n") }
    if in_bq { sb.push_str("</p></blockquote>\n") }
    sb.finish()
}

// ===========================================================================
// 7. HTML5 Document & `<grace-island>` Wasm32 Hydration Runtime
// ===========================================================================

/// Wraps `body`, inline minified `css`, and `scripts` into a full HTML5 document string.
pub fn document(title: str, desc: str, css: str, body: str, scripts: str) -> str {
    var sb = StringBuilder.with_capacity(str.len(css) + str.len(body) + 1024)
    sb.push_str("<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n")
    sb.push_str("<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n")
    sb.push_str("<meta name=\"theme-color\" content=\"#f6f3ec\">\n<title>")
    push_escaped_html_str(mut sb, title)
    sb.push_str("</title>\n")
    if str.len(desc) > 0 {
        sb.push_str("<meta name=\"description\" content=\"")
        push_escaped_html_str(mut sb, desc)
        sb.push_str("\">\n<meta property=\"og:title\" content=\"")
        push_escaped_html_str(mut sb, title)
        sb.push_str("\">\n<meta property=\"og:description\" content=\"")
        push_escaped_html_str(mut sb, desc)
        sb.push_str("\">\n<meta property=\"og:type\" content=\"website\">\n")
        sb.push_str("<meta name=\"twitter:card\" content=\"summary_large_image\">\n")
    }
    if str.len(css) > 0 {
        let min_css = minify_css(css)
        sb.push_str("<style>")
        sb.push_str(min_css)
        sb.push_str("</style>\n")
    }
    sb.push_str("</head>\n<body>\n")
    if str.len(body) > 0 { sb.push_str(body) }
    if str.len(scripts) > 0 {
        sb.push_byte(10)
        sb.push_str(scripts)
    }
    sb.push_str("\n</body>\n</html>\n")
    sb.finish()
}

/// Emits a `<grace-island>` mount element with Wasm32 URL, hydration `trigger`, `props`, and SSR fallback HTML.
pub fn island_tag(name: str, wasm_url: str, trigger: str, props: str, ssr_html: str) -> str {
    var h = PureHtml.with_capacity(str.len(ssr_html) + 128)
    h.island(name, wasm_url, trigger, props, ssr_html)
    h.finish()
}

/// Returns the `< 3 KiB` zero-dependency ES module runtime for hydrating `<grace-island>` tags.
pub fn islands_runtime_js() -> str {
    var sb = StringBuilder.with_capacity(4200)
    sb.push_str("// Grace Islands Runtime v0.1 (~3 KiB, zero dependencies)\n")
    sb.push_str("const td=new TextDecoder(),modCache=new Map();\n")
    sb.push_str("async function loadMod(u){if(!modCache.has(u))modCache.set(u,fetch(u).then(r=>r.arrayBuffer()).then(b=>WebAssembly.compile(b)));return modCache.get(u);}\n")
    sb.push_str("async function mountIsland(root){\n")
    sb.push_str("  if(root.dataset.hydrated)return;\n")
    sb.push_str("  const url=root.dataset.wasm;if(!url)return;\n")
    sb.push_str("  let mem,ctx=null,cv=root.querySelector('canvas');\n")
    sb.push_str("  const s=(p,l)=>td.decode(new Uint8Array(mem.buffer,p,l));\n")
    sb.push_str("  const q=(p,l)=>{const sel=s(p,l);return sel?root.querySelector(sel):root;};\n")
    sb.push_str("  const ensureCtx=(w,h)=>{\n")
    sb.push_str("    if(!cv)cv=root.querySelector('canvas');if(!cv)return null;\n")
    sb.push_str("    const dpr=Math.min(window.devicePixelRatio||1,2);\n")
    sb.push_str("    const tw=Math.round(Number(w)*dpr),th=Math.round(Number(h)*dpr);\n")
    sb.push_str("    if(cv.width!==tw||cv.height!==th){cv.width=tw;cv.height=th;}\n")
    sb.push_str("    if(!ctx)ctx=cv.getContext('2d');\n")
    sb.push_str("    ctx.setTransform(dpr,0,0,dpr,0,0);\n")
    sb.push_str("    return ctx;\n")
    sb.push_str("  };\n")
    sb.push_str("  const env={\n")
    sb.push_str("    dom_set_text:(sp,sl,tp,tl)=>{const e=q(sp,sl);if(e)e.textContent=s(tp,tl);},\n")
    sb.push_str("    dom_set_html:(sp,sl,hp,hl)=>{const e=q(sp,sl);if(e)e.innerHTML=s(hp,hl);},\n")
    sb.push_str("    dom_set_i64:(sp,sl,v)=>{const e=q(sp,sl);if(e)e.textContent=v.toString();},\n")
    sb.push_str("    dom_set_fixed1:(sp,sl,v,up,ul)=>{const e=q(sp,sl);if(e){const n=Number(v);e.textContent=(n/10).toFixed(1)+s(up,ul);}},\n")
    sb.push_str("    dom_set_attr:(sp,sl,ap,al,vp,vl)=>{const e=q(sp,sl);if(e)e.setAttribute(s(ap,al),s(vp,vl));},\n")
    sb.push_str("    dom_set_style:(sp,sl,pp,pl,vp,vl)=>{const e=q(sp,sl);if(e)e.style.setProperty(s(pp,pl),s(vp,vl));},\n")
    sb.push_str("    dom_set_width_pct:(sp,sl,px10)=>{const e=q(sp,sl);if(e)e.style.width=(Number(px10)/10).toFixed(1)+'%';},\n")
    sb.push_str("    dom_set_class:(sp,sl,cp,cl,on)=>{const e=q(sp,sl);if(e)e.classList.toggle(s(cp,cl),on!==0n);},\n")
    sb.push_str("    canvas_clear:(w,h,cp,cl)=>{const c=ensureCtx(w,h);if(!c)return;c.fillStyle=s(cp,cl);c.fillRect(0,0,Number(w),Number(h));},\n")
    sb.push_str("    canvas_rect:(x,y,w,h,cp,cl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.fillRect(Number(x),Number(y),Number(w),Number(h));},\n")
    sb.push_str("    canvas_round_rect:(x,y,w,h,r,cp,cl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.beginPath();ctx.roundRect(Number(x),Number(y),Number(w),Number(h),Number(r));ctx.fill();},\n")
    sb.push_str("    canvas_stroke_rect:(x,y,w,h,lw,cp,cl)=>{if(!ctx)return;ctx.strokeStyle=s(cp,cl);ctx.lineWidth=Number(lw);ctx.strokeRect(Number(x)+0.5,Number(y)+0.5,Number(w)-1,Number(h)-1);},\n")
    sb.push_str("    canvas_circle:(x,y,r,cp,cl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.beginPath();ctx.arc(Number(x),Number(y),Number(r),0,Math.PI*2);ctx.fill();},\n")
    sb.push_str("    canvas_glow:(x,y,r,ap,cp,cl)=>{if(!ctx)return;const nx=Number(x),ny=Number(y),nr=Math.max(1,Number(r));const g=ctx.createRadialGradient(nx,ny,0,nx,ny,nr);ctx.save();ctx.globalAlpha=Math.max(0,Math.min(1,Number(ap)/100));g.addColorStop(0,s(cp,cl));g.addColorStop(0.45,s(cp,cl)+'55');g.addColorStop(1,'rgba(0,0,0,0)');ctx.fillStyle=g;ctx.fillRect(nx-nr,ny-nr,nr*2,nr*2);ctx.restore();},\n")
    sb.push_str("    canvas_alpha_rect:(x,y,w,h,ap,cp,cl)=>{if(!ctx)return;ctx.save();ctx.globalAlpha=Math.max(0,Math.min(1,Number(ap)/100));ctx.fillStyle=s(cp,cl);ctx.fillRect(Number(x),Number(y),Number(w),Number(h));ctx.restore();},\n")
    sb.push_str("    canvas_line:(x1,y1,x2,y2,lw,cp,cl)=>{if(!ctx)return;ctx.strokeStyle=s(cp,cl);ctx.lineWidth=Number(lw);ctx.beginPath();ctx.moveTo(Number(x1),Number(y1));ctx.lineTo(Number(x2),Number(y2));ctx.stroke();},\n")
    sb.push_str("    canvas_text:(x,y,sz,cp,cl,tp,tl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.font='600 '+Number(sz)+'px \"JetBrains Mono\",ui-monospace,monospace';ctx.textAlign='left';ctx.fillText(s(tp,tl),Number(x),Number(y));},\n")
    sb.push_str("    canvas_text_right:(x,y,sz,cp,cl,tp,tl)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.font='700 '+Number(sz)+'px \"JetBrains Mono\",ui-monospace,monospace';ctx.textAlign='right';ctx.fillText(s(tp,tl),Number(x),Number(y));},\n")
    sb.push_str("    canvas_text_i64:(x,y,sz,cp,cl,v)=>{if(!ctx)return;ctx.fillStyle=s(cp,cl);ctx.font='700 '+Number(sz)+'px \"JetBrains Mono\",ui-monospace,monospace';ctx.textAlign='left';ctx.fillText(v.toString(),Number(x),Number(y));},\n")
    sb.push_str("    log_i64:(v)=>console.log('[grace]',v.toString()),\n")
    sb.push_str("    now_ms:()=>BigInt(Math.round(performance.now())),\n")
    sb.push_str("  };\n")
    sb.push_str("  const mod=await loadMod(url);\n")
    sb.push_str("  const inst=await WebAssembly.instantiate(mod,{env});\n")
    sb.push_str("  const ex=inst.exports;mem=ex.memory;\n")
    sb.push_str("  if(typeof ex.mount==='function')ex.mount();\n")
    sb.push_str("  if(typeof ex.on_uv==='function'){\n")
    sb.push_str("    const syncUv=()=>ex.on_uv(document.documentElement.dataset.uv==='1'?1n:0n);\n")
    sb.push_str("    window.addEventListener('grace:uv',syncUv);syncUv();\n")
    sb.push_str("  }\n")
    sb.push_str("  if(cv&&(typeof ex.on_pointer==='function'||typeof ex.on_down==='function')){\n")
    sb.push_str("    const mapPt=ev=>{const r=cv.getBoundingClientRect(),bw=Number(cv.getAttribute('width')||r.width),bh=Number(cv.getAttribute('height')||r.height);return[BigInt(Math.round((ev.clientX-r.left)*bw/Math.max(1,r.width))),BigInt(Math.round((ev.clientY-r.top)*bh/Math.max(1,r.height)))];};\n")
    sb.push_str("    if(typeof ex.on_pointer==='function')root.addEventListener('pointermove',ev=>{const[x,y]=mapPt(ev);ex.on_pointer(x,y);});\n")
    sb.push_str("    if(typeof ex.on_down==='function')root.addEventListener('pointerdown',ev=>{const[x,y]=mapPt(ev);ex.on_down(x,y);});\n")
    sb.push_str("  }\n")
    sb.push_str("  root.addEventListener('click',ev=>{\n")
    sb.push_str("    const t=ev.target.closest('[data-on-click]');if(!t||!root.contains(t))return;\n")
    sb.push_str("    const fn=ex[t.dataset.onClick];if(typeof fn==='function')fn(BigInt(t.dataset.arg||0));\n")
    sb.push_str("  });\n")
    sb.push_str("  const onVal=ev=>{\n")
    sb.push_str("    const t=ev.target.closest('[data-on-input],[data-on-change]');if(!t||!root.contains(t))return;\n")
    sb.push_str("    const name=ev.type==='input'?t.dataset.onInput:(t.dataset.onChange||t.dataset.onInput);\n")
    sb.push_str("    if(!name)return;const fn=ex[name];if(typeof fn==='function')fn(BigInt(Math.round(Number(t.value||0))));\n")
    sb.push_str("  };\n")
    sb.push_str("  root.addEventListener('input',onVal);root.addEventListener('change',onVal);\n")
    sb.push_str("  if(typeof ex.on_frame==='function'){\n")
    sb.push_str("    let vis=true,t0=performance.now();\n")
    sb.push_str("    const io=new IntersectionObserver(es=>{vis=es[0].isIntersecting;});io.observe(root);\n")
    sb.push_str("    const tick=now=>{if(vis&&!document.hidden)ex.on_frame(BigInt(Math.round(now-t0)));requestAnimationFrame(tick);};\n")
    sb.push_str("    requestAnimationFrame(tick);\n")
    sb.push_str("  }\n")
    sb.push_str("  root.dataset.hydrated='1';\n")
    sb.push_str("}\n")
    sb.push_str("const io=new IntersectionObserver(es=>{for(const e of es)if(e.isIntersecting){io.unobserve(e.target);mountIsland(e.target);}},{rootMargin:'120px'});\n")
    sb.push_str("for(const el of document.querySelectorAll('grace-island')){\n")
    sb.push_str("  const tr=el.dataset.trigger||'visible';\n")
    sb.push_str("  if(tr==='load')mountIsland(el);\n")
    sb.push_str("  else if(tr==='idle')(window.requestIdleCallback||setTimeout)(()=>mountIsland(el));\n")
    sb.push_str("  else io.observe(el);\n")
    sb.push_str("}\n")
    sb.finish()
}
