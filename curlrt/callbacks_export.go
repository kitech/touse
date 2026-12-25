package curlrt

/*
#include "loader.h"
*/
import "C"
import (
	"runtime/cgo"
	"unsafe"
)

func callbackBytes(buf *C.char, size C.size_t, nitems C.size_t) []byte {
	n := int(size) * int(nitems)
	if n <= 0 || buf == nil {
		return nil
	}
	return unsafe.Slice((*byte)(unsafe.Pointer(buf)), n)
}

func runSizeCallback(cb func([]byte) int, buf *C.char, size C.size_t, nitems C.size_t) C.size_t {
	if cb == nil {
		return 0
	}
	data := callbackBytes(buf, size, nitems)
	n := cb(data)
	if n < 0 {
		return 0
	}
	if n > len(data) {
		n = len(data)
	}
	return C.size_t(n)
}

//export goCurlrtWriteCallback
func goCurlrtWriteCallback(buf *C.char, size C.size_t, nitems C.size_t, userdata unsafe.Pointer) C.size_t {
	cb, _ := cgo.Handle(uintptr(userdata)).Value().(WriteCallback)
	return runSizeCallback(cb, buf, size, nitems)
}

//export goCurlrtReadCallback
func goCurlrtReadCallback(buf *C.char, size C.size_t, nitems C.size_t, userdata unsafe.Pointer) C.size_t {
	cb, _ := cgo.Handle(uintptr(userdata)).Value().(ReadCallback)
	return runSizeCallback(cb, buf, size, nitems)
}

//export goCurlrtHeaderCallback
func goCurlrtHeaderCallback(buf *C.char, size C.size_t, nitems C.size_t, userdata unsafe.Pointer) C.size_t {
	cb, _ := cgo.Handle(uintptr(userdata)).Value().(HeaderCallback)
	return runSizeCallback(cb, buf, size, nitems)
}

//export goCurlrtProgressCallback
func goCurlrtProgressCallback(clientp unsafe.Pointer, dltotal C.curl_off_t, dlnow C.curl_off_t,
	ultotal C.curl_off_t, ulnow C.curl_off_t) C.int {
	cb, ok := cgo.Handle(uintptr(clientp)).Value().(ProgressCallback)
	if !ok || cb == nil {
		return 0
	}
	return C.int(cb(int64(dltotal), int64(dlnow), int64(ultotal), int64(ulnow)))
}
