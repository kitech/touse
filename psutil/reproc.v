module psutil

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
