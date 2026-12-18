module anget

import os
import time
import vcp.curlv
import vcp.tcchf

struct ProgressCtx {
	mgr     &TaskManager
	id      string
	base    i64
	url     string
	curl    &curlv.Curl
	limiter &BandwidthLimiter = unsafe { nil }
mut:
	last    i64
	checked bool
}

fn progress_cb(cbval voidptr, dltotal int, dlnow int, ultotal int, ulnow int) {
	mut ctx := unsafe { &ProgressCtx(cbval) }
	t := ctx.mgr.get(ctx.id) or { return }
	if t.pause_requested || t.cancel_requested {
		ctx.curl.abort_transfer()
	}
	done := ctx.base + i64(dlnow)
	total := if dltotal > 0 { ctx.base + i64(dltotal) } else { i64(0) }
	delta := done - ctx.last
	ctx.last = done
	if !ctx.checked && dlnow > 0 {
		ctx.checked = true
		ctx.mgr.set_resumable(ctx.id, resume_capability(ctx.url, ctx.curl.response_headers()))
	}
	if ctx.limiter != unsafe { nil } && delta > 0 {
		wait_ms := ctx.limiter.consume(delta)
		if wait_ms > 0 {
			time.sleep(wait_ms * time.millisecond)
		}
	}
	ctx.mgr.progress(ctx.id, done, total)
}

fn header_value(lines []string, name string) string {
	for line in lines {
		idx := line.index(':') or { -1 }
		if idx > 0 && line[..idx].trim_space().to_lower() == name {
			return line[idx + 1..].trim_space()
		}
	}
	return ''
}

// last_response_headers keeps only the headers of the final response, so a
// redirect chain does not leak its ETag/Content-Type into resume metadata.
fn last_response_headers(lines []string) []string {
	mut start := 0
	for i, line in lines {
		if line.starts_with('HTTP/') {
			start = i
		}
	}
	return lines[start..]
}

fn last_http_status(lines []string) int {
	hdrs := last_response_headers(lines)
	if hdrs.len == 0 {
		return 0
	}
	segs := hdrs[0].split(' ')
	if segs.len >= 2 {
		return segs[1].int()
	}
	return 0
}

// resume_capability decides from the URL scheme and the final response headers
// whether a partial download can be continued.
fn resume_capability(url string, lines []string) bool {
	hdrs := last_response_headers(lines)
	scheme := url.all_before('://').to_lower()
	if scheme == 'ftp' {
		// FTP resumes with the REST command.
		return true
	}
	if scheme != 'http' && scheme != 'https' {
		return false
	}
	status := last_http_status(hdrs)
	// 206/Content-Range is direct evidence that the server honored a range.
	if status == 206 || header_value(hdrs, 'content-range') != '' {
		return true
	}
	if header_value(hdrs, 'accept-ranges').to_lower().contains('bytes') {
		return true
	}
	// A chunked response without a length cannot be validated on resume.
	if header_value(hdrs, 'transfer-encoding').to_lower().contains('chunked') {
		return false
	}
	return false
}

// libcurl_run downloads one task with one Curl instance and one thread.
// A paused or canceled transfer is aborted from the progress callback and
// resumed later from the .part file size.
pub fn libcurl_run(mgr &TaskManager, id string, opts DownloadOptions) {
	libcurl_attempt(mgr, id, opts, true)
}

fn libcurl_attempt(mgr &TaskManager, id string, opts DownloadOptions, allow_resume bool) {
	mut t := mgr.get(id) or { return }
	if t.cancel_requested {
		mgr.mark_canceled(id)
		return
	}
	mgr.mark_running(id)
	t = mgr.get(id) or { return }
	url := t.urls[0]
	part := os.join_path(t.dir, t.out + '.part')
	mut offset := i64(0)
	if allow_resume && os.exists(part) {
		offset = os.file_size(part)
	}
	mgr.set_files(id, [TaskFile{
		index: 1
		path: os.join_path(t.dir, t.out)
		total: t.total
		done: offset
	}])
	mgr.append_log(id, 'libcurl: start ${url} offset=${offset}')
	mut c := curlv.new()
	c.url(url)
	c.useragent(opts.user_agent)
	c.followlocation(true)
	if opts.connect_timeout > 0 {
		c.timeout(opts.connect_timeout)
	}
	proxy := if t.proxy != '' { t.proxy } else { opts.proxy }
	if proxy != '' {
		c.proxy(proxy)
	}
	for h in t.headers {
		c.header_line(h)
	}
	if offset > 0 {
		c.resume_from(offset)
		if t.etag != '' {
			c.header('If-Range', t.etag)
		}
	}
	limit := t.max_speed
	if limit > 0 {
		c.max_rate(int(limit))
	}
	ctx := &ProgressCtx{
		mgr:     mgr
		id:      id
		base:    offset
		url:     url
		curl:    c
		limiter: opts.limiter
	}
	c.progresscb(progress_cb, voidptr(ctx))
	res := c.get_tofile(part) or {
		hdrs := last_response_headers(c.response_headers())
		mgr.set_resume_info(id, header_value(hdrs, 'etag'), header_value(hdrs, 'last-modified'))
		mgr.set_resumable(id, resume_capability(url, c.response_headers()))
		cur := mgr.get(id) or { return }
		if cur.cancel_requested {
			mgr.append_log(id, 'libcurl: canceled')
			mgr.mark_canceled(id)
			os.rm(part) or {}
		} else if cur.pause_requested {
			mgr.append_log(id, 'libcurl: paused at ${cur.done}')
			mgr.mark_paused(id)
		} else {
			mgr.append_log(id, 'libcurl: error: ${err.msg()}')
			mut code := 'curl_${err.code()}'
			// 只有服务器忽略 Range（200）时才丢弃 .part，其他错误保留以便续传。
			if offset > 0 && last_http_status(hdrs) == 200 {
				os.rm(part) or {}
				code = 'resume_unsupported'
			} else if opts.discard_partial {
				os.rm(part) or {}
			}
			mgr.mark_error_ex(id, TaskError{
				code:    code
				message: err.msg()
				backend: 'libcurl'
				url:     url
				at:      time.now().unix()
			})
		}
		return
	}
	if res.stcode == 416 && offset > 0 {
		// 续传偏移与服务端不一致：丢弃 .part，自动从 0 重下一次。
		os.rm(part) or {}
		mgr.append_log(id, 'libcurl: 416 on resume, restarting from 0')
		libcurl_attempt(mgr, id, opts, false)
		return
	}
	if res.stcode >= 300 {
		os.rm(part) or {}
		mgr.mark_error_ex(id, TaskError{
			code:        'http_${res.stcode}'
			message:     'HTTP ${res.stcode} ${res.stline}'
			backend:     'libcurl'
			url:         url
			http_status: res.stcode
			at:          time.now().unix()
		})
		return
	}
	hdrs := last_response_headers(c.response_headers())
	mgr.set_resume_info(id, header_value(hdrs, 'etag'), header_value(hdrs, 'last-modified'))
	cur := mgr.get(id) or { return }
	if cur.cancel_requested {
		mgr.mark_canceled(id)
		os.rm(part) or {}
		return
	}
	final := os.join_path(cur.dir, cur.out)
	if os.exists(final) {
		os.rm(final) or {}
	}
	os.mv(part, final) or {
		mgr.mark_error_ex(id, TaskError{
			code:    'rename_failed'
			message: err.msg()
			backend: 'libcurl'
			url:     url
			at:      time.now().unix()
		})
		return
	}
	size := os.file_size(final)
	mgr.set_files(id, [TaskFile{
		index: 1
		path: final
		total: size
		done: size
		complete: true
	}])
	mgr.set_resumable(id, resume_capability(url, c.response_headers()))
	mgr.append_log(id, 'libcurl: complete ${final}')
	mgr.mark_complete(id)
}
