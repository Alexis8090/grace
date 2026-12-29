//! Grace SSR HTML, CSS, Markdown, Syntax Highlighting & WASM Islands (`std.web`).
//!
//! Zero Node/npm/Bun, zero `wasm-ld`, auto-escaped `Html` builder, native/web `UiNode`
//! tree produced by `ui { ... }` views, built-in Grace syntax highlighter, CommonMark/GFM
//! Markdown-to-HTML renderer, CSS minifier, and `< 3 KiB` `<grace-island>` hydration runtime.

/// Auto-escaping HTML5 document/fragment builder (RAII-freed at scope exit).
pub struct Html

impl Html {
    /// Creates an empty HTML builder.
    pub fn new() -> Html
    /// Creates an HTML builder pre-allocated for `cap` bytes.
    pub fn with_capacity(cap: i64) -> Html
    /// Appends trusted raw HTML without escaping.
    pub fn raw(mut self, html: str)
    /// Appends HTML-escaped text content.
    pub fn text(mut self, s: str)
    /// Appends a base-10 signed 64-bit integer.
    pub fn i64(mut self, n: i64)
    /// Appends an opening tag `<tag class="...">` (omitting `class` if empty).
    pub fn open(mut self, tag: str, class_name: str)
    /// Appends an opening tag `<tag id="..." class="...">`.
    pub fn open_id(mut self, tag: str, id: str, class_name: str)
    /// Appends an opening tag `<tag attrs>` with raw attribute fragment.
    pub fn open_attrs(mut self, tag: str, attrs: str)
    /// Appends a closing tag `</tag>`.
    pub fn close(mut self, tag: str)
    /// Appends `<tag class="...">escaped_text</tag>`.
    pub fn elem(mut self, tag: str, class_name: str, text: str)
    /// Appends `<a href="..." class="...">escaped_text</a>`.
    pub fn link(mut self, href: str, class_name: str, text: str)
    /// Appends syntax-highlighted Grace source inside `<pre><code>`.
    pub fn code_grace(mut self, code: str)
    /// Appends a `<grace-island>` Wasm32 hydration mount element.
    pub fn island(mut self, name: str, wasm_url: str, trigger: str, props: str, ssr_html: str)
    /// Returns current buffered byte length.
    pub fn len(self) -> i64
    /// Resets the builder to empty while preserving capacity.
    pub fn clear(mut self)
    /// Returns the built HTML string.
    pub fn finish(self) -> str
}

/// Target-agnostic declarative UI tree node produced by `ui { ... }` expressions (RAII-freed).
pub struct UiNode

impl UiNode {
    /// Returns the element tag name (e.g. `"VStack"`, `"Button"`, `"#text"`).
    pub fn tag(self) -> str
    /// Returns the node's `id` property, or `""`.
    pub fn id(self) -> str
    /// Returns the node's `class` property, or `""`.
    pub fn class(self) -> str
    /// Returns the node's concatenated text content.
    pub fn text(self) -> str
    /// Returns the value of property `name`, or `""` if absent.
    pub fn prop(self, name: str) -> str
    /// Parses numeric property `name` as `f64`, falling back to `default_val`.
    pub fn prop_f64(self, name: str, default_val: f64) -> f64
    /// Returns `true` if property `name` is present on this node.
    pub fn has_prop(self, name: str) -> bool
    /// Returns the number of direct child nodes.
    pub fn child_count(self) -> i64
    /// Returns the child node at 0-based index `idx`.
    pub fn child(self, idx: i64) -> UiNode
    /// Recursively searches descendants for the first node with matching `id`.
    pub fn find_id(self, id: str) -> UiNode
    /// Serializes the UI subtree to a compact JSON representation.
    pub fn to_json(self) -> str
    /// Renders the UI subtree to escaped HTML5 markup.
    pub fn to_html(self) -> str
    /// Counts structural and property differences between `self` and `other`.
    pub fn diff_count(self, other: UiNode) -> i64
}

/// Escapes `&`, `<`, `>`, `"`, and `'` for safe HTML text interpolation.
pub fn escape_html(s: str) -> str {
    __rt.web_escape_html(s)
}

/// Escapes `s` for safe inclusion inside double-quoted HTML attribute values.
pub fn escape_attr(s: str) -> str {
    __rt.web_escape_attr(s)
}

/// Converts heading or title text `s` into a lowercase URL-friendly hyphenated slug.
pub fn slugify(s: str) -> str {
    __rt.web_slugify(s)
}

/// Minifies CSS source `css` by stripping comments and redundant whitespace.
pub fn minify_css(css: str) -> str {
    __rt.web_minify_css(css)
}

/// Highlights Grace source code `code` into semantic `<span class="hl-*">` HTML.
pub fn highlight_grace(code: str) -> str {
    __rt.web_highlight_grace(code)
}

/// Renders CommonMark / GFM Markdown `md` (headings, tables, lists, fenced code, links) to HTML.
pub fn markdown_to_html(md: str) -> str {
    __rt.web_markdown_to_html(md)
}

/// Wraps `body`, inline minified `css`, and `scripts` into a full HTML5 document string.
pub fn document(title: str, desc: str, css: str, body: str, scripts: str) -> str {
    __rt.web_document(title, desc, css, body, scripts)
}

/// Returns the `< 3 KiB` zero-dependency ES module runtime for hydrating `<grace-island>` tags.
pub fn islands_runtime_js() -> str {
    __rt.web_islands_runtime_js()
}

/// Emits a `<grace-island>` mount element with Wasm32 URL, hydration `trigger`, `props`, and SSR fallback HTML.
pub fn island_tag(name: str, wasm_url: str, trigger: str, props: str, ssr_html: str) -> str {
    __rt.web_island_tag(name, wasm_url, trigger, props, ssr_html)
}
