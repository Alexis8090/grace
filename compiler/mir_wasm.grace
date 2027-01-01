// Direct MIR -> Wasm32. Grace values keep the native ABI (including 8-byte
// pointers). Only linear-memory addresses and table indices narrow to i32.
// Wasm locals hold SSA values. A br_table dispatcher handles arbitrary CFGs,
// with parallel phi copies on the incoming edges.
use compiler.ast.*
use compiler.mir.*
use std.str
use std.collections.{StrMap}

const WASM_TLS: i64 = 1024
const WASM_DATA: i64 = 4096
const WASM_STACK: i64 = 8388608
const WASM_SLOT_BYTES: i64 = 106496 // SLOTS in std/rt_island.grace, as i64
const WASM_I64: i64 = 0x7e
const WASM_I32: i64 = 0x7f
const WASM_F64: i64 = 0x7c
const WASM_F32: i64 = 0x7d
const WASM_VEC: i64 = 0x7b

static mut g_wasm_mir_error: str = ""

pub fn wasm_mir_error() -> str { g_wasm_mir_error }

fn fail(msg: str) {
    if str.len(g_wasm_mir_error) == 0 { g_wasm_mir_error = str.concat("wasm: ", msg) }
}

fn uleb(mut out: Bytes, n: i64) {
    var x = n
    while x >= 128 { out.push((x & 127) | 128); x = x >> 7 }
    out.push(x)
}

fn sleb(mut out: Bytes, n: i64) {
    var x = n
    while x < -64 || x >= 64 { out.push((x & 127) | 128); x = x >> 7 }
    out.push(x & 127)
}

fn opcode(mut out: Bytes, op: i64, arg: i64) {
    out.push(op)
    uleb(mut out, arg)
}

fn iconst(mut out: Bytes, n: i64) {
    out.push(0x42)
    sleb(mut out, n)
}

fn index_const(mut out: Bytes, n: i64) {
    out.push(0x41)
    sleb(mut out, n)
}

fn name(mut out: Bytes, s: str) {
    uleb(mut out, str.len(s))
    out.push_str(s)
}

fn blob(mut out: Bytes, b: Bytes) {
    uleb(mut out, b.len())
    out.push_bytes(b)
}

fn section(mut out: Bytes, id: i64, data: Bytes) {
    out.push(id)
    blob(mut out, data)
}

fn align(n: i64, a: i64) -> i64 { (n + a - 1) & -a }

fn val_type(ty: i64) -> i64 {
    if ty == MT_F64 { return WASM_F64 }
    if ty == MT_F32 { return WASM_F32 }
    if mir_ty_is_vec(ty) { return WASM_VEC }
    WASM_I64
}

// A 256-bit value occupies two consecutive v128 parameters, locals or results.
fn width(ty: i64) -> i64 {
    if ty == MT_VOID { return 0 }
    if ty == MT_V256 { return 2 }
    1
}

fn slots(n: i64) -> Vec[i64] {
    var v = Vec[i64].with_capacity(n)
    while v.len() < n { v.push(-1) }
    v
}

fn reset_vec(mut v: Vec[i64], n: i64, val: i64) {
    let cur = v.len()
    if cur < n { v.reserve(n - cur) }
    var i: i64 = 0
    let lim = if cur < n { cur } else { n }
    while i < lim { v[i] = val; i += 1 }
    while i < n { v.push(val); i += 1 }
}

struct Wasm {
    // Functions in traversal order. Table slot zero is the null function.
    functions: Vec[i64],
    slot: Vec[i64],
    import_id: Vec[i64],
    imports: Vec[i64],
    ro: Vec[i64],
    globals: Vec[i64],
    data: Bytes,
    stack_base: i64,
    types: StrMap,
    type_data: Bytes,
    // Reuse maps indexed by module-wide IDs across all functions.
    local: Vec[i64],
    offset: Vec[i64],
    label: Vec[i64],
    uses: Vec[i64],
    inlined: Vec[i64],
    // Reusable per-function scratch buffers (zero per-function mallocs)
    vis_stamp: i64,
    bb_vis: Vec[i64],
    dfs_bb: Vec[i64],
    dfs_si: Vec[i64],
    post_bbs: Vec[i64],
    rpo_bbs: Vec[i64],
    local_types: Bytes,
    local_groups: Bytes,
    empty_k: Vec[i64],
    empty_t: Vec[i64],
    loop_end: Vec[i64],
    sc_kind: Vec[i64],
    sc_start: Vec[i64],
    sc_end: Vec[i64],
    sc_target: Vec[i64],
    first_src: Vec[i64],
    open_head: Vec[i64],
    open_next: Vec[i64],
    row: Vec[i64],
    st_cur_hdr: Vec[i64],
    st_parent_hdr: Vec[i64],
    st_loop_size: Vec[i64],
    st_stamp_arr: Vec[i64],
    st_work: Vec[i64],
    st_owner: Vec[i64],
    st_in_deg: Vec[i64],
    st_head: Vec[i64],
    st_next_ready: Vec[i64],
    st_active: Vec[i64],
    st_order: Vec[i64],
    st_pos: Vec[i64],
    stack_vreg: i64,
    pc: i64,
    tmp: i64,
    frame: i64,
    // A standalone module has no `start` export and omits what it does not use.
    standalone: bool,
    has_stack: bool,
    has_table: bool,
    has_tls: bool,
    slots: i64, // address of the storage behind grace_wasm_slots, or -1
}

fn take_bytes(take b: Bytes) -> Bytes { b }
fn take_types(take t: StrMap) -> StrMap { t }

impl Wasm {
    pub fn __drop(mut self) {
        let _functions = mir_take_vec(take self.functions)
        let _slot = mir_take_vec(take self.slot)
        let _import_id = mir_take_vec(take self.import_id)
        let _imports = mir_take_vec(take self.imports)
        let _ro = mir_take_vec(take self.ro)
        let _globals = mir_take_vec(take self.globals)
        let _data = take_bytes(take self.data)
        let _types = take_types(take self.types)
        let _type_data = take_bytes(take self.type_data)
        let _local = mir_take_vec(take self.local)
        let _offset = mir_take_vec(take self.offset)
        let _label = mir_take_vec(take self.label)
        let _uses = mir_take_vec(take self.uses)
        let _inlined = mir_take_vec(take self.inlined)
        let _bb_vis = mir_take_vec(take self.bb_vis)
        let _dfs_bb = mir_take_vec(take self.dfs_bb)
        let _dfs_si = mir_take_vec(take self.dfs_si)
        let _post_bbs = mir_take_vec(take self.post_bbs)
        let _rpo_bbs = mir_take_vec(take self.rpo_bbs)
        let _local_types = take_bytes(take self.local_types)
        let _local_groups = take_bytes(take self.local_groups)
        let _empty_k = mir_take_vec(take self.empty_k)
        let _empty_t = mir_take_vec(take self.empty_t)
        let _loop_end = mir_take_vec(take self.loop_end)
        let _sc_kind = mir_take_vec(take self.sc_kind)
        let _sc_start = mir_take_vec(take self.sc_start)
        let _sc_end = mir_take_vec(take self.sc_end)
        let _sc_target = mir_take_vec(take self.sc_target)
        let _first_src = mir_take_vec(take self.first_src)
        let _open_head = mir_take_vec(take self.open_head)
        let _open_next = mir_take_vec(take self.open_next)
        let _row = mir_take_vec(take self.row)
        let _st_cur_hdr = mir_take_vec(take self.st_cur_hdr)
        let _st_parent_hdr = mir_take_vec(take self.st_parent_hdr)
        let _st_loop_size = mir_take_vec(take self.st_loop_size)
        let _st_stamp_arr = mir_take_vec(take self.st_stamp_arr)
        let _st_work = mir_take_vec(take self.st_work)
        let _st_owner = mir_take_vec(take self.st_owner)
        let _st_in_deg = mir_take_vec(take self.st_in_deg)
        let _st_head = mir_take_vec(take self.st_head)
        let _st_next_ready = mir_take_vec(take self.st_next_ready)
        let _st_active = mir_take_vec(take self.st_active)
        let _st_order = mir_take_vec(take self.st_order)
        let _st_pos = mir_take_vec(take self.st_pos)
    }
}

fn new_wasm(m: MirMod, standalone: bool) -> Wasm {
    let nv = m.vreg_ty.len()
    let nb = m.bb_first.len()
    Wasm {
        functions: Vec[i64].with_capacity(m.fn_names.len()),
        slot: slots(m.fn_names.len()),
        import_id: slots(m.ext_syms.len()),
        imports: Vec[i64].with_capacity(m.ext_syms.len()),
        ro: slots(m.ro_offs.len()),
        globals: slots(m.glob_names.len()),
        data: Bytes.with_capacity(m.rodata.len() + 4096),
        stack_base: 0,
        types: StrMap.with_capacity(64),
        type_data: Bytes.with_capacity(512),
        local: slots(nv), offset: slots(nv),
        label: slots(nb),
        uses: Vec[i64].zeroed(nv), inlined: Vec[i64].zeroed(nv),
        vis_stamp: 0,
        bb_vis: Vec[i64].zeroed(nb),
        dfs_bb: Vec[i64].with_capacity(64),
        dfs_si: Vec[i64].with_capacity(64),
        post_bbs: Vec[i64].with_capacity(64),
        rpo_bbs: Vec[i64].with_capacity(64),
        local_types: Bytes.with_capacity(128),
        local_groups: Bytes.with_capacity(64),
        empty_k: Vec[i64].new(),
        empty_t: Vec[i64].new(),
        loop_end: Vec[i64].with_capacity(64),
        sc_kind: Vec[i64].with_capacity(64),
        sc_start: Vec[i64].with_capacity(64),
        sc_end: Vec[i64].with_capacity(64),
        sc_target: Vec[i64].with_capacity(64),
        first_src: Vec[i64].with_capacity(64),
        open_head: Vec[i64].with_capacity(64),
        open_next: Vec[i64].with_capacity(64),
        row: Vec[i64].with_capacity(16),
        st_cur_hdr: Vec[i64].with_capacity(64),
        st_parent_hdr: Vec[i64].with_capacity(64),
        st_loop_size: Vec[i64].with_capacity(64),
        st_stamp_arr: Vec[i64].with_capacity(64),
        st_work: Vec[i64].with_capacity(64),
        st_owner: Vec[i64].with_capacity(64),
        st_in_deg: Vec[i64].with_capacity(64),
        st_head: Vec[i64].with_capacity(64),
        st_next_ready: Vec[i64].with_capacity(64),
        st_active: Vec[i64].with_capacity(32),
        st_order: Vec[i64].with_capacity(64),
        st_pos: Vec[i64].with_capacity(64),
        stack_vreg: -1, pc: 0, tmp: 0, frame: 0,
        standalone: standalone, has_stack: !standalone, has_table: !standalone, has_tls: !standalone, slots: -1,
    }
}

// Zero-allocation RPO block collector matching `mir_fn_bbs(m, fid)` order bit-for-bit.
fn wasm_collect_rpo(mut w: Wasm, m: MirMod, fid: i64) {
    w.rpo_bbs.clear()
    let entry = m.fn_entry_bb[fid]
    let total_bbs = m.bb_first.len()
    if entry < 0 || entry >= total_bbs || m.bb_dead[entry] != 0 { return }
    if mir_bb_succ_count(m, entry) == 0 {
        w.rpo_bbs.push(entry)
        return
    }
    w.vis_stamp += 1
    let stamp = w.vis_stamp
    w.dfs_bb.clear()
    w.dfs_si.clear()
    w.post_bbs.clear()
    w.bb_vis[entry] = stamp
    w.dfs_bb.push(entry)
    w.dfs_si.push(0)
    while w.dfs_bb.len() > 0 {
        let top = w.dfs_bb.len() - 1
        let b = w.dfs_bb[top]
        let si = w.dfs_si[top]
        let scnt = mir_bb_succ_count(m, b)
        if si < scnt {
            w.dfs_si[top] = si + 1
            let cold_true = scnt == 2 && mir_branch_hint(m, m.bb_last[b]) == MH_UNLIKELY
            let s = mir_bb_succ_at(m, b, if cold_true { si } else { scnt - 1 - si })
            if s >= 0 && s < total_bbs && m.bb_dead[s] == 0 && m.bb_fn[s] == fid && w.bb_vis[s] != stamp {
                w.bb_vis[s] = stamp
                w.dfs_bb.push(s)
                w.dfs_si.push(0)
            }
        } else {
            let _ = w.dfs_bb.pop()
            let _ = w.dfs_si.pop()
            w.post_bbs.push(b)
        }
    }
    var k = w.post_bbs.len() - 1
    while k >= 0 {
        w.rpo_bbs.push(w.post_bbs[k])
        k -= 1
    }
}

fn enqueue(mut w: Wasm, m: MirMod, fid: i64) {
    if fid < 0 || fid >= m.fn_names.len() { fail("invalid function index"); return }
    if w.slot[fid] >= 0 { return }
    if m.fn_entry_bb[fid] < 0 { fail("missing body for " + m.fn_names.get(fid)); return }
    w.functions.push(fid)
    w.slot[fid] = w.functions.len()
}

fn fn_index(w: Wasm, fid: i64) -> i64 { w.imports.len() + w.slot[fid] - 1 }

fn raw_name(s: str) -> str {
    if str.starts_with(s, "gm_") {
        let i = str.find(s, "__")
        if i >= 0 { return str.slice(s, i + 2, str.len(s)) }
    }
    str.concat("", s)
}

fn intrinsic(s: str) -> bool {
    s == "grace_wasm_memory_grow" || s == "grace_wasm_memory_size" || s == "grace_wasm_slots"
}

const ISLAND_PREFIX: str = "grace_env_"

// Parameters of an import that belongs to the island runtime: `s` is an
// address and a length as i32, `l` an i64. Empty for any other import.
fn island_params(sym: str) -> str {
    if !str.starts_with(sym, ISLAND_PREFIX) { return "" }
    match str.slice(sym, str.len(ISLAND_PREFIX), str.len(sym)) {
        "dom_set_text" | "dom_set_html" => "ss",
        "dom_set_i64" | "dom_set_width_pct" => "sl",
        "dom_set_fixed1" => "sls",
        "dom_set_attr" | "dom_set_style" => "sss",
        "dom_set_class" => "ssl",
        "canvas_clear" => "lls",
        "canvas_circle" => "llls",
        "canvas_rect" | "canvas_glow" => "lllls",
        "canvas_round_rect" | "canvas_stroke_rect" | "canvas_alpha_rect" | "canvas_line" => "llllls",
        "canvas_text" | "canvas_text_right" => "lllss",
        "canvas_text_i64" => "lllsl",
        "log_i64" => "l",
        _ => "",
    }
}

// Whether argument `i` of an island import is an address or a length.
fn island_narrow(params: str, i: i64) -> bool {
    var at = 0
    var k = 0
    while k < str.len(params) {
        let words = if params[k] == 's' { 2 } else { 1 }
        if i < at + words { return words == 2 }
        at += words
        k += 1
    }
    false
}

// Trace calls and address-taken functions from the public roots. Unreferenced
// externs, global initializers and literals must not leak into the client.
fn trace(mut w: Wasm, m: MirMod, entry: i64, init: i64) {
    if entry >= 0 { enqueue(mut w, m, entry) }
    if init >= 0 && !w.standalone { enqueue(mut w, m, init) }
    var i = 0
    while i < m.fn_names.len() {
        if (m.fn_flags[i] & MF_EXPORT) != 0 { enqueue(mut w, m, i) }
        i += 1
    }
    i = 0
    while i < w.functions.len() {
        wasm_collect_rpo(mut w, m, w.functions[i])
        var j = 0
        while j < w.rpo_bbs.len() {
            var ins = m.bb_first[w.rpo_bbs[j]]
            while ins >= 0 {
                let op = m.in_op[ins]
                let id = m.in_imm[ins]
                if op == MOP_CONST_FN || op == MOP_CALL || op == MOP_TAILCALL {
                    enqueue(mut w, m, id)
                } else if op == MOP_CONST_GLOBAL {
                    w.globals[id] = 0
                    let rid = m.glob_ro_id[id]
                    if rid >= 0 { w.ro[rid] = 0 }
                } else if op == MOP_CONST_STR {
                    w.ro[id] = 0
                } else if op == MOP_CALL_EXT && w.import_id[id] < 0 {
                    if !intrinsic(m.ext_syms.get(id)) {
                        w.import_id[id] = w.imports.len()
                        w.imports.push(ins)
                    } else if m.ext_syms.get(id) == "grace_wasm_slots" { w.slots = 0 }
                } else if op == MOP_CALL_IND || op == MOP_TAILCALL_IND { w.has_table = true }
                else if op == MOP_ALLOCA { w.has_stack = true }
                else if op == MOP_THREAD_PTR {
                    // The runtime is in use, so its state needs setting up.
                    w.has_tls = true
                    if init >= 0 { enqueue(mut w, m, init) }
                }
                ins = m.in_next[ins]
            }
            j += 1
        }
        i += 1
    }
}

fn layout(mut w: Wasm, m: MirMod) {
    var i = 0
    while i < w.ro.len() {
        if w.ro[i] >= 0 {
            w.ro[i] = WASM_DATA + w.data.len()
            let off = m.ro_offs[i]
            let rlen = m.ro_lens[i]
            if rlen > 0 { w.data.push_bytes_slice(m.rodata, off, rlen) }
            w.data.push(0)
        }
        i += 1
    }
    // Place initialized globals first, then leave zero-initialized storage
    // outside the active data segment.
    var pos = WASM_DATA + w.data.len()
    var pass = 0
    while pass < 2 {
        i = 0
        while i < w.globals.len() {
            let rid = m.glob_ro_id[i]
            let initialized = rid >= 0 || m.glob_init_i64[i] != 0
            if w.globals[i] >= 0 && initialized == (pass == 0) {
                pos = align(pos, 16)
                w.globals[i] = pos
                if initialized {
                    while WASM_DATA + w.data.len() < pos { w.data.push(0) }
                    w.data.push_u64_le(if rid >= 0 { w.ro[rid] } else { m.glob_init_i64[i] })
                }
                pos += if m.glob_sizes[i] < 8 { 8 } else { m.glob_sizes[i] }
            }
            i += 1
        }
        pass += 1
    }
    if w.slots >= 0 {
        w.slots = align(pos, 16)
        pos = w.slots + WASM_SLOT_BYTES
    }
    w.stack_base = align(pos, 65536)
    if w.stack_base + WASM_STACK > 4294967296 { fail("static data exceeds Wasm32 memory") }
}

fn param_type(m: MirMod, fid: i64, index: i64) -> i64 {
    let v = m.fn_param_vregs[m.fn_param_vregs_start[fid] + index]
    if v < 0 { return MT_I64 }
    m.vreg_ty[v]
}

// A signature key is a string of nonzero Wasm type bytes with a separator.
// Parameter source is either a function, a call site, or neither (start).
fn signature(mut w: Wasm, m: MirMod, fid: i64, ins: i64, result: i64) -> i64 {
    var n = 0
    if fid >= 0 { n = m.fn_nparams[fid] }
    else if ins >= 0 { n = m.in_aux_len[ins] }
    let island = if ins >= 0 && m.in_op[ins] == MOP_CALL_EXT { island_params(m.ext_syms.get(m.in_imm[ins])) } else { "" }
    var key = StringBuilder.with_capacity(n + 4)
    var i = 0
    while i < n {
        let ty = if fid >= 0 { param_type(m, fid, i) } else { m.vreg_ty[m.aux_a[m.in_aux_start[ins] + i]] }
        key.push_byte(if str.len(island) > 0 && island_narrow(island, i) { WASM_I32 } else { val_type(ty) })
        if ty == MT_V256 { key.push_byte(WASM_VEC) }
        i += 1
    }
    key.push_byte(0x40)
    if result != MT_VOID { key.push_byte(val_type(result)) }
    if result == MT_V256 { key.push_byte(WASM_VEC) }
    let s = key.finish()
    let id = w.types.get_or(s, -1)
    if id >= 0 { return id }
    let next = w.types.len()
    w.types.insert(s, next)
    let params = str.len(s) - 1 - width(result)
    opcode(mut w.type_data, 0x60, params)
    i = 0
    while i < str.len(s) {
        if i == params { w.type_data.push(width(result)) }
        else { w.type_data.push(str.byte_at(s, i)) }
        i += 1
    }
    next
}

fn to_i32_signed(c: i64) -> i64 {
    let lo = c & 0xffffffff
    if lo >= 0x80000000 { lo - 0x100000000 } else { lo }
}

fn is_const_i64(m: MirMod, v: i64) -> bool {
    if v < 0 { return false }
    let d = m.vreg_def[v]
    d >= 0 && m.in_dead[d] == 0 && m.in_op[d] == MOP_CONST_I64
}

fn const_i64(m: MirMod, v: i64) -> i64 {
    m.in_imm[m.vreg_def[v]]
}

fn is_const_zero(m: MirMod, v: i64) -> bool {
    is_const_i64(m, v) && const_i64(m, v) == 0
}

fn uniform_shift_scalar(m: MirMod, ins: i64) -> i64 {
    let op = m.in_op[ins]
    if op != MOP_VSHL && op != MOP_VSHR { return -1 }
    let kind = m.in_sub[ins] >> 1
    if kind >= 3 { return -1 }
    let vb = m.in_b[ins]
    if vb < 0 { return -1 }
    let d = m.vreg_def[vb]
    if d >= 0 && m.in_dead[d] == 0 && m.in_op[d] == MOP_VSPLAT && (m.in_sub[d] >> 1) == kind {
        return m.in_a[d]
    }
    -1
}

fn is_vec_zero(m: MirMod, v: i64) -> bool {
    if v < 0 { return false }
    let d = m.vreg_def[v]
    if d >= 0 && m.in_dead[d] == 0 && m.in_op[d] == MOP_VSPLAT {
        let s = m.in_a[d]
        if is_const_zero(m, s) { return true }
        if s >= 0 {
            let ds = m.vreg_def[s]
            if ds >= 0 && m.in_dead[ds] == 0 && m.in_op[ds] == MOP_CONST_F64 && m.in_imm[ds] == 0 {
                return true
            }
        }
    }
    false
}

fn is_all_bits_mask(m: MirMod, v: i64, depth: i64) -> bool {
    if v < 0 || depth <= 0 { return false }
    let d = m.vreg_def[v]
    if d < 0 || m.in_dead[d] != 0 { return false }
    let op = m.in_op[d]
    if op == MOP_VCMP { return true }
    if op == MOP_VAND || op == MOP_VOR || op == MOP_VXOR {
        return is_all_bits_mask(m, m.in_a[d], depth - 1) && is_all_bits_mask(m, m.in_b[d], depth - 1)
    }
    if op == MOP_COPY { return is_all_bits_mask(m, m.in_a[d], depth - 1) }
    false
}

fn is_safe_u8_splat_mask(m: MirMod, v: i64) -> bool {
    if v < 0 { return false }
    let d = m.vreg_def[v]
    if d >= 0 && m.in_dead[d] == 0 && m.in_op[d] == MOP_VSPLAT && (m.in_sub[d] >> 1) == 0 {
        let s = m.in_a[d]
        if is_const_i64(m, s) && (const_i64(m, s) & 0x70) == 0 { return true }
    }
    false
}

fn vshuf_indices_safe(m: MirMod, vb: i64) -> bool {
    if vb < 0 { return false }
    if is_safe_u8_splat_mask(m, vb) { return true }
    let d = m.vreg_def[vb]
    if d >= 0 && m.in_dead[d] == 0 && m.in_op[d] == MOP_VAND {
        return is_safe_u8_splat_mask(m, m.in_a[d]) || is_safe_u8_splat_mask(m, m.in_b[d])
    }
    false
}

fn emit_const(mut out: Bytes, w: Wasm, m: MirMod, v: i64) {
    let d = m.vreg_def[v]
    let op = m.in_op[d]
    let imm = m.in_imm[d]
    if op == MOP_CONST_I64 { iconst(mut out, imm) }
    else if op == MOP_CONST_STR { iconst(mut out, w.ro[imm]) }
    else if op == MOP_CONST_GLOBAL { iconst(mut out, w.globals[imm]) }
    else if op == MOP_CONST_FN { iconst(mut out, w.slot[imm]) }
    else if op == MOP_CONST_F64 {
        out.push(0x44)
        out.push_u64_le(imm)
        if m.in_ty[d] == MT_F32 { out.push(0xb6) }
    }
}

fn get(mut out: Bytes, mut w: Wasm, m: MirMod, v: i64) {
    if w.stack_vreg == v {
        w.stack_vreg = -1
        return
    }
    if w.inlined[v] == 1 {
        emit_const(mut out, w, m, v)
        return
    }
    opcode(mut out, 0x20, w.local[v])
}

fn read_value(mut out: Bytes, mut w: Wasm, m: MirMod, v: i64) {
    if w.inlined[v] == 6 {
        opcode(mut out, 0x20, w.local[v])
        opcode(mut out, 0x20, w.local[v])
        return
    }
    get(mut out, mut w, m, v)
    if m.vreg_ty[v] == MT_V256 { opcode(mut out, 0x20, w.local[v] + 1) }
}

fn save_value(mut out: Bytes, w: Wasm, m: MirMod, v: i64) {
    if m.vreg_ty[v] == MT_V256 { opcode(mut out, 0x21, w.local[v] + 1) }
    opcode(mut out, 0x21, w.local[v])
}

fn addr(mut out: Bytes, mut w: Wasm, m: MirMod, v: i64) {
    if w.stack_vreg != v && w.inlined[v] == 1 {
        let d = m.vreg_def[v]
        let op = m.in_op[d]
        let imm = m.in_imm[d]
        if op == MOP_CONST_I64 { index_const(mut out, to_i32_signed(imm)); return }
        if op == MOP_CONST_STR { index_const(mut out, to_i32_signed(w.ro[imm])); return }
        if op == MOP_CONST_GLOBAL { index_const(mut out, to_i32_signed(w.globals[imm])); return }
        if op == MOP_CONST_FN { index_const(mut out, to_i32_signed(w.slot[imm])); return }
    }
    get(mut out, mut w, m, v)
    out.push(0xa7) // i32.wrap_i64
}

fn next_emitted_inst(m: MirMod, w: Wasm, ins: i64) -> i64 {
    var cur = m.in_next[ins]
    while cur >= 0 {
        let op = m.in_op[cur]
        let dst = m.in_dst[cur]
        if op == MOP_NOP || (dst >= 0 && (w.inlined[dst] == 1 || w.inlined[dst] == 5)) {
            cur = m.in_next[cur]
        } else {
            return cur
        }
    }
    -1
}

fn is_comm_int_binop(op: i64) -> bool {
    op == MOP_ADD || op == MOP_MUL || op == MOP_AND || op == MOP_OR || op == MOP_XOR
}

fn is_comm_vec_binop(op: i64) -> bool {
    op == MOP_VAND || op == MOP_VOR || op == MOP_VXOR || op == MOP_VADD || op == MOP_VMUL
}

fn vec_uses_scalar(op: i64, kind: i64, imm: i64) -> bool {
    op == MOP_VSHL || op == MOP_VSHR || (op == MOP_VMUL && kind == 0) ||
    (op == MOP_VDIV && kind < 3) || ((op == MOP_VMIN || op == MOP_VMAX) && kind == 2) ||
    ((op == MOP_VADD || op == MOP_VSUB) && imm == 1 && (kind == 1 || kind == 2))
}

// Returns true iff `nxt` is guaranteed to push `dst` as its very first operand
// on the Wasm value stack (and read it at most once when `single_use` is true).
fn can_consume_stack_first(m: MirMod, w: Wasm, nxt: i64, dst: i64, single_use: bool) -> bool {
    let op = m.in_op[nxt]
    let a = m.in_a[nxt]
    let b = m.in_b[nxt]
    let c = m.in_c[nxt]
    if op == MOP_COPY || op == MOP_BLACK_BOX {
        return a == dst && width(m.in_ty[nxt]) == 1
    }
    if op >= MOP_ADD && op <= MOP_ROTR {
        if op == MOP_MULHI_U || op == MOP_NEG || op == MOP_BSWAP { return false }
        if op >= MOP_NOT && op <= MOP_POPCNT { return a == dst }
        if is_comm_int_binop(op) {
            return a == dst || b == dst
        }
        return a == dst
    }
    if op == MOP_ICMP {
        // Guard against v128.any_true fused operands
        if a >= 0 && w.inlined[a] == 3 { return false }
        if b >= 0 && w.inlined[b] == 3 { return false }
        return a == dst || b == dst
    }
    if op == MOP_SELECT {
        return width(m.in_ty[nxt]) == 1 && b == dst
    }
    if op == MOP_BR_ICMP {
        if mir_unpack_true_bb(m.in_imm[nxt]) == mir_unpack_false_bb(m.in_imm[nxt]) { return false }
        if a >= 0 && w.inlined[a] == 3 { return false }
        if b >= 0 && w.inlined[b] == 3 { return false }
        return a == dst || b == dst
    }
    if op == MOP_BR {
        return b != c && a == dst && w.inlined[a] != 2
    }
    if op == MOP_RET {
        return a == dst && width(m.vreg_ty[dst]) == 1
    }
    if op >= MOP_FADD && op <= MOP_F32_TO_F16 {
        return a == dst
    }
    if op == MOP_LOAD || op == MOP_LOAD_IDX || op == MOP_STORE || op == MOP_STORE_IDX || op == MOP_LEA {
        return a == dst
    }
    if op == MOP_VLOAD {
        return a == dst && m.in_ty[nxt] == MT_V128
    }
    if op == MOP_VSTORE {
        return a == dst && m.vreg_ty[b] == MT_V128
    }
    if op == MOP_SET_THREAD_PTR {
        return a == dst
    }
    if op == MOP_CALL || op == MOP_CALL_EXT || op == MOP_CALL_IND {
        let n = m.in_aux_len[nxt]
        if n > 0 {
            let arg0 = m.aux_a[m.in_aux_start[nxt]]
            return arg0 == dst && width(m.vreg_ty[dst]) == 1
        }
        return op == MOP_CALL_IND && a == dst
    }
    if op == MOP_VMOVEMASK || op == MOP_VEXTRACT {
        return a == dst && m.vreg_ty[a] == MT_V128
    }
    if op == MOP_VSPLAT {
        return a == dst && m.in_ty[nxt] == MT_V128
    }
    if op >= MOP_VADD && op <= MOP_VSHL && width(m.in_ty[nxt]) == 1 {
        let kind = m.in_sub[nxt] >> 1
        let imm = m.in_imm[nxt]
        if op == MOP_VSHL || op == MOP_VSHR {
            return a == dst && uniform_shift_scalar(m, nxt) >= 0
        }
        if op == MOP_VSHUF {
            return a == dst && b >= 0 && (!single_use || b != dst)
        }
        if op == MOP_VBLEND {
            if is_vec_zero(m, b) { return c == dst }
            return b == dst
        }
        if op == MOP_VFMA || op == MOP_VINSERT {
            return a == dst
        }
        if op == MOP_VWIDEN || op == MOP_VPACK || op == MOP_VMADDUBSW || op == MOP_VMADDWD || op == MOP_VREDUCE {
            return false
        }
        if vec_uses_scalar(op, kind, imm) { return false }
        if is_comm_vec_binop(op) { return a == dst || b == dst }
        return a == dst
    }
    false
}

fn analyze_fn(mut w: Wasm, m: MirMod, fid: i64, blocks: Vec[i64]) {
    var i = 0
    while i < m.fn_nparams[fid] {
        let v = m.fn_param_vregs[m.fn_param_vregs_start[fid] + i]
        if v >= 0 { w.uses[v] = 0; w.inlined[v] = 0 }
        i += 1
    }
    i = 0
    while i < blocks.len() {
        var ins = m.bb_first[blocks[i]]
        while ins >= 0 {
            let v = m.in_dst[ins]
            if v >= 0 { w.uses[v] = 0; w.inlined[v] = 0 }
            ins = m.in_next[ins]
        }
        i += 1
    }
    // Count uses across all reachable instructions and phis.
    i = 0
    while i < blocks.len() {
        var ins = m.bb_first[blocks[i]]
        while ins >= 0 {
            let op = m.in_op[ins]
            let mask = mir_op_vreg_mask(op)
            if (mask & 1) != 0 {
                let va = m.in_a[ins]
                if va >= 0 { w.uses[va] = w.uses[va] + 1 }
            }
            if (mask & 2) != 0 {
                let sc = uniform_shift_scalar(m, ins)
                if sc >= 0 {
                    // Uniform shift fast path bypasses the splat vector and reads `sc` directly.
                    if !is_const_i64(m, sc) { w.uses[sc] = w.uses[sc] + 2 }
                } else if op == MOP_VBLEND && is_vec_zero(m, m.in_b[ins]) {
                    // vblend(mask, 0, c) -> v128.andnot(c, mask); skips zero vector `b`.
                } else {
                    let vb = m.in_b[ins]
                    if vb >= 0 { w.uses[vb] = w.uses[vb] + 1 }
                }
            }
            if (mask & 4) != 0 {
                if op == MOP_VBLEND && is_vec_zero(m, m.in_c[ins]) && !is_vec_zero(m, m.in_b[ins]) {
                    // vblend(mask, b, 0) -> v128.and(b, mask); skips zero vector `c`.
                } else {
                    let vc = m.in_c[ins]
                    if vc >= 0 { w.uses[vc] = w.uses[vc] + 1 }
                }
            }
            if (mask & 8) != 0 {
                let start = m.in_aux_start[ins]
                let end = start + m.in_aux_len[ins]
                var k = start
                while k < end {
                    let v = if op == MOP_PHI { m.aux_b[k] } else { m.aux_a[k] }
                    if v >= 0 { w.uses[v] = w.uses[v] + 1 }
                    k += 1
                }
            }
            ins = m.in_next[ins]
        }
        i += 1
    }
    // Pass 1: rematerialize scalar/address constants & drop dead splats.
    i = 0
    while i < blocks.len() {
        var ins = m.bb_first[blocks[i]]
        while ins >= 0 {
            let op = m.in_op[ins]
            let dst = m.in_dst[ins]
            if dst >= 0 {
                if op == MOP_CONST_I64 || op == MOP_CONST_STR || op == MOP_CONST_GLOBAL || op == MOP_CONST_FN {
                    w.inlined[dst] = 1
                } else if op == MOP_CONST_F64 && w.uses[dst] <= 2 {
                    w.inlined[dst] = 1
                } else if op == MOP_VSPLAT && w.uses[dst] == 0 {
                    w.inlined[dst] = 5
                } else if op == MOP_VSPLAT && m.in_ty[ins] == MT_V256 {
                    // Both 128-bit halves of a v256 splat are identical; share one v128 local.
                    w.inlined[dst] = 6
                }
            }
            ins = m.in_next[ins]
        }
        i += 1
    }
    // Pass 2: fuse single-use ICMP/FCMP into SELECT/BR, and VMOVEMASK(vcmp) ==/!= 0 into v128.any_true.
    i = 0
    while i < blocks.len() {
        var ins = m.bb_first[blocks[i]]
        while ins >= 0 {
            let op = m.in_op[ins]
            let dst = m.in_dst[ins]
            if dst >= 0 && w.inlined[dst] == 0 && w.uses[dst] == 1 {
                if op == MOP_ICMP || op == MOP_FCMP {
                    let nxt = next_emitted_inst(m, w, ins)
                    if nxt >= 0 {
                        let nop = m.in_op[nxt]
                        if nop == MOP_BR && m.in_a[nxt] == dst && m.in_b[nxt] != m.in_c[nxt] {
                            w.inlined[dst] = 2
                        } else if nop == MOP_SELECT && m.in_a[nxt] == dst &&
                                  m.in_b[nxt] != dst && m.in_c[nxt] != dst &&
                                  width(m.in_ty[nxt]) == 1 {
                            w.inlined[dst] = 2
                        }
                    }
                } else if op == MOP_VMOVEMASK && is_all_bits_mask(m, m.in_a[ins], 4) {
                    let nxt = next_emitted_inst(m, w, ins)
                    if nxt >= 0 {
                        let nop = m.in_op[nxt]
                        let cc = m.in_sub[nxt]
                        if (nop == MOP_BR_ICMP || nop == MOP_ICMP) && (cc == CC_EQ || cc == CC_NE) {
                            let na = m.in_a[nxt]
                            let nb = m.in_b[nxt]
                            if (na == dst && is_const_zero(m, nb)) || (nb == dst && is_const_zero(m, na)) {
                                if nop == MOP_ICMP || mir_unpack_true_bb(m.in_imm[nxt]) != mir_unpack_false_bb(m.in_imm[nxt]) {
                                    w.inlined[dst] = 3
                                }
                            }
                        }
                    }
                }
            }
            ins = m.in_next[ins]
        }
        i += 1
    }
    // Pass 3: single-use stack-top forwarding (avoids allocating a local).
    i = 0
    while i < blocks.len() {
        var ins = m.bb_first[blocks[i]]
        while ins >= 0 {
            let op = m.in_op[ins]
            let dst = m.in_dst[ins]
            if dst >= 0 && w.inlined[dst] == 0 && w.uses[dst] == 1 &&
               op != MOP_ARG && op != MOP_PHI && op != MOP_NOP && width(m.vreg_ty[dst]) == 1 {
                let nxt = next_emitted_inst(m, w, ins)
                if nxt >= 0 && (m.in_dst[nxt] < 0 || w.inlined[m.in_dst[nxt]] == 0) &&
                   can_consume_stack_first(m, w, nxt, dst, true) {
                    w.inlined[dst] = 4
                }
            }
            ins = m.in_next[ins]
        }
        i += 1
    }
}

fn locals(mut out: Bytes, mut w: Wasm, m: MirMod, fid: i64, blocks: Vec[i64]) {
    var first = 0
    var i = 0
    while i < m.fn_nparams[fid] {
        let v = m.fn_param_vregs[m.fn_param_vregs_start[fid] + i]
        if v >= 0 { w.local[v] = first }
        first += width(param_type(m, fid, i))
        i += 1
    }
    w.local_types.clear()
    w.pc = first
    w.local_types.push(0x7f) // i32 scratch / dispatch selector
    w.tmp = first + 1
    w.local_types.push(WASM_I64)
    w.frame = 0
    i = 0
    while i < blocks.len() {
        let bb = blocks[i]
        w.label[bb] = i
        var ins = m.bb_first[bb]
        while ins >= 0 {
            let v = m.in_dst[ins]
            if v >= 0 && m.in_op[ins] != MOP_ARG {
                if m.in_op[ins] == MOP_ALLOCA {
                    let a = m.in_sub[ins]
                    if a > 64 || (a & (a - 1)) != 0 { fail("invalid alloca alignment in " + m.fn_names.get(fid)) }
                    if a > 1 { w.frame = align(w.frame, a) }
                    w.offset[v] = w.frame
                    w.frame += m.in_imm[ins]
                }
                if w.inlined[v] == 0 {
                    let ty = m.vreg_ty[v]
                    w.local[v] = first + w.local_types.len()
                    w.local_types.push(val_type(ty))
                    if ty == MT_V256 { w.local_types.push(WASM_VEC) }
                } else if w.inlined[v] == 6 {
                    w.local[v] = first + w.local_types.len()
                    w.local_types.push(WASM_VEC)
                }
            }
            ins = m.in_next[ins]
        }
        i += 1
    }
    w.frame = align(w.frame, 64)
    if w.frame > WASM_STACK { fail("frame exceeds stack in " + m.fn_names.get(fid)) }
    w.local_groups.clear()
    var count = 0
    i = 0
    let tlen = w.local_types.len()
    while i < tlen {
        var j = i + 1
        while j < tlen && w.local_types[j] == w.local_types[i] { j += 1 }
        uleb(mut w.local_groups, j - i)
        w.local_groups.push(w.local_types[i])
        count += 1
        i = j
    }
    uleb(mut out, count)
    out.push_bytes(w.local_groups)
    if w.frame > 0 {
        opcode(mut out, 0x23, 0) // global.get sp
        iconst(mut out, w.frame)
        out.push(0x7d)
        opcode(mut out, 0x24, 0)
        opcode(mut out, 0x23, 0)
        iconst(mut out, w.stack_base)
        out.push(0x53) // i64.lt_s (also catches negative addresses)
        opcode(mut out, 0x04, 0x40)
        out.push(0x00)
        out.push(0x0b)
    }
}

fn restore_stack(mut out: Bytes, w: Wasm) {
    if w.frame == 0 { return }
    opcode(mut out, 0x23, 0)
    iconst(mut out, w.frame)
    out.push(0x7c)
    opcode(mut out, 0x24, 0)
}

fn has_edge_phis(m: MirMod, from: i64, to: i64) -> bool {
    var phi = m.bb_first[to]
    while phi >= 0 && m.in_op[phi] == MOP_PHI {
        let end = m.in_aux_start[phi] + m.in_aux_len[phi]
        var k = m.in_aux_start[phi]
        while k < end && m.aux_a[k] != from { k += 1 }
        if k < end && m.aux_b[k] != m.in_dst[phi] { return true }
        phi = m.in_next[phi]
    }
    false
}

// Every phi reads its old input before any destination is overwritten.
// Popping the operand stack in reverse order also handles cyclic swaps.
fn edge_phis(mut out: Bytes, mut w: Wasm, m: MirMod, from: i64, to: i64) {
    var phi = m.bb_first[to]
    var last = -1
    var count = 0
    while phi >= 0 && m.in_op[phi] == MOP_PHI {
        let end = m.in_aux_start[phi] + m.in_aux_len[phi]
        var k = m.in_aux_start[phi]
        while k < end && m.aux_a[k] != from { k += 1 }
        if k == end { fail("missing phi input"); return }
        if m.aux_b[k] != m.in_dst[phi] {
            read_value(mut out, mut w, m, m.aux_b[k])
            count += 1
        }
        last = phi
        phi = m.in_next[phi]
    }
    if count == 0 { return }
    while last >= 0 {
        let end = m.in_aux_start[last] + m.in_aux_len[last]
        var k = m.in_aux_start[last]
        while k < end && m.aux_a[k] != from { k += 1 }
        if k < end && m.aux_b[k] != m.in_dst[last] {
            save_value(mut out, w, m, m.in_dst[last])
        }
        last = m.in_prev[last]
    }
}

fn edge(mut out: Bytes, mut w: Wasm, m: MirMod, from: i64, to: i64) {
    edge_phis(mut out, mut w, m, from, to)
    index_const(mut out, w.label[to])
    opcode(mut out, 0x21, w.pc)
}

fn int_cc(cc: i64) -> i64 {
    if cc == CC_EQ { return 0x51 }
    if cc == CC_NE { return 0x52 }
    if cc == CC_SLT { return 0x53 }
    if cc == CC_ULT { return 0x54 }
    if cc == CC_SGT { return 0x55 }
    if cc == CC_UGT { return 0x56 }
    if cc == CC_SLE { return 0x57 }
    if cc == CC_ULE { return 0x58 }
    if cc == CC_SGE { return 0x59 }
    0x5a
}

fn emit_vany_true_i32(mut out: Bytes, mut w: Wasm, m: MirMod, mv_ins: i64, eq_zero: bool) {
    let vec = m.in_a[mv_ins]
    vec_get(mut out, mut w, vec, 0)
    if m.vreg_ty[vec] == MT_V256 {
        vec_get(mut out, mut w, vec, 1)
        simd(mut out, 80) // v128.or
    }
    simd(mut out, 83) // v128.any_true
    if eq_zero { out.push(0x45) } // i32.eqz
}

fn emit_icmp_i32(mut out: Bytes, mut w: Wasm, m: MirMod, a: i64, b: i64, cc: i64) {
    if (cc == CC_EQ || cc == CC_NE) {
        if a >= 0 && w.inlined[a] == 3 && is_const_zero(m, b) {
            emit_vany_true_i32(mut out, mut w, m, m.vreg_def[a], cc == CC_EQ)
            return
        }
        if b >= 0 && w.inlined[b] == 3 && is_const_zero(m, a) {
            emit_vany_true_i32(mut out, mut w, m, m.vreg_def[b], cc == CC_EQ)
            return
        }
    }
    if cc == CC_EQ {
        if is_const_zero(m, b) && w.stack_vreg != b {
            get(mut out, mut w, m, a)
            out.push(0x50) // i64.eqz
            return
        }
        if is_const_zero(m, a) && w.stack_vreg != a {
            get(mut out, mut w, m, b)
            out.push(0x50) // i64.eqz
            return
        }
    }
    if w.stack_vreg == b && w.stack_vreg != a {
        get(mut out, mut w, m, b)
        get(mut out, mut w, m, a)
        out.push(int_cc(mir_cc_swap(cc)))
    } else {
        get(mut out, mut w, m, a)
        get(mut out, mut w, m, b)
        out.push(int_cc(cc))
    }
}

fn emit_fcmp_i32(mut out: Bytes, mut w: Wasm, m: MirMod, a: i64, b: i64, cc: i64) {
    let single = m.vreg_ty[a] == MT_F32
    get(mut out, mut w, m, a)
    get(mut out, mut w, m, b)
    out.push(float_cc(cc) - (if single { 6 } else { 0 }))
}

fn emit_cond_i32(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64, invert: bool) {
    let op = m.in_op[ins]
    let a = m.in_a[ins]
    if op == MOP_BR_ICMP {
        let cc = if invert { mir_cc_invert(m.in_sub[ins]) } else { m.in_sub[ins] }
        emit_icmp_i32(mut out, mut w, m, a, m.in_b[ins], cc)
        return
    }
    // MOP_BR or MOP_SELECT condition `a`
    if a >= 0 && w.inlined[a] == 2 {
        let d = m.vreg_def[a]
        if m.in_op[d] == MOP_ICMP {
            let cc = if invert { mir_cc_invert(m.in_sub[d]) } else { m.in_sub[d] }
            emit_icmp_i32(mut out, mut w, m, m.in_a[d], m.in_b[d], cc)
            return
        }
        // MOP_FCMP: preserve NaN semantics by using i32.eqz on inversion.
        emit_fcmp_i32(mut out, mut w, m, m.in_a[d], m.in_b[d], m.in_sub[d])
        if invert { out.push(0x45) }
        return
    }
    get(mut out, mut w, m, a)
    out.push(0x50) // i64.eqz
    if !invert { out.push(0x45) } // i32.eqz
}

fn same_type(a: i64, b: i64) -> bool {
    width(a) == width(b) && val_type(a) == val_type(b)
}

fn call(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64, result: i64) {
    let op = m.in_op[ins]
    let id = m.in_imm[ins]
    let n = m.in_aux_len[ins]
    let direct = op == MOP_CALL || op == MOP_TAILCALL
    let island = if op == MOP_CALL_EXT { island_params(m.ext_syms.get(id)) } else { "" }
    if direct && n != m.fn_nparams[id] {
        fail("wrong argument count for " + m.fn_names.get(id))
        return
    }
    var i = 0
    while i < n {
        let v = m.aux_a[m.in_aux_start[ins] + i]
        if direct && !same_type(m.vreg_ty[v], param_type(m, id, i)) {
            fail("wrong argument type for " + m.fn_names.get(id) + " at index " + str.from_i64(i))
            return
        }
        if str.len(island) > 0 && island_narrow(island, i) { addr(mut out, mut w, m, v) }
        else { read_value(mut out, mut w, m, v) }
        i += 1
    }
    if op == MOP_CALL_IND || op == MOP_TAILCALL_IND {
        addr(mut out, mut w, m, m.in_a[ins])
        let code = if op == MOP_TAILCALL_IND { 0x13 } else { 0x11 }
        opcode(mut out, code, signature(mut w, m, -1, ins, result))
        out.push(0)
    } else if op == MOP_CALL_EXT {
        let sym = m.ext_syms.get(id)
        if intrinsic(sym) {
            let nargs = if sym == "grace_wasm_memory_grow" { 1 } else { 0 }
            if n != nargs || !same_type(result, MT_I64) ||
               (n == 1 && !same_type(m.vreg_ty[m.aux_a[m.in_aux_start[ins]]], MT_I64)) {
                fail("invalid signature for " + sym)
                return
            }
        }
        if sym == "grace_wasm_memory_size" {
            opcode(mut out, 0x3f, 0)
            out.push(0xad)
        } else if sym == "grace_wasm_memory_grow" {
            out.push(0xa7)
            opcode(mut out, 0x40, 0)
            out.push(0xac) // sign-extend -1 on failure
        } else if sym == "grace_wasm_slots" {
            iconst(mut out, w.slots)
        } else {
            let first = w.imports[w.import_id[id]]
            if first != ins && signature(mut w, m, -1, first, m.in_ty[first]) != signature(mut w, m, -1, ins, result) {
                fail("inconsistent import signature for " + sym)
            }
            opcode(mut out, 0x10, w.import_id[id])
            // A host is free to return from an exit it cannot carry out.
            if w.standalone && sym == "grace_js_exit" { out.push(0x00) }
        }
    } else {
        let actual = m.fn_ret_ty[id]
        if !same_type(actual, result) && (result != MT_VOID || op == MOP_TAILCALL) {
            fail("wrong result type for " + m.fn_names.get(id))
            return
        }
        opcode(mut out, if op == MOP_TAILCALL { 0x12 } else { 0x10 }, fn_index(w, id))
        if result == MT_VOID && actual != MT_VOID {
            out.push(0x1a)
            if actual == MT_V256 { out.push(0x1a) }
        }
    }
}

fn find_branch_depth(stk_kind: Vec[i64], stk_target: Vec[i64], cur_pos: i64, target_pos: i64) -> i64 {
    let want_kind = if target_pos <= cur_pos { 1 } else { 0 }
    var idx = stk_kind.len() - 1
    while idx >= 0 {
        if stk_kind[idx] == want_kind && stk_target[idx] == target_pos {
            return stk_kind.len() - 1 - idx
        }
        idx -= 1
    }
    fail("missing structured branch target")
    0
}

fn terminator_structured(
    mut out: Bytes, mut w: Wasm, m: MirMod, fid: i64, ins: i64,
    cur_pos: i64, stk_kind: Vec[i64], stk_target: Vec[i64],
) {
    let op = m.in_op[ins]
    let a = m.in_a[ins]
    let bb = m.in_bb[ins]
    let imm = m.in_imm[ins]
    let next_pos = cur_pos + 1
    if op == MOP_JMP {
        edge_phis(mut out, mut w, m, bb, imm)
        let tp = w.label[imm]
        if tp != next_pos {
            opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, tp))
        }
    } else if op == MOP_BR || op == MOP_BR_ICMP {
        var t = m.in_b[ins]
        var f = m.in_c[ins]
        if op == MOP_BR_ICMP {
            t = mir_unpack_true_bb(imm)
            f = mir_unpack_false_bb(imm)
        }
        if t == f {
            edge_phis(mut out, mut w, m, bb, t)
            let tp = w.label[t]
            if tp != next_pos {
                opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, tp))
            }
            return
        }
        let tp = w.label[t]
        let fp = w.label[f]
        let t_phi = has_edge_phis(m, bb, t)
        let f_phi = has_edge_phis(m, bb, f)
        if tp == next_pos {
            if !t_phi && !f_phi {
                emit_cond_i32(mut out, mut w, m, ins, true)
                opcode(mut out, 0x0d, find_branch_depth(stk_kind, stk_target, cur_pos, fp))
            } else if !t_phi && f_phi {
                emit_cond_i32(mut out, mut w, m, ins, true)
                opcode(mut out, 0x04, 0x40)
                edge_phis(mut out, mut w, m, bb, f)
                opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, fp) + 1)
                out.push(0x0b)
            } else if t_phi && !f_phi {
                emit_cond_i32(mut out, mut w, m, ins, true)
                opcode(mut out, 0x0d, find_branch_depth(stk_kind, stk_target, cur_pos, fp))
                edge_phis(mut out, mut w, m, bb, t)
            } else {
                emit_cond_i32(mut out, mut w, m, ins, false)
                opcode(mut out, 0x04, 0x40)
                edge_phis(mut out, mut w, m, bb, t)
                out.push(0x05)
                edge_phis(mut out, mut w, m, bb, f)
                opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, fp) + 1)
                out.push(0x0b)
            }
        } else if fp == next_pos {
            if !t_phi && !f_phi {
                emit_cond_i32(mut out, mut w, m, ins, false)
                opcode(mut out, 0x0d, find_branch_depth(stk_kind, stk_target, cur_pos, tp))
            } else if t_phi && !f_phi {
                emit_cond_i32(mut out, mut w, m, ins, false)
                opcode(mut out, 0x04, 0x40)
                edge_phis(mut out, mut w, m, bb, t)
                opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, tp) + 1)
                out.push(0x0b)
            } else if !t_phi && f_phi {
                emit_cond_i32(mut out, mut w, m, ins, false)
                opcode(mut out, 0x0d, find_branch_depth(stk_kind, stk_target, cur_pos, tp))
                edge_phis(mut out, mut w, m, bb, f)
            } else {
                emit_cond_i32(mut out, mut w, m, ins, false)
                opcode(mut out, 0x04, 0x40)
                edge_phis(mut out, mut w, m, bb, t)
                opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, tp) + 1)
                out.push(0x05)
                edge_phis(mut out, mut w, m, bb, f)
                out.push(0x0b)
            }
        } else if !t_phi && !f_phi {
            emit_cond_i32(mut out, mut w, m, ins, false)
            opcode(mut out, 0x0d, find_branch_depth(stk_kind, stk_target, cur_pos, tp))
            opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, fp))
        } else if t_phi && !f_phi {
            emit_cond_i32(mut out, mut w, m, ins, true)
            opcode(mut out, 0x0d, find_branch_depth(stk_kind, stk_target, cur_pos, fp))
            edge_phis(mut out, mut w, m, bb, t)
            opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, tp))
        } else if !t_phi && f_phi {
            emit_cond_i32(mut out, mut w, m, ins, false)
            opcode(mut out, 0x0d, find_branch_depth(stk_kind, stk_target, cur_pos, tp))
            edge_phis(mut out, mut w, m, bb, f)
            opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, fp))
        } else {
            emit_cond_i32(mut out, mut w, m, ins, false)
            opcode(mut out, 0x04, 0x40)
            edge_phis(mut out, mut w, m, bb, t)
            opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, tp) + 1)
            out.push(0x05)
            edge_phis(mut out, mut w, m, bb, f)
            opcode(mut out, 0x0c, find_branch_depth(stk_kind, stk_target, cur_pos, fp) + 1)
            out.push(0x0b)
            out.push(0x00)
        }
    } else if op == MOP_RET {
        restore_stack(mut out, w)
        if a >= 0 { read_value(mut out, mut w, m, a) }
        out.push(0x0f)
    } else if op == MOP_TAILCALL || op == MOP_TAILCALL_IND {
        // 'become' must not grow either the Grace stack or the Wasm stack.
        restore_stack(mut out, w)
        call(mut out, mut w, m, ins, m.fn_ret_ty[fid])
    } else {
        out.push(0x00) // trap or unreachable
    }
}

fn terminator_dispatch(mut out: Bytes, mut w: Wasm, m: MirMod, fid: i64, ins: i64, depth: i64) {
    let op = m.in_op[ins]
    let a = m.in_a[ins]
    let bb = m.in_bb[ins]
    let imm = m.in_imm[ins]
    if op == MOP_JMP {
        edge(mut out, mut w, m, bb, imm)
        opcode(mut out, 0x0c, depth)
    } else if op == MOP_BR || op == MOP_BR_ICMP {
        var t = m.in_b[ins]
        var f = m.in_c[ins]
        if op == MOP_BR_ICMP {
            t = mir_unpack_true_bb(imm)
            f = mir_unpack_false_bb(imm)
        }
        emit_cond_i32(mut out, mut w, m, ins, false)
        opcode(mut out, 0x04, 0x40)
        edge(mut out, mut w, m, bb, t)
        out.push(0x05)
        edge(mut out, mut w, m, bb, f)
        out.push(0x0b)
        opcode(mut out, 0x0c, depth)
    } else if op == MOP_RET {
        restore_stack(mut out, w)
        if a >= 0 { read_value(mut out, mut w, m, a) }
        out.push(0x0f)
    } else if op == MOP_TAILCALL || op == MOP_TAILCALL_IND {
        // 'become' must not grow either the Grace stack or the Wasm stack.
        restore_stack(mut out, w)
        call(mut out, mut w, m, ins, m.fn_ret_ty[fid])
    } else {
        out.push(0x00) // trap or unreachable
    }
}

fn emit_block_insts(mut out: Bytes, mut w: Wasm, m: MirMod, bb: i64) -> i64 {
    var ins = m.bb_first[bb]
    while ins >= 0 {
        let op = m.in_op[ins]
        if op >= MOP_JMP && op <= MOP_UNREACHABLE {
            return ins
        }
        if op != MOP_ARG && op != MOP_PHI && op != MOP_NOP {
            let dst = m.in_dst[ins]
            let inl = if dst >= 0 { w.inlined[dst] } else { 0 }
            if inl == 0 || inl == 4 || inl == 6 {
                instruction(mut out, mut w, m, ins)
                if w.stack_vreg >= 0 { fail("unconsumed stack value") }
                if dst >= 0 {
                    if inl == 4 {
                        w.stack_vreg = dst
                    } else if inl == 6 {
                        opcode(mut out, 0x21, w.local[dst])
                    } else if width(m.vreg_ty[dst]) == 1 {
                        let nxt = next_emitted_inst(m, w, ins)
                        if nxt >= 0 && (m.in_dst[nxt] < 0 || w.inlined[m.in_dst[nxt]] == 0) &&
                           can_consume_stack_first(m, w, nxt, dst, false) {
                            opcode(mut out, 0x22, w.local[dst]) // local.tee
                            w.stack_vreg = dst
                        } else {
                            save_value(mut out, w, m, dst)
                        }
                    } else {
                        save_value(mut out, w, m, dst)
                    }
                }
            }
        }
        ins = m.in_next[ins]
    }
    -1
}

// Compute a loop-contiguous topological block order for reducible CFGs into `w.st_order`
// and `w.loop_end`. Returns true if reducible; false falls back to br_table.
fn stackify_order_into(mut w: Wasm, m: MirMod, cfg: MirCfg) -> bool {
    let n = cfg.n_rpo
    reset_vec(mut w.st_cur_hdr, n, -1)
    reset_vec(mut w.st_parent_hdr, n, -1)
    reset_vec(mut w.st_loop_size, n, 0)
    reset_vec(mut w.st_stamp_arr, n, 0)
    w.st_work.clear()
    var stamp = 0
    var h = 0
    while h < n {
        if cfg.is_loop_hdr[h] != 0 {
            w.st_parent_hdr[h] = w.st_cur_hdr[h]
            stamp += 1
            w.st_stamp_arr[h] = stamp
            w.st_cur_hdr[h] = h
            var cnt = 1
            w.st_work.clear()
            let ps = cfg.pred_start[h]
            let pl = cfg.pred_len[h]
            var k = 0
            while k < pl {
                let u = cfg.preds[ps + k]
                if mir_dominates(cfg, h, u) && w.st_stamp_arr[u] != stamp {
                    w.st_stamp_arr[u] = stamp
                    w.st_work.push(u)
                }
                k += 1
            }
            while w.st_work.len() > 0 {
                let cur = w.st_work.pop()
                w.st_cur_hdr[cur] = h
                cnt += 1
                let cps = cfg.pred_start[cur]
                let cpl = cfg.pred_len[cur]
                var pk = 0
                while pk < cpl {
                    let p = cfg.preds[cps + pk]
                    if w.st_stamp_arr[p] != stamp {
                        w.st_stamp_arr[p] = stamp
                        w.st_work.push(p)
                    }
                    pk += 1
                }
            }
            w.st_loop_size[h] = cnt
        }
        h += 1
    }

    reset_vec(mut w.st_owner, n, -1)
    reset_vec(mut w.st_in_deg, n, 0)
    var r = 0
    while r < n {
        w.st_owner[r] = if cfg.is_loop_hdr[r] != 0 { w.st_parent_hdr[r] } else { w.st_cur_hdr[r] }
        r += 1
    }
    var u = 0
    while u < n {
        let ss = cfg.succ_start[u]
        let sl = cfg.succ_len[u]
        var k = 0
        while k < sl {
            let v = cfg.succs[ss + k]
            if !mir_dominates(cfg, v, u) {
                w.st_in_deg[v] = w.st_in_deg[v] + 1
            }
            k += 1
        }
        u += 1
    }
    if w.st_in_deg[0] != 0 { return false }

    // Intrusive LIFO ready lists per enclosing loop bucket (`owner + 1`).
    reset_vec(mut w.st_head, n + 1, -1)
    reset_vec(mut w.st_next_ready, n, -1)
    w.st_head[0] = 0
    w.st_active.clear()
    w.st_active.push(0)
    w.st_order.clear()
    reset_vec(mut w.st_pos, n, -1)
    while w.st_active.len() > 0 {
        let b = w.st_active[w.st_active.len() - 1]
        if w.st_head[b] < 0 {
            let _ = w.st_active.pop()
            continue
        }
        let cur = w.st_head[b]
        w.st_head[b] = w.st_next_ready[cur]
        w.st_pos[cur] = w.st_order.len()
        w.st_order.push(cur)
        let ss = cfg.succ_start[cur]
        let sl = cfg.succ_len[cur]
        let cold_true = sl == 2 && mir_branch_hint(m, m.bb_last[cfg.rpo[cur]]) == MH_UNLIKELY
        var k = 0
        while k < sl {
            let idx = if cold_true { k } else { sl - 1 - k }
            let v = cfg.succs[ss + idx]
            if !mir_dominates(cfg, v, cur) {
                w.st_in_deg[v] = w.st_in_deg[v] - 1
                if w.st_in_deg[v] == 0 {
                    let vb = w.st_owner[v] + 1
                    w.st_next_ready[v] = w.st_head[vb]
                    w.st_head[vb] = v
                }
            }
            k += 1
        }
        if cfg.is_loop_hdr[cur] != 0 {
            w.st_active.push(cur + 1)
        }
    }
    if w.st_order.len() != n { return false }

    // Compute loop_end[p] and verify strict contiguity + reducibility.
    reset_vec(mut w.loop_end, n, -1)
    var q = 0
    while q < n {
        var hdr = w.st_cur_hdr[w.st_order[q]]
        while hdr >= 0 {
            let hp = w.st_pos[hdr]
            if q > w.loop_end[hp] { w.loop_end[hp] = q }
            hdr = w.st_parent_hdr[hdr]
        }
        q += 1
    }
    var p = 0
    while p < n {
        let rnode = w.st_order[p]
        if cfg.is_loop_hdr[rnode] != 0 {
            if w.loop_end[p] - p + 1 != w.st_loop_size[rnode] { return false }
        }
        let ss = cfg.succ_start[rnode]
        let sl = cfg.succ_len[rnode]
        var k = 0
        while k < sl {
            let v = cfg.succs[ss + k]
            let vp = w.st_pos[v]
            if vp <= p {
                if cfg.is_loop_hdr[v] == 0 || p > w.loop_end[vp] { return false }
            }
            k += 1
        }
        p += 1
    }
    true
}

fn emit_function_body_into(
    mut out: Bytes, mut w: Wasm, m: MirMod, fid: i64,
    mut blocks: Vec[i64], mut stk_kind: Vec[i64], mut stk_end: Vec[i64], mut stk_target: Vec[i64],
) {
    out.clear()
    w.stack_vreg = -1

    // Fast path: single straight-line block without self-loop — skip `mir_analyze_cfg` completely!
    let entry = m.fn_entry_bb[fid]
    if entry >= 0 && mir_bb_succ_count(m, entry) == 0 {
        blocks.clear()
        blocks.push(entry)
        analyze_fn(mut w, m, fid, blocks)
        locals(mut out, mut w, m, fid, blocks)
        let term = emit_block_insts(mut out, mut w, m, entry)
        if term >= 0 {
            terminator_structured(mut out, mut w, m, fid, term, 0, w.empty_k, w.empty_t)
            if w.stack_vreg >= 0 { fail("unconsumed stack value") }
        }
        out.push(0x0b)
        return
    }

    let cfg = mir_analyze_cfg(m, fid, CFG_LOOPS)
    let n = cfg.n_rpo

    if stackify_order_into(mut w, m, cfg) {
        blocks.clear()
        var i = 0
        while i < n { blocks.push(cfg.rpo[w.st_order[i]]); i += 1 }
        analyze_fn(mut w, m, fid, blocks)
        locals(mut out, mut w, m, fid, blocks)

        // Build nested loop and block scopes (CFGStackify).
        w.sc_kind.clear()
        w.sc_start.clear()
        w.sc_end.clear()
        w.sc_target.clear()
        i = 0
        while i < n {
            if cfg.is_loop_hdr[w.st_order[i]] != 0 {
                w.sc_kind.push(1)
                w.sc_start.push(i)
                w.sc_end.push(w.loop_end[i])
                w.sc_target.push(i)
            }
            i += 1
        }
        reset_vec(mut w.first_src, n, n)
        i = 0
        while i < n {
            let rnode = w.st_order[i]
            let ss = cfg.succ_start[rnode]
            let sl = cfg.succ_len[rnode]
            var k = 0
            while k < sl {
                let target_bb = cfg.rpo[cfg.succs[ss + k]]
                let tp = w.label[target_bb]
                if tp >= i + 2 && i < w.first_src[tp] {
                    w.first_src[tp] = i
                }
                k += 1
            }
            i += 1
        }
        var k = 2
        while k < n {
            if w.first_src[k] < n {
                var s = w.first_src[k]
                let e = k - 1
                var changed = true
                while changed {
                    changed = false
                    var j = 0
                    let nsc_cur = w.sc_start.len()
                    while j < nsc_cur {
                        let ss = w.sc_start[j]
                        let ee = w.sc_end[j]
                        if ss < s && s <= ee && ee < e {
                            s = ss
                            changed = true
                        }
                        j += 1
                    }
                }
                w.sc_kind.push(0)
                w.sc_start.push(s)
                w.sc_end.push(e)
                w.sc_target.push(k)
            }
            k += 1
        }

        // Bucket scopes by start position and sort opens: larger end first, block before loop.
        let nsc = w.sc_start.len()
        reset_vec(mut w.open_head, n, -1)
        reset_vec(mut w.open_next, nsc, -1)
        i = 0
        while i < nsc {
            let st = w.sc_start[i]
            w.open_next[i] = w.open_head[st]
            w.open_head[st] = i
            i += 1
        }
        stk_kind.clear()
        stk_end.clear()
        stk_target.clear()
        w.row.clear()
        i = 0
        while i < n {
            w.row.clear()
            var cur_sc = w.open_head[i]
            while cur_sc >= 0 {
                w.row.push(cur_sc)
                cur_sc = w.open_next[cur_sc]
            }
            var ri = 1
            while ri < w.row.len() {
                let key = w.row[ri]
                let ke = w.sc_end[key]
                let kk = w.sc_kind[key]
                var rj = ri - 1
                while rj >= 0 {
                    let prev = w.row[rj]
                    let pe = w.sc_end[prev]
                    let pk = w.sc_kind[prev]
                    if pe < ke || (pe == ke && pk > kk) {
                        w.row[rj + 1] = prev
                        rj -= 1
                    } else {
                        break
                    }
                }
                w.row[rj + 1] = key
                ri += 1
            }
            ri = 0
            while ri < w.row.len() {
                let sc = w.row[ri]
                let kd = w.sc_kind[sc]
                stk_kind.push(kd)
                stk_end.push(w.sc_end[sc])
                stk_target.push(w.sc_target[sc])
                opcode(mut out, if kd == 1 { 0x03 } else { 0x02 }, 0x40)
                ri += 1
            }
            let term = emit_block_insts(mut out, mut w, m, blocks[i])
            if term >= 0 {
                terminator_structured(mut out, mut w, m, fid, term, i, stk_kind, stk_target)
                if w.stack_vreg >= 0 { fail("unconsumed stack value") }
            }
            while stk_end.len() > 0 && stk_end[stk_end.len() - 1] == i {
                let _ = stk_kind.pop()
                let _ = stk_end.pop()
                let _ = stk_target.pop()
                out.push(0x0b)
            }
            i += 1
        }
        if stk_end.len() != 0 { fail("unclosed Wasm control scope") }
        out.push(0x00) // no fallthrough past final block
        out.push(0x0b)
        return
    }

    // Fallback: br_table dispatcher for irreducible CFGs.
    let blocks = cfg.rpo
    analyze_fn(mut w, m, fid, blocks)
    locals(mut out, mut w, m, fid, blocks)
    var i = 0
    opcode(mut out, 0x03, 0x40) // loop
    while i < n { opcode(mut out, 0x02, 0x40); i += 1 }
    opcode(mut out, 0x20, w.pc) // initially zero, the entry block
    opcode(mut out, 0x0e, n)
    i = 0
    while i < n { uleb(mut out, i); i += 1 }
    out.push(0)
    i = 0
    while i < n {
        out.push(0x0b)
        let term = emit_block_insts(mut out, mut w, m, blocks[i])
        if term >= 0 {
            terminator_dispatch(mut out, mut w, m, fid, term, n - i - 1)
            if w.stack_vreg >= 0 { fail("unconsumed stack value") }
        }
        i += 1
    }
    out.push(0x0b)
    out.push(0x00) // no fallthrough from the dispatcher
    out.push(0x0b)
}

fn effective_addr(mut out: Bytes, mut w: Wasm, m: MirMod, base: i64, idx: i64, scale: i64, disp: i64) {
    get(mut out, mut w, m, base)
    if idx >= 0 {
        get(mut out, mut w, m, idx)
        if scale == 2 { iconst(mut out, 1); out.push(0x86) }
        else if scale == 4 { iconst(mut out, 2); out.push(0x86) }
        else if scale == 8 { iconst(mut out, 3); out.push(0x86) }
        else if scale != 1 { iconst(mut out, scale); out.push(0x7e) }
        out.push(0x7c)
    }
    if disp != 0 { iconst(mut out, disp); out.push(0x7c) }
}

fn memory_op(mut out: Bytes, mw: i64, store: bool, mem_off: i64) {
    // Conservative alignment hints allow packed and unaligned accesses.
    if mw == MW_V128 || mw == MW_V256 { opcode(mut out, 0xfd, if store { 11 } else { 0 }) }
    else if mw == MW_F64 { out.push(if store { 0x39 } else { 0x2b }) }
    else if mw == MW_F32 { out.push(if store { 0x38 } else { 0x2a }) }
    else if mw == MW_I64 { out.push(if store { 0x37 } else { 0x29 }) }
    else if store { out.push(0x3c + (mw - 1) / 2) }
    else if mw == MW_U8 { out.push(0x31) }
    else if mw == MW_I8 { out.push(0x30) }
    else if mw == MW_U16 { out.push(0x33) }
    else if mw == MW_I16 { out.push(0x32) }
    else if mw == MW_U32 { out.push(0x35) }
    else { out.push(0x34) }
    out.push(0)
    uleb(mut out, mem_off)
}

fn memory(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64) {
    let op = m.in_op[ins]
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    let c = m.in_c[ins]
    let sub = m.in_sub[ins]
    let disp = m.in_imm[ins]
    if op == MOP_PREFETCH { return }
    if op == MOP_LEA { effective_addr(mut out, mut w, m, a, b, c, disp); return }
    if op == MOP_MEMCPY || op == MOP_MEMMOVE || op == MOP_MEMSET {
        addr(mut out, mut w, m, a)
        addr(mut out, mut w, m, b)
        addr(mut out, mut w, m, c)
        opcode(mut out, 0xfc, if op == MOP_MEMSET { 11 } else { 10 })
        out.push(0)
        if op != MOP_MEMSET { out.push(0) }
        return
    }
    let store = op == MOP_STORE || op == MOP_STORE_IDX || op == MOP_VSTORE
    let val = if op == MOP_STORE_IDX { c } else { b }
    let index = if op == MOP_LOAD_IDX || op == MOP_STORE_IDX { b } else { -1 }
    let scale = if op == MOP_STORE_IDX { mir_unpack_store_idx_scale(sub) } else { c }
    var mw = sub & 255
    if op == MOP_VLOAD || op == MOP_VSTORE {
        let ty = if store { m.vreg_ty[val] } else { m.in_ty[ins] }
        mw = if ty == MT_V256 { MW_V256 } else { MW_V128 }
    }
    var part = 0
    loop {
        let off = disp + part * 16
        let use_memarg = off >= 0 && off <= 0x7fffffff
        if index < 0 && use_memarg {
            addr(mut out, mut w, m, a)
        } else {
            effective_addr(mut out, mut w, m, a, index, scale, if use_memarg { 0 } else { off })
            out.push(0xa7)
        }
        if store {
            if mw == MW_V256 { vec_get(mut out, mut w, val, part) }
            else { get(mut out, mut w, m, val) }
        }
        memory_op(mut out, mw, store, if use_memarg { off } else { 0 })
        if mw != MW_V256 || part == 1 { break }
        part += 1
    }
}

// Memory is private to the browser instance. With no calls during an update,
// a load/modify/store is indivisible, even when a host call re-enters Wasm.
fn atomic(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64) {
    let op = m.in_op[ins]
    if op == MOP_FENCE || op == MOP_PAUSE { return }
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    addr(mut out, mut w, m, a)
    if op == MOP_ATOMIC_STORE {
        get(mut out, mut w, m, b)
        memory_op(mut out, MW_I64, true, 0)
        return
    }
    memory_op(mut out, MW_I64, false, 0)
    if op == MOP_ATOMIC_LOAD { return }
    if op == MOP_ATOMIC_CAS {
        get(mut out, mut w, m, b)
        out.push(0x51)
        opcode(mut out, 0x04, WASM_I64)
        addr(mut out, mut w, m, a)
        get(mut out, mut w, m, m.in_c[ins])
        memory_op(mut out, MW_I64, true, 0)
        iconst(mut out, 1)
        out.push(0x05)
        iconst(mut out, 0)
        out.push(0x0b)
        return
    }
    opcode(mut out, 0x22, w.tmp) // local.tee old value for the result
    addr(mut out, mut w, m, a)
    if op != MOP_ATOMIC_XCHG { opcode(mut out, 0x20, w.tmp) }
    get(mut out, mut w, m, b)
    if op == MOP_ATOMIC_XADD { out.push(0x7c) }
    else if op == MOP_ATOMIC_AND { out.push(0x83) }
    else if op == MOP_ATOMIC_OR { out.push(0x84) }
    else if op == MOP_ATOMIC_XOR { out.push(0x85) }
    memory_op(mut out, MW_I64, true, 0)
}

fn int_op(op: i64) -> i64 {
    if op == MOP_ADD { return 0x7c }
    if op == MOP_SUB { return 0x7d }
    if op == MOP_MUL { return 0x7e }
    if op == MOP_SDIV { return 0x7f }
    if op == MOP_UDIV { return 0x80 }
    if op == MOP_SREM { return 0x81 }
    if op == MOP_UREM { return 0x82 }
    if op == MOP_AND { return 0x83 }
    if op == MOP_OR { return 0x84 }
    if op == MOP_XOR { return 0x85 }
    if op == MOP_SHL { return 0x86 }
    if op == MOP_ASHR { return 0x87 }
    if op == MOP_LSHR { return 0x88 }
    if op == MOP_ROTL { return 0x89 }
    0x8a
}

fn half(mut out: Bytes, mut w: Wasm, m: MirMod, v: i64, high: bool) {
    if is_const_i64(m, v) {
        let c = const_i64(m, v)
        iconst(mut out, if high { (c >> 32) & 0xffffffff } else { c & 0xffffffff })
        return
    }
    get(mut out, mut w, m, v)
    if high { iconst(mut out, 32); out.push(0x88) }
    else { out.push(0xa7); out.push(0xad) }
}

// Four unsigned 32x32 products. Save t = ah*bl + high(al*bl), then
// high(a*b) = ah*bh + high(t) + high(low(t) + al*bh).
fn mul_high(mut out: Bytes, mut w: Wasm, m: MirMod, a: i64, b: i64) {
    if is_const_i64(m, b) {
        let c = const_i64(m, b)
        let bl = c & 0xffffffff
        let bh = (c >> 32) & 0xffffffff
        if bl == 0 {
            if bh == 0 { iconst(mut out, 0); return }
            half(mut out, mut w, m, a, true)
            iconst(mut out, bh)
            out.push(0x7e)
            half(mut out, mut w, m, a, false)
            iconst(mut out, bh)
            out.push(0x7e)
            iconst(mut out, 32)
            out.push(0x88)
            out.push(0x7c)
            return
        }
        if bh == 0 {
            half(mut out, mut w, m, a, true)
            iconst(mut out, bl)
            out.push(0x7e)
            half(mut out, mut w, m, a, false)
            iconst(mut out, bl)
            out.push(0x7e)
            iconst(mut out, 32)
            out.push(0x88)
            out.push(0x7c)
            iconst(mut out, 32)
            out.push(0x88)
            return
        }
    }
    half(mut out, mut w, m, a, true)
    half(mut out, mut w, m, b, false)
    out.push(0x7e)
    half(mut out, mut w, m, a, false)
    half(mut out, mut w, m, b, false)
    out.push(0x7e)
    iconst(mut out, 32)
    out.push(0x88)
    out.push(0x7c)
    opcode(mut out, 0x22, w.tmp)
    iconst(mut out, 32)
    out.push(0x88)
    half(mut out, mut w, m, a, true)
    half(mut out, mut w, m, b, true)
    out.push(0x7e)
    out.push(0x7c)
    opcode(mut out, 0x20, w.tmp)
    out.push(0xa7)
    out.push(0xad)
    half(mut out, mut w, m, a, false)
    half(mut out, mut w, m, b, true)
    out.push(0x7e)
    out.push(0x7c)
    iconst(mut out, 32)
    out.push(0x88)
    out.push(0x7c)
}

fn checked_int(mut out: Bytes, mut w: Wasm, m: MirMod, op: i64, a: i64, b: i64) {
    if op == MOP_SMUL_OVF {
        // Avoid both trap cases of i64.div_s when testing (a*b)/b != a.
        get(mut out, mut w, m, b)
        out.push(0x50)
        opcode(mut out, 0x04, WASM_I64)
        iconst(mut out, 0)
        out.push(0x05)
        get(mut out, mut w, m, b)
        iconst(mut out, -1)
        out.push(0x51)
        opcode(mut out, 0x04, WASM_I64)
        get(mut out, mut w, m, a)
        iconst(mut out, 0x8000000000000000)
        out.push(0x51)
        out.push(0xad)
        out.push(0x05)
        get(mut out, mut w, m, a)
        get(mut out, mut w, m, b)
        out.push(0x7e)
        get(mut out, mut w, m, b)
        out.push(0x7f)
        get(mut out, mut w, m, a)
        out.push(0x52)
        out.push(0xad)
        out.push(0x0b)
        out.push(0x0b)
        return
    }
    let add = op == MOP_SADD_OVF || op == MOP_SADD_SAT
    get(mut out, mut w, m, a)
    get(mut out, mut w, m, b)
    out.push(if add { 0x7c } else { 0x7d })
    opcode(mut out, 0x22, w.tmp)
    get(mut out, mut w, m, a)
    out.push(0x85)
    if add { opcode(mut out, 0x20, w.tmp) } else { get(mut out, mut w, m, a) }
    get(mut out, mut w, m, b)
    out.push(0x85)
    out.push(0x83)
    iconst(mut out, 0)
    out.push(0x53)
    if op == MOP_SADD_OVF || op == MOP_SSUB_OVF { out.push(0xad); return }
    opcode(mut out, 0x04, WASM_I64)
    get(mut out, mut w, m, a)
    iconst(mut out, 63)
    out.push(0x87)
    iconst(mut out, 0x7fffffffffffffff)
    out.push(0x85)
    out.push(0x05)
    opcode(mut out, 0x20, w.tmp)
    out.push(0x0b)
}

fn integer(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64) {
    let op = m.in_op[ins]
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    if op == MOP_NEG { iconst(mut out, 0); get(mut out, mut w, m, a); out.push(0x7d) }
    else if op == MOP_NOT { get(mut out, mut w, m, a); iconst(mut out, -1); out.push(0x85) }
    else if op >= MOP_CLZ && op <= MOP_POPCNT {
        get(mut out, mut w, m, a)
        out.push(0x79 + op - MOP_CLZ)
    } else if op == MOP_BSWAP {
        let n = if m.in_sub[ins] == 0 { 8 } else { m.in_sub[ins] }
        if n == 4 {
            // Fast 32-bit byte swap using i32.rotr/rotl in scratch w.pc.
            get(mut out, mut w, m, a)
            out.push(0xa7)
            opcode(mut out, 0x22, w.pc)
            index_const(mut out, 8)
            out.push(0x78) // i32.rotr
            index_const(mut out, -16711936) // 0xff00ff00 as signed i32
            out.push(0x71) // i32.and
            opcode(mut out, 0x20, w.pc)
            index_const(mut out, 8)
            out.push(0x77) // i32.rotl
            index_const(mut out, 0x00ff00ff)
            out.push(0x71) // i32.and
            out.push(0x72) // i32.or
            out.push(0xad) // i64.extend_i32_u
        } else if n == 8 {
            // Parallel SWAR 64-bit byte swap in scratch w.tmp.
            get(mut out, mut w, m, a)
            opcode(mut out, 0x22, w.tmp)
            iconst(mut out, 0x00ff00ff00ff00ff)
            out.push(0x83)
            iconst(mut out, 8)
            out.push(0x86)
            opcode(mut out, 0x20, w.tmp)
            iconst(mut out, 8)
            out.push(0x88)
            iconst(mut out, 0x00ff00ff00ff00ff)
            out.push(0x83)
            out.push(0x84)
            opcode(mut out, 0x22, w.tmp)
            iconst(mut out, 0x0000ffff0000ffff)
            out.push(0x83)
            iconst(mut out, 16)
            out.push(0x86)
            opcode(mut out, 0x20, w.tmp)
            iconst(mut out, 16)
            out.push(0x88)
            iconst(mut out, 0x0000ffff0000ffff)
            out.push(0x83)
            out.push(0x84)
            iconst(mut out, 32)
            out.push(0x8a) // i64.rotr
        } else {
            var i = 0
            while i < n {
                get(mut out, mut w, m, a)
                if i > 0 { iconst(mut out, 8 * i); out.push(0x88) }
                iconst(mut out, 255)
                out.push(0x83)
                if i + 1 < n { iconst(mut out, 8 * (n - 1 - i)); out.push(0x86) }
                if i > 0 { out.push(0x84) }
                i += 1
            }
        }
    } else if op == MOP_MULHI_U {
        mul_high(mut out, mut w, m, a, b)
        if m.in_sub[ins] != 0 {
            // Signed mulhi_s(a, b) = mulhi_u(a, b) - ((a >> 63) & b) - ((b >> 63) & a)
            get(mut out, mut w, m, a)
            iconst(mut out, 63)
            out.push(0x87)
            get(mut out, mut w, m, b)
            out.push(0x83)
            out.push(0x7d)
            if is_const_i64(m, b) {
                if const_i64(m, b) < 0 {
                    get(mut out, mut w, m, a)
                    out.push(0x7d)
                }
            } else {
                get(mut out, mut w, m, b)
                iconst(mut out, 63)
                out.push(0x87)
                get(mut out, mut w, m, a)
                out.push(0x83)
                out.push(0x7d)
            }
        }
    }
    else if op >= MOP_SADD_SAT { checked_int(mut out, mut w, m, op, a, b) }
    else if op == MOP_AND && is_const_i64(m, b) && const_i64(m, b) == 0xffffffff {
        get(mut out, mut w, m, a)
        out.push(0xa7) // i32.wrap_i64
        out.push(0xad) // i64.extend_i32_u
    } else if op == MOP_AND && is_const_i64(m, a) && const_i64(m, a) == 0xffffffff {
        get(mut out, mut w, m, b)
        out.push(0xa7)
        out.push(0xad)
    } else {
        if is_comm_int_binop(op) && w.stack_vreg == b && w.stack_vreg != a {
            get(mut out, mut w, m, b)
            get(mut out, mut w, m, a)
        } else {
            get(mut out, mut w, m, a)
            get(mut out, mut w, m, b)
        }
        out.push(int_op(op))
    }
}

fn float_op(op: i64) -> i64 {
    if op == MOP_FABS { return 0x99 }
    if op == MOP_FNEG { return 0x9a }
    if op == MOP_FCEIL { return 0x9b }
    if op == MOP_FFLOOR { return 0x9c }
    if op == MOP_FTRUNC { return 0x9d }
    if op == MOP_FROUND { return 0x9e }
    if op == MOP_FSQRT { return 0x9f }
    if op == MOP_FMIN { return 0xa4 }
    if op == MOP_FMAX { return 0xa5 }
    0xa0 + op - MOP_FADD
}

fn float_cc(cc: i64) -> i64 {
    if cc == CC_EQ { return 0x61 }
    if cc == CC_NE { return 0x62 }
    if cc == CC_SLT || cc == CC_ULT { return 0x63 }
    if cc == CC_SGT || cc == CC_UGT { return 0x64 }
    if cc == CC_SLE || cc == CC_ULE { return 0x65 }
    0x66
}

// Wasm SIMD 1.0 has no binary16 operations. Use the now-dead dispatch
// selector as an i32 scratch local until the next control-flow edge.
fn f16_to_f32(mut out: Bytes, w: Wasm) {
    out.push(0xa7)
    opcode(mut out, 0x22, w.pc)
    index_const(mut out, 0x8000)
    out.push(0x71)
    index_const(mut out, 16)
    out.push(0x74) // sign bit
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 0x7fff)
    out.push(0x71)
    opcode(mut out, 0x22, w.pc)
    index_const(mut out, 0x400)
    out.push(0x49)
    opcode(mut out, 0x04, 0x7f)
    // Subnormal: mantissa * 2^-24, exactly representable in binary32.
    opcode(mut out, 0x20, w.pc)
    out.push(0xb3)
    out.push(0x43)
    out.push_u32_le(0x33800000)
    out.push(0x94)
    out.push(0xbc)
    out.push(0x05)
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 13)
    out.push(0x74)
    index_const(mut out, 0x70000000) // exponent 31 -> 255
    index_const(mut out, 0x38000000) // ordinary exponent bias adjustment
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 0x7c00)
    out.push(0x4f)
    out.push(0x1b)
    out.push(0x6a)
    out.push(0x0b)
    out.push(0x72)
    out.push(0xbe)
}

fn f32_to_f16(mut out: Bytes, w: Wasm) {
    out.push(0xbc)
    opcode(mut out, 0x22, w.pc)
    index_const(mut out, 16)
    out.push(0x76)
    index_const(mut out, 0x8000)
    out.push(0x71)
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 0x7fffffff)
    out.push(0x71)
    opcode(mut out, 0x22, w.pc)
    index_const(mut out, 0x38800000)
    out.push(0x49)
    opcode(mut out, 0x04, 0x7f)
    // At 0.5 the binary32 ulp is 2^-24. Addition rounds subnormals to
    // exactly the desired significand with ties to even.
    opcode(mut out, 0x20, w.pc)
    out.push(0xbe)
    out.push(0x43)
    out.push_u32_le(0x3f000000)
    out.push(0x92)
    out.push(0xbc)
    index_const(mut out, 0x3f000000)
    out.push(0x6b)
    out.push(0x05)
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 0x47800000)
    out.push(0x4f)
    opcode(mut out, 0x04, 0x7f)
    // Overflow and infinity map to infinity. Preserve the NaN payload.
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 13)
    out.push(0x76)
    index_const(mut out, 0x3ff)
    out.push(0x71)
    index_const(mut out, 0x7e00)
    out.push(0x72)
    index_const(mut out, 0x7c00)
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 0x7f800000)
    out.push(0x4b)
    out.push(0x1b)
    out.push(0x05)
    // Round normal numbers by adding 0xfff and the retained low bit.
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 0x38000000 - 0xfff)
    out.push(0x6b)
    opcode(mut out, 0x20, w.pc)
    index_const(mut out, 13)
    out.push(0x76)
    index_const(mut out, 1)
    out.push(0x71)
    out.push(0x6a)
    index_const(mut out, 13)
    out.push(0x76)
    out.push(0x0b)
    out.push(0x0b)
    out.push(0x72)
}

fn floating(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64) {
    let op = m.in_op[ins]
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    let single = m.vreg_ty[a] == MT_F32
    let delta = if single { 14 } else { 0 }
    get(mut out, mut w, m, a)
    if op == MOP_FCMP {
        get(mut out, mut w, m, b)
        out.push(float_cc(m.in_sub[ins]) - (if single { 6 } else { 0 }))
        out.push(0xad)
    } else if op == MOP_I64_TO_F64 { out.push(0xb9) }
    else if op == MOP_F64_TO_I64 { opcode(mut out, 0xfc, 6) } // trunc_sat_f64_s
    else if op == MOP_F64_TO_F32 { out.push(0xb6) }
    else if op == MOP_F32_TO_F64 { out.push(0xbb) }
    else if op == MOP_F64_TO_BITS { out.push(0xbd) }
    else if op == MOP_BITS_TO_F64 { out.push(0xbf) }
    else if op == MOP_F32_TO_BITS { out.push(0xbc); out.push(0xad) }
    else if op == MOP_BITS_TO_F32 { out.push(0xa7); out.push(0xbe) }
    else if op == MOP_F16_TO_F32 { f16_to_f32(mut out, w) }
    else if op == MOP_F32_TO_F16 { f32_to_f16(mut out, w); out.push(0xad) }
    else if op == MOP_FFMA {
        get(mut out, mut w, m, b)
        out.push(0xa2 - delta)
        get(mut out, mut w, m, m.in_c[ins])
        out.push(0xa0 - delta)
    } else {
        if op <= MOP_FDIV || op == MOP_FMIN || op == MOP_FMAX { get(mut out, mut w, m, b) }
        out.push(float_op(op) - delta)
    }
}

fn unsupported(m: MirMod, ins: i64) {
    let why = if m.in_op[ins] == MOP_FIBER_SWAP { " (`ctl` effects and tasks need fibers, which WebAssembly does not have)" } else { "" }
    fail("unsupported " + mir_op_name(m.in_op[ins]) + " in " + m.fn_names.get(m.bb_fn[m.in_bb[ins]]) + why)
}

fn instruction(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64) {
    let op = m.in_op[ins]
    let imm = m.in_imm[ins]
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    let c = m.in_c[ins]
    if op == MOP_CONST_I64 { iconst(mut out, imm) }
    else if op == MOP_CONST_F64 {
        out.push(0x44)
        out.push_u64_le(imm)
        if m.in_ty[ins] == MT_F32 { out.push(0xb6) }
    } else if op == MOP_CONST_STR { iconst(mut out, w.ro[imm]) }
    else if op == MOP_CONST_GLOBAL { iconst(mut out, w.globals[imm]) }
    else if op == MOP_CONST_FN { iconst(mut out, w.slot[imm]) }
    else if op == MOP_COPY || op == MOP_BLACK_BOX { read_value(mut out, mut w, m, a) }
    else if op == MOP_ALLOCA {
        opcode(mut out, 0x23, 0)
        let offset = w.offset[m.in_dst[ins]]
        if offset != 0 { iconst(mut out, offset); out.push(0x7c) }
    } else if op >= MOP_ADD && op <= MOP_SMUL_OVF { integer(mut out, mut w, m, ins) }
    else if op == MOP_ICMP {
        emit_icmp_i32(mut out, mut w, m, a, b, m.in_sub[ins])
        out.push(0xad)
    } else if op == MOP_SELECT {
        let wd = width(m.in_ty[ins])
        if wd == 1 {
            get(mut out, mut w, m, b)
            get(mut out, mut w, m, c)
            emit_cond_i32(mut out, mut w, m, ins, false)
            out.push(0x1b)
        } else {
            var i = 0
            while i < wd {
                vec_get(mut out, mut w, b, i)
                vec_get(mut out, mut w, c, i)
                get(mut out, mut w, m, a)
                out.push(0x50)
                out.push(0x45)
                out.push(0x1b)
                i += 1
            }
        }
    } else if op >= MOP_FADD && op <= MOP_F32_TO_F16 { floating(mut out, mut w, m, ins) }
    else if (op >= MOP_LOAD && op <= MOP_PREFETCH) || op == MOP_VLOAD || op == MOP_VSTORE {
        memory(mut out, mut w, m, ins)
    } else if op >= MOP_CALL && op <= MOP_CALL_EXT {
        call(mut out, mut w, m, ins, m.in_ty[ins])
        if m.in_dst[ins] < 0 && m.in_ty[ins] != MT_VOID {
            out.push(0x1a)
            if m.in_ty[ins] == MT_V256 { out.push(0x1a) }
        }
    } else if op >= MOP_ATOMIC_LOAD && op <= MOP_PAUSE { atomic(mut out, mut w, m, ins) }
    else if op == MOP_THREAD_PTR { opcode(mut out, 0x23, 1) }
    else if op == MOP_SET_THREAD_PTR { get(mut out, mut w, m, a); opcode(mut out, 0x24, 1) }
    else if op >= MOP_VSPLAT && op <= MOP_VSHL { vector(mut out, mut w, m, ins) }
    else { unsupported(m, ins) }
}

// Runs the initialization of the runtime. Calls `entry` afterwards, unless it
// is negative: a standalone module has the engine run this on instantiation.
fn emit_start(mut code: Bytes, w: Wasm, m: MirMod, entry: i64, init: i64) {
    var body = Bytes.new()
    body.push(0)
    if init >= 0 {
        if m.fn_nparams[init] != 4 { fail("runtime init requires argc, argv, envp and TLS"); return }
        var p = 0
        while p < 4 {
            if !same_type(param_type(m, init, p), MT_I64) { fail("invalid runtime init parameter"); return }
            p += 1
        }
        iconst(mut body, 0)
        iconst(mut body, 0)
        iconst(mut body, 0)
        iconst(mut body, WASM_TLS)
        opcode(mut body, 0x10, fn_index(w, init))
        if m.fn_ret_ty[init] != MT_VOID { body.push(0x1a) }
        if m.fn_ret_ty[init] == MT_V256 { body.push(0x1a) }
    }
    if entry >= 0 {
        if m.fn_nparams[entry] != 0 { fail("entry function must take no arguments"); return }
        opcode(mut body, 0x10, fn_index(w, entry))
    }
    body.push(0x0b)
    blob(mut code, body)
}

fn emit_exports(mut out: Bytes, w: Wasm, m: MirMod) {
    var exports = Bytes.new()
    var names = StrMap.with_capacity(16)
    var count = if w.standalone { 1 } else { 2 }
    var i = 0
    while i < w.functions.len() {
        let fid = w.functions[i]
        if (m.fn_flags[fid] & MF_EXPORT) != 0 { count += 1 }
        i += 1
    }
    uleb(mut exports, count)
    name(mut exports, "memory")
    opcode(mut exports, 2, 0)
    if !w.standalone {
        name(mut exports, "start")
        opcode(mut exports, 0, w.imports.len() + w.functions.len())
        names.insert("start", 1)
    }
    names.insert("memory", 1)
    i = 0
    while i < w.functions.len() {
        let fid = w.functions[i]
        if (m.fn_flags[fid] & MF_EXPORT) != 0 {
            let s = raw_name(m.fn_names.get(fid))
            if names.contains(s) { fail("duplicate export " + s); return }
            names.insert(s, 1)
            name(mut exports, s)
            opcode(mut exports, 0, fn_index(w, fid))
        }
        i += 1
    }
    section(mut out, 7, exports)
}

fn emit_memory(mut out: Bytes, w: Wasm) {
    if w.has_table {
        var table = Bytes.new()
        table.push(1)
        table.push(0x70)
        opcode(mut table, 0, w.functions.len() + 1)
        section(mut out, 4, table)
    }
    let stack_top = if w.has_stack { w.stack_base + WASM_STACK } else { w.stack_base }
    var mem = Bytes.new()
    mem.push(1)
    opcode(mut mem, 0, stack_top / 65536)
    section(mut out, 5, mem)
    if !w.has_stack && !w.has_tls { return }
    var globals = Bytes.new()
    globals.push(2)
    opcode(mut globals, WASM_I64, 1)
    iconst(mut globals, stack_top)
    globals.push(0x0b)
    opcode(mut globals, WASM_I64, 1)
    iconst(mut globals, WASM_TLS)
    globals.push(0x0b)
    section(mut out, 6, globals)
}

fn segment(mut out: Bytes, base: i64) {
    out.push(1)
    out.push(0)
    index_const(mut out, base)
    out.push(0x0b)
}

// A standalone module has no one to tell why it trapped unless it prints, and
// then the message would be the only reason for an import. Decides which of the
// two holds from the calls that `m` can reach, before optimization:
// - printing programs keep the message and end it in a WebAssembly trap
// - any other program traps at the failed check and drops the message
pub fn wasm_lower_traps(mut m: MirMod) {
    let nf = m.fn_names.len()
    // By function: whether it only reports a failure and ends the program
    var traps = Vec[i64].zeroed(nf)
    for name in ["grace_trap", "grace_trap_at", "grace_assert_fail"] {
        let f = mir_find_fn(m, name)
        if f >= 0 { traps[f] = 1 }
    }
    var seen = Vec[i64].zeroed(nf)
    var work = Vec[i64].new()
    var f = 0
    while f < nf {
        if m.fn_entry_bb[f] >= 0 && (m.fn_flags[f] & MF_EXPORT) != 0 { seen[f] = 1; work.push(f) }
        f += 1
    }
    var prints = false
    while work.len() > 0 {
        var bb = m.fn_bb_first[work.pop()]
        while bb >= 0 {
            var ins = m.bb_first[bb]
            while ins >= 0 {
                let op = m.in_op[ins]
                let id = m.in_imm[ins]
                if op == MOP_CALL_EXT && m.ext_syms.get(id) == "grace_js_write" { prints = true }
                else if (op == MOP_CALL || op == MOP_TAILCALL || op == MOP_CONST_FN) && traps[id] == 0 &&
                        seen[id] == 0 && m.fn_entry_bb[id] >= 0 {
                    seen[id] = 1
                    work.push(id)
                }
                ins = m.in_next[ins]
            }
            bb = m.bb_fn_next[bb]
        }
    }
    var uses = Vec[i64].zeroed(m.vreg_ty.len())
    f = 0
    while f < nf {
        if m.fn_entry_bb[f] >= 0 {
            if traps[f] == 0 { if !prints { drop_messages(mut m, f, traps, mut uses) } }
            else if prints { end_in_trap(mut m, f) }
            else { trap_only(mut m, f) }
        }
        f += 1
    }
}

// Ends `fid` in `unreachable` where it asked the host to exit.
fn end_in_trap(mut m: MirMod, fid: i64) {
    var bb = m.fn_bb_first[fid]
    while bb >= 0 {
        var ins = m.bb_first[bb]
        while ins >= 0 {
            let next = m.in_next[ins]
            let op = m.in_op[ins]
            if op == MOP_CALL && raw_name(m.fn_names.get(m.in_imm[ins])) == "os_exit" { mir_remove_inst(mut m, ins) }
            else if op == MOP_RET {
                mir_remove_inst(mut m, ins)
                let _ = mir_emit(mut m, bb, MOP_UNREACHABLE, MT_VOID, 0, -1, -1, -1, -1, 0)
            }
            ins = next
        }
        bb = m.bb_fn_next[bb]
    }
}

fn trap_only(mut m: MirMod, fid: i64) {
    let entry = m.fn_entry_bb[fid]
    var bb = m.fn_bb_first[fid]
    while bb >= 0 {
        if bb != entry { mir_mark_bb_dead(mut m, bb) }
        bb = m.bb_fn_next[bb]
    }
    var ins = m.bb_last[entry]
    while ins >= 0 && m.in_op[ins] != MOP_ARG {
        let prev = m.in_prev[ins]
        mir_remove_inst(mut m, ins)
        ins = prev
    }
    let _ = mir_emit(mut m, entry, MOP_UNREACHABLE, MT_VOID, 0, -1, -1, -1, -1, 0)
}

// Removes calls of the trap functions in front of `unreachable`, and then the
// string constants and copies that only they used. `uses` is zero for every register of
// `fid` on entry.
fn drop_messages(mut m: MirMod, fid: i64, traps: Vec[i64], mut uses: Vec[i64]) {
    var changed = false
    var bb = m.fn_bb_first[fid]
    while bb >= 0 {
        var ins = m.bb_first[bb]
        while ins >= 0 {
            let next = m.in_next[ins]
            if m.in_op[ins] == MOP_CALL && traps[m.in_imm[ins]] != 0 &&
               next >= 0 && m.in_op[next] == MOP_UNREACHABLE {
                mir_remove_inst(mut m, ins)
                changed = true
            }
            ins = next
        }
        bb = m.bb_fn_next[bb]
    }
    if !changed { return }
    bb = m.fn_bb_first[fid]
    while bb >= 0 {
        var ins = m.bb_first[bb]
        while ins >= 0 {
            let mask = mir_op_vreg_mask(m.in_op[ins])
            if (mask & 1) != 0 && m.in_a[ins] >= 0 { uses[m.in_a[ins]] += 1 }
            if (mask & 2) != 0 && m.in_b[ins] >= 0 { uses[m.in_b[ins]] += 1 }
            if (mask & 4) != 0 && m.in_c[ins] >= 0 { uses[m.in_c[ins]] += 1 }
            if (mask & 8) != 0 {
                let phi = m.in_op[ins] == MOP_PHI
                var i = m.in_aux_start[ins]
                let end = i + m.in_aux_len[ins]
                while i < end {
                    let v = if phi { m.aux_b[i] } else { m.aux_a[i] }
                    if v >= 0 { uses[v] += 1 }
                    i += 1
                }
            }
            ins = m.in_next[ins]
        }
        bb = m.bb_fn_next[bb]
    }
    bb = m.fn_bb_first[fid]
    while bb >= 0 {
        // Backwards, so that a copy goes before the constant it copies
        var ins = m.bb_last[bb]
        while ins >= 0 {
            let prev = m.in_prev[ins]
            let op = m.in_op[ins]
            if (op == MOP_CONST_STR || op == MOP_COPY) && uses[m.in_dst[ins]] == 0 {
                if op == MOP_COPY { uses[m.in_a[ins]] -= 1 }
                mir_remove_inst(mut m, ins)
            }
            ins = prev
        }
        bb = m.bb_fn_next[bb]
    }
}

pub fn wasm_codegen_mir(m: MirMod, entry_fn: i64, init_fn: i64) -> Bytes {
    encode(new_wasm(m, false), m, entry_fn, init_fn)
}

// Emits a module whose exports are the functions marked `MF_EXPORT`. The
// engine runs `init_fn` on instantiation if the module uses the runtime.
pub fn wasm_codegen_standalone(m: MirMod, init_fn: i64) -> Bytes {
    encode(new_wasm(m, true), m, -1, init_fn)
}

fn encode(take w: Wasm, m: MirMod, entry_fn: i64, init_fn: i64) -> Bytes {
    g_wasm_mir_error = ""
    trace(mut w, m, entry_fn, init_fn)
    if str.len(g_wasm_mir_error) != 0 { return Bytes.new() }
    layout(mut w, m)
    var imports = Bytes.new()
    uleb(mut imports, w.imports.len())
    var i = 0
    while i < w.imports.len() {
        let ins = w.imports[i]
        let sym = m.ext_syms.get(m.in_imm[ins])
        if str.starts_with(sym, ISLAND_PREFIX) {
            name(mut imports, "env")
            name(mut imports, str.slice(sym, str.len(ISLAND_PREFIX), str.len(sym)))
        } else {
            name(mut imports, "grace")
            name(mut imports, sym)
        }
        opcode(mut imports, 0, signature(mut w, m, -1, ins, m.in_ty[ins]))
        i += 1
    }
    let n = w.functions.len()
    var functions = Bytes.with_capacity(n * 2 + 16)
    var elements = Bytes.with_capacity(n * 3 + 16)
    var code = Bytes.with_capacity(m.in_op.len() * 6 + 1024)
    var body = Bytes.with_capacity(1024)
    var blocks = Vec[i64].with_capacity(64)
    var stk_kind = Vec[i64].with_capacity(32)
    var stk_end = Vec[i64].with_capacity(32)
    var stk_target = Vec[i64].with_capacity(32)
    let starts = !w.standalone || (w.has_tls && init_fn >= 0)
    let nfuncs = if starts { n + 1 } else { n }
    uleb(mut functions, nfuncs)
    uleb(mut code, nfuncs)
    segment(mut elements, 1)
    uleb(mut elements, n)
    i = 0
    while i < n {
        let fid = w.functions[i]
        uleb(mut functions, signature(mut w, m, fid, -1, m.fn_ret_ty[fid]))
        uleb(mut elements, fn_index(w, fid))
        emit_function_body_into(mut body, mut w, m, fid, mut blocks, mut stk_kind, mut stk_end, mut stk_target)
        if str.len(g_wasm_mir_error) != 0 { return Bytes.new() }
        blob(mut code, body)
        i += 1
    }
    if starts {
        uleb(mut functions, signature(mut w, m, -1, -1, if entry_fn >= 0 { m.fn_ret_ty[entry_fn] } else { MT_VOID }))
        emit_start(mut code, w, m, entry_fn, init_fn)
    }

    var out = Bytes.with_capacity(code.len() + w.data.len() + 256)
    out.push_u32_le(0x6d736100)
    out.push_u32_le(1)
    var types = Bytes.new()
    uleb(mut types, w.types.len())
    types.push_bytes(w.type_data)
    section(mut out, 1, types)
    if w.imports.len() > 0 { section(mut out, 2, imports) }
    section(mut out, 3, functions)
    emit_memory(mut out, w)
    emit_exports(mut out, w, m)
    if w.standalone && starts {
        var start = Bytes.new()
        uleb(mut start, w.imports.len() + n)
        section(mut out, 8, start)
    }
    if w.has_table { section(mut out, 9, elements) }
    section(mut out, 10, code)
    if w.data.len() > 0 {
        var data = Bytes.new()
        segment(mut data, WASM_DATA)
        blob(mut data, w.data)
        section(mut out, 11, data)
    }
    if str.len(g_wasm_mir_error) != 0 { return Bytes.new() }
    out
}

// MIR lane kinds occur in narrow/wide pairs. The low bit selects two
// v128 halves. The remaining bits select u8, i32, i64, f32 or f64.
fn simd(mut out: Bytes, op: i64) { opcode(mut out, 0xfd, op) }

fn vec_get(mut out: Bytes, mut w: Wasm, v: i64, part: i64) {
    if w.inlined[v] == 6 {
        opcode(mut out, 0x20, w.local[v])
        return
    }
    if part == 0 && w.stack_vreg == v {
        w.stack_vreg = -1
        return
    }
    opcode(mut out, 0x20, w.local[v] + part)
}

fn lanes(kind: i64) -> i64 {
    if kind == 0 { return 16 }
    if kind == 1 || kind == 3 { return 4 }
    2
}

fn lane_get(mut out: Bytes, mut w: Wasm, v: i64, kind: i64, i: i64) {
    let n = lanes(kind)
    vec_get(mut out, mut w, v, i / n)
    simd(mut out, if kind == 0 { 22 } else { 25 + 2 * kind })
    out.push(i % n)
    if kind == 0 { out.push(0xad) }
    else if kind == 1 { out.push(0xac) }
}

fn lane_set(mut out: Bytes, kind: i64, i: i64) {
    if kind < 2 { out.push(0xa7) }
    simd(mut out, if kind == 0 { 23 } else { 26 + 2 * kind })
    out.push(i)
}

fn reduce(mut out: Bytes, mut w: Wasm, a: i64, sub: i64, mode: i64) {
    let kind = sub >> 1
    let n = mir_vsub_lane_count(sub)
    lane_get(mut out, mut w, a, kind, 0)
    var i = 1
    while i < n {
        if kind < 3 && mode != 0 {
            opcode(mut out, 0x22, w.tmp)
            lane_get(mut out, mut w, a, kind, i)
            opcode(mut out, 0x20, w.tmp)
            lane_get(mut out, mut w, a, kind, i)
            out.push(if mode == 1 { 0x53 } else { 0x55 })
            out.push(0x1b)
        } else {
            lane_get(mut out, mut w, a, kind, i)
            if kind < 3 { out.push(0x7c) }
            else {
                let op = if mode == 0 { 0xa0 } else { 0xa3 + mode }
                out.push(if kind == 3 { op - 14 } else { op })
            }
        }
        i += 1
    }
    if kind == 3 { out.push(0xbb) }
}

fn vec_compare(kind: i64, cc: i64) -> i64 {
    if kind == 3 { return 65 + float_cc(cc) - 0x61 }
    if kind == 4 { return 71 + float_cc(cc) - 0x61 }
    if kind == 2 { return 214 + float_cc(cc) - 0x61 }
    35 + kind * 20 + int_cc(cc) - 0x51
}

fn vec_binary(op: i64, kind: i64, imm: i64) -> i64 {
    if op == MOP_VCMP { return vec_compare(kind, imm) }
    if op == MOP_VAND { return 78 }
    if op == MOP_VOR { return 80 }
    if op == MOP_VXOR { return 81 }
    if kind >= 3 {
        let base = if kind == 3 { 224 } else { 236 }
        if op == MOP_VABS { return base }
        if op == MOP_VSQRT { return base + 3 }
        if op == MOP_VMIN { return base + 8 }
        if op == MOP_VMAX { return base + 9 }
        if op >= MOP_VADD && op <= MOP_VDIV { return base + 4 + op - MOP_VADD }
    } else {
        let base = if kind == 0 { 96 } else { 128 + 32 * kind }
        if op == MOP_VABS { return base }
        if op == MOP_VADD { return base + 14 + 2 * imm }
        if op == MOP_VSUB { return base + 17 + 2 * imm }
        if op == MOP_VMUL { return base + 21 }
        if op == MOP_VMIN { return if kind == 0 { 119 } else { 182 } }
        if op == MOP_VMAX { return if kind == 0 { 121 } else { 184 } }
    }
    -1
}

// Wasm has scalar-count shifts and no integer SIMD division. Evaluate
// these operations lane-wise while retaining the packed vector ABI.
fn vec_scalar(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64, part: i64) {
    let kind = m.in_sub[ins] >> 1
    let n = lanes(kind)
    let op = m.in_op[ins]
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    vec_get(mut out, mut w, a, part)
    var i = 0
    while i < n {
        let idx = part * n + i
        lane_get(mut out, mut w, a, kind, idx)
        lane_get(mut out, mut w, b, kind, idx)
        if op == MOP_VSHL || op == MOP_VSHR {
            iconst(mut out, 128 / n - 1)
            out.push(0x83)
            if op == MOP_VSHL { out.push(0x86) }
            else { out.push(if m.in_imm[ins] == 1 { 0x87 } else { 0x88 }) }
        } else if op == MOP_VMUL { out.push(0x7e) }
        else if op == MOP_VDIV { out.push(if kind == 0 { 0x80 } else { 0x7f }) }
        else if op == MOP_VMIN || op == MOP_VMAX {
            lane_get(mut out, mut w, a, kind, idx)
            lane_get(mut out, mut w, b, kind, idx)
            out.push(if op == MOP_VMIN { 0x53 } else { 0x55 })
            out.push(0x1b)
        } else {
            // Signed saturating i32/i64 arithmetic.
            out.push(if op == MOP_VADD { 0x7c } else { 0x7d })
            let shift = if kind == 1 { 31 } else { 63 }
            opcode(mut out, 0x22, w.tmp)
            lane_get(mut out, mut w, a, kind, idx)
            out.push(0x85)
            if op == MOP_VADD { opcode(mut out, 0x20, w.tmp) }
            else { lane_get(mut out, mut w, a, kind, idx) }
            lane_get(mut out, mut w, b, kind, idx)
            out.push(0x85)
            out.push(0x83)
            iconst(mut out, 1 << shift)
            out.push(0x83)
            out.push(0x50)
            opcode(mut out, 0x04, WASM_I64)
            opcode(mut out, 0x20, w.tmp)
            out.push(0x05)
            lane_get(mut out, mut w, a, kind, idx)
            iconst(mut out, shift)
            out.push(0x87)
            iconst(mut out, if kind == 1 { 0x7fffffff } else { 0x7fffffffffffffff })
            out.push(0x85)
            out.push(0x0b)
        }
        lane_set(mut out, kind, i)
        i += 1
    }
}

fn vec_widen(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64, part: i64) {
    let a = m.in_a[ins]
    let mode = m.in_imm[ins]
    if mode == 4 {
        vec_get(mut out, mut w, a, part)
        simd(mut out, if m.in_sub[ins] >= VSUB_F32X4 { 250 } else { 248 })
        return
    }
    get(mut out, mut w, m, a)
    if mir_ty_is_int(m.vreg_ty[a]) { simd(mut out, 18) } // i64x2.splat
    let unsigned = if (mode & 1) == 0 { 2 } else { 0 }
    if mode < 2 { simd(mut out, 135 + unsigned) } // i16x8.extend_low_i8x16
    simd(mut out, 167 + unsigned + part) // i32x4.extend_low/high_i16x8
    if m.in_sub[ins] >= VSUB_F32X4 { simd(mut out, 250) }
}

fn vec_pack(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64, part: i64) {
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    let sub = m.in_sub[ins]
    if b < 0 {
        simd(mut out, 12) // v128.const zero
        out.push_u64_le(0)
        out.push_u64_le(0)
        var lane = 0
        while lane < 4 * width(m.vreg_ty[a]) {
            lane_get(mut out, mut w, a, 3, lane)
            f32_to_f16(mut out, w)
            simd(mut out, 26) // i16x8.replace_lane
            out.push(lane)
            lane += 1
        }
        return
    }
    let src = if part == 0 { a } else { b }
    get(mut out, mut w, m, src)
    if sub == VSUB_U8X16 { return } // concatenate two halves
    vec_get(mut out, mut w, src, 1)
    simd(mut out, 13) // i8x16.shuffle: truncate i32 -> i16 or i16 -> i8
    var i = 0
    while i < 16 {
        out.push(if sub == VSUB_I32X8 { (i / 2) * 4 + (i & 1) } else { 2 * i })
        i += 1
    }
}

fn vector(mut out: Bytes, mut w: Wasm, m: MirMod, ins: i64) {
    let op = m.in_op[ins]
    let sub = m.in_sub[ins]
    let a = m.in_a[ins]
    let b = m.in_b[ins]
    let c = m.in_c[ins]
    let imm = m.in_imm[ins]
    let kind = sub >> 1
    let n = lanes(kind)
    if op == MOP_VEXTRACT {
        lane_get(mut out, mut w, a, kind, imm)
        if kind == 3 { out.push(0xbb) }
        return
    }
    if op == MOP_VREDUCE { reduce(mut out, mut w, a, sub, imm); return }
    if op == MOP_VMOVEMASK {
        let mask = if n == 16 { 100 } else if n == 4 { 164 } else { 196 }
        vec_get(mut out, mut w, a, 0)
        simd(mut out, mask)
        if m.vreg_ty[a] == MT_V256 {
            vec_get(mut out, mut w, a, 1)
            simd(mut out, mask)
            index_const(mut out, n)
            out.push(0x74)
            out.push(0x72)
        }
        out.push(0xad)
        return
    }
    let shift_sc = uniform_shift_scalar(m, ins)
    let shuf_safe = if op == MOP_VSHUF && kind != 3 && b >= 0 { vshuf_indices_safe(m, b) } else { false }
    let blend_b0 = op == MOP_VBLEND && is_vec_zero(m, b)
    let blend_c0 = op == MOP_VBLEND && !blend_b0 && is_vec_zero(m, c)
    let nparts = if op == MOP_VSPLAT && m.in_dst[ins] >= 0 && w.inlined[m.in_dst[ins]] == 6 { 1 } else { width(m.in_ty[ins]) }
    var part = 0
    while part < nparts {
        if op == MOP_VSPLAT {
            if kind < 2 && is_const_i64(m, a) {
                index_const(mut out, to_i32_signed(const_i64(m, a)))
            } else {
                get(mut out, mut w, m, a)
                if kind < 2 { out.push(0xa7) }
            }
            simd(mut out, if kind == 0 { 15 } else { 16 + kind })
        } else if op == MOP_VINSERT {
            vec_get(mut out, mut w, a, part)
            if imm / n == part {
                get(mut out, mut w, m, b)
                lane_set(mut out, kind, imm % n)
            }
        } else if op == MOP_VBLEND {
            if blend_b0 {
                vec_get(mut out, mut w, c, part)
                vec_get(mut out, mut w, a, part)
                simd(mut out, 79) // v128.andnot(c, mask)
            } else if blend_c0 {
                vec_get(mut out, mut w, b, part)
                vec_get(mut out, mut w, a, part)
                simd(mut out, 78) // v128.and(b, mask)
            } else {
                vec_get(mut out, mut w, b, part)
                vec_get(mut out, mut w, c, part)
                vec_get(mut out, mut w, a, part)
                simd(mut out, 82)
            }
        } else if op == MOP_VFMA {
            vec_get(mut out, mut w, a, part)
            vec_get(mut out, mut w, b, part)
            simd(mut out, vec_binary(MOP_VMUL, kind, 0))
            vec_get(mut out, mut w, c, part)
            simd(mut out, vec_binary(MOP_VADD, kind, 0))
        } else if op == MOP_VSHUF {
            vec_get(mut out, mut w, a, part)
            vec_get(mut out, mut w, if b < 0 { a } else { b }, part)
            if kind == 3 {
                simd(mut out, 13)
                var i = 0
                while i < 16 {
                    let word = ((imm >> (2 * (i / 4))) & 3) + (i / 8) * 4
                    out.push(4 * word + (i & 3))
                    i += 1
                }
            } else {
                if !shuf_safe {
                    index_const(mut out, 0x8f)
                    simd(mut out, 15)
                    simd(mut out, 78)
                }
                simd(mut out, 14)
            }
        } else if op == MOP_VWIDEN { vec_widen(mut out, mut w, m, ins, part) }
        else if op == MOP_VPACK { vec_pack(mut out, mut w, m, ins, part) }
        else if op == MOP_VMADDUBSW || op == MOP_VMADDWD {
            var i = 0
            while i < width(m.vreg_ty[a]) {
                vec_get(mut out, mut w, a, i)
                simd(mut out, (if op == MOP_VMADDUBSW { 137 } else { 135 }) + part)
                vec_get(mut out, mut w, b, i)
                simd(mut out, 135 + part)
                simd(mut out, 186) // i32x4.dot_i16x8_s
                if i > 0 { simd(mut out, 174) }
                i += 1
            }
        } else if shift_sc >= 0 {
            // Fast path: uniform vector shift via native Wasm SIMD shift opcodes!
            let base = if kind == 0 { 96 } else { 128 + 32 * kind }
            let shift_op = if op == MOP_VSHL { base + 11 }
                           else if imm == 1 { base + 12 }
                           else { base + 13 }
            vec_get(mut out, mut w, a, part)
            if is_const_i64(m, shift_sc) {
                let cnt = const_i64(m, shift_sc) & (128 / n - 1)
                if cnt != 0 {
                    index_const(mut out, cnt)
                    simd(mut out, shift_op)
                }
            } else {
                get(mut out, mut w, m, shift_sc)
                out.push(0xa7)
                simd(mut out, shift_op)
            }
        } else if vec_uses_scalar(op, kind, imm) {
            vec_scalar(mut out, mut w, m, ins, part)
        } else {
            let code = vec_binary(op, kind, imm)
            if code < 0 { unsupported(m, ins); return }
            if b >= 0 && is_comm_vec_binop(op) && part == 0 && w.stack_vreg == b && w.stack_vreg != a {
                vec_get(mut out, mut w, b, part)
                vec_get(mut out, mut w, a, part)
            } else {
                vec_get(mut out, mut w, a, part)
                if b >= 0 { vec_get(mut out, mut w, b, part) }
            }
            simd(mut out, code)
        }
        part += 1
    }
}

fn comp_push_uleb(mut b: Bytes, v_in: i64) {
    var v = v_in
    while true {
        var byte = v & 0x7F
        v = v >> 7
        if v != 0 { byte = byte | 0x80 }
        b.push(byte)
        if v == 0 { break }
    }
}

fn comp_wit_ty(ty: i64) -> str {
    if ty < 0 { return "s64" }
    let k: i64 = g_n_kind[ty]
    if k == NK_TY_PATH {
        let s = sym_str(g_n_sym1[ty])
        if str.eq(s, "i32") { return "s32" }
        if str.eq(s, "u32") { return "u32" }
        if str.eq(s, "i64") { return "s64" }
        if str.eq(s, "u64") { return "u64" }
        if str.eq(s, "f32") { return "f32" }
        if str.eq(s, "f64") { return "f64" }
        if str.eq(s, "bool") { return "bool" }
        if str.eq(s, "str") { return "string" }
        if str.eq(s, "u8") { return "u8" }
        return s
    }
    "s64"
}

// The compiler marks what it exports with `FN_EXPORT`. That includes a `main`
// that is not public, which is an entry point and not part of the interface.
fn wit_lists(f: i64) -> bool {
    (g_n_i0[f] & FN_EXPORT) != 0 && (g_n_sym0[f] != SYM_MAIN || (g_n_i0[f] & FN_PUB) != 0)
}

/// Generates a Wasm Interface Type (WIT) world description for exported functions in `mod_node`.
pub fn wasm_generate_wit(mod_node: i64, world_name: str) -> str {
    var sb = StringBuilder.with_capacity(256)
    sb.push_str("package grace:")
    sb.push_str(world_name)
    sb.push_str("@0.5.0;\n\nworld ")
    sb.push_str(world_name)
    sb.push_str(" {\n")
    if mod_node >= 0 {
        let n = ast_clen(mod_node)
        var i: i64 = 0
        while i < n {
            let it = ast_child(mod_node, i)
            if g_n_kind[it] == NK_FN && g_n_mod[it] == 0 && wit_lists(it) {
                let nm = sym_str(g_n_sym0[it])
                sb.push_str("    export ")
                sb.push_str(nm)
                sb.push_str(": func(")
                var pi: i64 = 0
                var pc: i64 = 0
                while pi < ast_clen(it) {
                    let ch = ast_child(it, pi)
                    if g_n_kind[ch] == NK_PARAM {
                        if pc > 0 { sb.push_str(", ") }
                        sb.push_str(sym_str(g_n_sym0[ch]))
                        sb.push_str(": ")
                        sb.push_str(comp_wit_ty(g_n_i1[ch]))
                        pc += 1
                    }
                    pi += 1
                }
                sb.push_str(")")
                if g_n_i1[it] >= 0 {
                    sb.push_str(" -> ")
                    sb.push_str(comp_wit_ty(g_n_i1[it]))
                }
                sb.push_str(";\n")
            }
            i += 1
        }
    }
    sb.push_str("}\n")
    sb.finish()
}

/// Wraps a compiled Wasm32 core module in a Wasm Component Model binary
/// (`\0asm\x0d\x00\x01\x00`, core module section ID 1, plus `"wit-interface"` custom section).
pub fn wasm_wrap_component(core_wasm: Bytes, mod_node: i64, world_name: str) -> Bytes {
    let wit = wasm_generate_wit(mod_node, world_name)
    let wit_bytes = Bytes.from_str(wit)
    let cname = Bytes.from_str("wit-interface")

    var out = Bytes.with_capacity(core_wasm.len() + wit_bytes.len() + 64)
    // Wasm Component Model magic + version (0x000d) + layer (0x0001)
    out.push(0x00); out.push(0x61); out.push(0x73); out.push(0x6D)
    out.push(0x0D); out.push(0x00); out.push(0x01); out.push(0x00)

    // Section 1: Core Module section wrapping `core_wasm`
    out.push(0x01)
    comp_push_uleb(mut out, core_wasm.len())
    out.push_bytes(core_wasm)

    // Section 0: Custom section `"wit-interface"` containing the WIT world spec
    var csec = Bytes.with_capacity(cname.len() + wit_bytes.len() + 8)
    comp_push_uleb(mut csec, cname.len())
    csec.push_bytes(cname)
    csec.push_bytes(wit_bytes)
    out.push(0x00)
    comp_push_uleb(mut out, csec.len())
    out.push_bytes(csec)
    out
}
