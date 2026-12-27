module locsend;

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
	if (self.body.ptr != null) mem::free(self.body.ptr);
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
		char* nd = (char*)mem::realloc(b.data, (sz)newcap);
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
		ZString zurl = ((String)du.str_view()).zstr_tcopy();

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
			headers = curl::slist_append(headers, ((String)dh.str_view()).zstr_tcopy());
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
			(void)curl::easy_setopt(c, curl::CurlOption.CUSTOMREQUEST, method.zstr_tcopy());
			if (body.len > 0)
			{
				(void)curl::easy_setopt(c, curl::CurlOption.POSTFIELDS, body.ptr);
				(void)curl::easy_setopt(c, curl::CurlOption.POSTFIELDSIZE, (long)body.len);
			}
		}

		CurlResult res = curl::easy_perform(c);
		if (res != CurlResult.OK)
		{
			if (buf.data != null) mem::free(buf.data);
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

fn String make_base_url(String protocol, String host, int port, Allocator allocator = mem)
{
	return string::format(allocator, "%s://%s:%d", protocol, host, port);
}

fn DeviceInfo? client_info(String base_url, Allocator allocator = mem)
{
	String url = string::tformat("%s/api/localsend/v2/info", base_url);
	HttpResult r = http_request("GET", url, "", {}, "", false, 3000)!;
	defer r.free();
	if (r.status < 200 || r.status >= 300) return PROTO_ERROR~;
	return device_info_from_json(r.body_text, allocator);
}

fn bool client_register(String base_url, DeviceInfo* self)
{
	String url = string::tformat("%s/api/localsend/v2/register", base_url);
	String body = device_info_to_json(self, tmem);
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
	String url = string::tformat("%s/api/localsend/v2/prepare-upload", base_url);
	String body = make_prepare_upload_body(self, files, tmem);
	HttpResult r = http_request("POST", url, "application/json", (char[])body, pin_code, has_pin, 10000)!;
	defer r.free();

	PrepareResult pr;
	pr.status = r.status;
	pr.file_tokens.init(mem);
	if (r.status < 200 || r.status >= 300) return pr;

	Object*? root = json::tparse(r.body_text);
	if (catch root) return pr;
	defer root.free();
	pr.session_id = (obj_get_string(root, "sessionId") ?? "").copy(mem);
	if (try fmap = obj_get_object(root, "files"))
	{
		fmap.@each_entry(; String key, Object* val)
		{
			if (val.is_string()) pr.file_tokens.set(key.copy(mem), val.s.copy(mem));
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
	String url = string::tformat("%s/api/localsend/v2/cancel?sessionId=%s", base_url, encode_query_value(session_id, tmem));
	HttpResult r = http_request("POST", url, "", {}, "", false, 3000) ?? (HttpResult){};
	r.free();
}

fn void? client_send_file(String base_url, DeviceInfo* self, String file_path,
	String pin_code = "", bool has_pin = false)
{
	char[] data = read_file_bytes(file_path, mem)!;
	defer mem::free(data.ptr);

	String name = file_path;
	if (try p = file_path.rindex_of_char('/')) name = file_path[(usz)p + 1..];
	name = sanitize_filename(name, mem);

	FileMeta[1] metas;
	metas[0] = {
		.id = "file-0".copy(mem),
		.file_name = name,
		.size = (ulong)data.len,
		.file_type = "application/octet-stream".copy(mem),
		.sha256 = sha256_hex_bytes(data, mem),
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
