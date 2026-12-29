module locsend;
import libc;

import std::collections::object;
import std::collections::map;
import std::encoding::json;
import std::core::mem;

fn Object* device_info_to_object(DeviceInfo* info)
{
	Object* o = object::new_obj(LOCSEND_ALLOC);
	o.set("alias", info.alias_name);
	o.set("version", info.version);
	if (info.has_device_model && info.device_model.len > 0)
	{
		o.set("deviceModel", info.device_model);
	}
	else
	{
		o.set("deviceModel", object::new_null());
	}
	o.set("deviceType", device_type_name(info.device_type));
	o.set("fingerprint", info.fingerprint);
	o.set("port", (long)info.port);
	o.set("protocol", info.protocol);
	o.set("download", info.download);
	return o;
}

fn String device_info_to_json(DeviceInfo* info, Allocator allocator = LOCSEND_ALLOC)
{
	Object* o = device_info_to_object(info);
	defer o.free();
	return object_to_json(o, allocator);
}

fn DeviceInfo? device_info_from_object(Object* o, Allocator allocator = LOCSEND_ALLOC)
{
	if (o == null || !o.is_map()) return PROTO_ERROR~;
	DeviceInfo info;
	info.alias_name = (obj_get_string(o, "alias") ?? "unknown").copy(allocator);
	info.version = (obj_get_string(o, "version") ?? "2.0").copy(allocator);
	if (try model = obj_get_string(o, "deviceModel"))
	{
		info.device_model = model.copy(allocator);
		info.has_device_model = true;
	}
	info.device_type = device_type_parse(obj_get_string(o, "deviceType") ?? "desktop");
	info.fingerprint = (obj_get_string(o, "fingerprint") ?? "").copy(allocator);
	info.port = (int)obj_get_long(o, "port", DEFAULT_PORT);
	info.protocol = (obj_get_string(o, "protocol") ?? PROTOCOL_HTTPS).copy(allocator);
	info.download = obj_get_bool(o, "download", false);
	if (info.port <= 0 || info.port > 65535) info.port = DEFAULT_PORT;
	return info;
}

fn DeviceInfo? device_info_from_json(String body, Allocator allocator = LOCSEND_ALLOC)
{
	Object*? o = json::parse(LOCSEND_ALLOC, body);
	if (catch o) return PROTO_ERROR~;
	defer o.free();
	return device_info_from_object(o, allocator);
}

fn String make_multicast_body(DeviceInfo* info, bool announce, Allocator allocator = LOCSEND_ALLOC)
{
	Object* o = device_info_to_object(info);
	defer o.free();
	o.set("announce", announce);
	return object_to_json(o, allocator);
}

struct MulticastMessage
{
	DeviceInfo info;
	bool announce;
	bool valid;
}

fn MulticastMessage parse_multicast_message(String body, Allocator allocator = LOCSEND_ALLOC)
{
	MulticastMessage msg;
	Object*? o = json::parse(LOCSEND_ALLOC, body);
	if (catch o) return msg;
	defer o.free();
	DeviceInfo? info = device_info_from_object(o, allocator);
	if (catch info) return msg;
	msg.info = info;
	msg.announce = obj_get_bool(o, "announce", false);
	if (!msg.announce) msg.announce = obj_get_bool(o, "announcement", false);
	msg.valid = msg.info.fingerprint.len > 0;
	return msg;
}

fn FileMeta? file_meta_from_object(String id, Object* o, Allocator allocator = LOCSEND_ALLOC)
{
	if (o == null || !o.is_map()) return PROTO_ERROR~;
	FileMeta f;
	f.id = id.copy(allocator);
	f.file_name = (obj_get_string(o, "fileName") ?? "").copy(allocator);
	f.size = (ulong)obj_get_long(o, "size", 0);
	f.file_type = (obj_get_string(o, "fileType") ?? "application/octet-stream").copy(allocator);
	if (try sha = obj_get_string(o, "sha256"))
	{
		f.sha256 = sha.copy(allocator);
		f.has_sha256 = true;
	}
	if (try preview = obj_get_string(o, "preview"))
	{
		f.preview = preview.copy(allocator);
		f.has_preview = preview.len > 0;
	}
	if (try meta = obj_get_object(o, "metadata"))
	{
		long modified = obj_get_long(meta, "modified", -9223372036854775807L - 1);
		long accessed = obj_get_long(meta, "accessed", -9223372036854775807L - 1);
		long minv = -9223372036854775807L - 1; if (modified != minv) { f.modified = modified; f.has_modified = true; }
		if (accessed != minv) { f.accessed = accessed; f.has_accessed = true; }
	}
	if (f.file_name.len == 0) return PROTO_ERROR~;
	return f;
}

fn Object* file_meta_to_object(FileMeta* f)
{
	Object* o = object::new_obj(LOCSEND_ALLOC);
	o.set("id", f.id);
	o.set("fileName", f.file_name);
	o.set("size", (int128)f.size);
	o.set("fileType", f.file_type);
	if (f.has_sha256 && f.sha256.len > 0) { o.set("sha256", f.sha256); } else { o.set("sha256", object::new_null()); }
	if (f.has_preview && f.preview.len > 0) o.set("preview", f.preview);
	if (f.has_modified || f.has_accessed)
	{
		Object* meta = object::new_obj(LOCSEND_ALLOC);
		if (f.has_modified) meta.set("modified", f.modified);
		if (f.has_accessed) meta.set("accessed", f.accessed);
		o.set("metadata", meta);
	}
	return o;
}

fn String make_prepare_upload_body(DeviceInfo* info, FileMeta[] files, Allocator allocator = LOCSEND_ALLOC)
{
	Object* root = object::new_obj(LOCSEND_ALLOC);
	defer root.free();
	root.set("info", device_info_to_object(info));
	Object* files_obj = object::new_obj(LOCSEND_ALLOC);
	foreach (f : files)
	{
		files_obj.set(f.id, file_meta_to_object(&f));
	}
	root.set("files", files_obj);
	return object_to_json(root, allocator);
}

fn String make_prepare_upload_response(String session_id, HashMap{String, String}* tokens, Allocator allocator = LOCSEND_ALLOC)
{
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, 256);
	defer ds.free();
	ds.append("{\"sessionId\":\"");
	ds.append(json_escape(session_id, LOCSEND_ALLOC));
	ds.append("\",\"files\":{");
	bool first = true;
	foreach (e : tokens.iter())
	{
		if (!first) ds.append_char(',');
		first = false;
		ds.append_char('"');
		ds.append(json_escape(e.key, LOCSEND_ALLOC));
		ds.append("\":\"");
		ds.append(json_escape(e.value, LOCSEND_ALLOC));
		ds.append_char('"');
	}
	ds.append("}}");
	return ds.copy_str(allocator);
}

fn String json_escape(String s, Allocator allocator = LOCSEND_ALLOC)
{
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, s.len + 16);
	defer ds.free();
	foreach (c : s)
	{
		switch (c)
		{
			case '"': ds.append("\\\"");
			case '\\': ds.append("\\\\");
			case '\n': ds.append("\\n");
			case '\r': ds.append("\\r");
			case '\t': ds.append("\\t");
			default:
				if ((uint)c < 0x20)
				{
					ds.appendf("\\u%04x", (uint)c);
				}
				else
				{
					ds.append_char(c);
				}
		}
	}
	return ds.copy_str(allocator);
}

fn String make_error_body(String message, Allocator allocator = LOCSEND_ALLOC)
{
	DString ds = dstring::new_with_capacity(LOCSEND_ALLOC, 64);
	defer ds.free();
	ds.append("{\"message\":\"");
	ds.append(json_escape(message, LOCSEND_ALLOC));
	ds.append("\"}");
	return ds.copy_str(allocator);
}

// TLS-free JSON serializer for std Object trees (json::marshal_try uses @pool()).
fn String object_to_json(Object* o, Allocator allocator = LOCSEND_ALLOC)
{
	DString ds = dstring::new_with_capacity(allocator, 256);
	defer ds.free();
	append_object_json(&ds, o);
	return ds.copy_str(allocator);
}

fn void append_jstring(DString* ds, String s, Allocator allocator = LOCSEND_ALLOC)
{
	String esc = json_escape(s, allocator);
	defer libc::free(esc.ptr);
	ds.append_char('"');
	ds.append(esc);
	ds.append_char('"');
}

fn void append_object_json(DString* ds, Object* o)
{
	if (o == null || o.is_null()) { ds.append("null"); return; }
	if (o.is_string())
	{
		append_jstring(ds, o.s, LOCSEND_ALLOC);
	}
	else if (o.is_bool())
	{
		ds.append(o.b ? "true" : "false");
	}
	else if (o.is_int())
	{
		ds.appendf("%d", (long)o.i);
	}
	else if (o.is_float())
	{
		ds.appendf("%g", o.f);
	}
	else if (o.is_map())
	{
		ds.append_char('{');
		bool first = true;
		o.@each_entry(; String k, Object* v)
		{
			if (!first) ds.append_char(',');
			first = false;
			append_jstring(ds, k, LOCSEND_ALLOC);
			ds.append_char(':');
			append_object_json(ds, v);
		};
		ds.append_char('}');
	}
	else if (o.is_array())
	{
		ds.append_char('[');
		usz n = (usz)o.get_len();
		for (usz i = 0; i < n; i++)
		{
			if (i > 0) ds.append_char(',');
			append_object_json(ds, o.get_at((sz)i));
		}
		ds.append_char(']');
	}
	else
	{
		ds.append("null");
	}
}
