module locsend;

import std::core::mem;
import std::collections::object;
import std::collections::map;
import std::encoding::json;
import std::net;
import libc;

// C ABI shim for V/FFI callers.
// Comprehensive wrapper over locsend public APIs.
// Notes:
// - Returned strings (ZString) are heap-allocated copies unless otherwise stated; free with locsend_string_free.
// - locsend_last_error() returns a static buffer (do not free, not thread-safe).
// - Opaque handles: locsend_server_*, locsend_discovery_*.

char[1024] g_last_error_buf;

fn void capi_set_error(String msg)
{
	usz n = msg.len;
	if (n > g_last_error_buf.len - 1) n = g_last_error_buf.len - 1;
	if (n > 0) mem::copy(&g_last_error_buf[0], msg.ptr, (sz)n);
	g_last_error_buf[n] = 0;
}

fn void capi_clear_error()
{
	g_last_error_buf[0] = 0;
}

fn ZString capi_dup_z(String s)
{
	// Always return heap-allocated NUL-terminated string so callers can free uniformly.
	char* p = (char*)libc::malloc(s.len + 1);
	if (p == null) return capi_dup_z("");
	if (s.len > 0) mem::copy(p, s.ptr, (sz)s.len);
	p[s.len] = 0;
	return (ZString)p;
}

// ---- common ----

fn ZString locsend_last_error() @export("locsend_last_error")
{
	return (ZString)&g_last_error_buf[0];
}

fn void locsend_string_free(void* p) @export("locsend_string_free")
{
	if (p == null) return;
	libc::free(p);
}

fn ZString locsend_version() @export("locsend_version")
{
	return capi_dup_z(PROTOCOL_VERSION);
}

fn ZString locsend_protocol_version() @export("locsend_protocol_version")
{
	return capi_dup_z(PROTOCOL_VERSION);
}

fn int locsend_default_port() @export("locsend_default_port")
{
	return DEFAULT_PORT;
}

fn ZString locsend_multicast_group() @export("locsend_multicast_group")
{
	return capi_dup_z(MULTICAST_GROUP);
}

fn long locsend_now_ms() @export("locsend_now_ms")
{
	return now_ms();
}

// ---- util ----

fn ZString locsend_random_hex(usz nbytes) @export("locsend_random_hex")
{
	return capi_dup_z(random_hex(nbytes, LOCSEND_ALLOC));
}

fn ZString locsend_sha256_hex_bytes(char* data, usz len) @export("locsend_sha256_hex_bytes")
{
	if (data == null) return capi_dup_z("");
	return capi_dup_z(sha256_hex_bytes(data[:len], LOCSEND_ALLOC));
}

fn ZString locsend_sha256_hex_file(ZString path) @export("locsend_sha256_hex_file")
{
	if (path == null) { capi_set_error("null path"); return capi_dup_z(""); }
	String? s = sha256_hex_file(((ZString)path).str_view(), LOCSEND_ALLOC);
	if (catch s) { capi_set_error("sha256_hex_file failed"); return capi_dup_z(""); }
	capi_clear_error();
	return capi_dup_z(s);
}

fn ZString locsend_sanitize_filename(ZString name) @export("locsend_sanitize_filename")
{
	String n = name == null ? "" : ((ZString)name).str_view();
	return capi_dup_z(sanitize_filename(n, LOCSEND_ALLOC));
}

fn ZString locsend_unique_path(ZString path) @export("locsend_unique_path")
{
	String p = path == null ? "" : ((ZString)path).str_view();
	return capi_dup_z(unique_path(p, LOCSEND_ALLOC));
}

fn bool locsend_file_exists(ZString path) @export("locsend_file_exists")
{
	if (path == null) return false;
	return file_exists(((ZString)path).str_view());
}

fn void locsend_mkdir_p(ZString path) @export("locsend_mkdir_p")
{
	if (path == null) return;
	mkdir_p(((ZString)path).str_view());
}

fn bool locsend_rename_path(ZString old_path, ZString new_path) @export("locsend_rename_path")
{
	if (old_path == null || new_path == null) return false;
	return rename_path(((ZString)old_path).str_view(), ((ZString)new_path).str_view());
}

fn void locsend_remove_path(ZString path) @export("locsend_remove_path")
{
	if (path == null) return;
	remove_path(((ZString)path).str_view());
}

fn ZString locsend_encode_query_value(ZString s) @export("locsend_encode_query_value")
{
	String v = s == null ? "" : ((ZString)s).str_view();
	return capi_dup_z(encode_query_value(v, LOCSEND_ALLOC));
}

fn ZString locsend_decode_query_value(ZString s) @export("locsend_decode_query_value")
{
	String v = s == null ? "" : ((ZString)s).str_view();
	String? d = decode_query_value(v, LOCSEND_ALLOC);
	if (catch d) { capi_set_error("decode_query_value failed"); return capi_dup_z(""); }
	capi_clear_error();
	return capi_dup_z(d);
}

// ---- crypto/cert ----

fn ZString locsend_cert_fingerprint_sha256(ZString cert_path) @export("locsend_cert_fingerprint_sha256")
{
	if (cert_path == null) { capi_set_error("null cert_path"); return capi_dup_z(""); }
	OsslX509*? cert = read_pem_cert(((ZString)cert_path).str_view());
	if (catch cert) { capi_set_error("read_pem_cert failed"); return capi_dup_z(""); }
	defer x509_free(cert);
	String? fp = cert_fingerprint_sha256_hex(cert, LOCSEND_ALLOC);
	if (catch fp) { capi_set_error("cert_fingerprint_sha256_hex failed"); return capi_dup_z(""); }
	capi_clear_error();
	return capi_dup_z(fp);
}

fn ZString locsend_ensure_self_signed_cert(ZString cert_path, ZString key_path, ZString cn) @export("locsend_ensure_self_signed_cert")
{
	// Returns fingerprint on success (heap-allocated). Cert/key files are created/loaded.
	if (cert_path == null || key_path == null) { capi_set_error("null path"); return capi_dup_z(""); }
	String cnp = cn == null ? "c3-locsend" : ((ZString)cn).str_view();
	CertMaterial? cm = ensure_self_signed_cert(((ZString)cert_path).str_view(), ((ZString)key_path).str_view(), cnp, LOCSEND_ALLOC);
	if (catch cm) { capi_set_error("ensure_self_signed_cert failed"); return capi_dup_z(""); }
	capi_clear_error();
	return capi_dup_z(cm.fingerprint);
}

// ---- json/device info ----

fn ZString locsend_make_device_info_json(ZString alias_name, ZString device_model, ZString device_type,
	ZString fingerprint, int port, ZString protocol, bool download) @export("locsend_make_device_info_json")
{
	DeviceInfo info;
	info.alias_name = alias_name == null ? "c3-locsend" : ((ZString)alias_name).str_view();
	info.version = PROTOCOL_VERSION;
	if (device_model != null)
	{
		String dm = ((ZString)device_model).str_view();
		if (dm.len > 0) { info.device_model = dm; info.has_device_model = true; }
	}
	info.device_type = device_type_parse(device_type == null ? "desktop" : ((ZString)device_type).str_view());
	info.fingerprint = fingerprint == null ? "" : ((ZString)fingerprint).str_view();
	info.port = port > 0 ? port : DEFAULT_PORT;
	info.protocol = protocol == null ? PROTOCOL_HTTPS : ((ZString)protocol).str_view();
	info.download = download;
	return capi_dup_z(device_info_to_json(&info, LOCSEND_ALLOC));
}

fn ZString locsend_parse_device_info_field(ZString json, ZString field) @export("locsend_parse_device_info_field")
{
	// Simple field extractor for common cases: alias, fingerprint, protocol, version, deviceModel, deviceType, port, download.
	if (json == null || field == null) return capi_dup_z("");
	DeviceInfo? info = device_info_from_json(((ZString)json).str_view(), LOCSEND_ALLOC);
	if (catch info) { capi_set_error("invalid device info json"); return capi_dup_z(""); }
	String f = ((ZString)field).str_view();
	if (f == "alias" || f == "alias_name") { capi_clear_error(); return capi_dup_z(info.alias_name); }
	if (f == "version") { capi_clear_error(); return capi_dup_z(info.version); }
	if (f == "deviceModel" || f == "device_model") { capi_clear_error(); return capi_dup_z(info.has_device_model ? info.device_model : ""); }
	if (f == "deviceType" || f == "device_type") { capi_clear_error(); return capi_dup_z(device_type_name(info.device_type)); }
	if (f == "fingerprint") { capi_clear_error(); return capi_dup_z(info.fingerprint); }
	if (f == "protocol") { capi_clear_error(); return capi_dup_z(info.protocol); }
	if (f == "port") { capi_clear_error(); return capi_dup_z(fmt_alloc(LOCSEND_ALLOC, "%d", info.port)); }
	if (f == "download") { capi_clear_error(); return capi_dup_z(info.download ? "true" : "false"); }
	capi_set_error("unknown field");
	return capi_dup_z("");
}

// ---- client ----

fn ZString locsend_make_base_url(ZString protocol, ZString host, int port) @export("locsend_make_base_url")
{
	String proto = protocol == null ? PROTOCOL_HTTPS : ((ZString)protocol).str_view();
	String h = host == null ? "127.0.0.1" : ((ZString)host).str_view();
	return capi_dup_z(make_base_url(proto, h, port, LOCSEND_ALLOC));
}

fn ZString locsend_client_info_json(ZString base_url) @export("locsend_client_info_json")
{
	if (base_url == null) { capi_set_error("null base_url"); return capi_dup_z(""); }
	DeviceInfo? info = client_info(((ZString)base_url).str_view(), LOCSEND_ALLOC);
	if (catch info) { capi_set_error("client_info failed"); return capi_dup_z(""); }
	capi_clear_error();
	return capi_dup_z(device_info_to_json(&info, LOCSEND_ALLOC));
}

fn int locsend_client_register(ZString base_url, ZString alias_name, ZString device_model, ZString device_type,
	ZString fingerprint, int port, ZString protocol, bool download) @export("locsend_client_register")
{
	if (base_url == null) { capi_set_error("null base_url"); return -1; }
	DeviceInfo info;
	info.alias_name = alias_name == null ? "v-locsend" : ((ZString)alias_name).str_view();
	info.version = PROTOCOL_VERSION;
	if (device_model != null)
	{
		String dm = ((ZString)device_model).str_view();
		if (dm.len > 0) { info.device_model = dm; info.has_device_model = true; }
	}
	info.device_type = device_type_parse(device_type == null ? "desktop" : ((ZString)device_type).str_view());
	info.fingerprint = fingerprint == null ? "" : ((ZString)fingerprint).str_view();
	info.port = port > 0 ? port : DEFAULT_PORT;
	info.protocol = protocol == null ? PROTOCOL_HTTPS : ((ZString)protocol).str_view();
	info.download = download;
	bool ok = client_register(((ZString)base_url).str_view(), &info);
	if (!ok) { capi_set_error("register failed"); return -2; }
	capi_clear_error();
	return 0;
}

fn ZString locsend_client_prepare_upload_json(ZString base_url, ZString alias_name, ZString fingerprint,
	ZString file_path, ZString pin) @export("locsend_client_prepare_upload_json")
{
	// Convenience: prepare upload for a single file path. Returns JSON {"sessionId","fileId","token","status"} or empty on error.
	if (base_url == null || file_path == null) { capi_set_error("null argument"); return capi_dup_z(""); }
	String fp = ((ZString)file_path).str_view();
	char[] data = read_file_bytes(fp, LOCSEND_ALLOC) ?? {};
	if (data.ptr == null)
	{
		capi_set_error("read file failed");
		return capi_dup_z("");
	}
	defer libc::free(data.ptr);

	String name = fp;
	if (try p = fp.rindex_of_char('/')) name = fp[(usz)p + 1..];
	name = sanitize_filename(name, LOCSEND_ALLOC);

	DeviceInfo self;
	self.alias_name = alias_name == null ? "v-send" : ((ZString)alias_name).str_view();
	self.version = PROTOCOL_VERSION;
	self.device_type = DeviceType.DESKTOP;
	self.fingerprint = fingerprint == null ? "v-send-ephemeral" : ((ZString)fingerprint).str_view();
	self.port = DEFAULT_PORT;
	self.protocol = PROTOCOL_HTTPS;

	FileMeta[1] metas;
	metas[0] = {
		.id = "file-0".copy(LOCSEND_ALLOC),
		.file_name = name,
		.size = (ulong)data.len,
		.file_type = "application/octet-stream".copy(LOCSEND_ALLOC),
		.sha256 = sha256_hex_bytes(data, LOCSEND_ALLOC),
		.has_sha256 = true,
	};
	String pin_s = pin == null ? "" : ((ZString)pin).str_view();
	bool has_pin = pin_s.len > 0;
	PrepareResult? pr = client_prepare_upload(((ZString)base_url).str_view(), &self, metas[..], pin_s, has_pin);
	if (catch pr) { capi_set_error("prepare_upload failed"); return capi_dup_z(""); }
	defer pr.free();
	String token = pr.file_tokens.get("file-0") ?? "";
	String body = fmt_alloc(LOCSEND_ALLOC, "{\"sessionId\":\"%s\",\"fileId\":\"file-0\",\"token\":\"%s\",\"status\":%d}",
		json_escape(pr.session_id, LOCSEND_ALLOC), json_escape(token, LOCSEND_ALLOC), (int)pr.status);
	capi_clear_error();
	return capi_dup_z(body);
}

fn int locsend_client_upload_file(ZString base_url, ZString session_id, ZString file_id, ZString token, ZString file_path) @export("locsend_client_upload_file")
{
	if (base_url == null || session_id == null || file_id == null || token == null || file_path == null)
	{
		capi_set_error("null argument");
		return -1;
	}
	char[] data = read_file_bytes(((ZString)file_path).str_view(), LOCSEND_ALLOC) ?? {};
	if (data.ptr == null) { capi_set_error("read file failed"); return -2; }
	defer libc::free(data.ptr);
	long? st = client_upload(((ZString)base_url).str_view(), ((ZString)session_id).str_view(),
		((ZString)file_id).str_view(), ((ZString)token).str_view(), data);
	if (catch st) { capi_set_error("upload failed"); return -3; }
	capi_clear_error();
	return (int)st;
}

fn int locsend_client_cancel(ZString base_url, ZString session_id) @export("locsend_client_cancel")
{
	if (base_url == null || session_id == null) { capi_set_error("null argument"); return -1; }
	client_cancel(((ZString)base_url).str_view(), ((ZString)session_id).str_view());
	capi_clear_error();
	return 0;
}

fn int locsend_send_file(ZString host, int port, ZString file_path, ZString alias_name, ZString pin, bool https) @export("locsend_send_file")
{
	if (host == null || file_path == null) { capi_set_error("null argument"); return -1; }
	Config cfg = default_config();
	if (alias_name != null)
	{
		String a = ((ZString)alias_name).str_view();
		if (a.len > 0) cfg.alias_name = a.copy(LOCSEND_ALLOC);
	}
	cfg.https = https;
	Runtime rt;
	rt.init(cfg);
	rt.self_info = rt.build_self_info("v-send-ephemeral");
	String base = make_base_url(https ? PROTOCOL_HTTPS : PROTOCOL_HTTP, ((ZString)host).str_view(), port, LOCSEND_ALLOC);
	defer libc::free(base.ptr);
	String pin_s = pin == null ? "" : ((ZString)pin).str_view();
	bool has_pin = pin_s.len > 0;
	if (catch err = client_send_file(base, &rt.self_info, ((ZString)file_path).str_view(), pin_s, has_pin))
	{
		capi_set_error("send failed");
		rt.free();
		return -2;
	}
	rt.free();
	capi_clear_error();
	return 0;
}

fn int locsend_client_send_text(ZString base_url, ZString alias_name, ZString fingerprint,
	ZString text, ZString pin) @export("locsend_client_send_text")
{
	if (base_url == null || text == null) { capi_set_error("null argument"); return -1; }
	DeviceInfo self;
	String a = alias_name == null ? "" : ((ZString)alias_name).str_view();
	self.alias_name = a.len > 0 ? a : "v-send";
	self.version = PROTOCOL_VERSION;
	self.device_type = DeviceType.DESKTOP;
	String fp = fingerprint == null ? "" : ((ZString)fingerprint).str_view();
	self.fingerprint = fp.len > 0 ? fp : "v-send-ephemeral";
	self.port = DEFAULT_PORT;
	self.protocol = PROTOCOL_HTTPS;
	String pin_s = pin == null ? "" : ((ZString)pin).str_view();
	bool has_pin = pin_s.len > 0;
	long? st = client_send_text(((ZString)base_url).str_view(), &self,
		((ZString)text).str_view(), pin_s, has_pin);
	if (catch st) { capi_set_error("send_text failed"); return -2; }
	if (st < 200 || st >= 300) { capi_set_error("send_text failed"); return (int)st; }
	capi_clear_error();
	return 0;
}

fn ZString locsend_client_probe_protocol(ZString host, int port) @export("locsend_client_probe_protocol")
{
	if (host == null) { capi_set_error("null host"); return capi_dup_z(""); }
	String? proto = client_probe_protocol(((ZString)host).str_view(), port, LOCSEND_ALLOC);
	if (catch proto) { capi_set_error("probe failed"); return capi_dup_z(""); }
	capi_clear_error();
	return capi_dup_z(proto);
}

fn ZString locsend_client_prepare_download_json(ZString base_url, ZString session_id) @export("locsend_client_prepare_download_json")
{
	if (base_url == null) { capi_set_error("null base_url"); return capi_dup_z(""); }
	String sid = session_id == null ? "" : ((ZString)session_id).str_view();
	String? body = client_prepare_download(((ZString)base_url).str_view(), sid);
	if (catch body) { capi_set_error("prepare_download failed"); return capi_dup_z(""); }
	capi_clear_error();
	return capi_dup_z(body);
}

fn char* locsend_client_download_file(ZString base_url, ZString session_id, ZString file_id, usz* out_len) @export("locsend_client_download_file")
{
	if (out_len != null) *out_len = 0;
	if (base_url == null || session_id == null || file_id == null)
	{
		capi_set_error("null argument");
		return null;
	}
	char[]? data = client_download_file(((ZString)base_url).str_view(),
		((ZString)session_id).str_view(), ((ZString)file_id).str_view());
	if (catch data)
	{
		capi_set_error("download failed");
		return null;
	}
	char* out = (char*)libc::malloc(data.len + 1);
	if (out == null)
	{
		libc::free(data.ptr);
		capi_set_error("out of memory");
		return null;
	}
	if (data.len > 0) mem::copy(out, data.ptr, (sz)data.len);
	out[data.len] = 0;
	if (out_len != null) *out_len = data.len;
	libc::free(data.ptr);
	capi_clear_error();
	return out;
}

// ---- server ----

fn void* locsend_server_new(ZString alias_name, ZString device_model, ZString save_dir, int port,
	bool https, bool auto_accept, ZString pin, ZString cert_file, ZString key_file) @export("locsend_server_new")
{
	Config cfg = default_config();
	if (alias_name != null) { String a = ((ZString)alias_name).str_view(); if (a.len > 0) cfg.alias_name = a.copy(LOCSEND_ALLOC); }
	if (device_model != null) { String d = ((ZString)device_model).str_view(); if (d.len > 0) cfg.device_model = d.copy(LOCSEND_ALLOC); }
	if (save_dir != null) { String d = ((ZString)save_dir).str_view(); if (d.len > 0) cfg.save_dir = d.copy(LOCSEND_ALLOC); }
	if (port > 0 && port <= 65535) cfg.port = port;
	cfg.https = https;
	cfg.auto_accept = auto_accept;
	if (pin != null)
	{
		String p = ((ZString)pin).str_view();
		if (p.len > 0) { cfg.pin_code = p.copy(LOCSEND_ALLOC); cfg.has_pin = true; }
	}
	if (cert_file != null) { String v = ((ZString)cert_file).str_view(); if (v.len > 0) cfg.cert_file = v.copy(LOCSEND_ALLOC); }
	if (key_file != null) { String v = ((ZString)key_file).str_view(); if (v.len > 0) cfg.key_file = v.copy(LOCSEND_ALLOC); }
	Server* s = (Server*)libc::malloc(Server::size);
	if (s == null) { capi_set_error("oom"); return null; }
	*s = {};
	s.init(cfg);
	capi_clear_error();
	return (void*)s;
}

fn int locsend_server_prepare(void* handle) @export("locsend_server_prepare")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	Server* s = (Server*)handle;
	if (catch err = s.prepare()) { capi_set_error("prepare failed"); return -2; }
	capi_clear_error();
	return 0;
}

fn int locsend_server_listen(void* handle) @export("locsend_server_listen")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	Server* s = (Server*)handle;
	if (catch err = s.listen()) { capi_set_error("listen failed"); return -2; }
	capi_clear_error();
	return 0;
}

fn int locsend_server_accept_once(void* handle) @export("locsend_server_accept_once")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	Server* s = (Server*)handle;
	if (catch err = s.accept_once()) { capi_set_error("accept_once failed"); return -2; }
	capi_clear_error();
	return 0;
}

fn void locsend_server_close(void* handle) @export("locsend_server_close")
{
	if (handle == null) return;
	Server* s = (Server*)handle;
	(void)s.close();
}

fn void locsend_server_free(void* handle) @export("locsend_server_free")
{
	if (handle == null) return;
	Server* s = (Server*)handle;
	s.free();
	libc::free(s);
}

fn ZString locsend_server_fingerprint(void* handle) @export("locsend_server_fingerprint")
{
	if (handle == null) return capi_dup_z("");
	Server* s = (Server*)handle;
	return capi_dup_z(s.rt.self_info.fingerprint);
}

fn int locsend_server_port(void* handle) @export("locsend_server_port")
{
	if (handle == null) return -1;
	Server* s = (Server*)handle;
	return s.rt.config.port;
}

fn ZString locsend_server_alias(void* handle) @export("locsend_server_alias")
{
	if (handle == null) return capi_dup_z("");
	Server* s = (Server*)handle;
	return capi_dup_z(s.rt.config.alias_name);
}

fn ZString locsend_server_protocol(void* handle) @export("locsend_server_protocol")
{
	if (handle == null) return capi_dup_z("");
	Server* s = (Server*)handle;
	return capi_dup_z(s.rt.self_info.protocol);
}

fn ZString locsend_server_save_dir(void* handle) @export("locsend_server_save_dir")
{
	if (handle == null) return capi_dup_z("");
	Server* s = (Server*)handle;
	return capi_dup_z(s.rt.config.save_dir);
}

fn ZString locsend_server_info_json(void* handle) @export("locsend_server_info_json")
{
	if (handle == null) { capi_set_error("null handle"); return capi_dup_z(""); }
	Server* s = (Server*)handle;
	return capi_dup_z(device_info_to_json(&s.rt.self_info, LOCSEND_ALLOC));
}

// ---- discovery ----

fn void* locsend_discovery_new(void* server_handle) @export("locsend_discovery_new")
{
	// Discovery borrows Runtime* from a server handle.
	if (server_handle == null) { capi_set_error("null server handle"); return null; }
	Server* s = (Server*)server_handle;
	Discovery* d = (Discovery*)libc::malloc(Discovery::size);
	if (d == null) { capi_set_error("oom"); return null; }
	*d = {};
	d.init(&s.rt);
	capi_clear_error();
	return (void*)d;
}

fn int locsend_discovery_start(void* handle) @export("locsend_discovery_start")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	Discovery* d = (Discovery*)handle;
	if (catch err = d.start()) { capi_set_error("discovery start failed"); return -2; }
	capi_clear_error();
	return 0;
}

fn int locsend_discovery_announce(void* handle, bool announce) @export("locsend_discovery_announce")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	Discovery* d = (Discovery*)handle;
	if (catch err = d.announce(announce)) { capi_set_error("announce failed"); return -2; }
	capi_clear_error();
	return 0;
}

fn void locsend_discovery_poll_once(void* handle, long timeout_ms) @export("locsend_discovery_poll_once")
{
	if (handle == null) return;
	Discovery* d = (Discovery*)handle;
	d.poll_once(timeout_ms);
}

fn int locsend_discovery_respond(void* handle, ZString ip, ushort port) @export("locsend_discovery_respond")
{
	if (handle == null || ip == null) { capi_set_error("null argument"); return -1; }
	Discovery* d = (Discovery*)handle;
	if (catch err = d.respond(((ZString)ip).str_view(), port)) { capi_set_error("respond failed"); return -2; }
	capi_clear_error();
	return 0;
}

fn int locsend_discovery_peer_count(void* handle) @export("locsend_discovery_peer_count")
{
	if (handle == null) return 0;
	Discovery* d = (Discovery*)handle;
	if (d.rt == null) return 0;
	return (int)d.rt.peers.len();
}

fn ZString locsend_discovery_peers_json(void* handle) @export("locsend_discovery_peers_json")
{
	// Returns JSON array of peers: [{"alias","fingerprint","ip","port","protocol","deviceType"}, ...]
	if (handle == null) { capi_set_error("null handle"); return capi_dup_z("[]"); }
	Discovery* d = (Discovery*)handle;
	if (d.rt == null) { capi_clear_error(); return capi_dup_z("[]"); }
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, 256);
	defer ds.free();
	ds.append_char('[');
	bool first = true;
	d.rt.peers.@each(; String k, Peer p)
	{
		if (!first) ds.append_char(',');
		first = false;
		ds.append("{\"alias\":\"");
		String v_alias = json_escape(p.info.alias_name, LOCSEND_ALLOC);
		ds.append(v_alias);
		libc::free(v_alias.ptr);
		ds.append("\",\"fingerprint\":\"");
		String v_fp = json_escape(p.info.fingerprint, LOCSEND_ALLOC);
		ds.append(v_fp);
		libc::free(v_fp.ptr);
		ds.append("\",\"ip\":\"");
		String v_ip = json_escape(p.ip, LOCSEND_ALLOC);
		ds.append(v_ip);
		libc::free(v_ip.ptr);
		ds.append("\",\"port\":");
		ds.appendf("%d", p.info.port);
		ds.append(",\"protocol\":\"");
		String v_proto = json_escape(p.info.protocol, LOCSEND_ALLOC);
		ds.append(v_proto);
		libc::free(v_proto.ptr);
		ds.append("\",\"deviceType\":\"");
		String v_type = json_escape(device_type_name(p.info.device_type), LOCSEND_ALLOC);
		ds.append(v_type);
		libc::free(v_type.ptr);
		ds.append("\"}");
	};
	ds.append_char(']');
	capi_clear_error();
	return capi_dup_z(ds.str_view());
}

fn void locsend_discovery_close(void* handle) @export("locsend_discovery_close")
{
	if (handle == null) return;
	Discovery* d = (Discovery*)handle;
	d.close();
}

fn void locsend_discovery_free(void* handle) @export("locsend_discovery_free")
{
	if (handle == null) return;
	Discovery* d = (Discovery*)handle;
	libc::free(d);
}

// =====================================================================
// Extended comprehensive exports (remaining public C3 APIs)
// =====================================================================

fn void capi_append_jstr(DString* ds, String s)
{
	String e = json_escape(s, LOCSEND_ALLOC);
	defer libc::free(e.ptr);
	ds.append_char('"');
	ds.append(e);
	ds.append_char('"');
}

fn void capi_append_jbool(DString* ds, bool v)
{
	ds.append(v ? "true" : "false");
}

// ---- types/config ----

fn ZString locsend_default_config_json() @export("locsend_default_config_json")
{
	Config c = default_config();
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, 512);
	defer ds.free();
	ds.append("{");
	ds.append("\"alias\":"); capi_append_jstr(&ds, c.alias_name);
	ds.append(",\"deviceType\":"); capi_append_jstr(&ds, device_type_name(c.device_type));
	ds.append(",\"deviceModel\":"); capi_append_jstr(&ds, c.device_model);
	ds.appendf(",\"port\":%d,\"https\":", c.port); capi_append_jbool(&ds, c.https);
	ds.append(",\"certFile\":"); capi_append_jstr(&ds, c.cert_file);
	ds.append(",\"keyFile\":"); capi_append_jstr(&ds, c.key_file);
	ds.append(",\"saveDir\":"); capi_append_jstr(&ds, c.save_dir);
	ds.append(",\"autoAccept\":"); capi_append_jbool(&ds, c.auto_accept);
	ds.append(",\"pin\":"); capi_append_jstr(&ds, c.pin_code);
	ds.append(",\"hasPin\":"); capi_append_jbool(&ds, c.has_pin);
	ds.appendf(",\"approvalTimeoutMs\":%d,\"idleTimeoutMs\":%d,\"maxSessions\":%d}",
		(int)c.approval_timeout_ms, (int)c.idle_timeout_ms, (int)c.max_sessions);
	return capi_dup_z(ds.str_view());
}

fn ZString locsend_device_type_name(int type) @export("locsend_device_type_name")
{
	return capi_dup_z(device_type_name((DeviceType)type));
}

fn int locsend_device_type_parse(ZString name) @export("locsend_device_type_parse")
{
	String n = name == null ? "" : ((ZString)name).str_view();
	return (int)device_type_parse(n);
}

fn ZString locsend_protocol_name(bool https) @export("locsend_protocol_name")
{
	return capi_dup_z(protocol_name(https));
}

fn ZString locsend_lib_version() @export("locsend_lib_version")
{
	return capi_dup_z(version());
}

// ---- util: hex/file/query/json object ----

fn ZString locsend_bytes_to_hex(char* data, usz len) @export("locsend_bytes_to_hex")
{
	if (data == null) return capi_dup_z("");
	return capi_dup_z(bytes_to_hex(data[:len], LOCSEND_ALLOC));
}

fn char* locsend_read_file_bytes(ZString path, usz* out_len) @export("locsend_read_file_bytes")
{
	if (out_len != null) *out_len = 0;
	if (path == null) { capi_set_error("null path"); return null; }
	char[]? d = read_file_bytes(((ZString)path).str_view(), LOCSEND_ALLOC);
	if (catch d) { capi_set_error("read_file_bytes failed"); return null; }
	capi_clear_error();
	if (out_len != null) *out_len = d.len;
	return d.ptr;
}

fn int locsend_write_file_bytes(ZString path, char* data, usz len) @export("locsend_write_file_bytes")
{
	if (path == null || (data == null && len > 0)) { capi_set_error("null argument"); return -1; }
	char[] buf = data == null ? ((char[]){}) : data[:len];
	if (catch err = write_file_bytes(((ZString)path).str_view(), buf))
	{
		capi_set_error("write_file_bytes failed");
		return -2;
	}
	capi_clear_error();
	return 0;
}

fn void* locsend_json_parse(ZString body) @export("locsend_json_parse")
{
	if (body == null) { capi_set_error("null json"); return null; }
	Object*? o = json::parse(LOCSEND_ALLOC, ((ZString)body).str_view());
	if (catch o) { capi_set_error("invalid json"); return null; }
	capi_clear_error();
	return (void*)o;
}

fn void locsend_json_free(void* handle) @export("locsend_json_free")
{
	if (handle == null) return;
	((Object*)handle).free();
}

fn ZString locsend_obj_get_string(void* obj, ZString key) @export("locsend_obj_get_string")
{
	if (obj == null || key == null) return capi_dup_z("");
	String? v = obj_get_string((Object*)obj, ((ZString)key).str_view());
	return capi_dup_z(v ?? "");
}

fn long locsend_obj_get_long(void* obj, ZString key, long def) @export("locsend_obj_get_long")
{
	if (obj == null || key == null) return def;
	return obj_get_long((Object*)obj, ((ZString)key).str_view(), def);
}

fn bool locsend_obj_get_bool(void* obj, ZString key, bool def) @export("locsend_obj_get_bool")
{
	if (obj == null || key == null) return def;
	return obj_get_bool((Object*)obj, ((ZString)key).str_view(), def);
}

fn void* locsend_obj_get_object(void* obj, ZString key) @export("locsend_obj_get_object")
{
	if (obj == null || key == null) return null;
	return (void*)(obj_get_object((Object*)obj, ((ZString)key).str_view()) ?? null);
}

fn ZString locsend_json_stringify(void* obj) @export("locsend_json_stringify")
{
	if (obj == null) return capi_dup_z("null");
	String? s = object_to_json((Object*)obj, LOCSEND_ALLOC);
	if (catch s) return capi_dup_z("{}");
	defer libc::free(s.ptr);
	return capi_dup_z(s);
}

// ---- crypto: raw key/cert generation and ssl ctx ----

fn ZString locsend_generate_self_signed_cert(ZString cert_path, ZString key_path, ZString cn) @export("locsend_generate_self_signed_cert")
{
	if (cert_path == null || key_path == null) { capi_set_error("null path"); return capi_dup_z(""); }
	String cp = ((ZString)cert_path).str_view();
	String kp = ((ZString)key_path).str_view();
	String cn_s = cn == null ? "c3-locsend" : ((ZString)cn).str_view();
	OsslEvpPkey*? key = generate_rsa_key(2048);
	if (catch key) { capi_set_error("generate_rsa_key failed"); return capi_dup_z(""); }
	defer evp_pkey_free(key);
	OsslX509*? cert = generate_self_signed_cert(key, cn_s);
	if (catch cert) { capi_set_error("generate_self_signed_cert failed"); return capi_dup_z(""); }
	defer x509_free(cert);
	if (catch err = write_pem_key_cert(kp, cp, key, cert))
	{
		capi_set_error("write_pem_key_cert failed");
		return capi_dup_z("");
	}
	String? fp = cert_fingerprint_sha256_hex(cert, LOCSEND_ALLOC);
	if (catch fp) { capi_set_error("cert_fingerprint_sha256_hex failed"); return capi_dup_z(""); }
	defer libc::free(fp.ptr);
	capi_clear_error();
	return capi_dup_z(fp);
}

fn void* locsend_ssl_ctx_new(ZString cert_path, ZString key_path) @export("locsend_ssl_ctx_new")
{
	if (cert_path == null || key_path == null) { capi_set_error("null path"); return null; }
	OsslSslCtx*? ctx = make_server_ssl_ctx(((ZString)cert_path).str_view(), ((ZString)key_path).str_view());
	if (catch ctx) { capi_set_error("make_server_ssl_ctx failed"); return null; }
	capi_clear_error();
	return (void*)ctx;
}

fn void locsend_ssl_ctx_free(void* handle) @export("locsend_ssl_ctx_free")
{
	if (handle != null) ssl_ctx_free((OsslSslCtx*)handle);
}

// ---- json: LocalSend message constructors/parsers ----

fn ZString locsend_json_escape(ZString s) @export("locsend_json_escape")
{
	String v = s == null ? "" : ((ZString)s).str_view();
	String e = json_escape(v, LOCSEND_ALLOC);
	defer libc::free(e.ptr);
	return capi_dup_z(e);
}

fn ZString locsend_make_error_body(ZString message) @export("locsend_make_error_body")
{
	String m = message == null ? "" : ((ZString)message).str_view();
	String s = make_error_body(m, LOCSEND_ALLOC);
	defer libc::free(s.ptr);
	return capi_dup_z(s);
}

fn ZString locsend_make_multicast_body(ZString alias_name, ZString device_model, ZString device_type,
	ZString fingerprint, int port, ZString protocol, bool announce) @export("locsend_make_multicast_body")
{
	DeviceInfo info;
	info.alias_name = alias_name == null ? "c3-locsend" : ((ZString)alias_name).str_view();
	info.version = PROTOCOL_VERSION;
	if (device_model != null)
	{
		String dm = ((ZString)device_model).str_view();
		if (dm.len > 0) { info.device_model = dm; info.has_device_model = true; }
	}
	info.device_type = device_type_parse(device_type == null ? "desktop" : ((ZString)device_type).str_view());
	info.fingerprint = fingerprint == null ? "" : ((ZString)fingerprint).str_view();
	info.port = port > 0 ? port : DEFAULT_PORT;
	info.protocol = protocol == null ? PROTOCOL_HTTPS : ((ZString)protocol).str_view();
	info.download = false;
	String s = make_multicast_body(&info, announce, LOCSEND_ALLOC);
	defer libc::free(s.ptr);
	return capi_dup_z(s);
}

fn ZString locsend_parse_multicast_message(ZString body) @export("locsend_parse_multicast_message")
{
	if (body == null) return capi_dup_z("{\"valid\":false}");
	MulticastMessage msg = parse_multicast_message(((ZString)body).str_view(), LOCSEND_ALLOC);
	String palias = msg.info.alias_name;
	String fpt = msg.info.fingerprint;
	String model = msg.info.has_device_model ? msg.info.device_model : "";
	String proto = msg.info.protocol;
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, 512);
	defer ds.free();
	ds.append("{\"valid\":");
	capi_append_jbool(&ds, msg.valid);
	ds.append(",\"announce\":"); capi_append_jbool(&ds, msg.announce);
	ds.append(",\"alias\":"); capi_append_jstr(&ds, palias);
	ds.append(",\"deviceModel\":"); capi_append_jstr(&ds, model);
	ds.append(",\"deviceType\":"); capi_append_jstr(&ds, device_type_name(msg.info.device_type));
	ds.append(",\"fingerprint\":"); capi_append_jstr(&ds, fpt);
	ds.appendf(",\"port\":%d,\"protocol\":", msg.info.port);
	capi_append_jstr(&ds, proto);
	ds.append(",\"download\":"); capi_append_jbool(&ds, msg.info.download);
	ds.append_char('}');
	return capi_dup_z(ds.str_view());
}

fn ZString locsend_make_prepare_upload_body(ZString alias_name, ZString fingerprint,
	ZString file_id, ZString file_name, ulong file_size, ZString file_type, ZString sha256) @export("locsend_make_prepare_upload_body")
{
	DeviceInfo self;
	self.alias_name = alias_name == null ? "c3-locsend" : ((ZString)alias_name).str_view();
	self.version = PROTOCOL_VERSION;
	self.device_type = DeviceType.DESKTOP;
	self.fingerprint = fingerprint == null ? "" : ((ZString)fingerprint).str_view();
	self.port = DEFAULT_PORT;
	self.protocol = PROTOCOL_HTTPS;
	FileMeta[1] metas;
	metas[0] = {
		.id = file_id == null ? "file-0" : ((ZString)file_id).str_view(),
		.file_name = file_name == null ? "" : ((ZString)file_name).str_view(),
		.size = file_size,
		.file_type = file_type == null ? "application/octet-stream" : ((ZString)file_type).str_view(),
		.sha256 = sha256 == null ? "" : ((ZString)sha256).str_view(),
		.has_sha256 = sha256 != null && ((ZString)sha256).str_view().len > 0,
	};
	String s = make_prepare_upload_body(&self, metas[..], LOCSEND_ALLOC);
	defer libc::free(s.ptr);
	return capi_dup_z(s);
}

fn ZString locsend_make_prepare_upload_response(ZString session_id, ZString tokens_json) @export("locsend_make_prepare_upload_response")
{
	if (session_id == null) { capi_set_error("null session_id"); return capi_dup_z(""); }
	HashMap{String, String} tokens;
	tokens.init(LOCSEND_ALLOC);
	defer tokens.free();
	if (tokens_json != null)
	{
		Object*? o = json::parse(LOCSEND_ALLOC, ((ZString)tokens_json).str_view());
		if (try obj = o)
		{
			defer obj.free();
			obj.@each_entry(; String k, Object* v)
			{
				if (v.is_string()) tokens.set(k.copy(LOCSEND_ALLOC), v.s.copy(LOCSEND_ALLOC));
			};
		}
	}
	String s = make_prepare_upload_response(((ZString)session_id).str_view(), &tokens, LOCSEND_ALLOC);
	defer libc::free(s.ptr);
	return capi_dup_z(s);
}

fn ZString locsend_make_device_info_json_from_object(ZString body) @export("locsend_make_device_info_json_from_object")
{
	if (body == null) { capi_set_error("null json"); return capi_dup_z(""); }
	DeviceInfo? info = device_info_from_json(((ZString)body).str_view(), LOCSEND_ALLOC);
	if (catch info) { capi_set_error("invalid device info json"); return capi_dup_z(""); }
	String s = device_info_to_json(&info, LOCSEND_ALLOC);
	defer libc::free(s.ptr);
	capi_clear_error();
	return capi_dup_z(s);
}

// ---- client: generic http_request ----

fn int locsend_http_request(ZString method, ZString url, ZString content_type,
	char* body, usz body_len, ZString pin_code, bool has_pin, long timeout_ms,
	char** out_body, usz* out_len) @export("locsend_http_request")
{
	if (out_body != null) *out_body = null;
	if (out_len != null) *out_len = 0;
	if (method == null || url == null) { capi_set_error("null argument"); return -1; }
	String m = ((ZString)method).str_view();
	String u = ((ZString)url).str_view();
	String ct = content_type == null ? "" : ((ZString)content_type).str_view();
	char[] b = body == null ? ((char[]) {}) : body[:body_len];
	String pin = pin_code == null ? "" : ((ZString)pin_code).str_view();
	HttpResult? r = http_request(m, u, ct, b, pin, has_pin, timeout_ms);
	if (catch r) { capi_set_error("http_request failed"); return -1; }
	int status = (int)r.status;
	if (out_body != null)
	{
		*out_body = r.body.ptr;
		if (out_len != null) *out_len = r.body.len;
	}
	else
	{
		r.free();
	}
	capi_clear_error();
	return status;
}

// ---- server: accept callback bridge ----

alias CapiAcceptCb = fn bool(void* user_data, ZString session_id, ZString peer_alias, ZString files_json);

struct CapiAcceptCtx
{
	CapiAcceptCb cb;
	void* user_data;
}

fn bool capi_accept_trampoline(Session* session, DeviceInfo* peer, Object* files_obj, void* user_data)
{
	CapiAcceptCtx* ctx = (CapiAcceptCtx*)user_data;
	if (ctx == null || ctx.cb == null) return false;
	String? files_json = object_to_json(files_obj, LOCSEND_ALLOC);
	String fj_s = files_json ?? "{}";
	defer libc::free(fj_s.ptr);
	ZString sid = session.session_id.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)sid);
	ZString palias = peer.alias_name.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)palias);
	ZString fj = fj_s.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)fj);
	return ctx.cb(ctx.user_data, sid, palias, fj);
}

fn int locsend_server_set_accept_callback(void* handle, void* cb, void* user_data) @export("locsend_server_set_accept_callback")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	Server* s = (Server*)handle;
	if (s.capi_accept_ctx != null)
	{
		libc::free(s.capi_accept_ctx);
		s.capi_accept_ctx = null;
	}
	if (cb == null)
	{
		s.set_accept_callback((AcceptFn)null, null);
		capi_clear_error();
		return 0;
	}
	CapiAcceptCtx* ctx = (CapiAcceptCtx*)libc::malloc(CapiAcceptCtx::size);
	if (ctx == null) { capi_set_error("oom"); return -2; }
	*ctx = { .cb = (CapiAcceptCb)cb, .user_data = user_data };
	s.capi_accept_ctx = (void*)ctx;
	s.set_accept_callback(&capi_accept_trampoline, (void*)ctx);
	capi_clear_error();
	return 0;
}

// ---- discovery: run loop ----

fn void locsend_discovery_run_loop(void* handle) @export("locsend_discovery_run_loop")
{
	if (handle == null) return;
	(void)((Discovery*)handle).run_loop();
}

// ---- http: request parse / response build / status ----

fn ZString locsend_parse_http_request_json(char* data, usz len) @export("locsend_parse_http_request_json")
{
	if (data == null || len == 0) return capi_dup_z("{\"valid\":false}");
	HttpRequest? r = parse_http_request(data[:len], LOCSEND_ALLOC);
	if (catch r) return capi_dup_z("{\"valid\":false}");
	defer r.free();
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, 512);
	defer ds.free();
	ds.append("{\"valid\":true,\"method\":"); capi_append_jstr(&ds, r.method);
	ds.append(",\"path\":"); capi_append_jstr(&ds, r.path);
	ds.append(",\"rawTarget\":"); capi_append_jstr(&ds, r.raw_target);
	ds.append(",\"headers\":{");
	bool first = true;
	r.headers.@each(; String k, String v)
	{
		if (!first) ds.append_char(',');
		first = false;
		capi_append_jstr(&ds, k);
		ds.append_char(':');
		capi_append_jstr(&ds, v);
	};
	ds.append("},\"query\":{");
	first = true;
	r.query.@each(; String k, String v)
	{
		if (!first) ds.append_char(',');
		first = false;
		capi_append_jstr(&ds, k);
		ds.append_char(':');
		capi_append_jstr(&ds, v);
	};
	ds.append("},\"bodyText\":"); capi_append_jstr(&ds, r.body_text);
	ds.append_char('}');
	return capi_dup_z(ds.str_view());
}

fn ZString locsend_parse_query_json(ZString target) @export("locsend_parse_query_json")
{
	if (target == null) return capi_dup_z("{}");
	HashMap{String, String} q;
	q.init(LOCSEND_ALLOC);
	defer q.free();
	parse_query(((ZString)target).str_view(), &q);
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, 256);
	defer ds.free();
	ds.append_char('{');
	bool first = true;
	q.@each(; String k, String v)
	{
		if (!first) ds.append_char(',');
		first = false;
		capi_append_jstr(&ds, k);
		ds.append_char(':');
		capi_append_jstr(&ds, v);
	};
	ds.append_char('}');
	return capi_dup_z(ds.str_view());
}

fn ZString locsend_status_reason(ushort status) @export("locsend_status_reason")
{
	return capi_dup_z(status_reason(status));
}

fn char* locsend_build_http_response(ushort status, ZString content_type, char* body, usz body_len, usz* out_len) @export("locsend_build_http_response")
{
	if (out_len != null) *out_len = 0;
	String ct = content_type == null ? "" : ((ZString)content_type).str_view();
	char[] b = body == null ? ((char[]){}) : body[:body_len];
	char[] out = build_http_response(status, ct, b, LOCSEND_ALLOC);
	if (out_len != null) *out_len = out.len;
	return out.ptr;
}

// ---- net: low-level helpers ----

fn long locsend_parse_content_length(ZString headers) @export("locsend_parse_content_length")
{
	if (headers == null) return -1;
	return parse_content_length(((ZString)headers).str_view());
}

fn long locsend_find_header_end(char* data, usz len) @export("locsend_find_header_end")
{
	if (data == null) return -1;
	usz? p = find_header_end(data[:len]);
	if (catch p) return -1;
	return (long)p;
}

fn uint locsend_ipv4_u32_be(ZString ip) @export("locsend_ipv4_u32_be")
{
	if (ip == null) return 0;
	return ipv4_u32_be(((ZString)ip).str_view());
}

fn uint locsend_htonl_u32(uint x) @export("locsend_htonl_u32")
{
	return htonl_u32(x);
}

fn ushort locsend_htons_u16(ushort x) @export("locsend_htons_u16")
{
	return htons_u16(x);
}

fn void* locsend_udp_bind(ZString host, ushort port) @export("locsend_udp_bind")
{
	if (host == null) { capi_set_error("null host"); return null; }
	Socket? s = udp_bind(((ZString)host).str_view(), port);
	if (catch s) { capi_set_error("udp_bind failed"); return null; }
	Socket* out = (Socket*)libc::malloc(Socket::size);
	if (out == null) { (void)s.close(); capi_set_error("oom"); return null; }
	*out = s;
	capi_clear_error();
	return (void*)out;
}

fn void locsend_udp_free(void* handle) @export("locsend_udp_free")
{
	if (handle == null) return;
	(void)((Socket*)handle).close();
	libc::free(handle);
}

fn int locsend_udp_join_multicast(void* handle, ZString group_ip, ZString iface_ip) @export("locsend_udp_join_multicast")
{
	if (handle == null || group_ip == null) { capi_set_error("null argument"); return -1; }
	String iface = iface_ip == null ? "0.0.0.0" : ((ZString)iface_ip).str_view();
	if (catch err = udp_join_multicast((Socket*)handle, ((ZString)group_ip).str_view(), iface))
	{
		capi_set_error("udp_join_multicast failed");
		return -2;
	}
	capi_clear_error();
	return 0;
}

fn int locsend_udp_set_multicast_ttl(void* handle, int ttl) @export("locsend_udp_set_multicast_ttl")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	if (catch err = udp_set_multicast_ttl((Socket*)handle, ttl))
	{
		capi_set_error("udp_set_multicast_ttl failed");
		return -2;
	}
	capi_clear_error();
	return 0;
}

fn int locsend_udp_set_multicast_loop(void* handle, bool enabled) @export("locsend_udp_set_multicast_loop")
{
	if (handle == null) { capi_set_error("null handle"); return -1; }
	if (catch err = udp_set_multicast_loop((Socket*)handle, enabled))
	{
		capi_set_error("udp_set_multicast_loop failed");
		return -2;
	}
	capi_clear_error();
	return 0;
}

fn int locsend_udp_send_to(void* handle, ZString ip, ushort port, char* data, usz len) @export("locsend_udp_send_to")
{
	if (handle == null || ip == null) { capi_set_error("null argument"); return -1; }
	char[] b = data == null ? ((char[]) {}) : data[:len];
	if (catch err = udp_send_to((Socket*)handle, ((ZString)ip).str_view(), port, b))
	{
		capi_set_error("udp_send_to failed");
		return -2;
	}
	capi_clear_error();
	return 0;
}

fn long locsend_udp_recv_from(void* handle, char* buf, usz cap, char* out_ip, usz ip_cap, ushort* out_port) @export("locsend_udp_recv_from")
{
	if (handle == null || buf == null) { capi_set_error("null argument"); return -1; }
	String ip = "";
	ushort port = 0;
	usz? n = udp_recv_from((Socket*)handle, buf[:cap], &ip, &port);
	if (catch n) { capi_set_error("udp_recv_from failed"); return -2; }
	defer libc::free(ip.ptr);
	if (out_ip != null && ip_cap > 0)
	{
		usz cp = ip.len < ip_cap - 1 ? ip.len : ip_cap - 1;
		mem::copy(out_ip, ip.ptr, (sz)cp);
		out_ip[cp] = 0;
	}
	if (out_port != null) *out_port = port;
	capi_clear_error();
	return (long)n;
}
