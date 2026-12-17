module main

import os

const usage = 'xcgo - generate C bindings for multiple languages

Usage:
  xcgo [options] [spec.json]

Options:
  --preamble <code|@file>   C code or file with the declarations
  --include <header>        Add an #include (repeatable)
  --symbol <name>           Symbol to bind (repeatable)
  --lang <list>             v,go,c,c3,zig (repeatable or comma separated)
  --out <dir>               Output directory (default bindings)
  --package <name>          Package/module name (default bindings)
  --prefix <text>           Prefix for generated high-level names
  --cc <compiler>           C compiler for probes (default cc)
  --cflags <flag>           Extra C compiler flag (repeatable)
  --emit-ir <file>          Write the IR to a file
  --print-ir                Print the IR to stdout
  --dry-run                 Print the files that would be generated
  --interactive             Ask for missing options
  --verbose                 Print probe details
  --quiet                   Only print errors
  --stats                   Print C compile counts and timings
  --rsp <file>              Read arguments from a file (one per line, # comments)
  --help, -h                Show this help
  --version                 Show the version'

pub struct CliOptions {
pub mut:
	spec     InputSpec
	emit_ir  string
	print_ir bool
	interactive bool
	verbose  bool
	quiet    bool
	dry_run  bool
	stats    bool
	help     bool
	version  bool
}

fn cli_value(args []string, i int, name string) !string {
	if i >= args.len {
		return error('option ${name} needs a value')
	}
	return args[i]
}

// expand_rsp replaces `--rsp <file>` with the file's arguments, in place.
// The file holds one argument per line; blank lines and # comments are ignored.
fn expand_rsp(args []string, depth int) ![]string {
	if depth > 8 {
		return error('--rsp nesting too deep')
	}
	mut out := []string{}
	mut i := 0
	for i < args.len {
		if args[i] == '--rsp' {
			i++
			if i >= args.len {
				return error('--rsp needs a file')
			}
			text := os.read_file(args[i])!
			mut file_args := []string{}
			for line in text.split_into_lines() {
				l := line.trim_space()
				if l == '' || l.starts_with('#') {
					continue
				}
				file_args << l
			}
			out << expand_rsp(file_args, depth + 1)!
		} else {
			out << args[i]
		}
		i++
	}
	return out
}

pub fn parse_cli(raw_args []string) !CliOptions {
	args := expand_rsp(raw_args, 0)!
	mut opts := CliOptions{
		spec: default_spec()
	}
	mut i := 0
	for i < args.len {
		arg := args[i]
		if !arg.starts_with('-') {
			opts.spec = load_spec(arg)!
			i++
			continue
		}
		match arg {
			'--help', '-h' {
				opts.help = true
			}
			'--version' {
				opts.version = true
			}
			'--print-ir' {
				opts.print_ir = true
			}
			'--interactive' {
				opts.interactive = true
			}
			'--verbose' {
				opts.verbose = true
			}
			'--quiet' {
				opts.quiet = true
			}
			'--stats' {
				opts.stats = true
			}
			'--dry-run' {
				opts.dry_run = true
			}
			'--include' {
				i++
				opts.spec.includes << cli_value(args, i, arg)!
			}
			'--preamble' {
				i++
				v := cli_value(args, i, arg)!
				opts.spec.preamble = if v.starts_with('@') { os.read_file(v[1..])! } else { v }
			}
			'--symbol' {
				i++
				opts.spec.symbols << cli_value(args, i, arg)!
			}
			'--lang' {
				i++
				for l in cli_value(args, i, arg)!.split(',') {
					if l.trim_space() != '' {
						opts.spec.langs << l.trim_space()
					}
				}
			}
			'--emit-ir' {
				i++
				opts.emit_ir = cli_value(args, i, arg)!
			}
			'--cc' {
				i++
				opts.spec.cc = cli_value(args, i, arg)!
			}
			'--cflags' {
				i++
				opts.spec.cflags << cli_value(args, i, arg)!
			}
			'--out' {
				i++
				opts.spec.out = cli_value(args, i, arg)!
			}
			'--package' {
				i++
				opts.spec.package = cli_value(args, i, arg)!
			}
			'--prefix' {
				i++
				opts.spec.prefix = cli_value(args, i, arg)!
			}
			else {
				return error('unknown option ${arg}')
			}
		}
		i++
	}
	return opts
}

pub fn valid_langs(langs []string) ! {
	for l in langs {
		if l !in ['v', 'c', 'go', 'c3', 'zig', 'goose'] {
			return error('unknown language: ${l}')
		}
	}
}

// interactive_fill asks for the fields that are still missing.
pub fn interactive_fill(mut spec InputSpec) {
	if spec.preamble == '' {
		spec.preamble = os.input('preamble> ')
	}
	if spec.symbols.len == 0 {
		raw := os.input('symbols (comma separated)> ')
		for s in raw.split(',') {
			if s.trim_space() != '' {
				spec.symbols << s.trim_space()
			}
		}
	}
	if spec.langs.len == 0 {
		raw := os.input('langs [v,c,go,c3,zig]> ')
		if raw.trim_space() == '' {
			spec.langs << 'v'
			spec.langs << 'c'
		} else {
			for l in raw.split(',') {
				if l.trim_space() != '' {
					spec.langs << l.trim_space()
				}
			}
		}
	}
	raw_out := os.input('out [${spec.out}]> ')
	if raw_out.trim_space() != '' {
		spec.out = raw_out.trim_space()
	}
	raw_pkg := os.input('package [${spec.package}]> ')
	if raw_pkg.trim_space() != '' {
		spec.package = raw_pkg.trim_space()
	}
	raw_cc := os.input('cc [${spec.cc}]> ')
	if raw_cc.trim_space() != '' {
		spec.cc = raw_cc.trim_space()
	}
}
