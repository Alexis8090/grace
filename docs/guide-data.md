# Guide: Data Formats (JSON, TOML, YAML) & SIMD Stdlib

Grace embeds its JSON, TOML and YAML parsers and builders in the standard library. They share dotted-path queries and typed accessors. Each parser stores nodes in contiguous buffers and uses `u8x32` operations to scan common byte sequences.

TOML and YAML documents refer to the source string for unescaped text. Keep that string alive while querying the document. JSON documents own a copy of the input bytes. All three formats use additional storage when needed for decoded values or indexes.

## 1. TOML v1.0.0 (`std.toml`)

Use `TomlDoc` and `TomlBuilder` from [std.toml](../std/toml.html) for configuration files and manifests. The parser uses 16-byte nodes and builds a hash index for larger tables. You can check validity, query nested fields and convert a document to JSON.

```grace
use std.toml
use std.toml.{TomlDoc, TomlBuilder}
use std.str

fn main() -> i64 {
    let raw = """
title = "Grace Service"
ports = [8080, 8443]

[database]
host = "127.0.0.1"
max_conns = 64
tls = true

[[routes]]
path = "/health"
[[routes]]
path = "/api"
"""

    let doc = TomlDoc.parse(raw)
    assert doc.is_valid()
    assert doc.get_str("title") == "Grace Service"
    assert doc.get_path("database.host") == "127.0.0.1"
    assert doc.get_path_i64("database.max_conns") == 64
    assert doc.get_path_bool("database.tls")
    assert doc.path_len("routes") == 2
    assert doc.get_path("routes.1.path") == "/api"

    // Transcode directly to RFC 8259 JSON
    assert doc.to_json().contains("\"max_conns\":64")

    // Strict validation catches duplicate keys, bad numbers, or mutating inline tables
    assert !toml.validate("a = 1\na = 2\n")

    // Build TOML cleanly with TomlBuilder
    var tb = TomlBuilder.new()
    tb.comment("Generated config")
    tb.kv_str("name", "grace")
    tb.table("server")
    tb.kv_i64("port", 3000)
    let emitted = tb.finish()
    assert TomlDoc.parse(emitted).get_path_i64("server.port") == 3000
    0
}
```

## 2. YAML 1.2 (`std.yaml`)

[std.yaml](../std/yaml.html) provides `YamlDoc` and `YamlBuilder`. The parser supports block and flow collections, literal and folded block scalars, anchors (`&base`), aliases (`*base`) and merge keys (`<<: *base`). The builder quotes ambiguous string values.

```grace
use std.yaml
use std.yaml.{YamlDoc, YamlBuilder}
use std.str

fn main() -> i64 {
    let raw = """
defaults: &base
  retries: 3
  timeout: 1.5
  tls: true

service:
  <<: *base
  name: grace-api
  retries: 5
  ports: [8080, 9090]
"""

    let doc = YamlDoc.parse(raw)
    assert doc.is_valid()
    assert doc.get_path("service.name") == "grace-api"
    assert doc.get_path_i64("service.retries") == 5   // overrides anchor default
    assert doc.get_path_bool("service.tls")           // inherited via `<<: *base`
    assert doc.get_path_i64("service.ports.1") == 9090
    assert doc.to_json().contains("\"grace-api\"")

    // Streaming YamlBuilder auto-quotes ambiguous scalars like `"true"`
    var yb = YamlBuilder.new()
    yb.kv_str("app", "grace")
    yb.begin_seq("tags")
    yb.item_str("fast")
    yb.item_str("safe")
    yb.end_seq()
    let out = yb.finish()
    assert yaml.parse(out).get_path("tags.1") == "safe"
    0
}
```

## 3. RFC 8259 JSON (`std.json`)

Use `JsonDoc` and `JsonBuilder` from [std.json](../std/json.html). The parser stores its structural tape in 8-byte entries. The module also supports validation, minification and escaped JSON generation.

JSON text must be UTF-8. `json.parse` and `json.validate` reject text that is not, and `JsonBuilder` writes U+FFFD for each invalid byte in a key or string value. `kv_raw` and `push_raw` copy their input unchecked. To convert bytes from a file, socket or child process yourself, use `bytes.to_str_checked(b)`, which returns `Option[str]`, or `b.to_str_lossy()`.

```grace
use std.json
use std.json.{JsonDoc, JsonBuilder}
use std.str

fn main() -> i64 {
    var jb = JsonBuilder.new()
    jb.begin_obj()
    jb.kv_str("lang", "Grace")
    jb.kv_i64("version", 1)
    jb.key("features")
    jb.begin_arr()
    jb.push_str("comptime")
    jb.push_str("dbm")
    jb.push_str("effects")
    jb.end_arr()
    jb.end_obj()

    let payload = jb.finish()
    assert json.validate(payload)

    let doc = JsonDoc.parse(payload)
    assert doc.is_valid()
    assert doc.get_str("lang") == "Grace"
    assert doc.get_i64("version") == 1
    assert doc.get_path("features.0") == "comptime"
    0
}
```

## 4. Systems standard library

The standard library combines algorithms written in Grace with compiler intrinsics for operations such as rotations, population counts and atomic updates. The machine instructions depend on the target.

| Module | Key types and APIs | Implementation |
|---|---|---|
| [std.collections](../std/collections.html) | `HashMap`, `SecureMap`, `HashSet`, `StrMap`, `Dict`, `Deque`, `BinaryHeap` | SwissTable maps and sets probe groups of 16 control bytes. `Dict` uses open addressing. |
| [std.sort](../std/sort.html) | `sort.asc`, `sort.desc`, `sort.nth_element`, `sort.binary_search` | Integer sorting combines pattern-defeating quicksort with radix sorting for larger inputs. |
| [std.crypto](../std/crypto.html) | `crypto.sha256_str`, `crypto.hmac_sha256_str`, `crypto.chacha20_xor`, `crypto.ct_eq_str` | Grace implementations of hashes, authentication and encryption primitives |
| [std.hash](../std/hash.html) | `hash.crc32c_str`, `hash.wyhash_bytes`, `hash.siphash13_bytes`, `hash.fnv1a_bytes` | CRC-32C intrinsics, WyHash, SipHash-1-3 and FNV-1a |
| [std.enc](../std/enc.html) | `enc.base64_encode_str`, `enc.base64_decode`, `enc.base64url_encode_bytes`, `enc.hex_decode` | Hexadecimal, Base64, Base64URL and Base32 codecs |
| [std.bits](../std/bits.html) and [std.math](../std/math.html) | `BitSet`, `popcnt`, `clz`, `ctz`, `rotl`, `rotr` | Bit manipulation and numeric operations |
| [std.sync](../std/sync.html) | `AtomicI64` with `load`, `store`, `fetch_add`, `fetch_sub` and `cas` | Atomic operations lowered by the native backend |

```grace
use std.crypto
use std.hash
use std.enc
use std.sort
use std.collections.{HashMap, BinaryHeap}

fn main() -> i64 {
    // Hashing, checksums and encoding
    let digest = crypto.sha256_str("grace")
    assert digest.len() == 64
    assert hash.crc32c_str("123456789") == 0xE3069283

    let b64 = enc.base64_encode_str("zero-gc")
    assert b64 == "emVyby1nYw=="

    // Map updates, integer sorting and a priority queue
    var m = HashMap.new()
    m[1] = 40
    m[1] += 2
    assert m[1] == 42

    var xs = Vec.new()
    xs.push(30); xs.push(10); xs.push(20)
    sort.asc(mut xs)
    assert xs[0] == 10 && xs[2] == 30

    var h = BinaryHeap.new()
    h.push(5); h.push(42); h.push(12)
    assert h.pop() == 42
    0
}
```

Browse the [standard library overview](../stdlib.html) and the [searchable API reference](../std/index.html) for more functions and signatures.
