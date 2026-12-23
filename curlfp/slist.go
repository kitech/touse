package curlfp

/*
#include <curl/curl.h>
#include <stdlib.h>
*/
import "C"
import "unsafe"

func (this *Slist) Append(s string) *Slist {
	cs := C.CString(s)
	defer C.free(unsafe.Pointer(cs))
	var p *C.struct_curl_slist
	if this != nil {
		p = (*C.struct_curl_slist)(this.p)
	}
	r := C.curl_slist_append(p, cs)
	if r == nil {
		return nil
	}
	return &Slist{p: unsafe.Pointer(r)}
}

func (this *Slist) Free() {
	if this == nil || this.p == nil {
		return
	}
	C.curl_slist_free_all((*C.struct_curl_slist)(this.p))
	this.p = nil
}
