# `std.regex`

```grace
use std.regex
```

Grace Extended Regular Expressions (`std.regex`).

Compiled `Regex` objects are RAII-freed at scope exit, backed by POSIX ERE on
Linux/macOS and Grace's built-in ERE engine on Windows with zero external dependencies.

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/regex.grace)

## Types & Structs

### `Regex` · [L7](https://github.com/egoist/grace/blob/master/std/regex.grace#L7)

```grace
pub struct Regex
```

Compiled extended regular expression (RAII-freed at scope exit).

## Functions

### `compile` · [L41](https://github.com/egoist/grace/blob/master/std/regex.grace#L41)

```grace
pub fn compile(pattern: str) -> Regex
```

Compiles an extended regular expression `pattern` (shorthand for `Regex.compile(pattern)`).

### `is_match` · [L46](https://github.com/egoist/grace/blob/master/std/regex.grace#L46)

```grace
pub fn is_match(pattern: str, s: str) -> bool
```

One-shot check: returns `true` if `pattern` matches anywhere in `s`.

### `find` · [L51](https://github.com/egoist/grace/blob/master/std/regex.grace#L51)

```grace
pub fn find(pattern: str, s: str) -> str
```

One-shot search: returns first substring matching `pattern` in `s`, or `""`.

### `replace_all` · [L56](https://github.com/egoist/grace/blob/master/std/regex.grace#L56)

```grace
pub fn replace_all(pattern: str, s: str, repl: str) -> str
```

One-shot replacement: replaces all non-overlapping matches of `pattern` in `s` with `repl`.

## Methods

### `Regex.compile` · [L11](https://github.com/egoist/grace/blob/master/std/regex.grace#L11)

```grace
pub fn compile(pattern: str) -> Regex
```

Compiles an extended regular expression `pattern`.

### `Regex.is_valid` · [L13](https://github.com/egoist/grace/blob/master/std/regex.grace#L13)

```grace
pub fn is_valid(self) -> bool
```

Returns `true` if the pattern compiled cleanly with valid syntax.

### `Regex.is_match` · [L15](https://github.com/egoist/grace/blob/master/std/regex.grace#L15)

```grace
pub fn is_match(self, s: str) -> bool
```

Returns `true` if the regex matches anywhere inside `s`.

### `Regex.find` · [L17](https://github.com/egoist/grace/blob/master/std/regex.grace#L17)

```grace
pub fn find(self, s: str) -> str
```

Returns the first matched substring in `s`, or `""` if no match.

### `Regex.find_start` · [L19](https://github.com/egoist/grace/blob/master/std/regex.grace#L19)

```grace
pub fn find_start(self, s: str) -> i64
```

Returns the 0-based start byte offset of the first match, or `-1`.

### `Regex.find_end` · [L21](https://github.com/egoist/grace/blob/master/std/regex.grace#L21)

```grace
pub fn find_end(self, s: str) -> i64
```

Returns the exclusive end byte offset of the first match, or `-1`.

### `Regex.group` · [L23](https://github.com/egoist/grace/blob/master/std/regex.grace#L23)

```grace
pub fn group(self, s: str, idx: i64) -> str
```

Returns capture group `idx` (`0` = full match, `1..N` = parenthesized groups) from the first match.

### `Regex.groups` · [L25](https://github.com/egoist/grace/blob/master/std/regex.grace#L25)

```grace
pub fn groups(self, s: str) -> StrVec
```

Single-pass capture extraction returning `[g0, g1, ..., gN]` as a `StrVec`, or empty if no match.

### `Regex.group_count` · [L27](https://github.com/egoist/grace/blob/master/std/regex.grace#L27)

```grace
pub fn group_count(self) -> i64
```

Returns number of parenthesized capture groups in the pattern.

### `Regex.find_all` · [L29](https://github.com/egoist/grace/blob/master/std/regex.grace#L29)

```grace
pub fn find_all(self, s: str) -> StrVec
```

Returns all non-overlapping matched substrings in `s` as a `StrVec`.

### `Regex.find_all_starts` · [L31](https://github.com/egoist/grace/blob/master/std/regex.grace#L31)

```grace
pub fn find_all_starts(self, s: str) -> Vec[i64]
```

Returns 0-based start byte offsets of all non-overlapping matches in `s`.

### `Regex.find_all_ends` · [L33](https://github.com/egoist/grace/blob/master/std/regex.grace#L33)

```grace
pub fn find_all_ends(self, s: str) -> Vec[i64]
```

Returns exclusive end byte offsets of all non-overlapping matches in `s`.

### `Regex.replace_all` · [L35](https://github.com/egoist/grace/blob/master/std/regex.grace#L35)

```grace
pub fn replace_all(self, s: str, repl: str) -> str
```

Replaces every non-overlapping match in `s` with `repl`.

### `Regex.split` · [L37](https://github.com/egoist/grace/blob/master/std/regex.grace#L37)

```grace
pub fn split(self, s: str) -> StrVec
```

Splits `s` by every non-overlapping match of this regex into a `StrVec`.

