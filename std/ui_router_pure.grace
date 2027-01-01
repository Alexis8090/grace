//! In-memory navigation for Grace headless views and static rendering.
//! A PureRouter owns its history and route manifest. Paths are local to the
//! application. Query strings and fragments are preserved across navigation.

use std.str
use std.url
use std.url.{QueryParams}

struct RouteStack {
    data: Bytes,
    starts: Vec,
}

impl RouteStack {
    fn new() -> RouteStack {
        RouteStack { data: Bytes.new(), starts: Vec.new() }
    }

    fn at(self, i: i64) -> str {
        if i < 0 || i >= self.starts.len() { return "" }
        let start = self.starts[i]
        let end = if i + 1 < self.starts.len() { self.starts[i + 1] } else { self.data.len() }
        self.data.slice_str(start, end - start)
    }

    fn push(mut self, s: str) {
        var data = self.data
        var starts = self.starts
        starts.push(data.len())
        data.push_str(s)
    }

    fn pop(mut self) -> str {
        var data = self.data
        var starts = self.starts
        if starts.len() == 0 { return "" }
        let start = starts.pop()
        let s = data.slice_str(start, data.len() - start)
        data.truncate(start)
        s
    }

    fn clear(mut self) {
        var data = self.data
        var starts = self.starts
        data.clear()
        starts.clear()
    }
}

fn path_end(s: str) -> i64 {
    var i: i64 = 0
    while i < str.len(s) && s[i] != 63 && s[i] != 35 { i += 1 }
    i
}

fn normalized_path(raw: str) -> str {
    let end = path_end(raw)
    var path = StringBuilder.with_capacity(end + 1)
    var i: i64 = 0
    while i < end {
        if raw[i] == 47 { i += 1; continue }
        let start = i
        while i < end && raw[i] != 47 { i += 1 }
        path.push_byte(47)
        path.push_slice(raw, start, i)
    }
    if path.len() == 0 { return "/" }
    let p = url.normalize_path(path.finish())
    if str.eq(p, "/index.html") || str.eq(p, "/") { return "/" }
    if str.ends_with(p, "/index.html") { return str.slice(p, 0, str.len(p) - 11) }
    if str.ends_with(p, "/") { return str.slice(p, 0, str.len(p) - 1) }
    p
}

fn normalized_url(raw: str) -> str {
    let path = normalized_path(raw)
    let end = path_end(raw)
    let n = str.len(raw)
    if end == n { return path }
    let hash = str.find(raw, "#")
    let query_end = if hash < 0 { n } else { hash }
    var full = StringBuilder.with_capacity(n + 1)
    full.push_str(path)
    if query_end > end + 1 { full.push_slice(raw, end, query_end) }
    if hash >= 0 && hash + 1 < n { full.push_slice(raw, hash, n) }
    full.finish()
}

// Match encoded segments. Decode only a successful capture so that %2F
// remains part of a single parameter, and '+' in a path stays literal.
struct PathMatch {
    matched: bool,
    start: i64,
    end: i64,
}

fn match_path(path: str, pattern: str, name: str) -> PathMatch {
    let pat = normalized_path(pattern)
    var result = PathMatch { matched: false, start: 0, end: 0 }
    var p: i64 = 1
    var s: i64 = 1
    let pn = str.len(pat)
    let sn = str.len(path)
    while p < pn {
        if s >= sn { return result }
        var pe = p
        while pe < pn && pat[pe] != 47 { pe += 1 }
        var se = s
        while se < sn && path[se] != 47 { se += 1 }
        let wildcard = pat[p] == 42
        if wildcard || pat[p] == 58 {
            if wildcard {
                if pe != pn { return result }
                se = sn
            } else if pe == p + 1 { return result }
            let key = if pe == p + 1 { "*" } else { str.slice(pat, p + 1, pe) }
            if str.eq(name, key) {
                result.start = s
                result.end = se
            }
        } else if !str.eq(str.slice(pat, p, pe), str.slice(path, s, se)) {
            return result
        }
        p = pe + 1
        s = se + 1
    }
    result.matched = s >= sn
    result
}

/// A local history stack. A push after back discards the forward branch.
/// Replace changes only the current entry, preserving both directions.
pub struct PureRouter {
    past: RouteStack,
    future: RouteStack,
    manifest: RouteStack,
}

impl PureRouter {
    pub fn new(initial_path: str) -> PureRouter {
        var past = RouteStack.new()
        past.push(normalized_url(initial_path))
        PureRouter { past: past, future: RouteStack.new(), manifest: RouteStack.new() }
    }

    pub fn full_path(self) -> str { self.past.at(self.past.starts.len() - 1) }

    pub fn path(self) -> str {
        let s = self.full_path()
        str.slice(s, 0, path_end(s))
    }

    pub fn query_raw(self) -> str {
        let s = self.full_path()
        let q = path_end(s)
        if q == str.len(s) || s[q] != 63 { return "" }
        let hash = str.find(s, "#")
        str.slice(s, q + 1, if hash < 0 { str.len(s) } else { hash })
    }

    /// Decode a query field with form semantics. The first duplicate wins.
    pub fn query(self, key: str) -> str {
        let params = QueryParams.parse(self.query_raw())
        params.get(key)
    }

    pub fn hash(self) -> str {
        let s = self.full_path()
        let hash = str.find(s, "#")
        if hash < 0 { return "" }
        str.slice(s, hash + 1, str.len(s))
    }

    pub fn push(mut self, path: str) {
        var past = self.past
        var future = self.future
        future.clear()
        past.push(normalized_url(path))
    }

    pub fn replace(mut self, path: str) {
        var past = self.past
        let _ = past.pop()
        past.push(normalized_url(path))
    }

    pub fn can_back(self) -> bool { self.past.starts.len() > 1 }
    pub fn can_forward(self) -> bool { self.future.starts.len() > 0 }

    pub fn back(mut self) {
        if !self.can_back() { return }
        var past = self.past
        var future = self.future
        future.push(past.pop())
    }

    pub fn forward(mut self) {
        if !self.can_forward() { return }
        var past = self.past
        var future = self.future
        past.push(future.pop())
    }

    /// Match an exact path, :name segments, or a nonempty terminal *rest.
    pub fn matches(self, pattern: str) -> bool {
        match_path(self.path(), pattern, "").matched
    }

    pub fn param(self, pattern: str, name: str) -> str {
        let path = self.path()
        let m = match_path(path, pattern, name)
        if !m.matched || m.end <= m.start { return "" }
        url.percent_decode(str.slice(path, m.start, m.end))
    }

    /// Register a normalized path once, in insertion order.
    pub fn route(mut self, path: str) {
        let p = normalized_path(path)
        var manifest = self.manifest
        var i: i64 = 0
        while i < manifest.starts.len() {
            if str.eq(manifest.at(i), p) { return }
            i += 1
        }
        manifest.push(p)
    }

    pub fn route_count(self) -> i64 { self.manifest.starts.len() }
    pub fn route_at(self, idx: i64) -> str { self.manifest.at(idx) }
}
