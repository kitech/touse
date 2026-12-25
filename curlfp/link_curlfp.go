//go:build curlfp && !curlrt && !curlrt

package curlfp

/*
#cgo LDFLAGS: -L/usr/lib -lcurl-impersonate
*/
import "C"
