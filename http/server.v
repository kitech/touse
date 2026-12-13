module http

import net
import strconv
import sync
import time
import vcp.tcchf

// accept_wake_ms is the internal accept poll interval used when the user sets
// accept_timeout_ms to 0, so stop() can wake a blocked accept.
const accept_wake_ms = 200

// Handler handles one request. The default on_accept hook runs every
// connection in its own thread.
pub type Handler = fn (mut req Request, mut res Response) !

// AcceptHook decides how an accepted connection is scheduled. Use
// spawn_accept for a thread per connection, inline_accept to serve in the
// accept loop, or your own pool/queue implementation.
pub type AcceptHook = fn (c Conn)

// PrefixRoute mounts a handler under a URL prefix.
pub struct PrefixRoute {
pub:
	prefix  string
	handler Handler
}

// AccessEntry is one nginx-style access log record.
pub struct AccessEntry {
pub:
	remote     string
	method     string
	target     string
	version    string
	status     int
	body_bytes int
	referer    string
	user_agent string
	time       time.Time
	duration   time.Duration
}

// AccessHook receives every access log entry. The default prints one combined
// log line to stdout.
pub type AccessHook = fn (entry AccessEntry)

// Config controls the listener and request limits.
pub struct Config {
pub mut:
	host                    string = '127.0.0.1'
	port                    int    = 8080
	backlog                 int    = 128
	max_header_size         int    = 16 * 1024
	max_body_size           int    = 8 * 1024 * 1024
	accept_timeout_ms       int    = 0
	read_header_timeout_ms  int    = 60000
	read_timeout_ms         int    = 60000
	write_timeout_ms        int    = 60000
	server_name             string = 'touse-http'
	on_accept               ?AcceptHook
	access_log              bool = true
	access_log_request_time bool = false
	on_access_log           ?AccessHook
}

// Server is a tinyhttpd-style blocking HTTP server.
pub struct Server {
pub mut:
	config        Config
	routes        map[string]Handler
	allow         map[string][]string
	prefix_routes []PrefixRoute
mut:
	listener       int = -1
	stop_requested bool
	access_mutex   &sync.Mutex
}

// new_server creates a server with routes initialized.
pub fn new_server(config Config) &Server {
	return &Server{
		config:        config
		routes:        map[string]Handler{}
		allow:         map[string][]string{}
		prefix_routes: []PrefixRoute{}
		listener:      -1
		access_mutex:  sync.new_mutex()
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

// mount registers a handler for a URL prefix. The exact prefix and
// prefix + '/' are matched; the longest prefix wins.
pub fn (mut s Server) mount(prefix string, handler Handler) {
	s.prefix_routes << PrefixRoute{
		prefix:  normalize_prefix(prefix)
		handler: handler
	}
}

fn normalize_prefix(prefix string) string {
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

fn validate_prefix(prefix string, owner string) ! {
	for c in prefix {
		if c < 32 || c == 127 {
			return error('${owner}: prefix contains control characters')
		}
		if c == `?` || c == `#` || c == `\\` {
			return error("${owner}: prefix contains \"?\", \"#\" or \"\\\"")
		}
	}
	for seg in prefix.split('/') {
		if seg == '..' {
			return error('${owner}: prefix contains ".."')
		}
	}
}

fn (s &Server) has_prefix_route(prefix string) bool {
	p := normalize_prefix(prefix)
	for route in s.prefix_routes {
		if route.prefix == p {
			return true
		}
	}
	return false
}

fn prefix_matches(prefix string, path string) bool {
	if prefix == '/' {
		return path.starts_with('/')
	}
	return path == prefix || path.starts_with(prefix + '/')
}

fn (s &Server) lookup_prefix(path string) ?Handler {
	mut best_len := -1
	mut best_idx := -1
	for i, pr in s.prefix_routes {
		if prefix_matches(pr.prefix, path) && pr.prefix.len > best_len {
			best_len = pr.prefix.len
			best_idx = i
		}
	}
	if best_idx >= 0 {
		return s.prefix_routes[best_idx].handler
	}
	return none
}

// listen creates and binds the listening socket. Calling it twice is a no-op.
pub fn (mut s Server) listen() ! {
	if s.listener >= 0 {
		return
	}
	// dont use net.resolve_addrs
	addrs := resolve_listen_addrs(s.config.host, s.config.port)!
	mut last_err := error('http: no usable address or ${addrs}')
	for a in addrs {
		mut bound := a
		fd := open_tcp_listener(&bound, s.config.backlog) or {
			eprintln('http: cannot listen on ${bound.str()}: ${err}')
			last_err = err
			continue
		}
		poll_ms := if s.config.accept_timeout_ms > 0 {
			s.config.accept_timeout_ms
		} else {
			accept_wake_ms
		}
		set_recv_timeout(fd, poll_ms)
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
	sw := time.new_stopwatch()
	set_recv_timeout(c.fd, 0)
	set_send_timeout(c.fd, server.config.write_timeout_ms)
	header_total := if server.config.read_header_timeout_ms > 0 {
		server.config.read_header_timeout_ms
	} else {
		server.config.read_timeout_ms
	}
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
				server.write_error(c.fd, c.peer, '-', '-', '-', 431, sw.elapsed())
				return
			}
			break
		}
		if parsed.status == -1 {
			server.write_error(c.fd, c.peer, '-', '-', '-', 400, sw.elapsed())
			return
		}
		if buf.len > server.config.max_header_size {
			server.write_error(c.fd, c.peer, '-', '-', '-', 431, sw.elapsed())
			return
		}
		prev_len = usize(buf.len)
		if header_total > 0 {
			remaining := header_total - int(sw.elapsed().milliseconds())
			if remaining <= 0 {
				server.write_error(c.fd, c.peer, '-', '-', '-', 408, sw.elapsed())
				return
			}
			set_recv_timeout(c.fd, remaining)
		}
		n := recv_some(c.fd, mut tmp)
		if n == -2 {
			server.write_error(c.fd, c.peer, '-', '-', '-', 408, sw.elapsed())
			return
		}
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
	if version == '1.1' && header_map['host'] == '' {
		server.write_error(c.fd, c.peer, p.method, p.path, version, 400, sw.elapsed())
		return
	}
	if transfer_encoding != '' {
		server.write_error(c.fd, c.peer, p.method, p.path, version, 501, sw.elapsed())
		return
	}
	mut content_length := i64(0)
	if content_lengths.len > 1 {
		server.write_error(c.fd, c.peer, p.method, p.path, version, 400, sw.elapsed())
		return
	}
	if content_lengths.len == 1 {
		content_length = strconv.atoi64(content_lengths[0]) or {
			server.write_error(c.fd, c.peer, p.method, p.path, version, 400, sw.elapsed())
			return
		}
		if content_length < 0 {
			server.write_error(c.fd, c.peer, p.method, p.path, version, 400, sw.elapsed())
			return
		}
		if content_length > i64(server.config.max_body_size) {
			server.write_error(c.fd, c.peer, p.method, p.path, version, 413, sw.elapsed())
			return
		}
	}
	if expect_value != '' {
		if version == '1.1' && expect_value.to_lower() == '100-continue' {
			if content_length > 0 {
				send_all(c.fd, 'HTTP/1.1 100 Continue\r\n\r\n'.bytes(), server.config.write_timeout_ms,
					time.new_stopwatch()) or {
					eprintln('http: writing 100-continue to ${c.peer} failed: ${err}')
					return
				}
			}
		} else {
			server.write_error(c.fd, c.peer, p.method, p.path, version, 417, sw.elapsed())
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
		server.write_error(c.fd, c.peer, p.method, p.path, version, 400, sw.elapsed())
		return
	}
	mut body := []u8{cap: int(content_length)}
	consumed := parsed.status
	if consumed < buf.len {
		body << buf[consumed..]
	}
	if server.config.read_timeout_ms <= 0 {
		set_recv_timeout(c.fd, 0)
	}
	for body.len < int(content_length) {
		if server.config.read_timeout_ms > 0 {
			remaining := server.config.read_timeout_ms - int(sw.elapsed().milliseconds())
			if remaining <= 0 {
				server.write_error(c.fd, c.peer, p.method, p.path, version, 408, sw.elapsed())
				return
			}
			set_recv_timeout(c.fd, remaining)
		}
		n := recv_some(c.fd, mut tmp)
		if n == -2 {
			server.write_error(c.fd, c.peer, p.method, p.path, version, 408, sw.elapsed())
			return
		}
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
	write_response(c.fd, req.method, res, server.config.server_name, server.config.write_timeout_ms) or {
		eprintln('http: writing response to ${c.peer} failed: ${err}')
	}
	server.log_access(AccessEntry{
		remote:     req.remote
		method:     req.method
		target:     req.raw_target
		version:    req.version
		status:     res.status
		body_bytes: response_body_bytes(req.method, res.status, res.body_len())
		referer:    req.headers['referer']
		user_agent: req.headers['user-agent']
		time:       time.now()
		duration:   sw.elapsed()
	})
}

fn (s &Server) handle_request(mut req Request, mut res Response) {
	if h := s.lookup(req.method, req.path) {
		run_handler(h, mut req, mut res)
		return
	}
	if req.path in s.allow {
		res.set_status(405)
		res.header('Allow', allow_header(s.allow[req.path]))
		res.text('method not allowed\n')
		return
	}
	if h := s.lookup_prefix(req.path) {
		run_handler(h, mut req, mut res)
		return
	}
	res.set_status(404)
	res.text('not found\n')
}

fn run_handler(h Handler, mut req Request, mut res Response) {
	h(mut req, mut res) or {
		eprintln('http: handler ${req.method} ${req.path} failed: ${err}')
		res.headers = map[string]string{}
		if mut err is JsonBodyError {
			res.set_status(400)
			res.text('invalid json body\n')
		} else {
			res.set_status(500)
			res.text('internal server error\n')
		}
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

fn (s &Server) write_error(fd int, peer string, method string, target string, version string, status int, elapsed time.Duration) {
	mut res := new_response()
	res.set_status(status)
	res.text('${status} ${status_text(status)}\n')
	write_response(fd, method, res, s.config.server_name, s.config.write_timeout_ms) or {
		eprintln('http: writing ${status} response failed: ${err}')
	}
	s.log_access(AccessEntry{
		remote:     peer
		method:     method
		target:     target
		version:    version
		status:     status
		body_bytes: response_body_bytes(method, status, res.body_len())
		time:       time.now()
		duration:   elapsed
	})
}

fn write_response(fd int, method string, res Response, server_name string, write_timeout_ms int) ! {
	mut out := []u8{cap: 512}
	out << 'HTTP/1.1 ${res.status} ${status_text(res.status)}\r\n'.bytes()
	mut has_date := false
	mut has_server := false
	mut has_content_type := false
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
		if lk == 'content-type' {
			has_content_type = true
		}
		out << '${sanitize_header(k)}: ${sanitize_header(v)}\r\n'.bytes()
	}
	if !has_content_type && (res.body.len > 0 || res.file_path != '') && res.status != 204
		&& res.status != 304 && !(res.status >= 100 && res.status < 200) {
		ct := if res.file_path != '' {
			mime_type_for(res.file_path)
		} else {
			sniff_content_type(res.body)
		}
		out << 'Content-Type: ${ct}\r\n'.bytes()
	}
	if !has_date {
		out << 'Date: ${time.utc().http_header_string()}\r\n'.bytes()
	}
	if !has_server {
		out << 'Server: ${sanitize_header(server_name)}\r\n'.bytes()
	}
	no_body := method == 'HEAD' || res.status == 204 || res.status == 304
		|| (res.status >= 100 && res.status < 200)
	content_length := res.body_len()
	if method == 'HEAD' {
		out << 'Content-Length: ${content_length}\r\n'.bytes()
	} else if res.status != 204 && res.status != 304 && !(res.status >= 100 && res.status < 200) {
		out << 'Content-Length: ${content_length}\r\n'.bytes()
	}
	out << 'Connection: close\r\n\r\n'.bytes()
	wsw := time.new_stopwatch()
	send_all(fd, out, write_timeout_ms, wsw)!
	if !no_body {
		if res.file_path != '' {
			send_file_body(fd, res.file_path, res.file_offset, res.file_length, write_timeout_ms,
				wsw)!
		} else if res.body.len > 0 {
			send_all(fd, res.body, write_timeout_ms, wsw)!
		}
	}
}

// log_access writes one access log entry, or forwards it to the custom hook.
fn (s &Server) log_access(entry AccessEntry) {
	if !s.config.access_log {
		return
	}
	if hook := s.config.on_access_log {
		hook(entry)
		return
	}
	line := s.format_access_line(entry)
	s.access_mutex.lock()
	println(line)
	flush_stdout()
	s.access_mutex.unlock()
}

fn (s &Server) format_access_line(entry AccessEntry) string {
	mut line := entry.line()
	if s.config.access_log_request_time {
		ms := entry.duration.milliseconds()
		line += ' ${ms / 1000}.${(ms % 1000):03d}'
	}
	return line
}

fn (e AccessEntry) line() string {
	request := if e.method == '' || e.method == '-' {
		'-'
	} else {
		'${e.method} ${e.target} HTTP/${e.version}'
	}
	remote := if e.remote == '' { '-' } else { e.remote }
	referer := if e.referer == '' { '-' } else { e.referer }
	ua := if e.user_agent == '' { '-' } else { e.user_agent }
	ts := e.time.custom_format('DD/MMM/YYYY:HH:mm:ss ZZ')
	return '${remote} - - [${ts}] "${sanitize_log(request)}" ${e.status} ${e.body_bytes} "${sanitize_log(referer)}" "${sanitize_log(ua)}"'
}

fn sanitize_log(s string) string {
	return s.replace('\r', ' ').replace('\n', ' ').replace('\t', ' ').replace('"', "'")
}

fn response_body_bytes(method string, status int, body_len int) int {
	if method == 'HEAD' || status == 204 || status == 304 || (status >= 100 && status < 200) {
		return 0
	}
	return body_len
}

fn sniff_content_type(body []u8) string {
	mut i := 0
	for i < body.len && body[i] in [` `, `\t`, `\r`, `\n`] {
		i++
	}
	if i < body.len {
		if body[i] == `{` || body[i] == `[` {
			return 'application/json'
		}
		if body[i] == `<` {
			return 'text/html; charset=utf-8'
		}
	}
	return 'text/plain; charset=utf-8'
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
		102 { 'Processing' }
		103 { 'Early Hints' }
		200 { 'OK' }
		201 { 'Created' }
		202 { 'Accepted' }
		203 { 'Non-Authoritative Information' }
		204 { 'No Content' }
		205 { 'Reset Content' }
		206 { 'Partial Content' }
		207 { 'Multi-Status' }
		208 { 'Already Reported' }
		226 { 'IM Used' }
		300 { 'Multiple Choices' }
		301 { 'Moved Permanently' }
		302 { 'Found' }
		303 { 'See Other' }
		304 { 'Not Modified' }
		305 { 'Use Proxy' }
		307 { 'Temporary Redirect' }
		308 { 'Permanent Redirect' }
		400 { 'Bad Request' }
		401 { 'Unauthorized' }
		402 { 'Payment Required' }
		403 { 'Forbidden' }
		404 { 'Not Found' }
		405 { 'Method Not Allowed' }
		406 { 'Not Acceptable' }
		407 { 'Proxy Authentication Required' }
		408 { 'Request Timeout' }
		409 { 'Conflict' }
		410 { 'Gone' }
		411 { 'Length Required' }
		412 { 'Precondition Failed' }
		413 { 'Payload Too Large' }
		414 { 'URI Too Long' }
		415 { 'Unsupported Media Type' }
		416 { 'Range Not Satisfiable' }
		417 { 'Expectation Failed' }
		418 { "I'm a teapot" }
		421 { 'Misdirected Request' }
		422 { 'Unprocessable Entity' }
		423 { 'Locked' }
		424 { 'Failed Dependency' }
		425 { 'Too Early' }
		426 { 'Upgrade Required' }
		428 { 'Precondition Required' }
		429 { 'Too Many Requests' }
		431 { 'Request Header Fields Too Large' }
		451 { 'Unavailable For Legal Reasons' }
		500 { 'Internal Server Error' }
		501 { 'Not Implemented' }
		502 { 'Bad Gateway' }
		503 { 'Service Unavailable' }
		504 { 'Gateway Timeout' }
		505 { 'HTTP Version Not Supported' }
		506 { 'Variant Also Negotiates' }
		507 { 'Insufficient Storage' }
		508 { 'Loop Detected' }
		510 { 'Not Extended' }
		511 { 'Network Authentication Required' }
		else { 'Unknown' }
	}
}
