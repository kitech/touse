module http

import vcp.json

// JsonBodyError marks a request body that failed to decode as JSON.
pub struct JsonBodyError {
	Error
	message string
}

pub fn (e JsonBodyError) msg() string {
	return e.message
}

// Request is a single parsed HTTP request. Bodies are held in memory and the
// connection is closed after one response, so no keep-alive state is kept.
pub struct Request {
pub mut:
	method       string
	path         string
	raw_target   string
	query_string string
	version      string
	headers      map[string]string
	body         []u8
	remote       string
}

// header returns a request header value by case-insensitive name.
pub fn (r &Request) header(name string) ?string {
	key := name.to_lower()
	if key in r.headers {
		return r.headers[key]
	}
	return none
}

// body_text returns the request body as a string.
pub fn (r &Request) body_text() string {
	return r.body.bytestr()
}

// json decodes the request body as JSON. A decode failure is returned as
// JsonBodyError; the server turns that into a 400 response.
pub fn (r &Request) json[T]() !T {
	return json.decode[T](r.body.bytestr()) or {
		return IError(JsonBodyError{
			message: err.msg()
		})
	}
}
