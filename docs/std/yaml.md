# `std.yaml`

```grace
use std.yaml
```

Grace Pure-Grace Zero-Copy SIMD YAML 1.2 Parser & Serializer (`std.yaml`).

100% pure Grace — zero C YAML runtime, zero per-node `malloc`, zero input copying:
- Compact 16-byte flat-node arena (`CfgNode`, 4 nodes per 64-byte cache line)
- Portable 256-bit `u8x32` hardware SIMD lexing (AVX2 on x86-64, NEON on ARM64)
- YAML 1.2 Core Schema scalar typing (null/`~`, bool, dec/hex/oct int, float/`.inf`/`.nan`, strings)
- Full block mappings & sequences, compact nesting (`- key: val`, `- - x`), flow `{...}` / `[...]`,
  literal (`|`, `|-`, `|+`) & folded (`>`, `>-`, `>+`) block scalars, anchors (`&a`), aliases (`*a`),
  merge keys (`<<:`), and multi-document markers (`---` / `...`)
- Lazy last-wins open-addressed hash index (0 B overhead for tables <= 16 keys; O(1) lookup for huge maps)
- Compact RFC 8259 JSON transcoder & streaming `YamlBuilder`
- `YamlDoc` and `YamlBuilder` are RAII-freed automatically at scope exit.

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/yaml.grace)

## Types & Structs

### `YamlDoc` · [L1873](https://github.com/egoist/grace/blob/master/std/yaml.grace#L1873)

```grace
pub struct YamlDoc {
    src: str,
    src_len: i64,
    nodes: Vec[CfgNode],
    nums: Vec,
    arena: Bytes,
    ht: Vec,
    valid: i64,
}
```

Parsed zero-copy 16-byte flat-node YAML 1.2 document (RAII-freed at scope exit).

### `YamlBuilder` · [L2801](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2801)

```grace
pub struct YamlBuilder {
    buf: Bytes,
    indent: i64,
}
```

Streaming YAML 1.2 block serializer with automatic indentation and safe quoting (RAII-freed at scope exit).

## Functions

### `parse` · [L2948](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2948)

```grace
pub fn parse(s: str) -> YamlDoc
```

Parses YAML 1.2 string `s` into a zero-copy `YamlDoc` (RAII-freed on scope exit).

### `validate` · [L2953](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2953)

```grace
pub fn validate(s: str) -> bool
```

Validates YAML 1.2 syntax.

### `to_json` · [L2959](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2959)

```grace
pub fn to_json(s: str) -> str
```

Parses YAML `s` and converts it directly into compact RFC 8259 JSON.

### `builder` · [L2965](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2965)

```grace
pub fn builder() -> YamlBuilder
```

Creates a new streaming `YamlBuilder` (RAII-freed on scope exit).

## Methods

### `YamlDoc.parse` · [L1886](https://github.com/egoist/grace/blob/master/std/yaml.grace#L1886)

```grace
pub fn parse(s: str) -> YamlDoc
```

Parses YAML 1.2 string `s` into a zero-copy flat-node `YamlDoc`.

### `YamlDoc.is_valid` · [L2551](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2551)

```grace
pub fn is_valid(self) -> bool
```

Returns `true` if `s` parsed as valid YAML 1.2.

### `YamlDoc.root_kind` · [L2554](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2554)

```grace
pub fn root_kind(self) -> i64
```

Returns the kind tag of the root value (`0=null, 1=bool, 2=int, 3=float, 4/5=str, 7=seq, 8=map`, or `-1`).

### `YamlDoc.len` · [L2560](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2560)

```grace
pub fn len(self) -> i64
```

Returns the number of entries in a root mapping or elements in a root sequence.

### `YamlDoc.count_nodes` · [L2566](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2566)

```grace
pub fn count_nodes(self) -> i64
```

Returns total number of parsed nodes in the document arena.

### `YamlDoc.has_key` · [L2572](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2572)

```grace
pub fn has_key(self, key: str) -> bool
```

Returns `true` if the root mapping contains `key`.

### `YamlDoc.get_str` · [L2578](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2578)

```grace
pub fn get_str(self, key: str) -> str
```

Returns unescaped string (or formatted scalar) for top-level `key`, or `""`.

### `YamlDoc.get_i64` · [L2588](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2588)

```grace
pub fn get_i64(self, key: str) -> i64
```

Returns integer value for top-level `key` (or `0`).

### `YamlDoc.get_f64` · [L2601](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2601)

```grace
pub fn get_f64(self, key: str) -> f64
```

Returns floating-point value for top-level `key` (or `0.0`).

### `YamlDoc.get_bool` · [L2613](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2613)

```grace
pub fn get_bool(self, key: str) -> bool
```

Returns boolean value for top-level `key`.

### `YamlDoc.has_path` · [L2622](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2622)

```grace
pub fn has_path(self, path: str) -> bool
```

Returns `true` if dotted/indexed path (e.g. `"spec.containers.0.image"`) exists.

### `YamlDoc.get_path` · [L2627](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2627)

```grace
pub fn get_path(self, path: str) -> str
```

Resolves dotted/indexed path as a string, or `""`.

### `YamlDoc.get_path_i64` · [L2634](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2634)

```grace
pub fn get_path_i64(self, path: str) -> i64
```

Resolves dotted/indexed path as an `i64`, or `0`.

### `YamlDoc.get_path_f64` · [L2646](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2646)

```grace
pub fn get_path_f64(self, path: str) -> f64
```

Resolves dotted/indexed path as an `f64`, or `0.0`.

### `YamlDoc.get_path_bool` · [L2657](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2657)

```grace
pub fn get_path_bool(self, path: str) -> bool
```

Resolves dotted/indexed path as a `bool`.

### `YamlDoc.path_len` · [L2665](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2665)

```grace
pub fn path_len(self, path: str) -> i64
```

Returns number of children of the mapping or sequence at `path` (or `0`).

### `YamlDoc.path_kind` · [L2672](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2672)

```grace
pub fn path_kind(self, path: str) -> i64
```

Returns value kind tag at `path` (`0=null, 1=bool, 2=int, 3=float, 4/5=str, 7=seq, 8=map`, or `-1`).

### `YamlDoc.at_i64` · [L2679](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2679)

```grace
pub fn at_i64(self, idx: i64) -> i64
```

Returns integer element `idx` of a root YAML sequence (or `0`).

### `YamlDoc.at_str` · [L2692](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2692)

```grace
pub fn at_str(self, idx: i64) -> str
```

Returns string element `idx` of a root YAML sequence (or `""`).

### `YamlDoc.keys` · [L2700](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2700)

```grace
pub fn keys(self) -> StrVec
```

Returns top-level keys of the root mapping as a `StrVec`.

### `YamlDoc.to_json` · [L2726](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2726)

```grace
pub fn to_json(self) -> str
```

Transcodes the parsed YAML document into compact RFC 8259 JSON.

### `YamlBuilder.new` · [L2808](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2808)

```grace
pub fn new() -> YamlBuilder
```

Creates a new empty `YamlBuilder`.

### `YamlBuilder.with_capacity` · [L2813](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2813)

```grace
pub fn with_capacity(cap: i64) -> YamlBuilder
```

Creates a `YamlBuilder` pre-allocated with `cap` bytes.

### `YamlBuilder.begin_map` · [L2823](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2823)

```grace
pub fn begin_map(mut self, k: str)
```

Begins a nested block mapping under key `k` and increases indentation by 2 spaces.

### `YamlBuilder.end_map` · [L2832](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2832)

```grace
pub fn end_map(mut self)
```

Ends the current nested block mapping and decreases indentation by 2 spaces.

### `YamlBuilder.begin_seq` · [L2837](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2837)

```grace
pub fn begin_seq(mut self, k: str)
```

Begins a nested block sequence under key `k` and increases indentation by 2 spaces.

### `YamlBuilder.end_seq` · [L2846](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2846)

```grace
pub fn end_seq(mut self)
```

Ends the current nested block sequence and decreases indentation by 2 spaces.

### `YamlBuilder.kv_str` · [L2851](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2851)

```grace
pub fn kv_str(mut self, k: str, v: str)
```

Emits `k: v` with automatic YAML quoting when required.

### `YamlBuilder.kv_i64` · [L2861](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2861)

```grace
pub fn kv_i64(mut self, k: str, v: i64)
```

Emits `k: v` for integer `v`.

### `YamlBuilder.kv_f64` · [L2871](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2871)

```grace
pub fn kv_f64(mut self, k: str, v: f64)
```

Emits `k: v` for floating-point `v`.

### `YamlBuilder.kv_bool` · [L2881](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2881)

```grace
pub fn kv_bool(mut self, k: str, v: bool)
```

Emits `k: true|false`.

### `YamlBuilder.kv_null` · [L2894](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2894)

```grace
pub fn kv_null(mut self, k: str)
```

Emits `k: null`.

### `YamlBuilder.item_str` · [L2902](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2902)

```grace
pub fn item_str(mut self, v: str)
```

Emits a `- v` sequence string item.

### `YamlBuilder.item_i64` · [L2911](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2911)

```grace
pub fn item_i64(mut self, v: i64)
```

Emits a `- v` sequence integer item.

### `YamlBuilder.item_bool` · [L2920](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2920)

```grace
pub fn item_bool(mut self, v: bool)
```

Emits a `- true|false` sequence boolean item.

### `YamlBuilder.comment` · [L2932](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2932)

```grace
pub fn comment(mut self, text: str)
```

Emits a `# text` comment line at the current indentation level.

### `YamlBuilder.finish` · [L2942](https://github.com/egoist/grace/blob/master/std/yaml.grace#L2942)

```grace
pub fn finish(self) -> str
```

Returns the serialized YAML string.

