@[has_globals]
module locsend

// Class-style V wrapper over the pure C3 locsend core via its C ABI shim.
// Build/test with V's default TCC backend:
//   ./locsend/build.sh   (builds locsend/build/locsend_tcc.o)
//   v test locsend/locsend_test.v
// Reverse-download endpoints remain TODO in the C3 core.

#flag -I@DIR/src
#flag @DIR/build/locsend_tcc.o
#flag -lcurl
#flag -lssl
#flag -lcrypto
#flag -lm
#flag -lpthread
#flag -ldl

#include "locsend.h"

fn C.locsend_last_error() &char
fn C.locsend_string_free(p voidptr)
fn C.locsend_version() &char
fn C.locsend_protocol_version() &char
fn C.locsend_default_port() int
fn C.locsend_multicast_group() &char
fn C.locsend_now_ms() i64

fn C.locsend_random_hex(nbytes usize) &char
fn C.locsend_sha256_hex_bytes(data &char, len usize) &char
fn C.locsend_sha256_hex_file(path &char) &char
fn C.locsend_sanitize_filename(name &char) &char
fn C.locsend_unique_path(path &char) &char
fn C.locsend_file_exists(path &char) bool
fn C.locsend_mkdir_p(path &char)
fn C.locsend_rename_path(old_path &char, new_path &char) bool
fn C.locsend_remove_path(path &char)
fn C.locsend_encode_query_value(s &char) &char
fn C.locsend_decode_query_value(s &char) &char

fn C.locsend_cert_fingerprint_sha256(cert_path &char) &char
fn C.locsend_ensure_self_signed_cert(cert_path &char, key_path &char, cn &char) &char

fn C.locsend_make_device_info_json(alias_name &char, device_model &char, device_type &char, fingerprint &char, port int, protocol &char, download bool) &char
fn C.locsend_parse_device_info_field(json &char, field &char) &char

fn C.locsend_make_base_url(protocol &char, host &char, port int) &char
fn C.locsend_client_info_json(base_url &char) &char
fn C.locsend_client_register(base_url &char, alias_name &char, device_model &char, device_type &char, fingerprint &char, port int, protocol &char, download bool) int
fn C.locsend_client_prepare_upload_json(base_url &char, alias_name &char, fingerprint &char, file_path &char, pin &char) &char
fn C.locsend_client_upload_file(base_url &char, session_id &char, file_id &char, token &char, file_path &char) int
fn C.locsend_client_cancel(base_url &char, session_id &char) int
fn C.locsend_send_file(host &char, port int, file_path &char, alias_name &char, pin &char, https bool) int
fn C.locsend_client_send_text(base_url &char, alias_name &char, fingerprint &char, text &char, pin &char) int
fn C.locsend_client_probe_protocol(host &char, port int) &char
fn C.locsend_client_prepare_download_json(base_url &char, session_id &char) &char
fn C.locsend_client_download_file(base_url &char, session_id &char, file_id &char, out_len &usize) &char

fn C.locsend_server_new(alias_name &char, device_model &char, save_dir &char, port int, https bool, auto_accept bool, pin &char, cert_file &char, key_file &char) voidptr
fn C.locsend_server_prepare(handle voidptr) int
fn C.locsend_server_listen(handle voidptr) int
fn C.locsend_server_accept_once(handle voidptr) int
fn C.locsend_server_close(handle voidptr)
fn C.locsend_server_free(handle voidptr)
fn C.locsend_server_fingerprint(handle voidptr) &char
fn C.locsend_server_port(handle voidptr) int
fn C.locsend_server_alias(handle voidptr) &char
fn C.locsend_server_protocol(handle voidptr) &char
fn C.locsend_server_save_dir(handle voidptr) &char
fn C.locsend_server_info_json(handle voidptr) &char

fn C.locsend_discovery_new(server_handle voidptr) voidptr
fn C.locsend_discovery_start(handle voidptr) int
fn C.locsend_discovery_announce(handle voidptr, announce bool) int
fn C.locsend_discovery_poll_once(handle voidptr, timeout_ms i64)
fn C.locsend_discovery_respond(handle voidptr, ip &char, port u16) int
fn C.locsend_discovery_peer_count(handle voidptr) int
fn C.locsend_discovery_peers_json(handle voidptr) &char
fn C.locsend_discovery_close(handle voidptr)
fn C.locsend_discovery_free(handle voidptr)

// Extended C ABI exports
fn C.locsend_lib_version() &char
fn C.locsend_default_config_json() &char
fn C.locsend_device_type_name(type_code int) &char
fn C.locsend_device_type_parse(name &char) int
fn C.locsend_protocol_name(https bool) &char

fn C.locsend_bytes_to_hex(data &char, len usize) &char
fn C.locsend_read_file_bytes(path &char, out_len &usize) &char
fn C.locsend_write_file_bytes(path &char, data &char, len usize) int
fn C.locsend_json_parse(body &char) voidptr
fn C.locsend_json_free(handle voidptr)
fn C.locsend_obj_get_string(obj voidptr, key &char) &char
fn C.locsend_obj_get_long(obj voidptr, key &char, def i64) i64
fn C.locsend_obj_get_bool(obj voidptr, key &char, def bool) bool
fn C.locsend_obj_get_object(obj voidptr, key &char) voidptr
fn C.locsend_json_stringify(obj voidptr) &char

fn C.locsend_generate_self_signed_cert(cert_path &char, key_path &char, cn &char) &char
fn C.locsend_ssl_ctx_new(cert_path &char, key_path &char) voidptr
fn C.locsend_ssl_ctx_free(handle voidptr)

fn C.locsend_json_escape(s &char) &char
fn C.locsend_make_error_body(message &char) &char
fn C.locsend_make_multicast_body(alias_name &char, device_model &char, device_type &char, fingerprint &char, port int, protocol &char, announce bool) &char
fn C.locsend_parse_multicast_message(body &char) &char
fn C.locsend_make_prepare_upload_body(alias_name &char, fingerprint &char, file_id &char, file_name &char, file_size u64, file_type &char, sha256 &char) &char
fn C.locsend_make_prepare_upload_response(session_id &char, tokens_json &char) &char
fn C.locsend_make_device_info_json_from_object(body &char) &char

fn C.locsend_http_request(method &char, url &char, content_type &char, body &char, body_len usize, pin_code &char, has_pin bool, timeout_ms i64, out_body &&char, out_len &usize) int
fn C.locsend_server_set_accept_callback(handle voidptr, cb voidptr, user_data voidptr) int
fn C.locsend_discovery_run_loop(handle voidptr)

fn C.locsend_parse_http_request_json(data &char, len usize) &char
fn C.locsend_parse_query_json(target &char) &char
fn C.locsend_status_reason(status u16) &char
fn C.locsend_build_http_response(status u16, content_type &char, body &char, body_len usize, out_len &usize) &char

fn C.locsend_parse_content_length(headers &char) i64
fn C.locsend_find_header_end(data &char, len usize) i64
fn C.locsend_ipv4_u32_be(ip &char) u32
fn C.locsend_htonl_u32(x u32) u32
fn C.locsend_htons_u16(x u16) u16
fn C.locsend_udp_bind(host &char, port u16) voidptr
fn C.locsend_udp_free(handle voidptr)
fn C.locsend_udp_join_multicast(handle voidptr, group_ip &char, iface_ip &char) int
fn C.locsend_udp_set_multicast_ttl(handle voidptr, ttl int) int
fn C.locsend_udp_set_multicast_loop(handle voidptr, enabled bool) int
fn C.locsend_udp_send_to(handle voidptr, ip &char, port u16, data &char, len usize) int
fn C.locsend_udp_recv_from(handle voidptr, buf &char, cap usize, out_ip &char, ip_cap usize, out_port &u16) i64

fn cstr_or_empty(p &char) string {
	if p == unsafe { nil } {
		return ''
	}
	return unsafe { cstring_to_vstring(p) }
}

fn take_cstr(p &char) string {
	if p == unsafe { nil } {
		return ''
	}
	s := unsafe { cstring_to_vstring(p) }
	C.locsend_string_free(voidptr(p))
	return s
}

fn last_error() string {
	return cstr_or_empty(C.locsend_last_error())
}

fn capi_error(prefix string) IError {
	msg := last_error()
	if msg.len > 0 {
		return error('${prefix}: ${msg}')
	}
	return error(prefix)
}

// ---- common ----

pub fn version() string {
	return take_cstr(C.locsend_version())
}

pub fn protocol_version() string {
	return take_cstr(C.locsend_protocol_version())
}

pub fn default_port() int {
	return C.locsend_default_port()
}

pub fn multicast_group() string {
	return take_cstr(C.locsend_multicast_group())
}

pub fn now_ms() i64 {
	return C.locsend_now_ms()
}

// ---- util ----

pub fn random_hex(nbytes usize) string {
	return take_cstr(C.locsend_random_hex(nbytes))
}

pub fn sha256_hex_bytes(data []u8) string {
	if data.len == 0 {
		return take_cstr(C.locsend_sha256_hex_bytes(&char(unsafe { nil }), 0))
	}
	return take_cstr(C.locsend_sha256_hex_bytes(&char(&data[0]), usize(data.len)))
}

pub fn sha256_hex_file(path string) !string {
	p := C.locsend_sha256_hex_file(path.str)
	s := take_cstr(p)
	if s.len == 0 {
		msg := last_error()
		if msg.len > 0 {
			return error(msg)
		}
		// Empty result is unlikely for a real file; treat as error when C reported.
	}
	// C API sets error and returns empty string on failure.
	le := last_error()
	if le.len > 0 && s.len == 0 {
		return error(le)
	}
	return s
}

pub fn sanitize_filename(name string) string {
	return take_cstr(C.locsend_sanitize_filename(name.str))
}

pub fn unique_path(path string) string {
	return take_cstr(C.locsend_unique_path(path.str))
}

pub fn file_exists(path string) bool {
	return C.locsend_file_exists(path.str)
}

pub fn mkdir_p(path string) {
	C.locsend_mkdir_p(path.str)
}

pub fn rename_path(old_path string, new_path string) bool {
	return C.locsend_rename_path(old_path.str, new_path.str)
}

pub fn remove_path(path string) {
	C.locsend_remove_path(path.str)
}

pub fn encode_query_value(s string) string {
	return take_cstr(C.locsend_encode_query_value(s.str))
}

pub fn decode_query_value(s string) !string {
	p := C.locsend_decode_query_value(s.str)
	out := take_cstr(p)
	le := last_error()
	if le.len > 0 && out.len == 0 {
		return error(le)
	}
	return out
}

// ---- crypto/cert ----

pub fn cert_fingerprint_sha256(cert_path string) !string {
	p := C.locsend_cert_fingerprint_sha256(cert_path.str)
	out := take_cstr(p)
	if out.len == 0 {
		return capi_error('cert_fingerprint_sha256 failed')
	}
	return out
}

pub fn ensure_self_signed_cert(cert_path string, key_path string, cn string) !string {
	p := C.locsend_ensure_self_signed_cert(cert_path.str, key_path.str, cn.str)
	out := take_cstr(p)
	if out.len == 0 {
		return capi_error('ensure_self_signed_cert failed')
	}
	return out
}

// ---- json/device info ----

pub struct DeviceInfo {
pub mut:
	alias_name   string = 'v-locsend'
	device_model string
	device_type  string = 'desktop'
	fingerprint  string
	port         int    = 53317
	protocol     string = 'https'
	download     bool
}

pub fn (info DeviceInfo) to_json() string {
	return take_cstr(C.locsend_make_device_info_json(info.alias_name.str, info.device_model.str,
		info.device_type.str, info.fingerprint.str, info.port, info.protocol.str, info.download))
}

pub fn parse_device_info_field(json string, field string) !string {
	p := C.locsend_parse_device_info_field(json.str, field.str)
	out := take_cstr(p)
	le := last_error()
	if le.len > 0 {
		return error(le)
	}
	return out
}

// ---- client ----

pub fn make_base_url(protocol string, host string, port int) string {
	return take_cstr(C.locsend_make_base_url(protocol.str, host.str, port))
}

pub struct Client {
pub:
	base_url string
}

pub fn new_client(protocol string, host string, port int) Client {
	return Client{
		base_url: make_base_url(protocol, host, port)
	}
}

pub fn new_client_with_base_url(base_url string) Client {
	return Client{
		base_url: base_url
	}
}

pub fn (c Client) info_json() !string {
	p := C.locsend_client_info_json(c.base_url.str)
	out := take_cstr(p)
	if out.len == 0 {
		return capi_error('client_info failed')
	}
	return out
}

pub fn (c Client) register(info DeviceInfo) ! {
	rc := C.locsend_client_register(c.base_url.str, info.alias_name.str, info.device_model.str,
		info.device_type.str, info.fingerprint.str, info.port, info.protocol.str, info.download)
	if rc != 0 {
		return capi_error('client_register failed')
	}
}

pub struct PrepareUploadResult {
pub:
	session_id string
	file_id    string
	token      string
	status     int
}

pub fn (c Client) prepare_upload(alias_name string, fingerprint string, file_path string, pin string) !PrepareUploadResult {
	p := C.locsend_client_prepare_upload_json(c.base_url.str, alias_name.str, fingerprint.str,
		file_path.str, pin.str)
	out := take_cstr(p)
	if out.len == 0 {
		return capi_error('prepare_upload failed')
	}
	return PrepareUploadResult{
		session_id: parse_device_info_field(out, 'sessionId') or { json_simple_field(out, 'sessionId') }
		file_id:    json_simple_field(out, 'fileId')
		token:      json_simple_field(out, 'token')
		status:     json_simple_field(out, 'status').int()
	}
}

fn json_simple_field(json string, field string) string {
	// Minimal extractor for flat JSON object values produced by our C shim.
	key := '"${field}":'
	start := json.index(key) or { return '' }
	mut i := start + key.len
	for i < json.len && (json[i] == ` ` || json[i] == `\t`) {
		i++
	}
	if i >= json.len {
		return ''
	}
	if json[i] == `"` {
		i++
		mut s := ''
		for i < json.len {
			ch := json[i]
			if ch == `\\` && i + 1 < json.len {
				s += json[i + 1].ascii_str()
				i += 2
				continue
			}
			if ch == `"` {
				break
			}
			s += ch.ascii_str()
			i++
		}
		return s
	}
	mut e := i
	for e < json.len && json[e] != `,` && json[e] != `}` && json[e] != ` ` {
		e++
	}
	return json[i..e]
}

pub fn (c Client) upload_file(session_id string, file_id string, token string, file_path string) !int {
	status := C.locsend_client_upload_file(c.base_url.str, session_id.str, file_id.str, token.str, file_path.str)
	if status < 0 {
		return capi_error('upload_file failed')
	}
	return status
}

pub fn (c Client) cancel(session_id string) ! {
	rc := C.locsend_client_cancel(c.base_url.str, session_id.str)
	if rc != 0 {
		return capi_error('cancel failed')
	}
}

pub fn (c Client) send_text(text string, pin string) ! {
	rc := C.locsend_client_send_text(c.base_url.str, 'v-send'.str, 'v-send-ephemeral'.str,
		text.str, pin.str)
	if rc != 0 {
		return capi_error('send_text failed')
	}
}

pub fn (c Client) prepare_download(session_id string) !string {
	out := take_cstr(C.locsend_client_prepare_download_json(c.base_url.str, session_id.str))
	if out.len == 0 {
		return capi_error('prepare_download failed')
	}
	return out
}

pub fn (c Client) download_file(session_id string, file_id string) ![]u8 {
	mut out_len := usize(0)
	p := C.locsend_client_download_file(c.base_url.str, session_id.str, file_id.str, &out_len)
	if p == unsafe { nil } {
		if out_len == 0 {
			return []u8{}
		}
		return capi_error('download_file failed')
	}
	res := bytes_from_cptr(p, out_len)
	C.locsend_string_free(voidptr(p))
	return res
}

pub fn probe_protocol(host string, port int) string {
	return take_cstr(C.locsend_client_probe_protocol(host.str, port))
}

pub struct SendOptions {
pub mut:
	host       string
	port       int    = 53317
	file_path  string
	alias_name string = 'v-send'
	pin        string
	https      bool   = true
}

pub struct Sender {}

pub fn new_sender() Sender {
	return Sender{}
}

pub fn (s Sender) send_file(opt SendOptions) ! {
	rc := C.locsend_send_file(opt.host.str, opt.port, opt.file_path.str, opt.alias_name.str,
		opt.pin.str, opt.https)
	if rc != 0 {
		return capi_error('send_file failed')
	}
}

pub fn send_file(opt SendOptions) ! {
	new_sender().send_file(opt)!
}

// ---- server ----

pub struct ServerConfig {
pub mut:
	alias_name   string = 'v-locsend'
	device_model string = 'V'
	save_dir     string = 'downloads'
	port         int    = 53317
	https        bool   = true
	auto_accept  bool
	pin          string
	cert_file    string = 'locsend-cert.pem'
	key_file     string = 'locsend-key.pem'
}

pub struct Server {
mut:
	handle voidptr
pub:
	config ServerConfig
}

pub fn new_server(cfg ServerConfig) Server {
	handle := C.locsend_server_new(cfg.alias_name.str, cfg.device_model.str, cfg.save_dir.str,
		cfg.port, cfg.https, cfg.auto_accept, cfg.pin.str, cfg.cert_file.str, cfg.key_file.str)
	return Server{
		handle: handle
		config: cfg
	}
}

pub fn (s Server) is_valid() bool {
	return s.handle != unsafe { nil }
}

pub fn (mut s Server) prepare() ! {
	if s.handle == unsafe { nil } {
		return error('server handle is null')
	}
	rc := C.locsend_server_prepare(s.handle)
	if rc != 0 {
		return capi_error('server prepare failed')
	}
}

pub fn (mut s Server) listen() ! {
	if s.handle == unsafe { nil } {
		return error('server handle is null')
	}
	rc := C.locsend_server_listen(s.handle)
	if rc != 0 {
		return capi_error('server listen failed')
	}
}

pub fn (s Server) accept_once() ! {
	if s.handle == unsafe { nil } {
		return error('server handle is null')
	}
	rc := C.locsend_server_accept_once(s.handle)
	if rc != 0 {
		return capi_error('server accept_once failed')
	}
}

// Accept `n` connections sequentially; useful when running the server in a
// background thread while a client sends a file (prepare-upload + upload).
pub fn (s Server) accept_n(n int) {
	for _ in 0 .. n {
		s.accept_once() or { break }
	}
}

pub fn (s Server) fingerprint() string {
	if s.handle == unsafe { nil } {
		return ''
	}
	return take_cstr(C.locsend_server_fingerprint(s.handle))
}

pub fn (s Server) port() int {
	if s.handle == unsafe { nil } {
		return 0
	}
	return C.locsend_server_port(s.handle)
}

pub fn (s Server) alias_name() string {
	if s.handle == unsafe { nil } {
		return ''
	}
	return take_cstr(C.locsend_server_alias(s.handle))
}

pub fn (s Server) protocol() string {
	if s.handle == unsafe { nil } {
		return ''
	}
	return take_cstr(C.locsend_server_protocol(s.handle))
}

pub fn (s Server) save_dir() string {
	if s.handle == unsafe { nil } {
		return ''
	}
	return take_cstr(C.locsend_server_save_dir(s.handle))
}

pub fn (s Server) info_json() string {
	if s.handle == unsafe { nil } {
		return ''
	}
	return take_cstr(C.locsend_server_info_json(s.handle))
}

pub fn (mut s Server) close() {
	if s.handle == unsafe { nil } {
		return
	}
	C.locsend_server_close(s.handle)
}

pub fn (mut s Server) free() {
	if s.handle == unsafe { nil } {
		return
	}
	C.locsend_server_free(s.handle)
	s.handle = unsafe { nil }
}

// ---- discovery ----

pub struct Discovery {
mut:
	handle voidptr
}

pub fn new_discovery(server &Server) Discovery {
	return Discovery{
		handle: C.locsend_discovery_new(server.handle)
	}
}

pub fn (d Discovery) is_valid() bool {
	return d.handle != unsafe { nil }
}

pub fn (mut d Discovery) start() ! {
	if d.handle == unsafe { nil } {
		return error('discovery handle is null')
	}
	rc := C.locsend_discovery_start(d.handle)
	if rc != 0 {
		return capi_error('discovery start failed')
	}
}

pub fn (mut d Discovery) announce(announce bool) ! {
	if d.handle == unsafe { nil } {
		return error('discovery handle is null')
	}
	rc := C.locsend_discovery_announce(d.handle, announce)
	if rc != 0 {
		return capi_error('discovery announce failed')
	}
}

pub fn (mut d Discovery) poll_once(timeout_ms i64) {
	if d.handle == unsafe { nil } {
		return
	}
	C.locsend_discovery_poll_once(d.handle, timeout_ms)
}

pub fn (mut d Discovery) respond(ip string, port u16) ! {
	if d.handle == unsafe { nil } {
		return error('discovery handle is null')
	}
	rc := C.locsend_discovery_respond(d.handle, ip.str, port)
	if rc != 0 {
		return capi_error('discovery respond failed')
	}
}

pub fn (d Discovery) peer_count() int {
	if d.handle == unsafe { nil } {
		return 0
	}
	return C.locsend_discovery_peer_count(d.handle)
}

pub fn (d Discovery) peers_json() string {
	if d.handle == unsafe { nil } {
		return '[]'
	}
	return take_cstr(C.locsend_discovery_peers_json(d.handle))
}

pub fn (mut d Discovery) close() {
	if d.handle == unsafe { nil } {
		return
	}
	C.locsend_discovery_close(d.handle)
}

pub fn (mut d Discovery) free() {
	if d.handle == unsafe { nil } {
		return
	}
	C.locsend_discovery_free(d.handle)
	d.handle = unsafe { nil }
}

// =====================================================================
// Extended class-style wrappers (all remaining C ABI exports)
// =====================================================================

pub fn lib_version() string {
	return take_cstr(C.locsend_lib_version())
}

pub fn default_config_json() string {
	return take_cstr(C.locsend_default_config_json())
}

pub fn device_type_name(code int) string {
	return take_cstr(C.locsend_device_type_name(code))
}

pub fn device_type_parse(name string) int {
	return C.locsend_device_type_parse(name.str)
}

pub fn protocol_name(https bool) string {
	return take_cstr(C.locsend_protocol_name(https))
}

fn bytes_from_cptr(p &char, n usize) []u8 {
	if p == unsafe { nil } || n == 0 {
		return []u8{}
	}
	s := unsafe { tos(&u8(p), int(n)) }
	return s.bytes()
}

pub fn bytes_to_hex(data []u8) string {
	if data.len == 0 {
		return take_cstr(C.locsend_bytes_to_hex(&char(unsafe { nil }), 0))
	}
	return take_cstr(C.locsend_bytes_to_hex(&char(&data[0]), usize(data.len)))
}

pub fn read_file_bytes(path string) ![]u8 {
	mut out_len := usize(0)
	p := C.locsend_read_file_bytes(path.str, &out_len)
	if p == unsafe { nil } || out_len == 0 {
		return capi_error('read_file_bytes failed')
	}
	return bytes_from_cptr(p, out_len)
}

pub fn write_file_bytes(path string, data []u8) ! {
	p := &char(unsafe { nil })
	if data.len > 0 {
		p = &char(&data[0])
	}
	rc := C.locsend_write_file_bytes(path.str, p, usize(data.len))
	if rc != 0 {
		return capi_error('write_file_bytes failed')
	}
}

pub fn generate_self_signed_cert(cert_path string, key_path string, cn string) !string {
	out := take_cstr(C.locsend_generate_self_signed_cert(cert_path.str, key_path.str, cn.str))
	if out.len == 0 {
		return capi_error('generate_self_signed_cert failed')
	}
	return out
}

// ---- JsonObject: JSON object handle wrapper ----

pub struct JsonObject {
mut:
	handle voidptr
}

pub fn new_json_object(body string) !JsonObject {
	h := C.locsend_json_parse(body.str)
	if h == unsafe { nil } {
		return capi_error('json parse failed')
	}
	return JsonObject{ handle: h }
}

pub fn (j JsonObject) is_valid() bool {
	return j.handle != unsafe { nil }
}

pub fn (j JsonObject) string_field(key string) string {
	if j.handle == unsafe { nil } {
		return ''
	}
	return take_cstr(C.locsend_obj_get_string(j.handle, key.str))
}

pub fn (j JsonObject) long_field(key string, def i64) i64 {
	if j.handle == unsafe { nil } {
		return def
	}
	return C.locsend_obj_get_long(j.handle, key.str, def)
}

pub fn (j JsonObject) bool_field(key string, def bool) bool {
	if j.handle == unsafe { nil } {
		return def
	}
	return C.locsend_obj_get_bool(j.handle, key.str, def)
}

pub fn (j JsonObject) object_field(key string) JsonObject {
	if j.handle == unsafe { nil } {
		return JsonObject{}
	}
	return JsonObject{ handle: C.locsend_obj_get_object(j.handle, key.str) }
}

pub fn (j JsonObject) to_json() string {
	if j.handle == unsafe { nil } {
		return 'null'
	}
	return take_cstr(C.locsend_json_stringify(j.handle))
}

pub fn (mut j JsonObject) free() {
	if j.handle != unsafe { nil } {
		C.locsend_json_free(j.handle)
		j.handle = unsafe { nil }
	}
}

pub fn make_device_info_json(alias_name string, device_model string, device_type string,
	fingerprint string, port int, protocol string, download bool) string {
	return take_cstr(C.locsend_make_device_info_json(alias_name.str, device_model.str,
		device_type.str, fingerprint.str, port, protocol.str, download))
}

pub fn device_info_from_json(body string) !DeviceInfo {
	j := new_json_object(body) or { return err }
	defer {
		j.free()
	}
	return DeviceInfo{
		alias_name:   j.string_field('alias')
		device_model: j.string_field('deviceModel')
		device_type:  j.string_field('deviceType')
		fingerprint:  j.string_field('fingerprint')
		port:         int(j.long_field('port', default_port()))
		protocol:     j.string_field('protocol')
		download:     j.bool_field('download', false)
	}
}

// ---- JSON builders and parsers ----

pub fn json_escape(s string) string {
	return take_cstr(C.locsend_json_escape(s.str))
}

pub fn make_error_body(message string) string {
	return take_cstr(C.locsend_make_error_body(message.str))
}

pub fn (info DeviceInfo) to_multicast_json(announce bool) string {
	return take_cstr(C.locsend_make_multicast_body(info.alias_name.str, info.device_model.str,
		info.device_type.str, info.fingerprint.str, info.port, info.protocol.str, announce))
}

pub fn parse_multicast_message(body string) string {
	return take_cstr(C.locsend_parse_multicast_message(body.str))
}

pub fn make_prepare_upload_body(alias_name string, fingerprint string, file_id string, file_name string,
	file_size u64, file_type string, sha256 string) string {
	return take_cstr(C.locsend_make_prepare_upload_body(alias_name.str, fingerprint.str,
		file_id.str, file_name.str, file_size, file_type.str, sha256.str))
}

pub fn make_prepare_upload_response(session_id string, tokens_json string) !string {
	out := take_cstr(C.locsend_make_prepare_upload_response(session_id.str, tokens_json.str))
	if out.len == 0 {
		return capi_error('make_prepare_upload_response failed')
	}
	return out
}

pub fn device_info_from_object_json(body string) !string {
	out := take_cstr(C.locsend_make_device_info_json_from_object(body.str))
	if out.len == 0 {
		return capi_error('invalid device info json')
	}
	return out
}

// ---- generic HTTP request ----

pub struct HttpReply {
pub:
	status int
	body   []u8
}

pub fn http_request(method string, url string, content_type string, body []u8, pin string,
	has_pin bool, timeout_ms i64) !HttpReply {
	mut out_body := &char(unsafe { nil })
	mut out_len := usize(0)
	body_ptr := &char(unsafe { nil })
	if body.len > 0 {
		body_ptr = &char(&body[0])
	}
	status := C.locsend_http_request(method.str, url.str, content_type.str, body_ptr, usize(body.len),
		pin.str, has_pin, timeout_ms, &out_body, &out_len)
	if status < 0 {
		return capi_error('http_request failed')
	}
	result := bytes_from_cptr(out_body, out_len)
	if out_body != unsafe { nil } {
		C.locsend_string_free(voidptr(out_body))
	}
	return HttpReply{
		status: status
		body:   result
	}
}

pub fn (c Client) request(method string, url string, content_type string, body []u8, pin string,
	has_pin bool, timeout_ms i64) !HttpReply {
	full_url := if url.starts_with('http') { url } else { c.base_url + url }
	return http_request(method, full_url, content_type, body, pin, has_pin, timeout_ms)
}

// ---- HTTP parse/build helpers ----

pub fn parse_http_request_json(data []u8) string {
	if data.len == 0 {
		return '{"valid":false}'
	}
	return take_cstr(C.locsend_parse_http_request_json(&char(&data[0]), usize(data.len)))
}

pub fn parse_query_json(target string) string {
	return take_cstr(C.locsend_parse_query_json(target.str))
}

pub fn status_reason(status u16) string {
	return take_cstr(C.locsend_status_reason(status))
}

pub fn build_http_response(status u16, content_type string, body []u8) []u8 {
	mut out_len := usize(0)
	body_ptr := &char(unsafe { nil })
	if body.len > 0 {
		body_ptr = &char(&body[0])
	}
	p := C.locsend_build_http_response(status, content_type.str, body_ptr, usize(body.len), &out_len)
	if p == unsafe { nil } || out_len == 0 {
		return []u8{}
	}
	out := bytes_from_cptr(p, out_len)
	C.locsend_string_free(voidptr(p))
	return out
}

pub fn parse_content_length(headers string) i64 {
	return C.locsend_parse_content_length(headers.str)
}

pub fn find_header_end(data []u8) i64 {
	if data.len == 0 {
		return -1
	}
	return C.locsend_find_header_end(&char(&data[0]), usize(data.len))
}

// ---- low-level net helpers ----

pub fn ipv4_u32_be(ip string) u32 {
	return C.locsend_ipv4_u32_be(ip.str)
}

pub fn htonl_u32(x u32) u32 {
	return C.locsend_htonl_u32(x)
}

pub fn htons_u16(x u16) u16 {
	return C.locsend_htons_u16(x)
}

pub struct SslContext {
mut:
	handle voidptr
}

pub fn new_ssl_context(cert_path string, key_path string) !SslContext {
	h := C.locsend_ssl_ctx_new(cert_path.str, key_path.str)
	if h == unsafe { nil } {
		return capi_error('ssl_ctx_new failed')
	}
	return SslContext{ handle: h }
}

pub fn (s SslContext) is_valid() bool {
	return s.handle != unsafe { nil }
}

pub fn (mut s SslContext) free() {
	if s.handle != unsafe { nil } {
		C.locsend_ssl_ctx_free(s.handle)
		s.handle = unsafe { nil }
	}
}

pub struct UdpSocket {
mut:
	handle voidptr
}

pub fn new_udp_socket(host string, port u16) !UdpSocket {
	h := C.locsend_udp_bind(host.str, port)
	if h == unsafe { nil } {
		return capi_error('udp_bind failed')
	}
	return UdpSocket{ handle: h }
}

pub fn (u UdpSocket) is_valid() bool {
	return u.handle != unsafe { nil }
}

pub fn (u UdpSocket) join_multicast(group_ip string, iface_ip string) ! {
	rc := C.locsend_udp_join_multicast(u.handle, group_ip.str, iface_ip.str)
	if rc != 0 {
		return capi_error('udp_join_multicast failed')
	}
}

pub fn (u UdpSocket) set_multicast_ttl(ttl int) ! {
	rc := C.locsend_udp_set_multicast_ttl(u.handle, ttl)
	if rc != 0 {
		return capi_error('udp_set_multicast_ttl failed')
	}
}

pub fn (u UdpSocket) set_multicast_loop(enabled bool) ! {
	rc := C.locsend_udp_set_multicast_loop(u.handle, enabled)
	if rc != 0 {
		return capi_error('udp_set_multicast_loop failed')
	}
}

pub fn (u UdpSocket) send_to(ip string, port u16, data []u8) ! {
	p := &char(unsafe { nil })
	if data.len > 0 {
		p = &char(&data[0])
	}
	rc := C.locsend_udp_send_to(u.handle, ip.str, port, p, usize(data.len))
	if rc != 0 {
		return capi_error('udp_send_to failed')
	}
}

pub fn (u UdpSocket) recv_from(cap int) !(string, u16, []u8) {
	mut buf := []u8{len: cap}
	mut ip_buf := []u8{len: 64}
	mut port := u16(0)
	n := unsafe { C.locsend_udp_recv_from(u.handle, &char(&buf[0]), usize(cap), &char(&ip_buf[0]),
		usize(ip_buf.len), &port) }
	if n < 0 {
		return capi_error('udp_recv_from failed')
	}
	ip_end := 0
	for ip_end < ip_buf.len && ip_buf[ip_end] != 0 {
		ip_end++
	}
	return ip_buf[..ip_end].bytestr(), port, buf[..int(n)]
}

pub fn (mut u UdpSocket) free() {
	if u.handle != unsafe { nil } {
		C.locsend_udp_free(u.handle)
		u.handle = unsafe { nil }
	}
}

// ---- accept callback bridge & discovery run loop ----

pub type AcceptCallback = fn (session_id string, peer_alias string, files_json string) bool

__global g_accept_cb voidptr
__global g_accept_owner voidptr

fn capi_accept_trampoline(user_data voidptr, session_id &char, peer_alias &char, files_json &char) bool {
	if user_data == unsafe { nil } || user_data != g_accept_owner || g_accept_cb == unsafe { nil } {
		return false
	}
	cb := AcceptCallback(g_accept_cb)
	return cb(cstr_or_empty(session_id), cstr_or_empty(peer_alias), cstr_or_empty(files_json))
}

pub fn (s Server) set_accept_callback(cb AcceptCallback) ! {
	if s.handle == unsafe { nil } {
		return error('server handle is null')
	}
	g_accept_owner = s.handle
	g_accept_cb = voidptr(cb)
	fnptr := unsafe { &capi_accept_trampoline }
	rc := C.locsend_server_set_accept_callback(s.handle, voidptr(fnptr), s.handle)
	if rc != 0 {
		g_accept_owner = unsafe { nil }
		g_accept_cb = unsafe { nil }
		return capi_error('set_accept_callback failed')
	}
}

pub fn (s Server) clear_accept_callback() {
	if s.handle == unsafe { nil } {
		return
	}
	g_accept_owner = unsafe { nil }
	g_accept_cb = unsafe { nil }
	C.locsend_server_set_accept_callback(s.handle, unsafe { nil }, unsafe { nil })
}

pub fn (d Discovery) run_loop() {
	if d.handle != unsafe { nil } {
		C.locsend_discovery_run_loop(d.handle)
	}
}
