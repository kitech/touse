module haddy

import os
import touse.http

struct AdminHealth {
	status string
}

struct AdminStatus {
	status  string
	sites   int
	listens []string
	admin   string
}

struct AdminError {
	error string
}

pub fn (mut l Launcher) start_admin() ! {
	if !l.config.admin.enabled || l.admin_on {
		return
	}
	host, port := parse_listen(l.config.admin.listen)!
	mut server := http.new_server(http.Config{
		host:              host
		port:              port
		accept_timeout_ms: 20
	})
	server.get('/health', fn [l] (mut req http.Request, mut res http.Response) ! {
		if !admin_authorized(l, &req) {
			admin_unauthorized(mut res)
			return
		}
		res.json(AdminHealth{
			status: 'ok'
		})
	})
	server.get('/status', fn [l] (mut req http.Request, mut res http.Response) ! {
		if !admin_authorized(l, &req) {
			admin_unauthorized(mut res)
			return
		}
		res.json(AdminStatus{
			status:  'ok'
			sites:   l.config.sites.len
			listens: l.listens()
			admin:   l.config.admin.listen
		})
	})
	server.get('/config', fn [l] (mut req http.Request, mut res http.Response) ! {
		if !admin_authorized(l, &req) {
			admin_unauthorized(mut res)
			return
		}
		res.json(l.config)
	})
	server.post('/load', fn [l] (mut req http.Request, mut res http.Response) ! {
		if !admin_authorized(l, &req) {
			admin_unauthorized(mut res)
			return
		}
		text := req.body_text()
		if text.trim_space() == '' {
			res.set_status(400)
			res.json(AdminError{
				error: 'empty request body'
			})
			return
		}
		base := admin_base_dir(l)
		ctype := (req.header('content-type') or { '' }).to_lower()
		json_mode := ctype.contains('json') || text.trim_space().starts_with('{')
		mut cfg := Config{}
		if json_mode {
			cfg = parse_json_config(text, base) or {
				res.set_status(400)
				res.json(AdminError{
					error: err.msg()
				})
				return
			}
		} else {
			cfg = parse_haddyfile(text, base) or {
				res.set_status(400)
				res.json(AdminError{
					error: err.msg()
				})
				return
			}
		}
		l.apply(cfg) or {
			res.set_status(400)
			res.json(AdminError{
				error: err.msg()
			})
			return
		}
		res.json(AdminHealth{
			status: 'ok'
		})
	})
	server.post('/reload', fn [l] (mut req http.Request, mut res http.Response) ! {
		if !admin_authorized(l, &req) {
			admin_unauthorized(mut res)
			return
		}
		l.reload() or {
			res.set_status(400)
			res.json(AdminError{
				error: err.msg()
			})
			return
		}
		res.json(AdminHealth{
			status: 'ok'
		})
	})
	server.listen()!
	l.admin_server = server
	l.admin_on = true
	l.admin_worker = spawn serve_listener(mut server)
}

fn admin_base_dir(l &Launcher) string {
	if l.config_path.trim_space() != '' {
		return os.dir(os.abs_path(l.config_path))
	}
	return os.getwd()
}

fn admin_authorized(l &Launcher, req &http.Request) bool {
	token := l.config.admin.token
	if token == '' {
		return true
	}
	if got := req.header('x-admin-token') {
		if admin_token_eq(got.trim_space(), token) {
			return true
		}
	}
	auth := req.header('authorization') or { '' }
	if auth.len > 7 && auth[..7].to_lower() == 'bearer ' {
		if admin_token_eq(auth[7..].trim_space(), token) {
			return true
		}
	}
	return false
}

fn admin_token_eq(got string, want string) bool {
	if got.len != want.len || want.len == 0 {
		return false
	}
	mut diff := u8(0)
	for i in 0 .. want.len {
		diff |= got[i] ^ want[i]
	}
	return diff == 0
}

fn admin_unauthorized(mut res http.Response) {
	res.set_status(401)
	res.header('WWW-Authenticate', 'Bearer realm="haddy admin"')
	res.text('unauthorized\n')
}
