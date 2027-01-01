// Calls every export of tests/wasm_target.grace. `mod` and `assert` come from
// the test. The module may only ask the host for random bytes (hash seeds).
const names = WebAssembly.Module.imports(mod).map(i => i.module + '.' + i.name)
assert.deepEqual(names, ['grace.grace_js_random'])
const e = new WebAssembly.Instance(mod, {grace: {
    grace_js_random(ptr, length) {
        crypto.getRandomValues(new Uint8Array(e.memory.buffer, Number(ptr), Number(length)))
        return length
    }
}}).exports
const exported = Object.keys(e)
for (const name of ['private_fn', 'area', 'same', 'start', 'main']) assert(!exported.includes(name), name)

const range = n => [...Array(n).keys()]
const sum = list => list.reduce((a, b) => a + b, 0)
const joined = n => 'x' + range(n).map(i => i + '--').join('')
// Exports are called again and again on the same instance
for (let round = 0; round < 3; round++) {
    assert.equal(e.sum_vec(1000n), 499500n)
    assert.equal(e.floats(100n), 2475)
    assert.equal(e.structs(100n), 4975)
    assert.equal(e.bytes(1000n), BigInt(sum(range(1000).map(i => i & 255))))
    assert.equal(e.nested(50n), 1225n)
    assert.equal(e.text(50n), BigInt(joined(50).length))
    assert.equal(e.enums(), 30)
    assert.equal(e.closures(3n), 28n)
    assert.equal(e.drops(40n), 41n)
    assert.equal(e.consts(2n), 7259n)
    assert.equal(e.map(500n), 249001n)
    assert.equal(e.half(3), 1.5)
    assert.equal(e.half32(3), 1.5)
    assert.equal(e.flag(4n), 1n)
    assert.equal(e.flag(1n), 0n)
    assert.equal(e.nothing(1n), undefined)
    assert.equal(e.hidden_name(1n), 2n)
    assert.equal(e.tail(1000000n), 1n)
    assert.equal(e.generic(4n), 7n)
}

// A failed check is a WebAssembly trap, and the instance stays usable
const traps = f => assert.throws(f, WebAssembly.RuntimeError)
traps(() => e.oob(1n))
traps(() => e.oob(-1n))
traps(() => e.consts(4n))
traps(() => e.div(1n, 0n))
traps(() => e.check(0n))
assert.equal(e.div(7n, 2n), 3n)
assert.equal(e.sum_vec(10n), 45n)

// Large allocations grow the memory, and freed memory is used again
const pages = () => e.memory.buffer.byteLength / 65536
const before = pages()
assert.equal(e.churn(3n, 20000000n), 21n)
const grown = pages()
assert(grown > before)
assert.equal(e.churn(100n, 20000000n), 700n)
assert.equal(e.churn(5000n, 3000n), 35000n)
assert.equal(e.churn(1000n, 300000n), 7000n)
for (let i = 0; i < 5000; i++) { e.nested(12n); e.text(10n); e.drops(10n); e.map(9n) }
assert.equal(pages(), grown)

// Strings are NUL-terminated UTF-8 at an address
const greet = text => {
    const bytes = Buffer.from(text + '\0')
    const ptr = e.grace_alloc(BigInt(bytes.length))
    bytes.copy(Buffer.from(e.memory.buffer), Number(ptr))
    const result = e.greet(ptr)
    const memory = Buffer.from(e.memory.buffer)
    const out = memory.toString('utf8', Number(result), memory.indexOf(0, Number(result)))
    e.grace_free(ptr)
    e.grace_free(result)
    return out
}
for (let i = 0; i < 20000; i++) greet('a'.repeat(i % 300))
assert.equal(greet('w\u00f6rld'), 'hello w\u00f6rld')
assert.equal(pages(), grown)
