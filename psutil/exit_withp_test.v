module psutil

import os
import vcp.vmm

c99 {
#ifndef _WIN32
#include <errno.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/wait.h>

// Returns 1 when the armed grandchild is gone after its parent exited.
int vbi_test_exit_withp(void) {
	int fds[2];
	if (pipe(fds) != 0) return 0;
	pid_t mid = fork();
	if (mid < 0) return 0;
	if (mid == 0) {
		pid_t sl = fork();
		if (sl == 0) {
			execlp("sleep", "sleep", "60", (char *)0);
			_exit(1);
		}
		close(fds[0]);
		int armed = vbi_set_exit_withp(sl);
		write(fds[1], &sl, sizeof(sl));
		close(fds[1]);
		_exit(armed == 0 ? 0 : 2);
	}
	close(fds[1]);
	int slp = 0;
	if (read(fds[0], &slp, sizeof(slp)) != sizeof(slp) || slp <= 0) {
		close(fds[0]);
		waitpid(mid, NULL, 0);
		return 0;
	}
	close(fds[0]);
	int status = 0;
	waitpid(mid, &status, 0);
	if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) return 0;
	for (int i = 0; i < 30; i++) {
		if (kill(slp, 0) != 0 && errno == ESRCH) return 1;
		struct timespec ts = {0, 100 * 1000 * 1000};
		nanosleep(&ts, NULL);
	}
	kill(slp, SIGKILL);
	return 0;
}
#endif
}

fn C.vbi_test_exit_withp() int

fn test_set_exit_withp() {
	$if windows {
		return
	}
	// 链接 Boehm GC 的线程 shim（生产环境由主程序导入）。
	vmm.allow_register_threads()
	assert C.vbi_test_exit_withp() == 1
}

fn test_set_exit_withp_bad_pid() {
	if _ := set_exit_withp(os.Process{pid: -1}) {
		assert false
	} else {
		assert err.msg().contains('invalid pid')
	}
}
