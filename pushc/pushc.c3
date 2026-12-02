// C3 binding for pushc (single file wrapper + self-test).
//
// Build:
//   make c3-check
//
// As library: remove or ignore `main()` and import module `pushc`.

module pushc;

import std::io;
import std::core::mem;

faultdef INVALID, NOMEM, CRYPTO, CURL, PROTO, STATE, UNSUPPORTED, TIMEOUT, CLOSED, IO, LIMIT, UNKNOWN;

enum MsgType : int
{
	NONE,
	NOTIFICATION,
	PING,
	REGISTER,
	HELLO,
	ERROR,
}

struct CurlInfo
{
	uint runtime_version_num;
	String runtime_version;
	bool supports_https;
	bool supports_ws;
	bool supports_wss;
	bool meets_minimum;
}

struct SubKeys
{
	char[32] p256dh_private;
	char[65] p256dh_public;
	char[16] auth;
}

struct VapidKeys
{
	char[32] private_key;
	char[65] public_key;
}

struct SendRequest
{
	ZString endpoint;
	ZString p256dh_b64url;
	ZString auth_b64url;
	char[] payload;
	int ttl;
	ZString urgency;
	ZString topic;
	VapidKeys* vapid;
	ZString vapid_sub;
	long timeout_ms;
	ZString proxy;
}

struct SendResponse
{
	long http_status;
	char[] body;
}

struct Message
{
	MsgType type;
	String chid;
	String version;
	char[] data;
	String raw_json;
}

struct Ack
{
	String chid;
	String version;
}

struct Ws
{
	void* handle;
}

// ===== C structs (layout-compatible) =====
struct CCurlInfo
{
	uint runtime_version_num;
	ZString runtime_version;
	CInt supports_https;
	CInt supports_ws;
	CInt supports_wss;
	CInt meets_minimum;
}

struct CSendReq
{
	ZString endpoint;
	ZString p256dh_b64url;
	ZString auth_b64url;
	char* payload;
	usz payload_len;
	CInt ttl;
	ZString urgency;
	ZString topic;
	VapidKeys* vapid;
	ZString vapid_sub;
	CLong timeout_ms;
	ZString proxy;
}

struct CSendResp
{
	CLong http_status;
	char* body;
	usz body_len;
}

struct CWsCfg
{
	ZString endpoint;
	CLong connect_timeout_ms;
	ZString user_agent;
	ZString proxy;
}

struct CMsg
{
	CInt type;
	ZString chid;
	ZString version;
	char* data;
	usz data_len;
	ZString raw_json;
}

struct CAck
{
	ZString chid;
	ZString version;
}

// ===== C externs =====
extern fn ZString pushc_errstr(CInt err);
extern fn ZString pushc_version();
extern fn void pushc_free(void* p);
extern fn CInt pushc_curl_check(CCurlInfo* out);

extern fn CInt pushc_b64url_encode(char* in, usz in_len, char* out, usz out_cap, usz* out_len);
extern fn CInt pushc_b64url_decode(ZString in, char* out, usz out_cap, usz* out_len);

extern fn CInt pushc_sub_keys_generate(SubKeys* out);
extern fn CInt pushc_vapid_keys_generate(VapidKeys* out);
extern fn CInt pushc_vapid_public_b64url(VapidKeys* keys, char* out, usz out_cap);

extern fn CInt pushc_webpush_encrypt(ZString p256dh_b64url, ZString auth_b64url, char* plaintext, usz plaintext_len, char** ciphertext, usz* ciphertext_len);
extern fn CInt pushc_webpush_decrypt(SubKeys* sub, char* ciphertext, usz ciphertext_len, char** plaintext, usz* plaintext_len);

extern fn CInt pushc_vapid_build_auth(VapidKeys* keys, ZString endpoint, ZString sub, ulong exp_unix, char* auth_header, usz auth_cap, char* crypto_key_header, usz ck_cap);

extern fn CInt pushc_webpush_send(CSendReq* req, CSendResp* resp);
extern fn void pushc_send_resp_free(CSendResp* resp);

extern fn CInt pushc_ws_connect(CWsCfg* cfg, void** out);
extern fn CInt pushc_ws_hello(void* ws, ZString uaid, char* uaid_out, usz uaid_out_cap);
extern fn CInt pushc_ws_hello_ex(void* ws, ZString uaid, ZString* channel_ids, usz n_channel_ids, char* uaid_out, usz uaid_out_cap, CLong timeout_ms);
extern fn CInt pushc_ws_uaid_changed(void* ws);
extern fn ZString pushc_ws_uaid(void* ws);
extern fn CInt pushc_ws_register(void* ws, ZString chid, char* endpoint_out, usz endpoint_cap);
extern fn CInt pushc_ws_register_ex(void* ws, ZString chid, char* endpoint_out, usz endpoint_cap, CLong timeout_ms);
extern fn CInt pushc_ws_unregister(void* ws, ZString chid);
extern fn CInt pushc_ws_unregister_ex(void* ws, ZString chid, CLong timeout_ms);
extern fn CInt pushc_ws_recv(void* ws, CMsg* out, CLong timeout_ms);
extern fn CInt pushc_ws_ack(void* ws, ZString chid, ZString version);
extern fn CInt pushc_ws_ack_many(void* ws, CAck* acks, usz n);
extern fn CInt pushc_ws_ping(void* ws);
extern fn void pushc_ws_close(void* ws);
extern fn void pushc_msg_free(CMsg* msg);

// ===== helpers =====
fn void? check(CInt rc)
{
	if (rc == 0) return;
	switch (rc)
	{
		case 1: return INVALID~;
		case 2: return NOMEM~;
		case 3: return CRYPTO~;
		case 4: return CURL~;
		case 5: return PROTO~;
		case 6: return STATE~;
		case 7: return UNSUPPORTED~;
		case 8: return TIMEOUT~;
		case 9: return CLOSED~;
		case 10: return IO~;
		case 11: return LIMIT~;
		default: return UNKNOWN~;
	}
}

fn String copy_zstring(ZString z)
{
	if (z == null) return (String){};
	String view = z.str_view();
	if (view.len == 0) return (String){};
	char[] out = mem::new_array(char, (sz)view.len);
	mem::copy(out.ptr, view.ptr, view.len);
	return (String)out;
}

fn char[] copy_c_buf(char* ptr, usz len)
{
	if (ptr == null || len == 0) return {};
	char[] out = mem::new_array(char, (sz)len);
	mem::copy(out.ptr, ptr, (sz)len);
	return out;
}

// ===== general =====
fn String version()
{
	return copy_zstring(pushc_version());
}

fn String errstr(CInt code)
{
	return copy_zstring(pushc_errstr(code));
}

fn CurlInfo? curl_check()
{
	CCurlInfo ci;
	check(pushc_curl_check(&ci))!;
	return {
		.runtime_version_num = ci.runtime_version_num,
		.runtime_version = copy_zstring(ci.runtime_version),
		.supports_https = ci.supports_https != 0,
		.supports_ws = ci.supports_ws != 0,
		.supports_wss = ci.supports_wss != 0,
		.meets_minimum = ci.meets_minimum != 0,
	};
}

// ===== base64url =====
fn String? b64url_encode(char[] data)
{
	usz cap = data.len * 2 + 4;
	if (cap < 16) cap = 16;
	char[] buf = mem::new_array(char, (sz)cap);
	defer mem::free(buf.ptr);
	usz out_len = 0;
	char* in_ptr = data.len > 0 ? data.ptr : null;
	check(pushc_b64url_encode(in_ptr, data.len, buf.ptr, cap, &out_len))!;
	char[] out = mem::new_array(char, (sz)out_len);
	mem::copy(out.ptr, buf.ptr, (sz)out_len);
	return (String)out;
}

fn char[]? b64url_decode(String s)
{
	ZString zs = (ZString)s;
	usz out_len = 0;
	check(pushc_b64url_decode(zs, null, 0, &out_len))!;
	if (out_len == 0) return {};
	char[] out = mem::new_array(char, (sz)out_len);
	usz n = 0;
	if (catch err = check(pushc_b64url_decode(zs, out.ptr, out_len, &n)))
	{
		mem::free(out.ptr);
		return err~;
	}
	if (n < out_len)
	{
		char[] trimmed = mem::new_array(char, (sz)n);
		mem::copy(trimmed.ptr, out.ptr, (sz)n);
		mem::free(out.ptr);
		return trimmed;
	}
	return out;
}

// ===== keys =====
fn SubKeys? generate_sub_keys()
{
	SubKeys keys;
	check(pushc_sub_keys_generate(&keys))!;
	return keys;
}

fn VapidKeys? generate_vapid_keys()
{
	VapidKeys keys;
	check(pushc_vapid_keys_generate(&keys))!;
	return keys;
}

fn String? VapidKeys.public_b64url(&self)
{
	char[128] buf;
	check(pushc_vapid_public_b64url(self, &buf[0], buf.len))!;
	return copy_zstring((ZString)&buf[0]);
}

// ===== crypto =====
fn char[]? webpush_encrypt(String p256dh_b64url, String auth_b64url, char[] plaintext)
{
	char* ct = null;
	usz ct_len = 0;
	char* pt_ptr = plaintext.len > 0 ? plaintext.ptr : null;
	check(pushc_webpush_encrypt((ZString)p256dh_b64url, (ZString)auth_b64url, pt_ptr, plaintext.len, &ct, &ct_len))!;
	defer if (ct != null) pushc_free(ct);
	return copy_c_buf(ct, ct_len);
}

fn char[]? SubKeys.decrypt(&self, char[] ciphertext)
{
	if (ciphertext.len == 0) return INVALID~;
	char* pt = null;
	usz pt_len = 0;
	check(pushc_webpush_decrypt(self, ciphertext.ptr, ciphertext.len, &pt, &pt_len))!;
	defer if (pt != null) pushc_free(pt);
	return copy_c_buf(pt, pt_len);
}

fn String? VapidKeys.build_auth(&self, String endpoint, String sub, ulong exp_unix, String* crypto_key_out)
{
	char[2048] auth_buf;
	char[512] ck_buf;
	check(pushc_vapid_build_auth(self, (ZString)endpoint, (ZString)sub, exp_unix, &auth_buf[0], auth_buf.len, &ck_buf[0], ck_buf.len))!;
	if (crypto_key_out != null) *crypto_key_out = copy_zstring((ZString)&ck_buf[0]);
	return copy_zstring((ZString)&auth_buf[0]);
}

// ===== send =====
fn void SendResponse.free(&self)
{
	if (self.body.ptr != null)
	{
		mem::free(self.body.ptr);
		self.body = {};
	}
}

fn SendResponse? send(SendRequest req)
{
	CSendReq creq = {
		.endpoint = req.endpoint,
		.p256dh_b64url = req.p256dh_b64url,
		.auth_b64url = req.auth_b64url,
		.payload = req.payload.len > 0 ? req.payload.ptr : null,
		.payload_len = req.payload.len,
		.ttl = (CInt)req.ttl,
		.urgency = req.urgency,
		.topic = req.topic,
		.vapid = req.vapid,
		.vapid_sub = req.vapid_sub,
		.timeout_ms = (CLong)req.timeout_ms,
		.proxy = req.proxy,
	};
	CSendResp cresp;
	CInt rc = pushc_webpush_send(&creq, &cresp);
	SendResponse resp = {
		.http_status = (long)cresp.http_status,
		.body = copy_c_buf(cresp.body, cresp.body_len),
	};
	pushc_send_resp_free(&cresp);
	check(rc)!;
	return resp;
}

// ===== ws =====
fn Ws? ws_connect(ZString endpoint = (ZString)"wss://push.services.mozilla.com/", long connect_timeout_ms = 15000, ZString user_agent = null, ZString proxy = null)
{
	CWsCfg cfg = {
		.endpoint = endpoint,
		.connect_timeout_ms = (CLong)connect_timeout_ms,
		.user_agent = user_agent,
		.proxy = proxy,
	};
	void* handle = null;
	check(pushc_ws_connect(&cfg, &handle))!;
	return { .handle = handle };
}

fn String? Ws.hello(&self, String uaid = "")
{
	return self.hello_ex(uaid, {}, 15000);
}

fn String? Ws.hello_ex(&self, String uaid = "", ZString[] channel_ids = {}, long timeout_ms = 15000)
{
	if (self.handle == null) return STATE~;
	char[128] buf;
	ZString uaid_z = uaid.len > 0 ? (ZString)uaid : (ZString)"";
	ZString* ids_ptr = channel_ids.len > 0 ? channel_ids.ptr : null;
	check(pushc_ws_hello_ex(self.handle, uaid_z, ids_ptr, channel_ids.len, &buf[0], buf.len, (CLong)timeout_ms))!;
	return copy_zstring((ZString)&buf[0]);
}

fn bool Ws.uaid_changed(&self)
{
	if (self.handle == null) return false;
	return pushc_ws_uaid_changed(self.handle) != 0;
}

fn String Ws.uaid(&self)
{
	if (self.handle == null) return (String){};
	return copy_zstring(pushc_ws_uaid(self.handle));
}

fn String? Ws.register(&self, String chid)
{
	return self.register_ex(chid, 15000);
}

fn String? Ws.register_ex(&self, String chid, long timeout_ms = 15000)
{
	if (self.handle == null) return STATE~;
	char[1024] buf;
	check(pushc_ws_register_ex(self.handle, (ZString)chid, &buf[0], buf.len, (CLong)timeout_ms))!;
	return copy_zstring((ZString)&buf[0]);
}

fn void? Ws.unregister(&self, String chid)
{
	return self.unregister_ex(chid, 15000);
}

fn void? Ws.unregister_ex(&self, String chid, long timeout_ms = 15000)
{
	if (self.handle == null) return STATE~;
	check(pushc_ws_unregister_ex(self.handle, (ZString)chid, (CLong)timeout_ms))!;
}

fn void Message.free(&self)
{
	if (self.data.ptr != null)
	{
		mem::free(self.data.ptr);
		self.data = {};
	}
	if (self.chid.ptr != null) mem::free(self.chid.ptr);
	if (self.version.ptr != null) mem::free(self.version.ptr);
	if (self.raw_json.ptr != null) mem::free(self.raw_json.ptr);
	self.chid = (String){};
	self.version = (String){};
	self.raw_json = (String){};
}

fn Message? Ws.recv(&self, long timeout_ms = 30000)
{
	if (self.handle == null) return STATE~;
	CMsg cmsg;
	check(pushc_ws_recv(self.handle, &cmsg, (CLong)timeout_ms))!;
	Message msg = {
		.type = (MsgType)cmsg.type,
		.chid = copy_zstring(cmsg.chid),
		.version = copy_zstring(cmsg.version),
		.data = copy_c_buf(cmsg.data, cmsg.data_len),
		.raw_json = copy_zstring(cmsg.raw_json),
	};
	pushc_msg_free(&cmsg);
	return msg;
}

fn void? Ws.ack(&self, String chid, String version)
{
	if (self.handle == null) return STATE~;
	check(pushc_ws_ack(self.handle, (ZString)chid, (ZString)version))!;
}

fn void? Ws.ack_many(&self, Ack[] acks)
{
	if (self.handle == null) return STATE~;
	if (acks.len == 0) return INVALID~;
	CAck[] cacks = mem::new_array(CAck, (sz)acks.len);
	defer mem::free(cacks.ptr);
	foreach (i, a : acks) cacks[i] = { .chid = (ZString)a.chid, .version = (ZString)a.version };
	check(pushc_ws_ack_many(self.handle, cacks.ptr, cacks.len))!;
}

fn void? Ws.ping(&self)
{
	if (self.handle == null) return STATE~;
	check(pushc_ws_ping(self.handle))!;
}

fn void Ws.close(&self)
{
	if (self.handle != null)
	{
		pushc_ws_close(self.handle);
		self.handle = null;
	}
}
