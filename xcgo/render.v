module main

import os

pub struct GenOptions {
pub mut:
	out_dir  string
	package_ string
}

// generate dispatches the IR to every requested language backend.
pub fn generate(ir &Ir, spec &InputSpec) ![]string {
	mut files := []string{}
	opts := GenOptions{
		out_dir:  spec.out
		package_: spec.package
	}
	for lang in spec.langs {
		if lang == 'v' {
			files << gen_v(ir, spec, opts)!
		} else if lang == 'c' {
			files << gen_c(ir, spec, opts)!
		} else if lang == 'go' {
			files << gen_go(ir, spec, opts)!
		} else if lang == 'zig' {
			files << gen_zig(ir, spec, opts)!
		} else if lang == 'c3' {
			files << gen_c3(ir, spec, opts)!
		} else {
			return error('backend not implemented yet: ${lang}')
		}
	}
	return files
}

// planned_files lists the files a run would generate, without writing them.
pub fn planned_files(spec &InputSpec) []string {
	mut out := []string{}
	for lang in spec.langs {
		base := os.join_path(spec.out, lang)
		if lang == 'c' {
			out << os.join_path(base, '${spec.package}.h')
			out << os.join_path(base, '${spec.package}.c')
		} else {
			ext := match lang {
				'v' { 'v' }
				'go' { 'go' }
				'c3' { 'c3' }
				'zig' { 'zig' }
				else { 'txt' }
			}
			out << os.join_path(base, '${spec.package}.${ext}')
		}
	}
	return out
}

fn ir_type(ir &Ir, id string) ?IrType {	for t in ir.types {
		if t.id == id {
			return t
		}
	}
	return none
}

fn is_void(ir &Ir, id string) bool {
	if id == '' {
		return true
	}
	t := ir_type(ir, id) or { return false }
	return t.kind == 'base' && t.name == 'void'
}

// NameSet rejects two generated identifiers with the same name.
pub struct NameSet {
mut:
	used map[string]string
}

pub fn (mut s NameSet) claim(name string, what string) ! {
	if name == '' {
		return
	}
	if prev := s.used[name] {
		return error('name collision: ${name} (${prev} and ${what})')
	}
	s.used[name] = what
}

fn is_include_line(line string) bool {
	l := line.trim_space()
	return l.starts_with('#include') || l.starts_with('#flag') || l.starts_with('#pkgconfig')
}
