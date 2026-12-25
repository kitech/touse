//go:build !curlfp && !curlrt && !curlrt

package curlfp

/*
#cgo LDFLAGS: -lcurl
*/
import "C"
