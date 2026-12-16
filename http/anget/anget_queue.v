module anget

import sync
import time

// DownloadOptions are the engine settings snapshot used by worker threads.
pub struct DownloadOptions {
pub mut:
	backend         string = 'libcurl'
	user_agent      string = 'anget/0.1'
	proxy           string
	connect_timeout int = 30
	max_speed       i64
	limiter         &BandwidthLimiter = unsafe { nil }
	discard_partial bool
	auto_retry      bool
	retry_max       int = 3
	retry_wait      int = 5
	ytdlp_path          string
	ytdlp_format        string
	ytdlp_extra_args    string
	ytdlp_cookies       string
	ytdlp_playlist      bool
	ytdlp_external      string
	ytdlp_external_args string
}

// Scheduler starts waiting tasks, bounded by max_running.
pub struct Scheduler {
pub mut:
	max_running int = 2
mut:
	mu      &sync.Mutex = unsafe { nil }
	manager &TaskManager
	running int
	opts    DownloadOptions
	aria2   &Aria2Client = unsafe { nil }
}

pub fn new_scheduler(mgr &TaskManager, opts DownloadOptions, max_running int) &Scheduler {
	return &Scheduler{
		max_running: max_running
		mu:          sync.new_mutex()
		manager:     mgr
		opts:        opts
	}
}

pub fn (s &Scheduler) options() DownloadOptions {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.opts
}

pub fn (s &Scheduler) set_options(opts DownloadOptions) {
	s.mu.lock()
	s.opts = opts
	s.mu.unlock()
}

pub fn (s &Scheduler) set_aria2(client &Aria2Client) {
	s.mu.lock()
	s.aria2 = client
	s.mu.unlock()
}

pub fn (s &Scheduler) set_max(n int) {
	s.mu.lock()
	s.max_running = if n < 1 { 1 } else if n > 16 { 16 } else { n }
	s.mu.unlock()
	s.kick()
}

// kick starts as many waiting tasks as the concurrency limit allows.
pub fn (s &Scheduler) kick() {
	s.mu.lock()
	mut start := []string{}
	mut opts := DownloadOptions{}
	if s.running < s.max_running {
		opts = s.opts
		for id in s.manager.ids() {
			if s.running >= s.max_running {
				break
			}
			t := s.manager.get(id) or { continue }
			if t.status == status_waiting && !t.pause_requested && !t.cancel_requested && !t.deleted {
				if t.backend == 'aria2' && t.gid != '' {
					continue
				}
				s.running++
				start << id
			}
		}
	}
	s.mu.unlock()
	for id in start {
		spawn run_task(s.manager, s, id, opts)
	}
}

fn run_task(mgr &TaskManager, sched &Scheduler, id string, opts DownloadOptions) {
	t0 := mgr.get(id) or {
		sched.done()
		return
	}
	// 任务可以单独指定后端，否则用服务端默认值。
	backend := if t0.backend != '' { t0.backend } else { opts.backend }
	match backend {
		'libcurl' { libcurl_run(mgr, id, opts) }
		'aria2' { aria2_run(mgr, sched.aria2, id, opts) }
		'ytdlp' { ytdlp_run(mgr, id, opts) }
		else { mgr.mark_error(id, 'unknown backend: ${backend}') }
	}
	if opts.auto_retry {
		if t := mgr.get(id) {
			if t.status == status_error && !t.deleted && !t.cancel_requested && t.error.retryable {
				limit := if t.max_tries > 0 { t.max_tries } else { opts.retry_max }
				if t.tries < limit {
					mgr.append_log(id, 'auto retry in ${opts.retry_wait}s (${t.tries}/${limit})')
					spawn delayed_retry(mgr, sched, id, opts.retry_wait)
				}
			}
		}
	}
	sched.done()
}

fn delayed_retry(mgr &TaskManager, sched &Scheduler, id string, wait_seconds int) {
	time.sleep(wait_seconds * time.second)
	t := mgr.get(id) or { return }
	if t.deleted || t.cancel_requested || t.status != status_error {
		return
	}
	mgr.reset_for_resubmit(id)
	sched.kick()
}

fn (s &Scheduler) done() {
	s.mu.lock()
	if s.running > 0 {
		s.running--
	}
	s.mu.unlock()
	s.kick()
}
