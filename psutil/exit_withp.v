module psutil

import os

c99 {
#ifndef _WIN32
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/wait.h>

// Arm a detached watcher that kills target_pid when the calling process dies.
// The kernel parent-death signal can only be set by the target itself, so for
// an already running child we use a double-forked watcher instead.
// Returns 0 on success, -1 on error.
int vbi_set_exit_withp(int target_pid) {
	pid_t parent = getpid();
	if (target_pid <= 0 || target_pid == (int)parent) return -1;
	if (kill(target_pid, 0) != 0 && errno == ESRCH) return -1;

	pid_t mid = fork();
	if (mid < 0) return -1;
	if (mid > 0) {
		int status = 0;
		while (waitpid(mid, &status, 0) < 0 && errno == EINTR) {}
		return WIFEXITED(status) && WEXITSTATUS(status) == 0 ? 0 : -1;
	}

	pid_t watcher = fork();
	if (watcher < 0) _exit(1);
	if (watcher > 0) _exit(0); // watcher is reparented to init, no zombie
	setsid();
	for (;;) {
		if (kill(parent, 0) != 0 && errno == ESRCH) break;
		if (kill(target_pid, 0) != 0 && errno == ESRCH) _exit(0);
		poll(NULL, 0, 1000);
	}
	kill(target_pid, SIGKILL);
	_exit(0);
}
#else
int vbi_set_exit_withp(int target_pid) {
	return -1;
}
#endif
}

fn C.vbi_set_exit_withp(int) int

// set_exit_withp arranges for p to be killed when the current process exits.
// The watcher is a detached process, so it also works when the current process
// is killed with SIGKILL. Not supported on Windows.
pub fn set_exit_withp(p os.Process) ! {
	if p.pid <= 0 {
		return error('invalid pid ${p.pid}')
	}
	if C.vbi_set_exit_withp(p.pid) != 0 {
		return error('set_exit_withp failed for pid ${p.pid}')
	}
}
