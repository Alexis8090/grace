// compiler/macho_obj.grace — Mach-O 64-bit (ARM64 & x86-64) Relocatable Object (.o) & ar (.a) Reader.
//
// Parses Mach-O 64-bit MH_OBJECT files and GNU/BSD `!<arch>\n` static archives
// directly in pure Grace with zero external linker/archiver tools. Supports
// selective archive member extraction via fixpoint symbol resolution, BSD `#1/`
// extended member names, ARM64_RELOC_ADDEND & SUBTRACTOR pairing, and COMMON symbols.

use std.str
use std.collections.{StrMap}
use compiler.elf_obj.{OBJ_SEG_NONE, OBJ_SEG_RX, OBJ_SEG_RO, OBJ_SEG_RW, OBJ_SEG_BSS, elf_span_is_archive}

pub const MACH_CPU_X86_64: i64 = 0x01000007
pub const MACH_CPU_ARM64:  i64 = 0x0100000C

const MH_MAGIC_64:    i64 = 0xFEEDFACF
const MH_OBJECT:      i64 = 1
const LC_SYMTAB:      i64 = 0x02
const LC_SEGMENT_64:  i64 = 0x19

// Symbol kinds in MachoStaticSet
pub const MO_SYM_IGNORE: i64 = 0
pub const MO_SYM_UNDEF:  i64 = 1
pub const MO_SYM_SECT:   i64 = 2
pub const MO_SYM_ABS:    i64 = 3
pub const MO_SYM_COMMON: i64 = 4

// ARM64 Mach-O relocation types
pub const ARM64_RELOC_UNSIGNED:           i64 = 0
pub const ARM64_RELOC_SUBTRACTOR:         i64 = 1
pub const ARM64_RELOC_BRANCH26:           i64 = 2
pub const ARM64_RELOC_PAGE21:             i64 = 3
pub const ARM64_RELOC_PAGEOFF12:          i64 = 4
pub const ARM64_RELOC_GOT_LOAD_PAGE21:    i64 = 5
pub const ARM64_RELOC_GOT_LOAD_PAGEOFF12: i64 = 6
pub const ARM64_RELOC_POINTER_TO_GOT:     i64 = 7
pub const ARM64_RELOC_ADDEND:             i64 = 10

// x86-64 Mach-O relocation types
pub const X86_64_RELOC_UNSIGNED:   i64 = 0
pub const X86_64_RELOC_SIGNED:     i64 = 1
pub const X86_64_RELOC_BRANCH:     i64 = 2
pub const X86_64_RELOC_GOT_LOAD:   i64 = 3
pub const X86_64_RELOC_GOT:        i64 = 4
pub const X86_64_RELOC_SUBTRACTOR: i64 = 5
pub const X86_64_RELOC_SIGNED_1:   i64 = 6
pub const X86_64_RELOC_SIGNED_2:   i64 = 7
pub const X86_64_RELOC_SIGNED_4:   i64 = 8

pub struct MachoStaticSet {
    pub ok: bool,
    pub num_objs: i64,
    pub raw_pool: Bytes,
    pub obj_raw_off: Vec[i64],
    pub obj_raw_len: Vec[i64],
    // Flat sections (index 0 within each object is a dummy OBJ_SEG_NONE so 1-based n_sect indexes directly)
    pub obj_sec_start: Vec[i64],
    pub obj_sec_count: Vec[i64],
    pub sec_seg: Vec[i64],
    pub sec_orig_addr: Vec[i64],
    pub sec_file_off: Vec[i64],
    pub sec_size: Vec[i64],
    pub sec_align: Vec[i64],
    pub sec_out_off: Vec[i64],
    // Flat symbols across all included objects
    pub obj_sym_start: Vec[i64],
    pub obj_sym_count: Vec[i64],
    pub sym_names: StrVec,
    pub sym_obj: Vec[i64],
    pub sym_kind: Vec[i64],
    pub sym_ext: Vec[i64],
    pub sym_weak: Vec[i64],
    pub sym_sect: Vec[i64], // 1-based section index within `sym_obj`
    pub sym_val: Vec[i64],  // section-relative byte offset (for MO_SYM_SECT) or absolute value
    // Flat relocations across all included objects
    pub rel_obj: Vec[i64],
    pub rel_sec: Vec[i64],    // flat section index
    pub rel_off: Vec[i64],    // byte offset inside `rel_sec`
    pub rel_sym: Vec[i64],    // flat symbol index (if rel_extern == 1) or 1-based section index (if 0)
    pub rel_extern: Vec[i64],
    pub rel_pcrel: Vec[i64],
    pub rel_len: Vec[i64],    // 0=1B, 1=2B, 2=4B, 3=8B
    pub rel_type: Vec[i64],
    pub rel_addend: Vec[i64],
    pub rel_sub_sym: Vec[i64], // flat symbol index for SUBTRACTOR pair, or -1
    // Global/weak defined symbol lookup: Mach-O symbol name (e.g. "_JS_Eval") -> flat symbol index
    pub def_map: StrMap,
    // Tentative COMMON symbols allocated in __bss
    pub common_map: StrMap,
    pub common_sizes: Vec[i64],
    pub common_aligns: Vec[i64],
    pub common_offs: Vec[i64],
}

fn mo_take_bytes(take b: Bytes) -> Bytes { b }
fn mo_take_vec(take v: Vec[i64]) -> Vec[i64] { v }
fn mo_take_strs(take s: StrVec) -> StrVec { s }
fn mo_take_strmap(take m: StrMap) -> StrMap { m }

impl MachoStaticSet {
    pub fn __drop(mut self) {
        let _0 = mo_take_bytes(take self.raw_pool)
        let _1 = mo_take_vec(take self.obj_raw_off)
        let _2 = mo_take_vec(take self.obj_raw_len)
        let _3 = mo_take_vec(take self.obj_sec_start)
        let _4 = mo_take_vec(take self.obj_sec_count)
        let _5 = mo_take_vec(take self.sec_seg)
        let _6 = mo_take_vec(take self.sec_orig_addr)
        let _7 = mo_take_vec(take self.sec_file_off)
        let _8 = mo_take_vec(take self.sec_size)
        let _9 = mo_take_vec(take self.sec_align)
        let _10 = mo_take_vec(take self.sec_out_off)
        let _11 = mo_take_vec(take self.obj_sym_start)
        let _12 = mo_take_vec(take self.obj_sym_count)
        let _13 = mo_take_strs(take self.sym_names)
        let _14 = mo_take_vec(take self.sym_obj)
        let _15 = mo_take_vec(take self.sym_kind)
        let _16 = mo_take_vec(take self.sym_ext)
        let _17 = mo_take_vec(take self.sym_weak)
        let _18 = mo_take_vec(take self.sym_sect)
        let _19 = mo_take_vec(take self.sym_val)
        let _20 = mo_take_vec(take self.rel_obj)
        let _21 = mo_take_vec(take self.rel_sec)
        let _22 = mo_take_vec(take self.rel_off)
        let _23 = mo_take_vec(take self.rel_sym)
        let _24 = mo_take_vec(take self.rel_extern)
        let _25 = mo_take_vec(take self.rel_pcrel)
        let _26 = mo_take_vec(take self.rel_len)
        let _27 = mo_take_vec(take self.rel_type)
        let _28 = mo_take_vec(take self.rel_addend)
        let _29 = mo_take_vec(take self.rel_sub_sym)
        let _30 = mo_take_strmap(take self.def_map)
        let _31 = mo_take_strmap(take self.common_map)
        let _32 = mo_take_vec(take self.common_sizes)
        let _33 = mo_take_vec(take self.common_aligns)
        let _34 = mo_take_vec(take self.common_offs)
    }
}

pub fn macho_static_set_empty(ok: bool) -> MachoStaticSet {
    MachoStaticSet {
        ok: ok,
        num_objs: 0,
        raw_pool: Bytes.new(),
        obj_raw_off: Vec.new(),
        obj_raw_len: Vec.new(),
        obj_sec_start: Vec.new(),
        obj_sec_count: Vec.new(),
        sec_seg: Vec.new(),
        sec_orig_addr: Vec.new(),
        sec_file_off: Vec.new(),
        sec_size: Vec.new(),
        sec_align: Vec.new(),
        sec_out_off: Vec.new(),
        obj_sym_start: Vec.new(),
        obj_sym_count: Vec.new(),
        sym_names: StrVec.new(),
        sym_obj: Vec.new(),
        sym_kind: Vec.new(),
        sym_ext: Vec.new(),
        sym_weak: Vec.new(),
        sym_sect: Vec.new(),
        sym_val: Vec.new(),
        rel_obj: Vec.new(),
        rel_sec: Vec.new(),
        rel_off: Vec.new(),
        rel_sym: Vec.new(),
        rel_extern: Vec.new(),
        rel_pcrel: Vec.new(),
        rel_len: Vec.new(),
        rel_type: Vec.new(),
        rel_addend: Vec.new(),
        rel_sub_sym: Vec.new(),
        def_map: StrMap.new(),
        common_map: StrMap.new(),
        common_sizes: Vec.new(),
        common_aligns: Vec.new(),
        common_offs: Vec.new(),
    }
}

fn mo_read_u16_le(b: Bytes, off: i64) -> i64 {
    b[off] | (b[off + 1] << 8)
}

fn mo_read_fixed_str(b: Bytes, off: i64, max_len: i64) -> str {
    var end = 0
    while end < max_len && b[off + end] != 0 { end += 1 }
    if end == 0 { return "" }
    b.slice_str(off, end)
}

fn mo_read_cstr(b: Bytes, base: i64, limit: i64, str_off: i64) -> str {
    if str_off < 0 || base + str_off >= limit { return "" }
    let start = base + str_off
    var end = start
    while end < limit && b[end] != 0 { end += 1 }
    if end == start { return "" }
    b.slice_str(start, end - start)
}

fn mo_parse_ar_dec(buf: Bytes, off: i64, width: i64) -> i64 {
    var val: i64 = 0
    var seen = false
    var i: i64 = 0
    while i < width {
        let c = buf[off + i]
        if c >= 48 && c <= 57 {
            val = val * 10 + (c - 48)
            seen = true
        } else if c == 32 {
            if seen { break }
        } else {
            return -1
        }
        i += 1
    }
    if !seen { return -1 }
    val
}

pub fn macho_span_is_obj(buf: Bytes, off: i64, len: i64, cpu_type: i64) -> bool {
    if len < 32 || off < 0 || off + 32 > buf.len() { return false }
    let magic = buf.read_u32_le(off)
    if magic != MH_MAGIC_64 { return false }
    let cputype = buf.read_u32_le(off + 4)
    let filetype = buf.read_u32_le(off + 12)
    cputype == cpu_type && filetype == MH_OBJECT
}

fn mo_ar_scan_members(
    buf: Bytes,
    ar_off: i64,
    ar_len: i64,
    cpu_type: i64,
    mut out_offs: Vec[i64],
    mut out_lens: Vec[i64],
) -> bool {
    if !elf_span_is_archive(buf, ar_off, ar_len) { return false }
    let ar_end = ar_off + ar_len
    var pos = ar_off + 8
    while pos + 60 <= ar_end {
        if buf[pos + 58] != 0x60 || buf[pos + 59] != 0x0A { return false }
        let msize = mo_parse_ar_dec(buf, pos + 48, 10)
        if msize < 0 || pos + 60 + msize > ar_end { return false }
        var data_off = pos + 60
        var data_len = msize
        // BSD ar extended filename: "#1/<len>" prefix inside member body
        if buf[pos] == 35 && buf[pos + 1] == 49 && buf[pos + 2] == 47 {
            let nlen = mo_parse_ar_dec(buf, pos + 3, 13)
            if nlen < 0 || nlen > data_len { return false }
            data_off += nlen
            data_len -= nlen
        }
        if macho_span_is_obj(buf, data_off, data_len, cpu_type) {
            out_offs.push(data_off)
            out_lens.push(data_len)
        }
        pos = pos + 60 + msize
        if (pos & 1) != 0 && pos < ar_end { pos += 1 }
    }
    true
}

fn mo_index_ar_member_defs(
    buf: Bytes,
    off: i64,
    len: i64,
    cpu_type: i64,
    member_id: i64,
    mut sym_to_member: StrMap,
    mut sym_is_strong: StrMap,
) -> bool {
    if !macho_span_is_obj(buf, off, len, cpu_type) { return false }
    let ncmds = buf.read_u32_le(off + 16)
    let sizeofcmds = buf.read_u32_le(off + 20)
    if 32 + sizeofcmds > len { return false }
    var cpos = off + 32
    let cend = off + 32 + sizeofcmds
    var ci = 0
    while ci < ncmds && cpos + 8 <= cend {
        let cmd = buf.read_u32_le(cpos)
        let cmdsize = buf.read_u32_le(cpos + 4)
        if cmdsize < 8 || cpos + cmdsize > cend { return false }
        if cmd == LC_SYMTAB && cmdsize >= 24 {
            let symoff = buf.read_u32_le(cpos + 8)
            let nsyms = buf.read_u32_le(cpos + 12)
            let stroff = buf.read_u32_le(cpos + 16)
            let strsize = buf.read_u32_le(cpos + 20)
            if symoff + nsyms * 16 > len || stroff + strsize > len { return false }
            let str_base = off + stroff
            let str_lim = str_base + strsize
            var k = 0
            while k < nsyms {
                let sp = off + symoff + k * 16
                let n_strx = buf.read_u32_le(sp)
                let n_type = buf[sp + 4]
                let n_desc = mo_read_u16_le(buf, sp + 6)
                let n_val = buf.read_u64_le(sp + 8)
                if (n_type & 0xE0) == 0 && (n_type & 0x01) != 0 {
                    let ntype = n_type & 0x0E
                    let defined = ntype == 0x0E || ntype == 0x02 || (ntype == 0 && n_val != 0)
                    if defined {
                        let nm = mo_read_cstr(buf, str_base, str_lim, n_strx)
                        if str.len(nm) > 0 {
                            let is_weak = (n_desc & 0x0080) != 0 || (ntype == 0 && n_val != 0)
                            let prev = sym_to_member.get_or(nm, -1)
                            if prev < 0 || (!is_weak && sym_is_strong.get_or(nm, 0) == 0) {
                                sym_to_member.insert(nm, member_id)
                                if !is_weak { sym_is_strong.insert(nm, 1) }
                            }
                        }
                    }
                }
                k += 1
            }
        }
        cpos += cmdsize
        ci += 1
    }
    true
}

fn mo_classify_section(segname: str, sectname: str, flags: i64, size: i64) -> i64 {
    if size <= 0 { return OBJ_SEG_NONE }
    if (flags & 0x02000000) != 0 { return OBJ_SEG_NONE } // S_ATTR_DEBUG
    if str.eq(segname, "__DWARF") || str.eq(segname, "__LD") { return OBJ_SEG_NONE }
    if str.eq(sectname, "__compact_unwind") || str.eq(sectname, "__eh_frame") ||
       str.eq(sectname, "__llvm_addrsig") || str.eq(sectname, "__cg_profile")
    {
        return OBJ_SEG_NONE
    }
    let stype = flags & 0xFF
    if stype == 0x1 || stype == 0xC { return OBJ_SEG_BSS } // S_ZEROFILL / S_GB_ZEROFILL
    if (flags & 0x80000000) != 0 || (str.eq(segname, "__TEXT") && str.eq(sectname, "__text")) {
        return OBJ_SEG_RX
    }
    if str.eq(segname, "__TEXT") || str.eq(segname, "__DATA_CONST") ||
       (str.eq(segname, "__DATA") && str.eq(sectname, "__const"))
    {
        return OBJ_SEG_RO
    }
    if str.eq(segname, "__DATA") { return OBJ_SEG_RW }
    OBJ_SEG_RO
}

fn mo_append_obj(
    mut out: MachoStaticSet,
    src_buf: Bytes,
    off: i64,
    len: i64,
    cpu_type: i64,
    mut undef_wl: StrVec,
) -> bool {
    if !macho_span_is_obj(src_buf, off, len, cpu_type) { return false }
    let ncmds = src_buf.read_u32_le(off + 16)
    let sizeofcmds = src_buf.read_u32_le(off + 20)
    if 32 + sizeofcmds > len { return false }

    let obj_id = out.num_objs
    let raw_base = out.raw_pool.len()
    out.raw_pool.push_bytes_slice(src_buf, off, len)
    out.obj_raw_off.push(raw_base)
    out.obj_raw_len.push(len)
    out.num_objs += 1

    // Reserve dummy section 0 so 1-based Mach-O section indices index directly
    let sec_start = out.sec_seg.len()
    out.obj_sec_start.push(sec_start)
    out.sec_seg.push(OBJ_SEG_NONE)
    out.sec_orig_addr.push(0)
    out.sec_file_off.push(raw_base)
    out.sec_size.push(0)
    out.sec_align.push(1)
    out.sec_out_off.push(0)

    var sec_reloffs = Vec[i64].new()
    var sec_nrelocs = Vec[i64].new()
    sec_reloffs.push(0)
    sec_nrelocs.push(0)

    var symoff = -1
    var nsyms = 0
    var stroff = 0
    var strsize = 0

    // 1. Walk load commands for LC_SEGMENT_64 and LC_SYMTAB
    var cpos = off + 32
    let cend = off + 32 + sizeofcmds
    var ci = 0
    while ci < ncmds && cpos + 8 <= cend {
        let cmd = src_buf.read_u32_le(cpos)
        let cmdsize = src_buf.read_u32_le(cpos + 4)
        if cmdsize < 8 || cpos + cmdsize > cend { return false }
        if cmd == LC_SEGMENT_64 && cmdsize >= 72 {
            let nsects = src_buf.read_u32_le(cpos + 64)
            if 72 + nsects * 80 > cmdsize { return false }
            var si = 0
            while si < nsects {
                let sp = cpos + 72 + si * 80
                let sectname = mo_read_fixed_str(src_buf, sp, 16)
                let segname = mo_read_fixed_str(src_buf, sp + 16, 16)
                let s_addr = src_buf.read_u64_le(sp + 32)
                let s_size = src_buf.read_u64_le(sp + 40)
                let s_off = src_buf.read_u32_le(sp + 48)
                var s_log_align = src_buf.read_u32_le(sp + 52)
                let s_reloff = src_buf.read_u32_le(sp + 56)
                let s_nreloc = src_buf.read_u32_le(sp + 60)
                let s_flags = src_buf.read_u32_le(sp + 64)
                if s_log_align < 0 { s_log_align = 0 }
                if s_log_align > 16 { s_log_align = 16 }
                let s_align = 1 << s_log_align
                let seg = mo_classify_section(segname, sectname, s_flags, s_size)
                if seg != OBJ_SEG_NONE && seg != OBJ_SEG_BSS {
                    if s_off + s_size > len { return false }
                }
                out.sec_seg.push(seg)
                out.sec_orig_addr.push(s_addr)
                out.sec_file_off.push(raw_base + s_off)
                out.sec_size.push(s_size)
                out.sec_align.push(s_align)
                out.sec_out_off.push(0)
                sec_reloffs.push(s_reloff)
                sec_nrelocs.push(s_nreloc)
                si += 1
            }
        } else if cmd == LC_SYMTAB && cmdsize >= 24 {
            symoff = src_buf.read_u32_le(cpos + 8)
            nsyms = src_buf.read_u32_le(cpos + 12)
            stroff = src_buf.read_u32_le(cpos + 16)
            strsize = src_buf.read_u32_le(cpos + 20)
        }
        cpos += cmdsize
        ci += 1
    }
    let total_secs = out.sec_seg.len() - sec_start // includes dummy section 0
    out.obj_sec_count.push(total_secs)

    // 2. Parse LC_SYMTAB (nlist_64, 16 bytes each)
    let sym_start = out.sym_kind.len()
    out.obj_sym_start.push(sym_start)
    if symoff >= 0 && nsyms > 0 {
        if symoff + nsyms * 16 > len || stroff + strsize > len { return false }
        let str_base = off + stroff
        let str_lim = str_base + strsize
        var k = 0
        while k < nsyms {
            let sp = off + symoff + k * 16
            let n_strx = src_buf.read_u32_le(sp)
            let n_type = src_buf[sp + 4]
            let n_sect = src_buf[sp + 5]
            let n_desc = mo_read_u16_le(src_buf, sp + 6)
            let n_val = src_buf.read_u64_le(sp + 8)
            let flat_sym = sym_start + k

            var nm = ""
            var skind = MO_SYM_IGNORE
            var sext = 0
            var sweak = 0
            var ssect = 0
            var sval: i64 = 0

            if (n_type & 0xE0) == 0 {
                nm = mo_read_cstr(src_buf, str_base, str_lim, n_strx)
                let ntype = n_type & 0x0E
                sext = if (n_type & 0x01) != 0 { 1 } else { 0 }
                sweak = if (n_desc & 0x00C0) != 0 { 1 } else { 0 }
                if ntype == 0x0E && n_sect > 0 && n_sect < total_secs {
                    skind = MO_SYM_SECT
                    ssect = n_sect
                    // Mach-O nlist_64 n_value is VM addr inside .o; convert to section-relative offset
                    sval = n_val - out.sec_orig_addr[sec_start + n_sect]
                } else if ntype == 0x02 {
                    skind = MO_SYM_ABS
                    sval = n_val
                } else if ntype == 0 {
                    if sext != 0 && n_val != 0 {
                        skind = MO_SYM_COMMON
                        sval = n_val
                    } else {
                        skind = MO_SYM_UNDEF
                    }
                }
            }

            out.sym_names.push(nm)
            out.sym_obj.push(obj_id)
            out.sym_kind.push(skind)
            out.sym_ext.push(sext)
            out.sym_weak.push(sweak)
            out.sym_sect.push(ssect)
            out.sym_val.push(sval)

            if sext != 0 && str.len(nm) > 0 {
                if skind == MO_SYM_UNDEF {
                    undef_wl.push(nm)
                } else if skind == MO_SYM_COMMON {
                    if !out.def_map.contains(nm) {
                        let cid = out.common_map.get_or(nm, -1)
                        let apow = (n_desc >> 8) & 0x0F
                        let calign = if apow > 0 { 1 << apow } else { 8 }
                        let csz = if n_val < 1 { 1 } else { n_val }
                        if cid < 0 {
                            out.common_map.insert(nm, out.common_sizes.len())
                            out.common_sizes.push(csz)
                            out.common_aligns.push(calign)
                            out.common_offs.push(0)
                        } else {
                            if csz > out.common_sizes[cid] { out.common_sizes[cid] = csz }
                            if calign > out.common_aligns[cid] { out.common_aligns[cid] = calign }
                        }
                    }
                } else if skind == MO_SYM_SECT || skind == MO_SYM_ABS {
                    let prev_def = out.def_map.get_or(nm, -1)
                    if prev_def < 0 || (sweak == 0 && out.sym_weak[prev_def] != 0) {
                        out.def_map.insert(nm, flat_sym)
                    }
                }
            }
            k += 1
        }
    }
    out.obj_sym_count.push(nsyms)

    // 3. Parse per-section Mach-O relocations (8 bytes each)
    let is_arm64 = cpu_type == MACH_CPU_ARM64
    var si = 1
    while si < total_secs {
        let fsec = sec_start + si
        let nrel = sec_nrelocs[si]
        if out.sec_seg[fsec] != OBJ_SEG_NONE && nrel > 0 {
            let reloff = sec_reloffs[si]
            if reloff + nrel * 8 > len { return false }
            var has_addend = false
            var addend_addr = 0
            var addend_val = 0
            var has_sub = false
            var sub_addr = 0
            var sub_sym = -1
            var ri = 0
            while ri < nrel {
                let rp = off + reloff + ri * 8
                let r_addr = src_buf.read_u32_le(rp)
                // Skip scattered relocations (bit 31 set, never used in 64-bit Mach-O)
                if (r_addr & 0x80000000) != 0 { return false }
                let r_word = src_buf.read_u32_le(rp + 4)
                let r_sym = r_word & 0x00FFFFFF
                let r_pcrel = (r_word >> 24) & 1
                let r_len = (r_word >> 25) & 3
                let r_ext = (r_word >> 27) & 1
                let r_type = (r_word >> 28) & 0x0F

                if is_arm64 && r_type == ARM64_RELOC_ADDEND {
                    // 24-bit signed immediate stored in r_symbolnum, modifies immediately following reloc
                    addend_val = if (r_sym & 0x800000) != 0 { r_sym - 0x1000000 } else { r_sym }
                    addend_addr = r_addr
                    has_addend = true
                    ri += 1
                    continue
                }
                if (is_arm64 && r_type == ARM64_RELOC_SUBTRACTOR) ||
                   (!is_arm64 && r_type == X86_64_RELOC_SUBTRACTOR)
                {
                    if r_ext == 0 || r_sym < 0 || r_sym >= nsyms { return false }
                    sub_sym = sym_start + r_sym
                    sub_addr = r_addr
                    has_sub = true
                    ri += 1
                    continue
                }

                var flat_sym = r_sym
                if r_ext != 0 {
                    if r_sym < 0 || r_sym >= nsyms { return false }
                    flat_sym = sym_start + r_sym
                } else {
                    if r_sym <= 0 || r_sym >= total_secs { return false }
                }

                let cur_addend = if has_addend && addend_addr == r_addr { addend_val } else { 0 }
                let cur_sub = if has_sub && sub_addr == r_addr { sub_sym } else { -1 }
                has_addend = false
                has_sub = false

                out.rel_obj.push(obj_id)
                out.rel_sec.push(fsec)
                out.rel_off.push(r_addr)
                out.rel_sym.push(flat_sym)
                out.rel_extern.push(r_ext)
                out.rel_pcrel.push(r_pcrel)
                out.rel_len.push(r_len)
                out.rel_type.push(r_type)
                out.rel_addend.push(cur_addend)
                out.rel_sub_sym.push(cur_sub)
                ri += 1
            }
        }
        si += 1
    }
    true
}

/// Resolves Mach-O 64-bit `.o` objects (unconditionally) and GNU/BSD `ar` `.a`
/// archives (selectively extracted by fixpoint symbol resolution) against
/// `seed_undefs` and `grace_exports` (both using Mach-O `_`-prefixed names).
pub fn macho_resolve_static_blobs(
    static_data: Bytes,
    static_offs: Vec[i64],
    static_lens: Vec[i64],
    seed_undefs: StrVec,
    grace_exports: StrVec,
    cpu_type: i64,
) -> MachoStaticSet {
    let nblobs = static_offs.len()
    if nblobs == 0 { return macho_static_set_empty(true) }

    var out = macho_static_set_empty(true)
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
        if macho_span_is_obj(static_data, boff, blen, cpu_type) {
            if !mo_append_obj(mut out, static_data, boff, blen, cpu_type, mut undef_wl) {
                return macho_static_set_empty(false)
            }
        } else if elf_span_is_archive(static_data, boff, blen) {
            let first_m = ar_member_offs.len()
            if !mo_ar_scan_members(static_data, boff, blen, cpu_type, mut ar_member_offs, mut ar_member_lens) {
                return macho_static_set_empty(false)
            }
            var mi = first_m
            while mi < ar_member_offs.len() {
                if !mo_index_ar_member_defs(
                    static_data, ar_member_offs[mi], ar_member_lens[mi],
                    cpu_type, mi, mut ar_sym_member, mut ar_sym_strong,
                ) {
                    return macho_static_set_empty(false)
                }
                mi += 1
            }
        } else {
            return macho_static_set_empty(false)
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
                if !mo_append_obj(mut out, static_data, ar_member_offs[mid], ar_member_lens[mid], cpu_type, mut undef_wl) {
                    return macho_static_set_empty(false)
                }
            }
        }
    }

    out
}
