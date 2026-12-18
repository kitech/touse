module anget

import os
import sync
import time
import vcp.json

pub const status_waiting = 'waiting'
pub const status_running = 'running'
pub const status_paused = 'paused'
pub const status_complete = 'complete'
pub const status_error = 'error'
pub const status_canceled = 'canceled'

pub const persist_version = 1
pub const save_interval_ms = 1000

// TaskError is the JSON error object of a task.
pub struct TaskError {
pub mut:
	code        string
	message     string
	backend     string
	url         string
	http_status int
	at          i64
	retryable   bool = true
}

// TaskFile is one file of a multi-file download.
pub struct TaskFile {
pub mut:
	index    int
	path     string
	total    i64
	done     i64
	selected bool = true
	complete bool
}

// Task is one download. All timestamps are unix seconds.
pub struct Task {
pub mut:
	id             string
	gid            string
	backend        string
	status         string
	phase          string
	urls           []string
	out            string
	dir            string
	headers        []string
	proxy          string
	total          i64
	done           i64
	speed          i64
	avg_speed      i64
	eta            i64
	connections    int
	resumable      bool
	priority       int
	max_speed      i64
	max_tries      int
	tries          int
	format         string
	title          string
	etag           string
	last_modified  string
	error          TaskError
	created        i64
	started        i64
	finished       i64
	updated_rev    u64
	deleted        bool
	deleted_at     i64
	pause_requested  bool
	cancel_requested bool
	files          []TaskFile
	speed_history  []i64
	logs           []string
mut:
	last_bytes i64
	last_time  i64
}

// TaskView is the API/JSON representation of a Task.
pub struct TaskView {
pub mut:
	id            string
	gid           string
	backend       string
	status        string
	phase         string
	urls          []string
	out           string
	dir           string
	headers       []string
	proxy         string
	total         i64
	done          i64
	speed         i64
	avg_speed     i64
	eta           i64
	connections   int
	resumable     bool
	priority      int
	max_speed     i64
	tries         int
	max_tries     int
	format        string
	title         string
	error         TaskError
	created       i64
	started       i64
	finished      i64
	updated_rev   u64
	deleted       bool
	files         []TaskFile
	speed_history []i64
}

fn (t &Task) view() TaskView {
	return TaskView{
		id:            t.id
		gid:           t.gid
		backend:       t.backend
		status:        t.status
		phase:         t.phase
		urls:          t.urls.clone()
		out:           t.out
		dir:           t.dir
		headers:       t.headers.clone()
		proxy:         t.proxy
		total:         t.total
		done:          t.done
		speed:         t.speed
		avg_speed:     t.avg_speed
		eta:           t.eta
		connections:   t.connections
		resumable:     t.resumable
		priority:      t.priority
		max_speed:     t.max_speed
		tries:         t.tries
		max_tries:     t.max_tries
		format:        t.format
		title:         t.title
		error:         t.error
		created:       t.created
		started:       t.started
		finished:      t.finished
		updated_rev:   t.updated_rev
		deleted:       t.deleted
		files:         t.files.clone()
		speed_history: t.speed_history.clone()
	}
}

// TaskFilter selects and shapes a task listing.
pub struct TaskFilter {
pub mut:
	status         string
	q              string
	backend        string
	include_deleted bool
	only_deleted   bool
	limit          int = 50
	offset         int
	sort           string = 'created'
	order          string = 'desc'
	since          u64
}

// TaskList is the data of GET /tasks.
pub struct TaskList {
pub mut:
	tasks   []TaskView
	total   int
	removed []string
}

// AddTaskOptions holds the validated parameters for a new task.
pub struct AddTaskOptions {
pub mut:
	urls      []string
	out       string
	dir       string
	backend   string
	headers   []string
	proxy     string
	max_speed i64
	max_tries int
	format    string
	pause     bool
}

// UpdateTaskOptions holds the editable parameters of an existing task.
pub struct UpdateTaskOptions {
pub mut:
	max_speed i64 = -1
	priority  int = -999999
	out       string
}

// BulkResult reports per-id results of a bulk action.
pub struct BulkResult {
pub mut:
	ok     []string
	failed []BulkFailure
}

pub struct BulkFailure {
pub:
	id    string
	error string
}

// PersistFile is the on-disk tasks.json.
pub struct PersistFile {
pub mut:
	version int = persist_version
	rev     u64
	seq     int
	tasks   []Task
}

// TaskManager owns all tasks behind one mutex.
pub struct TaskManager {
pub mut:
	dir string
mut:
	mu         &sync.Mutex = unsafe { nil }
	save_mu    &sync.Mutex = unsafe { nil }
	tasks      map[string]Task
	order      []string
	rev        u64 = 1
	seq        int
	dirty      bool
	saved_rev  u64 = 1
	last_save  i64
	last_backup i64
	save_count u64
	max_tasks  int
}

pub fn new_task_manager(dir string) &TaskManager {
	return &TaskManager{
		dir:     dir
		mu:      sync.new_mutex()
		save_mu: sync.new_mutex()
		tasks:   map[string]Task{}
		rev:     1
	}
}

fn (m &TaskManager) path() string {
	return os.join_path(m.dir, 'tasks.json')
}

pub fn (m &TaskManager) current_rev() u64 {
	return m.rev
}

pub fn (m &TaskManager) next_id() string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.seq++
	return 't${m.seq}'
}

pub fn (m &TaskManager) add(opts AddTaskOptions) !Task {
	m.mu.lock()
	if m.max_tasks > 0 && m.active_count_locked() >= m.max_tasks {
		m.mu.unlock()
		return error('task limit reached (${m.max_tasks})')
	}
	m.seq++
	id := 't${m.seq}'
	out := m.unique_out_locked(opts.dir, opts.out)
	now := time.now().unix()
	m.rev++
	task := Task{
		id:          id
		backend:     opts.backend
		status:      if opts.pause { status_paused } else { status_waiting }
		phase:       'queued'
		urls:        opts.urls
		out:         out
		dir:         opts.dir
		headers:     opts.headers
		proxy:       opts.proxy
		max_speed:   opts.max_speed
		max_tries:   opts.max_tries
		format:      opts.format
		created:     now
		updated_rev: m.rev
	}
	m.tasks[id] = task
	m.order << id
	m.mu.unlock()
	m.save() or {}
	return task
}

// unique_out_locked picks a free file name; the caller must hold m.mu.
fn (m &TaskManager) unique_out_locked(dir string, name string) string {
	mut out := if name == '' { 'download' } else { name }
	base, ext := split_name_ext(out)
	mut i := 1
	for {
		full := os.join_path(dir, out)
		mut used := os.exists(full) || os.is_link(full) || os.is_link(full + '.part')
		if !used {
			for id in m.order {
				t := m.tasks[id] or { continue }
				if !t.deleted && t.dir == dir && t.out == out {
					used = true
					break
				}
			}
		}
		if !used {
			return out
		}
		out = '${base} (${i})${ext}'
		i++
	}
	return out
}

pub fn (m &TaskManager) get(id string) ?Task {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if t := m.tasks[id] {
		return t
	}
	return none
}

// find_by_url returns the first non-deleted task that already uses url.
pub fn (m &TaskManager) find_by_url(url string) ?Task {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	for id in m.order {
		t := m.tasks[id] or { continue }
		if t.deleted {
			continue
		}
		if url in t.urls {
			return t
		}
	}
	return none
}

// find_by_gid maps an aria2 GID back to a task id.
pub fn (m &TaskManager) find_by_gid(gid string) ?string {
	if gid == '' {
		return none
	}
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	for id in m.order {
		t := m.tasks[id] or { continue }
		if t.gid == gid {
			return id
		}
	}
	return none
}

pub fn (m &TaskManager) set_gid(id string, gid string) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.gid = gid
		m.tasks[id] = t
	}
}

// append_log adds one line to a task's in-memory log ring (max 200).
pub fn (m &TaskManager) append_log(id string, line string) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.logs << line
		if t.logs.len > 200 {
			t.logs = t.logs[t.logs.len - 200..]
		}
		m.tasks[id] = t
	}
}

// task_log returns the last tail lines of a task log.
pub fn (m &TaskManager) task_log(id string, tail int) ?[]string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if t := m.tasks[id] {
		n := if tail <= 0 || tail > t.logs.len { t.logs.len } else { tail }
		return t.logs[t.logs.len - n..]
	}
	return none
}

// update_from_backend copies progress reported by aria2 without touching rev.
pub fn (m &TaskManager) update_from_backend(id string, done i64, total i64, speed i64) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.done = done
		if total > 0 {
			t.total = total
		}
		t.speed = speed
		if speed > 0 && t.total > done {
			t.eta = (t.total - done) / speed
		} else {
			t.eta = 0
		}
		m.tasks[id] = t
	}
}

// reset_for_resubmit drops a stale backend id and queues the task again.
pub fn (m &TaskManager) reset_for_resubmit(id string) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.gid = ''
		t.status = status_waiting
		t.phase = 'queued'
		t.pause_requested = false
		t.cancel_requested = false
		t.error = TaskError{}
		t.started = 0
		t.finished = 0
		t.speed = 0
		t.eta = 0
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
	}
}

pub fn (m &TaskManager) ids() []string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.order.clone()
}

// active_count counts non-deleted tasks.
pub fn (m &TaskManager) active_count() int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.active_count_locked()
}

fn (m &TaskManager) active_count_locked() int {
	mut n := 0
	for id in m.order {
		t := m.tasks[id] or { continue }
		if !t.deleted {
			n++
		}
	}
	return n
}

pub fn (m &TaskManager) set_max_tasks(n int) {
	m.mu.lock()
	m.max_tasks = n
	m.mu.unlock()
}

// ids_matching returns the ids of non-deleted tasks matching a filter.
pub fn (m &TaskManager) ids_matching(f TaskFilter) []string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	statuses := f.status.split(',').map(it.trim_space()).filter(it != '' && it != 'all')
	mut out := []string{}
	for id in m.order {
		t := m.tasks[id] or { continue }
		if t.deleted {
			continue
		}
		if statuses.len > 0 && t.status !in statuses {
			continue
		}
		if f.backend != '' && t.backend != f.backend {
			continue
		}
		if f.q != '' && !(t.out.to_lower() + ' ' + t.urls.join(' ').to_lower()).contains(f.q.to_lower()) {
			continue
		}
		out << t.id
	}
	return out
}

pub fn (m &TaskManager) set_files(id string, files []TaskFile) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.files = files
		m.tasks[id] = t
	}
}

pub fn (m &TaskManager) set_resumable(id string, ok bool) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.resumable = ok
		m.tasks[id] = t
	}
}

pub fn (m &TaskManager) set_connections(id string, n int) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.connections = n
		m.tasks[id] = t
	}
}

pub fn (m &TaskManager) set_meta(id string, title string, filepath string) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		if title != '' {
			t.title = title
		}
		if filepath != '' {
			t.out = os.base(filepath)
		}
		m.tasks[id] = t
	}
}

pub fn (m &TaskManager) set_phase(id string, phase string) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.phase = phase
		m.tasks[id] = t
	}
}

// set_resume_info remembers ETag/Last-Modified for If-Range resume checks.
pub fn (m &TaskManager) set_resume_info(id string, etag string, last_modified string) {
	if etag == '' && last_modified == '' {
		return
	}
	m.mu.lock()
	if mut t := m.tasks[id] {
		if etag != '' {
			t.etag = etag
		}
		if last_modified != '' {
			t.last_modified = last_modified
		}
		m.tasks[id] = t
	}
	m.mu.unlock()
}

pub fn (m &TaskManager) mark_running(id string) {
	m.mu.lock()
	if mut t := m.tasks[id] {
		t.tries++
		t.status = status_running
		t.phase = 'downloading'
		t.started = time.now().unix()
		t.error = TaskError{}
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
	}
	m.mu.unlock()
	m.save() or {}
}

pub fn (m &TaskManager) mark_complete(id string) {
	m.mu.lock()
	if mut t := m.tasks[id] {
		t.status = status_complete
		t.phase = 'complete'
		t.finished = time.now().unix()
		t.speed = 0
		t.eta = 0
		if t.total > 0 {
			t.done = t.total
		}
		// 传输已完成：丢弃仍在途的暂停请求。
		t.pause_requested = false
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
	}
	m.mu.unlock()
	m.save() or {}
}

pub fn (m &TaskManager) mark_error(id string, msg string) {
	m.mark_error_ex(id, TaskError{
		code:    'download_failed'
		message: msg
	})
}

// mark_error_ex stores full backend error details.
pub fn (m &TaskManager) mark_error_ex(id string, e TaskError) {
	m.mu.lock()
	if mut t := m.tasks[id] {
		t.status = status_error
		t.phase = 'error'
		t.finished = time.now().unix()
		t.speed = 0
		mut ne := e
		if ne.at == 0 {
			ne.at = t.finished
		}
		t.error = ne
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
	}
	m.mu.unlock()
	m.save() or {}
}

pub fn (m &TaskManager) mark_waiting(id string) {
	m.mu.lock()
	if mut t := m.tasks[id] {
		t.status = status_waiting
		t.phase = 'queued'
		t.speed = 0
		t.eta = 0
		t.finished = 0
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
	}
	m.mu.unlock()
}

pub fn (m &TaskManager) mark_paused(id string) {	m.mu.lock()
	if mut t := m.tasks[id] {
		t.status = status_paused
		t.phase = 'paused'
		t.speed = 0
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
	}
	m.mu.unlock()
	m.save() or {}
}

pub fn (m &TaskManager) mark_canceled(id string) {
	m.mu.lock()
	if mut t := m.tasks[id] {
		t.status = status_canceled
		t.phase = 'canceled'
		t.speed = 0
		t.finished = time.now().unix()
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
	}
	m.mu.unlock()
	m.save() or {}
}

pub fn (m &TaskManager) progress(id string, done i64, total i64) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		now := time.now().unix_milli()
		t.done = done
		if total > 0 {
			t.total = total
		}
		if t.files.len > 0 {
			mut fi := t.files[0]
			fi.done = done
			if total > 0 {
				fi.total = total
			}
			t.files[0] = fi
		}
		if t.last_time > 0 && now > t.last_time {
			elapsed := now - t.last_time
			if elapsed >= 500 {
				delta := done - t.last_bytes
				t.speed = if delta > 0 { delta * 1000 / elapsed } else { 0 }
				t.speed_history << t.speed
				if t.speed_history.len > 60 {
					t.speed_history = t.speed_history[t.speed_history.len - 60..]
				}
				t.last_bytes = done
				t.last_time = now
				elapsed_s := now / 1000 - t.started
				if elapsed_s > 0 {
					t.avg_speed = done / elapsed_s
				}
				if t.speed > 0 && t.total > done {
					t.eta = (t.total - done) / t.speed
				} else {
					t.eta = 0
				}
			}
		} else {
			t.last_bytes = done
			t.last_time = now
		}
		m.tasks[id] = t
	}
}

pub fn (m &TaskManager) request_pause(id string) bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		if t.status != status_running {
			return false
		}
		t.pause_requested = true
		m.tasks[id] = t
		return true
	}
	return false
}

pub fn (m &TaskManager) request_cancel(id string) bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		t.cancel_requested = true
		m.tasks[id] = t
		return true
	}
	return false
}

pub fn (m &TaskManager) resume(id string) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		if t.status !in [status_paused, status_error, status_canceled] {
			return error('task ${id} is ${t.status}, cannot resume')
		}
		t.status = status_waiting
		t.phase = 'queued'
		t.pause_requested = false
		t.cancel_requested = false
		t.error = TaskError{}
		t.finished = 0
		t.speed = 0
		t.eta = 0
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
		return
	}
	return error('task ${id} not found')
}

pub fn (m &TaskManager) update(id string, opts UpdateTaskOptions) !Task {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if mut t := m.tasks[id] {
		if opts.max_speed >= 0 {
			t.max_speed = opts.max_speed
		}
		if opts.priority != -999999 {
			t.priority = opts.priority
		}
		if opts.out != '' && t.status == status_waiting {
			t.out = safe_filename(opts.out)
		}
		m.rev++
		t.updated_rev = m.rev
		m.tasks[id] = t
		return t
	}
	return error('task ${id} not found')
}

pub fn (m &TaskManager) soft_delete(id string, delete_data bool) ! {
	m.mu.lock()
	t := m.tasks[id] or {
		m.mu.unlock()
		return error('task ${id} not found')
	}
	mut tt := t
	tt.deleted = true
	tt.deleted_at = time.now().unix()
	m.rev++
	tt.updated_rev = m.rev
	m.tasks[id] = tt
	m.mu.unlock()
	if delete_data {
		full := os.join_path(tt.dir, tt.out)
		if os.exists(full) {
			os.rm(full) or {}
		}
		part := full + '.part'
		if os.exists(part) {
			os.rm(part) or {}
		}
	}
	m.save() or {}
}

pub fn (m &TaskManager) purge_deleted() int {
	m.mu.lock()
	mut removed := 0
	mut keep := []string{}
	for id in m.order {
		if t := m.tasks[id] {
			if t.deleted {
				m.tasks.delete(id)
				removed++
				continue
			}
		}
		keep << id
	}
	m.order = keep
	if removed > 0 {
		m.rev++
	}
	m.mu.unlock()
	m.save() or {}
	return removed
}

pub fn (m &TaskManager) bulk(action string, ids []string) BulkResult {
	mut result := BulkResult{}
	for id in ids {
		t := m.get(id) or {
			result.failed << BulkFailure{
				id:    id
				error: 'not found'
			}
			continue
		}
		match action {
			'pause' {
				if t.status == status_running {
					m.request_pause(id)
					result.ok << id
				} else if t.status == status_waiting {
					m.mark_paused(id)
					result.ok << id
				} else {
					result.failed << BulkFailure{
						id:    id
						error: 'cannot pause ${t.status}'
					}
				}
			}
			'resume' {
				m.resume(id) or {
					result.failed << BulkFailure{
						id:    id
						error: err.msg()
					}
					continue
				}
				result.ok << id
			}
			'retry' {
				if t.status == status_error {
					m.resume(id) or {
						result.failed << BulkFailure{
							id:    id
							error: err.msg()
						}
						continue
					}
					result.ok << id
				} else {
					result.failed << BulkFailure{
						id:    id
						error: 'cannot retry ${t.status}'
					}
				}
			}
			'cancel' {
				m.request_cancel(id)
				if t.status != status_running {
					m.mark_canceled(id)
				}
				result.ok << id
			}
			'delete' {
				m.soft_delete(id, false) or {
					result.failed << BulkFailure{
						id:    id
						error: err.msg()
					}
					continue
				}
				result.ok << id
			}
			else {
				result.failed << BulkFailure{
					id:    id
					error: 'unknown action ${action}'
				}
			}
		}
	}
	return result
}

// TaskCounts aggregates the task states for /stats.
pub struct TaskCounts {
pub mut:
	waiting  int
	running  int
	paused   int
	complete int
	error    int
	canceled int
	total    int
	speed    i64
}

pub fn (m &TaskManager) counts() TaskCounts {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut c := TaskCounts{}
	for id in m.order {
		t := m.tasks[id] or { continue }
		if t.deleted {
			continue
		}
		c.total++
		c.speed += t.speed
		match t.status {
			status_waiting { c.waiting++ }
			status_running { c.running++ }
			status_paused { c.paused++ }
			status_complete { c.complete++ }
			status_error { c.error++ }
			status_canceled { c.canceled++ }
			else {}
		}
	}
	return c
}

pub fn (m &TaskManager) list(f TaskFilter) TaskList {
	m.mu.lock()
	mut removed := []string{}
	mut matched := []TaskView{}
	statuses := f.status.split(',').map(it.trim_space()).filter(it != '' && it != 'all')
	for id in m.order {
		t := m.tasks[id] or { continue }
		if t.deleted {
			if f.since > 0 && t.updated_rev > f.since {
				removed << t.id
			}
			if !f.include_deleted && !f.only_deleted {
				continue
			}
		} else if f.only_deleted {
			continue
		}
		if statuses.len > 0 && t.status !in statuses {
			continue
		}
		if f.backend != '' && t.backend != f.backend {
			continue
		}
		if f.q != '' {
			hay := t.out.to_lower() + ' ' + t.urls.join(' ').to_lower()
			if !hay.contains(f.q.to_lower()) {
				continue
			}
		}
		matched << t.view()
	}
	total := matched.len
	mut sort_key := f.sort
	if sort_key == '' {
		sort_key = 'created'
	}
	sort_views(mut matched, sort_key, f.order == 'desc')
	limit := f.limit
	if limit <= 0 {
		limit = 50
	}
	if limit > 200 {
		limit = 200
	}
	start := f.offset
	if start < 0 {
		start = 0
	}
	if start > matched.len {
		start = matched.len
	}
	end := start + limit
	if end > matched.len {
		end = matched.len
	}
	mut tasks := matched[start..end]
	if f.since > 0 {
		// 增量：在当前页范围内只返回有变化的任务，运行中/等待中的任务
		// 始终返回（进度更新不 bump rev）。
		mut changed := []TaskView{}
		for v in tasks {
			if v.updated_rev > f.since || v.status in [status_running, status_waiting] {
				changed << v
			}
		}
		tasks = changed.clone()
	}
	m.mu.unlock()
	return TaskList{
		tasks:   tasks
		total:   total
		removed: removed
	}
}

fn cmp_str(x string, y string) int {
	if x < y {
		return -1
	}
	if x > y {
		return 1
	}
	return 0
}

fn cmp_i64(x i64, y i64) int {
	if x < y {
		return -1
	}
	if x > y {
		return 1
	}
	return 0
}

fn view_cmp(a TaskView, b TaskView, key string) int {
	return match key {
		'name' { cmp_str(a.out, b.out) }
		'size' { cmp_i64(a.total, b.total) }
		'progress' { cmp_i64(a.done, b.done) }
		'speed' { cmp_i64(a.speed, b.speed) }
		'eta' { cmp_i64(a.eta, b.eta) }
		'status' { cmp_str(a.status, b.status) }
		'priority' { cmp_i64(i64(a.priority), i64(b.priority)) }
		else { cmp_i64(a.created, b.created) }
	}
}

fn sort_views(mut views []TaskView, key string, desc bool) {
	mut i := 1
	for i < views.len {
		mut j := i
		for j > 0 {
			c := view_cmp(views[j], views[j - 1], key)
			less := if desc { c > 0 } else { c < 0 }
			if !less {
				break
			}
			tmp := views[j]
			views[j] = views[j - 1]
			views[j - 1] = tmp
			j--
		}
		i++
	}
}

pub fn (m &TaskManager) save() ! {
	m.mu.lock()
	if !m.dirty && m.saved_rev == m.rev {
		m.mu.unlock()
		return
	}
	now := time.now().unix_milli()
	if now - m.last_save < save_interval_ms {
		// 时间窗内只标记脏，由 autosave 或下一次 save 合并写盘。
		m.dirty = true
		m.mu.unlock()
		return
	}
	m.dirty = true
	m.mu.unlock()
	m.flush()!
}

// flush writes the current snapshot if it changed since the last save.
fn (m &TaskManager) flush() ! {
	m.save_mu.lock()
	defer {
		m.save_mu.unlock()
	}
	m.mu.lock()
	if !m.dirty && m.saved_rev == m.rev {
		m.mu.unlock()
		return
	}
	pf := PersistFile{
		rev:   m.rev
		seq:   m.seq
		tasks: m.snapshot_tasks()
	}
	rev := m.rev
	m.dirty = false
	m.last_save = time.now().unix_milli()
	m.mu.unlock()
	now := time.now().unix_milli()
	rotate := now - m.last_backup > 60000 || !os.exists(m.path() + '.bak')
	if rotate {
		m.last_backup = now
	}
	write_atomic(m.path(), json.encode(pf), rotate) or {
		m.mu.lock()
		m.dirty = true
		m.mu.unlock()
		return err
	}
	m.mu.lock()
	m.saved_rev = rev
	m.save_count++
	m.mu.unlock()
}

// start_autosave flushes dirty state in the background.
pub fn (m &TaskManager) start_autosave() {
	spawn fn [m] () {
		for {
			time.sleep(250 * time.millisecond)
			m.flush() or { eprintln('anget: save tasks: ${err}') }
		}
	}()
}

fn C.fsync(fd int) int

fn write_atomic(path string, text string, rotate bool) ! {
	tmp := path + '.tmp'
	mut f := os.create(tmp)!
	f.write_string(text)!
	f.flush()
	C.fsync(f.fd)
	f.close()
	if rotate && os.exists(path) {
		os.cp(path, path + '.bak', os.CopyParams{}) or {}
	}
	os.mv(tmp, path)!
}

fn (m &TaskManager) snapshot_tasks() []Task {
	mut out := []Task{}
	for id in m.order {
		if t := m.tasks[id] {
			mut tt := t
			// 日志只在内存保留，不写入 tasks.json
			tt.logs = []
			// 切片是引用类型：锁外编码前必须深拷贝，避免工作线程同时修改。
			tt.speed_history = t.speed_history.clone()
			tt.files = t.files.clone()
			out << tt
		}
	}
	return out
}

pub fn (m &TaskManager) load() ! {
	mut last_err := ''
	primary := m.path()
	for p in [primary, primary + '.bak'] {
		if !os.exists(p) {
			continue
		}
		text := os.read_file(p)!
		pf := json.decode[PersistFile](text) or {
			last_err = '${p}: ${err}'
			continue
		}
		if pf.version > persist_version {
			last_err = '${p}: unsupported version ${pf.version}'
			continue
		}
		m.apply_persist(pf)
		if p != primary {
			// 保留损坏文件并从备份恢复：改名为 .corrupt，避免下次写盘
			// 时用损坏内容覆盖唯一的备份。
			os.mv(primary, primary + '.corrupt') or {}
			m.mu.lock()
			m.dirty = true
			m.mu.unlock()
		}
		return
	}
	if last_err != '' {
		return error(last_err)
	}
}

fn (m &TaskManager) apply_persist(pf PersistFile) {
	m.mu.lock()
	m.tasks = map[string]Task{}
	m.order = []
	m.rev = if pf.rev > 0 { pf.rev } else { 1 }
	m.seq = pf.seq
	for t in pf.tasks {
		mut tt := t
		if tt.status == status_running || tt.status == status_waiting {
			tt.status = status_waiting
			tt.phase = 'queued'
		}
		// 重启后旧的控制标志必须清除，否则任务会永远停在队列里。
		tt.pause_requested = false
		tt.cancel_requested = false
		tt.speed = 0
		tt.eta = 0
		// aria2 daemon 重启后旧 GID 失效，清空后重新提交。
		if tt.backend == 'aria2' {
			tt.gid = ''
		}
		if tt.id == '' {
			continue
		}
		if m.seq < tt.id[1..].int() {
			m.seq = tt.id[1..].int()
		}
		m.tasks[tt.id] = tt
		m.order << tt.id
	}
	m.saved_rev = m.rev
	m.mu.unlock()
}
