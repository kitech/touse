module anget

import os
import time

// YtdlpState accumulates output across the multiple streams of one task.
struct YtdlpState {
mut:
	files        []TaskFile
	seen         map[string]bool
	last_err     string
	base         i64
	stream_total i64
	last_done    i64
}

// ytdlp_run downloads one task with a yt-dlp child process.
fn ytdlp_run(mgr &TaskManager, id string, opts DownloadOptions) {
	mut t := mgr.get(id) or { return }
	if t.cancel_requested {
		mgr.mark_canceled(id)
		return
	}
	mgr.mark_running(id)
	t = mgr.get(id) or { return }
	mgr.set_resumable(id, true)
	url := t.urls[0]
	exe := os.find_abs_path_of_executable(opts.ytdlp_path) or {
		mgr.mark_error_ex(id, TaskError{
			code:      'ytdlp_missing'
			message:   'yt-dlp not found: ${opts.ytdlp_path}'
			backend:   'yt-dlp'
			url:       url
			at:        time.now().unix()
			retryable: false
		})
		return
	}
	mut args := [
		'--newline',
		'--no-color',
		'--no-warnings',
		'--progress-template',
		'download:anget-p %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s',
		'--print',
		'before_dl:anget-title:%(title)s',
		'--print',
		'after_move:anget-file:%(filepath)s',
		'-P',
		t.dir,
	]
	format := if t.format != '' { t.format } else { opts.ytdlp_format }
	if format != '' {
		args << '-f'
		args << format
	}
	mut out_tmpl := '%(title)s.%(ext)s'
	if t.out != '' {
		out_tmpl = safe_filename(t.out)
		if opts.ytdlp_playlist {
			out_tmpl = '${out_tmpl}-%(playlist_index)s.%(ext)s'
		}
	} else if opts.ytdlp_playlist {
		out_tmpl = '%(playlist_index)s-%(title)s.%(ext)s'
	}
	args << '-o'
	args << out_tmpl
	if opts.ytdlp_cookies != '' {
		args << '--cookies'
		args << opts.ytdlp_cookies
	}
	if !opts.ytdlp_playlist {
		args << '--no-playlist'
	}
	proxy := if t.proxy != '' { t.proxy } else { opts.proxy }
	if proxy != '' {
		args << '--proxy'
		args << proxy
	}
	if t.max_speed > 0 {
		args << '--limit-rate'
		args << t.max_speed.str()
	}
	if opts.ytdlp_external != '' {
		args << '--downloader'
		args << opts.ytdlp_external
		if opts.ytdlp_external_args != '' {
			args << '--downloader-args'
			args << '${opts.ytdlp_external}:${opts.ytdlp_external_args}'
		}
	}
	for extra in opts.ytdlp_extra_args.split(' ') {
		if extra != '' {
			args << extra
		}
	}
	args << url

	mut p := os.new_process(exe)
	p.set_args(args)
	p.set_redirect_stdio()
	p.use_pgroup = true
	p.run()
	if p.err != '' {
		mgr.mark_error_ex(id, TaskError{
			code:      'ytdlp_spawn_failed'
			message:   p.err
			backend:   'yt-dlp'
			url:       url
			at:        time.now().unix()
			retryable: false
		})
		return
	}

	mut st := YtdlpState{
		seen: map[string]bool{}
	}
	mut outbuf := ''
	mut errbuf := ''
	for p.is_alive() {
		mut got := false
		if chunk := p.pipe_read(.stdout) {
			got = true
			outbuf += chunk
			outbuf = ytdlp_lines(mgr, id, outbuf, mut st)
		}
		if echunk := p.pipe_read(.stderr) {
			got = true
			errbuf += echunk
			errbuf = ytdlp_err_lines(errbuf, mut st)
		}
		cur := mgr.get(id) or { break }
		if cur.cancel_requested || cur.pause_requested {
			ytdlp_stop(mut p)
			break
		}
		if !got {
			time.sleep(20 * time.millisecond)
		}
	}
	outbuf += p.stdout_slurp()
	errbuf += p.stderr_slurp()
	ytdlp_lines(mgr, id, outbuf + '\n', mut st)
	ytdlp_err_lines(errbuf + '\n', mut st)
	p.wait()
	code := p.code

	cur := mgr.get(id) or { return }
	if cur.cancel_requested {
		if opts.discard_partial {
			os.rm(os.join_path(cur.dir, cur.out + '.part')) or {}
		}
		mgr.mark_canceled(id)
		return
	}
	if cur.pause_requested {
		mgr.mark_paused(id)
		return
	}
	if code != 0 {
		mut ecode := 'ytdlp_exit_${code}'
		mut retryable := true
		if code == 2 {
			ecode = 'ytdlp_bad_options'
			retryable = false
		} else if code == 101 {
			ecode = 'canceled'
			retryable = false
		} else {
			ecode, retryable = ytdlp_classify(st.last_err)
		}
		msg := if st.last_err != '' { st.last_err } else { 'yt-dlp exited with ${code}' }
		mgr.append_log(id, 'yt-dlp: ${msg}')
		mgr.mark_error_ex(id, TaskError{
			code:      ecode
			message:   msg
			backend:   'yt-dlp'
			url:       url
			at:        time.now().unix()
			retryable: retryable
		})
		return
	}
	if st.files.len > 0 {
		mut sum_done := i64(0)
		mut sum_total := i64(0)
		for f in st.files {
			sum_done += f.done
			sum_total += f.total
		}
		mgr.set_files(id, st.files.clone())
		mgr.update_from_backend(id, sum_done, sum_total, 0)
	}
	mgr.append_log(id, 'yt-dlp: complete')
	mgr.mark_complete(id)
}

// ytdlp_stop terminates the whole process group, escalating to SIGKILL.
fn ytdlp_stop(mut p os.Process) {
	if !p.is_alive() {
		return
	}
	if C.kill(-p.pid, 15) != 0 {
		p.signal_term()
	}
	for _ in 0 .. 30 {
		if !p.is_alive() {
			return
		}
		time.sleep(100 * time.millisecond)
	}
	if C.kill(-p.pid, 9) != 0 {
		p.signal_kill()
	}
}

fn ytdlp_lines(mgr &TaskManager, id string, buf string, mut st YtdlpState) string {
	mut rest := buf
	for {
		nl := rest.index_u8(`\n`)
		if nl < 0 {
			return rest
		}
		line := rest[..nl].trim_right('\r')
		rest = rest[nl + 1..]
		ytdlp_handle_line(mgr, id, line, mut st)
	}
	return rest
}

fn ytdlp_err_lines(buf string, mut st YtdlpState) string {
	mut rest := buf
	for {
		nl := rest.index_u8(`\n`)
		if nl < 0 {
			return rest
		}
		line := rest[..nl].trim_right('\r')
		rest = rest[nl + 1..]
		if line.starts_with('ERROR:') {
			st.last_err = line[6..].trim_space()
		}
	}
	return rest
}

fn ytdlp_handle_line(mgr &TaskManager, id string, line string, mut st YtdlpState) {
	if line.starts_with('anget-p ') {
		parts := line[8..].split(' ')
		if parts.len >= 5 {
			done := ytdlp_num(parts[0])
			mut total := ytdlp_num(parts[1])
			if total <= 0 {
				total = ytdlp_num(parts[2])
			}
			if total > 0 {
				st.stream_total = total
			}
			overall := if st.stream_total > 0 { st.base + st.stream_total } else { i64(0) }
			mut cur_done := st.base + done
			if cur_done < st.last_done {
				cur_done = st.last_done
			}
			st.last_done = cur_done
			mgr.progress(id, cur_done, overall)
		}
		return
	}
	if line.starts_with('[download] Destination: ') {
		// 新流开始：把上一流的总量计入基数，避免进度倒退。
		if st.stream_total > 0 {
			st.base += st.stream_total
		}
		st.stream_total = 0
		mgr.set_phase(id, 'downloading')
		return
	}
	if line.contains('has already been downloaded') {
		path := line.all_after('[download] ').all_before(' has already been downloaded').trim_space()
		ytdlp_add_file(mgr, id, path, mut st)
		return
	}
	if line.starts_with('anget-title:') {
		mgr.set_meta(id, line[12..].replace('\r', ' ').replace('\n', ' '), '')
		return
	}
	if line.starts_with('anget-file:') {
		ytdlp_add_file(mgr, id, line[11..].trim_space(), mut st)
		return
	}
	if line.starts_with('[') && line.contains(']') {
		tag := line[1..].all_before(']')
		if tag in ['Merger', 'ExtractAudio', 'VideoConvertor', 'FixupM3u8', 'FixupM4a',
			'Metadata', 'EmbedThumbnail', 'MoveFiles'] {
			mgr.set_phase(id, 'postprocess')
		}
	}
}

fn ytdlp_add_file(mgr &TaskManager, id string, path string, mut st YtdlpState) {
	if path == '' || st.seen[path] {
		return
	}
	st.seen[path] = true
	size := if os.exists(path) { i64(os.file_size(path)) } else { i64(0) }
	st.files << TaskFile{
		index:    st.files.len + 1
		path:     path
		total:    size
		done:     size
		complete: true
	}
	mgr.set_files(id, st.files.clone())
	mgr.set_meta(id, '', path)
}

fn ytdlp_num(s string) i64 {
	if s == 'NA' || s == 'None' || s == '' {
		return 0
	}
	return s.i64()
}

// ytdlp_classify maps the last stderr error to a code and a retry decision.
fn ytdlp_classify(msg string) (string, bool) {
	low := msg.to_lower()
	if low.contains('ffmpeg') {
		return 'ytdlp_ffmpeg_missing', false
	}
	if low.contains('unsupported url') {
		return 'ytdlp_unsupported_url', false
	}
	if low.contains('sign in') || low.contains('private video') || low.contains('members-only') {
		return 'ytdlp_auth_required', false
	}
	if low.contains('requested format is not available') {
		return 'ytdlp_format_unavailable', false
	}
	if low.contains('http error 404') {
		return 'http_404', false
	}
	if low.contains('http error 429') || low.contains('http error 503')
		|| low.contains('name or service not known') || low.contains('temporary failure in name resolution') {
		return 'ytdlp_retryable', true
	}
	if low.contains('http error 403') {
		return 'http_403', true
	}
	return 'ytdlp_error', true
}
