module main

// Naming helpers shared by every backend.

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

// cap_first uppercases only the first letter (C3/Goose type naming).
fn cap_first(name string) string {
	if name == '' {
		return name
	}
	return name[0..1].to_upper() + name[1..]
}

// bind_name applies the user prefix without changing the C name's case.
fn bind_name(prefix string, name string) string {
	return prefix + name
}

fn pascal_name(s string) string {
	mut out := ''
	mut up := true
	for i in 0 .. s.len {
		ch := s[i]
		if ch == 95 || ch == 32 || ch == 46 {
			up = true
			continue
		}
		part := s[i..i + 1]
		if up {
			out += part.to_upper()
			up = false
		} else {
			out += part
		}
	}
	return out
}

const v_keywords = [
	'as', 'asm', 'assert', 'atomic', 'break', 'const', 'continue', 'defer', 'else',
	'enum', 'false', 'fn', 'for', 'go', 'goto', 'if', 'import', 'in', 'interface',
	'is', 'lock', 'match', 'module', 'mut', 'none', 'or', 'pub', 'return', 'rlock',
	'select', 'shared', 'sizeof', 'spawn', 'static', 'struct', 'true', 'type',
	'typeof', 'union', 'unsafe', 'volatile', 'dump', 'int', 'string', 'bool',
	'byte', 'char', 'u8', 'u16', 'u32', 'u64', 'i8', 'i16', 'i32', 'i64', 'f32',
	'f64', 'usize', 'isize', 'voidptr', 'any',
]

fn v_ident(name string, idx int) string {
	if name == '' {
		return '_anon${idx}'
	}
	mut out := ''
	for i in 0 .. name.len {
		ch := name[i]
		ok := (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || (ch >= 48 && ch <= 57) || ch == 95
		out += if ok { name[i..i + 1] } else { '_' }
	}
	if out.len == 0 || (out[0] >= 48 && out[0] <= 57) {
		out = 'f_' + out
	}
	return out
}

fn v_field_names(fields []IrField) []string {
	mut used := map[string]bool{}
	mut out := []string{}
	for idx, f in fields {
		mut n := v_ident(f.name, idx + 1)
		if n in v_keywords {
			n += '_'
		}
		base := n
		mut i := 2
		for used[n] {
			n = '${base}_${i}'
			i++
		}
		used[n] = true
		out << n
	}
	return out
}

const go_keywords = [
	'break', 'case', 'chan', 'const', 'continue', 'default', 'defer', 'else',
	'fallthrough', 'for', 'func', 'go', 'goto', 'if', 'import', 'interface',
	'map', 'package', 'range', 'return', 'select', 'struct', 'switch', 'type', 'var',
]

fn go_name(name string, what string) !string {
	if name == '' {
		return error('${what}: empty name')
	}
	if name in go_keywords {
		return error('${what}: "${name}" is a Go keyword')
	}
	if !valid_ident(name) {
		return error('${what}: "${name}" is not a valid Go identifier')
	}
	return name
}

const zig_keywords = [
	'address', 'align', 'allowzero', 'and', 'anyframe', 'anytype', 'asm', 'async',
	'await', 'break', 'callconv', 'catch', 'comptime', 'const', 'continue', 'defer',
	'else', 'enum', 'errdefer', 'error', 'export', 'extern', 'fn', 'for', 'if',
	'inline', 'noalias', 'noinline', 'nosuspend', 'opaque', 'or', 'orelse',
	'packed', 'pub', 'resume', 'return', 'linksection', 'struct', 'suspend',
	'switch', 'test', 'threadlocal', 'try', 'union', 'unreachable',
	'usingnamespace', 'var', 'volatile', 'while',
]

fn zig_field_name(name string, idx int) string {
	if name == '' {
		return '_anon${idx}'
	}
	mut out := ''
	for i in 0 .. name.len {
		ch := name[i]
		ok := (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || (ch >= 48 && ch <= 57) || ch == 95
		out += if ok { name[i..i + 1] } else { '_' }
	}
	if out.len == 0 || (out[0] >= 48 && out[0] <= 57) {
		out = 'f_' + out
	}
	if out in zig_keywords {
		return '@"' + out + '"'
	}
	return out
}

const c3_keywords = [
	'module', 'import', 'extern', 'fn', 'struct', 'union', 'enum', 'bitstruct',
	'fault', 'const', 'var', 'static', 'inline', 'macro', 'if', 'else', 'switch',
	'case', 'default', 'for', 'foreach', 'while', 'do', 'break', 'continue',
	'return', 'defer', 'try', 'catch', 'assert', 'nextcase', 'goto', 'typedef',
	'def', 'alias', 'distinct', 'interface', 'void', 'bool', 'char', 'ichar',
	'short', 'ushort', 'int', 'uint', 'long', 'ulong', 'int128', 'uint128',
	'float', 'double', 'usz', 'isz', 'any', 'anyfault', 'typeid',
]

// c3_type_name capitalizes only the first letter: c3c requires it.
fn c3_type_name(name string) string {
	if name == '' {
		return name
	}
	return name[0..1].to_upper() + name[1..]
}

fn c3_field_names(fields []IrField) ![]string {
	mut used := map[string]bool{}
	mut out := []string{}
	for idx, f in fields {
		mut n := zig_field_name(f.name, idx + 1)
		if n in c3_keywords {
			n += '_'
		}
		if n.starts_with('_pad_') {
			n = 'f' + n
		}
		if used[n] {
			return error('C3 field name collision: ${n} (field ${idx + 1})')
		}
		used[n] = true
		out << n
	}
	return out
}
