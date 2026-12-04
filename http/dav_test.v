module http

import encoding.base64
import net
import os
import time

struct DavFixture {
	base string
	root string
}

fn dav_fixture(name string) DavFixture {
	base := os.join_path(os.temp_dir(), 'touse_http_dav_${name}')
	os.rmdir_all(base) or {}
	root := os.join_path(base, 'root')
	os.mkdir_all(os.join_path(root, 'sub')) or { panic('mkdir: ${err}') }
	os.mkdir_all(os.join_path(root, 'empty')) or { panic('mkdir: ${err}') }
	os.write_file(os.join_path(root, 'index.txt'), 'hello') or { panic('write: ${err}') }
	os.write_file(os.join_path(root, 'sub', 'a.txt'), 'alpha') or { panic('write: ${err}') }
	os.write_file(os.join_path(base, 'secret.txt'), 'secret') or { panic('write: ${err}') }
	return DavFixture{
		base: base
		root: root
	}
}

fn dav_base_config() Config {
	return Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
	}
}

fn dav_fetch(port int, raw string) string {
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

fn dav_status(resp string) int {
	line := resp.all_before('\r\n')
	parts := line.split(' ')
	if parts.len < 2 {
		return 0
	}
	return parts[1].int()
}

fn dav_header(resp string, name string) string {
	key := name.to_lower()
	for line in resp.split('\r\n') {
		if line.to_lower().starts_with(key + ':') {
			return line.all_after(':').trim_space()
		}
	}
	return ''
}

fn dav_req(port int, method string, path string, headers []string, body string) string {
	mut raw := '${method} ${path} HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\n'
	for h in headers {
		raw += h + '\r\n'
	}
	raw += 'Content-Length: ${body.len}\r\n\r\n' + body
	return dav_fetch(port, raw)
}

fn dav_basic_header(user string, pass string) string {
	return 'Authorization: Basic ' + base64.encode('${user}:${pass}'.bytes())
}

fn dav_leftovers(root string) []string {
	mut out := []string{}
	mut stack := [root]
	for stack.len > 0 {
		dir := stack.pop()
		names := os.ls(dir) or { continue }
		for name in names {
			full := os.join_path(dir, name)
			if name.contains('.davtmp-') || name.contains('.davbak-') {
				out << full
			}
			if os.is_dir(full) && !os.is_link(full) {
				stack << full
			}
		}
	}
	return out
}

fn test_dav_registration_errors() {
	mut server := new_server(dav_base_config())
	mut msg := ''
	server.dav(DavOptions{
		root: ''
	}) or { msg = err.msg() }
	assert msg == 'dav: root is empty'

	f := dav_fixture('register')
	defer {
		os.rmdir_all(f.base) or {}
	}
	msg = ''
	server.dav(DavOptions{
		root: os.join_path(f.root, 'index.txt')
	}) or { msg = err.msg() }
	assert msg.starts_with('dav: root is not a directory:')

	msg = ''
	server.dav(DavOptions{
		root:   f.root
		prefix: '/a/../b'
	}) or { msg = err.msg() }
	assert msg == 'dav: prefix contains ".."'

	msg = ''
	server.dav(DavOptions{
		root:   f.root
		prefix: '/a?b'
	}) or { msg = err.msg() }
	assert msg.starts_with('dav: prefix contains')

	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	msg = ''
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav/'
	}) or { msg = err.msg() }
	assert msg == 'dav: prefix already registered: /dav'
}

fn test_dav_options_and_unsupported() {
	f := dav_fixture('options')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	resp := dav_req(port, 'OPTIONS', '/dav/', [], '')
	assert dav_status(resp) == 200
	assert dav_header(resp, 'DAV') == '1'
	allow := dav_header(resp, 'Allow')
	assert allow.contains('PROPFIND')
	assert allow.contains('PROPPATCH')
	assert allow.contains('COPY')
	assert !allow.contains('LOCK')
	assert dav_header(resp, 'MS-Author-Via') == 'DAV'
	assert dav_header(resp, 'Cache-Control') == 'no-cache'

	for method in ['LOCK', 'UNLOCK', 'POST'] {
		r := dav_req(port, method, '/dav/', [], '')
		assert dav_status(r) == 405
		assert dav_header(r, 'Allow').contains('PROPFIND')
	}
}

fn test_dav_propfind() {
	f := dav_fixture('propfind')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	no_depth := dav_req(port, 'PROPFIND', '/dav/', [], '')
	assert dav_status(no_depth) == 207
	assert no_depth.contains('<D:href>/dav/index.txt</D:href>')
	assert no_depth.contains('<D:href>/dav/sub/</D:href>')
	assert !no_depth.contains('/dav/sub/a.txt')

	inf := dav_req(port, 'PROPFIND', '/dav/', ['Depth: infinity'], '')
	assert dav_status(inf) == 403
	assert inf.contains('\n  <D:propfind-finite-depth/>')
	assert inf.ends_with('</D:error>\n')

	bad := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 2'], '')
	assert dav_status(bad) == 400

	numeric := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 10'], '')
	assert dav_status(numeric) == 400

	body := '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:getetag/><d:nope/></d:prop></d:propfind>'
	zero := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], body)
	assert dav_status(zero) == 207
	assert zero.to_lower().contains('content-type: application/xml')
	assert zero.contains('<?xml version="1.0" encoding="utf-8"?>\n<D:multistatus')
	assert zero.contains('\n  <D:response>')
	assert zero.contains('<D:href>/dav/index.txt</D:href>')
	assert zero.contains('\n    <D:href>/dav/index.txt</D:href>')
	assert zero.contains('<D:getetag>')
	assert zero.contains('<D:nope/>')
	assert zero.contains('HTTP/1.1 404 Not Found')
	assert zero.contains('\n      <D:status>HTTP/1.1 404 Not Found</D:status>')
	assert zero.ends_with('</D:multistatus>\n')
	assert dav_header(zero, 'Cache-Control') == 'no-cache'

	one := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 1'], '')
	assert dav_status(one) == 207
	assert one.contains('<D:href>/dav/</D:href>')
	assert one.contains('<D:href>/dav/index.txt</D:href>')
	assert one.contains('<D:href>/dav/sub/</D:href>')
	assert one.contains('<D:collection/>')
	assert one.contains('<D:getcontentlength>5</D:getcontentlength>')
	assert one.contains('\n          <D:collection/>')
	assert one.contains('\n        <D:getcontentlength>5</D:getcontentlength>')
	fst := os.stat(os.join_path(f.root, 'index.txt'))!
	assert one.contains('<D:creationdate>${time.unix(fst.mtime).format_rfc3339()}</D:creationdate>')

	malformed := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 0'], '<d:propfind')
	assert dav_status(malformed) == 400

	missing := dav_req(port, 'PROPFIND', '/dav/nope', ['Depth: 0'], '')
	assert dav_status(missing) == 404
}

fn test_dav_canonical_paths() {
	f := dav_fixture('canonical')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	dir := dav_req(port, 'PROPFIND', '/dav/sub', ['Depth: 0'], '')
	assert dav_status(dir) == 207
	assert dav_header(dir, 'Content-Location') == '/dav/sub/'
	assert dav_header(dir, 'Location') == ''

	query := dav_req(port, 'GET', '/dav/sub?x=1&y=2', [], '')
	assert dav_status(query) == 301
	assert dav_header(query, 'Location') == '/dav/sub/?x=1&y=2'

	dot := dav_req(port, 'GET', '/dav/./sub/.', [], '')
	assert dav_status(dot) == 301
	assert dav_header(dot, 'Location') == '/dav/sub/'

	duplicate := dav_req(port, 'GET', '/dav//sub', [], '')
	assert dav_status(duplicate) == 301
	assert dav_header(duplicate, 'Location') == '/dav/sub/'

	root := dav_req(port, 'PROPFIND', '/dav', ['Depth: 0'], '')
	assert dav_status(root) == 207
	assert dav_header(root, 'Content-Location') == '/dav/'
	assert dav_header(root, 'Location') == ''

	file_slash := dav_req(port, 'GET', '/dav/index.txt/', [], '')
	assert dav_status(file_slash) == 404

	file_slash_prop := dav_req(port, 'PROPFIND', '/dav/index.txt/', ['Depth: 0'], '')
	assert dav_status(file_slash_prop) == 404

	missing_slash := dav_req(port, 'GET', '/dav/missing/', [], '')
	assert dav_status(missing_slash) == 404
}

fn test_dav_put_get_head() {
	f := dav_fixture('put')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	created := dav_req(port, 'PUT', '/dav/new.txt', [], 'hello')
	assert dav_status(created) == 201
	assert os.read_file(os.join_path(f.root, 'new.txt'))! == 'hello'

	over := dav_req(port, 'PUT', '/dav/new.txt', [], 'world')
	assert dav_status(over) == 204

	got := dav_req(port, 'GET', '/dav/new.txt', [], '')
	assert dav_status(got) == 200
	assert got.ends_with('world')

	head := dav_req(port, 'HEAD', '/dav/new.txt', [], '')
	assert dav_status(head) == 200
	assert head.contains('Content-Length: 5')
	assert !head.ends_with('world')

	range := dav_req(port, 'GET', '/dav/new.txt', ['Range: bytes=0-1'], '')
	assert dav_status(range) == 206
	assert range.ends_with('wo')
	assert dav_header(range, 'Content-Range') == 'bytes 0-1/5'

	etag := dav_header(got, 'ETag')
	assert etag != ''

	create_only := dav_req(port, 'PUT', '/dav/cond.txt', ['If-None-Match: *'], 'one')
	assert dav_status(create_only) == 201
	create_again := dav_req(port, 'PUT', '/dav/cond.txt', ['If-None-Match: *'], 'two')
	assert dav_status(create_again) == 412
	assert os.read_file(os.join_path(f.root, 'cond.txt'))! == 'one'

	stale := dav_req(port, 'PUT', '/dav/new.txt', ['If-Match: "stale"'], 'nope')
	assert dav_status(stale) == 412
	assert os.read_file(os.join_path(f.root, 'new.txt'))! == 'world'

	weak := dav_req(port, 'PUT', '/dav/new.txt', ['If-Match: W/${etag}'], 'nope')
	assert dav_status(weak) == 412

	weak_none := dav_req(port, 'PUT', '/dav/new.txt', ['If-None-Match: W/${etag}'], 'nope')
	assert dav_status(weak_none) == 412

	missing_match := dav_req(port, 'PUT', '/dav/cond-missing.txt', [
		'If-Match: *',
	], 'x')
	assert dav_status(missing_match) == 412
	assert !os.exists(os.join_path(f.root, 'cond-missing.txt'))

	matched := dav_req(port, 'PUT', '/dav/new.txt', ['If-Match: ${etag}'], 'fresh')
	assert dav_status(matched) == 204
	assert os.read_file(os.join_path(f.root, 'new.txt'))! == 'fresh'

	missing_parent := dav_req(port, 'PUT', '/dav/nope/x.txt', [], 'x')
	assert dav_status(missing_parent) == 409

	on_dir := dav_req(port, 'PUT', '/dav/sub/', [], 'x')
	assert dav_status(on_dir) == 405

	partial := dav_req(port, 'PUT', '/dav/new.txt', ['Content-Range: bytes 0-1/5'], 'x')
	assert dav_status(partial) == 400

	get_dir := dav_req(port, 'GET', '/dav/sub/', [], '')
	assert dav_status(get_dir) == 405
}

fn test_dav_mkcol_delete() {
	f := dav_fixture('mkcol')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	created := dav_req(port, 'MKCOL', '/dav/dir', [], '')
	assert dav_status(created) == 201
	assert os.is_dir(os.join_path(f.root, 'dir'))

	again := dav_req(port, 'MKCOL', '/dav/dir/', [], '')
	assert dav_status(again) == 405

	deep := dav_req(port, 'MKCOL', '/dav/a/b', [], '')
	assert dav_status(deep) == 409

	with_body := dav_req(port, 'MKCOL', '/dav/body', [], '<x/>')
	assert dav_status(with_body) == 415

	root := dav_req(port, 'MKCOL', '/dav/', [], '')
	assert dav_status(root) == 405

	deleted := dav_req(port, 'DELETE', '/dav/dir/', [], '')
	assert dav_status(deleted) == 204
	assert !os.exists(os.join_path(f.root, 'dir'))

	gone := dav_req(port, 'DELETE', '/dav/dir', [], '')
	assert dav_status(gone) == 404

	shallow := dav_req(port, 'DELETE', '/dav/sub/', ['Depth: 0'], '')
	assert dav_status(shallow) == 400

	sub := dav_req(port, 'DELETE', '/dav/sub/', [], '')
	assert dav_status(sub) == 204
	assert !os.exists(os.join_path(f.root, 'sub'))

	mount_root := dav_req(port, 'DELETE', '/dav/', [], '')
	assert dav_status(mount_root) == 403
}

fn test_dav_copy() {
	f := dav_fixture('copy')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	missing := dav_req(port, 'COPY', '/dav/index.txt', [], '')
	assert dav_status(missing) == 400

	copied := dav_req(port, 'COPY', '/dav/index.txt', ['Destination: /dav/copy.txt'],
		'')
	assert dav_status(copied) == 201
	assert os.read_file(os.join_path(f.root, 'copy.txt'))! == 'hello'

	no_over := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/copy.txt',
		'Overwrite: F',
	], '')
	assert dav_status(no_over) == 412

	over := dav_req(port, 'COPY', '/dav/index.txt', ['Destination: /dav/copy.txt'], '')
	assert dav_status(over) == 204

	same := dav_req(port, 'COPY', '/dav/index.txt', ['Destination: /dav/index.txt'], '')
	assert dav_status(same) == 403

	inside := dav_req(port, 'COPY', '/dav/sub/', ['Destination: /dav/sub/inner'], '')
	assert dav_status(inside) == 409

	shallow := dav_req(port, 'COPY', '/dav/sub/', ['Destination: /dav/sub0', 'Depth: 0'],
		'')
	assert dav_status(shallow) == 201
	assert os.is_dir(os.join_path(f.root, 'sub0'))
	assert !os.exists(os.join_path(f.root, 'sub0', 'a.txt'))

	full := dav_req(port, 'COPY', '/dav/sub/', ['Destination: /dav/sub1'], '')
	assert dav_status(full) == 201
	assert os.read_file(os.join_path(f.root, 'sub1', 'a.txt'))! == 'alpha'

	absolute := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: http://127.0.0.1:${port}/dav/abs.txt',
	], '')
	assert dav_status(absolute) == 201

	other_host := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: http://example.com/dav/x.txt',
	], '')
	assert dav_status(other_host) == 502

	outside_prefix := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /other/x.txt',
	], '')
	assert dav_status(outside_prefix) == 502

	traversal := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/../secret.txt',
	], '')
	assert dav_status(traversal) == 502

	os.mkdir_all(os.join_path(f.root, 'srcdir')) or { panic('mkdir: ${err}') }
	os.write_file(os.join_path(f.root, 'srcdir', 'keep.txt'), 'keep') or { panic('write: ${err}') }
	os.symlink(os.join_path(f.base, 'secret.txt'), os.join_path(f.root, 'srcdir', 'bad.txt')) or {
		panic('symlink: ${err}')
	}
	os.mkdir_all(os.join_path(f.root, 'dstdir')) or { panic('mkdir: ${err}') }
	os.write_file(os.join_path(f.root, 'dstdir', 'marker.txt'), 'marker') or {
		panic('write: ${err}')
	}

	with_link := dav_req(port, 'COPY', '/dav/srcdir/', ['Destination: /dav/dstdir'], '')
	assert dav_status(with_link) == 207
	assert os.read_file(os.join_path(f.root, 'dstdir', 'marker.txt'))! == 'marker'
	assert !os.exists(os.join_path(f.root, 'dstdir', 'keep.txt'))
	assert dav_leftovers(f.root).len == 0
}

fn test_dav_move() {
	f := dav_fixture('move')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	moved := dav_req(port, 'MOVE', '/dav/index.txt', ['Destination: /dav/moved.txt'],
		'')
	assert dav_status(moved) == 201
	assert !os.exists(os.join_path(f.root, 'index.txt'))
	assert os.read_file(os.join_path(f.root, 'moved.txt'))! == 'hello'

	gone := dav_req(port, 'GET', '/dav/index.txt', [], '')
	assert dav_status(gone) == 404

	shallow := dav_req(port, 'MOVE', '/dav/sub/', ['Destination: /dav/sub2', 'Depth: 0'],
		'')
	assert dav_status(shallow) == 400

	os.write_file(os.join_path(f.root, 'copy.txt'), 'old') or { panic('write: ${err}') }
	no_over := dav_req(port, 'MOVE', '/dav/moved.txt', [
		'Destination: /dav/copy.txt',
		'Overwrite: F',
	], '')
	assert dav_status(no_over) == 412

	over := dav_req(port, 'MOVE', '/dav/moved.txt', ['Destination: /dav/copy.txt'], '')
	assert dav_status(over) == 204
	assert os.read_file(os.join_path(f.root, 'copy.txt'))! == 'hello'
	assert !os.exists(os.join_path(f.root, 'moved.txt'))

	deep := dav_req(port, 'MOVE', '/dav/copy.txt', ['Destination: /dav/nope/x.txt'], '')
	assert dav_status(deep) == 409

	missing := dav_req(port, 'MOVE', '/dav/missing.txt', ['Destination: /dav/x.txt'],
		'')
	assert dav_status(missing) == 404

	assert dav_leftovers(f.root).len == 0
}

fn test_dav_symlink_refused() {
	f := dav_fixture('symlink')
	link := os.join_path(f.root, 'link.txt')
	os.symlink(os.join_path(f.base, 'secret.txt'), link) or { panic('symlink: ${err}') }
	dir_link := os.join_path(f.root, 'dirlink')
	os.symlink(f.base, dir_link) or { panic('symlink: ${err}') }

	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	list := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 1'], '')
	assert dav_status(list) == 207
	assert list.contains('<D:href>/dav/link.txt</D:href>')
	assert list.contains('<D:status>HTTP/1.1 403 Forbidden</D:status>')
	assert !list.contains('secret')

	get := dav_req(port, 'GET', '/dav/link.txt', [], '')
	assert dav_status(get) == 403

	del := dav_req(port, 'DELETE', '/dav/link.txt', [], '')
	assert dav_status(del) == 403

	put := dav_req(port, 'PUT', '/dav/link.txt', [], 'overwrite')
	assert dav_status(put) == 403

	copy_link := dav_req(port, 'COPY', '/dav/link.txt', ['Destination: /dav/x.txt'], '')
	assert dav_status(copy_link) == 403

	copy_dir := dav_req(port, 'COPY', '/dav/empty/', ['Destination: /dav/empty2'], '')
	assert dav_status(copy_dir) == 201
	assert os.is_dir(os.join_path(f.root, 'empty2'))
}

fn test_dav_auth() {
	f := dav_fixture('auth')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
		realm:  'touse-dav'
		auth:   fn (a AuthOptions) bool {
			if a.path == '/dav/index.txt' && a.query == 'x=1&y=2' && a.user == 'alice'
				&& a.pass == 's:cret' && a.ip == '127.0.0.1' && a.port > 0 && a.port < 65536
				&& a.cookie == 'sid=abc; theme=dark' && !a.via_proxy && a.ua == 'test-agent/1.0'
				&& a.ref == 'https://example.test/from' {
				return true
			}
			if a.path == '/dav/index.txt' && a.query == 'sig=a%2Fb' && a.user == 'alice'
				&& a.pass == 's:cret' {
				return true
			}
			if a.path == '/dav/index.txt' && a.query == '' && a.user == 'alice'
				&& a.pass == 's:cret' {
				return true
			}
			if a.path == '/dav/sub' && a.user == 'alice' && a.pass == 's:cret' {
				return true
			}
			if a.path == '/dav' && a.user == '' && a.pass == '' {
				return true
			}
			if a.path == '/dav/cookie.txt' && a.user == '' && a.pass == '' && a.cookie == 'sid=abc' {
				return true
			}
			if a.path == '/dav/emptyhdr.txt' && a.user == '' && a.pass == '' && a.cookie == ''
				&& a.ua == '' && a.ref == '' && !a.via_proxy {
				return true
			}
			return false
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	full := dav_req(port, 'GET', '/dav/index.txt?x=1&y=2', [
		dav_basic_header('alice', 's:cret'),
		'Cookie: sid=abc; theme=dark',
		'User-Agent: test-agent/1.0',
		'Referer: https://example.test/from',
	], '')
	assert dav_status(full) == 200
	assert full.ends_with('hello')

	sig := dav_req(port, 'GET', '/dav/%69ndex.txt?sig=a%2Fb', [
		dav_basic_header('alice', 's:cret'),
	], '')
	assert dav_status(sig) == 200

	plain := dav_req(port, 'GET', '/dav/index.txt', [
		dav_basic_header('alice', 's:cret'),
	], '')
	assert dav_status(plain) == 200

	dot := dav_req(port, 'GET', '/dav/./index.txt?x=1&y=2', [
		dav_basic_header('alice', 's:cret'),
		'Cookie: sid=abc; theme=dark',
		'User-Agent: test-agent/1.0',
		'Referer: https://example.test/from',
	], '')
	assert dav_status(dot) == 200

	duplicate := dav_req(port, 'GET', '/dav//index.txt?x=1&y=2', [
		dav_basic_header('alice', 's:cret'),
		'Cookie: sid=abc; theme=dark',
		'User-Agent: test-agent/1.0',
		'Referer: https://example.test/from',
	], '')
	assert dav_status(duplicate) == 200

	slash := dav_req(port, 'PROPFIND', '/dav/sub/', [
		dav_basic_header('alice', 's:cret'),
		'Depth: 0',
	], '')
	assert dav_status(slash) == 207

	no_slash := dav_req(port, 'PROPFIND', '/dav/sub', [
		dav_basic_header('alice', 's:cret'),
		'Depth: 0',
	], '')
	assert dav_status(no_slash) == 207
	assert dav_header(no_slash, 'Content-Location') == '/dav/sub/'
	assert dav_header(no_slash, 'Location') == ''

	root_path := dav_req(port, 'OPTIONS', '/dav/', [], '')
	assert dav_status(root_path) == 200
	root_no_slash := dav_req(port, 'OPTIONS', '/dav', [], '')
	assert dav_status(root_no_slash) == 200
	assert dav_header(root_no_slash, 'Content-Location') == '/dav/'
	assert dav_header(root_no_slash, 'Location') == ''

	cookie := dav_req(port, 'OPTIONS', '/dav/cookie.txt', ['Cookie: sid=abc'], '')
	assert dav_status(cookie) == 200

	empty_headers := dav_req(port, 'OPTIONS', '/dav/emptyhdr.txt', [], '')
	assert dav_status(empty_headers) == 200

	missing_auth := dav_req(port, 'GET', '/dav/index.txt', [], '')
	assert dav_status(missing_auth) == 401
	assert dav_header(missing_auth, 'WWW-Authenticate') == 'Basic realm="touse-dav", Bearer realm="touse-dav"'

	wrong := dav_req(port, 'GET', '/dav/index.txt?x=1&y=2', [
		dav_basic_header('alice', 'bad'),
	], '')
	assert dav_status(wrong) == 401

	bearer := dav_req(port, 'GET', '/dav/index.txt', ['Authorization: Bearer token'],
		'')
	assert dav_status(bearer) == 401

	bad64 := dav_req(port, 'GET', '/dav/index.txt', ['Authorization: Basic !!!'], '')
	assert dav_status(bad64) == 401

	no_colon := dav_req(port, 'GET', '/dav/index.txt', [
		'Authorization: Basic ' + base64.encode('alice'.bytes()),
	], '')
	assert dav_status(no_colon) == 401

	put := dav_req(port, 'PUT', '/dav/new.txt', [], 'blocked')
	assert dav_status(put) == 401
	assert !os.exists(os.join_path(f.root, 'new.txt'))
}

fn test_dav_auth_bearer() {
	f := dav_fixture('auth_bearer')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
		realm:  'bearer-dav'
		auth:   fn (a AuthOptions) bool {
			return a.path == '/dav/index.txt' && a.bearer == 'secret-token' && a.user == ''
				&& a.pass == ''
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	ok := dav_req(port, 'GET', '/dav/index.txt', [
		'Authorization: Bearer secret-token',
	], '')
	assert dav_status(ok) == 200
	assert ok.ends_with('hello')

	lower := dav_req(port, 'GET', '/dav/index.txt', [
		'Authorization: bearer secret-token',
	], '')
	assert dav_status(lower) == 200

	wrong := dav_req(port, 'GET', '/dav/index.txt', [
		'Authorization: Bearer wrong',
	], '')
	assert dav_status(wrong) == 401
	assert dav_header(wrong, 'WWW-Authenticate') == 'Basic realm="bearer-dav", Bearer realm="bearer-dav"'

	missing := dav_req(port, 'GET', '/dav/index.txt', [], '')
	assert dav_status(missing) == 401
	assert dav_header(missing, 'WWW-Authenticate') == 'Basic realm="bearer-dav", Bearer realm="bearer-dav"'
}

fn test_dav_auth_challenges() {
	assert dav_challenge_header('DAV', true, true) == 'Basic realm="DAV", Bearer realm="DAV"'
	assert dav_challenge_header('DAV', true, false) == 'Basic realm="DAV"'
	assert dav_challenge_header('DAV', false, true) == 'Bearer realm="DAV"'
	assert dav_challenge_header('DAV', false, false) == ''

	f := dav_fixture('auth_challenges')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:             f.root
		prefix:           '/dav'
		realm:            'none-dav'
		basic_challenge:  false
		bearer_challenge: false
		auth:             fn (a AuthOptions) bool {
			return false
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	resp := dav_req(port, 'OPTIONS', '/dav/', [], '')
	assert dav_status(resp) == 401
	assert dav_header(resp, 'WWW-Authenticate') == ''
}

fn test_dav_auth_headers() {
	f := dav_fixture('auth_headers')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
		auth:   fn (a AuthOptions) bool {
			return a.path == '/dav/index.txt' && a.headers['host'] != ''
				&& a.headers['user-agent'] == 'headers-agent/1.0'
				&& a.headers['x-dav-test'] == 'one, two' && 'x-dav-empty' in a.headers
				&& a.headers['x-dav-empty'] == '' && a.headers['cookie'] == 'sid=abc'
				&& a.headers['authorization'].starts_with('Basic ')
				&& a.headers['content-length'] == '0'
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	resp := dav_req(port, 'GET', '/dav/index.txt', [
		dav_basic_header('alice', 's:cret'),
		'User-Agent: headers-agent/1.0',
		'X-Dav-Test: one',
		'X-Dav-Test: two',
		'X-Dav-Empty: ',
		'Cookie: sid=abc',
	], '')
	assert dav_status(resp) == 200
	assert resp.ends_with('hello')
}

fn test_dav_auth_proxy_headers() {
	f := dav_fixture('auth_proxy')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
		auth:   fn (a AuthOptions) bool {
			return a.path == '/dav' && a.via_proxy && a.ip == '127.0.0.1' && a.port > 0
				&& a.port < 65536
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	for header in [
		'Via: 1.1 proxy',
		'Forwarded: for=1.2.3.4',
		'X-Forwarded-For: 1.2.3.4',
		'X-Forwarded-Proto: https',
		'X-Real-IP: 1.2.3.4',
	] {
		resp := dav_req(port, 'OPTIONS', '/dav/', [header], '')
		assert dav_status(resp) == 200
	}

	empty := dav_req(port, 'OPTIONS', '/dav/', ['Via: '], '')
	assert dav_status(empty) == 401

	plain := dav_req(port, 'OPTIONS', '/dav/', [], '')
	assert dav_status(plain) == 401
}

fn test_dav_auth_realm_escaping() {
	f := dav_fixture('auth_realm')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
		realm:  'touse"dav\\x'
		auth:   fn (a AuthOptions) bool {
			return false
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	resp := dav_req(port, 'OPTIONS', '/dav/', [], '')
	assert dav_status(resp) == 401
	assert dav_header(resp, 'WWW-Authenticate') == 'Basic realm="touse\\"dav\\\\x", Bearer realm="touse\\"dav\\\\x"'
}

const dav_test_ns = 'urn:touse:dav-test'

fn dav_propfind_prop_body(prop string) string {
	return '<?xml version="1.0"?><d:propfind xmlns:d="DAV:" xmlns:z="${dav_test_ns}"><d:prop><z:${prop}/></d:prop></d:propfind>'
}

fn dav_proppatch_set_body(name string, value string) string {
	return '<?xml version="1.0"?><d:propertyupdate xmlns:d="DAV:" xmlns:z="${dav_test_ns}"><d:set><d:prop><z:${name}>${value}</z:${name}></d:prop></d:set></d:propertyupdate>'
}

fn test_dav_proppatch_dead_props() {
	f := dav_fixture('proppatch')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	set := dav_req(port, 'PROPPATCH', '/dav/index.txt', [], dav_proppatch_set_body('color',
		'blue'))
	assert dav_status(set) == 207
	assert set.to_lower().contains('content-type: application/xml')
	assert set.contains('<D:status>HTTP/1.1 200 OK</D:status>')
	assert set.contains('<N:color xmlns:N="${dav_test_ns}"/>')
	assert os.exists(os.join_path(f.root, '.touse-dav-props'))

	lookup := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert dav_status(lookup) == 207
	assert lookup.contains('<N:color xmlns:N="${dav_test_ns}">blue</N:color>')

	allprop := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], '')
	assert allprop.contains('<N:color xmlns:N="${dav_test_ns}">blue</N:color>')

	propname := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], '<?xml version="1.0"?><d:propfind xmlns:d="DAV:" xmlns:z="${dav_test_ns}"><d:propname/></d:propfind>')
	assert propname.contains('<N:color xmlns:N="${dav_test_ns}"/>')

	include := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], '<?xml version="1.0"?><d:propfind xmlns:d="DAV:" xmlns:z="${dav_test_ns}"><d:allprop/><d:include><z:missing/></d:include></d:propfind>')
	assert dav_status(include) == 207
	assert include.contains('<N:missing xmlns:N="${dav_test_ns}"/>')
	assert include.contains('HTTP/1.1 404 Not Found')

	include_bad := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], '<?xml version="1.0"?><d:propfind xmlns:d="DAV:" xmlns:z="${dav_test_ns}"><d:prop><z:color/></d:prop><d:include><z:color/></d:include></d:propfind>')
	assert dav_status(include_bad) == 400

	protected := dav_req(port, 'PROPPATCH', '/dav/index.txt', [], '<?xml version="1.0"?><d:propertyupdate xmlns:d="DAV:" xmlns:z="${dav_test_ns}"><d:set><d:prop><z:keep>yes</z:keep><d:getetag>"fake"</d:getetag></d:prop></d:set></d:propertyupdate>')
	assert dav_status(protected) == 207
	assert protected.contains('cannot-modify-protected-property')
	assert protected.contains('HTTP/1.1 403 Forbidden')
	assert protected.contains('HTTP/1.1 424 Failed Dependency')
	keep_missing := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], dav_propfind_prop_body('keep'))
	assert keep_missing.contains('HTTP/1.1 404 Not Found')

	keep := dav_req(port, 'PROPPATCH', '/dav/index.txt', [], dav_proppatch_set_body('keep',
		'yes'))
	assert dav_status(keep) == 207
	keep_found := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], dav_propfind_prop_body('keep'))
	assert keep_found.contains('<N:keep xmlns:N="${dav_test_ns}">yes</N:keep>')

	remove := dav_req(port, 'PROPPATCH', '/dav/index.txt', [], '<?xml version="1.0"?><d:propertyupdate xmlns:d="DAV:" xmlns:z="${dav_test_ns}"><d:remove><d:prop><z:color/></d:prop></d:remove></d:propertyupdate>')
	assert dav_status(remove) == 207
	gone := dav_req(port, 'PROPFIND', '/dav/index.txt', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert gone.contains('HTTP/1.1 404 Not Found')

	malformed := dav_req(port, 'PROPPATCH', '/dav/index.txt', [], '<d:propertyupdate')
	assert dav_status(malformed) == 400
	empty := dav_req(port, 'PROPPATCH', '/dav/index.txt', [], '')
	assert dav_status(empty) == 400
	missing := dav_req(port, 'PROPPATCH', '/dav/nope', [], dav_proppatch_set_body('x',
		'y'))
	assert dav_status(missing) == 404

	hidden := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 1'], '')
	assert !hidden.contains('.touse-dav-props')
	reserved := dav_req(port, 'GET', '/dav/.touse-dav-props', [], '')
	assert dav_status(reserved) == 403
	reserved_put := dav_req(port, 'PUT', '/dav/.touse-dav-props', [], 'x')
	assert dav_status(reserved_put) == 403

	dir_set := dav_req(port, 'PROPPATCH', '/dav/sub/', [], dav_proppatch_set_body('color',
		'green'))
	assert dav_status(dir_set) == 207
	dir_lookup := dav_req(port, 'PROPFIND', '/dav/sub/', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert dir_lookup.contains('green')
}

fn test_dav_props_copy_move_delete() {
	f := dav_fixture('props_xfer')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	assert dav_status(dav_req(port, 'PROPPATCH', '/dav/index.txt', [], dav_proppatch_set_body('color',
		'blue'))) == 207

	copy := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/prop-copy.txt',
	], '')
	assert dav_status(copy) == 201
	copied := dav_req(port, 'PROPFIND', '/dav/prop-copy.txt', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert copied.contains('blue')

	assert dav_status(dav_req(port, 'PUT', '/dav/prop-copy2.txt', [], 'old')) == 201
	assert dav_status(dav_req(port, 'PROPPATCH', '/dav/prop-copy2.txt', [], dav_proppatch_set_body('color',
		'green'))) == 207
	assert dav_status(dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/prop-copy2.txt',
	], '')) == 204
	overwritten := dav_req(port, 'PROPFIND', '/dav/prop-copy2.txt', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert overwritten.contains('blue')
	assert !overwritten.contains('green')

	move := dav_req(port, 'MOVE', '/dav/prop-copy.txt', [
		'Destination: /dav/prop-moved.txt',
	], '')
	assert dav_status(move) == 201
	moved := dav_req(port, 'PROPFIND', '/dav/prop-moved.txt', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert moved.contains('blue')
	assert dav_status(dav_req(port, 'PUT', '/dav/prop-copy.txt', [], 'fresh')) == 201
	recreated := dav_req(port, 'PROPFIND', '/dav/prop-copy.txt', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert recreated.contains('HTTP/1.1 404 Not Found')

	assert dav_status(dav_req(port, 'PUT', '/dav/prop-del.txt', [], 'x')) == 201
	assert dav_status(dav_req(port, 'PROPPATCH', '/dav/prop-del.txt', [], dav_proppatch_set_body('color',
		'red'))) == 207
	assert dav_status(dav_req(port, 'DELETE', '/dav/prop-del.txt', [], '')) == 204
	assert dav_status(dav_req(port, 'PUT', '/dav/prop-del.txt', [], 'y')) == 201
	deleted := dav_req(port, 'PROPFIND', '/dav/prop-del.txt', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert deleted.contains('HTTP/1.1 404 Not Found')

	os.mkdir_all(os.join_path(f.root, 'propsdir')) or { panic('mkdir: ${err}') }
	os.write_file(os.join_path(f.root, 'propsdir', 'child.txt'), 'child') or {
		panic('write: ${err}')
	}
	assert dav_status(dav_req(port, 'PROPPATCH', '/dav/propsdir/child.txt', [], dav_proppatch_set_body('color',
		'purple'))) == 207
	assert dav_status(dav_req(port, 'COPY', '/dav/propsdir/', [
		'Destination: /dav/propsdir0',
		'Depth: 0',
	], '')) == 201
	shallow := dav_req(port, 'PROPFIND', '/dav/propsdir0/', ['Depth: 0'], dav_propfind_prop_body('color'))
	assert shallow.contains('HTTP/1.1 404 Not Found')
}

fn test_dav_destination_rules() {
	f := dav_fixture('destination')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	https_plain := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: https://127.0.0.1:${port}/dav/tls.txt',
	], '')
	assert dav_status(https_plain) == 502
	assert !os.exists(os.join_path(f.root, 'tls.txt'))

	https_proxy := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: https://127.0.0.1:${port}/dav/tls.txt',
		'X-Forwarded-Proto: https',
	], '')
	assert dav_status(https_proxy) == 201
	assert os.exists(os.join_path(f.root, 'tls.txt'))

	https_other := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: https://example.com/dav/tls2.txt',
		'X-Forwarded-Proto: https',
	], '')
	assert dav_status(https_other) == 502

	encoded := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: http://127.0.0.1:${port}/dav/a%20b.txt',
	], '')
	assert dav_status(encoded) == 201
	assert os.exists(os.join_path(f.root, 'a b.txt'))

	relative := dav_req(port, 'COPY', '/dav/index.txt', ['Destination: dav/rel.txt'],
		'')
	assert dav_status(relative) == 400

	bad_escape := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/%zz.txt',
	], '')
	assert dav_status(bad_escape) == 400

	reserved := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/.touse-dav-props',
	], '')
	assert dav_status(reserved) == 403

	slash_file := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/newfile/',
	], '')
	assert dav_status(slash_file) == 409
	assert !os.exists(os.join_path(f.root, 'newfile'))

	slash_dir := dav_req(port, 'COPY', '/dav/sub/', ['Destination: /dav/newdir/'], '')
	assert dav_status(slash_dir) == 201
	assert os.is_dir(os.join_path(f.root, 'newdir'))

	put_slash := dav_req(port, 'PUT', '/dav/putdir/', [], 'x')
	assert dav_status(put_slash) == 409
}

fn test_dav_destination_auth() {
	f := dav_fixture('destination_auth')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
		auth:   fn (a AuthOptions) bool {
			if a.path == '/dav/auth-src.txt' {
				return true
			}
			return false
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	os.write_file(os.join_path(f.root, 'auth-src.txt'), 'auth') or { panic('write: ${err}') }
	denied := dav_req(port, 'COPY', '/dav/auth-src.txt', [
		'Destination: /dav/auth-dst.txt',
	], '')
	assert dav_status(denied) == 401
	assert dav_header(denied, 'WWW-Authenticate') == 'Basic realm="DAV", Bearer realm="DAV"'
	assert !os.exists(os.join_path(f.root, 'auth-dst.txt'))
}

fn test_dav_parent_symlink_refused() {
	f := dav_fixture('parent_link')
	os.symlink(f.base, os.join_path(f.root, 'linkdir')) or { panic('symlink: ${err}') }

	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	get := dav_req(port, 'GET', '/dav/linkdir/secret.txt', [], '')
	assert dav_status(get) == 403
	put := dav_req(port, 'PUT', '/dav/linkdir/new.txt', [], 'x')
	assert dav_status(put) == 403
	assert !os.exists(os.join_path(f.base, 'new.txt'))
	mkcol := dav_req(port, 'MKCOL', '/dav/linkdir/newdir', [], '')
	assert dav_status(mkcol) == 403
	copy := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/linkdir/copied.txt',
	], '')
	assert dav_status(copy) == 403
	del := dav_req(port, 'DELETE', '/dav/linkdir/secret.txt', [], '')
	assert dav_status(del) == 403
	assert os.exists(os.join_path(f.base, 'secret.txt'))

	list := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 1'], '')
	assert list.contains('<D:href>/dav/linkdir/</D:href>')
	assert list.contains('HTTP/1.1 403 Forbidden')
}

fn test_dav_conditions_get_delete_copy_move() {
	f := dav_fixture('conditions')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	got := dav_req(port, 'GET', '/dav/index.txt', [], '')
	assert dav_status(got) == 200
	etag := dav_header(got, 'ETag')
	assert etag != ''

	not_modified := dav_req(port, 'GET', '/dav/index.txt', ['If-None-Match: ${etag}'],
		'')
	assert dav_status(not_modified) == 304
	assert not_modified.ends_with('\r\n\r\n')

	stale_get := dav_req(port, 'GET', '/dav/index.txt', ['If-Match: "stale"'], '')
	assert dav_status(stale_get) == 412

	del_stale := dav_req(port, 'DELETE', '/dav/index.txt', ['If-Match: "stale"'], '')
	assert dav_status(del_stale) == 412
	assert os.exists(os.join_path(f.root, 'index.txt'))

	del_ius := dav_req(port, 'DELETE', '/dav/index.txt', [
		'If-Unmodified-Since: Wed, 21 Oct 2015 07:28:00 GMT',
	], '')
	assert dav_status(del_ius) == 412
	assert os.exists(os.join_path(f.root, 'index.txt'))

	copy_stale := dav_req(port, 'COPY', '/dav/index.txt', [
		'Destination: /dav/cond-copy.txt',
		'If-Match: "stale"',
	], '')
	assert dav_status(copy_stale) == 412
	assert !os.exists(os.join_path(f.root, 'cond-copy.txt'))

	move_star := dav_req(port, 'MOVE', '/dav/index.txt', [
		'Destination: /dav/cond-move.txt',
		'If-None-Match: *',
	], '')
	assert dav_status(move_star) == 412
	assert os.exists(os.join_path(f.root, 'index.txt'))
	assert !os.exists(os.join_path(f.root, 'cond-move.txt'))

	del_ok := dav_req(port, 'DELETE', '/dav/index.txt', ['If-Match: ${etag}'], '')
	assert dav_status(del_ok) == 204
	assert !os.exists(os.join_path(f.root, 'index.txt'))
}

fn test_dav_etag_inode() {
	f := dav_fixture('etag_inode')
	path := os.join_path(f.root, 'ino.txt')
	os.write_file(path, 'abcd') or { panic('write: ${err}') }
	st := os.stat(path)!

	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	first := dav_req(port, 'GET', '/dav/ino.txt', [], '')
	assert dav_status(first) == 200
	etag1 := dav_header(first, 'ETag')
	assert etag1 != ''

	assert dav_status(dav_req(port, 'PUT', '/dav/ino.txt', [], 'abcd')) == 204
	os.utime(path, int(st.atime), int(st.mtime))!

	second := dav_req(port, 'GET', '/dav/ino.txt', [], '')
	assert dav_status(second) == 200
	etag2 := dav_header(second, 'ETag')
	assert etag2 != ''
	assert etag1 != etag2
	assert etag2.replace('"', '').split('-').len >= 3
}
