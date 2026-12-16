// anget frontend - ES5 only (Opera 12 / Presto compatible).
(function () {
	'use strict';

	var API = 'api/v1/';
	var DEFAULT_UI = {
		theme: 'dark',
		poll_ms: 1000,
		page_size: 50,
		sort: 'created',
		order: 'desc',
		filter: 'all',
		q: '',
		backend: '',
		view_mode: 'detailed',
		confirm_delete: true,
		auto_refresh: true,
		columns: ['size', 'speed', 'eta', 'status', 'actions']
	};

	var state = {
		tasks: [],
		total: 0,
		removed: [],
		rev: 0,
		page: 0,
		selected: {},
		selectAll: false,
		busy: false,
		pending: false,
		sinceRev: 0,
		pollCount: 0,
		loadingFirst: true,
		timer: null,
		ui: loadUi(),
		token: loadToken(),
		stats: null,
		detailId: '',
		detailTimer: null,
		msgTimer: null
	};

	function loadUi() {
		var ui = {};
		var k;
		for (k in DEFAULT_UI) {
			if (DEFAULT_UI.hasOwnProperty(k)) { ui[k] = DEFAULT_UI[k]; }
		}
		try {
			var raw = window.localStorage.getItem('anget.ui');
			if (raw) {
				var saved = JSON.parse(raw);
				for (k in saved) {
					if (saved.hasOwnProperty(k)) { ui[k] = saved[k]; }
				}
			}
		} catch (e) {}
		return ui;
	}

	var uiSaveTimer = null;

	function uiJson() {
		return JSON.stringify(state.ui);
	}

	function saveUiLocal() {
		try {
			window.localStorage.setItem('anget.ui', uiJson());
			return true;
		} catch (e) {
			return false;
		}
	}

	function saveUiServer(cb) {
		xhr('POST', API + 'ui', enc({ data: uiJson() }), function (status, data, raw) {
			if (cb) { cb(status === 200 && data && data.ok, status, data, raw); }
		}, { quiet: true, label: '保存设置' });
	}

	function saveUi() {
		saveUiLocal();
		if (uiSaveTimer) { window.clearTimeout(uiSaveTimer); }
		uiSaveTimer = window.setTimeout(function () {
			uiSaveTimer = null;
			saveUiServer(null);
		}, 800);
	}

	function hasSavedUi() {
		try { return window.localStorage.getItem('anget.ui') !== null; } catch (e) { return false; }
	}

	function saveUiNow(cb) {
		if (uiSaveTimer) {
			window.clearTimeout(uiSaveTimer);
			uiSaveTimer = null;
		}
		var localOk = saveUiLocal();
		updateStorageStatus();
		saveUiServer(function (ok, status, data, raw) {
			if (cb) { cb(ok && localOk, ok, localOk, status, data, raw); }
		});
	}

	function updateStorageStatus() {
		var ok = true;
		try {
			window.localStorage.setItem('anget.probe', '1');
			window.localStorage.removeItem('anget.probe');
		} catch (e) {
			ok = false;
		}
		var e = $('ui-storage');
		if (!e) { return; }
		e.innerHTML = '';
		e.appendChild(document.createTextNode(ok ? '本地存储：可用' : '本地存储：不可用（将依赖服务端保存）'));
	}

	function loadToken() {
		try { return window.localStorage.getItem('anget.token') || ''; } catch (e) { return ''; }
	}

	function saveToken(t) {
		try {
			window.localStorage.setItem('anget.token', t);
			return true;
		} catch (e) {
			return false;
		}
	}

	function $(id) { return document.getElementById(id); }

	function enc(o) {
		var a = [];
		var k;
		for (k in o) {
			if (o.hasOwnProperty(k) && o[k] !== null && o[k] !== undefined && o[k] !== '') {
				a.push(encodeURIComponent(k) + '=' + encodeURIComponent(o[k]));
			}
		}
		return a.join('&');
	}

	var inflight = 0;
	var reqSeq = 0;

	function setLoading(label) {
		var e = $('loading');
		if (!label) { e.className = 'loading hidden'; return; }
		e.className = 'loading';
		e.innerHTML = '';
		e.appendChild(document.createTextNode(label + '…'));
	}

	function beginLoad(label) {
		inflight++;
		setLoading(label);
	}

	function endLoad() {
		inflight--;
		if (inflight <= 0) { inflight = 0; setLoading(''); }
	}

	function xhr(method, url, body, cb, opts) {
		var quiet = !!(opts && opts.quiet);
		var timeout = (opts && opts.timeout) || 15000;
		var seq = opts && opts.seq ? opts.seq : 0;
		if (!quiet) { beginLoad((opts && opts.label) || '加载'); }
		var r = new XMLHttpRequest();
		var done = false;
		var timer = window.setTimeout(function () {
			if (done) { return; }
			done = true;
			r.abort();
			if (!quiet) { endLoad(); }
			cb(0, null, '', seq);
		}, timeout);
		r.open(method, url, true);
		if (state.token) { r.setRequestHeader('X-Anget-Token', state.token); }
		if (body) { r.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded'); }
		r.onreadystatechange = function () {
			if (r.readyState !== 4 || done) { return; }
			done = true;
			window.clearTimeout(timer);
			var data = null;
			try { data = JSON.parse(r.responseText); } catch (e) { data = null; }
			if (!quiet) { endLoad(); }
			cb(r.status, data, r.responseText, seq);
		};
		r.send(body || null);
	}

	function el(tag, cls, text) {
		var e = document.createElement(tag);
		if (cls) { e.className = cls; }
		if (text !== undefined && text !== null) { e.appendChild(document.createTextNode(text)); }
		return e;
	}

	function fmtSize(n) {
		if (n === null || n === undefined || n < 0) { return '--'; }
		var u = ['B', 'KB', 'MB', 'GB', 'TB'];
		var v = n;
		var i = 0;
		while (v >= 1024 && i < u.length - 1) { v = v / 1024; i++; }
		return (i ? v.toFixed(1) : String(Math.round(v))) + ' ' + u[i];
	}

	function fmtSpeed(n) {
		if (!n) { return '0 B/s'; }
		return fmtSize(n) + '/s';
	}

	function fmtEta(s) {
		if (!s || s <= 0) { return '--'; }
		var h = Math.floor(s / 3600);
		var m = Math.floor((s % 3600) / 60);
		var sec = Math.floor(s % 60);
		if (h > 0) { return h + ':' + (m < 10 ? '0' : '') + m + ':' + (sec < 10 ? '0' : '') + sec; }
		return m + ':' + (sec < 10 ? '0' : '') + sec;
	}

	function utf8Len(s) {
		var n = 0;
		for (var i = 0; i < s.length; i++) {
			var c = s.charCodeAt(i);
			if (c < 0x80) { n += 1; }
			else if (c < 0x800) { n += 2; }
			else if (c >= 0xD800 && c <= 0xDBFF) { n += 4; i++; }
			else { n += 3; }
		}
		return n;
	}

	function truncUtf8(s, max) {
		while (utf8Len(s) > max) { s = s.substring(0, s.length - 1); }
		return s;
	}

	// safeName mirrors the backend safe_filename().
	function safeName(name) {
		var n = name.trim();
		n = n.replace(/\\/g, '/');
		n = n.substring(n.lastIndexOf('/') + 1);
		n = n.replace(/\x00/g, '');
		n = n.replace(/\.\./g, '');
		n = n.replace(/^\.+/, '');
		n = n.trim();
		if (n === '' || n === '.') { n = 'download'; }
		return truncUtf8(n, 200);
	}

	// urlFilename mirrors the backend filename_from_url().
	function urlFilename(u) {
		var s = u.trim();
		var q = s.indexOf('?');
		if (q >= 0) { s = s.substring(0, q); }
		var h = s.indexOf('#');
		if (h >= 0) { s = s.substring(0, h); }
		s = s.substring(s.lastIndexOf('/') + 1);
		return safeName(s);
	}

	function taskSizeText(t) {
		var total = t.total || 0;
		var done = t.done || 0;
		if (!total && t.files && t.files.length) {
			total = t.files[0].total || 0;
			done = t.files[0].done || 0;
		}
		if (!total) {
			return t.status === 'complete' ? '0 B' : fmtSize(done) + ' / --';
		}
		return fmtSize(done) + ' / ' + fmtSize(total);
	}

	function errCodeText(e) {
		if (!e || !e.code || e.code.indexOf('aria2_') !== 0) { return ''; }
		var m = {
			'2': '超时', '3': '资源不存在', '5': '速度过慢', '6': '网络问题',
			'9': '磁盘空间不足', '13': '文件已存在', '18': '无法创建目录/文件',
			'19': '域名解析失败', '22': 'HTTP 响应头异常', '23': '重定向过多',
			'24': 'HTTP 认证失败', '29': '服务器无法处理请求'
		};
		return m[e.code.substring(6)] || '';
	}

	function errTextOf(t) {
		var e = t.error || {};
		var parts = [];
		if (e.code) { parts.push(e.code); }
		var hint = errCodeText(e);
		if (hint) { parts.push(hint); }
		if (e.http_status) { parts.push('HTTP ' + e.http_status); }
		var text = parts.join(' · ');
		if (e.message) { text += (text ? ': ' : '') + e.message; }
		return text || '未知错误';
	}

	function fmtTime(t) {
		if (!t) { return '--'; }
		var d = new Date(t * 1000);
		return d.getFullYear() + '-' + pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' +
			pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds());
	}

	function pad2(n) { return n < 10 ? '0' + n : String(n); }

	function statusText(s) {
		var m = {
			waiting: '等待', running: '下载中', paused: '已暂停',
			complete: '已完成', error: '失败', canceled: '已取消'
		};
		return m[s] || s;
	}

	function percent(t) {
		if (t.status === 'complete') { return 100; }
		if (t.total > 0) { return Math.floor(t.done * 100 / t.total); }
		return 0;
	}

	function setConn(ok) {
		var e = $('conn-state');
		e.className = ok ? 'conn-ok' : 'conn-bad';
		e.innerHTML = '';
		e.appendChild(document.createTextNode(ok ? '已连接' : '连接断开，重试中…'));
	}

	function fetchTasks(full) {
		if (state.busy) {
			state.pending = full || state.pending;
			return;
		}
		state.busy = true;
		var seq = ++reqSeq;
		state.pollCount++;
		var fullMode = !!full || state.sinceRev === 0 || state.pollCount % 30 === 0;
		var q = {
			status: state.ui.filter === 'all' ? '' : state.ui.filter,
			q: state.ui.q,
			backend: state.ui.backend,
			sort: state.ui.sort,
			order: state.ui.order,
			limit: state.ui.page_size,
			offset: state.page * state.ui.page_size
		};
		if (!fullMode) { q.since = state.sinceRev; }
		if (state.ui.filter === 'deleted') {
			q.status = '';
			q.include_deleted = 'true';
			q.deleted = 'only';
		}
		xhr('GET', API + 'tasks?' + enc(q), null, function (status, data) {
			state.busy = false;
			if (seq === reqSeq) {
				if (status === 200 && data && data.ok) {
					if (fullMode || data.rev >= state.sinceRev) {
						setConn(true);
						applyTasks(data, fullMode);
					} else {
						// 服务端 rev 归零（重启）：回到全量
						state.sinceRev = 0;
						fetchTasks(true);
					}
				} else {
					setConn(false);
				}
			}
			if (state.pending) {
				var p = state.pending;
				state.pending = false;
				fetchTasks(p);
			}
		}, { quiet: !fullMode && state.tasks.length > 0, label: '加载任务' });
		xhr('GET', API + 'stats', null, function (status, data) {
			if (status === 200 && data && data.ok) {
				state.stats = data.data;
				renderStats();
			}
		}, { quiet: true });
	}

	function applyTasks(data, fullMode) {
		var d = data.data;
		var i;
		if (fullMode) {
			state.tasks = d.tasks.slice(0);
		} else {
			var map = {};
			for (i = 0; i < state.tasks.length; i++) { map[state.tasks[i].id] = state.tasks[i]; }
			for (i = 0; i < d.tasks.length; i++) { map[d.tasks[i].id] = d.tasks[i]; }
			for (i = 0; i < d.removed.length; i++) { delete map[d.removed[i]]; }
			var out = [];
			for (var k in map) { if (map.hasOwnProperty(k)) { out.push(map[k]); } }
			state.tasks = out;
		}
		state.total = d.total;
		state.sinceRev = data.rev;
		state.loadingFirst = false;
		sortTasks();
		render();
	}

	function taskVal(t, key) {
		switch (key) {
			case 'name': return t.out || '';
			case 'size': return t.total || 0;
			case 'progress': return t.done || 0;
			case 'speed': return t.speed || 0;
			case 'eta': return t.eta || 0;
			case 'status': return t.status || '';
			case 'priority': return t.priority || 0;
			default: return t.created || 0;
		}
	}

	function sortTasks() {
		var key = state.ui.sort;
		var desc = state.ui.order === 'desc';
		state.tasks.sort(function (a, b) {
			var x = taskVal(a, key);
			var y = taskVal(b, key);
			var c = x < y ? -1 : (x > y ? 1 : 0);
			return desc ? -c : c;
		});
	}

	function renderStats() {
		var s = state.stats;
		var text = '--';
		if (s) {
			text = fmtSpeed(s.speed) + ' · 活动 ' + s.running + ' / 等待 ' + s.waiting +
				' / 暂停 ' + s.paused + ' / 完成 ' + s.complete + ' / 失败 ' + s.error;
		}
		$('global-stats').innerHTML = '';
		$('global-stats').appendChild(document.createTextNode(text));
		$('footer-stats').innerHTML = '';
		$('footer-stats').appendChild(document.createTextNode('共 ' + state.total + ' 个任务' +
			(s ? ' · 总速度 ' + fmtSpeed(s.speed) : '') + ' · 每 ' + state.ui.poll_ms + 'ms 刷新'));
	}

	function render() {
		var body = $('tasks-body');
		var frag = document.createDocumentFragment();
		var i;
		for (i = 0; i < state.tasks.length; i++) {
			frag.appendChild(renderRow(state.tasks[i]));
		}
		body.innerHTML = '';
		if (state.tasks.length === 0 && state.loadingFirst) {
			var ltr = el('tr', 'loading-row');
			var ltd = el('td', '', '加载中…');
			ltd.setAttribute('colspan', '8');
			ltr.appendChild(ltd);
			body.appendChild(ltr);
		}
		body.appendChild(frag);
		var empty = $('empty');
		var isEmpty = state.tasks.length === 0 && !state.loadingFirst;
		empty.className = isEmpty ? 'empty' : 'empty hidden';
		empty.innerHTML = '';
		empty.appendChild(document.createTextNode(
			state.ui.q !== '' || state.ui.backend !== '' || state.ui.filter !== 'all' ? '无匹配任务' : '暂无下载任务'));
		syncFilterControls();
		renderBatch();
		renderPager();
		renderStats();
		updateSortArrows();
	}

	function updateSortArrows() {
		var ths = $('tasks').getElementsByTagName('th');
		var i;
		for (i = 0; i < ths.length; i++) {
			var key = ths[i].getAttribute('data-sort');
			if (!key) { continue; }
			var arrow = ths[i].getElementsByTagName('span')[0];
			if (!arrow) { continue; }
			arrow.innerHTML = '';
			if (key === state.ui.sort) {
				arrow.appendChild(document.createTextNode(state.ui.order === 'asc' ? ' ▲' : ' ▼'));
			}
		}
	}

	function cell(cls, text, title) {
		var td = el('td', cls, text);
		if (title) { td.setAttribute('title', title); }
		return td;
	}

	function renderRow(t) {
		var tr = el('tr', 'st-' + (t.deleted ? 'deleted' : t.status));
		tr.setAttribute('data-id', t.id);
		if (t.id === state.detailId) { tr.className += ' selected-row'; }

		var tdSel = el('td', 'col-sel');
		var cb = document.createElement('input');
		cb.type = 'checkbox';
		cb.setAttribute('data-id', t.id);
		cb.checked = !!(state.selectAll || state.selected[t.id]);
		if (t.deleted) { cb.disabled = true; }
		tdSel.appendChild(cb);
		tr.appendChild(tdSel);

		var tdName = el('td', 'col-name');
		tdName.appendChild(el('div', 'task-name', t.out || t.id));
		tdName.appendChild(el('div', 'task-url', t.urls.join('  ')));
		if (t.error && (t.error.message || t.error.code)) {
			if (state.ui.view_mode === 'detailed') {
				tdName.appendChild(el('div', 'task-err', errTextOf(t)));
			}
		}
		tr.appendChild(tdName);

		tr.appendChild(cell('col-size num', taskSizeText(t)));

		var tdProg = el('td', 'col-progress');
		var wrap = el('div', 'progress');
		var bar = el('div', 'bar');
		bar.style.width = percent(t) + '%';
		wrap.appendChild(bar);
		wrap.appendChild(el('span', 'progress-text', percent(t) + '%'));
		tdProg.appendChild(wrap);
		tr.appendChild(tdProg);

		tr.appendChild(cell('col-speed num', fmtSpeed(t.speed)));
		tr.appendChild(cell('col-eta num', fmtEta(t.eta)));
		var tdStatus = cell('col-status', t.deleted ? '已删除' : statusText(t.status));
		if (t.status === 'error' && !t.deleted) {
			tdStatus.className = 'col-status status-error';
			tdStatus.setAttribute('title', errTextOf(t));
		}
		tr.appendChild(tdStatus);

		var tdAct = el('td', 'col-actions');
		if (t.deleted) {
			tr.appendChild(tdAct);
			return tr;
		}
		if (t.status === 'running' || t.status === 'waiting') {
			tdAct.appendChild(actBtn(t.id, 'pause', '暂停'));
		}
		if (t.status === 'paused' || t.status === 'error' || t.status === 'canceled') {
			tdAct.appendChild(actBtn(t.id, t.status === 'error' ? 'retry' : 'resume', t.status === 'error' ? '重试' : '继续'));
		}
		if (t.status !== 'complete') {
			tdAct.appendChild(actBtn(t.id, 'cancel', '取消'));
		}
		tdAct.appendChild(actBtn(t.id, 'delete', '删除'));
		tr.appendChild(tdAct);
		return tr;
	}

	function actBtn(id, action, label) {
		var b = el('button', 'act', label);
		b.setAttribute('type', 'button');
		b.setAttribute('data-id', id);
		b.setAttribute('data-action', action);
		return b;
	}

	function renderBatch() {
		if (state.ui.filter === 'deleted') {
			$('batch').className = 'toolbar hidden';
			return;
		}
		var n = state.selectAll ? state.total : selectedIds().length;
		$('batch').className = n > 0 ? 'toolbar' : 'toolbar hidden';
		$('sel-count').innerHTML = '';
		$('sel-count').appendChild(document.createTextNode(state.selectAll ? '全部匹配 ' + n : String(n)));
	}

	function resetSelection() {
		state.selected = {};
		state.selectAll = false;
		$('sel-all').checked = false;
	}

	function selectedIds() {
		if (state.selectAll) {
			var all = [];
			var i;
			for (i = 0; i < state.tasks.length; i++) { all.push(state.tasks[i].id); }
			return all;
		}
		var ids = [];
		var k;
		for (k in state.selected) {
			if (state.selected.hasOwnProperty(k) && state.selected[k]) { ids.push(k); }
		}
		return ids;
	}

	function renderPager() {
		var pages = Math.max(1, Math.ceil(state.total / state.ui.page_size));
		$('page-info').innerHTML = '';
		$('page-info').appendChild(document.createTextNode('第 ' + (state.page + 1) + ' / ' + pages + ' 页'));
		$('prev-page').className = state.page > 0 ? '' : 'hidden';
		$('next-page').className = state.page + 1 < pages ? '' : 'hidden';
	}

	function submitTask(force) {
		var body = enc({ url: $('add-url').value, dir: $('add-dir').value, out: $('add-out').value, max_speed: $('add-speed').value, max_tries: $('add-tries').value, backend: $('add-backend').value, format: $('add-format').value, force: force ? '1' : '' });
		$('add-submit').disabled = true;
		xhr('POST', API + 'tasks', body, function (status, data, raw) {
			$('add-submit').disabled = false;
			var e = $('add-error');
			if (status === 201 && data && data.ok) {
				e.className = 'error hidden';
				$('add-url').value = '';
				$('add-out').value = '';
				state.sinceRev = 0;
				fetchTasks(true);
				return;
			}
			if (status === 409 && window.confirm((data && data.error ? data.error.message : '重复 URL') + '\n仍要添加吗？')) {
				submitTask(true);
				return;
			}
			e.className = 'error';
			e.innerHTML = '';
			e.appendChild(document.createTextNode(taskErrorText(status, data, raw)));
		}, { label: '添加任务' });
	}

	function taskErrorText(status, data, raw) {
		var text = '';
		if (status === 0) {
			text = '请求超时或连接失败';
		} else if (data && data.error) {
			var e = data.error;
			text = (e.code ? e.code + ': ' : '') + (e.message || '未知错误') + ' (HTTP ' + status + ')';
		} else {
			var snippet = raw ? raw.substring(0, 200) : '';
			text = 'HTTP ' + status + (snippet ? ': ' + snippet : '');
		}
		if (status === 401) { text += '（需要 token，请在设置中填写）'; }
		return text;
	}

	function showMsg(text, bad) {
		var m = $('msg-bar');
		m.className = bad ? 'msg-bar error' : 'msg-bar';
		m.innerHTML = '';
		m.appendChild(document.createTextNode(text));
		if (state.msgTimer) { window.clearTimeout(state.msgTimer); }
		state.msgTimer = window.setTimeout(function () { m.className = 'msg-bar hidden'; }, 8000);
	}

	function setButtonsDisabled(disabled) {
		var btns = document.getElementsByTagName('button');
		var i;
		for (i = 0; i < btns.length; i++) {
			var b = btns[i];
			if (b.className.indexOf('act') >= 0 || (b.parentNode && b.parentNode.id === 'batch')) {
				b.disabled = disabled;
			}
		}
	}

	function doAction(id, action) {
		if ((action === 'delete' || action === 'cancel') && state.ui.confirm_delete) {
			if (!window.confirm((action === 'delete' ? '删除' : '取消') + '任务 ' + id + ' ?')) { return; }
		}
		var body = enc({ delete_data: action === 'delete' ? 'false' : '' });
		setButtonsDisabled(true);
		xhr('POST', API + 'tasks/' + encodeURIComponent(id) + '/' + action, body, function (status, data, raw) {
			setButtonsDisabled(false);
			if (status === 200 && data && data.ok) {
				fetchTasks(false);
			} else {
				showMsg(taskErrorText(status, data, raw), true);
			}
		}, { label: '执行操作' });
	}

	function doBulk(action) {
		var ids = selectedIds();
		if (!state.selectAll && !ids.length) { return; }
		var count = state.selectAll ? state.total : ids.length;
		if ((action === 'delete' || action === 'cancel') && state.ui.confirm_delete) {
			if (!window.confirm('对 ' + count + ' 个任务执行 ' + action + ' ?')) { return; }
		}
		setButtonsDisabled(true);
		var body = state.selectAll
			? enc({ action: action, select_all: 'true', status: state.ui.filter === 'all' ? '' : state.ui.filter, q: state.ui.q, backend: state.ui.backend })
			: enc({ action: action, ids: ids.join(',') });
		xhr('POST', API + 'tasks/bulk', body, function (status, data, raw) {
			setButtonsDisabled(false);
			if (status !== 200 || !data || !data.ok) {
				showMsg(taskErrorText(status, data, raw), true);
				return;
			}
			var failed = (data.data && data.data.failed) ? data.data.failed : [];
			var okCount = (data.data && data.data.ok) ? data.data.ok.length : 0;
			if (failed.length) {
				var parts = [];
				var i;
				for (i = 0; i < failed.length && i < 5; i++) {
					parts.push(failed[i].id + ': ' + failed[i].error);
				}
				showMsg('成功 ' + okCount + '，失败 ' + failed.length + ': ' + parts.join('; '), true);
			} else {
				showMsg('操作完成: ' + okCount + ' 项', false);
			}
			resetSelection();
			fetchTasks(false);
		}, { label: '批量操作' });
	}

	function showDetail(id) {
		state.detailId = id;
		$('detail').className = 'panel';
		$('detail').innerHTML = '';
		$('detail').appendChild(el('div', '', '加载中…'));
		if (state.detailTimer) { window.clearInterval(state.detailTimer); }
		state.detailTimer = window.setInterval(function () { refreshDetailChart(id); }, 1000);
		xhr('GET', API + 'tasks/' + encodeURIComponent(id), null, function (status, data, raw) {
			if (status !== 200 || !data || !data.ok) {
				$('detail').innerHTML = '';
				$('detail').appendChild(el('div', 'error', '任务加载失败: ' + taskErrorText(status, data, raw)));
				return;
			}
			renderDetail(data.data);
		}, { label: '加载详情' });
		render();
	}

	function renderDetail(t) {
		var d = $('detail');
		d.innerHTML = '';
		var head = el('div', 'detail-head');
		head.appendChild(el('b', '', t.out || t.id));
		var close = el('a', 'detail-close', '[关闭]');
		close.href = '#';
		close.setAttribute('data-close', '1');
		head.appendChild(close);
		d.appendChild(head);
		var tbl = el('table', 'detail-table');
		addDetailRow(tbl, 'ID / 后端', t.id + ' / ' + t.backend + (t.gid !== '' ? ' / ' + t.gid : ''));
		addDetailRow(tbl, '状态', (t.deleted ? '已删除' : statusText(t.status)) + ' (' + t.phase + ')');
		addDetailRow(tbl, 'URL', t.urls.join('  '));
		addDetailRow(tbl, '标题', t.title || '-');
		addDetailRow(tbl, '格式', t.format || '默认');
		addDetailRow(tbl, '目录 / 文件', t.dir + ' / ' + t.out);
		addDetailRow(tbl, '大小', taskSizeText(t) + ' (' + percent(t) + '%)');
		addDetailRow(tbl, '速度 / 平均 / 剩余', fmtSpeed(t.speed) + ' / ' + fmtSpeed(t.avg_speed) + ' / ' + fmtEta(t.eta));
		var rz = el('span', '', t.resumable ? '是' : '否');
		rz.id = 'detail-resumable';
		var rzRow = el('tr');
		rzRow.appendChild(el('th', '', '可续传'));
		var rzTd = el('td');
		rzTd.appendChild(rz);
		rzRow.appendChild(rzTd);
		tbl.appendChild(rzRow);
		addDetailRow(tbl, '限速', t.max_speed ? fmtSpeed(t.max_speed) : '不限');
		addDetailRow(tbl, '重试', (t.tries || 0) + ' 次' + (t.max_tries > 0 ? ' / 上限 ' + t.max_tries : ' / 全局默认'));
		addDetailRow(tbl, '创建 / 开始 / 结束', fmtTime(t.created) + ' / ' + fmtTime(t.started) + ' / ' + fmtTime(t.finished));
		if (t.status === 'error' || (t.error && (t.error.message || t.error.code))) {
			var box = el('div', 'error-box');
			box.appendChild(el('b', '', '错误: ' + (t.error.code || 'unknown')));
			box.appendChild(el('div', '', errTextOf(t)));
			if (t.error.url) { box.appendChild(el('div', 'hint', 'URL: ' + t.error.url)); }
			if (t.error.backend) {
				box.appendChild(el('div', 'hint', '后端: ' + t.error.backend + (t.error.at ? ' · ' + fmtTime(t.error.at) : '')));
			}
			var rb = el('button', 'act', '重试');
			rb.setAttribute('type', 'button');
			rb.setAttribute('data-retry', t.id);
			box.appendChild(rb);
			d.appendChild(box);
		}
		if (t.files && t.files.length) {
			var i;
			for (i = 0; i < t.files.length; i++) {
				addDetailRow(tbl, '文件 ' + t.files[i].index, t.files[i].path + '  ' + fmtSize(t.files[i].done) + ' / ' + fmtSize(t.files[i].total));
			}
		}
		d.appendChild(tbl);
		var limitRow = el('div', 'detail-limit');
		limitRow.appendChild(document.createTextNode('单任务限速: '));
		var li = document.createElement('input');
		li.type = 'text';
		li.id = 'limit-input';
		li.size = 8;
		li.value = t.max_speed ? String(t.max_speed) : '';
		limitRow.appendChild(li);
		var lb = el('button', 'act', '应用');
		lb.setAttribute('type', 'button');
		lb.setAttribute('data-limit-id', t.id);
		limitRow.appendChild(lb);
		d.appendChild(limitRow);
		var chart = document.createElement('canvas');
		chart.id = 'speed-chart';
		chart.className = 'speed-chart';
		chart.width = 600;
		chart.height = 100;
		d.appendChild(chart);
		drawSpeedChart(chart, t.speed_history);
		var logBox = el('pre', 'task-log', '加载日志...');
		d.appendChild(logBox);
		xhr('GET', API + 'tasks/' + encodeURIComponent(t.id) + '/log?tail=50', null, function (status, data, raw) {
			logBox.innerHTML = '';
			if (status === 200 && data && data.ok) {
				if (data.data && data.data.length) {
					logBox.appendChild(document.createTextNode(data.data.join('\n')));
				} else {
					logBox.appendChild(document.createTextNode('（无日志）'));
				}
			} else {
				logBox.appendChild(document.createTextNode('日志加载失败: ' + taskErrorText(status, data, raw)));
			}
		}, { quiet: true });
	}

	function addDetailRow(tbl, k, v) {
		var tr = el('tr');
		tr.appendChild(el('th', '', k));
		tr.appendChild(el('td', '', v));
		tbl.appendChild(tr);
	}

	function drawSpeedChart(canvas, hist) {
		var ctx = canvas.getContext('2d');
		if (!ctx) { return; }
		var w = canvas.width;
		var h = canvas.height;
		var light = document.body.className.indexOf('theme-light') >= 0;
		ctx.clearRect(0, 0, w, h);
		ctx.strokeStyle = light ? '#dddddd' : '#3c3c3c';
		ctx.lineWidth = 1;
		var i;
		for (i = 0; i <= 4; i++) {
			var gy = Math.floor(h * i / 4) + 0.5;
			ctx.beginPath();
			ctx.moveTo(0, gy);
			ctx.lineTo(w, gy);
			ctx.stroke();
		}
		if (!hist || hist.length === 0) { return; }
		var max = 1;
		for (i = 0; i < hist.length; i++) { if (hist[i] > max) { max = hist[i]; } }
		ctx.strokeStyle = '#4ea1ff';
		ctx.beginPath();
		for (i = 0; i < hist.length; i++) {
			var x = hist.length > 1 ? Math.floor(w * i / (hist.length - 1)) : 0;
			var y = h - Math.floor((h - 2) * hist[i] / max) - 1;
			if (i === 0) { ctx.moveTo(x, y); } else { ctx.lineTo(x, y); }
		}
		ctx.stroke();
		ctx.fillStyle = light ? '#666666' : '#8a8a8a';
		ctx.fillText(fmtSpeed(max), 4, 12);
	}

	function refreshDetailChart(id) {
		xhr('GET', API + 'tasks/' + encodeURIComponent(id), null, function (status, data) {
			if (status !== 200 || !data || !data.ok) { return; }
			var cv = $('speed-chart');
			if (cv) { drawSpeedChart(cv, data.data.speed_history); }
			var rz = $('detail-resumable');
			if (rz) {
				rz.innerHTML = '';
				rz.appendChild(document.createTextNode(data.data.resumable ? '是' : '否'));
			}
		}, { quiet: true });
	}

	function hideDetail() {
		state.detailId = '';
		if (state.detailTimer) {
			window.clearInterval(state.detailTimer);
			state.detailTimer = null;
		}
		$('detail').className = 'panel hidden';
		render();
	}

	function applyTheme() {
		var cls = 'theme-' + state.ui.theme + ' view-' + state.ui.view_mode;
		var all = ['size', 'speed', 'eta', 'status', 'actions'];
		var i;
		for (i = 0; i < all.length; i++) {
			if (state.ui.columns.indexOf(all[i]) < 0) { cls += ' hide-col-' + all[i]; }
		}
		document.body.className = cls;
		$('toggle-view').innerHTML = '';
		$('toggle-view').appendChild(document.createTextNode(state.ui.view_mode === 'detailed' ? '简单' : '详细'));
	}

	function setPoll() {
		if (state.timer) { window.clearInterval(state.timer); }
		state.timer = window.setInterval(function () { fetchTasks(false); }, state.ui.poll_ms);
	}

	function loadConfig() {
		xhr('GET', API + 'config', null, function (status, data, raw) {
			if (status !== 200 || !data || !data.ok) {
				showMsg(taskErrorText(status, data, raw), true);
				return;
			}
			var c = data.data;
			$('cfg-backend').value = c.backend;
			$('cfg-dir').value = c.download_dir;
			$('cfg-conc').value = String(c.max_concurrent);
			$('cfg-speed').value = c.global_max_speed ? String(c.global_max_speed) : '0';
			$('cfg-poll').value = String(c.ui_poll_default);
			$('cfg-aria-path').value = c.aria2_path;
			$('cfg-split').value = String(c.split);
			$('cfg-conns').value = String(c.max_connection_per_server);
			$('cfg-minsplit').value = c.min_split_size;
			$('cfg-discard').checked = !!c.discard_partial;
			$('cfg-autoretry').checked = !!c.auto_retry;
			$('cfg-retrymax').value = String(c.retry_max);
			$('cfg-retrywait').value = String(c.retry_wait);
			$('cfg-ytdlp-path').value = c.ytdlp_path;
			$('cfg-ytdlp-format').value = c.ytdlp_format;
			$('cfg-ytdlp-cookies').value = c.ytdlp_cookies;
			$('cfg-ytdlp-extra').value = c.ytdlp_extra_args;
			$('cfg-ytdlp-playlist').checked = !!c.ytdlp_playlist;
			$('cfg-ytdlp-external').value = c.ytdlp_external;
		}, { label: '读取配置' });
	}

	function showConfigMsg(text, bad) {
		var m = $('config-msg');
		m.className = bad ? 'msg error' : 'msg';
		m.innerHTML = '';
		m.appendChild(document.createTextNode(text));
	}

	function initEvents() {
		$('add-form').onsubmit = function (ev) {
			if (ev && ev.preventDefault) { ev.preventDefault(); }
			submitTask(false);
			return false;
		};

		$('add-auto').onclick = function () {
			var raw = $('add-url').value;
			var u = raw.split(/\s+/)[0];
			if (!u) {
				showMsg('请先填写 URL', true);
				return;
			}
			$('add-out').value = urlFilename(u);
		};

		$('dir-browse').onclick = function () {
			xhr('GET', API + 'dirs?' + enc({ path: $('add-dir').value }), null, function (status, data, raw) {
				var sel = $('dir-list');
				sel.innerHTML = '';
				if (status !== 200 || !data || !data.ok) {
					showMsg(taskErrorText(status, data, raw), true);
					return;
				}
				if (data.data.parent) {
					var up = document.createElement('option');
					up.value = data.data.parent;
					up.appendChild(document.createTextNode('..'));
					sel.appendChild(up);
				}
				var list = data.data.dirs;
				var j;
				for (j = 0; j < list.length; j++) {
					var o = document.createElement('option');
					o.value = list[j].path;
					o.appendChild(document.createTextNode(list[j].name));
					sel.appendChild(o);
				}
				sel.className = '';
			}, { label: '读取目录' });
		};
		$('dir-list').onchange = function () {
			$('add-dir').value = this.value;
			this.className = 'hidden';
		};

		$('refresh').onclick = function () { fetchTasks(false); };
		$('clear-finished').onclick = function () {
			xhr('POST', API + 'tasks/bulk', enc({ action: 'delete', select_all: 'true', status: 'complete' }), function (status, data, raw) {
				if (status !== 200 || !data || !data.ok) {
					showMsg(taskErrorText(status, data, raw), true);
					return;
				}
				fetchTasks(true);
			}, { label: '清除已完成' });
		};

		var filters = document.getElementsByTagName('a');
		var i;
		for (i = 0; i < filters.length; i++) {
			if (filters[i].getAttribute('data-filter')) {
				filters[i].onclick = function () {
					state.ui.filter = this.getAttribute('data-filter');
					state.page = 0;
					state.sinceRev = 0;
					resetSelection();
					markActiveFilter();
					saveUi();
					fetchTasks(true);
					return false;
				};
			}
		}

		var searchTimer = null;
		$('search').onkeyup = function () {
			if (searchTimer) { window.clearTimeout(searchTimer); }
			searchTimer = window.setTimeout(function () {
				state.ui.q = $('search').value;
				state.page = 0;
				state.sinceRev = 0;
				resetSelection();
				syncFilterControls();
				saveUi();
				fetchTasks(true);
			}, 300);
		};
		$('backend-filter').onchange = function () {
			state.ui.backend = this.value;
			state.page = 0;
			state.sinceRev = 0;
			resetSelection();
			syncFilterControls();
			saveUi();
			fetchTasks(true);
		};
		$('clear-filter').onclick = function () {
			state.ui.q = '';
			state.ui.backend = '';
			state.ui.filter = 'all';
			$('search').value = '';
			$('backend-filter').value = '';
			markActiveFilter();
			syncFilterControls();
			state.page = 0;
			state.sinceRev = 0;
			resetSelection();
			saveUi();
			fetchTasks(true);
			return false;
		};

		$('sel-all').onclick = function () {
			state.selectAll = this.checked;
			state.selected = {};
			render();
		};

		$('tasks-body').onclick = function (ev) {
			var target = ev.target || ev.srcElement;
			if (target.nodeName === 'BUTTON' && target.getAttribute('data-action')) {
				doAction(target.getAttribute('data-id'), target.getAttribute('data-action'));
				return;
			}
			if (target.nodeName === 'INPUT') { return; }
			var tr = target;
			while (tr && tr.nodeName !== 'TR') { tr = tr.parentNode; }
			if (tr && tr.getAttribute('data-id')) {
				window.location.hash = '/task/' + tr.getAttribute('data-id');
			}
		};

		$('tasks-body').onchange = function (ev) {
			var target = ev.target || ev.srcElement;
			if (target.nodeName === 'INPUT' && target.getAttribute('data-id')) {
				var id = target.getAttribute('data-id');
				if (target.checked) {
					state.selected[id] = true;
				} else {
					delete state.selected[id];
					state.selectAll = false;
					$('sel-all').checked = false;
				}
				renderBatch();
			}
		};

		var bulkBtns = $('batch').getElementsByTagName('button');
		for (i = 0; i < bulkBtns.length; i++) {
			bulkBtns[i].onclick = function () {
				doBulk(this.getAttribute('data-bulk'));
			};
		}

		var sortHeads = $('tasks').getElementsByTagName('th');
		for (i = 0; i < sortHeads.length; i++) {
			if (sortHeads[i].getAttribute('data-sort')) {
				sortHeads[i].onclick = function () {
					var key = this.getAttribute('data-sort');
					if (state.ui.sort === key) {
						state.ui.order = state.ui.order === 'asc' ? 'desc' : 'asc';
					} else {
						state.ui.sort = key;
						state.ui.order = 'asc';
					}
					state.page = 0;
					state.sinceRev = 0;
					saveUi();
					fetchTasks(true);
				};
			}
		}

		$('toggle-view').onclick = function () {
			state.ui.view_mode = state.ui.view_mode === 'detailed' ? 'simple' : 'detailed';
			applyTheme();
			saveUi();
			render();
			return false;
		};

		$('toggle-settings').onclick = function () {
			var s = $('settings');
			s.className = s.className.indexOf('hidden') >= 0 ? 'panel' : 'panel hidden';
			if (s.className.indexOf('hidden') < 0) { loadConfig(); }
			return false;
		};

		$('config-form').onsubmit = function (ev) {
			if (ev && ev.preventDefault) { ev.preventDefault(); }
			var body = enc({
				backend: $('cfg-backend').value,
				download_dir: $('cfg-dir').value,
				max_concurrent: $('cfg-conc').value,
				global_max_speed: $('cfg-speed').value,
				ui_poll_default: $('cfg-poll').value,
				aria2_path: $('cfg-aria-path').value,
				split: $('cfg-split').value,
				max_connection_per_server: $('cfg-conns').value,
				min_split_size: $('cfg-minsplit').value,
				discard_partial: $('cfg-discard').checked ? 'true' : 'false',
				auto_retry: $('cfg-autoretry').checked ? 'true' : 'false',
				retry_max: $('cfg-retrymax').value,
				retry_wait: $('cfg-retrywait').value,
				ytdlp_path: $('cfg-ytdlp-path').value,
				ytdlp_format: $('cfg-ytdlp-format').value,
				ytdlp_cookies: $('cfg-ytdlp-cookies').value,
				ytdlp_extra_args: $('cfg-ytdlp-extra').value,
				ytdlp_playlist: $('cfg-ytdlp-playlist').checked ? 'true' : 'false',
				ytdlp_external: $('cfg-ytdlp-external').value
			});
			xhr('POST', API + 'config', body, function (status, data, raw) {
				if (status === 200 && data && data.ok) {
					var d = data.data;
					var msg = '已应用: ' + d.applied.join(', ');
					if (d.restart_required && d.restart_required.length) {
						msg += '；需重启: ' + d.restart_required.join(', ');
					}
					showConfigMsg(msg, false);
				} else {
					showConfigMsg(taskErrorText(status, data, raw), true);
				}
			}, { label: '保存配置' });
			return false;
		};

		$('ui-save').onclick = function () {
			state.ui.theme = $('ui-theme').value;
			var p = parseInt($('ui-poll').value, 10);
			if (p >= 250) { state.ui.poll_ms = p; }
			state.ui.confirm_delete = $('ui-confirm').checked;
			state.token = $('ui-token').value;
			var tokenOk = saveToken(state.token);
			var cols = [];
			if ($('col-size').checked) { cols.push('size'); }
			if ($('col-speed').checked) { cols.push('speed'); }
			if ($('col-eta').checked) { cols.push('eta'); }
			if ($('col-status').checked) { cols.push('status'); }
			if ($('col-actions').checked) { cols.push('actions'); }
			state.ui.columns = cols;
			applyTheme();
			setPoll();
			renderStats();
			saveUiNow(function (allOk, serverOk, localOk, status, data, raw) {
				if (!tokenOk) {
					showMsg('页面设置已保存，但 token 无法写入本地存储', true);
				} else if (serverOk) {
					showMsg('页面设置已保存' + (localOk ? '' : '（本地存储不可用，已存服务端）'), false);
				} else {
					showMsg('保存失败: ' + taskErrorText(status, data, raw), true);
				}
			});
		};

		$('ui-reset').onclick = function () {
			try { window.localStorage.removeItem('anget.ui'); } catch (e) {}
			state.ui = loadUi();
			applyTheme();
			$('search').value = state.ui.q || '';
			$('backend-filter').value = state.ui.backend || '';
			markActiveFilter();
			syncFilterControls();
			setPoll();
			fillUiForm();
			renderStats();
			saveUiNow(function (allOk, serverOk, localOk, status, data, raw) {
				if (serverOk) {
					showMsg('已恢复默认设置', false);
				} else {
					showMsg('恢复默认失败: ' + taskErrorText(status, data, raw), true);
				}
			});
		};

		$('ui-export').onclick = function () {
			$('ui-transfer').value = uiJson();
			showMsg('设置已导出到文本框', false);
		};

		$('ui-import').onclick = function () {
			var text = $('ui-transfer').value;
			var saved;
			try {
				saved = JSON.parse(text);
			} catch (e) {
				showMsg('导入失败: 不是合法 JSON', true);
				return;
			}
			var k;
			for (k in saved) {
				if (saved.hasOwnProperty(k)) { state.ui[k] = saved[k]; }
			}
			applyTheme();
			fillUiForm();
			setPoll();
			render();
			saveUiNow(function (allOk, serverOk, localOk, status, data, raw) {
				if (serverOk) {
					showMsg('导入成功', false);
				} else {
					showMsg('导入保存失败: ' + taskErrorText(status, data, raw), true);
				}
			});
		};

		$('prev-page').onclick = function () {
			if (state.page > 0) { state.page--; state.sinceRev = 0; resetSelection(); fetchTasks(true); }
			return false;
		};
		$('next-page').onclick = function () {
			state.page++;
			state.sinceRev = 0;
			resetSelection();
			fetchTasks(true);
			return false;
		};

		$('detail').onclick = function (ev) {
			var target = ev.target || ev.srcElement;
			if (target.getAttribute && target.getAttribute('data-limit-id')) {
				xhr('POST', API + 'tasks/' + encodeURIComponent(target.getAttribute('data-limit-id')) + '/update',
					enc({ max_speed: $('limit-input').value }), function (status, data, raw) {
						if (status === 200 && data && data.ok) {
							showMsg('限速已更新', false);
						} else {
							showMsg(taskErrorText(status, data, raw), true);
						}
					}, { label: '更新限速' });
				return false;
			}
			if (target.getAttribute && target.getAttribute('data-retry')) {
				doAction(target.getAttribute('data-retry'), 'retry');
				return false;
			}
			if (target.getAttribute && target.getAttribute('data-close')) {
				window.location.hash = '';
				hideDetail();
				return false;
			}
		};

		window.onhashchange = function () {
			var m = /^#\/task\/(.+)$/.exec(window.location.hash);
			if (m) {
				showDetail(decodeURIComponent(m[1]));
			} else {
				hideDetail();
			}
		};
	}

	function markActiveFilter() {
		var links = document.getElementsByTagName('a');
		var i;
		for (i = 0; i < links.length; i++) {
			if (links[i].getAttribute('data-filter')) {
				links[i].className = links[i].getAttribute('data-filter') === state.ui.filter ? 'filter active' : 'filter';
			}
		}
	}

	function syncFilterControls() {
		var active = state.ui.q !== '' || state.ui.backend !== '' || state.ui.filter !== 'all';
		$('clear-filter').className = active ? '' : 'hidden';
	}

	function loadServerUi() {
		xhr('GET', API + 'ui', null, function (status, data) {
			var saved = null;
			if (status === 200 && data && data.ok && data.data) {
				try { saved = JSON.parse(data.data); } catch (e) { saved = null; }
			}
			if (!saved) {
				applyServerPollDefault();
				return;
			}
			var k;
			for (k in saved) {
				if (saved.hasOwnProperty(k)) { state.ui[k] = saved[k]; }
			}
			saveUiLocal();
			applyTheme();
			fillUiForm();
			markActiveFilter();
			setPoll();
			render();
		}, { quiet: true });
	}

	function applyServerPollDefault() {		var saved = null;
		try { saved = window.localStorage.getItem('anget.ui'); } catch (e) { saved = null; }
		if (saved) { return; }
		xhr('GET', API + 'config', null, function (status, data) {
			if (status !== 200 || !data || !data.ok) { return; }
			if (data.data.ui_poll_default >= 250) {
				state.ui.poll_ms = data.data.ui_poll_default;
				setPoll();
				renderStats();
			}
		}, { quiet: true });
	}

	function fillUiForm() {		$('ui-theme').value = state.ui.theme;
		$('ui-poll').value = String(state.ui.poll_ms);
		$('ui-confirm').checked = state.ui.confirm_delete;
		$('ui-token').value = state.token;
		$('col-size').checked = state.ui.columns.indexOf('size') >= 0;
		$('col-speed').checked = state.ui.columns.indexOf('speed') >= 0;
		$('col-eta').checked = state.ui.columns.indexOf('eta') >= 0;
		$('col-status').checked = state.ui.columns.indexOf('status') >= 0;
		$('col-actions').checked = state.ui.columns.indexOf('actions') >= 0;
	}

	function init() {
		var tm = /[?&]token=([^&]+)/.exec(window.location.search);
		if (tm) {
			state.token = decodeURIComponent(tm[1]);
			saveToken(state.token);
		}
		// 首次访问的窄屏设备默认用简单视图（服务端/本地已有设置时不覆盖）。
		if (!hasSavedUi() && window.innerWidth < 760) {
			state.ui.view_mode = 'simple';
		}
		applyTheme();
		loadServerUi();
		updateStorageStatus();
		fillUiForm();
		markActiveFilter();
		$('search').value = state.ui.q || '';
		$('backend-filter').value = state.ui.backend || '';
		syncFilterControls();
		initEvents();
		setPoll();
		fetchTasks(true);
		var m = /^#\/task\/(.+)$/.exec(window.location.hash);
		if (m) { showDetail(decodeURIComponent(m[1])); }
	}

	if (document.readyState === 'loading') {
		document.addEventListener('DOMContentLoaded', init, false);
	} else {
		init();
	}
})();
