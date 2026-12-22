module psutil

import os
import time

fn reproc_test_available() bool {
	return C.reproc_libok()
}

fn test_from_check_runtime() {
	if !reproc_test_available() {
		return
	}
	assert C.reproc_dyn_from_check() == 0
	assert C.reproc_dyn_from_exact()
}

fn test_from_normal_values() {
	if !reproc_test_available() {
		return
	}
	mut child := os.new_process('/bin/sleep')
	child.set_args(['30'])
	child.run()
	p := Reproc.from(ProcessType(child.pid))
	assert p.status == -5
	assert p.handle == child.pid
	assert p.pipe.in == PipeType(-1)
	assert p.pipe.out == PipeType(-1)
	assert p.pipe.err == PipeType(-1)
	assert p.pipe.exit_ == PipeType(-1)
	assert p.child.out == PipeType(-1)
	assert p.child.err == PipeType(-1)
	assert p.deadline == -1
	child.signal_kill()
	child.wait()
	p.destroy()
}

fn test_ptrsize() {
	if !reproc_test_available() {
		return
	}
	p := Reproc.new()
	assert ptrsize(p) >= usize(sizeof(Reproc))
	C.reproc_destroy(p)
}

fn test_from_special_values() {
	if !reproc_test_available() {
		return
	}
	for val in [ProcessType(0), ProcessType(-1), ProcessType(1), ProcessType(os.getpid())] {
		p := Reproc.from(val)
		assert p.status == -1
		mut got_error := false
		p.kill() or {
			got_error = true
			assert err.code() < 0
		}
		assert got_error
		p.destroy()
	}
}

fn test_stop_actions_values() {
	a := StopActions.new()
	assert a.first.action == .terminate
	assert a.first.timeout == 3 * time.second
	assert a.second.action == .kill
	assert a.third.action == .noop
	ca := a.c_actions()
	assert ca.first.timeout == i32(3000)
	assert ca.second.timeout == i32(1000)
}

fn test_stop_external() {
	if !reproc_test_available() {
		return
	}
	res := os.execute("sh -c 'sleep 30 >/dev/null 2>&1 & echo $!'")
	if res.exit_code != 0 {
		return
	}
	pid := res.output.trim_space().int()
	if pid <= 0 {
		return
	}
	p := Reproc.from(ProcessType(pid))
	actions := StopActions{
		first:  StopAction{ action: .terminate, timeout: 3 * time.second }
		second: StopAction{ action: .kill, timeout: 3 * time.second }
	}
	p.stop(actions) or { assert false }
	assert !pid_exists(pid)
	p.destroy()
}

fn test_destroy_stops_external() {
	if !reproc_test_available() {
		return
	}
	res := os.execute("sh -c 'sleep 30 >/dev/null 2>&1 & echo $!'")
	if res.exit_code != 0 {
		return
	}
	pid := res.output.trim_space().int()
	if pid <= 0 {
		return
	}
	p := Reproc.from(ProcessType(pid))
	p.destroy()
	assert !pid_exists(pid)
}

fn test_start_values() {
	if !reproc_test_available() {
		return
	}
	p := Reproc.new()
	rv := p.start(['/bin/sh', '-c', 'exit 3'], ReprocOptions{
		redirect_discard: true
	}) or {
		assert false
		return
	}
	assert rv > 0
	assert p.pid() > 0
	r := C.reproc_wait(p, 5000)
	assert r == 3
	p.destroy()
}

fn test_start_options() {
	if !reproc_test_available() {
		return
	}
	out := os.join_path(os.temp_dir(), 'reproc_start_${os.getpid()}.txt')
	os.rm(out) or {}
	cmd := r'echo "$MYVAR:$(pwd)" > ' + out
	p := Reproc.new()
	p.start(['/bin/sh', '-c', cmd], ReprocOptions{
		working_directory: os.temp_dir()
		env_extra:         {
			'MYVAR': 'hello'
		}
		redirect_discard:  true
	}) or {
		assert false
		return
	}
	_ := C.reproc_wait(p, 5000)
	p.destroy()
	txt := os.read_file(out) or { '' }
	assert txt.trim_space() == 'hello:${os.temp_dir()}'
	os.rm(out) or {}
}

fn test_start_input() {
	if !reproc_test_available() {
		return
	}
	out := os.join_path(os.temp_dir(), 'reproc_input_${os.getpid()}.txt')
	os.rm(out) or {}
	p := Reproc.new()
	p.start(['/bin/cat'], ReprocOptions{
		input:         'abc'.bytes()
		redirect_path: out
	}) or {
		assert false
		return
	}
	_ := C.reproc_wait(p, 5000)
	p.destroy()
	assert os.read_file(out) or { '' } == 'abc'
	os.rm(out) or {}
}

fn test_wait_read_poll() {
	if !reproc_test_available() {
		return
	}
	p := Reproc.new()
	p.start(['/bin/sh', '-c', 'printf abc; exit 4'], ReprocOptions{}) or {
		assert false
		return
	}
	e := p.poll(reproc_event_out, 2 * time.second) or {
		assert false
		return
	}
	assert (e & reproc_event_out) != 0
	data := p.read(.stdout, 16) or {
		assert false
		return
	}
	assert data == 'abc'.bytes()
	r := p.wait(2 * time.second) or {
		assert false
		return
	}
	assert r == 4
	p.destroy()
}

fn test_write_close() {
	if !reproc_test_available() {
		return
	}
	p := Reproc.new()
	p.start(['/bin/cat'], ReprocOptions{}) or {
		assert false
		return
	}
	n := p.write('xy'.bytes()) or {
		assert false
		return
	}
	assert n == 2
	p.close(.stdin) or { assert false }
	data := p.read(.stdout, 16) or {
		assert false
		return
	}
	assert data == 'xy'.bytes()
	r := p.wait(2 * time.second) or {
		assert false
		return
	}
	assert r == 0
	p.destroy()
}

fn test_wait_timeout() {
	if !reproc_test_available() {
		return
	}
	p := Reproc.new()
	p.start(['/bin/sleep', '5'], ReprocOptions{
		redirect_discard: true
	}) or {
		assert false
		return
	}
	r := p.wait(10 * time.millisecond) or {
		assert err.code() < 0
		-1
	}
	assert r == -1
	p.kill() or {}
	p.wait(none) or {}
	p.destroy()
}

fn test_reproc_const() {
	if !reproc_test_available() {
		return
	}
	assert reproc_const('REPROC_EINVAL') < 0
	assert reproc_const('REPROC_ETIMEDOUT') < 0
	assert reproc_const('REPROC_INFINITE') == -1
	assert reproc_const('REPROC_DEADLINE') == -2
	assert reproc_const('REPROC_SIGKILL') > 0
	assert reproc_const('REPROC_NO_SUCH_SYMBOL') == 0
}

fn test_run() {
	if !reproc_test_available() {
		return
	}
	code := run(['/bin/sh', '-c', 'exit 6'], ReprocOptions{
		redirect_discard: true
	}) or {
		assert false
		return
	}
	assert code == 6
}

fn test_run_ex_output() {
	if !reproc_test_available() {
		return
	}
	res := run_ex(['/bin/sh', '-c', 'printf out; printf err >&2; exit 5'], ReprocOptions{
		redirect_out: RedirectConfig{ kind: .pipe }
		redirect_err: RedirectConfig{ kind: .pipe }
	}) or {
		assert false
		return
	}
	assert res.code == 5
	assert res.out == 'out'
	assert res.err == 'err'
}

fn test_drain() {
	if !reproc_test_available() {
		return
	}
	p := Reproc.new()
	p.start(['/bin/sh', '-c', 'printf a; printf b >&2'], ReprocOptions{
		redirect_out: RedirectConfig{ kind: .pipe }
		redirect_err: RedirectConfig{ kind: .pipe }
	}) or {
		assert false
		return
	}
	res := p.drain() or {
		assert false
		return
	}
	assert res.out == 'a'
	assert res.err == 'b'
	r := p.wait(2 * time.second) or {
		assert false
		return
	}
	assert r == 0
	p.destroy()
}

fn test_destroy_twice() {
	if !reproc_test_available() {
		return
	}
	mut p := Reproc.new()
	p = p.destroy()
	p = p.destroy()
	mut q := Reproc.from(ProcessType(os.getpid()))
	q = q.destroy()
	q = q.destroy()
}
