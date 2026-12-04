module http

import os
import time

// StaticOptions controls static file serving.
pub struct StaticOptions {
pub:
	dir     string
	prefix  string = '/'
	index   string = 'index.html'
	listing bool
}

const range_ignore = 0
const range_ok = 1
const range_unsatisfiable = 2

struct ParsedRange {
	kind  int
	start i64
	end   i64
}

// static_handler returns a Handler that serves files from opts.dir.
pub fn static_handler(opts StaticOptions) Handler {
	return fn [opts] (mut req Request, mut res Response) ! {
		serve_static(opts, mut req, mut res)
	}
}

// static registers a prefix route that serves opts.dir under opts.prefix.
// It returns an error when dir is missing, not a directory, or prefix is
// invalid or already registered.
pub fn (mut s Server) static(opts StaticOptions) ! {
	if opts.dir.trim_space() == '' {
		return error('static: dir is empty')
	}
	if !os.is_dir(os.real_path(opts.dir)) {
		return error('static: dir is not a directory: ${opts.dir}')
	}
	validate_prefix(opts.prefix, 'static')!
	prefix := normalize_prefix(opts.prefix)
	if s.has_prefix_route(prefix) {
		return error('static: prefix already registered: ${prefix}')
	}
	s.mount(prefix, static_handler(opts))
}

fn serve_static(opts StaticOptions, mut req Request, mut res Response) {
	if req.method != 'GET' && req.method != 'HEAD' {
		res.set_status(405)
		res.header('Allow', 'GET, HEAD')
		res.text('method not allowed\n')
		return
	}
	if opts.dir == '' {
		res.set_status(500)
		res.text('static dir is not configured\n')
		return
	}
	rel := static_rel_path(opts.prefix, req.path) or {
		res.set_status(403)
		res.text('forbidden\n')
		return
	}
	root := os.real_path(opts.dir)
	if !os.is_dir(root) {
		res.set_status(500)
		res.text('static dir not found\n')
		return
	}
	target_rel := if rel == '' { opts.index } else { rel }
	target := os.join_path(root, target_rel)
	real := os.real_path(target)
	if !path_within(root, real) {
		res.set_status(403)
		res.text('forbidden\n')
		return
	}
	if os.is_dir(real) {
		if !req.path.ends_with('/') {
			mut loc := req.path + '/'
			if req.query_string != '' {
				loc += '?' + req.query_string
			}
			res.redirect_with_status(loc, 301)
			return
		}
		if opts.index != '' {
			index_path := os.join_path(real, opts.index)
			if os.exists(index_path) && !os.is_dir(index_path) {
				serve_static_file(index_path, mut req, mut res)
				return
			}
		}
		if opts.listing {
			serve_static_listing(real, rel, req.path, mut req, mut res)
		} else {
			res.set_status(403)
			res.text('forbidden\n')
		}
		return
	}
	if !os.exists(real) {
		res.set_status(404)
		res.text('not found\n')
		return
	}
	serve_static_file(real, mut req, mut res)
}

fn serve_static_file(path string, mut req Request, mut res Response) {
	st := os.stat(path) or {
		res.set_status(404)
		res.text('not found\n')
		return
	}
	if os.is_dir(path) {
		res.set_status(404)
		res.text('not found\n')
		return
	}
	total := i64(st.size)
	etag := file_etag(st.size, st.mtime, st.inode)
	res.header('ETag', etag)
	res.header('Last-Modified', time.unix(st.mtime).http_header_string())
	res.header('Accept-Ranges', 'bytes')
	if not_modified(req, etag, st.mtime) {
		res.set_status(304)
		return
	}
	res.header('Content-Type', mime_type_for(path))
	range_header := req.header('range') or { '' }
	if range_header != '' {
		pr := parse_byte_range(range_header, total)
		if pr.kind == range_ok {
			res.set_status(206)
			res.header('Content-Range', 'bytes ${pr.start}-${pr.end}/${total}')
			set_file_response(mut res, path, total, pr.start, pr.end - pr.start + 1)
			return
		}
		if pr.kind == range_unsatisfiable {
			res.set_status(416)
			res.header('Content-Range', 'bytes */${total}')
			res.headers.delete('Content-Type')
			res.text('range not satisfiable\n')
			return
		}
	}
	set_file_response(mut res, path, total, 0, total)
}

fn serve_static_listing(dir string, rel string, url_path string, mut req Request, mut res Response) {
	st := os.stat(dir) or {
		res.set_status(403)
		res.text('forbidden\n')
		return
	}
	etag := dir_etag(st.size, st.mtime, st.inode)
	res.header('ETag', etag)
	res.header('Last-Modified', time.unix(st.mtime).http_header_string())
	if not_modified(req, etag, st.mtime) {
		res.set_status(304)
		return
	}
	names := os.ls(dir) or {
		res.set_status(403)
		res.text('forbidden\n')
		return
	}
	mut entries := names.clone()
	entries.sort()
	title := 'Index of ${html_escape(url_path)}'
	mut out := []u8{cap: 1024}
	out << '<!doctype html><html><head><meta charset="utf-8"><title>${title}</title></head><body>'.bytes()
	out << '<h1>${title}</h1><ul>'.bytes()
	if rel != '' {
		out << '<li><a href="../">../</a></li>'.bytes()
	}
	for name in entries {
		full := os.join_path(dir, name)
		is_dir := os.is_dir(full)
		display := if is_dir { name + '/' } else { name }
		href := url_encode_segment(name) + if is_dir { '/' } else { '' }
		out << '<li><a href="${href}">${html_escape(display)}</a></li>'.bytes()
	}
	out << '</ul></body></html>'.bytes()
	res.header('Content-Type', 'text/html; charset=utf-8')
	res.body = out
}

fn set_file_response(mut res Response, path string, total i64, offset i64, length i64) {
	res.file_path = path
	res.file_size = total
	res.file_offset = offset
	res.file_length = length
}

// send_file prepares a response that streams the whole file.
pub fn (mut r Response) send_file(path string) ! {
	st := os.stat(path)!
	r.file_path = path
	r.file_size = i64(st.size)
	r.file_offset = 0
	r.file_length = i64(st.size)
	if !r.has_header('Content-Type') {
		r.header('Content-Type', mime_type_for(path))
	}
	r.header('Last-Modified', time.unix(st.mtime).http_header_string())
	r.header('Accept-Ranges', 'bytes')
}

// body_len returns the number of body bytes that will be sent.
pub fn (r &Response) body_len() int {
	if r.file_path != '' {
		return int(r.file_length)
	}
	return r.body.len
}

fn send_file_body(fd int, path string, offset i64, length i64, timeout_ms int, sw time.StopWatch) ! {
	if length <= 0 {
		return
	}
	mut f := os.open(path) or { return error('http: open "${path}" failed: ${err}') }
	defer {
		f.close()
	}
	mut buf := []u8{len: 64 * 1024}
	mut pos := u64(offset)
	end := u64(offset + length)
	for pos < end {
		n := f.read_bytes_into(pos, mut buf) or {
			return error('http: read "${path}" failed: ${err}')
		}
		if n <= 0 {
			return error('http: unexpected EOF on "${path}"')
		}
		mut send_len := n
		if pos + u64(n) > end {
			send_len = int(end - pos)
		}
		send_all(fd, buf[..send_len], timeout_ms, sw)!
		pos += u64(n)
	}
}

fn file_etag(size u64, mtime i64, inode u64) string {
	return '"${size}-${mtime}-${inode}"'
}

fn dir_etag(size u64, mtime i64, inode u64) string {
	return '"d-${size}-${mtime}-${inode}"'
}

fn not_modified(req &Request, etag string, mtime i64) bool {
	inm := req.header('if-none-match') or { '' }
	if inm != '' {
		return etag_matches(inm, etag)
	}
	ims := req.header('if-modified-since') or { '' }
	if ims != '' {
		if t := parse_http_date(ims) {
			return mtime <= t
		}
	}
	return false
}

fn parse_http_date(s string) ?i64 {
	t := time.parse_rfc2822(s) or { return none }
	return t.unix()
}

fn etag_matches(header string, etag string) bool {
	h := header.trim_space()
	if h == '*' {
		return true
	}
	for part in h.split(',') {
		mut v := part.trim_space()
		if v.starts_with('W/') {
			v = v[2..]
		}
		if v == etag {
			return true
		}
	}
	return false
}

fn parse_byte_range(value string, total i64) ParsedRange {
	v := value.trim_space()
	if !v.to_lower().starts_with('bytes=') {
		return ParsedRange{
			kind: range_ignore
		}
	}
	spec := v[6..].trim_space()
	if spec == '' || spec.contains(',') {
		return ParsedRange{
			kind: range_ignore
		}
	}
	parts := spec.split('-')
	if parts.len != 2 {
		return ParsedRange{
			kind: range_ignore
		}
	}
	left := parts[0].trim_space()
	right := parts[1].trim_space()
	if left == '' && right == '' {
		return ParsedRange{
			kind: range_ignore
		}
	}
	if left == '' {
		n := parse_i64(right) or { return ParsedRange{
			kind: range_ignore
		} }
		if n <= 0 || total <= 0 {
			return ParsedRange{
				kind: range_unsatisfiable
			}
		}
		start := if n >= total { i64(0) } else { total - n }
		return ParsedRange{
			kind:  range_ok
			start: start
			end:   total - 1
		}
	}
	start := parse_i64(left) or { return ParsedRange{
		kind: range_ignore
	} }
	mut end := total - 1
	if right != '' {
		end = parse_i64(right) or { return ParsedRange{
			kind: range_ignore
		} }
	}
	if total <= 0 || start >= total {
		return ParsedRange{
			kind: range_unsatisfiable
		}
	}
	if end >= total {
		end = total - 1
	}
	if end < start {
		return ParsedRange{
			kind: range_unsatisfiable
		}
	}
	return ParsedRange{
		kind:  range_ok
		start: start
		end:   end
	}
}

fn parse_i64(s string) ?i64 {
	if s == '' {
		return none
	}
	for c in s {
		if c < `0` || c > `9` {
			return none
		}
	}
	return s.i64()
}

fn static_rel_path(prefix string, path string) !string {
	p := normalize_prefix(prefix)
	mut raw := ''
	if p == '/' {
		raw = path
	} else if path == p {
		raw = '/'
	} else if path.starts_with(p + '/') {
		raw = path[p.len..]
	} else {
		return error('outside static prefix')
	}
	decoded := url_decode_path(raw)!
	return clean_url_path(decoded)!
}

fn url_decode_path(s string) !string {
	mut out := []u8{cap: s.len}
	mut i := 0
	for i < s.len {
		c := s[i]
		if c == `%` {
			if i + 2 >= s.len {
				return error('invalid percent escape')
			}
			hi := hex_val(s[i + 1])
			lo := hex_val(s[i + 2])
			if hi < 0 || lo < 0 {
				return error('invalid percent escape')
			}
			b := u8(hi * 16 + lo)
			if b == 0 {
				return error('nul byte in path')
			}
			out << b
			i += 3
		} else {
			out << c
			i++
		}
	}
	return out.bytestr()
}

fn clean_url_path(rel string) !string {
	mut parts := []string{}
	for seg in rel.split('/') {
		if seg == '' || seg == '.' {
			continue
		}
		if seg == '..' {
			return error('path traversal')
		}
		if seg.contains('\\') {
			return error('invalid path separator')
		}
		$if windows {
			if seg.contains(':') {
				return error('invalid path')
			}
		}
		parts << seg
	}
	return parts.join('/')
}

fn path_within(root string, target string) bool {
	if root == '' {
		return false
	}
	if root == os.path_separator {
		return target.starts_with(root)
	}
	return target == root || target.starts_with(root + os.path_separator)
}

fn hex_val(c u8) int {
	if c >= `0` && c <= `9` {
		return int(c - `0`)
	}
	if c >= `a` && c <= `f` {
		return int(c - `a`) + 10
	}
	if c >= `A` && c <= `F` {
		return int(c - `A`) + 10
	}
	return -1
}

fn html_escape(s string) string {
	mut out := []u8{cap: s.len + 16}
	for c in s {
		match c {
			`&` {
				out << '&amp;'.bytes()
			}
			`<` {
				out << '&lt;'.bytes()
			}
			`>` {
				out << '&gt;'.bytes()
			}
			`"` {
				out << '&quot;'.bytes()
			}
			`'` {
				out << '&#39;'.bytes()
			}
			else {
				out << c
			}
		}
	}
	return out.bytestr()
}

fn url_encode_segment(s string) string {
	mut out := []u8{cap: s.len + 8}
	for c in s {
		if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`)
			|| c == `-` || c == `_` || c == `.` || c == `~` {
			out << c
		} else {
			out << `%`
			out << hex_digit(c >> 4)
			out << hex_digit(c & 0x0f)
		}
	}
	return out.bytestr()
}

fn hex_digit(v u8) u8 {
	if v < 10 {
		return u8(`0`) + v
	}
	return u8(`A`) + (v - 10)
}

fn mime_type_for(path string) string {
	ext := os.file_ext(path).to_lower()
	return match ext {
		'.html', '.htm' { 'text/html; charset=utf-8' }
		'.css' { 'text/css; charset=utf-8' }
		'.js', '.mjs' { 'text/javascript; charset=utf-8' }
		'.json' { 'application/json; charset=utf-8' }
		'.txt', '.md' { 'text/plain; charset=utf-8' }
		'.xml' { 'application/xml; charset=utf-8' }
		'.svg' { 'image/svg+xml' }
		'.png' { 'image/png' }
		'.jpg', '.jpeg' { 'image/jpeg' }
		'.gif' { 'image/gif' }
		'.webp' { 'image/webp' }
		'.ico' { 'image/x-icon' }
		'.pdf' { 'application/pdf' }
		'.wasm' { 'application/wasm' }
		'.woff' { 'font/woff' }
		'.woff2' { 'font/woff2' }
		'.ttf' { 'font/ttf' }
		'.mp4' { 'video/mp4' }
		'.webm' { 'video/webm' }
		'.mp3' { 'audio/mpeg' }
		'.wav' { 'audio/wav' }
		else { 'application/octet-stream' }
	}
}
