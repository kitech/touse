module haddy

import json
import os
import strconv

// Config is the native JSON configuration used by haddy.
pub struct Config {
pub mut:
	admin    AdminConfig
	sites    []Site
	base_dir string @[json: '-']
}

// AdminConfig controls the admin API listener.
pub struct AdminConfig {
pub mut:
	enabled bool   = true
	listen  string = '127.0.0.1:2019'
	token   string
}

// Site groups routes that share one listener address.
pub struct Site {
pub mut:
	listen string
	hosts  []string
	routes []Route
}

// Route is one matcher plus one handler.
pub struct Route {
pub mut:
	match   Match
	handler HandlerConfig
}

// Match selects requests for a route. Empty fields match everything.
pub struct Match {
pub mut:
	path    string = '/*'
	methods []string
	hosts   []string
	headers map[string]string
}

// HandlerConfig is a flat union of all built-in handler settings.
pub struct HandlerConfig {
pub mut:
	kind string @[json: 'type']

	// static / dav / filemanager
	root            string
	prefix          string
	index           string = 'index.html'
	listing         bool
	title           string = 'Files'
	read_only       bool
	allow_upload    bool = true
	max_edit_size   int  = 1024 * 1024
	max_upload_size int  = 8 * 1024 * 1024
	realm           string

	// static credentials for any handler
	auth_user        string
	auth_pass        string
	auth_bearer      string
	basic_challenge  bool = true
	bearer_challenge bool = true

	// proxy
	upstream      string
	timeout_ms    int = 30000
	strip_prefix  string
	preserve_host bool
	tls_verify    bool = true

	// redirect / respond / health
	to      string
	status  int
	body    string
	headers map[string]string
}

const handler_kinds = ['static', 'dav', 'filemanager', 'proxy', 'redirect', 'respond', 'health']

// load_config reads a JSON or Haddyfile config. The choice is made by the
// .json extension; everything else is parsed as Haddyfile.
pub fn load_config(path string) !Config {
	text := os.read_file(path)!
	abs := os.abs_path(path)
	base := os.dir(abs)
	json_mode := abs.to_lower().ends_with('.json')
	if json_mode {
		return parse_json_config(text, base)
	}
	return parse_haddyfile(text, base)
}

// parse_json_config decodes and prepares a native JSON config.
pub fn parse_json_config(text string, base_dir string) !Config {
	mut cfg := json.decode(Config, text) or { return error('json: ${err}') }
	cfg.base_dir = base_dir
	cfg.prepare()!
	return cfg
}

// parse_haddyfile parses a Haddyfile and returns a prepared config.
pub fn parse_haddyfile(text string, base_dir string) !Config {
	mut p := new_haddy_parser(text)
	mut cfg := p.parse()!
	cfg.base_dir = base_dir
	cfg.prepare()!
	return cfg
}

// prepare fills defaults and normalizes all fields. It does not touch the
// filesystem; use validate afterwards to check directories and URLs.
pub fn (mut cfg Config) prepare() ! {
	if cfg.admin.enabled {
		if cfg.admin.listen.trim_space() == '' {
			cfg.admin.listen = '127.0.0.1:2019'
		}
		parse_listen(cfg.admin.listen)!
	}
	for i in 0 .. cfg.sites.len {
		site_listen := cfg.sites[i].listen.trim_space()
		if site_listen == '' {
			return error('site ${i}: listen is empty')
		}
		host, port := parse_listen(site_listen)!
		cfg.sites[i].listen = listen_key(host, port)
		cfg.sites[i].hosts = normalize_hosts(cfg.sites[i].hosts)
		for j in 0 .. cfg.sites[i].routes.len {
			cfg.sites[i].routes[j].match.normalize()
			prefix := if cfg.sites[i].routes[j].handler.prefix.trim_space() == '' {
				prefix_from_match(cfg.sites[i].routes[j].match.path)
			} else {
				normalize_mount_prefix(cfg.sites[i].routes[j].handler.prefix)
			}
			cfg.sites[i].routes[j].handler.prepare(prefix)!
		}
	}
}

fn (mut m Match) normalize() {
	if m.path.trim_space() == '' {
		m.path = '/*'
	} else {
		m.path = m.path.trim_space()
	}
	m.hosts = normalize_hosts(m.hosts)
	mut methods := []string{}
	for method in m.methods {
		for part in method.split(',') {
			v := part.trim_space().to_upper()
			if v != '' {
				methods << v
			}
		}
	}
	m.methods = methods
	if isnil(m.headers) {
		m.headers = map[string]string{}
	}
	mut headers := map[string]string{}
	for name, value in m.headers {
		headers[name.to_lower().trim_space()] = value
	}
	m.headers = headers.clone()
}

fn (mut h HandlerConfig) prepare(prefix string) ! {
	kind := match h.kind.trim_space().to_lower() {
		'file_server' { 'static' }
		'reverse_proxy' { 'proxy' }
		'redir' { 'redirect' }
		else { h.kind.trim_space().to_lower() }
	}
	h.kind = kind
	if kind !in handler_kinds {
		return error('unknown handler type "${h.kind}"')
	}
	h.prefix = prefix
	if isnil(h.headers) {
		h.headers = map[string]string{}
	}
	match kind {
		'static' {
			h.root = h.root.trim_space()
			if h.index.trim_space() == '' {
				h.index = 'index.html'
			}
		}
		'dav' {
			h.root = h.root.trim_space()
			if h.realm.trim_space() == '' {
				h.realm = 'DAV'
			}
		}
		'filemanager' {
			h.root = h.root.trim_space()
			if h.realm.trim_space() == '' {
				h.realm = 'File Manager'
			}
			if h.title.trim_space() == '' {
				h.title = 'Files'
			}
			if h.max_edit_size <= 0 {
				h.max_edit_size = 1024 * 1024
			}
			if h.max_upload_size <= 0 {
				h.max_upload_size = 8 * 1024 * 1024
			}
		}
		'proxy' {
			h.upstream = h.upstream.trim_space()
			if h.timeout_ms <= 0 {
				h.timeout_ms = 30000
			}
		}
		'redirect' {
			h.to = h.to.trim_space()
			if h.status == 0 {
				h.status = 302
			}
		}
		'respond' {
			if h.status == 0 {
				h.status = 200
			}
		}
		'health' {
			if h.status == 0 {
				h.status = 200
			}
			if h.body == '' {
				h.body = 'ok\n'
			}
		}
		else {}
	}
}

// validate checks filesystem paths and handler-specific requirements.
pub fn (cfg &Config) validate() ! {
	if cfg.sites.len == 0 {
		return error('config: at least one site is required')
	}
	if cfg.admin.enabled && cfg.admin.token == '' {
		host, _ := parse_listen(cfg.admin.listen)!
		if !is_loopback_host(host) {
			return error('admin: a non-loopback listener requires admin.token')
		}
	}
	for si, site in cfg.sites {
		parse_listen(site.listen)!
		if site.routes.len == 0 {
			return error('site ${si} (${site.listen}): no routes')
		}
		for ri, route in site.routes {
			where := 'site ${si} route ${ri} (${route.handler.kind})'
			if route.match.path == '' {
				return error('${where}: empty match path')
			}
			match route.handler.kind {
				'static', 'dav', 'filemanager' {
					if route.handler.root == '' {
						return error('${where}: root is empty')
					}
					root := resolve_root(cfg.base_dir, route.handler.root)
					if !os.is_dir(root) {
						return error('${where}: root is not a directory: ${root}')
					}
				}
				'proxy' {
					if route.handler.upstream == '' {
						return error('${where}: upstream is empty')
					}
					if !route.handler.upstream.starts_with('http://')
						&& !route.handler.upstream.starts_with('https://') {
						return error('${where}: upstream must start with http:// or https://')
					}
				}
				'redirect' {
					if route.handler.to == '' {
						return error('${where}: to is empty')
					}
				}
				'respond', 'health' {}
				else {
					return error('${where}: unknown handler')
				}
			}
			if route.handler.status != 0
				&& (route.handler.status < 100 || route.handler.status > 599) {
				return error('${where}: invalid status ${route.handler.status}')
			}
		}
	}
}

// resolve_root returns an absolute filesystem path for a handler root.
pub fn resolve_root(base_dir string, root string) string {
	if os.is_abs_path(root) {
		return os.abs_path(root)
	}
	base := if base_dir == '' { os.getwd() } else { base_dir }
	return os.abs_path(os.join_path(base, root))
}

fn normalize_mount_prefix(prefix string) string {
	mut p := prefix.trim_space()
	if p == '' {
		return '/'
	}
	if !p.starts_with('/') {
		p = '/' + p
	}
	for p.len > 1 && p.ends_with('/') {
		p = p[..p.len - 1]
	}
	return p
}

fn prefix_from_match(pattern string) string {
	p := pattern.trim_space()
	if p == '' || p == '*' {
		return '/'
	}
	mut prefix := p
	if prefix.ends_with('/*') {
		prefix = prefix[..prefix.len - 2]
	} else {
		star := prefix.index_u8(`*`)
		if star >= 0 {
			prefix = prefix[..star]
			slash := prefix.last_index_u8(`/`)
			if slash >= 0 {
				prefix = prefix[..slash]
			}
		}
	}
	return normalize_mount_prefix(prefix)
}

fn normalize_hosts(hosts []string) []string {
	mut out := []string{}
	for item in hosts {
		for part in item.split(',') {
			h := part.trim_space().to_lower().trim_right('.')
			if h != '' {
				out << h
			}
		}
	}
	return out
}

fn listen_key(host string, port int) string {
	h := if host.contains(':') && !host.starts_with('[') { '[${host}]' } else { host }
	return '${h}:${port}'
}

// parse_listen parses ":8080", "8080", "127.0.0.1:8080", "localhost:8080",
// or "[::1]:8080".
pub fn parse_listen(raw string) !(string, int) {
	s := raw.trim_space()
	if s == '' {
		return error('listen is empty')
	}
	if is_all_digits(s) {
		port := strconv.atoi(s) or { return error('invalid listen "${raw}"') }
		if port < 0 || port > 65535 {
			return error('invalid port in listen "${raw}"')
		}
		return '', port
	}
	mut host := ''
	mut port_text := ''
	if s.starts_with('[') {
		end := s.index_u8(`]`)
		if end < 0 {
			return error('invalid IPv6 listen "${raw}"')
		}
		host = s[1..end]
		rest := s[end + 1..]
		if !rest.starts_with(':') {
			return error('listen "${raw}" has no port')
		}
		port_text = rest[1..]
	} else {
		colon := s.last_index_u8(`:`)
		if colon < 0 {
			return error('listen "${raw}" has no port')
		}
		host = s[..colon]
		port_text = s[colon + 1..]
	}
	if port_text == '' {
		return error('listen "${raw}" has no port')
	}
	port := strconv.atoi(port_text) or { return error('invalid port in listen "${raw}"') }
	if port < 0 || port > 65535 {
		return error('invalid port in listen "${raw}"')
	}
	return host.trim_space(), port
}

pub fn listen_host_port(key string) !(string, int) {
	return parse_listen(key)
}

fn is_all_digits(s string) bool {
	if s == '' {
		return false
	}
	for c in s {
		if c < `0` || c > `9` {
			return false
		}
	}
	return true
}

fn is_loopback_host(host string) bool {
	h := host.trim_space().to_lower()
	if h == '' {
		return false
	}
	if h == 'localhost' || h == '::1' || h == '[::1]' || h == '0:0:0:0:0:0:0:1' {
		return true
	}
	if h.starts_with('127.') {
		return true
	}
	return false
}
