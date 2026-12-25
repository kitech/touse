package curlrt

/*
#include "loader.h"
*/
import "C"
import "unsafe"

func (this *Multi) Setopt(option int, value any) CURLMcode {
	if this == nil || this.p == nil {
		return CURLM_OK
	}
	switch v := value.(type) {
	case int:
		return CURLMcode(C.curlrt_multi_setopt_long(this.p, C.int(option), C.long(v)))
	case int64:
		if option >= curloptypeOffT && option < curloptypeBlob {
			return CURLMcode(C.curlrt_multi_setopt_offt(this.p, C.int(option), C.curl_off_t(v)))
		}
		return CURLMcode(C.curlrt_multi_setopt_long(this.p, C.int(option), C.long(v)))
	case Offt:
		return CURLMcode(C.curlrt_multi_setopt_offt(this.p, C.int(option), C.curl_off_t(v)))
	case unsafe.Pointer:
		return CURLMcode(C.curlrt_multi_setopt_ptr(this.p, C.int(option), v))
	default:
		return CURLMcode(2) // CURLM_UNKNOWN_OPTION-ish fallback
	}
}
