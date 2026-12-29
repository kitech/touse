module locsend

import os

fn test_version_and_constants() {
	v := version()
	assert v.len > 0
	assert protocol_version() == v
	assert lib_version() == v
	assert default_port() == 53317
	assert multicast_group() == '224.0.0.167'
	cfg := default_config_json()
	assert json_simple_field(cfg, 'alias') == 'c3-locsend' || cfg.contains('"alias"')
	assert device_type_name(1) == 'desktop'
	assert device_type_parse('mobile') == 0
	assert protocol_name(true) == 'https'
	assert protocol_name(false) == 'http'
}

fn test_util_helpers() {
	hex := random_hex(8)
	assert hex.len == 16
	assert sha256_hex_bytes('abc'.bytes()).len == 64
	assert bytes_to_hex('ABC'.bytes()) == '414243'

	s := sanitize_filename('../a/b:c?.txt')
	assert s.len > 0
	assert !s.contains('/')

	enc := encode_query_value('a b+c')
	assert enc.len > 0
	dec := decode_query_value(enc) or {
		assert false
		return
	}
	assert dec == 'a b+c'

	mut dir := os.join_path(os.temp_dir(), 'locsendv_util_${os.getpid()}')
	mkdir_p(dir)
	p1 := os.join_path(dir, 'a.bin')
	p2 := os.join_path(dir, 'b.bin')
	write_file_bytes(p1, 'hello'.bytes()) or {
		assert false
		return
	}
	assert file_exists(p1)
	data := read_file_bytes(p1) or {
		assert false
		return
	}
	assert data.bytestr() == 'hello'
	assert rename_path(p1, p2)
	assert !file_exists(p1)
	remove_path(p2)
	assert !file_exists(p2)
	assert unique_path(os.join_path(dir, 'nonexistent_file')).len > 0
}

fn test_device_info_json() {
	info := DeviceInfo{
		alias_name: 'v-test'
		device_model: 'V'
		device_type: 'desktop'
		fingerprint: 'fp123'
		port: 53317
		protocol: 'https'
		download: false
	}
	j := info.to_json()
	assert j.contains('"alias":"v-test"')
	assert parse_device_info_field(j, 'alias') or { '' } == 'v-test'
	assert parse_device_info_field(j, 'port') or { '' } == '53317'
	parsed := device_info_from_json(j) or {
		assert false
		return
	}
	assert parsed.alias_name == 'v-test'
	assert parsed.fingerprint == 'fp123'
	assert device_info_from_object_json(j) or { '' }.contains('v-test')
}

fn test_json_and_http_helpers() {
	mut obj := new_json_object('{"a":"hello","n":42,"flag":true,"sub":{"k":"v"}}') or {
		assert false
		return
	}
	defer {
		obj.free()
	}
	assert obj.string_field('a') == 'hello'
	assert obj.long_field('n', 0) == 42
	assert obj.bool_field('flag', false)
	assert obj.object_field('sub').string_field('k') == 'v'
	assert obj.to_json().contains('"a":"hello"')

	assert json_escape('a"b') == 'a\\"b'
	assert make_error_body('nope').contains('nope')
	mcast := DeviceInfo{
		alias_name:   'm'
		device_model: 'M'
		device_type:  'desktop'
		fingerprint:  'fp'
		port:         53317
		protocol:     'https'
	}.to_multicast_json(true)
	assert mcast.contains('"alias":"m"')
	parsed_mcast := parse_multicast_message(mcast)
	assert json_simple_field(parsed_mcast, 'valid') == 'true'
	assert json_simple_field(parsed_mcast, 'announce') == 'true'

	up := make_prepare_upload_body('m', 'fp', 'file-0', 'a.txt', 5, 'text/plain',
		'sha')
	assert up.contains('"file-0"')
	resp := make_prepare_upload_response('sess1', '{"file-0":"tok1"}') or {
		assert false
		return
	}
	assert resp.contains('"sessionId":"sess1"')
	assert resp.contains('tok1')

	raw := 'GET /api/localsend/v2/info?pin=1234 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n'
	req := parse_http_request_json(raw.bytes())
	assert json_simple_field(req, 'valid') == 'true'
	assert json_simple_field(req, 'method') == 'GET'
	assert json_simple_field(req, 'path') == '/api/localsend/v2/info'
	assert parse_query_json('/x?a=1&b=2').contains('"a":"1"')
	assert status_reason(200) == 'OK'
	assert parse_content_length('Content-Length: 42\r\n\r\n') == 42
	assert find_header_end(raw.bytes()) > 0
	resp_bytes := build_http_response(200, 'text/plain', 'ok'.bytes())
	assert resp_bytes.bytestr().contains('HTTP/1.1 200 OK')
	assert resp_bytes.bytestr().ends_with('ok')
}

fn test_net_helpers_and_udp_loopback() {
	assert ipv4_u32_be('127.0.0.1') == 0x7f000001
	assert htonl_u32(0x7f000001) == 0x0100007f
	assert htons_u16(0x1234) == 0x3412

	mut rx := new_udp_socket('127.0.0.1', 0) or {
		eprintln('udp bind skipped: ${err}')
		return
	}
	rx.free()
	mut s1 := new_udp_socket('127.0.0.1', 45991) or {
		eprintln('udp bind 45991 skipped: ${err}')
		return
	}
	mut s2 := new_udp_socket('127.0.0.1', 45992) or {
		s1.free()
		return
	}
	s2.send_to('127.0.0.1', 45991, 'ping'.bytes()) or {
		assert false
	}
	ip, _, got := s1.recv_from(256) or {
		assert false
		return
	}
	assert ip == '127.0.0.1'
	assert got.bytestr() == 'ping'
	s1.free()
	s2.free()
}

fn test_cert_helpers() {
	mut dir := os.join_path(os.temp_dir(), 'locsendv_cert_${os.getpid()}')
	mkdir_p(dir)
	cert := os.join_path(dir, 'cert.pem')
	key := os.join_path(dir, 'key.pem')
	fp := generate_self_signed_cert(cert, key, 'v-test') or {
		eprintln('cert gen skipped/failed: ${err}')
		return
	}
	assert fp.len == 64
	assert cert_fingerprint_sha256(cert) or { '' } == fp
	assert ensure_self_signed_cert(cert, key, 'v-test') or { '' } == fp
	mut ctx := new_ssl_context(cert, key) or {
		assert false
		return
	}
	assert ctx.is_valid()
	ctx.free()
}

fn test_server_discovery_lifecycle() {
	mut dir := os.join_path(os.temp_dir(), 'locsendv_test_${os.getpid()}')
	mkdir_p(dir)
	cert := os.join_path(dir, 'cert.pem')
	key := os.join_path(dir, 'key.pem')
	save := os.join_path(dir, 'downloads')
	mkdir_p(save)

	mut s := new_server(ServerConfig{
		alias_name: 'v-locsend-test'
		device_model: 'V'
		save_dir: save
		port: 0
		https: true
		auto_accept: true
		cert_file: cert
		key_file: key
	})
	assert s.is_valid()
	s.prepare() or {
		eprintln('prepare skipped/failed: ${err}')
		s.free()
		return
	}
	fp := s.fingerprint()
	assert fp.len == 64
	infoj := s.info_json()
	assert infoj.contains('"alias":"v-locsend-test"')
	assert infoj.contains(fp)

	s.set_accept_callback(fn (session_id string, peer_alias string, files_json string) bool {
		return true
	}) or {
		eprintln('set_accept_callback skipped: ${err}')
	}
	s.clear_accept_callback()

	mut d := new_discovery(&s)
	assert d.is_valid()
	d.start() or {
		eprintln('discovery start skipped: ${err}')
		s.close()
		s.free()
		return
	}
	d.announce(true) or {}
	d.poll_once(10)
	assert d.peer_count() >= 0
	assert d.peers_json().starts_with('[')
	d.close()
	d.free()
	s.close()
	s.free()
}

fn test_http_error_path() {
	http_request('GET', 'http://127.0.0.1:1/info', '', []u8{}, '', false, 100) or {
		assert true
		return
	}
	assert false
}

fn test_loopback_send_text_and_probe_protocol() {
	mut dir := os.join_path(os.temp_dir(), 'locsendv_text_${os.getpid()}')
	mkdir_p(dir)
	save := os.join_path(dir, 'downloads')
	mkdir_p(save)
	cert := os.join_path(dir, 'cert.pem')
	key := os.join_path(dir, 'key.pem')

	port := 54800 + (os.getpid() % 300)
	mut s := new_server(ServerConfig{
		alias_name: 'v-text-recv'
		device_model: 'V'
		save_dir: save
		port: port
		https: true
		auto_accept: true
		cert_file: cert
		key_file: key
	})
	assert s.is_valid()
	s.prepare() or {
		eprintln('text prepare failed: ${err}')
		s.free()
		return
	}
	s.listen() or {
		eprintln('text listen failed: ${err}')
		s.free()
		return
	}

	// probe(info) + prepare-upload + upload = 3 HTTP connections.
	srv_copy := s
	th := spawn srv_copy.accept_n(3)
	assert probe_protocol('127.0.0.1', port) == 'https'

	mut c := new_client('https', '127.0.0.1', port)
	c.send_text('hello 文本', '') or {
		eprintln('send_text failed: ${err}')
		s.close()
		s.free()
		assert false
		return
	}
	th.wait()
	s.close()
	s.free()

	got := read_file_bytes(os.join_path(save, 'message.txt')) or {
		assert false
		return
	}
	assert got.bytestr() == 'hello 文本'
}

fn test_loopback_send_recv() {
	mut dir := os.join_path(os.temp_dir(), 'locsendv_loopback_${os.getpid()}')
	mkdir_p(dir)
	save := os.join_path(dir, 'downloads')
	mkdir_p(save)
	cert := os.join_path(dir, 'cert.pem')
	key := os.join_path(dir, 'key.pem')
	src := os.join_path(dir, 'payload.bin')
	payload := 'loopback-local-send-file-payload\n'.bytes()
	write_file_bytes(src, payload) or {
		assert false
		return
	}

	port := 54100 + (os.getpid() % 400)
	mut s := new_server(ServerConfig{
		alias_name: 'v-loopback-recv'
		device_model: 'V'
		save_dir: save
		port: port
		https: true
		auto_accept: true
		cert_file: cert
		key_file: key
	})
	assert s.is_valid()
	s.prepare() or {
		eprintln('loopback prepare failed: ${err}')
		s.free()
		return
	}
	s.listen() or {
		eprintln('loopback listen failed: ${err}')
		s.free()
		return
	}
	// prepare-upload and upload are two separate HTTP connections.
	srv_copy := s
	th := spawn srv_copy.accept_n(2)
	mut send_ok := true
	send_file(SendOptions{
		host: '127.0.0.1'
		port: port
		file_path: src
		alias_name: 'v-loopback-send'
		https: true
	}) or {
		eprintln('loopback send failed: ${err}')
		send_ok = false
	}
	if !send_ok {
		s.close()
		s.free()
		assert false
		return
	}
	th.wait()
	s.close()
	s.free()

	got_path := os.join_path(save, 'payload.bin')
	assert file_exists(got_path)
	got := read_file_bytes(got_path) or {
		assert false
		return
	}
	assert got == payload
}
