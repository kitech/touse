module expat

#flag -lexpat
#include <expat.h>

const max_depth = 64
const max_nodes = 100000
const max_text = 16 * 1024 * 1024

type StartElementFn = fn (voidptr, &char, &&char)

type EndElementFn = fn (voidptr, &char)

type CharDataFn = fn (voidptr, &char, int)

type DoctypeFn = fn (voidptr, &char, &char, &char, int)

fn C.XML_ParserCreateNS(enc voidptr, sep u8) voidptr
fn C.XML_ParserFree(p voidptr)
fn C.XML_SetUserData(p voidptr, ud voidptr)
fn C.XML_SetElementHandler(p voidptr, start StartElementFn, end EndElementFn)
fn C.XML_SetCharacterDataHandler(p voidptr, cb CharDataFn)
fn C.XML_SetStartDoctypeDeclHandler(p voidptr, cb DoctypeFn)
fn C.XML_SetParamEntityParsing(p voidptr, parsing int)
fn C.XML_Parse(p voidptr, data &char, len int, is_final int) int
fn C.XML_StopParser(p voidptr, resumable int)
fn C.XML_GetErrorCode(p voidptr) int
fn C.XML_ErrorString(code int) &char
fn C.XML_GetCurrentLineNumber(p voidptr) u64
fn C.XML_GetCurrentColumnNumber(p voidptr) u64

// Attr is one parsed attribute. Namespaced attribute names are split into
// uri and local; unprefixed attributes have an empty uri.
pub struct Attr {
pub:
	uri   string
	local string
	value string
}

// XNode is one element of a parsed document.
pub struct XNode {
pub mut:
	uri      string
	local    string
	attrs    []Attr
	children []XNode
	text     string
}

// Document is a parsed XML document with a single root element.
pub struct Document {
pub:
	root XNode
}

// ParseError reports a malformed or rejected document.
pub struct ParseError {
pub:
	code    int
	message string
	line    int
	column  int
}

pub fn (e ParseError) msg() string {
	return 'expat: ${e.message} (line ${e.line}, column ${e.column})'
}

pub fn (e ParseError) code() int {
	return e.code
}

struct RawNode {
mut:
	uri      string
	local    string
	attrs    []Attr
	children []int
	texts    []string
}

struct ParseCtx {
mut:
	parser    voidptr
	nodes     []RawNode
	stack     []int
	root      int
	have_root bool
	text_len  int
	err       string
}

fn (mut c ParseCtx) fail(message string) {
	if c.err == '' {
		c.err = message
	}
	if c.parser != 0 {
		C.XML_StopParser(c.parser, 0)
	}
}

fn split_expanded(full string) (string, string) {
	i := full.index_u8(0x01)
	if i < 0 {
		return '', full
	}
	return full[..i], full[i + 1..]
}

fn expat_start(ud voidptr, name &char, atts &&char) {
	mut ctx := unsafe { &ParseCtx(ud) }
	if ctx.err != '' {
		return
	}
	if ctx.stack.len >= max_depth {
		ctx.fail('element depth limit exceeded')
		return
	}
	full := unsafe { cstring_to_vstring(name) }
	uri, local := split_expanded(full)
	mut attrs := []Attr{}
	av := unsafe { &voidptr(atts) }
	mut i := 0
	for av[i] != nil {
		an := unsafe { av[i] }
		aval := unsafe { av[i + 1] }
		aname := unsafe { cstring_to_vstring(&char(an)) }
		auri, alocal := split_expanded(aname)
		attrs << Attr{
			uri:   auri
			local: alocal
			value: unsafe { cstring_to_vstring(&char(aval)) }
		}
		i += 2
	}
	if ctx.nodes.len >= max_nodes {
		ctx.fail('element count limit exceeded')
		return
	}
	idx := ctx.nodes.len
	ctx.nodes << RawNode{
		uri:   uri
		local: local
		attrs: attrs
	}
	if ctx.stack.len == 0 {
		if ctx.have_root {
			ctx.fail('multiple root elements')
			return
		}
		ctx.root = idx
		ctx.have_root = true
	} else {
		parent := ctx.stack[ctx.stack.len - 1]
		ctx.nodes[parent].children << idx
	}
	ctx.stack << idx
}

fn expat_end(ud voidptr, name &char) {
	mut ctx := unsafe { &ParseCtx(ud) }
	if ctx.err != '' {
		return
	}
	if ctx.stack.len == 0 {
		ctx.fail('unexpected end element')
		return
	}
	ctx.stack.pop()
}

fn expat_text(ud voidptr, s &char, len int) {
	mut ctx := unsafe { &ParseCtx(ud) }
	if ctx.err != '' || len <= 0 || ctx.stack.len == 0 {
		return
	}
	ctx.text_len += len
	if ctx.text_len > max_text {
		ctx.fail('text limit exceeded')
		return
	}
	top := ctx.stack[ctx.stack.len - 1]
	ctx.nodes[top].texts << unsafe { byteptr(s).vstring_with_len(len) }
}

fn expat_doctype(ud voidptr, name &char, sysid &char, pubid &char, has_internal_subset int) {
	mut ctx := unsafe { &ParseCtx(ud) }
	ctx.fail('DOCTYPE is not allowed')
}

fn build_node(nodes []RawNode, idx int) XNode {
	mut n := XNode{
		uri:      nodes[idx].uri
		local:    nodes[idx].local
		attrs:    nodes[idx].attrs
		text:     nodes[idx].texts.join('')
		children: []XNode{cap: nodes[idx].children.len}
	}
	for ci in nodes[idx].children {
		n.children << build_node(nodes, ci)
	}
	return n
}

// parse parses a namespace-aware XML document. The namespace separator is
// stripped from element and attribute names and exposed as uri plus local.
// DOCTYPE declarations, external entities, oversized depth, node count and
// text are rejected.
pub fn parse(data string) !Document {
	parser := C.XML_ParserCreateNS(nil, 0x01)
	if parser == nil {
		return error('expat: cannot create parser')
	}
	mut ctx := ParseCtx{
		parser: parser
	}
	defer {
		C.XML_ParserFree(parser)
	}
	C.XML_SetUserData(parser, voidptr(&ctx))
	C.XML_SetElementHandler(parser, StartElementFn(expat_start), EndElementFn(expat_end))
	C.XML_SetCharacterDataHandler(parser, CharDataFn(expat_text))
	C.XML_SetStartDoctypeDeclHandler(parser, DoctypeFn(expat_doctype))
	C.XML_SetParamEntityParsing(parser, 0)
	ptr := if data.len > 0 { &char(data.str) } else { &char(nil) }
	if C.XML_Parse(parser, ptr, data.len, 1) == 0 {
		if ctx.err != '' {
			return IError(ParseError{
				message: ctx.err
			})
		}
		code := C.XML_GetErrorCode(parser)
		return IError(ParseError{
			code:    int(code)
			message: unsafe { cstring_to_vstring(C.XML_ErrorString(code)) }
			line:    int(C.XML_GetCurrentLineNumber(parser))
			column:  int(C.XML_GetCurrentColumnNumber(parser))
		})
	}
	if ctx.err != '' {
		return IError(ParseError{
			message: ctx.err
		})
	}
	if !ctx.have_root {
		return IError(ParseError{
			message: 'empty document'
		})
	}
	return Document{
		root: build_node(ctx.nodes, ctx.root)
	}
}
