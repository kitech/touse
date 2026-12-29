module locsend;

import std::collections::object;
import std::core::mem;
import std::core::mem::alloc;
import std::crypto::entropy;
import std::io;
import std::net;
import std::time;
import libc;

extern fn CInt c_access(ZString path, int mode) @cname("access");

fn long now_ms()
{
	return (long)((NanoDuration)clock::now() / 1_000_000);
}

// Format into the given allocator without `string::format`'s implicit `@pool()`,
// so C ABI calls also work on threads that have no temp allocator initialized.
fn String fmt_alloc(Allocator allocator, String fmt, args...) @format(1)
{
	char[4096] buf;
	String s = string::bformat(buf[..], fmt, ...args);
	return s.copy(allocator);
}

fn String random_hex(usz nbytes, Allocator allocator = LOCSEND_ALLOC)
{
	char[] buf = alloc::new_array(LOCSEND_ALLOC, char, (sz)nbytes);
	defer libc::free(buf.ptr);
	entropy::fill(buf)!!;
	return bytes_to_hex(buf, allocator);
}

fn String bytes_to_hex(char[] data, Allocator allocator = LOCSEND_ALLOC)
{
	const String DIGITS = "0123456789abcdef";
	char* out = (char*)libc::malloc(data.len * 2 + 1);
	for (usz i = 0; i < data.len; i++)
	{
		char b = data[i];
		out[i * 2] = DIGITS[(b >> 4) & 0xF];
		out[i * 2 + 1] = DIGITS[b & 0xF];
	}
	out[data.len * 2] = 0;
	return (String)out[:data.len * 2];
}

fn int hex_value(char c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return 10 + c - 'a';
	if (c >= 'A' && c <= 'F') return 10 + c - 'A';
	return -1;
}

fn char[]? read_file_bytes(String path, Allocator allocator = LOCSEND_ALLOC)
{
	File f = file::open(path, "rb")!;
	defer (void)f.close();
	char[] chunk = alloc::new_array(allocator, char, 4096);
	defer libc::free(chunk.ptr);
	DString ds = dstring::new_with_capacity(allocator, 4096);
	defer ds.free();
	while (true)
	{
		sz n = f.read(chunk)!;
		if (n <= 0) break;
		if (n == 0) break;
		ds.append(chunk[:n]);
	}
	return (char[])ds.str_view().copy(allocator);
}

fn void? write_file_bytes(String path, char[] data)
{
	if (try pos = path.rindex_of_char('/'))
	{
		String dir = path[:(usz)pos];
		if (dir.len > 0) mkdir_p(dir);
	}
	File f = file::open(path, "wb")!;
	defer (void)f.close();
	f.write(data)!;
}

fn bool file_exists(String path)
{
	ZString p = path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)p);
	return c_access(p, 0) == 0;
}

fn String sanitize_filename(String name, Allocator allocator = LOCSEND_ALLOC)
{
	String base = name;
	if (try p = base.rindex_of_char('/')) base = base[(usz)p + 1..];
	if (try p = base.rindex_of_char('\\')) base = base[(usz)p + 1..];
	@stack_mem(512; Allocator smem)
	{
		DString ds = dstring::new_with_capacity(smem, base.len + 8);
		foreach (c : base)
		{
			if (c == '/' || c == '\\' || c == 0 || c == ':' || c == '*'
				|| c == '?' || c == '"' || c == '<' || c == '>' || c == '|')
			{
				ds.append_char('_');
			}
			else
			{
				ds.append_char(c);
			}
		}
		String s = ds.str_view().trim();
		while (s.len > 0 && (s[0] == '.' || s[0] == ' ')) s = s[1..];
		if (s.len == 0 || s == "." || s == "..") return "file".copy(allocator);
		return s.copy(allocator);
	};
}

fn String unique_path(String path, Allocator allocator = LOCSEND_ALLOC)
{
	if (!file_exists(path)) return path.copy(allocator);
	String base = path;
	String ext = "";
	if (try dot_idx = path.rindex_of_char('.'))
	{
		if (try slash_idx = path.rindex_of_char('/'))
		{
			usz dot = (usz)dot_idx;
			usz slash = (usz)slash_idx;
			if (dot > slash) { base = path[:dot]; ext = path[dot..]; }
		}
		else
		{
			usz dot = (usz)dot_idx;
			base = path[:dot]; ext = path[dot..];
		}
	}
	for (int i = 1; i < 10000; i++)
	{
		String cand = fmt_alloc(allocator, "%s (%d)%s", base, i, ext);
		if (!file_exists(cand)) return cand;
	}
	return path.copy(allocator);
}

fn String encode_query_value(String s, Allocator allocator = LOCSEND_ALLOC)
{
	DString ds = dstring::new_with_capacity(allocator, s.len + 8);
	defer ds.free();
	foreach (c : s)
	{
		bool safe = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
			|| (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~';
		if (safe)
		{
			ds.append_char(c);
		}
		else if (c == ' ')
		{
			ds.append_char('+');
		}
		else
		{
			ds.appendf("%%%02X", (uint)(c & 0xFF));
		}
	}
	return ds.copy_str(allocator);
}

fn String? decode_query_value(String s, Allocator allocator = LOCSEND_ALLOC)
{
	DString ds = dstring::new_with_capacity(allocator, s.len + 1);
	defer ds.free();
	for (usz i = 0; i < s.len; i++)
	{
		char c = s[i];
		if (c == '%' && i + 2 < s.len)
		{
			int hi = hex_val(s[i + 1]);
			int lo = hex_val(s[i + 2]);
			if (hi >= 0 && lo >= 0)
			{
				ds.append_char((char)((hi << 4) | lo));
				i += 2;
				continue;
			}
		}
		ds.append_char(c == '+' ? ' ' : c);
	}
	return ds.copy_str(allocator);
}

fn int hex_val(char c)
{
	if (c >= '0' && c <= '9') return (int)(c - '0');
	if (c >= 'a' && c <= 'f') return (int)(c - 'a') + 10;
	if (c >= 'A' && c <= 'F') return (int)(c - 'A') + 10;
	return -1;
}

fn String? obj_get_string(Object* obj, String key)
{
	if (obj == null || !obj.is_map()) return NOT_FOUND~;
	Object*? val = obj.get(key);
	if (catch val) return NOT_FOUND~;
	if (val.is_null()) return NOT_FOUND~;
	if (val.is_string()) return val.s;
	return NOT_FOUND~;
}

fn long obj_get_long(Object* obj, String key, long def = 0)
{
	if (obj == null || !obj.is_map()) return def;
	Object*? val = obj.get(key);
	if (catch val) return def;
	if (val.is_null()) return def;
	if (val.is_int()) return (long)val.i;
	if (val.is_float()) return (long)val.f;
	if (val.is_bool()) return val.b ? 1 : 0;
	return def;
}

fn bool obj_get_bool(Object* obj, String key, bool def = false)
{
	if (obj == null || !obj.is_map()) return def;
	Object*? val = obj.get(key);
	if (catch val) return def;
	if (val.is_null()) return def;
	if (val.is_bool()) return val.b;
	if (val.is_int()) return val.i != 0;
	return def;
}

fn Object*? obj_get_object(Object* obj, String key)
{
	if (obj == null || !obj.is_map()) return NOT_FOUND~;
	Object*? val = obj.get(key);
	if (catch val) return NOT_FOUND~;
	if (val.is_null() || !val.is_map()) return NOT_FOUND~;
	return val;
}
