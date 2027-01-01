# Ownership, Borrows, Arenas & Resource Tiers

Grace delivers **full memory safety with zero garbage collection and zero hidden reference counting** — without Rust's `<'a, 'b>` lifetime annotations and without whole-body interprocedural borrow leakage.

Every function signature completely declares its aliasing, mutation, move, and provenance contract, so editing a function body without changing its signature never breaks callers or invalidates cached builds.

## 1. Immutability by Default (`let` vs `var`)

Local bindings are immutable unless explicitly declared with `var`. Mutating a `let` binding or calling a mutating method (`push`, `clear`, `insert`, or a `mut self` method) on a `let` value fails at compile time with `error[cannot_mutate_immutable]`:

```grace
fn main() -> i64 {
    let fixed: i64 = 10
    var count: i64 = fixed
    count += 5
    assert count == 15

    var nums = Vec.new()
    nums.push(1)
    nums.push(2)
    assert nums.len() == 2
    0
}
```

## 2. True Zero-Copy References (`let &r`, `var &r = mut`)

References alias existing storage directly in place — locals, struct fields, `Vec` elements, or `static` variables — with zero copying:

- **`let &r = place`** creates an immutable reference. Attempting `r = ...` fails with `error[cannot_mutate_ref]`.
- **`var &r = mut place`** creates an exclusive mutable reference. Assigning through `r` updates the underlying storage directly (and requires `place` to be mutable).

```grace
struct Pair {
    pub x: i64,
    pub y: i64,
}

fn main() -> i64 {
    // 1. Local immutable & mutable references
    var n: i64 = 10
    let &ro = n
    assert ro == 10
    var &rw = mut n
    rw += 5
    assert n == 15

    // 2. Mutable reference directly into a struct field
    var p = Pair { x: 1, y: 2 }
    var &fx = mut p.x
    fx = 99
    assert p.x == 99

    // 3. Mutable reference directly into a Vec element
    var v = Vec.new()
    v.push(10)
    v.push(20)
    var &slot = mut v[1]
    slot += 7
    assert v[1] == 27
    0
}
```

## 3. Parameter Modes (`read`, `mut`, `take`, `ref T`)

Parameter passing modes are explicit at both the function signature and the call site (for `mut` and `take`):

| Parameter Syntax | Call Site | Semantics |
|---|---|---|
| `x: T` | `f(x)` | **Shared read borrow** (default) — caller retains ownership, callee cannot mutate |
| `mut x: T` | `f(mut x)` | **Exclusive mutable borrow** — mutates scalars, struct fields, or containers in place; whole-value rebinding of `mut` struct/handle parameters is rejected (`error[cannot_rebind_mut_handle]`) |
| `take x: T` | `f(take x)` | **Consuming move** — transfers ownership; using `x` afterward fails with `error[use_after_move]` |
| `x: ref T` / `ref mut T` | `f(x)` / `f(mut x)` | Explicit reference parameter (used with `of(...)` provenance returns) |

```grace
fn swap(mut a: i64, mut b: i64) {
    let tmp = a
    a = b
    b = tmp
}

fn consume(take v: i64) -> i64 {
    v * 2
}

fn main() -> i64 {
    var a: i64 = 3
    var b: i64 = 9
    swap(mut a, mut b)
    assert a == 9 && b == 3

    let token = 21
    assert consume(take token) == 42
    // Using `token` here fails at compile time with `error[use_after_move]`
    0
}
```

### Who Owns a Value After It Is Stored

A value that owns memory (a `Vec`, `Bytes`, a map, anything with `__drop`, and any struct or enum containing one) has one owner. What happens to a name after you hand its value on depends on where it goes:

| Code | `v` afterwards |
|---|---|
| `f(take v)`, `o.push(take v)`, `take v` | Moved. Any use is `error[use_after_move]`. |
| `B.Full(v)`, `Option.Some(v)` | Moved, with or without `take`: an enum frees its payload. |
| `W { v: v }`, `(v, 1)`, `[v]`, `o.push(v)`, `w.v = v` | Still readable, but the new holder owns the value: moving `v` is `error[cannot_move_borrowed]` until you assign it a new value. |
| `let w = v` | Still readable, and `w` is the owner. Moving `w` ends both names. |

The same holds for a struct field (`B.Full(w.v)`), for a value picked by `if`, `match`, a block, `catch` or `??` (the branch that runs gives its value away, so none of the names may be used afterwards), and for what a pattern binds (`if o is .Full(x) { eat(take x) }` takes the value out of `o`).

```grace
enum Body { Empty, Full(Vec[i64]) }

fn wrap(take v: Vec[i64]) -> Body { Body.Full(v) }

fn main() -> i64 {
    var v: Vec[i64] = Vec.new()
    v.push(1)
    let a = wrap(take v)
    v = Vec.new()         // `v` may be used again once it has a new value
    v.push(2)
    let b = Body.Full(v)
    if a is .Full(x) { assert x[0] == 1 }
    if b is .Full(x) { assert x[0] == 2 }
    0
}
```

Some values cannot be moved because somebody else owns them (`error[cannot_move_borrowed]`): a parameter without `take`, an element reached by index (`vv[0]`; use `.pop()` or `.remove(i)`), a `static`, the item of a `for` loop over a container, and a value inside a `Map` or `IndexMap` (use `.with_get(key, |v| ...)` or `.remove(key)`). A move inside a loop needs a `break` after it or a new value before the next round.

A closure can give away what it captured only if it is a `move` closure, and it can then be called once: calling it twice is `error[use_after_move]`, and passing it where it might be called more than once is `error[once_fn_expected]`.

`str` is exempt from these rules when stored or wrapped in an enum, because text is shared rather than freed with its holder.

## 4. Lifetime-Free Modular Provenance (`ref T of(...)`)

Instead of `'a` lifetime parameters, functions returning a reference declare the exact set of input parameters the reference may borrow from via `of(...)`:

- When returning a reference from one borrowing parameter (or `self`), provenance is automatically `of(param)` / `of(self)`.
- When returning a reference that may come from multiple parameters, list them explicitly with `of(a, b)`.
- Returning a reference to a local variable is rejected statically with `error[dangling_ref_escape]`.

```grace
fn pick(a: ref i64, b: ref i64, first: bool) -> ref i64 of(a, b) {
    if first { a } else { b }
}

fn pick_mut(mut a: i64, mut b: i64, first: bool) -> ref mut i64 of(a, b) {
    if first { a } else { b }
}

fn main() -> i64 {
    var a: i64 = 10
    var b: i64 = 20

    let &chosen = pick(a, b, true)
    assert chosen == 10

    var &target = mut pick_mut(mut a, mut b, false)
    target = 77
    assert b == 77 && a == 10
    0
}
```

Returning a reference to a local variable is always a compile-time error:

```grace
// Compile error: `error[dangling_ref_escape]: cannot return reference `r` borrowing local `local``
fn bad() -> ref i64 {
    let local = 10
    let &r = local
    return r
}
```

## 5. Modular Split-Borrow Projections (`mut self.{a, b}`)

Grace lets you borrow **disjoint fields** of the same struct simultaneously — both at call sites (`swap(mut p.x, mut p.y)`) and across method calls via explicit signature projections `mut self.{field1, field2}`:

- `swap(mut p.x, mut p.y)` compiles cleanly because `p.x` and `p.y` are disjoint paths.
- `swap(mut a, mut a)` is rejected statically with `error[conflicting_mut_borrow]`.
- In methods, `mut self.{rx_bytes, frames}` declares in the signature that only `rx_bytes` and `frames` may be mutated (writing any unlisted field or whole `self` fails with `error[split_borrow_violation]`) — keeping `self.id` readable and allowing live sibling borrows (`let &id = s.id; s.record_frame(128)`) without inspecting the method body!

```grace
struct Session {
    pub(read) id: str,
    pub rx_bytes: i64,
    pub frames: i64,
}

impl Session {
    pub fn record_frame(mut self.{rx_bytes, frames}, size: i64) {
        self.rx_bytes += size
        self.frames += 1
    }
}

fn swap_i64(mut a: i64, mut b: i64) {
    let t = a
    a = b
    b = t
}

fn main() -> i64 {
    var s = Session { id: "conn-01", rx_bytes: 0, frames: 0 }
    s.record_frame(256)
    s.record_frame(128)
    assert s.id == "conn-01" && s.rx_bytes == 384 && s.frames == 2

    // Disjoint struct fields can be mutably borrowed simultaneously
    swap_i64(mut s.rx_bytes, mut s.frames)
    assert s.rx_bytes == 2 && s.frames == 384
    0
}
```

## 6. NLL Active-Borrow & Use-After-Free Protection

Grace's checker tracks every live reference up to its **non-lexical last use (NLL)**, including across loop back-edges. If you hold a reference into a container (such as `let &e = v[0]`) and mutate or reallocate `v` while `e` is still live, Grace rejects the program at compile time with `error[borrow_conflict]`:

```grace
// Compile error: `error[borrow_conflict]` — `v.push(2)` may reallocate while `e` is still live!
fn bad_uaf() {
    var v = Vec.new()
    v.push(1)
    let &e = v[0]
    v.push(2)
    println(e)
}
```

Once `e` has had its last use, the borrow ends immediately and `v.push(2)` is legal — no extra `{ ... }` scopes required.

## 7. Three Resource Tiers: `copy`, Affine RAII (`Drop`) & `must`

Grace separates **automatic memory cleanup** from **mandatory protocol completion**:

| Tier | Syntax | Destruction / Guarantee | Best For |
|---|---|---|---|
| **Copy** | `copy struct` / `copy enum` | Trivial bitwise copy (zero drop cost) | Coordinates, IDs, durations, small POD values |
| **Affine RAII (`Drop`)** | `struct` / `enum` (default) | Automatic deterministic LIFO drop for structs, payload enums, and containers (with direct pointer niche for `Option[Pointer]`) | `Vec`, `Bytes`, `str`, `Map[K, V]`, `Set[T]`, `Option[T]`, `Result[T, E]`, domain types |
| **Obligation (`must`)** | `must fn`, `must struct` / `must enum` | Return values cannot be ignored (`error[unused_must]`); `must` structs/enums must be consumed via `take self` or `use` (`error[unconsumed_must]`) | Tickets, transactions, files, task handles, security tokens |

### Non-Lexical Last-Use Drops, Enum Payload RAII & Stack Unboxing

- All owned containers (`Vec`, `Bytes`, `StrVec`, `StringBuilder`, `Map[K, V]`, `Set[T]`, `HashMap`, `Dict`, `JsonDoc`, `TomlDoc`, `YamlDoc`, `Regex`, `HttpServer`, etc.), heap-owned strings, structs, and payload enums (`Option[T]`, `Result[T, E]`, custom enums) automatically run deterministic `__drop` destructors with zero GC pauses.
- Two-variant enums wrapping a single non-null pointer (`Option[Struct]`, `Option[Vec[T]]`, `Option[LockGuard[T]]`, `Option[str]`) compile to a **zero-allocation direct pointer niche** (`None == 0`, `Some(ptr) == ptr`).
- Non-escaping local `Vec` and `Bytes` headers are **stack-unboxed** (`alloca %GraceVec`), avoiding heap header allocation completely.
- `let pat = expr else { ... }` extracts owned payloads concisely while requiring the `else` branch to diverge (`error[let_else_must_diverge]`).

### Enforced `must` Obligations, Checked `use` Scopes & Thread-Safe Ownership

- **`must fn`:** Marking a free function or instance method with `must fn` makes ignoring its return value a compile error (`error[unused_must]`), protecting RAII lock guards (`Mutex.lock()`, `RwLock.read_lock()`, `RwLock.write_lock()`, `WriteGuard.downgrade()`).
- **`must struct` / `must enum`:** Values of a `must` type cannot be silently dropped or discarded (`let _ = tok` or exiting scope fails with `error[unconsumed_must]`); they must be consumed by a `take self` method or bound with `use`.
- **Checked `use` scopes:** `use r = expr` (or `use r = expr on_close { e => ... }`) automatically schedules a LIFO `r.close()` call on scope exit and discharges a `must` obligation cleanly (requiring a `.close()` method on `r`).
- **Cross-module field visibility:** Struct fields are module-private by default, readable across modules with `pub(read)` (rejecting external mutation/construction with `error[private_field]`), or fully exported with `pub`.
- **Moving closures & recursive `!Send`:** Detached threads (`thread.spawn`, `ThreadPool.submit`) recursively reject `!Send` types (structs/enums transitively containing lock guards, `Scope`, or `ref` fields) and un-moved owned containers (`error[non_send_capture]`). Use **`move || { ... }`** to transfer owned RAII values into a closure (`use_after_move` / `cannot_move_borrowed` checked statically), or wrap shared state in `Shared[T]` / use `thread.scope`. Reassigning a value-captured outer local inside a closure is rejected statically (`error[cannot_mutate_captured_var]`).

```grace
must struct Tx {
    id: i64,
}
impl Tx {
    fn close(take self) throws str {
        if self.id < 0 { throw "invalid tx" }
    }
}

fn run_tx(id: i64) {
    use tx = Tx { id: id } on_close { e => println(e) }
    assert tx.id >= 0
}
```

## 8. Scoped Bump Arenas (`with Arena.new()`) & Niche Enums

For recursive trees, ASTs, or request-scoped graphs, wrap a block in `with Arena.new() { ... }`:

- Every allocation inside the block bumps a pointer in **3 instructions** (`grace_arena_push` / inline bump).
- Leaving the scope reclaims the entire slab chain in **O(1)** time.
- Two-variant recursive enums with a unit variant (like `Tree.Leaf` / `Tree.Node`) automatically apply **niche optimization** (zero extra tag word).

```grace
enum Tree {
    Leaf,
    Node(Tree, Tree),
}

fn make_tree(depth: i64) -> Tree {
    if depth <= 0 { return Tree.Leaf }
    Tree.Node(make_tree(depth - 1), make_tree(depth - 1))
}

fn count_nodes(t: Tree) -> i64 {
    match t {
        .Leaf => 1,
        .Node(l, r) => 1 + count_nodes(l) + count_nodes(r),
    }
}

fn main() -> i64 {
    let total = with Arena.new() {
        count_nodes(make_tree(12)) // 8,191 nodes bump-allocated and bulk-freed in O(1)!
    }
    assert total == 8191
    0
}
```

## 9. Caller-Passed Arenas, Polonius Loans, `mut` Holes, Callables & Conditional Linearity (v0.5.0)

- **First-class caller-passed arenas:** Accept `mut arena: Arena`, allocate with `arena.alloc(val)` / `arena.alloc_raw(n)` (plus `Arena.with_capacity`, `.reset()`, `.bytes_used()`), and tie returned references to the caller's arena via `ref T of(arena)` and `[origin a]`.
- **Polonius CFG-aware branch loans:** Early-returning `if` branches and mutually exclusive `if`/`else` branches release loans locally so sibling paths can mutate freely.
- **Temporary `mut` holes:** Move a field out of a `mut` binding with `take x.field` while reading sibling fields, then refill with `x.field = new_val` before leaving scope (unrefilled holes fail with `error[partial_move_hole]`).
- **Storable callable qualifiers:** `own fn(...) -> R` (rejects local borrows via `own_fn_borrows_local`), `ref fn(...) -> R of(x)` (region-bound), and linear single-shot `once fn(...) -> R` (`use_after_move` on second call).
- **Conditional-`Drop` linearity:** Generic wrappers (`Option[Must]`, `Wrapper[Must]`) and `Vec[Must]` inherit linearity automatically, rejecting `.clear()`/`.truncate()` with `error[cannot_drop_must]` and supporting consuming `for take item in vec`.

Next: see how Grace proves bounds, divisors, and contracts statically in [Static Verification, DBM Prover & Contracts](./verification.html).
