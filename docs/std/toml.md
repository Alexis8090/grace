# `std.toml`

```grace
use std.toml
```

Grace Pure-Grace Zero-Copy SIMD TOML v1.0.0 Parser & Serializer (`std.toml`).

100% pure Grace — zero C TOML runtime, zero per-node `malloc`, zero input copying:
- Compact 16-byte flat-node arena (`CfgNode`, 4 nodes per 64-byte cache line)
- Portable 256-bit `u8x32` hardware SIMD lexing (AVX2 on x86-64, NEON on ARM64)
- Lazy doc-wide open-addressed hash table (0 B overhead for tables <= 16 keys;
  O(1) insert/lookup for large tables up to millions of keys)
- Fast zero-locale IEEE-754 decimal float parser & compact RFC 8259 JSON transcoder
- Streaming `TomlBuilder` with automatic key quoting and string escaping
- `TomlDoc` and `TomlBuilder` are RAII-freed automatically at scope exit.

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/toml.grace)

## Types & Structs

### `TomlDoc` · [L1938](https://github.com/egoist/grace/blob/master/std/toml.grace#L1938)

```grace
pub struct TomlDoc {
    src: str,
    src_len: i64,
    nodes: Vec[CfgNode],
    nums: Vec,
    arena: Bytes,
    ht: Vec,
    valid: i64,
}
```

Parsed zero-copy 16-byte flat-node TOML v1.0.0 document (RAII-freed at scope exit).

### `TomlBuilder` · [L2571](https://github.com/egoist/grace/blob/master/std/toml.grace#L2571)

```grace
pub struct TomlBuilder {
    buf: Bytes,
}
```

Streaming TOML v1.0.0 serializer with automatic key quoting and string escaping (RAII-freed at scope exit).

## Functions

### `parse` · [L2704](https://github.com/egoist/grace/blob/master/std/toml.grace#L2704)

```grace
pub fn parse(s: str) -> TomlDoc
```

Parses TOML string `s` into a zero-copy `TomlDoc` (RAII-freed on scope exit).

### `validate` · [L2709](https://github.com/egoist/grace/blob/master/std/toml.grace#L2709)

```grace
pub fn validate(s: str) -> bool
```

Validates strict TOML v1.0.0 syntax.

### `to_json` · [L2715](https://github.com/egoist/grace/blob/master/std/toml.grace#L2715)

```grace
pub fn to_json(s: str) -> str
```

Parses TOML `s` and converts it directly into compact RFC 8259 JSON.

### `builder` · [L2721](https://github.com/egoist/grace/blob/master/std/toml.grace#L2721)

```grace
pub fn builder() -> TomlBuilder
```

Creates a new streaming `TomlBuilder` (RAII-freed on scope exit).

## Methods

### `TomlDoc.parse` · [L1951](https://github.com/egoist/grace/blob/master/std/toml.grace#L1951)

```grace
pub fn parse(s: str) -> TomlDoc
```

Parses TOML string `s` into a zero-copy flat-node `TomlDoc`.

### `TomlDoc.is_valid` · [L2393](https://github.com/egoist/grace/blob/master/std/toml.grace#L2393)

```grace
pub fn is_valid(self) -> bool
```

Returns `true` if `s` parsed as valid TOML v1.0.0.

### `TomlDoc.len` · [L2396](https://github.com/egoist/grace/blob/master/std/toml.grace#L2396)

```grace
pub fn len(self) -> i64
```

Returns the number of top-level keys/tables in the document.

### `TomlDoc.count_nodes` · [L2402](https://github.com/egoist/grace/blob/master/std/toml.grace#L2402)

```grace
pub fn count_nodes(self) -> i64
```

Returns total number of parsed nodes in the document arena.

### `TomlDoc.has_key` · [L2408](https://github.com/egoist/grace/blob/master/std/toml.grace#L2408)

```grace
pub fn has_key(self, key: str) -> bool
```

Returns `true` if the root table contains `key`.

### `TomlDoc.get_str` · [L2414](https://github.com/egoist/grace/blob/master/std/toml.grace#L2414)

```grace
pub fn get_str(self, key: str) -> str
```

Returns unescaped string (or formatted scalar/datetime) for top-level `key`, or `""`.

### `TomlDoc.get_i64` · [L2424](https://github.com/egoist/grace/blob/master/std/toml.grace#L2424)

```grace
pub fn get_i64(self, key: str) -> i64
```

Returns integer value for top-level `key` (or `0`).

### `TomlDoc.get_f64` · [L2437](https://github.com/egoist/grace/blob/master/std/toml.grace#L2437)

```grace
pub fn get_f64(self, key: str) -> f64
```

Returns floating-point value for top-level `key` (or `0.0`).

### `TomlDoc.get_bool` · [L2449](https://github.com/egoist/grace/blob/master/std/toml.grace#L2449)

```grace
pub fn get_bool(self, key: str) -> bool
```

Returns boolean value for top-level `key`.

### `TomlDoc.has_path` · [L2458](https://github.com/egoist/grace/blob/master/std/toml.grace#L2458)

```grace
pub fn has_path(self, path: str) -> bool
```

Returns `true` if dotted/indexed path (e.g. `"database.ports.0"`) exists.

### `TomlDoc.get_path` · [L2463](https://github.com/egoist/grace/blob/master/std/toml.grace#L2463)

```grace
pub fn get_path(self, path: str) -> str
```

Resolves dotted/indexed path (e.g. `"products.1.name"`) as a string, or `""`.

### `TomlDoc.get_path_i64` · [L2470](https://github.com/egoist/grace/blob/master/std/toml.grace#L2470)

```grace
pub fn get_path_i64(self, path: str) -> i64
```

Resolves dotted/indexed path as an `i64`, or `0`.

### `TomlDoc.get_path_f64` · [L2482](https://github.com/egoist/grace/blob/master/std/toml.grace#L2482)

```grace
pub fn get_path_f64(self, path: str) -> f64
```

Resolves dotted/indexed path as an `f64`, or `0.0`.

### `TomlDoc.get_path_bool` · [L2493](https://github.com/egoist/grace/blob/master/std/toml.grace#L2493)

```grace
pub fn get_path_bool(self, path: str) -> bool
```

Resolves dotted/indexed path as a `bool`.

### `TomlDoc.path_len` · [L2501](https://github.com/egoist/grace/blob/master/std/toml.grace#L2501)

```grace
pub fn path_len(self, path: str) -> i64
```

Returns number of children of the table or array at `path` (or `0`).

### `TomlDoc.path_kind` · [L2508](https://github.com/egoist/grace/blob/master/std/toml.grace#L2508)

```grace
pub fn path_kind(self, path: str) -> i64
```

Returns value kind tag at `path` (`0=null, 1=bool, 2=int, 3=float, 4/5=str, 6=datetime, 7=array, 8=table`, or `-1`).

### `TomlDoc.keys` · [L2515](https://github.com/egoist/grace/blob/master/std/toml.grace#L2515)

```grace
pub fn keys(self) -> StrVec
```

Returns top-level keys of the root table as a `StrVec`.

### `TomlDoc.to_json` · [L2541](https://github.com/egoist/grace/blob/master/std/toml.grace#L2541)

```grace
pub fn to_json(self) -> str
```

Transcodes the parsed TOML document into compact RFC 8259 JSON.

### `TomlBuilder.new` · [L2577](https://github.com/egoist/grace/blob/master/std/toml.grace#L2577)

```grace
pub fn new() -> TomlBuilder
```

Creates a new empty `TomlBuilder`.

### `TomlBuilder.with_capacity` · [L2582](https://github.com/egoist/grace/blob/master/std/toml.grace#L2582)

```grace
pub fn with_capacity(cap: i64) -> TomlBuilder
```

Creates a `TomlBuilder` pre-allocated with `cap` bytes.

### `TomlBuilder.table` · [L2592](https://github.com/egoist/grace/blob/master/std/toml.grace#L2592)

```grace
pub fn table(mut self, name: str)
```

Emits a `[name]` table header.

### `TomlBuilder.array_table` · [L2603](https://github.com/egoist/grace/blob/master/std/toml.grace#L2603)

```grace
pub fn array_table(mut self, name: str)
```

Emits a `[[name]]` array-of-tables header.

### `TomlBuilder.kv_str` · [L2613](https://github.com/egoist/grace/blob/master/std/toml.grace#L2613)

```grace
pub fn kv_str(mut self, k: str, v: str)
```

Emits `k = "v"` with TOML escaping.

### `TomlBuilder.kv_i64` · [L2622](https://github.com/egoist/grace/blob/master/std/toml.grace#L2622)

```grace
pub fn kv_i64(mut self, k: str, v: i64)
```

Emits `k = v` for integer `v`.

### `TomlBuilder.kv_f64` · [L2631](https://github.com/egoist/grace/blob/master/std/toml.grace#L2631)

```grace
pub fn kv_f64(mut self, k: str, v: f64)
```

Emits `k = v` for floating-point `v`.

### `TomlBuilder.kv_bool` · [L2640](https://github.com/egoist/grace/blob/master/std/toml.grace#L2640)

```grace
pub fn kv_bool(mut self, k: str, v: bool)
```

Emits `k = true|false`.

### `TomlBuilder.kv_i64_array` · [L2652](https://github.com/egoist/grace/blob/master/std/toml.grace#L2652)

```grace
pub fn kv_i64_array(mut self, k: str, v: Vec[i64])
```

Emits `k = [a, b, c]` from a `Vec[i64]`.

### `TomlBuilder.kv_str_array` · [L2667](https://github.com/egoist/grace/blob/master/std/toml.grace#L2667)

```grace
pub fn kv_str_array(mut self, k: str, v: StrVec)
```

Emits `k = ["a", "b"]` from a `StrVec`.

### `TomlBuilder.comment` · [L2683](https://github.com/egoist/grace/blob/master/std/toml.grace#L2683)

```grace
pub fn comment(mut self, text: str)
```

Emits a `# text` comment line.

### `TomlBuilder.blank` · [L2692](https://github.com/egoist/grace/blob/master/std/toml.grace#L2692)

```grace
pub fn blank(mut self)
```

Emits a blank separator line.

### `TomlBuilder.finish` · [L2698](https://github.com/egoist/grace/blob/master/std/toml.grace#L2698)

```grace
pub fn finish(self) -> str
```

Returns the serialized TOML string.

