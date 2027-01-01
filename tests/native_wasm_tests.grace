// Exercise the MIR emitter without a linker or a browser runtime.
use std.fs
use std.str
use std.sys
use compiler.ast.*
use compiler.checker.{check_module}
use compiler.parser.{parse_program_for_target}
use compiler.native_target.{NATIVE_WEB}
use compiler.mir_lower.{mir_lower_module}
use compiler.mir_opt.{mir_optimize}
use compiler.mir.*
use compiler.mir_wasm.*

fn value(mut m: MirMod, bb: i64, op: i64, ty: i64, sub: i64, a: i64, b: i64, c: i64, imm: i64) -> i64 {
    let v = mir_new_vreg(mut m, ty)
    let _ = mir_emit(mut m, bb, op, ty, sub, v, a, b, c, imm)
    v
}

fn constant(mut m: MirMod, bb: i64, n: i64) -> i64 {
    value(mut m, bb, MOP_CONST_I64, MT_I64, 0, -1, -1, -1, n)
}

fn arg(mut m: MirMod, bb: i64, ty: i64, idx: i64) -> i64 {
    value(mut m, bb, MOP_ARG, ty, 0, -1, -1, -1, idx)
}

fn bin(mut m: MirMod, bb: i64, op: i64, a: i64, b: i64) -> i64 {
    value(mut m, bb, op, MT_I64, 0, a, b, -1, 0)
}

fn ret(mut m: MirMod, bb: i64, v: i64) {
    let _ = mir_emit(mut m, bb, MOP_RET, MT_VOID, 0, -1, v, -1, -1, 0)
}

fn run_wasm(m: MirMod, entry: i64, init: i64, checks: str) with fs.Write {
    let err = mir_verify(m)
    assert(err == "", err)
    let image = wasm_codegen_mir(m, entry, init)
    assert(image.len() > 8, wasm_mir_error())
    assert image.read_u32_le(0) == 0x6d736100
    var engine = sys.find_in_path("node")
    if engine == "" { engine = sys.find_in_path("bun") }
    if engine == "" { println("  skipping execution (Node/Bun unavailable)"); return }
    let path = fs.path_join(sys.temp_dir(), "grace_wasm_" + str.from_i64(sys.pid()) + ".wasm")
    assert fs.write_bytes(path, image)
    defer { let _ = fs.remove(path) }
    var args = StrVec.new()
    args.push(engine)
    args.push("-e")
    args.push("const bytes=require('fs').readFileSync(process.argv[1]),assert=require('assert').strict;const mod=new WebAssembly.Module(bytes);" + checks)
    args.push(path)
    let rc = sys.exec_capture(args)
    if rc != 0 { println(sys.last_stderr()) }
    assert rc == 0
}

test "Wasm raw exports, scalar calling convention and dead-code elimination" {
    var m = mir_new()
    let main = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    let entry = mir_add_bb(mut m, main)
    ret(mut m, entry, constant(mut m, entry, -9007199254740993))
    let scale = mir_add_fn(mut m, "gm_std_rt_uweb__scale", 2, MT_F64, MF_EXPORT)
    let bb = mir_add_bb(mut m, scale)
    let x = arg(mut m, bb, MT_I64, 0)
    let y = arg(mut m, bb, MT_F64, 1)
    let f = value(mut m, bb, MOP_I64_TO_F64, MT_F64, 0, x, -1, -1, 0)
    ret(mut m, bb, value(mut m, bb, MOP_FMUL, MT_F64, 0, f, y, -1, 0))
    let dead = mir_add_fn(mut m, "server", 0, MT_PTR, 0)
    let other = mir_add_bb(mut m, dead)
    let secret = mir_intern_str(mut m, "server-only-literal")
    ret(mut m, other, value(mut m, other, MOP_CONST_STR, MT_PTR, 0, -1, -1, -1, secret))
    run_wasm(m, main, -1, "const e=new WebAssembly.Instance(mod,{}).exports;assert.deepEqual(WebAssembly.Module.imports(mod),[]);assert(!bytes.includes('server-only-literal'));assert.equal(e.start(),-9007199254740993n);assert.equal(e.scale(3n,1.5),4.5)")
}

fn run_source(path: str, src: str, level: i64, checks: str) with fs.Read + fs.Write {
    let root = parse_program_for_target(path, src, false, "mir", NATIVE_WEB)
    let errors = check_module(root)
    assert(errors == 0, diag_render_all(src, path))
    diag_clear()
    var m = mir_lower_module(root, false, false)
    assert(diag_error_count() == 0, diag_render_all(src, path))
    let entry = mir_find_fn(m, "main")
    let init = mir_find_fn(m, "grace_rt_init")
    assert entry >= 0 && init >= 0
    mir_optimize(mut m, level)
    run_wasm(m, entry, init, checks)
}

fn start_checks() -> str {
    "const e=new WebAssembly.Instance(mod,{grace:{" +
    "grace_js_write:(fd,p,n)=>{process.stderr.write(Buffer.from(e.memory.buffer,Number(p),Number(n)));return n}," +
    "grace_js_exit:code=>assert.fail('Grace exited with '+code)}}).exports;"
}

test "Wasm init, loop phi swaps and repeated calls from JavaScript" {
    let program = "@export\nfn fib(n:i64)->i64 { var a=0; var b=1; var i=0; " +
        "while i<n { let t=a+b; a=b; b=t; i+=1 }; a }\nfn main()->i64 { fib(10) }"
    let checks = start_checks() + "assert.equal(e.start(),55n);assert.equal(e.fib(20n),6765n);assert.equal(e.fib(0n),0n)"
    run_source("fib.grace", program, 0, checks)
    run_source("fib.grace", program, 3, checks)
}

test "Wasm clones of vectors, structs and deques are independent" {
    let program = "use std.collections.{Deque}\nstatic mut dropped: i64 = 0\nstruct D { id: i64, v: Vec[i64] }\n" +
        "impl D { fn __drop(mut self) { dropped += 1 } fn clone(self) -> D { D { id: self.id, v: self.v.clone() } } }\n" +
        "fn go() -> i64 { let v = [[D { id: 1, v: [2, 3] }], []]; var w = v.clone(); w[0][0].v[1] = 40; w[1].push(D { id: 5, v: [] })\n" +
        "  var m = Deque.new(); m.push_back(100); var n = m.clone(); n.push_back(200); let s = [\"a\", \"b\"].clone()\n" +
        "  v[0][0].v[1] + w[0][0].v[1] + v[1].len() + w[1].len() + m.peek_back() + n.peek_back() + s.len() }\n" +
        "fn main() -> i64 { go() * 10 + dropped }"
    for level in [0, 3] { run_source("clone.grace", program, level, start_checks() + "assert.equal(e.start(),3463n)") }
}

test "Wasm SIMD across both halves, packed bytes, masks, widening and reductions" {
    run_source("simd.grace", include_str("tests/native_arm64_simd.grace"), 3, start_checks() + "assert.equal(e.start(),0n)")
}

test "Wasm fullstack app renders, calls remote RPC, handles input and navigates" {
    run_source("examples/fullstack_app.grace", include_str("examples/fullstack_app.grace"), 3, include_str("tests/native_wasm_ui.js"))
}

fn export_binary(mut m: MirMod, name: str, op: i64) {
    let ty = if op >= MOP_SADD_OVF && op <= MOP_SMUL_OVF { MT_BOOL } else { MT_I64 }
    let fid = mir_add_fn(mut m, name, 2, ty, MF_EXPORT)
    let bb = mir_add_bb(mut m, fid)
    let a = arg(mut m, bb, MT_I64, 0)
    let b = arg(mut m, bb, MT_I64, 1)
    ret(mut m, bb, value(mut m, bb, op, ty, 0, a, b, -1, 0))
}

test "Wasm signed overflow, saturating arithmetic and upper half of an unsigned product" {
    var m = mir_new()
    let main = mir_add_fn(mut m, "main", 0, MT_VOID, 0)
    ret(mut m, mir_add_bb(mut m, main), -1)
    export_binary(mut m, "mulhi", MOP_MULHI_U)
    export_binary(mut m, "overflow", MOP_SMUL_OVF)
    export_binary(mut m, "add", MOP_SADD_SAT)
    export_binary(mut m, "sub", MOP_SSUB_SAT)
    let checks = "const e=new WebAssembly.Instance(mod,{}).exports;" +
        "const min=-(1n<<63n),max=~min,clamp=n=>n>max?max:n<min?min:n,u=n=>BigInt.asUintN(64,n);" +
        "const values=[min,max,-1n,0n,1n,2n,0xaaaaaaaa55555555n-(1n<<64n),0xffffffffn,0x100000001n];" +
        "for(const a of values)for(const b of values){" +
        "assert.equal(u(e.mulhi(a,b)),(u(a)*u(b))>>64n);" +
        "assert.equal(e.overflow(a,b),BigInt(a*b!==clamp(a*b)));" +
        "assert.equal(e.add(a,b),clamp(a+b));assert.equal(e.sub(a,b),clamp(a-b))}"
    run_wasm(m, main, -1, checks)
}

test "Wasm stack, overlap-safe copy, memory.fill, low pointer bits and atomic updates" {
    var m = mir_new()
    let main = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    let bb = mir_add_bb(mut m, main)
    let stack = value(mut m, bb, MOP_ALLOCA, MT_PTR, 32, -1, -1, -1, 32)
    let high = bin(mut m, bb, MOP_ADD, stack, constant(mut m, bb, 0x100000000))
    let byte = constant(mut m, bb, 255)
    let count = constant(mut m, bb, 8)
    let _ = mir_emit(mut m, bb, MOP_MEMSET, MT_VOID, 0, -1, high, byte, count, 0)
    let delta = constant(mut m, bb, 1)
    let first = value(mut m, bb, MOP_ATOMIC_XADD, MT_I64, 0, stack, delta, -1, 0)
    let zero = constant(mut m, bb, 0)
    let next = constant(mut m, bb, 0x12345678)
    let ok = value(mut m, bb, MOP_ATOMIC_CAS, MT_BOOL, 0, stack, zero, next, 0)
    let bad = value(mut m, bb, MOP_ATOMIC_CAS, MT_BOOL, 0, stack, zero, byte, 0)
    let to = bin(mut m, bb, MOP_ADD, stack, delta)
    let _ = mir_emit(mut m, bb, MOP_MEMMOVE, MT_VOID, 0, -1, to, stack, count, 0)
    let word = value(mut m, bb, MOP_LOAD, MT_I64, MW_I64, stack, -1, -1, 0)
    let sum = bin(mut m, bb, MOP_ADD, first, ok)
    ret(mut m, bb, bin(mut m, bb, MOP_ADD, word, bin(mut m, bb, MOP_ADD, sum, bad)))
    run_wasm(m, main, -1, "const e=new WebAssembly.Instance(mod,{}).exports;for(let i=0;i<150000;i++)assert.equal(e.start(),0x1234567878n)")
}

test "Wasm rejects reachable host-only instructions with their function name and clears old errors" {
    var m = mir_new()
    let bad = mir_add_fn(mut m, "host_only", 0, MT_I64, 0)
    let bb = mir_add_bb(mut m, bad)
    ret(mut m, bb, value(mut m, bb, MOP_RDTSC, MT_I64, 0, -1, -1, -1, 0))
    let failed = wasm_codegen_mir(m, bad, -1)
    assert failed.len() == 0
    assert str.contains(wasm_mir_error(), "rdtsc")
    assert str.contains(wasm_mir_error(), "host_only")
    let good = mir_add_fn(mut m, "main", 0, MT_VOID, 0)
    ret(mut m, mir_add_bb(mut m, good), -1)
    let image = wasm_codegen_mir(m, good, -1)
    assert image.len() > 0 && wasm_mir_error() == ""
}

test "Wasm f16 conversion preserves finite half values, signed zeros and infinities" {
    var m = mir_new()
    let main = mir_add_fn(mut m, "main", 0, MT_VOID, 0)
    ret(mut m, mir_add_bb(mut m, main), -1)
    let decode = mir_add_fn(mut m, "decode", 1, MT_F32, MF_EXPORT)
    let db = mir_add_bb(mut m, decode)
    let bits = arg(mut m, db, MT_I64, 0)
    ret(mut m, db, value(mut m, db, MOP_F16_TO_F32, MT_F32, 0, bits, -1, -1, 0))
    let encode = mir_add_fn(mut m, "encode", 1, MT_I64, MF_EXPORT)
    let eb = mir_add_bb(mut m, encode)
    let num = arg(mut m, eb, MT_F32, 0)
    ret(mut m, eb, value(mut m, eb, MOP_F32_TO_F16, MT_I64, 0, num, -1, -1, 0))
    let checks = "const e=new WebAssembly.Instance(mod,{}).exports;" +
        "for(let i=0n;i<=65535n;i++){const x=e.decode(i);" +
        "if((i&32767n)>31744n)assert(Number.isNaN(x));else assert.equal(e.encode(x),i)}" +
        "assert.equal(e.decode(1n),2**-24);assert.equal(e.decode(0x7bffn),65504);" +
        "assert.equal(e.encode(1+2**-11),0x3c00n);assert.equal(e.encode(1+3*2**-11),0x3c02n)"
    run_wasm(m, main, -1, checks)
}

test "Wasm become transfers control without growing the call stack" {
    let src = "fn even(n:i64)->i64 { if n==0 { return 1 }; become odd(n-1) }\n" +
        "fn odd(n:i64)->i64 { if n==0 { return 0 }; become even(n-1) }\n" +
        "fn main()->i64 { even(1000000) }"
    run_source("tail.grace", src, 0, start_checks() + "assert.equal(e.start(),1n)")
}

test "Wasm memory intrinsics are inline and only referenced externs are imported" {
    var m = mir_new()
    let size = mir_add_ext_sym(mut m, "grace_wasm_memory_size")
    let grow = mir_add_ext_sym(mut m, "grace_wasm_memory_grow")
    let twice = mir_add_ext_sym(mut m, "twice")
    let _ = mir_add_ext_sym(mut m, "dead")
    let main = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    let bb = mir_add_bb(mut m, main)
    var args = Vec[i64].new()
    let pages = mir_new_vreg(mut m, MT_I64)
    let _ = mir_emit_call(mut m, bb, MOP_CALL_EXT, MT_I64, pages, -1, size, args)
    let old = mir_new_vreg(mut m, MT_I64)
    args.push(constant(mut m, bb, 1))
    let _ = mir_emit_call(mut m, bb, MOP_CALL_EXT, MT_I64, old, -1, grow, args)
    args[0] = bin(mut m, bb, MOP_ADD, pages, old)
    let result = mir_new_vreg(mut m, MT_I64)
    let _ = mir_emit_call(mut m, bb, MOP_CALL_EXT, MT_I64, result, -1, twice, args)
    ret(mut m, bb, result)
    let checks = "assert.deepEqual(WebAssembly.Module.imports(mod),[{module:'grace',name:'twice',kind:'function'}]);" +
        "const e=new WebAssembly.Instance(mod,{grace:{twice:x=>2n*x}}).exports;" +
        "const n=e.memory.buffer.byteLength;assert.equal(e.start(),BigInt(n/65536)*4n);assert.equal(e.memory.buffer.byteLength,n+65536)"
    run_wasm(m, main, -1, checks)
}

test "Wasm SQLite keeps memory transactions independent of native file locks" {
    let src = "use std.sqlite.{Sqlite}\nfn main() -> i64 with fs.Read + fs.Write { " +
        "var db = Sqlite.open_memory(); assert db.exec(\"CREATE TABLE t(id INTEGER PRIMARY KEY); INSERT INTO t VALUES(42)\"); " +
        "assert db.query_str(\"SELECT current_timestamp\") == \"1970-01-01 00:00:00\"; " +
        "assert !Sqlite.open(\"unavailable.db\").is_valid(); db.query_i64(\"SELECT id FROM t\") }"
    let checks = start_checks().replace("grace_js_write:", "grace_js_unix_ms:()=>0n,grace_js_random:(p,n)=>{require('node:crypto').randomFillSync(Buffer.from(e.memory.buffer,Number(p),Number(n)));return n},grace_js_write:")
    run_source("memory.grace", src, 3, checks + "assert.equal(e.start(),42n)")
}

test "Wasm signed mulhi_s, constant mulhi fast paths, bswap32/64 and const div lowering" {
    var m = mir_new()
    let main = mir_add_fn(mut m, "main", 0, MT_VOID, 0)
    ret(mut m, mir_add_bb(mut m, main), -1)

    let smulhi = mir_add_fn(mut m, "smulhi", 2, MT_I64, MF_EXPORT)
    let sb = mir_add_bb(mut m, smulhi)
    let sa = arg(mut m, sb, MT_I64, 0)
    let sbv = arg(mut m, sb, MT_I64, 1)
    ret(mut m, sb, value(mut m, sb, MOP_MULHI_U, MT_I64, 1, sa, sbv, -1, 0))

    // Constant rhs cases: bl==0, bh==0, positive magic, negative magic
    let c_pos = mir_add_fn(mut m, "smulhi_pos", 1, MT_I64, MF_EXPORT)
    let pb = mir_add_bb(mut m, c_pos)
    let pa = arg(mut m, pb, MT_I64, 0)
    ret(mut m, pb, value(mut m, pb, MOP_MULHI_U, MT_I64, 1, pa, constant(mut m, pb, 4736576211504157687), -1, 0))

    let c_neg = mir_add_fn(mut m, "smulhi_neg", 1, MT_I64, MF_EXPORT)
    let nb = mir_add_bb(mut m, c_neg)
    let na = arg(mut m, nb, MT_I64, 0)
    ret(mut m, nb, value(mut m, nb, MOP_MULHI_U, MT_I64, 1, na, constant(mut m, nb, -6148914691236517205), -1, 0))

    let c_lo0 = mir_add_fn(mut m, "umulhi_lo0", 1, MT_I64, MF_EXPORT)
    let lb = mir_add_bb(mut m, c_lo0)
    let la = arg(mut m, lb, MT_I64, 0)
    ret(mut m, lb, value(mut m, lb, MOP_MULHI_U, MT_I64, 0, la, constant(mut m, lb, 0x1234567800000000), -1, 0))

    let c_hi0 = mir_add_fn(mut m, "umulhi_hi0", 1, MT_I64, MF_EXPORT)
    let hb = mir_add_bb(mut m, c_hi0)
    let ha = arg(mut m, hb, MT_I64, 0)
    ret(mut m, hb, value(mut m, hb, MOP_MULHI_U, MT_I64, 0, ha, constant(mut m, hb, 0x89abcdef), -1, 0))

    let bs32 = mir_add_fn(mut m, "bswap32", 1, MT_I64, MF_EXPORT)
    let b32 = mir_add_bb(mut m, bs32)
    ret(mut m, b32, value(mut m, b32, MOP_BSWAP, MT_I64, 4, arg(mut m, b32, MT_I64, 0), -1, -1, 0))

    let bs64 = mir_add_fn(mut m, "bswap64", 1, MT_I64, MF_EXPORT)
    let b64 = mir_add_bb(mut m, bs64)
    ret(mut m, b64, value(mut m, b64, MOP_BSWAP, MT_I64, 8, arg(mut m, b64, MT_I64, 0), -1, -1, 0))

    let checks = "const e=new WebAssembly.Instance(mod,{}).exports;" +
        "const min=-(1n<<63n),max=~min,u=n=>BigInt.asUintN(64,n),s=n=>BigInt.asIntN(64,n);" +
        "const vals=[min,min+1n,-1000000007n,-1n,0n,1n,2n,997n,0xffffffffn,0x100000001n,max-1n,max];" +
        "for(const a of vals){" +
        "for(const b of vals)assert.equal(e.smulhi(a,b),s((a*b)>>64n));" +
        "assert.equal(e.smulhi_pos(a),s((a*4736576211504157687n)>>64n));" +
        "assert.equal(e.smulhi_neg(a),s((a*-6148914691236517205n)>>64n));" +
        "assert.equal(u(e.umulhi_lo0(a)),(u(a)*0x1234567800000000n)>>64n);" +
        "assert.equal(u(e.umulhi_hi0(a)),(u(a)*0x89abcdefn)>>64n)}" +
        "assert.equal(e.bswap32(0x1122334455667788n),0x88776655n);" +
        "assert.equal(u(e.bswap64(0x0123456789abcdefn)),0xefcdab8967452301n)"
    run_wasm(m, main, -1, checks)

    let div_src = "fn check_div(x:i64)->i64 { (x/3)+(x%3)+(x/7)+(x%7)+(x/10)+(x%10)+(x/997)+(x%997) }\n" +
        "fn main()->i64 { var s=0; var x=-5000; while x<=5000 { s+=check_div(x); x+=37 }; s }"
    let expect = start_checks() + "let s=0n;for(let x=-5000n;x<=5000n;x+=37n){s+=(x/3n)+(x%3n)+(x/7n)+(x%7n)+(x/10n)+(x%10n)+(x/997n)+(x%997n)}assert.equal(e.start(),s)"
    run_source("const_div.grace", div_src, 0, expect)
    run_source("const_div.grace", div_src, 3, expect)
}

test "Wasm SIMD uniform shifts, swizzle fast path, bitcasts, zero-blend and any_true" {
    let src = "use std.simd.{u8x16, u8x32, i32x4, i32x8, i64x4}\n" +
        "fn runtime_shift(v: i32x8, k: i64) -> i32x8 { v.shl(k).shr(k + 1) }\n" +
        "fn main() -> i64 {\n" +
        "    // Uniform constant and runtime shifts across u8/i32/i64 wide and narrow vectors\n" +
        "    let b16 = u8x16.splat(0xab).with_lane(3, 0x5c)\n" +
        "    assert b16.shr(4).lane(0) == 0x0a && b16.shr(4).lane(3) == 0x05\n" +
        "    assert b16.shl(3).lane(0) == ((0xab << 3) & 255)\n" +
        "    assert b16.shl(8).eq(b16).all()\n" +
        "    let w4 = b16.as_i32x4()\n" +
        "    assert w4.as_u8x16().eq(b16).all()\n" +
        "    let w8 = b16.concat(b16).as_i32x8()\n" +
        "    assert w8.as_u8x32().eq(b16.concat(b16)).all()\n" +
        "    let r8 = runtime_shift(i32x8.splat(-1024).with_lane(5, 4096), 3)\n" +
        "    assert r8.lane(0) == -512 && r8.lane(5) == 2048\n" +
        "    let q4 = i64x4.splat(-64).with_lane(2, 128)\n" +
        "    assert q4.shr(2).lane(0) == -16 && q4.shr(2).lane(2) == 32 && q4.shl(2).lane(2) == 512\n" +
        "    // Shuffle: masked (& 15) fast path + high-bit zeroing + bits 4..6 ignored (VPSHUFB semantics)\n" +
        "    var tbl = Bytes.zeroed(16)\n" +
        "    var i = 0\n" +
        "    while i < 16 { tbl[i] = 100 + i; i += 1 }\n" +
        "    let tv = u8x16.load(tbl, 0)\n" +
        "    let raw_idx = u8x16.splat(0x35).with_lane(1, 0x80).with_lane(2, 0xf2)\n" +
        "    let sh1 = tv.shuffle(raw_idx)\n" +
        "    assert sh1.lane(0) == 105 && sh1.lane(1) == 0 && sh1.lane(2) == 0\n" +
        "    let masked_idx = raw_idx & u8x16.splat(15)\n" +
        "    let sh2 = tv.shuffle(masked_idx)\n" +
        "    assert sh2.lane(0) == 105 && sh2.lane(1) == 100 && sh2.lane(2) == 102\n" +
        "    // vblend with zero vector (v128.and / v128.andnot) + v128.any_true (.any() / .none())\n" +
        "    let z = u8x32.zero()\n" +
        "    let v = u8x32.splat(7).with_lane(29, 99)\n" +
        "    let m = v.eq(u8x32.splat(99))\n" +
        "    assert m.any() && !m.none()\n" +
        "    assert !v.eq(u8x32.splat(42)).any() && v.eq(u8x32.splat(42)).none()\n" +
        "    let b_and = m.select(u8x32.splat(13), z)\n" +
        "    let b_andnot = m.select(z, u8x32.splat(13))\n" +
        "    assert b_and.lane(29) == 13 && b_and.lane(0) == 0\n" +
        "    assert b_andnot.lane(29) == 0 && b_andnot.lane(0) == 13\n" +
        "    0\n" +
        "}\n"
    run_source("wasm_simd_opt.grace", src, 0, start_checks() + "assert.equal(e.start(),0n)")
    run_source("wasm_simd_opt.grace", src, 3, start_checks() + "assert.equal(e.start(),0n)")
}

test "Wasm structured CFG nested loops, autovec reduce, unroll and irreducible fallback" {
    let src = "fn nested(n: i64) -> i64 {\n" +
        "    var acc = 0\n" +
        "    var i = 0\n" +
        "    while i < n {\n" +
        "        var j = 0\n" +
        "        while j < n {\n" +
        "            j += 1\n" +
        "            if j == 3 { continue }\n" +
        "            if i + j == 17 { break }\n" +
        "            acc += i * 10 + j\n" +
        "            if acc > 100000 { return acc }\n" +
        "        }\n" +
        "        i += 1\n" +
        "    }\n" +
        "    acc\n" +
        "}\n" +
        "fn lcg(n: i64, st: i64) -> i64 {\n" +
        "    if n <= 0 { return st }\n" +
        "    become lcg(n - 1, (st * 1103515245 + 12345) & 2147483647)\n" +
        "}\n" +
        "fn main() -> i64 {\n" +
        "    var v = Vec.new()\n" +
        "    for i in 0..257 { v.push(i * 3 - 7) }\n" +
        "    var sum = 0\n" +
        "    for i in 0..v.len() { sum += v[i] }\n" +
        "    sum + nested(12) + (lcg(100, 42) & 1023)\n" +
        "}\n"
    let checks = start_checks() +
        "let sum=0n;for(let i=0n;i<257n;i++)sum+=i*3n-7n;" +
        "let acc=0n;for(let i=0n;i<12n;i++){for(let j=0n;j<12n;){j+=1n;if(j===3n)continue;if(i+j===17n)break;acc+=i*10n+j}}" +
        "let st=42n;for(let k=0;k<100;k++)st=(st*1103515245n+12345n)&2147483647n;" +
        "assert.equal(e.start(),sum+acc+(st&1023n))"
    run_source("cfg_opt.grace", src, 0, checks)
    run_source("cfg_opt.grace", src, 3, checks)

    // Irreducible 2-entry loop constructed directly in MIR exercises the br_table fallback.
    var m = mir_new()
    let main = mir_add_fn(mut m, "main", 0, MT_I64, 0)
    let entry = mir_add_bb(mut m, main)
    ret(mut m, entry, constant(mut m, entry, 0))
    let f_irred = mir_add_fn(mut m, "irred", 1, MT_I64, MF_EXPORT)
    let e0 = mir_add_bb(mut m, f_irred)
    let l1 = mir_add_bb(mut m, f_irred)
    let l2 = mir_add_bb(mut m, f_irred)
    let done = mir_add_bb(mut m, f_irred)
    let x = arg(mut m, e0, MT_I64, 0)
    let z = constant(mut m, e0, 0)
    let one = constant(mut m, e0, 1)
    let _ = mir_emit(mut m, e0, MOP_BR_ICMP, MT_VOID, CC_EQ, -1, bin(mut m, e0, MOP_AND, x, one), z, -1, mir_pack_bb_pair(l1, l2))
    let p1 = mir_new_vreg(mut m, MT_I64)
    let p2 = mir_new_vreg(mut m, MT_I64)
    let d1 = mir_new_vreg(mut m, MT_I64)
    let d2 = mir_new_vreg(mut m, MT_I64)
    var b1 = Vec[i64].new(); b1.push(e0); b1.push(l2)
    var v1 = Vec[i64].new(); v1.push(x); v1.push(d2)
    let _ = mir_emit_phi(mut m, l1, MT_I64, p1, b1, v1)
    let _ = mir_emit(mut m, l1, MOP_SUB, MT_I64, 0, d1, p1, one, -1, 0)
    let _ = mir_emit(mut m, l1, MOP_BR_ICMP, MT_VOID, CC_SGT, -1, d1, z, -1, mir_pack_bb_pair(l2, done))
    var b2 = Vec[i64].new(); b2.push(e0); b2.push(l1)
    var v2 = Vec[i64].new(); v2.push(x); v2.push(d1)
    let _ = mir_emit_phi(mut m, l2, MT_I64, p2, b2, v2)
    let _ = mir_emit(mut m, l2, MOP_SUB, MT_I64, 0, d2, p2, one, -1, 0)
    let _ = mir_emit(mut m, l2, MOP_BR_ICMP, MT_VOID, CC_SGT, -1, d2, z, -1, mir_pack_bb_pair(l1, done))
    let out_v = mir_new_vreg(mut m, MT_I64)
    var bo = Vec[i64].new(); bo.push(l1); bo.push(l2)
    var vo = Vec[i64].new(); vo.push(d1); vo.push(d2)
    let _ = mir_emit_phi(mut m, done, MT_I64, out_v, bo, vo)
    ret(mut m, done, out_v)
    run_wasm(m, main, -1, "const e=new WebAssembly.Instance(mod,{}).exports;assert.equal(e.irred(6n),0n);assert.equal(e.irred(7n),0n)")
}

test "Wasm stdlib integration: rt_arch_wasm, enc, sort, crypto, swisstable, json and cstr_len" {
    let src = "use std.rt_arch.{ARCH_X64, ARCH_ARM64, rt_sha256_has_hw}\n" +
        "use std.enc\n" +
        "use std.sort\n" +
        "use std.crypto\n" +
        "use std.collections.{HashMap}\n" +
        "use std.json\n" +
        "use std.str\n" +
        "fn main() -> i64 {\n" +
        "    assert ARCH_X64 == 0 && ARCH_ARM64 == 0 && !rt_sha256_has_hw(0)\n" +
        "    // Base64 SIMD encode + decode (std and url, > 28 bytes)\n" +
        "    var raw = Bytes.zeroed(137)\n" +
        "    var i = 0\n" +
        "    while i < 137 { raw[i] = (i * 53 + 11) & 255; i += 1 }\n" +
        "    let b64 = enc.base64_encode_bytes(raw)\n" +
        "    let dec = enc.base64_decode(b64)\n" +
        "    assert dec.len() == 137 && dec[0] == raw[0] && dec[136] == raw[136]\n" +
        "    let b64u = enc.base64url_encode_bytes(raw)\n" +
        "    let decu = enc.base64url_decode(b64u)\n" +
        "    assert decu.len() == 137 && decu[73] == raw[73]\n" +
        "    // Sort (exercises both PDQSort and MSB radix / copy256_simd)\n" +
        "    var v = Vec.with_capacity(2500)\n" +
        "    var st = 42\n" +
        "    for k in 0..2500 { st = (st * 1103515245 + 12345) & 2147483647; v.push(st) }\n" +
        "    sort.asc(mut v)\n" +
        "    for k in 1..v.len() { assert v[k - 1] <= v[k] }\n" +
        "    // SHA-256 scalar path (NIST vector)\n" +
        "    assert crypto.sha256_str(\"abc\") == \"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\"\n" +
        "    // SwissTable HashMap (u8x16 SIMD probe)\n" +
        "    var hm = HashMap.with_capacity(256)\n" +
        "    for k in 0..200 { hm.insert(k * 17, k * 3 + 1) }\n" +
        "    for k in 0..200 { assert hm.get_or(k * 17, -1) == k * 3 + 1 }\n" +
        "    for k in 0..100 { hm.remove(k * 17) }\n" +
        "    assert hm.len() == 100\n" +
        "    // JSON SIMD u8x32 parse + builder + rt_cstr_len u8x32 path\n" +
        "    let long_s = \"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef!\"\n" +
        "    assert str.len(long_s) == 65\n" +
        "    var jb = json.JsonBuilder.new()\n" +
        "    jb.begin_obj(); jb.kv_str(\"msg\", long_s); jb.kv_i64(\"n\", 42); jb.end_obj()\n" +
        "    let doc = json.parse(jb.finish())\n" +
        "    assert doc.is_valid() && doc.get_i64(\"n\") == 42 && doc.get_str(\"msg\") == long_s\n" +
        "    0\n" +
        "}\n"
    let checks = start_checks().replace("grace_js_write:", "grace_js_random:(p,n)=>{require('node:crypto').randomFillSync(Buffer.from(e.memory.buffer,Number(p),Number(n)));return n},grace_js_write:") + "assert.equal(e.start(),0n)"
    run_source("wasm_stdlib.grace", src, 0, checks)
    run_source("wasm_stdlib.grace", src, 3, checks)
}
