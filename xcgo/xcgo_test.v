module main

import os
import vcp.json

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
