module haddy

import net
import os
import time
import touse.http

// HaddyFixture is a disposable document root under the approved temp dir.
struct HaddyFixture {
	base string
	root string
}

fn hd_fixture(name string) HaddyFixture {
	base := os.join_path('/mnt/sda5/ostmp/opencode', 'touse_haddy_${name}')
	os.rmdir_all(base) or {}
	root := os.join_path(base, 'root')
	os.mkdir_all(root) or { panic('mkdir: ${err}') }
	os.write_file(os.join_path(root, 'index.html'), '<h1>hi</h1>') or { panic('write: ${err}') }
	os.write_file(os.join_path(root, 'hello.txt'), 'hello world') or { panic('write: ${err}') }
	return HaddyFixture{
		base: base
		root: root
	}
}

fn hd_fetch(port int, raw string) string {
	mut conn := net.dial_tcp('127.0.0.1:${port}') or { panic('dial: ${err}') }
	defer {
		conn.close() or {}
	}
	conn.set_read_timeout(3 * time.second)
	conn.write_string(raw) or { panic('write: ${err}') }
	mut out := []u8{}
	mut chunk := []u8{len: 4096}
	for {
		n := conn.read(mut chunk) or { break }
		if n <= 0 {
			break
		}
		out << chunk[..n]
	}
	return out.bytestr()
}

fn hd_req(port int, method string, path string, headers []string, body string) string {
	mut raw := '${method} ${path} HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nConnection: close\r\n'
	for h in headers {
		raw += h + '\r\n'
	}
	if body.len > 0 {
		raw += 'Content-Length: ${body.len}\r\n'
	}
	raw += '\r\n' + body
	return hd_fetch(port, raw)
}

fn hd_status(resp string) int {
	line := resp.all_before('\r\n')
	parts := line.split(' ')
	if parts.len < 2 {
		return 0
	}
	return parts[1].int()
}

fn hd_header(resp string, name string) string {
	key := name.to_lower()
	for line in resp.split('\r\n') {
		if line.to_lower().starts_with(key + ':') {
			return line.all_after(':').trim_space()
		}
	}
	return ''
}

fn hd_body(resp string) string {
	idx := resp.index('\r\n\r\n') or { return '' }
	return resp[idx + 4..]
}

fn hd_request(method string, path string, host string, headers map[string]string) http.Request {
	mut h := map[string]string{}
	h['host'] = host
	for name, value in headers {
		h[name.to_lower()] = value
	}
	return http.Request{
		method:  method
		path:    path
		headers: h
	}
}

fn hd_run_server(mut server http.Server) {
	server.run() or {}
}

fn hd_upstream_handler(mut req http.Request, mut res http.Response) ! {
	res.header('X-Upstream', 'yes')
	res.set_status(200)
	res.write('${req.method} ${req.path}?${req.query_string} body=${req.body_text()}'.bytes())
}

fn hd_listen_ok(raw string) bool {
	parse_listen(raw) or { return false }
	return true
}

fn test_parse_listen() {
	host, port := parse_listen(':8080') or { panic(err) }
	assert host == ''
	assert port == 8080
	h2, p2 := parse_listen('127.0.0.1:0') or { panic(err) }
	assert h2 == '127.0.0.1'
	assert p2 == 0
	h3, p3 := parse_listen('[::1]:2019') or { panic(err) }
	assert h3 == '::1'
	assert p3 == 2019
	_, p4 := parse_listen('9090') or { panic(err) }
	assert p4 == 9090
	assert !hd_listen_ok('nope')
}

fn test_parse_json_config() {
	text := '{"admin":{"enabled":false},"sites":[{"listen":"127.0.0.1:0","hosts":["Example.COM"],"routes":[{"match":{"path":"/api/*"},"handler":{"type":"respond","status":201,"body":"ok"}}]}]}'
	cfg := parse_json_config(text, '/tmp') or { panic(err) }
	assert cfg.sites.len == 1
	assert cfg.sites[0].listen == '127.0.0.1:0'
	assert cfg.sites[0].hosts == ['example.com']
	assert cfg.sites[0].routes[0].handler.kind == 'respond'
	assert cfg.sites[0].routes[0].handler.prefix == '/api'
	assert cfg.sites[0].routes[0].handler.status == 201
	assert cfg.sites[0].routes[0].handler.body == 'ok'
}

fn test_parse_haddyfile() {
	text := '
{
	admin on
	admin_token s3cret
}

127.0.0.1:0 {
	host example.com
	route /api/* {
		proxy {
			upstream http://127.0.0.1:9000
			strip_prefix /api
			preserve_host
		}
	}
	route GET /health {
		health {
			body "all good"
		}
	}
	static {
		root ./public
		listing
	}
}
'
	cfg := parse_haddyfile(text, '/tmp') or { panic(err) }
	assert cfg.admin.enabled
	assert cfg.admin.token == 's3cret'
	assert cfg.sites.len == 1
	assert cfg.sites[0].hosts == ['example.com']
	assert cfg.sites[0].routes.len == 3
	p := cfg.sites[0].routes[0]
	assert p.handler.kind == 'proxy'
	assert p.handler.upstream == 'http://127.0.0.1:9000'
	assert p.handler.strip_prefix == '/api'
	assert p.handler.prefix == '/api'
	assert p.handler.preserve_host
	h := cfg.sites[0].routes[1]
	assert h.handler.kind == 'health'
	assert h.match.methods == ['GET']
	assert h.handler.body == 'all good'
	s := cfg.sites[0].routes[2]
	assert s.handler.kind == 'static'
	assert s.handler.listing
	assert s.handler.prefix == '/'
}

fn test_match_request() {
	req := hd_request('GET', '/api/x', 'example.com', {
		'accept': 'application/json'
	})
	assert match_request(Match{
		path: '/api/*'
	}, &req)
	assert !match_request(Match{
		path: '/other/*'
	}, &req)
	assert match_request(Match{
		path:    '/*'
		methods: ['GET']
	}, &req)
	assert !match_request(Match{
		path:    '/*'
		methods: ['POST']
	}, &req)
	assert match_request(Match{
		path:  '/*'
		hosts: ['example.com']
	}, &req)
	assert match_request(Match{
		path:  '/*'
		hosts: ['*.com']
	}, &req)
	assert !match_request(Match{
		path:  '/*'
		hosts: ['*.org']
	}, &req)
	assert match_request(Match{
		path:    '/*'
		headers: {
			'accept': '*'
		}
	}, &req)
	assert match_request(Match{
		path:    '/*'
		headers: {
			'accept': 'application/*'
		}
	}, &req)
	assert !match_request(Match{
		path:    '/*'
		headers: {
			'x-missing': '*'
		}
	}, &req)
	assert match_request(Match{
		path:    '/*'
		headers: {
			'x-missing': '!*'
		}
	}, &req)
}

fn test_upstream_parse() {
	up := parse_upstream('http://127.0.0.1:9000/api') or { panic(err) }
	assert up.host == '127.0.0.1'
	assert up.port == 9000
	assert up.base_path == '/api'
	up2 := parse_upstream('example.com') or { panic(err) }
	assert up2.host == 'example.com'
	assert up2.port == 80
	up3 := parse_upstream('http://[::1]:8080') or { panic(err) }
	assert up3.host == '::1'
	assert up3.port == 8080
	if _ := parse_upstream('https://example.com') {
		assert false
	}
}

fn test_launcher_builtin_handlers() {
	fx := hd_fixture('builtin')
	mut cfg := Config{
		admin: AdminConfig{
			enabled: false
		}
		sites: [
			Site{
				listen: '127.0.0.1:0'
				routes: [
					Route{
						match:   Match{
							path: '/health'
						}
						handler: HandlerConfig{
							kind: 'health'
							body: 'ok\n'
						}
					},
					Route{
						match:   Match{
							path: '/go/*'
						}
						handler: HandlerConfig{
							kind:   'redirect'
							to:     '/target'
							status: 301
						}
					},
					Route{
						match:   Match{
							path: '/files/*'
						}
						handler: HandlerConfig{
							kind: 'static'
							root: fx.root
						}
					},
					Route{
						match:   Match{
							path: '/fm/*'
						}
						handler: HandlerConfig{
							kind: 'filemanager'
							root: fx.root
						}
					},
					Route{
						match:   Match{
							path: '/*'
						}
						handler: HandlerConfig{
							kind: 'respond'
							body: 'fallback'
						}
					},
				]
			},
		]
	}
	cfg.prepare() or { panic(err) }
	mut l := new_launcher(cfg, '')
	l.start() or { panic(err) }
	defer {
		l.stop()
		l.wait()
	}
	port := l.port('127.0.0.1:0') or { panic(err) }

	health := hd_req(port, 'GET', '/health', [], '')
	assert hd_status(health) == 200
	assert hd_body(health) == 'ok\n'

	redir := hd_req(port, 'GET', '/go/x', [], '')
	assert hd_status(redir) == 301
	assert hd_header(redir, 'Location') == '/target'

	stat := hd_req(port, 'GET', '/files/', [], '')
	assert hd_status(stat) == 200
	assert hd_body(stat) == '<h1>hi</h1>'

	file := hd_req(port, 'GET', '/files/hello.txt', [], '')
	assert hd_status(file) == 200
	assert hd_body(file) == 'hello world'

	fm := hd_req(port, 'GET', '/fm/', [], '')
	assert hd_status(fm) == 200
	assert hd_body(fm).contains('hello.txt')

	miss := hd_req(port, 'GET', '/nope', [], '')
	assert hd_status(miss) == 200
	assert hd_body(miss) == 'fallback'
}

fn test_launcher_proxy() {
	mut upstream := http.new_server(http.Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
		access_log:        false
	})
	upstream.mount('/api', hd_upstream_handler)
	upstream.listen() or { panic(err) }
	up_port := upstream.bound_port() or { panic(err) }
	up_thread := spawn hd_run_server(mut upstream)

	mut cfg := Config{
		sites: [
			Site{
				listen: '127.0.0.1:0'
				routes: [
					Route{
						match:   Match{
							path: '/p/*'
						}
						handler: HandlerConfig{
							kind:         'proxy'
							upstream:     'http://127.0.0.1:${up_port}/api'
							strip_prefix: '/p'
						}
					},
				]
			},
		]
	}
	cfg.admin.enabled = false
	cfg.prepare() or { panic(err) }
	mut l := new_launcher(cfg, '')
	l.start() or { panic(err) }
	defer {
		l.stop()
		l.wait()
		upstream.stop()
		up_thread.wait()
	}
	port := l.port('127.0.0.1:0') or { panic(err) }

	resp := hd_req(port, 'POST', '/p/echo?x=1', ['X-Test: abc'], 'hello')
	assert hd_status(resp) == 200
	assert hd_header(resp, 'X-Upstream') == 'yes'
	body := hd_body(resp)
	assert body.contains('POST')
	assert body.contains('/api/echo')
	assert body.contains('x=1')
	assert body.contains('body=hello')

	// A request path that is below the prefix keeps its suffix.
	resp2 := hd_req(port, 'GET', '/p/deep/path', [], '')
	assert hd_status(resp2) == 200
	assert hd_body(resp2).contains('/api/deep/path')

	// HEAD must not wait for an upstream body.
	head := hd_req(port, 'HEAD', '/p/echo', [], '')
	assert hd_status(head) == 200
	assert hd_body(head) == ''
}

fn test_launcher_admin() {
	mut cfg := Config{
		admin: AdminConfig{
			enabled: true
			token:   's3cret'
		}
		sites: [
			Site{
				listen: '127.0.0.1:0'
				routes: [
					Route{
						match:   Match{
							path: '/*'
						}
						handler: HandlerConfig{
							kind: 'respond'
							body: 'v1'
						}
					},
				]
			},
		]
	}
	cfg.prepare() or { panic(err) }
	mut l := new_launcher(cfg, '')
	l.start() or { panic(err) }
	defer {
		l.stop()
		l.wait()
	}
	site_port := l.port('127.0.0.1:0') or { panic(err) }

	denied := hd_req(site_port, 'GET', '/adm/health', [], '')
	assert hd_status(denied) == 401

	ok := hd_req(site_port, 'GET', '/adm/health', ['X-Admin-Token: s3cret'], '')
	assert hd_status(ok) == 200
	assert hd_body(ok).contains('"status":"ok"')

	bearer := hd_req(site_port, 'GET', '/adm/status', ['Authorization: Bearer s3cret'], '')
	assert hd_status(bearer) == 200
	assert hd_body(bearer).contains('"sites":1')
	assert hd_body(bearer).contains('"stats"')
	assert hd_body(bearer).contains('"requests_total"')

	conf := hd_req(site_port, 'GET', '/adm/config', ['X-Admin-Token: s3cret'], '')
	assert hd_status(conf) == 200
	assert hd_body(conf).contains('"sites"')

	before := hd_req(site_port, 'GET', '/', [], '')
	assert hd_body(before) == 'v1'

	// Hot reload through POST /load on the same virtual listen address.
	next := '
127.0.0.1:0 {
	respond {
		body "v2"
	}
}
'
	loaded := hd_req(site_port, 'POST', '/adm/load', [
		'X-Admin-Token: s3cret',
		'Content-Type: text/haddyfile',
	], next)
	assert hd_status(loaded) == 200
	after := hd_req(site_port, 'GET', '/', [], '')
	assert hd_body(after) == 'v2'

	// /reload requires a config path, which this launcher does not have.
	reload := hd_req(site_port, 'POST', '/adm/reload', ['X-Admin-Token: s3cret'], '')
	assert hd_status(reload) == 400

	// /adm requests are part of the same counters.
	stats := hd_req(site_port, 'GET', '/adm/status', ['X-Admin-Token: s3cret'], '')
	assert hd_status(stats) == 200
	assert hd_body(stats).contains('"requests_total"')

	reset := hd_req(site_port, 'POST', '/adm/stats/reset', ['X-Admin-Token: s3cret'], '')
	assert hd_status(reset) == 200
	after_reset := hd_req(site_port, 'GET', '/adm/status', ['X-Admin-Token: s3cret'], '')
	assert hd_status(after_reset) == 200
	assert hd_body(after_reset).contains('"requests_total"')
}

fn test_admin_non_loopback_requires_token() {
	mut cfg := Config{
		admin: AdminConfig{
			enabled: true
		}
		sites: [
			Site{
				listen: '0.0.0.0:0'
				routes: [
					Route{
						match:   Match{
							path: '/*'
						}
						handler: HandlerConfig{
							kind: 'health'
						}
					},
				]
			},
		]
	}
	cfg.prepare() or { panic(err) }
	cfg.validate() or {
		assert err.msg().contains('token')
		return
	}
	assert false
}

fn test_examples_load() {
	examples := os.join_path(os.dir(os.abs_path(@FILE)), '..', 'examples')
	hf := load_config(os.join_path(examples, 'Haddyfile')) or { panic(err) }
	hf.validate() or { panic(err) }
	assert hf.sites.len == 1
	js := load_config(os.join_path(examples, 'haddy.json')) or { panic(err) }
	js.validate() or { panic(err) }
	assert js.sites.len == 1
}

fn test_admin_reload_from_file() {
	fx := hd_fixture('reload')
	cfg_path := os.join_path(fx.base, 'Haddyfile')
	first := '
{
	admin on
	admin_token tok
}

127.0.0.1:0 {
	respond {
		body "one"
	}
}
'
	os.write_file(cfg_path, first) or { panic(err) }
	cfg := load_config(cfg_path) or { panic(err) }
	mut l := new_launcher(cfg, cfg_path)
	l.start() or { panic(err) }
	defer {
		l.stop()
		l.wait()
	}
	site_port := l.port('127.0.0.1:0') or { panic(err) }

	assert hd_body(hd_req(site_port, 'GET', '/', [], '')) == 'one'

	second := '
{
	admin on
	admin_token tok
}

127.0.0.1:0 {
	respond {
		body "two"
	}
}
'
	os.write_file(cfg_path, second) or { panic(err) }
	resp := hd_req(site_port, 'POST', '/adm/reload', ['X-Admin-Token: tok'], '')
	assert hd_status(resp) == 200

	// The same listener keeps serving, with the new route table.
	assert hd_body(hd_req(site_port, 'GET', '/', [], '')) == 'two'
}
