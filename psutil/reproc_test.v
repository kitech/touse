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
