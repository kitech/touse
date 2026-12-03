module http

import vcp.tcchf

#flag -I @DIR/thirdparty/picohttpparser
//#flag @DIR/thirdparty/picohttpparser/picohttpparser.o
#include "@DIR/thirdparty/picohttpparser/picohttpparser.c"

const pico_max_headers = 100

// C.phr_header mirrors `struct phr_header` from picohttpparser.h.
pub struct C.phr_header {
pub:
	name      &char
	name_len  usize
	value     &char
	value_len usize
}

fn C.phr_parse_request(buf &char, len usize, method &&char, method_len &usize, path &&char, path_len &usize, minor_version &int, headers &C.phr_header, num_headers &usize, last_len usize) int

// PicoHeader is one parsed request header. The strings are owned clones.
pub struct PicoHeader {
pub:
	name  string
	value string
}

// PicoRequest is the result of a successful picohttpparser request parse.
pub struct PicoRequest {
pub:
	method  string
	path    string
	version int
	headers []PicoHeader
}

// PicoResult.status is > 0 for success (the number of consumed bytes),
// -2 when the request is incomplete, and -1 when it is malformed.
pub struct PicoResult {
pub:
	status int
	req    PicoRequest
}

// parse_request parses one HTTP/1.x request line and its headers with the
// vendored C picohttpparser. `last_len` is the buffer length of the previous
// attempt (0 for the first call).
pub fn parse_request(buf []u8, last_len usize) PicoResult {
	if buf.len == 0 {
		return PicoResult{
			status: -2
		}
	}
	mut method := &char(unsafe { nil })
	mut method_len := usize(0)
	mut path := &char(unsafe { nil })
	mut path_len := usize(0)
	mut minor_version := int(0)
	mut headers := []C.phr_header{len: pico_max_headers}
	mut num_headers := usize(pico_max_headers)
	rc := C.phr_parse_request(unsafe { &char(buf.data) }, usize(buf.len), &method, &method_len,
		&path, &path_len, &minor_version, headers.data, &num_headers, last_len)
	if rc <= 0 {
		return PicoResult{
			status: rc
		}
	}
	mut parsed_headers := []PicoHeader{cap: int(num_headers)}
	for i in 0 .. int(num_headers) {
		h := headers[i]
		if isnil(h.name) {
			continue
		}
		name := unsafe { h.name.vstring_literal_with_len(int(h.name_len)).clone() }
		value := unsafe { h.value.vstring_literal_with_len(int(h.value_len)).clone() }
		parsed_headers << PicoHeader{
			name:  name
			value: value
		}
	}
	return PicoResult{
		status: rc
		req:    PicoRequest{
			method:  unsafe { method.vstring_literal_with_len(int(method_len)).clone() }
			path:    unsafe { path.vstring_literal_with_len(int(path_len)).clone() }
			version: minor_version
			headers: parsed_headers
		}
	}
}
