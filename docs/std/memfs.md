# `std.memfs`

```grace
use std.memfs
```

In-Memory & Scoped-Directory Filesystem Service Handler (`std.memfs`).

Provides Blood-style service substitution and capability attenuation for `std.fs`
(`fs.Read` / `fs.Write`) via:
- `with MemFs.new() { ... }` / `with fs.memory() { ... }` — pure in-memory virtual FS
- `with fs.scoped_dir(root, read_only) { ... }` — attenuated host directory sandbox
  rejecting `..` / path escapes and (when `read_only == true`) rejecting all writes.
Zero runtime overhead when neither `MemFs` nor `fs.scoped_dir` is used in a program.

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/memfs.grace)

## Types & Structs

### `MemFs` · [L15](https://github.com/egoist/grace/blob/master/std/memfs.grace#L15)

```grace
pub struct MemFs {
    files: Dict,
    scoped_root: str,
    scoped_ro: bool,
}
```

In-memory virtual filesystem or attenuated scoped host directory handler.

## Functions

### `memfs_new` · [L164](https://github.com/egoist/grace/blob/master/std/memfs.grace#L164)

```grace
pub fn memfs_new() -> MemFs
```

Creates a fresh `MemFs` instance (compiler lowering helper).

### `memfs_scoped_dir_ro` · [L169](https://github.com/egoist/grace/blob/master/std/memfs.grace#L169)

```grace
pub fn memfs_scoped_dir_ro(root: str) -> MemFs with fs.Read
```

**Effects:** `with fs.Read`

Creates a read-only attenuated host directory handler (requires `fs.Read`).

### `memfs_scoped_dir` · [L174](https://github.com/egoist/grace/blob/master/std/memfs.grace#L174)

```grace
pub fn memfs_scoped_dir(root: str, read_only: bool) -> MemFs with fs.Read + fs.Write
```

**Effects:** `with fs.Read + fs.Write`

Creates a read/write or dynamically-ro attenuated host directory handler (requires `fs.Read + fs.Write`).

### `memfs_push` · [L179](https://github.com/egoist/grace/blob/master/std/memfs.grace#L179)

```grace
pub fn memfs_push(mfs: MemFs) -> i64
```

Installs `mfs` as the active thread-local filesystem override; returns previous handle.

### `memfs_pop` · [L184](https://github.com/egoist/grace/blob/master/std/memfs.grace#L184)

```grace
pub fn memfs_pop(prev: i64)
```

Restores the previous thread-local filesystem override.

### `memfs_is_active` · [L189](https://github.com/egoist/grace/blob/master/std/memfs.grace#L189)

```grace
pub fn memfs_is_active() -> bool
```

Returns `true` if a `MemFs` or `fs.scoped_dir` scope is currently active on this thread.

### `memfs_read_text` · [L198](https://github.com/egoist/grace/blob/master/std/memfs.grace#L198)

```grace
pub fn memfs_read_text(path: str) -> str
```

Intercepted `fs.read_text` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_write_text` · [L207](https://github.com/egoist/grace/blob/master/std/memfs.grace#L207)

```grace
pub fn memfs_write_text(path: str, content: str) -> bool
```

Intercepted `fs.write_text` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_append_text` · [L218](https://github.com/egoist/grace/blob/master/std/memfs.grace#L218)

```grace
pub fn memfs_append_text(path: str, content: str) -> bool
```

Intercepted `fs.append_text` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_exists` · [L230](https://github.com/egoist/grace/blob/master/std/memfs.grace#L230)

```grace
pub fn memfs_exists(path: str) -> bool
```

Intercepted `fs.exists` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_is_file` · [L239](https://github.com/egoist/grace/blob/master/std/memfs.grace#L239)

```grace
pub fn memfs_is_file(path: str) -> bool
```

Intercepted `fs.is_file` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_is_dir` · [L248](https://github.com/egoist/grace/blob/master/std/memfs.grace#L248)

```grace
pub fn memfs_is_dir(path: str) -> bool
```

Intercepted `fs.is_dir` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_file_size` · [L257](https://github.com/egoist/grace/blob/master/std/memfs.grace#L257)

```grace
pub fn memfs_file_size(path: str) -> i64
```

Intercepted `fs.file_size` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_remove` · [L267](https://github.com/egoist/grace/blob/master/std/memfs.grace#L267)

```grace
pub fn memfs_remove(path: str) -> bool
```

Intercepted `fs.remove` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_remove_all` · [L277](https://github.com/egoist/grace/blob/master/std/memfs.grace#L277)

```grace
pub fn memfs_remove_all(path: str) -> bool
```

Intercepted `fs.remove_all` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_mkdir_all` · [L287](https://github.com/egoist/grace/blob/master/std/memfs.grace#L287)

```grace
pub fn memfs_mkdir_all(path: str) -> bool
```

Intercepted `fs.mkdir_all` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_read_lines` · [L297](https://github.com/egoist/grace/blob/master/std/memfs.grace#L297)

```grace
pub fn memfs_read_lines(path: str) -> StrVec
```

Intercepted `fs.read_lines` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_read_bytes` · [L306](https://github.com/egoist/grace/blob/master/std/memfs.grace#L306)

```grace
pub fn memfs_read_bytes(path: str) -> Bytes
```

Intercepted `fs.read_bytes` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_read_head` · [L315](https://github.com/egoist/grace/blob/master/std/memfs.grace#L315)

```grace
pub fn memfs_read_head(path: str, max_bytes: i64) -> Bytes
```

Intercepted `fs.read_head` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_write_bytes` · [L328](https://github.com/egoist/grace/blob/master/std/memfs.grace#L328)

```grace
pub fn memfs_write_bytes(path: str, content: Bytes) -> bool
```

Intercepted `fs.write_bytes` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_copy_file` · [L339](https://github.com/egoist/grace/blob/master/std/memfs.grace#L339)

```grace
pub fn memfs_copy_file(src: str, dst: str) -> bool
```

Intercepted `fs.copy_file` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_rename` · [L354](https://github.com/egoist/grace/blob/master/std/memfs.grace#L354)

```grace
pub fn memfs_rename(from: str, to: str) -> bool
```

Intercepted `fs.rename` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_list_dir` · [L370](https://github.com/egoist/grace/blob/master/std/memfs.grace#L370)

```grace
pub fn memfs_list_dir(path: str) -> StrVec
```

Intercepted `fs.list_dir` when `MemFs` or `fs.scoped_dir` is active.

### `memfs_walk_dir` · [L379](https://github.com/egoist/grace/blob/master/std/memfs.grace#L379)

```grace
pub fn memfs_walk_dir(root: str) -> StrVec
```

Intercepted `fs.walk_dir` when `MemFs` or `fs.scoped_dir` is active.

## Methods

### `MemFs.new` · [L102](https://github.com/egoist/grace/blob/master/std/memfs.grace#L102)

```grace
pub fn new() -> MemFs
```

Creates an empty in-memory filesystem.

### `MemFs.scoped_dir` · [L109](https://github.com/egoist/grace/blob/master/std/memfs.grace#L109)

```grace
pub fn scoped_dir(root: str, read_only: bool) -> MemFs
```

Creates an attenuated host filesystem handler rooted at `root`.
Relative paths resolve under `root`; any `..` or absolute path outside `root` traps.
When `read_only` is `true`, every write/delete/mkdir/rename operation traps.

### `MemFs.set` · [L117](https://github.com/egoist/grace/blob/master/std/memfs.grace#L117)

```grace
pub fn set(mut self, path: str, content: str)
```

Inserts or overwrites virtual file `path` with UTF-8 `content`.

### `MemFs.write` · [L123](https://github.com/egoist/grace/blob/master/std/memfs.grace#L123)

```grace
pub fn write(mut self, path: str, content: str)
```

Alias for `set(path, content)`.

### `MemFs.get` · [L129](https://github.com/egoist/grace/blob/master/std/memfs.grace#L129)

```grace
pub fn get(self, path: str) -> str
```

Reads virtual file `path` as an owned string, or `""` if absent.

### `MemFs.read` · [L136](https://github.com/egoist/grace/blob/master/std/memfs.grace#L136)

```grace
pub fn read(self, path: str) -> str
```

Alias for `get(path)`.

### `MemFs.exists` · [L141](https://github.com/egoist/grace/blob/master/std/memfs.grace#L141)

```grace
pub fn exists(self, path: str) -> bool
```

Returns `true` if virtual file `path` exists.

### `MemFs.remove` · [L146](https://github.com/egoist/grace/blob/master/std/memfs.grace#L146)

```grace
pub fn remove(mut self, path: str) -> bool
```

Removes virtual file `path`; returns `true` if it existed.

### `MemFs.len` · [L152](https://github.com/egoist/grace/blob/master/std/memfs.grace#L152)

```grace
pub fn len(self) -> i64
```

Returns the number of stored virtual files.

### `MemFs.clear` · [L157](https://github.com/egoist/grace/blob/master/std/memfs.grace#L157)

```grace
pub fn clear(mut self)
```

Removes all stored virtual files.

