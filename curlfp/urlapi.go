package curlfp

/*
#include <curl/curl.h>
#include <stdlib.h>
*/
import "C"
import "unsafe"

type URL struct {
	p unsafe.Pointer
}

type CURLUcode = C.CURLUcode

const (
	CURLUE_OK = CURLUcode(C.CURLUE_OK)

	CURLU_DEFAULT_SCHEME     = C.CURLU_DEFAULT_SCHEME
	CURLU_NO_DEFAULT_PORT    = C.CURLU_NO_DEFAULT_PORT
	CURLU_DEFAULT_PORT       = C.CURLU_DEFAULT_PORT
	CURLU_GUESS_SCHEME       = C.CURLU_GUESS_SCHEME
	CURLU_NON_SUPPORT_SCHEME = C.CURLU_NON_SUPPORT_SCHEME
	CURLU_PATH_AS_IS         = C.CURLU_PATH_AS_IS
	CURLU_DISALLOW_USER      = C.CURLU_DISALLOW_USER
	CURLU_URLDECODE          = C.CURLU_URLDECODE
	CURLU_URLENCODE          = C.CURLU_URLENCODE
	CURLU_APPENDQUERY        = C.CURLU_APPENDQUERY
	CURLU_ALLOW_SPACE        = C.CURLU_ALLOW_SPACE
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
	CURLUPART_ZONEID   = int(C.CURLUPART_ZONEID)
)

func Curl_url() *URL {
	p := C.curl_url()
	if p == nil {
		return nil
	}
	return &URL{p: unsafe.Pointer(p)}
}

func (this *URL) Cleanup() {
	if this == nil || this.p == nil {
		return
	}
	C.curl_url_cleanup((*C.struct_Curl_URL)(this.p))
	this.p = nil
}

func (this *URL) Dup() *URL {
	if this == nil || this.p == nil {
		return nil
	}
	p := C.curl_url_dup((*C.struct_Curl_URL)(this.p))
	if p == nil {
		return nil
	}
	return &URL{p: unsafe.Pointer(p)}
}

func (this *URL) Get(what int, flags uint) (string, CURLUcode) {
	if this == nil || this.p == nil {
		return "", CURLUE_OK
	}
	var out *C.char
	code := CURLUcode(C.curl_url_get((*C.struct_Curl_URL)(this.p), C.CURLUPart(what), &out,
		C.uint(flags)))
	if out == nil {
		return "", code
	}
	defer C.curl_free(unsafe.Pointer(out))
	return C.GoString(out), code
}

func (this *URL) Set(what int, part string, flags uint) CURLUcode {
	if this == nil || this.p == nil {
		return CURLUE_OK
	}
	cpart := C.CString(part)
	defer C.free(unsafe.Pointer(cpart))
	return CURLUcode(C.curl_url_set((*C.struct_Curl_URL)(this.p), C.CURLUPart(what), cpart,
		C.uint(flags)))
}

func Curl_url_strerror(code CURLUcode) string {
	return C.GoString(C.curl_url_strerror(C.CURLUcode(code)))
}
