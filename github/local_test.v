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

fn test_search_repositories_validation() {
	opts := github.default_search_repositories_opts()
	res := github.search_repositories_public('', &opts)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err() != ''
		assert !res.ok()
		res.freeit()
	}

	mut copts := github.default_client_options()
	copts.token = &char('dummy'.str)
	client := github.new_client_with_options(&copts)
	res2 := client.search_repositories('', &opts)
	assert !isnil(res2)
	if !isnil(res2) {
		assert res2.err() != ''
		res2.freeit()
	}
	client.free()
}

fn test_repo_releases_latest_public_validation() {
	res := github.repo_releases_latest_public('', '')
	assert !isnil(res)
	if !isnil(res) {
		assert res.err() != ''
		assert !res.ok()
		res.freeit()
	}
}

fn progress_probe(p &github.Progress, userdata voidptr) int {
	if isnil(userdata) && p.total < 0 {
		return 1
	}
	return 0
}

fn test_strip_prefix() {
	assert github.strip_prefix('&{"ok":true}') == '{"ok":true}'
	assert github.strip_prefix('{"ok":true}') == '{"ok":true}'
	assert github.strip_prefix('') == ''
	assert github.strip_prefix('&&x') == '&x'
}

fn test_search_opts_and_constants() {
	assert int(github.ItemListState.opened) == 0
	assert int(github.ItemListState.closed) == 1
	assert int(github.ItemListState.merged) == 2
	assert int(github.ItemListState.all) == 3
	assert int(github.ItemListOrder.desc) == 0
	assert int(github.ItemListOrder.asc) == 1
	assert int(github.IssueFilters.assigned) == 0
	assert int(github.IssueFilters.created) == 1
	assert int(github.IssueFilters.mentioned) == 2
	assert int(github.IssueFilters.subscribed) == 3
	assert int(github.IssueFilters.repos) == 4
	assert int(github.IssueFilters.all) == 5
	assert int(github.IssueSortOptions.created) == 0
	assert int(github.IssueSortOptions.updated) == 1
	assert int(github.IssueSortOptions.comments) == 2
	assert github.archive_tarball == 0
	assert github.archive_zipball == 1
	assert github.archive_ref_branch == 0
	assert github.archive_ref_tag == 1
	assert github.archive_ref_commit == 2
}

fn test_client_options_and_callbacks() {
	mut opts := github.default_client_options()
	opts.token = &char('dummy'.str)
	opts.user_agent = &char('local-test'.str)
	opts.verbose = 1
	opts.timeout = 30
	opts.proxy = &char('http://127.0.0.1:3128'.str)
	opts.no_proxy = &char('localhost'.str)
	opts.proxy_userpwd = &char('u:p'.str)
	client := github.new_client_with_options(&opts)
	client.set_verbose(true)
	client.set_timeout(10)
	client.set_proxy('socks5h://127.0.0.1:1080')
	client.set_no_proxy('localhost,127.0.0.1')
	client.set_proxy_userpwd('user:pass')
	client.set_progress_callback(progress_probe, unsafe { nil })
	client.clear_progress_callback()
	client.clear_proxy()
	client.free()

	p := github.Progress{
		total: 10
		current: 5
	}
	assert progress_probe(&p, unsafe { nil }) == 0

	empty := github.new_client('', '')
	empty.set_verbose(true)
	empty.set_timeout(5)
	empty.set_proxy('http://127.0.0.1:3128')
	empty.clear_proxy()
	empty.set_progress_callback(progress_probe, unsafe { nil })
	empty.clear_progress_callback()
	empty.free()
}

fn test_download_file_more_validation() {
	mut c_opts := github.default_client_options()
	c_opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&c_opts)

	dl_empty := github.new_download_opts('', false)
	res := client.download_to_file('https://api.github.com/x', &dl_empty)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err().contains('dest_path')
		assert !res.ok() && res.is_err()
		res.freeit()
	}

	dl := github.new_download_opts('/tmp/gh-local-test-no-file', false)
	res2 := client.download_to_file('http://api.github.com/x', &dl)
	assert !isnil(res2)
	if !isnil(res2) {
		assert res2.err().contains('api.github.com')
		assert res2.code() == 0
		assert res2.body_size() == 0
		assert res2.str() == ''
		res2.freeit()
	}

	res3 := client.download_to_file('https://example.com/x', &dl)
	assert !isnil(res3)
	if !isnil(res3) {
		assert res3.err().contains('api.github.com')
		res3.freeit()
	}
	client.free()
}

fn test_download_sink_more_validation() {
	mut c_opts := github.default_client_options()
	c_opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&c_opts)

	sink := github.Sink{}
	dl := github.new_download_opts('', false)
	res := client.download_to_sink('https://api.github.com/x', &sink, &dl)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err().contains('sink')
		res.freeit()
	}

	mut dl_long := github.new_download_opts('', false)
	dl_long.accept = 'x'.repeat(300)
	ok_sink := github.new_sink(sink_probe, unsafe { nil })
	res2 := client.download_to_sink('https://api.github.com/x', &ok_sink, &dl_long)
	assert !isnil(res2)
	if !isnil(res2) {
		assert res2.err().contains('accept header too long')
		res2.freeit()
	}
	client.free()
}

fn test_more_public_web_validation() {
	mut c_opts := github.default_client_options()
	c_opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&c_opts)

	res := client.repo_commit_patch_download_web('o', 'r', '', '/tmp/gh-local-test-web', false)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err() != ''
		res.freeit()
	}

	res2 := client.repo_compare_diff_download_web('o', 'r', '', 'head', false,
		'/tmp/gh-local-test-web', false)
	assert !isnil(res2)
	if !isnil(res2) {
		assert res2.err() != ''
		res2.freeit()
	}

	res3 := client.repo_pull_request_diff_download_web('o', 'r', 0, false,
		'/tmp/gh-local-test-web', false)
	assert !isnil(res3)
	if !isnil(res3) {
		assert res3.err() != ''
		res3.freeit()
	}

	res4 := client.repo_commit_patch_download_web('o', 'r', 'abc', '', false)
	assert !isnil(res4)
	if !isnil(res4) {
		assert res4.err().contains('dest_path')
		res4.freeit()
	}
	client.free()
}

fn test_api_download_validation() {
	mut c_opts := github.default_client_options()
	c_opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&c_opts)

	res := client.repo_release_asset_download('o', 'r', 1, '', false)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err().contains('dest_path')
		res.freeit()
	}

	res2 := client.repo_archive_download('o', 'r', 'main', github.archive_zipball, '', false)
	assert !isnil(res2)
	if !isnil(res2) {
		assert res2.err().contains('dest_path')
		res2.freeit()
	}

	res3 := client.repo_git_blob_download('o', 'r', 'sha', '', false)
	assert !isnil(res3)
	if !isnil(res3) {
		assert res3.err().contains('dest_path')
		res3.freeit()
	}

	res4 := client.repo_commit_diff_download('o', 'r', 'main', '', false)
	assert !isnil(res4)
	if !isnil(res4) {
		assert res4.err().contains('dest_path')
		res4.freeit()
	}

	res5 := client.repo_commit_patch_download('o', 'r', 'main', '', false)
	assert !isnil(res5)
	if !isnil(res5) {
		assert res5.err().contains('dest_path')
		res5.freeit()
	}

	res6 := client.repo_contents_download('o', 'r', 'path', 'main', '', false)
	assert !isnil(res6)
	if !isnil(res6) {
		assert res6.err().contains('dest_path')
		res6.freeit()
	}
	client.free()
}

fn test_upload_validation() {
	mut c_opts := github.default_client_options()
	c_opts.token = &char('dummy'.str)
	client := github.new_client_with_options(&c_opts)
	up := github.new_upload_opts(1)
	res := client.repo_release_asset_upload_ex('https://uploads.github.com/repos/o/r/releases/1/assets',
		'a.txt', '', '/tmp/gh-local-test-no-such-file', &up)
	assert !isnil(res)
	if !isnil(res) {
		assert res.err().contains('cannot read file')
		res.freeit()
	}

	res2 := client.repo_git_blob_create_from_file('o', 'r',
		'/tmp/gh-local-test-no-such-file', &up)
	assert !isnil(res2)
	if !isnil(res2) {
		assert res2.err().contains('cannot read file')
		res2.freeit()
	}
	client.free()
}

fn test_opts_boundaries() {
	up0 := github.new_upload_opts(0)
	assert up0.retry.max_attempts == 0
	up_neg := github.new_upload_opts(-1)
	assert up_neg.retry.max_attempts == -1
	dl := github.new_download_opts('', false)
	assert dl.dest_path == ''
	assert dl.accept == ''
	assert dl.resume == 0
}
