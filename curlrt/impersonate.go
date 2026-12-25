package curlrt

/*
#include "loader.h"
*/
import "C"

func (this *Easy) Impersonate(target string, defaultHeaders bool) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	ensureLib()
	ctarget, free := cstr(target)
	defer free()
	dh := 0
	if defaultHeaders {
		dh = 1
	}
	return CURLcode(C.curlrt_easy_impersonate(this.p, ctarget, C.int(dh)))
}

func ImpersonateAvailable() bool {
	ensureLib()
	return C.curlrt_easy_impersonate_available() != 0
}
