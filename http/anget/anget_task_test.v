module anget

import os
import vcp.json
import vcp.vmm

// The module spawns threads; vmm provides the Boehm GC thread shim. The
// production build gets it through haddy.vsh, tests need it explicitly.
fn test_thread_support_linked() {
	vmm.allow_register_threads()
	assert true
}

fn temp_dir_for(name string) string {
	d := os.join_path(os.temp_dir(), 'anget-test-${name}-${os.getpid()}')
	os.rmdir_all(d) or {}
	os.mkdir_all(d) or { panic(err) }
	return d
}

fn test_safe_filename() {
	assert safe_filename('../../etc/passwd') == 'passwd'
	assert safe_filename('a b.txt') == 'a b.txt'
	assert safe_filename('') == 'download'
	assert safe_filename('..') == 'download'
	assert safe_filename('...x') == 'x'
	assert safe_filename('.hidden') == 'hidden'
}

fn test_validate_urls() {
	ok := validate_urls(['http://example.com/a', ' https://example.com/b ']) or { panic(err) }
	assert ok.len == 2
	assert ok[1] == 'https://example.com/b'
	if _ := validate_urls(['file:///etc/passwd']) {
		assert false
	} else {
		assert err.msg().contains('unsupported url scheme')
	}
	if _ := validate_urls([]) {
		assert false
	} else {
		assert err.msg().contains('missing url')
	}
}

fn test_resolve_download_dir() {
	base := temp_dir_for('resolvedir')
	sub := resolve_download_dir(base, 'sub') or { panic(err) }
	assert sub == base + '/sub'
	abs := resolve_download_dir(base, sub) or { panic(err) }
	assert abs == sub
	if _ := resolve_download_dir(base, '/etc') {
		assert false
	} else {
		assert err.msg().contains('escapes')
	}
	if _ := resolve_download_dir(base, '../x') {
		assert false
	} else {
		assert err.msg().contains('escapes')
	}
	link := os.join_path(base, 'link')
	os.symlink('/etc', link) or {}
	if _ := resolve_download_dir(base, link) {
		assert false
	} else {
		assert err.msg().contains('symlink')
	}
}

fn test_add_unique_out() {
	d := temp_dir_for('add')
	m := new_task_manager(d)
	t1 := m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	t2 := m.add(AddTaskOptions{
		urls:    ['http://example.com/b']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	assert t1.out == 'a.bin'
	assert t2.out == 'a (1).bin'
	assert t1.id != t2.id
}

fn test_list_filter_sort_paginate() {
	d := temp_dir_for('list')
	m := new_task_manager(d)
	a := m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	b := m.add(AddTaskOptions{
		urls:    ['http://example.com/b']
		out:     'b.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	m.mark_paused(a.id)
	all := m.list(TaskFilter{})
	assert all.total == 2
	paused := m.list(TaskFilter{
		status: 'paused'
	})
	assert paused.total == 1
	assert paused.tasks[0].id == a.id
	multi := m.list(TaskFilter{
		status: 'paused,waiting'
	})
	assert multi.total == 2
	page := m.list(TaskFilter{
		limit: 1
	})
	assert page.tasks.len == 1
	assert page.total == 2
	q := m.list(TaskFilter{
		q: 'b.bin'
	})
	assert q.total == 1
	assert q.tasks[0].id == b.id
}

fn test_soft_delete_tombstone() {
	d := temp_dir_for('delete')
	m := new_task_manager(d)
	t := m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	rev := m.current_rev()
	m.soft_delete(t.id, false) or { panic(err) }
	l := m.list(TaskFilter{
		since: rev
	})
	assert t.id in l.removed
	assert m.list(TaskFilter{}).total == 0
}

fn test_bulk_results() {
	d := temp_dir_for('bulk')
	m := new_task_manager(d)
	t := m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	r := m.bulk('pause', [t.id, 'nope'])
	assert t.id in r.ok
	assert r.failed.len == 1
	assert r.failed[0].id == 'nope'
}

fn test_ids_matching() {
	d := temp_dir_for('ids')
	m := new_task_manager(d)
	t1 := m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	m.add(AddTaskOptions{
		urls:    ['http://example.com/b']
		out:     'b.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	m.mark_paused(t1.id)
	ids := m.ids_matching(TaskFilter{
		status: 'paused'
	})
	assert ids.len == 1
	assert ids[0] == t1.id
}

fn test_list_deleted_only() {
	d := temp_dir_for('deleted')
	m := new_task_manager(d)
	t := m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	m.soft_delete(t.id, false) or { panic(err) }
	l := m.list(TaskFilter{
		only_deleted: true
	})
	assert l.total == 1
	assert l.tasks[0].id == t.id
	assert m.list(TaskFilter{}).total == 0
}

fn test_save_coalescing() {
	d := temp_dir_for('save')
	m := new_task_manager(d)
	m.save() or { panic(err) }
	assert m.save_count == 0
	m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	assert m.save_count == 1
	// 同一时间窗内的第二次保存只标记脏，不写盘
	m.add(AddTaskOptions{
		urls:    ['http://example.com/b']
		out:     'b.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	assert m.save_count == 1
	m.flush() or { panic(err) }
	assert m.save_count == 2
}

fn test_load_backup() {
	d := temp_dir_for('backup')
	m := new_task_manager(d)
	m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	m.flush() or { panic(err) }
	m.add(AddTaskOptions{
		urls:    ['http://example.com/b']
		out:     'b.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	m.flush() or { panic(err) } // tasks.json.bak = 只含 t1 的版本
	os.write_file(m.path(), 'not json') or { panic(err) }
	n := new_task_manager(d)
	n.load() or { panic(err) }
	assert n.ids().len == 1
	assert n.ids()[0] == 't1'
	assert os.exists(m.path() + '.corrupt')
}

fn test_load_rejects_future_version() {
	d := temp_dir_for('version')
	m := new_task_manager(d)
	m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'a.bin'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	text := os.read_file(m.path()) or { panic(err) }
	mut pf := json.decode[PersistFile](text) or { panic(err) }
	pf.version = persist_version + 1
	os.write_file(m.path(), json.encode(pf)) or { panic(err) }
	n := new_task_manager(d)
	if _ := n.load() {
		assert false
	} else {
		assert err.msg().contains('unsupported version')
	}
}

fn test_bandwidth_limiter() {
	l := new_bandwidth_limiter(1000)
	assert l.consume(400) == 0
	assert l.consume(400) == 0
	assert l.consume(400) > 0
	unlimited := new_bandwidth_limiter(0)
	assert unlimited.consume(1000000) == 0
	l.set_limit(0)
	assert l.consume(1000000) == 0
}

fn test_split_name_ext() {
	cases := [
		['opencode-linux-x64-2.5.1.tar.gz', 'opencode-linux-x64-2.5.1', '.tar.gz'],
		['data.tar.xz', 'data', '.tar.xz'],
		['backup.7z.001', 'backup', '.7z.001'],
		['video.mp4', 'video', '.mp4'],
		['README', 'README', ''],
	]
	for c in cases {
		stem, ext := split_name_ext(c[0])
		assert stem == c[1]
		assert ext == c[2]
	}
}

fn test_add_unique_out_compound() {
	d := temp_dir_for('compound')
	m := new_task_manager(d)
	m.add(AddTaskOptions{
		urls:    ['http://example.com/a']
		out:     'opencode-linux-x64-2.5.1.tar.gz'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	t2 := m.add(AddTaskOptions{
		urls:    ['http://example.com/b']
		out:     'opencode-linux-x64-2.5.1.tar.gz'
		dir:     d
		backend: 'libcurl'
	}) or { panic(err) }
	assert t2.out == 'opencode-linux-x64-2.5.1 (1).tar.gz'
}
