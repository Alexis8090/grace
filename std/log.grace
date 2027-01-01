//! Grace Structured Logging Suite (`std.log`).
//!
//! 100% pure Grace, zero external dependencies:
//! - Standard severity levels: `LOG_TRACE` (0) .. `LOG_ERROR` (4), `LOG_OFF` (5).
//! - Configurable `Logger` supporting plain text, pretty ANSI colorized text
//!   (`LOG_FMT_TEXT=0`), and compact RFC 8259 JSON lines (`LOG_FMT_JSON=1`).
//! - ISO-8601 UTC timestamps (`time.format_iso8601`), optional logger component names,
//!   and fluent zero-overhead structured key-value `LogRecord` builder:
//!   `logger.info("db ready").kv_str("host", "127.0.0.1").kv_i64("port", 5432).emit()`
//! - `.format() -> str` produces the exact rendered line without writing to stderr.
//! - Global default logger convenience functions (`set_level`, `set_json`, `trace`,
//!   `debug`, `info`, `warn`, `error`).

use std.str
use std.bits
use std.math
use std.time
use std.io

pub const LOG_TRACE: i64 = 0
pub const LOG_DEBUG: i64 = 1
pub const LOG_INFO: i64  = 2
pub const LOG_WARN: i64  = 3
pub const LOG_ERROR: i64 = 4
pub const LOG_OFF: i64   = 5

pub const LOG_FMT_TEXT: i64 = 0
pub const LOG_FMT_JSON: i64 = 1

const LOG_HEX: str = "0123456789abcdef"

static mut g_log_level: i64 = 2 // LOG_INFO
static mut g_log_fmt: i64   = 0 // LOG_FMT_TEXT
static mut g_log_ansi: i64  = 0 // plain by default
static mut g_log_ts: i64    = 1 // ISO-8601 timestamps enabled

/// Returns the canonical uppercase name of `level` (`"TRACE"` .. `"ERROR"`, `"OFF"`).
pub fn level_name(level: i64) -> str {
    if level <= LOG_TRACE { return "TRACE" }
    if level == LOG_DEBUG { return "DEBUG" }
    if level == LOG_INFO  { return "INFO" }
    if level == LOG_WARN  { return "WARN" }
    if level == LOG_ERROR { return "ERROR" }
    "OFF"
}

/// Parses a case-insensitive level string (`"trace"`, `"debug"`, `"info"`, `"warn"`,
/// `"warning"`, `"error"`, `"off"`), defaulting to `LOG_INFO`.
pub fn parse_level(s: str) -> i64 {
    let low = str.to_lower(str.trim(s))
    if str.eq(low, "trace") { return LOG_TRACE }
    if str.eq(low, "debug") { return LOG_DEBUG }
    if str.eq(low, "info")  { return LOG_INFO }
    if str.eq(low, "warn") || str.eq(low, "warning") { return LOG_WARN }
    if str.eq(low, "error") || str.eq(low, "err") { return LOG_ERROR }
    if str.eq(low, "off") || str.eq(low, "none") { return LOG_OFF }
    LOG_INFO
}

fn log_level_padded(level: i64) -> str {
    if level <= LOG_TRACE { return "TRACE" }
    if level == LOG_DEBUG { return "DEBUG" }
    if level == LOG_INFO  { return "INFO " }
    if level == LOG_WARN  { return "WARN " }
    if level == LOG_ERROR { return "ERROR" }
    "OFF  "
}

fn log_level_ansi_code(level: i64) -> str {
    if level <= LOG_TRACE { return "\x1b[90m" }   // bright black / gray
    if level == LOG_DEBUG { return "\x1b[36m" }   // cyan
    if level == LOG_INFO  { return "\x1b[32m" }   // green
    if level == LOG_WARN  { return "\x1b[33m" }   // yellow
    if level == LOG_ERROR { return "\x1b[1;31m" } // bold red
    "\x1b[0m"
}

@inline
fn log_is_finite_f64(v: f64) -> bool {
    let exp = bits.lshr(math.f64_to_bits(v), 52) & 2047
    exp != 2047
}

fn log_push_json_str(mut out: Bytes, s: str) {
    if !str.is_valid_utf8(s) {
        log_push_json_str(mut out, Bytes.from_str(s).to_str_lossy())
        return
    }
    out.push(34) // '"'
    let n = str.len(s)
    var i: i64 = 0
    while i < n {
        let c = s[i]
        if c == 34 {
            out.push(92); out.push(34) // \"
        } else if c == 92 {
            out.push(92); out.push(92) // \\
        } else if c == 8 {
            out.push(92); out.push(98) // \b
        } else if c == 12 {
            out.push(92); out.push(102) // \f
        } else if c == 10 {
            out.push(92); out.push(110) // \n
        } else if c == 13 {
            out.push(92); out.push(114) // \r
        } else if c == 9 {
            out.push(92); out.push(116) // \t
        } else if c < 32 {
            out.push(92); out.push(117); out.push(48); out.push(48) // \u00
            out.push(LOG_HEX[(c >> 4) & 15])
            out.push(LOG_HEX[c & 15])
        } else {
            out.push(c)
        }
        i += 1
    }
    out.push(34) // '"'
}

fn log_text_needs_quote(s: str) -> bool {
    let n = str.len(s)
    if n == 0 { return true }
    var i: i64 = 0
    while i < n {
        let c = s[i]
        if c <= 32 || c == 34 || c == 61 || c == 92 { return true }
        i += 1
    }
    false
}

fn log_push_text_val(mut out: Bytes, s: str) {
    if !log_text_needs_quote(s) {
        out.push_str(s)
    } else {
        log_push_json_str(mut out, s)
    }
}

fn log_push_kv_prefix(mut out: Bytes, fmt: i64, ansi: bool, k: str) {
    if fmt == LOG_FMT_JSON {
        out.push(44) // ','
        log_push_json_str(mut out, k)
        out.push(58) // ':'
    } else {
        out.push(32) // ' '
        if ansi { out.push_str("\x1b[2m") }
        out.push_str(k)
        out.push(61) // '='
        if ansi { out.push_str("\x1b[0m") }
    }
}

/// Fluent structured log entry builder returned by `Logger.info(...)` / `log.info(...)`.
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

impl LogRecord {
    /// Returns `true` if this record passes the logger's minimum severity threshold.
    pub fn is_enabled(self) -> bool {
        self.enabled
    }

    /// Overrides the record's Unix timestamp (in seconds) — useful for deterministic formatting/tests.
    pub fn at_timestamp(take self, unix_sec: i64) -> LogRecord {
        self.ts_sec = unix_sec
        self
    }

    /// Attaches a string structured field `k = v`.
    pub fn kv_str(take self, k: str, v: str) -> LogRecord {
        if !self.enabled { return self }
        var b = self.kv_buf
        log_push_kv_prefix(mut b, self.fmt, self.ansi, k)
        if self.fmt == LOG_FMT_JSON {
            log_push_json_str(mut b, v)
        } else {
            log_push_text_val(mut b, v)
        }
        self
    }

    /// Attaches a 64-bit integer structured field `k = v`.
    pub fn kv_i64(take self, k: str, v: i64) -> LogRecord {
        if !self.enabled { return self }
        var b = self.kv_buf
        log_push_kv_prefix(mut b, self.fmt, self.ansi, k)
        b.push_str(str.from_i64(v))
        self
    }

    /// Attaches a floating-point structured field `k = v` (encodes non-finite values as `null` in JSON).
    pub fn kv_f64(take self, k: str, v: f64) -> LogRecord {
        if !self.enabled { return self }
        var b = self.kv_buf
        log_push_kv_prefix(mut b, self.fmt, self.ansi, k)
        if self.fmt == LOG_FMT_JSON && !log_is_finite_f64(v) {
            b.push_str("null")
        } else {
            b.push_str(str.from_f64(v, -1))
        }
        self
    }

    /// Attaches a boolean structured field `k = true|false`.
    pub fn kv_bool(take self, k: str, v: bool) -> LogRecord {
        if !self.enabled { return self }
        var b = self.kv_buf
        log_push_kv_prefix(mut b, self.fmt, self.ansi, k)
        if v { b.push_str("true") } else { b.push_str("false") }
        self
    }

    /// Attaches a `null` structured field `k = null`.
    pub fn kv_null(take self, k: str) -> LogRecord {
        if !self.enabled { return self }
        var b = self.kv_buf
        log_push_kv_prefix(mut b, self.fmt, self.ansi, k)
        b.push_str("null")
        self
    }

    /// Renders this record as a formatted line (`""` if filtered out by min level).
    /// Does not write to stderr, making it ideal for testing or custom sinks.
    pub fn format(self) -> str {
        if !self.enabled { return "" }
        var out = Bytes.with_capacity(96 + str.len(self.msg) + self.kv_buf.len())
        if self.fmt == LOG_FMT_JSON {
            out.push(123) // '{'
            var first = true
            if self.timestamps {
                out.push_str("\"ts\":")
                log_push_json_str(mut out, time.format_iso8601(self.ts_sec))
                first = false
            }
            if !first { out.push(44) }
            out.push_str("\"level\":")
            log_push_json_str(mut out, level_name(self.level))
            if str.len(self.name) > 0 {
                out.push_str(",\"logger\":")
                log_push_json_str(mut out, self.name)
            }
            out.push_str(",\"msg\":")
            log_push_json_str(mut out, self.msg)
            if self.kv_buf.len() > 0 {
                out.push_bytes(self.kv_buf)
            }
            out.push(125) // '}'
            return out.to_str()
        }

        // Human-readable text format (plain or ANSI colorized)
        if self.timestamps {
            if self.ansi { out.push_str("\x1b[2m") }
            out.push_str(time.format_iso8601(self.ts_sec))
            if self.ansi { out.push_str("\x1b[0m") }
            out.push(32)
        }
        if self.ansi { out.push_str(log_level_ansi_code(self.level)) }
        out.push_str(log_level_padded(self.level))
        if self.ansi { out.push_str("\x1b[0m") }
        out.push(32)
        if str.len(self.name) > 0 {
            if self.ansi { out.push_str("\x1b[35m") }
            out.push(91) // '['
            out.push_str(self.name)
            out.push(93) // ']'
            if self.ansi { out.push_str("\x1b[0m") }
            out.push(32)
        }
        out.push_str(self.msg)
        if self.kv_buf.len() > 0 {
            out.push_bytes(self.kv_buf)
        }
        out.to_str()
    }

    /// Formats and writes this log record to `stderr` (no-op if filtered by min level).
    pub fn emit(self) {
        if !self.enabled { return }
        io.eprintln(self.format())
    }
}

/// Configurable structured logger (`LOG_FMT_TEXT` plain/ANSI or `LOG_FMT_JSON`).
pub struct Logger {
    pub min_level: i64,
    pub fmt: i64,
    pub ansi: bool,
    pub timestamps: bool,
    pub name: str,
}

impl Logger {
    /// Creates a new logger with default settings (`LOG_INFO`, plain text, ISO-8601 timestamps).
    pub fn new() -> Logger {
        Logger {
            min_level: LOG_INFO,
            fmt: LOG_FMT_TEXT,
            ansi: false,
            timestamps: true,
            name: "",
        }
    }

    /// Creates a plain-text logger with explicit minimum severity `level`.
    pub fn with_level(level: i64) -> Logger {
        Logger {
            min_level: level,
            fmt: LOG_FMT_TEXT,
            ansi: false,
            timestamps: true,
            name: "",
        }
    }

    /// Creates a plain-text logger at `level`.
    pub fn text(level: i64) -> Logger {
        Logger.with_level(level)
    }

    /// Creates an ANSI-colorized terminal text logger at `level`.
    pub fn pretty(level: i64) -> Logger {
        Logger {
            min_level: level,
            fmt: LOG_FMT_TEXT,
            ansi: true,
            timestamps: true,
            name: "",
        }
    }

    /// Creates a compact RFC 8259 JSON-lines logger at `level`.
    pub fn json(level: i64) -> Logger {
        Logger {
            min_level: level,
            fmt: LOG_FMT_JSON,
            ansi: false,
            timestamps: true,
            name: "",
        }
    }

    /// Creates a named component logger at `level`.
    pub fn named(name: str, level: i64) -> Logger {
        Logger {
            min_level: level,
            fmt: LOG_FMT_TEXT,
            ansi: false,
            timestamps: true,
            name: str.concat(name, ""),
        }
    }

    /// Sets the minimum severity threshold.
    pub fn set_level(mut self, level: i64) { self.min_level = level }

    /// Sets the output format (`LOG_FMT_TEXT` or `LOG_FMT_JSON`).
    pub fn set_format(mut self, fmt: i64) { self.fmt = fmt }

    /// Switches between JSON lines (`true`) and human-readable text (`false`).
    pub fn set_json(mut self, enabled: bool) {
        self.fmt = if enabled { LOG_FMT_JSON } else { LOG_FMT_TEXT }
    }

    /// Enables or disables ANSI color sequences in text mode.
    pub fn set_ansi(mut self, enabled: bool) { self.ansi = enabled }

    /// Enables or disables ISO-8601 UTC timestamps.
    pub fn set_timestamps(mut self, enabled: bool) { self.timestamps = enabled }

    /// Sets the logger component name.
    pub fn set_name(mut self, name: str) { self.name = name }

    /// Returns `true` if records at `level` will be emitted.
    pub fn is_enabled(self, level: i64) -> bool {
        self.min_level < LOG_OFF && level >= self.min_level
    }

    /// Starts building a structured `LogRecord` at `level` with message `msg`.
    pub fn log(self, level: i64, msg: str) -> LogRecord {
        let en = self.min_level < LOG_OFF && level >= self.min_level
        let ts = if en && self.timestamps { time.unix_sec() } else { 0 }
        let cap = if en { 64 } else { 0 }
        LogRecord {
            level: level,
            enabled: en,
            fmt: self.fmt,
            ansi: self.ansi,
            timestamps: self.timestamps,
            ts_sec: ts,
            name: str.concat(self.name, ""),
            msg: str.concat(msg, ""),
            kv_buf: Bytes.with_capacity(cap),
        }
    }

    /// Starts a `TRACE` structured log record.
    pub fn trace(self, msg: str) -> LogRecord { self.log(LOG_TRACE, msg) }

    /// Starts a `DEBUG` structured log record.
    pub fn debug(self, msg: str) -> LogRecord { self.log(LOG_DEBUG, msg) }

    /// Starts an `INFO` structured log record.
    pub fn info(self, msg: str) -> LogRecord { self.log(LOG_INFO, msg) }

    /// Starts a `WARN` structured log record.
    pub fn warn(self, msg: str) -> LogRecord { self.log(LOG_WARN, msg) }

    /// Starts an `ERROR` structured log record.
    pub fn error(self, msg: str) -> LogRecord { self.log(LOG_ERROR, msg) }
}

// ===========================================================================
// Global Default Logger Convenience Functions
// ===========================================================================

/// Sets the global default logger minimum level (`LOG_TRACE` .. `LOG_OFF`).
pub fn set_level(level: i64) {
    g_log_level = level
}

/// Returns the current global default logger minimum level.
pub fn get_level() -> i64 {
    g_log_level
}

/// Enables (`true`) or disables (`false`) compact JSON-lines output on the global logger.
pub fn set_json(enabled: bool) {
    g_log_fmt = if enabled { LOG_FMT_JSON } else { LOG_FMT_TEXT }
}

/// Returns `true` if the global logger is configured for JSON output.
pub fn is_json() -> bool {
    g_log_fmt == LOG_FMT_JSON
}

/// Enables or disables ANSI color output on the global logger (text format).
pub fn set_ansi(enabled: bool) {
    g_log_ansi = if enabled { 1 } else { 0 }
}

/// Enables or disables ISO-8601 UTC timestamps on the global logger.
pub fn set_timestamps(enabled: bool) {
    g_log_ts = if enabled { 1 } else { 0 }
}

/// Returns a `Logger` snapshot matching the current global configuration.
pub fn default_logger() -> Logger {
    Logger {
        min_level: g_log_level,
        fmt: g_log_fmt,
        ansi: g_log_ansi != 0,
        timestamps: g_log_ts != 0,
        name: "",
    }
}

/// Starts a `TRACE` record using the global logger configuration.
pub fn trace(msg: str) -> LogRecord { default_logger().trace(msg) }

/// Starts a `DEBUG` record using the global logger configuration.
pub fn debug(msg: str) -> LogRecord { default_logger().debug(msg) }

/// Starts an `INFO` record using the global logger configuration.
pub fn info(msg: str) -> LogRecord { default_logger().info(msg) }

/// Starts a `WARN` record using the global logger configuration.
pub fn warn(msg: str) -> LogRecord { default_logger().warn(msg) }

/// Starts an `ERROR` record using the global logger configuration.
pub fn error(msg: str) -> LogRecord { default_logger().error(msg) }
