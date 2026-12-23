package curlfp

import (
	"os"
	"strings"
	"testing"
)

func TestMain(m *testing.M) {
	if code := Curl_global_init(CURL_GLOBAL_DEFAULT); code != CURLE_OK {
		println("curl_global_init failed:", Curl_easy_strerror(code))
		os.Exit(1)
	}
	rc := m.Run()
	Curl_global_cleanup()
	os.Exit(rc)
}

func TestVersion(t *testing.T) {
	v := Curl_version()
	if v == "" || !strings.HasPrefix(v, "libcurl/") {
		t.Fatalf("Curl_version=%q", v)
	}
	info := Curl_version_info(CURLVERSION_NOW)
	if info == nil {
		t.Fatal("Curl_version_info nil")
	}
	if got := VersionInfoVersion(info); got == "" {
		t.Fatal("VersionInfoVersion empty")
	}
	t.Logf("version=%q info=%q ssl=%q z=%q features=%#x", v, VersionInfoVersion(info),
		VersionInfoSSLVersion(info), VersionInfoLibzVersion(info), VersionInfoFeatures(info))
}

func TestEasyLifecycleAndEscape(t *testing.T) {
	e := Curl_easy_init()
	if e == nil {
		t.Fatal("Curl_easy_init nil")
	}
	esc := e.Escape("a b&c/d")
	if esc != "a%20b%26c%2Fd" {
		t.Fatalf("Escape=%q", esc)
	}
	if got := e.Unescape(esc); got != "a b&c/d" {
		t.Fatalf("Unescape=%q", got)
	}
	dup := e.DupHandle()
	if dup == nil {
		t.Fatal("DupHandle nil")
	}
	dup.Reset()
	dup.Cleanup()
	e.Cleanup()
}

func TestURLAPI(t *testing.T) {
	u := Curl_url()
	if u == nil {
		t.Fatal("Curl_url nil")
	}
	defer u.Cleanup()
	if code := u.Set(CURLUPART_URL, "https://example.com:8443/a/b?x=1#frag", 0); code != CURLUE_OK {
		t.Fatalf("URL Set: %d %s", int(code), Curl_url_strerror(code))
	}
	if got, code := u.Get(CURLUPART_URL, 0); code != CURLUE_OK || got != "https://example.com:8443/a/b?x=1#frag" {
		t.Fatalf("URL Get=%q code=%d", got, int(code))
	}
	if host, _ := u.Get(CURLUPART_HOST, 0); host != "example.com" {
		t.Fatalf("host=%q", host)
	}
	if path, _ := u.Get(CURLUPART_PATH, 0); path != "/a/b" {
		t.Fatalf("path=%q", path)
	}
	if query, _ := u.Get(CURLUPART_QUERY, 0); query != "x=1" {
		t.Fatalf("query=%q", query)
	}
	if code := u.Set(CURLUPART_PATH, "/changed", 0); code != CURLUE_OK {
		t.Fatalf("Set path failed: %d", int(code))
	}
	u2 := u.Dup()
	if u2 == nil {
		t.Fatal("Dup nil")
	}
	defer u2.Cleanup()
	if got, _ := u2.Get(CURLUPART_URL, 0); !strings.Contains(got, "/changed") {
		t.Fatalf("dup URL=%q", got)
	}
}

func TestSlistAndMime(t *testing.T) {
	var list *Slist
	list = list.Append("X-One: 1")
	list = list.Append("X-Two: 2")
	if list == nil {
		t.Fatal("slist append nil")
	}
	list.Free()

	e := Curl_easy_init()
	if e == nil {
		t.Fatal("Curl_easy_init nil")
	}
	defer e.Cleanup()
	mime := e.MimeInit()
	if mime == nil {
		t.Fatal("MimeInit nil")
	}
	part := mime.AddPart()
	if part == nil {
		t.Fatal("AddPart nil")
	}
	if code := part.Name("field"); code != CURLE_OK {
		t.Fatalf("Name: %v", Curl_easy_strerror(code))
	}
	if code := part.Data([]byte("value123")); code != CURLE_OK {
		t.Fatalf("Data: %v", Curl_easy_strerror(code))
	}
	mime.Free()
}

func TestMultiAndShare(t *testing.T) {
	m := Curl_multi_init()
	if m == nil {
		t.Fatal("Curl_multi_init nil")
	}
	running, code := m.Perform()
	if code != CURLM_OK || running != 0 {
		t.Fatalf("empty multi perform running=%d code=%d", running, int(code))
	}
	if _, code := m.Wait(0); code != CURLM_OK {
		t.Fatalf("Wait: %d", int(code))
	}
	if code := m.Wakeup(); code != CURLM_OK {
		t.Fatalf("Wakeup: %d", int(code))
	}
	if code := m.Cleanup(); code != CURLM_OK {
		t.Fatalf("Cleanup: %d", int(code))
	}

	sh := Curl_share_init()
	if sh == nil {
		t.Fatal("Curl_share_init nil")
	}
	if code := sh.Cleanup(); code != CURLSHE_OK {
		t.Fatalf("share cleanup: %d %s", int(code), Curl_share_strerror(code))
	}
}
