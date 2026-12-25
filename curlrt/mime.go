package curlrt

/*
#include "loader.h"
*/
import "C"
import "unsafe"

func (this *Easy) MimeInit() *Mime {
	if this == nil || this.p == nil {
		return nil
	}
	p := C.curlrt_mime_init(this.p)
	if p == nil {
		return nil
	}
	return &Mime{p: unsafe.Pointer(p)}
}

func (this *Mime) Free() {
	if this == nil || this.p == nil {
		return
	}
	C.curlrt_mime_free((*C.curl_mime)(this.p))
	this.p = nil
}

func (this *Mime) AddPart() *MimePart {
	if this == nil || this.p == nil {
		return nil
	}
	p := C.curlrt_mime_addpart((*C.curl_mime)(this.p))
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
	return CURLcode(C.curlrt_mime_name((*C.curl_mimepart)(this.p), cs))
}

func (this *MimePart) Filename(filename string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(filename)
	defer free()
	return CURLcode(C.curlrt_mime_filename((*C.curl_mimepart)(this.p), cs))
}

func (this *MimePart) Type(mimetype string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(mimetype)
	defer free()
	return CURLcode(C.curlrt_mime_type((*C.curl_mimepart)(this.p), cs))
}

func (this *MimePart) Encoder(encoding string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(encoding)
	defer free()
	return CURLcode(C.curlrt_mime_encoder((*C.curl_mimepart)(this.p), cs))
}

func (this *MimePart) Data(data []byte) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	var p *C.char
	if len(data) > 0 {
		p = (*C.char)(unsafe.Pointer(&data[0]))
	}
	return CURLcode(C.curlrt_mime_data((*C.curl_mimepart)(this.p), p, C.size_t(len(data))))
}

func (this *MimePart) Filedata(filename string) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	cs, free := cstr(filename)
	defer free()
	return CURLcode(C.curlrt_mime_filedata((*C.curl_mimepart)(this.p), cs))
}

func (this *MimePart) Headers(headers *Slist) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	var p *C.struct_curl_slist
	if headers != nil {
		p = (*C.struct_curl_slist)(headers.p)
	}
	return CURLcode(C.curlrt_mime_headers((*C.curl_mimepart)(this.p), p, 1))
}

func (this *MimePart) Subparts(subparts *Mime) CURLcode {
	if this == nil || this.p == nil {
		return CURLE_OK
	}
	if subparts == nil {
		return CURLcode(C.curlrt_mime_subparts((*C.curl_mimepart)(this.p), nil))
	}
	return CURLcode(C.curlrt_mime_subparts((*C.curl_mimepart)(this.p), (*C.curl_mime)(subparts.p)))
}
