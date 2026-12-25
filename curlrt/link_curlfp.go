//go:build curlfp

package curlrt

var defaultLibCandidates = []string{
	"libcurl-impersonate.so.4",
	"libcurl-impersonate.so",
	"libcurl.so.4",
	"libcurl.so",
}
