module haplug

import encoding.base64
import sync
import touse.htmpar

struct BigoHtmlState {
mut:
	mu      &sync.Mutex = unsafe { nil }
	checked bool
	ok      bool
}

fn new_bigo_html_state() &BigoHtmlState {
	return &BigoHtmlState{
		mu: sync.new_mutex()
	}
}

fn (s &BigoHtmlState) available() bool {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	if !s.checked {
		s.checked = true
		if htmpar.gumbo_libok() || htmpar.gumbo_dyn_init('') == 0 {
			s.ok = true
		}
	}
	return s.ok
}

fn bigo_block_reason(engine string, body string) string {
	low := body.to_lower()
	match engine {
		'google' {
			if low.contains('httpservice/retry/enablejs') || low.contains('enablejs') {
				return 'google requires JavaScript'
			}
			if low.contains('consent.google.com') || low.contains('before you continue')
				|| low.contains('unusual traffic') || low.contains('/sorry/') {
				return 'consent or captcha required'
			}
		}
		'yandex' {
			if low.contains('showcaptcha') || low.contains('captcha')
				|| low.contains('verification') {
				return 'captcha required'
			}
		}
		'ddg' {
			if low.contains('anomaly-modal') || low.contains('anomaly')
				|| low.contains('robot') || low.contains('captcha') {
				return 'blocked by anomaly check'
			}
		}
		'bing' {
			if low.contains('b_captcha') || low.contains('showcaptcha')
				|| low.contains('verify you are human') {
				return 'captcha required'
			}
		}
		else {}
	}
	return ''
}

// bigo_ddg_lite_blocked looks for the actual anomaly payload. The generic
// bigo_block_reason('ddg', ...) also matches the substring "robot", which
// every lite results page contains as <meta name="robots">.
fn bigo_ddg_lite_blocked(body string) bool {
	low := body.to_lower()
	return low.contains('anomaly-modal') || low.contains('anomaly')
}

fn bigo_bing_no_results(body string) bool {
	low := body.to_lower()
	if low.contains('class="b_algo"') {
		return false
	}
	return low.contains('there are no results') || low.contains('class="b_no"')
}

fn bigo_bing_challenge(body string) bool {
	low := body.to_lower()
	return low.contains('challenge/verify') || low.contains('verifyendpoint')
		|| low.contains('captchasuccesspostmessage')
}

fn bigo_google_has_container(body string) bool {
	low := body.to_lower()
	return low.contains('id="rso"') || low.contains('id="search"')
}

fn bigo_google_sorry(body string) bool {
	low := body.to_lower()
	return low.contains('/sorry/') || low.contains('sorry.google.com')
		|| low.contains('unusual traffic') || low.contains('recaptcha')
}

fn bigo_html_has_class(n htmpar.GumboNodeRef, class string) bool {
	if n.is_nil() {
		return false
	}
	for part in n.attr('class').fields() {
		if part == class {
			return true
		}
	}
	return false
}

fn bigo_html_find_id(n htmpar.GumboNodeRef, id string, mut out []htmpar.GumboNodeRef, depth int) {
	if depth > 200 || n.is_nil() {
		return
	}
	if n.attr('id') == id {
		out << n
	}
	for child in n.children() {
		bigo_html_find_id(child, id, mut out, depth + 1)
	}
}

fn bigo_html_find_class(n htmpar.GumboNodeRef, class string, mut out []htmpar.GumboNodeRef, depth int) {
	if depth > 200 || n.is_nil() {
		return
	}
	if bigo_html_has_class(n, class) {
		out << n
	}
	for child in n.children() {
		bigo_html_find_class(child, class, mut out, depth + 1)
	}
}

fn bigo_html_find_tag(n htmpar.GumboNodeRef, tag string, mut out []htmpar.GumboNodeRef, depth int) {
	if depth > 200 || n.is_nil() {
		return
	}
	if n.tag_name() == tag {
		out << n
	}
	for child in n.children() {
		bigo_html_find_tag(child, tag, mut out, depth + 1)
	}
}

fn bigo_html_first_class(n htmpar.GumboNodeRef, class string) ?htmpar.GumboNodeRef {
	if n.is_nil() {
		return none
	}
	if bigo_html_has_class(n, class) {
		return n
	}
	for child in n.children() {
		if found := bigo_html_first_class(child, class) {
			return found
		}
	}
	return none
}

fn bigo_html_first_tag(n htmpar.GumboNodeRef, tag string) ?htmpar.GumboNodeRef {
	if n.is_nil() {
		return none
	}
	if n.tag_name() == tag {
		return n
	}
	for child in n.children() {
		if found := bigo_html_first_tag(child, tag) {
			return found
		}
	}
	return none
}

fn bigo_html_collect_text(n htmpar.GumboNodeRef, mut parts []string, depth int) {
	if depth > 200 || n.is_nil() {
		return
	}
	t := n.type_id()
	if t == 2 || t == 5 {
		parts << n.text()
	}
	for child in n.children() {
		bigo_html_collect_text(child, mut parts, depth + 1)
	}
}

fn bigo_html_text(n htmpar.GumboNodeRef) string {
	mut parts := []string{}
	bigo_html_collect_text(n, mut parts, 0)
	return bigo_normalize_space(parts.join(' '))
}

fn bigo_html_pick_link(block htmpar.GumboNodeRef, preferred htmpar.GumboNodeRef) ?htmpar.GumboNodeRef {
	if found := bigo_html_first_tag(preferred, 'a') {
		return found
	}
	return bigo_html_first_tag(block, 'a')
}

fn bigo_html_link_url(a htmpar.GumboNodeRef, base string) string {
	if a.is_nil() {
		return ''
	}
	return bigo_resolve_url(base, a.attr('href'))
}

fn bigo_add_result(mut out []BigoResult, mut seen map[string]bool, r BigoResult) {
	if r.url == '' || r.title == '' {
		return
	}
	if r.url in seen {
		return
	}
	seen[r.url] = true
	out << r
}

fn bigo_parse_bing_block(block htmpar.GumboNodeRef, mut out []BigoResult, mut seen map[string]bool) {
	mut title_node := block
	if n := bigo_html_first_tag(block, 'h2') {
		title_node = n
	}
	a := bigo_html_pick_link(block, title_node) or { return }
	url := bigo_bing_decode_url(bigo_html_link_url(a, 'https://www.bing.com/'))
	if url == '' {
		return
	}
	title := bigo_html_text(title_node)
	if title == '' {
		return
	}
	mut snippet := ''
	if p := bigo_html_first_tag(block, 'p') {
		snippet = bigo_trim_snippet(bigo_html_text(p), title)
	}
	mut source := ''
	if c := bigo_html_first_tag(block, 'cite') {
		source = bigo_html_text(c)
	} else if c2 := bigo_html_first_class(block, 'b_attribution') {
		source = bigo_html_text(c2)
	}
	bigo_add_result(mut out, mut seen, BigoResult{
		title:   title
		url:     url
		snippet: snippet
		source:  source
	})
}

// bigo_bing_decode_url unwraps the https://www.bing.com/ck/a?... redirect,
// whose u=a1<base64url> parameter is the real target.
fn bigo_bing_decode_url(url string) string {
	if !url.starts_with('https://www.bing.com/ck/a?') {
		return url
	}
	u := bigo_query_param(url, 'u')
	if !u.starts_with('a1') {
		return url
	}
	target := base64.url_decode_str(u[2..]).trim_space()
	if target == '' || (!target.starts_with('http://') && !target.starts_with('https://')) {
		return url
	}
	return bigo_clean_url(target)
}

fn bigo_parse_bing_html(body string, state &BigoHtmlState) ![]BigoResult {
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
	bigo_html_find_class(root, 'b_algo', mut blocks, 0)
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for block in blocks {
		bigo_parse_bing_block(block, mut out, mut seen)
	}
	if out.len > 0 {
		return out
	}

	// Fallback for Bing class renames: parse h2/a structure inside #b_results.
	mut containers := []htmpar.GumboNodeRef{}
	bigo_html_find_id(root, 'b_results', mut containers, 0)
	for container in containers {
		mut items := []htmpar.GumboNodeRef{}
		bigo_html_find_tag(container, 'li', mut items, 0)
		for item in items {
			if bigo_html_has_class(item, 'b_no') || bigo_html_has_class(item, 'b_ad') {
				continue
			}
			bigo_parse_bing_block(item, mut out, mut seen)
		}
	}
	return out
}

fn bigo_parse_google_html(body string, state &BigoHtmlState) ![]BigoResult {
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
	bigo_html_find_class(root, 'g', mut blocks, 0)
	bigo_html_find_class(root, 'MjjYud', mut blocks, 0)
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for block in blocks {
		mut title_node := block
		if h := bigo_html_first_tag(block, 'h3') {
			title_node = h
		}
		a := bigo_html_pick_link(block, title_node) or { continue }
		url := bigo_html_link_url(a, 'https://www.google.com/')
		if url == '' || bigo_url_host(url) == 'www.google.com' {
			continue
		}
		title := bigo_html_text(title_node)
		if title == '' {
			title = bigo_html_text(a)
		}
		if title == '' {
			continue
		}
		mut snippet := ''
		if s := bigo_html_first_class(block, 'VwiC3b') {
			snippet = bigo_html_text(s)
		} else if s2 := bigo_html_first_class(block, 'IsZvec') {
			snippet = bigo_html_text(s2)
		} else if s3 := bigo_html_first_class(block, 'lEBKkf') {
			snippet = bigo_html_text(s3)
		} else {
			snippet = bigo_trim_snippet(bigo_html_text(block), title)
		}
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   title
			url:     url
			snippet: snippet
		})
	}
	return out
}

fn bigo_parse_yandex_html(body string, state &BigoHtmlState) ![]BigoResult {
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
	bigo_html_find_class(root, 'serp-item', mut blocks, 0)
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for block in blocks {
		if bigo_html_has_class(block, 'Ads') || bigo_html_has_class(block, 'Advertisement') {
			continue
		}
		mut title_node := block
		if n := bigo_html_first_class(block, 'OrganicTitle-Link') {
			title_node = n
		} else if n2 := bigo_html_first_class(block, 'Link') {
			title_node = n2
		}
		a := bigo_html_pick_link(block, title_node) or { continue }
		url := bigo_html_link_url(a, 'https://yandex.com/')
		if url == '' || bigo_url_host(url) == 'yandex.com' {
			continue
		}
		title := bigo_html_text(title_node)
		if title == '' {
			title = bigo_html_text(a)
		}
		if title == '' {
			continue
		}
		mut snippet := ''
		if s := bigo_html_first_class(block, 'OrganicText') {
			snippet = bigo_html_text(s)
		} else if s2 := bigo_html_first_class(block, 'TextContainer') {
			snippet = bigo_html_text(s2)
		} else {
			snippet = bigo_trim_snippet(bigo_html_text(block), title)
		}
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   title
			url:     url
			snippet: snippet
		})
	}
	return out
}

fn bigo_parse_ddg_html(body string, state &BigoHtmlState) ![]BigoResult {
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
	bigo_html_find_class(root, 'result', mut blocks, 0)
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for block in blocks {
		if bigo_html_has_class(block, 'result--ad') {
			continue
		}
		title_node := bigo_html_first_class(block, 'result__a') or { continue }
		url := bigo_html_link_url(title_node, 'https://html.duckduckgo.com/')
		if url == '' || bigo_url_host(url) == 'html.duckduckgo.com'
			|| bigo_url_host(url) == 'duckduckgo.com' {
			continue
		}
		title := bigo_html_text(title_node)
		if title == '' {
			continue
		}
		mut snippet := ''
		if s := bigo_html_first_class(block, 'result__snippet') {
			snippet = bigo_html_text(s)
		}
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   title
			url:     url
			snippet: snippet
		})
	}
	return out
}

// bigo_parse_ddg_lite_html parses the lite endpoint. Every result is a
// result-link anchor followed by a result-snippet cell; both lists are in
// document order, so they pair by index. A result without a snippet keeps an
// empty snippet instead of shifting the following ones.
fn bigo_parse_ddg_lite_html(body string, state &BigoHtmlState) ![]BigoResult {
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
	mut anchors := []htmpar.GumboNodeRef{}
	bigo_html_find_tag(root, 'a', mut anchors, 0)
	mut snippet_nodes := []htmpar.GumboNodeRef{}
	bigo_html_find_class(root, 'result-snippet', mut snippet_nodes, 0)
	mut snippets := []string{}
	for node in snippet_nodes {
		snippets << bigo_html_text(node)
	}
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	mut idx := 0
	for a in anchors {
		if !bigo_html_has_class(a, 'result-link') {
			continue
		}
		mut snippet := ''
		if idx < snippets.len {
			snippet = snippets[idx]
		}
		idx++
		url := bigo_clean_url(bigo_resolve_url('https://lite.duckduckgo.com/', a.attr('href')))
		if url == '' || bigo_url_host(url) == 'lite.duckduckgo.com'
			|| bigo_url_host(url) == 'duckduckgo.com' {
			continue
		}
		title := bigo_html_text(a)
		if title == '' {
			continue
		}
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   title
			url:     url
			snippet: snippet
		})
	}
	return out
}

fn bigo_parse_brave_html(body string, state &BigoHtmlState) ![]BigoResult {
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
	bigo_html_find_class(root, 'snippet', mut blocks, 0)
	mut out := []BigoResult{}
	mut seen := map[string]bool{}
	for block in blocks {
		if block.attr('data-type') != 'web' {
			continue
		}
		a := bigo_html_first_tag(block, 'a') or { continue }
		url := bigo_resolve_url('https://search.brave.com/', a.attr('href'))
		if url == '' {
			continue
		}
		title_node := bigo_html_first_class(block, 'search-snippet-title') or { continue }
		title := bigo_html_text(title_node)
		if title == '' {
			continue
		}
		mut snippet := ''
		if s := bigo_html_first_class(block, 'generic-snippet') {
			snippet = bigo_html_text(s)
		} else if s2 := bigo_html_first_class(block, 'content') {
			snippet = bigo_html_text(s2)
		}
		mut source := ''
		if s := bigo_html_first_class(block, 'snippet-url') {
			source = bigo_html_text(s)
		}
		bigo_add_result(mut out, mut seen, BigoResult{
			title:   title
			url:     url
			snippet: snippet
			source:  source
		})
	}
	return out
}
