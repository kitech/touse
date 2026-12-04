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

fn test_dav_options_and_unsupported() {
	f := dav_fixture('options')
	mut server := new_server(dav_base_config())
	server.dav(DavOptions{
		root:   f.root
		prefix: '/dav'
	})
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
	assert allow.contains('COPY')
	assert !allow.contains('PROPPATCH')
	assert !allow.contains('LOCK')
	assert dav_header(resp, 'MS-Author-Via') == 'DAV'

	for method in ['PROPPATCH', 'LOCK', 'UNLOCK', 'POST'] {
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
	})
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

	one := dav_req(port, 'PROPFIND', '/dav/', ['Depth: 1'], '')
	assert dav_status(one) == 207
	assert one.contains('<D:href>/dav/</D:href>')
	assert one.contains('<D:href>/dav/index.txt</D:href>')
	assert one.contains('<D:href>/dav/sub/</D:href>')
	assert one.contains('<D:collection/>')
	assert one.contains('<D:getcontentlength>5</D:getcontentlength>')
	assert one.contains('\n          <D:collection/>')
	assert one.contains('\n        <D:getcontentlength>5</D:getcontentlength>')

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
	})
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	dir := dav_req(port, 'PROPFIND', '/dav/sub', ['Depth: 0'], '')
	assert dav_status(dir) == 301
	assert dav_header(dir, 'Location') == '/dav/sub/'
	assert dav_header(dir, 'Content-Location') == '/dav/sub/'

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
	assert dav_status(root) == 301
	assert dav_header(root, 'Location') == '/dav/'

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
	})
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
	})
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
	})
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
	})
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
	})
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
	})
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
	assert dav_status(no_slash) == 301
	assert dav_header(no_slash, 'Location') == '/dav/sub/'
	assert dav_header(no_slash, 'Content-Location') == '/dav/sub/'

	root_path := dav_req(port, 'OPTIONS', '/dav/', [], '')
	assert dav_status(root_path) == 200
	root_no_slash := dav_req(port, 'OPTIONS', '/dav', [], '')
	assert dav_status(root_no_slash) == 301
	assert dav_header(root_no_slash, 'Location') == '/dav/'

	cookie := dav_req(port, 'OPTIONS', '/dav/cookie.txt', ['Cookie: sid=abc'], '')
	assert dav_status(cookie) == 200

	empty_headers := dav_req(port, 'OPTIONS', '/dav/emptyhdr.txt', [], '')
	assert dav_status(empty_headers) == 200

	missing_auth := dav_req(port, 'GET', '/dav/index.txt', [], '')
	assert dav_status(missing_auth) == 401
	assert dav_header(missing_auth, 'WWW-Authenticate') == 'Basic realm="touse-dav"'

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
	})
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
	})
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
	})
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	resp := dav_req(port, 'OPTIONS', '/dav/', [], '')
	assert dav_status(resp) == 401
	assert dav_header(resp, 'WWW-Authenticate') == 'Basic realm="touse\\"dav\\\\x"'
}
