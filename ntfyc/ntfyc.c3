// C3 binding for ntfyc (single file wrapper).
//
// Build:
//   make c3-check
//
// As library: import module `ntfyc`.

module ntfyc;

import std::core::mem;

faultdef INVALID, NOMEM, CURL, PROTO, HTTP, IO, TIMEOUT, CLOSED, UNKNOWN;

struct Message
{
	String id;
	String event;
	String topic;
	String message;
	String title;
	String tags;
	String click;
	String icon;
	String raw_json;
	long time;
	long expires;
	int priority;
}

struct PublishRequest
{
	ZString base_url;
	ZString topic;
	ZString message;
	ZString title;
	int priority;
	ZString tags;
	ZString click;
	ZString icon;
	ZString attach;
	ZString filename;
	ZString email;
	ZString delay;
	bool markdown;
	ZString token;
	ZString username;
	ZString password;
	long timeout_ms;
	ZString proxy;
}

struct PublishResponse
{
	long http_status;
	String id;
	long time;
	char[] body;
}

struct SubRequest
{
	ZString base_url;
	ZString topic;
	ZString since;
	bool poll;
	bool sched;
	ZString id_filter;
	ZString message_filter;
	ZString title_filter;
	ZString priority_filter;
	ZString tags_filter;
	ZString token;
	ZString username;
	ZString password;
	long timeout_ms;
	ZString proxy;
}

// ===== C structs (layout-compatible) =====
struct CMsg
{
	ZString id;
	ZString event;
	ZString topic;
	ZString message;
	ZString title;
	ZString tags;
	ZString click;
	ZString icon;
	ZString raw_json;
	CLong time;
	CLong expires;
	CInt priority;
}

struct CPublishReq
{
	ZString base_url;
	ZString topic;
	ZString message;
	ZString title;
	CInt priority;
	ZString tags;
	ZString click;
	ZString icon;
	ZString attach;
	ZString filename;
	ZString email;
	ZString delay;
	CInt markdown;
	ZString token;
	ZString username;
	ZString password;
	CLong timeout_ms;
	ZString proxy;
}

struct CPublishResp
{
	CLong http_status;
	ZString id;
	CLong time;
	char* body;
	usz body_len;
}

struct CSubReq
{
	ZString base_url;
	ZString topic;
	ZString since;
	CInt poll;
	CInt sched;
	ZString id_filter;
	ZString message_filter;
	ZString title_filter;
	ZString priority_filter;
	ZString tags_filter;
	ZString token;
	ZString username;
	ZString password;
	CLong timeout_ms;
	ZString proxy;
}

alias NtfycMsgCb = fn CInt(CMsg*, void*);
alias MessageCallback = fn CInt(Message*);

// ===== C externs =====
extern fn ZString ntfyc_errstr(CInt err);
extern fn ZString ntfyc_version();
extern fn CInt ntfyc_publish(CPublishReq* req, CPublishResp* resp);
extern fn void ntfyc_publish_resp_free(CPublishResp* resp);
extern fn CInt ntfyc_parse_msg_json(ZString json, CMsg* out);
extern fn CInt ntfyc_poll(CSubReq* req, CMsg** msgs, usz* nmsgs);
extern fn void ntfyc_msg_free(CMsg* msg);
extern fn void ntfyc_msgs_free(CMsg* msgs, usz nmsgs);
extern fn CInt ntfyc_subscribe_json(CSubReq* req, NtfycMsgCb cb, void* user);

// ===== helpers =====
fn void? check(CInt rc)
{
	if (rc == 0) return;
	switch (rc)
	{
		case 1: return INVALID~;
		case 2: return NOMEM~;
		case 3: return CURL~;
		case 4: return PROTO~;
		case 5: return HTTP~;
		case 6: return IO~;
		case 7: return TIMEOUT~;
		case 8: return CLOSED~;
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

fn Message msg_from_c(CMsg* m)
{
	return {
		.id = copy_zstring(m.id),
		.event = copy_zstring(m.event),
		.topic = copy_zstring(m.topic),
		.message = copy_zstring(m.message),
		.title = copy_zstring(m.title),
		.tags = copy_zstring(m.tags),
		.click = copy_zstring(m.click),
		.icon = copy_zstring(m.icon),
		.raw_json = copy_zstring(m.raw_json),
		.time = (long)m.time,
		.expires = (long)m.expires,
		.priority = (int)m.priority,
	};
}

fn void Message.free(&self)
{
	if (self.id.ptr != null) mem::free(self.id.ptr);
	if (self.event.ptr != null) mem::free(self.event.ptr);
	if (self.topic.ptr != null) mem::free(self.topic.ptr);
	if (self.message.ptr != null) mem::free(self.message.ptr);
	if (self.title.ptr != null) mem::free(self.title.ptr);
	if (self.tags.ptr != null) mem::free(self.tags.ptr);
	if (self.click.ptr != null) mem::free(self.click.ptr);
	if (self.icon.ptr != null) mem::free(self.icon.ptr);
	if (self.raw_json.ptr != null) mem::free(self.raw_json.ptr);
	*self = {};
}

struct CallbackCtx
{
	MessageCallback cb;
}

fn CInt c_bridge(CMsg* m, void* user)
{
	CallbackCtx* ctx = (CallbackCtx*)user;
	Message msg = msg_from_c(m);
	defer msg.free();
	return ctx.cb(&msg);
}

// ===== public API =====
fn String version()
{
	return copy_zstring(ntfyc_version());
}

fn String errstr(CInt code)
{
	return copy_zstring(ntfyc_errstr(code));
}

fn Message? parse_msg_json(String json)
{
	CMsg cmsg;
	check(ntfyc_parse_msg_json((ZString)json, &cmsg))!;
	Message msg = msg_from_c(&cmsg);
	ntfyc_msg_free(&cmsg);
	return msg;
}

fn void PublishResponse.free(&self)
{
	if (self.id.ptr != null) mem::free(self.id.ptr);
	if (self.body.ptr != null) mem::free(self.body.ptr);
	*self = {};
}

fn PublishResponse? publish(PublishRequest req)
{
	CPublishReq creq = {
		.base_url = req.base_url,
		.topic = req.topic,
		.message = req.message,
		.title = req.title,
		.priority = (CInt)req.priority,
		.tags = req.tags,
		.click = req.click,
		.icon = req.icon,
		.attach = req.attach,
		.filename = req.filename,
		.email = req.email,
		.delay = req.delay,
		.markdown = req.markdown ? 1 : 0,
		.token = req.token,
		.username = req.username,
		.password = req.password,
		.timeout_ms = (CLong)req.timeout_ms,
		.proxy = req.proxy,
	};
	CPublishResp cresp;
	CInt rc = ntfyc_publish(&creq, &cresp);
	PublishResponse resp = {
		.http_status = (long)cresp.http_status,
		.id = copy_zstring(cresp.id),
		.time = (long)cresp.time,
		.body = copy_c_buf(cresp.body, cresp.body_len),
	};
	ntfyc_publish_resp_free(&cresp);
	check(rc)!;
	return resp;
}

fn void free_messages(Message[] msgs)
{
	foreach (&m : msgs) m.free();
	if (msgs.ptr != null) mem::free(msgs.ptr);
}

fn Message[]? poll(SubRequest req)
{
	CSubReq creq = {
		.base_url = req.base_url,
		.topic = req.topic,
		.since = req.since,
		.poll = req.poll ? 1 : 0,
		.sched = req.sched ? 1 : 0,
		.id_filter = req.id_filter,
		.message_filter = req.message_filter,
		.title_filter = req.title_filter,
		.priority_filter = req.priority_filter,
		.tags_filter = req.tags_filter,
		.token = req.token,
		.username = req.username,
		.password = req.password,
		.timeout_ms = (CLong)req.timeout_ms,
		.proxy = req.proxy,
	};
	CMsg* cmsgs = null;
	usz nmsgs = 0;
	check(ntfyc_poll(&creq, &cmsgs, &nmsgs))!;
	if (nmsgs == 0 || cmsgs == null) return {};
	Message[] out = mem::new_array(Message, (sz)nmsgs);
	for (usz i = 0; i < nmsgs; i++)
	{
		out[(sz)i] = msg_from_c(&cmsgs[i]);
	}
	ntfyc_msgs_free(cmsgs, nmsgs);
	return out;
}

fn void? subscribe_json(SubRequest req, MessageCallback cb)
{
	CallbackCtx ctx = {
		.cb = cb,
	};
	CSubReq creq = {
		.base_url = req.base_url,
		.topic = req.topic,
		.since = req.since,
		.poll = req.poll ? 1 : 0,
		.sched = req.sched ? 1 : 0,
		.id_filter = req.id_filter,
		.message_filter = req.message_filter,
		.title_filter = req.title_filter,
		.priority_filter = req.priority_filter,
		.tags_filter = req.tags_filter,
		.token = req.token,
		.username = req.username,
		.password = req.password,
		.timeout_ms = (CLong)req.timeout_ms,
		.proxy = req.proxy,
	};
	check(ntfyc_subscribe_json(&creq, (NtfycMsgCb)&c_bridge, (void*)&ctx))!;
}
