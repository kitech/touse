module vrtinfo

import touse.ntipc
import vcp
import vcp.yco
import os
import time

pub struct Server {
pub:
	name string
mut:
	listener  ntipc.Listener
	running   bool
	commands  map[string]CommandHandler
	cmd_order []string
}

pub fn start(tag string) !&Server {
	return start_named(service_name(os.getpid(), tag))!
}

fn valid_name(name string) bool {
	if name.len == 0 || name.len > 48 {
		return false
	}
	for c in name.bytes() {
		if !((c >= `A` && c <= `Z`) || (c >= `a` && c <= `z`) || (c >= `0` && c <= `9`) || c == `_` || c == `-`) {
			return false
		}
	}
	return true
}

// 精确绑定指定名字，不拼接 pid；名字直接作为 ntipc socket 名（≤48 位合法字符）
pub fn start_named(name string) !&Server {
	if !valid_name(name) {
		return error('invalid service name: ${name}')
	}
	set_service_name(name)
	mut s := &Server{
		name:      name
		listener:  ntipc.listen(name)!
		running:   true
		commands:  map[string]CommandHandler{}
		cmd_order: []string{}
	}
	vcp.info('vrtinfo: server started ${socket_path(name)}')
	yco.gofy(serve_loop, voidptr(s))
	return s
}

pub fn (mut s Server) stop() {
	s.running = false
	s.listener.close()
}

// 注册调用方自定义命令；名字非法、与内置命令冲突或重复注册时忽略
pub fn (mut s Server) register_command(name string, handler CommandHandler) {
	if name.len == 0 || name.len > 64 {
		return
	}
	if name in command_names || name in s.commands {
		return
	}
	s.commands[name] = handler
	s.cmd_order << name
}

struct ConnBox {
	conn   ntipc.Conn
	server &Server
}

pub fn socket_path(name string) string {
	$if windows {
		return name
	} $else {
		return '/tmp/ntipc-${os.geteuid()}/${name}'
	}
}

// 一帧 = 一次请求，一帧 = 一次响应；语义错误保持连接，协议错误关闭连接
fn (s &Server) handle(raw string) string {
	req := parse_request(raw) or {
		return err_response('', err_bad_request, err.msg())
	}
	if req.cmd in command_names {
		mut data := '{}'
		match req.cmd {
			'ping'       { data = ping_data() }
			'uptime'     { data = uptime_data() }
			'caps'       { data = caps_data(s.cmd_order) }
			'info'       { data = info_data() }
			'gc.stats'   { data = gc_data() }
			'gc.collect' { data = gc_collect_data() }
			'gc.dump'    { data = gc_dump_data() }
			'gc.set_free_space_divisor' {
				data = gc_set_free_space_divisor_data(req.args) or {
					return err_response(req.id, err_bad_args, err.msg())
				}
			}
			'gc.set_full_freq' {
				data = gc_set_full_freq_data(req.args) or {
					return err_response(req.id, err_bad_args, err.msg())
				}
			}
			'gc.set_is_disabled' {
				data = gc_set_is_disabled_data(req.args) or {
					return err_response(req.id, err_bad_args, err.msg())
				}
			}
			'gc.set_non_gc_bytes' {
				data = gc_set_non_gc_bytes_data(req.args) or {
					return err_response(req.id, err_bad_args, err.msg())
				}
			}
			'profiler.get_leaks' {
				data = profiler_get_leaks_data(req.args) or {
					return err_response(req.id, err_bad_args, err.msg())
				}
			}
			'coro.stats' { data = coro_data() }
			'coro.list'  { data = coro_list_data() }
			'threads' {
				data = threads_data() or {
					return err_response(req.id, err_unsupported, err.msg())
				}
			}
			'mem' {
				data = mem_data() or {
					return err_response(req.id, err_unsupported, err.msg())
				}
			}
			'fibers' {
				data = fibers_data() or {
					return err_response(req.id, err_unsupported, err.msg())
				}
			}
			else {}
		}
		return ok_response(req.id, data)
	}
	if req.cmd in s.commands {
		handler := s.commands[req.cmd]
		data := handler(req.args) or {
			return err_response(req.id, err_internal, err.msg())
		}
		return ok_response(req.id, data)
	}
	return err_response(req.id, err_unknown_cmd, 'unknown command: ${req.cmd}')
}

fn serve_loop(p voidptr) voidptr {
	s := &Server(p)
	$if !macos { yco.register_mycoro() }
	for s.running {
		if c := s.listener.accept() {
			vcp.info('vrtinfo: new connection ${s.name} fd=${c.descriptor_of()}')
			mut box := &ConnBox{conn: c, server: s}
			yco.gofy(conn_loop, voidptr(box))
		}
		s.listener.keep_name()
		time.sleep(20 * time.millisecond)
	}
	return voidptr(0)
}

fn conn_loop(p voidptr) voidptr {
	box := &ConnBox(p)
	mut conn := box.conn
	fd := conn.descriptor_of()
	$if !macos { yco.register_mycoro() }
	defer {
		vcp.info('vrtinfo: connection closed fd=${fd}')
		conn.close()
	}
	for {
		raw := recv_frame(conn, max_request, 0) or { return voidptr(0) }
		if raw.len == 0 {
			return voidptr(0)
		}
		if raw.len > max_request {
			ntipc.send_frame(conn, err_response('', err_too_large, 'request too large').bytes()) or {}
			continue
		}
		resp := box.server.handle(raw.bytestr())
		if resp.len > max_response {
			ntipc.send_frame(conn, err_response('', err_too_large, 'response too large').bytes()) or {}
			continue
		}
		ntipc.send_frame(conn, resp.bytes()) or { return voidptr(0) }
	}
	return voidptr(0)
}
