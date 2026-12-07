module ntfyc

// import cJSON.o without conflict
import json as v0json
//import vcp.json as v0json

// ===== C flags / includes =====
#flag -I@DIR/include -I@DIR/src -I@DIR/../3rdparty/cJSON
#flag @DIR/src/ntfyc_proto.o
#flag @DIR/src/ntfyc_http.o
// #flag @DIR/build/cJSON.o
#flag -lcurl
$if windows {
	#flag -lws2_32
} $else {
	#flag -lpthread
}
#include "ntfyc.h"

// ===== C declarations =====
@[typedef]
pub struct C.ntfyc_msg {
	id       &char
	event    &char
	topic    &char
	message  &char
	title    &char
	tags     &char
	click    &char
	icon     &char
	raw_json &char
	time     i64
	expires  i64
	priority int
}

@[typedef]
pub struct C.ntfyc_publish_req {
	base_url   &char
	topic      &char
	message    &char
	title      &char
	priority   int
	tags       &char
	click      &char
	icon       &char
	attach     &char
	filename   &char
	email      &char
	delay      &char
	markdown   int
	token      &char
	username   &char
	password   &char
	timeout_ms i64
	proxy      &char
}

@[typedef]
pub struct C.ntfyc_publish_resp {
	http_status i64
	id          &char
	time        i64
	body        &char
	body_len    usize
}

@[typedef]
pub struct C.ntfyc_sub_req {
	base_url        &char
	topic           &char
	since           &char
	poll            int
	sched           int
	id_filter       &char
	message_filter  &char
	title_filter    &char
	priority_filter &char
	tags_filter     &char
	token           &char
	username        &char
	password        &char
	timeout_ms      i64
	proxy           &char
}

fn C.ntfyc_errstr(err int) &char
fn C.ntfyc_version() &char
fn C.ntfyc_publish(req &C.ntfyc_publish_req, resp &C.ntfyc_publish_resp) int
fn C.ntfyc_publish_resp_free(resp &C.ntfyc_publish_resp)
fn C.ntfyc_parse_msg_json(json &char, out &C.ntfyc_msg) int
fn C.ntfyc_poll(req &C.ntfyc_sub_req, msgs &&C.ntfyc_msg, nmsgs &usize) int
fn C.ntfyc_msg_free(msg &C.ntfyc_msg)
fn C.ntfyc_msgs_free(msgs &C.ntfyc_msg, nmsgs usize)
fn C.ntfyc_subscribe_json(req &C.ntfyc_sub_req, cb NtfycMsgCb, user voidptr) int

type NtfycMsgCb = fn (&C.ntfyc_msg, voidptr) int

// ===== V types =====
pub enum ErrCode as int {
	ok      = 0
	invalid = 1
	nomem   = 2
	curl    = 3
	proto   = 4
	http    = 5
	io      = 6
	timeout = 7
	closed  = 8
}

pub struct Message {
pub:
	id       string
	event    string
	topic    string
	message  string
	title    string
	tags     string
	click    string
	icon     string
	raw_json string
	time     i64
	expires  i64
	priority int
}

pub struct PublishRequest {
pub:
	base_url   string = 'https://ntfy.sh'
	topic      string
	message    string
	title      string
	priority   int
	tags       string
	click      string
	icon       string
	attach     string
	filename   string
	email      string
	delay      string
	markdown   bool
	token      string
	username   string
	password   string
	timeout_ms i64
	proxy      string
}

pub struct PublishResponse {
pub:
	http_status i64
	id          string
	time        i64
	body        []u8
}

pub struct SubRequest {
pub:
	base_url        string = 'https://ntfy.sh'
	topic           string
	since           string
	poll            bool
	sched           bool
	id_filter       string
	message_filter  string
	title_filter    string
	priority_filter string
	tags_filter     string
	token           string
	username        string
	password        string
	timeout_ms      i64
	proxy           string
}

// ===== helpers =====
fn check(code int) ! {
	if code != int(ErrCode.ok) {
		msg := unsafe { C.ntfyc_errstr(code).vstring() }
		return error(msg)
	}
}

fn cstr_to_string(p &char) string {
	if p == unsafe { nil } {
		return ''
	}
	return unsafe { cstring_to_vstring(p) }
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

fn opt_str_to_cptr(s string) &char {
	if s.len == 0 {
		return &char(unsafe { nil })
	}
	return &char(s.str)
}

fn cmsg_to_message(m &C.ntfyc_msg) Message {
	return Message{
		id:       cstr_to_string(m.id)
		event:    cstr_to_string(m.event)
		topic:    cstr_to_string(m.topic)
		message:  cstr_to_string(m.message)
		title:    cstr_to_string(m.title)
		tags:     cstr_to_string(m.tags)
		click:    cstr_to_string(m.click)
		icon:     cstr_to_string(m.icon)
		raw_json: cstr_to_string(m.raw_json)
		time:     m.time
		expires:  m.expires
		priority: m.priority
	}
}

pub type MessageCallback = fn (Message) int

struct CallbackCtx {
	cb MessageCallback
}

@[callconv: cdecl]
fn ntfyc_cb_bridge(m &C.ntfyc_msg, user voidptr) int {
	ctx := unsafe { &CallbackCtx(user) }
	msg := cmsg_to_message(m)
	return ctx.cb(msg)
}

// ===== public API =====
pub fn version() string {
	return unsafe { C.ntfyc_version().vstring() }
}

pub fn errstr(code ErrCode) string {
	return unsafe { C.ntfyc_errstr(int(code)).vstring() }
}

pub fn parse_msg_json(json string) !Message {
	mut cmsg := C.ntfyc_msg{
		id:       &char(unsafe { nil })
		event:    &char(unsafe { nil })
		topic:    &char(unsafe { nil })
		message:  &char(unsafe { nil })
		title:    &char(unsafe { nil })
		tags:     &char(unsafe { nil })
		click:    &char(unsafe { nil })
		icon:     &char(unsafe { nil })
		raw_json: &char(unsafe { nil })
	}
	check(C.ntfyc_parse_msg_json(str_to_cptr(json), &cmsg))!
	msg := cmsg_to_message(&cmsg)
	C.ntfyc_msg_free(&cmsg)
	return msg
}

pub fn publish(req PublishRequest) !PublishResponse {
	mut creq := C.ntfyc_publish_req{
		base_url:   str_to_cptr(req.base_url)
		topic:      str_to_cptr(req.topic)
		message:    str_to_cptr(req.message)
		title:      opt_str_to_cptr(req.title)
		priority:   req.priority
		tags:       opt_str_to_cptr(req.tags)
		click:      opt_str_to_cptr(req.click)
		icon:       opt_str_to_cptr(req.icon)
		attach:     opt_str_to_cptr(req.attach)
		filename:   opt_str_to_cptr(req.filename)
		email:      opt_str_to_cptr(req.email)
		delay:      opt_str_to_cptr(req.delay)
		markdown:   if req.markdown { 1 } else { 0 }
		token:      opt_str_to_cptr(req.token)
		username:   opt_str_to_cptr(req.username)
		password:   opt_str_to_cptr(req.password)
		timeout_ms: req.timeout_ms
		proxy:      opt_str_to_cptr(req.proxy)
	}
	mut cresp := C.ntfyc_publish_resp{
		id:   &char(unsafe { nil })
		body: &char(unsafe { nil })
	}
	rc := C.ntfyc_publish(&creq, &cresp)
	mut body := []u8{}
	if cresp.body != unsafe { nil } && cresp.body_len > 0 {
		body = []u8{len: int(cresp.body_len)}
		unsafe {
			vmemcpy(body.data, cresp.body, int(cresp.body_len))
		}
	}
	resp := PublishResponse{
		http_status: cresp.http_status
		id:          cstr_to_string(cresp.id)
		time:        cresp.time
		body:        body
	}
	C.ntfyc_publish_resp_free(&cresp)
	check(rc)!
	return resp
}

pub fn poll(req SubRequest) ![]Message {
	mut creq := C.ntfyc_sub_req{
		base_url:        str_to_cptr(req.base_url)
		topic:           str_to_cptr(req.topic)
		since:           opt_str_to_cptr(req.since)
		poll:            if req.poll { 1 } else { 0 }
		sched:           if req.sched { 1 } else { 0 }
		id_filter:       opt_str_to_cptr(req.id_filter)
		message_filter:  opt_str_to_cptr(req.message_filter)
		title_filter:    opt_str_to_cptr(req.title_filter)
		priority_filter: opt_str_to_cptr(req.priority_filter)
		tags_filter:     opt_str_to_cptr(req.tags_filter)
		token:           opt_str_to_cptr(req.token)
		username:        opt_str_to_cptr(req.username)
		password:        opt_str_to_cptr(req.password)
		timeout_ms:      req.timeout_ms
		proxy:           opt_str_to_cptr(req.proxy)
	}
	mut msgs_ptr := &C.ntfyc_msg(unsafe { nil })
	mut nmsgs := usize(0)
	check(C.ntfyc_poll(&creq, &msgs_ptr, &nmsgs))!
	mut out := []Message{cap: int(nmsgs)}
	if msgs_ptr != unsafe { nil } && nmsgs > 0 {
		for i in 0 .. int(nmsgs) {
			cmsg := unsafe { &C.ntfyc_msg(voidptr(usize(voidptr(msgs_ptr)) + usize(i) * sizeof(C.ntfyc_msg))) }
			out << cmsg_to_message(cmsg)
		}
		C.ntfyc_msgs_free(msgs_ptr, nmsgs)
	}
	return out
}

pub fn subscribe_json(req SubRequest, cb MessageCallback) ! {
	mut ctx := CallbackCtx{
		cb: cb
	}
	mut creq := C.ntfyc_sub_req{
		base_url:        str_to_cptr(req.base_url)
		topic:           str_to_cptr(req.topic)
		since:           opt_str_to_cptr(req.since)
		poll:            if req.poll { 1 } else { 0 }
		sched:           if req.sched { 1 } else { 0 }
		id_filter:       opt_str_to_cptr(req.id_filter)
		message_filter:  opt_str_to_cptr(req.message_filter)
		title_filter:    opt_str_to_cptr(req.title_filter)
		priority_filter: opt_str_to_cptr(req.priority_filter)
		tags_filter:     opt_str_to_cptr(req.tags_filter)
		token:           opt_str_to_cptr(req.token)
		username:        opt_str_to_cptr(req.username)
		password:        opt_str_to_cptr(req.password)
		timeout_ms:      req.timeout_ms
		proxy:           opt_str_to_cptr(req.proxy)
	}
	check(C.ntfyc_subscribe_json(&creq, ntfyc_cb_bridge, voidptr(&ctx)))!
}

