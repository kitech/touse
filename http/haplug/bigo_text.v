module haplug

import net.urllib

fn bigo_html_escape(s string) string {
	mut out := s.replace('&', '&amp;')
	out = out.replace('<', '&lt;')
	out = out.replace('>', '&gt;')
	out = out.replace('"', '&quot;')
	out = out.replace("'", '&#39;')
	return out
}

fn bigo_entity(body string) (string, bool) {
	match body {
		'amp' { return '&', true }
		'lt' { return '<', true }
		'gt' { return '>', true }
		'quot' { return '"', true }
		'apos' { return "'", true }
		'nbsp' { return ' ', true }
		else {}
	}
	if body.starts_with('#x') || body.starts_with('#X') {
		n := bigo_parse_int(body[2..], 16)
		if n >= 0 && n <= 0x10ffff {
			return rune(n).str(), true
		}
		return '', false
	}
	if body.starts_with('#') {
		n := bigo_parse_int(body[1..], 10)
		if n >= 0 && n <= 0x10ffff {
			return rune(n).str(), true
		}
		return '', false
	}
	return '', false
}

fn bigo_parse_int(s string, base int) int {
	if s == '' {
		return -1
	}
	mut n := 0
	for c in s {
		mut d := -1
		if c >= `0` && c <= `9` {
			d = int(c - `0`)
		} else if base == 16 && c >= `a` && c <= `f` {
			d = int(c - `a`) + 10
		} else if base == 16 && c >= `A` && c <= `F` {
			d = int(c - `A`) + 10
		}
		if d < 0 || d >= base {
			return -1
		}
		n = n * base + d
		if n > 0x10ffff {
			return -1
		}
	}
	return n
}

fn bigo_html_unescape(s string) string {
	if !s.contains('&') {
		return s
	}
	mut out := ''
	mut i := 0
	for i < s.len {
		if s[i] != `&` {
			out += s[i..i + 1]
			i++
			continue
		}
		rel := s[i + 1..].index_u8(`;`)
		if rel < 0 || rel > 12 {
			out += '&'
			i++
			continue
		}
		semi := i + 1 + rel
		body := s[i + 1..semi]
		decoded, ok := bigo_entity(body)
		if ok {
			out += decoded
		} else {
			out += s[i..semi + 1]
		}
		i = semi + 1
	}
	return out
}

fn bigo_strip_tags(s string) string {
	mut out := ''
	mut in_tag := false
	for i in 0 .. s.len {
		c := s[i]
		if c == `<` {
			in_tag = true
			continue
		}
		if c == `>` {
			in_tag = false
			continue
		}
		if !in_tag {
			out += s[i..i + 1]
		}
	}
	return out
}

fn bigo_normalize_space(s string) string {
	return s.fields().join(' ')
}

fn bigo_trim_snippet(text string, title string) string {
	mut t := bigo_normalize_space(text)
	nt := bigo_normalize_space(title)
	if nt != '' && t.starts_with(nt) {
		t = t[nt.len..].trim_space()
	}
	if t.len > 320 {
		t = t[..320].trim_space() + '...'
	}
	return t
}

fn bigo_query_param(u string, name string) string {
	q := u.all_after('?')
	if q == '' {
		return ''
	}
	for part in q.split('&') {
		if part == '' {
			continue
		}
		eq := part.index_u8(`=`)
		mut k := part
		mut v := ''
		if eq >= 0 {
			k = part[..eq]
			v = part[eq + 1..]
		}
		decoded := urllib.query_unescape(k) or { k }
		if decoded == name {
			return urllib.query_unescape(v) or { v }
		}
	}
	return ''
}

fn bigo_is_tracking_key(k string) bool {
	key := k.to_lower()
	return key.starts_with('utm_') || key in ['gclid', 'yclid', 'fbclid', 'msclkid',
		'mc_cid', 'mc_eid', 'igshid', 'spm']
}

fn bigo_remove_tracking(u string) string {
	qi := u.index('?') or { -1 }
	if qi < 0 {
		return u
	}
	base := u[..qi]
	query := u[qi + 1..]
	mut keep := []string{}
	for part in query.split('&') {
		if part == '' {
			continue
		}
		eq := part.index_u8(`=`)
		k := if eq >= 0 { part[..eq] } else { part }
		if bigo_is_tracking_key(k) {
			continue
		}
		keep << part
	}
	if keep.len == 0 {
		return base
	}
	return base + '?' + keep.join('&')
}

fn bigo_clean_url(u string) string {
	mut s := bigo_html_unescape(u).trim_space()
	if s == '' {
		return ''
	}
	if s.starts_with('/url?') || s.contains('google.com/url?') {
		q := bigo_query_param(s, 'q')
		if q != '' {
			s = q
		}
	}
	if s.contains('uddg=') {
		q := bigo_query_param(s, 'uddg')
		if q != '' {
			s = q
		}
	}
	s = bigo_remove_tracking(s)
	if fi := s.index('#') {
		s = s[..fi]
	}
	if !s.starts_with('http://') && !s.starts_with('https://') {
		return ''
	}
	return s
}

fn bigo_resolve_url(base string, href string) string {
	h := bigo_html_unescape(href).trim_space()
	if h == '' {
		return ''
	}
	low := h.to_lower()
	if low.starts_with('javascript:') || low.starts_with('mailto:') || low.starts_with('tel:')
		|| low.starts_with('#') {
		return ''
	}
	if h.starts_with('http://') || h.starts_with('https://') {
		return bigo_clean_url(h)
	}
	if h.starts_with('//') {
		return bigo_clean_url('${bigo_url_scheme(base)}:${h}')
	}
	if h.starts_with('/') {
		return bigo_clean_url('${bigo_url_origin(base)}${h}')
	}
	clean_base := base.all_before('#').all_before('?')
	dir := clean_base.all_before_last('/')
	if dir == '' {
		dir = clean_base
	}
	return bigo_clean_url('${dir}/${h}')
}

fn bigo_parse_query_string(raw string) map[string][]string {
	mut out := map[string][]string{}
	for part in raw.split('&') {
		if part == '' {
			continue
		}
		eq := part.index_u8(`=`)
		mut k := part
		mut v := ''
		if eq >= 0 {
			k = part[..eq]
			v = part[eq + 1..]
		}
		key := urllib.query_unescape(k) or { k }
		val := urllib.query_unescape(v) or { v }
		if key == '' {
			continue
		}
		out[key] << val
	}
	return out
}
