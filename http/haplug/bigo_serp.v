module haplug

import vcp.json
import net.urllib

const bigo_serper_endpoint = 'https://google.serper.dev/search'
const bigo_serpapi_endpoint = 'https://serpapi.com/search.json'

pub struct BigoSerperReq {
pub:
	q string
}

pub struct BigoSerperBody {
pub:
	organic []BigoSerperItem
	message string
}

pub struct BigoSerperItem {
pub:
	title   string
	link    string
	snippet string
}

pub struct BigoSerpApiBody {
pub:
	organic_results []BigoSerpApiItem
	error           string
}

pub struct BigoSerpApiItem {
pub:
	title   string
	link    string
	snippet string
}

fn bigo_serper_request_body(q string) string {
	return json.encode(BigoSerperReq{
		q: q
	})
}

fn bigo_serpapi_search_url(engine string, q string, key string) string {
	return '${bigo_serpapi_endpoint}?engine=${engine}&q=${urllib.query_escape(q)}&api_key=${urllib.query_escape(key)}'
}

fn bigo_serper_search(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'google'
		label:  'Google'
	}
	body := bigo_serper_request_body(q)
	f := client.fetch_raw_json(bigo_serper_endpoint, jar, bigo_user_agent, body, [
		'X-API-KEY: ${client.opts.serper_key}',
	]) or {
		r.err = err.msg()
		return r
	}
	r.bytes = f.bytes
	if f.status != 200 {
		r.err = 'http ${f.status}'
		return r
	}
	r.results = bigo_parse_serper(f.body) or {
		r.err = err.msg()
		return r
	}
	return r
}

fn bigo_serpapi_yandex_search(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'yandex'
		label:  'Yandex'
	}
	url := bigo_serpapi_search_url('yandex', q, client.opts.serpapi_key)
	f := client.fetch_raw(url, jar, bigo_user_agent) or {
		r.err = err.msg()
		return r
	}
	r.bytes = f.bytes
	if f.status != 200 {
		r.err = 'http ${f.status}'
		return r
	}
	r.results = bigo_parse_serpapi(f.body) or {
		r.err = err.msg()
		return r
	}
	return r
}

fn bigo_parse_serper(body string) ![]BigoResult {
	doc := json.decode[BigoSerperBody](body) or { return error('invalid serper json') }
	if doc.message.trim_space() != '' {
		return error(doc.message)
	}
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for item in doc.organic {
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   item.title
			url:     item.link
			snippet: item.snippet
			source:  bigo_url_host(item.link)
		})
	}
	return out
}

fn bigo_parse_serpapi(body string) ![]BigoResult {
	doc := json.decode[BigoSerpApiBody](body) or { return error('invalid serpapi json') }
	if doc.error.trim_space() != '' {
		return error(doc.error)
	}
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for item in doc.organic_results {
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   item.title
			url:     item.link
			snippet: item.snippet
			source:  bigo_url_host(item.link)
		})
	}
	return out
}
