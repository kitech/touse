import os
import locsend

fn check(cond bool, name string) {
	if !cond {
		eprintln('FAIL: ${name}')
		exit(1)
	}
}

// ---- protocol constants & helpers ----
check(locsend.version().len > 0, 'version')
check(locsend.protocol_version() == locsend.version(), 'protocol_version')
check(locsend.default_port() == 53317, 'default_port')
check(locsend.multicast_group() == '224.0.0.167', 'multicast_group')
check(locsend.protocol_name(true) == 'https', 'protocol_name https')
check(locsend.protocol_name(false) == 'http', 'protocol_name http')
check(locsend.device_type_name(1) == 'desktop', 'device_type_name')
check(locsend.device_type_parse('mobile') == 0, 'device_type_parse')
check(locsend.random_hex(8).len == 16, 'random_hex')
check(locsend.sha256_hex_bytes('abc'.bytes()).len == 64, 'sha256_hex_bytes')
check(locsend.encode_query_value('a b+c').len > 0, 'encode_query_value')
check(locsend.decode_query_value('a%20b') or { '' } == 'a b', 'decode_query_value')

info := locsend.DeviceInfo{
	alias_name: 'v-demo'
	device_model: 'V'
	device_type: 'desktop'
	fingerprint: 'fp123'
	port: 53317
	protocol: 'https'
}
j := info.to_json()
check(j.contains('"alias":"v-demo"'), 'device_info to_json')
check(locsend.parse_device_info_field(j, 'alias') or { '' } == 'v-demo', 'parse_device_info_field')
check(locsend.parse_query_json('/x?a=1&b=2').contains('"b":"2"'), 'parse_query_json')

raw := 'GET /api/localsend/v2/info?s=1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n'
req_json := locsend.parse_http_request_json(raw.bytes())
check(locsend.json_simple_field(req_json, 'path') == '/api/localsend/v2/info', 'parse_http_request path')
check(req_json.contains('"query":{"s":"1"}'), 'parse_http_request query')

// ---- loopback HTTPS send / receive ----
mut dir := os.join_path(os.temp_dir(), 'locsend_vsh_${os.getpid()}')
locsend.mkdir_p(dir)
save := os.join_path(dir, 'downloads')
locsend.mkdir_p(save)
cert := os.join_path(dir, 'cert.pem')
key := os.join_path(dir, 'key.pem')
src := os.join_path(dir, 'payload.bin')
payload := 'vsh-loopback-payload\n'.bytes()
locsend.write_file_bytes(src, payload) or {
	eprintln('FAIL: write payload: ${err}')
	exit(1)
}

port := 54500 + (os.getpid() % 400)
mut srv := locsend.new_server(locsend.ServerConfig{
	alias_name: 'vsh-recv'
	device_model: 'V'
	save_dir: save
	port: port
	https: true
	auto_accept: true
	cert_file: cert
	key_file: key
})
check(srv.is_valid(), 'server is_valid')
srv.prepare() or {
	eprintln('FAIL: server prepare: ${err}')
	exit(1)
}
srv.listen() or {
	eprintln('FAIL: server listen: ${err}')
	exit(1)
}
fp := srv.fingerprint()
check(fp.len == 64, 'server fingerprint')
check(srv.info_json().contains('"alias":"vsh-recv"'), 'server info_json')

// prepare-upload + upload are two separate HTTP connections.
srv_copy := srv
th := spawn srv_copy.accept_n(2)
locsend.send_file(locsend.SendOptions{
	host: '127.0.0.1'
	port: port
	file_path: src
	alias_name: 'vsh-send'
	https: true
}) or {
	eprintln('FAIL: send_file: ${err}')
	exit(1)
}
th.wait()
srv.close()
srv.free()

got_path := os.join_path(save, 'payload.bin')
check(locsend.file_exists(got_path), 'received file exists')
got := locsend.read_file_bytes(got_path) or {
	eprintln('FAIL: read received: ${err}')
	exit(1)
}
check(got == payload, 'received payload matches')

// cleanup
locsend.remove_path(got_path)
locsend.remove_path(src)
println('vsh demo: all checks passed')
