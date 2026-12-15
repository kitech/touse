module anget

import sync

// DownloadOptions are the engine settings snapshot used by worker threads.
pub struct DownloadOptions {
pub mut:
	backend         string = 'libcurl'
	user_agent      string = 'anget/0.1'
	proxy           string
	connect_timeout int = 30
	max_speed       i64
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
	match opts.backend {
		'libcurl' { libcurl_run(mgr, id, opts) }
		'aria2' { aria2_run(mgr, sched.aria2, id, opts) }
		else { mgr.mark_error(id, 'unknown backend: ${opts.backend}') }
	}
	sched.done()
}

fn (s &Scheduler) done() {
	s.mu.lock()
	if s.running > 0 {
		s.running--
	}
	s.mu.unlock()
	s.kick()
}
