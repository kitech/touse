import github

fn sink_probe(userdata voidptr, data &char, len usize) int {
	mut cap := unsafe { &SinkCapture(userdata) }
	cap.calls++
	cap.len += int(len)
	if cap.fail {
		return 1
	}
	return 0
}

struct SinkCapture {
mut:
	calls int
	len   int
	fail  bool
}

fn test_new_download_opts() {
	opts := github.new_download_opts('/tmp/x', true)
	assert opts.dest_path == '/tmp/x'
	assert opts.accept == ''
	assert opts.resume == 1
	assert opts.retry.max_attempts == 0

	opts2 := github.new_download_opts('/tmp/y', false)
	assert opts2.resume == 0
}

fn test_new_upload_opts() {
	opts := github.new_upload_opts(3)
	assert opts.retry.max_attempts == 3
}

fn test_default_client_options() {
	opts := github.default_client_options()
	assert isnil(opts.token)
	assert isnil(opts.user_agent)
	assert isnil(opts.proxy)
	assert isnil(opts.no_proxy)
	assert isnil(opts.proxy_userpwd)
	assert opts.verbose == 0
	assert opts.timeout == 0
}

fn test_new_sink_callback() {
	mut cap := SinkCapture{}
	sink := github.new_sink(sink_probe, voidptr(&cap))
	assert sink.userdata == voidptr(&cap)
	assert !isnil(sink.write)
	assert sink.write(voidptr(&cap), &char('abc'.str), 3) == 0
	assert cap.calls == 1
	assert cap.len == 3

	cap.fail = true
	assert sink.write(voidptr(&cap), &char('x'.str), 1) == 1
}

fn test_opts_structs() {
	dl := github.DownloadOpts{
		dest_path: '/tmp/x'
		accept: 'application/octet-stream'
		resume: 1
		retry: github.RetryOpts{
			max_attempts: 4
			base_delay_ms: 100
			max_delay_ms: 1000
		}
	}
	assert dl.dest_path == '/tmp/x'
	assert dl.accept == 'application/octet-stream'
	assert dl.resume == 1
	assert dl.retry.max_attempts == 4
	assert dl.retry.base_delay_ms == 100
	assert dl.retry.max_delay_ms == 1000

	up := github.UploadOpts{
		retry: github.RetryOpts{
			max_attempts: 2
		}
	}
	assert up.retry.max_attempts == 2
}

fn test_progress_fields() {
	p := github.Progress{
		total: 100
		current: 40
		offset: 10
		direction: 0
		total_known: 1
		attempt: 2
		max_attempts: 3
	}
	assert p.total == 100
	assert p.current == 40
	assert p.offset == 10
	assert p.direction == 0
	assert p.total_known == 1
	assert p.attempt == 2
	assert p.max_attempts == 3
}

fn test_client_setters() {
	mut opts := github.default_client_options()
	opts.token = &char('dummy'.str)
	opts.user_agent = &char('local-test'.str)
	opts.timeout = 5
	client := github.new_client_with_options(&opts)

	client.set_verbose(true)
	client.set_timeout(10)
	client.set_proxy('http://127.0.0.1:3128')
	client.set_no_proxy('localhost')
	client.set_proxy_userpwd('u:p')
	client.clear_proxy()
	client.clear_progress_callback()
	client.free()
}

fn test_download_to_sink_validation() {
	mut opts := github.default_client_options()
	opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&opts)

	sink := github.new_sink(sink_probe, unsafe { nil })
	dl := github.new_download_opts('', false)
	res := client.download_to_sink('https://example.com/x', &sink, &dl)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err() != ''
		assert !res.ok()
		res.freeit()
	}

	client.free()
}

fn test_download_to_file_validation() {
	mut opts := github.default_client_options()
	opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&opts)

	dl := github.new_download_opts('/tmp/gh-local-test-should-not-exist', false)
	res := client.download_to_file('https://example.com/x', &dl)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err() != ''
		res.freeit()
	}

	client.free()
}

fn test_response_methods_on_error() {
	mut opts := github.default_client_options()
	opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&opts)

	sink := github.new_sink(sink_probe, unsafe { nil })
	dl := github.new_download_opts('', false)
	res := client.download_to_sink('https://example.com/x', &sink, &dl)
	assert !isnil(res)
	if !isnil(res) {
		assert !res.ok()
		assert res.is_err()
		assert res.code() == 0
		assert res.body_size() == 0
		assert res.err() != ''
		assert res.str() == ''
		assert res.resumed_from() == 0
		assert res.bytes_written() == 0
		assert !res.aborted()
		assert res.retry_after() == 0
		res.freeit()
	}

	client.free()
}

fn test_public_download_validation() {
	mut opts := github.default_client_options()
	opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&opts)

	dl := github.new_download_opts('/tmp/gh-public-web-test', false)
	res := client.download_public('http://example.com/x', &dl)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err() != ''
		res.freeit()
	}

	res2 := client.repo_archive_download_web('o', 'r', '',
		github.archive_ref_branch, github.archive_zipball,
		'/tmp/gh-public-web-test', false)
	assert !isnil(res2)
	if !isnil(res2) {
		assert res2.err() != ''
		res2.freeit()
	}

	res3 := client.repo_contents_download_web('o', 'r', 'p', '',
		'/tmp/gh-public-web-test', false)
	assert !isnil(res3)
	if !isnil(res3) {
		assert res3.err() != ''
		res3.freeit()
	}

	res4 := client.repo_release_asset_download_web('o', 'r', 'v1', '',
		'/tmp/gh-public-web-test', false)
	assert !isnil(res4)
	if !isnil(res4) {
		assert res4.err() != ''
		res4.freeit()
	}

	res5 := client.repo_commit_diff_download_web('o', 'r', '',
		'/tmp/gh-public-web-test', false)
	assert !isnil(res5)
	if !isnil(res5) {
		assert res5.err() != ''
		res5.freeit()
	}

	client.free()
}
