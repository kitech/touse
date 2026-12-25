package curlrt

/*
#include "loader.h"
*/
import "C"
import "unsafe"

func Share_init() *Share {
	ensureLib()
	p := C.curlrt_share_init()
	if p == nil {
		return nil
	}
	return &Share{p: p}
}

func (this *Share) Cleanup() CURLSHcode {
	if this == nil || this.p == nil {
		return 0
	}
	code := CURLSHcode(C.curlrt_share_cleanup(this.p))
	this.p = nil
	return code
}

func (this *Share) Setopt(option int, value any) CURLSHcode {
	if this == nil || this.p == nil {
		return 0
	}
	switch v := value.(type) {
	case int:
		return CURLSHcode(C.curlrt_share_setopt_long(this.p, C.int(option), C.long(v)))
	case int64:
		return CURLSHcode(C.curlrt_share_setopt_long(this.p, C.int(option), C.long(v)))
	case unsafe.Pointer:
		return CURLSHcode(C.curlrt_share_setopt_ptr(this.p, C.int(option), v))
	default:
		return CURLSHcode(1)
	}
}

func Share_strerror(code CURLSHcode) string {
	ensureLib()
	p := C.curlrt_share_strerror(C.CURLSHcode(code))
	if p == nil {
		return "curl share error"
	}
	return C.GoString(p)
}
