module main

import math
import touse.dwarf

// build_ir runs the probe compilations and converts DWARF into the IR.
pub fn build_ir(spec &InputSpec, workdir string, verbose bool, stats bool) !Ir {
	mut c := detect_compiler(spec.cc)!
	for f in spec.cflags {
		c.args << f
	}
	if verbose {
		eprintln('xcgo: cc=${c.path} kind=${c.name} args=${c.args.join(' ')}')
	}
	defer {
		if stats {
			eprintln('xcgo: stats: ${c.compile_count} C compiles, ${c.compile_ms} ms')
		}
	}
	disc_res := discover(c, workdir, spec)!
	if disc_res.failures.len > 0 {
		mut lines := []string{}
		for f in disc_res.failures {
			lines << '  ${f.symbol}: ${f.reason}'
			if verbose && f.stderr != '' {
				lines << '    ' + f.stderr.trim_space().replace('\n', '\n    ')
			}
		}
		return error('${disc_res.failures.len} symbol(s) could not be bound:\n' + lines.join('\n'))
	}
	disc := disc_res.found
	if verbose {
		for it in disc {
			eprintln('xcgo: ${it.symbol}: ${it.kind}')
		}
	}

	mut src := spec.full_preamble() + '\n'
	for it in disc {
		if it.kind == kind_type {
			src += '__typeof__(${it.symbol}) *__xcgo__${it.index};\n'
		} else if it.kind == kind_decl {
			// tcc cannot handle __typeof__ of a function; taking its address
			// works for functions and variables alike.
			src += '__typeof__(&(${it.symbol})) __xcgo__${it.index};\n'
		} else if it.kind == kind_iconst {
			src += 'enum { __xcgo_enum__${it.index} = ${it.symbol} } __xcgo_enumv__${it.index};\n'
			src += 'static const long long __xcgo_cval__${it.index} = (long long)(${it.symbol});\n'
			src += '__typeof__(${it.symbol}) *__xcgo_t__${it.index};\n'
		} else if it.kind == kind_fconst {
			src += 'static const double __xcgo_fval__${it.index} = (double)(${it.symbol});\n'
		} else if it.kind == kind_sconst {
			src += 'static const char __xcgo_str__${it.index}[] = ${it.symbol};\n'
			src += 'static const unsigned long long __xcgo_strlen__${it.index} = sizeof(${it.symbol}) - 1;\n'
		}
	}
	run := c.compile_source(workdir, 'combined', src)!
	if !run.ok {
		return error('probe compilation failed:\n${run.stderr.trim_space()}')
	}
	mut d := dwarf.open(run.obj)!
	defer {
		d.close()
	}
	mut b := IrBuilder{
		d:   d
		ids: map[u64]string{}
	}
	mut ir := Ir{
		abi: current_abi(spec)
	}
	for it in disc {
		if it.kind == kind_type || it.kind == kind_decl {
			die := b.find('__xcgo__${it.index}') or { continue }
			voff := d.type_ref(die) or { continue }
			pt := d.type_of(voff) or { continue }
			base := pt.base
			if base == 0 {
				continue
			}
			tag := d.tag(base) or { '' }
			if tag == 'DW_TAG_subroutine_type' {
				mut variadic := false
				kids := d.children(base) or { []u64{} }
				for pc in kids {
					if (d.tag(pc) or { '' }) == 'DW_TAG_unspecified_parameters' {
						variadic = true
					}
				}
				tid := b.type_id(base)
				ir.functions << IrFunction{
					name:      it.symbol
					cname:     it.symbol
					type_id:   tid
					variadic:  variadic
					is_static: symbol_is_local(run.obj, it.symbol)
				}
			} else if it.kind == kind_decl {
				tid := b.type_id(base)
				ir.variables << IrVariable{
					name:      it.symbol
					cname:     it.symbol
					type_id:   tid
					is_static: symbol_is_local(run.obj, it.symbol)
				}
			} else {
				b.type_id(base)
			}
		} else if it.kind == kind_iconst {
			mut die := u64(0)
			if found := b.find('__xcgo_enum__${it.index}') {
				die = found
			} else if found := b.find('__xcgo_cval__${it.index}') {
				// 某些 DWARF 生产者不输出匿名枚举，退回 const 变量的值。
				die = found
			} else {
				continue
			}
			mut raw := u64(0)
			mut have := false
			if uv := d.attr_u64(die, dwarf.at_const_value) {
				raw = uv
				have = true
			} else if sv := d.attr_i64(die, dwarf.at_const_value) {
				raw = u64(sv)
				have = true
			}
			if !have {
				continue
			}
			unsigned, size := const_type_info(mut b, d, it.index)
			mut vtext := i64(raw).str()
			if unsigned {
				mask := if size >= 8 { u64(0xffffffffffffffff) } else { (u64(1) << (size * 8)) - 1 }
				vtext = (raw & mask).str()
			}
			ir.constants << IrConstant{
				name:  it.symbol
				kind:  'int'
				value: vtext
			}
		} else if it.kind == kind_fconst {
			bits := read_symbol_bytes(run.obj, '__xcgo_fval__${it.index}', 8) or { continue }
			if bits.len < 8 {
				continue
			}
			val := math.f64_from_bits(rd_u64(bits, 0))
			ir.constants << IrConstant{
				name:  it.symbol
				kind:  'float'
				value: val.str()
			}
		} else if it.kind == kind_sconst {
			len_bits := read_symbol_bytes(run.obj, '__xcgo_strlen__${it.index}', 8) or { continue }
			if len_bits.len < 8 {
				continue
			}
			n := int(rd_u64(len_bits, 0))
			val := read_symbol_bytes(run.obj, '__xcgo_str__${it.index}', n) or { continue }
			ir.constants << IrConstant{
				name:  it.symbol
				kind:  'string'
				value: val.bytestr()
			}
		}
	}
	ir.types = b.types
	return ir
}

fn const_type_info(mut b IrBuilder, d &dwarf.Dwarf, idx int) (bool, int) {
	die := b.find('__xcgo_t__${idx}') or { return false, 4 }
	poff := d.type_ref(die) or { return false, 4 }
	pt := d.type_of(poff) or { return false, 4 }
	if pt.base == 0 {
		return false, 4
	}
	bt := d.type_of(pt.base) or { return false, 4 }
	return bt.encoding in ['unsigned', 'unsigned_char'], int(bt.size)
}

fn current_abi(spec &InputSpec) Abi {	mut abi := Abi{}
	$if linux {
		abi.os = 'linux'
	}
	$if windows {
		abi.os = 'windows'
	}
	$if macos {
		abi.os = 'macos'
	}
	$if x64 {
		abi.arch = 'amd64'
	}
	$if x32 {
		abi.arch = '386'
		abi.ptr = 4
	}
	$if arm64 {
		abi.arch = 'arm64'
	}
	if spec.os != '' {
		abi.os = spec.os
	}
	if spec.arch != '' {
		abi.arch = spec.arch
	}
	return abi
}

// IrBuilder turns DWARF DIEs into the IR type closure.
pub struct IrBuilder {
mut:
	d     &dwarf.Dwarf
	types []IrType
	ids   map[u64]string
	next  int
}

pub fn (mut b IrBuilder) find(name string) ?u64 {
	units := b.d.units() or { []dwarf.Unit{} }
	for u in units {
		if r := find_die(b.d, u.die, name) {
			return r
		}
	}
	return none
}

fn find_die(d &dwarf.Dwarf, die u64, name string) ?u64 {
	if d.name(die) == name {
		return die
	}
	kids := d.children(die) or { []u64{} }
	for c in kids {
		if r := find_die(d, c, name) {
			return r
		}
	}
	return none
}

pub fn (mut b IrBuilder) type_id(off u64) string {
	if off == 0 {
		return ''
	}
	if id := b.ids[off] {
		return id
	}
	b.next++
	id := 't${b.next}'
	// 先登记 id，递归引用（如自引用结构体）才能终止。
	b.ids[off] = id
	dt := b.d.type_of(off) or { dwarf.Type{} }
	b.types << b.convert(dt, id)
	return id
}

fn (mut b IrBuilder) convert(dt dwarf.Type, id string) IrType {
	mut t := IrType{
		id:       id
		name:     dt.name
		size:     dt.size
		align:    dt.align
		signed:   dt.signed
		encoding: dt.encoding
	}
	match dt.kind {
		'base' {
			t.kind = 'base'
		}
		'pointer' {
			t.kind = 'pointer'
			t.base = b.type_id(dt.base)
		}
		'typedef' {
			t.kind = 'typedef'
			t.base = b.type_id(dt.base)
		}
		'qualifier' {
			t.kind = 'qualifier'
			t.base = b.type_id(dt.base)
		}
		'struct', 'union' {
			t.kind = dt.kind
			for f in dt.fields {
				t.fields << IrField{
					name:       f.name
					offset:     f.offset
					bit_size:   f.bit_size
					bit_offset: f.bit_offset
					type_id:    b.type_id(f.type_off)
				}
			}
		}
		'enum' {
			t.kind = 'enum'
			for it in dt.items {
				t.items << IrEnumItem{
					name:  it.name
					value: it.value
				}
			}
		}
		'array' {
			t.kind = 'array'
			t.elem = b.type_id(dt.elem)
			t.count = dt.count
		}
		'function' {
			t.kind = 'function'
			t.result = b.type_id(dt.result)
			for p in dt.params {
				t.params << IrParam{
					name:    p.name
					type_id: b.type_id(p.type_id)
				}
			}
		}
		else {
			t.kind = 'incomplete'
		}
	}
	return t
}
