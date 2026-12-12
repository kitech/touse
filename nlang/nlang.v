// nlang - 统一多语言构建/运行工具
//
// V port of nlang/nlany.py. Behaviour is kept line for line where possible:
// same actions, same option tables, same detectors and the same messages.
module main

import json
import os

const nlang_version = '1.0.0'
const is_windows = os.user_os() == 'windows'
const is_linux = os.user_os() == 'linux'

// ==========================================================================
// 数据结构
// ==========================================================================

struct Opt {
	name        string
	flags       []string
	takes_value bool
	metavar     string
	help        string
}

// OptValue is the Python bool-or-str value stored in the parsed option dict.
struct OptValue {
mut:
	is_str bool
	b      bool
	s      string
}

fn opt_flag() OptValue {
	return OptValue{}
}

fn opt_str(s string) OptValue {
	return OptValue{
		is_str: true
		s:      s
	}
}

fn (v OptValue) as_bool() bool {
	return !v.is_str && v.b
}

fn (v OptValue) as_str() string {
	return if v.is_str { v.s } else { '' }
}

struct Cmd {
	argv        []string
	shell_line  string
	shell       bool
	passthrough []string
	cwd         string
}

fn cmd_argv(argv []string) Cmd {
	return Cmd{
		argv: argv
	}
}

fn cmd_shell(line string) Cmd {
	return Cmd{
		shell_line: line
		shell:      true
	}
}

struct Trans {
	tool   []string
	script []string
}

// CmdSet is the Python Cmd | list[Cmd] | None result plus a ValueError text.
struct CmdSet {
	cmds []Cmd
	none bool
	err  string
}

fn one_cmd(c Cmd) CmdSet {
	return CmdSet{
		cmds: [c]
	}
}

fn many_cmds(list []Cmd) CmdSet {
	return CmdSet{
		cmds: list
	}
}

fn no_cmd() CmdSet {
	return CmdSet{
		none: true
	}
}

fn cmd_err(msg string) CmdSet {
	return CmdSet{
		err: msg
	}
}

type Translator = fn (string, map[string]OptValue, Cmd) Trans
type ActionFactory = fn (string, []string, map[string]OptValue) CmdSet

struct ActionSpec {
	factory     ActionFactory
	translate   Translator
	arg_mode    string
	skip_reason string
}

struct Adapter {
	name    string
	detect  DetectFn
	actions map[string]ActionSpec
}

enum ProjectKind {
	unknown
	exe
	lib
}

struct Workspace {
	path    string
	adapter Adapter
	score   int
	reasons []string
	rel     string = '.'
	kind    ProjectKind
}

fn (w &Workspace) label() string {
	if w.rel == '.' {
		return '[.]'
	}
	return '[${w.rel}]'
}

// ==========================================================================
// 选项表
// ==========================================================================

fn universal_opts() map[string]Opt {
	return {
		'release':      Opt{name: 'release', flags: ['-r', '--release'], help: '生产模式'}
		'verbose':      Opt{name: 'verbose', flags: ['-v', '--verbose'], help: '工具详细输出'}
		'quiet':        Opt{name: 'quiet', flags: ['-q', '--quiet'], help: '工具静默'}
		'jobs':         Opt{name: 'jobs', flags: ['-j', '--jobs'], takes_value: true, metavar: 'N'}
		'filter':       Opt{name: 'filter', flags: ['-k', '--filter'], takes_value: true, metavar: 'PAT'}
		'watch':        Opt{name: 'watch', flags: ['-w', '--watch'], help: '监听模式'}
		'env':          Opt{name: 'env', flags: ['-e', '--env'], takes_value: true, metavar: 'K=V'}
		'port':         Opt{name: 'port', flags: ['-p', '--port'], takes_value: true, metavar: 'PORT'}
		'coverage':     Opt{name: 'coverage', flags: ['--coverage'], help: '覆盖率'}
		'fail_fast':    Opt{name: 'fail_fast', flags: ['--fail-fast'], help: '首次失败即停'}
		'timeout':      Opt{name: 'timeout', flags: ['--timeout'], takes_value: true, metavar: 'SEC'}
		'no_cache':     Opt{name: 'no_cache', flags: ['--no-cache'], help: '跳过缓存'}
		'all_features': Opt{name: 'all_features', flags: ['--all-features'], help: '全部特性'}
		'profile':      Opt{name: 'profile', flags: ['--profile'], takes_value: true, metavar: 'NAME'}
		'target':       Opt{name: 'target', flags: ['--target'], takes_value: true, metavar: 'SPEC'}
		'check':        Opt{name: 'check', flags: ['--check'], help: '只检查不改写'}
		'fix':          Opt{name: 'fix', flags: ['--fix'], help: '自动修复'}
		'dev':          Opt{name: 'dev', flags: ['-D', '--dev'], help: '开发依赖'}
		'exact':        Opt{name: 'exact', flags: ['--exact'], help: '精确版本'}
		'update':       Opt{name: 'update', flags: ['-u', '--update'], help: '更新依赖'}
		'tag':          Opt{name: 'tag', flags: ['--tag'], takes_value: true, metavar: 'NAME'}
		'registry':     Opt{name: 'registry', flags: ['--registry'], takes_value: true, metavar: 'NAME'}
		'allow_dirty':  Opt{name: 'allow_dirty', flags: ['--allow-dirty'], help: '允许有未提交改动'}
		'no_verify':    Opt{name: 'no_verify', flags: ['--no-verify'], help: '跳过校验'}
		'out_dir':      Opt{name: 'out_dir', flags: ['-o', '--out-dir'], takes_value: true, metavar: 'DIR'}
		'flat':         Opt{name: 'flat', flags: ['--flat']}
		'depth':        Opt{name: 'depth', flags: ['-d', '--depth'], takes_value: true, metavar: 'N'}
		'all_deps':     Opt{name: 'all_deps', flags: ['--all'], help: '包含全部传递依赖'}
		'yes':          Opt{name: 'yes', flags: ['-y', '--yes'], help: '非交互'}
		'global_':      Opt{name: 'global_', flags: ['-g', '--global'], help: '全局安装'}
	}
}

fn action_opts() map[string][]string {
	return {
		'build':         ['release', 'verbose', 'quiet', 'jobs', 'all_features', 'profile', 'target', 'no_cache', 'env']
		'run':           ['release', 'verbose', 'quiet', 'env', 'port', 'profile', 'watch']
		'test':          ['release', 'verbose', 'quiet', 'jobs', 'filter', 'coverage', 'watch', 'fail_fast', 'timeout', 'no_cache', 'all_features', 'env']
		'clean':         ['verbose', 'quiet', 'all_deps']
		'deps':          ['verbose', 'quiet', 'no_cache', 'env']
		'fmt':           ['verbose', 'quiet', 'check']
		'lint':          ['verbose', 'quiet', 'fix']
		'check':         ['verbose', 'quiet', 'all_features', 'no_cache', 'env']
		'doc':           ['verbose', 'quiet', 'all_features', 'out_dir']
		'bench':         ['verbose', 'quiet', 'filter', 'all_features', 'release']
		'pack':          ['verbose', 'quiet', 'out_dir', 'no_cache']
		'publish':       ['verbose', 'quiet', 'tag', 'registry', 'allow_dirty', 'no_verify']
		'outdated':      ['verbose', 'quiet', 'all_deps']
		'audit':         ['verbose', 'quiet']
		'tree':          ['verbose', 'quiet', 'flat', 'depth', 'dev']
		'freeze':        ['verbose', 'quiet']
		'version':       ['verbose', 'quiet']
		'install-local': ['verbose', 'quiet']
		'get':           ['verbose', 'quiet', 'dev', 'exact', 'update', 'global_', 'yes', 'env']
		'remove':        ['verbose', 'quiet', 'env']
		'search':        ['verbose', 'quiet']
		'vet':           ['verbose', 'quiet']
		'fix':           ['verbose', 'quiet']
	}
}

// ==========================================================================
// 检测器
// ==========================================================================

fn ignore_dirs() []string {
	return [
		'.git', '.hg', '.svn', '.idea', '.vscode', '.vs',
		'node_modules', 'bower_components', 'vendor', 'Pods',
		'target', 'build', 'dist', 'out', 'obj',
		'venv', '.venv', 'env', '__pycache__', '.tox',
		'.mypy_cache', '.pytest_cache', '.ruff_cache', '.cache',
		'.gradle', '.next', '.nuxt', '.svelte-kit', '.parcel-cache',
		'coverage', '.nyc_output', 'htmlcov',
		'tests', 'test', 'spec', 'docs', 'examples', 'fixtures',
	]
}

fn ignore_files() []string {
	return ['.DS_Store', 'Thumbs.db']
}

struct Detector {
	root      string
	max_depth int = 3
}

type DetectFn = fn (&Detector) (int, []string)

fn (d &Detector) walk() []string {
	mut files := []string{}
	d.collect(d.root, 0, mut files)
	return files
}

fn (d &Detector) collect(dir string, depth int, mut files []string) {
	entries := os.ls(dir) or { return }
	for e in entries {
		full := os.join_path(dir, e)
		if os.is_dir(full) {
			if e in ignore_dirs() || e.starts_with('.') || depth + 1 > d.max_depth {
				continue
			}
			d.collect(full, depth + 1, mut files)
			continue
		}
		if e in ignore_files() || e.starts_with('.#') {
			continue
		}
		files << full
	}
}

fn (d &Detector) ext_count(exts []string) int {
	mut counts := map[string]int{}
	for f in d.walk() {
		ext := os.file_ext(f).to_lower()
		counts[ext] = counts[ext] + 1
	}
	mut n := 0
	for e in exts {
		n += counts[e.to_lower()]
	}
	return n
}

fn (d &Detector) root_exists(names []string) bool {
	for n in names {
		if os.exists(os.join_path(d.root, n)) {
			return true
		}
	}
	return false
}

fn (d &Detector) find_named(names []string) bool {
	for f in d.walk() {
		if os.base(f) in names {
			return true
		}
	}
	return false
}

struct ScoreItem {
	points int
	reason string
}

fn score(items []ScoreItem) (int, []string) {
	mut s := 0
	mut r := []string{}
	for it in items {
		s += it.points
		if it.points > 0 {
			r << it.reason
		}
	}
	return s, r
}

fn ext_sig(d &Detector, exts []string, per int, cap int) ScoreItem {
	n := d.ext_count(exts)
	if n == 0 {
		return ScoreItem{}
	}
	mut pts := n * per
	if pts > cap {
		pts = cap
	}
	return ScoreItem{
		points: pts
		reason: '${n}×${exts[0]}'
	}
}

fn pick(name string, cond bool, points int) ScoreItem {
	if cond {
		return ScoreItem{
			points: points
			reason: name
		}
	}
	return ScoreItem{}
}

// ---- 各语言检测 ----

fn detect_rust(d &Detector) (int, []string) {
	return score([
		pick('Cargo.toml', d.root_exists(['Cargo.toml']), 100),
		pick('Cargo.lock', d.root_exists(['Cargo.lock']), 10),
		ext_sig(d, ['.rs'], 2, 40),
	])
}

fn detect_go(d &Detector) (int, []string) {
	return score([
		pick('go.mod', d.root_exists(['go.mod']), 100),
		ext_sig(d, ['.go'], 2, 40),
	])
}

fn detect_node(d &Detector) (int, []string) {
	mut parts := [
		pick('package.json', d.root_exists(['package.json']), 100),
		pick('tsconfig.json', d.root_exists(['tsconfig.json']), 30),
	]
	for lk in ['package-lock.json', 'yarn.lock', 'pnpm-lock.yaml'] {
		if d.root_exists([lk]) {
			parts << ScoreItem{
				points: 10
				reason: lk
			}
			break
		}
	}
	parts << ext_sig(d, ['.js', '.jsx', '.mjs', '.cjs', '.ts', '.tsx', '.mts', '.cts'], 2, 40)
	if d.root_exists(['vite.config.ts', 'vite.config.js', 'next.config.js', 'next.config.mjs']) {
		parts << ScoreItem{
			points: 20
			reason: 'framework'
		}
	}
	return score(parts)
}

fn detect_python(d &Detector) (int, []string) {
	mut parts := [
		pick('pyproject.toml', d.root_exists(['pyproject.toml']), 100),
		pick('setup.py', d.root_exists(['setup.py', 'setup.cfg']), 80),
	]
	for lk in ['poetry.lock', 'Pipfile', 'requirements.txt', 'uv.lock'] {
		if d.root_exists([lk]) {
			parts << ScoreItem{
				points: 20
				reason: lk
			}
			break
		}
	}
	parts << ext_sig(d, ['.py', '.pyx', '.pyi'], 2, 40)
	return score(parts)
}

fn detect_java_maven(d &Detector) (int, []string) {
	return score([
		pick('pom.xml', d.root_exists(['pom.xml']), 100),
		ext_sig(d, ['.java'], 1, 20),
	])
}

fn detect_java_gradle(d &Detector) (int, []string) {
	return score([
		pick('build.gradle', d.root_exists(['build.gradle', 'build.gradle.kts']), 100),
		pick('gradlew', d.root_exists(['gradlew']), 5),
		ext_sig(d, ['.java', '.kt'], 1, 20),
	])
}

fn detect_dotnet(d &Detector) (int, []string) {
	n := d.ext_count(['.csproj']) + d.ext_count(['.fsproj']) + d.ext_count(['.sln'])
	return score([
		pick('${n}×*.csproj', n > 0, 100),
		ext_sig(d, ['.cs', '.fs'], 1, 20),
	])
}

fn detect_ruby(d &Detector) (int, []string) {
	return score([
		pick('Gemfile', d.root_exists(['Gemfile']), 100),
		pick('Rakefile', d.find_named(['Rakefile', 'config.ru']), 10),
		ext_sig(d, ['.rb'], 2, 40),
	])
}

fn detect_php(d &Detector) (int, []string) {
	return score([
		pick('composer.json', d.root_exists(['composer.json']), 100),
		ext_sig(d, ['.php'], 2, 40),
	])
}

fn detect_cmake(d &Detector) (int, []string) {
	return score([
		pick('CMakeLists.txt', d.root_exists(['CMakeLists.txt']), 100),
		ext_sig(d, ['.c', '.cc', '.cpp', '.cxx', '.h', '.hpp'], 2, 40),
	])
}

fn detect_make(d &Detector) (int, []string) {
	if d.root_exists(['GNUmakefile', 'Makefile', 'makefile']) {
		return 20, ['Makefile']
	}
	return 0, []string{}
}

fn detect_v(d &Detector) (int, []string) {
	return score([
		pick('v.mod', d.root_exists(['v.mod']), 100),
		ext_sig(d, ['.v'], 5, 40),
	])
}

fn detect_c3(d &Detector) (int, []string) {
	return score([
		pick('project.json', d.root_exists(['project.json']), 100),
		ext_sig(d, ['.c3'], 5, 40),
	])
}

fn read_head(path string, max int) string {
	text := os.read_file(path) or { return '' }
	if text.len > max {
		return text[..max]
	}
	return text
}

fn v_has_main(dir string) bool {
	mut n := 0
	for f in os.ls(dir) or { []string{} } {
		if !f.ends_with('.v') {
			continue
		}
		n++
		if n > 40 {
			break
		}
		if read_head(os.join_path(dir, f), 64 * 1024).contains('fn main(') {
			return true
		}
	}
	return false
}

fn c3_kind(dir string) ProjectKind {
	text := os.read_file(os.join_path(dir, 'project.json')) or { return ProjectKind.unknown }
	if text.contains('executable') {
		return ProjectKind.exe
	}
	if text.contains('static-lib') || text.contains('dynamic-lib') {
		return ProjectKind.lib
	}
	return ProjectKind.unknown
}

fn rust_kind(dir string) ProjectKind {
	if os.exists(os.join_path(dir, 'src', 'main.rs')) {
		return ProjectKind.exe
	}
	if os.exists(os.join_path(dir, 'src', 'lib.rs')) {
		return ProjectKind.lib
	}
	return ProjectKind.unknown
}

fn go_kind(dir string) ProjectKind {
	mut has_go := false
	for f in os.ls(dir) or { []string{} } {
		if !f.ends_with('.go') {
			continue
		}
		has_go = true
		text := read_head(os.join_path(dir, f), 64 * 1024)
		if text.contains('package main') && text.contains('func main(') {
			return ProjectKind.exe
		}
	}
	return if has_go { ProjectKind.lib } else { ProjectKind.unknown }
}

fn node_kind(dir string) ProjectKind {
	text := os.read_file(os.join_path(dir, 'package.json')) or { return ProjectKind.unknown }
	if text.contains('"bin"') {
		return ProjectKind.exe
	}
	if text.contains('"exports"') {
		return ProjectKind.lib
	}
	return ProjectKind.unknown
}

fn dotnet_kind(dir string) ProjectKind {
	for f in os.ls(dir) or { []string{} } {
		if !f.ends_with('.csproj') {
			continue
		}
		text := read_head(os.join_path(dir, f), 64 * 1024)
		if text.contains('<OutputType>Exe') {
			return ProjectKind.exe
		}
		if text.contains('<OutputType>Library') {
			return ProjectKind.lib
		}
	}
	return ProjectKind.unknown
}

fn maven_kind(dir string) ProjectKind {
	text := read_head(os.join_path(dir, 'pom.xml'), 64 * 1024)
	if text == '' {
		return ProjectKind.unknown
	}
	if text.contains('<packaging>pom') {
		return ProjectKind.lib
	}
	return ProjectKind.exe
}

fn gradle_kind(dir string) ProjectKind {
	for f in ['build.gradle', 'build.gradle.kts'] {
		text := read_head(os.join_path(dir, f), 64 * 1024)
		if text == '' {
			continue
		}
		if text.contains('application') {
			return ProjectKind.exe
		}
		if text.contains('java-library') {
			return ProjectKind.lib
		}
	}
	return ProjectKind.unknown
}

fn cmake_kind(dir string) ProjectKind {
	text := read_head(os.join_path(dir, 'CMakeLists.txt'), 64 * 1024)
	if text.contains('add_executable') {
		return ProjectKind.exe
	}
	if text.contains('add_library') {
		return ProjectKind.lib
	}
	return ProjectKind.unknown
}

fn detect_kind(lang string, dir string) ProjectKind {
	return match lang {
		'v' { if v_has_main(dir) { ProjectKind.exe } else { ProjectKind.lib } }
		'c3' { c3_kind(dir) }
		'rust' { rust_kind(dir) }
		'go' { go_kind(dir) }
		'python' {
			if exists(dir, 'main.py') || exists(dir, '__main__.py') {
				ProjectKind.exe
			} else {
				ProjectKind.lib
			}
		}
		'node' { node_kind(dir) }
		'dotnet' { dotnet_kind(dir) }
		'java-maven' { maven_kind(dir) }
		'java-gradle' { gradle_kind(dir) }
		'cmake' { cmake_kind(dir) }
		else { ProjectKind.unknown }
	}
}

fn kind_label(k ProjectKind) string {
	return match k {
		.exe { 'exe' }
		.lib { 'lib' }
		.unknown { 'unknown' }
	}
}

struct DepsInfo {
	manager   string
	manifests []string
}

fn existing_manifests(dir string, names []string) []string {
	mut out := []string{}
	for n in names {
		if os.exists(os.join_path(dir, n)) {
			out << n
		}
	}
	return out
}

fn detect_deps(lang string, dir string) DepsInfo {
	return match lang {
		'rust' {
			DepsInfo{
				manager:   'cargo'
				manifests: existing_manifests(dir, ['Cargo.toml', 'Cargo.lock'])
			}
		}
		'go' {
			DepsInfo{
				manager:   'go modules'
				manifests: existing_manifests(dir, ['go.mod', 'go.sum'])
			}
		}
		'node' {
			DepsInfo{
				manager:   node_pm(dir)
				manifests: existing_manifests(dir, ['package.json', 'package-lock.json',
					'pnpm-lock.yaml', 'yarn.lock'])
			}
		}
		'python' {
			pm, _ := py_pm(dir)
			DepsInfo{
				manager:   pm
				manifests: existing_manifests(dir, ['pyproject.toml', 'requirements.txt',
					'poetry.lock', 'Pipfile', 'uv.lock', 'pdm.lock'])
			}
		}
		'java-maven' {
			DepsInfo{
				manager:   'maven'
				manifests: existing_manifests(dir, ['pom.xml'])
			}
		}
		'java-gradle' {
			DepsInfo{
				manager:   gradle_bin(dir)
				manifests: existing_manifests(dir, ['build.gradle', 'build.gradle.kts',
					'gradlew', 'settings.gradle'])
			}
		}
		'dotnet' {
			mut ms := []string{}
			for f in os.ls(dir) or { []string{} } {
				if f.ends_with('.csproj') || f.ends_with('.sln') {
					ms << f
				}
			}
			DepsInfo{
				manager:   'dotnet'
				manifests: ms
			}
		}
		'ruby' {
			DepsInfo{
				manager:   'bundler'
				manifests: existing_manifests(dir, ['Gemfile', 'Gemfile.lock'])
			}
		}
		'php' {
			DepsInfo{
				manager:   'composer'
				manifests: existing_manifests(dir, ['composer.json', 'composer.lock'])
			}
		}
		'cmake' {
			DepsInfo{
				manager:   'system'
				manifests: existing_manifests(dir, ['CMakeLists.txt'])
			}
		}
		'make' {
			DepsInfo{
				manager:   'none'
				manifests: existing_manifests(dir, ['Makefile', 'GNUmakefile', 'makefile'])
			}
		}
		'v' {
			DepsInfo{
				manager:   'vpm'
				manifests: existing_manifests(dir, ['v.mod', 'v.lock'])
			}
		}
		'c3' {
			DepsInfo{
				manager:   'c3c'
				manifests: existing_manifests(dir, ['project.json'])
			}
		}
		else {
			DepsInfo{}
		}
	}
}

// ==========================================================================
// shell 词法
// ==========================================================================

fn shlex_quote(s string) string {
	if s == '' {
		return "''"
	}
	mut safe := true
	for c in s {
		if !(c.is_letter() || c.is_digit() || c in [`_`, `-`, `.`, `/`, `:`, `@`, `%`, `+`, `=`]) {
			safe = false
			break
		}
	}
	if safe {
		return s
	}
	return "'" + s.replace("'", "'\\''") + "'"
}

fn shlex_join(words []string) string {
	return words.map(shlex_quote(it)).join(' ')
}

// shlex_split implements the subset of Python shlex.split used for --x args.
fn shlex_split(s string) []string {
	mut out := []string{}
	mut cur := ''
	mut quote := u8(0)
	mut has := false
	for c in s.bytes() {
		if quote != 0 {
			if c == quote {
				quote = 0
			} else {
				cur += c.ascii_str()
			}
			continue
		}
		if c == `'` || c == `"` {
			quote = c
			has = true
			continue
		}
		if c == ` ` || c == `\t` || c == `\n` {
			if has || cur != '' {
				out << cur
			}
			cur = ''
			has = false
			continue
		}
		cur += c.ascii_str()
	}
	if has || cur != '' {
		out << cur
	}
	return out
}

// ==========================================================================
// Git 集成
// ==========================================================================

fn git_lines(root string, args []string) ?[]string {
	cmd := 'cd ${shlex_quote(root)} && git ${shlex_join(args)} 2>/dev/null'
	res := os.execute(cmd)
	if res.exit_code != 0 {
		return none
	}
	mut lines := []string{}
	for l in res.output.split_into_lines() {
		if l != '' {
			lines << l
		}
	}
	return lines
}

fn git_repo_root(start string) ?string {
	out := git_lines(start, ['rev-parse', '--show-toplevel']) or { return none }
	if out.len == 0 {
		return none
	}
	return out[0]
}

fn git_changed(root string, since string, staged bool, unstaged bool) ?[]string {
	mut args := []string{}
	if staged && unstaged {
		args = ['diff', '--name-only', 'HEAD']
	} else if staged {
		args = ['diff', '--name-only', '--cached']
	} else if unstaged {
		args = ['diff', '--name-only']
	} else {
		rev := if since != '' { since } else { 'HEAD' }
		args = ['diff', '--name-only', rev]
	}
	mut changed := git_lines(root, args) or { []string{} }
	if !staged && since == '' {
		untracked := git_lines(root, ['ls-files', '--others', '--exclude-standard']) or { []string{} }
		changed << untracked
	}
	mut out := []string{}
	for f in changed {
		out << os.join_path(root, f)
	}
	return out
}

fn filter_by_changed(workspaces []Workspace, changed []string) []Workspace {
	if changed.len == 0 {
		return []
	}
	mut out := []Workspace{}
	for ws in workspaces {
		ws_path := os.real_path(ws.path)
		for f in changed {
			fp := os.real_path(f)
			if fp == ws_path || fp.starts_with(ws_path + os.path_separator) {
				out << ws
				break
			}
		}
	}
	return out
}

// ==========================================================================
// Workspace 发现
// ==========================================================================

const min_score = 5
const strong_score = 100

struct Detection {
	adapter Adapter
	score   int
	reasons []string
}

fn detect_one(root string, depth int) []Detection {
	det := Detector{
		root:      root
		max_depth: depth
	}
	mut out := []Detection{}
	for ad in adapters() {
		s, r := ad.detect(&det)
		if s > 0 {
			out << Detection{
				adapter: ad
				score:   s
				reasons: r
			}
		}
	}
	// 稳定排序：分数高的在前（Python 的 sort 是稳定的）。
	mut sorted := []Detection{}
	mut rest := out.clone()
	for rest.len > 0 {
		mut best := 0
		for i in 1 .. rest.len {
			if rest[i].score > rest[best].score {
				best = i
			}
		}
		sorted << rest[best]
		rest.delete(best)
	}
	return sorted
}

fn discover_workspaces(root string, max_depth int) []Workspace {
	root_dets := detect_one(root, max_depth)
	mut strong := []Detection{}
	for d in root_dets {
		if d.score >= strong_score {
			strong << d
		}
	}
	if strong.len > 0 {
		mut out := []Workspace{}
		// 混合语言：同目录检出的其他语言一并并列。
		for d in root_dets {
			out << Workspace{
				path:    root
				adapter: d.adapter
				score:   d.score
				reasons: d.reasons
				rel:     '.'
				kind:    detect_kind(d.adapter.name, root)
			}
		}
		return out
	}
	mut workspaces := []Workspace{}
	mut entries := os.ls(root) or { []string{} }
	entries.sort()
	for sub in entries {
		full := os.join_path(root, sub)
		if !os.is_dir(full) || sub.starts_with('.') || sub in ignore_dirs() {
			continue
		}
		sub_dets := detect_one(full, 2)
		if sub_dets.len == 0 || sub_dets[0].score < min_score {
			continue
		}
		for d in sub_dets {
			workspaces << Workspace{
				path:    full
				adapter: d.adapter
				score:   d.score
				reasons: d.reasons
				rel:     sub
				kind:    detect_kind(d.adapter.name, full)
			}
		}
	}
	if workspaces.len > 0 {
		return workspaces
	}
	if root_dets.len > 0 && root_dets[0].score >= min_score {
		mut out := []Workspace{}
		for d in root_dets {
			out << Workspace{
				path:    root
				adapter: d.adapter
				score:   d.score
				reasons: d.reasons
				rel:     '.'
				kind:    detect_kind(d.adapter.name, root)
			}
		}
		return out
	}
	return []
}

fn matches_only(ws &Workspace, patterns []string) bool {
	for p in patterns {
		if p.to_lower() == ws.adapter.name.to_lower() {
			return true
		}
		if glob_match(p, ws.rel) || glob_match(p + '/*', ws.rel) {
			return true
		}
		if ws.rel.contains(p) {
			return true
		}
	}
	return false
}

// upward_root walks up to the nearest directory with a detected workspace.
fn upward_root(start string, depth int) string {
	mut cur := start
	for _ in 0 .. 7 {
		if discover_workspaces(cur, depth).len > 0 {
			return cur
		}
		parent := os.dir(cur)
		if parent == cur {
			break
		}
		cur = parent
	}
	return start
}

// glob_match implements fnmatch-style '*' and '?' matching.
fn glob_match(pattern string, name string) bool {
	mut pi := 0
	mut ni := 0
	mut star := -1
	mut mark := 0
	for ni < name.len {
		if pi < pattern.len && (pattern[pi] == name[ni] || pattern[pi] == `?`) {
			pi++
			ni++
			continue
		}
		if pi < pattern.len && pattern[pi] == `*` {
			star = pi
			mark = ni
			pi++
			continue
		}
		if star != -1 {
			pi = star + 1
			mark++
			ni = mark
			continue
		}
		return false
	}
	for pi < pattern.len && pattern[pi] == `*` {
		pi++
	}
	return pi == pattern.len
}

// ==========================================================================
// 通用工具函数
// ==========================================================================

const python_exe = 'python3'

fn which(name string) bool {
	return os.find_abs_path_of_executable(name) or { '' } != ''
}

fn exists(d string, name string) bool {
	return os.exists(os.join_path(d, name))
}

struct NodePkg {
	main    string
	scripts map[string]string
}

struct ComposerPkg {
	scripts map[string]string
}

fn read_node_pkg(d string) NodePkg {
	text := os.read_file(os.join_path(d, 'package.json')) or { return NodePkg{} }
	pkg := json.decode(NodePkg, text) or { return NodePkg{} }
	return pkg
}

fn read_composer_scripts(d string) map[string]string {
	text := os.read_file(os.join_path(d, 'composer.json')) or { return map[string]string{} }
	pkg := json.decode(ComposerPkg, text) or { return map[string]string{} }
	return pkg.scripts
}

fn local_bin(d string, name string) bool {
	return os.exists(os.join_path(d, 'node_modules', '.bin', name))
}

fn module_available(mod string) bool {
	res := os.execute('${python_exe} -c "import ${mod}" 2>/dev/null')
	return res.exit_code == 0
}

fn gradle_bin(d string) string {
	if exists(d, 'gradlew') {
		return './gradlew'
	}
	return 'gradle'
}

fn node_pm(d string) string {
	if exists(d, 'pnpm-lock.yaml') && which('pnpm') {
		return 'pnpm'
	}
	if exists(d, 'yarn.lock') && which('yarn') {
		return 'yarn'
	}
	return 'npm'
}

fn py_pm(d string) (string, []string) {
	if exists(d, 'uv.lock') && which('uv') {
		return 'uv', ['uv']
	}
	if exists(d, 'poetry.lock') && which('poetry') {
		return 'poetry', ['poetry']
	}
	if exists(d, 'pdm.lock') && which('pdm') {
		return 'pdm', ['pdm']
	}
	if exists(d, 'Pipfile') && which('pipenv') {
		return 'pipenv', ['pipenv']
	}
	return 'pip', [python_exe, '-m', 'pip']
}

fn node_scripts(d string) map[string]string {
	sc := read_node_pkg(d).scripts
	if sc.len == 0 {
		return map[string]string{}
	}
	return sc
}

fn find_unique(d string, pattern string) ?string {
	mut hits := []string{}
	for f in os.ls(d) or { []string{} } {
		if glob_match(pattern, f) {
			hits << f
		}
	}
	if hits.len != 1 {
		return none
	}
	return os.join_path(d, hits[0])
}

fn opt_as_bool(opts map[string]OptValue, key string) bool {
	if v := opts[key] {
		return v.as_bool()
	}
	return false
}

fn opt_as_str(opts map[string]OptValue, key string) string {
	if v := opts[key] {
		return v.as_str()
	}
	return ''
}

// ==========================================================================
// 统一参数翻译
// ==========================================================================

fn sorted_keys(opts map[string]OptValue) []string {
	mut keys := opts.keys()
	keys.sort()
	return keys
}

fn rust_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		v := opts[k]
		match k {
			'release' { t.tool << '--release' }
			'verbose' { t.tool << '-v' }
			'quiet' { t.tool << '-q' }
			'jobs' {
				t.tool << '-j'
				t.tool << v.as_str()
			}
			'all_features' { t.tool << '--all-features' }
			'profile' {
				t.tool << '--profile'
				t.tool << v.as_str()
			}
			'target' {
				t.tool << '--target'
				t.tool << v.as_str()
			}
			'no_cache' { t.tool << '--offline' }
			'filter' {
				if action == 'test' {
					t.tool << v.as_str()
				}
			}
			'port' {
				t.script << '--port'
				t.script << v.as_str()
			}
			else {}
		}
	}
	return t
}

fn go_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		v := opts[k]
		match k {
			'verbose' { t.tool << '-v' }
			'jobs' {
				t.tool << '-p'
				t.tool << v.as_str()
			}
			'release' {
				t.tool << '-ldflags'
				t.tool << '-s -w'
			}
			'no_cache' { t.tool << '-a' }
			'filter' {
				if action == 'test' {
					t.tool << '-run'
					t.tool << v.as_str()
				}
			}
			'fail_fast' {
				if action == 'test' {
					t.tool << '-failfast'
				}
			}
			'coverage' {
				if action == 'test' {
					t.tool << '-cover'
				}
			}
			'timeout' {
				if action == 'test' {
					t.tool << '-timeout'
					t.tool << '${v.as_str()}s'
				}
			}
			'port' {
				t.script << '--port'
				t.script << v.as_str()
			}
			else {}
		}
	}
	return t
}

fn node_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		v := opts[k]
		match k {
			'verbose' {
				t.tool << '--loglevel'
				t.tool << 'verbose'
			}
			'quiet' { t.tool << '--silent' }
			'no_cache' { t.tool << '--prefer-offline' }
			'filter' {
				if action == 'test' {
					t.script << '--filter'
					t.script << v.as_str()
				}
			}
			'coverage' {
				if action == 'test' {
					t.script << '--coverage'
				}
			}
			'watch' {
				if action in ['test', 'run'] {
					t.script << '--watch'
				}
			}
			'port' {
				t.script << '--port'
				t.script << v.as_str()
			}
			else {}
		}
	}
	return t
}

fn py_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		v := opts[k]
		if action == 'test' {
			match k {
				'verbose' { t.tool << '-v' }
				'quiet' { t.tool << '-q' }
				'filter' {
					t.tool << '-k'
					t.tool << v.as_str()
				}
				'coverage' { t.tool << '--cov' }
				'jobs' {
					t.tool << '-n'
					t.tool << v.as_str()
				}
				'fail_fast' { t.tool << '-x' }
				'timeout' { t.tool << '--timeout=${v.as_str()}' }
				else {}
			}
		} else if action == 'build' {
			match k {
				'verbose' { t.tool << '-v' }
				'no_cache' { t.tool << '--no-isolation' }
				else {}
			}
		} else if action == 'run' {
			if k == 'port' {
				t.tool << '--port'
				t.tool << v.as_str()
			}
		} else if action in ['fmt', 'lint', 'check'] {
			if k == 'check' {
				t.tool << '--check'
			} else if k == 'fix' {
				t.tool << '--fix'
			}
		}
	}
	return t
}

fn mvn_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		v := opts[k]
		match k {
			'verbose' { t.tool << '-X' }
			'quiet' { t.tool << '-q' }
			'jobs' {
				t.tool << '-T'
				t.tool << v.as_str()
			}
			'profile' { t.tool << '-P${v.as_str()}' }
			'no_cache' { t.tool << '-o' }
			'filter' {
				if action == 'test' {
					t.tool << '-Dtest=${v.as_str()}'
				}
			}
			'fail_fast' {
				if action == 'test' {
					t.tool << '-ff'
				}
			}
			'tag' {
				if action == 'publish' {
					t.tool << '-Drevision=${v.as_str()}'
				}
			}
			else {}
		}
	}
	return t
}

fn gradle_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		v := opts[k]
		match k {
			'verbose' { t.tool << '--info' }
			'quiet' { t.tool << '-q' }
			'jobs' {
				t.tool << '--max-workers'
				t.tool << v.as_str()
			}
			'no_cache' { t.tool << '--no-build-cache' }
			'filter' {
				if action == 'test' {
					t.tool << '--tests'
					t.tool << v.as_str()
				}
			}
			else {}
		}
	}
	return t
}

fn dotnet_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		v := opts[k]
		match k {
			'release' {
				t.tool << '-c'
				t.tool << 'Release'
			}
			'verbose' {
				t.tool << '-v'
				t.tool << 'detailed'
			}
			'quiet' {
				t.tool << '-v'
				t.tool << 'quiet'
			}
			'jobs' { t.tool << '-m:${v.as_str()}' }
			'no_cache' { t.tool << '--no-incremental' }
			'target' {
				t.tool << '-f'
				t.tool << v.as_str()
			}
			'filter' {
				if action == 'test' {
					t.tool << '--filter'
					t.tool << v.as_str()
				}
			}
			'coverage' {
				if action == 'test' {
					t.tool << '--collect'
					t.tool << 'XPlat Code Coverage'
				}
			}
			'port' {
				t.script << '--port'
				t.script << v.as_str()
			}
			else {}
		}
	}
	return t
}

fn null_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	return Trans{}
}

// ==========================================================================
// 包规范解析
// ==========================================================================

struct PkgSpec {
	name    string
	version string
}

fn parse_specs(args []string) []PkgSpec {
	mut out := []PkgSpec{}
	for s in args {
		if !s.contains('@') || s.starts_with('@') {
			out << PkgSpec{
				name: s
			}
		} else {
			at := s.index_u8(`@`)
			out << PkgSpec{
				name:    s[..at]
				version: s[at + 1..]
			}
		}
	}
	return out
}

fn pip_ver(v string) string {
	s := v.trim_space()
	if s.starts_with('^') {
		parts := s[1..].split('.')
		major := parts[0].int()
		mut upper := '${major + 1}.0.0'
		if major == 0 && parts.len >= 2 {
			upper = '0.${parts[1].int() + 1}.0'
		}
		return '>=${s[1..]},<${upper}'
	}
	if s.starts_with('~') {
		parts := s[1..].split('.')
		if parts.len >= 2 {
			return '>=${s[1..]},<${parts[0].int()}.${parts[1].int() + 1}.0'
		}
	}
	for op in ['>=', '<=', '==', '!=', '~=', '<', '>'] {
		if s.contains(op) {
			return s
		}
	}
	return '==${s}'
}

fn all_digits(s string) bool {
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

fn go_ver_ok(v string) bool {
	if v == '' {
		return true
	}
	if v in ['latest', 'master', 'main'] {
		return true
	}
	if v.starts_with('v') {
		core := v[1..].all_before('-')
		parts := core.split('.')
		if parts.len == 3 && all_digits(parts[0]) && all_digits(parts[1]) && all_digits(parts[2]) {
			return true
		}
	}
	if v.contains('/') {
		segs := v.split('/')
		if segs.len == 2 && segs[0] != '' && segs[1] != '' {
			return true
		}
	}
	return false
}

// ==========================================================================
// 各语言动作工厂
// ==========================================================================

// ---------- Rust ----------

fn rust_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'build']))
}

fn rust_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(Cmd{
		argv:        ['cargo', 'run']
		passthrough: ['--']
	})
}

fn rust_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'test']))
}

fn rust_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'clean']))
}

fn rust_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'fetch']))
}

fn rust_fmt(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(Cmd{
		argv:        ['cargo', 'fmt']
		passthrough: ['--']
	})
}

fn rust_lint(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(Cmd{
		argv:        ['cargo', 'clippy']
		passthrough: ['--']
	})
}

fn rust_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'check']))
}

fn rust_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'doc', '--no-deps']))
}

fn rust_bench(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'bench']))
}

fn rust_pack(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'package']))
}

fn rust_publish(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'publish']))
}

fn rust_tree(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'tree']))
}

fn rust_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'tree', '--prefix', 'none']))
}

fn rust_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('cargo --version && rustc --version'))
}

fn rust_outdated(d string, args []string, opts map[string]OptValue) CmdSet {
	if !which('cargo-outdated') {
		return no_cmd()
	}
	return one_cmd(cmd_argv(['cargo', 'outdated']))
}

fn rust_audit(d string, args []string, opts map[string]OptValue) CmdSet {
	if !which('cargo-audit') {
		return no_cmd()
	}
	return one_cmd(cmd_argv(['cargo', 'audit']))
}

fn rust_get(d string, args []string, opts map[string]OptValue) CmdSet {
	if opt_as_bool(opts, 'global_') {
		mut cmds := []Cmd{}
		for sp in parse_specs(args) {
			mut argv := ['cargo', 'install', sp.name]
			if sp.version != '' {
				argv << '--version'
				argv << sp.version
			}
			cmds << cmd_argv(argv)
		}
		if cmds.len == 0 {
			return no_cmd()
		}
		return many_cmds(cmds)
	}
	if opt_as_bool(opts, 'update') && args.len == 0 {
		return one_cmd(cmd_argv(['cargo', 'update']))
	}
	if opt_as_bool(opts, 'update') {
		mut cmds := []Cmd{}
		for s in parse_specs(args) {
			cmds << cmd_argv(['cargo', 'update', '-p', s.name])
		}
		return many_cmds(cmds)
	}
	mut cmds := []Cmd{}
	for sp in parse_specs(args) {
		mut argv := ['cargo', 'add', sp.name]
		if sp.version != '' {
			argv << '${sp.name}@${sp.version}'
		}
		if opt_as_bool(opts, 'dev') {
			argv << '--dev'
		}
		if opt_as_bool(opts, 'exact') {
			argv << '--exact'
		}
		cmds << cmd_argv(argv)
	}
	if cmds.len == 0 {
		return no_cmd()
	}
	return many_cmds(cmds)
}

fn rust_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['cargo', 'remove']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn rust_search(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['cargo', 'search']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn rust_install_local(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'install', '--path', '.']))
}

fn rust_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['cargo', 'fix', '--allow-dirty', '--allow-staged']))
}

// ---------- Go ----------

fn go_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'build', './...']))
}

fn go_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(Cmd{
		argv:        ['go', 'run', '.']
		passthrough: ['--']
	})
}

fn go_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'test', './...']))
}

fn go_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'clean']))
}

fn go_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'mod', 'download']))
}

fn go_fmt(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'fmt', './...']))
}

fn go_lint(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'vet', './...']))
}

fn go_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'vet', './...']))
}

fn go_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'doc', './...']))
}

fn go_bench(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'test', '-bench=.', '-benchmem', './...']))
}

fn go_tree(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'mod', 'graph']))
}

fn go_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'list', '-m', 'all']))
}

fn go_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'version']))
}

fn go_outdated(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('go-mod-outdated') {
		return one_cmd(cmd_argv(['go', 'mod', 'outdated']))
	}
	return one_cmd(cmd_argv(['go', 'list', '-m', '-u', 'all']))
}

fn go_audit(d string, args []string, opts map[string]OptValue) CmdSet {
	if !which('govulncheck') {
		return no_cmd()
	}
	return one_cmd(cmd_argv(['govulncheck', './...']))
}

fn go_get(d string, args []string, opts map[string]OptValue) CmdSet {
	if opt_as_bool(opts, 'global_') {
		mut cmds := []Cmd{}
		for sp in parse_specs(args) {
			target := if sp.version != '' { '${sp.name}@${sp.version}' } else { sp.name }
			cmds << cmd_argv(['go', 'install', target])
		}
		return many_cmds(cmds)
	}
	if opt_as_bool(opts, 'update') {
		if args.len == 0 {
			return one_cmd(cmd_argv(['go', 'get', '-u', './...']))
		}
		for sp in parse_specs(args) {
			if sp.version != '' && !go_ver_ok(sp.version) {
				return cmd_err('go 不支持版本范围: ${sp.name}@${sp.version}')
			}
		}
		mut argv := ['go', 'get', '-u']
		for sp in parse_specs(args) {
			argv << sp.name
		}
		return one_cmd(cmd_argv(argv))
	}
	specs := parse_specs(args)
	for sp in specs {
		if sp.version != '' && !go_ver_ok(sp.version) {
			return cmd_err('go 不支持版本范围: ${sp.name}@${sp.version}')
		}
	}
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['go', 'get']
	for sp in specs {
		argv << if sp.version != '' { '${sp.name}@${sp.version}' } else { sp.name }
	}
	return one_cmd(cmd_argv(argv))
}

fn go_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut edit := ['go', 'mod', 'edit']
	for a in args {
		edit << '-droprequire=${a}'
	}
	return many_cmds([cmd_argv(edit), cmd_argv(['go', 'mod', 'tidy'])])
}

fn go_install_local(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'install', '.']))
}

fn go_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['go', 'fix', './...']))
}

// ---------- Node ----------

fn node_build(d string, args []string, opts map[string]OptValue) CmdSet {
	sc := node_scripts(d)
	if 'build' in sc {
		return one_cmd(Cmd{
			argv:        [node_pm(d), 'run', 'build']
			passthrough: ['--']
		})
	}
	if local_bin(d, 'tsc') {
		return one_cmd(cmd_argv(['npx', 'tsc']))
	}
	return no_cmd()
}

fn node_run(d string, args []string, opts map[string]OptValue) CmdSet {
	sc := node_scripts(d)
	for name in ['start', 'dev', 'serve'] {
		if name in sc {
			return one_cmd(Cmd{
				argv:        [node_pm(d), 'run', name]
				passthrough: ['--']
			})
		}
	}
	pkg := read_node_pkg(d)
	if pkg.main != '' && exists(d, pkg.main) {
		return one_cmd(cmd_argv(['node', pkg.main]))
	}
	if exists(d, 'index.js') {
		return one_cmd(cmd_argv(['node', 'index.js']))
	}
	return no_cmd()
}

fn node_test(d string, args []string, opts map[string]OptValue) CmdSet {
	sc := node_scripts(d)
	if 'test' in sc {
		return one_cmd(Cmd{
			argv:        [node_pm(d), 'test']
			passthrough: ['--']
		})
	}
	return no_cmd()
}

fn node_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	sc := node_scripts(d)
	if 'clean' in sc {
		return one_cmd(Cmd{
			argv:        [node_pm(d), 'run', 'clean']
			passthrough: ['--']
		})
	}
	return one_cmd(cmd_argv(['rm', '-rf', 'node_modules', 'dist', 'build', '.next']))
}

fn node_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'install']))
}

fn node_fmt(d string, args []string, opts map[string]OptValue) CmdSet {
	sc := node_scripts(d)
	if 'format' in sc {
		return one_cmd(Cmd{
			argv:        [node_pm(d), 'run', 'format']
			passthrough: ['--']
		})
	}
	if local_bin(d, 'prettier') {
		return one_cmd(cmd_argv(['npx', 'prettier', '--write', '.']))
	}
	return no_cmd()
}

fn node_lint(d string, args []string, opts map[string]OptValue) CmdSet {
	sc := node_scripts(d)
	if 'lint' in sc {
		return one_cmd(Cmd{
			argv:        [node_pm(d), 'run', 'lint']
			passthrough: ['--']
		})
	}
	if local_bin(d, 'eslint') {
		return one_cmd(cmd_argv(['npx', 'eslint', '.']))
	}
	return no_cmd()
}

fn node_check(d string, args []string, opts map[string]OptValue) CmdSet {
	if exists(d, 'tsconfig.json') {
		return one_cmd(cmd_argv(['npx', 'tsc', '--noEmit']))
	}
	return no_cmd()
}

fn node_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	if local_bin(d, 'typedoc') {
		return one_cmd(cmd_argv(['npx', 'typedoc']))
	}
	if local_bin(d, 'jsdoc') {
		return one_cmd(cmd_argv(['npx', 'jsdoc', '-r', 'src']))
	}
	return no_cmd()
}

fn node_bench(d string, args []string, opts map[string]OptValue) CmdSet {
	if local_bin(d, 'vitest') {
		return one_cmd(cmd_argv(['npx', 'vitest', 'bench']))
	}
	return no_cmd()
}

fn node_pack(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'pack']))
}

fn node_publish(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'publish']))
}

fn node_outdated(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'outdated']))
}

fn node_audit(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'audit']))
}

fn node_tree(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'ls']))
}

fn node_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'ls', '--json']))
}

fn node_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('node --version && npm --version'))
}

fn node_get(d string, args []string, opts map[string]OptValue) CmdSet {
	pm := node_pm(d)
	if opt_as_bool(opts, 'global_') {
		if args.len == 0 {
			return no_cmd()
		}
		mut argv := [pm, 'install', '-g']
		for s in parse_specs(args) {
			argv << if s.version != '' { '${s.name}@${s.version}' } else { s.name }
		}
		return one_cmd(cmd_argv(argv))
	}
	if opt_as_bool(opts, 'update') {
		mut argv := [pm, 'update']
		argv << args
		return one_cmd(cmd_argv(argv))
	}
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := [pm, 'install']
	if opt_as_bool(opts, 'dev') {
		argv << '-D'
	}
	if opt_as_bool(opts, 'exact') {
		argv << '--save-exact'
	}
	for s in parse_specs(args) {
		argv << if s.version != '' { '${s.name}@${s.version}' } else { s.name }
	}
	return one_cmd(cmd_argv(argv))
}

fn node_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := [node_pm(d), 'uninstall']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn node_search(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := [node_pm(d), 'search']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn node_install_local(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([node_pm(d), 'link']))
}

fn node_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	if local_bin(d, 'eslint') {
		return one_cmd(cmd_argv(['npx', 'eslint', '.', '--fix']))
	}
	return no_cmd()
}

// ---------- Python ----------

const py_clean = "
import os, glob, shutil
for p in (glob.glob('**/__pycache__', recursive=True)
          + glob.glob('**/*.egg-info', recursive=True)
          + ['build', 'dist', '.pytest_cache', '.mypy_cache', '.ruff_cache']):
    if os.path.isdir(p): shutil.rmtree(p, ignore_errors=True)
for p in glob.glob('**/*.pyc', recursive=True):
    try: os.remove(p)
    except OSError: pass
"

fn py_build(d string, args []string, opts map[string]OptValue) CmdSet {
	if !exists(d, 'pyproject.toml') && !exists(d, 'setup.py') {
		return no_cmd()
	}
	if module_available('build') {
		return one_cmd(cmd_argv([python_exe, '-m', 'build']))
	}
	if exists(d, 'setup.py') {
		return one_cmd(cmd_argv([python_exe, 'setup.py', 'bdist_wheel']))
	}
	return one_cmd(cmd_argv([python_exe, '-m', 'pip', 'wheel', '--no-deps', '-w', 'dist', '.']))
}

fn py_run(d string, args []string, opts map[string]OptValue) CmdSet {
	if exists(d, 'main.py') {
		return one_cmd(cmd_argv([python_exe, 'main.py']))
	}
	if exists(d, '__main__.py') {
		return one_cmd(cmd_argv([python_exe, '.']))
	}
	mod := os.base(d).replace('-', '_')
	if exists(d, os.join_path(mod, '__main__.py')) {
		return one_cmd(cmd_argv([python_exe, '-m', mod]))
	}
	return no_cmd()
}

fn py_test(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('pytest') {
		return one_cmd(cmd_argv(['pytest']))
	}
	return one_cmd(cmd_argv([python_exe, '-m', 'unittest', 'discover']))
}

fn py_clean_cmd(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([python_exe, '-c', py_clean]))
}

fn py_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	_, base := py_pm(d)
	if exists(d, 'pyproject.toml') {
		mut argv := base.clone()
		argv << ['install', '-e', '.']
		return one_cmd(cmd_argv(argv))
	}
	if exists(d, 'requirements.txt') {
		mut argv := base.clone()
		argv << ['install', '-r', 'requirements.txt']
		return one_cmd(cmd_argv(argv))
	}
	return no_cmd()
}

fn py_fmt(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('ruff') {
		return one_cmd(cmd_argv(['ruff', 'format', '.']))
	}
	if which('black') {
		return one_cmd(cmd_argv(['black', '.']))
	}
	return no_cmd()
}

fn py_lint(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('ruff') {
		return one_cmd(cmd_argv(['ruff', 'check', '.']))
	}
	if which('flake8') {
		return one_cmd(cmd_argv(['flake8']))
	}
	return no_cmd()
}

fn py_check(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('ruff') {
		return one_cmd(cmd_argv(['ruff', 'check', '.']))
	}
	return one_cmd(cmd_argv([python_exe, '-m', 'compileall', '-q', '.']))
}

fn py_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('pdoc') {
		return one_cmd(cmd_argv(['pdoc', './src']))
	}
	if which('sphinx-build') {
		return one_cmd(cmd_argv(['sphinx-build', '-b', 'html', 'docs', 'docs/_build']))
	}
	return no_cmd()
}

fn py_bench(d string, args []string, opts map[string]OptValue) CmdSet {
	if module_available('pytest_benchmark') {
		return one_cmd(cmd_argv(['pytest', '--benchmark-only']))
	}
	return no_cmd()
}

fn py_pack(d string, args []string, opts map[string]OptValue) CmdSet {
	return py_build(d, args, opts)
}

fn py_publish(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('twine') {
		return one_cmd(cmd_argv(['twine', 'upload', 'dist/*']))
	}
	pm, _ := py_pm(d)
	if pm == 'uv' {
		return one_cmd(cmd_argv(['uv', 'publish']))
	}
	if pm == 'poetry' {
		return one_cmd(cmd_argv(['poetry', 'publish']))
	}
	return no_cmd()
}

fn py_outdated(d string, args []string, opts map[string]OptValue) CmdSet {
	pm, base := py_pm(d)
	if pm == 'uv' {
		return one_cmd(cmd_argv(['uv', 'pip', 'list', '--outdated']))
	}
	if pm == 'poetry' {
		return one_cmd(cmd_argv(['poetry', 'show', '--outdated']))
	}
	if pm == 'pdm' {
		return one_cmd(cmd_argv(['pdm', 'list', '--outdated']))
	}
	mut argv := base.clone()
	argv << ['list', '--outdated']
	return one_cmd(cmd_argv(argv))
}

fn py_audit(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('pip-audit') {
		return one_cmd(cmd_argv(['pip-audit']))
	}
	return no_cmd()
}

fn py_tree(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('pipdeptree') {
		return one_cmd(cmd_argv(['pipdeptree']))
	}
	_, base := py_pm(d)
	mut argv := base.clone()
	argv << 'list'
	return one_cmd(cmd_argv(argv))
}

fn py_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	pm, base := py_pm(d)
	if pm == 'uv' {
		return one_cmd(cmd_argv(['uv', 'pip', 'freeze']))
	}
	mut argv := base.clone()
	argv << 'freeze'
	return one_cmd(cmd_argv(argv))
}

fn py_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([python_exe, '--version']))
}

fn py_install_local(d string, args []string, opts map[string]OptValue) CmdSet {
	_, base := py_pm(d)
	mut argv := base.clone()
	argv << ['install', '-e', '.']
	return one_cmd(cmd_argv(argv))
}

fn py_get(d string, args []string, opts map[string]OptValue) CmdSet {
	pm, base := py_pm(d)
	specs := parse_specs(args)
	if opt_as_bool(opts, 'global_') {
		if which('pipx') {
			mut argv := ['pipx', 'install']
			for s in specs {
				argv << if s.version != '' { '${s.name}==${s.version}' } else { s.name }
			}
			return one_cmd(cmd_argv(argv))
		}
		mut argv := [python_exe, '-m', 'pip', 'install', '--user']
		for s in specs {
			argv << if s.version != '' { '${s.name}==${s.version}' } else { s.name }
		}
		return one_cmd(cmd_argv(argv))
	}
	if opt_as_bool(opts, 'update') {
		if pm == 'uv' {
			return one_cmd(cmd_argv(['uv', 'lock', '--upgrade']))
		}
		if pm == 'poetry' {
			mut argv := ['poetry', 'update']
			argv << args
			return one_cmd(cmd_argv(argv))
		}
		if pm == 'pdm' {
			mut argv := ['pdm', 'update']
			argv << args
			return one_cmd(cmd_argv(argv))
		}
		if pm == 'pipenv' {
			mut argv := ['pipenv', 'update']
			argv << args
			return one_cmd(cmd_argv(argv))
		}
		mut argv := base.clone()
		argv << ['install', '--upgrade']
		argv << args
		return one_cmd(cmd_argv(argv))
	}
	mut targets := []string{}
	for s in specs {
		if s.version != '' {
			ver := if opt_as_bool(opts, 'exact') { '==${s.version}' } else { pip_ver(s.version) }
			targets << '${s.name}${ver}'
		} else {
			targets << s.name
		}
	}
	if pm == 'uv' {
		mut argv := ['uv', 'add']
		if opt_as_bool(opts, 'dev') {
			argv << '--dev'
		}
		if targets.len == 0 {
			return no_cmd()
		}
		argv << targets
		return one_cmd(cmd_argv(argv))
	}
	if pm == 'poetry' {
		mut argv := ['poetry', 'add']
		if opt_as_bool(opts, 'dev') {
			argv << ['--group', 'dev']
		}
		if targets.len == 0 {
			return no_cmd()
		}
		argv << targets
		return one_cmd(cmd_argv(argv))
	}
	if pm == 'pdm' {
		mut argv := ['pdm', 'add']
		if opt_as_bool(opts, 'dev') {
			argv << '-d'
		}
		if targets.len == 0 {
			return no_cmd()
		}
		argv << targets
		return one_cmd(cmd_argv(argv))
	}
	if pm == 'pipenv' {
		mut argv := ['pipenv', 'install']
		if opt_as_bool(opts, 'dev') {
			argv << '--dev'
		}
		if targets.len == 0 {
			return no_cmd()
		}
		argv << targets
		return one_cmd(cmd_argv(argv))
	}
	if targets.len == 0 {
		return no_cmd()
	}
	mut argv := base.clone()
	argv << 'install'
	argv << targets
	return one_cmd(cmd_argv(argv))
}

fn py_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	pm, base := py_pm(d)
	if pm == 'uv' {
		mut argv := ['uv', 'remove']
		argv << args
		return one_cmd(cmd_argv(argv))
	}
	if pm == 'poetry' {
		mut argv := ['poetry', 'remove']
		argv << args
		return one_cmd(cmd_argv(argv))
	}
	if pm == 'pdm' {
		mut argv := ['pdm', 'remove']
		argv << args
		return one_cmd(cmd_argv(argv))
	}
	mut argv := base.clone()
	argv << ['uninstall', '-y']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn py_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	if which('ruff') {
		return one_cmd(cmd_argv(['ruff', 'check', '--fix', '.']))
	}
	if which('black') {
		return one_cmd(cmd_argv(['black', '.']))
	}
	return no_cmd()
}

// ---------- Java Maven ----------

fn mvn_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '-q', '-DskipTests', 'package']))
}

fn mvn_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '-q', 'exec:java']))
}

fn mvn_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', 'test']))
}

fn mvn_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', 'clean']))
}

fn mvn_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '-q', 'dependency:resolve']))
}

fn mvn_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '-q', 'validate']))
}

fn mvn_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '-q', 'javadoc:javadoc']))
}

fn mvn_pack(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '-q', '-DskipTests', 'package']))
}

fn mvn_publish(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', 'deploy']))
}

fn mvn_outdated(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', 'versions:display-dependency-updates']))
}

fn mvn_tree(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', 'dependency:tree']))
}

fn mvn_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', 'dependency:list']))
}

fn mvn_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '--version']))
}

fn mvn_install_local(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', '-q', '-DskipTests', 'install']))
}

fn mvn_audit(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['mvn', 'org.owasp:dependency-check-maven:check']))
}

// ---------- Java Gradle ----------

fn gradle_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'build']))
}

fn gradle_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'run']))
}

fn gradle_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'test']))
}

fn gradle_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'clean']))
}

fn gradle_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'dependencies']))
}

fn gradle_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'check']))
}

fn gradle_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'javadoc']))
}

fn gradle_pack(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'jar']))
}

fn gradle_publish(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'publish']))
}

fn gradle_tree(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'dependencies']))
}

fn gradle_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), '--version']))
}

fn gradle_install_local(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv([gradle_bin(d), 'publishToMavenLocal']))
}

fn gradle_lint(d string, args []string, opts map[string]OptValue) CmdSet {
	mut content := ''
	for f in ['build.gradle', 'build.gradle.kts'] {
		if exists(d, f) {
			content = os.read_file(os.join_path(d, f)) or { '' }
			break
		}
	}
	if content.contains('spotless') {
		return one_cmd(cmd_argv([gradle_bin(d), 'spotlessCheck']))
	}
	return one_cmd(cmd_argv([gradle_bin(d), 'check']))
}

fn gradle_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	mut content := ''
	for f in ['build.gradle', 'build.gradle.kts'] {
		if exists(d, f) {
			content = os.read_file(os.join_path(d, f)) or { '' }
			break
		}
	}
	if content.contains('spotless') {
		return one_cmd(cmd_argv([gradle_bin(d), 'spotlessApply']))
	}
	return no_cmd()
}

// ---------- .NET ----------

fn dotnet_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'build']))
}

fn dotnet_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(Cmd{
		argv:        ['dotnet', 'run']
		passthrough: ['--']
	})
}

fn dotnet_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'test']))
}

fn dotnet_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'clean']))
}

fn dotnet_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'restore']))
}

fn dotnet_fmt(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'format']))
}

fn dotnet_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'build', '--no-restore']))
}

fn dotnet_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'build', '-p:GenerateDocumentationFile=true']))
}

fn dotnet_pack(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'pack']))
}

fn dotnet_publish(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('dotnet nuget push bin/Release/*.nupkg'))
}

fn dotnet_outdated(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'list', 'package', '--outdated']))
}

fn dotnet_audit(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'list', 'package', '--vulnerable']))
}

fn dotnet_tree(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'list', 'package', '--include-transitive']))
}

fn dotnet_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'list', 'package']))
}

fn dotnet_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', '--version']))
}

fn dotnet_get(d string, args []string, opts map[string]OptValue) CmdSet {
	if opt_as_bool(opts, 'global_') {
		if args.len == 0 {
			return no_cmd()
		}
		mut argv := ['dotnet', 'tool', 'install', '-g']
		argv << args
		return one_cmd(cmd_argv(argv))
	}
	if opt_as_bool(opts, 'update') {
		return one_cmd(cmd_argv(['dotnet', 'list', 'package', '--outdated']))
	}
	mut cmds := []Cmd{}
	for s in parse_specs(args) {
		mut argv := ['dotnet', 'add', 'package', s.name]
		if s.version != '' {
			argv << '--version'
			argv << s.version
		}
		cmds << cmd_argv(argv)
	}
	if cmds.len == 0 {
		return no_cmd()
	}
	return many_cmds(cmds)
}

fn dotnet_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['dotnet', 'remove', 'package']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn dotnet_search(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['dotnet', 'package', 'search']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn dotnet_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['dotnet', 'format']))
}

// ---------- Ruby ----------

fn ruby_run(d string, args []string, opts map[string]OptValue) CmdSet {
	if exists(d, 'main.rb') {
		return one_cmd(cmd_argv(['ruby', 'main.rb']))
	}
	if exists(d, 'app.rb') {
		return one_cmd(cmd_argv(['ruby', 'app.rb']))
	}
	return no_cmd()
}

fn ruby_test(d string, args []string, opts map[string]OptValue) CmdSet {
	if os.is_dir(os.join_path(d, 'spec')) {
		return one_cmd(cmd_argv(['bundle', 'exec', 'rspec']))
	}
	return one_cmd(cmd_argv(['bundle', 'exec', 'rake', 'test']))
}

fn ruby_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	if exists(d, 'Gemfile') {
		return one_cmd(cmd_argv(['bundle', 'install']))
	}
	return no_cmd()
}

fn ruby_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('rm -rf pkg *.gem .bundle && bundle clean --force'))
}

fn ruby_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell("for f in `find . -name '*.rb' -not -path './vendor/*'`; do ruby -c \"\$f\" || exit 1; done"))
}

fn ruby_pack(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('gem build *.gemspec'))
}

fn ruby_publish(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('gem push *.gem'))
}

fn ruby_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['bundle', 'list']))
}

fn ruby_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('ruby --version && bundle --version'))
}

fn ruby_get(d string, args []string, opts map[string]OptValue) CmdSet {
	if opt_as_bool(opts, 'global_') {
		mut cmds := []Cmd{}
		for s in parse_specs(args) {
			mut argv := ['gem', 'install', s.name]
			if s.version != '' {
				argv << '-v'
				argv << s.version
			}
			cmds << cmd_argv(argv)
		}
		if cmds.len == 0 {
			return no_cmd()
		}
		return many_cmds(cmds)
	}
	if opt_as_bool(opts, 'update') {
		mut argv := ['bundle', 'update']
		argv << args
		return one_cmd(cmd_argv(argv))
	}
	mut cmds := []Cmd{}
	for s in parse_specs(args) {
		mut argv := ['bundle', 'add', s.name]
		if s.version != '' {
			argv << '--version'
			argv << s.version
		}
		if opt_as_bool(opts, 'dev') {
			argv << ['--group', 'development']
		}
		cmds << cmd_argv(argv)
	}
	if cmds.len == 0 {
		return no_cmd()
	}
	return many_cmds(cmds)
}

fn ruby_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['bundle', 'remove']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn ruby_search(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['gem', 'search']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn ruby_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	if !which('rubocop') {
		return no_cmd()
	}
	return one_cmd(cmd_argv(['rubocop', '-a']))
}

// ---------- PHP ----------

fn php_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['php', '-S', 'localhost:8000']))
}

fn php_test(d string, args []string, opts map[string]OptValue) CmdSet {
	if exists(d, 'vendor/bin/phpunit') {
		return one_cmd(cmd_argv(['vendor/bin/phpunit']))
	}
	return no_cmd()
}

fn php_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	if exists(d, 'composer.json') {
		return one_cmd(cmd_argv(['composer', 'install']))
	}
	return no_cmd()
}

fn php_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell("find . -name '*.php' -not -path './vendor/*' -exec php -l {} +"))
}

fn php_build(d string, args []string, opts map[string]OptValue) CmdSet {
	scripts := read_composer_scripts(d)
	if 'build' in scripts {
		return one_cmd(cmd_argv(['composer', 'run-script', 'build']))
	}
	return one_cmd(cmd_shell("find . -name '*.php' -not -path './vendor/*' -exec php -l {} +"))
}

fn php_freeze(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['composer', 'show']))
}

fn php_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('php --version && composer --version'))
}

fn php_get(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['composer', 'require']
	if opt_as_bool(opts, 'dev') {
		argv << '--dev'
	}
	for s in parse_specs(args) {
		argv << if s.version != '' { '${s.name}:${s.version}' } else { s.name }
	}
	return one_cmd(cmd_argv(argv))
}

fn php_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['composer', 'remove']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn php_search(d string, args []string, opts map[string]OptValue) CmdSet {
	if args.len == 0 {
		return no_cmd()
	}
	mut argv := ['composer', 'search']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn php_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	scripts := read_composer_scripts(d)
	if 'fix' in scripts {
		return one_cmd(cmd_argv(['composer', 'run-script', 'fix']))
	}
	return no_cmd()
}

// ---------- CMake / Make ----------

fn cmake_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('cmake -S . -B build && cmake --build build --parallel'))
}

fn cmake_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('ctest --test-dir build --output-on-failure'))
}

fn cmake_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	if os.is_dir(os.join_path(d, 'build')) {
		return one_cmd(cmd_shell('cmake --build build --target clean'))
	}
	return one_cmd(cmd_shell('rm -rf build'))
}

fn cmake_deps(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('cmake -S . -B build'))
}

fn make_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['make']))
}

fn make_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['make', 'run']))
}

fn make_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['make', 'test']))
}

fn make_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['make', 'clean']))
}

// ---------- V ----------

fn v_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		match k {
			'verbose' { t.tool << '-stats' }
			'quiet' { t.tool << '-q' }
			else {}
		}
	}
	return t
}

// v_exe locates the V compiler: $VEXE first, then PATH.
fn v_exe() ?string {
	vexe := os.getenv('VEXE').trim_space()
	if vexe != '' && os.exists(vexe) {
		return vexe
	}
	if which('v') {
		return 'v'
	}
	return none
}

fn v_build(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	if detect_kind('v', d) == ProjectKind.lib {
		return one_cmd(cmd_argv([exe, '-shared', '.']))
	}
	return one_cmd(cmd_argv([exe, '.']))
}

fn v_run(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	if detect_kind('v', d) == ProjectKind.lib {
		return cmd_err("'run' 在此状态不可用（库目录）")
	}
	return one_cmd(Cmd{
		argv:        [exe, 'run', '.']
		passthrough: ['--']
	})
}

fn v_test(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	return one_cmd(cmd_argv([exe, 'test', '.']))
}

fn v_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_shell('rm -f ${shlex_quote(os.base(d))} ./*.tmp.c'))
}

fn v_fmt(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	return one_cmd(cmd_argv([exe, 'fmt', '-w', '.']))
}

fn v_lint(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	return one_cmd(cmd_argv([exe, 'vet', '.']))
}

fn v_check(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	if detect_kind('v', d) == ProjectKind.lib {
		return one_cmd(cmd_argv([exe, '-shared', '-check', '.']))
	}
	return one_cmd(cmd_argv([exe, '-check', '.']))
}

fn v_doc(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	return one_cmd(cmd_argv([exe, 'doc', '.']))
}

fn v_version(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	return one_cmd(cmd_argv([exe, 'version']))
}

fn v_get(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	if args.len == 0 {
		return no_cmd()
	}
	if opt_as_bool(opts, 'update') {
		mut cmds := []Cmd{}
		for s in parse_specs(args) {
			cmds << cmd_argv([exe, 'update', s.name])
		}
		return many_cmds(cmds)
	}
	mut cmds := []Cmd{}
	for s in parse_specs(args) {
		if s.version != '' {
			return cmd_err('v 不支持指定版本: ${s.name}@${s.version}')
		}
		cmds << cmd_argv([exe, 'install', s.name])
	}
	return many_cmds(cmds)
}

fn v_remove(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	mut cmds := []Cmd{}
	for s in parse_specs(args) {
		cmds << cmd_argv([exe, 'remove', s.name])
	}
	return many_cmds(cmds)
}

fn v_search(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	mut argv := [exe, 'search']
	argv << args
	return one_cmd(cmd_argv(argv))
}

fn v_outdated(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	return one_cmd(cmd_argv([exe, 'outdated']))
}

fn v_fix(d string, args []string, opts map[string]OptValue) CmdSet {
	exe := v_exe() or { return cmd_err('找不到 V 编译器：请设置 VEXE 或把 v 加入 PATH') }
	return one_cmd(cmd_argv([exe, 'fmt', '-w', '.']))
}

// ---------- C3 ----------

fn c3_translate(action string, opts map[string]OptValue, cmd Cmd) Trans {
	mut t := Trans{}
	for k in sorted_keys(opts) {
		match k {
			'verbose' { t.tool << '-v' }
			'quiet' { t.tool << '-q' }
			else {}
		}
	}
	return t
}

fn c3_build(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['c3c', 'build']))
}

fn c3_run(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(Cmd{
		argv:        ['c3c', 'run']
		passthrough: ['--']
	})
}

fn c3_test(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['c3c', 'test']))
}

fn c3_clean(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['c3c', 'clean']))
}

fn c3_check(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['c3c', '-C', 'build']))
}

fn c3_version(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['c3c', '--version']))
}

fn c3_get(d string, args []string, opts map[string]OptValue) CmdSet {
	mut cmds := []Cmd{}
	for s in parse_specs(args) {
		cmds << cmd_argv(['c3c', 'vendor-fetch', s.name])
	}
	return many_cmds(cmds)
}

fn c3_search(d string, args []string, opts map[string]OptValue) CmdSet {
	return one_cmd(cmd_argv(['c3c', 'fetch-list']))
}

// ==========================================================================
// 适配器注册表
// ==========================================================================

fn spec(f ActionFactory, t Translator, mode string) ActionSpec {
	return ActionSpec{
		factory:   f
		translate: t
		arg_mode:  mode
	}
}

fn rust_actions() map[string]ActionSpec {
	return {
		'build':         spec(rust_build, rust_translate, 'passthrough')
		'run':           spec(rust_run, rust_translate, 'passthrough')
		'test':          spec(rust_test, rust_translate, 'passthrough')
		'clean':         spec(rust_clean, rust_translate, 'none')
		'deps':          spec(rust_deps, rust_translate, 'none')
		'fmt':           spec(rust_fmt, rust_translate, 'passthrough')
		'lint':          spec(rust_lint, rust_translate, 'passthrough')
		'check':         spec(rust_check, rust_translate, 'passthrough')
		'doc':           spec(rust_doc, rust_translate, 'passthrough')
		'bench':         spec(rust_bench, rust_translate, 'passthrough')
		'pack':          spec(rust_pack, rust_translate, 'passthrough')
		'publish':       spec(rust_publish, rust_translate, 'passthrough')
		'outdated':      spec(rust_outdated, rust_translate, 'passthrough')
		'audit':         spec(rust_audit, rust_translate, 'passthrough')
		'tree':          spec(rust_tree, rust_translate, 'passthrough')
		'freeze':        spec(rust_freeze, rust_translate, 'none')
		'version':       spec(rust_version, rust_translate, 'none')
		'install-local': spec(rust_install_local, rust_translate, 'none')
		'get':           spec(rust_get, rust_translate, 'positional')
		'remove':        spec(rust_remove, rust_translate, 'positional')
		'search':        spec(rust_search, rust_translate, 'positional')
		'vet':           spec(rust_lint, rust_translate, 'passthrough')
		'fix':           spec(rust_fix, rust_translate, 'passthrough')
	}
}

fn go_actions() map[string]ActionSpec {
	return {
		'build':         spec(go_build, go_translate, 'passthrough')
		'run':           spec(go_run, go_translate, 'passthrough')
		'test':          spec(go_test, go_translate, 'passthrough')
		'clean':         spec(go_clean, go_translate, 'none')
		'deps':          spec(go_deps, go_translate, 'none')
		'fmt':           spec(go_fmt, go_translate, 'passthrough')
		'lint':          spec(go_lint, go_translate, 'passthrough')
		'check':         spec(go_check, go_translate, 'passthrough')
		'doc':           spec(go_doc, go_translate, 'passthrough')
		'bench':         spec(go_bench, go_translate, 'passthrough')
		'outdated':      spec(go_outdated, go_translate, 'passthrough')
		'audit':         spec(go_audit, go_translate, 'passthrough')
		'tree':          spec(go_tree, go_translate, 'passthrough')
		'freeze':        spec(go_freeze, go_translate, 'none')
		'version':       spec(go_version, go_translate, 'none')
		'install-local': spec(go_install_local, go_translate, 'none')
		'get':           spec(go_get, go_translate, 'positional')
		'remove':        spec(go_remove, go_translate, 'positional')
		'vet':           spec(go_lint, go_translate, 'passthrough')
		'fix':           spec(go_fix, go_translate, 'passthrough')
	}
}

fn node_actions() map[string]ActionSpec {
	return {
		'build':         spec(node_build, node_translate, 'passthrough')
		'run':           spec(node_run, node_translate, 'passthrough')
		'test':          spec(node_test, node_translate, 'passthrough')
		'clean':         spec(node_clean, node_translate, 'none')
		'deps':          spec(node_deps, node_translate, 'none')
		'fmt':           spec(node_fmt, node_translate, 'passthrough')
		'lint':          spec(node_lint, node_translate, 'passthrough')
		'check':         spec(node_check, node_translate, 'passthrough')
		'doc':           spec(node_doc, node_translate, 'passthrough')
		'bench':         spec(node_bench, node_translate, 'passthrough')
		'pack':          spec(node_pack, node_translate, 'passthrough')
		'publish':       spec(node_publish, node_translate, 'passthrough')
		'outdated':      spec(node_outdated, node_translate, 'passthrough')
		'audit':         spec(node_audit, node_translate, 'passthrough')
		'tree':          spec(node_tree, node_translate, 'passthrough')
		'freeze':        spec(node_freeze, node_translate, 'none')
		'version':       spec(node_version, node_translate, 'none')
		'install-local': spec(node_install_local, node_translate, 'none')
		'get':           spec(node_get, node_translate, 'positional')
		'remove':        spec(node_remove, node_translate, 'positional')
		'search':        spec(node_search, node_translate, 'positional')
		'vet':           spec(node_lint, node_translate, 'passthrough')
		'fix':           spec(node_fix, node_translate, 'passthrough')
	}
}

fn python_actions() map[string]ActionSpec {
	return {
		'build':         spec(py_build, py_translate, 'passthrough')
		'run':           spec(py_run, py_translate, 'passthrough')
		'test':          spec(py_test, py_translate, 'passthrough')
		'clean':         spec(py_clean_cmd, py_translate, 'none')
		'deps':          spec(py_deps, py_translate, 'none')
		'fmt':           spec(py_fmt, py_translate, 'passthrough')
		'lint':          spec(py_lint, py_translate, 'passthrough')
		'check':         spec(py_check, py_translate, 'passthrough')
		'doc':           spec(py_doc, py_translate, 'passthrough')
		'bench':         spec(py_bench, py_translate, 'passthrough')
		'pack':          spec(py_pack, py_translate, 'passthrough')
		'publish':       spec(py_publish, py_translate, 'passthrough')
		'outdated':      spec(py_outdated, py_translate, 'passthrough')
		'audit':         spec(py_audit, py_translate, 'passthrough')
		'tree':          spec(py_tree, py_translate, 'passthrough')
		'freeze':        spec(py_freeze, py_translate, 'none')
		'version':       spec(py_version, py_translate, 'none')
		'install-local': spec(py_install_local, py_translate, 'none')
		'get':           spec(py_get, py_translate, 'positional')
		'remove':        spec(py_remove, py_translate, 'positional')
		'vet':           spec(py_lint, py_translate, 'passthrough')
		'fix':           spec(py_fix, py_translate, 'passthrough')
	}
}

fn maven_actions() map[string]ActionSpec {
	return {
		'build':         spec(mvn_build, mvn_translate, 'passthrough')
		'run':           spec(mvn_run, mvn_translate, 'passthrough')
		'test':          spec(mvn_test, mvn_translate, 'passthrough')
		'clean':         spec(mvn_clean, mvn_translate, 'none')
		'deps':          spec(mvn_deps, mvn_translate, 'none')
		'check':         spec(mvn_check, mvn_translate, 'passthrough')
		'doc':           spec(mvn_doc, mvn_translate, 'passthrough')
		'pack':          spec(mvn_pack, mvn_translate, 'passthrough')
		'publish':       spec(mvn_publish, mvn_translate, 'passthrough')
		'outdated':      spec(mvn_outdated, mvn_translate, 'passthrough')
		'audit':         spec(mvn_audit, mvn_translate, 'passthrough')
		'tree':          spec(mvn_tree, mvn_translate, 'passthrough')
		'freeze':        spec(mvn_freeze, mvn_translate, 'none')
		'version':       spec(mvn_version, mvn_translate, 'none')
		'install-local': spec(mvn_install_local, mvn_translate, 'none')
		'vet':           spec(mvn_check, mvn_translate, 'passthrough')
	}
}

fn gradle_actions() map[string]ActionSpec {
	return {
		'build':         spec(gradle_build, gradle_translate, 'passthrough')
		'run':           spec(gradle_run, gradle_translate, 'passthrough')
		'test':          spec(gradle_test, gradle_translate, 'passthrough')
		'clean':         spec(gradle_clean, gradle_translate, 'none')
		'deps':          spec(gradle_deps, gradle_translate, 'none')
		'lint':          spec(gradle_lint, gradle_translate, 'passthrough')
		'check':         spec(gradle_check, gradle_translate, 'passthrough')
		'doc':           spec(gradle_doc, gradle_translate, 'passthrough')
		'pack':          spec(gradle_pack, gradle_translate, 'passthrough')
		'publish':       spec(gradle_publish, gradle_translate, 'passthrough')
		'tree':          spec(gradle_tree, gradle_translate, 'passthrough')
		'version':       spec(gradle_version, gradle_translate, 'none')
		'install-local': spec(gradle_install_local, gradle_translate, 'none')
		'vet':           spec(gradle_check, gradle_translate, 'passthrough')
		'fix':           spec(gradle_fix, gradle_translate, 'passthrough')
	}
}

fn dotnet_actions() map[string]ActionSpec {
	return {
		'build':         spec(dotnet_build, dotnet_translate, 'passthrough')
		'run':           spec(dotnet_run, dotnet_translate, 'passthrough')
		'test':          spec(dotnet_test, dotnet_translate, 'passthrough')
		'clean':         spec(dotnet_clean, dotnet_translate, 'none')
		'deps':          spec(dotnet_deps, dotnet_translate, 'none')
		'fmt':           spec(dotnet_fmt, dotnet_translate, 'passthrough')
		'check':         spec(dotnet_check, dotnet_translate, 'passthrough')
		'doc':           spec(dotnet_doc, dotnet_translate, 'passthrough')
		'pack':          spec(dotnet_pack, dotnet_translate, 'passthrough')
		'publish':       spec(dotnet_publish, dotnet_translate, 'passthrough')
		'outdated':      spec(dotnet_outdated, dotnet_translate, 'passthrough')
		'audit':         spec(dotnet_audit, dotnet_translate, 'passthrough')
		'tree':          spec(dotnet_tree, dotnet_translate, 'passthrough')
		'freeze':        spec(dotnet_freeze, dotnet_translate, 'none')
		'version':       spec(dotnet_version, dotnet_translate, 'none')
		'get':           spec(dotnet_get, dotnet_translate, 'positional')
		'remove':        spec(dotnet_remove, dotnet_translate, 'positional')
		'search':        spec(dotnet_search, dotnet_translate, 'positional')
		'vet':           spec(dotnet_check, dotnet_translate, 'passthrough')
		'fix':           spec(dotnet_fix, dotnet_translate, 'passthrough')
	}
}

fn ruby_actions() map[string]ActionSpec {
	return {
		'run':     spec(ruby_run, null_translate, 'passthrough')
		'test':    spec(ruby_test, null_translate, 'passthrough')
		'clean':   spec(ruby_clean, null_translate, 'none')
		'deps':    spec(ruby_deps, null_translate, 'none')
		'check':   spec(ruby_check, null_translate, 'passthrough')
		'pack':    spec(ruby_pack, null_translate, 'passthrough')
		'publish': spec(ruby_publish, null_translate, 'passthrough')
		'freeze':  spec(ruby_freeze, null_translate, 'none')
		'version': spec(ruby_version, null_translate, 'none')
		'get':     spec(ruby_get, null_translate, 'positional')
		'remove':  spec(ruby_remove, null_translate, 'positional')
		'search':  spec(ruby_search, null_translate, 'positional')
		'vet':     spec(ruby_check, null_translate, 'passthrough')
		'fix':     spec(ruby_fix, null_translate, 'passthrough')
	}
}

fn php_actions() map[string]ActionSpec {
	return {
		'build':   spec(php_build, null_translate, 'passthrough')
		'run':     spec(php_run, null_translate, 'passthrough')
		'test':    spec(php_test, null_translate, 'passthrough')
		'deps':    spec(php_deps, null_translate, 'none')
		'check':   spec(php_check, null_translate, 'passthrough')
		'freeze':  spec(php_freeze, null_translate, 'none')
		'version': spec(php_version, null_translate, 'none')
		'get':     spec(php_get, null_translate, 'positional')
		'remove':  spec(php_remove, null_translate, 'positional')
		'search':  spec(php_search, null_translate, 'positional')
		'vet':     spec(php_check, null_translate, 'passthrough')
		'fix':     spec(php_fix, null_translate, 'passthrough')
	}
}

fn cmake_actions() map[string]ActionSpec {
	return {
		'build': spec(cmake_build, null_translate, 'none')
		'test':  spec(cmake_test, null_translate, 'none')
		'clean': spec(cmake_clean, null_translate, 'none')
		'deps':  spec(cmake_deps, null_translate, 'none')
	}
}

fn make_actions() map[string]ActionSpec {
	return {
		'build': spec(make_build, null_translate, 'none')
		'run':   spec(make_run, null_translate, 'none')
		'test':  spec(make_test, null_translate, 'none')
		'clean': spec(make_clean, null_translate, 'none')
	}
}

fn v_actions() map[string]ActionSpec {
	return {
		'build':   spec(v_build, v_translate, 'passthrough')
		'run':     spec(v_run, v_translate, 'passthrough')
		'test':    spec(v_test, v_translate, 'passthrough')
		'clean':   spec(v_clean, null_translate, 'none')
		'fmt':     spec(v_fmt, v_translate, 'passthrough')
		'lint':    spec(v_lint, v_translate, 'passthrough')
		'check':   spec(v_check, v_translate, 'passthrough')
		'doc':     spec(v_doc, v_translate, 'passthrough')
		'version': spec(v_version, null_translate, 'none')
		'get':     spec(v_get, null_translate, 'positional')
		'remove':  spec(v_remove, null_translate, 'positional')
		'search':  spec(v_search, null_translate, 'positional')
		'outdated': spec(v_outdated, null_translate, 'none')
		'vet':      spec(v_lint, v_translate, 'passthrough')
		'fix':      spec(v_fix, v_translate, 'passthrough')
	}
}

fn c3_actions() map[string]ActionSpec {
	return {
		'build':   spec(c3_build, c3_translate, 'passthrough')
		'run':     spec(c3_run, c3_translate, 'passthrough')
		'test':    spec(c3_test, c3_translate, 'passthrough')
		'clean':   spec(c3_clean, null_translate, 'none')
		'check':   spec(c3_check, c3_translate, 'passthrough')
		'version': spec(c3_version, null_translate, 'none')
		'get':     spec(c3_get, null_translate, 'positional')
		'search':  spec(c3_search, null_translate, 'positional')
	}
}

fn adapters() []Adapter {
	return [
		Adapter{
			name:    'rust'
			detect:  detect_rust
			actions: rust_actions()
		},
		Adapter{
			name:    'go'
			detect:  detect_go
			actions: go_actions()
		},
		Adapter{
			name:    'node'
			detect:  detect_node
			actions: node_actions()
		},
		Adapter{
			name:    'python'
			detect:  detect_python
			actions: python_actions()
		},
		Adapter{
			name:    'java-maven'
			detect:  detect_java_maven
			actions: maven_actions()
		},
		Adapter{
			name:    'java-gradle'
			detect:  detect_java_gradle
			actions: gradle_actions()
		},
		Adapter{
			name:    'dotnet'
			detect:  detect_dotnet
			actions: dotnet_actions()
		},
		Adapter{
			name:    'ruby'
			detect:  detect_ruby
			actions: ruby_actions()
		},
		Adapter{
			name:    'php'
			detect:  detect_php
			actions: php_actions()
		},
		Adapter{
			name:    'cmake'
			detect:  detect_cmake
			actions: cmake_actions()
		},
		Adapter{
			name:    'make'
			detect:  detect_make
			actions: make_actions()
		},
		Adapter{
			name:    'v'
			detect:  detect_v
			actions: v_actions()
		},
		Adapter{
			name:    'c3'
			detect:  detect_c3
			actions: c3_actions()
		},
	]
}

// ==========================================================================
// 进程管理（fork/exec + 进程组 + PDEATHSIG）
// ==========================================================================

#include <unistd.h>
#include <sys/wait.h>
#include <signal.h>
#include <fcntl.h>
#include <sys/prctl.h>

fn C.pipe(fds &int) int
fn C.fork() int
fn C.dup2(oldfd int, newfd int) int
fn C.execvp(file &char, argv &char) int
fn C.waitpid(pid int, status &int, options int) int
fn C.setpgid(pid int, pgid int) int
fn C.kill(pid int, sig int) int
fn C.prctl(option int, ...) int
fn C.read(fd int, buf voidptr, count usize) int
fn C.close(fd int) int
fn C.fcntl(fd int, cmd int, arg int) int
fn C.write(fd int, buf voidptr, count usize) int
fn C.chdir(path &char) int
fn C.setenv(name &char, value &char, overwrite int) int
fn C._exit(code int)

// ==========================================================================
// 输出
// ==========================================================================

struct OutCfg {
	mode   string = 'auto'
	color  string = 'auto'
	quiet  bool
	prefix string
}

fn want_color(cfg OutCfg) bool {
	if cfg.color == 'always' {
		return true
	}
	if cfg.color == 'never' {
		return false
	}
	return os.is_atty(2) != 0 && os.getenv('NO_COLOR') == ''
}

fn child_env(cfg OutCfg, overrides []string) map[string]string {
	mut env := os.environ()
	if want_color(cfg) {
		env['FORCE_COLOR'] = '1'
		env['CLICOLOR_FORCE'] = '1'
		env['CARGO_TERM_COLOR'] = 'always'
		env['PY_COLORS'] = '1'
		env['CLICOLOR'] = '1'
		env.delete('NO_COLOR')
	} else {
		env['FORCE_COLOR'] = '0'
		env['CARGO_TERM_COLOR'] = 'never'
		env['CLICOLOR_FORCE'] = '0'
		env['PY_COLORS'] = '0'
		if 'NO_COLOR' !in env {
			env['NO_COLOR'] = '1'
		}
	}
	for kv in overrides {
		eq := kv.index_u8(`=`)
		if eq <= 0 {
			continue
		}
		env[kv[..eq]] = kv[eq + 1..]
	}
	return env
}

struct Argv {
	words []string
	line  string
	shell bool
}

fn (a &Argv) display() string {
	if a.shell {
		return a.line
	}
	return shlex_join(a.words)
}

// wait_status converts a POSIX wait status like subprocess.returncode.
fn wait_status(status int) int {
	if (status & 0x7f) == 0 {
		return (status >> 8) & 0xff
	}
	return -(status & 0x7f)
}

fn read_all_fd(fd int) string {
	mut buf := []u8{len: 4096}
	mut out := []u8{}
	for {
		n := C.read(fd, voidptr(unsafe { &buf[0] }), 4096)
		if n <= 0 {
			break
		}
		for i in 0 .. n {
			out << buf[i]
		}
	}
	return out.bytestr()
}

fn pump_pair(out_fd int, err_fd int, prefix string, quiet bool, color bool) {
	mut out_buf := []u8{}
	mut err_buf := []u8{}
	mut out_open := true
	mut err_open := true
	mut buf := []u8{len: 4096}
	for out_open || err_open {
		mut got := false
		if out_open {
			n := C.read(out_fd, voidptr(unsafe { &buf[0] }), 4096)
			if n > 0 {
				got = true
				for i in 0 .. n {
					out_buf << buf[i]
				}
				for {
					nl := out_buf.index(byte(10))
					if nl < 0 {
						break
					}
					line := out_buf[..nl]
					out_buf = out_buf[nl + 1..].clone()
					emit_line(prefix, false, quiet, color, line)
				}
			} else if n == 0 {
				out_open = false
			}
		}
		if err_open {
			n := C.read(err_fd, voidptr(unsafe { &buf[0] }), 4096)
			if n > 0 {
				got = true
				for i in 0 .. n {
					err_buf << buf[i]
				}
				for {
					nl := err_buf.index(byte(10))
					if nl < 0 {
						break
					}
					line := err_buf[..nl]
					err_buf = err_buf[nl + 1..].clone()
					emit_line(prefix, true, quiet, color, line)
				}
			} else if n == 0 {
				err_open = false
			}
		}
		if !got {
			C.usleep(1000)
		}
	}
	if out_buf.len > 0 {
		emit_line(prefix, false, quiet, color, out_buf)
	}
	if err_buf.len > 0 {
		emit_line(prefix, true, quiet, color, err_buf)
	}
	C.close(out_fd)
	C.close(err_fd)
}

fn emit_line(prefix string, is_err bool, quiet bool, color bool, raw []u8) {
	mut line := raw.clone()
	if line.len > 0 && line[line.len - 1] == 13 {
		line = line[..line.len - 1].clone()
	}
	if line.len == 0 {
		return
	}
	if quiet && !is_err {
		return
	}
	mut out := prefix
	if is_err {
		if color {
			out += '\x1b[33m!\x1b[0m '
		} else {
			out += '! '
		}
	}
	eprintln(out + line.bytestr())
}

// run_command executes one command and returns (exit code, error text).
fn run_command(argv Argv, cwd string, cfg OutCfg, env_overrides []string) (int, string) {
	env := child_env(cfg, env_overrides)
	words := if argv.shell { ['sh', '-c', argv.line] } else { argv.words }
	if words.len == 0 {
		return 127, '命令不存在'
	}
	prefix_mode := cfg.mode != 'passthrough'
	mut out_fds := [2]int{}
	mut err_fds := [2]int{}
	if prefix_mode {
		if C.pipe(&out_fds[0]) != 0 {
			return 127, 'pipe failed'
		}
		if C.pipe(&err_fds[0]) != 0 {
			C.close(out_fds[0])
			C.close(out_fds[1])
			return 127, 'pipe failed'
		}
	}
	pid := C.fork()
	if pid < 0 {
		return 127, 'fork failed'
	}
	if pid == 0 {
		C.setpgid(0, 0)
		$if linux {
			C.prctl(1, 9)
		}
		if cwd != '' && cwd != '.' {
			C.chdir(cwd.str)
		}
		for k, v in env {
			C.setenv(k.str, v.str, 1)
		}
		if prefix_mode {
			C.dup2(out_fds[1], 1)
			C.dup2(err_fds[1], 2)
			C.close(out_fds[0])
			C.close(out_fds[1])
			C.close(err_fds[0])
			C.close(err_fds[1])
		}
		mut cargv := []&char{}
		for w in words {
			cargv << w.str
		}
		cargv << unsafe { &char(nil) }
		C.execvp(words[0].str, cargv.data)
		msg := '命令不存在: ${words[0]}\n'
		C.write(2, msg.str, usize(msg.len))
		C._exit(127)
	}
	if prefix_mode {
		C.close(out_fds[1])
		C.close(err_fds[1])
		// Non-blocking reads (F_SETFL, O_NONBLOCK on Linux).
		C.fcntl(out_fds[0], 4, 2048)
		C.fcntl(err_fds[0], 4, 2048)
		pump_pair(out_fds[0], err_fds[0], cfg.prefix, cfg.quiet, want_color(cfg))
	}
	mut status := 0
	C.waitpid(pid, &status, 0)
	code := wait_status(status)
	if code == 127 && !argv.shell {
		return 127, '命令不存在: ${words[0]}'
	}
	return code, ''
}

fn decide_mode(user string, n_ws int) string {
	if user != 'auto' {
		return user
	}
	if n_ws == 1 && os.is_atty(2) != 0 {
		return 'passthrough'
	}
	return 'prefix'
}

// ==========================================================================
// init
// ==========================================================================

struct InitPlan {
mut:
	argv     []string
	files    map[string]string
	gitignore []string
	post_hint string
}

fn sanitize_name(raw string, lang string) string {
	s := if raw.trim_space() != '' { raw.trim_space() } else { 'app' }
	if lang == 'rust' {
		mut out := ''
		for c in s {
			if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`) || c == `_` {
				out += c.ascii_str()
			} else {
				out += '_'
			}
		}
		out = out.to_lower()
		if out.len > 0 && out[0] >= `0` && out[0] <= `9` {
			return '_' + out
		}
		return out
	}
	if lang == 'node' {
		mut out := ''
		for c in s.to_lower() {
			if (c >= `a` && c <= `z`) || (c >= `0` && c <= `9`) || c in [`.`, `_`, `-`] {
				out += c.ascii_str()
			} else {
				out += '-'
			}
		}
		out = out.trim_left('._-')
		return if out == '' { 'app' } else { out }
	}
	if lang == 'python' {
		mut out := ''
		for c in s.to_lower() {
			if (c >= `a` && c <= `z`) || (c >= `0` && c <= `9`) || c == `_` {
				out += c.ascii_str()
			} else {
				out += '_'
			}
		}
		if out.len > 0 && out[0] >= `0` && out[0] <= `9` {
			return '_' + out
		}
		return out
	}
	if lang == 'dotnet' {
		mut out := ''
		for c in s {
			if (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`) || c == `_` {
				out += c.ascii_str()
			}
		}
		if out.len > 0 && out[0] >= `0` && out[0] <= `9` {
			return 'N' + out
		}
		return if out == '' { 'App' } else { out }
	}
	return s
}

fn manifest_for() map[string]string {
	return {
		'rust':        'Cargo.toml'
		'go':          'go.mod'
		'node':        'package.json'
		'python':      'pyproject.toml'
		'dotnet':      ''
		'java-maven':  'pom.xml'
		'java-gradle': 'build.gradle'
		'ruby':        'Gemfile'
		'php':         'composer.json'
		'cmake':       'CMakeLists.txt'
	}
}

fn plan_init(lang string, d string, name string, template string, vcs string) !InitPlan {
	mut plan := InitPlan{}
	if lang == 'rust' {
		vcs_flag := if vcs in ['none', 'git'] { ['--vcs', vcs] } else { []string{} }
		if template == 'bin' {
			plan.argv = ['cargo', 'init', '--name', name]
			plan.argv << vcs_flag
			plan.post_hint = 'multi run'
			return plan
		}
		if template == 'lib' {
			plan.argv = ['cargo', 'init', '--name', name, '--lib']
			plan.argv << vcs_flag
			return plan
		}
		if template == 'empty' {
			plan.files['Cargo.toml'] = '[package]\nname = "${name}"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n'
			plan.files['src/lib.rs'] = ''
			return plan
		}
		return error('rust 不支持模板: ${template}')
	}
	if lang == 'go' {
		mod := if name.contains('/') { name } else { 'example.com/${name}' }
		plan.argv = ['go', 'mod', 'init', mod]
		if template == 'bin' {
			plan.files['main.go'] = 'package main\n\nimport "fmt"\n\nfunc main() {\n\tfmt.Println("hello")\n}\n'
			plan.post_hint = 'multi run'
		} else if template == 'lib' {
			mut pkg := ''
			for c in mod.all_after_last('/').to_lower() {
				if (c >= `a` && c <= `z`) || (c >= `0` && c <= `9`) {
					pkg += c.ascii_str()
				}
			}
			if pkg == '' {
				pkg = 'lib'
			}
			plan.files['${pkg}.go'] = 'package ${pkg}\n'
		} else if template != 'empty' {
			return error('go 不支持模板: ${template}')
		}
		return plan
	}
	if lang == 'node' {
		mut main_file := ''
		mut exports_file := ''
		if template == 'bin' {
			main_file = 'src/index.js'
			plan.files['src/index.js'] = 'console.log("hello");\n'
			plan.post_hint = 'multi deps && multi run'
		} else if template == 'lib' {
			main_file = 'src/index.js'
			exports_file = './src/index.js'
			plan.files['src/index.js'] = "export function hello() { return 'hello'; }\n"
		} else if template == 'web' {
			plan.argv = ['npm', 'create', 'vite@latest', name, '--', '--template', 'vanilla']
			plan.post_hint = 'cd ${name} && multi run'
			return plan
		} else if template != 'empty' {
			return error('node 不支持模板: ${template}')
		}
		mut body := '{\n'
		body += '  "name": "${name}",\n'
		body += '  "version": "0.1.0",\n'
		body += '  "private": true,\n'
		body += '  "type": "module",\n'
		mut tail := []string{}
		if main_file != '' {
			tail << '  "main": "${main_file}"'
		}
		if exports_file != '' {
			tail << '  "exports": "${exports_file}"'
		}
		body += '  "scripts": {\n    "start": "node src/index.js",\n    "test": "node --test"\n  }'
		if tail.len > 0 {
			body += ',\n' + tail.join(',\n') + '\n'
		} else {
			body += '\n'
		}
		body += '}\n'
		plan.files['package.json'] = body
		plan.gitignore = ['node_modules/', 'dist/']
		return plan
	}
	if lang == 'python' {
		mut pyproj := '[project]\nname = "${name}"\nversion = "0.1.0"\nrequires-python = ">=3.9"\n'
		if template == 'bin' {
			pyproj += '\n[project.scripts]\n${name} = "${name}.__main__:main"\n'
			plan.files['src/${name}/__init__.py'] = ''
			plan.files['src/${name}/__main__.py'] = "def main() -> None:\n    print('hello')\n\nif __name__ == '__main__':\n    main()\n"
			plan.post_hint = 'multi deps && multi run'
		} else if template == 'lib' {
			plan.files['src/${name}/__init__.py'] = 'def hello() -> str:\n    return "hello"\n'
		} else if template != 'empty' {
			return error('python 不支持模板: ${template}')
		}
		pyproj += '\n[build-system]\nrequires = ["setuptools>=61"]\nbuild-backend = "setuptools.build_meta"\n\n[tool.setuptools.packages.find]\nwhere = ["src"]\n'
		plan.files['pyproject.toml'] = pyproj
		plan.gitignore = ['__pycache__/', '*.egg-info/', 'dist/', 'build/', '.venv/']
		return plan
	}
	if lang == 'dotnet' {
		tpl := match template {
			'bin' { 'console' }
			'lib' { 'classlib' }
			'empty' { 'console' }
			else { '' }
		}
		if tpl == '' {
			return error('dotnet 不支持模板: ${template}')
		}
		plan.argv = ['dotnet', 'new', tpl, '-n', name, '-o', '.']
		plan.post_hint = if template == 'bin' { 'multi run' } else { 'multi build' }
		return plan
	}
	if lang == 'java-maven' {
		pom := '<?xml version="1.0" encoding="UTF-8"?>\n<project xmlns="http://maven.apache.org/POM/4.0.0">\n  <modelVersion>4.0.0</modelVersion>\n  <groupId>com.example</groupId>\n  <artifactId>${name}</artifactId>\n  <version>0.1.0-SNAPSHOT</version>\n  <properties>\n    <maven.compiler.source>17</maven.compiler.source>\n    <maven.compiler.target>17</maven.compiler.target>\n    <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>\n  </properties>\n</project>\n'
		plan.files['pom.xml'] = pom
		if template == 'bin' {
			cls := name.capitalize()
			plan.files['src/main/java/com/example/${cls}App.java'] = 'package com.example;\n\npublic class ${cls}App {\n    public static void main(String[] args) {\n        System.out.println("hello");\n    }\n}\n'
		}
		plan.gitignore = ['target/']
		return plan
	}
	if lang == 'java-gradle' {
		build := 'plugins {\n    id "java"\n    id "application"\n}\n\napplication { mainClass = "com.example.Main" }\nrepositories { mavenCentral() }\ndependencies {\n    testImplementation "org.junit.jupiter:junit-jupiter:5.10.0"\n}\ntest { useJUnitPlatform() }\n'
		plan.files['build.gradle'] = build
		plan.files['settings.gradle'] = 'rootProject.name = "${name}"\n'
		if template == 'bin' {
			plan.files['src/main/java/com/example/Main.java'] = 'package com.example;\n\npublic class Main {\n    public static void main(String[] args) {\n        System.out.println("hello");\n    }\n}\n'
		}
		plan.gitignore = ['.gradle/', 'build/']
		return plan
	}
	if lang == 'ruby' {
		plan.files['Gemfile'] = 'source "https://rubygems.org"\n'
		if template == 'bin' {
			plan.files['main.rb'] = 'puts "hello"\n'
		} else if template == 'lib' {
			plan.files['lib/${name}.rb'] = 'module ${name.capitalize()}\n  def self.hello; "hello"; end\nend\n'
		}
		plan.gitignore = ['.bundle/', 'vendor/bundle/']
		return plan
	}
	if lang == 'php' {
		plan.files['composer.json'] = '{\n  "name": "example/${name}",\n  "type": "project",\n  "require": {\n    "php": ">=8.1"\n  },\n  "autoload": {\n    "psr-4": {\n      "App\\\\": "src/"\n    }\n  }\n}\n'
		if template == 'bin' {
			plan.files['index.php'] = '<?php\necho "hello\\n";\n'
		}
		plan.gitignore = ['vendor/']
		return plan
	}
	if lang == 'cmake' {
		mut cm := 'cmake_minimum_required(VERSION 3.16)\nproject(${name} C)\n\nset(CMAKE_C_STANDARD 11)\n'
		if template == 'bin' {
			cm += '\nadd_executable(${name} src/main.c)\n'
			plan.files['src/main.c'] = '#include <stdio.h>\n\nint main(void) {\n    puts("hello");\n    return 0;\n}\n'
		} else if template == 'lib' {
			cm += '\nadd_library(${name} src/lib.c)\n'
			plan.files['src/lib.c'] = 'int lib_hello(void) { return 42; }\n'
		}
		plan.files['CMakeLists.txt'] = cm
		plan.gitignore = ['build/']
		return plan
	}
	return error('不支持初始化语言: ${lang}')
}

// ==========================================================================
// 调度器
// ==========================================================================

fn assemble_argv(cmd Cmd, tr Trans, extra []string) Argv {
	if cmd.shell {
		base := if cmd.argv.len > 0 { shlex_join(cmd.argv) } else { cmd.shell_line }
		mut parts := [base]
		parts << tr.tool
		parts << tr.script
		parts << extra
		mut kept := []string{}
		for p in parts {
			if p != '' {
				kept << p
			}
		}
		return Argv{
			line:  kept.join(' ')
			shell: true
		}
	}
	mut words := cmd.argv.clone()
	words << tr.tool
	words << cmd.passthrough
	words << tr.script
	words << extra
	return Argv{
		words: words
	}
}

struct PreparedCmd {
	argv Argv
	cwd  string
}

struct WsPlan {
	idx   int
	label string
	lang  string
	cmds  []PreparedCmd
	err   int
	msg   string
}

fn prepare_ws(idx int, ws &Workspace, action string, args []string, opts map[string]OptValue, extra []string) WsPlan {
	mut plan := WsPlan{
		idx:   idx
		label: ws.label()
		lang:  ws.adapter.name
	}
	if action in ['get', 'remove', 'search'] && args.len == 0 {
		plan.err = 2
		plan.msg = '用法: multi ${action} <包[@版本]>...'
		return plan
	}
	spec := ws.adapter.actions[action]
	produced := spec.factory(ws.path, args, opts)
	if produced.err != '' {
		plan.err = 2
		plan.msg = produced.err
		return plan
	}
	if produced.none {
		plan.err = 2
		plan.msg = if spec.skip_reason != '' { spec.skip_reason } else { "'${action}' 在此状态不可用" }
		return plan
	}
	for cmd in produced.cmds {
		tr := spec.translate(action, opts, cmd)
		argv := assemble_argv(cmd, tr, extra)
		cwd := if cmd.cwd != '' { os.join_path(ws.path, cmd.cwd) } else { ws.path }
		plan.cmds << PreparedCmd{
			argv: argv
			cwd:  cwd
		}
	}
	return plan
}

struct RunResult {
	ws   Workspace
	code int
	err  string
}

struct ThreadResult {
	idx  int
	code int
	err  string
}

fn exec_plan(plan &WsPlan, out_cfg OutCfg, dry_run bool, env_overrides []string) (int, string) {
	mut code := 0
	mut err_text := ''
	for cmd in plan.cmds {
		if !dry_run {
			eprintln('${plan.label} → ${cmd.argv.display()}')
		} else {
			eprintln('${plan.label} [dry-run] → ${cmd.argv.display()}')
		}
		if dry_run {
			continue
		}
		code, err_text = run_command(cmd.argv, cmd.cwd, out_cfg, env_overrides)
		if code != 0 {
			return code, err_text
		}
	}
	return code, err_text
}

// has_same_path reports several workspaces sharing one directory (mixed
// languages). Their results must not stop each other by default.
fn has_same_path(workspaces []Workspace) bool {
	mut seen := map[string]bool{}
	for w in workspaces {
		p := os.real_path(w.path)
		if p in seen {
			return true
		}
		seen[p] = true
	}
	return false
}

fn run_all(action string, workspaces []Workspace, args []string, opts map[string]OptValue, extra []string, out_cfg OutCfg, dry_run bool, parallel bool, keep_going bool, env_overrides []string) []RunResult {
	mut results := []RunResult{}
	multi := workspaces.len > 1
	effective_keep := keep_going || has_same_path(workspaces)
	mut plans := []WsPlan{}
	for i, ws in workspaces {
		plans << prepare_ws(i, ws, action, args, opts, extra)
	}
	if parallel && multi {
		// One helper process per workspace keeps the commands of a workspace
		// sequential while the workspaces run concurrently.
		mut pids := []int{}
		mut idxs := []int{}
		mut err_fds := []int{}
		for p in plans {
			local := OutCfg{
				mode:   out_cfg.mode
				color:  out_cfg.color
				quiet:  out_cfg.quiet
				prefix: '${p.label} '
			}
			mut ep := [2]int{}
			C.pipe(&ep[0])
			pid := C.fork()
			if pid == 0 {
				C.close(ep[0])
				C.setpgid(0, 0)
				$if linux {
					C.prctl(1, 9)
				}
				mut code := p.err
				mut msg := p.msg
				if p.err == 0 {
					code, msg = exec_plan(&p, local, dry_run, env_overrides)
				}
				if msg != '' {
					C.write(ep[1], msg.str, usize(msg.len))
				}
				C._exit(code)
			}
			if pid > 0 {
				C.close(ep[1])
				pids << pid
				idxs << p.idx
				err_fds << ep[0]
			}
		}
		mut codes := map[int]int{}
		mut errs := map[int]string{}
		for i, pid in pids {
			mut status := 0
			C.waitpid(pid, &status, 0)
			codes[idxs[i]] = wait_status(status)
			errs[idxs[i]] = read_all_fd(err_fds[i])
			C.close(err_fds[i])
		}
		for p in plans {
			results << RunResult{
				ws:   workspaces[p.idx]
				code: codes[p.idx]
				err:  errs[p.idx]
			}
		}
	} else {
		for p in plans {
			if multi && !dry_run {
				eprintln('\n=== ${p.label} ${p.lang} ===')
			}
			if p.err != 0 {
				results << RunResult{
					ws:   workspaces[p.idx]
					code: p.err
					err:  p.msg
				}
			} else {
				code, msg := exec_plan(&p, out_cfg, dry_run, env_overrides)
				results << RunResult{
					ws:   workspaces[p.idx]
					code: code
					err:  msg
				}
			}
			if results.last().code != 0 && !effective_keep {
				break
			}
		}
	}
	return results
}

// ==========================================================================
// init 命令
// ==========================================================================

struct InitOpts {
mut:
	language string
	template string = 'bin'
	yes      bool
	name     string
	force    bool
	vcs      string = 'none'
	dry_run  bool
}

fn manifest_langs() []string {
	return ['rust', 'go', 'node', 'python', 'dotnet', 'java-maven', 'java-gradle', 'ruby',
		'php', 'cmake']
}

fn cmd_init(ns InitOpts, root string) int {
	lang := ns.language
	if lang == '' {
		eprintln('错误: 必须指定语言。可用: ${manifest_langs().join(', ')}')
		return 2
	}
	manifest := manifest_for()
	if lang !in manifest {
		eprintln('错误: 不支持初始化语言: ${lang}')
		return 2
	}
	manifest_name := manifest[lang]
	mut existing := []string{}
	if manifest_name != '' && os.exists(os.join_path(root, manifest_name)) {
		existing << manifest_name
	}
	if lang == 'dotnet' {
		for f in os.ls(root) or { []string{} } {
			if f.ends_with('.csproj') {
				existing << f
				break
			}
		}
	}
	if existing.len > 0 && !ns.force {
		eprintln('错误: 已存在 ${existing[0]}；如需重建请加 --force')
		return 2
	}
	raw_name := if ns.name != '' { ns.name } else { os.base(root) }
	name := sanitize_name(raw_name, lang)
	template := ns.template
	if template == 'web' && lang != 'node' {
		eprintln("错误: 模板 'web' 仅支持 node")
		return 2
	}
	plan := plan_init(lang, root, name, template, ns.vcs) or {
		eprintln('错误: ${err.msg()}')
		return 2
	}
	if ns.dry_run {
		println('[dry-run] init ${lang} · name=${name} · template=${template}')
		if plan.argv.len > 0 {
			println('  命令: ${shlex_join(plan.argv)}')
		}
		mut paths := plan.files.keys()
		paths.sort()
		for path in paths {
			println('  文件: ${path} (${plan.files[path].len} bytes)')
		}
		for g in plan.gitignore {
			println('  .gitignore: ${g}')
		}
		return 0
	}
	if plan.argv.len > 0 {
		eprintln('→ ${shlex_join(plan.argv)}')
		code, _ := run_command(Argv{
			words: plan.argv
		}, root, OutCfg{
			mode: 'passthrough'
		}, [])
		if code != 0 {
			eprintln('错误: 初始化命令失败 (exit ${code})')
			return code
		}
	}
	mut paths := plan.files.keys()
	paths.sort()
	for rel in paths {
		content := plan.files[rel]
		p := os.join_path(root, rel)
		os.mkdir_all(os.dir(p)) or {}
		if os.exists(p) && !ns.force {
			eprintln('警告: 跳过已存在文件 ${rel}')
			continue
		}
		os.write_file(p, content) or {}
		println('  ✓ ${rel}')
	}
	if plan.gitignore.len > 0 {
		gi := os.join_path(root, '.gitignore')
		existing_text := if os.exists(gi) { os.read_file(gi) or { '' } } else { '' }
		mut existing_lines := map[string]bool{}
		for l in existing_text.split_into_lines() {
			existing_lines[l] = true
		}
		mut add := []string{}
		for g in plan.gitignore {
			if g !in existing_lines {
				add << g
			}
		}
		if add.len > 0 {
			mut text := existing_text
			if text != '' && !text.ends_with('\n') {
				text += '\n'
			}
			text += add.join('\n') + '\n'
			os.write_file(gi, text) or {}
			println('  ✓ .gitignore (+${add.len})')
		}
	}
	if ns.vcs == 'git' && !os.exists(os.join_path(root, '.git')) {
		res := os.execute('cd ${shlex_quote(root)} && git init -q')
		if res.exit_code == 0 {
			println('  ✓ git init')
		}
	}
	println('\n✓ 已在 ${root} 初始化 ${lang} 项目 \'${name}\' (${template})')
	if plan.post_hint != '' {
		println('下一步: ${plan.post_hint}')
	}
	return 0
}

// ==========================================================================
// x 透传
// ==========================================================================

fn native_pm(lang string, d string) ?string {
	match lang {
		'rust' { return 'cargo' }
		'go' { return 'go' }
		'node' { return node_pm(d) }
		'python' {
			pm, _ := py_pm(d)
			return pm
		}
		'java-maven' { return 'mvn' }
		'java-gradle' { return gradle_bin(d) }
		'dotnet' { return 'dotnet' }
		'ruby' { return 'bundle' }
		'php' { return 'composer' }
		'cmake' { return 'cmake' }
		'make' { return 'make' }
		'v' { return v_exe() or { 'v' } }
		'c3' { return 'c3c' }
		else { return none }
	}
}

struct XOpts {
mut:
	x_args  []string
	dry_run bool
}

fn cmd_x(ns XOpts, root string, workspaces []Workspace) int {
	if ns.x_args.len == 0 {
		eprintln('用法: multi x <lang> <command> [args...]')
		return 2
	}
	lang := ns.x_args[0]
	native := ns.x_args[1..]
	mut targets := []Workspace{}
	for w in workspaces {
		if w.adapter.name == lang {
			targets << w
		}
	}
	if targets.len == 0 {
		eprintln("错误: 未找到语言 '${lang}'")
		return 2
	}
	for ws in targets {
		pm := native_pm(lang, ws.path) or {
			eprintln('错误: ${lang} 无原生 CLI')
			return 2
		}
		mut argv := [pm]
		argv << native
		eprintln('→ ${shlex_join(argv)}')
		if ns.dry_run {
			continue
		}
		code, msg := run_command(Argv{
			words: argv
		}, ws.path, OutCfg{
			mode: 'passthrough'
		}, [])
		if msg != '' {
			eprintln('错误: ${msg}')
			return 127
		}
		if code != 0 {
			return code
		}
	}
	return 0
}

// ==========================================================================
// Help
// ==========================================================================

fn print_list() {
	println('支持的语言/构建系统:')
	for a in adapters() {
		mut acts := a.actions.keys()
		acts.sort()
		println('  ${a.name:-12} ${acts.join(', ')}')
	}
}

fn print_info(root string, workspaces []Workspace, show_deps bool) {
	println('目录      : ${root}')
	if workspaces.len == 0 {
		println('检测到    : (无)')
		return
	}
	println('检测到 ${workspaces.len} 个 workspace:')
	for ws in workspaces {
		reason := if ws.reasons.len > 0 { ws.reasons.join(', ') } else { '-' }
		println('  ${ws.label():-22} ${ws.adapter.name:-12} score=${ws.score:-4} kind=${kind_label(ws.kind):-7} [${reason}]')
		if show_deps {
			di := detect_deps(ws.adapter.name, ws.path)
			man := if di.manifests.len > 0 { di.manifests.join(', ') } else { '-' }
			println('       deps   ${di.manager:-10} [${man}]')
		}
	}
	if workspaces.len > 1 {
		println('')
		println('提示: 可分别用 --only <lang|path> 过滤，-P 并行执行')
	}
}

fn print_help() {
	println('multi ${nlang_version} - 统一多语言构建/运行工具

用法:
  multi [全局选项] <动作> [动作选项] [-- 透传参数...]

动作 - 内循环:
  build    编译/打包            run        运行
  test     测试                clean      清理产物
  deps     安装依赖            fmt        格式化
  lint     静态检查            check      快速检查
  vet      静态检查            fix        自动修复
  get      获取/添加依赖       init       初始化项目
  remove   移除依赖            search     搜索包

动作 - 扩展:
  doc           生成文档       bench      基准测试
  pack          打包           publish    发布
  outdated      检查过时       audit      安全审计
  tree          依赖树         freeze     锁定清单
  version       工具链版本     install-local  安装到本地

动作 - 透传:
  x <lang> ...  直接调用原生 CLI

信息:
  info     检测详情             list       语言列表

全局选项:
  -C, --dir DIR        切换工作目录 (默认: .)
  -n, --dry-run        只打印命令，不执行
  -P, --parallel       并行执行所有 workspace
  -K, --keep-going     某 workspace 失败后继续
  -v, --verbose        详细输出
  -q, --quiet          静默（工具输出仍保留）
  -h, --help           显示帮助
      --lang LANG      强制语言
      --only PATTERN   只对匹配的 workspace 执行（可重复）
      --list           列出支持的语言
      --upward         向上查找最近工程根
      --depth N        扫描深度 (默认: 3)
      --color WHEN     auto|always|never
      --output MODE    auto|passthrough|prefix
      --changed        只对 git 变更的 workspace 执行
      --staged         只对暂存区变更
      --unstaged       只对工作区变更
      --since REV      与指定 revision 比较（隐含 --changed）
      --files PATH...  显式变更文件列表
      --deps           显示每个 workspace 的依赖管理器与清单
      --version        显示版本

动作选项 (按动作过滤):
  -r, --release        生产模式
  -v, --verbose        工具详细输出
  -q, --quiet          工具静默
  -j, --jobs N         内部并行度
  -k, --filter PAT     测试过滤
  -w, --watch          监听模式
  -p, --port PORT      端口
  -e, --env K=V        环境变量（可重复）
  -D, --dev            开发依赖
  -u, --update         更新依赖
  -g, --global         全局安装
      --coverage       覆盖率
      --fail-fast      首次失败即停
      --timeout SEC    超时
      --no-cache       跳过缓存
      --all-features   全部特性
      --profile NAME   构建 profile
      --target SPEC    交叉编译目标
      --check          只检查
      --fix            自动修复
      --exact          精确版本
      --tag NAME       发布标签
      --registry R     发布源
      --allow-dirty    允许未提交改动
      --no-verify      跳过校验
      -o, --out-dir DIR输出目录
      --flat           扁平输出
      -d, --depth N    深度
      --all            全部

示例:
  multi build                              自动检测并构建
  multi build -r -j 8                      release 构建
  multi test -k auth --coverage            测试并收集覆盖率
  multi run -p 8080 -- --hot               运行并透传参数
  multi build -P                           并行构建所有 workspace
  multi get serde@1.0.0                    添加 Rust 依赖
  multi get -D jest                        添加开发依赖
  multi init rust -t lib                   初始化 Rust 库
  multi x go generate ./...                透传原生命令
  multi --changed test                     只测试 git 变更的 workspace
  multi --staged lint                      检查暂存区变更
')
}

// ==========================================================================
// CLI
// ==========================================================================

struct GlobalOpts {
mut:
	dir            string = '.'
	dry_run        bool
	parallel       bool
	keep_going     bool
	verbose        bool
	quiet          bool
	only           []string
	lang           string
	list           bool
	upward         bool
	depth          int = 3
	color          string = 'auto'
	output         string = 'auto'
	changed        bool
	staged         bool
	unstaged       bool
	since          string
	files          []string
	script_verbose bool
	version        bool
	help           bool
	deps           bool
}

fn take_value(args []string, i int, inline string, has bool) ?string {
	if has {
		return inline
	}
	if i + 1 >= args.len {
		return none
	}
	return args[i + 1]
}

fn parse_global(args []string) (GlobalOpts, []string) {
	mut g := GlobalOpts{}
	mut rest := []string{}
	mut i := 0
	for i < args.len {
		a := args[i]
		if !a.starts_with('-') || a == '-' {
			rest << a
			i++
			continue
		}
		mut name := a
		mut inline_val := ''
		mut has_val := false
		if a.starts_with('--') {
			eq := a.index_u8(`=`)
			if eq >= 0 {
				name = a[..eq]
				inline_val = a[eq + 1..]
				has_val = true
			}
		} else if a.len > 2 {
			name = a[..2]
			inline_val = a[2..]
			if inline_val.starts_with('=') {
				inline_val = inline_val[1..]
			}
			has_val = true
		}
		match name {
			'-C', '--dir' {
				if v := take_value(args, i, inline_val, has_val) {
					g.dir = v
					i += if has_val { 1 } else { 2 }
					continue
				}
				rest << a
			}
			'-n', '--dry-run' { g.dry_run = true }
			'-P', '--parallel' { g.parallel = true }
			'-K', '--keep-going' { g.keep_going = true }
			'-v', '--verbose' { g.verbose = true }
			'-q', '--quiet' { g.quiet = true }
			'--only' {
				if v := take_value(args, i, inline_val, has_val) {
					g.only << v
					i += if has_val { 1 } else { 2 }
					continue
				}
			}
			'--lang' {
				if v := take_value(args, i, inline_val, has_val) {
					g.lang = v
					i += if has_val { 1 } else { 2 }
					continue
				}
			}
			'--list' { g.list = true }
			'--upward' { g.upward = true }
			'--depth' {
				if v := take_value(args, i, inline_val, has_val) {
					g.depth = v.int()
					i += if has_val { 1 } else { 2 }
					continue
				}
			}
			'--color' {
				if v := take_value(args, i, inline_val, has_val) {
					g.color = v
					i += if has_val { 1 } else { 2 }
					continue
				}
			}
			'--output' {
				if v := take_value(args, i, inline_val, has_val) {
					g.output = v
					i += if has_val { 1 } else { 2 }
					continue
				}
			}
			'--changed' { g.changed = true }
			'--staged' { g.staged = true }
			'--unstaged' { g.unstaged = true }
			'--since' {
				if v := take_value(args, i, inline_val, has_val) {
					g.since = v
					i += if has_val { 1 } else { 2 }
					continue
				}
			}
			'--files' {
				i++
				for i < args.len && !args[i].starts_with('-') {
					g.files << args[i]
					i++
				}
				continue
			}
			'--script-verbose' { g.script_verbose = true }
			'--deps' { g.deps = true }
			'--version' { g.version = true }
			'-h', '--help' { g.help = true }
			else {
				rest << a
				i++
				continue
			}
		}
		i++
	}
	return g, rest
}

struct ActionOpts {
mut:
	opts       map[string]OptValue
	env        []string
	positional []string
	dry_run    bool
	err        string
}

fn parse_action_opts(action string, tokens []string) ActionOpts {
	mut res := ActionOpts{}
	supported := action_opts()[action] or { []string{} }
	universal := universal_opts()
	mut i := 0
	for i < tokens.len {
		a := tokens[i]
		if !a.starts_with('-') || a == '-' {
			res.positional << a
			i++
			continue
		}
		mut name := a
		mut inline_val := ''
		mut has_val := false
		if a.starts_with('--') {
			eq := a.index_u8(`=`)
			if eq >= 0 {
				name = a[..eq]
				inline_val = a[eq + 1..]
				has_val = true
			}
		} else if a.len > 2 {
			name = a[..2]
			inline_val = a[2..]
			if inline_val.starts_with('=') {
				inline_val = inline_val[1..]
			}
			has_val = true
		}
		if name in ['-n', '--dry-run'] {
			res.dry_run = true
			i++
			continue
		}
		mut key := ''
		for k in supported {
			o := universal[k]
			if name in o.flags {
				key = k
				break
			}
		}
		if key == '' {
			res.err = 'unrecognized arguments: ${a}'
			return res
		}
		o := universal[key]
		if o.takes_value {
			v := take_value(tokens, i, inline_val, has_val) or {
				res.err = 'argument ${name}: expected one argument'
				return res
			}
			if key == 'env' {
				res.env << v
			} else {
				res.opts[key] = opt_str(v)
			}
			i += if has_val { 1 } else { 2 }
		} else {
			res.opts[key] = opt_flag()
			i++
		}
	}
	return res
}

// ==========================================================================
// Main
// ==========================================================================

fn main() {
	code := real_main(os.args[1..])
	exit(code)
}

fn real_main(argv_ []string) int {
	mut argv := argv_.clone()
	mut passthrough := []string{}
	idx := argv.index("--")
	if idx >= 0 {
		passthrough = argv[idx + 1..].clone()
		argv = argv[..idx].clone()
	}
	mut action := ''
	mut action_idx := -1
	for i, a in argv {
		if !a.starts_with('-') {
			action = a
			action_idx = i
			break
		}
	}
	if action == '' {
		g, _ := parse_global(argv)
		if g.list {
			print_list()
			return 0
		}
		if g.version {
			println('multi ${nlang_version}')
			return 0
		}
		if g.help {
			print_help()
			return 0
		}
		print_help()
		return if g.verbose || g.quiet { 0 } else { 1 }
	}
	before := argv[..action_idx]
	after := argv[action_idx + 1..]
	g, rest_before := parse_global(before)
	if g.help {
		print_help()
		return 0
	}
	root := os.real_path(g.dir)
	if action in ['list', 'info', 'x', 'init'] {
		if action == 'list' {
			print_list()
			return 0
		}
		if !os.is_dir(root) {
			eprintln('错误: 目录不存在: ${root}')
			return 2
		}
		if action == 'info' {
			workspaces := resolve_workspaces(g, root)
			print_info(root, workspaces, g.deps)
			return 0
		}
		if action == 'x' {
			workspaces := resolve_workspaces(g, root)
			return cmd_x(XOpts{
				x_args:  after
				dry_run: g.dry_run
			}, root, workspaces)
		}
		// init
		mut io := InitOpts{
			dry_run: g.dry_run
		}
		mut i := 0
		for i < after.len {
			a := after[i]
			if a == '--name' {
				if i + 1 < after.len {
					io.name = after[i + 1]
					i += 2
					continue
				}
			} else if a.starts_with('--name=') {
				io.name = a.all_after('--name=')
			} else if a in ['-t', '--template'] {
				if i + 1 < after.len {
					io.template = after[i + 1]
					i += 2
					continue
				}
			} else if a.starts_with('--template=') {
				io.template = a.all_after('--template=')
			} else if a in ['-y', '--yes'] {
				io.yes = true
			} else if a in ['-f', '--force'] {
				io.force = true
			} else if a == '--vcs' {
				if i + 1 < after.len {
					io.vcs = after[i + 1]
					i += 2
					continue
				}
			} else if a.starts_with('--vcs=') {
				io.vcs = a.all_after('--vcs=')
			} else if a in ['-n', '--dry-run'] {
				io.dry_run = true
			} else if !a.starts_with('-') && io.language == '' {
				io.language = a
			}
			i++
		}
		return cmd_init(io, root)
	}
	if !action_opts().keys().contains(action) && action !in ['get', 'remove', 'search', 'version',
		'install-local', 'check', 'doc', 'bench', 'pack', 'publish', 'outdated', 'audit', 'tree',
		'freeze'] {
		if action !in ['build', 'run', 'test', 'clean', 'deps', 'fmt', 'lint'] {
			eprintln("错误: 未知动作 '${action}'")
			return 2
		}
	}
	if !os.is_dir(root) {
		eprintln('错误: 目录不存在: ${root}')
		return 2
	}
	det_root := if g.upward { upward_root(root, g.depth) } else { root }
	mut workspaces := discover_workspaces(det_root, g.depth)
	if g.lang != '' {
		mut known := false
		for a in adapters() {
			if a.name == g.lang {
				known = true
				break
			}
		}
		if !known {
			eprintln('错误: 不支持的语言: ${g.lang}')
			return 2
		}
		workspaces = filter_lang(workspaces, g.lang, det_root)
	}
	if g.only.len > 0 {
		mut filtered := []Workspace{}
		for w in workspaces {
			if matches_only(&w, g.only) {
				filtered << w
			}
		}
		workspaces = filtered.clone()
	}
	git_filter_active := g.changed || g.staged || g.unstaged || g.since != '' || g.files.len > 0
	if git_filter_active {
		mut changed := []string{}
		if g.files.len > 0 {
			for f in g.files {
				changed << os.real_path(f)
			}
		} else {
			if _ := git_repo_root(det_root) {
			} else {
				eprintln('错误: --changed 需要 git 仓库')
				return 2
			}
			changed = git_changed(det_root, g.since, g.staged, g.unstaged) or {
				eprintln('错误: 无法获取 git 变更')
				return 2
			}
		}
		workspaces = filter_by_changed(workspaces, changed)
		if workspaces.len == 0 {
			eprintln('提示: ${changed.len} 个变更文件不涉及任何 workspace，跳过执行。')
			return 0
		}
	}
	if workspaces.len == 0 {
		eprintln('错误: 未检测到受支持的语言/workspace')
		return 2
	}
	if g.script_verbose {
		mut desc := []string{}
		for w in workspaces {
			desc << '(${w.rel}, ${w.adapter.name})'
		}
		eprintln('workspaces: [${desc.join(', ')}]')
	}
	mut combined := after.clone()
	for n in rest_before {
		if n.starts_with('-') {
			combined << n
		}
	}
	ao := parse_action_opts(action, combined)
	if ao.err != '' {
		eprintln(ao.err)
		return 2
	}
	opts := ao.opts.clone()
	env_overrides := ao.env
	dry_run := g.dry_run || ao.dry_run
	positional := if action in ['get', 'remove', 'search'] { ao.positional } else { []string{} }
	mut supported := []Workspace{}
	for ws in workspaces {
		if action !in ws.adapter.actions {
			eprintln("跳过 ${ws.label()} ${ws.adapter.name}: 不支持 '${action}'")
			continue
		}
		supported << ws
	}
	if supported.len == 0 {
		eprintln("错误: 没有 workspace 支持 '${action}'")
		return 2
	}
	mode := decide_mode(g.output, supported.len)
	out_cfg := OutCfg{
		mode:  mode
		color: g.color
		quiet: g.quiet
	}
	results := run_all(action, supported, positional, opts, passthrough, out_cfg, dry_run,
		g.parallel, g.keep_going, env_overrides)
	mut failed := []RunResult{}
	for rr in results {
		if rr.code != 0 {
			failed << rr
		}
	}
	if supported.len > 1 || failed.len > 0 {
		ok := results.len - failed.len
		eprintln('\n汇总: ${ok}/${results.len} 成功')
		for rr in failed {
			msg := if rr.err != '' { rr.err } else { '退出码 ${rr.code}' }
			eprintln('  失败: ${rr.ws.label()} ${rr.ws.adapter.name} - ${msg}')
		}
	}
	if failed.len > 0 {
		return failed[0].code
	}
	return 0
}

// filter_lang keeps the workspaces of lang. When none match and the adapter
// exists, a synthetic workspace at root is returned, like the action path.
fn filter_lang(workspaces []Workspace, lang string, root string) []Workspace {
	if lang == '' {
		return workspaces
	}
	mut out := []Workspace{}
	for w in workspaces {
		if w.adapter.name == lang {
			out << w
		}
	}
	if out.len > 0 {
		return out
	}
	for a in adapters() {
		if a.name == lang {
			return [Workspace{
				path:    root
				adapter: a
				score:   999
				reasons: ['--lang']
				rel:     '.'
				kind:    detect_kind(lang, root)
			}]
		}
	}
	return out
}

fn resolve_workspaces(g GlobalOpts, root string) []Workspace {
	det_root := if g.upward { upward_root(root, g.depth) } else { root }
	mut workspaces := discover_workspaces(det_root, g.depth)
	workspaces = filter_lang(workspaces, g.lang, det_root)
	if g.only.len > 0 {
		mut filtered := []Workspace{}
		for w in workspaces {
			if matches_only(&w, g.only) {
				filtered << w
			}
		}
		workspaces = filtered.clone()
	}
	return workspaces
}

