module psutil

import os

c99 {
#ifndef _WIN32
#include <unistd.h>
#include <signal.h>
#include <sys/wait.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif
#ifdef __FreeBSD__
#include <sys/procctl.h>
#endif
#endif

// Spawn argv[0] in cwd and arm an automatic parent-death signal, so the kernel
// stops the child even when the parent crashes (no parent cleanup code has to run).
// argv must be NULL terminated. Returns the child pid, or -1.
int vbi_spawn_exit_withp(void *argvp, char *cwd) {
#ifdef _WIN32
	return -1;
#else
	char **argv = (char **)argvp;
	pid_t parent = getpid();
	pid_t pid = fork();
	if (pid != 0) return (int)pid;
#ifdef __linux__
	prctl(PR_SET_PDEATHSIG, SIGKILL);
	if (getppid() != parent) _exit(127); // parent died before prctl was armed
#endif
#ifdef __FreeBSD__
	int sig = SIGKILL;
	procctl(P_PID, 0, PROC_PDEATHSIG_CTL, &sig);
#endif
	if (cwd != NULL && cwd[0] != '\0') chdir(cwd);
	execvp(argv[0], argv);
	_exit(127);
#endif
}

// stop and reap a child started by vbi_spawn_exit_withp
void vbi_stop_child(int pid) {
#ifndef _WIN32
	kill(pid, SIGSTOP);
	kill(pid, SIGTERM);
	kill(pid, SIGKILL);
	int status = 0;
	waitpid(pid, &status, 0);
#endif
}
}
fn C.vbi_spawn_exit_withp(voidptr, charptr) int
fn C.vbi_stop_child(int)

@[params]
pub struct SupvisOption {
    pub mut:
    // exit_withp lets the kernel kill started children when this process dies,
    // instead of relying on cleanup code that a crash skips.
    exit_withp bool
}

@[params]
pub struct SvOption {
    pub mut:
    name string // must unique
    
    exe string
    args []string
    envs map[string]string
    wkdir string = os.getwd()
    
    auto_restart bool = true
    restart_delay int = 9 // in second
    log_dir string = os.getwd()
    log_max_size int = 9 // in MB
}

pub struct VbiProc {
    pub mut:
    name string
    bkd  string // "vproc", "reproc"
    opts SvOption
    
    p &os.Process = vnil
    pid int
    // rp voidptr
}

pub interface SvBackend {
    start(name string)
    stop(name string)
}

pub struct Supvis {
    pub mut:
    procs map[string]&VbiProc
    exit_withp bool
}

pub fn Supvis.new(opts SupvisOption) &Supvis {
    sv := &Supvis{
        exit_withp: opts.exit_withp
    }
    
    return sv
}

pub fn (sv &Supvis) add(name string, opts SvOption) {
    p := &VbiProc{}
    p.name = name
    p.opts = opts
    
    sv.procs[name] = p
}
pub fn (sv &Supvis) del(name string) {
    
}

pub fn (sv &Supvis) start(name string) {
    ps := sv.procs[name] or {
        dump('not exist $name')
        return
    }
    
    $if !windows {
        if sv.exit_withp {
            mut cargv := []&char{}
            cargv << ps.opts.exe.str
            for arg in ps.opts.args {
                cargv << arg.str
            }
            cargv << unsafe { &char(nil) }
            ps.pid = C.vbi_spawn_exit_withp(cargv.data, ps.opts.wkdir.str)
            if ps.pid < 0 {
                dump('spawn $name failed')
            }
            return
        }
    }
    
    p := os.new_process(ps.opts.exe)
    p.set_args(ps.opts.args)
    p.set_work_folder(ps.opts.wkdir)
    ps.p = p
    p.run()
}

pub fn (sv &Supvis) stop(name string) {
    ps := sv.procs[name] or {
        dump('not exist $name')
        return
    }
    $if !windows {
        if ps.pid > 0 {
            C.vbi_stop_child(ps.pid)
            ps.pid = 0
            return
        }
    }
    ps.p.signal_stop()
    ps.p.signal_term()
    ps.p.signal_kill()
    ps.p.wait()
    ps.p.close()
}
pub fn (sv &Supvis) pause(name string) {
    
}
