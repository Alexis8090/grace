# `std.log`

```grace
use std.log
```

Grace Structured Logging Suite (`std.log`).

100% pure Grace, zero external dependencies:
- Standard severity levels: `LOG_TRACE` (0) .. `LOG_ERROR` (4), `LOG_OFF` (5).
- Configurable `Logger` supporting plain text, pretty ANSI colorized text
  (`LOG_FMT_TEXT=0`), and compact RFC 8259 JSON lines (`LOG_FMT_JSON=1`).
- ISO-8601 UTC timestamps (`time.format_iso8601`), optional logger component names,
  and fluent zero-overhead structured key-value `LogRecord` builder:
  `logger.info("db ready").kv_str("host", "127.0.0.1").kv_i64("port", 5432).emit()`
- `.format() -> str` produces the exact rendered line without writing to stderr.
- Global default logger convenience functions (`set_level`, `set_json`, `trace`,
  `debug`, `info`, `warn`, `error`).

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/log.grace)

## Types & Structs

### `LogRecord` · [L155](https://github.com/egoist/grace/blob/master/std/log.grace#L155)

```grace
pub struct LogRecord {
    level: i64,
    enabled: bool,
    fmt: i64,
    ansi: bool,
    timestamps: bool,
    ts_sec: i64,
    name: str,
    msg: str,
    kv_buf: Bytes,
}
```

Fluent structured log entry builder returned by `Logger.info(...)` / `log.info(...)`.

### `Logger` · [L295](https://github.com/egoist/grace/blob/master/std/log.grace#L295)

```grace
pub struct Logger {
    pub min_level: i64,
    pub fmt: i64,
    pub ansi: bool,
    pub timestamps: bool,
    pub name: str,
}
```

Configurable structured logger (`LOG_FMT_TEXT` plain/ANSI or `LOG_FMT_JSON`).

## Constants

### `LOG_TRACE` · [L20](https://github.com/egoist/grace/blob/master/std/log.grace#L20)

```grace
pub const LOG_TRACE: i64 = 0
```

### `LOG_DEBUG` · [L21](https://github.com/egoist/grace/blob/master/std/log.grace#L21)

```grace
pub const LOG_DEBUG: i64 = 1
```

### `LOG_INFO` · [L22](https://github.com/egoist/grace/blob/master/std/log.grace#L22)

```grace
pub const LOG_INFO: i64  = 2
```

### `LOG_WARN` · [L23](https://github.com/egoist/grace/blob/master/std/log.grace#L23)

```grace
pub const LOG_WARN: i64  = 3
```

### `LOG_ERROR` · [L24](https://github.com/egoist/grace/blob/master/std/log.grace#L24)

```grace
pub const LOG_ERROR: i64 = 4
```

### `LOG_OFF` · [L25](https://github.com/egoist/grace/blob/master/std/log.grace#L25)

```grace
pub const LOG_OFF: i64   = 5
```

### `LOG_FMT_TEXT` · [L27](https://github.com/egoist/grace/blob/master/std/log.grace#L27)

```grace
pub const LOG_FMT_TEXT: i64 = 0
```

### `LOG_FMT_JSON` · [L28](https://github.com/egoist/grace/blob/master/std/log.grace#L28)

```grace
pub const LOG_FMT_JSON: i64 = 1
```

## Functions

### `level_name` · [L38](https://github.com/egoist/grace/blob/master/std/log.grace#L38)

```grace
pub fn level_name(level: i64) -> str
```

Returns the canonical uppercase name of `level` (`"TRACE"` .. `"ERROR"`, `"OFF"`).

### `parse_level` · [L49](https://github.com/egoist/grace/blob/master/std/log.grace#L49)

```grace
pub fn parse_level(s: str) -> i64
```

Parses a case-insensitive level string (`"trace"`, `"debug"`, `"info"`, `"warn"`,
`"warning"`, `"error"`, `"off"`), defaulting to `LOG_INFO`.

### `set_level` · [L428](https://github.com/egoist/grace/blob/master/std/log.grace#L428)

```grace
pub fn set_level(level: i64)
```

Sets the global default logger minimum level (`LOG_TRACE` .. `LOG_OFF`).

### `get_level` · [L433](https://github.com/egoist/grace/blob/master/std/log.grace#L433)

```grace
pub fn get_level() -> i64
```

Returns the current global default logger minimum level.

### `set_json` · [L438](https://github.com/egoist/grace/blob/master/std/log.grace#L438)

```grace
pub fn set_json(enabled: bool)
```

Enables (`true`) or disables (`false`) compact JSON-lines output on the global logger.

### `is_json` · [L443](https://github.com/egoist/grace/blob/master/std/log.grace#L443)

```grace
pub fn is_json() -> bool
```

Returns `true` if the global logger is configured for JSON output.

### `set_ansi` · [L448](https://github.com/egoist/grace/blob/master/std/log.grace#L448)

```grace
pub fn set_ansi(enabled: bool)
```

Enables or disables ANSI color output on the global logger (text format).

### `set_timestamps` · [L453](https://github.com/egoist/grace/blob/master/std/log.grace#L453)

```grace
pub fn set_timestamps(enabled: bool)
```

Enables or disables ISO-8601 UTC timestamps on the global logger.

### `default_logger` · [L458](https://github.com/egoist/grace/blob/master/std/log.grace#L458)

```grace
pub fn default_logger() -> Logger
```

Returns a `Logger` snapshot matching the current global configuration.

### `trace` · [L469](https://github.com/egoist/grace/blob/master/std/log.grace#L469)

```grace
pub fn trace(msg: str) -> LogRecord
```

Starts a `TRACE` record using the global logger configuration.

### `debug` · [L472](https://github.com/egoist/grace/blob/master/std/log.grace#L472)

```grace
pub fn debug(msg: str) -> LogRecord
```

Starts a `DEBUG` record using the global logger configuration.

### `info` · [L475](https://github.com/egoist/grace/blob/master/std/log.grace#L475)

```grace
pub fn info(msg: str) -> LogRecord
```

Starts an `INFO` record using the global logger configuration.

### `warn` · [L478](https://github.com/egoist/grace/blob/master/std/log.grace#L478)

```grace
pub fn warn(msg: str) -> LogRecord
```

Starts a `WARN` record using the global logger configuration.

### `error` · [L481](https://github.com/egoist/grace/blob/master/std/log.grace#L481)

```grace
pub fn error(msg: str) -> LogRecord
```

Starts an `ERROR` record using the global logger configuration.

## Methods

### `LogRecord.is_enabled` · [L169](https://github.com/egoist/grace/blob/master/std/log.grace#L169)

```grace
pub fn is_enabled(self) -> bool
```

Returns `true` if this record passes the logger's minimum severity threshold.

### `LogRecord.at_timestamp` · [L174](https://github.com/egoist/grace/blob/master/std/log.grace#L174)

```grace
pub fn at_timestamp(take self, unix_sec: i64) -> LogRecord
```

Overrides the record's Unix timestamp (in seconds) — useful for deterministic formatting/tests.

### `LogRecord.kv_str` · [L180](https://github.com/egoist/grace/blob/master/std/log.grace#L180)

```grace
pub fn kv_str(take self, k: str, v: str) -> LogRecord
```

Attaches a string structured field `k = v`.

### `LogRecord.kv_i64` · [L193](https://github.com/egoist/grace/blob/master/std/log.grace#L193)

```grace
pub fn kv_i64(take self, k: str, v: i64) -> LogRecord
```

Attaches a 64-bit integer structured field `k = v`.

### `LogRecord.kv_f64` · [L202](https://github.com/egoist/grace/blob/master/std/log.grace#L202)

```grace
pub fn kv_f64(take self, k: str, v: f64) -> LogRecord
```

Attaches a floating-point structured field `k = v` (encodes non-finite values as `null` in JSON).

### `LogRecord.kv_bool` · [L215](https://github.com/egoist/grace/blob/master/std/log.grace#L215)

```grace
pub fn kv_bool(take self, k: str, v: bool) -> LogRecord
```

Attaches a boolean structured field `k = true|false`.

### `LogRecord.kv_null` · [L224](https://github.com/egoist/grace/blob/master/std/log.grace#L224)

```grace
pub fn kv_null(take self, k: str) -> LogRecord
```

Attaches a `null` structured field `k = null`.

### `LogRecord.format` · [L234](https://github.com/egoist/grace/blob/master/std/log.grace#L234)

```grace
pub fn format(self) -> str
```

Renders this record as a formatted line (`""` if filtered out by min level).
Does not write to stderr, making it ideal for testing or custom sinks.

### `LogRecord.emit` · [L288](https://github.com/egoist/grace/blob/master/std/log.grace#L288)

```grace
pub fn emit(self)
```

Formats and writes this log record to `stderr` (no-op if filtered by min level).

### `Logger.new` · [L305](https://github.com/egoist/grace/blob/master/std/log.grace#L305)

```grace
pub fn new() -> Logger
```

Creates a new logger with default settings (`LOG_INFO`, plain text, ISO-8601 timestamps).

### `Logger.with_level` · [L316](https://github.com/egoist/grace/blob/master/std/log.grace#L316)

```grace
pub fn with_level(level: i64) -> Logger
```

Creates a plain-text logger with explicit minimum severity `level`.

### `Logger.text` · [L327](https://github.com/egoist/grace/blob/master/std/log.grace#L327)

```grace
pub fn text(level: i64) -> Logger
```

Creates a plain-text logger at `level`.

### `Logger.pretty` · [L332](https://github.com/egoist/grace/blob/master/std/log.grace#L332)

```grace
pub fn pretty(level: i64) -> Logger
```

Creates an ANSI-colorized terminal text logger at `level`.

### `Logger.json` · [L343](https://github.com/egoist/grace/blob/master/std/log.grace#L343)

```grace
pub fn json(level: i64) -> Logger
```

Creates a compact RFC 8259 JSON-lines logger at `level`.

### `Logger.named` · [L354](https://github.com/egoist/grace/blob/master/std/log.grace#L354)

```grace
pub fn named(name: str, level: i64) -> Logger
```

Creates a named component logger at `level`.

### `Logger.set_level` · [L365](https://github.com/egoist/grace/blob/master/std/log.grace#L365)

```grace
pub fn set_level(mut self, level: i64)
```

Sets the minimum severity threshold.

### `Logger.set_format` · [L368](https://github.com/egoist/grace/blob/master/std/log.grace#L368)

```grace
pub fn set_format(mut self, fmt: i64)
```

Sets the output format (`LOG_FMT_TEXT` or `LOG_FMT_JSON`).

### `Logger.set_json` · [L371](https://github.com/egoist/grace/blob/master/std/log.grace#L371)

```grace
pub fn set_json(mut self, enabled: bool)
```

Switches between JSON lines (`true`) and human-readable text (`false`).

### `Logger.set_ansi` · [L376](https://github.com/egoist/grace/blob/master/std/log.grace#L376)

```grace
pub fn set_ansi(mut self, enabled: bool)
```

Enables or disables ANSI color sequences in text mode.

### `Logger.set_timestamps` · [L379](https://github.com/egoist/grace/blob/master/std/log.grace#L379)

```grace
pub fn set_timestamps(mut self, enabled: bool)
```

Enables or disables ISO-8601 UTC timestamps.

### `Logger.set_name` · [L382](https://github.com/egoist/grace/blob/master/std/log.grace#L382)

```grace
pub fn set_name(mut self, name: str)
```

Sets the logger component name.

### `Logger.is_enabled` · [L385](https://github.com/egoist/grace/blob/master/std/log.grace#L385)

```grace
pub fn is_enabled(self, level: i64) -> bool
```

Returns `true` if records at `level` will be emitted.

### `Logger.log` · [L390](https://github.com/egoist/grace/blob/master/std/log.grace#L390)

```grace
pub fn log(self, level: i64, msg: str) -> LogRecord
```

Starts building a structured `LogRecord` at `level` with message `msg`.

### `Logger.trace` · [L408](https://github.com/egoist/grace/blob/master/std/log.grace#L408)

```grace
pub fn trace(self, msg: str) -> LogRecord
```

Starts a `TRACE` structured log record.

### `Logger.debug` · [L411](https://github.com/egoist/grace/blob/master/std/log.grace#L411)

```grace
pub fn debug(self, msg: str) -> LogRecord
```

Starts a `DEBUG` structured log record.

### `Logger.info` · [L414](https://github.com/egoist/grace/blob/master/std/log.grace#L414)

```grace
pub fn info(self, msg: str) -> LogRecord
```

Starts an `INFO` structured log record.

### `Logger.warn` · [L417](https://github.com/egoist/grace/blob/master/std/log.grace#L417)

```grace
pub fn warn(self, msg: str) -> LogRecord
```

Starts a `WARN` structured log record.

### `Logger.error` · [L420](https://github.com/egoist/grace/blob/master/std/log.grace#L420)

```grace
pub fn error(self, msg: str) -> LogRecord
```

Starts an `ERROR` structured log record.

