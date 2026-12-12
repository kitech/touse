module haplug

import net.urllib

// BigoEngine describes one public search endpoint. Only the English main
// sites are used; country redirects are rejected by the client.
pub struct BigoEngine {
pub:
	id    string
	label string
	host  string
}

// BigoResult is one normalized search result.
pub struct BigoResult {
pub:
	title   string
	url     string
	snippet string
	source  string
}

// BigoEngineResult is the per-engine outcome shown on the result page.
pub struct BigoEngineResult {
pub mut:
	engine       string
	label        string
	results      []BigoResult
	err          string
	elapsed_ms   i64
	bytes        int
	fallback     bool
	warm_scripts int
	warm_ms      i64
	warm_lines   int
}

pub fn bigo_engine_list() []BigoEngine {
	return [
		BigoEngine{
			id:    'bing'
			label: 'Bing'
			host:  'www.bing.com'
		},
		BigoEngine{
			id:    'google'
			label: 'Google'
			host:  'www.google.com'
		},
		BigoEngine{
			id:    'yandex'
			label: 'Yandex'
			host:  'yandex.com'
		},
		BigoEngine{
			id:    'ddg'
			label: 'DuckDuckGo'
			host:  'html.duckduckgo.com'
		},
		BigoEngine{
			id:    'ddg-lite'
			label: 'DuckDuckGo Lite'
			host:  'lite.duckduckgo.com'
		},
		BigoEngine{
			id:    'brave'
			label: 'Brave'
			host:  'search.brave.com'
		},
		BigoEngine{
			id:    'github'
			label: 'GitHub'
			host:  'github.com'
		},
	]
}

pub fn bigo_engine_ids() []string {
	mut out := []string{}
	for e in bigo_engine_list() {
		out << e.id
	}
	return out
}

pub fn bigo_engine_label(id string) string {
	for e in bigo_engine_list() {
		if e.id == id {
			return e.label
		}
	}
	return id
}

pub fn bigo_engine_host(id string) string {
	for e in bigo_engine_list() {
		if e.id == id {
			return e.host
		}
	}
	return ''
}

// bigo_engine_home is the landing page opened before a search so the request
// carries the cookies a browser would already have.
pub fn bigo_engine_home(id string) string {
	return match id {
		'bing' { 'https://www.bing.com/' }
		'google' { 'https://www.google.com/ncr' }
		'yandex' { 'https://yandex.com/' }
		'ddg' { 'https://html.duckduckgo.com/' }
		'ddg-lite' { 'https://lite.duckduckgo.com/' }
		'brave' { 'https://search.brave.com/' }
		'github' { 'https://github.com/' }
		else { '' }
	}
}

pub fn bigo_bing_urls(q string, rss bool) []string {
	encoded := urllib.query_escape(q)
	tail := if rss {
		'format=rss&q=${encoded}&ensearch=1&setmkt=en-US&setlang=en-US&cc=US&mkt=en-US&adlt=off'
	} else {
		'q=${encoded}&ensearch=1&setmkt=en-US&setlang=en-US&cc=US&form=QBRE&mkt=en-US&adlt=off'
	}
	return [
		'https://www.bing.com/search?${tail}',
		'https://www2.bing.com/search?${tail}',
	]
}

pub fn bigo_engine_url(id string, q string, rss bool) string {
	encoded := urllib.query_escape(q)
	match id {
		'bing' {
			return bigo_bing_urls(q, rss)[0]
		}
		'google' {
			return 'https://www.google.com/search?q=${encoded}&hl=en&gl=us&pws=0&gws_rd=cr&sca_esv=1&adtest=on&adtest-useragent=SAMSUNG-GT-S5230&adtest=preview'
		}
		'yandex' {
			return 'https://yandex.com/search/?text=${encoded}&lang=en&lr=84&tmpl_version=releases&web=1&frame=1&searchid=3131712'
		}
		'ddg' {
			return 'https://html.duckduckgo.com/html/?q=${encoded}&kl=us-en'
		}
		'ddg-lite' {
			return 'https://lite.duckduckgo.com/lite/?q=${encoded}&kl=us-en'
		}
		'brave' {
			return 'https://search.brave.com/search?q=${encoded}&source=web'
		}
		'github' {
			return 'https://github.com/search?q=${encoded}&type=repositories'
		}
		else {
			return ''
		}
	}
}

// bigo_host_allowed is the hard boundary that prevents a country site from
// being used even if a parser or URL helper is changed later.
pub fn bigo_host_allowed(id string, host string) bool {
	h := host.to_lower()
	match id {
		'bing' {
			return h == 'www2.bing.com' || h == 'www.bing.com'
		}
		'google' {
			return h == 'www.google.com'
		}
		'yandex' {
			return h == 'yandex.com'
		}
		'ddg' {
			return h == 'html.duckduckgo.com'
		}
		'ddg-lite' {
			return h == 'lite.duckduckgo.com'
		}
		'brave' {
			return h == 'search.brave.com'
		}
		'github' {
			return h == 'github.com'
		}
		else {
			return false
		}
	}
}

pub fn bigo_normalize_engine(id string) string {
	v := id.trim_space().to_lower()
	match v {
		'bing', 'b' {
			return 'bing'
		}
		'google', 'g' {
			return 'google'
		}
		'yandex', 'y' {
			return 'yandex'
		}
		'ddg', 'duckduckgo', 'd' {
			return 'ddg'
		}
		'ddg-lite', 'ddglite', 'ddg_lite' {
			return 'ddg-lite'
		}
		'brave', 'br' {
			return 'brave'
		}
		'github', 'gh' {
			return 'github'
		}
		else {
			return ''
		}
	}
}

fn bigo_seed_cookies(jar &CookieJar) {
	// No Bing seed cookie: ENSEARCH=BENVER=1 caused Bing to serve a
	// no-results template through this proxy path.
	// Old generic Google consent cookie. If Google still returns a consent
	// page, the engine reports consent required instead of following it.
	jar.seed('google.com', 'CONSENT', 'YES+')
}
