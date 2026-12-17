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
	mut res := DiscoveryResult{}
	mut seen := map[string]bool{}
	mut syms := []string{}
	for s in spec.symbols {
		if !seen[s] {
			seen[s] = true
			syms << s
		}
	}
	macros := c.collect_macros(workdir, spec.full_preamble(), spec.cflags) or { map[string]MacroInfo{} }
	for i, sym in syms {
		if valid_ident(sym) {
			if mi := macros[sym] {
				if mi.func_like {
					res.failures << SymbolFailure{
						symbol: sym
						code:   'function_like_macro'
						reason: 'function-like macro; write a C wrapper function'
					}
					continue
				}
			}
		}
		dir := os.join_path(workdir, 'probe-${i}')
		mut last_err := ''
		// 1. Is it a type name?
		r1 := c.compile_source(dir, 't', '${spec.full_preamble()}\n${sym} __xcgo_decl__${i};\n') or {
			ProbeRun{}
		}
		if r1.ok {
			res.found << Discovered{
				symbol: sym
				kind:   kind_type
				index:  res.found.len
			}
			continue
		}
		last_err = r1.stderr
		// 2. Is it a string constant? (a string literal is also addressable)
		r2 := c.compile_source(dir, 's', '${spec.full_preamble()}\nconst char __xcgo_str__${i}[] = ${sym};\n') or {
			ProbeRun{}
		}
		if r2.ok {
			res.found << Discovered{
				symbol: sym
				kind:   kind_sconst
				index:  res.found.len
			}
			continue
		}
		last_err = r2.stderr
		// 3. Is it a function or a variable? (constants are not addressable)
		r3 := c.compile_source(dir, 'd', '${spec.full_preamble()}\n__typeof__(&(${sym})) *__xcgo__${i};\n') or {
			ProbeRun{}
		}
		if r3.ok {
			res.found << Discovered{
				symbol: sym
				kind:   kind_decl
				index:  res.found.len
			}
			continue
		}
		last_err = r3.stderr
		// 4. Is it an integer constant?
		r4 := c.compile_source(dir, 'i', '${spec.full_preamble()}\nenum { __xcgo_enum__${i} = ${sym} };\n') or {
			ProbeRun{}
		}
		if r4.ok {
			res.found << Discovered{
				symbol: sym
				kind:   kind_iconst
				index:  res.found.len
			}
			continue
		}
		last_err = r4.stderr
		// 5. Is it a floating point constant?
		r5 := c.compile_source(dir, 'f', '${spec.full_preamble()}\nstatic const double __xcgo_fprobe__${i} = (double)(${sym});\n') or {
			ProbeRun{}
		}
		if r5.ok {
			res.found << Discovered{
				symbol: sym
				kind:   kind_fconst
				index:  res.found.len
			}
			continue
		}
		last_err = r5.stderr
		res.failures << SymbolFailure{
			symbol: sym
			code:   'unknown_symbol'
			reason: 'not a type, constant or addressable expression'
			stderr: last_err.trim_space()
		}
	}
	return res
}
