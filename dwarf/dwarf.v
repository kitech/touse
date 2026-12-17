module dwarf

import os

#pkgconfig libdwarf
#include <dwarf.h>
#include <libdwarf.h>
#include <stdint.h>

c99 {
// Thin C shims around libdwarf. They use only void* handles and plain scalar
// out parameters so the V declarations match these definitions exactly.

// Silent handler: tcc emits a few attributes with forms libdwarf rejects.
void vbi_dwarf_errhand(Dwarf_Error err, Dwarf_Ptr arg) {
	(void)err;
	(void)arg;
}

int vbi_dwarf_open(char *path, void *dbg_out) {
	Dwarf_Debug dbg = 0;
	int rv = dwarf_init_path(path, NULL, 0, DW_GROUPNUMBER_ANY, vbi_dwarf_errhand, NULL, &dbg, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Debug *)dbg_out = dbg;
	return rv;
}

void vbi_dwarf_close(void *dbg) {
	if (dbg) dwarf_finish((Dwarf_Debug)dbg);
}

void vbi_dwarf_free_die(void *dbg, void *p) {
	if (dbg && p) dwarf_dealloc((Dwarf_Debug)dbg, p, DW_DLA_DIE);
}

void vbi_dwarf_free_attr(void *dbg, void *p) {
	if (dbg && p) dwarf_dealloc((Dwarf_Debug)dbg, p, DW_DLA_ATTR);
}

int vbi_dwarf_next_cu(void *dbg, void *die_out) {
	Dwarf_Unsigned cu_header_length = 0, abbrev_offset = 0, typeoffset = 0, next_cu_offset = 0;
	Dwarf_Half version = 0, address_size = 0, length_size = 0, extension_size = 0, header_cu_type = 0;
	Dwarf_Sig8 sig = {{0}};
	Dwarf_Die cu_die = 0;
	int rv = dwarf_next_cu_header_d((Dwarf_Debug)dbg, 1, &cu_header_length, &version,
		&abbrev_offset, &address_size, &length_size, &extension_size, &sig,
		&typeoffset, &next_cu_offset, &header_cu_type, NULL);
	if (rv != DW_DLV_OK) return rv;
	rv = dwarf_siblingof_b((Dwarf_Debug)dbg, NULL, 1, &cu_die, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Die *)die_out = cu_die;
	return rv;
}

int vbi_dwarf_child(void *die, void *child_out) {
	Dwarf_Die child = 0;
	int rv = dwarf_child((Dwarf_Die)die, &child, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Die *)child_out = child;
	return rv;
}

int vbi_dwarf_sibling(void *dbg, void *die, void *sib_out) {
	Dwarf_Die sib = 0;
	int rv = dwarf_siblingof_b((Dwarf_Debug)dbg, (Dwarf_Die)die, 1, &sib, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Die *)sib_out = sib;
	return rv;
}

int vbi_dwarf_tag(void *die, void *tag_out) {
	Dwarf_Half tag = 0;
	int rv = dwarf_tag((Dwarf_Die)die, &tag, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Half *)tag_out = tag;
	return rv;
}

int vbi_dwarf_offset(void *die, void *off_out) {
	Dwarf_Off off = 0;
	int rv = dwarf_dieoffset((Dwarf_Die)die, &off, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Off *)off_out = off;
	return rv;
}

int vbi_dwarf_name(void *die, void *name_out) {
	char *name = 0;
	int rv = dwarf_diename((Dwarf_Die)die, &name, NULL);
	if (rv == DW_DLV_OK) *(char **)name_out = name;
	return rv;
}

int vbi_dwarf_attr(void *die, int attrnum, void *attr_out) {
	Dwarf_Attribute attr = 0;
	int rv = dwarf_attr((Dwarf_Die)die, (Dwarf_Half)attrnum, &attr, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Attribute *)attr_out = attr;
	return rv;
}

int vbi_dwarf_formstring(void *attr, void *str_out) {
	char *s = 0;
	int rv = dwarf_formstring((Dwarf_Attribute)attr, &s, NULL);
	if (rv == DW_DLV_OK) *(char **)str_out = s;
	return rv;
}

int vbi_dwarf_formudata(void *attr, void *val_out) {
	Dwarf_Unsigned val = 0;
	int rv = dwarf_formudata((Dwarf_Attribute)attr, &val, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Unsigned *)val_out = val;
	return rv;
}

int vbi_dwarf_formsdata(void *attr, void *val_out) {
	Dwarf_Signed val = 0;
	int rv = dwarf_formsdata((Dwarf_Attribute)attr, &val, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Signed *)val_out = val;
	return rv;
}

int vbi_dwarf_global_formref(void *attr, void *off_out) {
	Dwarf_Off off = 0;
	int rv = dwarf_global_formref((Dwarf_Attribute)attr, &off, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Off *)off_out = off;
	return rv;
}

int vbi_dwarf_bytesize(void *die, void *size_out) {
	Dwarf_Unsigned size = 0;
	int rv = dwarf_bytesize((Dwarf_Die)die, &size, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Unsigned *)size_out = size;
	return rv;
}

int vbi_dwarf_bitsize(void *die, void *size_out) {
	Dwarf_Unsigned size = 0;
	int rv = dwarf_bitsize((Dwarf_Die)die, &size, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Unsigned *)size_out = size;
	return rv;
}

int vbi_dwarf_bitoffset(void *die, void *off_out) {
	Dwarf_Half attrnum = 0;
	Dwarf_Unsigned off = 0;
	int rv = dwarf_bitoffset((Dwarf_Die)die, &attrnum, &off, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Unsigned *)off_out = off;
	return rv;
}

int vbi_dwarf_offdie(void *dbg, uint64_t off, void *die_out) {
	Dwarf_Die die = 0;
	int rv = dwarf_offdie_b((Dwarf_Debug)dbg, (Dwarf_Off)off, 1, &die, NULL);
	if (rv == DW_DLV_OK) *(Dwarf_Die *)die_out = die;
	return rv;
}

// vbi_dwarf_exprloc_offset decodes a member location like DW_OP_plus_uconst N.
int vbi_dwarf_exprloc_offset(void *attr, void *off_out) {
	Dwarf_Unsigned len = 0;
	Dwarf_Ptr block = 0;
	int rv = dwarf_formexprloc((Dwarf_Attribute)attr, &len, &block, NULL);
	if (rv != DW_DLV_OK) return rv;
	unsigned char *p = (unsigned char *)block;
	if (len >= 2 && p[0] == DW_OP_plus_uconst) {
		Dwarf_Unsigned v = 0;
		int shift = 0;
		unsigned i = 1;
		while (i < len) {
			v |= (Dwarf_Unsigned)(p[i] & 0x7f) << shift;
			shift += 7;
			if (!(p[i] & 0x80)) break;
			i++;
		}
		*(Dwarf_Unsigned *)off_out = v;
		return DW_DLV_OK;
	}
	return DW_DLV_ERROR;
}

char *vbi_tag_name(uint32_t tag) {
	const char *s = 0;
	if (dwarf_get_TAG_name(tag, &s) != DW_DLV_OK) return "";
	return (char *)s;
}

char *vbi_at_name(uint32_t at) {
	const char *s = 0;
	if (dwarf_get_AT_name(at, &s) != DW_DLV_OK) return "";
	return (char *)s;
}
}

// Dwarf wraps one libdwarf handle for a single object file.
pub struct Dwarf {
pub mut:
	path string
mut:
	dbg      voidptr
	units_c  []Unit
	units_ok bool
}

pub fn open(path string) !&Dwarf {
	if !os.exists(path) {
		return error('no such file: ${path}')
	}
	mut dbg := voidptr(0)
	rv := C.vbi_dwarf_open(path.str, voidptr(&dbg))
	if rv != 0 || dbg == voidptr(0) {
		return error('cannot open DWARF in ${path} (libdwarf ${rv})')
	}
	return &Dwarf{
		path: path
		dbg:  dbg
	}
}

pub fn (d &Dwarf) close() {
	if d.dbg != voidptr(0) {
		C.vbi_dwarf_close(d.dbg)
	}
	d.dbg = voidptr(0)
}

// units walks every compilation unit once and caches the result.
pub fn (d &Dwarf) units() ![]Unit {
	if d.units_ok {
		return d.units_c.clone()
	}
	mut out := []Unit{}
	for {
		mut die := voidptr(0)
		rv := C.vbi_dwarf_next_cu(d.dbg, voidptr(&die))
		if rv == -1 {
			break
		}
		if rv != 0 {
			return error('libdwarf next_cu failed (${rv})')
		}
		off := d.die_offset(die) or { u64(0) }
		out << Unit{
			offset: off
			die:    off
			name:   d.name_of(die)
		}
		C.vbi_dwarf_free_die(d.dbg, die)
	}
	d.units_c = out
	d.units_ok = true
	return out.clone()
}

pub fn (d &Dwarf) unit_die(u Unit) !u64 {
	died := d.die_at(u.die)!
	C.vbi_dwarf_free_die(d.dbg, died)
	return u.die
}

fn (d &Dwarf) die_at(off u64) !voidptr {
	mut die := voidptr(0)
	rv := C.vbi_dwarf_offdie(d.dbg, off, voidptr(&die))
	if rv != 0 || die == voidptr(0) {
		return error('no DIE at offset ${off}')
	}
	return die
}

fn (d &Dwarf) die_offset(die voidptr) ?u64 {
	mut off := u64(0)
	rv := C.vbi_dwarf_offset(die, voidptr(&off))
	if rv != 0 {
		return none
	}
	return off
}

fn (d &Dwarf) name_of(die voidptr) string {
	mut name := charptr(nil)
	rv := C.vbi_dwarf_name(die, voidptr(&name))
	if rv != 0 || name == charptr(nil) {
		return ''
	}
	return unsafe { cstring_to_vstring(name) }
}

pub fn (d &Dwarf) name(die u64) string {
	died := d.die_at(die) or { return '' }
	defer {
		C.vbi_dwarf_free_die(d.dbg, died)
	}
	return d.name_of(died)
}

pub fn (d &Dwarf) tag_num(die u64) !u16 {
	died := d.die_at(die)!
	defer {
		C.vbi_dwarf_free_die(d.dbg, died)
	}
	mut tag := u16(0)
	rv := C.vbi_dwarf_tag(died, voidptr(&tag))
	if rv != 0 {
		return error('cannot read tag of DIE ${die}')
	}
	return tag
}

pub fn (d &Dwarf) tag(die u64) !string {
	t := d.tag_num(die)!
	return unsafe { cstring_to_vstring(C.vbi_tag_name(u32(t))) }
}

pub fn (d &Dwarf) children(die u64) ![]u64 {
	parent := d.die_at(die)!
	defer {
		C.vbi_dwarf_free_die(d.dbg, parent)
	}
	mut out := []u64{}
	mut child := voidptr(0)
	rv := C.vbi_dwarf_child(parent, voidptr(&child))
	if rv == -1 {
		return out
	}
	if rv != 0 {
		return error('cannot read children of DIE ${die}')
	}
	for child != voidptr(0) {
		if off := d.die_offset(child) {
			out << off
		}
		mut sib := voidptr(0)
		rv2 := C.vbi_dwarf_sibling(d.dbg, child, voidptr(&sib))
		C.vbi_dwarf_free_die(d.dbg, child)
		if rv2 != 0 {
			break
		}
		child = sib
	}
	return out
}

fn (d &Dwarf) get_attr(die u64, attr int) ?voidptr {
	died := d.die_at(die) or { return none }
	mut at := voidptr(0)
	rv := C.vbi_dwarf_attr(died, attr, voidptr(&at))
	if rv != 0 || at == voidptr(0) {
		return none
	}
	return at
}

pub fn (d &Dwarf) attr_str(die u64, attr int) ?string {
	at := d.get_attr(die, attr) or { return none }
	defer {
		C.vbi_dwarf_free_attr(d.dbg, at)
	}
	mut s := charptr(nil)
	rv := C.vbi_dwarf_formstring(at, voidptr(&s))
	if rv != 0 || s == charptr(nil) {
		return none
	}
	return unsafe { cstring_to_vstring(s) }
}

pub fn (d &Dwarf) attr_u64(die u64, attr int) ?u64 {
	at := d.get_attr(die, attr) or { return none }
	defer {
		C.vbi_dwarf_free_attr(d.dbg, at)
	}
	mut v := u64(0)
	rv := C.vbi_dwarf_formudata(at, voidptr(&v))
	if rv != 0 {
		return none
	}
	return v
}

pub fn (d &Dwarf) attr_i64(die u64, attr int) ?i64 {
	at := d.get_attr(die, attr) or { return none }
	defer {
		C.vbi_dwarf_free_attr(d.dbg, at)
	}
	mut v := i64(0)
	rv := C.vbi_dwarf_formsdata(at, voidptr(&v))
	if rv != 0 {
		return none
	}
	return v
}

pub fn (d &Dwarf) type_ref(die u64) ?u64 {
	at := d.get_attr(die, at_type) or { return none }
	defer {
		C.vbi_dwarf_free_attr(d.dbg, at)
	}
	mut off := u64(0)
	rv := C.vbi_dwarf_global_formref(at, voidptr(&off))
	if rv != 0 {
		return none
	}
	return off
}

fn (d &Dwarf) bytesize(die u64) ?u64 {
	died := d.die_at(die) or { return none }
	defer {
		C.vbi_dwarf_free_die(d.dbg, died)
	}
	mut v := u64(0)
	rv := C.vbi_dwarf_bytesize(died, voidptr(&v))
	if rv != 0 {
		return none
	}
	return v
}

fn (d &Dwarf) bitsize(die u64) ?u64 {
	died := d.die_at(die) or { return none }
	defer {
		C.vbi_dwarf_free_die(d.dbg, died)
	}
	mut v := u64(0)
	rv := C.vbi_dwarf_bitsize(died, voidptr(&v))
	if rv != 0 {
		return none
	}
	return v
}

fn (d &Dwarf) bitoffset(die u64) ?u64 {
	died := d.die_at(die) or { return none }
	defer {
		C.vbi_dwarf_free_die(d.dbg, died)
	}
	mut v := u64(0)
	rv := C.vbi_dwarf_bitoffset(died, voidptr(&v))
	if rv != 0 {
		return none
	}
	return v
}

fn (d &Dwarf) member_offset(die u64) ?u64 {
	if v := d.attr_u64(die, at_data_member_location) {
		return v
	}
	at := d.get_attr(die, at_data_member_location) or { return none }
	defer {
		C.vbi_dwarf_free_attr(d.dbg, at)
	}
	mut off := u64(0)
	if C.vbi_dwarf_exprloc_offset(at, voidptr(&off)) != 0 {
		return none
	}
	return off
}

fn align_of(fields []Field) i64 {
	mut a := i64(1)
	for f in fields {
		mut fa := f.typ.align
		if fa <= 0 {
			fa = if f.typ.size > 0 && f.typ.size <= 8 { f.typ.size } else { 1 }
		}
		if fa > a {
			a = fa
		}
	}
	return a
}

// type_of resolves one DIE into the language-neutral Type model.
pub fn (d &Dwarf) type_of(die u64) !Type {
	tag := d.tag(die)!
	mut t := Type{
		name: d.name(die)
	}
	match tag {
		'DW_TAG_base_type' {
			t.kind = 'base'
			t.size = i64(d.attr_u64(die, at_byte_size) or { 0 })
			t.align = if t.size > 8 { 8 } else { t.size }
			enc := int(d.attr_u64(die, at_encoding) or { 0 })
			t.encoding = encoding_name(enc)
			t.signed = enc in [4, 5, 6]
		}
		'DW_TAG_pointer_type' {
			t.kind = 'pointer'
			t.size = i64(d.attr_u64(die, at_byte_size) or { 8 })
			t.align = t.size
			if r := d.type_ref(die) {
				t.base = r
			}
		}
		'DW_TAG_typedef' {
			t.kind = 'typedef'
			if r := d.type_ref(die) {
				t.base = r
				rt := d.type_of(r) or { Type{} }
				if t.size == 0 {
					t.size = rt.size
				}
				if t.align == 0 {
					t.align = rt.align
				}
			}
		}
		'DW_TAG_const_type', 'DW_TAG_volatile_type', 'DW_TAG_restrict_type' {
			t.kind = 'qualifier'
			t.name = match tag {
				'DW_TAG_const_type' { 'const' }
				'DW_TAG_volatile_type' { 'volatile' }
				else { 'restrict' }
			}
			if r := d.type_ref(die) {
				t.base = r
				rt := d.type_of(r) or { Type{} }
				if t.size == 0 {
					t.size = rt.size
				}
				if t.align == 0 {
					t.align = rt.align
				}
			}
		}
		'DW_TAG_structure_type', 'DW_TAG_class_type' {
			t.kind = 'struct'
			t.size = i64(d.bytesize(die) or { d.attr_u64(die, at_byte_size) or { 0 } })
			t.fields = d.members(die)!
			t.align = align_of(t.fields)
		}
		'DW_TAG_union_type' {
			t.kind = 'union'
			t.size = i64(d.bytesize(die) or { d.attr_u64(die, at_byte_size) or { 0 } })
			t.fields = d.members(die)!
			t.align = align_of(t.fields)
		}
		'DW_TAG_enumeration_type' {
			t.kind = 'enum'
			t.size = i64(d.attr_u64(die, at_byte_size) or { 4 })
			t.align = if t.size > 8 { 8 } else { t.size }
			for c in d.children(die)! {
				if d.tag(c) or { '' } != 'DW_TAG_enumerator' {
					continue
				}
				val := d.attr_i64(c, at_const_value) or {
					i64(d.attr_u64(c, at_const_value) or { 0 })
				}
				t.items << EnumItem{
					name:  d.name(c)
					value: val
				}
			}
		}
		'DW_TAG_array_type' {
			t.kind = 'array'
			if r := d.type_ref(die) {
				t.elem = r
			}
			mut count := i64(-1)
			for c in d.children(die)! {
				if d.tag(c) or { '' } != 'DW_TAG_subrange_type' {
					continue
				}
				mut dim := i64(0)
				if n := d.attr_u64(c, at_count) {
					dim = i64(n)
				} else if ub := d.attr_u64(c, at_upper_bound) {
					lb := d.attr_u64(c, at_lower_bound) or { 0 }
					dim = i64(ub - lb + 1)
				}
				if dim > 0 {
					count = if count < 0 { dim } else { count * dim }
				}
			}
			t.count = count
			if t.elem != 0 {
				et := d.type_of(t.elem) or { Type{} }
				t.align = et.align
				if t.size == 0 && t.count > 0 {
					t.size = et.size * t.count
				}
			}
		}
		'DW_TAG_subroutine_type' {
			t.kind = 'function'
			if r := d.type_ref(die) {
				t.result = r
			}
			for c in d.children(die)! {
				if d.tag(c) or { '' } != 'DW_TAG_formal_parameter' {
					continue
				}
				mut p := Param{
					name: d.name(c)
				}
				if r := d.type_ref(c) {
					p.type_id = r
				}
				t.params << p
			}
		}
		else {
			t.kind = 'incomplete'
		}
	}
	return t
}

fn (d &Dwarf) members(die u64) ![]Field {
	mut fields := []Field{}
	for c in d.children(die)! {
		if d.tag(c) or { '' } != 'DW_TAG_member' {
			continue
		}
		mut f := Field{
			name:       d.name(c)
			size:       i64(d.bytesize(c) or { d.attr_u64(c, at_byte_size) or { 0 } })
			bit_size:   i64(d.bitsize(c) or { 0 })
			bit_offset: i64(d.bitoffset(c) or { 0 })
		}
		f.offset = i64(d.member_offset(c) or { 0 })
		if r := d.type_ref(c) {
			f.type_off = r
			f.typ = d.type_of(r) or { Type{} }
		}
		fields << f
	}
	return fields
}
