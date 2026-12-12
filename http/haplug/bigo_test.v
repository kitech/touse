module haplug

fn test_bing_hosts() {
	assert bigo_engine_host('bing') == 'www2.bing.com'
	assert bigo_host_allowed('bing', 'www2.bing.com')
	assert bigo_host_allowed('bing', 'www.bing.com')
	assert !bigo_host_allowed('bing', 'cn.bing.com')
	urls := bigo_bing_urls('vlang', true)
	assert urls.len == 2
	assert urls[0].starts_with('https://www2.bing.com/')
	assert urls[1].starts_with('https://www.bing.com/')
	assert urls[0].contains('format=rss')
	assert urls[0].contains('ensearch=1')
	html_urls := bigo_bing_urls('vlang', false)
	assert html_urls[0].contains('form=QBRE')
	assert html_urls[1].contains('form=QBRE')
	assert bigo_bing_netsurf_user_agent.contains('NetSurf')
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
