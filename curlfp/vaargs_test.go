package curlfp

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"unsafe"
)

func newAnyTestServer() *httptest.Server {
	mux := http.NewServeMux()
	mux.HandleFunc("/hello", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Test-Header", "yes")
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Write([]byte("hello world"))
	})
	mux.HandleFunc("/redirect", func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "/hello", http.StatusFound)
	})
	mux.HandleFunc("/post", func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		w.Write([]byte("POST:" + string(b) + ":" + r.Header.Get("X-One") + ":" + r.Header.Get("X-Two")))
	})
	mux.HandleFunc("/mime", func(w http.ResponseWriter, r *http.Request) {
		if err := r.ParseMultipartForm(1 << 20); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		w.Write([]byte("MIME:" + r.FormValue("field")))
	})
	return httptest.NewServer(mux)
}

func TestAnyGetPostRedirect(t *testing.T) {
	srv := newAnyTestServer()
	defer srv.Close()
	e := Easy_init()
	if e == nil {
		t.Fatal("Easy_init nil")
	}
	defer e.Cleanup()
	var body, headers bytes.Buffer
	if code := e.Setopt(CURLOPT_WRITEFUNCTION, WriteCallback(func(data []byte) int {
		n, _ := body.Write(data)
		return n
	})); code != CURLE_OK {
		t.Fatalf("Setopt write: %s", Easy_strerror(code))
	}
	if code := e.Setopt(CURLOPT_HEADERFUNCTION, HeaderCallback(func(data []byte) int {
		n, _ := headers.Write(data)
		return n
	})); code != CURLE_OK {
		t.Fatalf("Setopt header: %s", Easy_strerror(code))
	}
	if code := e.Setopt(CURLOPT_URL, srv.URL+"/hello"); code != CURLE_OK {
		t.Fatalf("Setopt URL: %s", Easy_strerror(code))
	}
	if code := e.Perform(); code != CURLE_OK {
		t.Fatalf("Perform: %s", Easy_strerror(code))
	}
	if body.String() != "hello world" || !strings.Contains(headers.String(), "X-Test-Header: yes") {
		t.Fatalf("body=%q headers=%q", body.String(), headers.String())
	}
	codeVal, code := e.Getinfo(CURLINFO_RESPONSE_CODE)
	if code != CURLE_OK || codeVal.(int64) != 200 {
		t.Fatalf("response code=%v code=%d", codeVal, code)
	}
	if eff, _ := e.Getinfo(CURLINFO_EFFECTIVE_URL); eff.(string) != srv.URL+"/hello" {
		t.Fatalf("effective URL=%v", eff)
	}
	if tm, _ := e.Getinfo(CURLINFO_TOTAL_TIME); tm.(float64) < 0 {
		t.Fatalf("total time=%v", tm)
	}
	if dl, _ := e.Getinfo(CURLINFO_SIZE_DOWNLOAD_T); dl.(int64) != 11 {
		t.Fatalf("download size=%v", dl)
	}

	var h *Slist
	h = h.Append("X-One: 1")
	h = h.Append("X-Two: 2")
	defer h.Free()
	var body2 bytes.Buffer
	e2 := Easy_init()
	defer e2.Cleanup()
	e2.Setopt(CURLOPT_WRITEFUNCTION, func(data []byte) int { n, _ := body2.Write(data); return n })
	e2.Setopt(CURLOPT_URL, srv.URL+"/post")
	e2.Setopt(CURLOPT_POST, 1)
	e2.Setopt(CURLOPT_HTTPHEADER, h)
	post := []byte("abc=123")
	if code := e2.Setopt(CURLOPT_POSTFIELDS, post); code != CURLE_OK {
		t.Fatalf("POSTFIELDS: %s", Easy_strerror(code))
	}
	e2.Setopt(CURLOPT_POSTFIELDSIZE, len(post))
	if code := e2.Perform(); code != CURLE_OK {
		t.Fatalf("Perform POST: %s", Easy_strerror(code))
	}
	if body2.String() != "POST:abc=123:1:2" {
		t.Fatalf("POST=%q", body2.String())
	}

	var body3 bytes.Buffer
	e3 := Easy_init()
	defer e3.Cleanup()
	e3.Setopt(CURLOPT_WRITEFUNCTION, func(data []byte) int { n, _ := body3.Write(data); return n })
	e3.Setopt(CURLOPT_URL, srv.URL+"/redirect")
	e3.Setopt(CURLOPT_FOLLOWLOCATION, true)
	if code := e3.Perform(); code != CURLE_OK {
		t.Fatalf("Perform redirect: %s", Easy_strerror(code))
	}
	if body3.String() != "hello world" {
		t.Fatalf("redirect body=%q", body3.String())
	}
	if rc, _ := e3.Getinfo(CURLINFO_REDIRECT_COUNT); rc.(int64) != 1 {
		t.Fatalf("redirect count=%v", rc)
	}

	var body4 bytes.Buffer
	e4 := Easy_init()
	defer e4.Cleanup()
	e4.Setopt(CURLOPT_WRITEFUNCTION, func(data []byte) int { n, _ := body4.Write(data); return n })
	mime := e4.MimeInit()
	part := mime.AddPart()
	part.Name("field")
	part.Data([]byte("value123"))
	e4.Setopt(CURLOPT_MIMEPOST, mime)
	e4.Setopt(CURLOPT_URL, srv.URL+"/mime")
	if code := e4.Perform(); code != CURLE_OK {
		t.Fatalf("Perform MIME: %s", Easy_strerror(code))
	}
	if body4.String() != "MIME:value123" {
		t.Fatalf("MIME body=%q", body4.String())
	}
	mime.Free()
	_ = unsafe.Pointer(nil)
}
