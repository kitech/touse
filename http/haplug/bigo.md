# bigo

`bigo` is a keyless search aggregator served by haddy under `/bigo/`. It
fetches public search result pages, normalizes the results server-side, and
renders plain HTML. There is no API key, no account, and no persistent cookie.
No third-party probe is contacted unless the `--fpcheck` CLI mode is used.

## Routes

| Route | Purpose |
|---|---|
| `/bigo` | Search form |
| `/bigo/` | Search form |
| `/bigo/search` | Execute a search |
| `/bigo/static/bigo.css` | Embedded stylesheet |
| `/bigo/static/bigo.js` | Optional checkbox helper |

The form uses GET:

```text
q             search text
engine        bing, google, yandex, ddg, ddg-lite, brave, github (repeatable)
mode          selected, all, or none (none only on the form page)
```

Check all and Clear are submit buttons in their own form: `mode=all` checks
every engine and `mode=none` clears them, and the page reloads with the new
state. The heading line shows a JS feature probe such as
`[js:on gid:1 tag:1 ael:1 oc:1 chk:1 ih:1 json:1]`; `[js:off]` means
JavaScript is disabled.

`/bigo` is public. It is not protected by the admin token. Requests are counted
by the normal `/adm/status` statistics because the wrapper chain is:

```text
stats -> bigo -> admin -> store
```

Each engine heading shows its backend elapsed time and downloaded bytes, even
when the engine returns an error. The `js n/ms/lines` part is the warm-up:
number of scripts, total JavaScript execution time and total source lines. A
summary line shows the slowest engine time and total downloaded bytes.

## CLI

```text
--nobigo          disable /bigo (default: enabled)
--proxy <url>     proxy for outbound search requests
--proxy off       ignore curl proxy environment variables
--ghkey <token>   GitHub API token for the github engine (default: $GHKEY)
--serperkey <key> Serper.dev key for the google fallback (default: $SERPER_API_KEY)
--serpkey <key>   SerpApi key for the yandex fallback (default: $SERPAPI_KEY)
--fpcheck         run the fingerprint batch and exit
--noadm           disable /adm (default: enabled)
```

`--proxy` only affects bigo outbound requests. It does not change static
files, `/fm`, or `/adm`.

Environment variables are honored when `--proxy` is not set:

```text
https_proxy
HTTPS_PROXY
all_proxy
ALL_PROXY
no_proxy / NO_PROXY
GHKEY             GitHub API token for the github engine (optional)
```

`http_proxy` is only used for http:// URLs by libcurl, so it is not the primary
setting for these HTTPS search endpoints.

`GHKEY` is read only by the GitHub engine. The value is sent to
`api.github.com` only, never logged and never stored.

## Engine policy

Only English main-site endpoints are used. Country redirects are rejected.

| Engine | Endpoint |
|---|---|
| Bing | `https://www.bing.com/search` |
| Google | `https://www.google.com/search` |
| Yandex | `https://yandex.com/search/` |
| DuckDuckGo | `https://html.duckduckgo.com/html/` |
| DuckDuckGo Lite | `https://lite.duckduckgo.com/lite/` |
| Brave | `https://search.brave.com/search` |
| GitHub | `https://github.com/search` |

### Bing

Primary path is RSS:

```text
https://www.bing.com/search?format=rss&q=<q>&ensearch=1&setmkt=en-US&setlang=en-US&cc=US&mkt=en-US&adlt=off
```

Fallback host:

```text
https://www2.bing.com/search?...
```

HTML fallback:

```text
https://www.bing.com/search?q=<q>&ensearch=1&setmkt=en-US&setlang=en-US&cc=US&form=QBRE&mkt=en-US&adlt=off
```

Bing seed cookies are not set. In testing, `ENSEARCH=BENVER=1` caused Bing to
serve a no-results template through the proxy.

RSS results are returned immediately. HTML is only tried when RSS fails or
returns zero items. Bing needs `form=QBRE` to return its normal result page;
without it Bing may serve a no-results template. A Bing HTML page containing
`There are no results` or `class="b_no"` is reported as `no results`, but only
when no `class="b_algo"` result block is present. Both HTML hosts are tried in
order (`www.bing.com`, then `www2.bing.com`), because one host may serve the
no-results template while the other still answers. The `mkt=en-US&adlt=off`
parameters are Bing's recommended market and safe-search settings.

If `li.b_algo` is missing but `#b_results` contains `li > h2 > a` blocks, bigo
uses that structural fallback to handle Bing class renames. Challenge markers
such as `challenge/verify`, `verifyEndpoint`, and `captchaSuccessPostMessage`
are reported as `bing challenge required`.

When every HTML attempt returns a thin page with no results (and no explicit
challenge), bigo runs that page's inline scripts with the warm-up JS shim,
seeds the resulting cookies and retries the same URL once. Bing uses this
two-phase cookie computation for suspicious clients (SearXNG #2641).

Bing result links may be `https://www.bing.com/ck/a?...` redirects. The parser
decodes the `u=a1<base64url>` parameter to the real target and shows the
`cite` text as the source label. If decoding fails the redirect link is kept.

If the first Bing HTML attempt returns zero results, bigo retries once with the
NetSurf user agent:

```text
Mozilla/5.0 (Arch Linux; X11; Linux) NetSurf/3.11
```

This matches the browser that was verified against the same proxy exit.

### Google

```text
https://www.google.com/search?q=<q>&hl=en&gl=us&gbv=1&num=10
```

`gbv=1` requests Google's basic HTML variant, which has minimal JavaScript
protection.

Seed cookie:

```text
CONSENT=YES+
SOCS=CAI
```

Google may return an `enablejs` challenge. That is reported as:

```text
google requires JavaScript
```

No full-page link scan is performed. A page without `id="rso"` or
`id="search"` is reported as:

```text
google returned no result container
```

The `enablejs` page is Google SearchGuard/BotGuard. bigo tries to execute its
inline scripts with `touse/qjs` and a minimal browser shim. The shim supplies
`window`, `document`, `location`, `navigator`, `screen`, `performance`,
`trustedTypes`, storage, timers, and Google's `google` object. It captures the
`SG_SS` cookie and the challenge redirect, then retries once with `curlv`.

If Google responds with `/sorry/index`, `unusual traffic`, or reCAPTCHA, bigo
reports:

```text
google sorry/captcha
```

It does not attempt to solve the captcha.

### Yandex

```text
https://yandex.com/search/?text=<q>&lang=en&lr=84&tmpl_version=releases&web=1&frame=1&searchid=3131712
```

reCAPTCHA / `showcaptchafast` is reported as-is:

```text
captcha required
```

When the proxied attempt hits the captcha, a rate limit or an error, bigo
repeats the request once without a proxy (direct connection), like Bing.

No attempt is made to solve or replay a challenge.

### DuckDuckGo

```text
https://html.duckduckgo.com/html/?q=<q>&kl=us-en
```

Selectors:

```text
div.result.results_links
a.result__a
a.result__snippet
```

`202` or an `anomaly` page is reported as:

```text
blocked by anomaly check
```

The `ddg-lite` engine below uses the lite endpoint with the curl-impersonate
build; plain libcurl still receives the anomaly page there.

Before searching, bigo posts the html search form (`q=<q>&b=`) with
`Content-Type: application/x-www-form-urlencoded`, a same-origin `Referer` and
the cookies `kl=en-us; df=m`, as SearXNG does; if the POST yields no results
the GET above is still tried.

### DuckDuckGo Lite

```text
https://lite.duckduckgo.com/lite/?q=<q>&kl=us-en
```

Selectors:

```text
a.result-link
td.result-snippet
span.link-text
```

`ddg-lite` is a separate engine; `ddg` above is unchanged. The lite page
answers `200` only when the request carries a browser TLS and HTTP/2
fingerprint. Plain libcurl returns `202`:

```text
blocked by anomaly check
```

so this engine needs a `-d curlfp` build (`http/build.sh`), which applies the
`chrome131` impersonation profile. `POST` is not used; it returns `403`.

Result links are `//duckduckgo.com/l/?uddg=...`; the `uddg` target is decoded.

### Brave

```text
https://search.brave.com/search?q=<q>&source=web
```

Selectors:

```text
div.snippet[data-type="web"]
div.title.search-snippet-title
div.generic-snippet
div.content
cite.snippet-url
a[href="/go/v1/..."]
```

Brave result links are kept as Brave's `/go/v1/...` redirect URLs under
`search.brave.com`. bigo does not follow them server-side; clicking a result
lets Brave redirect to the target. The `cite.snippet-url` text is shown as the
source label.

Brave rate-limits by client IP and answers `429` with a captcha page. bigo
first fetches the `search.brave.com` home page so the search carries session
cookies, then on `429` waits for a bounded `Retry-After` (or
`X-RateLimit-Reset`) delay and retries once. A second `429` is reported as
`rate limited (429), retried once`; header or user agent changes do not help
with this limit.

Before the request bigo seeds the same cookies SearXNG sets for Brave:

```text
useLocation=0  country=us  ui_lang=en-us  summarizer=0  safesearch=off
```

### GitHub

API path, used only when a token is available:

```text
https://api.github.com/search/repositories?q=<q>&per_page=10
```

The token comes from `--ghkey` or `$GHKEY`. It is sent to `api.github.com`
only; it is not logged and not stored.

Public search page, used when there is no token or when the API fails:

```text
https://github.com/search?q=<q>&type=repositories
```

The engine falls back to the page for `429`, `403`, `5xx`, a request error, or
an unparsable API body, and the heading shows `HTML fallback`. A successful API
call with zero items is reported as `no results` without a second request.

The page is parsed from the embedded JSON first:

```text
<script data-target="react-app.embeddedData">
payload.blackbirdSearchRoute.results[]
repo.repository.owner_login
repo.repository.name
hl_trunc_description
```

`<em>` highlight tags are stripped from `hl_name` and the description. If the
embedded JSON is missing or invalid, bigo falls back to anchors inside
`search-title` blocks. Results are normalized to `owner/name`, and the URL is
`https://github.com/owner/name`.

Each search creates and frees its own `touse/github` client, because the
library allows one thread per client.

## Redirect policy

bigo does not follow redirects:

```text
301 / 302 / 303 / 307 / 308  ->  redirect blocked
```

The location is included in the error for diagnosis. This prevents a request
from silently moving to `cn.bing.com`, `google.com.hk`, `yandex.ru`, or another
country site.

## HTTP status policy

| Status | Result |
|---|---|
| 200 | parse |
| 202 | engine-specific challenge |
| 301/302/303/307/308 | redirect blocked |
| 403/429 | rate limited |
| other | http N |

## Parsing rules

- HTML is parsed with `touse.htmpar` (Gumbo).
- Bing RSS is parsed with `touse.xml`.
- Results are normalized to title, URL, snippet.
- Tracking parameters and fragments are removed.
- Google `/url?q=` and DuckDuckGo `uddg=` links are decoded.
- Duplicate URLs are removed within each engine.
- There is no full-page generic link fallback. If the result container is
  missing, the engine reports an error instead of showing navigation links.

## Request behavior

- Each request creates a fresh `curlv.Curl`.
- `closews()` is called after each request.
- No `Curl` instance is cached.
- Cookies live in an in-memory `CookieJar` for one search request.
- Timeouts are set through `Curl.ch` and `CURLOPT_TIMEOUT`; `curlv` is not
  modified.
- Response bodies are capped at 2 MiB.
- Bing and Yandex try the normal proxy flow first; when every attempt fails
  they retry the same flow without a proxy (direct connection), but only when
  a proxy is actually in effect.

## Warm-up

Before each engine search, bigo opens the engine home page with the same
cookie jar, runs its scripts in document order with `touse/qjs` and a minimal
DOM shim, and seeds `document.cookie` writes into the jar. Both inline scripts
and linked `<script src>` files are executed; linked files are downloaded with
the same jar (https only). The search request then carries that session state.
Limits:

```text
8 inline scripts per page
4 linked scripts per page
128 KB per script
256 KB total
```

Warm-up is best effort: failures are ignored and never fail the search. In
`mode=all` the seven home pages are opened in parallel, which costs extra
bandwidth per search.

```text
bing      https://www.bing.com/
google    https://www.google.com/ncr
yandex    https://yandex.com/
ddg       https://html.duckduckgo.com/
ddg-lite  https://lite.duckduckgo.com/
brave     https://search.brave.com/
github    https://github.com/
```

Scripts are not time-limited; only their size and count are capped.

## API fallback

When the scrape (including the direct-connect retry) returns no results, the
google and yandex engines always try a third-party SERP API once. Without a
key the provider rejects the call (`401`/`403`), which is merged into the
error text; with a key it can return results.

```text
google  serper.dev    --serperkey  $SERPER_API_KEY
yandex  serpapi.com   --serpkey    $SERPAPI_KEY
```

- Serper: `POST https://google.serper.dev/search`, header `X-API-KEY`,
  JSON body `{"q": "<q>"}`, results in `organic[]`.
- SerpApi: `GET https://serpapi.com/search.json?engine=yandex&q=<q>&api_key=<key>`,
  results in `organic_results[]`.

The engine heading marks API results with the same fallback flag, and the
error text keeps both attempts:

```text
<scrape error>; api: <api error>
```

## Fingerprint check

`--fpcheck` is a standalone command line mode. It runs before any config or
listener is started, prints the batch result and exits. It is not part of the
web handler: there is no page, no form field and no per-search probe.

```sh
haddy- --fpcheck
haddy- --fpcheck --proxy socks5h://127.0.0.1:1080
haddy- --fpcheck --proxy off
```

The probe list is defined in `bigo_fp.v`:

```text
https://tls.peet.ws/api/all
https://tls.browserleaks.com/json
https://tls.peet.ws/api/clean
```

Probes run in parallel through the same `BigoClient` (proxy, timeout and user
agent) with an empty cookie jar and no query string. Each endpoint gets a
0-100% `browser match` score against the Chrome profile claimed by the search
user agent. Fields an endpoint does not echo are removed from the denominator,
so a missing protocol or user agent does not lower the score.

| Layer | Weight | Full score when |
|---|---|---|
| TLS cipher hash | 30 | JA4 cipher hash is a known Chrome value (`8daaf6152771`) |
| TLS extension hash | 15 | JA4 extension hash is a known Chrome value |
| JA4 structure | 10 | TLS 1.3, SNI, ALPN h2, 15-17 ciphers, 16-17 extensions |
| HTTP/2 | 25 | Akamai fingerprint equals Chrome's |
| User agent | 12 | echoed user agent equals the search user agent |
| Protocol | 8 | echoed HTTP version is h2 |

The report score is the average of the endpoints that returned a JA4.

| Verdict | Rule |
|---|---|
| match | score >= 85 and no header/protocol contradiction |
| wire-only | 40 <= score < 85 |
| mismatch | score < 40 or echoed UA/protocol contradicts the claimed browser |
| unknown | no usable JA4 |

Weights follow how bot detection combines layers: JA4 is the current TLS
standard and the strongest signal, HTTP/2 is the next independent layer, and
headers are the easiest to spoof. Cloudflare's JA4 Signals uses a per-JA4
browser ratio (`browser_ratio_1h`) as one feature rather than a hard block, so a
single hash match is not treated as a pass here.

Reference values come from published Chrome captures:

```text
Chrome 120      t13d1516h2_8daaf6152771_b1ff8ab2d16f
Chrome 131-145  t13d1516h2_8daaf6152771_d8a2da3f94cd
Chrome 150+     t13d1516h2_8daaf6152771_806a8c22fdea
Chrome 154      t13d1517h2_8daaf6152771_cb7bf5808d99
HTTP/2          1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p
```

With `-d curlfp`, the `chrome131` profile of the bundled curl-impersonate
emits `t13d1516h2_8daaf6152771_02713d6af862`.

Chrome changes its extension hash between builds, so a newer build can lose the
15 extension points; the cipher hash and HTTP/2 values are stable across the
listed range.

Example output (a curl stack behind a proxy that rewrites HTTP/2):

```text
bigo fingerprint check: wire-only, browser match 46%
  3 endpoints, 3 scored, slowest 2772 ms, 9.3 KB downloaded
  match 0  wire-only 3  mismatch 0  unknown 0

  https://tls.peet.ws/api/all  [wire-only 50%]
    note     browser-like layers only; the TLS profile does not match
    time     2772 ms
    bytes    7.0 KB
    layers   tls 5/55  http2 25/25  headers 20/20
    ja4      t13d2712h2_b4f9224df7c1_cbb9361b6bf9
    http2    1:65536;2:0;4:6291456;6:262144|15663105|0|m,a,s,p
    protocol h2
    ip       77.42.48.118
```

Exit status is 0 for `match` and `wire-only`, 1 for `mismatch` and `unknown`.
With stock `curlv`, expect roughly 50%: the HTTP/2 settings and user agent can
match Chrome, but the JA4 cipher/extension hashes and handshake structure are
libcurl's. With curl-impersonate the same check should reach 85% or more.

## Build and test

```sh
cd http/haddy
~/bprog/vlang-20261206-0.5.0/v test .
~/bprog/vlang-20261206-0.5.0/v -o haddy- haddy.vsh
```

Manual smoke:

```sh
curl 'http://127.0.0.1:8080/bigo/search?q=vlang&mode=all'
```

Command line fingerprint check:

```sh
./haddy- --fpcheck
```

## Known limits

- Bing RSS is a public feed with its own usage terms.
- Google may require JavaScript even with English main-site parameters.
- Yandex may require a captcha.
- DuckDuckGo may return 202 anomaly pages.
- Brave may rate-limit or require verification; result links go through
  `search.brave.com`.
- GitHub search API is rate limited (30 requests/minute with a token); the
  engine falls back to the public page when it is exhausted.
- The GitHub web fallback depends on the `react-app.embeddedData` payload; if
  GitHub renames it, only the `search-title` link fallback remains.
- Google and Yandex have no reliable keyless web-result API; official APIs
  require keys and are paid or restricted.
- The fingerprint probes are third-party services and only run in `--fpcheck`.
