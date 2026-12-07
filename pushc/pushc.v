module pushc

// import cJSON.o without conflict
import json as v0json
//import vcp.json as v0json

// ===== C flags / includes =====
#flag -I@DIR/include -I@DIR/src -I@DIR/third_party
#flag @DIR/src/pushc_crypto.o
#flag @DIR/src/pushc_proto.o
#flag @DIR/src/pushc_transport.o
// #flag @DIR/src/cJSON/cJSON.o
#flag -lssl -lcrypto -lcurl
$if windows {
	#flag -lws2_32 -lcrypt32
} $else {
	#flag -lpthread -ldl
}
#include "pushc.h"

// ===== C declarations =====
@[typedef]
pub struct C.pushc_ws {}

@[typedef]
pub struct C.pushc_curl_info {
	runtime_version_num u32
	runtime_version     &char
	supports_https      int
	supports_ws         int
	supports_wss        int
	meets_minimum       int
}

@[typedef]
pub struct C.pushc_sub_keys {
	p256dh_private [32]u8
	p256dh_public  [65]u8
	auth           [16]u8
}

@[typedef]
pub struct C.pushc_vapid_keys {
	private_key [32]u8
	public_key  [65]u8
}

@[typedef]
pub struct C.pushc_send_req {
	endpoint      &char
	p256dh_b64url &char
	auth_b64url   &char
	payload       &u8
	payload_len   usize
	ttl           int
	urgency       &char
	topic         &char
	vapid         &C.pushc_vapid_keys
	vapid_sub     &char
	timeout_ms    i64
	proxy         &char
}

@[typedef]
pub struct C.pushc_send_resp {
	http_status i64
	body        &char
	body_len    usize
}

@[typedef]
pub struct C.pushc_ws_cfg {
	endpoint           &char
	connect_timeout_ms i64
	user_agent         &char
	proxy              &char
}

@[typedef]
pub struct C.pushc_msg {
	type     int
	chid     &char
	version  &char
	data     &u8
	data_len usize
	raw_json &char
}

@[typedef]
pub struct C.pushc_ack {
	chid    &char
	version &char
}

fn C.pushc_errstr(err int) &char
fn C.pushc_version() &char
fn C.pushc_free(p voidptr)
fn C.pushc_curl_check(out &C.pushc_curl_info) int

fn C.pushc_b64url_encode(input &u8, in_len usize, out &char, out_cap usize, out_len &usize) int
fn C.pushc_b64url_decode(input &char, out &u8, out_cap usize, out_len &usize) int

fn C.pushc_sub_keys_generate(out &C.pushc_sub_keys) int
fn C.pushc_vapid_keys_generate(out &C.pushc_vapid_keys) int
fn C.pushc_vapid_public_b64url(keys &C.pushc_vapid_keys, out &char, out_cap usize) int

fn C.pushc_webpush_encrypt(p256dh_b64url &char, auth_b64url &char, plaintext &u8, plaintext_len usize, ciphertext &&u8, ciphertext_len &usize) int
fn C.pushc_webpush_decrypt(sub &C.pushc_sub_keys, ciphertext &u8, ciphertext_len usize, plaintext &&u8, plaintext_len &usize) int

fn C.pushc_vapid_build_auth(keys &C.pushc_vapid_keys, endpoint &char, sub &char, exp_unix u64, auth_header &char, auth_cap usize, crypto_key_header &char, ck_cap usize) int

fn C.pushc_webpush_send(req &C.pushc_send_req, resp &C.pushc_send_resp) int
fn C.pushc_send_resp_free(resp &C.pushc_send_resp)

fn C.pushc_ws_connect(cfg &C.pushc_ws_cfg, out &&C.pushc_ws) int
fn C.pushc_ws_hello(ws &C.pushc_ws, uaid &char, uaid_out &char, uaid_out_cap usize) int
fn C.pushc_ws_hello_ex(ws &C.pushc_ws, uaid &char, channel_ids &&char, n_channel_ids usize, uaid_out &char, uaid_out_cap usize, timeout_ms i64) int
fn C.pushc_ws_uaid_changed(ws &C.pushc_ws) int
fn C.pushc_ws_uaid(ws &C.pushc_ws) &char
fn C.pushc_ws_register(ws &C.pushc_ws, chid &char, endpoint_out &char, endpoint_cap usize) int
fn C.pushc_ws_register_ex(ws &C.pushc_ws, chid &char, endpoint_out &char, endpoint_cap usize, timeout_ms i64) int
fn C.pushc_ws_unregister(ws &C.pushc_ws, chid &char) int
fn C.pushc_ws_unregister_ex(ws &C.pushc_ws, chid &char, timeout_ms i64) int
fn C.pushc_ws_recv(ws &C.pushc_ws, out &C.pushc_msg, timeout_ms i64) int
fn C.pushc_ws_ack(ws &C.pushc_ws, chid &char, version &char) int
fn C.pushc_ws_ack_many(ws &C.pushc_ws, acks voidptr, n usize) int
fn C.pushc_ws_ping(ws &C.pushc_ws) int
fn C.pushc_ws_close(ws &C.pushc_ws)
fn C.pushc_msg_free(msg &C.pushc_msg)

// ===== V types =====
pub enum ErrCode as int {
	ok          = 0
	invalid     = 1
	nomem       = 2
	crypto      = 3
	curl        = 4
	proto       = 5
	state       = 6
	unsupported = 7
	timeout     = 8
	closed      = 9
	io          = 10
	limit       = 11
}

pub enum MsgType as int {
	none         = 0
	notification = 1
	ping         = 2
	register     = 3
	hello        = 4
	server_error = 5
}

pub struct CurlInfo {
pub:
	runtime_version_num u32
	runtime_version     string
	supports_https      bool
	supports_ws         bool
	supports_wss        bool
	meets_minimum       bool
}

pub struct SubKeys {
pub mut:
	p256dh_private [32]u8
	p256dh_public  [65]u8
	auth           [16]u8
}

pub struct VapidKeys {
pub mut:
	private_key [32]u8
	public_key  [65]u8
}

pub struct SendRequest {
pub:
	endpoint      string
	p256dh_b64url string
	auth_b64url   string
	payload       []u8
	ttl           int = 60
	urgency       string
	topic         string
	vapid         ?VapidKeys
	vapid_sub     string
	timeout_ms    i64
	proxy         string
}

pub struct SendResponse {
pub:
	http_status i64
	body        []u8
}

pub struct WsConfig {
pub:
	endpoint           string = 'wss://push.services.mozilla.com/'
	connect_timeout_ms i64    = 15000
	user_agent         string
	proxy              string
}

pub struct Message {
pub:
	typ      MsgType
	chid     string
	version  string
	data     []u8
	raw_json string
}

pub struct Ack {
pub:
	chid    string
	version string
}

@[heap]
pub struct Ws {
mut:
	ptr &C.pushc_ws = unsafe { nil }
}

// ===== helpers =====
fn check(code int) ! {
	if code != int(ErrCode.ok) {
		msg := unsafe { C.pushc_errstr(code).vstring() }
		return error(msg)
	}
}

fn cstr_to_string(p &char) string {
	if p == unsafe { nil } {
		return ''
	}
	return unsafe { p.vstring() }
}

fn empty_cstr() &char {
	return &char(c'')
}

fn str_to_cptr(s string) &char {
	if s.len == 0 {
		return empty_cstr()
	}
	return &char(s.str)
}

// ===== general =====
pub fn version() string {
	return unsafe { C.pushc_version().vstring() }
}

pub fn errstr(code ErrCode) string {
	return unsafe { C.pushc_errstr(int(code)).vstring() }
}

pub fn curl_check() !CurlInfo {
	mut ci := C.pushc_curl_info{
		runtime_version: &char(unsafe { nil })
	}
	check(C.pushc_curl_check(&ci))!
	return CurlInfo{
		runtime_version_num: ci.runtime_version_num
		runtime_version:     cstr_to_string(ci.runtime_version)
		supports_https:      ci.supports_https != 0
		supports_ws:         ci.supports_ws != 0
		supports_wss:        ci.supports_wss != 0
		meets_minimum:       ci.meets_minimum != 0
	}
}

// ===== base64url =====
pub fn b64url_encode(data []u8) !string {
	mut out_len := usize(0)
	in_ptr := if data.len > 0 { &u8(data.data) } else { &u8(unsafe { nil }) }
	mut cap := usize(data.len * 2 + 4)
	if cap < 16 {
		cap = 16
	}
	mut buf := []u8{len: int(cap)}
	check(C.pushc_b64url_encode(in_ptr, usize(data.len), &char(buf.data), cap, &out_len))!
	return buf[..int(out_len)].bytestr()
}

pub fn b64url_decode(s string) ![]u8 {
	mut out_len := usize(0)
	c_in := str_to_cptr(s)
	check(C.pushc_b64url_decode(c_in, &u8(unsafe { nil }), 0, &out_len))!
	if out_len == 0 {
		return []u8{}
	}
	mut out := []u8{len: int(out_len)}
	check(C.pushc_b64url_decode(c_in, &u8(out.data), out_len, &out_len))!
	return out[..int(out_len)]
}

// ===== keys =====
pub fn generate_sub_keys() !SubKeys {
	mut ckeys := C.pushc_sub_keys{}
	check(C.pushc_sub_keys_generate(&ckeys))!
	mut keys := SubKeys{}
	unsafe {
		vmemcpy(&keys.p256dh_private[0], &ckeys.p256dh_private[0], 32)
		vmemcpy(&keys.p256dh_public[0], &ckeys.p256dh_public[0], 65)
		vmemcpy(&keys.auth[0], &ckeys.auth[0], 16)
	}
	return keys
}

pub fn generate_vapid_keys() !VapidKeys {
	mut ckeys := C.pushc_vapid_keys{}
	check(C.pushc_vapid_keys_generate(&ckeys))!
	mut keys := VapidKeys{}
	unsafe {
		vmemcpy(&keys.private_key[0], &ckeys.private_key[0], 32)
		vmemcpy(&keys.public_key[0], &ckeys.public_key[0], 65)
	}
	return keys
}

pub fn (k VapidKeys) public_b64url() !string {
	mut buf := []u8{len: 128}
	mut ckeys := C.pushc_vapid_keys{}
	unsafe {
		vmemcpy(&ckeys.private_key[0], &k.private_key[0], 32)
		vmemcpy(&ckeys.public_key[0], &k.public_key[0], 65)
	}
	check(C.pushc_vapid_public_b64url(&ckeys, &char(buf.data), usize(buf.len)))!
	return cstr_to_string(&char(buf.data))
}

// ===== crypto =====
pub fn webpush_encrypt(p256dh_b64url string, auth_b64url string, plaintext []u8) ![]u8 {
	mut out_ptr := &u8(unsafe { nil })
	mut out_len := usize(0)
	in_ptr := if plaintext.len > 0 { &u8(plaintext.data) } else { &u8(unsafe { nil }) }
	check(C.pushc_webpush_encrypt(str_to_cptr(p256dh_b64url), str_to_cptr(auth_b64url),
		in_ptr, usize(plaintext.len), &out_ptr, &out_len))!
	if out_ptr == unsafe { nil } || out_len == 0 {
		return []u8{}
	}
	mut out := []u8{len: int(out_len)}
	unsafe {
		vmemcpy(out.data, out_ptr, int(out_len))
	}
	C.pushc_free(voidptr(out_ptr))
	return out
}

pub fn (k SubKeys) decrypt(ciphertext []u8) ![]u8 {
	if ciphertext.len == 0 {
		return error('ciphertext is empty')
	}
	mut ckeys := C.pushc_sub_keys{}
	unsafe {
		vmemcpy(&ckeys.p256dh_private[0], &k.p256dh_private[0], 32)
		vmemcpy(&ckeys.p256dh_public[0], &k.p256dh_public[0], 65)
		vmemcpy(&ckeys.auth[0], &k.auth[0], 16)
	}
	mut out_ptr := &u8(unsafe { nil })
	mut out_len := usize(0)
	check(C.pushc_webpush_decrypt(&ckeys, &u8(ciphertext.data), usize(ciphertext.len), &out_ptr,
		&out_len))!
	if out_ptr == unsafe { nil } || out_len == 0 {
		return []u8{}
	}
	mut out := []u8{len: int(out_len)}
	unsafe {
		vmemcpy(out.data, out_ptr, int(out_len))
	}
	C.pushc_free(voidptr(out_ptr))
	return out
}

pub fn (k VapidKeys) build_auth(endpoint string, sub string, exp_unix u64) !(string, string) {
	mut ckeys := C.pushc_vapid_keys{}
	unsafe {
		vmemcpy(&ckeys.private_key[0], &k.private_key[0], 32)
		vmemcpy(&ckeys.public_key[0], &k.public_key[0], 65)
	}
	mut auth_buf := []u8{len: 2048}
	mut ck_buf := []u8{len: 512}
	check(C.pushc_vapid_build_auth(&ckeys, str_to_cptr(endpoint), str_to_cptr(sub), exp_unix,
		&char(auth_buf.data), usize(auth_buf.len), &char(ck_buf.data), usize(ck_buf.len)))!
	return cstr_to_string(&char(auth_buf.data)), cstr_to_string(&char(ck_buf.data))
}

// ===== send =====
pub fn send(req SendRequest) !SendResponse {
	mut creq := C.pushc_send_req{
		endpoint:      &char(unsafe { nil })
		p256dh_b64url: &char(unsafe { nil })
		auth_b64url:   &char(unsafe { nil })
		payload:       &u8(unsafe { nil })
		urgency:       &char(unsafe { nil })
		topic:         &char(unsafe { nil })
		vapid:         &C.pushc_vapid_keys(unsafe { nil })
		vapid_sub:     &char(unsafe { nil })
		proxy:         &char(unsafe { nil })
	}
	mut cresp := C.pushc_send_resp{
		body: &char(unsafe { nil })
	}
	creq.endpoint = str_to_cptr(req.endpoint)
	creq.p256dh_b64url = str_to_cptr(req.p256dh_b64url)
	creq.auth_b64url = str_to_cptr(req.auth_b64url)
	creq.payload = if req.payload.len > 0 { &u8(req.payload.data) } else { &u8(unsafe { nil }) }
	creq.payload_len = usize(req.payload.len)
	creq.ttl = req.ttl
	creq.urgency = if req.urgency.len > 0 { str_to_cptr(req.urgency) } else { &char(unsafe { nil }) }
	creq.topic = if req.topic.len > 0 { str_to_cptr(req.topic) } else { &char(unsafe { nil }) }
	creq.timeout_ms = req.timeout_ms
	creq.proxy = if req.proxy.len > 0 { str_to_cptr(req.proxy) } else { &char(unsafe { nil }) }
	creq.vapid_sub = if req.vapid_sub.len > 0 { str_to_cptr(req.vapid_sub) } else { &char(unsafe { nil }) }

	mut cvapid := C.pushc_vapid_keys{}
	if vapid := req.vapid {
		unsafe {
			vmemcpy(&cvapid.private_key[0], &vapid.private_key[0], 32)
			vmemcpy(&cvapid.public_key[0], &vapid.public_key[0], 65)
		}
		creq.vapid = &cvapid
	} else {
		creq.vapid = &C.pushc_vapid_keys(unsafe { nil })
	}

	rc := C.pushc_webpush_send(&creq, &cresp)
	mut body := []u8{}
	if cresp.body != unsafe { nil } && cresp.body_len > 0 {
		body = []u8{len: int(cresp.body_len)}
		unsafe {
			vmemcpy(body.data, cresp.body, int(cresp.body_len))
		}
	}
	status := cresp.http_status
	C.pushc_send_resp_free(&cresp)
	check(rc)!
	return SendResponse{
		http_status: status
		body:        body
	}
}

// ===== ws =====
pub fn ws_connect(cfg WsConfig) !&Ws {
	mut ccfg := C.pushc_ws_cfg{
		endpoint:   str_to_cptr(cfg.endpoint)
		user_agent: if cfg.user_agent.len > 0 { str_to_cptr(cfg.user_agent) } else { &char(unsafe { nil }) }
		proxy:      &char(unsafe { nil })
	}
	ccfg.connect_timeout_ms = cfg.connect_timeout_ms
	ccfg.proxy = if cfg.proxy.len > 0 { str_to_cptr(cfg.proxy) } else { &char(unsafe { nil }) }
	mut ptr := &C.pushc_ws(unsafe { nil })
	check(C.pushc_ws_connect(&ccfg, &ptr))!
	return &Ws{
		ptr: ptr
	}
}

pub fn (mut ws Ws) hello(uaid string) !string {
	return ws.hello_ex(uaid, []string{}, 15000)!
}

pub fn (mut ws Ws) hello_ex(uaid string, channel_ids []string, timeout_ms i64) !string {
	if ws.ptr == unsafe { nil } { return error('ws is closed') }
	mut buf := []u8{len: 128}
	mut cids := []&char{len: channel_ids.len}
	for i, cid in channel_ids { cids[i] = str_to_cptr(cid) }
	cids_ptr := if cids.len > 0 { &&char(cids.data) } else { &&char(unsafe { nil }) }
	check(C.pushc_ws_hello_ex(ws.ptr, str_to_cptr(uaid), cids_ptr, usize(cids.len), &char(buf.data), usize(buf.len), timeout_ms))!
	return cstr_to_string(&char(buf.data))
}

pub fn (ws &Ws) uaid_changed() bool {
	if ws.ptr == unsafe { nil } {
		return false
	}
	return C.pushc_ws_uaid_changed(ws.ptr) != 0
}

pub fn (ws &Ws) uaid() string {
	if ws.ptr == unsafe { nil } {
		return ''
	}
	return cstr_to_string(C.pushc_ws_uaid(ws.ptr))
}

pub fn (mut ws Ws) register(chid string) !string {
	return ws.register_ex(chid, 15000)!
}

pub fn (mut ws Ws) register_ex(chid string, timeout_ms i64) !string {
	if ws.ptr == unsafe { nil } {
		return error('ws is closed')
	}
	mut buf := []u8{len: 1024}
	check(C.pushc_ws_register_ex(ws.ptr, str_to_cptr(chid), &char(buf.data), usize(buf.len), timeout_ms))!
	return cstr_to_string(&char(buf.data))
}

pub fn (mut ws Ws) unregister(chid string) ! {
	ws.unregister_ex(chid, 15000)!
}

pub fn (mut ws Ws) unregister_ex(chid string, timeout_ms i64) ! {
	if ws.ptr == unsafe { nil } {
		return error('ws is closed')
	}
	check(C.pushc_ws_unregister_ex(ws.ptr, str_to_cptr(chid), timeout_ms))!
}

pub fn (mut ws Ws) recv(timeout_ms i64) !Message {
	if ws.ptr == unsafe { nil } {
		return error('ws is closed')
	}
	mut cmsg := C.pushc_msg{
		type:     0
		chid:     &char(unsafe { nil })
		version:  &char(unsafe { nil })
		data:     &u8(unsafe { nil })
		raw_json: &char(unsafe { nil })
	}
	check(C.pushc_ws_recv(ws.ptr, &cmsg, timeout_ms))!
	mut data := []u8{}
	if cmsg.data != unsafe { nil } && cmsg.data_len > 0 {
		data = []u8{len: int(cmsg.data_len)}
		unsafe {
			vmemcpy(data.data, cmsg.data, int(cmsg.data_len))
		}
	}
	msg := Message{
		typ:      unsafe { MsgType(cmsg.type) }
		chid:     cstr_to_string(cmsg.chid)
		version:  cstr_to_string(cmsg.version)
		data:     data
		raw_json: cstr_to_string(cmsg.raw_json)
	}
	C.pushc_msg_free(&cmsg)
	return msg
}

pub fn (mut ws Ws) ack(chid string, version string) ! {
	if ws.ptr == unsafe { nil } {
		return error('ws is closed')
	}
	check(C.pushc_ws_ack(ws.ptr, str_to_cptr(chid), str_to_cptr(version)))!
}

pub fn (mut ws Ws) ack_many(acks []Ack) ! {
	if ws.ptr == unsafe { nil } { return error('ws is closed') }
	if acks.len == 0 { return error('acks is empty') }
	mut cacks := []C.pushc_ack{len: acks.len}
	for i, a in acks { cacks[i] = C.pushc_ack{ chid: str_to_cptr(a.chid), version: str_to_cptr(a.version) } }
	check(C.pushc_ws_ack_many(ws.ptr, voidptr(cacks.data), usize(cacks.len)))!
}

pub fn (mut ws Ws) ping() ! {
	if ws.ptr == unsafe { nil } {
		return error('ws is closed')
	}
	check(C.pushc_ws_ping(ws.ptr))!
}

pub fn (mut ws Ws) close() {
	if ws.ptr != unsafe { nil } {
		C.pushc_ws_close(ws.ptr)
		ws.ptr = unsafe { nil }
	}
}
