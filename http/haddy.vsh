#!/usr/bin/env -S v run

import os
import time
import touse.http
import touse.http.anget
import touse.http.haddy
import touse.http.haplug
import vcp
import vcp.vmm
import vcp.yco

const usage = 'haddy - Caddy-inspired multi-site HTTP launcher

Usage:
  haddy [options] [config]

Arguments:
  config                 Haddyfile or .json config (default: ./Haddyfile, ./haddy.json)

Options:
  -c, --config <path>    Config file to load
  -l, --listen <addr>    Override the first site listen address (host:port)
      --noadm            Disable the /adm admin API (default: enabled)
  -t, --token <token>    Admin API token (Bearer or X-Admin-Token)
  -r, --root <dir>       Serve <dir> with the static file server at /
      --fm <dir>         Serve <dir> with the file manager at /fm
      --nobigo           Disable the /bigo search page (default: enabled)
      --noanget          Disable the /anget download app (default: enabled)
      --anget-dir <dir>  anget data directory (default: ~/anget/)
      --proxy <url>      Proxy for /bigo upstream requests; "off" disables
                         curl proxy environment variables
      --ghkey <token>    GitHub API token for /bigo (default: \$GHKEY)
      --serperkey <key>  Serper.dev key for the google fallback (default: \$SERPER_API_KEY)
      --serpkey <key>    SerpApi key for the yandex fallback (default: \$SERPAPI_KEY)
      --fpcheck          Run the built-in browser fingerprint probes and exit
  -h, --help             Show this help

Values may be given as "--config path", "--config=path", "-c path" or "-c=path".
Without a config file haddy starts one site on 127.0.0.1:8080 that answers
"haddy\\n", or serves --root when it is given. The admin API is served at
/adm on each site listener; there is no separate admin port.'

// CliOptions is the parsed command line.
struct CliOptions {
mut:
	config_path  string
	listen       string
	noadm        bool
	token        string
	root         string
	fm           string
	nobigo       bool
	noanget      bool
	anget_dir    string
	proxy        string
	fpcheck      bool
	github_token string
	serper_key   string
	serpapi_key  string
}

fn yco_accept(c http.Conn) {
	conn := &http.Conn{
		fd:     c.fd
		peer:   c.peer
		server: c.server
	}
	yco.gofy(voidptr(yco_serve_conn), voidptr(conn))
}

fn yco_serve_conn(cptr voidptr) {
	conn := &http.Conn(cptr)
	goid := yco.goid()
	vcp.info("${@FN} $cptr ${conn.fd} $goid")
	conn.serve()
	vcp.info("${@FN} $cptr ${conn.fd} $goid doneee")
}

fn main() {
	opts := parse_args(os.args[1..]) or { fail(err.msg()); CliOptions{} }

	if opts.fpcheck {
		run_fp_check(opts) or { fail(err.msg()) }
		exit(0)
	}

	mut config_path := opts.config_path
	if config_path == '' {
		if os.exists('Haddyfile') {
			config_path = 'Haddyfile'
		} else if os.exists('haddy.json') {
			config_path = 'haddy.json'
		}
	}

	mut cfg := if config_path != '' {
		haddy.load_config(config_path) or { fail('${config_path}: ${err}'); haddy.Config{} }
	} else {
		default_config(opts.listen, opts.token, opts.root, opts.fm)
	}

	if opts.listen != '' {
		if cfg.sites.len == 0 {
			fail('--listen needs at least one site in the config')
		}
		cfg.sites[0].listen = opts.listen
	}
	if opts.noadm {
		cfg.admin.enabled = false
	}
	if opts.token != '' {
		cfg.admin.token = opts.token
	}

	cfg.prepare() or { fail(err.msg()) }
	mut launcher := haddy.new_launcher(cfg, config_path)
	launcher.on_accept = yco_accept
	if !opts.noanget {
		adir := if opts.anget_dir != '' { opts.anget_dir } else { os.join_path(os.home_dir(), 'anget') }
		app := anget.new(anget.Options{
			dir: adir
		}) or { fail('anget: ${err.msg()}'); &anget.App{} }
		launcher.anget_handler = anget.handler(app)
		// 等 HTTP 服务器监听后再恢复上次的等待任务。
		spawn anget_start_later(app)
	}
	if opts.nobigo {
		launcher.bigo_enabled = false
	}
	if opts.proxy != '' {
		if opts.proxy.to_lower() == 'off' {
			launcher.bigo_proxy_disabled = true
		} else {
			haplug.validate_proxy(opts.proxy) or { fail(err.msg()) }
			launcher.bigo_proxy = opts.proxy
		}
	}
	launcher.bigo_github_token = opts.github_token
	if launcher.bigo_github_token == '' {
		launcher.bigo_github_token = os.getenv('GHKEY').trim_space()
	}
	launcher.bigo_serper_key = opts.serper_key
	if launcher.bigo_serper_key == '' {
		launcher.bigo_serper_key = os.getenv('SERPER_API_KEY').trim_space()
	}
	launcher.bigo_serpapi_key = opts.serpapi_key
	if launcher.bigo_serpapi_key == '' {
		launcher.bigo_serpapi_key = os.getenv('SERPAPI_KEY').trim_space()
	}
	launcher.start() or { fail(err.msg()) }
	for key in launcher.listens() {
		port := launcher.port(key) or { 0 }
		println('haddy: listen ${key} -> port ${port}')
		if cfg.admin.enabled {
			host := key.all_before_last(':')
			println('haddy: admin http://${host}:${port}/adm')
		}
	}
	if launcher.bigo_enabled {
		proxy := haplug.effective_proxy(launcher.bigo_proxy, launcher.bigo_proxy_disabled)
		if proxy == '' {
			println('haddy: bigo direct (no proxy)')
		} else {
			println('haddy: bigo proxy ${haplug.mask_proxy(proxy)}')
		}
		if launcher.bigo_github_token != '' {
			println('haddy: bigo github api enabled')
		} else {
			println('haddy: bigo github web only (no token)')
		}
	}
	println('haddy: ready (Ctrl+C to stop)')
	for {
		time.sleep(1 * time.second)
	}
}

// run_fp_check is the --fpcheck command line mode. It never touches the
// launcher or the web handler: probe, print, exit.
fn run_fp_check(opts CliOptions) ! {
	mut fp_opts := haplug.BigoOptions{
		timeout_seconds: 15
	}
	if opts.proxy != '' {
		if opts.proxy.to_lower() == 'off' {
			fp_opts.proxy_disabled = true
		} else {
			haplug.validate_proxy(opts.proxy)!
			fp_opts.proxy = opts.proxy
		}
	}
	report := haplug.bigo_fp_check(fp_opts)
	println(haplug.bigo_fp_report_text(report))
	if report.verdict == 'mismatch' || report.verdict == 'unknown' {
		exit(1)
	}
}

fn parse_args(args []string) !CliOptions {
	mut opts := CliOptions{}
	mut i := 0
	mut only_positional := false
	for i < args.len {
		arg := args[i]
		if only_positional {
			if opts.config_path != '' {
				return error('unexpected extra argument "${arg}"')
			}
			opts.config_path = arg
			i++
			continue
		}
		if arg == '--' {
			only_positional = true
			i++
			continue
		}
		if arg == 'help' {
			println(usage)
			exit(0)
		}
		if !arg.starts_with('-') || arg == '-' {
			if opts.config_path != '' {
				return error('unexpected extra argument "${arg}"')
			}
			opts.config_path = arg
			i++
			continue
		}
		name, inline_value, has_value := split_option(arg)
		if name == '-h' || name == '--help' {
			if has_value {
				return error('option "${name}" does not take a value')
			}
			println(usage)
			exit(0)
		}
		if name == '--noadm' || name == '--nobigo' || name == '--noanget' || name == '--fpcheck' {
			if has_value {
				return error('option "${name}" does not take a value')
			}
			if name == '--noadm' {
				opts.noadm = true
			} else if name == '--nobigo' {
				opts.nobigo = true
			} else if name == '--noanget' {
				opts.noanget = true
			} else {
				opts.fpcheck = true
			}
			i++
			continue
		}
		if name !in ['-c', '--config', '-l', '--listen', '-t', '--token', '-r',
			'--root', '--fm', '--proxy', '--ghkey', '--serperkey', '--serpkey', '--anget-dir'] {
			return error('unknown option "${name}" (try --help)')
		}
		mut value := inline_value
		if !has_value {
			if i + 1 >= args.len {
				return error('option "${name}" needs a value')
			}
			i++
			value = args[i]
		}
		if value == '' {
			return error('option "${name}" needs a non-empty value')
		}
		match name {
			'-c', '--config' {
				opts.config_path = value
			}
			'-l', '--listen' {
				opts.listen = value
			}
			'-t', '--token' {
				opts.token = value
			}
			'-r', '--root' {
				opts.root = value
			}
			'--fm' {
				opts.fm = value
			}
			'--proxy' {
				opts.proxy = value
			}
			'--ghkey' {
				opts.github_token = value
			}
			'--serperkey' {
				opts.serper_key = value
			}
			'--serpkey' {
				opts.serpapi_key = value
			}
			'--anget-dir' {
				opts.anget_dir = value
			}
			else {}
		}
		i++
	}
	return opts
}

// split_option separates an option name from an inline value. Long options use
// "--name=value"; short options accept "-c value", "-c=value" and "-cvalue".
fn split_option(arg string) (string, string, bool) {
	if arg.starts_with('--') {
		eq := arg.index_u8(`=`)
		if eq > 2 {
			return arg[..eq], arg[eq + 1..], true
		}
		return arg, '', false
	}
	if arg.len >= 2 {
		name := arg[..2]
		rest := arg[2..]
		if rest.starts_with('=') {
			return name, rest[1..], true
		}
		if rest != '' {
			return name, rest, true
		}
		return name, '', false
	}
	return arg, '', false
}

fn default_config(listen string, token string, root string, fm string) haddy.Config {
	addr := if listen != '' { listen } else { '127.0.0.1:8080' }
	mut routes := []haddy.Route{}
	// The file manager is registered first so /fm/ is not swallowed by the
	// static /* route below.
	if fm != '' {
		routes << haddy.Route{
			match:   haddy.Match{
				path: '/fm/*'
			}
			handler: haddy.HandlerConfig{
				kind: 'filemanager'
				root: fm
			}
		}
	}
	if root != '' {
		routes << haddy.Route{
			match:   haddy.Match{
				path: '/*'
			}
			handler: haddy.HandlerConfig{
				kind:    'static'
				root:    root
				listing: true
			}
		}
	} else if fm == '' {
		routes << haddy.Route{
			match:   haddy.Match{
				path: '/*'
			}
			handler: haddy.HandlerConfig{
				kind: 'respond'
				body: 'haddy\n'
			}
		}
	}
	mut cfg := haddy.Config{
		sites: [
			haddy.Site{
				listen: addr
				routes: routes
			},
		]
	}
	if token != '' {
		cfg.admin.token = token
	}
	return cfg
}

fn fail(msg string) int {
	eprintln('haddy: ${msg}')
	exit(1)
	return -1
}

// anget_start_later resumes persisted tasks once the HTTP server is up.
fn anget_start_later(app &anget.App) {
	time.sleep(1 * time.second)
	app.start()
}
