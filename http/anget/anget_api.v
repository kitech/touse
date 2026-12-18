module anget

import net
import net.urllib
import os
import touse.http
import vcp.json

pub const anget_version = 'anget 0.1'

// Params merges query string and form body parameters.
struct Params {
mut:
	query    urllib.Values
	form     urllib.Values
	has_form bool
	jobj     &json.JSON = unsafe { nil }
}

fn parse_params(req &http.Request) !Params {
	mut p := Params{}
	if req.query_string != '' {
		p.query = urllib.parse_query(req.query_string)!
	}
	ct := req.header('content-type') or { '' }
	if req.body.len > 0 && ct.to_lower().contains('application/x-www-form-urlencoded') {
		p.form = urllib.parse_query(req.body_text())!
		p.has_form = true
	}
	return p
}

fn (p &Params) all(key string) []string {
	mut out := p.query.get_all(key)
	if p.has_form {
		out << p.form.get_all(key)
	}
	if p.jobj != unsafe { nil } {
		v := p.jobj.key(key)
		if !v.isNull() {
			raw := v.json_str()
			if raw.starts_with('"') {
				out << (json.decode[string](raw) or { raw.trim('"') })
			} else {
				out << raw
			}
		}
	}
	return out
}

// merge_json_params adds a flat JSON body on top of query/form values.
fn merge_json_params(mut p Params, req &http.Request) ! {
	ct := req.header('content-type') or { '' }
	if !ct.to_lower().contains('application/json') || req.body.len == 0 {
		return
	}
	p.jobj = json.parse(req.body_text()) or { return error('invalid json: ${err}') }
}

fn (p &Params) first(key string) string {
	vals := p.all(key)
	if vals.len > 0 {
		return vals[0]
	}
	return ''
}

fn (p &Params) has(key string) bool {
	return p.all(key).len > 0
}

// ApiError is the JSON error object.
pub struct ApiError {
pub mut:
	code    string
	message string
}

pub struct ErrorEnvelope {
pub mut:
	ok    bool = false
	error ApiError
	rev   u64
}

pub struct TasksData {
pub mut:
	tasks   []TaskView
	total   int
	removed []string
}

pub struct TasksEnvelope {
pub mut:
	ok   bool = true
	data TasksData
	rev  u64
}

pub struct TaskEnvelope {
pub mut:
	ok   bool = true
	data TaskView
	rev  u64
}

pub struct BulkEnvelope {
pub mut:
	ok   bool = true
	data BulkResult
	rev  u64
}

pub struct ConfigEnvelope {
pub mut:
	ok   bool = true
	data EngineConfig
	rev  u64
}

pub struct ConfigPatchEnvelope {
pub mut:
	ok   bool = true
	data ConfigPatchResult
	rev  u64
}

pub struct BackendInfo {
pub mut:
	id            string
	available     bool
	rpc_connected bool
	version       string
	detail        string
}

pub struct BackendsEnvelope {
pub mut:
	ok   bool = true
	data []BackendInfo
	rev  u64
}

pub struct CountsData {
pub mut:
	waiting        int
	running        int
	paused         int
	complete       int
	error          int
	canceled       int
	total          int
	speed          i64
	backend        string
	max_concurrent int
}

pub struct CountsEnvelope {
pub mut:
	ok   bool = true
	data CountsData
	rev  u64
}

pub struct PingData {
pub mut:
	version string
	rev     u64
	auth    bool
}

pub struct PingEnvelope {
pub mut:
	ok   bool = true
	data PingData
}

pub struct SimpleEnvelope {
pub mut:
	ok   bool = true
	data string
	rev  u64
}

pub struct LogEnvelope {
pub mut:
	ok   bool = true
	data []string
	rev  u64
}

pub struct UiEnvelope {
pub mut:
	ok   bool = true
	data string
	rev  u64
}

pub struct SimpleIdsEnvelope {
pub mut:
	ok   bool = true
	data []string
	rev  u64
}

pub struct TaskFilesEnvelope {
pub mut:
	ok   bool = true
	data []TaskFile
	rev  u64
}

pub struct BackendCapability {
pub mut:
	id               string
	available        bool
	resume           bool
	pause            bool
	rate_limit       bool
	multi_connection bool
}

pub struct CapabilitiesData {
pub mut:
	api_version         string = 'v1'
	max_tasks           int
	max_urls            int
	block_private_hosts bool
	backends            []BackendCapability
}

pub struct CapabilitiesEnvelope {
pub mut:
	ok   bool = true
	data CapabilitiesData
	rev  u64
}

pub struct DirEntry {
pub mut:
	name string
	path string
}

pub struct DirsData {
pub mut:
	path   string
	parent string
	dirs   []DirEntry
}

pub struct DirsEnvelope {
pub mut:
	ok   bool = true
	data DirsData
	rev  u64
}

// AddTaskRequest is the JSON body accepted by POST /tasks.
pub struct AddTaskRequest {
pub mut:
	url       string
	urls      []string
	out       string
	dir       string
	backend   string
	header     string
	headers    []string
	cookie     string
	referer    string
	user_agent string
	proxy      string
	max_speed  string
	max_tries  int
	format     string
	pause      bool
	force      bool
}

fn api_error(mut res http.Response, status int, code string, msg string, rev u64) {
	res.set_status(status)
	res.json(ErrorEnvelope{
		error: ApiError{
			code:    code
			message: msg
		}
		rev:   rev
	})
}

fn (a &App) check_auth(req &http.Request, p &Params) bool {
	token := os.getenv('ANGET_TOKEN')
	if token == '' {
		return true
	}
	mut given := req.header('x-anget-token') or { '' }
	if given == '' {
		auth := req.header('authorization') or { '' }
		if auth.to_lower().starts_with('bearer ') {
			given = auth[7..].trim_space()
		}
	}
	if given == '' {
		given = p.first('token')
	}
	return constant_time_eq(given, token)
}

fn constant_time_eq(a string, b string) bool {
	if a.len != b.len {
		return false
	}
	mut diff := 0
	for i in 0 .. a.len {
		diff |= int(a[i]) ^ int(b[i])
	}
	return diff == 0
}

fn (a &App) handle_api(sub string, mut req http.Request, mut res http.Response) {
	method := req.method
	rev := a.manager.current_rev()
	if req.body.len > 1024 * 1024 {
		api_error(mut res, 413, 'payload_too_large', 'request body exceeds 1 MB', rev)
		return
	}
	params := parse_params(req) or {
		api_error(mut res, 400, 'bad_request', 'invalid form/query: ${err}', rev)
		return
	}
	if !a.check_auth(req, params) {
		api_error(mut res, 401, 'unauthorized', 'invalid or missing token', rev)
		return
	}
	if !same_origin(req) {
		api_error(mut res, 403, 'forbidden', 'cross-origin write rejected', rev)
		return
	}

	if method == 'GET' || method == 'HEAD' {
		match sub {
			'ping' {
				res.json(PingEnvelope{
					data: PingData{
						version: anget_version
						rev:     rev
						auth:    os.getenv('ANGET_TOKEN') != ''
					}
				})
				return
			}
			'stats' {
				counts := a.manager.counts()
				conf := a.config.get()
				res.json(CountsEnvelope{
					data: CountsData{
						waiting:        counts.waiting
						running:        counts.running
						paused:         counts.paused
						complete:       counts.complete
						error:          counts.error
						canceled:       counts.canceled
						total:          counts.total
						speed:          counts.speed
						backend:        conf.backend
						max_concurrent: conf.max_concurrent
					}
					rev:  rev
				})
				return
			}
			'backends' {
				mut list := []BackendInfo{}
				list << BackendInfo{
					id:        'libcurl'
					available: true
					version:   'vcp/curlv'
					detail:    'in-process, one Curl per task'
				}
				aria := os.find_abs_path_of_executable(a.aria2.path) or { '' }
				mut arinfo := BackendInfo{
					id:            'aria2'
					available:     aria != ''
					rpc_connected: a.aria2.started
					detail:        if aria != '' { aria } else { 'aria2c not in PATH' }
				}
				if a.aria2.started {
					arinfo.version = a.aria2.get_version() or { '' }
					if arinfo.version != '' {
						arinfo.detail = 'rpc 127.0.0.1:${a.aria2.port} (${arinfo.version})'
					}
				}
				list << arinfo
				conf := a.config.get()
				ytdlp := os.find_abs_path_of_executable(conf.ytdlp_path) or { '' }
				ffmpeg := os.find_abs_path_of_executable('ffmpeg') or { '' }
				ffmpeg_state := if ffmpeg != '' { 'yes' } else { 'no' }
				list << BackendInfo{
					id:        'ytdlp'
					available: ytdlp != ''
					detail:    if ytdlp != '' { '${ytdlp} · ffmpeg: ${ffmpeg_state}' } else { 'yt-dlp not in PATH' }
				}
				res.json(BackendsEnvelope{
					data: list
					rev:  rev
				})
				return
			}
			'capabilities' {
				conf := a.config.get()
				ytdlp_avail := (os.find_abs_path_of_executable(conf.ytdlp_path) or { '' }) != ''
				res.json(CapabilitiesEnvelope{
					data: CapabilitiesData{
						max_tasks:           conf.max_tasks
						max_urls:            conf.max_urls
						block_private_hosts: conf.block_private_hosts
						backends:            [
							BackendCapability{
								id:               'libcurl'
								available:        true
								resume:           true
								pause:            true
								rate_limit:       true
								multi_connection: false
							},
							BackendCapability{
								id:               'aria2'
								available:        a.aria2.started
								resume:           true
								pause:            true
								rate_limit:       true
								multi_connection: true
							},
							BackendCapability{
								id:               'ytdlp'
								available:        ytdlp_avail
								resume:           true
								pause:            true
								rate_limit:       true
								multi_connection: false
							},
						]
					}
					rev: rev
				})
				return
			}
			'dirs' {
				conf := a.config.get()
				target := resolve_download_dir(conf.download_dir, params.first('path')) or {
					api_error(mut res, 400, 'bad_request', err.msg(), rev)
					return
				}
				os.mkdir_all(target) or {}
				mut dirs := []DirEntry{}
				for name in os.ls(target) or { []string{} } {
					full := os.join_path(target, name)
					if os.is_dir(full) && !os.is_link(full) {
						dirs << DirEntry{
							name: name
							path: full
						}
					}
				}
				dirs.sort(a.name < b.name)
				base := normalize_path(expand_home(conf.download_dir))
				parent := if target != base { os.dir(target) } else { '' }
				res.json(DirsEnvelope{
					data: DirsData{
						path:   target
						parent: parent
						dirs:   dirs
					}
					rev:  rev
				})
				return
			}
			'tasks' {
				f := TaskFilter{
					status:          params.first('status')
					q:               params.first('q')
					backend:         params.first('backend')
					include_deleted: params.first('include_deleted') in ['1', 'true']
						|| params.first('deleted') == 'only'
					only_deleted:    params.first('deleted') == 'only'
					limit:           params.first('limit').int()
					offset:          params.first('offset').int()
					sort:            params.first('sort')
					order:           params.first('order')
					since:           params.first('since').u64()
				}
				list := a.manager.list(f)
				res.json(TasksEnvelope{
					data: TasksData{
						tasks:   list.tasks
						total:   list.total
						removed: list.removed
					}
					rev:  rev
				})
				return
			}
			'config' {
				res.json(ConfigEnvelope{
					data: a.config.get()
					rev:  rev
				})
				return
			}
			'log' {
				res.json(LogEnvelope{
					data: a.log_tail(params.first('tail').int())
					rev:  rev
				})
				return
			}
			'ui' {
				res.json(UiEnvelope{
					data: a.ui.get()
					rev:  rev
				})
				return
			}
			else {}
		}
	}

	if (method == 'POST' || method == 'PATCH') && (sub == 'config' || sub == 'config/update') {
		mut jp := params
		merge_json_params(mut jp, req) or {
			api_error(mut res, 400, 'bad_request', err.msg(), rev)
			return
		}
		patch := map[string][]string{}
		for key in ['backend', 'download_dir', 'max_concurrent', 'global_max_speed',
			'user_agent', 'proxy', 'connect_timeout', 'allow_cors', 'ui_poll_default',
			'aria2_path', 'split', 'max_connection_per_server', 'min_split_size',
			'block_private_hosts', 'max_tasks', 'max_urls', 'discard_partial',
			'auto_retry', 'retry_max', 'retry_wait',
			'ytdlp_path', 'ytdlp_format', 'ytdlp_extra_args', 'ytdlp_cookies',
			'ytdlp_playlist', 'ytdlp_external', 'ytdlp_external_args'] {
			vals := jp.all(key)
			if vals.len > 0 {
				patch[key] = vals
			}
		}
		result := a.config.update(patch)
		conf := result.config
		a.manager.set_max_tasks(conf.max_tasks)
		a.scheduler.set_max(conf.max_concurrent)
		a.limiter.set_limit(conf.global_max_speed)
		a.scheduler.set_options(DownloadOptions{
			backend:         conf.backend
			user_agent:      conf.user_agent
			proxy:           conf.proxy
			connect_timeout: conf.connect_timeout
			max_speed:       conf.global_max_speed
			limiter:         a.limiter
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
		})
		if conf.backend == 'aria2' {
			a.ensure_aria2()
			a.scheduler.kick()
		}
		if a.aria2.started {
			a.aria2.configure(conf.max_concurrent, conf.global_max_speed, conf.split,
				conf.max_connection_per_server, conf.min_split_size)
			a.aria2.change_global_option({
				'max-concurrent-downloads':   conf.max_concurrent.str()
				'max-overall-download-limit': conf.global_max_speed.str()
			}) or {}
		}
		res.json(ConfigPatchEnvelope{
			data: result
			rev:  a.manager.current_rev()
		})
		a.log('config updated: ${result.applied.join(',')}')
		return
	}

	if method == 'POST' && (sub == 'ui' || sub == 'ui/update') {
		mut jp := params
		merge_json_params(mut jp, req) or {
			api_error(mut res, 400, 'bad_request', err.msg(), rev)
			return
		}
		data := jp.first('data')
		if data == '' {
			api_error(mut res, 400, 'bad_request', 'missing data', rev)
			return
		}
		if data.len > 65536 {
			api_error(mut res, 413, 'payload_too_large', 'ui settings exceed 64 KB', rev)
			return
		}
		merged := a.ui.merge(data) or {
			api_error(mut res, 400, 'bad_request', err.msg(), rev)
			return
		}
		res.json(UiEnvelope{
			data: merged
			rev:  a.manager.current_rev()
		})
		return
	}

	if method == 'POST' && sub == 'tasks' {
		a.add_task(params, mut req, mut res) or {
			a.log('add task failed: ${err}')
			eprintln('anget: add task failed: ${err}')
			api_error(mut res, 500, 'internal', err.msg(), a.manager.current_rev())
		}
		return
	}

	if method == 'POST' && sub == 'tasks/bulk' {
		action := params.first('action')
		mut ids := params.first('ids').split(',').map(it.trim_space()).filter(it != '')
		if params.first('select_all') in ['1', 'true'] {
			ids = a.manager.ids_matching(TaskFilter{
				status:  params.first('status')
				q:       params.first('q')
				backend: params.first('backend')
			})
		}
		if params.first('dry_run') in ['1', 'true'] {
			res.json(SimpleIdsEnvelope{
				data: ids
				rev:  a.manager.current_rev()
			})
			return
		}
		result := a.bulk(action, ids)
		a.scheduler.kick()
		res.json(BulkEnvelope{
			data: result
			rev:  a.manager.current_rev()
		})
		return
	}

	if method == 'POST' && sub == 'tasks/clear' {
		removed := a.manager.purge_deleted()
		res.json(SimpleEnvelope{
			data: 'purged ${removed}'
			rev:  a.manager.current_rev()
		})
		return
	}

	parts := sub.split('/')
	if parts.len >= 2 && parts[0] == 'tasks' {
		id := parts[1]
		if parts.len == 2 {
			if method == 'GET' {
				t := a.manager.get(id) or {
					api_error(mut res, 404, 'not_found', 'task ${id} not found', rev)
					return
				}
				res.json(TaskEnvelope{
					data: t.view()
					rev:  rev
				})
				return
			}
			if method == 'PATCH' || method == 'POST' {
				mut jp := params
				merge_json_params(mut jp, req) or {
					api_error(mut res, 400, 'bad_request', err.msg(), rev)
					return
				}
				t := a.apply_task_update(id, jp) or {
					api_error(mut res, 404, 'not_found', err.msg(), rev)
					return
				}
				res.json(TaskEnvelope{
					data: t.view()
					rev:  a.manager.current_rev()
				})
				return
			}
			if method == 'DELETE' || (method == 'POST' && params.first('_method') == 'DELETE') {
				a.stop_task(id)
				a.manager.soft_delete(id, params.first('delete_data') == 'true') or {
					api_error(mut res, 404, 'not_found', err.msg(), rev)
					return
				}
				res.json(SimpleEnvelope{
					data: 'deleted'
					rev:  a.manager.current_rev()
				})
				return
			}
		}
		if parts.len >= 3 && method == 'GET' {
			match parts[2] {
				'log' {
					lines := a.manager.task_log(id, params.first('tail').int()) or {
						api_error(mut res, 404, 'not_found', 'task ${id} not found', rev)
						return
					}
					res.json(LogEnvelope{
						data: lines
						rev:  rev
					})
					return
				}
				'file' {
					a.send_task_file(id, mut req, mut res)
					return
				}
				'files' {
					t := a.manager.get(id) or {
						api_error(mut res, 404, 'not_found', 'task ${id} not found', rev)
						return
					}
					res.json(TaskFilesEnvelope{
						data: t.files
						rev:  rev
					})
					return
				}
				else {}
			}
		}
		if parts.len >= 3 && method == 'POST' {
			action := parts[2]
			match action {
				'pause' {
					t := a.manager.get(id) or {
						api_error(mut res, 404, 'not_found', 'task ${id} not found', rev)
						return
					}
					if t.backend == 'aria2' && t.gid != '' && a.aria2.started {
						a.aria2.pause(t.gid) or {
							api_error(mut res, 503, 'backend_unavailable', err.msg(), rev)
							return
						}
						a.manager.mark_paused(id)
					} else if t.status == status_running {
						a.manager.request_pause(id)
					} else if t.status == status_waiting {
						a.manager.mark_paused(id)
					} else {
						api_error(mut res, 409, 'conflict', 'cannot pause ${t.status}', rev)
						return
					}
					res.json(SimpleEnvelope{
						data: 'pause requested'
						rev:  a.manager.current_rev()
					})
					return
				}
				'resume' {
					t := a.manager.get(id) or {
						api_error(mut res, 404, 'not_found', 'task ${id} not found', rev)
						return
					}
					if t.backend == 'aria2' && t.gid != '' && a.aria2.started {
						a.aria2.unpause(t.gid) or {
							a.manager.reset_for_resubmit(id)
							a.scheduler.kick()
						}
						if cur := a.manager.get(id) {
							if cur.status != status_waiting {
								a.manager.mark_running(id)
							}
						}
					} else {
						a.manager.resume(id) or {
							api_error(mut res, 409, 'conflict', err.msg(), rev)
							return
						}
						a.scheduler.kick()
					}
					res.json(SimpleEnvelope{
						data: 'resumed'
						rev:  a.manager.current_rev()
					})
					return
				}
				'retry' {
					if t := a.manager.get(id) {
						if t.backend == 'aria2' {
							a.manager.set_gid(id, '')
						}
					}
					a.manager.resume(id) or {
						api_error(mut res, 409, 'conflict', err.msg(), rev)
						return
					}
					a.scheduler.kick()
					res.json(SimpleEnvelope{
						data: 'retry queued'
						rev:  a.manager.current_rev()
					})
					return
				}
				'cancel' {
					t := a.manager.get(id) or {
						api_error(mut res, 404, 'not_found', 'task ${id} not found', rev)
						return
					}
					if t.backend == 'aria2' && t.gid != '' && a.aria2.started {
						a.aria2.remove(t.gid) or {}
						a.manager.mark_canceled(id)
					} else {
						a.manager.request_cancel(id)
						if t.status != status_running {
							a.manager.mark_canceled(id)
						}
					}
					res.json(SimpleEnvelope{
						data: 'cancel requested'
						rev:  a.manager.current_rev()
					})
					return
				}
				'delete' {
					a.stop_task(id)
					a.manager.soft_delete(id, params.first('delete_data') == 'true') or {
						api_error(mut res, 404, 'not_found', err.msg(), rev)
						return
					}
					res.json(SimpleEnvelope{
						data: 'deleted'
						rev:  a.manager.current_rev()
					})
					return
				}
				'update' {
					mut jp := params
					merge_json_params(mut jp, req) or {
						api_error(mut res, 400, 'bad_request', err.msg(), rev)
						return
					}
					t := a.apply_task_update(id, jp) or {
						api_error(mut res, 404, 'not_found', err.msg(), rev)
						return
					}
					res.json(TaskEnvelope{
						data: t.view()
						rev:  a.manager.current_rev()
					})
					return
				}
				else {}
			}
		}
	}

	api_error(mut res, 404, 'not_found', 'unknown endpoint: ${sub}', rev)
}

fn has_header(headers []string, name string) bool {
	prefix := '${name.to_lower()}:'
	for h in headers {
		if h.trim_space().to_lower().starts_with(prefix) {
			return true
		}
	}
	return false
}

fn (a &App) add_task(p Params, mut req http.Request, mut res http.Response) ! {
	mut urls := p.all('url')
	mut out := p.first('out')
	mut backend := p.first('backend')
	mut headers := p.all('header')
	mut cookie := p.first('cookie')
	mut referer := p.first('referer')
	mut user_agent := p.first('user_agent')
	mut proxy := p.first('proxy')
	mut max_speed := p.first('max_speed')
	mut max_tries := p.first('max_tries').int()
	mut format := p.first('format')
	mut pause := p.first('pause') in ['1', 'true']
	mut force := p.first('force') in ['1', 'true']
	ct := req.header('content-type') or { '' }
	if ct.to_lower().contains('application/json') && req.body.len > 0 {
		jr := json.decode[AddTaskRequest](req.body_text()) or {
			api_error(mut res, 400, 'bad_request', 'invalid json: ${err}', a.manager.current_rev())
			return
		}
		if jr.url != '' {
			urls << jr.url
		}
		urls << jr.urls
		if jr.out != '' {
			out = jr.out
		}
		if jr.dir != '' {
			api_error(mut res, 400, 'bad_request', 'per-task dir is not supported; set download_dir in /config', a.manager.current_rev())
			return
		}
		if jr.backend != '' {
			backend = jr.backend
		}
		if jr.header != '' {
			headers << jr.header
		}
		headers << jr.headers
		if jr.cookie != '' {
			cookie = jr.cookie
		}
		if jr.referer != '' {
			referer = jr.referer
		}
		if jr.user_agent != '' {
			user_agent = jr.user_agent
		}
		if jr.proxy != '' {
			proxy = jr.proxy
		}
		if jr.max_speed != '' {
			max_speed = jr.max_speed
		}
		if jr.max_tries > 0 {
			max_tries = jr.max_tries
		}
		if jr.format != '' {
			format = jr.format
		}
		pause = pause || jr.pause
		force = force || jr.force
	}
	valid := validate_urls(urls) or {
		api_error(mut res, 400, 'bad_request', err.msg(), a.manager.current_rev())
		return
	}
	conf := a.config.get()
	if valid.len > conf.max_urls {
		api_error(mut res, 400, 'bad_request', 'too many urls (max ${conf.max_urls})', a.manager.current_rev())
		return
	}
	for u in valid {
		if u.len > 8192 {
			api_error(mut res, 400, 'bad_request', 'url too long (max 8192)', a.manager.current_rev())
			return
		}
	}
	if a.manager.active_count() >= conf.max_tasks {
		api_error(mut res, 429, 'too_many_tasks', 'task limit reached (${conf.max_tasks})', a.manager.current_rev())
		return
	}
	if conf.block_private_hosts {
		for u in valid {
			check_public_url(u) or {
				api_error(mut res, 400, 'bad_request', err.msg(), a.manager.current_rev())
				return
			}
		}
	}
	if !force {
		for u in valid {
			if dup := a.manager.find_by_url(u) {
				api_error(mut res, 409, 'conflict', 'duplicate url: ${dup.id} (${dup.out})', a.manager.current_rev())
				return
			}
		}
	}
	if p.first('dir') != '' {
		api_error(mut res, 400, 'bad_request', 'per-task dir is not supported; set download_dir in /config', a.manager.current_rev())
		return
	}
	dir := resolve_download_dir(conf.download_dir, '') or {
		api_error(mut res, 400, 'bad_request', err.msg(), a.manager.current_rev())
		return
	}
	os.mkdir_all(dir) or {
		api_error(mut res, 500, 'io_error', err.msg(), a.manager.current_rev())
		return
	}
	name := if out != '' { safe_filename(out) } else { filename_from_url(valid[0]) }
	task_backend := if backend != '' { backend } else { conf.backend }
	if task_backend == 'aria2' {
		a.ensure_aria2()
	}
	if cookie != '' && !has_header(headers, 'cookie') {
		headers << 'Cookie: ${cookie}'
	}
	if referer != '' && !has_header(headers, 'referer') {
		headers << 'Referer: ${referer}'
	}
	if user_agent != '' && !has_header(headers, 'user-agent') {
		headers << 'User-Agent: ${user_agent}'
	}
	task := a.manager.add(AddTaskOptions{
		urls:      valid
		out:       name
		dir:       dir
		backend:   task_backend
		headers:   headers
		proxy:     proxy
		max_speed: parse_size(max_speed)
		max_tries: max_tries
		format:    format
		pause:     pause
	}) or {
		if err.msg().contains('task limit') {
			api_error(mut res, 429, 'too_many_tasks', err.msg(), a.manager.current_rev())
		} else {
			api_error(mut res, 500, 'internal', err.msg(), a.manager.current_rev())
		}
		return
	}
	a.scheduler.kick()
	res.set_status(201)
	res.json(TaskEnvelope{
		data: task.view()
		rev:  a.manager.current_rev()
	})
	a.log('task ${task.id} added ${valid[0]}')
}

// stop_task stops a running/waiting task on its backend before deletion.
fn (a &App) stop_task(id string) {
	t := a.manager.get(id) or { return }
	if t.status != status_running && t.status != status_waiting {
		return
	}
	if t.backend == 'aria2' && t.gid != '' && a.aria2.started {
		a.aria2.remove(t.gid) or {}
		return
	}
	a.manager.request_cancel(id)
}

// bulk forwards aria2 control calls, then applies the local state changes.
fn (a &App) bulk(action string, ids []string) BulkResult {
	if a.aria2.started {
		for id in ids {
			t := a.manager.get(id) or { continue }
			if t.backend != 'aria2' || t.gid == '' {
				continue
			}
			match action {
				'pause' { a.aria2.pause(t.gid) or {} }
				'resume' { a.aria2.unpause(t.gid) or {} }
				'cancel' { a.aria2.remove(t.gid) or {} }
				'delete' { a.aria2.remove(t.gid) or {} }
				'retry' { a.manager.set_gid(id, '') }
				else {}
			}
		}
	}
	return a.manager.bulk(action, ids)
}

// send_task_file streams a completed download, honoring a single Range.
fn (a &App) send_task_file(id string, mut req http.Request, mut res http.Response) {
	t := a.manager.get(id) or {
		res.set_status(404)
		res.text('task not found\n')
		return
	}
	if t.status != status_complete {
		res.set_status(404)
		res.text('task is not complete\n')
		return
	}
	path := os.join_path(t.dir, t.out)
	if !os.exists(path) {
		res.set_status(404)
		res.text('file not found\n')
		return
	}
	size := i64(os.file_size(path))
	mut start := i64(0)
	mut end := size - 1
	mut partial := false
	range_header := req.header('range') or { '' }
	if range_header.starts_with('bytes=') {
		segs := range_header[6..].split('-')
		if segs.len == 2 {
			if segs[0] == '' && segs[1] != '' {
				n := segs[1].i64()
				start = if n < size { size - n } else { 0 }
				end = size - 1
			} else if segs[0] != '' {
				start = segs[0].i64()
				if segs[1] != '' {
					end = segs[1].i64()
				}
			}
			partial = true
		}
	}
	if start < 0 {
		start = 0
	}
	if end >= size {
		end = size - 1
	}
	if partial && (start > end || start >= size) {
		res.set_status(416)
		res.header('Content-Range', 'bytes */${size}')
		res.text('range not satisfiable\n')
		return
	}
	res.header('Accept-Ranges', 'bytes')
	res.header('Content-Disposition', content_disposition(t.out))
	res.header('Content-Type', 'application/octet-stream')
	res.file_path = path
	res.file_size = size
	res.file_offset = start
	res.file_length = end - start + 1
	if partial {
		res.set_status(206)
		res.header('Content-Range', 'bytes ${start}-${end}/${size}')
	}
}

// content_disposition builds a safe header with an ASCII fallback and an
// RFC 5987 UTF-8 name.
fn content_disposition(name string) string {
	mut clean := name.replace('\r', '').replace('\n', '').replace('"', '\'').replace('\\', '_')
	if clean == '' {
		clean = 'download'
	}
	mut ascii := ''
	for i in 0 .. clean.len {
		ch := clean[i]
		if ch >= 32 && ch < 128 {
			ascii += clean[i..i + 1]
		} else {
			ascii += '_'
		}
	}
	if ascii == '' {
		ascii = 'download'
	}
	return 'attachment; filename="${ascii}"; filename*=UTF-8\'\'${rfc5987_encode(clean)}'
}

// rfc5987_encode percent-encodes everything outside attr-char (RFC 5987).
fn rfc5987_encode(s string) string {
	hex := '0123456789ABCDEF'
	mut out := ''
	for i in 0 .. s.len {
		ch := s[i]
		if is_attr_char(ch) {
			out += s[i..i + 1]
		} else {
			hi := int(ch >> 4) & 0xf
			lo := int(ch) & 0xf
			out += '%' + hex[hi..hi + 1] + hex[lo..lo + 1]
		}
	}
	return out
}

fn is_attr_char(ch u8) bool {
	if (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || (ch >= 48 && ch <= 57) {
		return true
	}
	match ch {
		33, 35, 36, 38, 43, 45, 46, 94, 95, 96, 124, 126 { return true }
		else { return false }
	}
}

// check_public_url rejects loopback/private hosts when configured.
fn check_public_url(u string) ! {
	parsed := urllib.parse(u) or { return error('invalid url: ${u}') }
	mut host := parsed.host.to_lower()
	if host.starts_with('[') {
		host = host.all_before(']').trim_left('[')
	} else {
		host = host.all_before(':')
	}
	if host == '' {
		return error('invalid url host: ${u}')
	}
	if is_private_ip(host) {
		return error('private host is not allowed: ${host}')
	}
	for family in [net.AddrFamily.ip, net.AddrFamily.ip6] {
		addrs := net.resolve_addrs(host, family, .tcp) or { []net.Addr{} }
		for ad in addrs {
			if is_private_ip(ad.str()) {
				return error('private host is not allowed: ${host}')
			}
		}
	}
}

fn is_private_ip(ip string) bool {
	h := ip.trim('[]').to_lower()
	if h.contains(':') {
		if h == '::1' || h == '::' || h.starts_with('fe80:') || h.starts_with('fc') || h.starts_with('fd') {
			return true
		}
		if h.starts_with('::ffff:') {
			return is_private_ip(h.all_after('::ffff:'))
		}
		return false
	}
	parts := h.split('.')
	if parts.len == 4 {
		if !parts.all(is_digits(it)) {
			return false
		}
		a := parts[0].int()
		b := parts[1].int()
		if a == 127 || a == 10 || a == 0 || (a == 169 && b == 254) || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) {
			return true
		}
	}
	return false
}

fn is_digits(s string) bool {
	if s == '' {
		return false
	}
	for ch in s {
		if ch < 48 || ch > 57 {
			return false
		}
	}
	return true
}

// same_origin rejects browser cross-site writes. Non-browser clients
// (curl, aria2) send neither Origin nor Referer and are allowed.
fn same_origin(req &http.Request) bool {
	if req.method !in ['POST', 'PATCH', 'PUT', 'DELETE'] {
		return true
	}
	host := req.header('host') or { '' }
	if origin := req.header('origin') {
		if origin == '' || origin == 'null' {
			return false
		}
		if origin.starts_with('moz-extension://') || origin.starts_with('chrome-extension://') {
			return true
		}
		u := urllib.parse(origin) or { return false }
		return u.host == host
	}
	if referer := req.header('referer') {
		u := urllib.parse(referer) or { return false }
		return u.host == host
	}
	return true
}

// apply_task_update edits a task and forwards the speed limit to aria2.
fn (a &App) apply_task_update(id string, p Params) !Task {
	max_speed := p.first('max_speed')
	priority := p.first('priority')
	if max_speed != '' {
		if t := a.manager.get(id) {
			if t.backend == 'aria2' && t.gid != '' && a.aria2.started {
				a.aria2.change_option(t.gid, {
					'max-download-limit': parse_size(max_speed).str()
				}) or {}
			}
		}
	}
	return a.manager.update(id, UpdateTaskOptions{
		max_speed: if max_speed != '' { parse_size(max_speed) } else { -1 }
		priority:  if priority != '' { priority.int() } else { -999999 }
		out:       p.first('out')
	})
}
