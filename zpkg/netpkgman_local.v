// netpkgman_local.v 提供 zpkg 的本地缓存搜索（gopm/pypi/rspm/jspm）。
// 只扫描目录项与文件名，不解压、不读取 .whl/.crate/.tgz 内容。
import os
import strings
import time
import vcp.json as cjsonx

const local_managers = ['gopm', 'pypi', 'rspm', 'jspm']
const local_default_max_files = 50_000
const local_default_deadline_ms = i64(1_500)
const local_max_hits = 4_000
const npm_key_prefix = 'make-fetch-happen:request-cache:https://registry.npmjs.org/'

pub struct LocalSearchOptions {
pub:
	latest      bool = false
	max_files   int  = local_default_max_files
	deadline_ms i64  = local_default_deadline_ms
	roots       map[string]string
}

pub struct LocalSearchOutcome {
pub:
	manager     string
	query       string
	items       []NetPkg
	scanned     int
	truncated   bool
	duration_ms i64
}

struct LocalHit {
	name       string
	dedup_name string
	version    string
	desc       string
	url        string
	score      int
}

struct NpmIndexEntry {
	key string
}

pub fn local_manager_names() []string {
	return local_managers.clone()
}

// ==================== 缓存根目录 ====================

fn first_env(keys []string) string {
	for k in keys {
		v := os.getenv(k)
		if v != '' {
			return v
		}
	}
	return ''
}

fn gopm_cache_root() string {
	r := first_env(['GOMODCACHE'])
	if r != '' {
		return r
	}
	gp := first_env(['GOPATH'])
	if gp != '' {
		// GOPATH 可能是 : 分隔的多路径，取第一个
		for part in gp.split(':') {
			p := part.trim_space()
			if p != '' {
				return '${p.trim_right('/')}/pkg/mod'
			}
		}
	}
	h := os.home_dir()
	if h != '' {
		return '${h}/go/pkg/mod'
	}
	return ''
}

fn pip_cache_root() string {
	r := first_env(['PIP_CACHE_DIR'])
	if r != '' {
		return r
	}
	x := first_env(['XDG_CACHE_HOME'])
	if x != '' {
		return '${x.trim_right('/')}/pip'
	}
	h := os.home_dir()
	if h != '' {
		return '${h}/.cache/pip'
	}
	return ''
}

fn uv_cache_root() string {
	r := first_env(['UV_CACHE_DIR'])
	if r != '' {
		return r
	}
	x := first_env(['XDG_CACHE_HOME'])
	if x != '' {
		return '${x.trim_right('/')}/uv'
	}
	h := os.home_dir()
	if h != '' {
		return '${h}/.cache/uv'
	}
	return ''
}

fn rspm_cache_root() string {
	r := first_env(['CARGO_HOME'])
	if r != '' {
		return r
	}
	h := os.home_dir()
	if h != '' {
		return '${h}/.cargo'
	}
	return ''
}

fn jspm_cache_root() string {
	r := first_env(['npm_config_cache'])
	if r != '' {
		return r
	}
	h := os.home_dir()
	if h != '' {
		return '${h}/.npm'
	}
	return ''
}

// ==================== 对外搜索入口 ====================

pub fn search_local(manager string, q string, limit int, opts LocalSearchOptions) !LocalSearchOutcome {
	if manager !in local_managers {
		return error('未知本地缓存源: $manager')
	}
	nq := normalize_query(q) or { return error('$err') }
	n := clamp_limit(limit)
	ql := nq.to_lower()
	t0 := time.now()
	mut hits := []LocalHit{}
	mut scanned := 0
	mut truncated := false
	match manager {
		'gopm' {
			h, s, t := scan_gopm(ql, opts)
			hits = h.clone()
			scanned = s
			truncated = t
		}
		'pypi' {
			h, s, t := scan_pypi(ql, opts)
			hits = h.clone()
			scanned = s
			truncated = t
		}
		'rspm' {
			h, s, t := scan_rspm(ql, opts)
			hits = h.clone()
			scanned = s
			truncated = t
		}
		'jspm' {
			h, s, t := scan_jspm(ql, opts)
			hits = h.clone()
			scanned = s
			truncated = t
		}
		else {
			return error('未知本地缓存源: $manager')
		}
	}
	return LocalSearchOutcome{
		manager: manager
		query: nq
		items: hits_to_items(manager, hits, n, opts.latest)
		scanned: scanned
		truncated: truncated
		duration_ms: time.since(t0).milliseconds()
	}
}

fn hits_to_items(manager string, hits []LocalHit, limit int, latest bool) []NetPkg {
	mut sorted := hits.clone()
	sorted.sort_with_compare(fn (a &LocalHit, b &LocalHit) int {
		if a.score != b.score {
			return if a.score > b.score { -1 } else { 1 }
		}
		c := natural_cmp(a.dedup_name, b.dedup_name)
		if c != 0 {
			return c
		}
		return -natural_cmp(a.version, b.version)
	})
	mut out := []NetPkg{}
	mut seen := map[string]bool{}
	for h in sorted {
		key := if latest { h.dedup_name } else { '${h.dedup_name}|${h.version}' }
		if seen[key] {
			continue
		}
		seen[key] = true
		out << NetPkg{
			manager: manager
			name: h.name
			version: h.version
			desc: h.desc
			url: h.url
			updated: ''
		}
		if out.len >= limit {
			break
		}
	}
	return out
}

// ==================== 匹配与名称工具 ====================

fn match_score(name_lower string, ql string) int {
	if ql == '' || !name_lower.contains(ql) {
		return 0
	}
	if name_lower == ql {
		return 100
	}
	if name_lower.starts_with(ql) {
		return 80
	}
	return 60
}

fn local_is_digit(c u8) bool {
	return c >= `0` && c <= `9`
}

// name-version：从右侧找第一个“后跟数字”的 '-'（crate/sdist 通用）
fn split_name_version(stem string) ?(string, string) {
	mut i := stem.len - 1
	for i > 0 {
		if stem[i] == `-` && i + 1 < stem.len && local_is_digit(stem[i + 1]) {
			name := stem[..i]
			ver := stem[i + 1..]
			if name != '' && ver != '' {
				return name, ver
			}
		}
		i -= 1
	}
	return none
}

// wheel: name-version(-build)?-pytag-abitag-plattag.whl，name 不含 '-'
fn parse_wheel_filename(base string) ?(string, string) {
	if !base.ends_with('.whl') {
		return none
	}
	stem := base[..base.len - 4]
	parts := stem.split('-')
	if parts.len < 5 {
		return none
	}
	name := parts[0]
	ver := parts[1]
	if name == '' || ver == '' {
		return none
	}
	return name, ver
}

// PEP 503：小写，[-_.]+ 归一为 '-'
fn pep503_name(name string) string {
	mut out := name.to_lower().replace('_', '-').replace('.', '-')
	for out.contains('--') {
		out = out.replace('--', '-')
	}
	return out.trim('-')
}

// Go module cache 转义：'!x' -> 'X'
fn go_module_unescape(s string) string {
	mut b := strings.new_builder(s.len)
	mut i := 0
	for i < s.len {
		c := s[i]
		if c == `!` && i + 1 < s.len {
			n := s[i + 1]
			if n >= `a` && n <= `z` {
				b.write_byte(n - 32)
				i += 2
				continue
			}
		}
		b.write_byte(c)
		i++
	}
	return b.str()
}

// ==================== gopm ====================

fn scan_gopm(ql string, opts LocalSearchOptions) ([]LocalHit, int, bool) {
	mut hits := []LocalHit{}
	mut scanned := 0
	mut truncated := false
	root := opts.roots['gopm'] or { '' }
	mut base := if root != '' { root } else { gopm_cache_root() }
	if base == '' {
		return hits, scanned, truncated
	}
	if os.is_dir('${base}/cache/download') {
		base = '${base}/cache/download'
	}
	t0 := time.now()
	mut stack := [base]
	for stack.len > 0 {
		if time.since(t0).milliseconds() >= opts.deadline_ms || scanned >= opts.max_files
			|| hits.len >= local_max_hits {
			truncated = true
			break
		}
		dir := stack.pop()
		if os.file_name(dir) == '@v' {
			rel := dir[base.len..].trim('/')
			if rel.ends_with('/@v') {
				rel = rel[..rel.len - 3]
			}
			mod := go_module_unescape(rel)
			score := match_score(mod.to_lower(), ql)
			names := os.ls(dir) or { continue }
			for n in names {
				if !n.ends_with('.info') {
					continue
				}
				scanned++
				if score > 0 {
					hits << LocalHit{
						name: mod
						dedup_name: mod
						version: n[..n.len - 5]
						desc: 'Go module (本地缓存)'
						url: 'https://pkg.go.dev/${mod}'
						score: score
					}
				}
				if scanned >= opts.max_files || hits.len >= local_max_hits {
					truncated = true
					break
				}
			}
			continue
		}
		names := os.ls(dir) or { continue }
		for n in names {
			if n == 'sumdb' {
				continue
			}
			p := '${dir.trim_right('/')}/${n}'
			if os.is_link(p) {
				continue
			}
			if os.is_dir(p) {
				stack << p
			}
		}
	}
	return hits, scanned, truncated
}

// ==================== rspm ====================

fn crate_hit(name string, ver string, ql string) ?LocalHit {
	score := match_score(name.to_lower(), ql)
	if score <= 0 {
		return none
	}
	return LocalHit{
		name: name
		dedup_name: name
		version: ver
		desc: 'Rust crate (本地缓存)'
		url: 'https://crates.io/crates/${name}'
		score: score
	}
}

fn scan_rspm(ql string, opts LocalSearchOptions) ([]LocalHit, int, bool) {
	mut hits := []LocalHit{}
	mut scanned := 0
	mut truncated := false
	root := opts.roots['rspm'] or { '' }
	base := if root != '' { root } else { rspm_cache_root() }
	if base == '' {
		return hits, scanned, truncated
	}
	mut cache_dir := '${base}/registry/cache'
	mut src_dir := '${base}/registry/src'
	if !os.is_dir(cache_dir) && !os.is_dir(src_dir) {
		// 允许直接传 registry 目录
		if os.is_dir('${base}/cache') {
			cache_dir = '${base}/cache'
		} else if os.is_dir('${base}/src') {
			src_dir = '${base}/src'
		}
	}
	t0 := time.now()
	if os.is_dir(cache_dir) {
		mut stack := [cache_dir]
		for stack.len > 0 {
			if time.since(t0).milliseconds() >= opts.deadline_ms || scanned >= opts.max_files
				|| hits.len >= local_max_hits {
				truncated = true
				break
			}
			dir := stack.pop()
			names := os.ls(dir) or { continue }
			for n in names {
				p := '${dir.trim_right('/')}/${n}'
				if os.is_link(p) {
					continue
				}
				if os.is_dir(p) {
					stack << p
					continue
				}
				if !n.ends_with('.crate') {
					continue
				}
				scanned++
				nv, nver := split_name_version(n[..n.len - 6]) or { continue }
				h := crate_hit(nv, nver, ql) or { continue }
				hits << h
				if scanned >= opts.max_files || hits.len >= local_max_hits {
					truncated = true
					break
				}
			}
		}
	} else if os.is_dir(src_dir) {
		indexes := os.ls(src_dir) or { []string{} }
		for idx in indexes {
			idx_dir := '${src_dir}/${idx}'
			if !os.is_dir(idx_dir) {
				continue
			}
			names := os.ls(idx_dir) or { continue }
			for n in names {
				if !os.is_dir('${idx_dir}/${n}') {
					continue
				}
				scanned++
				nv, nver := split_name_version(n) or { continue }
				h := crate_hit(nv, nver, ql) or { continue }
				hits << h
				if scanned >= opts.max_files || hits.len >= local_max_hits {
					truncated = true
					break
				}
			}
			if truncated {
				break
			}
		}
	}
	return hits, scanned, truncated
}

// ==================== jspm ====================

fn parse_npm_key(key string, ql string) ?LocalHit {
	if !key.starts_with(npm_key_prefix) {
		return none
	}
	rest := key[npm_key_prefix.len..].replace('%2f', '/').replace('%2F', '/').trim('/')
	if rest == '' || rest.starts_with('-') || rest.contains('?') {
		return none
	}
	mut name := rest
	mut ver := ''
	if rest.contains('/-/') {
		slash := rest.index('/-/') or { -1 }
		if slash <= 0 {
			return none
		}
		name = rest[..slash]
		file := rest[slash + 3..]
		mut stem := file
		if stem.ends_with('.tgz') {
			stem = stem[..stem.len - 4]
		}
		short := name.all_after_last('/')
		if short != '' && stem.starts_with('${short}-') {
			ver = stem[short.len + 1..]
		}
	}
	// 只有 packument、没有 tarball 的元数据条目跳过，避免与版本条目重复
	if ver == '' {
		return none
	}
	score := match_score(name.to_lower(), ql)
	if score <= 0 {
		return none
	}
	return LocalHit{
		name: name
		dedup_name: name
		version: ver
		desc: 'npm 包 (本地缓存)'
		url: 'https://www.npmjs.com/package/${name}'
		score: score
	}
}

fn scan_jspm(ql string, opts LocalSearchOptions) ([]LocalHit, int, bool) {
	mut hits := []LocalHit{}
	mut scanned := 0
	mut truncated := false
	root := opts.roots['jspm'] or { '' }
	base := if root != '' { root } else { jspm_cache_root() }
	if base == '' {
		return hits, scanned, truncated
	}
	idx_dir := if os.is_dir('${base}/_cacache/index-v5') { '${base}/_cacache/index-v5' } else { base }
	if !os.is_dir(idx_dir) {
		return hits, scanned, truncated
	}
	t0 := time.now()
	mut stack := [idx_dir]
	for stack.len > 0 {
		if time.since(t0).milliseconds() >= opts.deadline_ms || scanned >= opts.max_files
			|| hits.len >= local_max_hits {
			truncated = true
			break
		}
		dir := stack.pop()
		names := os.ls(dir) or { continue }
		for n in names {
			p := '${dir.trim_right('/')}/${n}'
			if os.is_link(p) {
				continue
			}
			if os.is_dir(p) {
				stack << p
				continue
			}
			content := os.read_file(p) or { continue }
			for line in content.split_into_lines() {
				if line.trim_space() == '' {
					continue
				}
				fields := line.split('\t')
				if fields.len < 2 {
					continue
				}
				ent := cjsonx.decode[NpmIndexEntry](fields[1].trim_space()) or { continue }
				scanned++
				h := parse_npm_key(ent.key, ql) or { continue }
				hits << h
				if scanned >= opts.max_files || hits.len >= local_max_hits {
					truncated = true
					break
				}
			}
			if truncated {
				break
			}
		}
	}
	return hits, scanned, truncated
}

// ==================== pypi（pip + uv） ====================

fn uv_wheel_version(name string) string {
	parts := name.split('-')
	if parts.len < 2 {
		return ''
	}
	return parts[0]
}

fn pypi_hit(name string, ver string, source string, q string) ?LocalHit {
	canon := pep503_name(name)
	if canon == '' {
		return none
	}
	score := match_score(canon, q)
	if score <= 0 {
		return none
	}
	return LocalHit{
		name: canon
		dedup_name: canon
		version: ver
		desc: 'Python 包 (${source} 缓存)'
		url: 'https://pypi.org/project/${canon}/'
		score: score
	}
}

fn scan_pypi(ql string, opts LocalSearchOptions) ([]LocalHit, int, bool) {
	mut hits := []LocalHit{}
	mut scanned := 0
	mut truncated := false
	q := pep503_name(ql)
	t0 := time.now()
	pip_root := opts.roots['pypi'] or { '' }
	if pip_root == '' {
		pip_root = pip_cache_root()
	}
	if pip_root != '' && os.is_dir('${pip_root}/wheels') {
		mut stack := ['${pip_root}/wheels']
		for stack.len > 0 {
			if time.since(t0).milliseconds() >= opts.deadline_ms || scanned >= opts.max_files
				|| hits.len >= local_max_hits {
				truncated = true
				break
			}
			dir := stack.pop()
			names := os.ls(dir) or { continue }
			for n in names {
				p := '${dir.trim_right('/')}/${n}'
				if os.is_link(p) {
					continue
				}
				if os.is_dir(p) {
					stack << p
					continue
				}
				if !n.ends_with('.whl') {
					continue
				}
				scanned++
				nv, nver := parse_wheel_filename(n) or { continue }
				h := pypi_hit(nv, nver, 'pip', q) or { continue }
				hits << h
				if scanned >= opts.max_files || hits.len >= local_max_hits {
					truncated = true
					break
				}
			}
		}
	}
	uv_root := opts.roots['uv'] or { '' }
	if uv_root == '' {
		uv_root = uv_cache_root()
	}
	if uv_root != '' && !truncated {
		top := os.ls(uv_root) or { []string{} }
		for ent in top {
			if ent.starts_with('.') {
				continue
			}
			if ent.starts_with('wheels-') {
				idx := '${uv_root}/${ent}/index'
				if !os.is_dir(idx) {
					continue
				}
				hashes := os.ls(idx) or { continue }
				for h in hashes {
					hdir := '${idx}/${h}'
					if !os.is_dir(hdir) {
						continue
					}
					pkgs := os.ls(hdir) or { continue }
					for pkg in pkgs {
						pdir := '${hdir}/${pkg}'
						if !os.is_dir(pdir) {
							continue
						}
						files := os.ls(pdir) or { continue }
						for f in files {
							if f.starts_with('.') || f.ends_with('.http') || f.ends_with('.lock') {
								continue
							}
							scanned++
							ver := uv_wheel_version(f)
							if ver != '' {
								hh := pypi_hit(pkg, ver, 'uv', q) or { continue }
								hits << hh
							}
							if scanned >= opts.max_files || hits.len >= local_max_hits {
								truncated = true
								break
							}
						}
						if truncated {
							break
						}
					}
					if truncated {
						break
					}
				}
			} else if ent.starts_with('sdists-') {
				sdir := '${uv_root}/${ent}'
				mut stack := [sdir]
				for stack.len > 0 {
					if time.since(t0).milliseconds() >= opts.deadline_ms || scanned >= opts.max_files
						|| hits.len >= local_max_hits {
						truncated = true
						break
					}
					dir := stack.pop()
					names := os.ls(dir) or { continue }
					for n in names {
						if n.starts_with('.') {
							continue
						}
						p := '${dir.trim_right('/')}/${n}'
						if os.is_link(p) {
							continue
						}
						if os.is_dir(p) {
							stack << p
							continue
						}
						if !n.ends_with('.tar.gz') {
							continue
						}
						scanned++
						nv, nver := split_name_version(n[..n.len - 7]) or { continue }
						h := pypi_hit(nv, nver, 'uv sdist', q) or { continue }
						hits << h
						if scanned >= opts.max_files || hits.len >= local_max_hits {
							truncated = true
							break
						}
					}
				}
			}
			if truncated {
				break
			}
		}
	}
	return hits, scanned, truncated
}
