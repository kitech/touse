package curlrt

/*
#include "loader.h"
*/
import "C"

func Multi_init() *Multi {
	ensureLib()
	p := C.curlrt_multi_init()
	if p == nil {
		return nil
	}
	return &Multi{p: p}
}

func (this *Multi) Cleanup() CURLMcode {
	if this == nil || this.p == nil {
		return CURLM_OK
	}
	code := CURLMcode(C.curlrt_multi_cleanup(this.p))
	this.p = nil
	return code
}

func (this *Multi) AddHandle(easy *Easy) CURLMcode {
	if this == nil || this.p == nil || easy == nil || easy.p == nil {
		return CURLM_OK
	}
	return CURLMcode(C.curlrt_multi_add_handle(this.p, easy.p))
}

func (this *Multi) RemoveHandle(easy *Easy) CURLMcode {
	if this == nil || this.p == nil || easy == nil || easy.p == nil {
		return CURLM_OK
	}
	return CURLMcode(C.curlrt_multi_remove_handle(this.p, easy.p))
}

func (this *Multi) Perform() (int, CURLMcode) {
	if this == nil || this.p == nil {
		return 0, CURLM_OK
	}
	var running C.int
	code := CURLMcode(C.curlrt_multi_perform(this.p, &running))
	return int(running), code
}

func (this *Multi) Wait(timeoutMs int) (int, CURLMcode) {
	if this == nil || this.p == nil {
		return 0, CURLM_OK
	}
	var numfds C.int
	code := CURLMcode(C.curlrt_multi_wait(this.p, nil, 0, C.int(timeoutMs), &numfds))
	return int(numfds), code
}

func (this *Multi) Poll(timeoutMs int) (int, CURLMcode) {
	if this == nil || this.p == nil {
		return 0, CURLM_OK
	}
	var numfds C.int
	code := CURLMcode(C.curlrt_multi_poll(this.p, nil, 0, C.int(timeoutMs), &numfds))
	return int(numfds), code
}

func (this *Multi) Timeout() (int, CURLMcode) {
	if this == nil || this.p == nil {
		return 0, CURLM_OK
	}
	var timeout C.long
	code := CURLMcode(C.curlrt_multi_timeout(this.p, &timeout))
	return int(timeout), code
}

func (this *Multi) Wakeup() CURLMcode {
	if this == nil || this.p == nil {
		return CURLM_OK
	}
	return CURLMcode(C.curlrt_multi_wakeup(this.p))
}
