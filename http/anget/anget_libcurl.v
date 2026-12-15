module anget

import os
import time
import vcp.curlv
import vcp.tcchf

struct ProgressCtx {
	mgr  &TaskManager
	id   string
	base i64
	curl &curlv.Curl
}

fn progress_cb(cbval voidptr, dltotal int, dlnow int, ultotal int, ulnow int) {
	ctx := unsafe { &ProgressCtx(cbval) }
	t := ctx.mgr.get(ctx.id) or { return }
	if t.pause_requested || t.cancel_requested {
		ctx.curl.abort_transfer()
	}
	done := ctx.base + i64(dlnow)
	total := if dltotal > 0 { ctx.base + i64(dltotal) } else { i64(0) }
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

// libcurl_run downloads one task with one Curl instance and one thread.
// A paused or canceled transfer is aborted from the progress callback and
// resumed later from the .part file size.
pub fn libcurl_run(mgr &TaskManager, id string, opts DownloadOptions) {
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
	if os.exists(part) {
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
	if opts.proxy != '' {
		c.proxy(opts.proxy)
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
	limit := effective_limit(t.max_speed, opts.max_speed)
	if limit > 0 {
		c.max_rate(int(limit))
	}
	ctx := &ProgressCtx{
		mgr:  mgr
		id:   id
		base: offset
		curl: c
	}
	c.progresscb(progress_cb, voidptr(ctx))
	res := c.get_tofile(part) or {
		mgr.set_resume_info(id, header_value(c.response_headers(), 'etag'), header_value(c.response_headers(), 'last-modified'))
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
			if offset > 0 {
				os.rm(part) or {}
				code = 'resume_failed'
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
	mgr.set_resume_info(id, header_value(c.response_headers(), 'etag'), header_value(c.response_headers(), 'last-modified'))
	cur := mgr.get(id) or { return }
	if cur.cancel_requested {
		mgr.mark_canceled(id)
		os.rm(part) or {}
		return
	}
	if cur.pause_requested {
		mgr.mark_paused(id)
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
	mgr.set_resumable(id, header_value(c.response_headers(), 'accept-ranges').to_lower().contains('bytes'))
	mgr.append_log(id, 'libcurl: complete ${final}')
	mgr.mark_complete(id)
}

fn effective_limit(task_limit i64, global_limit i64) i64 {
	if task_limit > 0 && global_limit > 0 {
		return if task_limit < global_limit { task_limit } else { global_limit }
	}
	if task_limit > 0 {
		return task_limit
	}
	return global_limit
}
