module haplug

import net.urllib
import time
import touse.http

struct BigoQuery {
	q        string
	engines  []string
	all      bool
	none     bool
	too_long bool
}

// handler wraps fallback and serves /bigo before the site routes. The wrapper
// is placed below the stats handler in haddy, so every /bigo request is counted.
pub fn handler(opts BigoOptions, fallback http.Handler) http.Handler {
	client := new_bigo_client(opts)
	client.ensure_init()
	return fn [client, fallback] (mut req http.Request, mut res http.Response) ! {
		if req.path != '/bigo' && !req.path.starts_with('/bigo/') {
			fallback(mut req, mut res)!
			return
		}
		bigo_handle(client, mut req, mut res)!
	}
}

fn bigo_handle(client &BigoClient, mut req http.Request, mut res http.Response) ! {
	method := req.method.to_upper()
	if method != 'GET' && method != 'HEAD' {
		res.set_status(405)
		res.header('Allow', 'GET, HEAD')
		res.text('method not allowed\n')
		return
	}
	match req.path {
		'/bigo', '/bigo/' {
			q := bigo_parse_query(req.query_string)
			res.html(bigo_render_page(q, [], ''))
		}
		'/bigo/search' {
			q := bigo_parse_query(req.query_string)
			if q.too_long {
				res.set_status(400)
				res.html(bigo_render_page(q, [], 'Query is too long (maximum 512 bytes).'))
				return
			}
			if q.q == '' {
				res.html(bigo_render_page(q, [], 'Enter a query.'))
				return
			}
			engines := if q.all { bigo_engine_ids() } else { q.engines }
			if engines.len == 0 {
				res.html(bigo_render_page(q, [], 'Select at least one engine.'))
				return
			}
			results := bigo_search(client, q.q, engines)
			res.html(bigo_render_page(q, results, ''))
		}
		'/bigo/static/bigo.css' {
			res.header('Content-Type', 'text/css; charset=utf-8')
			res.header('Cache-Control', 'public, max-age=3600')
			res.header('X-Content-Type-Options', 'nosniff')
			res.write(bigo_css.bytes())
		}
		'/bigo/static/bigo.js' {
			res.header('Content-Type', 'application/javascript; charset=utf-8')
			res.header('Cache-Control', 'public, max-age=3600')
			res.header('X-Content-Type-Options', 'nosniff')
			res.write(bigo_js.bytes())
		}
		else {
			res.set_status(404)
			res.text('not found\n')
		}
	}
}

fn bigo_parse_query(raw string) BigoQuery {
	params := bigo_parse_query_string(raw)
	mut q := ''
	if vals := params['q'] {
		if vals.len > 0 {
			q = vals[0].trim_space()
		}
	}
	mut engines := []string{}
	if vals := params['engine'] {
		for v in vals {
			id := bigo_normalize_engine(v)
			if id != '' && id !in engines {
				engines << id
			}
		}
	}
	mut mode := ''
	if vals := params['mode'] {
		if vals.len > 0 {
			mode = vals[0].trim_space().to_lower()
		}
	}
	return BigoQuery{
		q:        q
		engines:  engines
		all:      mode == 'all' || mode == '1' || mode == 'true'
		none:     mode == 'none'
		too_long: q.len > 512
	}
}

fn bigo_search(client &BigoClient, q string, engines []string) []BigoEngineResult {
	if engines.len == 0 {
		return []
	}
	jar := new_cookie_jar()
	bigo_seed_cookies(jar)
	mut ch := chan BigoEngineResult{cap: engines.len}
	for engine in engines {
		spawn bigo_run_engine(client, jar, q, engine, ch)
	}
	mut by_engine := map[string]BigoEngineResult{}
	for _ in 0 .. engines.len {
		r := <-ch
		by_engine[r.engine] = r
	}
	mut out := []BigoEngineResult{}
	for engine in engines {
		if r := by_engine[engine] {
			out << r
		}
	}
	return out
}

fn bigo_run_engine(client &BigoClient, jar &CookieJar, q string, engine string, ch chan BigoEngineResult) {
	sw := time.new_stopwatch()
	warm := bigo_warmup(client, jar, engine)
	mut r := match engine {
		'bing' { bigo_search_bing(client, jar, q) }
		'google' { bigo_search_google(client, jar, q) }
		'yandex' { bigo_search_yandex(client, jar, q) }
		'ddg' { bigo_search_ddg(client, jar, q) }
		'ddg-lite' { bigo_search_ddg_lite(client, jar, q) }
		'brave' { bigo_search_brave(client, jar, q) }
		'github' { bigo_search_github(client, jar, q) }
		else {
			BigoEngineResult{
				engine: engine
				label:  engine
				err:    'unknown engine'
			}
		}
	}
	r.bytes += warm.bytes
	r.warm_scripts = warm.scripts
	r.warm_ms = warm.js_ms
	r.warm_lines = warm.js_lines
	r.elapsed_ms = sw.elapsed().milliseconds()
	ch <- r
}

fn bigo_fetch_bing(client &BigoClient, jar &CookieJar, q string, rss bool) (BigoFetch, string) {
	return bigo_fetch_bing_ua(client, jar, q, rss, bigo_user_agent)
}

fn bigo_fetch_bing_ua(client &BigoClient, jar &CookieJar, q string, rss bool, ua string) (BigoFetch, string) {
	mut last_err := ''
	for url in bigo_bing_urls(q, rss) {
		if !bigo_host_allowed('bing', bigo_url_host(url)) {
			last_err = 'host not allowed: ${bigo_url_host(url)}'
			continue
		}
		mut f := BigoFetch{}
		mut ferr := ''
		f = client.fetch_ua(url, jar, ua) or {
			ferr = err.msg()
			BigoFetch{}
		}
		if ferr != '' {
			last_err = ferr
			continue
		}
		if f.status == 200 {
			return f, ''
		}
		last_err = 'http ${f.status}'
	}
	return BigoFetch{}, last_err
}

fn bigo_bing_try_html(client &BigoClient, jar &CookieJar, q string, ua string) ([]BigoResult, BigoFetch, string) {
	mut last := BigoFetch{}
	mut last_err := 'html: no attempt'
	// www2.bing.com often serves the no-results template while www.bing.com
	// still answers, so every allowed host is tried before giving up.
	for url in bigo_bing_urls(q, false) {
		if !bigo_host_allowed('bing', bigo_url_host(url)) {
			last_err = 'html: host not allowed: ${bigo_url_host(url)}'
			continue
		}
		html := client.fetch_ua(url, jar, ua) or {
			last_err = 'html: ${err.msg()}'
			continue
		}
		last = html
		if html.status == 202 {
			last_err = 'html: challenge required (202)'
			continue
		}
		reason := bigo_block_reason('bing', html.body)
		if reason != '' {
			last_err = 'html: ${reason}'
			continue
		}
		if bigo_bing_challenge(html.body) {
			last_err = 'html: bing challenge required'
			continue
		}
		results := bigo_parse_bing_html(html.body, client.html) or { []BigoResult{} }
		if results.len > 0 {
			return results, html, ''
		}
		if bigo_bing_no_results(html.body) {
			last_err = 'html: no results'
			continue
		}
		last_err = 'html: no result container'
	}
	return []BigoResult{}, last, last_err
}

fn bigo_search_bing(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'bing'
		label:  'Bing'
	}
	rss, rss_ferr := bigo_fetch_bing(client, jar, q, true)
	r.bytes += rss.bytes
	mut rss_err := if rss_ferr != '' { 'rss: ${rss_ferr}' } else { '' }
	if rss_err == '' {
		if !bigo_looks_like_xml(rss.body) {
			rss_err = 'rss: non-xml response'
		} else {
			results := bigo_parse_bing_rss(rss.body) or {
				rss_err = 'rss: ${err.msg()}'
				[]BigoResult{}
			}
			if results.len > 0 {
				r.results = results
				return r
			}
			if rss_err == '' {
				rss_err = 'rss: no results'
			}
		}
	}
	results, html, html_err := bigo_bing_try_html(client, jar, q, bigo_user_agent)
	r.bytes += html.bytes
	if results.len > 0 {
		r.results = results
		r.fallback = true
		return r
	}
	results_ns, html_ns, html_ns_err := bigo_bing_try_html(client, jar, q, bigo_bing_netsurf_user_agent)
	r.bytes += html_ns.bytes
	if results_ns.len > 0 {
		r.results = results_ns
		r.fallback = true
		return r
	}
	r.err = '${rss_err}; ${html_err}; netsurf: ${html_ns_err}'
	return r
}

fn bigo_search_google(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'google'
		label:  'Google'
	}
	f := client.fetch(bigo_engine_url('google', q, false), jar) or {
		msg := err.msg()
		r.err = if bigo_google_sorry(msg) { 'google sorry/captcha' } else { msg }
		return r
	}
	r.bytes = f.bytes
	if f.status == 202 {
		r.err = 'challenge required (202)'
		return r
	}
	reason := bigo_block_reason('google', f.body)
	if reason != '' {
		if reason.contains('JavaScript') {
			js := bigo_google_js_solve(f.body, bigo_engine_url('google', q, false))
			if js.ok {
				if js.sg_ss != '' {
					jar.seed('google.com', 'SG_SS', js.sg_ss)
				}
				retry_url := if js.redirect != '' {
					js.redirect
				} else {
					bigo_engine_url('google', q, false)
				}
				f2 := client.fetch(retry_url, jar) or {
					msg := err.msg()
					if bigo_google_sorry(msg) {
						r.err = '${reason}; qjs retry: google sorry/captcha'
					} else {
						r.err = '${reason}; qjs retry: ${msg}'
					}
					return r
				}
				r.bytes += f2.bytes
				if f2.status == 202 {
					r.err = '${reason}; qjs retry: challenge required (202)'
					return r
				}
				if bigo_google_sorry(f2.body) {
					r.err = '${reason}; qjs retry: google sorry/captcha'
					return r
				}
				reason2 := bigo_block_reason('google', f2.body)
				if reason2 != '' {
					r.err = '${reason}; qjs retry: ${reason2}'
					return r
				}
				if bigo_google_has_container(f2.body) {
					results := bigo_parse_google_html(f2.body, client.html) or { []BigoResult{} }
					if results.len > 0 {
						r.results = results
						return r
					}
				}
				r.err = '${reason}; qjs retry did not produce results'
				return r
			}
			r.err = '${reason}; qjs: ${js.err}'
			return r
		}
		r.err = reason
		return r
	}
	if !bigo_google_has_container(f.body) {
		r.err = 'google returned no result container'
		return r
	}
	results := bigo_parse_google_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		r.err = 'no results'
		return r
	}
	r.results = results
	return r
}

fn bigo_search_yandex(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'yandex'
		label:  'Yandex'
	}
	f := client.fetch(bigo_engine_url('yandex', q, false), jar) or {
		r.err = err.msg()
		return r
	}
	r.bytes = f.bytes
	if f.status == 202 {
		r.err = 'challenge required (202)'
		return r
	}
	reason := bigo_block_reason('yandex', f.body)
	if reason != '' {
		r.err = reason
		return r
	}
	results := bigo_parse_yandex_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		r.err = 'no result container'
		return r
	}
	r.results = results
	return r
}

fn bigo_search_ddg(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'ddg'
		label:  'DuckDuckGo'
	}
	jar.seed('html.duckduckgo.com', 'kl', 'en-us')
	jar.seed('html.duckduckgo.com', 'df', 'm')
	// SearXNG posts the html search form; POST is tried first and GET stays
	// as the fallback.
	post := client.fetch_raw_post(bigo_engine_url('ddg', q, false).all_before('?'), jar,
		bigo_user_agent, 'q=${urllib.query_escape(q)}&b=') or { BigoFetch{} }
	r.bytes += post.bytes
	if post.status == 200 {
		post_results := bigo_parse_ddg_html(post.body, client.html) or { []BigoResult{} }
		if post_results.len > 0 {
			r.results = post_results
			return r
		}
	}
	f := client.fetch(bigo_engine_url('ddg', q, false), jar) or {
		r.err = err.msg()
		return r
	}
	r.bytes += f.bytes
	if f.status == 202 {
		r.err = 'blocked by anomaly check'
		return r
	}
	reason := bigo_block_reason('ddg', f.body)
	if reason != '' {
		r.err = reason
		return r
	}
	results := bigo_parse_ddg_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		r.err = 'no result container'
		return r
	}
	r.results = results
	return r
}

fn bigo_search_ddg_lite(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'ddg-lite'
		label:  'DuckDuckGo Lite'
	}
	f := client.fetch(bigo_engine_url('ddg-lite', q, false), jar) or {
		r.err = err.msg()
		return r
	}
	r.bytes = f.bytes
	if f.status == 202 {
		r.err = 'blocked by anomaly check'
		return r
	}
	if bigo_ddg_lite_blocked(f.body) {
		r.err = 'blocked by anomaly check'
		return r
	}
	results := bigo_parse_ddg_lite_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		r.err = 'no result container'
		return r
	}
	r.results = results
	return r
}

fn bigo_search_brave(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'brave'
		label:  'Brave'
	}
	// SearXNG sets the same cookies before its Brave request.
	jar.seed('search.brave.com', 'useLocation', '0')
	jar.seed('search.brave.com', 'country', 'us')
	jar.seed('search.brave.com', 'ui_lang', 'en-us')
	jar.seed('search.brave.com', 'summarizer', '0')
	jar.seed('search.brave.com', 'safesearch', 'off')
	mut f := client.fetch_raw(bigo_engine_url('brave', q, false), jar, bigo_user_agent) or {
		r.err = err.msg()
		return r
	}
	r.bytes += f.bytes
	if f.status == 429 {
		wait := bigo_retry_after(f.headers, 2)
		time.sleep(wait * time.second)
		f = client.fetch_raw(bigo_engine_url('brave', q, false), jar, bigo_user_agent) or {
			r.err = 'rate limited (429); ${err.msg()}'
			return r
		}
		r.bytes += f.bytes
		if f.status == 429 {
			r.err = 'rate limited (429), retried once'
			return r
		}
	}
	if f.status == 202 {
		r.err = 'challenge required (202)'
		return r
	}
	if f.status == 403 {
		r.err = 'rate limited (403)'
		return r
	}
	if f.status != 200 {
		r.err = 'http ${f.status}'
		return r
	}
	results := bigo_parse_brave_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		r.err = 'no result container'
		return r
	}
	r.results = results
	return r
}
