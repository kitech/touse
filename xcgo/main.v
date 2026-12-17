module main

import os
import vcp.json

fn main() {
	mut opts := parse_cli(os.args[1..]) or {
		eprintln('xcgo: error: ${err.msg()}')
		exit(2)
	}
	if opts.help {
		println(usage)
		return
	}
	if opts.version {
		println('xcgo 0.1')
		return
	}
	if opts.interactive {
		interactive_fill(mut opts.spec)
	}
	opts.spec.validate() or {
		eprintln('xcgo: error: ${err.msg()}')
		exit(2)
	}
	valid_langs(opts.spec.langs) or {
		eprintln('xcgo: error: ${err.msg()}')
		exit(2)
	}
	workdir := os.join_path(os.temp_dir(), 'xcgo-${os.getpid()}')
	ir := build_ir(opts.spec, workdir, opts.verbose, opts.stats) or {
		eprintln('xcgo: error: ${err.msg()}')
		exit(1)
	}
	text := json.encode(ir)
	if opts.dry_run {
		if opts.spec.langs.len > 0 {
			for f in planned_files(opts.spec) {
				println(f)
			}
		}
		if opts.print_ir {
			println(text)
		}
		return
	}
	if opts.emit_ir != '' {
		os.write_file(opts.emit_ir, text) or {
			eprintln('xcgo: error: ${err.msg()}')
			exit(1)
		}
	}
	if opts.spec.langs.len > 0 {
		files := generate(ir, opts.spec) or {
			eprintln('xcgo: error: ${err.msg()}')
			exit(1)
		}
		if !opts.quiet {
			for f in files {
				eprintln('xcgo: wrote ${f}')
			}
		}
	}
	if opts.print_ir || (opts.emit_ir == '' && opts.spec.langs.len == 0) {
		println(text)
	}
}
