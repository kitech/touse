module haplug

import net.urllib
import os
import sync
import vcp.curlv

// #flag -lcurl
#include "curl/curl.h"

fn C.curl_easy_setopt(handle voidptr, option int, value voidptr) int

const bigo_user_agent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
const bigo_bing_netsurf_user_agent = 'Mozilla/5.0 (Arch Linux; X11; Linux) NetSurf/3.11'
const bigo_chrome_accept = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7'
const bigo_max_body = 2 * 1024 * 1024

// BigoOptions controls outbound search requests only.
pub struct BigoOptions {
pub:
	proxy           string
	proxy_disabled  bool
	timeout_seconds int = 15
	github_token    string
	serper_key      string
	serpapi_key     string
}

struct BigoFetch {
	status  int
	body    string
	headers []string
	bytes   int
	url     string
}

struct BigoClient {
mut:
	opts        BigoOptions
	init_mu     &sync.Mutex = unsafe { nil }
	initialized bool
	html        &BigoHtmlState = unsafe { nil }
}

fn new_bigo_client(opts BigoOptions) &BigoClient {
	mut o := opts
	if o.timeout_seconds <= 0 {
		o.timeout_seconds = 15
	}
	return &BigoClient{
		opts:    o
		init_mu: sync.new_mutex()
		html:    new_bigo_html_state()
	}
}

// ensure_init performs libcurl's first easy-handle initialization on the
// caller's goroutine before any parallel engine requests are started.
fn (c &BigoClient) ensure_init() {
	c.init_mu.lock()
	if !c.initialized {
		mut u := curlv.new()
		u.closews()
		c.initialized = true
	}
	c.init_mu.unlock()
}

fn (c &BigoClient) fetch(url string, jar &CookieJar) !BigoFetch {
	return c.fetch_ua(url, jar, bigo_user_agent)
}

// fetch_raw performs the request and returns status, headers and body without
// applying any status policy. Engines that handle rate limiting themselves
// (brave) use it; everything else uses fetch_ua.
fn (c &BigoClient) fetch_raw(url string, jar &CookieJar, ua string) !BigoFetch {
	return c.fetch_raw_req(url, jar, ua, 'get', '', '', []string{}, false)
}

// fetch_raw_post sends an urlencoded form body through the same pipeline.
fn (c &BigoClient) fetch_raw_post(url string, jar &CookieJar, ua string, data string) !BigoFetch {
	return c.fetch_raw_req(url, jar, ua, 'post', data, 'application/x-www-form-urlencoded',
		[]string{}, false)
}

// fetch_raw_json sends a JSON body with extra header lines (API keys).
fn (c &BigoClient) fetch_raw_json(url string, jar &CookieJar, ua string, data string, headers []string) !BigoFetch {
	return c.fetch_raw_req(url, jar, ua, 'post', data, 'application/json', headers, false)
}

fn (c &BigoClient) fetch_raw_req(url string, jar &CookieJar, ua string, method string, data string, content_type string, extra_headers []string, direct bool) !BigoFetch {
	c.ensure_init()
	mut u := curlv.new()
	defer {
		u.closews()
	}
	u.impersonate(curlv.ImpersonateTarget.chrome131)
	u.url(url)
	u.useragent(ua)
	u.header('Accept', bigo_chrome_accept)
	u.header('Accept-Language', 'en-US,en;q=0.9')
	u.header('Upgrade-Insecure-Requests', '1')
	u.header('Sec-Fetch-Site', 'none')
	u.header('Sec-Fetch-Mode', 'navigate')
	u.header('Sec-Fetch-User', '?1')
	u.header('Sec-Fetch-Dest', 'document')
	u.header('sec-ch-ua', '"Chromium";v="131", "Not_A Brand";v="24"')
	u.header('sec-ch-ua-mobile', '?0')
	u.header('sec-ch-ua-platform', '"Windows"')
	for line in extra_headers {
		u.header_line(line)
	}
	if method == 'post' {
		u.refer('${bigo_url_origin(url)}/')
		u.header('Content-Type', content_type)
		u.data_field(data)
	}
	ck := jar.header(bigo_url_host(url))
	if ck != '' {
		u.cookie(ck)
	}
	c.set_curl_options(u, direct)
	res := if method == 'post' {
		u.post() or { return error('request failed: ${err.msg()}') }
	} else {
		u.get() or { return error('request failed: ${err.msg()}') }
	}
	jar.update(bigo_url_host(url), res.headers)
	body := if res.data.len > bigo_max_body {
		res.data[..bigo_max_body]
	} else {
		res.data
	}
	return BigoFetch{
		status:  res.stcode
		body:    body
		headers: res.headers
		bytes:   res.data.len
		url:     url
	}
}

fn (c &BigoClient) fetch_ua(url string, jar &CookieJar, ua string) !BigoFetch {
	return c.fetch_ua_req(url, jar, ua, false)
}

// fetch_ua_direct is fetch_ua with an explicit empty proxy (direct connect).
fn (c &BigoClient) fetch_ua_direct(url string, jar &CookieJar, ua string) !BigoFetch {
	return c.fetch_ua_req(url, jar, ua, true)
}

fn (c &BigoClient) fetch_ua_req(url string, jar &CookieJar, ua string, direct bool) !BigoFetch {
	f := c.fetch_raw_req(url, jar, ua, 'get', '', '', []string{}, direct)!
	if f.status >= 300 && f.status < 400 {
		loc := bigo_header_value(f.headers, 'location') or { '' }
		if loc != '' {
			return error('redirect blocked (${f.status}) -> ${loc}')
		}
		return error('redirect blocked (${f.status})')
	}
	if f.status == 403 || f.status == 429 {
		return error('rate limited (${f.status})')
	}
	if f.status != 200 && f.status != 202 {
		return error('http ${f.status}')
	}
	if f.status == 200 && f.body.len == 0 {
		return error('empty response')
	}
	return f
}

fn (c &BigoClient) set_curl_options(u &curlv.Curl, direct bool) {
	timeout := if c.opts.timeout_seconds > 0 { c.opts.timeout_seconds } else { 15 }
	C.curl_easy_setopt(u.ch, C.CURLOPT_TIMEOUT, voidptr(timeout))
	C.curl_easy_setopt(u.ch, C.CURLOPT_CONNECTTIMEOUT, voidptr(8))
	C.curl_easy_setopt(u.ch, C.CURLOPT_ACCEPT_ENCODING, voidptr('gzip, deflate, br'.str))
	if direct || c.opts.proxy_disabled {
		// An explicit empty proxy disables libcurl's environment lookup.
		C.curl_easy_setopt(u.ch, C.CURLOPT_PROXY, voidptr(''.str))
	} else {
		p := c.opts.proxy.trim_space()
		if p != '' {
			C.curl_easy_setopt(u.ch, C.CURLOPT_PROXY, voidptr(p.str))
		}
	}
}

fn bigo_header_value(headers []string, name string) ?string {
	key := name.to_lower()
	for line in headers {
		low := line.to_lower()
		if low.starts_with(key + ':') {
			return line[key.len + 1..].trim_space()
		}
	}
	return none
}

// bigo_retry_after picks a bounded wait from rate limit headers. Retry-After
// is seconds; X-RateLimit-Reset may be an epoch, so the result is capped.
fn bigo_retry_after(headers []string, fallback int) int {
	mut n := 0
	for name in ['retry-after', 'x-ratelimit-reset'] {
		v := bigo_header_value(headers, name) or { '' }
		if v.trim_space().int() > 0 {
			n = v.trim_space().int()
			break
		}
	}
	if n <= 0 {
		n = fallback
	}
	if n < 1 {
		n = 1
	}
	if n > 5 {
		n = 5
	}
	return n
}

fn bigo_url_scheme(u string) string {
	if i := u.index('://') {
		return u[..i].to_lower()
	}
	return 'https'
}

fn bigo_url_host(u string) string {
	mut s := u.trim_space()
	if s == '' {
		return ''
	}
	if i := s.index('://') {
		s = s[i + 3..]
	} else if s.starts_with('//') {
		s = s[2..]
	}
	i := s.index_any('/?#')
	if i >= 0 {
		s = s[..i]
	}
	if at := s.last_index('@') {
		s = s[at + 1..]
	}
	if s.starts_with('[') {
		if close := s.index(']') {
			return s[1..close].to_lower()
		}
	}
	if colon := s.last_index(':') {
		port := s[colon + 1..]
		if bigo_all_digits(port) {
			s = s[..colon]
		}
	}
	return s.to_lower()
}

fn bigo_all_digits(s string) bool {
	if s == '' {
		return false
	}
	for c in s {
		if c < `0` || c > `9` {
			return false
		}
	}
	return true
}

fn bigo_url_origin(u string) string {
	return '${bigo_url_scheme(u)}://${bigo_url_host(u)}'
}

// effective_proxy mirrors curl's environment precedence for display and
// tests. libcurl itself reads the same environment when no explicit proxy is
// set on the easy handle.
pub fn effective_proxy(proxy string, disabled bool) string {
	if disabled {
		return ''
	}
	p := proxy.trim_space()
	if p != '' {
		return p
	}
	for name in ['https_proxy', 'HTTPS_PROXY', 'all_proxy', 'ALL_PROXY'] {
		v := os.getenv(name).trim_space()
		if v != '' {
			return v
		}
	}
	return ''
}

pub fn mask_proxy(proxy string) string {
	p := proxy.trim_space()
	if p == '' {
		return ''
	}
	at := p.last_index('@') or { return p }
	scheme_end := p.index('://') or { return p }
	if at > scheme_end {
		return p[..scheme_end + 3] + '***@' + p[at + 1..]
	}
	return p
}

pub fn validate_proxy(proxy string) ! {
	p := proxy.trim_space()
	if p == '' {
		return
	}
	u := urllib.parse(p) or { return error('invalid proxy URL: ${p}') }
	if u.scheme !in ['http', 'https', 'socks4', 'socks4a', 'socks5', 'socks5h'] {
		return error('unsupported proxy scheme: ${u.scheme}')
	}
	if u.host.trim_space() == '' {
		return error('proxy host is empty')
	}
}

// CookieJar keeps in-memory session cookies for a single search request. No
// cookie is persisted to disk.
struct CookieJar {
mut:
	mu   &sync.Mutex = unsafe { nil }
	data map[string]map[string]string
}

fn new_cookie_jar() &CookieJar {
	return &CookieJar{
		mu:   sync.new_mutex()
		data: map[string]map[string]string{}
	}
}

fn (j &CookieJar) seed(domain string, name string, value string) {
	j.mu.lock()
	defer {
		j.mu.unlock()
	}
	d := domain.to_lower().trim_left('.')
	if d == '' || name == '' {
		return
	}
	if d !in j.data {
		j.data[d] = map[string]string{}
	}
	j.data[d][name] = value
}

fn (j &CookieJar) header(host string) string {
	j.mu.lock()
	defer {
		j.mu.unlock()
	}
	h := host.to_lower()
	mut names := []string{}
	mut values := map[string]string{}
	for domain, cookies in j.data {
		if h == domain {
			for name, value in cookies {
				if name !in values {
					names << name
					values[name] = value
				}
			}
		}
	}
	for domain, cookies in j.data {
		if domain == h || !h.ends_with('.' + domain) {
			continue
		}
		for name, value in cookies {
			if name !in values {
				names << name
				values[name] = value
			}
		}
	}
	names.sort()
	mut parts := []string{}
	for name in names {
		parts << '${name}=${values[name]}'
	}
	return parts.join('; ')
}

fn (j &CookieJar) update(host string, headers []string) {
	j.mu.lock()
	defer {
		j.mu.unlock()
	}
	h := host.to_lower()
	for line in headers {
		if !line.to_lower().starts_with('set-cookie:') {
			continue
		}
		raw := line['set-cookie:'.len..].trim_space()
		parts := raw.split(';')
		if parts.len == 0 {
			continue
		}
		first := parts[0].trim_space()
		eq := first.index_u8(`=`)
		if eq <= 0 {
			continue
		}
		name := first[..eq].trim_space()
		value := first[eq + 1..].trim_space()
		if name == '' {
			continue
		}
		mut domain := h
		mut expired := false
		for attr in parts[1..] {
			a := attr.trim_space()
			al := a.to_lower()
			if al.starts_with('domain=') {
				d := a['domain='.len..].trim_space().trim_left('.').to_lower()
				if d != '' {
					domain = d
				}
			} else if al == 'max-age=0' || al.starts_with('max-age=-') {
				expired = true
			} else if al.starts_with('expires=') && al.contains('1970') {
				expired = true
			}
		}
		if expired {
			if domain in j.data {
				j.data[domain].delete(name)
			}
			continue
		}
		if domain !in j.data {
			j.data[domain] = map[string]string{}
		}
		j.data[domain][name] = value
	}
}
