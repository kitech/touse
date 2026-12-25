//go:build curlrt && !curlfp

package curlfp

var defaultLibCandidates = []string{
	"libcurl.so.4",
	"libcurl.so",
	"libcurl-impersonate.so.4",
	"libcurl-impersonate.so",
}
