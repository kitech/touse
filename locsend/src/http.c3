module locsend;
import libc;

import std::collections::map;
import std::core::mem;

struct HttpRequest
{
	String method;
	String path;
	String raw_target;
	HashMap{String, String} headers;
	HashMap{String, String} query;
	char[] body;
	String body_text;
}

fn void HttpRequest.free(&self)
{
	self.headers.free();
	self.query.free();
}

fn String? HttpRequest.header(&self, String name)
{
	return self.headers.get(name);
}

fn String? HttpRequest.query_value(&self, String name)
{
	return self.query.get(name);
}

fn void parse_query_pair(String part, HashMap{String, String}* out)
{
	if (part.len == 0) return;
	String key = part;
	String val = "";
	if (try eq_idx = part.index_of_char('='))
	{
		usz eq = (usz)eq_idx;
		key = part[:eq];
		val = part[eq + 1..];
	}
	key = decode_query_value(key, LOCSEND_ALLOC) ?? key.copy(LOCSEND_ALLOC);
	val = decode_query_value(val, LOCSEND_ALLOC) ?? val.copy(LOCSEND_ALLOC);
	out.set(key, val);
}

fn void parse_query(String target, HashMap{String, String}* out)
{
	usz qpos;
	if (try q = target.index_of_char('?')) { qpos = (usz)q; } else { return; }
	String qs = target[(qpos + 1)..];
	if (qs.len == 0) return;
	usz start = 0;
	for (usz i = 0; i < qs.len; i++)
	{
		if (qs[i] == '&')
		{
			parse_query_pair(qs[start:i - start], out);
			start = i + 1;
		}
	}
	parse_query_pair(qs[start..], out);
}

fn HttpRequest? parse_http_request(char[] data, Allocator allocator = LOCSEND_ALLOC)
{
	String s = (String)data;
	usz hdr_end;
	if (try he = s.index_of("\r\n\r\n")) { hdr_end = (usz)he; } else { return PROTO_ERROR~; }
	String head = s[:hdr_end];
	String body = s[hdr_end + 4..];

	HttpRequest req;
	req.headers.init(LOCSEND_ALLOC);
	req.query.init(LOCSEND_ALLOC);
	req.body = body;
	req.body_text = body;

	usz line_end_pos = head.len;
	if (try le = head.index_of("\r\n")) line_end_pos = (usz)le;
	String line = head[:line_end_pos];

	usz sp1;
	if (try s1 = line.index_of_char(' ')) { sp1 = (usz)s1; } else { return PROTO_ERROR~; }
	usz sp2rel;
	if (try s2 = line[sp1 + 1..].index_of_char(' ')) { sp2rel = (usz)s2; } else { return PROTO_ERROR~; }
	usz sp2 = sp1 + 1 + sp2rel;

	req.method = line[:sp1].copy(allocator);
	req.raw_target = line[sp1 + 1:sp2rel].copy(allocator);
	String target = req.raw_target;
	if (try qidx = target.index_of_char('?'))
	{
		usz q = (usz)qidx;
		req.path = target[:q].copy(allocator);
	}
	else
	{
		req.path = target.copy(allocator);
	}
	parse_query(target, &req.query);

	String rest = head[line_end_pos..];
	if (rest.starts_with("\r\n")) rest = rest[2..];
	while (rest.len > 0)
	{
		String hline = rest;
		if (try nl = rest.index_of("\r\n"))
		{
			usz nli = (usz)nl;
			hline = rest[:nli];
			rest = rest[nli + 2..];
		}
		else
		{
			rest = "";
		}
		if (hline.len == 0) break;
		if (try colon_idx = hline.index_of_char(':'))
		{
			usz colon = (usz)colon_idx;
			String k = hline[:colon].trim().to_lower_copy(allocator);
			String v = hline[colon + 1..].trim().copy(allocator);
			req.headers.set(k, v);
		}
	}
	return req;
}

fn String status_reason(ushort status)
{
	switch (status)
	{
		case 200: return "OK";
		case 204: return "No Content";
		case 400: return "Bad Request";
		case 401: return "Unauthorized";
		case 403: return "Forbidden";
		case 404: return "Not Found";
		case 405: return "Method Not Allowed";
		case 409: return "Conflict";
		case 410: return "Gone";
		case 413: return "Payload Too Large";
		case 415: return "Unsupported Media Type";
		case 429: return "Too Many Requests";
		case 500: return "Internal Server Error";
		default: return "OK";
	}
}

fn char[] build_http_response(ushort status, String content_type, char[] body, Allocator allocator = LOCSEND_ALLOC)
{
	String reason = status_reason(status);
	@stack_mem(256; Allocator smem)
	{
		DString ds = dstring::new_with_capacity(smem, 256 + body.len);
		ds.appendf("HTTP/1.1 %d %s\r\n", (int)status, reason);
		ds.appendf("Content-Type: %s\r\n", content_type);
		ds.appendf("Content-Length: %d\r\n", (int)body.len);
		ds.append("Connection: close\r\n");
		ds.append("Access-Control-Allow-Origin: *\r\n");
		ds.append("\r\n");
		usz head_len = (usz)ds.len();
		char* out = (char*)libc::malloc((sz)(head_len + body.len));
		mem::copy(out, ds.str_view().ptr, (sz)head_len);
		if (body.len > 0) mem::copy(out + head_len, body.ptr, (sz)body.len);
		return out[:head_len + body.len];
	};
}

fn char[] build_http_response_text(ushort status, String content_type, String body, Allocator allocator = LOCSEND_ALLOC)
{
	return build_http_response(status, content_type, (char[])body, allocator);
}
