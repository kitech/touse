//go:build curlrt

package curlfp

/*
#cgo linux,!android LDFLAGS: -ldl
#cgo android LDFLAGS: -ldl
#cgo darwin LDFLAGS: -ldl
#include "backend_api.h"
#include "backend_curlrt_impl.h"
*/
import "C"
import (
	"errors"
	"log"
	"os"
	"unsafe"
)

func ensureBackend() {
	if C.rtfp_loaded() != 0 {
		return
	}
	if err := Load(""); err != nil {
		log.Fatalf("curlfp: 找不到可用的 curl 库: %v", err)
	}
}

func BackendKind() string { return "curlrt" }

// Load 显式指定 libcurl 路径/soname（可选）。不调用时首次使用符号会按默认候选加载。
// path 为空时使用 $CURLFP_LIB 或 tag 对应默认候选。
func Load(path string) error {
	if path == "" {
		path = os.Getenv("CURLFP_LIB")
	}
	if path != "" {
		return tryLoad(path)
	}
	for _, c := range defaultLibCandidates {
		if err := tryLoad(c); err == nil {
			return nil
		}
	}
	return lastDlErr()
}

func tryLoad(path string) error {
	cs := C.CString(path)
	defer C.free(unsafe.Pointer(cs))
	if C.rtfp_try_load(cs) != 0 {
		return lastDlErr()
	}
	return nil
}

func lastDlErr() error {
	msg := C.GoString(C.rtfp_last_error())
	if msg == "" {
		return errors.New("curlfp: libcurl not loaded")
	}
	return errors.New("curlfp: " + msg)
}
