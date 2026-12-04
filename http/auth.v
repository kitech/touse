module http

import encoding.base64
import strconv

const auth_proxy_headers = ['via', 'forwarded', 'x-forwarded-for', 'x-forwarded-proto', 'x-real-ip']

// AuthOptions is passed to AuthHook for every authenticated request.
pub struct AuthOptions {
pub:
	user      string // Basic username; empty without valid credentials
	pass      string // Basic password; empty without valid credentials
	bearer    string // raw Bearer token; empty when not a Bearer request
	path      string // decoded and cleaned request path, without query
	query     string // raw query string, without '?'
	ip        string // direct peer IP, without port
	port      int    // direct peer port; 0 when unavailable
	cookie    string // raw Cookie header
	via_proxy bool   // true when a proxy-related request header is present
	ua        string // raw User-Agent header
	ref       string // raw Referer header
	// headers is a snapshot of all request headers: lowercase names, trimmed
	// values, duplicate names joined with ', '.
	headers map[string]string
}

// AuthHook authorizes one request. Returning false sends 401.
pub type AuthHook = fn (auth AuthOptions) bool

// auth_options builds AuthOptions for req.path.
pub fn auth_options(req &Request) AuthOptions {
	return auth_options_for(req, auth_path(req.path), req.query_string)
}

// auth_options_for builds AuthOptions for an explicit path and query.
pub fn auth_options_for(req &Request, path string, query string) AuthOptions {
	user, pass := auth_basic_credentials(req)
	bearer := auth_bearer_token(req)
	ip, port := auth_remote_addr(req.remote)
	return AuthOptions{
		user:      user
		pass:      pass
		bearer:    bearer
		path:      path
		query:     query
		ip:        ip
		port:      port
		cookie:    req.header('cookie') or { '' }
		via_proxy: auth_via_proxy(req)
		ua:        req.header('user-agent') or { '' }
		ref:       req.header('referer') or { '' }
		headers:   req.headers.clone()
	}
}

// auth_path returns the decoded, cleaned path used by AuthOptions.path.
pub fn auth_path(raw string) string {
	if raw == '*' {
		return '*'
	}
	decoded := url_decode_path(raw) or { return raw }
	cleaned := clean_url_path(decoded) or { return decoded }
	return if cleaned == '' { '/' } else { '/' + cleaned }
}

// auth_challenge_header builds a WWW-Authenticate value from the enabled
// challenge schemes. Basic is emitted before Bearer for browser compatibility.
pub fn auth_challenge_header(realm string, basic_challenge bool, bearer_challenge bool) string {
	escaped := realm.replace('\\', '\\\\').replace('"', '\\"')
	mut out := []string{}
	if basic_challenge {
		out << 'Basic realm="${escaped}"'
	}
	if bearer_challenge {
		out << 'Bearer realm="${escaped}"'
	}
	return out.join(', ')
}

// auth_unauthorized writes a 401 response with the configured challenges.
pub fn auth_unauthorized(realm string, basic_challenge bool, bearer_challenge bool, mut res Response) {
	res.set_status(401)
	challenge := auth_challenge_header(realm, basic_challenge, bearer_challenge)
	if challenge != '' {
		res.header('WWW-Authenticate', challenge)
	}
	res.text('unauthorized\n')
}

fn auth_basic_credentials(req &Request) (string, string) {
	value := (req.header('authorization') or { '' }).trim_space()
	space := value.index_u8(` `)
	if space <= 0 {
		return '', ''
	}
	if value[..space].to_lower() != 'basic' {
		return '', ''
	}
	token := value[space + 1..].trim_space()
	if token == '' {
		return '', ''
	}
	decoded := base64.decode(token)
	if decoded.len == 0 {
		return '', ''
	}
	for b in decoded {
		if b == 0 {
			return '', ''
		}
	}
	text := decoded.bytestr()
	colon := text.index_u8(`:`)
	if colon < 0 {
		return '', ''
	}
	return text[..colon], text[colon + 1..]
}

fn auth_bearer_token(req &Request) string {
	value := (req.header('authorization') or { '' }).trim_space()
	space := value.index_u8(` `)
	if space <= 0 {
		return ''
	}
	if value[..space].to_lower() != 'bearer' {
		return ''
	}
	return value[space + 1..].trim_space()
}

fn auth_remote_addr(remote string) (string, int) {
	s := remote.trim_space()
	if s == '' {
		return '', 0
	}
	if s.starts_with('[') {
		end := s.index_u8(`]`)
		if end < 0 {
			return s, 0
		}
		ip := s[1..end]
		rest := s[end + 1..]
		if rest.starts_with(':') {
			port := strconv.atoi(rest[1..]) or { 0 }
			return ip, port
		}
		return ip, 0
	}
	if s.count(':') != 1 {
		return s, 0
	}
	colon := s.last_index_u8(`:`)
	port := strconv.atoi(s[colon + 1..]) or { 0 }
	return s[..colon], port
}

fn auth_via_proxy(req &Request) bool {
	for name in auth_proxy_headers {
		if value := req.header(name) {
			if value.trim_space() != '' {
				return true
			}
		}
	}
	return false
}
