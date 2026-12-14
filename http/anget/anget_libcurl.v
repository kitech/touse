module anget

import os
import vcp.curlv
import vcp.tcchf

struct ProgressCtx {
	mgr &TaskManager
	id  string
}

fn progress_cb(cbval voidptr, dltotal int, dlnow int, ultotal int, ulnow int) {
	ctx := unsafe { &ProgressCtx(cbval) }
	ctx.mgr.progress(ctx.id, i64(dlnow), i64(dltotal))
}

// libcurl_run downloads one task with one Curl instance and one thread.
pub fn libcurl_run(mgr &TaskManager, id string, opts DownloadOptions) {
	mut t := mgr.get(id) or { return }
	if t.cancel_requested {
		mgr.mark_canceled(id)
		return
	}
	mgr.mark_running(id)
	t = mgr.get(id) or { return }
	url := t.urls[0]
	mut c := curlv.new()
	c.url(url)
	c.useragent(opts.user_agent)
	if opts.connect_timeout > 0 {
		c.timeout(opts.connect_timeout)
	}
	if opts.proxy != '' {
		c.proxy(opts.proxy)
	}
	for h in t.headers {
		c.header_line(h)
	}
	limit := effective_limit(t.max_speed, opts.max_speed)
	if limit > 0 {
		c.max_rate(int(limit))
	}
	part := os.join_path(t.dir, t.out + '.part')
	ctx := &ProgressCtx{
		mgr: mgr
		id:  id
	}
	c.progresscb(progress_cb, voidptr(ctx))
	c.get_tofile(part) or {
		cur := mgr.get(id) or { return }
		if cur.cancel_requested {
			mgr.mark_canceled(id)
			os.rm(part) or {}
		} else {
			mgr.mark_error(id, err.msg())
		}
		return
	}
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
		mgr.mark_error(id, 'rename failed: ${err.msg()}')
		return
	}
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
