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
enum color { RED = 1, GREEN = 2, BLUE = 7 };
typedef unsigned long ulong_t;
int global_counter;
struct rec global_rec;
struct point global_point;
enum color global_color;
ulong_t global_ulong;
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

fn field_offset(t Type, name string) i64 {
	for f in t.fields {
		if f.name == name {
			return f.offset
		}
	}
	return -1
}

fn test_struct_layout() {
	for cc_name in ['gcc', 'clang', 'tcc'] {
		cc_path := os.find_abs_path_of_executable(cc_name) or { continue }
		obj := compile_probe(cc_path, cc_name) or { panic('${cc_name}: ${err}') }
		mut d := open(obj) or { panic('${cc_name}: ${err}') }
		units := d.units() or { panic('${cc_name}: ${err}') }
		assert units.len > 0
		mut rec_die := u64(0)
		for u in units {
			if r := find_by_name(d, u.die, 'DW_TAG_structure_type', 'rec') {
				rec_die = r
				break
			}
		}
		assert rec_die != 0, '${cc_name}: struct rec not found'
		t := d.type_of(rec_die) or { panic('${cc_name}: ${err}') }
		assert t.kind == 'struct'
		assert t.size == 48, '${cc_name}: rec size ${t.size}'
		assert field_offset(t, 'tag') == 0
		assert field_offset(t, 'id') == 8
		assert field_offset(t, 'pt') == 16
		assert field_offset(t, 'u') == 28
		assert field_offset(t, 'arr') == 32

		mut pt_die := u64(0)
		for u in units {
			if r := find_by_name(d, u.die, 'DW_TAG_structure_type', 'point') {
				pt_die = r
				break
			}
		}
		assert pt_die != 0
		pt := d.type_of(pt_die) or { panic(err) }
		assert pt.size == 8
		assert field_offset(pt, 'y') == 4

		mut enum_die := u64(0)
		for u in units {
			if r := find_by_name(d, u.die, 'DW_TAG_enumeration_type', 'color') {
				enum_die = r
				break
			}
		}
		assert enum_die != 0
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
		d.close()
	}
}
