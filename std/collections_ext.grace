//! Grace Extended Pure-Grace Ordered & Specialized Collections (`std.collections_ext`).
//!
//! 100% pure Grace, zero C runtime extensions, deterministic RAII scope-exit drops,
//! and zero per-node heap bloat:
//! - `BTreeMap`    : Cache-friendly order-16 B-Tree (`B = 16`, up to 31 keys/node) in flat
//!                   SoA pools with full CLRS split/borrow/merge deletion (zero tombstones)
//!                   and O(log N + K) range queries.
//! - `BTreeSet`    : Ordered set of `i64` keys built directly on `BTreeMap`.
//! - `LruCache`    : O(1) `HashMap` + intrusive doubly-linked list over a flat `Vec[i64]`
//!                   node pool with free-list recycling.
//! - `RingBuf`     : Power-of-2 bitmask ring buffer with O(1) double-ended push/pop,
//!                   random-access `get`/`set`, and in-place power-of-2 doubling.
//! - `BloomFilter` : Kirsch-Mitzenmacher double hashing (WyHash + FNV-1a) over dense
//!                   64-bit `Vec[i64]` bit words with optimal hash-count selection.
//! - `DynBitSet`   : Dynamically growable 64-bit word bitset with hardware `popcnt`,
//!                   `ctz`, `clz` scans and full in-place set algebra.

use std.str
use std.bits
use std.hash
use std.collections.{HashMap}

// ===========================================================================
// Constants
// ===========================================================================

// B-Tree order B = 16 (minimum degree t = 16):
//   - Non-root nodes hold [15..=31] keys and [16..=32] children
//   - Root holds [1..=31] keys (when non-empty)
//   - Flat SoA pools use power-of-2 stride 32 (`nid << 5`) for zero-mul addressing
const BTREE_B: i64        = 16
const BTREE_MIN_KEYS: i64 = 15
const BTREE_MAX_KEYS: i64 = 31
const BTREE_STRIDE: i64   = 32

// Hash constants for BloomFilter (WyHash seed + 64-bit FNV-1a + Murmur3 fmix64)
const BLOOM_WYHASH_SEED: i64 = 2611923443488327891   // 0x243F6A8885A308D3
const FNV1A_OFFSET: i64      = -3750763034362895579  // 0xCBF29CE484222325
const FNV1A_PRIME: i64       = 1099511628211         // 0x00000100000001B3
const FMIX64_MUL1: i64       = -49064778989728563    // 0xFF51AFD7ED558CCD
const FMIX64_MUL2: i64       = -4265267296055464877  // 0xC4CEB9FE1A85EC53

// ===========================================================================
// Internal Helpers
// ===========================================================================

@inline
fn next_pow2(n: i64) -> i64 {
    if n <= 1 {
        return 1
    }
    var p: i64 = 1
    while p < n {
        if p >= 0x2000000000000000 {
            return p
        }
        p = p << 1
    }
    p
}

@inline
fn fnv1a_i64(v: i64) -> i64 {
    var h: i64 = FNV1A_OFFSET
    var x = v
    var i: i64 = 0
    while i < 8 {
        h = bits.mul_wrap(h ^ (x & 0xFF), FNV1A_PRIME)
        x = bits.lshr(x, 8)
        i += 1
    }
    h = h ^ bits.lshr(h, 33)
    h = bits.mul_wrap(h, FMIX64_MUL1)
    h = h ^ bits.lshr(h, 33)
    h = bits.mul_wrap(h, FMIX64_MUL2)
    h ^ bits.lshr(h, 33)
}

@inline
fn fnv1a_str(s: str) -> i64 {
    var h: i64 = FNV1A_OFFSET
    let n = str.len(s)
    var i: i64 = 0
    while i < n {
        h = bits.mul_wrap(h ^ str.byte_at(s, i), FNV1A_PRIME)
        i += 1
    }
    h = h ^ bits.lshr(h, 33)
    h = bits.mul_wrap(h, FMIX64_MUL1)
    h = h ^ bits.lshr(h, 33)
    h = bits.mul_wrap(h, FMIX64_MUL2)
    h ^ bits.lshr(h, 33)
}

// ===========================================================================
// 1. BTreeMap — Cache-Friendly Order-16 Flat-SoA B-Tree (`i64 -> i64`)
// ===========================================================================

/// Ordered map from `i64` to `i64` backed by a cache-friendly B-Tree (`B = 16`, up to
/// 31 keys per node) stored in flat Structure-of-Arrays (SoA) `Vec[i64]` pools with
/// free-list node reclamation and full CLRS split/borrow/merge balancing.
@derive(Clone)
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

impl BTreeMap {
    /// Creates an empty `BTreeMap`.
    pub fn new() -> BTreeMap {
        BTreeMap {
            root: -1,
            count: 0,
            node_keys: Vec[i64].new(),
            node_vals: Vec[i64].new(),
            node_children: Vec[i64].new(),
            node_len: Vec[i64].new(),
            node_is_leaf: Vec[i64].new(),
            free_nodes: Vec[i64].new(),
        }
    }

    /// Returns `true` if the map contains zero entries.
    pub fn is_empty(self) -> bool {
        self.count == 0
    }

    /// Returns the number of key-value pairs in the map.
    pub fn len(self) -> i64 {
        self.count
    }

    /// Removes all entries and resets internal node pools.
    pub fn clear(mut self) {
        self.root = -1
        self.count = 0
        self.node_keys.clear()
        self.node_vals.clear()
        self.node_children.clear()
        self.node_len.clear()
        self.node_is_leaf.clear()
        self.free_nodes.clear()
    }

    fn alloc_node(mut self, is_leaf: i64) -> i64 {
        if self.free_nodes.len() > 0 {
            let nid = self.free_nodes.pop()
            self.node_len[nid] = 0
            self.node_is_leaf[nid] = is_leaf
            return nid
        }
        let nid = self.node_len.len()
        self.node_len.push(0)
        self.node_is_leaf.push(is_leaf)
        var i: i64 = 0
        while i < BTREE_STRIDE {
            self.node_keys.push(0)
            self.node_vals.push(0)
            self.node_children.push(-1)
            i += 1
        }
        nid
    }

    fn free_node(mut self, nid: i64) {
        self.node_len[nid] = 0
        self.free_nodes.push(nid)
    }

    /// Binary search inside `nid` returning the smallest slot `i in 0..len` with `keys[i] >= key`.
    @inline
    fn node_lower_bound(self, nid: i64, key: i64) -> i64 {
        var lo: i64 = 0
        var hi: i64 = self.node_len[nid]
        let base = nid << 5
        while lo < hi {
            let mid = (lo + hi) >> 1
            if self.node_keys[base + mid] < key {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        lo
    }

    /// Splits full child `parent.children[child_idx]` (31 keys) into two 15-key nodes
    /// and promotes its median key (index 15) into non-full `parent`.
    fn split_child(mut self, parent: i64, child_idx: i64) {
        let p_base = parent << 5
        let y = self.node_children[p_base + child_idx]
        let y_leaf = self.node_is_leaf[y]
        let z = self.alloc_node(y_leaf)
        let y_base = y << 5
        let z_base = z << 5

        let med_k = self.node_keys[y_base + BTREE_MIN_KEYS]
        let med_v = self.node_vals[y_base + BTREE_MIN_KEYS]

        // Copy upper half keys/vals [16..30] from y into z[0..14]
        var j: i64 = 0
        while j < BTREE_MIN_KEYS {
            self.node_keys[z_base + j] = self.node_keys[y_base + BTREE_B + j]
            self.node_vals[z_base + j] = self.node_vals[y_base + BTREE_B + j]
            j += 1
        }

        // Copy upper half children [16..31] from y into z[0..15] if internal
        if y_leaf == 0 {
            var cj: i64 = 0
            while cj < BTREE_B {
                self.node_children[z_base + cj] = self.node_children[y_base + BTREE_B + cj]
                cj += 1
            }
        }

        self.node_len[y] = BTREE_MIN_KEYS
        self.node_len[z] = BTREE_MIN_KEYS

        // Shift parent's children right to insert z at child_idx + 1
        let p_len = self.node_len[parent]
        var c = p_len
        while c >= child_idx + 1 {
            self.node_children[p_base + c + 1] = self.node_children[p_base + c]
            c -= 1
        }
        self.node_children[p_base + child_idx + 1] = z

        // Shift parent's keys/vals right to insert median at child_idx
        var k = p_len - 1
        while k >= child_idx {
            self.node_keys[p_base + k + 1] = self.node_keys[p_base + k]
            self.node_vals[p_base + k + 1] = self.node_vals[p_base + k]
            k -= 1
        }
        self.node_keys[p_base + child_idx] = med_k
        self.node_vals[p_base + child_idx] = med_v
        self.node_len[parent] = p_len + 1
    }

    /// Inserts `(key, val)`. Returns `true` if `key` was newly inserted, or `false` if
    /// `key` already existed (updating its value to `val`).
    pub fn insert(mut self, key: i64, val: i64) -> bool {
        if self.root < 0 {
            let r = self.alloc_node(1)
            let rb = r << 5
            self.node_keys[rb] = key
            self.node_vals[rb] = val
            self.node_len[r] = 1
            self.root = r
            self.count = 1
            return true
        }

        if self.node_len[self.root] == BTREE_MAX_KEYS {
            let old_root = self.root
            let new_root = self.alloc_node(0)
            self.node_children[new_root << 5] = old_root
            self.root = new_root
            self.split_child(new_root, 0)
        }

        var cur = self.root
        while true {
            let n = self.node_len[cur]
            let base = cur << 5
            var idx = self.node_lower_bound(cur, key)

            if idx < n && self.node_keys[base + idx] == key {
                self.node_vals[base + idx] = val
                return false
            }

            if self.node_is_leaf[cur] != 0 {
                var s = n - 1
                while s >= idx {
                    self.node_keys[base + s + 1] = self.node_keys[base + s]
                    self.node_vals[base + s + 1] = self.node_vals[base + s]
                    s -= 1
                }
                self.node_keys[base + idx] = key
                self.node_vals[base + idx] = val
                self.node_len[cur] = n + 1
                self.count += 1
                return true
            }

            var child = self.node_children[base + idx]
            if self.node_len[child] == BTREE_MAX_KEYS {
                self.split_child(cur, idx)
                let promoted = self.node_keys[base + idx]
                if key == promoted {
                    self.node_vals[base + idx] = val
                    return false
                }
                if key > promoted {
                    idx += 1
                }
                child = self.node_children[base + idx]
            }
            cur = child
        }
        false
    }

    /// Returns the value associated with `key`, or `default_val` if absent.
    pub fn get_or(self, key: i64, default_val: i64) -> i64 {
        var cur = self.root
        while cur >= 0 {
            let n = self.node_len[cur]
            let base = cur << 5
            let idx = self.node_lower_bound(cur, key)
            if idx < n && self.node_keys[base + idx] == key {
                return self.node_vals[base + idx]
            }
            if self.node_is_leaf[cur] != 0 {
                return default_val
            }
            cur = self.node_children[base + idx]
        }
        default_val
    }

    /// Returns `true` if `key` is present in the map.
    pub fn contains(self, key: i64) -> bool {
        var cur = self.root
        while cur >= 0 {
            let n = self.node_len[cur]
            let base = cur << 5
            let idx = self.node_lower_bound(cur, key)
            if idx < n && self.node_keys[base + idx] == key {
                return true
            }
            if self.node_is_leaf[cur] != 0 {
                return false
            }
            cur = self.node_children[base + idx]
        }
        false
    }

    /// Rotates a key from left sibling `parent.children[idx - 1]` through `parent[idx - 1]`
    /// into `parent.children[idx]`.
    fn borrow_from_left(mut self, parent: i64, idx: i64) {
        let p_base = parent << 5
        let child = self.node_children[p_base + idx]
        let sib = self.node_children[p_base + idx - 1]
        let c_base = child << 5
        let s_base = sib << 5
        let c_len = self.node_len[child]
        let s_len = self.node_len[sib]

        // Shift child's keys/vals right by 1
        var i = c_len - 1
        while i >= 0 {
            self.node_keys[c_base + i + 1] = self.node_keys[c_base + i]
            self.node_vals[c_base + i + 1] = self.node_vals[c_base + i]
            i -= 1
        }

        // Shift child's children right by 1 and transfer sib's rightmost child
        if self.node_is_leaf[child] == 0 {
            var ci = c_len
            while ci >= 0 {
                self.node_children[c_base + ci + 1] = self.node_children[c_base + ci]
                ci -= 1
            }
            self.node_children[c_base] = self.node_children[s_base + s_len]
        }

        // Move separator from parent into child[0], and sib's rightmost key up to parent
        self.node_keys[c_base] = self.node_keys[p_base + idx - 1]
        self.node_vals[c_base] = self.node_vals[p_base + idx - 1]
        self.node_keys[p_base + idx - 1] = self.node_keys[s_base + s_len - 1]
        self.node_vals[p_base + idx - 1] = self.node_vals[s_base + s_len - 1]

        self.node_len[child] = c_len + 1
        self.node_len[sib] = s_len - 1
    }

    /// Rotates a key from right sibling `parent.children[idx + 1]` through `parent[idx]`
    /// into `parent.children[idx]`.
    fn borrow_from_right(mut self, parent: i64, idx: i64) {
        let p_base = parent << 5
        let child = self.node_children[p_base + idx]
        let sib = self.node_children[p_base + idx + 1]
        let c_base = child << 5
        let s_base = sib << 5
        let c_len = self.node_len[child]
        let s_len = self.node_len[sib]

        // Append separator from parent into child[c_len]
        self.node_keys[c_base + c_len] = self.node_keys[p_base + idx]
        self.node_vals[c_base + c_len] = self.node_vals[p_base + idx]

        // Transfer sib's leftmost child if internal
        if self.node_is_leaf[child] == 0 {
            self.node_children[c_base + c_len + 1] = self.node_children[s_base]
        }

        // Move sib's leftmost key up to parent
        self.node_keys[p_base + idx] = self.node_keys[s_base]
        self.node_vals[p_base + idx] = self.node_vals[s_base]

        // Shift sib's remaining keys/vals left by 1
        var i: i64 = 1
        while i < s_len {
            self.node_keys[s_base + i - 1] = self.node_keys[s_base + i]
            self.node_vals[s_base + i - 1] = self.node_vals[s_base + i]
            i += 1
        }

        // Shift sib's children left by 1 if internal
        if self.node_is_leaf[sib] == 0 {
            var ci: i64 = 1
            while ci <= s_len {
                self.node_children[s_base + ci - 1] = self.node_children[s_base + ci]
                ci += 1
            }
        }

        self.node_len[child] = c_len + 1
        self.node_len[sib] = s_len - 1
    }

    /// Merges `parent[idx]` and `parent.children[idx + 1]` into `parent.children[idx]`,
    /// freeing the right sibling back into the node pool.
    fn merge_children(mut self, parent: i64, idx: i64) {
        let p_base = parent << 5
        let left = self.node_children[p_base + idx]
        let right = self.node_children[p_base + idx + 1]
        let l_base = left << 5
        let r_base = right << 5
        let l_len = self.node_len[left]
        let r_len = self.node_len[right]

        // Pull separator down into left[l_len]
        self.node_keys[l_base + l_len] = self.node_keys[p_base + idx]
        self.node_vals[l_base + l_len] = self.node_vals[p_base + idx]

        // Append right's keys/vals into left
        var i: i64 = 0
        while i < r_len {
            self.node_keys[l_base + l_len + 1 + i] = self.node_keys[r_base + i]
            self.node_vals[l_base + l_len + 1 + i] = self.node_vals[r_base + i]
            i += 1
        }

        // Append right's children into left if internal
        if self.node_is_leaf[left] == 0 {
            var ci: i64 = 0
            while ci <= r_len {
                self.node_children[l_base + l_len + 1 + ci] = self.node_children[r_base + ci]
                ci += 1
            }
        }

        self.node_len[left] = l_len + 1 + r_len

        // Remove separator key/val and right child pointer from parent
        let p_len = self.node_len[parent]
        var k = idx + 1
        while k < p_len {
            self.node_keys[p_base + k - 1] = self.node_keys[p_base + k]
            self.node_vals[p_base + k - 1] = self.node_vals[p_base + k]
            k += 1
        }
        var c = idx + 2
        while c <= p_len {
            self.node_children[p_base + c - 1] = self.node_children[p_base + c]
            c += 1
        }
        self.node_len[parent] = p_len - 1
        self.free_node(right)
    }

    /// CLRS single-pass top-down B-Tree delete. Precondition: `nid == root` or `len(nid) >= B`.
    fn delete_from_node(mut self, nid: i64, key: i64) -> bool {
        let n = self.node_len[nid]
        let base = nid << 5
        let idx = self.node_lower_bound(nid, key)

        if idx < n && self.node_keys[base + idx] == key {
            // Case 1: key is in leaf node -> remove directly
            if self.node_is_leaf[nid] != 0 {
                var i = idx + 1
                while i < n {
                    self.node_keys[base + i - 1] = self.node_keys[base + i]
                    self.node_vals[base + i - 1] = self.node_vals[base + i]
                    i += 1
                }
                self.node_len[nid] = n - 1
                self.count -= 1
                return true
            }

            // Case 2: key is in internal node
            let left_child = self.node_children[base + idx]
            let right_child = self.node_children[base + idx + 1]

            // Case 2a: left child has >= B keys -> replace with in-order predecessor
            if self.node_len[left_child] >= BTREE_B {
                var cur = left_child
                while self.node_is_leaf[cur] == 0 {
                    cur = self.node_children[(cur << 5) + self.node_len[cur]]
                }
                let last = self.node_len[cur] - 1
                let pred_k = self.node_keys[(cur << 5) + last]
                let pred_v = self.node_vals[(cur << 5) + last]
                self.node_keys[base + idx] = pred_k
                self.node_vals[base + idx] = pred_v
                return self.delete_from_node(left_child, pred_k)
            }

            // Case 2b: right child has >= B keys -> replace with in-order successor
            if self.node_len[right_child] >= BTREE_B {
                var cur = right_child
                while self.node_is_leaf[cur] == 0 {
                    cur = self.node_children[cur << 5]
                }
                let succ_k = self.node_keys[cur << 5]
                let succ_v = self.node_vals[cur << 5]
                self.node_keys[base + idx] = succ_k
                self.node_vals[base + idx] = succ_v
                return self.delete_from_node(right_child, succ_k)
            }

            // Case 2c: both children have MIN_KEYS (15) -> merge key + right into left
            self.merge_children(nid, idx)
            return self.delete_from_node(left_child, key)
        }

        // Case 3: key is not in nid
        if self.node_is_leaf[nid] != 0 {
            return false
        }

        var target = self.node_children[base + idx]
        if self.node_len[target] < BTREE_B {
            let has_left = idx > 0
            let has_right = idx < n
            if has_left && self.node_len[self.node_children[base + idx - 1]] >= BTREE_B {
                self.borrow_from_left(nid, idx)
            } else if has_right && self.node_len[self.node_children[base + idx + 1]] >= BTREE_B {
                self.borrow_from_right(nid, idx)
            } else if has_right {
                self.merge_children(nid, idx)
                target = self.node_children[base + idx]
            } else {
                self.merge_children(nid, idx - 1)
                target = self.node_children[base + idx - 1]
            }
        }
        self.delete_from_node(target, key)
    }

    /// Removes `key` from the map using full B-Tree rebalancing (borrow/merge, zero tombstones).
    /// Returns `true` if `key` was present and removed.
    pub fn remove(mut self, key: i64) -> bool {
        if self.root < 0 {
            return false
        }
        let removed = self.delete_from_node(self.root, key)
        // Always check root collapse even if `removed == false`, because Case 3b may have
        // merged a 1-key root's two children into a single 31-key child.
        if self.root >= 0 && self.node_len[self.root] == 0 {
            let old_root = self.root
            if self.node_is_leaf[old_root] != 0 {
                self.root = -1
            } else {
                self.root = self.node_children[old_root << 5]
            }
            self.free_node(old_root)
        }
        removed
    }

    /// Returns the smallest key in the map, or `0` if empty.
    pub fn min_key(self) -> i64 {
        if self.root < 0 {
            return 0
        }
        var cur = self.root
        while self.node_is_leaf[cur] == 0 {
            cur = self.node_children[cur << 5]
        }
        self.node_keys[cur << 5]
    }

    /// Returns the value associated with the smallest key, or `0` if empty.
    pub fn min_val(self) -> i64 {
        if self.root < 0 {
            return 0
        }
        var cur = self.root
        while self.node_is_leaf[cur] == 0 {
            cur = self.node_children[cur << 5]
        }
        self.node_vals[cur << 5]
    }

    /// Returns the largest key in the map, or `0` if empty.
    pub fn max_key(self) -> i64 {
        if self.root < 0 {
            return 0
        }
        var cur = self.root
        while self.node_is_leaf[cur] == 0 {
            cur = self.node_children[(cur << 5) + self.node_len[cur]]
        }
        self.node_keys[(cur << 5) + self.node_len[cur] - 1]
    }

    /// Returns the value associated with the largest key, or `0` if empty.
    pub fn max_val(self) -> i64 {
        if self.root < 0 {
            return 0
        }
        var cur = self.root
        while self.node_is_leaf[cur] == 0 {
            cur = self.node_children[(cur << 5) + self.node_len[cur]]
        }
        self.node_vals[(cur << 5) + self.node_len[cur] - 1]
    }

    /// Returns the smallest key `>= key`, or `-1` if no such key exists.
    pub fn lower_bound_key(self, key: i64) -> i64 {
        var cur = self.root
        var found = false
        var best: i64 = 0
        while cur >= 0 {
            let n = self.node_len[cur]
            let base = cur << 5
            let idx = self.node_lower_bound(cur, key)
            if idx < n {
                let k = self.node_keys[base + idx]
                if k == key {
                    return k
                }
                best = k
                found = true
            }
            if self.node_is_leaf[cur] != 0 {
                break
            }
            cur = self.node_children[base + idx]
        }
        if found { best } else { -1 }
    }

    fn collect_keys(self, nid: i64, mut out: Vec[i64]) {
        let n = self.node_len[nid]
        let base = nid << 5
        if self.node_is_leaf[nid] != 0 {
            var i: i64 = 0
            while i < n {
                out.push(self.node_keys[base + i])
                i += 1
            }
            return
        }
        var i: i64 = 0
        while i < n {
            self.collect_keys(self.node_children[base + i], mut out)
            out.push(self.node_keys[base + i])
            i += 1
        }
        self.collect_keys(self.node_children[base + n], mut out)
    }

    /// Returns all keys in strictly ascending sorted order.
    pub fn keys(self) -> Vec[i64] {
        var out = Vec[i64].with_capacity(self.count)
        if self.root >= 0 {
            self.collect_keys(self.root, mut out)
        }
        out
    }

    fn collect_values(self, nid: i64, mut out: Vec[i64]) {
        let n = self.node_len[nid]
        let base = nid << 5
        if self.node_is_leaf[nid] != 0 {
            var i: i64 = 0
            while i < n {
                out.push(self.node_vals[base + i])
                i += 1
            }
            return
        }
        var i: i64 = 0
        while i < n {
            self.collect_values(self.node_children[base + i], mut out)
            out.push(self.node_vals[base + i])
            i += 1
        }
        self.collect_values(self.node_children[base + n], mut out)
    }

    /// Returns all values ordered by their corresponding keys ascending.
    pub fn values(self) -> Vec[i64] {
        var out = Vec[i64].with_capacity(self.count)
        if self.root >= 0 {
            self.collect_values(self.root, mut out)
        }
        out
    }

    fn collect_range_keys(self, nid: i64, lo: i64, hi: i64, mut out: Vec[i64]) {
        let n = self.node_len[nid]
        let base = nid << 5
        var i = self.node_lower_bound(nid, lo)
        if self.node_is_leaf[nid] != 0 {
            while i < n {
                let k = self.node_keys[base + i]
                if k > hi {
                    return
                }
                out.push(k)
                i += 1
            }
            return
        }
        // Visit child[i] only if keys strictly less than key[i] can still be >= lo
        if i == n || self.node_keys[base + i] > lo {
            self.collect_range_keys(self.node_children[base + i], lo, hi, mut out)
        }
        while i < n {
            let k = self.node_keys[base + i]
            if k > hi {
                return
            }
            out.push(k)
            i += 1
            if k == hi {
                return
            }
            self.collect_range_keys(self.node_children[base + i], lo, hi, mut out)
        }
    }

    /// Returns all keys in the inclusive range `[lo, hi]` in ascending order in O(log N + K).
    pub fn range_keys(self, lo: i64, hi: i64) -> Vec[i64] {
        var out = Vec[i64].new()
        if self.root < 0 || lo > hi {
            return out
        }
        self.collect_range_keys(self.root, lo, hi, mut out)
        out
    }

    fn verify_node(
        self,
        nid: i64,
        is_root: bool,
        has_lo: bool,
        lo: i64,
        has_hi: bool,
        hi: i64,
        depth: i64,
        mut stats: Vec[i64]
    ) -> bool {
        let n = self.node_len[nid]
        if is_root {
            if n < 1 || n > BTREE_MAX_KEYS {
                return false
            }
        } else {
            if n < BTREE_MIN_KEYS || n > BTREE_MAX_KEYS {
                return false
            }
        }
        let base = nid << 5
        var i: i64 = 0
        while i < n {
            let k = self.node_keys[base + i]
            if has_lo && k <= lo {
                return false
            }
            if has_hi && k >= hi {
                return false
            }
            if i > 0 && k <= self.node_keys[base + i - 1] {
                return false
            }
            i += 1
        }
        stats[1] = stats[1] + n

        if self.node_is_leaf[nid] != 0 {
            if stats[0] < 0 {
                stats[0] = depth
            } else if stats[0] != depth {
                return false
            }
            return true
        }

        // Verify all n + 1 children recursively with exact key bounds
        var ci: i64 = 0
        while ci <= n {
            let c_has_lo = if ci == 0 { has_lo } else { true }
            let c_lo = if ci == 0 { lo } else { self.node_keys[base + ci - 1] }
            let c_has_hi = if ci == n { has_hi } else { true }
            let c_hi = if ci == n { hi } else { self.node_keys[base + ci] }
            let child = self.node_children[base + ci]
            if child < 0 {
                return false
            }
            if !self.verify_node(child, false, c_has_lo, c_lo, c_has_hi, c_hi, depth + 1, mut stats) {
                return false
            }
            ci += 1
        }
        true
    }

    /// Validates all B-Tree structural, occupancy, leaf-depth, and strict-ordering invariants.
    pub fn verify_invariants(self) -> bool {
        if self.count == 0 {
            return self.root < 0
        }
        if self.root < 0 {
            return false
        }
        var stats = Vec[i64].new()
        stats.push(-1) // stats[0] = expected leaf depth
        stats.push(0)  // stats[1] = total key count visited
        let ok = self.verify_node(self.root, true, false, 0, false, 0, 0, mut stats)
        ok && stats[1] == self.count
    }
}

// ===========================================================================
// 2. BTreeSet — Ordered `i64` Set Built Cleanly on `BTreeMap`
// ===========================================================================

/// Ordered set of unique `i64` keys backed by `BTreeMap`.
@derive(Clone)
pub struct BTreeSet {
    map: BTreeMap,
}

impl BTreeSet {
    /// Creates an empty `BTreeSet`.
    pub fn new() -> BTreeSet {
        BTreeSet {
            map: BTreeMap.new(),
        }
    }

    /// Inserts `key` into the set; returns `true` if newly added.
    pub fn insert(mut self, key: i64) -> bool {
        self.map.insert(key, 1)
    }

    /// Returns `true` if `key` is in the set.
    pub fn contains(self, key: i64) -> bool {
        self.map.contains(key)
    }

    /// Removes `key` from the set; returns `true` if it was present.
    pub fn remove(mut self, key: i64) -> bool {
        self.map.remove(key)
    }

    /// Returns the number of elements in the set.
    pub fn len(self) -> i64 {
        self.map.len()
    }

    /// Returns `true` if the set contains zero elements.
    pub fn is_empty(self) -> bool {
        self.map.is_empty()
    }

    /// Returns the minimum element in the set, or `0` if empty.
    pub fn min(self) -> i64 {
        self.map.min_key()
    }

    /// Returns the maximum element in the set, or `0` if empty.
    pub fn max(self) -> i64 {
        self.map.max_key()
    }

    /// Returns all elements in the inclusive range `[lo, hi]` in sorted ascending order.
    pub fn range(self, lo: i64, hi: i64) -> Vec[i64] {
        self.map.range_keys(lo, hi)
    }

    /// Returns all elements in strictly sorted ascending order.
    pub fn to_vec(self) -> Vec[i64] {
        self.map.keys()
    }

    /// Removes all elements from the set.
    pub fn clear(mut self) {
        self.map.clear()
    }
}

// ===========================================================================
// 3. LruCache — O(1) HashMap + Flat-Pool Intrusive Doubly-Linked List
// ===========================================================================

/// O(1) Least-Recently-Used (LRU) cache (`i64 -> i64`) combining a SwissTable `HashMap`
/// index with an intrusive doubly-linked list stored in flat `Vec[i64]` pools and a
/// free list for zero per-entry heap allocation.
@derive(Clone)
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

impl LruCache {
    /// Creates an empty `LruCache` with maximum `capacity` entries.
    pub fn new(capacity: i64) -> LruCache {
        var cap = capacity
        if cap < 0 {
            cap = 0
        }
        LruCache {
            cap: cap,
            count: 0,
            head: -1,
            tail: -1,
            index: HashMap.with_capacity(cap),
            keys: Vec[i64].with_capacity(cap),
            vals: Vec[i64].with_capacity(cap),
            prev: Vec[i64].with_capacity(cap),
            next: Vec[i64].with_capacity(cap),
            free_list: Vec[i64].new(),
        }
    }

    @inline
    fn detach(mut self, nid: i64) {
        let p = self.prev[nid]
        let n = self.next[nid]
        if p >= 0 {
            self.next[p] = n
        } else {
            self.head = n
        }
        if n >= 0 {
            self.prev[n] = p
        } else {
            self.tail = p
        }
        self.prev[nid] = -1
        self.next[nid] = -1
    }

    @inline
    fn push_head(mut self, nid: i64) {
        self.prev[nid] = -1
        self.next[nid] = self.head
        if self.head >= 0 {
            self.prev[self.head] = nid
        } else {
            self.tail = nid
        }
        self.head = nid
    }

    @inline
    fn move_to_head(mut self, nid: i64) {
        if self.head == nid {
            return
        }
        self.detach(nid)
        self.push_head(nid)
    }

    /// Returns the value for `key` and promotes it to MRU head in O(1), or returns
    /// `default_val` if absent.
    pub fn get_or(mut self, key: i64, default_val: i64) -> i64 {
        let nid = self.index.get_or(key, -1)
        if nid < 0 {
            return default_val
        }
        self.move_to_head(nid)
        self.vals[nid]
    }

    /// Returns the value for `key` without modifying recency order, or `default_val` if absent.
    pub fn peek_or(self, key: i64, default_val: i64) -> i64 {
        let nid = self.index.get_or(key, -1)
        if nid < 0 {
            return default_val
        }
        self.vals[nid]
    }

    /// Inserts or updates `(key, val)` and promotes it to MRU head. Evicts the LRU tail
    /// in O(1) if the cache is at capacity.
    pub fn put(mut self, key: i64, val: i64) {
        if self.cap <= 0 {
            return
        }
        let existing = self.index.get_or(key, -1)
        if existing >= 0 {
            self.vals[existing] = val
            self.move_to_head(existing)
            return
        }
        if self.count >= self.cap {
            // Evict LRU tail and immediately reuse its node slot
            let victim = self.tail
            let vkey = self.keys[victim]
            self.detach(victim)
            let _ = self.index.remove(vkey)
            self.keys[victim] = key
            self.vals[victim] = val
            self.push_head(victim)
            self.index.insert(key, victim)
            return
        }
        var nid: i64 = 0
        if self.free_list.len() > 0 {
            nid = self.free_list.pop()
            self.keys[nid] = key
            self.vals[nid] = val
            self.prev[nid] = -1
            self.next[nid] = -1
        } else {
            nid = self.keys.len()
            self.keys.push(key)
            self.vals.push(val)
            self.prev.push(-1)
            self.next.push(-1)
        }
        self.push_head(nid)
        self.index.insert(key, nid)
        self.count += 1
    }

    /// Returns `true` if `key` is currently cached (without promoting).
    pub fn contains(self, key: i64) -> bool {
        self.index.contains(key)
    }

    /// Removes `key` from the cache and recycles its pool slot; returns `true` if present.
    pub fn remove(mut self, key: i64) -> bool {
        let nid = self.index.get_or(key, -1)
        if nid < 0 {
            return false
        }
        self.detach(nid)
        let _ = self.index.remove(key)
        self.free_list.push(nid)
        self.count -= 1
        true
    }

    /// Returns the number of cached entries.
    pub fn len(self) -> i64 {
        self.count
    }

    /// Returns the maximum capacity of the cache.
    pub fn capacity(self) -> i64 {
        self.cap
    }

    /// Returns `true` if the cache contains zero entries.
    pub fn is_empty(self) -> bool {
        self.count == 0
    }

    /// Removes all entries from the cache.
    pub fn clear(mut self) {
        self.index.clear()
        self.keys.clear()
        self.vals.clear()
        self.prev.clear()
        self.next.clear()
        self.free_list.clear()
        self.head = -1
        self.tail = -1
        self.count = 0
    }
}

// ===========================================================================
// 4. RingBuf — Power-of-2 Bitmask Double-Ended Ring Buffer
// ===========================================================================

/// Power-of-2 bitmask ring buffer (`i64`) supporting O(1) `push_back`, `push_front`,
/// `pop_front`, `pop_back`, `peek_front`, `peek_back`, random-access `get`/`set`,
/// wrap-around indexing via single-instruction `& mask`, and in-place power-of-2 doubling.
@derive(Clone)
pub struct RingBuf {
    buf: Vec[i64],
    head: i64,
    count: i64,
    mask: i64,
}

impl RingBuf {
    /// Creates an empty `RingBuf` whose capacity is rounded up to a power of two (`>= 1`).
    pub fn with_capacity(cap: i64) -> RingBuf {
        let pow2 = next_pow2(cap)
        RingBuf {
            buf: Vec[i64].zeroed(pow2),
            head: 0,
            count: 0,
            mask: pow2 - 1,
        }
    }

    /// Creates an empty `RingBuf` with default power-of-2 capacity 16.
    pub fn new() -> RingBuf {
        RingBuf.with_capacity(16)
    }

    /// Doubles the ring buffer capacity in place while preserving exact logical element order.
    fn grow(mut self) {
        let old_cap = self.mask + 1
        var i: i64 = 0
        while i < old_cap {
            self.buf.push(0)
            i += 1
        }
        // If elements wrapped around past the end of old_cap, relocate the wrapped prefix
        // [0..head) into [old_cap..old_cap + head) so all elements become contiguous at [head..head+count).
        var j: i64 = 0
        while j < self.head {
            self.buf[old_cap + j] = self.buf[j]
            j += 1
        }
        self.mask = (old_cap << 1) - 1
    }

    /// Appends `v` to the back of the ring buffer (doubling capacity if full).
    pub fn push_back(mut self, v: i64) {
        if self.count == self.mask + 1 {
            self.grow()
        }
        let idx = (self.head + self.count) & self.mask
        self.buf[idx] = v
        self.count += 1
    }

    /// Prepends `v` to the front of the ring buffer (doubling capacity if full).
    pub fn push_front(mut self, v: i64) {
        if self.count == self.mask + 1 {
            self.grow()
        }
        self.head = (self.head - 1) & self.mask
        self.buf[self.head] = v
        self.count += 1
    }

    /// Bounded push to back without growing; returns `false` if already full.
    pub fn try_push_back(mut self, v: i64) -> bool {
        if self.count == self.mask + 1 {
            return false
        }
        let idx = (self.head + self.count) & self.mask
        self.buf[idx] = v
        self.count += 1
        true
    }

    /// Bounded push to front without growing; returns `false` if already full.
    pub fn try_push_front(mut self, v: i64) -> bool {
        if self.count == self.mask + 1 {
            return false
        }
        self.head = (self.head - 1) & self.mask
        self.buf[self.head] = v
        self.count += 1
        true
    }

    /// Removes and returns the front element, or `0` if empty.
    pub fn pop_front(mut self) -> i64 {
        if self.count == 0 {
            return 0
        }
        let v = self.buf[self.head]
        self.head = (self.head + 1) & self.mask
        self.count -= 1
        v
    }

    /// Removes and returns the back element, or `0` if empty.
    pub fn pop_back(mut self) -> i64 {
        if self.count == 0 {
            return 0
        }
        self.count -= 1
        let idx = (self.head + self.count) & self.mask
        self.buf[idx]
    }

    /// Returns the front element without removing it, or `0` if empty.
    pub fn peek_front(self) -> i64 {
        if self.count == 0 {
            return 0
        }
        self.buf[self.head]
    }

    /// Returns the back element without removing it, or `0` if empty.
    pub fn peek_back(self) -> i64 {
        if self.count == 0 {
            return 0
        }
        self.buf[(self.head + self.count - 1) & self.mask]
    }

    /// Returns the logical element at `idx` (`0 <= idx < len()`), or `0` if out of bounds.
    pub fn get(self, idx: i64) -> i64 {
        if idx < 0 || idx >= self.count {
            return 0
        }
        self.buf[(self.head + idx) & self.mask]
    }

    /// Overwrites the logical element at `idx` (`0 <= idx < len()`) with `v`.
    pub fn set(mut self, idx: i64, v: i64) {
        if idx < 0 || idx >= self.count {
            return
        }
        self.buf[(self.head + idx) & self.mask] = v
    }

    /// Returns the number of elements currently stored.
    pub fn len(self) -> i64 {
        self.count
    }

    /// Returns the current power-of-2 buffer capacity.
    pub fn capacity(self) -> i64 {
        self.mask + 1
    }

    /// Returns `true` if `len() == 0`.
    pub fn is_empty(self) -> bool {
        self.count == 0
    }

    /// Returns `true` if `len() == capacity()`.
    pub fn is_full(self) -> bool {
        self.count == self.mask + 1
    }

    /// Removes all elements while retaining allocated buffer capacity.
    pub fn clear(mut self) {
        self.head = 0
        self.count = 0
    }
}

// ===========================================================================
// 5. BloomFilter — Kirsch-Mitzenmacher Double Hashing (WyHash + FNV-1a)
// ===========================================================================

/// Space-efficient probabilistic membership filter using Kirsch-Mitzenmacher double
/// hashing (`h_i = (wyhash + i * (fnv1a | 1)) mod m`) over dense 64-bit `Vec[i64]` words.
/// Guarantees zero false negatives and tunable low false-positive rates.
@derive(Clone)
pub struct BloomFilter {
    words: Vec[i64],
    nbits: i64,
    k: i64,
}

impl BloomFilter {
    /// Creates an empty `BloomFilter` sized for `expected_items` at `bits_per_item` bits
    /// per item, automatically computing the optimal hash count `k = round(bits_per_item * ln(2))`.
    pub fn new(expected_items: i64, bits_per_item: i64) -> BloomFilter {
        var items = expected_items
        if items < 1 {
            items = 1
        }
        var bpi = bits_per_item
        if bpi < 1 {
            bpi = 1
        }
        let req_bits = items * bpi
        let nwords = (req_bits + 63) >> 6
        let nbits = nwords << 6
        // Optimal k = round(bits_per_item * ln(2)), ln(2) ~= 0.693147
        var k = (bpi * 693147 + 500000) / 1000000
        if k < 1 {
            k = 1
        }
        if k > 32 {
            k = 32
        }
        BloomFilter {
            words: Vec[i64].zeroed(nwords),
            nbits: nbits,
            k: k,
        }
    }

    @inline
    fn insert_hashes(mut self, h1: i64, h2: i64) {
        let step = h2 | 1
        var h = h1
        var i: i64 = 0
        while i < self.k {
            let pos = bits.urem(h, self.nbits)
            let wi = pos >> 6
            let bi = pos & 63
            self.words[wi] = self.words[wi] | (1 << bi)
            h = bits.add_wrap(h, step)
            i += 1
        }
    }

    @inline
    fn query_hashes(self, h1: i64, h2: i64) -> bool {
        let step = h2 | 1
        var h = h1
        var i: i64 = 0
        while i < self.k {
            let pos = bits.urem(h, self.nbits)
            let wi = pos >> 6
            let bi = pos & 63
            if (self.words[wi] & (1 << bi)) == 0 {
                return false
            }
            h = bits.add_wrap(h, step)
            i += 1
        }
        true
    }

    /// Inserts 64-bit integer `v` into the filter.
    pub fn insert_i64(mut self, v: i64) {
        let h1 = hash.wyhash_u64(v, BLOOM_WYHASH_SEED)
        let h2 = fnv1a_i64(v)
        self.insert_hashes(h1, h2)
    }

    /// Returns `false` if `v` is definitely not in the set, or `true` if it might be.
    pub fn might_contain_i64(self, v: i64) -> bool {
        let h1 = hash.wyhash_u64(v, BLOOM_WYHASH_SEED)
        let h2 = fnv1a_i64(v)
        self.query_hashes(h1, h2)
    }

    /// Inserts UTF-8 string `s` into the filter.
    pub fn insert_str(mut self, s: str) {
        let h1 = hash.wyhash_str(s, BLOOM_WYHASH_SEED)
        let h2 = fnv1a_str(s)
        self.insert_hashes(h1, h2)
    }

    /// Returns `false` if `s` is definitely not in the set, or `true` if it might be.
    pub fn might_contain_str(self, s: str) -> bool {
        let h1 = hash.wyhash_str(s, BLOOM_WYHASH_SEED)
        let h2 = fnv1a_str(s)
        self.query_hashes(h1, h2)
    }

    /// Returns the total number of bits in the filter's bit array.
    pub fn bit_count(self) -> i64 {
        self.nbits
    }

    /// Returns the number of hash probes `k` used per element.
    pub fn hash_count(self) -> i64 {
        self.k
    }

    /// Resets all bits in the filter to 0 while preserving size and `k`.
    pub fn clear(mut self) {
        let nw = self.words.len()
        var i: i64 = 0
        while i < nw {
            self.words[i] = 0
            i += 1
        }
    }
}

// ===========================================================================
// 6. DynBitSet — Dynamically Growable BitSet with Complete Set Algebra
// ===========================================================================

/// Dynamically growable 64-bit word bitset with hardware `popcnt`/`ctz`/`clz` scans
/// and full in-place set algebra (`union_with`, `intersect_with`, `xor_with`,
/// `difference_with`, `invert`). Unused tail bits `>= nbits` are always kept zero.
@derive(Clone)
pub struct DynBitSet {
    words: Vec[i64],
    nbits: i64,
}

impl DynBitSet {
    /// Creates a zero-initialized `DynBitSet` with `nbits` addressable bits.
    pub fn new(nbits: i64) -> DynBitSet {
        var n = nbits
        if n < 0 {
            n = 0
        }
        let nwords = (n + 63) >> 6
        DynBitSet {
            words: Vec[i64].zeroed(nwords),
            nbits: n,
        }
    }

    /// Returns the current number of addressable bits.
    pub fn bit_len(self) -> i64 {
        self.nbits
    }

    @inline
    fn mask_tail(mut self) {
        let nw = self.words.len()
        if nw > 0 {
            let rem = self.nbits & 63
            if rem != 0 {
                self.words[nw - 1] = self.words[nw - 1] & bits.lshr(-1, 64 - rem)
            }
        }
    }

    /// Resizes the bitset to `nbits` bits, zero-extending on growth and truncating/masking on shrink.
    pub fn resize(mut self, nbits: i64) {
        var n = nbits
        if n < 0 {
            n = 0
        }
        let new_words = (n + 63) >> 6
        let old_words = self.words.len()
        if new_words > old_words {
            var i = old_words
            while i < new_words {
                self.words.push(0)
                i += 1
            }
        } else if new_words < old_words {
            while self.words.len() > new_words {
                let _ = self.words.pop()
            }
        }
        self.nbits = n
        self.mask_tail()
    }

    /// Sets bit `bit` to 1, automatically growing the bitset if `bit >= bit_len()`.
    pub fn set(mut self, bit: i64) {
        if bit < 0 {
            return
        }
        if bit >= self.nbits {
            self.resize(bit + 1)
        }
        let wi = bit >> 6
        let bi = bit & 63
        self.words[wi] = self.words[wi] | (1 << bi)
    }

    /// Clears bit `bit` to 0 (no-op if out of bounds).
    pub fn clear(mut self, bit: i64) {
        if bit < 0 || bit >= self.nbits {
            return
        }
        let wi = bit >> 6
        let bi = bit & 63
        self.words[wi] = self.words[wi] & ((1 << bi) ^ -1)
    }

    /// Returns `true` if bit `bit` is set (`false` if out of bounds).
    pub fn test(self, bit: i64) -> bool {
        if bit < 0 || bit >= self.nbits {
            return false
        }
        let wi = bit >> 6
        let bi = bit & 63
        (self.words[wi] & (1 << bi)) != 0
    }

    /// Flips bit `bit`, automatically growing the bitset if `bit >= bit_len()`.
    pub fn toggle(mut self, bit: i64) {
        if bit < 0 {
            return
        }
        if bit >= self.nbits {
            self.resize(bit + 1)
        }
        let wi = bit >> 6
        let bi = bit & 63
        self.words[wi] = self.words[wi] ^ (1 << bi)
    }

    /// Returns the total number of set bits using hardware `bits.popcnt`.
    pub fn count(self) -> i64 {
        let nw = self.words.len()
        var total: i64 = 0
        var i: i64 = 0
        while i < nw {
            total += bits.popcnt(self.words[i])
            i += 1
        }
        total
    }

    /// Returns the smallest set bit index `>= from` using `bits.ctz`, or `-1` if none.
    pub fn next_set(self, from: i64) -> i64 {
        if self.nbits == 0 || from >= self.nbits {
            return -1
        }
        var start = from
        if start < 0 {
            start = 0
        }
        var wi = start >> 6
        let bit_off = start & 63
        let nw = self.words.len()
        var w = self.words[wi] & ((-1) << bit_off)
        if w != 0 {
            return (wi << 6) + bits.ctz(w)
        }
        wi += 1
        while wi < nw {
            w = self.words[wi]
            if w != 0 {
                return (wi << 6) + bits.ctz(w)
            }
            wi += 1
        }
        -1
    }

    /// Returns the largest set bit index `<= from` using `bits.clz`, or `-1` if none.
    pub fn prev_set(self, from: i64) -> i64 {
        if self.nbits == 0 || from < 0 {
            return -1
        }
        var start = from
        if start >= self.nbits {
            start = self.nbits - 1
        }
        var wi = start >> 6
        let bit_off = start & 63
        var w = self.words[wi] & bits.lshr(-1, 63 - bit_off)
        if w != 0 {
            return (wi << 6) + (63 - bits.clz(w))
        }
        wi -= 1
        while wi >= 0 {
            w = self.words[wi]
            if w != 0 {
                return (wi << 6) + (63 - bits.clz(w))
            }
            wi -= 1
        }
        -1
    }

    /// Computes in-place bitwise union `self |= other` (growing if `other` is larger).
    pub fn union_with(mut self, other: DynBitSet) {
        if other.nbits > self.nbits {
            self.resize(other.nbits)
        }
        let ow = other.words.len()
        var i: i64 = 0
        while i < ow {
            self.words[i] = self.words[i] | other.words[i]
            i += 1
        }
    }

    /// Computes in-place bitwise intersection `self &= other`.
    pub fn intersect_with(mut self, other: DynBitSet) {
        let sw = self.words.len()
        let ow = other.words.len()
        let lim = if sw < ow { sw } else { ow }
        var i: i64 = 0
        while i < lim {
            self.words[i] = self.words[i] & other.words[i]
            i += 1
        }
        while i < sw {
            self.words[i] = 0
            i += 1
        }
    }

    /// Computes in-place symmetric difference `self ^= other` (growing if `other` is larger).
    pub fn xor_with(mut self, other: DynBitSet) {
        if other.nbits > self.nbits {
            self.resize(other.nbits)
        }
        let ow = other.words.len()
        var i: i64 = 0
        while i < ow {
            self.words[i] = self.words[i] ^ other.words[i]
            i += 1
        }
    }

    /// Computes in-place set difference `self &= ~other`.
    pub fn difference_with(mut self, other: DynBitSet) {
        let sw = self.words.len()
        let ow = other.words.len()
        let lim = if sw < ow { sw } else { ow }
        var i: i64 = 0
        while i < lim {
            self.words[i] = self.words[i] & (other.words[i] ^ -1)
            i += 1
        }
    }

    /// Inverts all addressable bits `[0..nbits)` in place (keeping tail bits zero).
    pub fn invert(mut self) {
        let nw = self.words.len()
        var i: i64 = 0
        while i < nw {
            self.words[i] = self.words[i] ^ -1
            i += 1
        }
        self.mask_tail()
    }

    /// Resets all bits to 0 without changing `nbits`.
    pub fn clear_all(mut self) {
        let nw = self.words.len()
        var i: i64 = 0
        while i < nw {
            self.words[i] = 0
            i += 1
        }
    }

    /// Returns all set bit indices in strictly ascending order using `ctz` + `blsr`.
    pub fn to_vec_ones(self) -> Vec[i64] {
        var out = Vec[i64].with_capacity(self.count())
        let nw = self.words.len()
        var wi: i64 = 0
        while wi < nw {
            var w = self.words[wi]
            let base = wi << 6
            while w != 0 {
                out.push(base + bits.ctz(w))
                w = bits.blsr(w)
            }
            wi += 1
        }
        out
    }
}
