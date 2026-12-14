module haplug

import vcp.json
import net.urllib
import touse.github
import touse.htmpar

const bigo_github_api_base = 'https://api.github.com/search/repositories'
const bigo_github_per_page = 10

// BigoGithubSink buffers an API response in memory, because touse/github can
// stream to a caller sink but does not expose the body in the response struct.
struct BigoGithubSink {
mut:
	bytes    []u8
	overflow bool
}

fn bigo_github_sink_write(userdata voidptr, data &char, len usize) int {
	mut buf := unsafe { &BigoGithubSink(userdata) }
	n := int(len)
	if buf.bytes.len + n > bigo_max_body {
		buf.overflow = true
		return 1
	}
	for i in 0 .. n {
		buf.bytes << u8(unsafe { data[i] })
	}
	return 0
}

// BigoGithubApiBody is the subset of /search/repositories that is rendered.
pub struct BigoGithubApiBody {
pub:
	items []BigoGithubApiItem
}

pub struct BigoGithubApiItem {
pub:
	full_name   string
	html_url    string
	description string
}

// BigoGithubEmbedded is the react-app payload embedded in the web search page.
pub struct BigoGithubEmbedded {
pub:
	payload BigoGithubPayload
}

pub struct BigoGithubPayload {
pub:
	blackbird_search_route BigoGithubRoute @[json: 'blackbirdSearchRoute']
}

pub struct BigoGithubRoute {
pub:
	results []BigoGithubItem
}

pub struct BigoGithubItem {
pub:
	hl_name              string
	hl_trunc_description string
	repo                 BigoGithubRepoWrap
}

pub struct BigoGithubRepoWrap {
pub:
	repository BigoGithubRepo
}

pub struct BigoGithubRepo {
pub:
	name        string
	owner_login string
}

fn bigo_github_api_fallback(status int) bool {
	return status == 429 || status == 403 || status >= 500 || status < 200 || status >= 300
}

// bigo_github_api_search uses one touse/github client per search, because the
// library allows one thread per client. A NULL client is reported by the C
// layer as an error instead of crashing.
fn bigo_github_api_search(opts BigoOptions, q string) (int, string, string) {
	mut copts := github.default_client_options()
	copts.token = &char(opts.github_token.str)
	copts.user_agent = &char(bigo_user_agent.str)
	timeout := if opts.timeout_seconds > 0 { opts.timeout_seconds } else { 15 }
	copts.timeout = i64(timeout)
	if opts.proxy_disabled {
		// An explicit empty proxy disables libcurl's environment lookup.
		copts.proxy = &char(''.str)
	} else {
		p := opts.proxy.trim_space()
		if p != '' {
			copts.proxy = &char(p.str)
		}
	}
	gclient := github.new_client_with_options(&copts)
	defer {
		gclient.free()
	}
	mut buf := BigoGithubSink{}
	sink := github.new_sink(bigo_github_sink_write, voidptr(&buf))
	dopts := github.new_download_opts('', false)
	url := '${bigo_github_api_base}?q=${urllib.query_escape(q)}&per_page=${bigo_github_per_page}'
	res := gclient.download_to_sink(url, &sink, &dopts)
	if isnil(res) {
		return 0, '', 'request failed'
	}
	defer {
		res.freeit()
	}
	body := buf.bytes.bytestr()
	if buf.overflow {
		return res.code(), body, 'response too large'
	}
	err := res.err()
	if err != '' {
		return res.code(), body, err
	}
	if res.code() == 0 {
		return 0, body, 'no response'
	}
	return res.code(), body, ''
}

fn bigo_parse_github_api(body string) ![]BigoResult {
	doc := json.decode[BigoGithubApiBody](body) or { return error('invalid api json') }
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for item in doc.items {
		name := item.full_name.trim_space()
		if name == '' {
			continue
		}
		url := if item.html_url.trim_space() != '' {
			item.html_url.trim_space()
		} else {
			'https://github.com/${name}'
		}
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   name
			url:     url
			snippet: bigo_trim_snippet(item.description, name)
			source:  'github.com'
		})
	}
	return out
}

fn bigo_github_extract_embedded(body string) ?string {
	marker := 'data-target="react-app.embeddedData">'
	i := body.index(marker) or { return none }
	rest := body[i + marker.len..]
	j := rest.index('</script>') or { return none }
	text := rest[..j].trim_space()
	if text == '' {
		return none
	}
	return text
}

fn bigo_parse_github_embedded(text string) ![]BigoResult {
	doc := json.decode[BigoGithubEmbedded](text) or { return error('invalid embedded json') }
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for item in doc.payload.blackbird_search_route.results {
		owner := item.repo.repository.owner_login.trim_space()
		name := item.repo.repository.name.trim_space()
		if owner == '' || name == '' {
			continue
		}
		title := bigo_normalize_space(bigo_html_unescape(bigo_strip_tags(item.hl_name)))
		if title == '' {
			title = '${owner}/${name}'
		}
		snippet := bigo_html_unescape(bigo_strip_tags(item.hl_trunc_description))
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   title
			url:     'https://github.com/${owner}/${name}'
			snippet: bigo_trim_snippet(snippet, title)
			source:  'github.com'
		})
	}
	return out
}

fn bigo_parse_github_web(body string, state &BigoHtmlState) ![]BigoResult {
	if text := bigo_github_extract_embedded(body) {
		results := bigo_parse_github_embedded(text) or { []BigoResult{} }
		if results.len > 0 {
			return results
		}
	}
	return bigo_parse_github_html(body, state)
}

// bigo_parse_github_html is the second web fallback: anchors inside
// search-title blocks. Titles come from the href, so <em> highlights and
// hashed class names do not leak into the output.
fn bigo_parse_github_html(body string, state &BigoHtmlState) ![]BigoResult {
	if !state.available() {
		return error('html parser unavailable')
	}
	doc := htmpar.gumbo_new_document(body) or { return error('html parse failed') }
	defer {
		doc.free()
	}
	root := doc.root()
	if root.is_nil() {
		return error('html root missing')
	}
	mut blocks := []htmpar.GumboNodeRef{}
	bigo_html_find_class(root, 'search-title', mut blocks, 0)
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for block in blocks {
		a := bigo_html_first_tag(block, 'a') or { continue }
		href := a.attr('href').trim_space()
		parts := href.trim_left('/').split('/')
		if parts.len != 2 || parts[0] == '' || parts[1] == '' {
			continue
		}
		bigo_add_result(mut out, mut seen, BigoResult{
			title:  '${parts[0]}/${parts[1]}'
			url:    'https://github.com/${parts[0]}/${parts[1]}'
			source: 'github.com'
		})
	}
	return out
}

fn bigo_search_github(client &BigoClient, jar &CookieJar, q string) BigoEngineResult {
	mut r := BigoEngineResult{
		engine: 'github'
		label:  'GitHub'
	}
	mut api_err := ''
	if client.opts.github_token != '' {
		status, body, err := bigo_github_api_search(client.opts, q)
		r.bytes += body.len
		if err != '' {
			api_err = 'api: ${err}'
		} else if bigo_github_api_fallback(status) {
			api_err = 'api: http ${status}'
		} else {
			results := bigo_parse_github_api(body) or {
				api_err = 'api: ${err.msg()}'
				[]BigoResult{}
			}
			if api_err == '' {
				r.results = results
				if results.len == 0 {
					r.err = 'no results'
				}
				return r
			}
		}
	}
	f := client.fetch(bigo_engine_url('github', q, false), jar) or {
		web_err := err.msg()
		r.err = if api_err != '' { '${api_err}; web: ${web_err}' } else { 'web: ${web_err}' }
		return r
	}
	r.bytes += f.bytes
	results := bigo_parse_github_web(f.body, client.html) or { []BigoResult{} }
	if results.len == 0 {
		r.err = if api_err != '' { '${api_err}; web: no results' } else { 'web: no results' }
		return r
	}
	r.results = results
	if api_err != '' {
		r.fallback = true
	}
	return r
}
