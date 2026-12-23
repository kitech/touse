package curlfp

/*
#include <curl/curl.h>
#include <stdlib.h>
#include <stdint.h>
*/
import "C"
import (
	"runtime/cgo"
	"unsafe"
)

type CURLcode = C.CURLcode
type curl_off_t = C.curl_off_t

// cstr 返回 C 字符串与对应的释放函数。
func cstr(s string) (*C.char, func()) {
	p := C.CString(s)
	return p, func() { C.free(unsafe.Pointer(p)) }
}

// Offt 用于显式指定 curl_off_t 类型选项值。
type Offt int64

type callbackSlot struct {
	h  cgo.Handle
	ok bool
}

func (s *callbackSlot) set(h cgo.Handle) {
	if s.ok {
		s.h.Delete()
	}
	s.h, s.ok = h, true
}

func (s *callbackSlot) clear() {
	if s.ok {
		s.h.Delete()
		s.h, s.ok = 0, false
	}
}

// Easy 包裹 libcurl 的 CURL* 句柄；方法直接调用 cgo。
type Easy struct {
	p unsafe.Pointer

	writeSlot    callbackSlot
	headerSlot   callbackSlot
	readSlot     callbackSlot
	progressSlot callbackSlot
	allocs       []unsafe.Pointer
}

type Slist struct {
	p unsafe.Pointer
}

// ---- 常用常量 ----

const (
	CURLE_OK                   = CURLcode(C.CURLE_OK)
	CURLE_WRITE_ERROR          = CURLcode(C.CURLE_WRITE_ERROR)
	CURLE_READ_ERROR           = CURLcode(C.CURLE_READ_ERROR)
	CURLE_ABORTED_BY_CALLBACK  = CURLcode(C.CURLE_ABORTED_BY_CALLBACK)
	CURLE_UNSUPPORTED_PROTOCOL = CURLcode(C.CURLE_UNSUPPORTED_PROTOCOL)
	CURLE_URL_MALFORMAT        = CURLcode(C.CURLE_URL_MALFORMAT)
	CURLE_UNKNOWN_OPTION       = CURLcode(C.CURLE_UNKNOWN_OPTION)
)

const (
	CURL_GLOBAL_DEFAULT = C.CURL_GLOBAL_DEFAULT
	CURL_GLOBAL_ALL     = C.CURL_GLOBAL_ALL
	CURL_GLOBAL_NOTHING = C.CURL_GLOBAL_NOTHING
)

const (
	CURLOPT_URL                 = int(C.CURLOPT_URL)
	CURLOPT_WRITEDATA           = int(C.CURLOPT_WRITEDATA)
	CURLOPT_WRITEFUNCTION       = int(C.CURLOPT_WRITEFUNCTION)
	CURLOPT_READDATA            = int(C.CURLOPT_READDATA)
	CURLOPT_READFUNCTION        = int(C.CURLOPT_READFUNCTION)
	CURLOPT_HEADERDATA          = int(C.CURLOPT_HEADERDATA)
	CURLOPT_HEADERFUNCTION      = int(C.CURLOPT_HEADERFUNCTION)
	CURLOPT_XFERINFOFUNCTION    = int(C.CURLOPT_XFERINFOFUNCTION)
	CURLOPT_XFERINFODATA        = int(C.CURLOPT_XFERINFODATA)
	CURLOPT_NOPROGRESS          = int(C.CURLOPT_NOPROGRESS)
	CURLOPT_POST                = int(C.CURLOPT_POST)
	CURLOPT_POSTFIELDS          = int(C.CURLOPT_POSTFIELDS)
	CURLOPT_COPYPOSTFIELDS      = int(C.CURLOPT_COPYPOSTFIELDS)
	CURLOPT_UPLOAD              = int(C.CURLOPT_UPLOAD)
	CURLOPT_POSTFIELDSIZE       = int(C.CURLOPT_POSTFIELDSIZE)
	CURLOPT_POSTFIELDSIZE_LARGE = int(C.CURLOPT_POSTFIELDSIZE_LARGE)
	CURLOPT_HTTPGET             = int(C.CURLOPT_HTTPGET)
	CURLOPT_HTTPHEADER          = int(C.CURLOPT_HTTPHEADER)
	CURLOPT_FOLLOWLOCATION      = int(C.CURLOPT_FOLLOWLOCATION)
	CURLOPT_MAXREDIRS           = int(C.CURLOPT_MAXREDIRS)
	CURLOPT_TIMEOUT             = int(C.CURLOPT_TIMEOUT)
	CURLOPT_TIMEOUT_MS          = int(C.CURLOPT_TIMEOUT_MS)
	CURLOPT_CONNECTTIMEOUT      = int(C.CURLOPT_CONNECTTIMEOUT)
	CURLOPT_USERAGENT           = int(C.CURLOPT_USERAGENT)
	CURLOPT_NOBODY              = int(C.CURLOPT_NOBODY)
	CURLOPT_VERBOSE             = int(C.CURLOPT_VERBOSE)
	CURLOPT_CUSTOMREQUEST       = int(C.CURLOPT_CUSTOMREQUEST)
	CURLOPT_ERRORBUFFER         = int(C.CURLOPT_ERRORBUFFER)
	CURLOPT_SHARE               = int(C.CURLOPT_SHARE)
	CURLOPT_ACCEPT_ENCODING     = int(C.CURLOPT_ACCEPT_ENCODING)
	CURLOPT_MIMEPOST            = int(C.CURLOPT_MIMEPOST)
	CURLOPT_HTTP_VERSION        = int(C.CURLOPT_HTTP_VERSION)
)

const (
	CURLINFO_RESPONSE_CODE   = int(C.CURLINFO_RESPONSE_CODE)
	CURLINFO_EFFECTIVE_URL   = int(C.CURLINFO_EFFECTIVE_URL)
	CURLINFO_CONTENT_TYPE    = int(C.CURLINFO_CONTENT_TYPE)
	CURLINFO_TOTAL_TIME      = int(C.CURLINFO_TOTAL_TIME)
	CURLINFO_SIZE_DOWNLOAD_T = int(C.CURLINFO_SIZE_DOWNLOAD_T)
	CURLINFO_HEADER_SIZE     = int(C.CURLINFO_HEADER_SIZE)
	CURLINFO_REDIRECT_COUNT  = int(C.CURLINFO_REDIRECT_COUNT)
	CURLINFO_HTTP_VERSION    = int(C.CURLINFO_HTTP_VERSION)
)

const (
	CURL_HTTP_VERSION_1_1 = C.CURL_HTTP_VERSION_1_1
	CURLVERSION_NOW       = int(C.CURLVERSION_NOW)
)
