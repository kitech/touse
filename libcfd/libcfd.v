module libcfd

// V high-level wrapper for libcfd-rsc (C ABI over Rust libcfd).
// C header reference: /opt/vcpkg/installed/x64-linux-dynamic/include/libcfd-rsc.h
// RS source: ~/aprog/cxvendor/vcpkgs/libcfd-rsc/crate/src/lib.rs
#flag -I/opt/vcpkg/installed/x64-linux-dynamic/include
#flag -L/opt/vcpkg/installed/x64-linux-dynamic/lib -lcfd-rsc
#flag -ldl -lpthread -lm
#include "libcfd-rsc.h"

// Out-param shims for cfd_result return-by-value.
// V module codegen misreads C-typedef struct values/fields in module code, so
// we fill a local out-param via macro and read fields via C accessor macros.
#flag -Dlibcfd_res_code(r)=((r)->code)
#flag -Dlibcfd_res_errmsg(r)=((r)->errmsg)
#flag -Dlibcfd_res_data(r)=((r)->data)
#flag -Dlibcfd_res_len(r)=((r)->len)
#flag -Dlibcfd_shim_quick_tunnel_create(o,a,b)=(*(o)=cfd_quick_tunnel_create(a,b))
#flag -Dlibcfd_shim_named_tunnel_from_file(o,a,b)=(*(o)=cfd_named_tunnel_from_file(a,b))
#flag -Dlibcfd_shim_named_tunnel_from_token(o,a,b)=(*(o)=cfd_named_tunnel_from_token(a,b))
#flag -Dlibcfd_shim_tunnel_from_json(o,a,b)=(*(o)=cfd_tunnel_from_json(a,b))
#flag -Dlibcfd_shim_tunnel_to_json(o,a)=(*(o)=cfd_tunnel_to_json(a))
#flag -Dlibcfd_shim_tunnel_url(o,a)=(*(o)=cfd_tunnel_url(a))
#flag -Dlibcfd_shim_tunnel_kind(o,a,b)=(*(o)=cfd_tunnel_kind(a,b))
#flag -Dlibcfd_shim_tunnel_name(o,a)=(*(o)=cfd_tunnel_name(a))
#flag -Dlibcfd_shim_tunnel_hostname(o,a)=(*(o)=cfd_tunnel_hostname(a))
#flag -Dlibcfd_shim_tunnel_endpoint(o,a)=(*(o)=cfd_tunnel_endpoint(a))
#flag -Dlibcfd_shim_tunnel_secret(o,a)=(*(o)=cfd_tunnel_secret(a))
#flag -Dlibcfd_shim_tunnel_identifier(o,a)=(*(o)=cfd_tunnel_identifier(a))
#flag -Dlibcfd_shim_tunnel_account_tag(o,a)=(*(o)=cfd_tunnel_account_tag(a))
#flag -Dlibcfd_shim_origin_new(o,a,b,c)=(*(o)=cfd_origin_new(a,b,c))
#flag -Dlibcfd_shim_origin_new_http_stream(o,a,b,c)=(*(o)=cfd_origin_new_http_stream(a,b,c))
#flag -Dlibcfd_shim_origin_set_websocket(o,a,b,c)=(*(o)=cfd_origin_set_websocket(a,b,c))
#flag -Dlibcfd_shim_origin_set_websocket_stream(o,a,b,c)=(*(o)=cfd_origin_set_websocket_stream(a,b,c))
#flag -Dlibcfd_shim_origin_set_tcp(o,a,b,c)=(*(o)=cfd_origin_set_tcp(a,b,c))
#flag -Dlibcfd_shim_origin_set_tcp_stream(o,a,b,c)=(*(o)=cfd_origin_set_tcp_stream(a,b,c))
#flag -Dlibcfd_shim_connector_new(o,a,b)=(*(o)=cfd_connector_new(a,b))
#flag -Dlibcfd_shim_stop_new(o,a)=(*(o)=cfd_stop_new(a))
#flag -Dlibcfd_shim_run(o,a,b,c,d)=(*(o)=cfd_run(a,b,c,d))
#flag -Dlibcfd_shim_stream_from_tcp_fd(o,a,b)=(*(o)=cfd_stream_from_tcp_fd(a,b))
#flag -Dlibcfd_shim_websocket_accept(o,a)=(*(o)=cfd_websocket_accept(a))

pub enum Code {
	ok     = 0
	err    = -1
	einval = -2
	epanic = -3
}

pub enum Transport {
	auto = 0
	quic = 1
	h2   = 2
}

pub enum TunnelKind {
	quick = 1
	named = 2
}

pub enum SocketKind {
	tcp = 0
	udp = 1
}

pub enum SocketPurpose {
	edge             = 0
	edge_discovery   = 1
	quick_tunnel_api = 2
	unknown          = -1
}

// Mirrors `struct cfd_result` from libcfd-rsc.h (layout-compatible). Must stay in sync.
// NOTE: V module codegen can misread fields when a C-typedef struct is returned by value
// from a C function. We therefore obtain results via out-param shim macros (see #flag -D
// libcfd_shim_* above) and read fields from the local out-param struct.
@[typedef]
pub struct C.cfd_result {
pub mut:
	code   i64
	errmsg &char
	data   voidptr
	len    usize
}
struct CHeaderRaw {
	name  &char
	value &char
}

struct CHttpRequestRaw {
	method       &char
	uri          &char
	headers      voidptr
	header_count usize
	body         &u8
	body_len     usize
}

struct CHttpRequestMetaRaw {
	method         &char
	uri            &char
	headers        voidptr
	header_count   usize
	content_length u64
}

struct CSocketInfoRaw {
	kind    int
	purpose int
	peer    &char
	fd      int
}

struct QuickTunnelOptionsRaw {
	service_url               &char
	http_timeout_ms           u64
	configure_socket          voidptr
	configure_socket_userdata voidptr
}

struct EdgeOptionsRaw {
	transport                        int
	region                           &char
	edge_ip_version                  &char
	ca_cert_pem                      &u8
	ca_cert_pem_len                  usize
	configuration_json               &u8
	configuration_json_len           usize
	connect_timeout_ms               u64
	backoff_ms                       u64
	grace_period_ms                  u64
	maximum_quic_failures            int
	on_connected                     voidptr
	on_connected_userdata            voidptr
	on_remote_configuration          voidptr
	on_remote_configuration_userdata voidptr
	configure_socket                 voidptr
	configure_socket_userdata        voidptr
}








fn C.cfd_last_error() &char
fn C.cfd_version() &char
fn C.cfd_free_result(result &C.cfd_result)
fn C.libcfd_res_code(r &C.cfd_result) i64
fn C.libcfd_res_errmsg(r &C.cfd_result) &char
fn C.libcfd_res_data(r &C.cfd_result) voidptr
fn C.libcfd_res_len(r &C.cfd_result) usize

fn C.libcfd_shim_quick_tunnel_create(out &C.cfd_result, options voidptr, out_handle &voidptr)
fn C.libcfd_shim_named_tunnel_from_file(out &C.cfd_result, path &char, out_handle &voidptr)
fn C.libcfd_shim_named_tunnel_from_token(out &C.cfd_result, token &char, out_handle &voidptr)
fn C.libcfd_shim_tunnel_from_json(out &C.cfd_result, json &char, out_handle &voidptr)
fn C.libcfd_shim_tunnel_to_json(out &C.cfd_result, tunnel voidptr)
fn C.libcfd_shim_tunnel_url(out &C.cfd_result, tunnel voidptr)
fn C.libcfd_shim_tunnel_kind(out &C.cfd_result, tunnel voidptr, out_kind &int)
fn C.libcfd_shim_tunnel_name(out &C.cfd_result, tunnel voidptr)
fn C.libcfd_shim_tunnel_hostname(out &C.cfd_result, tunnel voidptr)
fn C.libcfd_shim_tunnel_endpoint(out &C.cfd_result, tunnel voidptr)
fn C.libcfd_shim_tunnel_secret(out &C.cfd_result, tunnel voidptr)
fn C.libcfd_shim_tunnel_identifier(out &C.cfd_result, tunnel voidptr)
fn C.libcfd_shim_tunnel_account_tag(out &C.cfd_result, tunnel voidptr)
fn C.cfd_tunnel_free(tunnel voidptr)

fn C.libcfd_shim_origin_new(out &C.cfd_result, http voidptr, userdata voidptr, out_handle &voidptr)
fn C.libcfd_shim_origin_new_http_stream(out &C.cfd_result, http voidptr, userdata voidptr, out_handle &voidptr)
fn C.libcfd_shim_origin_set_websocket(out &C.cfd_result, origin voidptr, ws voidptr, userdata voidptr)
fn C.libcfd_shim_origin_set_websocket_stream(out &C.cfd_result, origin voidptr, ws voidptr, userdata voidptr)
fn C.libcfd_shim_origin_set_tcp(out &C.cfd_result, origin voidptr, tcp voidptr, userdata voidptr)
fn C.libcfd_shim_origin_set_tcp_stream(out &C.cfd_result, origin voidptr, tcp voidptr, userdata voidptr)
fn C.cfd_origin_free(origin voidptr)

fn C.libcfd_shim_connector_new(out &C.cfd_result, options voidptr, out_handle &voidptr)
fn C.cfd_connector_free(connector voidptr)

fn C.libcfd_shim_stop_new(out &C.cfd_result, out_handle &voidptr)
fn C.cfd_stop_fire(stop voidptr)
fn C.cfd_stop_free(stop voidptr)

fn C.libcfd_shim_run(out &C.cfd_result, connector voidptr, tunnel voidptr, origin voidptr, stop voidptr)

fn C.cfd_http_respond(responder voidptr, status int, headers voidptr, header_count usize, body &u8, body_len usize)
fn C.cfd_http_respond_stream(responder voidptr, status int, headers voidptr, header_count usize, read voidptr, close voidptr, userdata voidptr, content_length u64)
fn C.cfd_http_fail(responder voidptr, message &char)

fn C.cfd_body_reader_read(reader voidptr, buf &u8, cap usize, out_n &usize) i64
fn C.cfd_body_reader_free(reader voidptr)

fn C.cfd_ws_upgrade(responder voidptr, headers voidptr, header_count usize, stream voidptr)
fn C.cfd_ws_fail(responder voidptr, message &char)

fn C.cfd_tcp_stream(responder voidptr, stream voidptr)
fn C.cfd_tcp_fail(responder voidptr, message &char)

fn C.libcfd_shim_stream_from_tcp_fd(out &C.cfd_result, fd int, out_handle &voidptr)
fn C.cfd_stream_free(stream voidptr)

fn C.libcfd_shim_websocket_accept(out &C.cfd_result, challenge_key &char)

// --- V-side models ---

pub struct Header {
pub:
	name  string
	value string
}

pub struct HttpRequest {
pub:
	method  string
	uri     string
	headers []Header
	body    []u8
}

pub struct HttpRequestMeta {
pub:
	method         string
	uri            string
	headers        []Header
	content_length u64
}

pub struct HttpResponse {
pub:
	status  int
	headers []Header
	body    []u8
}

pub struct SocketInfo {
pub:
	kind    SocketKind
	purpose SocketPurpose
	peer    string
	fd      int
}

pub struct RemoteConfig {
pub:
	version   int
	hostnames []string
	services  []string
}

pub struct QuickTunnelOptions {
pub mut:
	service_url               string
	http_timeout_ms           u64
	configure_socket          fn (info &SocketInfo, userdata voidptr) int = unsafe { nil }
	configure_socket_userdata voidptr
}

pub struct EdgeOptions {
pub mut:
	transport                 Transport = .auto
	region                    string
	edge_ip_version           string
	ca_cert_pem               []u8
	configuration_json        []u8
	connect_timeout_ms        u64
	backoff_ms                u64
	grace_period_ms           u64
	maximum_quic_failures     int
	on_connected              fn (voidptr)            = unsafe { nil }
	on_connected_userdata     voidptr
	on_remote_config          fn (cfg &RemoteConfig, userdata voidptr) = unsafe { nil }
	on_remote_config_userdata voidptr
	configure_socket          fn (info &SocketInfo, userdata voidptr) int = unsafe { nil }
	configure_socket_userdata voidptr
}

pub interface ResponseReader {
mut:
	read(mut buf []u8) !int
	close()
}

pub type HttpHandler = fn (req &HttpRequest, mut resp HttpResponder, userdata voidptr)
pub type HttpStreamHandler = fn (req &HttpRequestMeta, mut body BodyReader, mut resp HttpResponder, userdata voidptr)
pub type WsHandler = fn (req &HttpRequest, mut resp WsResponder, userdata voidptr)
pub type WsStreamHandler = fn (req &HttpRequestMeta, mut body BodyReader, mut resp WsResponder, userdata voidptr)
pub type TcpHandler = fn (req &HttpRequest, mut resp TcpResponder, userdata voidptr)
pub type TcpStreamHandler = fn (req &HttpRequestMeta, mut body BodyReader, mut resp TcpResponder, userdata voidptr)

pub fn version() string {
	return unsafe { cstr_to_vstring(C.cfd_version()) }
}

pub fn last_error() string {
	p := C.cfd_last_error()
	if p == unsafe { nil } {
		return ''
	}
	return unsafe { cstr_to_vstring(p) }
}

fn cstr_to_vstring(p &char) string {
	if p == unsafe { nil } {
		return ''
	}
	return unsafe { cstring_to_vstring(p) }
}

fn result_error(r &C.cfd_result) IError {
	mut msg := ''
	emsg := C.libcfd_res_errmsg(r)
	if emsg != unsafe { nil } {
		msg = unsafe { cstring_to_vstring(emsg) }
	}
	if msg == '' {
		msg = last_error()
	}
	if msg == '' {
		code := C.libcfd_res_code(r)
		msg = 'cfd error code=${code}'
	}
	C.cfd_free_result(r)
	return error(msg)
}

fn unwrap_void(r &C.cfd_result) ! {
	code := C.libcfd_res_code(r)
	if code == i64(Code.ok) {
		C.cfd_free_result(r)
		return
	}
	return result_error(r)
}

fn unwrap_string(r &C.cfd_result) !string {
	code := C.libcfd_res_code(r)
	if code != i64(Code.ok) {
		return result_error(r)
	}
	data := C.libcfd_res_data(r)
	len := C.libcfd_res_len(r)
	if data == unsafe { nil } || len == 0 {
		C.cfd_free_result(r)
		return ''
	}
	mut n := int(len)
	// data for string results is NUL-terminated and len includes trailing NUL.
	mut buf := []u8{len: n}
	unsafe { vmemcpy(buf.data, data, n) }
	if n > 0 && buf[n - 1] == 0 {
		n--
		buf = buf[..n]
	}
	s := buf.bytestr()
	C.cfd_free_result(r)
	return s
}

fn unwrap_bytes(r &C.cfd_result) ![]u8 {
	code := C.libcfd_res_code(r)
	if code != i64(Code.ok) {
		return result_error(r)
	}
	data := C.libcfd_res_data(r)
	len := C.libcfd_res_len(r)
	if data == unsafe { nil } || len == 0 {
		C.cfd_free_result(r)
		return []u8{}
	}
	mut out := []u8{len: int(len)}
	unsafe { vmemcpy(out.data, data, int(len)) }
	C.cfd_free_result(r)
	return out
}

fn unwrap_ptr(r &C.cfd_result, ptr voidptr) !voidptr {
	code := C.libcfd_res_code(r)
	if code != i64(Code.ok) {
		return result_error(r)
	}
	C.cfd_free_result(r)
	if ptr == unsafe { nil } {
		return error('cfd returned null pointer')
	}
	return ptr
}

// --- Tunnel ---

pub struct Tunnel {
mut:
	ptr voidptr = unsafe { nil }
}

pub fn Tunnel.quick(opts QuickTunnelOptions) !Tunnel {
	mut c_opts := QuickTunnelOptionsRaw{
		service_url:               unsafe { nil }
		http_timeout_ms:           opts.http_timeout_ms
		configure_socket:          unsafe { nil }
		configure_socket_userdata: opts.configure_socket_userdata
	}
	if opts.service_url != '' {
		c_opts.service_url = &char(opts.service_url.str)
	}
	mut config_box := ConfigureSocketBox{}
	if opts.configure_socket != unsafe { nil } {
		config_box = ConfigureSocketBox{
			handler:  opts.configure_socket
			userdata: opts.configure_socket_userdata
		}
		c_opts.configure_socket = voidptr(libcfd_configure_socket_trampoline)
		c_opts.configure_socket_userdata = voidptr(&config_box)
	}
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_quick_tunnel_create(&r, voidptr(&c_opts), &out)
	ptr := unwrap_ptr(&r, out)!
	return Tunnel{ptr: ptr}
}

pub fn Tunnel.named_from_file(path string) !Tunnel {
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_named_tunnel_from_file(&r, &char(path.str), &out)
	ptr := unwrap_ptr(&r, out)!
	return Tunnel{ptr: ptr}
}

pub fn Tunnel.named_from_token(token string) !Tunnel {
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_named_tunnel_from_token(&r, &char(token.str), &out)
	ptr := unwrap_ptr(&r, out)!
	return Tunnel{ptr: ptr}
}

pub fn Tunnel.from_json(json string) !Tunnel {
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_from_json(&r, &char(json.str), &out)
	ptr := unwrap_ptr(&r, out)!
	return Tunnel{ptr: ptr}
}

pub fn (t Tunnel) is_valid() bool {
	return t.ptr != unsafe { nil }
}

pub fn (t Tunnel) url() !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_url(&r, t.ptr)
	return unwrap_string(&r)
}

pub fn (t Tunnel) kind() !TunnelKind {
	mut out := int(0)
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_kind(&r, t.ptr, &out)
	unwrap_void(&r)!
	return unsafe { TunnelKind(out) }
}

pub fn (t Tunnel) name() !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_name(&r, t.ptr)
	return unwrap_string(&r)
}

pub fn (t Tunnel) hostname() !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_hostname(&r, t.ptr)
	return unwrap_string(&r)
}

pub fn (t Tunnel) endpoint() !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_endpoint(&r, t.ptr)
	return unwrap_string(&r)
}

pub fn (t Tunnel) secret() ![]u8 {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_secret(&r, t.ptr)
	return unwrap_bytes(&r)
}

pub fn (t Tunnel) identifier() !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_identifier(&r, t.ptr)
	return unwrap_string(&r)
}

pub fn (t Tunnel) account_tag() !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_account_tag(&r, t.ptr)
	return unwrap_string(&r)
}

pub fn (t Tunnel) to_json() !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_tunnel_to_json(&r, t.ptr)
	return unwrap_string(&r)
}

pub fn (mut t Tunnel) free() {
	if t.ptr != unsafe { nil } {
		C.cfd_tunnel_free(t.ptr)
		t.ptr = unsafe { nil }
	}
}

// --- StopToken ---

pub struct StopToken {
mut:
	ptr voidptr = unsafe { nil }
}

pub fn StopToken.new() !StopToken {
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_stop_new(&r, &out)
	ptr := unwrap_ptr(&r, out)!
	return StopToken{ptr: ptr}
}

pub fn (s StopToken) fire() {
	if s.ptr != unsafe { nil } {
		C.cfd_stop_fire(s.ptr)
	}
}

pub fn (mut s StopToken) free() {
	if s.ptr != unsafe { nil } {
		C.cfd_stop_free(s.ptr)
		s.ptr = unsafe { nil }
	}
}

// --- Connector ---

struct ConnectedBox {
	handler  fn (voidptr)
	userdata voidptr
}

struct RemoteConfigBox {
	handler  fn (cfg &RemoteConfig, userdata voidptr)
	userdata voidptr
}

struct ConfigureSocketBox {
	handler  fn (info &SocketInfo, userdata voidptr) int
	userdata voidptr
}

@[cdecl]
fn libcfd_on_connected_trampoline(userdata voidptr) {
	if userdata == unsafe { nil } {
		return
	}
	box := unsafe { &ConnectedBox(userdata) }
	if box.handler == unsafe { nil } {
		return
	}
	box.handler(box.userdata)
}

@[cdecl]
fn libcfd_on_remote_config_trampoline(userdata voidptr, version int, hostnames &&char, services &&char, count usize) {
	if userdata == unsafe { nil } {
		return
	}
	box := unsafe { &RemoteConfigBox(userdata) }
	if box.handler == unsafe { nil } {
		return
	}
	mut hosts := []string{cap: int(count)}
	mut svcs := []string{cap: int(count)}
	for i in 0 .. int(count) {
		hp := unsafe { hostnames[i] }
		sp := unsafe { services[i] }
		hosts << if hp == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(hp) } }
		svcs << if sp == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(sp) } }
	}
	cfg := RemoteConfig{
		version:   version
		hostnames: hosts
		services:  svcs
	}
	box.handler(&cfg, box.userdata)
}

@[cdecl]
fn libcfd_configure_socket_trampoline(userdata voidptr, socket voidptr) int {
	if userdata == unsafe { nil } || socket == unsafe { nil } {
		return -1
	}
	box := unsafe { &ConfigureSocketBox(userdata) }
	if box.handler == unsafe { nil } {
		return 0
	}
	si := unsafe { &CSocketInfoRaw(socket) }
	info := SocketInfo{
		kind:    unsafe { SocketKind(si.kind) }
		purpose: unsafe { SocketPurpose(si.purpose) }
		peer:    if si.peer == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(si.peer) } }
		fd:      si.fd
	}
	return box.handler(&info, box.userdata)
}

pub struct Connector {
mut:
	ptr           voidptr = unsafe { nil }
	connected_box voidptr = unsafe { nil }
	remote_box    voidptr = unsafe { nil }
	config_box    voidptr = unsafe { nil }
}

pub fn Connector.new(opts EdgeOptions) !Connector {
	mut c_opts := EdgeOptionsRaw{
		transport:                        int(opts.transport)
		region:                           unsafe { nil }
		edge_ip_version:                  unsafe { nil }
		ca_cert_pem:                      unsafe { nil }
		ca_cert_pem_len:                  usize(0)
		configuration_json:               unsafe { nil }
		configuration_json_len:           usize(0)
		connect_timeout_ms:               opts.connect_timeout_ms
		backoff_ms:                       opts.backoff_ms
		grace_period_ms:                  opts.grace_period_ms
		maximum_quic_failures:            opts.maximum_quic_failures
		on_connected:                     unsafe { nil }
		on_connected_userdata:            unsafe { nil }
		on_remote_configuration:          unsafe { nil }
		on_remote_configuration_userdata: unsafe { nil }
		configure_socket:                 unsafe { nil }
		configure_socket_userdata:        unsafe { nil }
	}
	if opts.region != '' {
		c_opts.region = &char(opts.region.str)
	}
	if opts.edge_ip_version != '' {
		c_opts.edge_ip_version = &char(opts.edge_ip_version.str)
	}
	if opts.ca_cert_pem.len > 0 {
		c_opts.ca_cert_pem = &u8(opts.ca_cert_pem.data)
		c_opts.ca_cert_pem_len = usize(opts.ca_cert_pem.len)
	}
	if opts.configuration_json.len > 0 {
		c_opts.configuration_json = &u8(opts.configuration_json.data)
		c_opts.configuration_json_len = usize(opts.configuration_json.len)
	}

	mut conn := Connector{}
	if opts.on_connected != unsafe { nil } {
		box := &ConnectedBox{handler: opts.on_connected, userdata: opts.on_connected_userdata}
		conn.connected_box = voidptr(box)
		c_opts.on_connected = voidptr(libcfd_on_connected_trampoline)
		c_opts.on_connected_userdata = voidptr(box)
	}
	if opts.on_remote_config != unsafe { nil } {
		box := &RemoteConfigBox{handler: opts.on_remote_config, userdata: opts.on_remote_config_userdata}
		conn.remote_box = voidptr(box)
		c_opts.on_remote_configuration = voidptr(libcfd_on_remote_config_trampoline)
		c_opts.on_remote_configuration_userdata = voidptr(box)
	}
	if opts.configure_socket != unsafe { nil } {
		box := &ConfigureSocketBox{handler: opts.configure_socket, userdata: opts.configure_socket_userdata}
		conn.config_box = voidptr(box)
		c_opts.configure_socket = voidptr(libcfd_configure_socket_trampoline)
		c_opts.configure_socket_userdata = voidptr(box)
	}

	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_connector_new(&r, voidptr(&c_opts), &out)
	ptr := unwrap_ptr(&r, out) or {
		if conn.connected_box != unsafe { nil } { unsafe { free(conn.connected_box) } }
		if conn.remote_box != unsafe { nil } { unsafe { free(conn.remote_box) } }
		if conn.config_box != unsafe { nil } { unsafe { free(conn.config_box) } }
		return err
	}
	conn.ptr = ptr
	return conn
}

pub fn (mut c Connector) free() {
	if c.ptr != unsafe { nil } {
		C.cfd_connector_free(c.ptr)
		c.ptr = unsafe { nil }
	}
	if c.connected_box != unsafe { nil } {
		unsafe { free(c.connected_box) }
		c.connected_box = unsafe { nil }
	}
	if c.remote_box != unsafe { nil } {
		unsafe { free(c.remote_box) }
		c.remote_box = unsafe { nil }
	}
	if c.config_box != unsafe { nil } {
		unsafe { free(c.config_box) }
		c.config_box = unsafe { nil }
	}
}

// --- Stream ---

pub struct Stream {
mut:
	ptr voidptr = unsafe { nil }
}

pub fn Stream.from_tcp_fd(fd int) !Stream {
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_stream_from_tcp_fd(&r, fd, &out)
	ptr := unwrap_ptr(&r, out)!
	return Stream{ptr: ptr}
}

pub fn (mut s Stream) free() {
	if s.ptr != unsafe { nil } {
		C.cfd_stream_free(s.ptr)
		s.ptr = unsafe { nil }
	}
}

fn (mut s Stream) take_ptr() voidptr {
	p := s.ptr
	s.ptr = unsafe { nil }
	return p
}

// --- BodyReader ---

pub struct BodyReader {
mut:
	ptr voidptr = unsafe { nil }
}

pub fn (mut r BodyReader) read(mut buf []u8) !int {
	if r.ptr == unsafe { nil } {
		return error('body reader is null')
	}
	if buf.len == 0 {
		return 0
	}
	mut n := usize(0)
	rc := C.cfd_body_reader_read(r.ptr, &u8(buf.data), usize(buf.len), &n)
	if rc != i64(Code.ok) {
		msg := last_error()
		if msg == '' {
			return error('body read failed')
		}
		return error(msg)
	}
	return int(n)
}

pub fn (mut r BodyReader) read_all() ![]u8 {
	mut out := []u8{}
	mut tmp := []u8{len: 16 * 1024}
	for {
		n := r.read(mut tmp)!
		if n == 0 {
			break
		}
		out << tmp[..n]
		if out.len > 64 * 1024 * 1024 {
			return error('body exceeds 64 MiB limit')
		}
	}
	return out
}

pub fn (mut r BodyReader) free() {
	if r.ptr != unsafe { nil } {
		C.cfd_body_reader_free(r.ptr)
		r.ptr = unsafe { nil }
	}
}

fn (mut r BodyReader) take_ptr() voidptr {
	p := r.ptr
	r.ptr = unsafe { nil }
	return p
}

// --- Header/request decoding ---

fn decode_headers(headers voidptr, count usize) []Header {
	mut out := []Header{cap: int(count)}
	if headers == unsafe { nil } || count == 0 {
		return out
	}
	hp := unsafe { &CHeaderRaw(headers) }
	for i in 0 .. int(count) {
		h := unsafe { hp[i] }
		name := if h.name == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(h.name) } }
		value := if h.value == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(h.value) } }
		out << Header{name: name, value: value}
	}
	return out
}

fn decode_http_request(req voidptr) HttpRequest {
	if req == unsafe { nil } {
		return HttpRequest{}
	}
	r := unsafe { &CHttpRequestRaw(req) }
	method := if r.method == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(r.method) } }
	uri := if r.uri == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(r.uri) } }
	headers := decode_headers(r.headers, r.header_count)
	mut body := []u8{}
	if r.body != unsafe { nil } && r.body_len > 0 {
		body = []u8{len: int(r.body_len)}
		unsafe { vmemcpy(body.data, r.body, int(r.body_len)) }
	}
	return HttpRequest{method: method, uri: uri, headers: headers, body: body}
}

fn decode_http_request_meta(req voidptr) HttpRequestMeta {
	if req == unsafe { nil } {
		return HttpRequestMeta{}
	}
	r := unsafe { &CHttpRequestMetaRaw(req) }
	method := if r.method == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(r.method) } }
	uri := if r.uri == unsafe { nil } { '' } else { unsafe { cstring_to_vstring(r.uri) } }
	headers := decode_headers(r.headers, r.header_count)
	return HttpRequestMeta{
		method:         method
		uri:            uri
		headers:        headers
		content_length: r.content_length
	}
}

fn build_c_headers(headers []Header) ([]CHeaderRaw, [][]u8) {
	mut c_headers := []CHeaderRaw{cap: headers.len}
	mut keep := [][]u8{cap: headers.len * 2}
	for h in headers {
		name_bytes := '${h.name}\0'.bytes()
		value_bytes := '${h.value}\0'.bytes()
		c_headers << CHeaderRaw{
			name:  unsafe { &char(name_bytes.data) }
			value: unsafe { &char(value_bytes.data) }
		}
		keep << name_bytes
		keep << value_bytes
	}
	return c_headers, keep
}

// --- Responders ---

pub struct HttpResponder {
mut:
	ptr  voidptr = unsafe { nil }
	done bool
}

pub fn (mut r HttpResponder) respond(resp HttpResponse) {
	r.respond_bytes(resp.status, resp.headers, resp.body)
}

pub fn (mut r HttpResponder) respond_bytes(status int, headers []Header, body []u8) {
	if r.done || r.ptr == unsafe { nil } {
		return
	}
	c_headers, keep := build_c_headers(headers)
	mut headers_ptr := unsafe { nil }
	if c_headers.len > 0 {
		headers_ptr = voidptr(c_headers.data)
	}
	mut body_ptr := unsafe { &u8(nil) }
	if body.len > 0 {
		body_ptr = unsafe { &u8(body.data) }
	}
	C.cfd_http_respond(r.ptr, status, headers_ptr, usize(c_headers.len), body_ptr, usize(body.len))
	r.ptr = unsafe { nil }
	r.done = true
}

pub fn (mut r HttpResponder) fail(message string) {
	if r.done || r.ptr == unsafe { nil } {
		return
	}
	mut msg := message
	if msg == '' {
		msg = 'origin failed'
	}
	cmsg := '${msg}\0'.bytes()
	C.cfd_http_fail(r.ptr, unsafe { &char(cmsg.data) })
	r.ptr = unsafe { nil }
	r.done = true
}

struct ResponseReaderBox {
mut:
	reader ResponseReader
}

@[cdecl]
fn libcfd_response_read_trampoline(userdata voidptr, buf &u8, cap usize) i64 {
	if userdata == unsafe { nil } || buf == unsafe { nil } || cap == 0 {
		return 0
	}
	mut box := unsafe { &ResponseReaderBox(userdata) }
	mut tmp := []u8{len: int(cap)}
	n := box.reader.read(mut tmp) or { return -1 }
	if n <= 0 {
		return 0
	}
	mut count := n
	if count > int(cap) {
		count = int(cap)
	}
	unsafe { vmemcpy(voidptr(buf), tmp.data, count) }
	return i64(count)
}

@[cdecl]
fn libcfd_response_close_trampoline(userdata voidptr) {
	if userdata == unsafe { nil } {
		return
	}
	mut box := unsafe { &ResponseReaderBox(userdata) }
	box.reader.close()
	unsafe { free(voidptr(box)) }
}

pub fn (mut r HttpResponder) respond_stream(status int, headers []Header, content_length u64, reader ResponseReader) {
	if r.done || r.ptr == unsafe { nil } {
		mut rd := reader
		rd.close()
		return
	}
	c_headers, keep := build_c_headers(headers)
	mut headers_ptr := unsafe { nil }
	if c_headers.len > 0 {
		headers_ptr = voidptr(c_headers.data)
	}
	box := &ResponseReaderBox{reader: reader}
	C.cfd_http_respond_stream(r.ptr, status, headers_ptr, usize(c_headers.len),
		voidptr(libcfd_response_read_trampoline), voidptr(libcfd_response_close_trampoline),
		voidptr(box), content_length)
	r.ptr = unsafe { nil }
	r.done = true
}

pub struct WsResponder {
mut:
	ptr  voidptr = unsafe { nil }
	done bool
}

pub fn (mut r WsResponder) upgrade(headers []Header, mut stream Stream) {
	if r.done || r.ptr == unsafe { nil } {
		stream.free()
		return
	}
	c_headers, keep := build_c_headers(headers)
	mut headers_ptr := unsafe { nil }
	if c_headers.len > 0 {
		headers_ptr = voidptr(c_headers.data)
	}
	sp := stream.take_ptr()
	C.cfd_ws_upgrade(r.ptr, headers_ptr, usize(c_headers.len), sp)
	r.ptr = unsafe { nil }
	r.done = true
}

pub fn (mut r WsResponder) fail(message string) {
	if r.done || r.ptr == unsafe { nil } {
		return
	}
	mut msg := message
	if msg == '' {
		msg = 'origin failed'
	}
	cmsg := '${msg}\0'.bytes()
	C.cfd_ws_fail(r.ptr, unsafe { &char(cmsg.data) })
	r.ptr = unsafe { nil }
	r.done = true
}

pub struct TcpResponder {
mut:
	ptr  voidptr = unsafe { nil }
	done bool
}

pub fn (mut r TcpResponder) stream(mut s Stream) {
	if r.done || r.ptr == unsafe { nil } {
		s.free()
		return
	}
	sp := s.take_ptr()
	C.cfd_tcp_stream(r.ptr, sp)
	r.ptr = unsafe { nil }
	r.done = true
}

pub fn (mut r TcpResponder) fail(message string) {
	if r.done || r.ptr == unsafe { nil } {
		return
	}
	mut msg := message
	if msg == '' {
		msg = 'origin failed'
	}
	cmsg := '${msg}\0'.bytes()
	C.cfd_tcp_fail(r.ptr, unsafe { &char(cmsg.data) })
	r.ptr = unsafe { nil }
	r.done = true
}

// --- Origin + handler trampolines ---

struct HttpHandlerBox {
	handler  HttpHandler
	userdata voidptr
}

struct HttpStreamHandlerBox {
	handler  HttpStreamHandler
	userdata voidptr
}

struct WsHandlerBox {
	handler  WsHandler
	userdata voidptr
}

struct WsStreamHandlerBox {
	handler  WsStreamHandler
	userdata voidptr
}

struct TcpHandlerBox {
	handler  TcpHandler
	userdata voidptr
}

struct TcpStreamHandlerBox {
	handler  TcpStreamHandler
	userdata voidptr
}

@[cdecl]
fn libcfd_http_trampoline(userdata voidptr, request voidptr, responder voidptr) {
	if userdata == unsafe { nil } || responder == unsafe { nil } {
		return
	}
	box := unsafe { &HttpHandlerBox(userdata) }
	if box.handler == unsafe { nil } {
		mut resp := HttpResponder{ptr: responder}
		resp.fail('missing http handler')
		return
	}
	req := decode_http_request(request)
	mut resp := HttpResponder{ptr: responder}
	box.handler(&req, mut resp, box.userdata)
	if !resp.done {
		resp.fail('http handler did not respond')
	}
}

@[cdecl]
fn libcfd_http_stream_trampoline(userdata voidptr, request voidptr, body_reader voidptr, responder voidptr) {
	if userdata == unsafe { nil } || responder == unsafe { nil } {
		if body_reader != unsafe { nil } {
			C.cfd_body_reader_free(body_reader)
		}
		return
	}
	box := unsafe { &HttpStreamHandlerBox(userdata) }
	if box.handler == unsafe { nil } {
		if body_reader != unsafe { nil } {
			C.cfd_body_reader_free(body_reader)
		}
		mut resp := HttpResponder{ptr: responder}
		resp.fail('missing http handler')
		return
	}
	req := decode_http_request_meta(request)
	mut body := BodyReader{ptr: body_reader}
	mut resp := HttpResponder{ptr: responder}
	box.handler(&req, mut body, mut resp, box.userdata)
	if !resp.done {
		resp.fail('http handler did not respond')
	}
	if body.ptr != unsafe { nil } {
		body.free()
	}
}

@[cdecl]
fn libcfd_ws_trampoline(userdata voidptr, request voidptr, responder voidptr) {
	if userdata == unsafe { nil } || responder == unsafe { nil } {
		return
	}
	box := unsafe { &WsHandlerBox(userdata) }
	if box.handler == unsafe { nil } {
		mut resp := WsResponder{ptr: responder}
		resp.fail('missing websocket handler')
		return
	}
	req := decode_http_request(request)
	mut resp := WsResponder{ptr: responder}
	box.handler(&req, mut resp, box.userdata)
	if !resp.done {
		resp.fail('websocket handler did not respond')
	}
}

@[cdecl]
fn libcfd_ws_stream_trampoline(userdata voidptr, request voidptr, body_reader voidptr, responder voidptr) {
	if userdata == unsafe { nil } || responder == unsafe { nil } {
		if body_reader != unsafe { nil } {
			C.cfd_body_reader_free(body_reader)
		}
		return
	}
	box := unsafe { &WsStreamHandlerBox(userdata) }
	if box.handler == unsafe { nil } {
		if body_reader != unsafe { nil } {
			C.cfd_body_reader_free(body_reader)
		}
		mut resp := WsResponder{ptr: responder}
		resp.fail('missing websocket handler')
		return
	}
	req := decode_http_request_meta(request)
	mut body := BodyReader{ptr: body_reader}
	mut resp := WsResponder{ptr: responder}
	box.handler(&req, mut body, mut resp, box.userdata)
	if !resp.done {
		resp.fail('websocket handler did not respond')
	}
	if body.ptr != unsafe { nil } {
		body.free()
	}
}

@[cdecl]
fn libcfd_tcp_trampoline(userdata voidptr, request voidptr, responder voidptr) {
	if userdata == unsafe { nil } || responder == unsafe { nil } {
		return
	}
	box := unsafe { &TcpHandlerBox(userdata) }
	if box.handler == unsafe { nil } {
		mut resp := TcpResponder{ptr: responder}
		resp.fail('missing tcp handler')
		return
	}
	req := decode_http_request(request)
	mut resp := TcpResponder{ptr: responder}
	box.handler(&req, mut resp, box.userdata)
	if !resp.done {
		resp.fail('tcp handler did not respond')
	}
}

@[cdecl]
fn libcfd_tcp_stream_trampoline(userdata voidptr, request voidptr, body_reader voidptr, responder voidptr) {
	if userdata == unsafe { nil } || responder == unsafe { nil } {
		if body_reader != unsafe { nil } {
			C.cfd_body_reader_free(body_reader)
		}
		return
	}
	box := unsafe { &TcpStreamHandlerBox(userdata) }
	if box.handler == unsafe { nil } {
		if body_reader != unsafe { nil } {
			C.cfd_body_reader_free(body_reader)
		}
		mut resp := TcpResponder{ptr: responder}
		resp.fail('missing tcp handler')
		return
	}
	req := decode_http_request_meta(request)
	mut body := BodyReader{ptr: body_reader}
	mut resp := TcpResponder{ptr: responder}
	box.handler(&req, mut body, mut resp, box.userdata)
	if !resp.done {
		resp.fail('tcp handler did not respond')
	}
	if body.ptr != unsafe { nil } {
		body.free()
	}
}

pub struct Origin {
mut:
	ptr   voidptr = unsafe { nil }
	boxes []voidptr
}

fn (mut o Origin) keep_box(p voidptr) {
	o.boxes << p
}

pub fn Origin.new_http(handler HttpHandler, userdata voidptr) !Origin {
	if handler == unsafe { nil } {
		return error('http handler is required')
	}
	box := &HttpHandlerBox{handler: handler, userdata: userdata}
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_origin_new(&r, voidptr(libcfd_http_trampoline), voidptr(box), &out)
	ptr := unwrap_ptr(&r, out) or {
		unsafe { free(voidptr(box)) }
		return err
	}
	mut o := Origin{ptr: ptr}
	o.keep_box(voidptr(box))
	return o
}

pub fn Origin.new_http_stream(handler HttpStreamHandler, userdata voidptr) !Origin {
	if handler == unsafe { nil } {
		return error('http handler is required')
	}
	box := &HttpStreamHandlerBox{handler: handler, userdata: userdata}
	mut out := unsafe { nil }
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_origin_new_http_stream(&r, voidptr(libcfd_http_stream_trampoline), voidptr(box), &out)
	ptr := unwrap_ptr(&r, out) or {
		unsafe { free(voidptr(box)) }
		return err
	}
	mut o := Origin{ptr: ptr}
	o.keep_box(voidptr(box))
	return o
}

pub fn (mut o Origin) set_websocket(handler WsHandler, userdata voidptr) ! {
	if o.ptr == unsafe { nil } {
		return error('origin is null')
	}
	if handler == unsafe { nil } {
		mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
		C.libcfd_shim_origin_set_websocket(&r, o.ptr, unsafe { nil }, unsafe { nil })
		return unwrap_void(&r)
	}
	box := &WsHandlerBox{handler: handler, userdata: userdata}
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_origin_set_websocket(&r, o.ptr, voidptr(libcfd_ws_trampoline), voidptr(box))
	unwrap_void(&r) or {
		unsafe { free(voidptr(box)) }
		return err
	}
	o.keep_box(voidptr(box))
}

pub fn (mut o Origin) set_websocket_stream(handler WsStreamHandler, userdata voidptr) ! {
	if o.ptr == unsafe { nil } {
		return error('origin is null')
	}
	if handler == unsafe { nil } {
		mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
		C.libcfd_shim_origin_set_websocket_stream(&r, o.ptr, unsafe { nil }, unsafe { nil })
		return unwrap_void(&r)
	}
	box := &WsStreamHandlerBox{handler: handler, userdata: userdata}
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_origin_set_websocket_stream(&r, o.ptr, voidptr(libcfd_ws_stream_trampoline), voidptr(box))
	unwrap_void(&r) or {
		unsafe { free(voidptr(box)) }
		return err
	}
	o.keep_box(voidptr(box))
}

pub fn (mut o Origin) set_tcp(handler TcpHandler, userdata voidptr) ! {
	if o.ptr == unsafe { nil } {
		return error('origin is null')
	}
	if handler == unsafe { nil } {
		mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
		C.libcfd_shim_origin_set_tcp(&r, o.ptr, unsafe { nil }, unsafe { nil })
		return unwrap_void(&r)
	}
	box := &TcpHandlerBox{handler: handler, userdata: userdata}
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_origin_set_tcp(&r, o.ptr, voidptr(libcfd_tcp_trampoline), voidptr(box))
	unwrap_void(&r) or {
		unsafe { free(voidptr(box)) }
		return err
	}
	o.keep_box(voidptr(box))
}

pub fn (mut o Origin) set_tcp_stream(handler TcpStreamHandler, userdata voidptr) ! {
	if o.ptr == unsafe { nil } {
		return error('origin is null')
	}
	if handler == unsafe { nil } {
		mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
		C.libcfd_shim_origin_set_tcp_stream(&r, o.ptr, unsafe { nil }, unsafe { nil })
		return unwrap_void(&r)
	}
	box := &TcpStreamHandlerBox{handler: handler, userdata: userdata}
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_origin_set_tcp_stream(&r, o.ptr, voidptr(libcfd_tcp_stream_trampoline), voidptr(box))
	unwrap_void(&r) or {
		unsafe { free(voidptr(box)) }
		return err
	}
	o.keep_box(voidptr(box))
}

pub fn (mut o Origin) free() {
	if o.ptr != unsafe { nil } {
		C.cfd_origin_free(o.ptr)
		o.ptr = unsafe { nil }
	}
	for p in o.boxes {
		if p != unsafe { nil } {
			unsafe { free(p) }
		}
	}
	o.boxes.clear()
}

// --- High-level helpers ---

pub fn websocket_accept(key string) !string {
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_websocket_accept(&r, &char(key.str))
	return unwrap_string(&r)
}

pub fn run(conn Connector, tun Tunnel, origin Origin, stop StopToken) ! {
	if conn.ptr == unsafe { nil } || tun.ptr == unsafe { nil } || origin.ptr == unsafe { nil } || stop.ptr == unsafe { nil } {
		return error('connector/tunnel/origin/stop must be valid')
	}
	mut r := C.cfd_result{errmsg: unsafe{nil}, data: unsafe{nil}}
	C.libcfd_shim_run(&r, conn.ptr, tun.ptr, origin.ptr, stop.ptr)
	return unwrap_void(&r)
}
