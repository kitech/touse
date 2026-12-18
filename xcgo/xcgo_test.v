module main

import os
import vcp.json

fn test_expand_rsp() {
	d := os.join_path(os.temp_dir(), 'xcgo-rsp-args-${os.getpid()}')
	os.mkdir_all(d) or { panic(err) }
	inner := os.join_path(d, 'inner.rsp')
	outer := os.join_path(d, 'outer.rsp')
	os.write_file(inner, '--package\ndemo\n') or { panic(err) }
	os.write_file(outer, '# comment\n\n--symbol\nputs\n--rsp\n${inner}\n--lang\nv,c\n') or {
		panic(err)
	}
	got := expand_rsp(['--out', 'x', '--rsp', outer, '--print-ir'], 0) or { panic(err) }
	assert got == ['--out', 'x', '--symbol', 'puts', '--package', 'demo', '--lang', 'v,c',
		'--print-ir']

	if _ := expand_rsp(['--rsp', os.join_path(d, 'missing.rsp')], 0) {
		assert false
	}

	loop := os.join_path(d, 'loop.rsp')
	os.write_file(loop, '--rsp\n${loop}\n') or { panic(err) }
	if _ := expand_rsp(['--rsp', loop], 0) {
		assert false
	} else {
		assert err.msg().contains('too deep')
	}
}

fn test_valid_ident() {
	assert valid_ident('demo')
	assert valid_ident('_x1')
	assert !valid_ident('')
	assert !valid_ident('1demo')
	assert !valid_ident('a-b')
	assert !valid_ident('a b')
}

fn test_ir_encode_keeps_abi_field_names() {
	ir := Ir{
		abi: Abi{
			os:   'linux'
			arch: 'amd64'
		}
	}
	text := json.encode(ir)
	assert text.contains('"os":"linux"')
	assert text.contains('"arch":"amd64"')
	assert text.contains('"int":4')
	assert text.contains('"ptr":8')
}

fn sample_ir() Ir {
	return Ir{
		abi:   Abi{
			os:   'linux'
			arch: 'amd64'
		}
		types: [
			IrType{
				id:       't1'
				kind:     'base'
				name:     'int'
				size:     4
				align:    4
				encoding: 'signed'
			},
			IrType{
				id:    't2'
				kind:  'struct'
				name:  'stat'
				size:  144
				align: 8
			},
			IrType{
				id:     't3'
				kind:   'function'
				params: [
					IrParam{
						name:    'p0'
						type_id: 't1'
					},
				]
				result: 't1'
			},
			IrType{
				id:    't5'
				kind:  'enum'
				name:  'color'
				size:  4
				items: [
					IrEnumItem{
						name:  'RED'
						value: 1
					},
					IrEnumItem{
						name:  'BLUE'
						value: 7
					},
				]
			},
		]
		functions: [
			IrFunction{
				name:    'puts'
				cname:   'puts'
				type_id: 't3'
			},
		]
		variables: [
			IrVariable{
				name:    'errno'
				cname:   'errno'
				type_id: 't1'
			},
		]
		constants: [
			IrConstant{
				name:  'O_RDONLY'
				kind:  'int'
				value: '0'
			},
		]
	}
}

fn test_build_ir_end_to_end() {
	os.find_abs_path_of_executable('cc') or { return }
	d := os.join_path(os.temp_dir(), 'xcgo-e2e-${os.getpid()}')
	os.mkdir_all(d) or { panic(err) }
	hdr := os.join_path(d, 'e2e.h')
	os.write_file(hdr, 'struct e2e { int a; long b; };\nenum e2e_color { E2E_RED = 3 };\nextern int e2e_global;\n#define E2E_MAGIC 42\nint e2e_add(int x, int y);\n') or {
		panic(err)
	}
	spec := InputSpec{
		preamble: '#include "${hdr}"'
		symbols:  ['struct e2e', 'e2e_add', 'e2e_global', 'E2E_MAGIC']
		package:  'demo'
	}
	work := os.join_path(d, 'work')
	ir := build_ir(spec, work, false, false) or { panic(err) }
	assert ir.functions.len == 1
	assert ir.functions[0].name == 'e2e_add'
	assert ir.variables.len == 1
	assert ir.variables[0].name == 'e2e_global'
	assert ir.constants.len == 1
	assert ir.constants[0].value == '42'
	mut found := false
	for t in ir.types {
		if t.kind == 'struct' && t.name == 'e2e' {
			found = true
			assert t.size == 16
		}
	}
	assert found
}

fn test_function_pointer_param() {
	ir := Ir{
		abi:   Abi{}
		types: [
			IrType{
				id:       't1'
				kind:     'base'
				name:     'int'
				size:     4
				align:    4
				encoding: 'signed'
			},
			IrType{
				id:     't2'
				kind:   'function'
				params: [
					IrParam{
						name:    'p0'
						type_id: 't1'
					},
				]
				result: 't1'
			},
			IrType{
				id:   't3'
				kind: 'pointer'
				base: 't2'
				size: 8
				align: 8
			},
			IrType{
				id:     't4'
				kind:   'function'
				params: [
					IrParam{
						name:    'cb'
						type_id: 't3'
					},
				]
				result: 't1'
			},
		]
		functions: [
			IrFunction{
				name:    'apply'
				cname:   'apply'
				type_id: 't4'
			},
		]
	}
	d := os.join_path(os.temp_dir(), 'xcgo-fnptr-${os.getpid()}')
	spec := InputSpec{
		preamble: '#include <stdio.h>'
		package:  'demo'
	}
	opts := GenOptions{
		out_dir:  d
		package_: 'demo'
	}
	cfiles := gen_c(ir, spec, opts) or { panic(err) }
	ctxt := os.read_file(cfiles[0]) or { panic(err) }
	assert ctxt.contains('int xcgo_apply(int (*p0)(int));')
	ztxt := os.read_file(gen_zig(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert ztxt.contains('*const fn (c_int) callconv(.c) c_int')
}

fn test_backends_output() {
	d := os.join_path(os.temp_dir(), 'xcgo-gen-${os.getpid()}')
	ir := sample_ir()
	spec := InputSpec{
		preamble: '#include <stdio.h>'
		package:  'demo'
	}
	opts := GenOptions{
		out_dir:  d
		package_: 'demo'
	}

	vpath := gen_v(ir, spec, opts) or { panic(err) }
	vtxt := os.read_file(vpath) or { panic(err) }
	assert vtxt.contains('struct C.stat {')
	assert vtxt.contains('fn C.puts(p0 int) int')
	assert vtxt.contains('pub const O_RDONLY = 0')
	assert vtxt.contains('pub const RED = 1')
	assert vtxt.contains('pub const BLUE = 7')
	// determinism
	assert (os.read_file(gen_v(ir, spec, opts) or { panic(err) }) or { panic(err) }) == vtxt

	cfiles := gen_c(ir, spec, opts) or { panic(err) }
	ctxt := os.read_file(cfiles[1]) or { panic(err) }
	assert ctxt.contains('int xcgo_puts(int p0)')

	zpath := gen_zig(ir, spec, opts) or { panic(err) }
	ztxt := os.read_file(zpath) or { panic(err) }
	assert ztxt.contains('pub extern fn puts(p0: c_int) c_int;')
	assert ztxt.contains('pub const RED: c_int = 1;')

	c3path := gen_c3(ir, spec, opts) or { panic(err) }
	c3txt := os.read_file(c3path) or { panic(err) }
	assert c3txt.contains('struct Stat {')
	assert c3txt.contains('extern fn int puts(int p0);')
	assert c3txt.contains('const int RED = 1;')
	assert c3txt.contains('const int BLUE = 7;')
	gtxt := os.read_file(gen_go(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert gtxt.contains('const RED = 1')
	assert gtxt.contains('const BLUE = 7')
}

fn test_name_collision() {
	mut names := NameSet{}
	names.claim('foo', 'function') or { panic(err) }
	if _ := names.claim('foo', 'type') {
		assert false
	} else {
		assert err.msg().contains('name collision')
	}
}

fn test_goose_output() {
	d := os.join_path(os.temp_dir(), 'xcgo-goose-${os.getpid()}')
	ir := sample_ir()
	spec := InputSpec{
		preamble: '#include <stdio.h>'
		package:  'demo'
	}
	opts := GenOptions{
		out_dir:  d
		package_: 'demo'
	}
	txt := os.read_file(gen_goose(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert txt.contains('extern fn puts(p0: i32) -> i32;')
	assert txt.contains('struct Stat {')
	assert txt.contains('const O_RDONLY = 0;')
	assert txt.contains('const RED = 1;')
	assert txt.contains('// errno: C global (Goose has no extern globals)')
}

fn test_goose_check_when_available() {
	goose := os.find_abs_path_of_executable('goose') or { return }
	d := os.join_path(os.temp_dir(), 'xcgo-goose-check-${os.getpid()}')
	ir := sample_ir()
	spec := InputSpec{
		preamble: '#include <stdio.h>'
		package:  'demo'
	}
	opts := GenOptions{
		out_dir:  d
		package_: 'demo'
	}
	path := gen_goose(ir, spec, opts) or { panic(err) }
	mut p := os.new_process(goose)
	p.set_args(['check', path])
	p.set_redirect_stdio()
	p.run()
	stderr := p.stderr_slurp()
	p.wait()
	code := p.code
	p.close()
	assert code == 0, stderr
}

fn test_prefix_names() {
	d := os.join_path(os.temp_dir(), 'xcgo-prefix-${os.getpid()}')
	ir := sample_ir()
	spec := InputSpec{
		preamble: '#include <stdio.h>'
		package:  'demo'
		prefix:   'x_'
	}
	opts := GenOptions{
		out_dir:  d
		package_: 'demo'
	}
	gtxt := os.read_file(gen_go(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert gtxt.contains('type x_stat = C.struct_stat')
	assert gtxt.contains('func x_puts(')
	assert gtxt.contains('func Get_x_errno()')
	assert gtxt.contains('const x_O_RDONLY = 0')
	vtxt := os.read_file(gen_v(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert vtxt.contains('pub const x_O_RDONLY = 0')
	ztxt := os.read_file(gen_zig(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert ztxt.contains('pub const x_O_RDONLY = 0;')
	assert ztxt.contains('pub const x_puts = puts;')
	c3txt := os.read_file(gen_c3(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert c3txt.contains('const int X_O_RDONLY = 0;')
}

fn test_go_variable_accessors() {
	d := os.join_path(os.temp_dir(), 'xcgo-go-test-${os.getpid()}')
	ir := Ir{
		abi:   Abi{}
		types: [
			IrType{
				id:       't1'
				kind:     'base'
				name:     'int'
				size:     4
				encoding: 'signed'
			},
			IrType{
				id:   't2'
				kind: 'struct'
				name: 'stat'
				size: 144
			},
		]
		variables: [
			IrVariable{
				name:    'errno'
				cname:   'errno'
				type_id: 't1'
			},
			IrVariable{
				name:    'g_stat'
				cname:   'g_stat'
				type_id: 't2'
			},
		]
	}
	spec := InputSpec{
		preamble: '#include <stdio.h>'
		package:  'demo'
	}
	path := gen_go(ir, spec, GenOptions{
		out_dir:  d
		package_: 'demo'
	}) or { panic(err) }
	text := os.read_file(path) or { panic(err) }
	assert text.contains('// errno is the C global `int errno`.')
	assert text.contains('func Get_errno() C.int')
	assert text.contains('func Set_errno(v C.int)')
	assert text.contains('func Get_g_stat() C.struct_stat')
	assert text.contains('func Set_g_stat(v C.struct_stat)')
}

fn test_parse_predefined_macros() {
	m := parse_predefined_macros('#define A 1\n#define SUM(a,b) ((a)+(b))\n#define EMPTY\n')
	assert m['A'].value == '1'
	assert !m['A'].func_like
	assert m['SUM'].func_like
	assert m['SUM'].name == 'SUM'
	assert m['EMPTY'].value == ''
}

fn test_static_flags() {
	d := os.join_path(os.temp_dir(), 'xcgo-static-${os.getpid()}')
	ir := Ir{
		abi:   Abi{}
		types: [
			IrType{
				id:       't1'
				kind:     'base'
				name:     'int'
				size:     4
				align:    4
				encoding: 'signed'
			},
			IrType{
				id:   't2'
				kind: 'function'
				result: 't1'
			},
		]
		functions: [
			IrFunction{
				name:      's_fn'
				cname:     's_fn'
				type_id:   't2'
				is_static: true
			},
		]
		variables: [
			IrVariable{
				name:      's_counter'
				cname:     's_counter'
				type_id:   't1'
				is_static: true
			},
		]
	}
	spec := InputSpec{
		preamble: '#include <stdio.h>'
		package:  'demo'
	}
	opts := GenOptions{
		out_dir:  d
		package_: 'demo'
	}
	gtxt := os.read_file(gen_go(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert gtxt.contains('// s_counter: static C global, cannot be referenced from Go')
	assert !gtxt.contains('func Get_s_counter')
	vtxt := os.read_file(gen_v(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert vtxt.contains('// s_counter: static C global (file-local), not bound')
	ztxt := os.read_file(gen_zig(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert ztxt.contains('// s_fn: static C function, not linkable from Zig')
	assert ztxt.contains('// s_counter: static C global, not linkable from Zig')
	c3txt := os.read_file(gen_c3(ir, spec, opts) or { panic(err) }) or { panic(err) }
	assert c3txt.contains('// s_fn: static C function, not linkable from C3')
}

fn test_c3_field_names() {
	names := c3_field_names([
		IrField{ name: 'module' },
		IrField{ name: 'a-b' },
		IrField{ name: '' },
	]) or { panic(err) }
	assert names[0] == 'module_'
	assert names[1] == 'a_b'
	assert names[2] == '_anon3'
	if _ := c3_field_names([IrField{ name: 'a-b' }, IrField{ name: 'a_b' }]) {
		assert false
	} else {
		assert err.msg().contains('collision')
	}
}

fn test_spec_validate() {	good := InputSpec{
		preamble: '#include <stdio.h>'
		symbols:  ['puts']
		package:  'demo'
	}
	good.validate() or { assert false }

	bad := InputSpec{
		symbols: ['puts']
		package: 'demo'
	}
	if _ := bad.validate() {
		assert false
	} else {
		assert err.msg().contains('preamble')
	}
}
