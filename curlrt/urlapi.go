package curlrt

/*
#include "loader.h"
*/
import "C"
import "unsafe"

type URL struct {
	p unsafe.Pointer
}

type CURLUcode = C.CURLUcode

const (
	CURLUE_OK = CURLUcode(C.CURLUE_OK)
)

const (
	CURLUPART_URL      = int(C.CURLUPART_URL)
	CURLUPART_SCHEME   = int(C.CURLUPART_SCHEME)
	CURLUPART_USER     = int(C.CURLUPART_USER)
	CURLUPART_PASSWORD = int(C.CURLUPART_PASSWORD)
	CURLUPART_OPTIONS  = int(C.CURLUPART_OPTIONS)
	CURLUPART_HOST     = int(C.CURLUPART_HOST)
	CURLUPART_PORT     = int(C.CURLUPART_PORT)
	CURLUPART_PATH     = int(C.CURLUPART_PATH)
	CURLUPART_QUERY    = int(C.CURLUPART_QUERY)
	CURLUPART_FRAGMENT = int(C.CURLUPART_FRAGMENT)
)

func URL_init() *URL {
	ensureLib()
	p := C.curlrt_url()
	if p == nil {
		return nil
	}
	return &URL{p: p}
}

func (this *URL) Cleanup() {
	if this == nil || this.p == nil {
		return
	}
	C.curlrt_url_cleanup(this.p)
	this.p = nil
}

func (this *URL) Dup() *URL {
	if this == nil || this.p == nil {
		return nil
	}
	p := C.curlrt_url_dup(this.p)
	if p == nil {
		return nil
	}
	return &URL{p: p}
}

func (this *URL) Get(what int, flags uint) (string, CURLUcode) {
	if this == nil || this.p == nil {
		return "", CURLUE_OK
	}
	var part *C.char
	code := CURLUcode(C.curlrt_url_get(this.p, C.int(what), &part, C.uint(flags)))
	if code != CURLUE_OK || part == nil {
		return "", code
	}
	defer C.curlrt_free(unsafe.Pointer(part))
	return C.GoString(part), code
}

func (this *URL) Set(what int, part string, flags uint) CURLUcode {
	if this == nil || this.p == nil {
		return CURLUE_OK
	}
	cs, free := cstr(part)
	defer free()
	return CURLUcode(C.curlrt_url_set(this.p, C.int(what), cs, C.uint(flags)))
}

func URL_strerror(code CURLUcode) string {
	ensureLib()
	p := C.curlrt_url_strerror(C.CURLUcode(code))
	if p == nil {
		return "curl url error"
	}
	return C.GoString(p)
}
