module main

import os

pub const kind_type = 'type'
pub const kind_decl = 'decl' // function or variable, decided from DWARF
pub const kind_iconst = 'iconst'
pub const kind_fconst = 'fconst'
pub const kind_sconst = 'sconst'

pub struct Discovered {
pub mut:
	symbol string
	kind   string
	index  int
}

pub struct SymbolFailure {
pub mut:
	symbol string
	code   string
	reason string
	stderr string
}

pub struct DiscoveryResult {
pub mut:
	found    []Discovered
	failures []SymbolFailure
}

// discover finds out how each symbol can be referenced by the C compiler.
// Unrecognized symbols are collected as failures instead of being ignored.
pub fn discover(c &Compiler, workdir string, spec &InputSpec) !DiscoveryResult {
	mut seen := map[string]bool{}
	mut syms := []string{}
	for s in spec.symbols {
		if !seen[s] {
			seen[s] = true
			syms << s
		}
	}
	macros := c.collect_macros(workdir, spec.full_preamble(), spec.cflags) or { map[string]MacroInfo{} }
	// tcc stops after the first error in a file, so the batched #line approach
	// cannot classify later probes. Fall back to one probe per candidate.
	if c.name == 'tcc' {
		return discover_sequential(c, workdir, spec, syms, macros)!
	}
	return discover_batch(c, workdir, spec, syms, macros)!
}

fn macro_failure(macros map[string]MacroInfo, sym string) ?SymbolFailure {
	if !valid_ident(sym) {
		return none
	}
	mi := macros[sym] or { return none }
	if !mi.func_like {
		return none
	}
	return SymbolFailure{
		symbol: sym
		code:   'function_like_macro'
		reason: 'function-like macro; write a C wrapper function'
	}
}

fn discover_batch(c &Compiler, workdir string, spec &InputSpec, syms []string, macros map[string]MacroInfo) !DiscoveryResult {
	mut res := DiscoveryResult{}
	mut probe_syms := []string{}
	mut probe_pos := map[int]int{}
	for i, sym in syms {
		if f := macro_failure(macros, sym) {
			res.failures << f
			probe_pos[i] = -1
			continue
		}
		probe_pos[i] = probe_syms.len
		probe_syms << sym
	}
	failed := probe_batch(c, workdir, spec, probe_syms)!
	for i, sym in syms {
		pos := probe_pos[i] or { continue }
		if pos < 0 {
			continue
		}
		mut kind := ''
		if !failed[pos * 5 + 1] {
			kind = kind_type
		} else if !failed[pos * 5 + 2] {
			kind = kind_sconst
		} else if !failed[pos * 5 + 3] {
			kind = kind_decl
		} else if !failed[pos * 5 + 4] {
			kind = kind_iconst
		} else if !failed[pos * 5 + 5] {
			kind = kind_fconst
		}
		if kind == '' {
			res.failures << SymbolFailure{
				symbol: sym
				code:   'unknown_symbol'
				reason: 'not a type, constant or addressable expression'
			}
		} else {
			res.found << Discovered{
				symbol: sym
				kind:   kind
				index:  res.found.len
			}
		}
	}
	return res
}

fn discover_sequential(c &Compiler, workdir string, spec &InputSpec, syms []string, macros map[string]MacroInfo) !DiscoveryResult {
	mut res := DiscoveryResult{}
	for i, sym in syms {
		if f := macro_failure(macros, sym) {
			res.failures << f
			continue
		}
		kind := probe_one(c, workdir, spec, sym, i) or {
			res.failures << SymbolFailure{
				symbol: sym
				code:   'unknown_symbol'
				reason: 'not a type, constant or addressable expression'
			}
			continue
		}
		res.found << Discovered{
			symbol: sym
			kind:   kind
			index:  res.found.len
		}
	}
	return res
}

fn probe_one(c &Compiler, workdir string, spec &InputSpec, sym string, i int) ?string {
	pre := spec.full_preamble()
	dir := os.join_path(workdir, 'probe-${i}')
	if r := c.compile_source(dir, 't', '${pre}\n${sym} __xcgo_decl__${i};\n') {
		if r.ok {
			return kind_type
		}
	}
	if r := c.compile_source(dir, 's', '${pre}\nconst char __xcgo_str__${i}[] = ${sym};\n') {
		if r.ok {
			return kind_sconst
		}
	}
	if r := c.compile_source(dir, 'd', '${pre}\n__typeof__(&(${sym})) *__xcgo__${i};\n') {
		if r.ok {
			return kind_decl
		}
	}
	if r := c.compile_source(dir, 'i', '${pre}\nenum { __xcgo_enum__${i} = ${sym} };\n') {
		if r.ok {
			return kind_iconst
		}
	}
	if r := c.compile_source(dir, 'f', '${pre}\nstatic const double __xcgo_fprobe__${i} = (double)(${sym});\n') {
		if r.ok {
			return kind_fconst
		}
	}
	return none
}

// probe_batch compiles every candidate form once, using #line markers to
// learn which ones the C compiler rejected.
fn probe_batch(c &Compiler, workdir string, spec &InputSpec, syms []string) !map[int]bool {
	mut src := spec.full_preamble() + '\nvoid __xcgo_probe(void) {\n'
	for i, sym in syms {
		src += '#line ${i * 5 + 1} "xcgo-probe"\n\t${sym} __xcgo_v__${i};\n'
		src += '#line ${i * 5 + 2} "xcgo-probe"\n\tconst char __xcgo_sv__${i}[] = ${sym};\n'
		src += '#line ${i * 5 + 3} "xcgo-probe"\n\t__typeof__(&(${sym})) *__xcgo_pv__${i};\n'
		src += '#line ${i * 5 + 4} "xcgo-probe"\n\tenum { __xcgo_ev__${i} = ${sym} };\n'
		src += '#line ${i * 5 + 5} "xcgo-probe"\n\tstatic const double __xcgo_fv__${i} = (double)(${sym});\n'
	}
	src += '}\n'
	dir := os.join_path(workdir, 'batch')
	r := c.compile_with(dir, 'probe', src, c.error_limit_flags())!
	mut failed := map[int]bool{}
	// gcc attributes an error inside a macro to the macro definition and only
	// mentions the probe line in a following note; track that note too.
	mut pending := false
	for line in r.stderr.split_into_lines() {
		if line.contains('xcgo-probe:') {
			if line.contains('error') {
				mark_probe_line(line, mut failed)
				pending = false
			} else if pending && line.contains('note') && line.contains('expansion') {
				mark_probe_line(line, mut failed)
				pending = false
			}
			continue
		}
		if line.contains('error') {
			pending = true
		}
	}
	if !r.ok && failed.len == 0 {
		return error('probe compilation failed:\n${r.stderr.trim_space()}')
	}
	return failed
}

fn mark_probe_line(line string, mut failed map[int]bool) {
	rest := line.all_after('xcgo-probe:')
	num := rest.all_before(':').int()
	if num > 0 {
		failed[num] = true
	}
}
