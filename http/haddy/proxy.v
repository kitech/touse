module haddy

import net
import strconv
import strings
import time
import touse.http

// max_proxy_body bounds how much of an upstream response is buffered in memory.
// Larger responses fail with a 502 instead of exhausting memory.
const max_proxy_body = 32 * 1024 * 1024

// Upstream is a parsed http:// proxy target.
struct Upstream {
	host      string
	port      int
	base_path string
}

// ProxyResponse is the raw response read from an upstream server.
struct ProxyResponse {
	status  int
	headers map[string]string
	body    []u8
}

fn parse_upstream(raw string) !Upstream {
	mut s := raw.trim_space()
	if s == '' {
		return error('upstream is empty')
	}
	mut scheme := 'http'
	if idx := s.index('://') {
		scheme = s[..idx].to_lower()
		s = s[idx + 3..]
	}
	if scheme == 'https' {
		// TLS needs a mbedtls build that is currently unavailable; fail loudly
		// rather than silently proxying plaintext.
		return error('https upstream is not supported; use an http:// upstream')
	}
	if scheme != 'http' {
		return error('unsupported upstream scheme "${scheme}"')
	}
	mut authority := s
	mut base_path := ''
	slash := s.index_u8(`/`)
	if slash >= 0 {
		authority = s[..slash]
		base_path = s[slash..]
	}
	if authority == '' {
		return error('upstream has no host')
	}
	at := authority.last_index_u8(`@`)
	if at >= 0 {
		authority = authority[at + 1..]
	}
	mut host := authority
	mut port := 80
	if authority.starts_with('[') {
		end := authority.index_u8(`]`)
		if end < 0 {
			return error('invalid IPv6 upstream "${raw}"')
		}
		host = authority[1..end]
		rest := authority[end + 1..]
		if rest.starts_with(':') {
			port = parse_upstream_port(rest[1..])!
		}
	} else {
		colon := authority.last_index_u8(`:`)
		if colon >= 0 {
			host = authority[..colon]
			port = parse_upstream_port(authority[colon + 1..])!
		}
	}
	if host == '' {
		return error('upstream has no host')
	}
	return Upstream{
		host:      host
		port:      port
		base_path: base_path
	}
}

fn parse_upstream_port(s string) !int {
	p := strconv.atoi(s) or { return error('invalid upstream port "${s}"') }
	if p <= 0 || p > 65535 {
		return error('upstream port out of range "${s}"')
	}
	return p
}

// proxy_serve forwards one request to the configured upstream and copies the
// response back. Only HTTP/1.1 over plaintext is supported.
fn proxy_serve(h HandlerConfig, mut req http.Request, mut res http.Response) ! {
	up := parse_upstream(h.upstream) or {
		proxy_bad_gateway(mut res, err.msg())
		return
	}
	mut path := req.path
	if h.strip_prefix.trim_space() != '' {
		strip := normalize_mount_prefix(h.strip_prefix)
		if strip != '/' {
			if path == strip {
				path = '/'
			} else if path.starts_with(strip + '/') {
				path = path[strip.len..]
			}
		}
	}
	if !path.starts_with('/') {
		path = '/' + path
	}
	mut target := up.base_path
	if target.ends_with('/') && path.starts_with('/') {
		target = target[..target.len - 1]
	}
	target += path
	if req.query_string != '' {
		target += '?' + req.query_string
	}
	timeout := if h.timeout_ms > 0 { h.timeout_ms } else { 30000 }
	orig_host := req.header('host') or { '' }
	resp := proxy_do(up, req.method, target, req.headers, req.body, h.preserve_host, orig_host,
		timeout) or {
		proxy_bad_gateway(mut res, err.msg())
		return
	}
	res.set_status(resp.status)
	for name, value in resp.headers {
		if name in proxy_skip_response_headers {
			continue
		}
		if name == 'set-cookie' {
			// Response only keeps one value per key; forward the last cookie.
			for cookie in value.split('\n') {
				res.header('Set-Cookie', cookie)
			}
			continue
		}
		res.header(name, value)
	}
	res.write(resp.body)
}

fn proxy_bad_gateway(mut res http.Response, msg string) {
	res.set_status(502)
	res.header('Content-Type', 'text/plain; charset=utf-8')
	res.write('bad gateway: ${msg}\n'.bytes())
}

fn proxy_do(up Upstream, method string, target string, req_headers map[string]string, body []u8, preserve_host bool, orig_host string, timeout_ms int) !ProxyResponse {
	addr := if up.host.contains(':') {
		'[${up.host}]:${up.port}'
	} else {
		'${up.host}:${up.port}'
	}
	mut conn := net.dial_tcp(addr) or { return error('connect ${addr}: ${err}') }
	defer {
		conn.close() or {}
	}
	dur := i64(timeout_ms) * time.millisecond
	conn.set_read_timeout(dur)
	conn.set_write_timeout(dur)

	mut sb := strings.new_builder(1024)
	sb.write_string('${method} ${target} HTTP/1.1\r\n')
	host_header := if preserve_host && orig_host != '' {
		orig_host
	} else if up.port == 80 {
		up.host
	} else {
		'${up.host}:${up.port}'
	}
	sb.write_string('Host: ${host_header}\r\n')
	for name, value in req_headers {
		if name == 'host' || name in proxy_skip_request_headers {
			continue
		}
		sb.write_string('${name}: ${value}\r\n')
	}
	if body.len > 0 || method in ['POST', 'PUT', 'PATCH'] {
		sb.write_string('Content-Length: ${body.len}\r\n')
	}
	sb.write_string('Connection: close\r\n\r\n')
	mut payload := sb.str().bytes()
	if body.len > 0 {
		payload << body
	}
	conn.write(payload) or { return error('write request: ${err}') }
	return proxy_read_response(mut conn, method)!
}

fn proxy_read_response(mut conn net.TcpConn, method string) !ProxyResponse {
	mut tmp := []u8{len: 8192}
	mut buf := []u8{cap: 8192}
	mut hdr_end := -1
	for hdr_end < 0 {
		n := conn.read(mut tmp) or { return error('read response: ${err}') }
		if n <= 0 {
			return error('upstream closed before response headers')
		}
		buf << tmp[..n]
		hdr_end = find_crlfcrlf(buf)
		if hdr_end < 0 && buf.len > 1024 * 1024 {
			return error('response headers too large')
		}
	}
	// Skip informational 1xx responses (for example 100 Continue).
	for {
		lines := buf[..hdr_end].bytestr().split('\r\n')
		if parse_status_line(lines[0]) >= 200 {
			break
		}
		buf = buf[hdr_end + 4..].clone()
		hdr_end = find_crlfcrlf(buf)
		for hdr_end < 0 {
			n := conn.read(mut tmp) or { return error('read response: ${err}') }
			if n <= 0 {
				return error('upstream closed before response headers')
			}
			buf << tmp[..n]
			hdr_end = find_crlfcrlf(buf)
		}
	}
	lines := buf[..hdr_end].bytestr().split('\r\n')
	status := parse_status_line(lines[0])
	mut headers := map[string]string{}
	mut content_length := i64(-1)
	mut chunked := false
	for line in lines[1..] {
		ci := line.index_u8(`:`)
		if ci <= 0 {
			continue
		}
		name := line[..ci].trim_space().to_lower()
		value := line[ci + 1..].trim_space()
		match name {
			'content-length' {
				content_length = strconv.atoi64(value) or { -1 }
			}
			'transfer-encoding' {
				if value.to_lower().contains('chunked') {
					chunked = true
				}
			}
			'set-cookie' {
				if name in headers {
					headers[name] = headers[name] + '\n' + value
				} else {
					headers[name] = value
				}
			}
			else {
				if name in headers {
					headers[name] = headers[name] + ', ' + value
				} else {
					headers[name] = value
				}
			}
		}
	}
	mut body := buf[hdr_end + 4..].clone()
	if method == 'HEAD' || status == 204 || status == 304 || status < 200 {
		return ProxyResponse{
			status:  status
			headers: headers
			body:    []u8{}
		}
	}
	if chunked {
		for !chunked_complete(body) {
			n := conn.read(mut tmp) or { break }
			if n <= 0 {
				break
			}
			body << tmp[..n]
			if body.len > max_proxy_body {
				return error('response body too large')
			}
		}
		body = decode_chunked(body) or { body }
	} else if content_length >= 0 {
		for i64(body.len) < content_length {
			n := conn.read(mut tmp) or { break }
			if n <= 0 {
				break
			}
			body << tmp[..n]
			if body.len > max_proxy_body {
				return error('response body too large')
			}
		}
		if i64(body.len) > content_length {
			body = body[..int(content_length)]
		}
	} else {
		for {
			n := conn.read(mut tmp) or { break }
			if n <= 0 {
				break
			}
			body << tmp[..n]
			if body.len > max_proxy_body {
				return error('response body too large')
			}
		}
	}
	return ProxyResponse{
		status:  status
		headers: headers
		body:    body
	}
}

fn parse_status_line(line string) int {
	parts := line.split(' ')
	if parts.len < 2 {
		return 502
	}
	return strconv.atoi(parts[1]) or { 502 }
}

fn find_crlfcrlf(buf []u8) int {
	if buf.len < 4 {
		return -1
	}
	mut i := 0
	for i + 3 < buf.len {
		if buf[i] == 13 && buf[i + 1] == 10 && buf[i + 2] == 13 && buf[i + 3] == 10 {
			return i
		}
		i++
	}
	return -1
}

fn find_crlf(buf []u8, start int) int {
	mut i := start
	for i + 1 < buf.len {
		if buf[i] == 13 && buf[i + 1] == 10 {
			return i
		}
		i++
	}
	return -1
}

fn chunked_complete(body []u8) bool {
	decode_chunked(body) or { return false }
	return true
}

fn decode_chunked(body []u8) ![]u8 {
	mut out := []u8{cap: body.len}
	mut pos := 0
	for {
		line_end := find_crlf(body, pos)
		if line_end < 0 {
			return error('incomplete chunk header')
		}
		size := parse_chunk_size(body[pos..line_end].bytestr())!
		pos = line_end + 2
		if size == 0 {
			return out
		}
		if pos + size > body.len {
			return error('incomplete chunk data')
		}
		out << body[pos..pos + size]
		pos += size
		if pos + 1 >= body.len {
			return error('incomplete chunk terminator')
		}
		if body[pos] != 13 || body[pos + 1] != 10 {
			return error('missing chunk terminator')
		}
		pos += 2
	}
	return out
}

fn parse_chunk_size(line string) !int {
	mut s := line.trim_space()
	semi := s.index_u8(`;`)
	if semi >= 0 {
		s = s[..semi].trim_space()
	}
	if s == '' {
		return error('empty chunk size')
	}
	return int(strconv.parse_int(s, 16, 32) or { return error('invalid chunk size "${s}"') })
}
