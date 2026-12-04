module http

import time
import touse.xml.expat

const dav_uri = 'DAV:'
const dav_allprop_order = ['resourcetype', 'displayname', 'getcontentlength', 'getcontenttype',
	'getlastmodified', 'getetag', 'creationdate']

enum DavPropmode {
	allprop
	prop
	propname
}

struct DavProp {
	uri   string
	local string
}

struct PropfindRequest {
	mode  DavPropmode
	props []DavProp
}

struct DavResource {
	href         string
	name         string
	is_dir       bool
	size         i64
	mtime        i64
	ctime        i64
	etag         string
	content_type string
}

struct DavPropValue {
	uri   string
	local string
	inner string
}

struct DavItem {
	href    string
	status  int
	found   []DavPropValue
	missing []DavProp
}

fn add_dav_prop(mut props []DavProp, uri string, local string) {
	for p in props {
		if p.uri == uri && p.local == local {
			return
		}
	}
	props << DavProp{
		uri:   uri
		local: local
	}
}

fn parse_propfind(body string) !PropfindRequest {
	if body.trim_space() == '' {
		return PropfindRequest{
			mode: .allprop
		}
	}
	doc := expat.parse(body) or { return error('invalid XML: ${err.msg()}') }
	if doc.root.uri != dav_uri || doc.root.local != 'propfind' {
		return error('expected DAV:propfind')
	}
	mut mode := DavPropmode.allprop
	mut have_mode := false
	mut props := []DavProp{}
	for child in doc.root.children {
		if child.uri != dav_uri {
			continue
		}
		match child.local {
			'prop' {
				if have_mode {
					return error('multiple propfind modes')
				}
				have_mode = true
				mode = .prop
				for p in child.children {
					add_dav_prop(mut props, p.uri, p.local)
				}
			}
			'allprop' {
				if have_mode {
					return error('multiple propfind modes')
				}
				have_mode = true
				mode = .allprop
			}
			'propname' {
				if have_mode {
					return error('multiple propfind modes')
				}
				have_mode = true
				mode = .propname
			}
			else {}
		}
	}
	if !have_mode {
		return error('missing propfind mode')
	}
	return PropfindRequest{
		mode:  mode
		props: props
	}
}

fn dav_live_supported(uri string, local string, is_dir bool) bool {
	if uri != dav_uri {
		return false
	}
	return match local {
		'resourcetype', 'displayname', 'getcontenttype', 'getlastmodified', 'getetag',
		'creationdate' {
			true
		}
		'getcontentlength' {
			!is_dir
		}
		else {
			false
		}
	}
}

fn dav_live_value(res DavResource, local string, propname bool) ?DavPropValue {
	if !dav_live_supported(dav_uri, local, res.is_dir) {
		return none
	}
	if propname {
		return DavPropValue{
			uri:   dav_uri
			local: local
		}
	}
	mut inner := ''
	match local {
		'resourcetype' {
			inner = if res.is_dir { '<D:collection/>' } else { '' }
		}
		'displayname' {
			inner = dav_xml_escape(res.name)
		}
		'getcontentlength' {
			inner = res.size.str()
		}
		'getcontenttype' {
			inner = dav_xml_escape(res.content_type)
		}
		'getlastmodified' {
			inner = time.unix(res.mtime).http_header_string()
		}
		'getetag' {
			inner = dav_xml_escape(res.etag)
		}
		'creationdate' {
			inner = time.unix(res.ctime).format_rfc3339()
		}
		else {
			return none
		}
	}
	return DavPropValue{
		uri:   dav_uri
		local: local
		inner: inner
	}
}

fn dav_propfind_item(res DavResource, req PropfindRequest) DavItem {
	mut item := DavItem{
		href: res.href
	}
	match req.mode {
		.allprop {
			for local in dav_allprop_order {
				if v := dav_live_value(res, local, false) {
					item.found << v
				}
			}
		}
		.propname {
			for local in dav_allprop_order {
				if v := dav_live_value(res, local, true) {
					item.found << v
				}
			}
		}
		.prop {
			for p in req.props {
				if p.uri == dav_uri {
					if v := dav_live_value(res, p.local, false) {
						item.found << v
					} else {
						item.missing << p
					}
				} else {
					item.missing << p
				}
			}
		}
	}
	return item
}

fn dav_xml_escape(s string) string {
	mut out := []u8{cap: s.len + 8}
	for c in s {
		match c {
			`&` { out << '&amp;'.bytes() }
			`<` { out << '&lt;'.bytes() }
			`>` { out << '&gt;'.bytes() }
			`"` { out << '&quot;'.bytes() }
			`'` { out << '&#39;'.bytes() }
			else { out << c }
		}
	}
	return out.bytestr()
}

fn dav_xml_indent(level int) string {
	return '\n' + '  '.repeat(level)
}

fn dav_write_prop(p DavPropValue, mut out []u8, level int) {
	mut name := p.local
	mut attrs := ''
	if p.uri == dav_uri {
		name = 'D:${p.local}'
	} else if p.uri != '' {
		name = 'N:${p.local}'
		attrs = ' xmlns:N="${dav_xml_escape(p.uri)}"'
	}
	out << dav_xml_indent(level).bytes()
	if p.inner == '' {
		out << '<${name}${attrs}/>'.bytes()
	} else if p.inner.starts_with('<') {
		out << '<${name}${attrs}>'.bytes()
		out << dav_xml_indent(level + 1).bytes()
		out << p.inner.bytes()
		out << dav_xml_indent(level).bytes()
		out << '</${name}>'.bytes()
	} else {
		out << '<${name}${attrs}>${p.inner}</${name}>'.bytes()
	}
}

fn dav_multistatus(items []DavItem) string {
	mut out := []u8{cap: 1024}
	out << '<?xml version="1.0" encoding="utf-8"?>'.bytes()
	out << dav_xml_indent(0).bytes()
	out << '<D:multistatus xmlns:D="DAV:">'.bytes()
	for it in items {
		out << dav_xml_indent(1).bytes()
		out << '<D:response>'.bytes()
		out << dav_xml_indent(2).bytes()
		out << '<D:href>${dav_xml_escape(it.href)}</D:href>'.bytes()
		if it.status != 0 {
			out << dav_xml_indent(2).bytes()
			out << '<D:status>HTTP/1.1 ${it.status} ${status_text(it.status)}</D:status>'.bytes()
		} else {
			if it.found.len > 0 {
				out << dav_xml_indent(2).bytes()
				out << '<D:propstat>'.bytes()
				out << dav_xml_indent(3).bytes()
				out << '<D:prop>'.bytes()
				for p in it.found {
					dav_write_prop(p, mut out, 4)
				}
				out << dav_xml_indent(3).bytes()
				out << '</D:prop>'.bytes()
				out << dav_xml_indent(3).bytes()
				out << '<D:status>HTTP/1.1 200 OK</D:status>'.bytes()
				out << dav_xml_indent(2).bytes()
				out << '</D:propstat>'.bytes()
			}
			if it.missing.len > 0 {
				out << dav_xml_indent(2).bytes()
				out << '<D:propstat>'.bytes()
				out << dav_xml_indent(3).bytes()
				out << '<D:prop>'.bytes()
				for p in it.missing {
					dav_write_prop(DavPropValue{
						uri:   p.uri
						local: p.local
					}, mut out, 4)
				}
				out << dav_xml_indent(3).bytes()
				out << '</D:prop>'.bytes()
				out << dav_xml_indent(3).bytes()
				out << '<D:status>HTTP/1.1 404 Not Found</D:status>'.bytes()
				out << dav_xml_indent(2).bytes()
				out << '</D:propstat>'.bytes()
			}
			if it.found.len == 0 && it.missing.len == 0 {
				out << dav_xml_indent(2).bytes()
				out << '<D:propstat>'.bytes()
				out << dav_xml_indent(3).bytes()
				out << '<D:prop/>'.bytes()
				out << dav_xml_indent(3).bytes()
				out << '<D:status>HTTP/1.1 200 OK</D:status>'.bytes()
				out << dav_xml_indent(2).bytes()
				out << '</D:propstat>'.bytes()
			}
		}
		out << dav_xml_indent(1).bytes()
		out << '</D:response>'.bytes()
	}
	out << dav_xml_indent(0).bytes()
	out << '</D:multistatus>'.bytes()
	out << '\n'.bytes()
	return out.bytestr()
}
