//go:build curlfp

package curlfp

/*
#include <curl/curl.h>
#include <stdlib.h>

// 上游 curl-impersonate 补丁中的当前签名：
// CURL_EXTERN CURLcode curl_easy_impersonate(CURL *curl, const char *target,
//                                            int default_headers);
extern CURLcode curl_easy_impersonate(CURL *curl, const char *target,
	int default_headers);
*/
import "C"
import "unsafe"

func (this *Easy) Impersonate(target string, defaultHeaders bool) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	ctarget := C.CString(target)
	defer C.free(unsafe.Pointer(ctarget))
	dh := 0
	if defaultHeaders {
		dh = 1
	}
	return CURLcode(C.curl_easy_impersonate(this.p, ctarget, C.int(dh)))
}
