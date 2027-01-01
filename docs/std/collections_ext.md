# `std.collections_ext`

```grace
use std.collections_ext
```

Grace Extended Pure-Grace Ordered & Specialized Collections (`std.collections_ext`).

100% pure Grace, zero C runtime extensions, deterministic RAII scope-exit drops,
and zero per-node heap bloat:
- `BTreeMap`    : Cache-friendly order-16 B-Tree (`B = 16`, up to 31 keys/node) in flat
                  SoA pools with full CLRS split/borrow/merge deletion (zero tombstones)
                  and O(log N + K) range queries.
- `BTreeSet`    : Ordered set of `i64` keys built directly on `BTreeMap`.
- `LruCache`    : O(1) `HashMap` + intrusive doubly-linked list over a flat `Vec[i64]`
                  node pool with free-list recycling.
- `RingBuf`     : Power-of-2 bitmask ring buffer with O(1) double-ended push/pop,
                  random-access `get`/`set`, and in-place power-of-2 doubling.
- `BloomFilter` : Kirsch-Mitzenmacher double hashing (WyHash + FNV-1a) over dense
                  64-bit `Vec[i64]` bit words with optimal hash-count selection.
- `DynBitSet`   : Dynamically growable 64-bit word bitset with hardware `popcnt`,
                  `ctz`, `clz` scans and full in-place set algebra.

[View source on GitHub ↗](https://github.com/egoist/grace/blob/master/std/collections_ext.grace)

## Types & Structs

### `BTreeMap` · [L103](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L103)

```grace
pub struct BTreeMap {
    root: i64,
    count: i64,
    node_keys: Vec[i64],
    node_vals: Vec[i64],
    node_children: Vec[i64],
    node_len: Vec[i64],
    node_is_leaf: Vec[i64],
    free_nodes: Vec[i64],
}
```

Ordered map from `i64` to `i64` backed by a cache-friendly B-Tree (`B = 16`, up to
31 keys per node) stored in flat Structure-of-Arrays (SoA) `Vec[i64]` pools with
free-list node reclamation and full CLRS split/borrow/merge balancing.

### `BTreeSet` · [L846](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L846)

```grace
pub struct BTreeSet {
    map: BTreeMap,
}
```

Ordered set of unique `i64` keys backed by `BTreeMap`.

### `LruCache` · [L917](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L917)

```grace
pub struct LruCache {
    cap: i64,
    count: i64,
    head: i64,
    tail: i64,
    index: HashMap,
    keys: Vec[i64],
    vals: Vec[i64],
    prev: Vec[i64],
    next: Vec[i64],
    free_list: Vec[i64],
}
```

O(1) Least-Recently-Used (LRU) cache (`i64 -> i64`) combining a SwissTable `HashMap`
index with an intrusive doubly-linked list stored in flat `Vec[i64]` pools and a
free list for zero per-entry heap allocation.

### `RingBuf` · [L1108](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1108)

```grace
pub struct RingBuf {
    buf: Vec[i64],
    head: i64,
    count: i64,
    mask: i64,
}
```

Power-of-2 bitmask ring buffer (`i64`) supporting O(1) `push_back`, `push_front`,
`pop_front`, `pop_back`, `peek_front`, `peek_back`, random-access `get`/`set`,
wrap-around indexing via single-instruction `& mask`, and in-place power-of-2 doubling.

### `BloomFilter` · [L1280](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1280)

```grace
pub struct BloomFilter {
    words: Vec[i64],
    nbits: i64,
    k: i64,
}
```

Space-efficient probabilistic membership filter using Kirsch-Mitzenmacher double
hashing (`h_i = (wyhash + i * (fnv1a | 1)) mod m`) over dense 64-bit `Vec[i64]` words.
Guarantees zero false negatives and tunable low false-positive rates.

### `DynBitSet` · [L1406](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1406)

```grace
pub struct DynBitSet {
    words: Vec[i64],
    nbits: i64,
}
```

Dynamically growable 64-bit word bitset with hardware `popcnt`/`ctz`/`clz` scans
and full in-place set algebra (`union_with`, `intersect_with`, `xor_with`,
`difference_with`, `invert`). Unused tail bits `>= nbits` are always kept zero.

## Methods

### `BTreeMap.new` · [L116](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L116)

```grace
pub fn new() -> BTreeMap
```

Creates an empty `BTreeMap`.

### `BTreeMap.is_empty` · [L130](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L130)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the map contains zero entries.

### `BTreeMap.len` · [L135](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L135)

```grace
pub fn len(self) -> i64
```

Returns the number of key-value pairs in the map.

### `BTreeMap.clear` · [L140](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L140)

```grace
pub fn clear(mut self)
```

Removes all entries and resets internal node pools.

### `BTreeMap.insert` · [L249](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L249)

```grace
pub fn insert(mut self, key: i64, val: i64) -> bool
```

Inserts `(key, val)`. Returns `true` if `key` was newly inserted, or `false` if
`key` already existed (updating its value to `val`).

### `BTreeMap.get_or` · [L313](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L313)

```grace
pub fn get_or(self, key: i64, default_val: i64) -> i64
```

Returns the value associated with `key`, or `default_val` if absent.

### `BTreeMap.contains` · [L331](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L331)

```grace
pub fn contains(self, key: i64) -> bool
```

Returns `true` if `key` is present in the map.

### `BTreeMap.remove` · [L565](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L565)

```grace
pub fn remove(mut self, key: i64) -> bool
```

Removes `key` from the map using full B-Tree rebalancing (borrow/merge, zero tombstones).
Returns `true` if `key` was present and removed.

### `BTreeMap.min_key` · [L585](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L585)

```grace
pub fn min_key(self) -> i64
```

Returns the smallest key in the map, or `0` if empty.

### `BTreeMap.min_val` · [L597](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L597)

```grace
pub fn min_val(self) -> i64
```

Returns the value associated with the smallest key, or `0` if empty.

### `BTreeMap.max_key` · [L609](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L609)

```grace
pub fn max_key(self) -> i64
```

Returns the largest key in the map, or `0` if empty.

### `BTreeMap.max_val` · [L621](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L621)

```grace
pub fn max_val(self) -> i64
```

Returns the value associated with the largest key, or `0` if empty.

### `BTreeMap.lower_bound_key` · [L633](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L633)

```grace
pub fn lower_bound_key(self, key: i64) -> i64
```

Returns the smallest key `>= key`, or `-1` if no such key exists.

### `BTreeMap.keys` · [L678](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L678)

```grace
pub fn keys(self) -> Vec[i64]
```

Returns all keys in strictly ascending sorted order.

### `BTreeMap.values` · [L707](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L707)

```grace
pub fn values(self) -> Vec[i64]
```

Returns all values ordered by their corresponding keys ascending.

### `BTreeMap.range_keys` · [L749](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L749)

```grace
pub fn range_keys(self, lo: i64, hi: i64) -> Vec[i64]
```

Returns all keys in the inclusive range `[lo, hi]` in ascending order in O(log N + K).

### `BTreeMap.verify_invariants` · [L825](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L825)

```grace
pub fn verify_invariants(self) -> bool
```

Validates all B-Tree structural, occupancy, leaf-depth, and strict-ordering invariants.

### `BTreeSet.new` · [L852](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L852)

```grace
pub fn new() -> BTreeSet
```

Creates an empty `BTreeSet`.

### `BTreeSet.insert` · [L859](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L859)

```grace
pub fn insert(mut self, key: i64) -> bool
```

Inserts `key` into the set; returns `true` if newly added.

### `BTreeSet.contains` · [L864](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L864)

```grace
pub fn contains(self, key: i64) -> bool
```

Returns `true` if `key` is in the set.

### `BTreeSet.remove` · [L869](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L869)

```grace
pub fn remove(mut self, key: i64) -> bool
```

Removes `key` from the set; returns `true` if it was present.

### `BTreeSet.len` · [L874](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L874)

```grace
pub fn len(self) -> i64
```

Returns the number of elements in the set.

### `BTreeSet.is_empty` · [L879](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L879)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the set contains zero elements.

### `BTreeSet.min` · [L884](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L884)

```grace
pub fn min(self) -> i64
```

Returns the minimum element in the set, or `0` if empty.

### `BTreeSet.max` · [L889](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L889)

```grace
pub fn max(self) -> i64
```

Returns the maximum element in the set, or `0` if empty.

### `BTreeSet.range` · [L894](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L894)

```grace
pub fn range(self, lo: i64, hi: i64) -> Vec[i64]
```

Returns all elements in the inclusive range `[lo, hi]` in sorted ascending order.

### `BTreeSet.to_vec` · [L899](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L899)

```grace
pub fn to_vec(self) -> Vec[i64]
```

Returns all elements in strictly sorted ascending order.

### `BTreeSet.clear` · [L904](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L904)

```grace
pub fn clear(mut self)
```

Removes all elements from the set.

### `LruCache.new` · [L932](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L932)

```grace
pub fn new(capacity: i64) -> LruCache
```

Creates an empty `LruCache` with maximum `capacity` entries.

### `LruCache.get_or` · [L992](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L992)

```grace
pub fn get_or(mut self, key: i64, default_val: i64) -> i64
```

Returns the value for `key` and promotes it to MRU head in O(1), or returns
`default_val` if absent.

### `LruCache.peek_or` · [L1002](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1002)

```grace
pub fn peek_or(self, key: i64, default_val: i64) -> i64
```

Returns the value for `key` without modifying recency order, or `default_val` if absent.

### `LruCache.put` · [L1012](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1012)

```grace
pub fn put(mut self, key: i64, val: i64)
```

Inserts or updates `(key, val)` and promotes it to MRU head. Evicts the LRU tail
in O(1) if the cache is at capacity.

### `LruCache.contains` · [L1054](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1054)

```grace
pub fn contains(self, key: i64) -> bool
```

Returns `true` if `key` is currently cached (without promoting).

### `LruCache.remove` · [L1059](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1059)

```grace
pub fn remove(mut self, key: i64) -> bool
```

Removes `key` from the cache and recycles its pool slot; returns `true` if present.

### `LruCache.len` · [L1072](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1072)

```grace
pub fn len(self) -> i64
```

Returns the number of cached entries.

### `LruCache.capacity` · [L1077](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1077)

```grace
pub fn capacity(self) -> i64
```

Returns the maximum capacity of the cache.

### `LruCache.is_empty` · [L1082](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1082)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if the cache contains zero entries.

### `LruCache.clear` · [L1087](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1087)

```grace
pub fn clear(mut self)
```

Removes all entries from the cache.

### `RingBuf.with_capacity` · [L1117](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1117)

```grace
pub fn with_capacity(cap: i64) -> RingBuf
```

Creates an empty `RingBuf` whose capacity is rounded up to a power of two (`>= 1`).

### `RingBuf.new` · [L1128](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1128)

```grace
pub fn new() -> RingBuf
```

Creates an empty `RingBuf` with default power-of-2 capacity 16.

### `RingBuf.push_back` · [L1151](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1151)

```grace
pub fn push_back(mut self, v: i64)
```

Appends `v` to the back of the ring buffer (doubling capacity if full).

### `RingBuf.push_front` · [L1161](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1161)

```grace
pub fn push_front(mut self, v: i64)
```

Prepends `v` to the front of the ring buffer (doubling capacity if full).

### `RingBuf.try_push_back` · [L1171](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1171)

```grace
pub fn try_push_back(mut self, v: i64) -> bool
```

Bounded push to back without growing; returns `false` if already full.

### `RingBuf.try_push_front` · [L1182](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1182)

```grace
pub fn try_push_front(mut self, v: i64) -> bool
```

Bounded push to front without growing; returns `false` if already full.

### `RingBuf.pop_front` · [L1193](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1193)

```grace
pub fn pop_front(mut self) -> i64
```

Removes and returns the front element, or `0` if empty.

### `RingBuf.pop_back` · [L1204](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1204)

```grace
pub fn pop_back(mut self) -> i64
```

Removes and returns the back element, or `0` if empty.

### `RingBuf.peek_front` · [L1214](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1214)

```grace
pub fn peek_front(self) -> i64
```

Returns the front element without removing it, or `0` if empty.

### `RingBuf.peek_back` · [L1222](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1222)

```grace
pub fn peek_back(self) -> i64
```

Returns the back element without removing it, or `0` if empty.

### `RingBuf.get` · [L1230](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1230)

```grace
pub fn get(self, idx: i64) -> i64
```

Returns the logical element at `idx` (`0 <= idx < len()`), or `0` if out of bounds.

### `RingBuf.set` · [L1238](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1238)

```grace
pub fn set(mut self, idx: i64, v: i64)
```

Overwrites the logical element at `idx` (`0 <= idx < len()`) with `v`.

### `RingBuf.len` · [L1246](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1246)

```grace
pub fn len(self) -> i64
```

Returns the number of elements currently stored.

### `RingBuf.capacity` · [L1251](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1251)

```grace
pub fn capacity(self) -> i64
```

Returns the current power-of-2 buffer capacity.

### `RingBuf.is_empty` · [L1256](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1256)

```grace
pub fn is_empty(self) -> bool
```

Returns `true` if `len() == 0`.

### `RingBuf.is_full` · [L1261](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1261)

```grace
pub fn is_full(self) -> bool
```

Returns `true` if `len() == capacity()`.

### `RingBuf.clear` · [L1266](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1266)

```grace
pub fn clear(mut self)
```

Removes all elements while retaining allocated buffer capacity.

### `BloomFilter.new` · [L1289](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1289)

```grace
pub fn new(expected_items: i64, bits_per_item: i64) -> BloomFilter
```

Creates an empty `BloomFilter` sized for `expected_items` at `bits_per_item` bits
per item, automatically computing the optimal hash count `k = round(bits_per_item * ln(2))`.

### `BloomFilter.insert_i64` · [L1350](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1350)

```grace
pub fn insert_i64(mut self, v: i64)
```

Inserts 64-bit integer `v` into the filter.

### `BloomFilter.might_contain_i64` · [L1357](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1357)

```grace
pub fn might_contain_i64(self, v: i64) -> bool
```

Returns `false` if `v` is definitely not in the set, or `true` if it might be.

### `BloomFilter.insert_str` · [L1364](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1364)

```grace
pub fn insert_str(mut self, s: str)
```

Inserts UTF-8 string `s` into the filter.

### `BloomFilter.might_contain_str` · [L1371](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1371)

```grace
pub fn might_contain_str(self, s: str) -> bool
```

Returns `false` if `s` is definitely not in the set, or `true` if it might be.

### `BloomFilter.bit_count` · [L1378](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1378)

```grace
pub fn bit_count(self) -> i64
```

Returns the total number of bits in the filter's bit array.

### `BloomFilter.hash_count` · [L1383](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1383)

```grace
pub fn hash_count(self) -> i64
```

Returns the number of hash probes `k` used per element.

### `BloomFilter.clear` · [L1388](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1388)

```grace
pub fn clear(mut self)
```

Resets all bits in the filter to 0 while preserving size and `k`.

### `DynBitSet.new` · [L1413](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1413)

```grace
pub fn new(nbits: i64) -> DynBitSet
```

Creates a zero-initialized `DynBitSet` with `nbits` addressable bits.

### `DynBitSet.bit_len` · [L1426](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1426)

```grace
pub fn bit_len(self) -> i64
```

Returns the current number of addressable bits.

### `DynBitSet.resize` · [L1442](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1442)

```grace
pub fn resize(mut self, nbits: i64)
```

Resizes the bitset to `nbits` bits, zero-extending on growth and truncating/masking on shrink.

### `DynBitSet.set` · [L1465](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1465)

```grace
pub fn set(mut self, bit: i64)
```

Sets bit `bit` to 1, automatically growing the bitset if `bit >= bit_len()`.

### `DynBitSet.clear` · [L1478](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1478)

```grace
pub fn clear(mut self, bit: i64)
```

Clears bit `bit` to 0 (no-op if out of bounds).

### `DynBitSet.test` · [L1488](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1488)

```grace
pub fn test(self, bit: i64) -> bool
```

Returns `true` if bit `bit` is set (`false` if out of bounds).

### `DynBitSet.toggle` · [L1498](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1498)

```grace
pub fn toggle(mut self, bit: i64)
```

Flips bit `bit`, automatically growing the bitset if `bit >= bit_len()`.

### `DynBitSet.count` · [L1511](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1511)

```grace
pub fn count(self) -> i64
```

Returns the total number of set bits using hardware `bits.popcnt`.

### `DynBitSet.next_set` · [L1523](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1523)

```grace
pub fn next_set(self, from: i64) -> i64
```

Returns the smallest set bit index `>= from` using `bits.ctz`, or `-1` if none.

### `DynBitSet.prev_set` · [L1550](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1550)

```grace
pub fn prev_set(self, from: i64) -> i64
```

Returns the largest set bit index `<= from` using `bits.clz`, or `-1` if none.

### `DynBitSet.union_with` · [L1576](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1576)

```grace
pub fn union_with(mut self, other: DynBitSet)
```

Computes in-place bitwise union `self |= other` (growing if `other` is larger).

### `DynBitSet.intersect_with` · [L1589](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1589)

```grace
pub fn intersect_with(mut self, other: DynBitSet)
```

Computes in-place bitwise intersection `self &= other`.

### `DynBitSet.xor_with` · [L1605](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1605)

```grace
pub fn xor_with(mut self, other: DynBitSet)
```

Computes in-place symmetric difference `self ^= other` (growing if `other` is larger).

### `DynBitSet.difference_with` · [L1618](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1618)

```grace
pub fn difference_with(mut self, other: DynBitSet)
```

Computes in-place set difference `self &= ~other`.

### `DynBitSet.invert` · [L1630](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1630)

```grace
pub fn invert(mut self)
```

Inverts all addressable bits `[0..nbits)` in place (keeping tail bits zero).

### `DynBitSet.clear_all` · [L1641](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1641)

```grace
pub fn clear_all(mut self)
```

Resets all bits to 0 without changing `nbits`.

### `DynBitSet.to_vec_ones` · [L1651](https://github.com/egoist/grace/blob/master/std/collections_ext.grace#L1651)

```grace
pub fn to_vec_ones(self) -> Vec[i64]
```

Returns all set bit indices in strictly ascending order using `ctz` + `blsr`.

