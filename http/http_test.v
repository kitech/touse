module http

import net
import time

struct Echo {
pub:
	name string
	n    int
}

fn hello_handler(mut req Request, mut res Response) ! {
	res.text('hello')
}

fn echo_handler(mut req Request, mut res Response) ! {
	msg := req.json[Echo]()!
	res.json(msg)
}

fn any_handler(mut req Request, mut res Response) ! {
	res.text('any')
}

fn slow_handler(mut req Request, mut res Response) ! {
	time.sleep(150 * time.millisecond)
	res.text('slow')
}

fn raw_handler(mut req Request, mut res Response) ! {
	res.write('raw'.bytes())
}

fn base_config() Config {
	return Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
	}
}

fn fetch(port int, raw string) string {
	mut conn := net.dial_tcp('127.0.0.1:${port}') or { panic('dial: ${err}') }
	defer {
		conn.close() or {}
	}
	conn.set_read_timeout(2 * time.second)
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

fn fetch_partial(port int, raw string, wait time.Duration) string {
	mut conn := net.dial_tcp('127.0.0.1:${port}') or { panic('dial: ${err}') }
	defer {
		conn.close() or {}
	}
	conn.write_string(raw) or { panic('write: ${err}') }
	time.sleep(wait)
	conn.set_read_timeout(2 * time.second)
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

fn status_code(resp string) int {
	line := resp.all_before('\r\n')
	parts := line.split(' ')
	if parts.len < 2 {
		return 0
	}
	return parts[1].int()
}

fn test_access_log_line() {
	e := AccessEntry{
		remote:     '127.0.0.1:1234'
		method:     'GET'
		target:     '/hello?x=1'
		version:    '1.1'
		status:     200
		body_bytes: 5
		referer:    'http://x/'
		user_agent: 'curl/8'
		time:       time.now()
	}
	line := e.line()
	assert line.starts_with('127.0.0.1:1234 - - [')
	assert line.contains('"GET /hello?x=1 HTTP/1.1" 200 5 "http://x/" "curl/8"')
}

fn test_access_log_sanitizes() {
	e := AccessEntry{
		remote:  '127.0.0.1:1234'
		method:  'GET'
		target:  '/x"\r\nforged'
		version: '1.1'
		status:  400
		time:    time.now()
	}
	line := e.line()
	assert !line.contains('\r')
	assert !line.contains('\n')
	assert line.contains("/x'  forged HTTP/1.1")
}

fn test_get_404_head_and_405() {
	mut server := new_server(base_config())
	server.get('/hello', hello_handler)
	server.any('/any', any_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch(port, 'GET /hello HTTP/1.1\r\nHost: localhost\r\n\r\n')
	assert status_code(resp) == 200
	assert resp.ends_with('hello')

	resp404 := fetch(port, 'GET /missing HTTP/1.1\r\nHost: localhost\r\n\r\n')
	assert status_code(resp404) == 404

	head := fetch(port, 'HEAD /hello HTTP/1.1\r\nHost: localhost\r\n\r\n')
	assert status_code(head) == 200
	assert head.contains('Content-Length: 5')
	assert !head.ends_with('hello')

	post := fetch(port, 'POST /hello HTTP/1.1\r\nHost: localhost\r\nContent-Length: 0\r\n\r\n')
	assert status_code(post) == 405
	assert post.to_lower().contains('allow: get, head')

	any := fetch(port, 'DELETE /any HTTP/1.1\r\nHost: localhost\r\n\r\n')
	assert status_code(any) == 200
	assert any.ends_with('any')
}

fn test_json_echo_and_bad_json() {
	mut server := new_server(base_config())
	server.post('/echo', echo_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	body := '{"name":"v","n":7}'
	resp := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: ${body.len}\r\n\r\n${body}')
	assert status_code(resp) == 200
	assert resp.to_lower().contains('content-type: application/json')
	assert resp.contains('"name":"v"')
	assert resp.contains('"n":7')

	bad := '{"name":'
	resp_bad := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: ${bad.len}\r\n\r\n${bad}')
	assert status_code(resp_bad) == 400
}

fn test_body_policy() {
	mut server := new_server(Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
		max_body_size:     8
	})
	server.post('/echo', echo_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	big := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: 100\r\n\r\n')
	assert status_code(big) == 413

	chunked := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n')
	assert status_code(chunked) == 501

	dup := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\n{}')
	assert status_code(dup) == 400

	invalid := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: abc\r\n\r\n')
	assert status_code(invalid) == 400
}

fn test_large_header() {
	mut server := new_server(Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
		max_header_size:   128
	})
	server.get('/', hello_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	pad := 'a'.repeat(200)
	resp := fetch(port, 'GET / HTTP/1.1\r\nHost: x\r\nX-Pad: ${pad}\r\n\r\n')
	assert status_code(resp) == 431
}

fn test_expect_100_continue() {
	mut server := new_server(base_config())
	server.post('/echo', echo_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nExpect: 100-continue\r\nContent-Length: 2\r\n\r\n{}')
	assert resp.contains('100 Continue')
	assert resp.contains('200 OK')

	bad := fetch(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nExpect: something\r\nContent-Length: 0\r\n\r\n')
	assert status_code(bad) == 417
}

fn test_parallel_connections() {
	mut server := new_server(base_config())
	server.get('/slow', slow_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	ch := chan string{cap: 2}
	for _ in 0 .. 2 {
		spawn fn [ch, port] () {
			ch <- fetch(port, 'GET /slow HTTP/1.1\r\nHost: x\r\n\r\n')
		}()
	}
	watch := time.new_stopwatch()
	first := <-ch
	second := <-ch
	elapsed := watch.elapsed()
	assert first.contains('200 OK')
	assert second.contains('200 OK')
	assert elapsed < 600 * time.millisecond
}

fn test_inline_accept_hook() {
	mut server := new_server(Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
		on_accept:         inline_accept
	})
	server.get('/hello', hello_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch(port, 'GET /hello HTTP/1.1\r\nHost: x\r\n\r\n')
	assert status_code(resp) == 200
	assert resp.ends_with('hello')
}

fn test_missing_host_is_400() {
	mut server := new_server(base_config())
	server.get('/hello', hello_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch(port, 'GET /hello HTTP/1.1\r\n\r\n')
	assert status_code(resp) == 400
	empty_host := fetch(port, 'GET /hello HTTP/1.1\r\nHost:\r\n\r\n')
	assert status_code(empty_host) == 400
}

fn test_status_text_covers_common_codes() {
	assert status_text(418) == "I'm a teapot"
	assert status_text(429) == 'Too Many Requests'
	assert status_text(502) == 'Bad Gateway'
	assert status_text(504) == 'Gateway Timeout'
}

fn test_write_sets_default_content_type() {
	mut server := new_server(base_config())
	server.get('/raw', raw_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch(port, 'GET /raw HTTP/1.1\r\nHost: x\r\n\r\n')
	assert status_code(resp) == 200
	assert resp.to_lower().contains('content-type: text/plain; charset=utf-8')
	assert resp.ends_with('raw')
}

fn test_date_header_uses_utc() {
	mut server := new_server(base_config())
	server.get('/hello', hello_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch(port, 'GET /hello HTTP/1.1\r\nHost: x\r\n\r\n')
	mut date_line := ''
	for line in resp.split('\r\n') {
		if line.to_lower().starts_with('date:') {
			date_line = line
			break
		}
	}
	assert date_line != ''
	parts := date_line.all_after(': ').split(' ')
	assert parts.len == 6
	assert parts[5] == 'GMT'
	h := parts[4].all_before(':').int()
	utc_hour := time.utc().hour
	assert h == utc_hour || h == (utc_hour + 1) % 24 || h == (utc_hour + 23) % 24
}

fn test_access_log_request_time_suffix() {
	s := new_server(Config{
		access_log_request_time: true
	})
	e := AccessEntry{
		remote:     '127.0.0.1:1'
		method:     'GET'
		target:     '/'
		version:    '1.1'
		status:     200
		body_bytes: 0
		time:       time.now()
		duration:   1500 * time.millisecond
	}
	line := s.format_access_line(e)
	assert line.ends_with(' 1.500')
}

fn test_sniff_content_type() {
	assert sniff_content_type('{"a":1}'.bytes()) == 'application/json'
	assert sniff_content_type('  [1,2]'.bytes()) == 'application/json'
	assert sniff_content_type('<h1>x</h1>'.bytes()) == 'text/html; charset=utf-8'
	assert sniff_content_type('hello'.bytes()) == 'text/plain; charset=utf-8'
}

fn test_read_header_timeout() {
	mut server := new_server(Config{
		host:                   '127.0.0.1'
		port:                   0
		accept_timeout_ms:      20
		read_header_timeout_ms: 100
		read_timeout_ms:        0
	})
	server.get('/hello', hello_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch_partial(port, 'GET /hello HTTP/1.1\r\nHost: x\r\n', 400 * time.millisecond)
	assert status_code(resp) == 408
}

fn test_read_body_timeout() {
	mut server := new_server(Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
		read_timeout_ms:   100
	})
	server.post('/echo', echo_handler)
	server.listen()!
	port := server.bound_port()!
	server_thread := spawn server.run()
	defer {
		server.stop()
		server_thread.wait() or {}
	}

	resp := fetch_partial(port, 'POST /echo HTTP/1.1\r\nHost: x\r\nContent-Length: 10\r\n\r\n',
		400 * time.millisecond)
	assert status_code(resp) == 408
}
