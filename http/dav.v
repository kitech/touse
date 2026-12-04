module http

import encoding.base64
import net.urllib
import os
import strconv
import time

const dav_allow = 'OPTIONS, GET, HEAD, PROPFIND, PROPPATCH, MKCOL, PUT, DELETE, COPY, MOVE'
const dav_proxy_headers = ['via', 'forwarded', 'x-forwarded-for', 'x-forwarded-proto', 'x-real-ip']

// AuthOptions is passed to DavAuthHook for every WebDAV request.
pub struct AuthOptions {
pub:
	user      string // Basic username; empty without valid credentials
	pass      string // Basic password; empty without valid credentials
	bearer    string // raw Bearer token; empty when not a Bearer request
	path      string // decoded and cleaned request path, without query
	query     string // raw query string, without '?'
	ip        string // direct peer IP, without port
	port      int    // direct peer port; 0 when unavailable
	cookie    string // raw Cookie header
	via_proxy bool   // true when a proxy-related request header is present
	ua        string // raw User-Agent header
	ref       string // raw Referer header
	// headers is a snapshot of all request headers: lowercase names, trimmed
	// values, duplicate names joined with ', '.
	headers map[string]string
}

// DavAuthHook authorizes one WebDAV request. Returning false sends 401.
pub type DavAuthHook = fn (auth AuthOptions) bool

// DavOptions configures a WebDAV class 1 handler over a local directory.
pub struct DavOptions {
pub:
	root             string
	prefix           string = '/'
	auth             ?DavAuthHook
	realm            string = 'DAV'
	basic_challenge  bool   = true
	bearer_challenge bool   = true
}

// dav_handler returns a Handler serving opts.root under opts.prefix.
pub fn dav_handler(opts DavOptions) Handler {
	return fn [opts] (mut req Request, mut res Response) ! {
		serve_dav(opts, mut req, mut res)
	}
}

// dav registers a prefix route that serves opts.root as WebDAV.
// It returns an error when root is missing, not a directory, or prefix is
// invalid or already registered.
pub fn (mut s Server) dav(opts DavOptions) ! {
	if opts.root.trim_space() == '' {
		return error('dav: root is empty')
	}
	if !os.is_dir(os.real_path(opts.root)) {
		return error('dav: root is not a directory: ${opts.root}')
	}
	validate_prefix(opts.prefix, 'dav')!
	prefix := normalize_prefix(opts.prefix)
	if s.has_prefix_route(prefix) {
		return error('dav: prefix already registered: ${prefix}')
	}
	s.mount(prefix, dav_handler(opts))
}

struct DavTarget {
	root string
	rel  string
	fs   string
}

struct DavXfer {
	root    string
	src     string
	dst     string
	src_rel string
	dst_rel string
	depth   string
	existed bool
}

fn serve_dav(opts DavOptions, mut req Request, mut res Response) {
	res.header('Cache-Control', 'no-cache')
	if auth := opts.auth {
		if !auth(dav_auth_options(req)) {
			dav_unauthorized(opts, mut res)
			return
		}
		if req.method == 'COPY' || req.method == 'MOVE' {
			if dest_path := dav_destination_auth_path(req) {
				if !auth(dav_auth_options_for(req, dest_path, '')) {
					dav_unauthorized(opts, mut res)
					return
				}
			}
		}
	}
	stop, canonical := dav_canonical_redirect(opts, mut req, mut res)
	if stop {
		return
	}
	match req.method {
		'OPTIONS' { dav_options(mut res) }
		'PROPFIND' { dav_propfind(opts, mut req, mut res) }
		'PROPPATCH' { dav_proppatch(opts, mut req, mut res) }
		'GET', 'HEAD' { dav_get(opts, mut req, mut res) }
		'MKCOL' { dav_mkcol(opts, mut req, mut res) }
		'PUT' { dav_put(opts, mut req, mut res) }
		'DELETE' { dav_delete(opts, mut req, mut res) }
		'COPY' { dav_copy(opts, mut req, mut res) }
		'MOVE' { dav_move(opts, mut req, mut res) }
		else { dav_method_not_allowed(mut res) }
	}
	if canonical != '' && res.status >= 200 && res.status < 300 {
		res.header('Content-Location', canonical)
	}
}

fn dav_auth_options(req &Request) AuthOptions {
	return dav_auth_options_for(req, dav_auth_path(req.path), req.query_string)
}

fn dav_auth_options_for(req &Request, path string, query string) AuthOptions {
	user, pass := dav_basic_credentials(req)
	bearer := dav_bearer_token(req)
	ip, port := dav_remote_addr(req.remote)
	return AuthOptions{
		user:      user
		pass:      pass
		bearer:    bearer
		path:      path
		query:     query
		ip:        ip
		port:      port
		cookie:    req.header('cookie') or { '' }
		via_proxy: dav_via_proxy(req)
		ua:        req.header('user-agent') or { '' }
		ref:       req.header('referer') or { '' }
		headers:   req.headers.clone()
	}
}

fn dav_auth_path(raw string) string {
	if raw == '*' {
		return '*'
	}
	decoded := url_decode_path(raw) or { return raw }
	cleaned := clean_url_path(decoded) or { return decoded }
	return if cleaned == '' { '/' } else { '/' + cleaned }
}

fn dav_basic_credentials(req &Request) (string, string) {
	value := (req.header('authorization') or { '' }).trim_space()
	space := value.index_u8(` `)
	if space <= 0 {
		return '', ''
	}
	if value[..space].to_lower() != 'basic' {
		return '', ''
	}
	token := value[space + 1..].trim_space()
	if token == '' {
		return '', ''
	}
	decoded := base64.decode(token)
	if decoded.len == 0 {
		return '', ''
	}
	for b in decoded {
		if b == 0 {
			return '', ''
		}
	}
	text := decoded.bytestr()
	colon := text.index_u8(`:`)
	if colon < 0 {
		return '', ''
	}
	return text[..colon], text[colon + 1..]
}

fn dav_bearer_token(req &Request) string {
	value := (req.header('authorization') or { '' }).trim_space()
	space := value.index_u8(` `)
	if space <= 0 {
		return ''
	}
	if value[..space].to_lower() != 'bearer' {
		return ''
	}
	return value[space + 1..].trim_space()
}

fn dav_remote_addr(remote string) (string, int) {
	s := remote.trim_space()
	if s == '' {
		return '', 0
	}
	if s.starts_with('[') {
		end := s.index_u8(`]`)
		if end < 0 {
			return s, 0
		}
		ip := s[1..end]
		rest := s[end + 1..]
		if rest.starts_with(':') {
			port := strconv.atoi(rest[1..]) or { 0 }
			return ip, port
		}
		return ip, 0
	}
	if s.count(':') != 1 {
		return s, 0
	}
	colon := s.last_index_u8(`:`)
	port := strconv.atoi(s[colon + 1..]) or { 0 }
	return s[..colon], port
}

fn dav_via_proxy(req &Request) bool {
	for name in dav_proxy_headers {
		if value := req.header(name) {
			if value.trim_space() != '' {
				return true
			}
		}
	}
	return false
}

fn dav_challenge_header(realm string, basic_challenge bool, bearer_challenge bool) string {
	escaped := realm.replace('\\', '\\\\').replace('"', '\\"')
	mut out := []string{}
	if basic_challenge {
		out << 'Basic realm="${escaped}"'
	}
	if bearer_challenge {
		out << 'Bearer realm="${escaped}"'
	}
	return out.join(', ')
}

fn dav_unauthorized(opts DavOptions, mut res Response) {
	res.set_status(401)
	challenge := dav_challenge_header(opts.realm, opts.basic_challenge, opts.bearer_challenge)
	if challenge != '' {
		res.header('WWW-Authenticate', challenge)
	}
	res.text('unauthorized\n')
}

fn dav_options(mut res Response) {
	res.set_status(200)
	res.header('DAV', '1')
	res.header('Allow', dav_allow)
	res.header('MS-Author-Via', 'DAV')
}

fn dav_method_not_allowed(mut res Response) {
	res.set_status(405)
	res.header('Allow', dav_allow)
	res.text('method not allowed\n')
}

fn dav_error(mut res Response, status int, condition string) {
	res.set_status(status)
	res.header('Content-Type', 'application/xml; charset=utf-8')
	mut body := '<?xml version="1.0" encoding="utf-8"?>\n<D:error xmlns:D="DAV:">'
	if condition != '' {
		body += '\n  <D:${condition}/>'
	}
	body += '\n</D:error>\n'
	res.body = body.bytes()
}

fn dav_send_multistatus(mut res Response, items []DavItem) {
	res.set_status(207)
	res.header('Content-Type', 'application/xml; charset=utf-8')
	res.body = dav_multistatus(items).bytes()
}

fn dav_root(opts DavOptions) ?string {
	if opts.root == '' {
		return none
	}
	root := os.real_path(opts.root)
	if !os.is_dir(root) {
		return none
	}
	return root
}

fn dav_rel_path_is_plain(root string, rel string) bool {
	mut cur := root
	for seg in rel.split('/') {
		if seg == '' {
			continue
		}
		cur = os.join_path(cur, seg)
		if os.is_link(cur) {
			return false
		}
	}
	return true
}

fn dav_target_at(root string, prefix string, req_path string) !DavTarget {
	rel := static_rel_path(prefix, req_path)!
	if dav_reserved_rel(rel) {
		return error('reserved path')
	}
	fs := if rel == '' { root } else { os.join_path(root, rel) }
	return DavTarget{
		root: root
		rel:  rel
		fs:   fs
	}
}

fn dav_href(prefix string, rel string, is_dir bool) string {
	p := normalize_prefix(prefix)
	mut out := if p == '/' { '/' } else { p + '/' }
	if rel != '' {
		mut segs := []string{cap: 4}
		for seg in rel.split('/') {
			if seg != '' {
				segs << url_encode_segment(seg)
			}
		}
		out += segs.join('/')
	}
	if is_dir && !out.ends_with('/') {
		out += '/'
	}
	return out
}

fn dav_canonical_redirect(opts DavOptions, mut req Request, mut res Response) (bool, string) {
	if req.path == '*' {
		return false, ''
	}
	root := dav_root(opts) or { return false, '' }
	t := dav_target_at(root, opts.prefix, req.path) or { return false, '' }
	if !dav_rel_path_is_plain(root, t.rel) {
		return false, ''
	}
	if !os.exists(t.fs) || os.is_link(t.fs) {
		return false, ''
	}
	real := os.real_path(t.fs)
	if !path_within(root, real) {
		return false, ''
	}
	if os.is_dir(real) {
		if req.path.ends_with('/') {
			return false, ''
		}
		loc := dav_href(opts.prefix, t.rel, true)
		if req.method == 'GET' || req.method == 'HEAD' {
			mut target := loc
			if req.query_string != '' {
				target += '?' + req.query_string
			}
			res.redirect_with_status(target, 301)
			res.header('Content-Location', target)
			return true, ''
		}
		return false, loc
	}
	if req.path.ends_with('/') {
		dav_error(mut res, 404, '')
		return true, ''
	}
	return false, ''
}

fn dav_display_name(rel string) string {
	if rel == '' {
		return '/'
	}
	return os.file_name(rel)
}

fn dav_resource(real string, href string, name string) !DavResource {
	st := os.stat(real)!
	is_dir := os.is_dir(real)
	return DavResource{
		href:         href
		name:         name
		is_dir:       is_dir
		size:         i64(st.size)
		mtime:        st.mtime
		ctime:        st.ctime
		etag:         if is_dir {
			dir_etag(st.size, st.mtime, st.inode)
		} else {
			file_etag(st.size, st.mtime, st.inode)
		}
		content_type: if is_dir { 'httpd/unix-directory' } else { mime_type_for(real) }
	}
}

fn dav_resolve_existing(t DavTarget, mut res Response) ?string {
	if !os.exists(t.fs) {
		dav_error(mut res, 404, '')
		return none
	}
	if !dav_rel_path_is_plain(t.root, t.rel) {
		dav_error(mut res, 403, '')
		return none
	}
	real := os.real_path(t.fs)
	if !path_within(t.root, real) {
		dav_error(mut res, 403, '')
		return none
	}
	return real
}

fn dav_new_target(t DavTarget, mut res Response) ?string {
	if t.rel == '' {
		dav_error(mut res, 403, '')
		return none
	}
	if !dav_rel_path_is_plain(t.root, t.rel) {
		dav_error(mut res, 403, '')
		return none
	}
	parent := os.dir(t.fs)
	if !os.exists(parent) || !os.is_dir(parent) {
		dav_error(mut res, 409, '')
		return none
	}
	parent_real := os.real_path(parent)
	if !path_within(t.root, parent_real) {
		dav_error(mut res, 403, '')
		return none
	}
	name := os.file_name(t.fs)
	if name == '' || name == '.' || name == '..' {
		dav_error(mut res, 403, '')
		return none
	}
	return os.join_path(parent_real, name)
}

fn dav_depth(req &Request) string {
	return (req.header('depth') or { '' }).trim_space().to_lower()
}

fn dav_overwrite(req &Request) !bool {
	v := (req.header('overwrite') or { '' }).trim_space().to_upper()
	if v == '' || v == 'T' {
		return true
	}
	if v == 'F' {
		return false
	}
	return error('invalid Overwrite header')
}

fn dav_propfind(opts DavOptions, mut req Request, mut res Response) {
	root := dav_root(opts) or {
		dav_error(mut res, 500, '')
		return
	}
	t := dav_target_at(root, opts.prefix, req.path) or {
		dav_error(mut res, 403, '')
		return
	}
	mut depth := dav_depth(req)
	if depth == '' {
		depth = '1'
	}
	if depth == 'infinity' {
		dav_error(mut res, 403, 'propfind-finite-depth')
		return
	}
	if depth != '0' && depth != '1' {
		dav_error(mut res, 400, '')
		return
	}
	real := dav_resolve_existing(t, mut res) or { return }
	dead := dav_props_load(root)
	pr := parse_propfind(req.body_text()) or {
		dav_error(mut res, 400, '')
		return
	}
	is_dir := os.is_dir(real)
	root_res := dav_resource(real, dav_href(opts.prefix, t.rel, is_dir), dav_display_name(t.rel)) or {
		dav_error(mut res, 500, '')
		return
	}
	mut items := []DavItem{cap: 8}
	items << dav_propfind_item(root_res, pr, dav_props_for(dead, t.rel))
	if depth == '1' && is_dir {
		names := os.ls(real) or {
			dav_error(mut res, 403, '')
			return
		}
		mut sorted := names.clone()
		sorted.sort()
		for name in sorted {
			if t.rel == '' && dav_reserved_rel(name) {
				continue
			}
			child_fs := os.join_path(real, name)
			child_rel := if t.rel == '' { name } else { t.rel + '/' + name }
			href := dav_href(opts.prefix, child_rel, os.is_dir(child_fs))
			if os.is_link(child_fs) {
				items << DavItem{
					href:   href
					status: 403
				}
				continue
			}
			child_real := os.real_path(child_fs)
			if !path_within(t.root, child_real) {
				items << DavItem{
					href:   href
					status: 403
				}
				continue
			}
			cr := dav_resource(child_real, href, name) or { continue }
			items << dav_propfind_item(cr, pr, dav_props_for(dead, child_rel))
		}
	}
	dav_send_multistatus(mut res, items)
}

fn dav_proppatch(opts DavOptions, mut req Request, mut res Response) {
	root := dav_root(opts) or {
		dav_error(mut res, 500, '')
		return
	}
	t := dav_target_at(root, opts.prefix, req.path) or {
		dav_error(mut res, 403, '')
		return
	}
	real := dav_resolve_existing(t, mut res) or { return }
	updates := parse_proppatch(req.body_text()) or {
		dav_error(mut res, 400, '')
		return
	}
	mut protected := []DavPropValue{}
	mut changes := []DavPropValue{}
	for u in updates {
		p := DavPropValue{
			uri:   u.prop.uri
			local: u.prop.local
		}
		if dav_is_protected(u.prop.uri, u.prop.local) {
			protected << p
		} else {
			changes << p
		}
	}
	mut item := DavItem{
		href: dav_href(opts.prefix, t.rel, os.is_dir(real))
	}
	if protected.len > 0 {
		item.failed << DavPropStat{
			status:    403
			props:     protected
			condition: 'cannot-modify-protected-property'
		}
		if changes.len > 0 {
			item.failed << DavPropStat{
				status: 424
				props:  changes
			}
		}
		dav_send_multistatus(mut res, [item])
		return
	}
	mut props := dav_props_load(root)
	for u in updates {
		dav_props_apply(mut props, t.rel, u)
	}
	dav_props_save(root, props) or {
		dav_error(mut res, 500, '')
		return
	}
	item.found = changes
	dav_send_multistatus(mut res, [item])
}

fn dav_get(opts DavOptions, mut req Request, mut res Response) {
	root := dav_root(opts) or {
		dav_error(mut res, 500, '')
		return
	}
	t := dav_target_at(root, opts.prefix, req.path) or {
		dav_error(mut res, 403, '')
		return
	}
	real := dav_resolve_existing(t, mut res) or { return }
	if os.is_dir(real) {
		dav_method_not_allowed(mut res)
		return
	}
	st := os.stat(real) or {
		dav_error(mut res, 500, '')
		return
	}
	etag := file_etag(st.size, st.mtime, st.inode)
	if dav_if_match_failed(req, etag) {
		dav_error(mut res, 412, '')
		return
	}
	ius := (req.header('if-unmodified-since') or { '' }).trim_space()
	if ius != '' && (req.header('if-match') or { '' }).trim_space() == '' {
		if ts := parse_http_date(ius) {
			if st.mtime > ts {
				dav_error(mut res, 412, '')
				return
			}
		}
	}
	serve_static_file(real, mut req, mut res)
}

fn dav_mkcol(opts DavOptions, mut req Request, mut res Response) {
	if req.body.len > 0 {
		dav_error(mut res, 415, '')
		return
	}
	root := dav_root(opts) or {
		dav_error(mut res, 500, '')
		return
	}
	t := dav_target_at(root, opts.prefix, req.path) or {
		dav_error(mut res, 403, '')
		return
	}
	if t.rel == '' || os.exists(t.fs) {
		dav_method_not_allowed(mut res)
		return
	}
	path := dav_new_target(t, mut res) or { return }
	os.mkdir(path) or {
		if os.exists(t.fs) {
			dav_method_not_allowed(mut res)
		} else {
			dav_error(mut res, 500, '')
		}
		return
	}
	res.set_status(201)
}

fn dav_etag_weak(tag string) string {
	return if tag.starts_with('W/') { tag[2..] } else { tag }
}

fn dav_etag_parts(list string) []string {
	mut out := []string{}
	mut start := 0
	mut quoted := false
	for i, c in list {
		if c == `"` {
			quoted = !quoted
			continue
		}
		if c == `,` && !quoted {
			part := list[start..i].trim_space()
			if part != '' {
				out << part
			}
			start = i + 1
		}
	}
	part := list[start..].trim_space()
	if part != '' {
		out << part
	}
	return out
}

fn dav_etag_match_strong(list string, etag string) bool {
	if etag == '' {
		return false
	}
	for part in dav_etag_parts(list) {
		if !part.starts_with('W/') && part == etag {
			return true
		}
	}
	return false
}

fn dav_etag_match_weak(list string, etag string) bool {
	if etag == '' {
		return false
	}
	want := dav_etag_weak(etag)
	for part in dav_etag_parts(list) {
		if dav_etag_weak(part) == want {
			return true
		}
	}
	return false
}

fn dav_if_match_failed(req &Request, etag string) bool {
	if_match := (req.header('if-match') or { '' }).trim_space()
	if if_match == '' {
		return false
	}
	if if_match == '*' {
		return etag == ''
	}
	return !dav_etag_match_strong(if_match, etag)
}

fn dav_if_none_match_failed(req &Request, etag string) bool {
	if_none_match := (req.header('if-none-match') or { '' }).trim_space()
	if if_none_match == '' {
		return false
	}
	if if_none_match == '*' {
		return etag != ''
	}
	return dav_etag_match_weak(if_none_match, etag)
}

fn dav_write_precondition_failed(req &Request, etag string, mtime i64) bool {
	if dav_if_match_failed(req, etag) || dav_if_none_match_failed(req, etag) {
		return true
	}
	if (req.header('if-match') or { '' }).trim_space() != '' {
		return false
	}
	ius := (req.header('if-unmodified-since') or { '' }).trim_space()
	if ius != '' && etag != '' {
		if ts := parse_http_date(ius) {
			return mtime > ts
		}
	}
	return false
}

fn dav_put(opts DavOptions, mut req Request, mut res Response) {
	if (req.header('content-range') or { '' }) != '' {
		dav_error(mut res, 400, '')
		return
	}
	root := dav_root(opts) or {
		dav_error(mut res, 500, '')
		return
	}
	t := dav_target_at(root, opts.prefix, req.path) or {
		dav_error(mut res, 403, '')
		return
	}
	if t.rel == '' {
		dav_method_not_allowed(mut res)
		return
	}
	if os.is_link(t.fs) {
		dav_error(mut res, 403, '')
		return
	}
	raw_path := url_decode_path(req.path) or { req.path }
	if raw_path.len > 1 && raw_path.ends_with('/') && !os.exists(t.fs) {
		dav_error(mut res, 409, '')
		return
	}
	mut existed := false
	mut path := ''
	mut etag := ''
	mut mtime := i64(0)
	if os.exists(t.fs) {
		real := dav_resolve_existing(t, mut res) or { return }
		if os.is_dir(real) {
			dav_method_not_allowed(mut res)
			return
		}
		existed = true
		path = real
		st := os.stat(path) or {
			dav_error(mut res, 500, '')
			return
		}
		etag = file_etag(st.size, st.mtime, st.inode)
		mtime = st.mtime
	} else {
		path = dav_new_target(t, mut res) or { return }
	}
	if dav_write_precondition_failed(req, etag, mtime) {
		dav_error(mut res, 412, '')
		return
	}
	tmp := '${path}.tmp-${time.now().unix_nano()}'
	os.write_bytes(tmp, req.body) or {
		os.rm(tmp) or {}
		dav_error(mut res, 500, '')
		return
	}
	os.rename(tmp, path) or {
		os.rm(tmp) or {}
		dav_error(mut res, 500, '')
		return
	}
	res.set_status(if existed { 204 } else { 201 })
}

fn dav_delete(opts DavOptions, mut req Request, mut res Response) {
	root := dav_root(opts) or {
		dav_error(mut res, 500, '')
		return
	}
	t := dav_target_at(root, opts.prefix, req.path) or {
		dav_error(mut res, 403, '')
		return
	}
	if t.rel == '' || os.is_link(t.fs) {
		dav_error(mut res, 403, '')
		return
	}
	real := dav_resolve_existing(t, mut res) or { return }
	st := os.stat(real) or {
		dav_error(mut res, 500, '')
		return
	}
	etag := if os.is_dir(real) {
		dir_etag(st.size, st.mtime, st.inode)
	} else {
		file_etag(st.size, st.mtime, st.inode)
	}
	if dav_write_precondition_failed(req, etag, st.mtime) {
		dav_error(mut res, 412, '')
		return
	}
	depth := dav_depth(req)
	if os.is_dir(real) && depth != '' && depth != 'infinity' {
		dav_error(mut res, 400, '')
		return
	}
	if os.is_dir(real) {
		os.rmdir_all(real) or {
			dav_error(mut res, 500, '')
			return
		}
	} else {
		os.rm(real) or {
			dav_error(mut res, 500, '')
			return
		}
	}
	mut props := dav_props_load(root)
	dav_props_delete_subtree(mut props, t.rel)
	dav_props_save(root, props) or {}
	res.set_status(204)
}

fn dav_host_key(host string, scheme string) string {
	mut h := host.trim_space().to_lower()
	if scheme == 'https' {
		if h.ends_with(':443') {
			h = h[..h.len - 4]
		}
	} else if h.ends_with(':80') {
		h = h[..h.len - 3]
	}
	return h
}

fn dav_destination_raw_path(req &Request) ?string {
	raw := (req.header('destination') or { '' }).trim_space()
	if raw == '' {
		return none
	}
	if raw.starts_with('http://') || raw.starts_with('https://') {
		u := urllib.parse(raw) or { return none }
		escaped := u.escaped_path()
		if escaped != '' {
			return escaped
		}
		if u.path != '' {
			return u.path
		}
		return '/'
	}
	if !raw.starts_with('/') {
		return none
	}
	return raw
}

fn dav_destination_auth_path(req &Request) ?string {
	path := dav_destination_raw_path(req) or { return none }
	return dav_auth_path(path)
}

fn dav_destination_has_trailing_slash(req &Request) bool {
	path := dav_destination_raw_path(req) or { return false }
	decoded := url_decode_path(path) or { return false }
	return decoded.len > 1 && decoded.ends_with('/')
}

fn dav_destination(req &Request, root string, prefix string, mut res Response) ?DavTarget {
	raw := (req.header('destination') or { '' }).trim_space()
	if raw == '' {
		dav_error(mut res, 400, '')
		return none
	}
	mut path := raw
	if raw.starts_with('http://') || raw.starts_with('https://') {
		u := urllib.parse(raw) or {
			dav_error(mut res, 400, '')
			return none
		}
		if u.scheme == 'https' {
			proto := (req.header('x-forwarded-proto') or { '' }).trim_space().to_lower()
			if proto != 'https' {
				dav_error(mut res, 502, '')
				return none
			}
		} else if u.scheme != 'http' {
			dav_error(mut res, 502, '')
			return none
		}
		host := (req.header('host') or { '' }).trim_space().to_lower()
		if host == '' || dav_host_key(u.host, u.scheme) != dav_host_key(host, u.scheme) {
			dav_error(mut res, 502, '')
			return none
		}
		path = dav_destination_raw_path(req) or {
			dav_error(mut res, 400, '')
			return none
		}
	} else if !path.starts_with('/') {
		dav_error(mut res, 400, '')
		return none
	}
	_ = url_decode_path(path) or {
		dav_error(mut res, 400, '')
		return none
	}
	rel := static_rel_path(prefix, path) or {
		dav_error(mut res, 502, '')
		return none
	}
	if dav_reserved_rel(rel) {
		dav_error(mut res, 403, '')
		return none
	}
	t := dav_target_at(root, prefix, path) or {
		dav_error(mut res, 502, '')
		return none
	}
	return t
}

fn dav_prepare_xfer(opts DavOptions, mut req Request, mut res Response, is_move bool) ?DavXfer {
	root := dav_root(opts) or {
		dav_error(mut res, 500, '')
		return none
	}
	t := dav_target_at(root, opts.prefix, req.path) or {
		dav_error(mut res, 403, '')
		return none
	}
	if t.rel == '' || os.is_link(t.fs) {
		dav_error(mut res, 403, '')
		return none
	}
	src := dav_resolve_existing(t, mut res) or { return none }
	st := os.stat(src) or {
		dav_error(mut res, 500, '')
		return none
	}
	src_is_dir := os.is_dir(src)
	src_etag := if src_is_dir {
		dir_etag(st.size, st.mtime, st.inode)
	} else {
		file_etag(st.size, st.mtime, st.inode)
	}
	if dav_write_precondition_failed(req, src_etag, st.mtime) {
		dav_error(mut res, 412, '')
		return none
	}
	dest := dav_destination(req, root, opts.prefix, mut res) or { return none }
	if dest.rel == '' {
		dav_error(mut res, 403, '')
		return none
	}
	if dest.rel == t.rel {
		dav_error(mut res, 403, '')
		return none
	}
	if dest.rel.starts_with(t.rel + '/') || t.rel.starts_with(dest.rel + '/') {
		dav_error(mut res, 409, '')
		return none
	}
	overwrite := dav_overwrite(req) or {
		dav_error(mut res, 400, '')
		return none
	}
	depth := dav_depth(req)
	if src_is_dir {
		if depth == '' {
			depth = 'infinity'
		}
		if is_move {
			if depth != 'infinity' {
				dav_error(mut res, 400, '')
				return none
			}
		} else if depth != '0' && depth != 'infinity' {
			dav_error(mut res, 400, '')
			return none
		}
	}
	if os.is_link(dest.fs) {
		dav_error(mut res, 403, '')
		return none
	}
	if !dav_rel_path_is_plain(root, dest.rel) {
		dav_error(mut res, 403, '')
		return none
	}
	mut existed := os.exists(dest.fs)
	if !existed && dav_destination_has_trailing_slash(req) && !src_is_dir {
		dav_error(mut res, 409, '')
		return none
	}
	mut dst := ''
	if existed {
		dest_real := os.real_path(dest.fs)
		if !path_within(root, dest_real) {
			dav_error(mut res, 403, '')
			return none
		}
		if !overwrite {
			dav_error(mut res, 412, '')
			return none
		}
		dst = dest_real
	} else {
		dst = dav_new_target(dest, mut res) or { return none }
	}
	return DavXfer{
		root:    root
		src:     src
		dst:     dst
		src_rel: t.rel
		dst_rel: dest.rel
		depth:   depth
		existed: existed
	}
}

fn dav_copy_tree(src string, dst string, prefix string, rel string, mut failures []DavItem) {
	is_dir := os.is_dir(src)
	href := dav_href(prefix, rel, is_dir)
	if os.is_link(src) {
		failures << DavItem{
			href:   href
			status: 403
		}
		return
	}
	if is_dir {
		os.mkdir(dst) or {
			failures << DavItem{
				href:   href
				status: 500
			}
			return
		}
		names := os.ls(src) or {
			failures << DavItem{
				href:   href
				status: 500
			}
			return
		}
		mut sorted := names.clone()
		sorted.sort()
		for name in sorted {
			child_rel := if rel == '' { name } else { rel + '/' + name }
			dav_copy_tree(os.join_path(src, name), os.join_path(dst, name), prefix, child_rel, mut
				failures)
		}
		return
	}
	os.cp(src, dst) or { failures << DavItem{
		href:   href
		status: 500
	} }
}

fn dav_stage_path(dst string) string {
	return '${dst}.davtmp-${time.now().unix_nano()}'
}

fn dav_remove_any(path string) ! {
	if os.exists(path) || os.is_link(path) {
		if os.is_dir(path) && !os.is_link(path) {
			os.rmdir_all(path)!
		} else {
			os.rm(path)!
		}
	}
}

fn dav_commit_stage(stage string, dst string, existed bool) ! {
	mut backup := ''
	if existed {
		backup = '${dst}.davbak-${time.now().unix_nano()}'
		os.rename(dst, backup)!
	}
	os.rename(stage, dst) or {
		if backup != '' {
			os.rename(backup, dst) or {}
		}
		return err
	}
	if backup != '' {
		dav_remove_any(backup) or {}
	}
}

fn dav_copy(opts DavOptions, mut req Request, mut res Response) {
	x := dav_prepare_xfer(opts, mut req, mut res, false) or { return }
	stage := dav_stage_path(x.dst)
	mut items := []DavItem{}
	if os.is_dir(x.src) {
		if x.depth == '0' {
			os.mkdir(stage) or {
				dav_error(mut res, 500, '')
				return
			}
		} else {
			dav_copy_tree(x.src, stage, opts.prefix, x.dst_rel, mut items)
		}
	} else {
		os.cp(x.src, stage) or {
			items << DavItem{
				href:   dav_href(opts.prefix, x.dst_rel, false)
				status: 500
			}
		}
	}
	if items.len > 0 {
		dav_remove_any(stage) or {}
		dav_send_multistatus(mut res, items)
		return
	}
	dav_commit_stage(stage, x.dst, x.existed) or {
		dav_remove_any(stage) or {}
		dav_error(mut res, 500, '')
		return
	}
	mut props := dav_props_load(x.root)
	dav_props_transfer(mut props, x.src_rel, x.dst_rel, x.depth != '0', false)
	dav_props_save(x.root, props) or {}
	res.set_status(if x.existed { 204 } else { 201 })
}

fn dav_move(opts DavOptions, mut req Request, mut res Response) {
	x := dav_prepare_xfer(opts, mut req, mut res, true) or { return }
	stage := dav_stage_path(x.dst)
	mut items := []DavItem{}
	mut copied := false
	os.rename(x.src, stage) or {
		copied = true
		dav_copy_tree(x.src, stage, opts.prefix, x.dst_rel, mut items)
		if items.len > 0 {
			dav_remove_any(stage) or {}
			dav_send_multistatus(mut res, items)
			return
		}
	}
	dav_commit_stage(stage, x.dst, x.existed) or {
		if copied {
			dav_remove_any(stage) or {}
		} else {
			os.rename(stage, x.src) or {}
		}
		dav_error(mut res, 500, '')
		return
	}
	if copied {
		if os.is_dir(x.src) {
			os.rmdir_all(x.src) or {
				items << DavItem{
					href:   dav_href(opts.prefix, x.src_rel, true)
					status: 500
				}
			}
		} else {
			os.rm(x.src) or {
				items << DavItem{
					href:   dav_href(opts.prefix, x.src_rel, false)
					status: 500
				}
			}
		}
	}
	if items.len > 0 {
		dav_send_multistatus(mut res, items)
		return
	}
	mut props := dav_props_load(x.root)
	dav_props_transfer(mut props, x.src_rel, x.dst_rel, true, true)
	dav_props_save(x.root, props) or {}
	res.set_status(if x.existed { 204 } else { 201 })
}
