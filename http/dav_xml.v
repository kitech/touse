module http

import encoding.base64
import os
import time
import touse.xml.expat

const dav_uri = 'DAV:'
const dav_props_file = '.touse-dav-props'
const dav_allprop_order = ['resourcetype', 'displayname', 'getcontentlength', 'getcontenttype',
	'getlastmodified', 'getetag', 'creationdate']
const dav_protected_props = ['resourcetype', 'displayname', 'getcontentlength', 'getcontenttype',
	'getlastmodified', 'getetag', 'creationdate']

fn dav_reserved_rel(rel string) bool {
	return rel == dav_props_file || rel.starts_with(dav_props_file + '.')
		|| rel.starts_with(dav_props_file + '/')
}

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
	mode    DavPropmode
	props   []DavProp
	include []DavProp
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

struct DavPropUpdate {
	prop   DavProp
	remove bool
	inner  string
}

struct DavPropStat {
	status    int
	props     []DavPropValue
	condition string
}

struct DavItem {
	href    string
	status  int
	found   []DavPropValue
	missing []DavProp
	failed  []DavPropStat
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
	mut include := []DavProp{}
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
			'include' {
				if !have_mode || mode != .allprop {
					return error('include requires allprop')
				}
				for p in child.children {
					add_dav_prop(mut include, p.uri, p.local)
				}
			}
			else {}
		}
	}
	if !have_mode {
		return error('missing propfind mode')
	}
	return PropfindRequest{
		mode:    mode
		props:   props
		include: include
	}
}

fn parse_proppatch(body string) ![]DavPropUpdate {
	if body.trim_space() == '' {
		return error('empty proppatch')
	}
	doc := expat.parse(body) or { return error('invalid XML: ${err.msg()}') }
	if doc.root.uri != dav_uri || doc.root.local != 'propertyupdate' {
		return error('expected DAV:propertyupdate')
	}
	mut updates := []DavPropUpdate{}
	for op in doc.root.children {
		if op.uri != dav_uri {
			continue
		}
		if op.local != 'set' && op.local != 'remove' {
			return error('unexpected propertyupdate child')
		}
		remove := op.local == 'remove'
		mut have_prop := false
		for child in op.children {
			if child.uri != dav_uri || child.local != 'prop' {
				continue
			}
			if have_prop {
				return error('multiple prop elements')
			}
			have_prop = true
			for p in child.children {
				if p.local == '' {
					return error('empty property name')
				}
				updates << DavPropUpdate{
					prop:   DavProp{
						uri:   p.uri
						local: p.local
					}
					remove: remove
					inner:  if remove { '' } else { dav_inner_xml(p) }
				}
			}
		}
		if !have_prop {
			return error('missing prop element')
		}
	}
	if updates.len == 0 {
		return error('empty propertyupdate')
	}
	return updates
}

fn dav_is_protected(uri string, local string) bool {
	if uri != dav_uri {
		return false
	}
	for p in dav_protected_props {
		if p == local {
			return true
		}
	}
	return false
}

fn dav_inner_xml(node expat.XNode) string {
	if node.children.len == 0 {
		return dav_xml_escape(node.text)
	}
	mut out := ''
	for child in node.children {
		out += dav_element_xml(child)
	}
	return out
}

fn dav_element_xml(node expat.XNode) string {
	name := node.local
	if name == '' {
		return ''
	}
	mut attrs := ''
	if node.uri != '' {
		attrs += ' xmlns="${dav_xml_escape(node.uri)}"'
	}
	for a in node.attrs {
		if a.uri != '' {
			attrs += ' xmlns:${a.local}="${dav_xml_escape(a.uri)}"'
		}
		attrs += ' ${a.local}="${dav_xml_escape(a.value)}"'
	}
	if node.children.len == 0 {
		if node.text == '' {
			return '<${name}${attrs}/>'
		}
		return '<${name}${attrs}>${dav_xml_escape(node.text)}</${name}>'
	}
	mut inner := ''
	for child in node.children {
		inner += dav_element_xml(child)
	}
	return '<${name}${attrs}>${inner}</${name}>'
}

fn dav_props_encode_field(s string) string {
	if s == '' {
		return ''
	}
	return base64.encode(s.bytes())
}

fn dav_props_decode_field(s string) string {
	if s == '' {
		return ''
	}
	decoded := base64.decode(s)
	if decoded.len == 0 {
		return ''
	}
	return decoded.bytestr()
}

fn dav_props_load(root string) map[string][]DavPropValue {
	mut props := map[string][]DavPropValue{}
	path := os.join_path(root, dav_props_file)
	if os.is_link(path) || !os.exists(path) {
		return props
	}
	data := os.read_file(path) or { return props }
	for line in data.split_into_lines() {
		if line == '' || line.starts_with('#') {
			continue
		}
		fields := line.split('\t')
		if fields.len != 4 {
			continue
		}
		rel := dav_props_decode_field(fields[0])
		uri := dav_props_decode_field(fields[1])
		local := dav_props_decode_field(fields[2])
		inner := dav_props_decode_field(fields[3])
		if local == '' {
			continue
		}
		mut list := props[rel]
		list << DavPropValue{
			uri:   uri
			local: local
			inner: inner
		}
		props[rel] = list
	}
	return props
}

fn dav_props_save(root string, props map[string][]DavPropValue) ! {
	path := os.join_path(root, dav_props_file)
	mut lines := []string{}
	mut keys := props.keys()
	keys.sort()
	for rel in keys {
		for p in props[rel] {
			if p.local == '' {
				continue
			}
			lines << '${dav_props_encode_field(rel)}\t${dav_props_encode_field(p.uri)}\t${dav_props_encode_field(p.local)}\t${dav_props_encode_field(p.inner)}'
		}
	}
	if lines.len == 0 {
		if os.exists(path) {
			os.rm(path)!
		}
		return
	}
	tmp := '${path}.tmp-${time.now().unix_nano()}'
	os.write_file(tmp, lines.join('\n') + '\n') or {
		os.rm(tmp) or {}
		return err
	}
	os.rename(tmp, path) or {
		os.rm(tmp) or {}
		return err
	}
}

fn dav_props_for(dead map[string][]DavPropValue, rel string) []DavPropValue {
	return dead[rel].clone()
}

fn dav_props_apply(mut props map[string][]DavPropValue, rel string, u DavPropUpdate) {
	mut list := props[rel]
	mut out := []DavPropValue{cap: list.len + 1}
	mut found := false
	for p in list {
		if p.uri == u.prop.uri && p.local == u.prop.local {
			found = true
			if !u.remove {
				out << DavPropValue{
					uri:   p.uri
					local: p.local
					inner: u.inner
				}
			}
		} else {
			out << p
		}
	}
	if !found && !u.remove {
		out << DavPropValue{
			uri:   u.prop.uri
			local: u.prop.local
			inner: u.inner
		}
	}
	if out.len == 0 {
		props.delete(rel)
	} else {
		props[rel] = out
	}
}

fn dav_props_delete_subtree(mut props map[string][]DavPropValue, rel string) {
	mut keys := []string{}
	for k in props.keys() {
		if k == rel || k.starts_with(rel + '/') {
			keys << k
		}
	}
	for k in keys {
		props.delete(k)
	}
}

fn dav_props_transfer(mut props map[string][]DavPropValue, src_rel string, dst_rel string, recursive bool, is_move bool) {
	dav_props_delete_subtree(mut props, dst_rel)
	mut keys := props.keys()
	keys.sort()
	for k in keys {
		if k == src_rel || (recursive && k.starts_with(src_rel + '/')) {
			suffix := k[src_rel.len..]
			props[dst_rel + suffix] = props[k].clone()
			if is_move {
				props.delete(k)
			}
		}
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
			inner = time.unix(res.mtime).format_rfc3339()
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

fn dav_find_value(res DavResource, dead []DavPropValue, p DavProp) ?DavPropValue {
	if p.uri == dav_uri {
		if v := dav_live_value(res, p.local, false) {
			return v
		}
	}
	for d in dead {
		if d.uri == p.uri && d.local == p.local {
			return d
		}
	}
	return none
}

fn dav_item_found(mut item DavItem, v DavPropValue) {
	for p in item.found {
		if p.uri == v.uri && p.local == v.local {
			return
		}
	}
	item.found << v
}

fn dav_item_missing(mut item DavItem, p DavProp) {
	for q in item.missing {
		if q.uri == p.uri && q.local == p.local {
			return
		}
	}
	item.missing << p
}

fn dav_propfind_item(res DavResource, req PropfindRequest, dead []DavPropValue) DavItem {
	mut item := DavItem{
		href: res.href
	}
	match req.mode {
		.allprop {
			for local in dav_allprop_order {
				if v := dav_live_value(res, local, false) {
					dav_item_found(mut item, v)
				}
			}
			for p in dead {
				dav_item_found(mut item, p)
			}
			for p in req.include {
				if v := dav_find_value(res, dead, p) {
					dav_item_found(mut item, v)
				} else {
					dav_item_missing(mut item, p)
				}
			}
		}
		.propname {
			for local in dav_allprop_order {
				if v := dav_live_value(res, local, true) {
					dav_item_found(mut item, v)
				}
			}
			for p in dead {
				dav_item_found(mut item, DavPropValue{
					uri:   p.uri
					local: p.local
				})
			}
		}
		.prop {
			for p in req.props {
				if v := dav_find_value(res, dead, p) {
					dav_item_found(mut item, v)
				} else {
					dav_item_missing(mut item, p)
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

fn dav_write_propstat(out_ []u8, status int, props []DavPropValue, condition string) []u8 {
	mut out := out_.clone()
	out << dav_xml_indent(2).bytes()
	out << '<D:propstat>'.bytes()
	out << dav_xml_indent(3).bytes()
	out << '<D:prop>'.bytes()
	for p in props {
		dav_write_prop(p, mut out, 4)
	}
	out << dav_xml_indent(3).bytes()
	out << '</D:prop>'.bytes()
	out << dav_xml_indent(3).bytes()
	out << '<D:status>HTTP/1.1 ${status} ${status_text(status)}</D:status>'.bytes()
	if condition != '' {
		out << dav_xml_indent(3).bytes()
		out << '<D:error>'.bytes()
		out << dav_xml_indent(4).bytes()
		out << '<D:${condition}/>'.bytes()
		out << dav_xml_indent(3).bytes()
		out << '</D:error>'.bytes()
	}
	out << dav_xml_indent(2).bytes()
	out << '</D:propstat>'.bytes()
	return out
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
				out = dav_write_propstat(out, 200, it.found, '')
			}
			if it.missing.len > 0 {
				mut missing := []DavPropValue{cap: it.missing.len}
				for p in it.missing {
					missing << DavPropValue{
						uri:   p.uri
						local: p.local
					}
				}
				out = dav_write_propstat(out, 404, missing, '')
			}
			for fs in it.failed {
				out = dav_write_propstat(out, fs.status, fs.props, fs.condition)
			}
			if it.found.len == 0 && it.missing.len == 0 && it.failed.len == 0 {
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
