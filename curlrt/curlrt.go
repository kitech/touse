package curlrt

/*
#cgo linux,!android LDFLAGS: -ldl
#cgo android LDFLAGS: -ldl
#cgo darwin LDFLAGS: -ldl
#include "loader.h"
*/
import "C"
import (
	"errors"
	"log"
	"os"
	"runtime/cgo"
	"unsafe"
)

var (
	ErrNotLoaded    = errors.New("curlrt: libcurl not loaded")
	ErrSymbol       = errors.New("curlrt: symbol not found")
	ErrNilHandle    = errors.New("curlrt: nil handle")
)

type CURLcode = C.CURLcode
type CURLMcode = C.CURLMcode
type CURLSHcode = C.CURLSHcode
type curl_off_t = C.curl_off_t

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

// Easy 包裹 libcurl 的 CURL* 句柄；方法通过 libdl 动态加载的符号调用。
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

type Multi struct {
	p unsafe.Pointer
}

type Share struct {
	p unsafe.Pointer
}

type Mime struct {
	p unsafe.Pointer
}

type MimePart struct {
	p unsafe.Pointer
}

func cstr(s string) (*C.char, func()) {
	p := C.CString(s)
	return p, func() { C.free(unsafe.Pointer(p)) }
}

func lastErr() error {
	msg := C.GoString(C.curlrt_last_error())
	if msg == "" {
		return ErrNotLoaded
	}
	return errors.New("curlrt: " + msg)
}

func codeErr(code CURLcode) error {
	if code == CURLE_OK {
		return nil
	}
	return &Error{Code: code}
}

type Error struct {
	Code CURLcode
}

func (e *Error) Error() string {
	return Easy_strerror(e.Code)
}

// Load 显式指定 libcurl 路径/soname（可选）。不调用时首次使用符号会按默认候选加载。
// path 为空时使用 $CURLRT_LIB 或 tag 对应默认候选。
func Load(path string) error {
	if path == "" {
		path = os.Getenv("CURLRT_LIB")
	}
	if path != "" {
		cs := C.CString(path)
		defer C.free(unsafe.Pointer(cs))
		if C.curlrt_set_lib(cs) != 0 {
			return lastErr()
		}
		return nil
	}
	for _, c := range defaultLibCandidates {
		cs := C.CString(c)
		r := C.curlrt_try_load(cs)
		C.free(unsafe.Pointer(cs))
		if r == 0 {
			return nil
		}
	}
	return lastErr()
}

func ensureLib() {
	// 快路径：已加载
	if C.curlrt_loaded() != 0 {
		return
	}
	if err := Load(""); err != nil {
		log.Fatalf("curlrt: 找不到可用的 curl 库: %v", err)
	}
}

const (
	CURLE_OK                   = CURLcode(C.CURLE_OK)
	CURLE_WRITE_ERROR          = CURLcode(C.CURLE_WRITE_ERROR)
	CURLE_READ_ERROR           = CURLcode(C.CURLE_READ_ERROR)
	CURLE_ABORTED_BY_CALLBACK  = CURLcode(C.CURLE_ABORTED_BY_CALLBACK)
	CURLE_UNSUPPORTED_PROTOCOL = CURLcode(C.CURLE_UNSUPPORTED_PROTOCOL)
	CURLE_URL_MALFORMAT        = CURLcode(C.CURLE_URL_MALFORMAT)
	CURLE_COULDNT_CONNECT      = CURLcode(C.CURLE_COULDNT_CONNECT)
	CURLE_FAILED_INIT          = CURLcode(C.CURLE_FAILED_INIT)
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
	CURLOPT_CONNECTTIMEOUT_MS   = int(C.CURLOPT_CONNECTTIMEOUT_MS)
	CURLOPT_USERAGENT           = int(C.CURLOPT_USERAGENT)
	CURLOPT_NOBODY              = int(C.CURLOPT_NOBODY)
	CURLOPT_VERBOSE             = int(C.CURLOPT_VERBOSE)
	CURLOPT_CUSTOMREQUEST       = int(C.CURLOPT_CUSTOMREQUEST)
	CURLOPT_ERRORBUFFER         = int(C.CURLOPT_ERRORBUFFER)
	CURLOPT_SHARE               = int(C.CURLOPT_SHARE)
	CURLOPT_ACCEPT_ENCODING     = int(C.CURLOPT_ACCEPT_ENCODING)
	CURLOPT_MIMEPOST            = int(C.CURLOPT_MIMEPOST)
	CURLOPT_HTTP_VERSION        = int(C.CURLOPT_HTTP_VERSION)
	CURLOPT_SSL_VERIFYPEER      = int(C.CURLOPT_SSL_VERIFYPEER)
	CURLOPT_SSL_VERIFYHOST      = int(C.CURLOPT_SSL_VERIFYHOST)
	CURLOPT_CAINFO              = int(C.CURLOPT_CAINFO)
	CURLOPT_PROXY               = int(C.CURLOPT_PROXY)
	CURLOPT_COOKIE              = int(C.CURLOPT_COOKIE)
	CURLOPT_COOKIEFILE          = int(C.CURLOPT_COOKIEFILE)
	CURLOPT_COOKIEJAR           = int(C.CURLOPT_COOKIEJAR)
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

const (
	CURLM_OK                 = CURLMcode(C.CURLM_OK)
	CURLM_CALL_MULTI_PERFORM = CURLMcode(C.CURLM_CALL_MULTI_PERFORM)
	CURLM_BAD_HANDLE         = CURLMcode(C.CURLM_BAD_HANDLE)
)

func Global_init(flags int64) CURLcode {
	ensureLib()
	return CURLcode(C.curlrt_global_init(C.long(flags)))
}

func Global_cleanup() {
	if C.curlrt_loaded() == 0 {
		return
	}
	C.curlrt_global_cleanup()
}

func Version() string {
	ensureLib()
	return C.GoString(C.curlrt_version())
}

func Easy_strerror(code CURLcode) string {
	ensureLib()
	p := C.curlrt_easy_strerror(C.CURLcode(code))
	if p == nil {
		return "curl error"
	}
	return C.GoString(p)
}

func Multi_strerror(code CURLMcode) string {
	ensureLib()
	p := C.curlrt_multi_strerror(C.CURLMcode(code))
	if p == nil {
		return "curl multi error"
	}
	return C.GoString(p)
}
