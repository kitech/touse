module locsend;
import libc;

import std::collections::object;
import std::collections::map;
import std::core::mem;
import std::encoding::json;
import std::io;
import std::net::tcp;
import std::net::os;

struct Server
{
	Runtime rt;
	void* capi_accept_ctx; // Owned by capi.c3 when installed via locsend_server_set_accept_callback
}

fn void Server.init(&self, Config config)
{
	self.rt.init(config);
	self.capi_accept_ctx = null;
}

fn void Server.free(&self)
{
	self.rt.free();
	if (self.capi_accept_ctx != null)
	{
		libc::free(self.capi_accept_ctx);
		self.capi_accept_ctx = null;
	}
}

fn void Server.set_accept_callback(&self, AcceptFn cb, void* user_data)
{
	self.rt.accept_cb = cb;
	self.rt.accept_user_data = user_data;
}

fn void? Server.prepare(&self)
{
	if (self.rt.config.save_dir.len > 0) mkdir_p(self.rt.config.save_dir);
	String fingerprint;
	if (self.rt.config.https)
	{
		// HTTPS mode: fingerprint is SHA-256 hash of certificate (LocalSend spec).
		String cert_path = self.rt.config.cert_file;
		String key_path = self.rt.config.key_file;
		String cn = self.rt.config.alias_name;
		CertMaterial cm = ensure_self_signed_cert(cert_path, key_path, cn, LOCSEND_ALLOC)!;
		self.rt.cert_pem_path = cm.cert_path;
		self.rt.key_pem_path = cm.key_path;
		fingerprint = cm.fingerprint;
		self.rt.ssl_ctx = (void*)make_server_ssl_ctx(cert_path, key_path)!;
	}
	else
	{
		// HTTP mode: fingerprint is random string (LocalSend spec).
		fingerprint = random_hex(32, LOCSEND_ALLOC);
	}
	self.rt.self_info = self.rt.build_self_info(fingerprint);
}

fn void? Server.listen(&self)
{
	self.rt.tcp_sock = tcp::listen("0.0.0.0", self.rt.config.port, 128, REUSEADDR)!;
	self.rt.running = true;
	io::printfn("[locsend] listening on %s://0.0.0.0:%d fingerprint=%s",
		self.rt.self_info.protocol, self.rt.config.port, self.rt.self_info.fingerprint);
}

fn void? Server.close(&self)
{
	self.rt.running = false;
	(void)self.rt.tcp_sock.close();
	if (self.rt.ssl_ctx != null)
	{
		ssl_ctx_free((OsslSslCtx*)self.rt.ssl_ctx);
		self.rt.ssl_ctx = null;
	}
}

fn void? Server.accept_once(&self)
{
	TcpSocket client = tcp::accept(&self.rt.tcp_sock)!;
	char[1] peek;
	bool is_tls = false;
	sz pn = c_recvfrom(client.sock, &peek[0], 1, (CInt)os::MSG_PEEK, null, null);
	if (pn >= 1 && (char)peek[0] == 0x16 && self.rt.config.https && self.rt.ssl_ctx != null)
	{
		is_tls = true;
	}
	Conn conn;
	conn.is_tls = false;
	conn.sock = (Socket)client;
	conn.ssl = null;
	if (is_tls)
	{
		OsslSsl* ssl = ssl_new((OsslSslCtx*)self.rt.ssl_ctx);
		if (ssl == null)
		{
			conn.close();
			return CRYPTO_ERROR~;
		}
		ssl_set_fd(ssl, (OssInt)client.sock);
		if (ssl_accept(ssl) <= 0)
		{
			ssl_free(ssl);
			conn.close();
			return CRYPTO_ERROR~;
		}
		conn.is_tls = true;
		conn.ssl = ssl;
	}
	defer conn.close();
	self.handle_conn(&conn);
}

fn void Server.handle_conn(&self, Conn* conn)
{
	char[]? msg = conn.read_http_message(LOCSEND_ALLOC);
	if (catch msg) return;
	defer libc::free(msg.ptr);
	HttpRequest? req = parse_http_request(msg, LOCSEND_ALLOC);
	if (catch req) return;
	defer req.free();
	char[] resp = self.route(&req);
	defer libc::free(resp.ptr);
	(void)conn.write_all(resp);
}

fn char[] Server.route(&self, HttpRequest* req)
{
	String path = req.path;
	if (path.len > 1 && path[path.len - 1] == '/') path = path[:path.len - 1];

	if (req.method == "GET" && (path == "/api/localsend/v2/info" || path == "/api/localsend/v1/info" || path == "/info"))
	{
		String body = device_info_to_json(&self.rt.self_info, LOCSEND_ALLOC);
		return build_http_response_text(200, "application/json", body, LOCSEND_ALLOC);
	}
	if (req.method == "POST" && (path == "/api/localsend/v2/register" || path == "/api/localsend/v1/register" || path == "/register"))
	{
		return self.handle_register(req);
	}
	if (req.method == "POST" && path == "/api/localsend/v2/prepare-upload")
	{
		return self.handle_prepare_upload(req);
	}
	if (req.method == "POST" && path == "/api/localsend/v2/upload")
	{
		return self.handle_upload(req);
	}
	if (req.method == "POST" && path == "/api/localsend/v2/cancel")
	{
		return self.handle_cancel(req);
	}

	// TODO: reverse download endpoints (not implemented):
	// POST /api/localsend/v2/prepare-download
	// GET  /api/localsend/v2/download?sessionId=...&fileId=...
	return build_http_response_text(404, "application/json", "{\"message\":\"Not Found\"}", LOCSEND_ALLOC);
}

fn char[] Server.handle_register(&self, HttpRequest* req)
{
	DeviceInfo? info = device_info_from_json(req.body_text, LOCSEND_ALLOC);
	if (catch info)
	{
		return build_http_response_text(400, "application/json", make_error_body("invalid body", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	if (info.fingerprint.len == 0)
	{
		return build_http_response_text(400, "application/json", make_error_body("missing fingerprint", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	if (info.fingerprint == self.rt.self_info.fingerprint)
	{
		return build_http_response_text(200, "application/json", device_info_to_json(&self.rt.self_info, LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	Peer p;
	p.info = info;
	p.ip = "";
	p.last_seen_ms = now_ms();
	self.rt.peers.set(info.fingerprint, p);
	return build_http_response_text(200, "application/json", device_info_to_json(&self.rt.self_info, LOCSEND_ALLOC), LOCSEND_ALLOC);
}

fn char[] Server.handle_prepare_upload(&self, HttpRequest* req)
{
	if (self.rt.config.has_pin)
	{
		String got = req.query_value("pin") ?? "";
		if (got != self.rt.config.pin_code)
		{
			return build_http_response_text(401, "application/json", make_error_body("PIN required/invalid", LOCSEND_ALLOC), LOCSEND_ALLOC);
		}
	}

	Object*? root = json::parse(LOCSEND_ALLOC, req.body_text);
	if (catch root)
	{
		return build_http_response_text(400, "application/json", make_error_body("invalid json", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	defer root.free();

	DeviceInfo peer;
	if (try info_obj = obj_get_object(root, "info"))
	{
		peer = device_info_from_object(info_obj, LOCSEND_ALLOC) ?? peer;
	}
	Object* files_obj = obj_get_object(root, "files") ?? null;
	if (files_obj == null || files_obj.len() == 0)
	{
		return build_http_response_text(400, "application/json", make_error_body("files required", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	if ((usz)files_obj.len() > MAX_FILES)
	{
		return build_http_response_text(429, "application/json", make_error_body("too many files", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}

	if ((usz)self.rt.sessions.len() >= self.rt.config.max_sessions)
	{
		return build_http_response_text(429, "application/json", make_error_body("too many sessions", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}

	Session s;
	s.session_id = random_hex(16, LOCSEND_ALLOC);
	s.created_ms = now_ms();
	s.last_active_ms = s.created_ms;
	s.accepted = self.rt.config.auto_accept;
	s.files.init(LOCSEND_ALLOC);
	s.tokens.init(LOCSEND_ALLOC);
	s.done_files.init(LOCSEND_ALLOC);

	files_obj.@each_entry(; String key, Object* val)
	{
		FileMeta? fm = file_meta_from_object(key, val, LOCSEND_ALLOC);
		if (try fm)
		{
			fm.file_name = sanitize_filename(fm.file_name, LOCSEND_ALLOC);
			s.total_bytes += fm.size;
			String token = random_hex(16, LOCSEND_ALLOC);
			s.files.set(fm.id, fm);
			s.tokens.set(fm.id, token);
		}
	};

	bool accepted = s.accepted;
	if (!accepted && self.rt.accept_cb != null)
	{
		accepted = self.rt.accept_cb(&s, &peer, files_obj, self.rt.accept_user_data);
	}
	if (!accepted)
	{
		s.files.free();
		s.tokens.free();
		s.done_files.free();
		return build_http_response_text(403, "application/json", make_error_body("rejected", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	s.accepted = true;
	self.rt.sessions.set(s.session_id, s);
	String body = make_prepare_upload_response(s.session_id, &s.tokens, LOCSEND_ALLOC);
	return build_http_response_text(200, "application/json", body, LOCSEND_ALLOC);
}

fn char[] Server.handle_upload(&self, HttpRequest* req)
{
	String session_id = req.query_value("sessionId") ?? "";
	String file_id = req.query_value("fileId") ?? "";
	String token = req.query_value("token") ?? "";
	if (session_id.len == 0 || file_id.len == 0 || token.len == 0)
	{
		return build_http_response_text(400, "application/json", make_error_body("missing params", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}

	Session* sp = self.rt.sessions.get_ref(session_id) ?? null;
	if (sp == null)
	{
		return build_http_response_text(404, "application/json", make_error_body("session not found", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	if (sp.canceled)
	{
		return build_http_response_text(410, "application/json", make_error_body("canceled", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	String? expected = sp.tokens.get(file_id);
	if (catch expected)
	{
		return build_http_response_text(404, "application/json", make_error_body("file not found", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	if (expected != token)
	{
		return build_http_response_text(403, "application/json", make_error_body("invalid token", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	FileMeta* fm = sp.files.get_ref(file_id) ?? null;
	if (fm == null)
	{
		return build_http_response_text(404, "application/json", make_error_body("file meta not found", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}

	String staging_dir = fmt_alloc(LOCSEND_ALLOC, "%s/.localsend/%s", self.rt.config.save_dir, session_id);
	mkdir_p(self.rt.config.save_dir);
	mkdir_p(staging_dir);
	String part_path = fmt_alloc(LOCSEND_ALLOC, "%s/%s.part", staging_dir, file_id);
	if (catch err = write_file_bytes(part_path, req.body))
	{
		return build_http_response_text(500, "application/json", make_error_body("write failed", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}

	if (fm.has_sha256 && fm.sha256.len > 0)
	{
		String? got_sha = sha256_hex_file(part_path, LOCSEND_ALLOC);
		if (catch got_sha)
		{
			remove_path(part_path);
			return build_http_response_text(500, "application/json", make_error_body("sha256 failed", LOCSEND_ALLOC), LOCSEND_ALLOC);
		}
		String expected_sha = fm.sha256.to_lower_copy(LOCSEND_ALLOC);
		defer libc::free(expected_sha.ptr);
		if (got_sha != expected_sha)
		{
			remove_path(part_path);
			return build_http_response_text(422, "application/json", make_error_body("sha256 mismatch", LOCSEND_ALLOC), LOCSEND_ALLOC);
		}
	}

	String safe_name = sanitize_filename(fm.file_name, LOCSEND_ALLOC);
	String final_path = unique_path(fmt_alloc(LOCSEND_ALLOC, "%s/%s", self.rt.config.save_dir, safe_name), LOCSEND_ALLOC);
	if (!rename_path(part_path, final_path))
	{
		char[]? data = read_file_bytes(part_path, LOCSEND_ALLOC);
		if (catch data)
		{
			return build_http_response_text(500, "application/json", make_error_body("move failed", LOCSEND_ALLOC), LOCSEND_ALLOC);
		}
		defer libc::free(data.ptr);
		if (catch write_err = write_file_bytes(final_path, data))
		{
			return build_http_response_text(500, "application/json", make_error_body("move failed", LOCSEND_ALLOC), LOCSEND_ALLOC);
		}
		remove_path(part_path);
	}

	sp.done_files.set(file_id, true);
	sp.done_bytes += (ulong)req.body.len;
	sp.last_active_ms = now_ms();
	if (sp.done_files.len() >= sp.files.len()) sp.finished = true;
	return build_http_response_text(200, "application/json", "{\"ok\":true}", LOCSEND_ALLOC);
}

fn char[] Server.handle_cancel(&self, HttpRequest* req)
{
	String session_id = req.query_value("sessionId") ?? "";
	if (session_id.len == 0)
	{
		return build_http_response_text(400, "application/json", make_error_body("missing sessionId", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	Session* sp = self.rt.sessions.get_ref(session_id) ?? null;
	if (sp == null)
	{
		return build_http_response_text(404, "application/json", make_error_body("session not found", LOCSEND_ALLOC), LOCSEND_ALLOC);
	}
	sp.canceled = true;
	sp.last_active_ms = now_ms();
	return build_http_response_text(200, "application/json", "{\"ok\":true}", LOCSEND_ALLOC);
}
