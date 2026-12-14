module haplug

import vcp.json
import time

// bigo_fp_urls is the built-in probe list for --fpcheck. Each endpoint echoes
// the TLS and HTTP/2 fingerprint that a search engine sees on the wire.
pub const bigo_fp_urls = [
	'https://tls.peet.ws/api/all'
	'https://tls.browserleaks.com/json'
	'https://tls.peet.ws/api/clean'
]

// bigo_fp_chrome_* are reference values for the browser profile claimed by
// bigo_user_agent (Chrome/Chromium). Cipher hashes are stable across recent
// builds; extension hashes change per build, so known values are listed. The
// last extension hash is what touse/curlv's curl-impersonate chrome131 profile
// emits.
const bigo_fp_chrome_ja4_ciphers = ['8daaf6152771']
const bigo_fp_chrome_ja4_exts = ['b1ff8ab2d16f', 'd8a2da3f94cd', 'cb7bf5808d99', '806a8c22fdea', '02713d6af862']
const bigo_fp_chrome_http2 = '1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p'

// Score weights. TLS is the hardest layer to spoof and dominates; HTTP/2 is the
// next independent layer; echoed headers are the easiest and count least.
const bigo_fp_tls_max = 55
const bigo_fp_h2_max = 25
const bigo_fp_header_max = 20
const bigo_fp_match_score = 85
const bigo_fp_wire_score = 40

// BigoFpReport is one --fpcheck batch result.
pub struct BigoFpReport {
pub mut:
	verdict    string
	score      int
	scored     int
	endpoints  []BigoFpResult
	elapsed_ms i64
	bytes      int
}

// BigoFpResult is one probe endpoint row.
pub struct BigoFpResult {
pub mut:
	url          string
	verdict      string
	score        int
	err          string
	ja4          string
	ja3_hash     string
	akamai       string
	http_ver     string
	user_agent   string
	ip           string
	tls_score    int
	h2_score     int
	header_score int
	tls_max      int
	h2_max       int
	header_max   int
	elapsed_ms   i64
	bytes        int
}

// BigoFpDoc accepts both the nested peet /api/all shape and the flat
// browserleaks /json and peet /api/clean shape. Missing fields stay empty.
pub struct BigoFpDoc {
pub:
	user_agent   string
	http_version string
	ja4          string
	ja3_hash     string
	akamai       string
	akamai_text  string
	ip           string
	tls          BigoFpTls
	http2        BigoFpHttp2
}

pub struct BigoFpTls {
pub:
	ja4      string
	ja3_hash string
}

pub struct BigoFpHttp2 {
pub:
	akamai_fingerprint string
}

// BigoFpJa4 is the parsed structure of a JA4 string.
struct BigoFpJa4 {
	version     string
	sni         bool
	ciphers     int
	exts        int
	alpn        string
	cipher_hash string
	ext_hash    string
}

// bigo_fp_check probes every built-in endpoint once. It uses the same client,
// proxy, timeout and user agent as a search, so the result describes what the
// engines actually see.
pub fn bigo_fp_check(opts BigoOptions) BigoFpReport {
	client := new_bigo_client(opts)
	client.ensure_init()
	return bigo_fp_probe_all(client)
}

fn bigo_fp_probe_all(client &BigoClient) BigoFpReport {
	mut ch := chan BigoFpResult{cap: bigo_fp_urls.len}
	for url in bigo_fp_urls {
		spawn bigo_fp_probe(client, url, ch)
	}
	mut by_url := map[string]BigoFpResult{}
	for _ in 0 .. bigo_fp_urls.len {
		row := <-ch
		by_url[row.url] = row
	}
	mut endpoints := []BigoFpResult{}
	mut total_bytes := 0
	mut slowest := i64(0)
	mut scored := 0
	mut score_sum := 0
	for url in bigo_fp_urls {
		if row := by_url[url] {
			endpoints << row
			total_bytes += row.bytes
			if row.elapsed_ms > slowest {
				slowest = row.elapsed_ms
			}
			if row.ja4 != '' {
				scored++
				score_sum += row.score
			}
		}
	}
	mut score := 0
	if scored > 0 {
		score = int(f64(score_sum) / f64(scored) + 0.5)
	}
	return BigoFpReport{
		verdict:    bigo_fp_aggregate(endpoints)
		score:      score
		scored:     scored
		endpoints:  endpoints
		elapsed_ms: slowest
		bytes:      total_bytes
	}
}

fn bigo_fp_probe(client &BigoClient, url string, ch chan BigoFpResult) {
	sw := time.new_stopwatch()
	mut row := BigoFpResult{
		url: url
	}
	jar := new_cookie_jar()
	f := client.fetch(url, jar) or {
		row.err = err.msg()
		row.verdict = 'unknown'
		row.elapsed_ms = sw.elapsed().milliseconds()
		ch <- row
		return
	}
	row = bigo_fp_parse_row(url, f.body) or {
		row.bytes = f.bytes
		row.err = err.msg()
		row.verdict = 'unknown'
		row.elapsed_ms = sw.elapsed().milliseconds()
		ch <- row
		return
	}
	row.bytes = f.bytes
	row.elapsed_ms = sw.elapsed().milliseconds()
	ch <- row
}

fn bigo_fp_parse_row(url string, body string) !BigoFpResult {
	doc := json.decode[BigoFpDoc](body) or { return error('invalid probe response') }
	mut row := BigoFpResult{
		url:        url
		ja4:        bigo_fp_first(doc.ja4, doc.tls.ja4)
		ja3_hash:   bigo_fp_first(doc.ja3_hash, doc.tls.ja3_hash)
		akamai:     bigo_fp_compact(bigo_fp_first(doc.akamai_text, bigo_fp_first(doc.akamai, doc.http2.akamai_fingerprint)))
		http_ver:   doc.http_version
		user_agent: doc.user_agent
		ip:         bigo_fp_strip_port(doc.ip)
	}
	bigo_fp_score_row(mut row)
	row.verdict = bigo_fp_verdict(row.ja4, row.user_agent, row.http_ver, row.score)
	return row
}

fn bigo_fp_score_row(mut row BigoFpResult) {
	if row.ja4 == '' {
		return
	}
	row.tls_max = bigo_fp_tls_max
	row.h2_max = bigo_fp_h2_max
	row.header_max = bigo_fp_header_max
	row.tls_score = bigo_fp_tls_points(row.ja4)
	if row.akamai != '' {
		row.h2_score = bigo_fp_h2_points(row.akamai)
	} else {
		row.h2_max = 0
	}
	if row.user_agent != '' {
		if row.user_agent.trim_space() == bigo_user_agent {
			row.header_score += 12
		}
	} else {
		row.header_max -= 12
	}
	if row.http_ver != '' {
		if bigo_fp_protocol_ok(row.http_ver) {
			row.header_score += 8
		}
	} else {
		row.header_max -= 8
	}
	available := row.tls_max + row.h2_max + row.header_max
	earned := row.tls_score + row.h2_score + row.header_score
	if available > 0 {
		row.score = bigo_fp_percent(earned, available)
	}
}

fn bigo_fp_parse_ja4(ja4 string) ?BigoFpJa4 {
	parts := ja4.trim_space().split('_')
	if parts.len < 2 {
		return none
	}
	header := parts[0]
	if header.len < 8 || header[0] != `t` {
		return none
	}
	return BigoFpJa4{
		version:     header[1..3]
		sni:         header[3] == `d`
		ciphers:     header[4..6].int()
		exts:        header[6..8].int()
		alpn:        if header.len > 8 { header[8..] } else { '' }
		cipher_hash: parts[1].to_lower()
		ext_hash:    if parts.len > 2 { parts[2].to_lower() } else { '' }
	}
}

fn bigo_fp_tls_points(ja4 string) int {
	j := bigo_fp_parse_ja4(ja4) or { return 0 }
	mut points := 0
	if j.version == '13' {
		points += 2
	}
	if j.sni {
		points += 1
	}
	if j.alpn == 'h2' {
		points += 2
	}
	if j.ciphers >= 15 && j.ciphers <= 17 {
		points += 3
	}
	if j.exts >= 16 && j.exts <= 17 {
		points += 2
	}
	if j.cipher_hash in bigo_fp_chrome_ja4_ciphers {
		points += 30
	}
	if j.ext_hash in bigo_fp_chrome_ja4_exts {
		points += 15
	}
	return points
}

fn bigo_fp_h2_points(akamai string) int {
	parts := bigo_fp_compact(akamai).split('|')
	ref := bigo_fp_chrome_http2.split('|')
	if parts.len != ref.len {
		return 0
	}
	mut points := 0
	if parts[0] == ref[0] {
		points += 10
	}
	if parts[1] == ref[1] {
		points += 5
	}
	if parts[2] == ref[2] {
		points += 2
	}
	if parts[3] == ref[3] {
		points += 8
	}
	return points
}

fn bigo_fp_percent(earned int, available int) int {
	if available <= 0 {
		return 0
	}
	return int(f64(earned) * 100.0 / f64(available) + 0.5)
}

fn bigo_fp_compact(s string) string {
	return s.replace(' ', '')
}

fn bigo_fp_first(a string, b string) string {
	return if a != '' { a } else { b }
}

fn bigo_fp_strip_port(ip string) string {
	s := ip.trim_space()
	if s == '' {
		return ''
	}
	if s.starts_with('[') {
		if close := s.index(']') {
			return s[1..close]
		}
	}
	if s.count(':') == 1 {
		colon := s.index_u8(`:`)
		port := s[colon + 1..]
		if bigo_all_digits(port) {
			return s[..colon]
		}
	}
	return s
}

// bigo_fp_verdict rates one endpoint. A user agent or protocol contradiction is
// a mismatch; otherwise the score band decides. A browser cipher hash is not
// required for "match" because extension hashes change between Chrome builds,
// but cipher+structure+HTTP2+headers is enough to clear the match threshold.
fn bigo_fp_verdict(ja4 string, ua string, http_ver string, score int) string {
	if ja4.trim_space() == '' {
		return 'unknown'
	}
	echoed_ua := ua.trim_space()
	if echoed_ua != '' && echoed_ua != bigo_user_agent {
		return 'mismatch'
	}
	if !bigo_fp_protocol_ok(http_ver) {
		return 'mismatch'
	}
	if score >= bigo_fp_match_score {
		return 'match'
	}
	if score >= bigo_fp_wire_score {
		return 'wire-only'
	}
	return 'mismatch'
}

fn bigo_fp_protocol_ok(v string) bool {
	h := v.trim_space().to_lower()
	return h == '' || h == 'h2' || h == 'http/2' || h == 'http/2.0'
}

fn bigo_fp_rank(verdict string) int {
	return match verdict {
		'match' { 3 }
		'wire-only' { 2 }
		'mismatch' { 1 }
		else { 0 }
	}
}

fn bigo_fp_aggregate(rows []BigoFpResult) string {
	mut best := 'unknown'
	for row in rows {
		if row.verdict == 'unknown' {
			continue
		}
		if row.verdict == 'mismatch' {
			return 'mismatch'
		}
		if bigo_fp_rank(row.verdict) > bigo_fp_rank(best) {
			best = row.verdict
		}
	}
	return best
}

fn bigo_fp_reason(verdict string) string {
	return match verdict {
		'match' { 'browser headers and browser wire fingerprint' }
		'wire-only' { 'browser-like layers only; the TLS profile does not match' }
		'mismatch' { 'user agent or protocol contradicts the claimed browser' }
		else { 'no usable fingerprint' }
	}
}

// bigo_fp_report_text formats a batch for the --fpcheck command line.
pub fn bigo_fp_report_text(report BigoFpReport) string {
	mut counts := map[string]int{}
	for row in report.endpoints {
		counts[row.verdict] = counts[row.verdict] + 1
	}
	mut lines := []string{}
	lines << 'bigo fingerprint check: ${report.verdict}, browser match ${report.score}%'
	lines << '  ${report.endpoints.len} endpoints, ${report.scored} scored, slowest ${report.elapsed_ms} ms, ${bigo_format_bytes(report.bytes)} downloaded'
	lines << '  match ${counts['match']}  wire-only ${counts['wire-only']}  mismatch ${counts['mismatch']}  unknown ${counts['unknown']}'
	for row in report.endpoints {
		lines << ''
		lines << '  ${row.url}  [${row.verdict} ${row.score}%]'
		lines << '    note     ${bigo_fp_reason(row.verdict)}'
		lines << '    time     ${row.elapsed_ms} ms'
		lines << '    bytes    ${bigo_format_bytes(row.bytes)}'
		if row.err != '' {
			lines << '    error    ${row.err}'
			continue
		}
		lines << '    layers   tls ${row.tls_score}/${row.tls_max}  http2 ${row.h2_score}/${row.h2_max}  headers ${row.header_score}/${row.header_max}'
		if row.ja4 != '' {
			lines << '    ja4      ${row.ja4}'
		}
		if row.ja3_hash != '' {
			lines << '    ja3      ${row.ja3_hash}'
		}
		if row.akamai != '' {
			lines << '    http2    ${row.akamai}'
		}
		if row.http_ver != '' {
			lines << '    protocol ${row.http_ver}'
		}
		if row.ip != '' {
			lines << '    ip       ${row.ip}'
		}
		if row.verdict == 'mismatch' && row.user_agent != '' {
			lines << '    ua       ${row.user_agent}'
		}
	}
	return lines.join('\n')
}
