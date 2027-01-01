// compiler/coff_obj.grace — COFF (AMD64 & ARM64) Relocatable Object (.o/.obj) & ar (.a/.lib) Reader.
//
// Parses PE/COFF relocatable objects and GNU/LLVM/MSVC `!<arch>\n` static archives
// directly in pure Grace with zero external linker or archiver tools. Supports
// selective archive member extraction via fixpoint symbol resolution, COMDAT
// deduplication (e.g. `.rdata$.refptr.*`), `IMAGE_SCN_LNK_NRELOC_OVFL`, COMMON
// symbols, and weak externals (`IMAGE_SYM_CLASS_WEAK_EXTERNAL`).

use std.str
use std.collections.{StrMap}
use compiler.elf_obj.{OBJ_SEG_NONE, OBJ_SEG_RX, OBJ_SEG_RO, OBJ_SEG_RW, OBJ_SEG_BSS, elf_span_is_archive}

pub const COFF_MACHINE_AMD64: i64 = 0x8664
pub const COFF_MACHINE_ARM64: i64 = 0xAA64

// COFF section flags
const IMAGE_SCN_CNT_UNINITIALIZED_DATA: i64 = 0x00000080
const IMAGE_SCN_LNK_INFO:               i64 = 0x00000200
const IMAGE_SCN_LNK_REMOVE:             i64 = 0x00000800
const IMAGE_SCN_LNK_COMDAT:             i64 = 0x00001000
const IMAGE_SCN_LNK_NRELOC_OVFL:        i64 = 0x01000000
const IMAGE_SCN_MEM_DISCARDABLE:        i64 = 0x02000000
const IMAGE_SCN_MEM_EXECUTE:            i64 = 0x20000000
const IMAGE_SCN_MEM_WRITE:              i64 = 0x80000000

// COFF symbol storage classes
pub const COFF_CLASS_EXTERNAL:      i64 = 2
pub const COFF_CLASS_STATIC:        i64 = 3
pub const COFF_CLASS_WEAK_EXTERNAL: i64 = 105

// Normalized symbol kinds in CoffStaticSet
pub const COFF_SYM_IGNORE: i64 = 0
pub const COFF_SYM_UNDEF:  i64 = 1
pub const COFF_SYM_SECT:   i64 = 2
pub const COFF_SYM_ABS:    i64 = 3
pub const COFF_SYM_COMMON: i64 = 4
pub const COFF_SYM_WEAK:   i64 = 5

// AMD64 COFF relocation types
pub const IMAGE_REL_AMD64_ABSOLUTE: i64 = 0
pub const IMAGE_REL_AMD64_ADDR64:   i64 = 1
pub const IMAGE_REL_AMD64_ADDR32:   i64 = 2
pub const IMAGE_REL_AMD64_ADDR32NB: i64 = 3
pub const IMAGE_REL_AMD64_REL32:    i64 = 4
pub const IMAGE_REL_AMD64_REL32_1:  i64 = 5
pub const IMAGE_REL_AMD64_REL32_2:  i64 = 6
pub const IMAGE_REL_AMD64_REL32_3:  i64 = 7
pub const IMAGE_REL_AMD64_REL32_4:  i64 = 8
pub const IMAGE_REL_AMD64_REL32_5:  i64 = 9

// ARM64 COFF relocation types
pub const IMAGE_REL_ARM64_ABSOLUTE:       i64 = 0
pub const IMAGE_REL_ARM64_ADDR32:         i64 = 1
pub const IMAGE_REL_ARM64_ADDR32NB:       i64 = 2
pub const IMAGE_REL_ARM64_BRANCH26:       i64 = 3
pub const IMAGE_REL_ARM64_PAGEBASE_REL21: i64 = 4
pub const IMAGE_REL_ARM64_REL21:          i64 = 5
pub const IMAGE_REL_ARM64_PAGEOFFSET_12A: i64 = 6
pub const IMAGE_REL_ARM64_PAGEOFFSET_12L: i64 = 7
pub const IMAGE_REL_ARM64_ADDR64:         i64 = 14
pub const IMAGE_REL_ARM64_BRANCH19:       i64 = 15
pub const IMAGE_REL_ARM64_BRANCH14:       i64 = 16
pub const IMAGE_REL_ARM64_REL32:          i64 = 17

pub struct CoffStaticSet {
    pub ok: bool,
    pub num_objs: i64,
    pub raw_pool: Bytes,
    pub obj_raw_off: Vec[i64],
    pub obj_raw_len: Vec[i64],
    // Flat sections (index 0 within each object is a dummy OBJ_SEG_NONE so 1-based SectionNumber indexes directly)
    pub obj_sec_start: Vec[i64],
    pub obj_sec_count: Vec[i64],
    pub sec_seg: Vec[i64],
    pub sec_file_off: Vec[i64],
    pub sec_size: Vec[i64],
    pub sec_align: Vec[i64],
    pub sec_out_rva: Vec[i64],
    pub sec_out_off: Vec[i64], // offset within owning PE section buffer (.text / .rdata / .data)
    // Flat symbols (1:1 with COFF symbol table indices, aux slots marked COFF_SYM_IGNORE)
    pub obj_sym_start: Vec[i64],
    pub obj_sym_count: Vec[i64],
    pub sym_names: StrVec,
    pub sym_obj: Vec[i64],
    pub sym_kind: Vec[i64],
    pub sym_class: Vec[i64],
    pub sym_sect: Vec[i64],   // 1-based section index within `sym_obj`
    pub sym_val: Vec[i64],    // offset within section, absolute value, or weak fallback flat sym index
    // Flat relocations across all included objects
    pub rel_obj: Vec[i64],
    pub rel_sec: Vec[i64],    // flat section index
    pub rel_off: Vec[i64],    // byte offset inside `rel_sec`
    pub rel_sym: Vec[i64],    // flat symbol index
    pub rel_type: Vec[i64],
    // Global defined symbol lookup: name -> flat symbol index
    pub def_map: StrMap,
    // COMMON symbols allocated in `.data` virtual BSS tail
    pub common_map: StrMap,
    pub common_sizes: Vec[i64],
    pub common_aligns: Vec[i64],
    pub common_rvas: Vec[i64],
}

fn co_take_bytes(take b: Bytes) -> Bytes { b }
fn co_take_vec(take v: Vec[i64]) -> Vec[i64] { v }
fn co_take_strs(take s: StrVec) -> StrVec { s }
fn co_take_strmap(take m: StrMap) -> StrMap { m }

impl CoffStaticSet {
    pub fn __drop(mut self) {
        let _0 = co_take_bytes(take self.raw_pool)
        let _1 = co_take_vec(take self.obj_raw_off)
        let _2 = co_take_vec(take self.obj_raw_len)
        let _3 = co_take_vec(take self.obj_sec_start)
        let _4 = co_take_vec(take self.obj_sec_count)
        let _5 = co_take_vec(take self.sec_seg)
        let _6 = co_take_vec(take self.sec_file_off)
        let _7 = co_take_vec(take self.sec_size)
        let _8 = co_take_vec(take self.sec_align)
        let _9 = co_take_vec(take self.sec_out_rva)
        let _10 = co_take_vec(take self.sec_out_off)
        let _11 = co_take_vec(take self.obj_sym_start)
        let _12 = co_take_vec(take self.obj_sym_count)
        let _13 = co_take_strs(take self.sym_names)
        let _14 = co_take_vec(take self.sym_obj)
        let _15 = co_take_vec(take self.sym_kind)
        let _16 = co_take_vec(take self.sym_class)
        let _17 = co_take_vec(take self.sym_sect)
        let _18 = co_take_vec(take self.sym_val)
        let _19 = co_take_vec(take self.rel_obj)
        let _20 = co_take_vec(take self.rel_sec)
        let _21 = co_take_vec(take self.rel_off)
        let _22 = co_take_vec(take self.rel_sym)
        let _23 = co_take_vec(take self.rel_type)
        let _24 = co_take_strmap(take self.def_map)
        let _25 = co_take_strmap(take self.common_map)
        let _26 = co_take_vec(take self.common_sizes)
        let _27 = co_take_vec(take self.common_aligns)
        let _28 = co_take_vec(take self.common_rvas)
    }
}

pub fn coff_static_set_empty(ok: bool) -> CoffStaticSet {
    CoffStaticSet {
        ok: ok,
        num_objs: 0,
        raw_pool: Bytes.new(),
        obj_raw_off: Vec.new(),
        obj_raw_len: Vec.new(),
        obj_sec_start: Vec.new(),
        obj_sec_count: Vec.new(),
        sec_seg: Vec.new(),
        sec_file_off: Vec.new(),
        sec_size: Vec.new(),
        sec_align: Vec.new(),
        sec_out_rva: Vec.new(),
        sec_out_off: Vec.new(),
        obj_sym_start: Vec.new(),
        obj_sym_count: Vec.new(),
        sym_names: StrVec.new(),
        sym_obj: Vec.new(),
        sym_kind: Vec.new(),
        sym_class: Vec.new(),
        sym_sect: Vec.new(),
        sym_val: Vec.new(),
        rel_obj: Vec.new(),
        rel_sec: Vec.new(),
        rel_off: Vec.new(),
        rel_sym: Vec.new(),
        rel_type: Vec.new(),
        def_map: StrMap.new(),
        common_map: StrMap.new(),
        common_sizes: Vec.new(),
        common_aligns: Vec.new(),
        common_rvas: Vec.new(),
    }
}

fn co_u16_le(b: Bytes, off: i64) -> i64 {
    b[off] | (b[off + 1] << 8)
}

fn co_i16_le(b: Bytes, off: i64) -> i64 {
    let v = co_u16_le(b, off)
    if (v & 0x8000) != 0 { v - 0x10000 } else { v }
}

fn co_parse_dec(b: Bytes, off: i64, width: i64) -> i64 {
    var val: i64 = 0
    var seen = false
    var i = 0
    while i < width {
        let c = b[off + i]
        if c >= 48 && c <= 57 {
            val = val * 10 + (c - 48)
            seen = true
        } else if c == 32 || c == 0 {
            if seen { break }
        } else {
            return -1
        }
        i += 1
    }
    if !seen { return -1 }
    val
}

fn co_read_cstr(b: Bytes, base: i64, limit: i64, str_off: i64) -> str {
    if str_off < 0 || base + str_off >= limit { return "" }
    let start = base + str_off
    var end = start
    while end < limit && b[end] != 0 { end += 1 }
    if end == start { return "" }
    b.slice_str(start, end - start)
}

fn co_read_sym_name(b: Bytes, sp: i64, str_base: i64, str_lim: i64) -> str {
    let z = b.read_u32_le(sp)
    if z == 0 {
        let soff = b.read_u32_le(sp + 4)
        return co_read_cstr(b, str_base, str_lim, soff)
    }
    var n = 0
    while n < 8 && b[sp + n] != 0 { n += 1 }
    if n == 0 { return "" }
    b.slice_str(sp, n)
}

fn co_read_sec_name(b: Bytes, sp: i64, str_base: i64, str_lim: i64) -> str {
    if b[sp] == 47 { // '/' -> decimal offset into COFF string table
        let soff = co_parse_dec(b, sp + 1, 7)
        if soff >= 0 { return co_read_cstr(b, str_base, str_lim, soff) }
    }
    var n = 0
    while n < 8 && b[sp + n] != 0 { n += 1 }
    if n == 0 { return "" }
    b.slice_str(sp, n)
}

pub fn coff_span_is_obj(buf: Bytes, off: i64, len: i64, machine: i64) -> bool {
    if len < 20 || off < 0 || off + 20 > buf.len() { return false }
    let m = co_u16_le(buf, off)
    if m != machine { return false }
    let nsecs = co_u16_le(buf, off + 2)
    let opt_sz = co_u16_le(buf, off + 16)
    if nsecs <= 0 || opt_sz != 0 { return false }
    20 + nsecs * 40 <= len
}

fn co_ar_scan_members(
    buf: Bytes,
    ar_off: i64,
    ar_len: i64,
    machine: i64,
    mut out_offs: Vec[i64],
    mut out_lens: Vec[i64],
) -> bool {
    if !elf_span_is_archive(buf, ar_off, ar_len) { return false }
    let ar_end = ar_off + ar_len
    var pos = ar_off + 8
    while pos + 60 <= ar_end {
        if buf[pos + 58] != 0x60 || buf[pos + 59] != 0x0A { return false }
        let msize = co_parse_dec(buf, pos + 48, 10)
        if msize < 0 || pos + 60 + msize > ar_end { return false }
        let body_off = pos + 60
        if coff_span_is_obj(buf, body_off, msize, machine) {
            out_offs.push(body_off)
            out_lens.push(msize)
        }
        pos = body_off + msize
        if (pos & 1) != 0 && pos < ar_end { pos += 1 }
    }
    true
}

fn co_index_ar_member_defs(
    buf: Bytes,
    off: i64,
    len: i64,
    machine: i64,
    member_id: i64,
    mut sym_to_member: StrMap,
    mut sym_is_strong: StrMap,
) -> bool {
    if !coff_span_is_obj(buf, off, len, machine) { return false }
    let sym_off = buf.read_u32_le(off + 8)
    let nsyms = buf.read_u32_le(off + 12)
    if sym_off == 0 || nsyms == 0 { return true }
    if sym_off + nsyms * 18 > len { return false }
    let str_base = off + sym_off + nsyms * 18
    let str_lim = off + len
    var k = 0
    while k < nsyms {
        let sp = off + sym_off + k * 18
        let sval = buf.read_u32_le(sp + 8)
        let snum = co_i16_le(buf, sp + 12)
        let sclass = buf[sp + 16]
        let naux = buf[sp + 17]
        if sclass == COFF_CLASS_EXTERNAL && (snum > 0 || snum == -1 || (snum == 0 && sval > 0)) {
            let nm = co_read_sym_name(buf, sp, str_base, str_lim)
            if str.len(nm) > 0 {
                let is_strong = snum != 0
                let prev = sym_to_member.get_or(nm, -1)
                if prev < 0 || (is_strong && sym_is_strong.get_or(nm, 0) == 0) {
                    sym_to_member.insert(nm, member_id)
                    if is_strong { sym_is_strong.insert(nm, 1) }
                }
            }
        }
        k += 1 + naux
    }
    true
}

fn co_classify_section(sname: str, chars: i64, raw_off: i64, raw_sz: i64) -> i64 {
    if raw_sz <= 0 { return OBJ_SEG_NONE }
    if (chars & (IMAGE_SCN_MEM_DISCARDABLE | IMAGE_SCN_LNK_INFO | IMAGE_SCN_LNK_REMOVE)) != 0 {
        return OBJ_SEG_NONE
    }
    if str.starts_with(sname, ".debug") || str.eq(sname, ".drectve") ||
       str.eq(sname, ".llvm_addrsig") || str.eq(sname, ".pdata") ||
       str.eq(sname, ".xdata") || str.eq(sname, ".eh_frame")
    {
        return OBJ_SEG_NONE
    }
    if (chars & IMAGE_SCN_CNT_UNINITIALIZED_DATA) != 0 || raw_off == 0 {
        return OBJ_SEG_BSS
    }
    if (chars & IMAGE_SCN_MEM_EXECUTE) != 0 { return OBJ_SEG_RX }
    if (chars & IMAGE_SCN_MEM_WRITE) != 0 { return OBJ_SEG_RW }
    OBJ_SEG_RO
}

fn co_append_obj(
    mut out: CoffStaticSet,
    src_buf: Bytes,
    off: i64,
    len: i64,
    machine: i64,
    mut undef_wl: StrVec,
) -> bool {
    if !coff_span_is_obj(src_buf, off, len, machine) { return false }
    let nsecs = co_u16_le(src_buf, off + 2)
    let sym_off = src_buf.read_u32_le(off + 8)
    let nsyms = src_buf.read_u32_le(off + 12)
    if sym_off > 0 && sym_off + nsyms * 18 > len { return false }
    let str_base = if sym_off > 0 { off + sym_off + nsyms * 18 } else { off + len }
    let str_lim = off + len

    let obj_id = out.num_objs
    let raw_base = out.raw_pool.len()
    out.raw_pool.push_bytes_slice(src_buf, off, len)
    out.obj_raw_off.push(raw_base)
    out.obj_raw_len.push(len)
    out.num_objs += 1

    // 1. Parse section headers (with dummy section 0 so 1-based SectionNumber indexes directly)
    let sec_start = out.sec_seg.len()
    out.obj_sec_start.push(sec_start)
    out.obj_sec_count.push(nsecs + 1)
    out.sec_seg.push(OBJ_SEG_NONE)
    out.sec_file_off.push(raw_base)
    out.sec_size.push(0)
    out.sec_align.push(1)
    out.sec_out_rva.push(0)
    out.sec_out_off.push(0)

    var sec_reloffs = Vec[i64].with_capacity(nsecs + 1)
    var sec_nrelocs = Vec[i64].with_capacity(nsecs + 1)
    var sec_chars = Vec[i64].with_capacity(nsecs + 1)
    sec_reloffs.push(0)
    sec_nrelocs.push(0)
    sec_chars.push(0)

    var si = 0
    while si < nsecs {
        let sh = off + 20 + si * 40
        let sname = co_read_sec_name(src_buf, sh, str_base, str_lim)
        let raw_sz = src_buf.read_u32_le(sh + 16)
        let raw_off = src_buf.read_u32_le(sh + 20)
        let rel_off = src_buf.read_u32_le(sh + 24)
        let nrel = co_u16_le(src_buf, sh + 32)
        let chars = src_buf.read_u32_le(sh + 36)
        let apow = (chars >> 20) & 0xF
        let align = if apow > 0 { 1 << (apow - 1) } else { 1 }
        let seg = co_classify_section(sname, chars, raw_off, raw_sz)
        if seg != OBJ_SEG_NONE && seg != OBJ_SEG_BSS {
            if raw_off + raw_sz > len { return false }
        }
        out.sec_seg.push(seg)
        out.sec_file_off.push(raw_base + raw_off)
        out.sec_size.push(raw_sz)
        out.sec_align.push(align)
        out.sec_out_rva.push(0)
        out.sec_out_off.push(0)
        sec_reloffs.push(rel_off)
        sec_nrelocs.push(nrel)
        sec_chars.push(chars)
        si += 1
    }

    // Pre-scan COMDAT sections: if a COMDAT section's primary EXTERNAL symbol is
    // already defined in `out.def_map`, discard this duplicate COMDAT section!
    var sec_discarded = Bytes.zeroed(nsecs + 1)
    if sym_off > 0 && nsyms > 0 {
        var k0 = 0
        while k0 < nsyms {
            let sp = off + sym_off + k0 * 18
            let snum = co_i16_le(src_buf, sp + 12)
            let sclass = src_buf[sp + 16]
            let naux = src_buf[sp + 17]
            if sclass == COFF_CLASS_EXTERNAL && snum >= 1 && snum <= nsecs {
                if (sec_chars[snum] & IMAGE_SCN_LNK_COMDAT) != 0 {
                    let nm = co_read_sym_name(src_buf, sp, str_base, str_lim)
                    if str.len(nm) > 0 && out.def_map.contains(nm) {
                        sec_discarded[snum] = 1
                        out.sec_seg[sec_start + snum] = OBJ_SEG_NONE
                    }
                }
            }
            k0 += 1 + naux
        }
    }

    // 2. Parse COFF symbol table (1:1 slot indices so relocations index directly)
    let sym_start = out.sym_kind.len()
    out.obj_sym_start.push(sym_start)
    out.obj_sym_count.push(nsyms)
    if sym_off > 0 && nsyms > 0 {
        var k = 0
        while k < nsyms {
            let sp = off + sym_off + k * 18
            let sval = src_buf.read_u32_le(sp + 8)
            let snum = co_i16_le(src_buf, sp + 12)
            let sclass = src_buf[sp + 16]
            let naux = src_buf[sp + 17]
            let nm = co_read_sym_name(src_buf, sp, str_base, str_lim)
            let flat_sym = sym_start + k

            var skind = COFF_SYM_IGNORE
            var ssect = 0
            var out_val = sval
            if sclass == COFF_CLASS_EXTERNAL || sclass == COFF_CLASS_STATIC {
                if snum >= 1 && snum <= nsecs {
                    skind = COFF_SYM_SECT
                    ssect = snum
                } else if snum == -1 {
                    skind = COFF_SYM_ABS
                } else if snum == 0 {
                    if sclass == COFF_CLASS_EXTERNAL && sval > 0 {
                        skind = COFF_SYM_COMMON
                    } else {
                        skind = COFF_SYM_UNDEF
                    }
                }
            } else if sclass == COFF_CLASS_WEAK_EXTERNAL && naux >= 1 && k + 1 < nsyms {
                let aux_sp = off + sym_off + (k + 1) * 18
                let tag_idx = src_buf.read_u32_le(aux_sp)
                if tag_idx >= 0 && tag_idx < nsyms {
                    skind = COFF_SYM_WEAK
                    out_val = sym_start + tag_idx
                } else {
                    skind = COFF_SYM_UNDEF
                }
            }

            out.sym_names.push(nm)
            out.sym_obj.push(obj_id)
            out.sym_kind.push(skind)
            out.sym_class.push(sclass)
            out.sym_sect.push(ssect)
            out.sym_val.push(out_val)

            if str.len(nm) > 0 {
                if sclass == COFF_CLASS_EXTERNAL {
                    if skind == COFF_SYM_UNDEF {
                        undef_wl.push(nm)
                    } else if skind == COFF_SYM_COMMON {
                        if !out.def_map.contains(nm) {
                            let cid = out.common_map.get_or(nm, -1)
                            let csz = if sval < 1 { 1 } else { sval }
                            let calign = if csz >= 16 { 16 } else if csz >= 8 { 8 } else if csz >= 4 { 4 } else { 1 }
                            if cid < 0 {
                                out.common_map.insert(nm, out.common_sizes.len())
                                out.common_sizes.push(csz)
                                out.common_aligns.push(calign)
                                out.common_rvas.push(0)
                            } else {
                                if csz > out.common_sizes[cid] { out.common_sizes[cid] = csz }
                                if calign > out.common_aligns[cid] { out.common_aligns[cid] = calign }
                            }
                        }
                    } else if (skind == COFF_SYM_SECT && sec_discarded[ssect] == 0) || skind == COFF_SYM_ABS {
                        if !out.def_map.contains(nm) {
                            out.def_map.insert(nm, flat_sym)
                        }
                    }
                } else if skind == COFF_SYM_WEAK {
                    undef_wl.push(nm)
                }
            }

            // Fill auxiliary symbol slots with COFF_SYM_IGNORE to preserve 1:1 COFF indexing
            var ai = 0
            while ai < naux && k + 1 + ai < nsyms {
                out.sym_names.push("")
                out.sym_obj.push(obj_id)
                out.sym_kind.push(COFF_SYM_IGNORE)
                out.sym_class.push(0)
                out.sym_sect.push(0)
                out.sym_val.push(0)
                ai += 1
            }
            k += 1 + naux
        }
    }

    // 3. Parse per-section COFF relocations (10 bytes each, handling NRELOC_OVFL)
    si = 1
    while si <= nsecs {
        let fsec = sec_start + si
        if out.sec_seg[fsec] != OBJ_SEG_NONE && sec_nrelocs[si] > 0 {
            let rel_off = sec_reloffs[si]
            var nrel = sec_nrelocs[si]
            var ri = 0
            if nrel == 0xFFFF && (sec_chars[si] & IMAGE_SCN_LNK_NRELOC_OVFL) != 0 {
                if rel_off + 10 > len { return false }
                nrel = src_buf.read_u32_le(off + rel_off)
                ri = 1 // entry 0 holds the true 32-bit count
            }
            if rel_off + nrel * 10 > len { return false }
            while ri < nrel {
                let rp = off + rel_off + ri * 10
                let r_vaddr = src_buf.read_u32_le(rp)
                let r_sym = src_buf.read_u32_le(rp + 4)
                let r_type = co_u16_le(src_buf, rp + 8)
                if r_sym < 0 || r_sym >= nsyms { return false }
                if r_type != 0 {
                    out.rel_obj.push(obj_id)
                    out.rel_sec.push(fsec)
                    out.rel_off.push(r_vaddr)
                    out.rel_sym.push(sym_start + r_sym)
                    out.rel_type.push(r_type)
                }
                ri += 1
            }
        }
        si += 1
    }
    true
}

/// Resolves COFF `.o`/`.obj` objects (unconditionally) and `ar`/`.lib` static archives
/// (selectively extracted by fixpoint symbol resolution) against `seed_undefs` and `grace_exports`.
pub fn coff_resolve_static_blobs(
    static_data: Bytes,
    static_offs: Vec[i64],
    static_lens: Vec[i64],
    seed_undefs: StrVec,
    grace_exports: StrVec,
    machine: i64,
) -> CoffStaticSet {
    let nblobs = static_offs.len()
    if nblobs == 0 { return coff_static_set_empty(true) }

    var out = coff_static_set_empty(true)
    var ar_member_offs = Vec[i64].new()
    var ar_member_lens = Vec[i64].new()
    var ar_sym_member = StrMap.with_capacity(128)
    var ar_sym_strong = StrMap.with_capacity(128)
    var undef_wl = StrVec.with_capacity(seed_undefs.len() + 32)

    var si = 0
    while si < seed_undefs.len() {
        undef_wl.push(seed_undefs.get(si))
        si += 1
    }

    var gexp_map = StrMap.with_capacity(grace_exports.len() + 8)
    var gi = 0
    while gi < grace_exports.len() {
        gexp_map.insert(grace_exports.get(gi), 1)
        gi += 1
    }

    var bi = 0
    while bi < nblobs {
        let boff = static_offs[bi]
        let blen = static_lens[bi]
        if coff_span_is_obj(static_data, boff, blen, machine) {
            if !co_append_obj(mut out, static_data, boff, blen, machine, mut undef_wl) {
                return coff_static_set_empty(false)
            }
        } else if elf_span_is_archive(static_data, boff, blen) {
            let first_m = ar_member_offs.len()
            if !co_ar_scan_members(static_data, boff, blen, machine, mut ar_member_offs, mut ar_member_lens) {
                return coff_static_set_empty(false)
            }
            var mi = first_m
            while mi < ar_member_offs.len() {
                if !co_index_ar_member_defs(
                    static_data, ar_member_offs[mi], ar_member_lens[mi],
                    machine, mi, mut ar_sym_member, mut ar_sym_strong,
                ) {
                    return coff_static_set_empty(false)
                }
                mi += 1
            }
        } else {
            return coff_static_set_empty(false)
        }
        bi += 1
    }

    let total_ar_members = ar_member_offs.len()
    if total_ar_members > 0 {
        var ar_loaded = Bytes.zeroed(total_ar_members)
        var wi = 0
        while wi < undef_wl.len() {
            let nm = undef_wl.get(wi)
            wi += 1
            if str.len(nm) == 0 { continue }
            if out.def_map.contains(nm) || gexp_map.contains(nm) { continue }
            let mid = ar_sym_member.get_or(nm, -1)
            if mid >= 0 && ar_loaded[mid] == 0 {
                ar_loaded[mid] = 1
                if !co_append_obj(mut out, static_data, ar_member_offs[mid], ar_member_lens[mid], machine, mut undef_wl) {
                    return coff_static_set_empty(false)
                }
            }
        }
    }

    out
}
