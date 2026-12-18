module anget

import net
import os
import rand
import sync
import time
import vcp.curlv
import vcp.json

// ---- aria2 JSON-RPC types (pub: decoded inside vcp.json) ----

pub struct AriaErr {
pub mut:
	code    int
	message string
}

pub struct AriaStrResp {
pub mut:
	id     string
	result string
	error  AriaErr
}

pub struct AriaVersion {
pub mut:
	version string
}

pub struct AriaVersionResp {
pub mut:
	id     string
	result AriaVersion
	error  AriaErr
}

pub struct AriaFile {
pub mut:
	index            string
	path             string
	length           string
	completed_length string @[json: 'completedLength']
	selected         string
}

pub struct AriaTask {
pub mut:
	gid              string
	status           string
	total_length     string @[json: 'totalLength']
	completed_length string @[json: 'completedLength']
	download_speed   string @[json: 'downloadSpeed']
	error_code       string @[json: 'errorCode']
	error_message    string @[json: 'errorMessage']
	dir              string
	files            []AriaFile
	connections      string
}

pub struct AriaTaskResp {
pub mut:
	id     string
	result AriaTask
	error  AriaErr
}

pub struct AriaTasksResp {
pub mut:
	id     string
	result []AriaTask
	error  AriaErr
}

// Aria2Client owns the aria2c daemon and its JSON-RPC endpoint.
pub struct Aria2Client {
pub mut:
	started bool
	port    int
	path    string
mut:
	mu               &sync.Mutex = unsafe { nil }
	secret           string
	proc             &os.Process = unsafe { nil }
	data_dir         string
	download_dir     string
	max_concurrent   int = 2
	global_max_speed i64
	split            int = 5
	max_conns        int = 1
	min_split_size   string = '20M'
}

pub fn new_aria2_client(data_dir string, download_dir string, path string) &Aria2Client {
	return &Aria2Client{
		mu:           sync.new_mutex()
		data_dir:     data_dir
		download_dir: download_dir
		path:         if path != '' { path } else { 'aria2c' }
	}
}

pub fn (c &Aria2Client) configure(max_concurrent int, global_max_speed i64, split int, max_conns int, min_split_size string) {
	if max_concurrent > 0 {
		c.max_concurrent = max_concurrent
	}
	c.global_max_speed = global_max_speed
	if split > 0 {
		c.split = split
	}
	if max_conns > 0 {
		c.max_conns = max_conns
	}
	if min_split_size != '' {
		c.min_split_size = min_split_size
	}
}

fn free_port() !int {
	for p in 6810 .. 6900 {
		mut l := net.listen_tcp(.ip, '127.0.0.1:${p}') or { continue }
		l.close() or {}
		return p
	}
	return error('no free port for aria2 rpc')
}

fn C.kill(pid int, sig int) int

// start launches aria2c with RPC on a free local port. The daemon exits with
// haddy thanks to --stop-with-process.
pub fn (c &Aria2Client) start() ! {
	c.mu.lock()
	defer {
		c.mu.unlock()
	}
	if c.started {
		return
	}
	exe := os.find_abs_path_of_executable(c.path) or { return error('aria2c not found: ${c.path}') }
	port := free_port()!
	secret := rand.hex(16)
	session := os.join_path(c.data_dir, 'aria2.session')
	log_path := os.join_path(c.data_dir, 'aria2.log')
	mut args := [
		'--enable-rpc',
		'--rpc-listen-all=false',
		'--rpc-listen-port=${port}',
		'--rpc-secret=${secret}',
		'--dir=${c.download_dir}',
		'--continue=true',
		'--max-concurrent-downloads=${c.max_concurrent}',
		'--save-session=${session}',
		'--auto-save-interval=30',
		'--log=${log_path}',
		'--log-level=warn',
		'--stop-with-process=${os.getpid()}',
	]
	// 不加载 aria2 session：tasks.json 是唯一事实来源，否则重启后
	// 同一文件会被 session 和重新提交各下载一次。
	if c.global_max_speed > 0 {
		args << '--max-overall-download-limit=${c.global_max_speed}'
	}
	mut p := os.new_process(exe)
	p.set_args(args)
	p.run()
	c.port = port
	c.secret = secret
	c.proc = p
	c.started = true
	mut last := ''
	for _ in 0 .. 30 {
		time.sleep(100 * time.millisecond)
		version := c.get_version() or {
			last = err.msg()
			''
		}
		if version != '' {
			return
		}
	}
	c.started = false
	C.kill(p.pid, 15)
	p.wait()
	return error('aria2c rpc did not start: ${last}')
}

fn (c &Aria2Client) token() string {
	return json.encode('token:${c.secret}')
}

fn (c &Aria2Client) rpc(method string, params string) !string {
	if !c.started {
		return error('aria2 backend is not running')
	}
	body := '{"jsonrpc":"2.0","id":"anget","method":"${method}","params":[${params}]}'
	mut ex := curlv.new()
	ex.quiet(true)
	ex.url('http://127.0.0.1:${c.port}/jsonrpc')
	ex.header('Content-Type', 'application/json')
	ex.data_field(body)
	res := ex.post()!
	if res.stcode != 200 {
		eprintln('anget: aria2 rpc ${method} http ${res.stcode}: ${res.data}')
		return error('aria2 rpc http ${res.stcode}')
	}
	return res.data
}

pub fn (c &Aria2Client) get_version() !string {
	text := c.rpc('aria2.getVersion', c.token())!
	r := json.decode[AriaVersionResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
	return r.result.version
}

pub fn (c &Aria2Client) add_uri(urls []string, options map[string]string, headers []string) !string {
	mut uj := []string{}
	for u in urls {
		uj << json.encode(u)
	}
	mut oj := []string{}
	for k, v in options {
		oj << json.encode(k) + ':' + json.encode(v)
	}
	if headers.len > 0 {
		mut hj := []string{}
		for h in headers {
			hj << json.encode(h)
		}
		oj << json.encode('header') + ':[' + hj.join(',') + ']'
	}
	params := c.token() + ',[' + uj.join(',') + '],{' + oj.join(',') + '}'
	text := c.rpc('aria2.addUri', params)!
	r := json.decode[AriaStrResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
	return r.result
}

fn (c &Aria2Client) keys() string {
	return '["gid","status","totalLength","completedLength","downloadSpeed","errorCode","errorMessage","dir","files","connections"]'
}

pub fn (c &Aria2Client) tell_status(gid string) !AriaTask {
	params := c.token() + ',' + json.encode(gid)
	text := c.rpc('aria2.tellStatus', params)!
	r := json.decode[AriaTaskResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
	return r.result
}

pub fn (c &Aria2Client) tell_active() ![]AriaTask {
	params := c.token() + ',' + c.keys()
	text := c.rpc('aria2.tellActive', params)!
	r := json.decode[AriaTasksResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
	return r.result
}

pub fn (c &Aria2Client) tell_waiting() ![]AriaTask {
	params := c.token() + ',0,100,' + c.keys()
	text := c.rpc('aria2.tellWaiting', params)!
	r := json.decode[AriaTasksResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
	return r.result
}

pub fn (c &Aria2Client) tell_stopped() ![]AriaTask {
	params := c.token() + ',0,100,' + c.keys()
	text := c.rpc('aria2.tellStopped', params)!
	r := json.decode[AriaTasksResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
	return r.result
}

fn (c &Aria2Client) simple_call(method string, gid string) ! {
	params := c.token() + ',' + json.encode(gid)
	text := c.rpc(method, params)!
	r := json.decode[AriaStrResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
}

pub fn (c &Aria2Client) pause(gid string) ! {
	c.simple_call('aria2.pause', gid)!
}

pub fn (c &Aria2Client) unpause(gid string) ! {
	c.simple_call('aria2.unpause', gid)!
}

pub fn (c &Aria2Client) remove(gid string) ! {
	c.simple_call('aria2.forceRemove', gid)!
}

pub fn (c &Aria2Client) change_global_option(options map[string]string) ! {	if options.len == 0 {
		return
	}
	mut pairs := []string{}
	for k, v in options {
		pairs << json.encode(k) + ':' + json.encode(v)
	}
	params := c.token() + ',{' + pairs.join(',') + '}'
	text := c.rpc('aria2.changeGlobalOption', params)!
	r := json.decode[AriaStrResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
}

// change_option updates options of one download (max-download-limit works on
// active downloads).
pub fn (c &Aria2Client) change_option(gid string, options map[string]string) ! {
	if options.len == 0 {
		return
	}
	mut pairs := []string{}
	for k, v in options {
		pairs << json.encode(k) + ':' + json.encode(v)
	}
	params := c.token() + ',' + json.encode(gid) + ',{' + pairs.join(',') + '}'
	text := c.rpc('aria2.changeOption', params)!
	r := json.decode[AriaStrResp](text) or { return error('aria2: ${err}') }
	if r.error.code != 0 {
		return error('aria2: ${r.error.message}')
	}
}

// sync copies aria2 status into the task manager.
pub fn (c &Aria2Client) sync(mgr &TaskManager) {
	if !c.started {
		return
	}
	mut all := []AriaTask{}
	if tasks := c.tell_active() {
		all << tasks
	}
	if tasks := c.tell_waiting() {
		all << tasks
	}
	if tasks := c.tell_stopped() {
		all << tasks
	}
	for at in all {
		id := mgr.find_by_gid(at.gid) or { continue }
		mgr.update_from_backend(id, at.completed_length.i64(), at.total_length.i64(), at.download_speed.i64())
		mgr.set_connections(id, at.connections.int())
		if at.files.len > 0 {
			mut files := []TaskFile{}
			for i, af in at.files {
				files << TaskFile{
					index:    i + 1
					path:     af.path
					total:    af.length.i64()
					done:     af.completed_length.i64()
					selected: af.selected == 'true'
					complete: af.length != '' && af.completed_length == af.length
				}
			}
			mgr.set_files(id, files)
		}
		t := mgr.get(id) or { continue }
		match at.status {
			'active' {
				if t.status != status_running {
					mgr.mark_running(id)
				}
			}
			'waiting' {
				if t.status == status_running {
					mgr.mark_waiting(id)
				}
			}
			'paused' {
				if t.status != status_paused {
					mgr.mark_paused(id)
				}
			}
			'complete' {
				if t.status != status_complete {
					mgr.append_log(id, 'aria2: complete')
					mgr.mark_complete(id)
				}
			}
			'error' {
				if t.status != status_error {
					mgr.append_log(id, 'aria2: error ${at.error_message} (${at.error_code})')
					u := if t.urls.len > 0 { t.urls[0] } else { '' }
					mgr.mark_error_ex(id, TaskError{
						code:    'aria2_${at.error_code}'
						message: at.error_message
						backend: 'aria2'
						url:     u
						at:      time.now().unix()
					})
				}
			}
			'removed' {
				if t.status != status_canceled {
					mgr.mark_canceled(id)
				}
			}
			else {}
		}
	}
}

// aria2_run hands one task to the aria2 daemon.
pub fn aria2_run(mgr &TaskManager, client &Aria2Client, id string, opts DownloadOptions) {
	if client == unsafe { nil } || !client.started {
		mgr.mark_error(id, 'aria2 backend is not running')
		return
	}
	t := mgr.get(id) or { return }
	mut o := map[string]string{}
	o['dir'] = t.dir
	o['out'] = t.out
	if t.max_speed > 0 {
		o['max-download-limit'] = t.max_speed.str()
	}
	if client.split > 0 {
		o['split'] = client.split.str()
	}
	if client.max_conns > 0 {
		o['max-connection-per-server'] = client.max_conns.str()
	}
	if client.min_split_size != '' {
		o['min-split-size'] = client.min_split_size
	}
	proxy := if t.proxy != '' { t.proxy } else { opts.proxy }
	if proxy != '' {
		o['all-proxy'] = proxy
	}
	gid := client.add_uri(t.urls, o, t.headers) or {
		mgr.append_log(id, 'aria2: submit failed: ${err.msg()}')
		u := if t.urls.len > 0 { t.urls[0] } else { '' }
		mgr.mark_error_ex(id, TaskError{
			code:    'aria2_rpc'
			message: err.msg()
			backend: 'aria2'
			url:     u
			at:      time.now().unix()
		})
		return
	}
	mgr.set_gid(id, gid)
	mgr.set_resumable(id, true)
	mgr.append_log(id, 'aria2: submitted gid=${gid}')
	mgr.mark_running(id)
}

// aria2_poll_loop keeps task state in sync with the aria2 daemon.
pub fn aria2_poll_loop(client &Aria2Client, mgr &TaskManager) {
	for {
		time.sleep(1 * time.second)
		if !client.started {
			continue
		}
		client.sync(mgr)
	}
}
