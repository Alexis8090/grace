# `std.collections`

```grace
use std.collections
```

Grace High-Performance Zero-RC Collections (`std.collections`).

All collections are uniquely owned with deterministic RAII scope-exit drops
and zero hidden reference counting or implicit clones:
- `HashMap`     : 16-way SSE2 SwissTable open-addressing map (`i64 -> i64`, WyHash)
- `SecureMap`   : 16-way SSE2 SwissTable with keyed SipHash-1-3 (DoS-resistant)
- `HashSet`     : 16-way SSE2 SwissTable set (`i64`)
- `StrMap`      : String-keyed 16-way SSE2 SwissTable (`str -> i64`)
- `Dict`        : String-to-string 16-way SSE2 SwissTable (`str -> str`)
- `Deque`       : Power-of-2 ring buffer (`push/pop` both ends in O(1))
- `BinaryHeap`  : Cache-friendly 4-ary max-heap (`push`, `pop`, `peek`)
- `Map[K, V]`   : Generic open-addressed hash map with 1-byte tag control array & full RAII `__drop`
- `Set[T]`      : Generic open-addressed hash set with 1-byte tag control array & full RAII `__drop`

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/collections.grace)

## Types & Structs

### `HashMap` · [L19](https://github.com/egoist/grace/blob/master/std/collections.grace#L19)

```grace
pub struct HashMap
```

16-way SSE2 SwissTable open-addressing map from `i64` to `i64` using WyHash (RAII-freed).

### `SecureMap` · [L45](https://github.com/egoist/grace/blob/master/std/collections.grace#L45)

```grace
pub struct SecureMap
```

DoS-resistant 16-way SSE2 SwissTable map (`i64 -> i64`) using keyed SipHash-1-3 (RAII-freed).

### `HashSet` · [L71](https://github.com/egoist/grace/blob/master/std/collections.grace#L71)

```grace
pub struct HashSet
```

16-way SSE2 SwissTable set of `i64` keys (RAII-freed).

### `StrMap` · [L91](https://github.com/egoist/grace/blob/master/std/collections.grace#L91)

```grace
pub struct StrMap
```

String-keyed 16-way SSE2 SwissTable map (`str -> i64`, RAII-freed).

### `Dict` · [L113](https://github.com/egoist/grace/blob/master/std/collections.grace#L113)

```grace
pub struct Dict
```

String-to-string 16-way SSE2 SwissTable dictionary (`str -> str`, RAII-freed).

### `Deque` · [L141](https://github.com/egoist/grace/blob/master/std/collections.grace#L141)

```grace
pub struct Deque
```

Power-of-2 ring-buffer double-ended queue of `i64` values with O(1) push/pop at both ends (RAII-freed).

### `BinaryHeap` · [L167](https://github.com/egoist/grace/blob/master/std/collections.grace#L167)

```grace
pub struct BinaryHeap
```

Cache-friendly 4-ary max-heap priority queue of `i64` values (RAII-freed).

### `Map` · [L256](https://github.com/egoist/grace/blob/master/std/collections.grace#L256)

```grace
pub struct Map[K, V] {
    ctrl: Bytes,
    keys_buf: Vec[i64],
    vals_buf: Vec[i64],
    cap: i64,
    count: i64,
    used: i64,
}
```

Generic open-addressed hash map `Map[K, V]` with 1-byte hash-tag filtering and
deterministic RAII cleanup (`__drop`).

Works with scalar keys (`i64`, `u64`, `i32`, `bool`), `str` keys (heap-duplicated
on insert and freed on remove/`__drop`), and user structs implementing `hash_u64(self) -> u64`
and `eq(self, other: Self) -> bool`.

### `Set` · [L541](https://github.com/egoist/grace/blob/master/std/collections.grace#L541)

```grace
pub struct Set[T] {
    ctrl: Bytes,
    keys_buf: Vec[i64],
    cap: i64,
    count: i64,
    used: i64,
}
```

Generic open-addressed hash set `Set[T]` with 1-byte hash-tag filtering and RAII `__drop`.

### `IndexMap` · [L756](https://github.com/egoist/grace/blob/master/std/collections.grace#L756)

```grace
pub struct IndexMap[K, V] {
    ctrl: Bytes,
    slots: Vec[i64],     // hash table slot -> entry index (0..count-1)
    keys_buf: Vec[i64],  // dense insertion-ordered keys
    vals_buf: Vec[i64],  // dense insertion-ordered values
    cap: i64,
    count: i64,
    used: i64,
}
```

Generic insertion-order-preserving hash map `IndexMap[K, V]` with O(1) lookup,
O(1) index access (`key_at` / `val_at`), deterministic iteration order, and RAII `__drop`.

### `IndexSet` · [L1049](https://github.com/egoist/grace/blob/master/std/collections.grace#L1049)

```grace
pub struct IndexSet[T] {
    inner: IndexMap[T, i64],
}
```

Generic insertion-order-preserving hash set `IndexSet[T]`.

## Functions

### `sum_i64` · [L187](https://github.com/egoist/grace/blob/master/std/collections.grace#L187)

```grace
pub fn sum_i64(v: Vec[i64]) -> i64
```

Sums all `i64` elements in `v` (DBM proves loop bounds for AVX2 vectorization).

### `min_i64` · [L196](https://github.com/egoist/grace/blob/master/std/collections.grace#L196)

```grace
pub fn min_i64(v: Vec[i64], default_val: i64) -> i64
```

Returns the minimum value in non-empty `v`, or `default_val` if empty.

### `max_i64` · [L211](https://github.com/egoist/grace/blob/master/std/collections.grace#L211)

```grace
pub fn max_i64(v: Vec[i64], default_val: i64) -> i64
```

Returns the maximum value in non-empty `v`, or `default_val` if empty.

### `reverse` · [L226](https://github.com/egoist/grace/blob/master/std/collections.grace#L226)

```grace
pub fn reverse(mut v: Vec[i64])
```

Reverses `v` in place in O(n) time and O(1) memory.

## Methods

### `HashMap.new` · [L23](https://github.com/egoist/grace/blob/master/std/collections.grace#L23)

```grace
pub fn new() -> HashMap
```

Creates an empty `HashMap`.

### `HashMap.with_capacity` · [L25](https://github.com/egoist/grace/blob/master/std/collections.grace#L25)

```grace
pub fn with_capacity(cap: i64) -> HashMap
```

Creates an empty `HashMap` pre-sized for `cap` entries.

### `HashMap.insert` · [L27](https://github.com/egoist/grace/blob/master/std/collections.grace#L27)

```grace
pub fn insert(mut self, key: i64, val: i64)
```

Inserts or overwrites `key -> val`.

### `HashMap.get_or` · [L29](https://github.com/egoist/grace/blob/master/std/collections.grace#L29)

```grace
pub fn get_or(self, key: i64, default_val: i64) -> i64
```

Returns the value for `key`, or `default_val` if absent.

### `HashMap.contains` · [L31](https://github.com/egoist/grace/blob/master/std/collections.grace#L31)

```grace
pub fn contains(self, key: i64) -> bool
```

Returns `true` if `key` is present.

### `HashMap.remove` · [L33](https://github.com/egoist/grace/blob/master/std/collections.grace#L33)

```grace
pub fn remove(mut self, key: i64) -> bool
```

Removes `key`; returns `true` if it was present.

### `HashMap.len` · [L35](https://github.com/egoist/grace/blob/master/std/collections.grace#L35)

```grace
pub fn len(self) -> i64
```

Returns the number of entries in the map.

### `HashMap.is_empty` · [L37](https://github.com/egoist/grace/blob/master/std/collections.grace#L37)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the map has zero entries.

### `HashMap.clear` · [L39](https://github.com/egoist/grace/blob/master/std/collections.grace#L39)

```grace
pub fn clear(mut self)
```

Removes all entries while retaining allocated capacity.

### `HashMap.sum_values` · [L41](https://github.com/egoist/grace/blob/master/std/collections.grace#L41)

```grace
pub fn sum_values(self) -> i64
```

Returns the sum of all stored values.

### `SecureMap.new` · [L49](https://github.com/egoist/grace/blob/master/std/collections.grace#L49)

```grace
pub fn new() -> SecureMap
```

Creates an empty `SecureMap` with a fresh random SipHash key.

### `SecureMap.with_capacity` · [L51](https://github.com/egoist/grace/blob/master/std/collections.grace#L51)

```grace
pub fn with_capacity(cap: i64) -> SecureMap
```

Creates an empty `SecureMap` pre-sized for `cap` entries.

### `SecureMap.insert` · [L53](https://github.com/egoist/grace/blob/master/std/collections.grace#L53)

```grace
pub fn insert(mut self, key: i64, val: i64)
```

Inserts or overwrites `key -> val`.

### `SecureMap.get_or` · [L55](https://github.com/egoist/grace/blob/master/std/collections.grace#L55)

```grace
pub fn get_or(self, key: i64, default_val: i64) -> i64
```

Returns the value for `key`, or `default_val` if absent.

### `SecureMap.contains` · [L57](https://github.com/egoist/grace/blob/master/std/collections.grace#L57)

```grace
pub fn contains(self, key: i64) -> bool
```

Returns `true` if `key` is present.

### `SecureMap.remove` · [L59](https://github.com/egoist/grace/blob/master/std/collections.grace#L59)

```grace
pub fn remove(mut self, key: i64) -> bool
```

Removes `key`; returns `true` if it was present.

### `SecureMap.len` · [L61](https://github.com/egoist/grace/blob/master/std/collections.grace#L61)

```grace
pub fn len(self) -> i64
```

Returns the number of entries in the map.

### `SecureMap.is_empty` · [L63](https://github.com/egoist/grace/blob/master/std/collections.grace#L63)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the map has zero entries.

### `SecureMap.clear` · [L65](https://github.com/egoist/grace/blob/master/std/collections.grace#L65)

```grace
pub fn clear(mut self)
```

Removes all entries while retaining allocated capacity.

### `SecureMap.sum_values` · [L67](https://github.com/egoist/grace/blob/master/std/collections.grace#L67)

```grace
pub fn sum_values(self) -> i64
```

Returns the sum of all stored values.

### `HashSet.new` · [L75](https://github.com/egoist/grace/blob/master/std/collections.grace#L75)

```grace
pub fn new() -> HashSet
```

Creates an empty `HashSet`.

### `HashSet.with_capacity` · [L77](https://github.com/egoist/grace/blob/master/std/collections.grace#L77)

```grace
pub fn with_capacity(cap: i64) -> HashSet
```

Creates an empty `HashSet` pre-sized for `cap` elements.

### `HashSet.insert` · [L79](https://github.com/egoist/grace/blob/master/std/collections.grace#L79)

```grace
pub fn insert(mut self, key: i64) -> bool
```

Inserts `key`; returns `true` if `key` was newly added.

### `HashSet.contains` · [L81](https://github.com/egoist/grace/blob/master/std/collections.grace#L81)

```grace
pub fn contains(self, key: i64) -> bool
```

Returns `true` if `key` is in the set.

### `HashSet.remove` · [L83](https://github.com/egoist/grace/blob/master/std/collections.grace#L83)

```grace
pub fn remove(mut self, key: i64) -> bool
```

Removes `key`; returns `true` if it was present.

### `HashSet.len` · [L85](https://github.com/egoist/grace/blob/master/std/collections.grace#L85)

```grace
pub fn len(self) -> i64
```

Returns the number of elements in the set.

### `HashSet.clear` · [L87](https://github.com/egoist/grace/blob/master/std/collections.grace#L87)

```grace
pub fn clear(mut self)
```

Removes all elements while retaining allocated capacity.

### `StrMap.new` · [L95](https://github.com/egoist/grace/blob/master/std/collections.grace#L95)

```grace
pub fn new() -> StrMap
```

Creates an empty `StrMap`.

### `StrMap.with_capacity` · [L97](https://github.com/egoist/grace/blob/master/std/collections.grace#L97)

```grace
pub fn with_capacity(cap: i64) -> StrMap
```

Creates an empty `StrMap` pre-sized for `cap` entries.

### `StrMap.insert` · [L99](https://github.com/egoist/grace/blob/master/std/collections.grace#L99)

```grace
pub fn insert(mut self, key: str, val: i64)
```

Inserts or overwrites `key -> val`.

### `StrMap.get_or` · [L101](https://github.com/egoist/grace/blob/master/std/collections.grace#L101)

```grace
pub fn get_or(self, key: str, default_val: i64) -> i64
```

Returns the value for `key`, or `default_val` if absent.

### `StrMap.contains` · [L103](https://github.com/egoist/grace/blob/master/std/collections.grace#L103)

```grace
pub fn contains(self, key: str) -> bool
```

Returns `true` if `key` is present.

### `StrMap.remove` · [L105](https://github.com/egoist/grace/blob/master/std/collections.grace#L105)

```grace
pub fn remove(mut self, key: str) -> bool
```

Removes `key`; returns `true` if it was present.

### `StrMap.len` · [L107](https://github.com/egoist/grace/blob/master/std/collections.grace#L107)

```grace
pub fn len(self) -> i64
```

Returns the number of entries in the map.

### `StrMap.clear` · [L109](https://github.com/egoist/grace/blob/master/std/collections.grace#L109)

```grace
pub fn clear(mut self)
```

Removes all entries while retaining allocated capacity.

### `Dict.new` · [L117](https://github.com/egoist/grace/blob/master/std/collections.grace#L117)

```grace
pub fn new() -> Dict
```

Creates an empty `Dict`.

### `Dict.with_capacity` · [L119](https://github.com/egoist/grace/blob/master/std/collections.grace#L119)

```grace
pub fn with_capacity(cap: i64) -> Dict
```

Creates an empty `Dict` pre-sized for `cap` entries.

### `Dict.set` · [L121](https://github.com/egoist/grace/blob/master/std/collections.grace#L121)

```grace
pub fn set(mut self, key: str, val: str)
```

Inserts or overwrites `key -> val`.

### `Dict.get` · [L123](https://github.com/egoist/grace/blob/master/std/collections.grace#L123)

```grace
pub fn get(self, key: str) -> str
```

Returns the value for `key`, or `""` if absent.

### `Dict.get_or` · [L125](https://github.com/egoist/grace/blob/master/std/collections.grace#L125)

```grace
pub fn get_or(self, key: str, default_val: str) -> str
```

Returns the value for `key`, or `default_val` if absent.

### `Dict.contains` · [L127](https://github.com/egoist/grace/blob/master/std/collections.grace#L127)

```grace
pub fn contains(self, key: str) -> bool
```

Returns `true` if `key` is present.

### `Dict.remove` · [L129](https://github.com/egoist/grace/blob/master/std/collections.grace#L129)

```grace
pub fn remove(mut self, key: str) -> bool
```

Removes `key`; returns `true` if it was present.

### `Dict.len` · [L131](https://github.com/egoist/grace/blob/master/std/collections.grace#L131)

```grace
pub fn len(self) -> i64
```

Returns the number of entries in the dictionary.

### `Dict.is_empty` · [L133](https://github.com/egoist/grace/blob/master/std/collections.grace#L133)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the dictionary has zero entries.

### `Dict.keys` · [L135](https://github.com/egoist/grace/blob/master/std/collections.grace#L135)

```grace
pub fn keys(self) -> StrVec
```

Returns all keys currently in the dictionary as a `StrVec`.

### `Dict.clear` · [L137](https://github.com/egoist/grace/blob/master/std/collections.grace#L137)

```grace
pub fn clear(mut self)
```

Removes all entries while retaining allocated capacity.

### `Deque.new` · [L145](https://github.com/egoist/grace/blob/master/std/collections.grace#L145)

```grace
pub fn new() -> Deque
```

Creates an empty `Deque`.

### `Deque.with_capacity` · [L147](https://github.com/egoist/grace/blob/master/std/collections.grace#L147)

```grace
pub fn with_capacity(cap: i64) -> Deque
```

Creates an empty `Deque` pre-allocated for `cap` elements.

### `Deque.push_back` · [L149](https://github.com/egoist/grace/blob/master/std/collections.grace#L149)

```grace
pub fn push_back(mut self, val: i64)
```

Appends `val` to the back of the deque.

### `Deque.push_front` · [L151](https://github.com/egoist/grace/blob/master/std/collections.grace#L151)

```grace
pub fn push_front(mut self, val: i64)
```

Prepends `val` to the front of the deque.

### `Deque.pop_back` · [L153](https://github.com/egoist/grace/blob/master/std/collections.grace#L153)

```grace
pub fn pop_back(mut self) -> i64
```

Removes and returns the back element.

### `Deque.pop_front` · [L155](https://github.com/egoist/grace/blob/master/std/collections.grace#L155)

```grace
pub fn pop_front(mut self) -> i64
```

Removes and returns the front element.

### `Deque.peek_front` · [L157](https://github.com/egoist/grace/blob/master/std/collections.grace#L157)

```grace
pub fn peek_front(self) -> i64
```

Returns the front element without removing it.

### `Deque.peek_back` · [L159](https://github.com/egoist/grace/blob/master/std/collections.grace#L159)

```grace
pub fn peek_back(self) -> i64
```

Returns the back element without removing it.

### `Deque.len` · [L161](https://github.com/egoist/grace/blob/master/std/collections.grace#L161)

```grace
pub fn len(self) -> i64
```

Returns the number of elements in the deque.

### `Deque.clear` · [L163](https://github.com/egoist/grace/blob/master/std/collections.grace#L163)

```grace
pub fn clear(mut self)
```

Removes all elements while retaining allocated capacity.

### `BinaryHeap.new` · [L171](https://github.com/egoist/grace/blob/master/std/collections.grace#L171)

```grace
pub fn new() -> BinaryHeap
```

Creates an empty `BinaryHeap`.

### `BinaryHeap.with_capacity` · [L173](https://github.com/egoist/grace/blob/master/std/collections.grace#L173)

```grace
pub fn with_capacity(cap: i64) -> BinaryHeap
```

Creates an empty `BinaryHeap` pre-allocated for `cap` elements.

### `BinaryHeap.push` · [L175](https://github.com/egoist/grace/blob/master/std/collections.grace#L175)

```grace
pub fn push(mut self, val: i64)
```

Pushes `val` onto the heap.

### `BinaryHeap.pop` · [L177](https://github.com/egoist/grace/blob/master/std/collections.grace#L177)

```grace
pub fn pop(mut self) -> i64
```

Removes and returns the maximum element.

### `BinaryHeap.peek` · [L179](https://github.com/egoist/grace/blob/master/std/collections.grace#L179)

```grace
pub fn peek(self) -> i64
```

Returns the maximum element without removing it.

### `BinaryHeap.len` · [L181](https://github.com/egoist/grace/blob/master/std/collections.grace#L181)

```grace
pub fn len(self) -> i64
```

Returns the number of elements in the heap.

### `BinaryHeap.clear` · [L183](https://github.com/egoist/grace/blob/master/std/collections.grace#L183)

```grace
pub fn clear(mut self)
```

Removes all elements while retaining allocated capacity.

### `Map.new` · [L267](https://github.com/egoist/grace/blob/master/std/collections.grace#L267)

```grace
pub fn new() -> Map[K, V]
```

Creates an empty `Map[K, V]`.

### `Map.with_capacity` · [L272](https://github.com/egoist/grace/blob/master/std/collections.grace#L272)

```grace
pub fn with_capacity(min_cap: i64) -> Map[K, V]
```

Creates an empty `Map[K, V]` pre-sized for at least `min_cap` entries.

### `Map.len` · [L287](https://github.com/egoist/grace/blob/master/std/collections.grace#L287)

```grace
pub fn len(self) -> i64
```

Returns the number of live entries in the map.

### `Map.is_empty` · [L292](https://github.com/egoist/grace/blob/master/std/collections.grace#L292)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the map has zero entries.

### `Map.insert` · [L362](https://github.com/egoist/grace/blob/master/std/collections.grace#L362)

```grace
pub fn insert(mut self, key: K, take val: V)
```

Inserts or overwrites `key -> val`.

### `Map.contains` · [L407](https://github.com/egoist/grace/blob/master/std/collections.grace#L407)

```grace
pub fn contains(self, key: K) -> bool
```

Returns `true` if `key` is present in the map.

### `Map.get` · [L415](https://github.com/egoist/grace/blob/master/std/collections.grace#L415)

```grace
pub fn get(self, key: K) -> Option[V]
```

Returns `Option.Some(val)` for `key`, or `Option.None` if absent.
Duplicates owned `str` values automatically. Values that own memory (`Vec`, structs with
`__drop`) cannot be copied out (`error[cannot_move_borrowed]`): use `with_get`,
`with_get_mut`, or `remove`.

### `Map.get_or` · [L425](https://github.com/egoist/grace/blob/master/std/collections.grace#L425)

```grace
pub fn get_or(self, key: K, take default_val: V) -> V
```

Returns the stored value for `key`, or `default_val` if absent. Like `get`, not for values
that own memory.

### `Map.with_get` · [L435](https://github.com/egoist/grace/blob/master/std/collections.grace#L435)

```grace
pub fn with_get[R](self, key: K, f: fn(V) -> R) -> Option[R]
```

Borrows the value for `key` (read-only) and returns `Option.Some(f(val))`,
or `Option.None` if absent. Safe for droppable values (`Vec`, `Counter`, etc.).

### `Map.with_get_mut` · [L444](https://github.com/egoist/grace/blob/master/std/collections.grace#L444)

```grace
pub fn with_get_mut(mut self, key: K, f: fn(mut V)) -> bool
```

Borrows the value for `key` mutably and runs `f(mut val)`. Returns `true` if found.

### `Map.remove` · [L454](https://github.com/egoist/grace/blob/master/std/collections.grace#L454)

```grace
pub fn remove(mut self, key: K) -> Option[V]
```

Removes `key` and returns its owned value as `Option[V]` (or `Option.None`).

### `Map.for_each` · [L472](https://github.com/egoist/grace/blob/master/std/collections.grace#L472)

```grace
pub fn for_each(self, f: fn(K, V))
```

Invokes `f(key, val)` for every live entry in the map.

### `Map.fold` · [L488](https://github.com/egoist/grace/blob/master/std/collections.grace#L488)

```grace
pub fn fold[A](self, take init: A, f: fn(A, K, V) -> A) -> A
```

Folds all live `(key, val)` entries into an accumulator starting from `init`.

### `Map.clear` · [L506](https://github.com/egoist/grace/blob/master/std/collections.grace#L506)

```grace
pub fn clear(mut self)
```

Drops and removes all entries while keeping allocated table capacity.

### `Set.new` · [L551](https://github.com/egoist/grace/blob/master/std/collections.grace#L551)

```grace
pub fn new() -> Set[T]
```

Creates an empty `Set[T]`.

### `Set.with_capacity` · [L556](https://github.com/egoist/grace/blob/master/std/collections.grace#L556)

```grace
pub fn with_capacity(min_cap: i64) -> Set[T]
```

Creates an empty `Set[T]` pre-sized for at least `min_cap` elements.

### `Set.len` · [L570](https://github.com/egoist/grace/blob/master/std/collections.grace#L570)

```grace
pub fn len(self) -> i64
```

Returns the number of elements in the set.

### `Set.is_empty` · [L575](https://github.com/egoist/grace/blob/master/std/collections.grace#L575)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the set has zero elements.

### `Set.insert` · [L638](https://github.com/egoist/grace/blob/master/std/collections.grace#L638)

```grace
pub fn insert(mut self, elem: T) -> bool
```

Inserts `elem`. Returns `true` if newly inserted, `false` if already present.

### `Set.contains` · [L676](https://github.com/egoist/grace/blob/master/std/collections.grace#L676)

```grace
pub fn contains(self, elem: T) -> bool
```

Returns `true` if `elem` is in the set.

### `Set.remove` · [L681](https://github.com/egoist/grace/blob/master/std/collections.grace#L681)

```grace
pub fn remove(mut self, elem: T) -> bool
```

Removes `elem`; returns `true` if it was present.

### `Set.for_each` · [L695](https://github.com/egoist/grace/blob/master/std/collections.grace#L695)

```grace
pub fn for_each(self, f: fn(T))
```

Invokes `f(elem)` for every live element in the set.

### `Set.fold` · [L709](https://github.com/egoist/grace/blob/master/std/collections.grace#L709)

```grace
pub fn fold[A](self, take init: A, f: fn(A, T) -> A) -> A
```

Folds all live elements into an accumulator starting from `init`.

### `Set.clear` · [L725](https://github.com/egoist/grace/blob/master/std/collections.grace#L725)

```grace
pub fn clear(mut self)
```

Drops and removes all elements while keeping allocated capacity.

### `IndexMap.new` · [L768](https://github.com/egoist/grace/blob/master/std/collections.grace#L768)

```grace
pub fn new() -> IndexMap[K, V]
```

Creates an empty `IndexMap[K, V]`.

### `IndexMap.with_capacity` · [L773](https://github.com/egoist/grace/blob/master/std/collections.grace#L773)

```grace
pub fn with_capacity(min_cap: i64) -> IndexMap[K, V]
```

Creates an empty `IndexMap[K, V]` pre-sized for `min_cap` entries.

### `IndexMap.len` · [L788](https://github.com/egoist/grace/blob/master/std/collections.grace#L788)

```grace
pub fn len(self) -> i64
```

### `IndexMap.is_empty` · [L789](https://github.com/egoist/grace/blob/master/std/collections.grace#L789)

```grace
pub fn is_empty(self) -> bool
```

### `IndexMap.insert` · [L845](https://github.com/egoist/grace/blob/master/std/collections.grace#L845)

```grace
pub fn insert(mut self, key: K, take val: V)
```

Inserts or updates `key -> val`, preserving insertion order of existing keys.

### `IndexMap.contains` · [L898](https://github.com/egoist/grace/blob/master/std/collections.grace#L898)

```grace
pub fn contains(self, key: K) -> bool
```

Returns `true` if `key` is present.

### `IndexMap.get_index` · [L903](https://github.com/egoist/grace/blob/master/std/collections.grace#L903)

```grace
pub fn get_index(self, key: K) -> i64
```

Returns the 0-based insertion index of `key`, or `-1` if absent.

### `IndexMap.get` · [L913](https://github.com/egoist/grace/blob/master/std/collections.grace#L913)

```grace
pub fn get(self, key: K) -> Option[V]
```

Returns `Option.Some(val)` if present, else `Option.None`. Values that own memory (`Vec`,
structs with `__drop`) cannot be copied out (`error[cannot_move_borrowed]`): use `with_get`,
`with_get_mut`, or `remove`.

### `IndexMap.with_get` · [L923](https://github.com/egoist/grace/blob/master/std/collections.grace#L923)

```grace
pub fn with_get[R](self, key: K, f: fn(V) -> R) -> Option[R]
```

Borrows the value for `key` (read-only) and returns `Option.Some(f(val))`,
or `Option.None` if absent.

### `IndexMap.with_get_mut` · [L932](https://github.com/egoist/grace/blob/master/std/collections.grace#L932)

```grace
pub fn with_get_mut(mut self, key: K, f: fn(mut V)) -> bool
```

Borrows the value for `key` mutably and runs `f(mut val)`. Returns `true` if found.

### `IndexMap.key_at` · [L942](https://github.com/egoist/grace/blob/master/std/collections.grace#L942)

```grace
pub fn key_at(self, idx: i64) -> K
```

Returns the key at insertion index `idx`. For keys that own memory, use `for_each`.

### `IndexMap.val_at` · [L950](https://github.com/egoist/grace/blob/master/std/collections.grace#L950)

```grace
pub fn val_at(self, idx: i64) -> V
```

Returns the value at insertion index `idx`. For values that own memory, use `for_each`.

### `IndexMap.shift_remove` · [L958](https://github.com/egoist/grace/blob/master/std/collections.grace#L958)

```grace
pub fn shift_remove(mut self, key: K) -> Option[V]
```

Removes `key` while preserving the relative order of all remaining entries.

### `IndexMap.remove` · [L983](https://github.com/egoist/grace/blob/master/std/collections.grace#L983)

```grace
pub fn remove(mut self, key: K) -> Option[V]
```

Alias for `shift_remove(key)` (preserves insertion order).

### `IndexMap.for_each` · [L988](https://github.com/egoist/grace/blob/master/std/collections.grace#L988)

```grace
pub fn for_each(self, f: fn(K, V))
```

Invokes `f(key, val)` in deterministic insertion order.

### `IndexMap.fold` · [L1001](https://github.com/egoist/grace/blob/master/std/collections.grace#L1001)

```grace
pub fn fold[A](self, take init: A, f: fn(A, K, V) -> A) -> A
```

Folds entries in deterministic insertion order.

### `IndexMap.clear` · [L1016](https://github.com/egoist/grace/blob/master/std/collections.grace#L1016)

```grace
pub fn clear(mut self)
```

Drops all entries while keeping table capacity.

### `IndexSet.new` · [L1054](https://github.com/egoist/grace/blob/master/std/collections.grace#L1054)

```grace
pub fn new() -> IndexSet[T]
```

### `IndexSet.with_capacity` · [L1058](https://github.com/egoist/grace/blob/master/std/collections.grace#L1058)

```grace
pub fn with_capacity(min_cap: i64) -> IndexSet[T]
```

### `IndexSet.len` · [L1062](https://github.com/egoist/grace/blob/master/std/collections.grace#L1062)

```grace
pub fn len(self) -> i64
```

### `IndexSet.is_empty` · [L1063](https://github.com/egoist/grace/blob/master/std/collections.grace#L1063)

```grace
pub fn is_empty(self) -> bool
```

### `IndexSet.insert` · [L1065](https://github.com/egoist/grace/blob/master/std/collections.grace#L1065)

```grace
pub fn insert(mut self, elem: T) -> bool
```

### `IndexSet.contains` · [L1071](https://github.com/egoist/grace/blob/master/std/collections.grace#L1071)

```grace
pub fn contains(self, elem: T) -> bool
```

### `IndexSet.get_index` · [L1072](https://github.com/egoist/grace/blob/master/std/collections.grace#L1072)

```grace
pub fn get_index(self, elem: T) -> i64
```

### `IndexSet.at` · [L1073](https://github.com/egoist/grace/blob/master/std/collections.grace#L1073)

```grace
pub fn at(self, idx: i64) -> T
```

### `IndexSet.remove` · [L1075](https://github.com/egoist/grace/blob/master/std/collections.grace#L1075)

```grace
pub fn remove(mut self, elem: T) -> bool
```

### `IndexSet.for_each` · [L1079](https://github.com/egoist/grace/blob/master/std/collections.grace#L1079)

```grace
pub fn for_each(self, f: fn(T))
```

### `IndexSet.clear` · [L1088](https://github.com/egoist/grace/blob/master/std/collections.grace#L1088)

```grace
pub fn clear(mut self)
```

