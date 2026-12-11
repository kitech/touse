module http

import encoding.base64
import net
import os
import time

struct FmFixture {
	base string
	root string
}

fn fm_fixture(name string) FmFixture {
	base := os.join_path('/mnt/sda5/ostmp/opencode', 'touse_http_fm_${name}')
	os.rmdir_all(base) or {}
	root := os.join_path(base, 'root')
	os.mkdir_all(os.join_path(root, 'sub')) or { panic('mkdir: ${err}') }
	os.mkdir_all(os.join_path(root, 'empty')) or { panic('mkdir: ${err}') }
	os.write_file(os.join_path(root, 'index.txt'), 'hello') or { panic('write: ${err}') }
	os.write_file(os.join_path(root, 'sub', 'a.txt'), 'alpha') or { panic('write: ${err}') }
	os.write_file(os.join_path(base, 'secret.txt'), 'secret') or { panic('write: ${err}') }
	return FmFixture{
		base: base
		root: root
	}
}

fn fm_base_config() Config {
	return Config{
		host:              '127.0.0.1'
		port:              0
		accept_timeout_ms: 20
	}
}

fn fm_fetch(port int, raw string) string {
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

fn fm_status(resp string) int {
	line := resp.all_before('\r\n')
	parts := line.split(' ')
	if parts.len < 2 {
		return 0
	}
	return parts[1].int()
}

fn fm_header(resp string, name string) string {
	key := name.to_lower()
	for line in resp.split('\r\n') {
		if line.to_lower().starts_with(key + ':') {
			return line.all_after(':').trim_space()
		}
	}
	return ''
}

fn fm_req(port int, method string, path string, headers []string, body string) string {
	mut raw := '${method} ${path} HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\n'
	for h in headers {
		raw += h + '\r\n'
	}
	raw += 'Content-Length: ${body.len}\r\n\r\n' + body
	return fm_fetch(port, raw)
}

fn fm_form_body(fields map[string]string) string {
	mut parts := []string{}
	for key, value in fields {
		parts << '${url_encode_segment(key)}=${url_encode_segment(value)}'
	}
	return parts.join('&')
}

fn fm_post_fields(port int, path string, fields map[string]string) string {
	body := fm_form_body(fields)
	return fm_req(port, 'POST', path, [
		'Content-Type: application/x-www-form-urlencoded',
	], body)
}

fn fm_multipart_body(boundary string, fields map[string]string, filename string, data string) string {
	mut out := ''
	for key, value in fields {
		out += '--${boundary}\r\n'
		out += 'Content-Disposition: form-data; name="${key}"\r\n\r\n'
		out += '${value}\r\n'
	}
	if filename != '' {
		out += '--${boundary}\r\n'
		out += 'Content-Disposition: form-data; name="file"; filename="${filename}"\r\n'
		out += 'Content-Type: text/plain\r\n\r\n'
		out += '${data}\r\n'
	}
	out += '--${boundary}--\r\n'
	return out
}

fn fm_token_from(html string) string {
	marker := 'name="csrf" value="'
	idx := html.index(marker) or { return '' }
	rest := html[idx + marker.len..]
	end := rest.index_u8(`"`)
	if end < 0 {
		return ''
	}
	return rest[..end]
}

fn fm_cookie_token(resp string) string {
	value := fm_header(resp, 'Set-Cookie')
	if !value.starts_with('fm_csrf=') {
		return ''
	}
	return value[8..].all_before(';')
}

fn fm_body(resp string) string {
	return resp.all_after('\r\n\r\n')
}

fn fm_basic(user string, pass string) string {
	return 'Authorization: Basic ' + base64.encode('${user}:${pass}'.bytes())
}

fn test_filemanager_registration_errors() {
	mut server := new_server(fm_base_config())
	mut msg := ''
	server.filemanager(FileManagerOptions{
		root: ''
	}) or { msg = err.msg() }
	assert msg == 'filemanager: root is empty'

	f := fm_fixture('register')
	defer {
		os.rmdir_all(f.base) or {}
	}
	msg = ''
	server.filemanager(FileManagerOptions{
		root: os.join_path(f.root, 'index.txt')
	}) or { msg = err.msg() }
	assert msg.starts_with('filemanager: root is not a directory:')

	msg = ''
	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/a/../b'
	}) or { msg = err.msg() }
	assert msg == 'filemanager: prefix contains ".."'

	msg = ''
	server.filemanager(FileManagerOptions{
		root:          f.root
		max_edit_size: 0
	}) or { msg = err.msg() }
	assert msg == 'filemanager: max_edit_size must be positive'

	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/fm'
	})!
	msg = ''
	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/fm/'
	}) or { msg = err.msg() }
	assert msg == 'filemanager: prefix already registered: /fm'
}

fn test_filemanager_listing_download_and_editor() {
	f := fm_fixture('listing')
	defer {
		os.rmdir_all(f.base) or {}
	}
	os.symlink(os.join_path(f.base, 'secret.txt'), os.join_path(f.root, 'leak.txt')) or {
		panic('symlink: ${err}')
	}
	mut server := new_server(fm_base_config())
	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/fm'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	redirect := fm_req(port, 'GET', '/fm', [], '')
	assert fm_status(redirect) == 301
	assert fm_header(redirect, 'Location') == '/fm/'

	listing := fm_req(port, 'GET', '/fm/', [], '')
	assert fm_status(listing) == 200
	assert fm_header(listing, 'Content-Type').starts_with('text/html')
	assert fm_header(listing, 'Cache-Control') == 'no-store'
	assert fm_header(listing, 'X-Frame-Options') == 'DENY'
	assert fm_header(listing, 'Set-Cookie').contains('HttpOnly')
	body := fm_body(listing)
	assert body.contains('index.txt')
	assert body.contains('sub/')
	assert body.contains('New directory')
	assert body.contains('New text file')
	assert body.contains('Upload file')
	assert body.contains('class="fm-version"')
	assert body.contains('fm v${fm_version}')
	assert !body.contains('leak.txt')
	assert fm_token_from(body) != ''

	download := fm_req(port, 'GET', '/fm/index.txt', [], '')
	assert fm_status(download) == 200
	assert fm_header(download, 'Content-Type') == 'application/octet-stream'
	assert fm_header(download, 'Content-Disposition').starts_with('attachment; filename="index.txt"')
	assert fm_header(download, 'X-Content-Type-Options') == 'nosniff'
	assert fm_body(download) == 'hello'

	head := fm_req(port, 'HEAD', '/fm/index.txt', [], '')
	assert fm_status(head) == 200
	assert fm_header(head, 'Content-Disposition').contains('index.txt')

	editor := fm_req(port, 'GET', '/fm/index.txt?edit=1', [], '')
	assert fm_status(editor) == 200
	html := fm_body(editor)
	assert html.contains('<textarea')
	assert html.contains('>hello</textarea>')
	assert html.contains('value="save"')
	assert html.contains('name="mtime"')

	sub := fm_req(port, 'GET', '/fm/sub/', [], '')
	assert fm_status(sub) == 200
	assert fm_body(sub).contains('a.txt')

	symlink := fm_req(port, 'GET', '/fm/leak.txt', [], '')
	assert fm_status(symlink) == 403

	traversal := fm_req(port, 'GET', '/fm/%2e%2e/secret.txt', [], '')
	assert fm_status(traversal) == 403

	missing := fm_req(port, 'GET', '/fm/missing.txt', [], '')
	assert fm_status(missing) == 404
}

fn test_filemanager_mutations() {
	f := fm_fixture('mutations')
	defer {
		os.rmdir_all(f.base) or {}
	}
	mut server := new_server(fm_base_config())
	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/fm'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	listing := fm_req(port, 'GET', '/fm/', [], '')
	token := fm_token_from(fm_body(listing))
	assert token != ''

	created_dir := fm_post_fields(port, '/fm/', {
		'action': 'mkdir'
		'dir':    ''
		'name':   'newdir'
		'csrf':   token
	})
	assert fm_status(created_dir) == 303
	assert os.is_dir(os.join_path(f.root, 'newdir'))

	created := fm_post_fields(port, '/fm/', {
		'action':  'create'
		'dir':     'newdir'
		'name':    'note.txt'
		'content': 'one'
		'csrf':    token
	})
	assert fm_status(created) == 303
	assert os.read_file(os.join_path(f.root, 'newdir', 'note.txt'))! == 'one'

	existing := fm_post_fields(port, '/fm/', {
		'action':  'create'
		'dir':     ''
		'name':    'index.txt'
		'content': 'nope'
		'csrf':    token
	})
	assert fm_status(existing) == 409
	assert os.read_file(os.join_path(f.root, 'index.txt'))! == 'hello'

	saved := fm_post_fields(port, '/fm/newdir/note.txt', {
		'action':  'save'
		'path':    'newdir/note.txt'
		'content': 'two'
		'csrf':    token
	})
	assert fm_status(saved) == 303
	assert os.read_file(os.join_path(f.root, 'newdir', 'note.txt'))! == 'two'

	renamed := fm_post_fields(port, '/fm/newdir/', {
		'action': 'rename'
		'path':   'newdir/note.txt'
		'name':   'renamed.txt'
		'csrf':   token
	})
	assert fm_status(renamed) == 303
	assert !os.exists(os.join_path(f.root, 'newdir', 'note.txt'))
	assert os.read_file(os.join_path(f.root, 'newdir', 'renamed.txt'))! == 'two'

	deleted := fm_post_fields(port, '/fm/newdir/', {
		'action': 'delete'
		'path':   'newdir/renamed.txt'
		'csrf':   token
	})
	assert fm_status(deleted) == 303
	assert !os.exists(os.join_path(f.root, 'newdir', 'renamed.txt'))

	no_token := fm_post_fields(port, '/fm/', {
		'action':  'create'
		'name':    'evil.txt'
		'content': 'x'
	})
	assert fm_status(no_token) == 403
	assert !os.exists(os.join_path(f.root, 'evil.txt'))

	traversal_dir := fm_post_fields(port, '/fm/', {
		'action':  'create'
		'dir':     '..'
		'name':    'evil.txt'
		'content': 'x'
		'csrf':    token
	})
	assert fm_status(traversal_dir) == 403
	assert !os.exists(os.join_path(f.base, 'evil.txt'))

	traversal_name := fm_post_fields(port, '/fm/', {
		'action':  'create'
		'name':    '../evil.txt'
		'content': 'x'
		'csrf':    token
	})
	assert fm_status(traversal_name) == 400

	not_empty := fm_post_fields(port, '/fm/', {
		'action': 'delete'
		'path':   'sub'
		'csrf':   token
	})
	assert fm_status(not_empty) == 409
	assert os.exists(os.join_path(f.root, 'sub', 'a.txt'))

	recursive := fm_post_fields(port, '/fm/', {
		'action':    'delete'
		'path':      'sub'
		'recursive': '1'
		'csrf':      token
	})
	assert fm_status(recursive) == 303
	assert !os.exists(os.join_path(f.root, 'sub'))
}

fn test_filemanager_upload() {
	f := fm_fixture('upload')
	defer {
		os.rmdir_all(f.base) or {}
	}
	mut server := new_server(fm_base_config())
	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/fm'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	listing := fm_req(port, 'GET', '/fm/', [], '')
	token := fm_token_from(fm_body(listing))
	assert token != ''

	boundary := '----touse-fm-boundary'
	body := fm_multipart_body(boundary, {
		'action': 'upload'
		'csrf':   token
		'dir':    ''
	}, 'up.txt', 'uploaded')
	resp := fm_req(port, 'POST', '/fm/', [
		'Content-Type: multipart/form-data; boundary=${boundary}',
	], body)
	assert fm_status(resp) == 303
	assert os.read_file(os.join_path(f.root, 'up.txt'))! == 'uploaded'

	fallback := fm_post_fields(port, '/fm/', {
		'action':  'upload'
		'csrf':    token
		'name':    'pasted.txt'
		'content': 'pasted text'
	})
	assert fm_status(fallback) == 303
	assert os.read_file(os.join_path(f.root, 'pasted.txt'))! == 'pasted text'

	overwrite := fm_post_fields(port, '/fm/', {
		'action':    'upload'
		'csrf':      token
		'name':      'up.txt'
		'content':   'replaced'
		'overwrite': '1'
	})
	assert fm_status(overwrite) == 303
	assert os.read_file(os.join_path(f.root, 'up.txt'))! == 'replaced'
}

fn test_filemanager_auth() {
	f := fm_fixture('auth')
	defer {
		os.rmdir_all(f.base) or {}
	}
	mut server := new_server(fm_base_config())
	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/fm'
		auth:   fn (a AuthOptions) bool {
			return a.user == 'user' && a.pass == 'pass'
		}
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	unauthorized := fm_req(port, 'GET', '/fm/', [], '')
	assert fm_status(unauthorized) == 401
	challenge := fm_header(unauthorized, 'WWW-Authenticate')
	assert challenge.contains('Basic')
	assert challenge.contains('Bearer')

	ok := fm_req(port, 'GET', '/fm/', [fm_basic('user', 'pass')], '')
	assert fm_status(ok) == 200

	bad := fm_req(port, 'GET', '/fm/', [fm_basic('user', 'wrong')], '')
	assert fm_status(bad) == 401
}

fn test_filemanager_read_only() {
	f := fm_fixture('readonly')
	defer {
		os.rmdir_all(f.base) or {}
	}
	mut server := new_server(fm_base_config())
	server.filemanager(FileManagerOptions{
		root:      f.root
		prefix:    '/fm'
		read_only: true
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	listing := fm_req(port, 'GET', '/fm/', [], '')
	assert fm_status(listing) == 200
	body := fm_body(listing)
	assert !body.contains('New directory')
	assert !body.contains('New text file')

	token := fm_cookie_token(listing)
	assert token != ''
	rejected := fm_post_fields(port, '/fm/', {
		'action':  'create'
		'name':    'nope.txt'
		'content': 'x'
		'csrf':    token
	})
	assert fm_status(rejected) == 403
	assert !os.exists(os.join_path(f.root, 'nope.txt'))

	editor := fm_req(port, 'GET', '/fm/index.txt?edit=1', [], '')
	assert fm_status(editor) == 200
	html := fm_body(editor)
	assert html.contains('read-only')
	assert !html.contains('value="save"')
}

fn test_filemanager_methods_and_missing_file() {
	f := fm_fixture('methods')
	defer {
		os.rmdir_all(f.base) or {}
	}
	mut server := new_server(fm_base_config())
	server.filemanager(FileManagerOptions{
		root:   f.root
		prefix: '/fm'
	})!
	server.listen()!
	port := server.bound_port()!
	worker := spawn server.run()
	defer {
		server.stop()
		worker.wait() or {}
	}

	put := fm_req(port, 'PUT', '/fm/index.txt', [], 'x')
	assert fm_status(put) == 405
	assert fm_header(put, 'Allow') == 'GET, HEAD, POST'

	missing_editor := fm_req(port, 'GET', '/fm/missing.txt?edit=1', [], '')
	assert fm_status(missing_editor) == 404

	bad_ctype := fm_req(port, 'POST', '/fm/', ['Content-Type: text/plain'], 'action=create')
	assert fm_status(bad_ctype) == 403
}
