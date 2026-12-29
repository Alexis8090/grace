// compiler/embedded.grace — Self-contained embedded stdlib (30 modules) & native C runtime (7 files).
//
// Embedded at compile time via `include_str(...)` directly into `.rodata`, so the
// self-hosted `grace` binary runs standalone from any directory with zero external files.

use std.str

pub const GRACE_VERSION: str = "0.2.12"

pub fn embedded_std_source(name: str) -> str {
    if str.eq(name, "prelude")     { return include_str("std/prelude.grace") }
    if str.eq(name, "effects")     { return include_str("std/effects.grace") }
    if str.eq(name, "mem")         { return include_str("std/mem.grace") }
    if str.eq(name, "hint")        { return include_str("std/hint.grace") }
    if str.eq(name, "simd")        { return include_str("std/simd.grace") }
    if str.eq(name, "math")        { return include_str("std/math.grace") }
    if str.eq(name, "bits")        { return include_str("std/bits.grace") }
    if str.eq(name, "bytes")       { return include_str("std/bytes.grace") }
    if str.eq(name, "str")         { return include_str("std/str.grace") }
    if str.eq(name, "collections") { return include_str("std/collections.grace") }
    if str.eq(name, "sort")        { return include_str("std/sort.grace") }
    if str.eq(name, "hash")        { return include_str("std/hash.grace") }
    if str.eq(name, "crypto")      { return include_str("std/crypto.grace") }
    if str.eq(name, "enc")         { return include_str("std/enc.grace") }
    if str.eq(name, "json")        { return include_str("std/json.grace") }
    if str.eq(name, "toml")        { return include_str("std/toml.grace") }
    if str.eq(name, "yaml")        { return include_str("std/yaml.grace") }
    if str.eq(name, "io")          { return include_str("std/io.grace") }
    if str.eq(name, "fs")          { return include_str("std/fs.grace") }
    if str.eq(name, "time")        { return include_str("std/time.grace") }
    if str.eq(name, "rand")        { return include_str("std/rand.grace") }
    if str.eq(name, "sync")        { return include_str("std/sync.grace") }
    if str.eq(name, "test")        { return include_str("std/test.grace") }
    if str.eq(name, "web")         { return include_str("std/web.grace") }
    if str.eq(name, "ui")          { return include_str("std/ui.grace") }
    if str.eq(name, "http")        { return include_str("std/http.grace") }
    if str.eq(name, "sys")         { return include_str("std/sys.grace") }
    if str.eq(name, "cli")         { return include_str("std/cli.grace") }
    if str.eq(name, "regex")       { return include_str("std/regex.grace") }
    if str.eq(name, "ann")         { return include_str("std/ann.grace") }
    if str.eq(name, "gguf")        { return include_str("std/gguf.grace") }
    ""
}

pub fn embedded_has_std(name: str) -> bool {
    str.len(embedded_std_source(name)) > 0
}

pub fn embedded_full_runtime_c() -> str {
    var sb = StringBuilder.with_capacity(512000)
    sb.push_str(include_str("runtime/core.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/swisstable.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/sort_crypto_enc.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/text_json_sys.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/web_http.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/sys_cli.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/toml_yaml.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/ui_core.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/ui_gtk4.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/ui_appkit.c"))
    sb.push_byte(10)
    sb.push_str(include_str("runtime/ui_web.c"))
    sb.push_byte(10)
    sb.finish()
}

pub fn embedded_ui_web_host_js() -> str {
    include_str("runtime/ui_web_host.js")
}
