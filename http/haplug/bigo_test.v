module haplug

fn test_bing_hosts() {
	assert bigo_engine_host('bing') == 'www.bing.com'
	assert bigo_host_allowed('bing', 'www2.bing.com')
	assert bigo_host_allowed('bing', 'www.bing.com')
	assert !bigo_host_allowed('bing', 'cn.bing.com')
	urls := bigo_bing_urls('vlang', true)
	assert urls.len == 2
	assert urls[0].starts_with('https://www.bing.com/')
	assert urls[1].starts_with('https://www2.bing.com/')
	assert urls[0].contains('format=rss')
	assert urls[0].contains('ensearch=1')
	assert urls[0].contains('mkt=en-US')
	assert urls[0].contains('adlt=off')
	html_urls := bigo_bing_urls('vlang', false)
	assert html_urls[0].contains('form=QBRE')
	assert html_urls[1].contains('form=QBRE')
	assert bigo_bing_netsurf_user_agent.contains('NetSurf')
}

fn test_bing_decode_url() {
	assert bigo_bing_decode_url('https://www.bing.com/ck/a?!&&u=a1aHR0cHM6Ly92bGFuZy5pby8') == 'https://vlang.io/'
	assert bigo_bing_decode_url('https://example.com/x') == 'https://example.com/x'
	assert bigo_bing_decode_url('https://www.bing.com/ck/a?u=bad') == 'https://www.bing.com/ck/a?u=bad'
}

fn test_bing_should_js_retry() {
	assert bigo_bing_should_js_retry('<div class="b_no">There are no results</div>', 0)
	assert bigo_bing_should_js_retry('<html><body>thin page</body></html>', 0)
	assert !bigo_bing_should_js_retry('', 0)
	assert !bigo_bing_should_js_retry('<li class="b_algo">x</li>', 1)
	assert !bigo_bing_should_js_retry('challenge/verify', 0)
}

fn test_google_basic_url() {
	url := bigo_engine_url('google', 'vlang', false)
	assert url.contains('gbv=1')
	assert url.contains('num=10')
}

fn test_serper_request_body() {
	assert bigo_serper_request_body('vlang') == '{"q":"vlang"}'
}

fn test_serpapi_search_url() {
	u := bigo_serpapi_search_url('yandex', 'vlang', 'K')
	assert u.starts_with('https://serpapi.com/search.json?')
	assert u.contains('engine=yandex')
	assert u.contains('q=vlang')
	assert u.contains('api_key=K')
}

fn test_serper_parse() {
	body := '{"organic":[{"title":"T1","link":"https://a.example/","snippet":"S1"},{"title":"T2","link":"https://b.example/","snippet":""}]}'
	rs := bigo_parse_serper(body) or { panic(err) }
	assert rs.len == 2
	assert rs[0].title == 'T1'
	assert rs[0].url == 'https://a.example/'
	assert rs[0].snippet == 'S1'
	assert rs[1].url == 'https://b.example/'
}

fn test_serpapi_parse() {
	body := '{"organic_results":[{"title":"T1","link":"https://a.example/","snippet":"S1"}]}'
	rs := bigo_parse_serpapi(body) or { panic(err) }
	assert rs.len == 1
	assert rs[0].url == 'https://a.example/'
}

fn test_serp_errors() {
	assert (bigo_parse_serper('{"message":"Unauthorized"}') or { []BigoResult{} }).len == 0
	assert (bigo_parse_serpapi('{"error":"Invalid API key"}') or { []BigoResult{} }).len == 0
}

fn test_google_enablejs() {
	body := '<html><noscript><a href="/httpservice/retry/enablejs">here</a></noscript><a href="https://support.google.com/websearch">feedback</a></html>'
	assert bigo_block_reason('google', body) == 'google requires JavaScript'
	assert !bigo_google_has_container(body)
}

fn test_bing_no_results() {
	assert bigo_bing_no_results('<div class="b_no">There are no results</div>')
	assert !bigo_bing_no_results('<li class="b_algo">x</li>')
	assert !bigo_bing_no_results('<li class="b_algo">x</li>There are no results')
}

fn test_bing_challenge() {
	assert bigo_bing_challenge('<script>"verifyEndpoint": "https://www.bing.com/challenge/verify"</script>')
	assert bigo_bing_challenge('<div>captchaSuccessPostMessage</div>')
	assert !bigo_bing_challenge('<li class="b_algo">x</li>')
}

fn test_query() {
	q := bigo_parse_query('q=vlang&engine=bing&engine=duckduckgo&mode=selected')
	assert q.q == 'vlang'
	assert q.engines == ['bing', 'ddg']
	assert !q.all
}

fn test_cookie_jar() {
	j := new_cookie_jar()
	j.seed('bing.com', 'ENSEARCH', 'BENVER=1')
	assert j.header('www2.bing.com') == 'ENSEARCH=BENVER=1'
	j.update('www2.bing.com', ['Set-Cookie: _EDGE_S=ui=en-us; domain=.bing.com; path=/'])
	assert j.header('www2.bing.com').contains('_EDGE_S=ui=en-us')
	j.update('www2.bing.com', ['Set-Cookie: _EDGE_S=; Max-Age=0; domain=.bing.com'])
	assert !j.header('www2.bing.com').contains('_EDGE_S')
}

fn test_proxy() {
	validate_proxy('http://127.0.0.1:10809') or { assert false }
	validate_proxy('socks5h://127.0.0.1:1080') or { assert false }
	if _ := validate_proxy('ftp://127.0.0.1:1') {
		assert false
	}
	assert mask_proxy('http://u:p@127.0.0.1:1') == 'http://***@127.0.0.1:1'
}

fn test_bing_rss() {
	body := '<?xml version="1.0"?><rss><channel><item><title>A &amp; B</title><link>https://example.com/a</link><description>&lt;b&gt;hi&lt;/b&gt;</description></item></channel></rss>'
	rs := bigo_parse_bing_rss(body) or { panic(err) }
	assert rs.len == 1
	assert rs[0].title == 'A & B'
	assert rs[0].url == 'https://example.com/a'
	assert rs[0].snippet == 'hi'
}

fn test_html_bing() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	body := '<html><body><li class="b_algo"><h2><a href="https://example.com/x">Title</a></h2><p>Snippet</p></li></body></html>'
	rs := bigo_parse_bing_html(body, state) or { panic(err) }
	assert rs.len == 1
	assert rs[0].url == 'https://example.com/x'
	assert rs[0].title == 'Title'
}

fn test_bing_redirect_link() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	body := '<li class="b_algo"><h2><a href="https://www.bing.com/ck/a?!&amp;&amp;u=a1abc">Title</a></h2><cite>example.com</cite><p>Snippet</p></li>'
	rs := bigo_parse_bing_html(body, state) or { panic(err) }
	assert rs.len == 1
	assert rs[0].url.contains('www.bing.com/ck/a')
	assert rs[0].source == 'example.com'
}

fn test_bing_results_fallback() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	body := '<ol id="b_results"><li class="renamed-block"><h2><a href="https://www.bing.com/ck/a?!&amp;&amp;u=a1abc">Fallback Title</a></h2><cite>fallback.example</cite><p>Fallback Snippet</p></li></ol>'
	rs := bigo_parse_bing_html(body, state) or { panic(err) }
	assert rs.len == 1
	assert rs[0].title == 'Fallback Title'
	assert rs[0].source == 'fallback.example'
}

fn test_google_container() {
	assert bigo_google_has_container('<div id="rso"><div class="g">x</div></div>')
	assert bigo_google_has_container('<div id="search">x</div>')
}

fn test_google_sorry() {
	assert bigo_google_sorry('https://www.google.com/sorry/index?continue=x')
	assert bigo_google_sorry('Our systems have detected unusual traffic')
	assert !bigo_google_sorry('<div id="rso">results</div>')
}

fn test_format_bytes() {
	assert bigo_format_bytes(0) == '0 B'
	assert bigo_format_bytes(1023) == '1023 B'
	assert bigo_format_bytes(1024) == '1.0 KB'
	assert bigo_format_bytes(1024 * 1024) == '1.0 MB'
}

fn test_brave_engine() {
	assert bigo_engine_host('brave') == 'search.brave.com'
	assert bigo_host_allowed('brave', 'search.brave.com')
	assert !bigo_host_allowed('brave', 'www.brave.com')
	assert bigo_engine_url('brave', 'vlang', false).contains('source=web')
	assert bigo_normalize_engine('br') == 'brave'
}

fn test_brave_html() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	body := '<div class="snippet" data-type="web"><a href="/go/v1/abc"><div class="title search-snippet-title">Title</div><cite class="snippet-url">https://example.com</cite></a><div class="generic-snippet"><div class="content">Snippet</div></div></div>'
	rs := bigo_parse_brave_html(body, state) or { panic(err) }
	assert rs.len == 1
	assert rs[0].title == 'Title'
	assert rs[0].url == 'https://search.brave.com/go/v1/abc'
	assert rs[0].source == 'https://example.com'
	assert rs[0].snippet.contains('Snippet')
}

fn test_google_js_qjs() {
	body := '<html><body><script>document.cookie="SG_SS=test; path=/"; location.replace("/search?q=x&sei=1");</script></body></html>'
	r := bigo_google_js_solve(body, 'https://www.google.com/search?q=x')
	assert r.ok
	assert r.sg_ss == 'test'
	assert r.redirect.contains('/search?q=x')
}

fn test_fp_urls_batch() {
	assert bigo_fp_urls.len == 3
	assert bigo_fp_urls[0] == 'https://tls.peet.ws/api/all'
	assert 'https://tls.browserleaks.com/json' in bigo_fp_urls
	assert 'https://tls.peet.ws/api/clean' in bigo_fp_urls
	for url in bigo_fp_urls {
		assert url.starts_with('https://')
		assert bigo_url_host(url) != ''
	}
}

fn test_fp_ja4_parse() {
	j := bigo_fp_parse_ja4('t13d1516h2_8daaf6152771_d8a2da3f94cd') or { panic(err) }
	assert j.version == '13'
	assert j.sni
	assert j.ciphers == 15
	assert j.exts == 16
	assert j.alpn == 'h2'
	assert j.cipher_hash == '8daaf6152771'
	bad := bigo_fp_parse_ja4('curl') or { BigoFpJa4{} }
	assert bad.version == ''
}

fn test_fp_score_chrome() {
	mut row := BigoFpResult{
		ja4: 't13d1516h2_8daaf6152771_d8a2da3f94cd'
		akamai: '1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p'
		http_ver: 'h2'
		user_agent: bigo_user_agent
	}
	bigo_fp_score_row(mut row)
	assert row.tls_score == 55
	assert row.h2_score == 25
	assert row.header_score == 20
	assert row.score == 100
	row.verdict = bigo_fp_verdict(row.ja4, row.user_agent, row.http_ver, row.score)
	assert row.verdict == 'match'
}

fn test_fp_score_curlv() {
	mut row := BigoFpResult{
		ja4: 't13d2712h2_b4f9224df7c1_cbb9361b6bf9'
		akamai: '1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p'
		http_ver: 'h2'
		user_agent: bigo_user_agent
	}
	bigo_fp_score_row(mut row)
	assert row.tls_score == 5
	assert row.h2_score == 25
	assert row.header_score == 20
	assert row.score == 50
	row.verdict = bigo_fp_verdict(row.ja4, row.user_agent, row.http_ver, row.score)
	assert row.verdict == 'wire-only'
}

fn test_fp_score_missing_layers() {
	mut row := BigoFpResult{
		ja4: 't13d1516h2_8daaf6152771_d8a2da3f94cd'
		akamai: '1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p'
	}
	bigo_fp_score_row(mut row)
	assert row.header_max == 0
	assert row.score == 100
}

fn test_fp_verdict_bands() {
	assert bigo_fp_verdict('t13d3013h2_1d37bd780c83_6d4fccf7b2ef', 'curl/8.24.0', 'h2', 50) == 'mismatch'
	assert bigo_fp_verdict('t13d3013h2_1d37bd780c83_6d4fccf7b2ef', bigo_user_agent, 'http/1.1', 50) == 'mismatch'
	assert bigo_fp_verdict('', bigo_user_agent, 'h2', 50) == 'unknown'
	assert bigo_fp_verdict('t13d1516h2_8daaf6152771_d8a2da3f94cd', bigo_user_agent, 'h2', 30) == 'mismatch'
}

fn test_fp_aggregate() {
	assert bigo_fp_aggregate([]) == 'unknown'
	assert bigo_fp_aggregate([
		BigoFpResult{ verdict: 'unknown' }
		BigoFpResult{ verdict: 'wire-only' }
	]) == 'wire-only'
	assert bigo_fp_aggregate([
		BigoFpResult{ verdict: 'wire-only' }
		BigoFpResult{ verdict: 'match' }
	]) == 'match'
	assert bigo_fp_aggregate([
		BigoFpResult{ verdict: 'wire-only' }
		BigoFpResult{ verdict: 'mismatch' }
	]) == 'mismatch'
}

fn test_fp_parse_flat_and_nested() {
	flat := '{"user_agent":"${bigo_user_agent}","ja4":"t13d1516h2_8daaf6152771_d8a2da3f94cd","ja3_hash":"b330","akamai_text":"1:65536;2:0;4:6291456;6:262144 | 15663105 | 0 | m,a,s,p","ip":"1.2.3.4:9858"}'
	row := bigo_fp_parse_row('https://example.test/flat', flat) or { panic(err) }
	assert row.akamai == '1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p'
	assert row.ip == '1.2.3.4'
	assert row.score == 100
	assert row.verdict == 'match'
	nested := '{"user_agent":"${bigo_user_agent}","http_version":"h2","ip":"[2001:db8::1]:443","tls":{"ja3_hash":"abc","ja4":"t13d2712h2_b4f9224df7c1_cbb9361b6bf9"},"http2":{"akamai_fingerprint":"1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p"}}'
	row2 := bigo_fp_parse_row('https://example.test/nested', nested) or { panic(err) }
	assert row2.ja4 == 't13d2712h2_b4f9224df7c1_cbb9361b6bf9'
	assert row2.akamai == '1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p'
	assert row2.ip == '2001:db8::1'
	assert row2.score == 50
	assert row2.verdict == 'wire-only'
}

fn test_fp_report_text() {
	report := BigoFpReport{
		verdict: 'wire-only'
		score: 50
		scored: 1
		endpoints: [
			BigoFpResult{
				url: 'https://example.test/a'
				verdict: 'wire-only'
				score: 50
				ja4: 't13d2712h2_b4f9224df7c1_cbb9361b6bf9'
				tls_score: 5
				tls_max: 55
				h2_score: 25
				h2_max: 25
				header_score: 20
				header_max: 20
				elapsed_ms: 12
				bytes: 2048
			},
		]
		elapsed_ms: 12
		bytes: 2048
	}
	text := bigo_fp_report_text(report)
	assert text.contains('browser match 50%')
	assert text.contains('[wire-only 50%]')
	assert text.contains('layers   tls 5/55')
	assert text.contains('2.0 KB')
}

fn test_github_engine() {
	assert bigo_engine_host('github') == 'github.com'
	assert bigo_engine_label('github') == 'GitHub'
	assert bigo_host_allowed('github', 'github.com')
	assert !bigo_host_allowed('github', 'api.github.com')
	url := bigo_engine_url('github', 'vlang', false)
	assert url.starts_with('https://github.com/search?q=vlang')
	assert url.contains('type=repositories')
	assert bigo_normalize_engine('gh') == 'github'
	assert bigo_normalize_engine('GitHub') == 'github'
}

fn test_github_api_fallback() {
	assert bigo_github_api_fallback(429)
	assert bigo_github_api_fallback(403)
	assert bigo_github_api_fallback(500)
	assert bigo_github_api_fallback(301)
	assert !bigo_github_api_fallback(200)
}

fn test_github_parse_api() {
	body := '{"total_count":2,"items":[{"full_name":"vlang/v","html_url":"https://github.com/vlang/v","description":"Simple, fast, safe"},{"full_name":"vlang/vscode-vlang","html_url":"","description":""}]}'
	rs := bigo_parse_github_api(body) or { panic(err) }
	assert rs.len == 2
	assert rs[0].title == 'vlang/v'
	assert rs[0].url == 'https://github.com/vlang/v'
	assert rs[0].snippet == 'Simple, fast, safe'
	assert rs[0].source == 'github.com'
	assert rs[1].url == 'https://github.com/vlang/vscode-vlang'
}

fn test_github_parse_embedded() {
	text := '{"payload":{"blackbirdSearchRoute":{"results":[{"hl_name":"vlang/vscode-<em>vlang</em>","hl_trunc_description":"V <em>language</em> extension","repo":{"repository":{"name":"vscode-vlang","owner_login":"vlang"}}}]}}}'
	rs := bigo_parse_github_embedded(text) or { panic(err) }
	assert rs.len == 1
	assert rs[0].title == 'vlang/vscode-vlang'
	assert rs[0].url == 'https://github.com/vlang/vscode-vlang'
	assert rs[0].snippet == 'V language extension'
}

fn test_github_extract_embedded() {
	body := '<div><script type="application/json" data-target="react-app.embeddedData">{"payload":{"blackbirdSearchRoute":{"results":[]}}}</script></div>'
	text := bigo_github_extract_embedded(body) or { panic('embedded json not found') }
	assert text.starts_with('{"payload"')
	assert (bigo_github_extract_embedded('<html></html>') or { '' }) == ''
}

fn test_github_parse_web_prefers_embedded() {
	state := new_bigo_html_state()
	body := '<script data-target="react-app.embeddedData">{"payload":{"blackbirdSearchRoute":{"results":[{"hl_name":"vlang/v","hl_trunc_description":"desc","repo":{"repository":{"name":"v","owner_login":"vlang"}}}]}}}</script>'
	rs := bigo_parse_github_web(body, state) or { panic(err) }
	assert rs.len == 1
	assert rs[0].url == 'https://github.com/vlang/v'
}

fn test_github_parse_html() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	body := '<div data-testid="results-list"><h3><div class="search-title title__x"><a href="/vlang/vscode-vlang">vlang/vscode-<em>vlang</em></a></div></h3></div>'
	rs := bigo_parse_github_html(body, state) or { panic(err) }
	assert rs.len == 1
	assert rs[0].title == 'vlang/vscode-vlang'
	assert rs[0].url == 'https://github.com/vlang/vscode-vlang'
}

fn test_retry_after() {
	assert bigo_retry_after(['Retry-After: 3'], 2) == 3
	assert bigo_retry_after(['retry-after: 99'], 2) == 5
	assert bigo_retry_after(['X-RateLimit-Reset: 1700000000'], 2) == 5
	assert bigo_retry_after([], 2) == 2
	assert bigo_retry_after(['Retry-After: x'], 1) == 1
}

fn test_mode_none() {
	q := bigo_parse_query('q=vlang&mode=none')
	assert q.none
	assert bigo_selected_engines(q).len == 0
	qa := bigo_parse_query('q=vlang&mode=all')
	assert qa.all
	assert bigo_selected_engines(qa).len == bigo_engine_ids().len
}

fn test_page_inlines_script() {
	page := bigo_render_page(BigoQuery{}, [], '')
	assert page.contains('bigoDetect')
	assert !page.contains('/bigo/static/bigo.js')
	assert bigo_html.contains('[js:off]')
}

fn test_ddg_lite_engine() {
	assert bigo_engine_host('ddg-lite') == 'lite.duckduckgo.com'
	assert bigo_engine_label('ddg-lite') == 'DuckDuckGo Lite'
	assert bigo_host_allowed('ddg-lite', 'lite.duckduckgo.com')
	assert !bigo_host_allowed('ddg-lite', 'html.duckduckgo.com')
	url := bigo_engine_url('ddg-lite', 'vlang', false)
	assert url.starts_with('https://lite.duckduckgo.com/lite/?q=vlang')
	assert bigo_normalize_engine('ddglite') == 'ddg-lite'
	assert bigo_normalize_engine('ddg_lite') == 'ddg-lite'
	assert bigo_normalize_engine('ddg-lite') == 'ddg-lite'
	assert bigo_normalize_engine('ddg') == 'ddg'
}

fn test_ddg_lite_blocked() {
	assert !bigo_ddg_lite_blocked('<meta name="robots" content="noindex, nofollow" />')
	assert bigo_ddg_lite_blocked('<div class="anomaly-modal">')
}

fn test_ddg_lite_html() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	body := '<table><tr><td><a rel="nofollow" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fvlang.io%2F&amp;rut=x" class="result-link">V - The V Language</a></td></tr><tr><td class="result-snippet">V is a simple, fast, safe language.</td></tr></table>'
	rs := bigo_parse_ddg_lite_html(body, state) or { panic(err) }
	assert rs.len == 1
	assert rs[0].title == 'V - The V Language'
	assert rs[0].url == 'https://vlang.io/'
	assert rs[0].snippet == 'V is a simple, fast, safe language.'
}

fn test_form_engine_toggle_script() {
	html := bigo_render_form(BigoQuery{})
	assert html.contains('var bigoEngineIds = [')
	for id in bigo_engine_ids() {
		assert html.contains("'${id}'")
	}
	assert html.contains('id="bigo-check-all"')
	assert html.contains('id="bigo-check-none"')
	assert html.contains('action="/bigo"')
	assert html.contains('value="all" id="bigo-check-all"')
	assert html.contains('value="none" id="bigo-check-none"')
	assert !html.contains('id="bigo-status"')
	assert bigo_js.contains('bigoDetect')
	assert bigo_js.contains('bigoShowDetect')
	assert bigo_js.contains('bigo-detect')
	assert bigo_js.contains("'js:on'")
	assert bigo_html.contains('id="bigo-detect"')
	assert !bigo_js.contains("getElementsByTagName('input')")
}

fn test_engine_home() {
	for id in bigo_engine_ids() {
		home := bigo_engine_home(id)
		assert home.starts_with('https://')
		assert bigo_host_allowed(id, bigo_url_host(home))
	}
	assert bigo_engine_home('nope') == ''
}

fn test_warmup_scripts() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	body := '<html><body><script>var a = 1;</script><script src="/x.js">ignored()</script><script type="application/ld+json">{"a":1}</script><script type="text/template"><div></div></script><script>var b = 2;</script></body></html>'
	scripts := bigo_warmup_scripts(body, state)
	assert scripts.len == 3
	assert scripts[0].inline
	assert scripts[0].text.contains('var a = 1')
	assert !scripts[1].inline
	assert scripts[1].url == '/x.js'
	assert scripts[2].inline
	assert scripts[2].text.contains('var b = 2')
}

fn test_warmup_external_scripts() {
	state := new_bigo_html_state()
	if !state.available() {
		return
	}
	mut body := '<html><body>'
	for i in 0 .. 6 {
		body += '<script src="/s${i}.js"></script>'
	}
	body += '<script src="/s0.js"></script>'
	body += '<script>var x = 1;</script>'
	body += '</body></html>'
	scripts := bigo_warmup_scripts(body, state)
	mut externals := 0
	for s in scripts {
		if !s.inline {
			externals++
		}
	}
	assert externals == 4
	assert scripts[0].url == '/s0.js'
	assert scripts[scripts.len - 1].inline
}

fn test_warmup_resolve() {
	assert bigo_warmup_resolve('https://www.bing.com/', 'https://cdn.x/a.js') == 'https://cdn.x/a.js'
	assert bigo_warmup_resolve('https://www.bing.com/', '//cdn.x/a.js') == 'https://cdn.x/a.js'
	assert bigo_warmup_resolve('https://www.bing.com/rp', '/a.js') == 'https://www.bing.com/a.js'
	assert bigo_warmup_resolve('https://www.bing.com/rp/x.html', 'a.js') == 'https://www.bing.com/rp/a.js'
	assert bigo_warmup_resolve('https://www.bing.com/', 'http://cdn.x/a.js') == ''
}

fn test_warmup_cookie_seed() {
	jar := new_cookie_jar()
	n := bigo_warmup_seed_cookies(jar, 'www.bing.com', '_EDGE_S=F; other=G; path=/; empty=')
	assert n == 2
	h := jar.header('www.bing.com')
	assert h.contains('_EDGE_S=F')
	assert h.contains('other=G')
	assert !h.contains('path=')
}

fn test_render_engine_js_stats() {
	html := bigo_render_results([
		BigoEngineResult{
			engine:       'bing'
			label:        'Bing'
			elapsed_ms:   100
			bytes:        2048
			warm_scripts: 3
			warm_ms:      45
			warm_lines:   120
			results:      [BigoResult{ title: 'T', url: 'https://example.com/' }]
		},
	])
	assert html.contains('js 3/45 ms/120 lines')
}

fn test_warmup_run_js() {
	client := new_bigo_client(BigoOptions{})
	jar := new_cookie_jar()
	run := bigo_warmup_run_js(client, jar, 'https://example.test/', [
		BigoWarmScript{
			inline: true
			text:   'document.cookie = "a=1";'
		},
	])
	assert run.cookie == 'a=1'
	assert run.err == ''
	assert run.lines == 1
	run2 := bigo_warmup_run_js(client, jar, 'https://example.test/', [
		BigoWarmScript{
			inline: true
			text:   'document.cookie = "a=1"; document.cookie = "b=2"; localStorage.setItem("k", "v"); if (localStorage.getItem("k") !== "v") throw new Error("storage"); if (atob(btoa("abc")) !== "abc") throw new Error("base64"); var mo = new MutationObserver(function(){}); mo.observe(__warmNode("div")); mo.disconnect();'
		},
		BigoWarmScript{
			inline: true
			text:   '"use strict"; onload = function () {}; document.documentElement.dataset.missing.slice(1); localStorage.someKey.slice(1); new Intl.DateTimeFormat("en-US").resolvedOptions().locale; var d = document.createElement("div"); d.setAttribute("x", "1"); if (!d.attributes.getNamedItem("x")) { throw new Error("namedmap"); } new DOMParser().parseFromString("<p></p>"); if (new URL(".", location).pathname.slice(0, -1) === undefined) { throw new Error("url"); } document.currentScript.parentElement.getAttribute("x");'
		},
	])
	assert run2.cookie == 'a=1; b=2'
	assert run2.err == ''
	assert run2.lines == 2
	run3 := bigo_warmup_run_js(client, jar, 'https://example.test/', [
		BigoWarmScript{
			inline: true
			text:   'throw new Error("boom");'
		},
	])
	assert run3.err.contains('boom')
}
