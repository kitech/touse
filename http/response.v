module http

import vcp.json

// Response is filled by a handler and then written once by the server.
pub struct Response {
pub mut:
	status      int = 200
	headers     map[string]string
	body        []u8
	file_path   string
	file_size   i64
	file_offset i64
	file_length i64
}

// new_response returns an empty response with initialized headers.
pub fn new_response() Response {
	return Response{
		headers: map[string]string{}
	}
}

// set_status changes the response status code.
pub fn (mut r Response) set_status(code int) {
	r.status = code
}

// header sets a response header. CR/LF bytes in the name or value are replaced
// with spaces to prevent response splitting.
pub fn (mut r Response) header(name string, value string) {
	if name == '' {
		return
	}
	r.headers[sanitize_header(name)] = sanitize_header(value)
}

// has_header reports whether a header exists, ignoring case.
pub fn (mut r Response) has_header(name string) bool {
	key := name.to_lower()
	for k, _ in r.headers {
		if k.to_lower() == key {
			return true
		}
	}
	return false
}

// text sets a plain text body.
pub fn (mut r Response) text(body string) {
	r.headers['Content-Type'] = 'text/plain; charset=utf-8'
	r.body = body.bytes()
}

// html sets an HTML body.
pub fn (mut r Response) html(body string) {
	r.headers['Content-Type'] = 'text/html; charset=utf-8'
	r.body = body.bytes()
}

// write sets a raw body without changing Content-Type.
pub fn (mut r Response) write(body []u8) {
	r.body = body
}

// json encodes a value as JSON and sets the matching Content-Type.
pub fn (mut r Response) json[T](value T) {
	r.headers['Content-Type'] = 'application/json; charset=utf-8'
	r.body = json.encode(value).bytes()
}

// redirect sets a Location header and a 302 status.
pub fn (mut r Response) redirect(location string) {
	r.redirect_with_status(location, 302)
}

// redirect_with_status sets a Location header and the given status.
pub fn (mut r Response) redirect_with_status(location string, status int) {
	r.status = status
	r.header('Location', location)
	r.body = []u8{}
}

fn sanitize_header(s string) string {
	if s.contains('\r') || s.contains('\n') {
		return s.replace('\r', ' ').replace('\n', ' ')
	}
	return s
}
