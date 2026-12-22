module psutil

import time
import vcp.venv


//#flag -lreproc
#flag @DIR/reproc_dyn.o
#include "@DIR/reproc_p.h"

fn C.reproc_libok() bool
fn C.reproc_dyn_init()
fn init() {
	if !C.reproc_libok() {
		dump('load error')
	}else{
		//C.reproc_dyn_init()
	}
}

$if windows {
    pub type ProcessType = voidptr
    $if amd64 {
        pub type PipeType = u64
    } $else {
        pub type PipeType = u32
    }
} $else{
    pub type ProcessType = int
    pub type PipeType = int
}

pub type Reproc = C.reproc_t_emu
pub struct C.reproc_t_emu {
    pub mut:
    handle ProcessType
    pipe struct {
        pub mut:
        in PipeType
        out PipeType
        err PipeType
        exit_ PipeType
    }
    status int
    stop struct {}
   
    deadline int64
    nonblocking bool
    child struct {
        pub mut:
        out PipeType
        err PipeType
    }
}

fn C.reproc_new() &Reproc
fn C.reproc_destroy(&Reproc) &Reproc
fn C.reproc_ptrsize(voidptr) usize
fn C.reproc_dyn_from_check() int
fn C.reproc_dyn_from_exact() bool
fn C.reproc_pid_kind(ProcessType) int
fn C.reproc_options_zero() Reproc_options
fn C.reproc_dyn_const(&char) int
fn C.reproc_emu_invalid() &Reproc
pub fn Reproc.new() &Reproc {
    p := C.reproc_new()
    // C.memset(p, -1, sizeof(Reproc))
    return p
}

pub const reproc_pid_normal = 2

// from 包装一个已存在的进程句柄/pid，保留模拟底层结构的方式。
// 先做运行时值检测；不匹配或 pid 特殊（0/init/自身）时返回未启动对象，
// kill/terminate 只会得到 EINVAL，不会向进程组或特殊进程发信号。
pub fn Reproc.from(val ProcessType) &Reproc {
    p := C.reproc_new()
    if isnil(p) {
        return C.reproc_emu_invalid()
    }
    if C.reproc_dyn_from_check() != 0 || C.reproc_pid_kind(val) != reproc_pid_normal {
        return p
    }
    p.handle = val
    p.status = -5
    return p
}

// destroy 释放对象；返回 NULL。与 reproc_destroy 一致，
// 用 p = p.destroy() 可以在同一变量上安全地重复调用。
pub fn (p &Reproc) destroy() &Reproc {
	if isnil(p) {
		return p
	}
	if p.status == -5 {
		p.stop(StopActions.new()) or {}
		p.status = -1
	}
	return C.reproc_destroy(p)
}

pub fn (p &Reproc) pid() int {
    return reproc_pid(p)
}

// ptrsize 返回 C 分配块（如 Reproc.new() 返回的对象）的可用大小。
pub fn ptrsize(ptr voidptr) usize {
    return C.reproc_ptrsize(ptr)
}

pub fn (p &Reproc) kill() ! {
    rv := reproc_kill(p)
    if rv != 0 { 
        return errorwc(reproc_strerror(rv).tosref(), rv)
    }
}
pub fn (p &Reproc) terminate() ! {
    rv := reproc_terminate(p)
    if rv != 0 { 
        return errorwc(reproc_strerror(rv).tosref(), rv)
    }
}

pub enum Stop {
	noop
	wait
	terminate
	kill
}

pub struct StopAction {
pub mut:
	action  Stop
	timeout time.Duration
}

pub struct StopActions {
pub mut:
	first  StopAction
	second StopAction
	third  StopAction
}

// 常用组合：TERM 等 3s，再 KILL 等 1s。
pub fn StopActions.new() StopActions {
	return StopActions{
		first:  StopAction{ action: .terminate, timeout: 3 * time.second }
		second: StopAction{ action: .kill, timeout: 1 * time.second }
		third:  StopAction{ action: .noop }
	}
}

fn (a StopActions) c_actions() reproc_stop_actions {
	return C.reproc_stop_actions{
		first:  C.reproc_stop_action{ action: i32(int(a.first.action)), timeout: i32(a.first.timeout.milliseconds()) }
		second: C.reproc_stop_action{ action: i32(int(a.second.action)), timeout: i32(a.second.timeout.milliseconds()) }
		third:  C.reproc_stop_action{ action: i32(int(a.third.action)), timeout: i32(a.third.timeout.milliseconds()) }
	}
}

// stop 按 reproc 的原样方式传参：reproc_stop(process, stop_actions)。
// 外部进程没有 reproc 的 exit 管道，waitpid 也会 ECHILD，因此按同一动作序列执行。
pub fn (p &Reproc) stop(actions StopActions) !int {
	if p.status == -5 {
		// 外部进程：没有 reproc 的 exit 管道，waitpid 也会 ECHILD。
		// 按 reproc_stop 的同一动作序列自动处理。
		for a in [actions.first, actions.second, actions.third] {
			match a.action {
				.noop {
					continue
				}
				.wait {}
				.terminate {
					p.terminate()!
				}
				.kill {
					p.kill()!
				}
			}
			if a.timeout > 0 {
				if p.wait_exit(a.timeout) {
					return 0
				}
			}
		}
		return 0
	}
	rv := C.reproc_stop(p, actions.c_actions())
	if rv < 0 {
		return errorwc(reproc_strerror(i32(rv)).tosref(), rv)
	}
	return rv
}

fn (p &Reproc) wait_exit(timeout time.Duration) bool {
	deadline := time.now().unix_milli() + timeout.milliseconds()
	for pid_exists(p.pid()) {
		if time.now().unix_milli() >= deadline {
			return false
		}
		time.sleep(20 * time.millisecond)
	}
	return true
}

pub enum Redirect {
	default
	pipe
	parent
	discard
	stdout
	handle
	file
	path
}

pub struct RedirectConfig {
pub mut:
	kind Redirect = .default
	path string
}

pub struct ReprocOptions {
pub mut:
	working_directory ?string
	env_extend        bool = true
	env_extra         map[string]string
	redirect_in       RedirectConfig
	redirect_out      RedirectConfig
	redirect_err      RedirectConfig
	redirect_parent   bool
	redirect_discard  bool
	redirect_path     ?string
	stop              StopActions
	deadline          time.Duration
	input             []u8
	fork              bool
	nonblocking       bool
}

fn fill_redirect(cfg RedirectConfig, target &C.reproc_redirect) ! {
	match cfg.kind {
		.default {}
		.pipe {
			target.@type = i32(int(Redirect.pipe))
		}
		.parent {
			target.@type = i32(int(Redirect.parent))
		}
		.discard {
			target.@type = i32(int(Redirect.discard))
		}
		.stdout {
			target.@type = i32(int(Redirect.stdout))
		}
		.path {
			target.@type = i32(int(Redirect.path))
			target.path = cfg.path.str
		}
		else {
			return error('redirect ${cfg.kind} is not supported')
		}
	}
}

// start 启动子进程。选项对应 reproc_options：
// working_directory、env、redirect、stop、deadline、input、fork、nonblocking。
// 与 reproc_start 一致：成功时父进程返回 >0，fork=true 时子进程返回 0。
pub fn (p &Reproc) start(argv []string, options ReprocOptions) !int {
	if argv.len == 0 {
		return error('argv must not be empty')
	}

	mut cargv := []&char{}
	for a in argv {
		cargv << a.str
	}
	cargv << unsafe { &char(nil) }

	mut env_strs := []string{}
	for k, val in options.env_extra {
		env_strs << '${k}=${val}'
	}
	mut cenv := []&char{}
	for s in env_strs {
		cenv << s.str
	}
	cenv << unsafe { &char(nil) }

	wd := options.working_directory or { '' }
	rpath := options.redirect_path or { '' }

	mut o := C.reproc_options_zero()
	if wd != '' {
		o.working_directory = wd.str
	}
	o.env.behavior = if options.env_extend { 0 } else { 1 }
	if env_strs.len > 0 {
		o.env.extra = voidptr(cenv.data)
	}
	fill_redirect(options.redirect_in, &o.redirect.in)!
	fill_redirect(options.redirect_out, &o.redirect.out)!
	fill_redirect(options.redirect_err, &o.redirect.err)!
	o.redirect.parent = options.redirect_parent
	o.redirect.discard = options.redirect_discard
	if rpath != '' {
		o.redirect.path = rpath.str
	}
	o.stop = options.stop.c_actions()
	o.deadline = int(options.deadline.milliseconds())
	if options.input.len > 0 {
		o.input.data = options.input.data
		o.input.size = usize(options.input.len)
	}
	o.fork = options.fork
	o.nonblocking = options.nonblocking

	rv := C.reproc_start(p, cargv.data, o)
	if rv < 0 {
		return errorwc(reproc_strerror(i32(rv)).tosref(), rv)
	}
	return rv
}

pub enum Stream {
	stdin
	stdout
	stderr
}

pub const reproc_event_in = 1 << 0
pub const reproc_event_out = 1 << 1
pub const reproc_event_err = 1 << 2
pub const reproc_event_exit = 1 << 3
pub const reproc_event_deadline = 1 << 4

fn timeout_ms(timeout ?time.Duration) int32 {
	if t := timeout {
		return i32(t.milliseconds())
	}
	return -1 // REPROC_INFINITE
}

// wait 等待子进程退出；timeout 为 none 时无限等待，some(0) 只检查状态。
pub fn (p &Reproc) wait(timeout ?time.Duration) !int {
	rv := C.reproc_wait(p, timeout_ms(timeout))
	if rv < 0 {
		return errorwc(reproc_strerror(rv).tosref(), rv)
	}
	return int(rv)
}

// read 从子进程的 stdout/stderr 读取最多 max 字节。
pub fn (p &Reproc) read(stream Stream, max int) ![]u8 {
	if max <= 0 {
		return error('max must be positive')
	}
	mut buf := []u8{len: max}
	n := C.reproc_read(p, i32(int(stream)), voidptr(buf.data), usize(max))
	if n < 0 {
		return errorwc(reproc_strerror(n).tosref(), n)
	}
	return buf[..int(n)]
}

// write 写入子进程 stdin。
pub fn (p &Reproc) write(data []u8) !int {
	n := C.reproc_write(p, voidptr(data.data), usize(data.len))
	if n < 0 {
		return errorwc(reproc_strerror(n).tosref(), n)
	}
	return int(n)
}

// close 关闭子进程的标准流（reproc_close）。
pub fn (p &Reproc) close(stream Stream) ! {
	rv := C.reproc_close(p, i32(int(stream)))
	if rv < 0 {
		return errorwc(reproc_strerror(rv).tosref(), rv)
	}
}

// poll 等待一个事件；timeout 为 none 时无限等待。
pub fn (p &Reproc) poll(interests int, timeout ?time.Duration) !int {
	mut source := C.reproc_event_source{
		process:   voidptr(p)
		interests: i32(interests)
	}
	rv := C.reproc_poll(voidptr(&source), usize(1), timeout_ms(timeout))
	if rv < 0 {
		return errorwc(reproc_strerror(rv).tosref(), rv)
	}
	return int(source.events)
}

// reproc_const 读取 libreproc 的 int 数据符号（REPROC_EINVAL、REPROC_ETIMEDOUT 等）。
// 符号不存在或库未加载时返回 0。
pub fn reproc_const(name string) int {
	return C.reproc_dyn_const(name.str)
}

pub struct C.reproc_sink {
pub mut:
	function voidptr
	context  voidptr
}

pub struct ProcOutput {
pub mut:
	code int
	out  string
	err  string
}

fn C.reproc_drain(&Reproc, C.reproc_sink, C.reproc_sink) int
fn C.reproc_sink_string(voidptr) C.reproc_sink
fn C.reproc_sink_discard() C.reproc_sink
fn C.reproc_free(voidptr) voidptr

// drain 读取 stdout/stderr 直到两个流关闭（reproc_drain）。
pub fn (p &Reproc) drain() !ProcOutput {
	mut out := unsafe { &char(nil) }
	mut err := unsafe { &char(nil) }
	rv := C.reproc_drain(p, C.reproc_sink_string(voidptr(&out)), C.reproc_sink_string(voidptr(&err)))
	o := if isnil(out) { '' } else { charptr(out).tosdup() }
	e := if isnil(err) { '' } else { charptr(err).tosdup() }
	C.reproc_free(voidptr(out))
	C.reproc_free(voidptr(err))
	if rv < 0 {
		return errorwc(reproc_strerror(rv).tosref(), rv)
	}
	return ProcOutput{ code: rv, out: o, err: e }
}

// run 启动进程并等待退出；与 reproc_run 一致，未指定 discard 时重定向到父进程。
pub fn run(argv []string, options ReprocOptions) !int {
	mut opts := options
	if !opts.redirect_discard {
		opts.redirect_parent = true
	}
	p := Reproc.new()
	p.start(argv, opts) or {
		p.destroy()
		return err
	}
	p.drain() or {
		p.destroy()
		return err
	}
	code := p.wait(none) or {
		p.destroy()
		return err
	}
	p.destroy()
	return code
}

// run_ex 启动进程、drain 输出并等待退出（reproc_run_ex 的实现顺序）。
pub fn run_ex(argv []string, options ReprocOptions) !ProcOutput {
	p := Reproc.new()
	p.start(argv, options) or {
		p.destroy()
		return err
	}
	mut res := p.drain() or {
		p.destroy()
		return err
	}
	res.code = p.wait(none) or {
		p.destroy()
		return err
	}
	p.destroy()
	return res
}
