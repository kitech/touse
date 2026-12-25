package curlfp

/*
#include <curl/curl.h>
#include <stdlib.h>
*/
import "C"
import "unsafe"

type Mime struct {
	p unsafe.Pointer
}

type MimePart struct {
	p unsafe.Pointer
}

func (this *Easy) MimeInit() *Mime {
	if this == nil || this.p == nil {
		return nil
	}
	p := C.curl_mime_init(this.p)
	if p == nil {
		return nil
	}
	return &Mime{p: unsafe.Pointer(p)}
}

func (this *Mime) Free() {
	if this == nil || this.p == nil {
		return
	}
	C.curl_mime_free((*C.struct_curl_mime)(this.p))
	this.p = nil
}

func (this *Mime) AddPart() *MimePart {
	if this == nil || this.p == nil {
		return nil
	}
	p := C.curl_mime_addpart((*C.struct_curl_mime)(this.p))
	if p == nil {
		return nil
	}
	return &MimePart{p: unsafe.Pointer(p)}
}

func (this *MimePart) Name(name string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(name)
	defer free()
	return CURLcode(C.curl_mime_name((*C.struct_curl_mimepart)(this.p), cs))
}

func (this *MimePart) Filename(filename string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(filename)
	defer free()
	return CURLcode(C.curl_mime_filename((*C.struct_curl_mimepart)(this.p), cs))
}

func (this *MimePart) Type(mimetype string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(mimetype)
	defer free()
	return CURLcode(C.curl_mime_type((*C.struct_curl_mimepart)(this.p), cs))
}

func (this *MimePart) Encoder(encoding string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(encoding)
	defer free()
	return CURLcode(C.curl_mime_encoder((*C.struct_curl_mimepart)(this.p), cs))
}

func (this *MimePart) Data(data []byte) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	var p *C.char
	if len(data) > 0 {
		p = (*C.char)(unsafe.Pointer(&data[0]))
	}
	return CURLcode(C.curl_mime_data((*C.struct_curl_mimepart)(this.p), p, C.size_t(len(data))))
}

func (this *MimePart) Filedata(filename string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(filename)
	defer free()
	return CURLcode(C.curl_mime_filedata((*C.struct_curl_mimepart)(this.p), cs))
}

func (this *MimePart) Headers(headers *Slist) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	var p *C.struct_curl_slist
	if headers != nil {
		p = (*C.struct_curl_slist)(headers.p)
	}
	return CURLcode(C.curl_mime_headers((*C.struct_curl_mimepart)(this.p), p, 1))
}

func (this *MimePart) Subparts(subparts *Mime) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	if subparts == nil {
		return CURLcode(C.curl_mime_subparts((*C.struct_curl_mimepart)(this.p), nil))
	}
	return CURLcode(C.curl_mime_subparts((*C.struct_curl_mimepart)(this.p),
		(*C.struct_curl_mime)(subparts.p)))
}
