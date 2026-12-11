module haddy

import strconv

struct HToken {
	kind   string // word, lbrace, rbrace, nl
	text   string
	quoted bool
	line   int
}

struct HaddyParser {
mut:
	tokens []HToken
	pos    int
	err    string
}

fn new_haddy_parser(text string) HaddyParser {
	mut p := HaddyParser{}
	p.tokenize(text)
	return p
}

fn (mut p HaddyParser) tokenize(text string) {
	mut i := 0
	mut line := 1
	for i < text.len {
		c := text[i]
		if c == `\n` {
			p.tokens << HToken{
				kind: 'nl'
				line: line
			}
			line++
			i++
			continue
		}
		if c == ` ` || c == `\t` || c == `\r` {
			i++
			continue
		}
		if c == `#` {
			for i < text.len && text[i] != `\n` {
				i++
			}
			continue
		}
		if c == `{` {
			p.tokens << HToken{
				kind: 'lbrace'
				line: line
			}
			i++
			continue
		}
		if c == `}` {
			p.tokens << HToken{
				kind: 'rbrace'
				line: line
			}
			i++
			continue
		}
		if c == `'` || c == `"` {
			quote := c
			start_line := line
			i++
			mut value := []u8{}
			mut closed := false
			for i < text.len {
				ch := text[i]
				if ch == quote {
					closed = true
					i++
					break
				}
				if ch == `\\` && i + 1 < text.len {
					nxt := text[i + 1]
					match nxt {
						`n` {
							value << `\n`
						}
						`r` {
							value << `\r`
						}
						`t` {
							value << `\t`
						}
						`\\`, `'`, `"` {
							value << nxt
						}
						else {
							value << ch
							value << nxt
						}
					}
					i += 2
					continue
				}
				if ch == `\n` {
					line++
				}
				value << ch
				i++
			}
			if !closed {
				p.err = 'line ${start_line}: unterminated quoted string'
				return
			}
			p.tokens << HToken{
				kind:   'word'
				text:   value.bytestr()
				quoted: true
				line:   start_line
			}
			continue
		}
		start := i
		for i < text.len {
			ch := text[i]
			if ch == ` ` || ch == `\t` || ch == `\r` || ch == `\n` || ch == `{` || ch == `}`
				|| ch == `#` {
				break
			}
			i++
		}
		if i > start {
			p.tokens << HToken{
				kind: 'word'
				text: text[start..i]
				line: line
			}
		}
	}
}

fn (mut p HaddyParser) peek() ?HToken {
	if p.pos >= p.tokens.len {
		return none
	}
	return p.tokens[p.pos]
}

fn (mut p HaddyParser) next() ?HToken {
	if p.pos >= p.tokens.len {
		return none
	}
	t := p.tokens[p.pos]
	p.pos++
	return t
}

fn (mut p HaddyParser) skip_nl() {
	for p.pos < p.tokens.len && p.tokens[p.pos].kind == 'nl' {
		p.pos++
	}
}

fn (mut p HaddyParser) expect(kind string) !HToken {
	t := p.next() or { return error('unexpected end of file') }
	if t.kind != kind {
		return error('line ${t.line}: expected ${kind}, got "${t.text}"')
	}
	return t
}

fn (mut p HaddyParser) rest_line() []HToken {
	mut out := []HToken{}
	for p.pos < p.tokens.len {
		t := p.tokens[p.pos]
		if t.kind == 'nl' {
			p.pos++
			break
		}
		if t.kind == 'rbrace' {
			break
		}
		out << t
		p.pos++
	}
	return out
}

fn (mut p HaddyParser) take_until_lbrace() ![]HToken {
	mut out := []HToken{}
	for p.pos < p.tokens.len {
		t := p.tokens[p.pos]
		if t.kind == 'lbrace' {
			p.pos++
			return out
		}
		if t.kind == 'nl' {
			return error('line ${t.line}: expected "{" on the same line')
		}
		if t.kind == 'rbrace' {
			return error('line ${t.line}: unexpected "}"')
		}
		out << t
		p.pos++
	}
	return error('unexpected end of file while looking for "{"')
}

fn (mut p HaddyParser) parse() !Config {
	if p.err != '' {
		return error(p.err)
	}
	mut cfg := Config{}
	p.skip_nl()
	if first := p.peek() {
		if first.kind == 'lbrace' {
			cfg.admin = p.parse_global()!
			p.skip_nl()
		}
	}
	for {
		p.skip_nl()
		if p.peek() == none {
			break
		}
		cfg.sites << p.parse_site()!
		p.skip_nl()
	}
	return cfg
}

fn (mut p HaddyParser) parse_global() !AdminConfig {
	p.expect('lbrace')!
	mut admin := AdminConfig{}
	for {
		p.skip_nl()
		t := p.next() or { break }
		if t.kind == 'rbrace' {
			return admin
		}
		if t.kind != 'word' {
			return error('line ${t.line}: expected a global directive')
		}
		args := p.rest_line()
		match t.text.to_lower() {
			'admin' {
				if args.len == 0 {
					return error('line ${t.line}: admin needs "on" or "off"')
				}
				// A legacy address argument is accepted as "on"; the admin API
				// is always served under /adm on the site listeners.
				admin.enabled = args[0].text.to_lower() != 'off'
			}
			'admin_token' {
				if args.len != 1 {
					return error('line ${t.line}: admin_token needs one value')
				}
				admin.token = args[0].text
			}
			else {
				return error('line ${t.line}: unknown global directive "${t.text}"')
			}
		}
	}
	return admin
}

fn (mut p HaddyParser) parse_site() !Site {
	addr := p.next() or { return error('unexpected end of file') }
	if addr.kind != 'word' {
		return error('line ${addr.line}: expected a listen address')
	}
	p.skip_nl()
	p.expect('lbrace')!
	mut site := Site{
		listen: addr.text
	}
	for {
		p.skip_nl()
		t := p.next() or { return error('line ${addr.line}: unterminated site block') }
		if t.kind == 'rbrace' {
			return site
		}
		if t.kind != 'word' {
			return error('line ${t.line}: expected a site directive')
		}
		key := t.text.to_lower()
		if key == 'host' {
			args := p.rest_line()
			for arg in args {
				site.hosts << arg.text
			}
			continue
		}
		if key == 'route' {
			matcher_tokens := p.take_until_lbrace()!
			mtch := matcher_from_tokens(matcher_tokens)!
			mut route := Route{
				match: mtch
			}
			p.skip_nl()
			kind_tok := p.next() or { return error('line ${t.line}: route block is empty') }
			if kind_tok.kind != 'word' {
				return error('line ${kind_tok.line}: expected a handler type')
			}
			p.expect('lbrace')!
			route.handler = p.parse_handler_body(kind_tok.text)!
			p.skip_nl()
			p.expect('rbrace')!
			site.routes << route
			continue
		}
		if !is_handler_kind(key) {
			return error('line ${t.line}: unknown site directive "${t.text}"')
		}
		matcher_tokens := p.take_until_lbrace()!
		mtch := if matcher_tokens.len == 0 {
			Match{
				path: '/*'
			}
		} else {
			matcher_from_tokens(matcher_tokens)!
		}
		handler := p.parse_handler_body(key)!
		site.routes << Route{
			match:   mtch
			handler: handler
		}
	}
	return site
}

fn (mut p HaddyParser) parse_handler_body(kind string) !HandlerConfig {
	mut h := HandlerConfig{
		kind: kind
	}
	for {
		p.skip_nl()
		t := p.next() or { return error('unterminated ${kind} block') }
		if t.kind == 'rbrace' {
			return h
		}
		if t.kind != 'word' {
			return error('line ${t.line}: expected a handler directive')
		}
		args := p.rest_line()
		apply_handler_directive(mut h, t.text.to_lower(), args, t.line)!
	}
	return h
}

fn apply_handler_directive(mut h HandlerConfig, key string, args []HToken, line int) ! {
	match key {
		'root' {
			h.root = one_arg(args, key, line)!
		}
		'prefix' {
			h.prefix = one_arg(args, key, line)!
		}
		'index' {
			h.index = one_arg(args, key, line)!
		}
		'title' {
			h.title = join_args(args)
		}
		'realm' {
			h.realm = join_args(args)
		}
		'auth_user' {
			h.auth_user = one_arg(args, key, line)!
		}
		'auth_pass' {
			h.auth_pass = one_arg(args, key, line)!
		}
		'auth_bearer' {
			h.auth_bearer = one_arg(args, key, line)!
		}
		'upstream' {
			h.upstream = one_arg(args, key, line)!
		}
		'strip_prefix' {
			h.strip_prefix = one_arg(args, key, line)!
		}
		'to' {
			h.to = one_arg(args, key, line)!
		}
		'body' {
			h.body = join_args(args)
		}
		'status' {
			h.status = strconv.atoi(one_arg(args, key, line)!) or {
				return error('line ${line}: invalid status')
			}
		}
		'timeout_ms' {
			h.timeout_ms = strconv.atoi(one_arg(args, key, line)!) or {
				return error('line ${line}: invalid timeout_ms')
			}
		}
		'max_edit_size' {
			h.max_edit_size = strconv.atoi(one_arg(args, key, line)!) or {
				return error('line ${line}: invalid max_edit_size')
			}
		}
		'max_upload_size' {
			h.max_upload_size = strconv.atoi(one_arg(args, key, line)!) or {
				return error('line ${line}: invalid max_upload_size')
			}
		}
		'header' {
			if args.len < 2 {
				return error('line ${line}: header needs a name and value')
			}
			if isnil(h.headers) {
				h.headers = map[string]string{}
			}
			h.headers[args[0].text] = join_args(args[1..])
		}
		'listing' {
			h.listing = bool_arg(args, true)
		}
		'read_only' {
			h.read_only = bool_arg(args, true)
		}
		'allow_upload' {
			h.allow_upload = bool_arg(args, true)
		}
		'preserve_host' {
			h.preserve_host = bool_arg(args, true)
		}
		'tls_verify' {
			h.tls_verify = bool_arg(args, true)
		}
		'basic_challenge' {
			h.basic_challenge = bool_arg(args, true)
		}
		'bearer_challenge' {
			h.bearer_challenge = bool_arg(args, true)
		}
		else {
			return error('line ${line}: unknown handler directive "${key}"')
		}
	}
}

fn one_arg(args []HToken, key string, line int) !string {
	if args.len == 0 {
		return error('line ${line}: ${key} needs a value')
	}
	return args[0].text
}

fn join_args(args []HToken) string {
	mut parts := []string{}
	for arg in args {
		parts << arg.text
	}
	return parts.join(' ')
}

fn bool_arg(args []HToken, fallback bool) bool {
	if args.len == 0 {
		return fallback
	}
	return match args[0].text.to_lower() {
		'true', 'on', 'yes', '1' { true }
		'false', 'off', 'no', '0' { false }
		else { fallback }
	}
}

fn matcher_from_tokens(tokens []HToken) !Match {
	mut m := Match{
		path: '/*'
	}
	if tokens.len == 0 {
		return m
	}
	if tokens.len == 1 {
		m.path = tokens[0].text
		return m
	}
	if is_method_list(tokens[0].text) {
		m.methods = tokens[0].text.split(',')
		m.path = tokens[1].text
		if tokens.len > 2 {
			return error('line ${tokens[2].line}: unexpected matcher token "${tokens[2].text}"')
		}
		return m
	}
	return error('line ${tokens[1].line}: unexpected matcher token "${tokens[1].text}"')
}

fn is_method_list(value string) bool {
	known := ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS', 'PROPFIND', 'PROPPATCH',
		'MKCOL', 'COPY', 'MOVE', 'TRACE', 'CONNECT', '*']
	for part in value.split(',') {
		if part.trim_space().to_upper() !in known {
			return false
		}
	}
	return true
}

fn is_handler_kind(kind string) bool {
	return kind in ['static', 'file_server', 'dav', 'filemanager', 'proxy', 'reverse_proxy',
		'redirect', 'redir', 'respond', 'health']
}
