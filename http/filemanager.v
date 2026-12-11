module http

import os
import rand
import time

// fm_version is shown in the top-right corner of every file manager page.
pub const fm_version = '0.1.0'

// FileManagerOptions configures the embedded, server-rendered file manager.
//
// The UI deliberately uses HTML 4.01 and a small CSS 2.1 subset with no
// JavaScript, so it remains usable in NetSurf and other simple browsers.
pub struct FileManagerOptions {
pub:
	root             string
	prefix           string = '/'
	auth             ?AuthHook
	realm            string = 'File Manager'
	basic_challenge  bool   = true
	bearer_challenge bool   = true
	title            string = 'Files'
	read_only        bool
	allow_upload     bool = true
	max_edit_size    int  = 1024 * 1024
	max_upload_size  int  = 8 * 1024 * 1024
}

struct FmUpload {
	filename string
	data     []u8
}

struct FmForm {
	fields map[string]string
	files  map[string]FmUpload
}

// filemanager_handler returns a Handler serving opts.root under opts.prefix.
pub fn filemanager_handler(opts FileManagerOptions) Handler {
	token := fm_new_token()
	return fn [opts, token] (mut req Request, mut res Response) ! {
		serve_filemanager(opts, token, mut req, mut res)
	}
}

// filemanager registers a prefix route that serves opts.root through the
// embedded file manager. It returns an error when root is missing, not a
// directory, or prefix is invalid or already registered.
pub fn (mut s Server) filemanager(opts FileManagerOptions) ! {
	if opts.root.trim_space() == '' {
		return error('filemanager: root is empty')
	}
	if !os.is_dir(os.real_path(opts.root)) {
		return error('filemanager: root is not a directory: ${opts.root}')
	}
	if opts.max_edit_size <= 0 {
		return error('filemanager: max_edit_size must be positive')
	}
	if opts.max_upload_size <= 0 {
		return error('filemanager: max_upload_size must be positive')
	}
	validate_prefix(opts.prefix, 'filemanager')!
	prefix := normalize_prefix(opts.prefix)
	if s.has_prefix_route(prefix) {
		return error('filemanager: prefix already registered: ${prefix}')
	}
	s.mount(prefix, filemanager_handler(opts))
}

fn serve_filemanager(opts FileManagerOptions, token string, mut req Request, mut res Response) {
	if auth := opts.auth {
		if !auth(auth_options(req)) {
			auth_unauthorized(opts.realm, opts.basic_challenge, opts.bearer_challenge, mut
				res)
			return
		}
	}
	fm_common_headers(opts, token, mut res)
	match req.method {
		'GET', 'HEAD' {
			fm_get(opts, token, mut req, mut res)
		}
		'POST' {
			fm_post(opts, token, mut req, mut res)
		}
		else {
			res.set_status(405)
			res.header('Allow', 'GET, HEAD, POST')
			res.text('method not allowed\n')
		}
	}
}

fn fm_common_headers(opts FileManagerOptions, token string, mut res Response) {
	res.header('Cache-Control', 'no-store')
	res.header('X-Content-Type-Options', 'nosniff')
	res.header('X-Frame-Options', 'DENY')
	res.header('Referrer-Policy', 'same-origin')
	path := normalize_prefix(opts.prefix)
	res.header('Set-Cookie', 'fm_csrf=${token}; Path=${path}; HttpOnly; SameSite=Strict')
}

fn fm_get(opts FileManagerOptions, token string, mut req Request, mut res Response) {
	root := os.real_path(opts.root)
	if !os.is_dir(root) {
		fm_fail(mut res, 500, 'The configured root directory is not available.')
		return
	}
	rel := fm_rel_path(opts.prefix, req.path) or {
		fm_fail(mut res, 403, 'Invalid path.')
		return
	}
	target := fm_resolve(root, rel) or {
		fm_fail(mut res, 403, 'Path is outside the configured root.')
		return
	}
	if !os.exists(target) {
		fm_fail(mut res, 404, 'The requested path does not exist.')
		return
	}
	if os.is_dir(target) {
		if !req.path.ends_with('/') {
			mut location := fm_url(opts.prefix, rel, true)
			if req.query_string != '' {
				location += '?' + req.query_string
			}
			res.redirect_with_status(location, 301)
			return
		}
		fm_render_listing(opts, token, root, rel, target, mut res)
		return
	}
	if !os.is_file(target) {
		fm_fail(mut res, 403, 'Only regular files can be served.')
		return
	}
	query := fm_parse_urlencoded(req.query_string)
	if 'edit' in query {
		fm_render_editor(opts, token, rel, target, mut res)
		return
	}
	fm_send_download(target, mut req, mut res)
}

fn fm_post(opts FileManagerOptions, token string, mut req Request, mut res Response) {
	if opts.read_only {
		fm_fail(mut res, 403, 'This file manager is read-only.')
		return
	}
	form := fm_parse_form(req)
	got := form.fields['csrf'] or { req.header('x-csrf-token') or { '' } }
	if !fm_token_valid(got, token) {
		fm_fail(mut res, 403, 'Invalid or missing CSRF token. Reload the page and retry.')
		return
	}
	root := os.real_path(opts.root)
	if !os.is_dir(root) {
		fm_fail(mut res, 500, 'The configured root directory is not available.')
		return
	}
	action := form.fields['action'] or { '' }
	mut redirect_rel := ''
	match action {
		'mkdir' {
			redirect_rel = fm_do_mkdir(root, form, mut res) or { return }
		}
		'create' {
			redirect_rel = fm_do_create(opts, root, form, mut res) or { return }
		}
		'save' {
			redirect_rel = fm_do_save(opts, root, form, mut res) or { return }
		}
		'upload' {
			redirect_rel = fm_do_upload(opts, root, form, mut res) or { return }
		}
		'delete' {
			redirect_rel = fm_do_delete(root, form, mut res) or { return }
		}
		'rename' {
			redirect_rel = fm_do_rename(root, form, mut res) or { return }
		}
		else {
			fm_fail(mut res, 400, 'Unknown action.')
			return
		}
	}
	if redirect_rel != '' && !fm_valid_rel(redirect_rel) {
		redirect_rel = ''
	}
	res.redirect_with_status(fm_url(opts.prefix, redirect_rel, true), 303)
}

fn fm_do_mkdir(root string, form FmForm, mut res Response) ?string {
	dir_rel := fm_form_rel(form.fields['dir'] or { '' }, mut res) or { return none }
	name := form.fields['name'] or { '' }
	if !fm_valid_name(name) {
		fm_fail(mut res, 400, 'Enter a valid directory name without "/" or "\\".')
		return none
	}
	parent := fm_resolve(root, dir_rel) or {
		fm_fail(mut res, 403, 'Invalid parent directory.')
		return none
	}
	if !os.is_dir(parent) {
		fm_fail(mut res, 400, 'The parent path is not a directory.')
		return none
	}
	rel := fm_join_rel(dir_rel, name)
	path := fm_resolve(root, rel) or {
		fm_fail(mut res, 403, 'Invalid directory path.')
		return none
	}
	if os.exists(path) {
		fm_fail(mut res, 409, 'A file or directory with that name already exists.')
		return none
	}
	os.mkdir(path) or {
		fm_fail(mut res, 500, 'Could not create the directory.')
		return none
	}
	return dir_rel
}

fn fm_do_create(opts FileManagerOptions, root string, form FmForm, mut res Response) ?string {
	dir_rel := fm_form_rel(form.fields['dir'] or { '' }, mut res) or { return none }
	name := form.fields['name'] or { '' }
	if !fm_valid_name(name) {
		fm_fail(mut res, 400, 'Enter a valid file name without "/" or "\\".')
		return none
	}
	content := form.fields['content'] or { '' }
	if content.len > opts.max_edit_size {
		fm_fail(mut res, 413, 'The file is larger than the configured edit limit.')
		return none
	}
	parent := fm_resolve(root, dir_rel) or {
		fm_fail(mut res, 403, 'Invalid directory.')
		return none
	}
	if !os.is_dir(parent) {
		fm_fail(mut res, 400, 'The selected path is not a directory.')
		return none
	}
	rel := fm_join_rel(dir_rel, name)
	path := fm_resolve(root, rel) or {
		fm_fail(mut res, 403, 'Invalid file path.')
		return none
	}
	if os.exists(path) {
		fm_fail(mut res, 409, 'A file or directory with that name already exists.')
		return none
	}
	fm_atomic_write(path, content.bytes()) or {
		fm_fail(mut res, 500, 'Could not write the file.')
		return none
	}
	return dir_rel
}

fn fm_do_save(opts FileManagerOptions, root string, form FmForm, mut res Response) ?string {
	path_rel := fm_form_rel(form.fields['path'] or { '' }, mut res) or { return none }
	if path_rel == '' {
		fm_fail(mut res, 400, 'No file was selected.')
		return none
	}
	path := fm_resolve(root, path_rel) or {
		fm_fail(mut res, 403, 'Invalid file path.')
		return none
	}
	if !os.exists(path) || os.is_dir(path) {
		fm_fail(mut res, 404, 'The file does not exist.')
		return none
	}
	content := form.fields['content'] or { '' }
	if content.len > opts.max_edit_size {
		fm_fail(mut res, 413, 'The file is larger than the configured edit limit.')
		return none
	}
	mtime_field := form.fields['mtime'] or { '' }
	if mtime_field != '' {
		st := os.stat(path) or {
			fm_fail(mut res, 500, 'Could not stat the file.')
			return none
		}
		if st.mtime != mtime_field.i64() {
			fm_fail(mut res, 409, 'The file changed since it was opened. Reload the editor and try again.')
			return none
		}
	}
	fm_atomic_write(path, content.bytes()) or {
		fm_fail(mut res, 500, 'Could not save the file.')
		return none
	}
	return fm_parent_rel(path_rel)
}

fn fm_do_upload(opts FileManagerOptions, root string, form FmForm, mut res Response) ?string {
	dir_rel := fm_form_rel(form.fields['dir'] or { '' }, mut res) or { return none }
	parent := fm_resolve(root, dir_rel) or {
		fm_fail(mut res, 403, 'Invalid directory.')
		return none
	}
	if !os.is_dir(parent) {
		fm_fail(mut res, 400, 'The selected path is not a directory.')
		return none
	}
	mut name := form.fields['name'] or { '' }
	mut data := (form.fields['content'] or { '' }).bytes()
	if upload := form.files['file'] {
		if upload.filename != '' {
			name = fm_base_name(upload.filename)
			data = upload.data.clone()
		}
	}
	if name.trim_space() == '' {
		fm_fail(mut res, 400, 'Choose a file or enter a name and content.')
		return none
	}
	if !fm_valid_name(name) {
		fm_fail(mut res, 400, 'Enter a valid file name without "/" or "\\".')
		return none
	}
	if data.len > opts.max_upload_size {
		fm_fail(mut res, 413, 'The upload is larger than the configured limit.')
		return none
	}
	rel := fm_join_rel(dir_rel, name)
	path := fm_resolve(root, rel) or {
		fm_fail(mut res, 403, 'Invalid file path.')
		return none
	}
	overwrite := (form.fields['overwrite'] or { '' }) != ''
	if os.exists(path) && !overwrite {
		fm_fail(mut res, 409, 'A file or directory with that name already exists.')
		return none
	}
	if os.is_dir(path) {
		fm_fail(mut res, 409, 'A directory with that name already exists.')
		return none
	}
	fm_atomic_write(path, data) or {
		fm_fail(mut res, 500, 'Could not write the uploaded file.')
		return none
	}
	return dir_rel
}

fn fm_do_delete(root string, form FmForm, mut res Response) ?string {
	path_rel := fm_form_rel(form.fields['path'] or { '' }, mut res) or { return none }
	if path_rel == '' {
		fm_fail(mut res, 403, 'The root directory cannot be deleted.')
		return none
	}
	path := fm_resolve(root, path_rel) or {
		fm_fail(mut res, 403, 'Invalid path.')
		return none
	}
	if !os.exists(path) {
		fm_fail(mut res, 404, 'The path does not exist.')
		return none
	}
	if os.is_link(path) {
		fm_fail(mut res, 403, 'Symbolic links cannot be removed here.')
		return none
	}
	recursive := (form.fields['recursive'] or { '' }) != ''
	if os.is_dir(path) {
		if !recursive && !fm_dir_empty(path) {
			fm_fail(mut res, 409, 'The directory is not empty. Enable "recursive" to delete it anyway.')
			return none
		}
		os.rmdir_all(path) or {
			fm_fail(mut res, 500, 'Could not delete the directory.')
			return none
		}
	} else {
		os.rm(path) or {
			fm_fail(mut res, 500, 'Could not delete the file.')
			return none
		}
	}
	return fm_parent_rel(path_rel)
}

fn fm_do_rename(root string, form FmForm, mut res Response) ?string {
	path_rel := fm_form_rel(form.fields['path'] or { '' }, mut res) or { return none }
	if path_rel == '' {
		fm_fail(mut res, 403, 'The root directory cannot be renamed.')
		return none
	}
	name := form.fields['name'] or { '' }
	if !fm_valid_name(name) {
		fm_fail(mut res, 400, 'Enter a valid name without "/" or "\\".')
		return none
	}
	path := fm_resolve(root, path_rel) or {
		fm_fail(mut res, 403, 'Invalid path.')
		return none
	}
	if !os.exists(path) {
		fm_fail(mut res, 404, 'The path does not exist.')
		return none
	}
	parent_rel := fm_parent_rel(path_rel)
	dest_rel := fm_join_rel(parent_rel, name)
	if dest_rel == path_rel {
		return parent_rel
	}
	dest := fm_resolve(root, dest_rel) or {
		fm_fail(mut res, 403, 'Invalid destination path.')
		return none
	}
	if os.exists(dest) {
		fm_fail(mut res, 409, 'A file or directory with that name already exists.')
		return none
	}
	os.rename(path, dest) or {
		fm_fail(mut res, 500, 'Could not rename the path.')
		return none
	}
	return parent_rel
}

fn fm_render_listing(opts FileManagerOptions, token string, root string, rel string, dir string, mut res Response) {
	names := os.ls(dir) or {
		fm_fail(mut res, 403, 'Could not read this directory.')
		return
	}
	mut dirs := []string{}
	mut files := []string{}
	for name in names {
		if name == '' || name.contains('.fm-tmp-') {
			continue
		}
		full := os.join_path(dir, name)
		if os.is_link(full) {
			continue
		}
		if os.is_dir(full) {
			dirs << name
		} else if os.is_file(full) {
			files << name
		}
	}
	dirs.sort()
	files.sort()

	listing_url := fm_url(opts.prefix, rel, true)
	title := if rel == '' { opts.title } else { '${opts.title}: /${rel}' }
	mut body := '<h1>${html_escape(title)}</h1>'
	body += '<p class="crumbs">${fm_breadcrumbs(opts, rel)}</p>'
	if rel != '' {
		parent_url := fm_url(opts.prefix, fm_parent_rel(rel), true)
		body += '<p><a href="${parent_url}">Up to parent directory</a></p>'
	}
	body += '<table class="files">'
	body += '<tr><th>Name</th><th>Size</th><th>Modified</th><th>Actions</th></tr>'
	if dirs.len == 0 && files.len == 0 {
		body += '<tr><td colspan="4"><em>This directory is empty.</em></td></tr>'
	}
	for name in dirs {
		full := os.join_path(dir, name)
		st := os.stat(full) or { continue }
		child_rel := fm_join_rel(rel, name)
		href := fm_url(opts.prefix, child_rel, true)
		body += '<tr><td><a href="${href}">${html_escape(name)}/</a></td>'
		body += '<td>-</td><td>${time.unix(st.mtime).format_rfc3339()}</td><td>'
		if !opts.read_only {
			body += fm_rename_form(token, listing_url, child_rel, name)
			body += fm_delete_form(token, listing_url, child_rel, true)
		}
		body += '</td></tr>'
	}
	for name in files {
		full := os.join_path(dir, name)
		st := os.stat(full) or { continue }
		child_rel := fm_join_rel(rel, name)
		href := fm_url(opts.prefix, child_rel, false)
		body += '<tr><td><a href="${href}">${html_escape(name)}</a></td>'
		body += '<td>${fm_size(st.size)}</td><td>${time.unix(st.mtime).format_rfc3339()}</td><td>'
		body += '<a href="${href}">Download</a> '
		if fm_can_edit(name, st.size, opts.max_edit_size) {
			body += '<a href="${href}?edit=1">Edit</a> '
		}
		if !opts.read_only {
			body += fm_rename_form(token, listing_url, child_rel, name)
			body += fm_delete_form(token, listing_url, child_rel, false)
		}
		body += '</td></tr>'
	}
	body += '</table>'

	if !opts.read_only {
		body += '<h2>New directory</h2>'
		body += '<form method="post" action="${listing_url}">'
		body += fm_hidden('action', 'mkdir')
		body += fm_csrf(token)
		body += fm_hidden('dir', rel)
		body += '<p>Name: <input type="text" name="name" size="32"> '
		body += '<input type="submit" value="Create directory"></p></form>'

		body += '<h2>New text file</h2>'
		body += '<form method="post" action="${listing_url}">'
		body += fm_hidden('action', 'create')
		body += fm_csrf(token)
		body += fm_hidden('dir', rel)
		body += '<p>Name: <input type="text" name="name" size="32"></p>'
		body += '<p><textarea name="content" rows="8" cols="72"></textarea></p>'
		body += '<p><input type="submit" value="Create file"></p></form>'

		if opts.allow_upload {
			body += '<h2>Upload file</h2>'
			body += '<form method="post" action="${listing_url}" enctype="multipart/form-data">'
			body += fm_hidden('action', 'upload')
			body += fm_csrf(token)
			body += fm_hidden('dir', rel)
			body += '<p>Name: <input type="text" name="name" size="32"></p>'
			body += '<p>File: <input type="file" name="file" size="48"></p>'
			body += '<p>Or paste text:<br><textarea name="content" rows="6" cols="72"></textarea></p>'
			body += '<p><label><input type="checkbox" name="overwrite" value="1"> Overwrite</label> '
			body += '<input type="submit" value="Upload"></p></form>'
		}
	}
	res.html(fm_page(title, body))
}

fn fm_render_editor(opts FileManagerOptions, token string, rel string, path string, mut res Response) {
	st := os.stat(path) or {
		fm_fail(mut res, 500, 'Could not stat the file.')
		return
	}
	if st.size > u64(opts.max_edit_size) {
		fm_fail(mut res, 413, 'The file is larger than the configured edit limit.')
		return
	}
	name := os.file_name(path)
	if !fm_can_edit(name, st.size, opts.max_edit_size) {
		fm_fail(mut res, 415, 'This file type is not editable here; download it instead.')
		return
	}
	content := os.read_file(path) or {
		fm_fail(mut res, 403, 'Could not read the file.')
		return
	}
	if content.contains('\x00') {
		fm_fail(mut res, 415, 'This file appears to be binary; download it instead.')
		return
	}
	href := fm_url(opts.prefix, rel, false)
	listing_url := fm_url(opts.prefix, fm_parent_rel(rel), true)
	title := 'Edit ${name}'
	mut body := '<h1>${html_escape(title)}</h1>'
	body += '<p class="crumbs">${fm_breadcrumbs(opts, fm_parent_rel(rel))}</p>'
	if opts.read_only {
		body += '<p>This file manager is read-only.</p>'
		body += '<pre>${html_escape(content)}</pre>'
	} else {
		body += '<form method="post" action="${href}">'
		body += fm_hidden('action', 'save')
		body += fm_csrf(token)
		body += fm_hidden('path', rel)
		body += fm_hidden('mtime', '${st.mtime}')
		body += '<p><textarea name="content" rows="24" cols="80" wrap="off">'
		body += html_escape(content) + '</textarea></p>'
		body += '<p><input type="submit" value="Save"> '
		body += '<a href="${listing_url}">Cancel</a></p></form>'
	}
	body += '<p><a href="${href}">Download ${html_escape(name)}</a></p>'
	res.html(fm_page(title, body))
}

fn fm_send_download(path string, mut req Request, mut res Response) {
	serve_static_file(path, mut req, mut res)
	if res.status == 200 || res.status == 206 {
		res.header('Content-Type', 'application/octet-stream')
		res.header('Content-Disposition', fm_content_disposition(os.file_name(path)))
		res.header('X-Content-Type-Options', 'nosniff')
		res.header('Cache-Control', 'no-store')
	}
}

fn fm_page(title string, body string) string {
	mut out := '<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" '
	out += '"http://www.w3.org/TR/html4/strict.dtd">\n'
	out += '<html><head><meta http-equiv="Content-Type" content="text/html; charset=utf-8">'
	out += '<title>${html_escape(title)}</title>'
	out += '<style type="text/css">'
	out += 'body{font-family:sans-serif;margin:1em;color:#111;background:#fff}'
	out += 'h1{font-size:1.4em}h2{font-size:1.1em;margin-top:1.5em}'
	out += 'a{color:#0645ad}table.files{border-collapse:collapse;width:100%}'
	out += 'table.files th,table.files td{border:1px solid #999;padding:.25em .4em;text-align:left;vertical-align:top}'
	out += 'table.files th{background:#eee}'
	out += 'form{display:inline}table.files form input[type=text]{width:9em}'
	out += 'textarea{width:95%;font-family:monospace}'
	out += '.crumbs{color:#555}.error{color:#a00}'
	out += '.fm-version{position:fixed;top:.4em;right:.6em;color:#666;font-size:.85em}'
	out += '</style></head><body>'
	out += '<div class="fm-version">fm v${html_escape(fm_version)}</div>'
	out += body
	out += '<hr><p class="crumbs">Server-rendered file manager (HTML 4.01, no JavaScript).</p>'
	out += '</body></html>'
	return out
}

fn fm_fail(mut res Response, status int, message string) {
	res.set_status(status)
	mut body := '<h1>Request failed</h1>'
	body += '<p class="error">${html_escape(message)}</p>'
	body += "<p>Use your browser's Back button to return.</p>"
	res.html(fm_page('Request failed', body))
}

fn fm_hidden(name string, value string) string {
	return '<input type="hidden" name="${html_escape(name)}" value="${html_escape(value)}">'
}

fn fm_csrf(token string) string {
	return fm_hidden('csrf', token)
}

fn fm_rename_form(token string, action string, path string, name string) string {
	mut out := '<form method="post" action="${action}">'
	out += fm_hidden('action', 'rename')
	out += fm_csrf(token)
	out += fm_hidden('path', path)
	out += '<input type="text" name="name" size="12" value="${html_escape(name)}"> '
	out += '<input type="submit" value="Rename">'
	out += '</form>'
	return out
}

fn fm_delete_form(token string, action string, path string, is_dir bool) string {
	mut out := '<form method="post" action="${action}">'
	out += fm_hidden('action', 'delete')
	out += fm_csrf(token)
	out += fm_hidden('path', path)
	if is_dir {
		out += '<label><input type="checkbox" name="recursive" value="1"> recursive</label> '
	}
	out += '<input type="submit" value="Delete">'
	out += '</form>'
	return out
}

fn fm_breadcrumbs(opts FileManagerOptions, rel string) string {
	mut out := '<a href="${fm_url(opts.prefix, '', true)}">${html_escape(opts.title)}</a>'
	if rel == '' {
		return out
	}
	mut acc := ''
	for part in rel.split('/') {
		if part == '' {
			continue
		}
		acc = fm_join_rel(acc, part)
		out += ' / <a href="${fm_url(opts.prefix, acc, true)}">${html_escape(part)}</a>'
	}
	return out
}

fn fm_url(prefix string, rel string, dir bool) string {
	p := normalize_prefix(prefix)
	mut out := if p == '/' { '/' } else { p + '/' }
	if rel != '' {
		mut parts := []string{}
		for seg in rel.split('/') {
			if seg != '' {
				parts << url_encode_segment(seg)
			}
		}
		out += parts.join('/')
		if dir {
			out += '/'
		}
	}
	return out
}

fn fm_rel_path(prefix string, path string) !string {
	p := normalize_prefix(prefix)
	mut raw := ''
	if p == '/' {
		raw = path
	} else if path == p {
		raw = '/'
	} else if path.starts_with(p + '/') {
		raw = path[p.len..]
	} else {
		return error('outside filemanager prefix')
	}
	decoded := url_decode_path(raw)!
	return clean_url_path(decoded)!
}

fn fm_resolve(root string, rel string) !string {
	r := os.real_path(root)
	if !os.is_dir(r) {
		return error('root is not a directory')
	}
	if rel == '' {
		return r
	}
	mut cur := r
	for seg in rel.split('/') {
		if seg == '' {
			continue
		}
		cur = os.join_path(cur, seg)
		if os.is_link(cur) {
			return error('symbolic links are not allowed')
		}
	}
	if !path_within(r, cur) {
		return error('path is outside root')
	}
	if os.exists(cur) {
		real := os.real_path(cur)
		if !path_within(r, real) {
			return error('path resolves outside root')
		}
		return real
	}
	return cur
}

fn fm_clean_rel(raw string) !string {
	if raw.contains('\x00') {
		return error('nul byte in path')
	}
	return clean_url_path(raw)
}

fn fm_form_rel(raw string, mut res Response) ?string {
	rel := fm_clean_rel(raw) or {
		fm_fail(mut res, 403, 'Invalid path.')
		return none
	}
	return rel
}

fn fm_valid_rel(rel string) bool {
	return fm_clean_rel(rel) or { return false } == rel
}

fn fm_valid_name(name string) bool {
	if name == '' || name == '.' || name == '..' {
		return false
	}
	if name.len > 255 {
		return false
	}
	for c in name {
		if c < 32 || c == 127 || c == `/` || c == `\\` {
			return false
		}
	}
	$if windows {
		if name.contains(':') {
			return false
		}
	}
	return true
}

fn fm_join_rel(dir string, name string) string {
	if dir == '' {
		return name
	}
	return dir + '/' + name
}

fn fm_parent_rel(rel string) string {
	idx := rel.last_index_u8(`/`)
	if idx < 0 {
		return ''
	}
	return rel[..idx]
}

fn fm_base_name(name string) string {
	mut n := name.replace('\\', '/')
	idx := n.last_index_u8(`/`)
	if idx >= 0 {
		n = n[idx + 1..]
	}
	return n
}

fn fm_dir_empty(path string) bool {
	names := os.ls(path) or { return false }
	return names.len == 0
}

fn fm_can_edit(name string, size u64, max_size int) bool {
	if size > u64(max_size) {
		return false
	}
	ext := os.file_ext(name).to_lower()
	if ext == '' {
		return true
	}
	return ext in ['.txt', '.text', '.md', '.markdown', '.html', '.htm', '.css', '.js', '.mjs',
		'.json', '.xml', '.svg', '.csv', '.log', '.ini', '.conf', '.cfg', '.sh', '.v', '.go', '.rs',
		'.c', '.h', '.cpp', '.hpp', '.py', '.toml', '.yaml', '.yml', '.sql', '.rss', '.atom', '.diff',
		'.patch', '.gitignore']
}

fn fm_size(size u64) string {
	if size < 1024 {
		return '${size} B'
	}
	if size < 1024 * 1024 {
		return '${size / 1024} KiB'
	}
	if size < 1024 * 1024 * 1024 {
		return '${size / (1024 * 1024)} MiB'
	}
	return '${size / (1024 * 1024 * 1024)} GiB'
}

fn fm_atomic_write(path string, data []u8) ! {
	tmp := '${path}.fm-tmp-${time.now().unix_nano()}-${rand.u64()}'
	os.write_bytes(tmp, data) or {
		os.rm(tmp) or {}
		return error('write failed: ${err}')
	}
	os.rename(tmp, path) or {
		os.rm(tmp) or {}
		return error('rename failed: ${err}')
	}
}

fn fm_content_disposition(name string) string {
	plain := fm_ascii_filename(name)
	mut out := 'attachment; filename="${plain}"'
	if plain != name {
		out += "; filename*=UTF-8''${url_encode_segment(name)}"
	}
	return out
}

fn fm_ascii_filename(name string) string {
	mut out := []u8{cap: name.len}
	for c in name {
		if c >= 32 && c < 127 && c != `"` && c != `\\` && c != `/` {
			out << c
		} else {
			out << `_`
		}
	}
	if out.len == 0 {
		return 'download'
	}
	return out.bytestr()
}

fn fm_new_token() string {
	return '${rand.u64():x}${rand.u64():x}'
}

fn fm_token_valid(got string, want string) bool {
	if got == '' || want == '' || got.len != want.len {
		return false
	}
	mut diff := u8(0)
	for i in 0 .. want.len {
		diff |= got[i] ^ want[i]
	}
	return diff == 0
}

fn fm_parse_form(req &Request) FmForm {
	mut form := FmForm{
		fields: fm_parse_urlencoded(req.query_string)
		files:  map[string]FmUpload{}
	}
	ctype := (req.header('content-type') or { '' }).to_lower()
	if ctype.starts_with('application/x-www-form-urlencoded') {
		for k, v in fm_parse_urlencoded(req.body_text()) {
			form.fields[k] = v
		}
	} else if ctype.starts_with('multipart/form-data') {
		boundary := fm_header_param(ctype, 'boundary') or { '' }
		if boundary != '' {
			parts := fm_parse_multipart(req.body, boundary)
			for k, v in parts.fields {
				form.fields[k] = v
			}
			for k, v in parts.files {
				form.files[k] = v
			}
		}
	}
	return form
}

fn fm_parse_urlencoded(raw string) map[string]string {
	mut out := map[string]string{}
	if raw == '' {
		return out
	}
	for pair in raw.split('&') {
		if pair == '' {
			continue
		}
		eq := pair.index_u8(`=`)
		if eq < 0 {
			out[fm_decode_component(pair)] = ''
			continue
		}
		key := fm_decode_component(pair[..eq])
		val := fm_decode_component(pair[eq + 1..])
		out[key] = val
	}
	return out
}

fn fm_parse_multipart(body []u8, boundary string) FmForm {
	mut form := FmForm{
		fields: map[string]string{}
		files:  map[string]FmUpload{}
	}
	text := body.bytestr()
	delim := '--${boundary}'
	for raw_part in text.split(delim) {
		mut part := raw_part
		if part.starts_with('\r\n') {
			part = part[2..]
		}
		if part == '' || part.starts_with('--') {
			continue
		}
		sep := part.index('\r\n\r\n') or { continue }
		head := part[..sep]
		mut data := part[sep + 4..]
		if data.ends_with('\r\n') {
			data = data[..data.len - 2]
		}
		mut disposition := ''
		for line in head.split('\r\n') {
			if line.to_lower().starts_with('content-disposition:') {
				disposition = line.all_after(':').trim_space()
			}
		}
		if disposition == '' {
			continue
		}
		name := fm_header_param(disposition, 'name') or { continue }
		filename := fm_header_param(disposition, 'filename') or { '' }
		if filename != '' {
			form.files[name] = FmUpload{
				filename: filename
				data:     data.bytes()
			}
		} else {
			form.fields[name] = data
		}
	}
	return form
}

fn fm_header_param(value string, key string) ?string {
	parts := value.split(';')
	for i, part in parts {
		if i == 0 {
			continue
		}
		eq := part.index_u8(`=`)
		if eq < 0 {
			continue
		}
		k := part[..eq].trim_space().to_lower()
		if k != key.to_lower() {
			continue
		}
		mut v := part[eq + 1..].trim_space()
		if v.len >= 2 && v.starts_with('"') && v.ends_with('"') {
			v = v[1..v.len - 1]
			v = v.replace('\\"', '"').replace('\\\\', '\\')
		}
		return v
	}
	return none
}

fn fm_decode_component(s string) string {
	mut out := []u8{cap: s.len}
	mut i := 0
	for i < s.len {
		c := s[i]
		if c == `+` {
			out << ` `
			i++
		} else if c == `%` && i + 2 < s.len {
			hi := hex_val(s[i + 1])
			lo := hex_val(s[i + 2])
			if hi >= 0 && lo >= 0 {
				out << u8(hi * 16 + lo)
				i += 3
			} else {
				out << c
				i++
			}
		} else {
			out << c
			i++
		}
	}
	return out.bytestr()
}
