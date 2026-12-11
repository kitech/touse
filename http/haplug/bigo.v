module haplug

import time
import touse.http

struct BigoQuery {
	q        string
	engines  []string
	all      bool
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
	mut r := match engine {
		'bing' { bigo_search_bing(client, jar, q) }
		'google' { bigo_search_google(client, jar, q) }
		'yandex' { bigo_search_yandex(client, jar, q) }
		'ddg' { bigo_search_ddg(client, jar, q) }
		else {
			BigoEngineResult{
				engine: engine
				label:  engine
				err:    'unknown engine'
			}
		}
	}
	r.elapsed_ms = sw.elapsed().milliseconds()
	ch <- r
}

fn bigo_search_bing(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'bing'
		label:  'Bing'
	}
	mut rss_err := ''
	rss := client.fetch(bigo_engine_url('bing', q, true), jar) or {
		rss_err = 'rss: ${err.msg()}'
		BigoFetch{}
	}
	if rss_err == '' {
		results := bigo_parse_bing_rss(rss.body) or {
			rss_err = 'rss: ${err.msg()}'
			[]BigoResult{}
		}
		if results.len > 0 {
			r.results = results
			return r
		}
		rss_err = 'rss: no results'
	}
	html := client.fetch(bigo_engine_url('bing', q, false), jar) or {
		r.err = '${rss_err}; html: ${err.msg()}'
		return r
	}
	reason := bigo_block_reason('bing', html.body)
	if reason != '' {
		r.err = '${rss_err}; html: ${reason}'
		return r
	}
	mut results := bigo_parse_bing_html(html.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		results = bigo_generic_results(html.body, 'bing', client.html) or { []BigoResult{} }
	}
	if results.len == 0 {
		r.err = '${rss_err}; html: no results'
		return r
	}
	r.results = results
	r.fallback = true
	return r
}

fn bigo_search_google(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'google'
		label:  'Google'
	}
	f := client.fetch(bigo_engine_url('google', q, false), jar) or {
		r.err = err.msg()
		return r
	}
	reason := bigo_block_reason('google', f.body)
	if reason != '' {
		r.err = reason
		return r
	}
	mut results := bigo_parse_google_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		results = bigo_generic_results(f.body, 'google', client.html) or { []BigoResult{} }
	}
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
	reason := bigo_block_reason('yandex', f.body)
	if reason != '' {
		r.err = reason
		return r
	}
	mut results := bigo_parse_yandex_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		results = bigo_generic_results(f.body, 'yandex', client.html) or { []BigoResult{} }
	}
	if results.len == 0 {
		r.err = 'no results'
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
	f := client.fetch(bigo_engine_url('ddg', q, false), jar) or {
		r.err = err.msg()
		return r
	}
	reason := bigo_block_reason('ddg', f.body)
	if reason != '' {
		r.err = reason
		return r
	}
	mut results := bigo_parse_ddg_html(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		results = bigo_generic_results(f.body, 'ddg', client.html) or { []BigoResult{} }
	}
	if results.len == 0 {
		r.err = 'no results'
		return r
	}
	r.results = results
	return r
}
