//! In-Memory & Scoped-Directory Filesystem Service Handler (`std.memfs`).
//!
//! Provides Blood-style service substitution and capability attenuation for `std.fs`
//! (`fs.Read` / `fs.Write`) via:
//! - `with MemFs.new() { ... }` / `with fs.memory() { ... }` — pure in-memory virtual FS
//! - `with fs.scoped_dir(root, read_only) { ... }` — attenuated host directory sandbox
//!   rejecting `..` / path escapes and (when `read_only == true`) rejecting all writes.
//! Zero runtime overhead when neither `MemFs` nor `fs.scoped_dir` is used in a program.

use std.str
use std.collections.{Dict}
use std.effects_rt.*

/// In-memory virtual filesystem or attenuated scoped host directory handler.
pub struct MemFs {
    files: Dict,
    scoped_root: str,
    scoped_ro: bool,
}

fn memfs_strip_trailing_slash(p: str) -> str {
    var s = p
    while str.len(s) > 1 && (str.ends_with(s, "/") || str.ends_with(s, "\\")) {
        s = str.slice(s, 0, str.len(s) - 1)
    }
    s
}

fn memfs_canon_segments(path: str, is_abs: bool) -> StrVec {
    var segs = StrVec.new()
    let norm = str.replace_all(path, "\\", "/")
    let parts = str.split(norm, "/")
    var i: i64 = 0
    while i < parts.len() {
        let seg = parts.get(i)
        if str.len(seg) == 0 || str.eq(seg, ".") {
            i += 1
            continue
        }
        if str.eq(seg, "..") {
            if segs.len() == 0 {
                if !is_abs {
                    assert(false, "fs.scoped_dir: path escapes root directory")
                }
            } else {
                let _ = segs.pop()
            }
            i += 1
            continue
        }
        segs.push(seg)
        i += 1
    }
    segs
}

fn memfs_scope_resolve(root: str, path: str) -> str {
    let norm = str.replace_all(path, "\\", "/")
    let n = str.len(norm)
    let is_abs = str.starts_with(norm, "/") ||
        (n >= 3 && str.byte_at(norm, 1) == 58 && str.byte_at(norm, 2) == 47)
    if is_abs {
        let segs = memfs_canon_segments(norm, true)
        var sb = StringBuilder.with_capacity(n + 2)
        if str.starts_with(norm, "/") {
            sb.push_str("/")
        }
        var i: i64 = 0
        while i < segs.len() {
            if i > 0 { sb.push_str("/") }
            sb.push_str(segs.get(i))
            i += 1
        }
        let canon = memfs_strip_trailing_slash(sb.finish())
        let prefix = if str.eq(root, "/") { "/" } else { str.concat(root, "/") }
        if !str.eq(canon, root) && !str.starts_with(canon, prefix) {
            assert(false, "fs.scoped_dir: path escapes root directory")
        }
        return canon
    }
    let rel = memfs_canon_segments(norm, false)
    if rel.len() == 0 { return str.slice(root, 0, str.len(root)) }
    var sb = StringBuilder.with_capacity(str.len(root) + n + 2)
    sb.push_str(root)
    var i: i64 = 0
    while i < rel.len() {
        if !str.eq(root, "/") || i > 0 { sb.push_str("/") }
        sb.push_str(rel.get(i))
        i += 1
    }
    sb.finish()
}

fn memfs_scope_check_write(m: MemFs) {
    if m.scoped_ro {
        assert(false, "fs.scoped_dir: write denied on read-only directory")
    }
}

impl MemFs {
    /// Creates an empty in-memory filesystem.
    pub fn new() -> MemFs {
        MemFs { files: Dict.new(), scoped_root: "", scoped_ro: false }
    }

    /// Creates an attenuated host filesystem handler rooted at `root`.
    /// Relative paths resolve under `root`; any `..` or absolute path outside `root` traps.
    /// When `read_only` is `true`, every write/delete/mkdir/rename operation traps.
    pub fn scoped_dir(root: str, read_only: bool) -> MemFs {
        assert(str.len(root) > 0, "fs.scoped_dir: root path cannot be empty")
        let abs = memfs_strip_trailing_slash(str.replace_all(__rt.fs_abs_path(root), "\\", "/"))
        assert(str.len(abs) > 0, "fs.scoped_dir: invalid root path")
        MemFs { files: Dict.new(), scoped_root: abs, scoped_ro: read_only }
    }

    /// Inserts or overwrites virtual file `path` with UTF-8 `content`.
    pub fn set(mut self, path: str, content: str) {
        var f = self.files
        f.set(path, content)
    }

    /// Alias for `set(path, content)`.
    pub fn write(mut self, path: str, content: str) {
        var f = self.files
        f.set(path, content)
    }

    /// Reads virtual file `path` as an owned string, or `""` if absent.
    pub fn get(self, path: str) -> str {
        if !self.files.contains(path) { return str.slice("", 0, 0) }
        let s = self.files.get(path)
        str.slice(s, 0, str.len(s))
    }

    /// Alias for `get(path)`.
    pub fn read(self, path: str) -> str {
        self.get(path)
    }

    /// Returns `true` if virtual file `path` exists.
    pub fn exists(self, path: str) -> bool {
        self.files.contains(path)
    }

    /// Removes virtual file `path`; returns `true` if it existed.
    pub fn remove(mut self, path: str) -> bool {
        var f = self.files
        f.remove(path)
    }

    /// Returns the number of stored virtual files.
    pub fn len(self) -> i64 {
        self.files.len()
    }

    /// Removes all stored virtual files.
    pub fn clear(mut self) {
        var f = self.files
        f.clear()
    }
}

/// Creates a fresh `MemFs` instance (compiler lowering helper).
pub fn memfs_new() -> MemFs {
    MemFs.new()
}

/// Creates a read-only attenuated host directory handler (requires `fs.Read`).
pub fn memfs_scoped_dir_ro(root: str) -> MemFs with fs.Read {
    MemFs.scoped_dir(root, true)
}

/// Creates a read/write or dynamically-ro attenuated host directory handler (requires `fs.Read + fs.Write`).
pub fn memfs_scoped_dir(root: str, read_only: bool) -> MemFs with fs.Read + fs.Write {
    MemFs.scoped_dir(root, read_only)
}

/// Installs `mfs` as the active thread-local filesystem override; returns previous handle.
pub fn memfs_push(mfs: MemFs) -> i64 {
    eff_rt_memfs_push(mfs as i64)
}

/// Restores the previous thread-local filesystem override.
pub fn memfs_pop(prev: i64) {
    eff_rt_memfs_pop(prev)
}

/// Returns `true` if a `MemFs` or `fs.scoped_dir` scope is currently active on this thread.
pub fn memfs_is_active() -> bool {
    eff_rt_memfs_get() != 0
}

fn memfs_current() -> MemFs {
    eff_rt_memfs_get() as MemFs
}

/// Intercepted `fs.read_text` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_read_text(path: str) -> str {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_read_text(memfs_scope_resolve(m.scoped_root, path))
    }
    m.get(path)
}

/// Intercepted `fs.write_text` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_write_text(path: str, content: str) -> bool {
    var m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        return __rt.fs_write_text(memfs_scope_resolve(m.scoped_root, path), content)
    }
    m.set(path, content)
    true
}

/// Intercepted `fs.append_text` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_append_text(path: str, content: str) -> bool {
    var m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        return __rt.fs_append_text(memfs_scope_resolve(m.scoped_root, path), content)
    }
    let prev = m.get(path)
    m.set(path, str.concat(prev, content))
    true
}

/// Intercepted `fs.exists` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_exists(path: str) -> bool {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_exists(memfs_scope_resolve(m.scoped_root, path))
    }
    m.exists(path)
}

/// Intercepted `fs.is_file` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_is_file(path: str) -> bool {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_is_file(memfs_scope_resolve(m.scoped_root, path))
    }
    m.exists(path)
}

/// Intercepted `fs.is_dir` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_is_dir(path: str) -> bool {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_is_dir(memfs_scope_resolve(m.scoped_root, path))
    }
    false
}

/// Intercepted `fs.file_size` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_file_size(path: str) -> i64 {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_file_size(memfs_scope_resolve(m.scoped_root, path))
    }
    if !m.exists(path) { return -1 }
    str.len(m.get(path))
}

/// Intercepted `fs.remove` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_remove(path: str) -> bool {
    var m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        return __rt.fs_remove(memfs_scope_resolve(m.scoped_root, path))
    }
    m.remove(path)
}

/// Intercepted `fs.remove_all` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_remove_all(path: str) -> bool {
    var m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        return __rt.fs_remove_all(memfs_scope_resolve(m.scoped_root, path))
    }
    m.remove(path)
}

/// Intercepted `fs.mkdir_all` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_mkdir_all(path: str) -> bool {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        return __rt.fs_mkdir_all(memfs_scope_resolve(m.scoped_root, path))
    }
    true
}

/// Intercepted `fs.read_lines` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_read_lines(path: str) -> StrVec {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_read_lines(memfs_scope_resolve(m.scoped_root, path))
    }
    str.lines(m.get(path))
}

/// Intercepted `fs.read_bytes` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_read_bytes(path: str) -> Bytes {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_read_bytes(memfs_scope_resolve(m.scoped_root, path))
    }
    Bytes.from_str(m.get(path))
}

/// Intercepted `fs.read_head` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_read_head(path: str, max_bytes: i64) -> Bytes {
    if max_bytes <= 0 { return Bytes.new() }
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_read_head(memfs_scope_resolve(m.scoped_root, path), max_bytes)
    }
    let s = m.get(path)
    let n = str.len(s)
    let take_n = if n < max_bytes { n } else { max_bytes }
    Bytes.from_str(str.slice(s, 0, take_n))
}

/// Intercepted `fs.write_bytes` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_write_bytes(path: str, content: Bytes) -> bool {
    var m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        return __rt.fs_write_bytes(memfs_scope_resolve(m.scoped_root, path), content)
    }
    m.set(path, content.to_str())
    true
}

/// Intercepted `fs.copy_file` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_copy_file(src: str, dst: str) -> bool {
    var m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        let rsrc = memfs_scope_resolve(m.scoped_root, src)
        let rdst = memfs_scope_resolve(m.scoped_root, dst)
        return __rt.fs_copy_file(rsrc, rdst)
    }
    if !m.exists(src) { return false }
    let data = m.get(src)
    m.set(dst, data)
    true
}

/// Intercepted `fs.rename` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_rename(from: str, to: str) -> bool {
    var m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        memfs_scope_check_write(m)
        let rfrom = memfs_scope_resolve(m.scoped_root, from)
        let rto = memfs_scope_resolve(m.scoped_root, to)
        return __rt.fs_rename(rfrom, rto)
    }
    if !m.exists(from) { return false }
    let data = m.get(from)
    m.set(to, data)
    let _ = m.remove(from)
    true
}

/// Intercepted `fs.list_dir` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_list_dir(path: str) -> StrVec {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_list_dir(memfs_scope_resolve(m.scoped_root, path))
    }
    StrVec.new()
}

/// Intercepted `fs.walk_dir` when `MemFs` or `fs.scoped_dir` is active.
pub fn memfs_walk_dir(root: str) -> StrVec {
    let m = memfs_current()
    if str.len(m.scoped_root) > 0 {
        return __rt.fs_walk_dir(memfs_scope_resolve(m.scoped_root, root))
    }
    StrVec.new()
}
