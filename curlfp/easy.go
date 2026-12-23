package curlfp

/*
#include <curl/curl.h>
#include <stdlib.h>
*/
import "C"
import "unsafe"

type VersionInfo = C.curl_version_info_data

// ---- 全局 API ----

func Curl_global_init(flags int64) CURLcode {
	return CURLcode(C.curl_global_init(C.long(flags)))
}

func Curl_global_cleanup() {
	C.curl_global_cleanup()
}

func Curl_version() string {
	return C.GoString(C.curl_version())
}

func Curl_version_info(age int) *VersionInfo {
	return C.curl_version_info(C.CURLversion(age))
}

func VersionInfoVersion(info *VersionInfo) string {
	if info == nil {
		return ""
	}
	return C.GoString(info.version)
}

func VersionInfoSSLVersion(info *VersionInfo) string {
	if info == nil || info.ssl_version == nil {
		return ""
	}
	return C.GoString(info.ssl_version)
}

func VersionInfoLibzVersion(info *VersionInfo) string {
	if info == nil || info.libz_version == nil {
		return ""
	}
	return C.GoString(info.libz_version)
}

func VersionInfoFeatures(info *VersionInfo) uint {
	if info == nil {
		return 0
	}
	return uint(info.features)
}

func Curl_easy_strerror(code CURLcode) string {
	return C.GoString(C.curl_easy_strerror(C.CURLcode(code)))
}

func Curl_free(p unsafe.Pointer) {
	C.curl_free(p)
}

// ---- Easy 生命周期 ----

func Curl_easy_init() *Easy {
	p := C.curl_easy_init()
	if p == nil {
		return nil
	}
	return &Easy{p: p}
}

func (this *Easy) Cleanup() {
	if this == nil || this.p == nil {
		return
	}
	C.curl_easy_cleanup(this.p)
	this.p = nil
}

func (this *Easy) Reset() {
	if this == nil || this.p == nil {
		return
	}
	C.curl_easy_reset(this.p)
}

func (this *Easy) DupHandle() *Easy {
	if this == nil || this.p == nil {
		return nil
	}
	p := C.curl_easy_duphandle(this.p)
	if p == nil {
		return nil
	}
	return &Easy{p: p}
}

// ---- Easy 操作 ----

func (this *Easy) Perform() CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	return CURLcode(C.curl_easy_perform(this.p))
}

func (this *Easy) Pause(bitmask int) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	return CURLcode(C.curl_easy_pause(this.p, C.int(bitmask)))
}

func (this *Easy) Upkeep() CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	return CURLcode(C.curl_easy_upkeep(this.p))
}

func (this *Easy) Send(buf []byte) (int, CURLcode) {
	if this == nil || this.p == nil {
		return 0, CURLE_OK
	}
	var p unsafe.Pointer
	if len(buf) > 0 {
		p = unsafe.Pointer(&buf[0])
	}
	var sent C.size_t
	code := CURLcode(C.curl_easy_send(this.p, p, C.size_t(len(buf)), &sent))
	return int(sent), code
}

func (this *Easy) Recv(buf []byte) (int, CURLcode) {
	if this == nil || this.p == nil {
		return 0, CURLE_OK
	}
	var p unsafe.Pointer
	if len(buf) > 0 {
		p = unsafe.Pointer(&buf[0])
	}
	var n C.size_t
	code := CURLcode(C.curl_easy_recv(this.p, p, C.size_t(len(buf)), &n))
	return int(n), code
}

func (this *Easy) Escape(str string) string {
	if this == nil || this.p == nil {
		return ""
	}
	cstr := C.CString(str)
	defer C.free(unsafe.Pointer(cstr))
	p := C.curl_easy_escape(this.p, cstr, C.int(len(str)))
	if p == nil {
		return ""
	}
	defer C.curl_free(unsafe.Pointer(p))
	return C.GoString(p)
}

func (this *Easy) Unescape(str string) string {
	if this == nil || this.p == nil {
		return ""
	}
	cstr := C.CString(str)
	defer C.free(unsafe.Pointer(cstr))
	var outLen C.int
	p := C.curl_easy_unescape(this.p, cstr, C.int(len(str)), &outLen)
	if p == nil {
		return ""
	}
	defer C.curl_free(unsafe.Pointer(p))
	return C.GoStringN(p, outLen)
}
