module http

import net
import strconv
import time

// Handler handles one request. The default on_accept hook runs every
// connection in its own thread.
pub type Handler = fn (mut req Request, mut res Response) !

// AcceptHook decides how an accepted connection is scheduled. Use
// spawn_accept for a thread per connection, inline_accept to serve in the
// accept loop, or your own pool/queue implementation.
pub type AcceptHook = fn (c Conn)

// Config controls the listener and request limits.
pub struct Config {
pub mut:
	host              string = '127.0.0.1'
	port              int    = 8080
	backlog           int    = 128
	max_header_size   int    = 16 * 1024
	max_body_size     int    = 8 * 1024 * 1024
	accept_timeout_ms int    = 0
	server_name       string = 'touse-http'
	on_accept         ?AcceptHook
}

// Server is a tinyhttpd-style blocking HTTP server.
pub struct Server {
pub mut:
	config Config
	routes map[string]Handler
	allow  map[string][]string
mut:
	listener       int = -1
	stop_requested bool
}

// new_server creates a server with routes initialized.
pub fn new_server(config Config) &Server {
	return &Server{
		config:   config
		routes:   map[string]Handler{}
		allow:    map[string][]string{}
		listener: -1
	}
}

// route registers a handler for an exact method and path. The method name is
// uppercased; `*` matches any method.
pub fn (mut s Server) route(method string, path string, handler Handler) {
	m := method.to_upper()
	p := normalize_path(path)
	s.routes['${m} ${p}'] = handler
	mut methods := s.allow[p] or { []string{} }
	if m !in methods {
		methods << m
	}
	s.allow[p] = methods
}

// get registers a GET handler.
pub fn (mut s Server) get(path string, handler Handler) {
	s.route('GET', path, handler)
}

// post registers a POST handler.
pub fn (mut s Server) post(path string, handler Handler) {
	s.route('POST', path, handler)
}

// put registers a PUT handler.
pub fn (mut s Server) put(path string, handler Handler) {
	s.route('PUT', path, handler)
}

// patch registers a PATCH handler.
pub fn (mut s Server) patch(path string, handler Handler) {
	s.route('PATCH', path, handler)
}

// delete registers a DELETE handler.
pub fn (mut s Server) delete(path string, handler Handler) {
	s.route('DELETE', path, handler)
}

// head registers a HEAD handler explicitly.
pub fn (mut s Server) head(path string, handler Handler) {
	s.route('HEAD', path, handler)
}

// any registers a handler for every method on the path.
pub fn (mut s Server) any(path string, handler Handler) {
	s.route('*', path, handler)
}

// listen creates and binds the listening socket. Calling it twice is a no-op.
pub fn (mut s Server) listen() ! {
	if s.listener >= 0 {
		return
	}
	// dont use net.resolve_addrs
	addrs := resolve_listen_addrs(s.config.host, s.config.port)!
	mut last_err := error('http: no usable address or $addrs')
	for a in addrs {
		mut bound := a
		fd := open_tcp_listener(&bound, s.config.backlog) or {
			eprintln('http: cannot listen on ${bound.str()}: ${err}')
			last_err = err
			continue
		}
		set_accept_timeout(fd, s.config.accept_timeout_ms)
		s.listener = fd
		s.stop_requested = false
		return
	}
	return last_err
}

// serve runs the blocking accept loop.
pub fn (mut s Server) serve() ! {
	s.run()!
}

// run starts listening if needed and runs until stop() is called.
pub fn (mut s Server) run() ! {
	if s.listener < 0 {
		s.listen()!
	}
	defer {
		s.stop()
	}
	s.accept_loop()!
}

// stop asks the accept loop to exit and closes the listening socket.
pub fn (mut s Server) stop() {
	s.stop_requested = true
	listener := s.listener
	s.listener = -1
	if listener >= 0 {
		shutdown_socket(listener)
		close_socket(listener)
	}
}

// bound_port returns the actual listening port (useful with port: 0).
pub fn (s &Server) bound_port() !int {
	if s.listener < 0 {
		return error('http: server is not listening')
	}
	a := net.addr_from_socket_handle(s.listener)
	return int(a.port()!)
}

fn (mut s Server) accept_loop() ! {
	hook := s.config.on_accept or { spawn_accept }
	listener := s.listener
	for {
		if s.stop_requested {
			break
		}
		fd := accept_socket(listener)
		if fd < 0 {
			if s.stop_requested {
				break
			}
			code := net.error_code()
			if code in [net.error_ewouldblock, net.error_eagain, net.error_eintr] {
				continue
			}
			eprintln('http: accept() failed (${code})')
			return error('http: accept() failed (${code})')
		}
		hook(Conn{
			fd:     fd
			peer:   peer_string(fd)
			server: s
		})
	}
}

// Conn is one accepted connection. Conn.serve is public so a custom thread
// pool can call it directly.
pub struct Conn {
pub:
	fd     int
	peer   string
	server &Server
}

// serve reads one request, runs its handler, writes one response and closes.
pub fn (c Conn) serve() {
	defer {
		close_socket(c.fd)
	}
	c.serve_request()
}

// spawn_accept starts one thread per connection. This is the default hook.
pub fn spawn_accept(c Conn) {
	spawn serve_conn(c)
}

fn serve_conn(c Conn) {
	c.serve()
}

// inline_accept serves the connection in the accept loop itself.
pub fn inline_accept(c Conn) {
	c.serve()
}

fn (c Conn) serve_request() {
	server := c.server
	mut tmp := []u8{len: 4096}
	mut buf := []u8{cap: 4096}
	mut prev_len := usize(0)
	mut parsed := PicoResult{
		status: -2
	}
	for {
		parsed = parse_request(buf, prev_len)
		if parsed.status > 0 {
			if parsed.status > server.config.max_header_size {
				write_error(c.fd, 'GET', 431, server.config.server_name)
				return
			}
			break
		}
		if parsed.status == -1 {
			write_error(c.fd, 'GET', 400, server.config.server_name)
			return
		}
		if buf.len > server.config.max_header_size {
			write_error(c.fd, 'GET', 431, server.config.server_name)
			return
		}
		prev_len = usize(buf.len)
		n := recv_some(c.fd, mut tmp)
		if n <= 0 {
			return
		}
		buf << tmp[..n]
	}
	p := parsed.req
	mut header_map := map[string]string{}
	mut content_lengths := []string{}
	mut transfer_encoding := ''
	mut expect_value := ''
	for h in p.headers {
		name := h.name.to_lower()
		value := h.value.trim_space()
		match name {
			'content-length' {
				content_lengths << value
			}
			'transfer-encoding' {
				transfer_encoding = value
			}
			'expect' {
				expect_value = value
			}
			else {}
		}
		if name in header_map {
			header_map[name] = header_map[name] + ', ' + value
		} else {
			header_map[name] = value
		}
	}
	version := '1.${p.version}'
	if transfer_encoding != '' {
		write_error(c.fd, p.method, 501, server.config.server_name)
		return
	}
	mut content_length := i64(0)
	if content_lengths.len > 1 {
		write_error(c.fd, p.method, 400, server.config.server_name)
		return
	}
	if content_lengths.len == 1 {
		content_length = strconv.atoi64(content_lengths[0]) or {
			write_error(c.fd, p.method, 400, server.config.server_name)
			return
		}
		if content_length < 0 {
			write_error(c.fd, p.method, 400, server.config.server_name)
			return
		}
		if content_length > i64(server.config.max_body_size) {
			write_error(c.fd, p.method, 413, server.config.server_name)
			return
		}
	}
	if expect_value != '' {
		if version == '1.1' && expect_value.to_lower() == '100-continue' {
			if content_length > 0 {
				send_all(c.fd, 'HTTP/1.1 100 Continue\r\n\r\n'.bytes()) or {
					eprintln('http: writing 100-continue to ${c.peer} failed: ${err}')
					return
				}
			}
		} else {
			write_error(c.fd, p.method, 417, server.config.server_name)
			return
		}
	}
	target := p.path
	mut path := target
	mut query := ''
	qi := target.index_u8(`?`)
	if qi >= 0 {
		path = target[..qi]
		query = target[qi + 1..]
	}
	if path != '*' && !path.starts_with('/') {
		write_error(c.fd, p.method, 400, server.config.server_name)
		return
	}
	mut body := []u8{cap: int(content_length)}
	consumed := parsed.status
	if consumed < buf.len {
		body << buf[consumed..]
	}
	for body.len < int(content_length) {
		n := recv_some(c.fd, mut tmp)
		if n <= 0 {
			return
		}
		body << tmp[..n]
	}
	if body.len > int(content_length) {
		body = body[..int(content_length)]
	}
	mut req := Request{
		method:       p.method
		path:         path
		raw_target:   target
		query_string: query
		version:      version
		headers:      header_map
		body:         body
		remote:       c.peer
	}
	mut res := new_response()
	server.handle_request(mut req, mut res)
	write_response(c.fd, req.method, res, server.config.server_name) or {
		eprintln('http: writing response to ${c.peer} failed: ${err}')
	}
}

fn (s &Server) handle_request(mut req Request, mut res Response) {
	if h := s.lookup(req.method, req.path) {
		h(mut req, mut res) or {
			eprintln('http: handler ${req.method} ${req.path} failed: ${err}')
			res.headers = map[string]string{}
			if err is JsonBodyError {
				res.set_status(400)
				res.text('invalid json body\n')
			} else {
				res.set_status(500)
				res.text('internal server error\n')
			}
		}
		return
	}
	if req.path in s.allow {
		res.set_status(405)
		res.header('Allow', allow_header(s.allow[req.path]))
		res.text('method not allowed\n')
	} else {
		res.set_status(404)
		res.text('not found\n')
	}
}

fn (s &Server) lookup(method string, path string) ?Handler {
	key := '${method} ${path}'
	if key in s.routes {
		return s.routes[key]
	}
	any_key := '* ${path}'
	if any_key in s.routes {
		return s.routes[any_key]
	}
	if method == 'HEAD' {
		get_key := 'GET ${path}'
		if get_key in s.routes {
			return s.routes[get_key]
		}
	}
	return none
}

fn write_error(fd int, method string, status int, server_name string) {
	mut res := new_response()
	res.set_status(status)
	res.text('${status} ${status_text(status)}\n')
	write_response(fd, method, res, server_name) or {
		eprintln('http: writing ${status} response failed: ${err}')
	}
}

fn write_response(fd int, method string, res Response, server_name string) ! {
	mut out := []u8{cap: 512}
	out << 'HTTP/1.1 ${res.status} ${status_text(res.status)}\r\n'.bytes()
	mut has_date := false
	mut has_server := false
	for k, v in res.headers {
		lk := k.to_lower()
		if lk == 'content-length' || lk == 'connection' {
			continue
		}
		if lk == 'date' {
			has_date = true
		}
		if lk == 'server' {
			has_server = true
		}
		out << '${sanitize_header(k)}: ${sanitize_header(v)}\r\n'.bytes()
	}
	if !has_date {
		out << 'Date: ${time.now().http_header_string()}\r\n'.bytes()
	}
	if !has_server {
		out << 'Server: ${sanitize_header(server_name)}\r\n'.bytes()
	}
	no_body := method == 'HEAD' || res.status == 204 || res.status == 304
		|| (res.status >= 100 && res.status < 200)
	if method == 'HEAD' {
		out << 'Content-Length: ${res.body.len}\r\n'.bytes()
	} else if res.status != 204 && res.status != 304 && !(res.status >= 100 && res.status < 200) {
		out << 'Content-Length: ${res.body.len}\r\n'.bytes()
	}
	out << 'Connection: close\r\n\r\n'.bytes()
	send_all(fd, out)!
	if !no_body && res.body.len > 0 {
		send_all(fd, res.body)!
	}
}

fn allow_header(methods []string) string {
	mut out := methods.clone()
	if 'GET' in out && 'HEAD' !in out {
		out << 'HEAD'
	}
	return out.join(', ')
}

fn normalize_path(path string) string {
	if path == '' {
		return '/'
	}
	if path != '*' && !path.starts_with('/') {
		return '/' + path
	}
	return path
}

fn status_text(code int) string {
	return match code {
		100 { 'Continue' }
		101 { 'Switching Protocols' }
		200 { 'OK' }
		201 { 'Created' }
		202 { 'Accepted' }
		204 { 'No Content' }
		301 { 'Moved Permanently' }
		302 { 'Found' }
		304 { 'Not Modified' }
		307 { 'Temporary Redirect' }
		308 { 'Permanent Redirect' }
		400 { 'Bad Request' }
		401 { 'Unauthorized' }
		403 { 'Forbidden' }
		404 { 'Not Found' }
		405 { 'Method Not Allowed' }
		408 { 'Request Timeout' }
		411 { 'Length Required' }
		413 { 'Payload Too Large' }
		414 { 'URI Too Long' }
		417 { 'Expectation Failed' }
		431 { 'Request Header Fields Too Large' }
		500 { 'Internal Server Error' }
		501 { 'Not Implemented' }
		503 { 'Service Unavailable' }
		else { 'Unknown' }
	}
}
