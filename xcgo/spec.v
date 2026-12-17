module main

import os
import vcp.json

// InputSpec is the language-neutral input described in SPEC.md.
pub struct InputSpec {
pub mut:
	version  int = 1
	preamble string
	includes []string
	symbols  []string
	cc       string = 'cc'
	cflags   []string
	os       string
	arch     string
	langs    []string
	prefix   string
	out      string = 'bindings'
	package  string = 'bindings'
}

pub fn default_spec() InputSpec {
	return InputSpec{
		cc:      'cc'
		out:     'bindings'
		package: 'bindings'
	}
}

pub fn load_spec(path string) !InputSpec {
	text := os.read_file(path)!
	raw := json.decode[InputSpec](text) or { return error('spec json: ${err}') }
	mut s := default_spec()
	if raw.version > 1 {
		return error('unsupported spec version ${raw.version}')
	}
	if raw.preamble != '' {
		s.preamble = raw.preamble
	}
	if raw.includes.len > 0 {
		s.includes = raw.includes
	}
	if raw.symbols.len > 0 {
		s.symbols = raw.symbols
	}
	if raw.cc != '' {
		s.cc = raw.cc
	}
	if raw.cflags.len > 0 {
		s.cflags = raw.cflags
	}
	if raw.os != '' {
		s.os = raw.os
	}
	if raw.arch != '' {
		s.arch = raw.arch
	}
	if raw.langs.len > 0 {
		s.langs = raw.langs
	}
	if raw.prefix != '' {
		s.prefix = raw.prefix
	}
	if raw.out != '' {
		s.out = raw.out
	}
	if raw.package != '' {
		s.package = raw.package
	}
	return s
}

fn is_ident_start(ch u8) bool {
	return (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || ch == 95
}

fn is_ident_char(ch u8) bool {
	return is_ident_start(ch) || (ch >= 48 && ch <= 57)
}

pub fn valid_ident(s string) bool {
	if s == '' || !is_ident_start(s[0]) {
		return false
	}
	for i in 1 .. s.len {
		if !is_ident_char(s[i]) {
			return false
		}
	}
	return true
}

// full_preamble merges the C preamble with the includes list.
pub fn (s &InputSpec) full_preamble() string {
	mut p := s.preamble
	for inc in s.includes {
		h := inc.trim_space()
		if h == '' {
			continue
		}
		if h.starts_with('<') || h.starts_with('"') {
			p += '\n#include ' + h
		} else {
			p += '\n#include <' + h + '>'
		}
	}
	return p
}

pub fn (s &InputSpec) validate() ! {
	if s.preamble.trim_space() == '' && s.includes.len == 0 {
		return error('preamble is required')
	}
	if s.symbols.len == 0 {
		return error('at least one symbol is required')
	}
	if !valid_ident(s.package) {
		return error('invalid package name: ${s.package}')
	}
	for sym in s.symbols {
		if sym.trim_space() == '' || sym.contains(';') {
			return error('invalid symbol: ${sym}')
		}
	}
}
