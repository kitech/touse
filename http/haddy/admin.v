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
	stats   StatsSnapshot
}

struct AdminError {
	error string
}

// admin_handler serves the admin API under /adm on an existing listener. Any
// other path is passed to fallback, so the admin prefix wins over site routes.
pub fn (mut l Launcher) admin_handler(fallback http.Handler) http.Handler {
	return fn [l, fallback] (mut req http.Request, mut res http.Response) ! {
		if !l.config.admin.enabled || (req.path != '/adm' && !req.path.starts_with('/adm/')) {
			fallback(mut req, mut res)!
			return
		}
		if !admin_authorized(l, &req) {
			admin_unauthorized(mut res)
			return
		}
		path := if req.path == '/adm' { '/' } else { req.path[4..] }
		method := req.method.to_upper()
		match path {
			'/' {
				if method != 'GET' {
					admin_method_not_allowed(mut res, 'GET')
					return
				}
				res.json(AdminStatus{
					status:  'ok'
					sites:   l.config.sites.len
					listens: l.listens()
					admin:   '/adm'
					stats:   l.stats.snapshot()
				})
			}
			'/health' {
				if method != 'GET' {
					admin_method_not_allowed(mut res, 'GET')
					return
				}
				res.json(AdminHealth{
					status: 'ok'
				})
			}
			'/status' {
				if method != 'GET' {
					admin_method_not_allowed(mut res, 'GET')
					return
				}
				res.json(AdminStatus{
					status:  'ok'
					sites:   l.config.sites.len
					listens: l.listens()
					admin:   '/adm'
					stats:   l.stats.snapshot()
				})
			}
			'/config' {
				if method != 'GET' {
					admin_method_not_allowed(mut res, 'GET')
					return
				}
				res.json(l.config)
			}
			'/load' {
				if method != 'POST' {
					admin_method_not_allowed(mut res, 'POST')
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
			}
			'/reload' {
				if method != 'POST' {
					admin_method_not_allowed(mut res, 'POST')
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
			}
			'/stats/reset' {
				if method != 'POST' {
					admin_method_not_allowed(mut res, 'POST')
					return
				}
				l.stats.reset()
				res.json(AdminHealth{
					status: 'ok'
				})
			}
			else {
				res.set_status(404)
				res.text('not found\n')
			}
		}
	}
}

fn admin_base_dir(l &Launcher) string {
	if l.config_path.trim_space() != '' {
		return os.dir(os.abs_path(l.config_path))
	}
	return os.getwd()
}

fn admin_method_not_allowed(mut res http.Response, allow string) {
	res.set_status(405)
	res.header('Allow', allow)
	res.text('method not allowed\n')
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
