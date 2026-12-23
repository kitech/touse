//go:build curlfp

package curlfp

import "testing"

func TestImpersonate(t *testing.T) {
	e := Curl_easy_init()
	if e == nil {
		t.Fatal("Curl_easy_init nil")
	}
	defer e.Cleanup()
	code := e.Impersonate("chrome136", true)
	if code != CURLE_OK {
		t.Fatalf("Impersonate failed: %d %s", int(code), Curl_easy_strerror(code))
	}
	t.Log("impersonate chrome136 ok")
}
