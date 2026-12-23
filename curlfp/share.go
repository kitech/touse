package curlfp

/*
#include <curl/curl.h>
#include <stdlib.h>
*/
import "C"
import "unsafe"

type Share struct {
	p unsafe.Pointer
}

type CURLSHcode = C.CURLSHcode

const (
	CURLSHE_OK = CURLSHcode(C.CURLSHE_OK)

	CURLSHOPT_SHARE      = int(C.CURLSHOPT_SHARE)
	CURLSHOPT_UNSHARE    = int(C.CURLSHOPT_UNSHARE)
	CURLSHOPT_LOCKFUNC   = int(C.CURLSHOPT_LOCKFUNC)
	CURLSHOPT_UNLOCKFUNC = int(C.CURLSHOPT_UNLOCKFUNC)
	CURLSHOPT_USERDATA   = int(C.CURLSHOPT_USERDATA)

	CURL_LOCK_DATA_NONE        = C.CURL_LOCK_DATA_NONE
	CURL_LOCK_DATA_SHARE       = C.CURL_LOCK_DATA_SHARE
	CURL_LOCK_DATA_COOKIE      = C.CURL_LOCK_DATA_COOKIE
	CURL_LOCK_DATA_DNS         = C.CURL_LOCK_DATA_DNS
	CURL_LOCK_DATA_SSL_SESSION = C.CURL_LOCK_DATA_SSL_SESSION
	CURL_LOCK_DATA_CONNECT     = C.CURL_LOCK_DATA_CONNECT
	CURL_LOCK_DATA_PSL         = C.CURL_LOCK_DATA_PSL
)

func Curl_share_init() *Share {
	p := C.curl_share_init()
	if p == nil {
		return nil
	}
	return &Share{p: unsafe.Pointer(p)}
}

func (this *Share) Cleanup() CURLSHcode {
	if this == nil || this.p == nil {
		return CURLSHE_OK
	}
	code := CURLSHcode(C.curl_share_cleanup(this.p))
	this.p = nil
	return code
}

func Curl_share_strerror(code CURLSHcode) string {
	return C.GoString(C.curl_share_strerror(C.CURLSHcode(code)))
}
