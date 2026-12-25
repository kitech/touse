package curlfp

/*
#include "backend_api.h"
*/
import "C"

func (this *Easy) Impersonate(target string, defaultHeaders bool) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	ctarget, free := cstr(target)
	defer free()
	dh := 0
	if defaultHeaders {
		dh = 1
	}
	return CURLcode(C.rtfp_easy_impersonate(this.p, ctarget, C.int(dh)))
}
