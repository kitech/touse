module haddy

import touse.http

// match_request reports whether req satisfies m.
//
// Empty fields are wildcards. Path patterns support a trailing `/*` for
// prefix matches plus simple `*` / `?` globs. Hosts may start with `*.` to
// match exactly one extra label. Header values may be `*` (presence) or a
// glob; a leading `!` means the header must be absent or not match the rest.
pub fn match_request(m &Match, req &http.Request) bool {
	if !match_path(m.path, http.auth_path(req.path)) {
		return false
	}
	if !match_methods(m.methods, req.method) {
		return false
	}
	host := request_host(req)
	if !match_any_host(m.hosts, host) {
		return false
	}
	for name, pattern in m.headers {
		value := req.header(name) or { '' }
		if pattern.starts_with('!') {
			rest := pattern[1..]
			if value != '' && value_match(rest, value) {
				return false
			}
			continue
		}
		if value == '' {
			return false
		}
		if !value_match(pattern, value) {
			return false
		}
	}
	return true
}

fn match_methods(methods []string, method string) bool {
	if methods.len == 0 {
		return true
	}
	upper := method.to_upper()
	for item in methods {
		if item == '*' || item.to_upper() == upper {
			return true
		}
	}
	return false
}

fn match_any_host(patterns []string, host string) bool {
	if patterns.len == 0 {
		return true
	}
	for pattern in patterns {
		if match_host(pattern, host) {
			return true
		}
	}
	return false
}

fn request_host(req &http.Request) string {
	raw := req.header('host') or { '' }
	return normalize_host(raw)
}

fn normalize_host(raw string) string {
	mut host := raw.trim_space().to_lower()
	if host == '' {
		return ''
	}
	if host.starts_with('[') {
		end := host.index_u8(`]`)
		if end >= 0 {
			return host[1..end]
		}
	}
	colon := host.last_index_u8(`:`)
	if colon >= 0 && host.count(':') == 1 {
		host = host[..colon]
	}
	return host.trim_right('.')
}

// match_host matches a normalized host against a site host pattern.
pub fn match_host(pattern string, host string) bool {
	p := pattern.trim_space().to_lower().trim_right('.')
	if p == '' {
		return true
	}
	if p == '*' {
		return true
	}
	if p.starts_with('*.') {
		suffix := p[1..]
		if !host.ends_with(suffix) {
			return false
		}
		label := host[..host.len - suffix.len]
		return label != '' && !label.contains('.')
	}
	return p == host
}

fn match_path(pattern string, path string) bool {
	p := pattern.trim_space()
	if p == '' || p == '*' || p == '/*' {
		return true
	}
	if p.ends_with('/*') {
		base := p[..p.len - 2]
		if base == '' {
			return true
		}
		return path == base || path.starts_with(base + '/')
	}
	if p.ends_with('*') {
		return path.starts_with(p[..p.len - 1])
	}
	if p.contains('*') || p.contains('?') {
		return glob_match(p, path)
	}
	return path == p
}

fn value_match(pattern string, value string) bool {
	if pattern == '*' {
		return true
	}
	if pattern.contains('*') || pattern.contains('?') {
		return glob_match(pattern, value)
	}
	return pattern == value
}

fn glob_match(pattern string, text string) bool {
	return glob_at(pattern, 0, text, 0)
}

fn glob_at(pattern string, pi int, text string, ti int) bool {
	if pi >= pattern.len {
		return ti >= text.len
	}
	c := pattern[pi]
	if c == `*` {
		mut skip := pi
		for skip < pattern.len && pattern[skip] == `*` {
			skip++
		}
		if skip >= pattern.len {
			return true
		}
		mut i := ti
		for i <= text.len {
			if glob_at(pattern, skip, text, i) {
				return true
			}
			i++
		}
		return false
	}
	if ti >= text.len {
		return false
	}
	if c == `?` || c == text[ti] {
		return glob_at(pattern, pi + 1, text, ti + 1)
	}
	return false
}
