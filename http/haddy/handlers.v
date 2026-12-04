module haddy

import touse.http

const proxy_skip_request_headers = ['host', 'connection', 'keep-alive', 'proxy-authenticate',
	'proxy-authorization', 'proxy-connection', 'te', 'trailer', 'transfer-encoding', 'upgrade',
	'content-length']

const proxy_skip_response_headers = ['content-length', 'connection', 'keep-alive', 'trailer',
	'transfer-encoding', 'upgrade']

// build_handler turns one route's HandlerConfig into an http.Handler.
pub fn build_handler(cfg &Config, route Route) !http.Handler {
	h := route.handler
	mut wrapped := build_inner(cfg, h)!
	if h.headers.len > 0 {
		wrapped = with_headers(wrapped, h.headers)
	}
	if has_static_auth(h) {
		wrapped = with_auth(wrapped, h)
	}
	return wrapped
}

fn build_inner(cfg &Config, h HandlerConfig) !http.Handler {
	if h.kind == 'static' {
		return http.static_handler(http.StaticOptions{
			dir:     resolve_root(cfg.base_dir, h.root)
			prefix:  h.prefix
			index:   h.index
			listing: h.listing
		})
	}
	if h.kind == 'dav' {
		return http.dav_handler(http.DavOptions{
			root:             resolve_root(cfg.base_dir, h.root)
			prefix:           h.prefix
			realm:            h.realm
			basic_challenge:  h.basic_challenge
			bearer_challenge: h.bearer_challenge
		})
	}
	if h.kind == 'filemanager' {
		return http.filemanager_handler(http.FileManagerOptions{
			root:             resolve_root(cfg.base_dir, h.root)
			prefix:           h.prefix
			realm:            h.realm
			basic_challenge:  h.basic_challenge
			bearer_challenge: h.bearer_challenge
			title:            h.title
			read_only:        h.read_only
			allow_upload:     h.allow_upload
			max_edit_size:    h.max_edit_size
			max_upload_size:  h.max_upload_size
		})
	}
	if h.kind == 'proxy' {
		return proxy_handler(h)
	}
	if h.kind == 'redirect' {
		return redirect_handler(h)
	}
	if h.kind == 'respond' {
		return respond_handler(h)
	}
	if h.kind == 'health' {
		return health_handler(h)
	}
	return error('unknown handler type "${h.kind}"')
}

fn has_static_auth(h HandlerConfig) bool {
	return h.auth_user != '' || h.auth_pass != '' || h.auth_bearer != ''
}

fn with_headers(inner http.Handler, headers map[string]string) http.Handler {
	return fn [inner, headers] (mut req http.Request, mut res http.Response) ! {
		inner(mut req, mut res)!
		for name, value in headers {
			res.header(name, value)
		}
	}
}

fn with_auth(inner http.Handler, h HandlerConfig) http.Handler {
	user := h.auth_user
	pass := h.auth_pass
	bearer := h.auth_bearer
	realm := if h.realm.trim_space() != '' { h.realm } else { 'Restricted' }
	basic := h.basic_challenge
	bearer_challenge := h.bearer_challenge
	return fn [inner, user, pass, bearer, realm, basic, bearer_challenge] (mut req http.Request, mut res http.Response) ! {
		a := http.auth_options(&req)
		ok := (bearer != '' && a.bearer == bearer)
			|| (user != '' && a.user == user && a.pass == pass)
		if !ok {
			http.auth_unauthorized(realm, basic, bearer_challenge, mut res)
			return
		}
		inner(mut req, mut res)!
	}
}

fn redirect_handler(h HandlerConfig) http.Handler {
	return fn [h] (mut req http.Request, mut res http.Response) ! {
		target := redirect_target(h, &req)
		status := if h.status != 0 { h.status } else { 302 }
		res.redirect_with_status(target, status)
		for name, value in h.headers {
			res.header(name, value)
		}
	}
}

fn redirect_target(h HandlerConfig, req &http.Request) string {
	mut target := h.to
	uri := req.path + if req.query_string != '' { '?' + req.query_string } else { '' }
	target = target.replace('{uri}', uri)
	target = target.replace('{path}', req.path)
	target = target.replace('{query}', req.query_string)
	return target
}

fn respond_handler(h HandlerConfig) http.Handler {
	return fn [h] (mut req http.Request, mut res http.Response) ! {
		res.set_status(if h.status != 0 { h.status } else { 200 })
		has_ctype := 'Content-Type' in h.headers || 'content-type' in h.headers
		if !has_ctype {
			res.header('Content-Type', 'text/plain; charset=utf-8')
		}
		for name, value in h.headers {
			res.header(name, value)
		}
		res.write(h.body.bytes())
	}
}

fn health_handler(h HandlerConfig) http.Handler {
	return fn [h] (mut req http.Request, mut res http.Response) ! {
		res.set_status(if h.status != 0 { h.status } else { 200 })
		body := if h.body != '' { h.body } else { 'ok\n' }
		has_ctype := 'Content-Type' in h.headers || 'content-type' in h.headers
		if !has_ctype {
			res.header('Content-Type', 'text/plain; charset=utf-8')
		}
		for name, value in h.headers {
			res.header(name, value)
		}
		res.write(body.bytes())
	}
}

fn proxy_handler(h HandlerConfig) http.Handler {
	return fn [h] (mut req http.Request, mut res http.Response) ! {
		proxy_serve(h, mut req, mut res)!
	}
}
