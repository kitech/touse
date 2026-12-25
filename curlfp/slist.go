package curlfp

/*
#include "backend_api.h"

*/
import "C"
import "unsafe"

func (this *Slist) Append(s string) *Slist {
	ensureBackend()
	cs, free := cstr(s)
	defer free()
	var p *C.struct_curl_slist
	if this != nil {
		p = (*C.struct_curl_slist)(this.p)
	}
	r := C.rtfp_slist_append(p, cs)
	if r == nil {
		return nil
	}
	return &Slist{p: unsafe.Pointer(r)}
}

func (this *Slist) Free() {
	if this == nil || this.p == nil {
		return
	}
	C.rtfp_slist_free_all((*C.struct_curl_slist)(this.p))
	this.p = nil
}
