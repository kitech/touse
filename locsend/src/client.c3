module locsend;
import libc;

import std::collections::object;
import std::collections::map;
import std::core::mem;
import std::encoding::json;
import std::io;
import curl;

struct HttpResult
{
	long status;
	char[] body;
	String body_text;
}

fn void HttpResult.free(&self)
{
	if (self.body.ptr != null) libc::free(self.body.ptr);
	self.body = {};
	self.body_text = "";
}

struct CurlBuf
{
	char* data;
	usz len;
	usz cap;
}

fn usz curl_write_cb(char* ptr, usz size, usz nmemb, void* userdata)
{
	usz n = size * nmemb;
	CurlBuf* b = (CurlBuf*)userdata;
	if (b.cap < b.len + n + 1)
	{
		usz newcap = (b.cap == 0) ? 4096 : b.cap * 2;
		while (newcap < b.len + n + 1) newcap *= 2;
		char* nd = (char*)libc::realloc(b.data, (sz)newcap);
		b.data = nd;
		b.cap = newcap;
	}
	mem::copy(b.data + b.len, ptr, (sz)n);
	b.len += n;
	b.data[b.len] = 0;
	return n;
}

fn HttpResult? http_request(String method, String url, String content_type, char[] body,
	String pin_code = "", bool has_pin = false, long timeout_ms = 5000)
{
	Curl* c = curl::easy_init();
	if (c == null) return CURL_ERROR~;
	defer curl::easy_cleanup(c);

	CurlBuf buf = {};
	@stack_mem(512; Allocator smem)
	{
		DString du = dstring::new_with_capacity(smem, url.len + 64);
		du.append(url);
		if (has_pin && pin_code.len > 0)
		{
			if (url.contains("?")) { du.append("&pin="); } else { du.append("?pin="); }
			du.append(encode_query_value(pin_code, smem));
		}
		ZString zurl = ((String)du.str_view()).zstr_copy(LOCSEND_ALLOC);
		defer libc::free((void*)zurl);

		(void)curl::easy_setopt(c, curl::CurlOption.URL, zurl);
		(void)curl::easy_setopt(c, curl::CurlOption.FOLLOWLOCATION, (long)1);
		(void)curl::easy_setopt(c, curl::CurlOption.TIMEOUT_MS, timeout_ms);
		(void)curl::easy_setopt(c, curl::CurlOption.CONNECTTIMEOUT_MS, timeout_ms);
		(void)curl::easy_setopt(c, curl::CurlOption.WRITEFUNCTION, &curl_write_cb);
		(void)curl::easy_setopt(c, curl::CurlOption.WRITEDATA, &buf);
		// Accept self-signed certs for LocalSend interop.
		(void)curl::easy_setopt(c, curl::CurlOption.SSL_VERIFYPEER, (long)0);
		(void)curl::easy_setopt(c, curl::CurlOption.SSL_VERIFYHOST, (long)0);

		curl::CurlSlist* headers = null;
		defer if (headers != null) curl::slist_free_all(headers);
		if (content_type.len > 0)
		{
			DString dh = dstring::new_with_capacity(smem, 64);
			dh.append("Content-Type: ");
			dh.append(content_type);
			ZString zct = ((String)dh.str_view()).zstr_copy(LOCSEND_ALLOC);
			headers = curl::slist_append(headers, zct);
			libc::free((void*)zct);
		}
		if (headers != null) (void)curl::easy_setopt(c, curl::CurlOption.HTTPHEADER, headers);

		if (method == "POST")
		{
			(void)curl::easy_setopt(c, curl::CurlOption.POST, (long)1);
			(void)curl::easy_setopt(c, curl::CurlOption.POSTFIELDS, body.ptr);
			(void)curl::easy_setopt(c, curl::CurlOption.POSTFIELDSIZE, (long)body.len);
		}
		else if (method != "GET")
		{
			ZString zmethod = method.zstr_copy(LOCSEND_ALLOC);
			defer libc::free((void*)zmethod);
			(void)curl::easy_setopt(c, curl::CurlOption.CUSTOMREQUEST, zmethod);
			if (body.len > 0)
			{
				(void)curl::easy_setopt(c, curl::CurlOption.POSTFIELDS, body.ptr);
				(void)curl::easy_setopt(c, curl::CurlOption.POSTFIELDSIZE, (long)body.len);
			}
		}

		CurlResult res = curl::easy_perform(c);
		if (res != CurlResult.OK)
		{
			if (buf.data != null) libc::free(buf.data);
			return CURL_ERROR~;
		}
		CLong status = 0;
		(void)curl::easy_getinfo(c, curl::CurlInfoType.RESPONSE_CODE, &status);
		HttpResult r;
		r.status = (long)status;
		r.body = (buf.data == null) ? ((char[]) "") : buf.data[:buf.len];
		r.body_text = (buf.data == null) ? "" : (String)buf.data[:buf.len];
		return r;
	};
}

fn String make_base_url(String protocol, String host, int port, Allocator allocator = LOCSEND_ALLOC)
{
	return fmt_alloc(allocator, "%s://%s:%d", protocol, host, port);
}

fn DeviceInfo? client_info(String base_url, Allocator allocator = LOCSEND_ALLOC)
{
	String url = fmt_alloc(LOCSEND_ALLOC, "%s/api/localsend/v2/info", base_url);
	defer libc::free(url.ptr);
	HttpResult r = http_request("GET", url, "", {}, "", false, 3000)!;
	defer r.free();
	if (r.status < 200 || r.status >= 300) return PROTO_ERROR~;
	return device_info_from_json(r.body_text, allocator);
}

fn bool client_register(String base_url, DeviceInfo* self)
{
	String url = fmt_alloc(LOCSEND_ALLOC, "%s/api/localsend/v2/register", base_url);
	defer libc::free(url.ptr);
	String body = device_info_to_json(self, LOCSEND_ALLOC);
	defer libc::free(body.ptr);
	HttpResult r = http_request("POST", url, "application/json", (char[])body, "", false, 3000) ?? (HttpResult){};
	bool ok = r.status >= 200 && r.status < 300;
	r.free();
	return ok;
}

struct PrepareResult
{
	String session_id;
	HashMap{String, String} file_tokens;
	long status;
}

fn void PrepareResult.free(&self)
{
	self.file_tokens.free();
}

fn PrepareResult? client_prepare_upload(String base_url, DeviceInfo* self, FileMeta[] files,
	String pin_code = "", bool has_pin = false)
{
	String url = fmt_alloc(LOCSEND_ALLOC, "%s/api/localsend/v2/prepare-upload", base_url);
	defer libc::free(url.ptr);
	String body = make_prepare_upload_body(self, files, LOCSEND_ALLOC);
	defer libc::free(body.ptr);
	HttpResult r = http_request("POST", url, "application/json", (char[])body, pin_code, has_pin, 10000)!;
	defer r.free();

	PrepareResult pr;
	pr.status = r.status;
	pr.file_tokens.init(LOCSEND_ALLOC);
	if (r.status < 200 || r.status >= 300) return pr;

	Object*? root = json::parse(LOCSEND_ALLOC, r.body_text);
	if (catch root) return pr;
	defer root.free();
	pr.session_id = (obj_get_string(root, "sessionId") ?? "").copy(LOCSEND_ALLOC);
	if (try fmap = obj_get_object(root, "files"))
	{
		fmap.@each_entry(; String key, Object* val)
		{
			if (val.is_string()) pr.file_tokens.set(key.copy(LOCSEND_ALLOC), val.s.copy(LOCSEND_ALLOC));
		};
	}
	return pr;
}

fn long? client_upload(String base_url, String session_id, String file_id, String token, char[] data)
{
	@stack_mem(512; Allocator smem)
	{
		DString ds = dstring::new_with_capacity(smem, base_url.len + 128);
		ds.append(base_url);
		ds.append("/api/localsend/v2/upload?sessionId=");
		ds.append(encode_query_value(session_id, smem));
		ds.append("&fileId=");
		ds.append(encode_query_value(file_id, smem));
		ds.append("&token=");
		ds.append(encode_query_value(token, smem));
		HttpResult r = http_request("POST", ds.str_view(), "application/octet-stream", data, "", false, 60000)!;
		long st = r.status;
		r.free();
		return st;
	};
}

fn void client_cancel(String base_url, String session_id)
{
	String q = encode_query_value(session_id, LOCSEND_ALLOC);
	defer libc::free(q.ptr);
	String url = fmt_alloc(LOCSEND_ALLOC, "%s/api/localsend/v2/cancel?sessionId=%s", base_url, q);
	defer libc::free(url.ptr);
	HttpResult r = http_request("POST", url, "", {}, "", false, 3000) ?? (HttpResult){};
	r.free();
}

fn void? client_send_file(String base_url, DeviceInfo* self, String file_path,
	String pin_code = "", bool has_pin = false)
{
	char[] data = read_file_bytes(file_path, LOCSEND_ALLOC)!;
	defer libc::free(data.ptr);

	String name = file_path;
	if (try p = file_path.rindex_of_char('/')) name = file_path[(usz)p + 1..];
	name = sanitize_filename(name, LOCSEND_ALLOC);

	FileMeta[1] metas;
	metas[0] = {
		.id = "file-0".copy(LOCSEND_ALLOC),
		.file_name = name,
		.size = (ulong)data.len,
		.file_type = "application/octet-stream".copy(LOCSEND_ALLOC),
		.sha256 = sha256_hex_bytes(data, LOCSEND_ALLOC),
		.has_sha256 = true,
	};

	PrepareResult pr = client_prepare_upload(base_url, self, metas[..], pin_code, has_pin)!;
	defer pr.free();
	if (pr.status != 200)
	{
		io::printfn("[locsend] prepare-upload failed: status=%d", (int)pr.status);
		return PROTO_ERROR~;
	}
	String token = pr.file_tokens.get("file-0") ?? "";
	if (token.len == 0)
	{
		io::printn("[locsend] no token returned for file-0");
		return PROTO_ERROR~;
	}
	long st = client_upload(base_url, pr.session_id, "file-0", token, data)!;
	if (st < 200 || st >= 300)
	{
		io::printfn("[locsend] upload failed: status=%d", (int)st);
		return PROTO_ERROR~;
	}
	io::printfn("[locsend] sent %s (%d bytes)", name, (int)data.len);
}

fn long? client_send_text(String base_url, DeviceInfo* self, String text,
	String pin_code = "", bool has_pin = false)
{
	FileMeta[1] metas;
	metas[0] = {
		.id = "file-0".copy(LOCSEND_ALLOC),
		.file_name = "message.txt".copy(LOCSEND_ALLOC),
		.size = (ulong)text.len,
		.file_type = "text/plain".copy(LOCSEND_ALLOC),
		.sha256 = sha256_hex_bytes((char[])text, LOCSEND_ALLOC),
		.has_sha256 = true,
		.preview = text.copy(LOCSEND_ALLOC),
		.has_preview = true,
	};

	PrepareResult pr = client_prepare_upload(base_url, self, metas[..], pin_code, has_pin)!;
	defer pr.free();
	if (pr.status == 204) return 204;
	if (pr.status != 200) return pr.status;
	String token = pr.file_tokens.get("file-0") ?? "";
	if (token.len == 0) return PROTO_ERROR~;
	return client_upload(base_url, pr.session_id, "file-0", token, (char[])text)!;
}

fn String? client_probe_protocol(String host, int port, Allocator allocator = LOCSEND_ALLOC)
{
	String https_base = make_base_url(PROTOCOL_HTTPS, host, port, allocator);
	defer libc::free(https_base.ptr);
	if (try info = client_info(https_base, allocator))
	{
		return PROTOCOL_HTTPS.copy(allocator);
	}
	String http_base = make_base_url(PROTOCOL_HTTP, host, port, allocator);
	defer libc::free(http_base.ptr);
	if (try info = client_info(http_base, allocator))
	{
		return PROTOCOL_HTTP.copy(allocator);
	}
	return PROTO_ERROR~;
}

fn String? client_prepare_download(String base_url, String session_id = "")
{
	String url;
	if (session_id.len > 0)
	{
		String q = encode_query_value(session_id, LOCSEND_ALLOC);
		defer libc::free(q.ptr);
		url = fmt_alloc(LOCSEND_ALLOC, "%s/api/localsend/v2/prepare-download?sessionId=%s", base_url, q);
	}
	else
	{
		url = fmt_alloc(LOCSEND_ALLOC, "%s/api/localsend/v2/prepare-download", base_url);
	}
	defer libc::free(url.ptr);
	HttpResult r = http_request("POST", url, "", {}, "", false, 10000)!;
	defer r.free();
	if (r.status < 200 || r.status >= 300) return PROTO_ERROR~;
	return r.body_text.copy(LOCSEND_ALLOC);
}

fn char[]? client_download_file(String base_url, String session_id, String file_id)
{
	String sid = encode_query_value(session_id, LOCSEND_ALLOC);
	defer libc::free(sid.ptr);
	String fid = encode_query_value(file_id, LOCSEND_ALLOC);
	defer libc::free(fid.ptr);
	String url = fmt_alloc(LOCSEND_ALLOC, "%s/api/localsend/v2/download?sessionId=%s&fileId=%s",
		base_url, sid, fid);
	defer libc::free(url.ptr);
	HttpResult r = http_request("GET", url, "", {}, "", false, 300000)!;
	if (r.status < 200 || r.status >= 300)
	{
		r.free();
		return PROTO_ERROR~;
	}
	char[] out = r.body;
	r.body = {};
	r.body_text = "";
	return out;
}
