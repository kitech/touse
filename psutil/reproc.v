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
    p := &Reproc{}
    p.status = -1
    if C.reproc_dyn_from_check() != 0 || C.reproc_pid_kind(val) != reproc_pid_normal {
        return p
    }
    e := C.reproc_new()
    if isnil(e) {
        return p
    }
    p.handle = val
    p.pipe.in = e.pipe.in
    p.pipe.out = e.pipe.out
    p.pipe.err = e.pipe.err
    p.pipe.exit_ = e.pipe.exit_
    p.child.out = e.child.out
    p.child.err = e.child.err
    p.deadline = e.deadline
    p.nonblocking = e.nonblocking
    p.status = -5
    C.reproc_destroy(e)
    return p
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
