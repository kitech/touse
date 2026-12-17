module main

import os
import time

pub struct Compiler {
pub mut:
	name string // gcc / clang / tcc / other
	path string
	args []string // flags used for probe compilations
mut:
	compile_count int
	compile_ms    i64
}

pub fn detect_compiler(cc string) !Compiler {
	path := os.find_abs_path_of_executable(cc) or { return error('C compiler not found: ${cc}') }
	mut p := os.new_process(path)
	p.set_args(['--version'])
	p.set_redirect_stdio()
	p.run()
	out := p.stdout_slurp() + p.stderr_slurp()
	p.wait()
	p.close()
	ver := out.to_lower()
	mut name := 'other'
	if ver.contains('tcc') || ver.contains('tiny c') {
		name = 'tcc'
	} else if ver.contains('clang') {
		name = 'clang'
	} else if ver.contains('gcc') {
		name = 'gcc'
	}
	args := if name == 'tcc' { ['-gdwarf', '-c'] } else { ['-g', '-O0', '-c'] }
	return Compiler{
		name: name
		path: path
		args: args
	}
}

pub struct ProbeRun {
pub mut:
	obj    string
	ok     bool
	stderr string
}

pub struct MacroInfo {
pub mut:
	name      string
	value     string
	func_like bool
}

// collect_macros reads the preprocessor's macro table for the preamble.
pub fn (c &Compiler) collect_macros(workdir string, preamble string, cflags []string) !map[string]MacroInfo {
	dir := os.join_path(workdir, 'macros')
	os.mkdir_all(dir)!
	cfile := os.join_path(dir, 'macros.c')
	os.write_file(cfile, preamble)!
	mut args := ['-E', '-dM']
	for f in cflags {
		args << f
	}
	args << cfile
	mut p := os.new_process(c.path)
	p.set_args(args)
	p.set_redirect_stdio()
	start := time.now().unix_milli()
	p.run()
	out := p.stdout_slurp()
	p.wait()
	c.compile_ms += time.now().unix_milli() - start
	c.compile_count++
	code := p.code
	p.close()
	if code != 0 {
		return error('preprocessor failed for the preamble')
	}
	return parse_predefined_macros(out)
}

// parse_predefined_macros parses `cc -E -dM` output.
pub fn parse_predefined_macros(text string) map[string]MacroInfo {
	mut m := map[string]MacroInfo{}
	for line in text.split_into_lines() {
		if !line.starts_with('#define ') {
			continue
		}
		rest := line[8..]
		sp := rest.index_u8(` `)
		mut head := rest
		mut value := ''
		if sp >= 0 {
			head = rest[..sp]
			value = rest[sp + 1..]
		}
		mut name := head
		mut func_like := false
		par := head.index_u8(`(`)
		if par >= 0 {
			name = head[..par]
			func_like = true
		}
		m[name] = MacroInfo{
			name:      name
			value:     value
			func_like: func_like
		}
	}
	return m
}

pub fn (c &Compiler) compile_source(dir string, name string, source string) !ProbeRun {
	return c.compile_with(dir, name, source, [])
}

pub fn (c &Compiler) compile_with(dir string, name string, source string, extra []string) !ProbeRun {
	os.mkdir_all(dir)!
	cfile := os.join_path(dir, '${name}.c')
	obj := os.join_path(dir, '${name}.o')
	os.write_file(cfile, source)!
	mut args := c.args.clone()
	for e in extra {
		args << e
	}
	args << ['-o', obj, cfile]
	mut p := os.new_process(c.path)
	p.set_args(args)
	p.set_redirect_stdio()
	start := time.now().unix_milli()
	p.run()
	err := p.stderr_slurp()
	p.wait()
	c.compile_ms += time.now().unix_milli() - start
	c.compile_count++
	code := p.code
	p.close()
	return ProbeRun{
		obj:    obj
		ok:     code == 0
		stderr: err
	}
}

// error_limit_flags stops clang/gcc from truncating the diagnostic list,
// which would hide later probe failures.
fn (c &Compiler) error_limit_flags() []string {
	return match c.name {
		'clang' { ['-ferror-limit=0'] }
		'gcc' { ['-fmax-errors=0'] }
		else { [] }
	}
}
