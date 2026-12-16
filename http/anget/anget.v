module anget

import os
import sync
import time
import touse.http
import vcp.curlv

// Options are the startup parameters passed by haddy.
pub struct Options {
pub mut:
	dir            string
	max_concurrent int
	backend        string
}

// App is one anget instance shared by every haddy listener.
pub struct App {
pub mut:
	dir       string
	manager   &TaskManager  = vnil
	scheduler &Scheduler  = vnil
	config    &ConfigStore = vnil
	aria2     &Aria2Client  = vnil
	limiter   &BandwidthLimiter = vnil
	ui        &UiStore = vnil
mut:
	aria_mu &sync.Mutex = unsafe { nil }
	log_mu &sync.Mutex = unsafe { nil }
	logs   []string
}

// new creates the data directory, loads config and tasks, and starts the
// scheduler for tasks left waiting by a previous run.
pub fn new(opts Options) !&App {
	// curl_global_init 必须在任何线程使用 libcurl 之前、主线程里执行一次。
	curlv.global_init()
	mut dir := opts.dir
	if dir == '' {
		dir = os.join_path(os.home_dir(), 'anget')
	}
	dir = expand_home(dir)
	os.mkdir_all(dir)!

	cfg := new_config_store(dir)
	cfg.load()!
	mut conf := cfg.get()
	// 下载目录默认就是数据目录；旧的 <dir>/downloads 默认值自动迁移。
	legacy := os.join_path(dir, 'downloads')
	if conf.download_dir == '' || conf.download_dir == legacy {
		cfg.update({
			'download_dir': [dir]
		})
		conf = cfg.get()
	}
	if !conf.download_dir.starts_with('/') {
		cfg.update({
			'download_dir': [os.join_path(dir, expand_home(conf.download_dir))]
		})
		conf = cfg.get()
	}
	os.mkdir_all(expand_home(conf.download_dir))!

	mgr := new_task_manager(dir)
	mgr.load() or { eprintln('anget: load tasks: ${err}') }
	mgr.set_max_tasks(conf.max_tasks)
	mgr.start_autosave()

	backend := if opts.backend != '' { opts.backend } else { conf.backend }
	limiter := new_bandwidth_limiter(conf.global_max_speed)
	dl := DownloadOptions{
		backend:         backend
		user_agent:      conf.user_agent
		proxy:           conf.proxy
		connect_timeout: conf.connect_timeout
		max_speed:       conf.global_max_speed
		limiter:         limiter
		discard_partial: conf.discard_partial
		auto_retry:      conf.auto_retry
		retry_max:       conf.retry_max
		retry_wait:      conf.retry_wait
		ytdlp_path:          conf.ytdlp_path
		ytdlp_format:        conf.ytdlp_format
		ytdlp_extra_args:    conf.ytdlp_extra_args
		ytdlp_cookies:       conf.ytdlp_cookies
		ytdlp_playlist:      conf.ytdlp_playlist
		ytdlp_external:      conf.ytdlp_external
		ytdlp_external_args: conf.ytdlp_external_args
	}
	maxc := if opts.max_concurrent > 0 { opts.max_concurrent } else { conf.max_concurrent }
	sched := new_scheduler(mgr, dl, maxc)
	aria := new_aria2_client(dir, expand_home(conf.download_dir), conf.aria2_path)
	aria.configure(conf.max_concurrent, conf.global_max_speed, conf.split, conf.max_connection_per_server, conf.min_split_size)
	sched.set_aria2(aria)
	uistore := new_ui_store(dir)
	uistore.load()
	app := &App{
		dir:       dir
		manager:   mgr
		scheduler: sched
		config:    cfg
		aria2:     aria
		limiter:   limiter
		ui:        uistore
		aria_mu:   sync.new_mutex()
		log_mu:    sync.new_mutex()
	}
	if backend == 'aria2' {
		app.ensure_aria2()
	}
	return app
}

// start resumes tasks left waiting by a previous run. Call it after the HTTP
// server is listening, not from new().
pub fn (a &App) start() {
	a.scheduler.kick()
}

// ensure_aria2 starts the daemon and the status poller once.
fn (a &App) ensure_aria2() {
	a.aria_mu.lock()
	defer {
		a.aria_mu.unlock()
	}
	if a.aria2.started {
		return
	}
	a.aria2.start() or {
		eprintln('anget: aria2: ${err}')
		a.log('aria2 start failed: ${err}')
		return
	}
	a.log('aria2 rpc started on 127.0.0.1:${a.aria2.port}')
	spawn aria2_poll_loop(a.aria2, a.manager)
}

// handler returns the http.Handler mounted at /anget/.
pub fn handler(app &App) http.Handler {
	return fn [app] (mut req http.Request, mut res http.Response) ! {
		app.handle(mut req, mut res)!
	}
}

fn (a &App) handle(mut req http.Request, mut res http.Response) ! {
	if a.config.get().allow_cors {
		res.header('Access-Control-Allow-Origin', '*')
		res.header('Access-Control-Allow-Headers', 'Content-Type, X-Anget-Token, Authorization')
		res.header('Access-Control-Allow-Methods', 'GET, HEAD, POST, PATCH, PUT, DELETE, OPTIONS')
	}
	res.header('X-Content-Type-Options', 'nosniff')
	if req.method == 'OPTIONS' {
		res.set_status(204)
		return
	}
	path := req.path
	if path == '/anget' {
		res.redirect('/anget/')
		return
	}
	if path == '/anget/' || path == '/anget/index.html' {
		res.header('Cache-Control', 'no-cache')
		res.html(anget_html)
		return
	}
	if path == '/anget/anget.css' {
		res.header('Content-Type', 'text/css; charset=utf-8')
		res.header('Cache-Control', 'no-cache')
		res.write(anget_css.bytes())
		return
	}
	if path == '/anget/anget.js' {
		res.header('Content-Type', 'application/javascript; charset=utf-8')
		res.header('Cache-Control', 'no-cache')
		res.write(anget_js.bytes())
		return
	}
	api_prefix := '/anget/api/v1/'
	if path.starts_with(api_prefix) {
		sub := path[api_prefix.len..]
		a.handle_api(sub, mut req, mut res)
		return
	}
	res.set_status(404)
	res.text('not found\n')
}

// expand_home expands a leading ~ using the current user's home directory.
pub fn expand_home(p string) string {
	if p == '~' {
		return os.home_dir()
	}
	if p.starts_with('~/') {
		return os.join_path(os.home_dir(), p[2..])
	}
	return p
}

// safe_filename strips directories and dangerous characters from a name.
pub fn safe_filename(name string) string {
	mut n := name.trim_space()
	n = n.replace('\\', '/')
	n = n.all_after_last('/')
	n = n.replace('\x00', '')
	n = n.replace('..', '')
	n = n.trim_left('.')
	n = n.trim_space()
	if n == '' || n == '.' {
		n = 'download'
	}
	if n.len > 200 {
		// 不要截断到 UTF-8 字符中间。
		mut cut := 200
		for cut > 0 && (n[cut] & 0xC0) == 0x80 {
			cut--
		}
		n = n[..cut]
	}
	return n
}

fn normalize_path(p string) string {
	mut parts := []string{}
	for seg in p.split('/') {
		if seg == '' || seg == '.' {
			continue
		}
		if seg == '..' {
			if parts.len > 0 {
				parts.delete_last()
			}
			continue
		}
		parts << seg
	}
	return '/' + parts.join('/')
}

// real_path_of returns the real path of p, resolving the existing ancestor and
// appending the not-yet-existing remainder.
fn real_path_of(p string) string {
	mut cur := p
	mut rest := []string{}
	for {
		if os.exists(cur) {
			mut full := os.real_path(cur)
			for i := rest.len - 1; i >= 0; i-- {
				full = os.join_path(full, rest[i])
			}
			return normalize_path(full)
		}
		parent := os.dir(cur)
		if parent == '' || parent == cur {
			return normalize_path(p)
		}
		rest << os.base(cur)
		cur = parent
	}
	return normalize_path(p)
}

// resolve_download_dir confines a requested directory to the configured base.
pub fn resolve_download_dir(base string, requested string) !string {
	b := normalize_path(expand_home(base))
	os.mkdir_all(b) or {}
	if requested == '' {
		return b
	}
	mut r := expand_home(requested.trim_space())
	if !r.starts_with('/') {
		r = b + '/' + r
	}
	n := normalize_path(r)
	if b != '/' && n != b && !n.starts_with(b + '/') {
		return error('directory escapes the download base: ${requested}')
	}
	breal := normalize_path(os.real_path(b))
	nreal := real_path_of(n)
	if breal != '/' && nreal != breal && !nreal.starts_with(breal + '/') {
		return error('directory escapes the download base (symlink): ${requested}')
	}
	return n
}

// validate_urls keeps only supported schemes and rejects everything else.
pub fn validate_urls(urls []string) ![]string {
	mut out := []string{}
	for raw in urls {
		u := raw.trim_space()
		if u == '' {
			continue
		}
		if !(u.starts_with('http://') || u.starts_with('https://') || u.starts_with('ftp://')) {
			return error('unsupported url scheme: ${u}')
		}
		out << u
	}
	if out.len == 0 {
		return error('missing url')
	}
	return out
}

// filename_from_url derives a safe file name from a URL.
pub fn filename_from_url(u string) string {
	mut s := u
	q := s.index('?') or { -1 }
	if q >= 0 {
		s = s[..q]
	}
	h := s.index('#') or { -1 }
	if h >= 0 {
		s = s[..h]
	}
	s = s.all_after_last('/')
	return safe_filename(s)
}

// compound_exts are archive suffixes that must stay together when a
// duplicate suffix like (1) is inserted into a file name.
const compound_exts = [
	'.tar.gz',
	'.tar.bz2',
	'.tar.xz',
	'.tar.zst',
	'.tar.lz',
	'.tar.lzma',
	'.tar.z',
]

// split_name_ext separates a name into stem and extension, treating compound
// archive extensions and numeric multi-volume suffixes as one extension.
pub fn split_name_ext(name string) (string, string) {
	low := name.to_lower()
	for ce in compound_exts {
		if low.ends_with(ce) {
			return name[..name.len - ce.len], name[name.len - ce.len..]
		}
	}
	dot := name.last_index_u8(`.`)
	if dot > 0 {
		ext := name[dot + 1..]
		// 多卷压缩：file.7z.001 → 扩展名 .7z.001
		if ext.len == 3 && is_digits(ext) {
			mut start := -1
			mut i := dot - 1
			for i >= 0 {
				if name[i] == `.` {
					start = i
					break
				}
				i--
			}
			if start > 0 {
				return name[..start], name[start..]
			}
		}
		return name[..dot], name[dot..]
	}
	return name, ''
}

// unique_out appends (1), (2), ... until dir/name does not exist.
pub fn unique_out(dir string, name string) string {
	if !os.exists(os.join_path(dir, name)) {
		return name
	}
	base, ext := split_name_ext(name)
	mut i := 1
	mut cand := name
	for {
		cand = '${base} (${i})${ext}'
		if !os.exists(os.join_path(dir, cand)) {
			break
		}
		i++
	}
	return cand
}

// log appends one line to the server log ring.
pub fn (a &App) log(line string) {
	a.log_mu.lock()
	a.logs << '[${time.now().unix()}] ' + line
	if a.logs.len > 500 {
		a.logs = a.logs[a.logs.len - 500..]
	}
	a.log_mu.unlock()
}

pub fn (a &App) log_tail(tail int) []string {
	a.log_mu.lock()
	defer {
		a.log_mu.unlock()
	}
	n := if tail <= 0 || tail > a.logs.len { a.logs.len } else { tail }
	return a.logs[a.logs.len - n..]
}
