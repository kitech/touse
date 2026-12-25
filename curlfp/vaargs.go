package curlfp

/*
#include <curl/curl.h>
#include <stdint.h>
#include <stdlib.h>

extern size_t goCurlWriteCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlReadCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern size_t goCurlHeaderCallback(char *buffer, size_t size, size_t nitems, void *userdata);
extern int goCurlProgressCallback(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
	curl_off_t ultotal, curl_off_t ulnow);

static CURLcode go_easy_setopt_long(void *h, int opt, long v) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, v);
}
static CURLcode go_easy_setopt_offt(void *h, int opt, curl_off_t v) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, v);
}
static CURLcode go_easy_setopt_string(void *h, int opt, const char *v) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, v);
}
static CURLcode go_easy_setopt_ptr(void *h, int opt, void *v) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, v);
}
static CURLcode go_easy_setopt_slist(void *h, int opt, struct curl_slist *v) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, v);
}
static CURLcode go_easy_setopt_mime(void *h, int opt, curl_mime *v) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, v);
}
static CURLcode go_easy_setopt_writefunction(void *h, int opt) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, (curl_write_callback)goCurlWriteCallback);
}
static CURLcode go_easy_setopt_readfunction(void *h, int opt) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, (curl_read_callback)goCurlReadCallback);
}
static CURLcode go_easy_setopt_headerfunction(void *h, int opt) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, (curl_write_callback)goCurlHeaderCallback);
}
static CURLcode go_easy_setopt_xferinfofunction(void *h, int opt) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, (curl_xferinfo_callback)goCurlProgressCallback);
}
static CURLcode go_easy_setopt_handle(void *h, int opt, uintptr_t v) {
	return curl_easy_setopt((CURL *)h, (CURLoption)opt, (void *)v);
}
static CURLcode go_easy_getinfo_long(void *h, int info, long *out) {
	return curl_easy_getinfo((CURL *)h, (CURLINFO)info, out);
}
static CURLcode go_easy_getinfo_offt(void *h, int info, curl_off_t *out) {
	return curl_easy_getinfo((CURL *)h, (CURLINFO)info, out);
}
static CURLcode go_easy_getinfo_double(void *h, int info, double *out) {
	return curl_easy_getinfo((CURL *)h, (CURLINFO)info, out);
}
static CURLcode go_easy_getinfo_string(void *h, int info, char **out) {
	return curl_easy_getinfo((CURL *)h, (CURLINFO)info, out);
}
static CURLcode go_easy_getinfo_slist(void *h, int info, struct curl_slist **out) {
	return curl_easy_getinfo((CURL *)h, (CURLINFO)info, out);
}
static CURLcode go_easy_getinfo_ptr(void *h, int info, void **out) {
	return curl_easy_getinfo((CURL *)h, (CURLINFO)info, out);
}
static CURLSHcode go_share_setopt_long(void *sh, int opt, long v) {
	return curl_share_setopt((CURLSH *)sh, (CURLSHoption)opt, v);
}
static CURLSHcode go_share_setopt_ptr(void *sh, int opt, void *v) {
	return curl_share_setopt((CURLSH *)sh, (CURLSHoption)opt, v);
}
static CURLMcode go_multi_setopt_long(void *m, int opt, long v) {
	return curl_multi_setopt((CURLM *)m, (CURLMoption)opt, v);
}
static CURLMcode go_multi_setopt_offt(void *m, int opt, curl_off_t v) {
	return curl_multi_setopt((CURLM *)m, (CURLMoption)opt, v);
}
static CURLMcode go_multi_setopt_ptr(void *m, int opt, void *v) {
	return curl_multi_setopt((CURLM *)m, (CURLMoption)opt, v);
}
*/
import "C"
import (
	"runtime/cgo"
	"unsafe"
)

type WriteCallback func(data []byte) int
type ReadCallback func(buf []byte) int
type HeaderCallback func(data []byte) int
type ProgressCallback func(dltotal int64, dlnow int64, ultotal int64, ulnow int64) int

const (
	curloptypeOffT   = int(C.CURLOPTTYPE_OFF_T)
	curloptypeBlob   = int(C.CURLOPTTYPE_BLOB)
	curlinfoTypeMask = int(C.CURLINFO_TYPEMASK)
	curlinfoString   = int(C.CURLINFO_STRING)
	curlinfoLong     = int(C.CURLINFO_LONG)
	curlinfoDouble   = int(C.CURLINFO_DOUBLE)
	curlinfoSlist    = int(C.CURLINFO_SLIST)
	curlinfoPtr      = int(C.CURLINFO_PTR)
	curlinfoOffT     = int(C.CURLINFO_OFF_T)
)

func (this *Easy) Setopt(option int, value any) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	switch v := value.(type) {
	case nil:
		return CURLcode(C.go_easy_setopt_ptr(this.p, C.int(option), nil))
	case Offt:
		return CURLcode(C.go_easy_setopt_offt(this.p, C.int(option), C.curl_off_t(v)))
	case bool:
		n := int64(0)
		if v {
			n = 1
		}
		return CURLcode(C.go_easy_setopt_long(this.p, C.int(option), C.long(n)))
	case int:
		return this.setoptInt(option, int64(v))
	case int8:
		return this.setoptInt(option, int64(v))
	case int16:
		return this.setoptInt(option, int64(v))
	case int32:
		return this.setoptInt(option, int64(v))
	case int64:
		return this.setoptInt(option, v)
	case uint:
		return this.setoptInt(option, int64(v))
	case uint8:
		return this.setoptInt(option, int64(v))
	case uint16:
		return this.setoptInt(option, int64(v))
	case uint32:
		return this.setoptInt(option, int64(v))
	case uint64:
		return this.setoptInt(option, int64(v))
	case string:
		cs := C.CString(v)
		if option == CURLOPT_POSTFIELDS || option == CURLOPT_ERRORBUFFER {
			this.allocs = append(this.allocs, unsafe.Pointer(cs))
		} else {
			defer C.free(unsafe.Pointer(cs))
		}
		return CURLcode(C.go_easy_setopt_string(this.p, C.int(option), cs))
	case []byte:
		buf := C.CBytes(v)
		this.allocs = append(this.allocs, buf)
		return CURLcode(C.go_easy_setopt_ptr(this.p, C.int(option), buf))
	case unsafe.Pointer:
		return CURLcode(C.go_easy_setopt_ptr(this.p, C.int(option), v))
	case *Slist:
		var p *C.struct_curl_slist
		if v != nil {
			p = (*C.struct_curl_slist)(v.p)
		}
		return CURLcode(C.go_easy_setopt_slist(this.p, C.int(option), p))
	case *Mime:
		var p *C.curl_mime
		if v != nil {
			p = (*C.curl_mime)(v.p)
		}
		return CURLcode(C.go_easy_setopt_mime(this.p, C.int(option), p))
	case WriteCallback:
		return this.setWriteCallback(v)
	case HeaderCallback:
		return this.setHeaderCallback(v)
	case ReadCallback:
		return this.setReadCallback(v)
	case ProgressCallback:
		return this.setProgressCallback(v)
	case func([]byte) int:
		switch option {
		case CURLOPT_WRITEFUNCTION:
			return this.setWriteCallback(v)
		case CURLOPT_HEADERFUNCTION:
			return this.setHeaderCallback(v)
		case CURLOPT_READFUNCTION:
			return this.setReadCallback(v)
		}
	case func(int64, int64, int64, int64) int:
		return this.setProgressCallback(v)
	}
	return CURLE_UNKNOWN_OPTION
}

func (this *Easy) setoptInt(option int, v int64) CURLcode {
	if option >= curloptypeOffT && option < curloptypeBlob {
		return CURLcode(C.go_easy_setopt_offt(this.p, C.int(option), C.curl_off_t(v)))
	}
	return CURLcode(C.go_easy_setopt_long(this.p, C.int(option), C.long(v)))
}

type callbackKind int

const (
	callbackWrite callbackKind = iota
	callbackHeader
	callbackRead
	callbackProgress
)

func (this *Easy) setCallback(cb any, kind callbackKind, dataOpt int, slot *callbackSlot) CURLcode {
	h := cgo.NewHandle(cb)
	var code CURLcode
	switch kind {
	case callbackWrite:
		code = CURLcode(C.go_easy_setopt_writefunction(this.p, C.int(CURLOPT_WRITEFUNCTION)))
	case callbackHeader:
		code = CURLcode(C.go_easy_setopt_headerfunction(this.p, C.int(CURLOPT_HEADERFUNCTION)))
	case callbackRead:
		code = CURLcode(C.go_easy_setopt_readfunction(this.p, C.int(CURLOPT_READFUNCTION)))
	case callbackProgress:
		code = CURLcode(C.go_easy_setopt_xferinfofunction(this.p, C.int(CURLOPT_XFERINFOFUNCTION)))
	}
	if code == CURLE_OK {
		code = CURLcode(C.go_easy_setopt_handle(this.p, C.int(dataOpt), C.uintptr_t(h)))
	}
	if code != CURLE_OK {
		h.Delete()
		return code
	}
	slot.set(h)
	return code
}

func (this *Easy) setWriteCallback(cb WriteCallback) CURLcode {
	return this.setCallback(cb, callbackWrite, CURLOPT_WRITEDATA, &this.writeSlot)
}

func (this *Easy) setHeaderCallback(cb HeaderCallback) CURLcode {
	return this.setCallback(cb, callbackHeader, CURLOPT_HEADERDATA, &this.headerSlot)
}

func (this *Easy) setReadCallback(cb ReadCallback) CURLcode {
	return this.setCallback(cb, callbackRead, CURLOPT_READDATA, &this.readSlot)
}

func (this *Easy) setProgressCallback(cb ProgressCallback) CURLcode {
	return this.setCallback(cb, callbackProgress, CURLOPT_XFERINFODATA, &this.progressSlot)
}

func (this *Easy) clearState() {
	this.writeSlot.clear()
	this.headerSlot.clear()
	this.readSlot.clear()
	this.progressSlot.clear()
	for _, p := range this.allocs {
		C.free(p)
	}
	this.allocs = nil
}

func (this *Easy) Getinfo(info int) (any, CURLcode) {
	if this == nil || this.p == nil {
		return nil, CURLE_OK
	}
	switch info & curlinfoTypeMask {
	case curlinfoLong:
		var out C.long
		code := CURLcode(C.go_easy_getinfo_long(this.p, C.int(info), &out))
		return int64(out), code
	case curlinfoOffT:
		var out C.curl_off_t
		code := CURLcode(C.go_easy_getinfo_offt(this.p, C.int(info), &out))
		return int64(out), code
	case curlinfoDouble:
		var out C.double
		code := CURLcode(C.go_easy_getinfo_double(this.p, C.int(info), &out))
		return float64(out), code
	case curlinfoString:
		var out *C.char
		code := CURLcode(C.go_easy_getinfo_string(this.p, C.int(info), &out))
		if out == nil {
			return "", code
		}
		return C.GoString(out), code
	case curlinfoSlist:
		switch info {
		case int(C.CURLINFO_COOKIELIST), int(C.CURLINFO_SSL_ENGINES):
			var out *C.struct_curl_slist
			code := CURLcode(C.go_easy_getinfo_slist(this.p, C.int(info), &out))
			if out == nil {
				return (*Slist)(nil), code
			}
			return &Slist{p: unsafe.Pointer(out)}, code
		}
		var out unsafe.Pointer
		code := CURLcode(C.go_easy_getinfo_ptr(this.p, C.int(info), &out))
		return out, code
	default:
		return nil, CURLE_UNKNOWN_OPTION
	}
}

func (this *Share) Setopt(option int, value any) CURLSHcode {
	if this == nil || this.p == nil {
		return CURLSHE_OK
	}
	switch v := value.(type) {
	case int:
		return CURLSHcode(C.go_share_setopt_long(this.p, C.int(option), C.long(v)))
	case int64:
		return CURLSHcode(C.go_share_setopt_long(this.p, C.int(option), C.long(v)))
	case uint:
		return CURLSHcode(C.go_share_setopt_long(this.p, C.int(option), C.long(v)))
	case unsafe.Pointer:
		return CURLSHcode(C.go_share_setopt_ptr(this.p, C.int(option), v))
	}
	return CURLSHcode(C.CURLSHE_BAD_OPTION)
}

func (this *Multi) Setopt(option int, value any) CURLMcode {
	if this == nil || this.p == nil {
		return CURLM_OK
	}
	switch v := value.(type) {
	case int:
		return CURLMcode(C.go_multi_setopt_long(this.p, C.int(option), C.long(v)))
	case int64:
		return CURLMcode(C.go_multi_setopt_long(this.p, C.int(option), C.long(v)))
	case Offt:
		return CURLMcode(C.go_multi_setopt_offt(this.p, C.int(option), C.curl_off_t(v)))
	case unsafe.Pointer:
		return CURLMcode(C.go_multi_setopt_ptr(this.p, C.int(option), v))
	}
	return CURLMcode(C.CURLM_BAD_FUNCTION_ARGUMENT)
}
