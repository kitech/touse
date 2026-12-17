module dwarf

import os

const probe_src = '
#include <stddef.h>
struct point { int x; int y; };
struct rec {
	char tag;
	long id;
	struct point pt;
	unsigned flags : 3;
	unsigned mode : 5;
	union { int i; float f; } u;
	int arr[4];
};
union value { int i; double d; char bytes[8]; };
struct bits { unsigned a : 3; unsigned b : 5; };
struct opaque;
enum color { RED = 1, GREEN = 2, BLUE = 7 };
typedef int t1;
typedef t1 t2;
const int ci = 1;
volatile int vi;
int md[2][3];
struct opaque *opaque_ptr;
int (*fp)(int, char *);
int global_counter;
struct rec global_rec;
struct point global_point;
struct bits global_bits;
union value global_value;
enum color global_color;
t2 global_t2;
int add(int a, int b) { return a + b; }
'

fn compile_probe(cc_path string, cc_name string) !string {
	dir := os.join_path(os.temp_dir(), 'dwarf-test-${os.getpid()}-${cc_name}')
	os.mkdir_all(dir)!
	cfile := os.join_path(dir, 'probe.c')
	obj := os.join_path(dir, 'probe.o')
	os.write_file(cfile, probe_src)!
	args := if cc_name == 'tcc' {
		['-gdwarf', '-c', '-o', obj, cfile]
	} else {
		['-g', '-O0', '-c', '-o', obj, cfile]
	}
	mut p := os.new_process(cc_path)
	p.set_args(args)
	p.set_redirect_stdio()
	p.run()
	p.wait()
	if p.code != 0 {
		return error('${cc_name} failed: ${p.stderr_slurp()}')
	}
	return obj
}

fn find_by_name(d &Dwarf, die u64, tag string, name string) ?u64 {
	if (d.tag(die) or { '' }) == tag && d.name(die) == name {
		return die
	}
	for c in d.children(die) or { []u64{} } {
		if r := find_by_name(d, c, tag, name) {
			return r
		}
	}
	return none
}

fn find_any(d &Dwarf, tag string, name string) ?u64 {
	units := d.units() or { []Unit{} }
	for u in units {
		if r := find_by_name(d, u.die, tag, name) {
			return r
		}
	}
	return none
}

fn field_offset(t Type, name string) i64 {
	for f in t.fields {
		if f.name == name {
			return f.offset
		}
	}
	return -1
}

fn field_by_name(t Type, name string) ?Field {
	for f in t.fields {
		if f.name == name {
			return f
		}
	}
	return none
}

fn test_struct_layout() {
	for cc_name in ['gcc', 'clang', 'tcc'] {
		cc_path := os.find_abs_path_of_executable(cc_name) or { continue }
		obj := compile_probe(cc_path, cc_name) or { panic('${cc_name}: ${err}') }
		mut d := open(obj) or { panic('${cc_name}: ${err}') }
		units := d.units() or { panic('${cc_name}: ${err}') }
		assert units.len > 0

		// tagged struct
		rec_die := find_any(d, 'DW_TAG_structure_type', 'rec') or {
			panic('${cc_name}: struct rec not found')
		}
		t := d.type_of(rec_die) or { panic('${cc_name}: ${err}') }
		assert t.kind == 'struct'
		assert t.size == 48, '${cc_name}: rec size ${t.size}'
		assert field_offset(t, 'tag') == 0
		assert field_offset(t, 'id') == 8
		assert field_offset(t, 'pt') == 16
		assert field_offset(t, 'u') == 28
		assert field_offset(t, 'arr') == 32

		pt_die := find_any(d, 'DW_TAG_structure_type', 'point') or {
			panic('${cc_name}: struct point not found')
		}
		pt := d.type_of(pt_die) or { panic(err) }
		assert pt.size == 8
		assert field_offset(pt, 'y') == 4

		// union: every member starts at 0, size is the largest member
		un_die := find_any(d, 'DW_TAG_union_type', 'value') or {
			panic('${cc_name}: union value not found')
		}
		un := d.type_of(un_die) or { panic(err) }
		assert un.kind == 'union'
		assert un.size == 8
		for f in un.fields {
			assert f.offset == 0
		}

		// bitfields
		bf_die := find_any(d, 'DW_TAG_structure_type', 'bits') or {
			panic('${cc_name}: struct bits not found')
		}
		bf := d.type_of(bf_die) or { panic(err) }
		a := field_by_name(bf, 'a') or { panic('${cc_name}: bitfield a') }
		bb := field_by_name(bf, 'b') or { panic('${cc_name}: bitfield b') }
		assert a.bit_size == 3
		assert bb.bit_size == 5

		// enum
		enum_die := find_any(d, 'DW_TAG_enumeration_type', 'color') or {
			panic('${cc_name}: enum color not found')
		}
		et := d.type_of(enum_die) or { panic(err) }
		assert et.kind == 'enum'
		assert et.items.len == 3
		mut blue := i64(0)
		for it in et.items {
			if it.name == 'BLUE' {
				blue = it.value
			}
		}
		assert blue == 7

		// typedef chain: t2 -> ... -> int
		t2_die := find_any(d, 'DW_TAG_typedef', 't2') or { panic('${cc_name}: typedef t2') }
		t2 := d.type_of(t2_die) or { panic(err) }
		assert t2.kind == 'typedef'
		assert t2.base != 0
		mut cur := t2
		mut depth := 0
		for cur.kind != 'base' && depth < 8 {
			assert cur.base != 0
			cur = d.type_of(cur.base) or { panic(err) }
			depth++
		}
		assert cur.kind == 'base'

		// const qualifier through a variable (some compilers drop it)
		ci_var := find_any(d, 'DW_TAG_variable', 'ci') or { panic('${cc_name}: variable ci') }
		ci_off := d.type_ref(ci_var) or { panic('${cc_name}: ci type') }
		ci := d.type_of(ci_off) or { panic(err) }
		assert ci.kind in ['qualifier', 'base']
		if ci.kind == 'qualifier' {
			assert ci.base != 0
			assert (d.type_of(ci.base) or { panic(err) }).kind == 'base'
		}

		// multi-dimensional array
		md_var := find_any(d, 'DW_TAG_variable', 'md') or { panic('${cc_name}: variable md') }
		md_off := d.type_ref(md_var) or { panic('${cc_name}: md type') }
		md := d.type_of(md_off) or { panic(err) }
		assert md.kind == 'array'
		assert md.count == 6

		// incomplete struct behind a pointer
		op_var := find_any(d, 'DW_TAG_variable', 'opaque_ptr') or {
			panic('${cc_name}: variable opaque_ptr')
		}
		op_off := d.type_ref(op_var) or { panic('${cc_name}: opaque_ptr type') }
		op_ptr := d.type_of(op_off) or { panic(err) }
		assert op_ptr.kind == 'pointer'
		assert op_ptr.base != 0
		op := d.type_of(op_ptr.base) or { panic(err) }
		assert op.kind == 'struct'
		assert op.size == 0

		// function pointer
		fp_var := find_any(d, 'DW_TAG_variable', 'fp') or { panic('${cc_name}: variable fp') }
		fp_off := d.type_ref(fp_var) or { panic('${cc_name}: fp type') }
		fp_ptr := d.type_of(fp_off) or { panic(err) }
		assert fp_ptr.kind == 'pointer'
		fp_fn := d.type_of(fp_ptr.base) or { panic(err) }
		assert fp_fn.kind == 'function'
		assert fp_fn.params.len == 2
		assert fp_fn.result != 0

		d.close()
	}
}
