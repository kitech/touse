module http

import net
import time

$if windows {
	#include <winsock2.h>
	#include <ws2tcpip.h>
} $else {
	#include <sys/socket.h>
	#include <netinet/in.h>
	#include <netinet/tcp.h>
	#include <sys/time.h>
	#include <arpa/inet.h>
	#include <unistd.h>
	#include <errno.h>
	#include <fcntl.h>
}

// C.timeval is used only for SO_RCVTIMEO on POSIX systems.
pub struct C.timeval {
pub:
	tv_sec  u64
	tv_usec u64
}

// resolve_listen_addrs builds listen addresses from an IP literal, hostname,
// or the empty string for a dual-stack wildcard. The configured port is
// written into the address directly, so it never depends on
// net.resolve_addrs parsing the port string.
fn resolve_listen_addrs(host string, port int) ![]net.Addr {
	if port < 0 || port > 65535 {
		return error('http: invalid port ${port}')
	}
	h := host.trim_space()
	if h == '' {
		// :: with IPV6_V6ONLY=0 accepts both IPv4 and IPv6; fall back to
		// 0.0.0.0 when IPv6 is unavailable.
		return [net.new_ip6(u16(port), [16]u8{}), net.new_ip(u16(port), [4]u8{})]
	}
	if h.to_lower() == 'localhost' {
		mut ip := [4]u8{}
		ip[0] = 127
		ip[3] = 1
		return [net.new_ip(u16(port), ip)]
	}
	nh := normalize_listen_host(h)
	mut v4 := [4]u8{}
	$if $d('vc503', false) {
		if C.inet_pton(i32(net.AddrFamily.ip), nh.str, voidptr(&v4)) == 1 {
			return [net.new_ip(u16(port), v4)]
		}
	} $else {
		if C.inet_pton(net.AddrFamily.ip, nh.str, voidptr(&v4)) == 1 {
		return [net.new_ip(u16(port), v4)]
		}
	}
	
	mut v6 := [16]u8{}
	$if $d('vc503', false) {
	if C.inet_pton(i32(net.AddrFamily.ip6), nh.str, voidptr(&v6)) == 1 {
		return [net.new_ip6(u16(port), v6)]
	}
	} $else {
	if C.inet_pton(net.AddrFamily.ip6, nh.str, voidptr(&v6)) == 1 {
		return [net.new_ip6(u16(port), v6)]
	}	
	}
	return resolve_hostname(nh, port)
}

fn resolve_hostname(host string, port int) ![]net.Addr {
	mut hints := C.addrinfo{}
	hints.ai_flags = 0
	hints.ai_family = int(net.AddrFamily.unspec)
	hints.ai_socktype = int(net.SocketType.tcp)
	hints.ai_protocol = 0
	results := &C.addrinfo(unsafe { nil })
	sport := '${port}'
	rc := C.getaddrinfo(&char(host.str), &char(sport.str), &hints, &results)
	if rc != 0 {
		return error('http: cannot resolve listen host "${host}" (getaddrinfo ${rc})')
	}
	defer {
		C.freeaddrinfo(results)
	}
	mut out := []net.Addr{}
	for r := unsafe { results }; !isnil(r); r = r.ai_next {
		match unsafe { net.AddrFamily(r.ai_family) } {
			.ip, .ip6 {
				mut a := net.Addr{}
				unsafe {
					C.memcpy(voidptr(&a), r.ai_addr, usize(r.ai_addrlen))
				}
				out << a
			}
			else {}
		}
	}
	if out.len == 0 {
		return error('http: no usable address for "${host}"')
	}
	return out
}

fn normalize_listen_host(host string) string {
	h := host.trim_space()
	if h.starts_with('[') && h.ends_with(']') {
		return h[1..h.len - 1]
	}
	return h
}

fn open_tcp_listener(addr &net.Addr, backlog int) !int {
	fd := 0
	$if $d('vc503', false) {
	fd = C.socket(i32(addr.family()), i32(net.SocketType.tcp), 0)
	} $else {
	fd = C.socket(addr.family(), net.SocketType.tcp, 0)
	}
	if fd < 0 {
		return error('http: socket() failed (${net.error_code()})')
	}
	$if !windows {
		// Children must not inherit the listening socket: it would keep the port bound.
		C.fcntl(fd, C.F_SETFD, C.FD_CLOEXEC)
	}
	set_reuse_addr(fd)
	if addr.family() == net.AddrFamily.ip6 {
		zero := i32(0)
		if C.setsockopt(fd, C.IPPROTO_IPV6, C.IPV6_V6ONLY, voidptr(&zero), sizeof(zero)) != 0 {
			eprintln('http: setsockopt(IPV6_V6ONLY) failed (${net.error_code()})')
		}
	}
	$if macos || ios {
		one := i32(1)
		if C.setsockopt(fd, C.SOL_SOCKET, C.SO_NOSIGPIPE, voidptr(&one), sizeof(one)) != 0 {
			eprintln('http: setsockopt(SO_NOSIGPIPE) failed (${net.error_code()})')
		}
	}
	if C.bind(fd, voidptr(addr), addr.len()) != 0 {
		code := net.error_code()
		close_socket(fd)
		$if !windows {
			if code == C.EADDRINUSE {
				return error('http: bind() failed on ${addr.str()}: address already in use (${code})')
			}
		}
		return error('http: bind() failed on ${addr.str()} (${code})')
	}
	if C.listen(fd, backlog) != 0 {
		code := net.error_code()
		close_socket(fd)
		return error('http: listen() failed on ${addr.str()} (${code})')
	}
	return fd
}

fn set_reuse_addr(fd int) {
	one := i32(1)
	if C.setsockopt(fd, C.SOL_SOCKET, C.SO_REUSEADDR, voidptr(&one), sizeof(one)) != 0 {
		eprintln('http: setsockopt(SO_REUSEADDR) failed (${net.error_code()})')
	}
}

fn set_recv_timeout(fd int, ms int) {
	v := if ms > 0 { ms } else { 0 }
	$if windows {
		value := u32(v)
		if C.setsockopt(fd, C.SOL_SOCKET, C.SO_RCVTIMEO, voidptr(&value), sizeof(value)) != 0 {
			eprintln('http: setsockopt(SO_RCVTIMEO) failed (${net.error_code()})')
		}
	} $else {
		tv := C.timeval{
			tv_sec:  u64(v / 1000)
			tv_usec: u64((v % 1000) * 1000)
		}
		if C.setsockopt(fd, C.SOL_SOCKET, C.SO_RCVTIMEO, voidptr(&tv), sizeof(tv)) != 0 {
			eprintln('http: setsockopt(SO_RCVTIMEO) failed (${net.error_code()})')
		}
	}
}

fn set_send_timeout(fd int, ms int) {
	v := if ms > 0 { ms } else { 0 }
	$if windows {
		value := u32(v)
		if C.setsockopt(fd, C.SOL_SOCKET, C.SO_SNDTIMEO, voidptr(&value), sizeof(value)) != 0 {
			eprintln('http: setsockopt(SO_SNDTIMEO) failed (${net.error_code()})')
		}
	} $else {
		tv := C.timeval{
			tv_sec:  u64(v / 1000)
			tv_usec: u64((v % 1000) * 1000)
		}
		if C.setsockopt(fd, C.SOL_SOCKET, C.SO_SNDTIMEO, voidptr(&tv), sizeof(tv)) != 0 {
			eprintln('http: setsockopt(SO_SNDTIMEO) failed (${net.error_code()})')
		}
	}
}

fn accept_socket(fd int) int {
	mut addr := net.Addr{}
	mut addrlen := u32(sizeof(net.Addr))
	return C.accept(fd, voidptr(&addr), &addrlen)
}

fn peer_string(fd int) string {
	peer := net.peer_addr_from_socket_handle(fd) or {
		eprintln('http: getpeername() failed: ${err}')
		return ''
	}
	return peer.str()
}

fn recv_some(fd int, mut buf []u8) int {
	if buf.len == 0 {
		return 0
	}
	n := C.recv(fd, voidptr(buf.data), usize(buf.len), 0)
	if n < 0 {
		code := net.error_code()
		if code in [net.error_ewouldblock, net.error_eagain] {
			return -2
		}
		if code != net.error_eintr {
			eprintln('http: recv() failed on fd ${fd} (${code})')
		}
	}
	return n
}

fn send_all(fd int, data []u8, timeout_ms int, sw time.StopWatch) ! {
	mut offset := 0
	for offset < data.len {
		if timeout_ms > 0 {
			remaining := timeout_ms - int(sw.elapsed().milliseconds())
			if remaining <= 0 {
				return error('http: send() timed out')
			}
			set_send_timeout(fd, remaining)
		}
		n := C.send(fd, voidptr(&data[offset]), usize(data.len - offset), send_flags())
		if n <= 0 {
			return error('http: send() failed (${net.error_code()})')
		}
		offset += int(n)
	}
}

fn send_flags() i32 {
	$if linux {
		return i32(C.MSG_NOSIGNAL)
	} $else {
		return 0
	}
}

fn shutdown_socket(fd int) {
	if fd < 0 {
		return
	}
	// 2 == SHUT_RDWR on POSIX and SD_BOTH on Windows.
	// ENOTCONN 对监听 socket 是正常结果，这里有意忽略返回值。
	C.shutdown(fd, 2)
}

fn close_socket(fd int) {
	if fd < 0 {
		return
	}
	$if windows {
		if C.closesocket(fd) != 0 {
			eprintln('http: closesocket() failed (${net.error_code()})')
		}
	} $else {
		if C.close(fd) != 0 {
			eprintln('http: close() failed (${net.error_code()})')
		}
	}
}
