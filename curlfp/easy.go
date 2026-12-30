package curlfp

/*

#cgo android CFLAGS: -I/home/me/aprog/cxvendor/vendor/include

#include "backend_api.h"

*/
import "C"
import "unsafe"

type VersionInfo = C.curl_version_info_data

// ---- 全局 API ----

func Global_init(flags int64) CURLcode {
	ensureBackend()
	return CURLcode(C.rtfp_global_init(C.long(flags)))
}

func Global_cleanup() {
	C.rtfp_global_cleanup()
}

func Version() string {
	ensureBackend()
	return C.GoString(C.rtfp_version())
}

func Version_info(age int) *VersionInfo {
	ensureBackend()
	return C.rtfp_version_info(C.CURLversion(age))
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

func Easy_strerror(code CURLcode) string {
	ensureBackend()
	return C.GoString(C.rtfp_easy_strerror(C.CURLcode(code)))
}

func Free(p unsafe.Pointer) {
	ensureBackend()
	C.rtfp_free(p)
}

// ---- Easy 生命周期 ----

func Easy_init() *Easy {
	ensureBackend()
	p := C.rtfp_easy_init()
	if p == nil {
		return nil
	}
	return &Easy{p: p}
}

func (this *Easy) Cleanup() {
	if this == nil || this.p == nil {
		return
	}
	this.clearState()
	C.rtfp_easy_cleanup(this.p)
	this.p = nil
}

func (this *Easy) Reset() {
	if this == nil || this.p == nil {
		return
	}
	this.clearState()
	C.rtfp_easy_reset(this.p)
}

func (this *Easy) DupHandle() *Easy {
	if this == nil || this.p == nil || len(this.allocs) > 0 {
		return nil
	}
	p := C.rtfp_easy_duphandle(this.p)
	if p == nil {
		return nil
	}
	dup := &Easy{p: p}
	if this.writeSlot.ok {
		if dup.setWriteCallback(this.writeSlot.h.Value().(WriteCallback)) != CURLE_OK {
			dup.Cleanup()
			return nil
		}
	}
	if this.headerSlot.ok {
		if dup.setHeaderCallback(this.headerSlot.h.Value().(HeaderCallback)) != CURLE_OK {
			dup.Cleanup()
			return nil
		}
	}
	if this.readSlot.ok {
		if dup.setReadCallback(this.readSlot.h.Value().(ReadCallback)) != CURLE_OK {
			dup.Cleanup()
			return nil
		}
	}
	if this.progressSlot.ok {
		if dup.setProgressCallback(this.progressSlot.h.Value().(ProgressCallback)) != CURLE_OK {
			dup.Cleanup()
			return nil
		}
	}
	return dup
}

// ---- Easy 操作 ----

func (this *Easy) Perform() CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	return CURLcode(C.rtfp_easy_perform(this.p))
}

func (this *Easy) Pause(bitmask int) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	return CURLcode(C.rtfp_easy_pause(this.p, C.int(bitmask)))
}

func (this *Easy) Upkeep() CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	return CURLcode(C.rtfp_easy_upkeep(this.p))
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
	code := CURLcode(C.rtfp_easy_send(this.p, p, C.size_t(len(buf)), &sent))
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
	code := CURLcode(C.rtfp_easy_recv(this.p, p, C.size_t(len(buf)), &n))
	return int(n), code
}

func (this *Easy) Escape(str string) string {
	if this == nil || this.p == nil {
		return ""
	}
	cs, free := cstr(str)
	defer free()
	p := C.rtfp_easy_escape(this.p, cs, C.int(len(str)))
	if p == nil {
		return ""
	}
	defer C.rtfp_free(unsafe.Pointer(p))
	return C.GoString(p)
}

func (this *Easy) Unescape(str string) string {
	if this == nil || this.p == nil {
		return ""
	}
	cs, free := cstr(str)
	defer free()
	var outLen C.int
	p := C.rtfp_easy_unescape(this.p, cs, C.int(len(str)), &outLen)
	if p == nil {
		return ""
	}
	defer C.rtfp_free(unsafe.Pointer(p))
	return C.GoStringN(p, outLen)
}
