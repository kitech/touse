module http

import net

$if windows {
	#include <winsock2.h>
	#include <ws2tcpip.h>
} $else {
	#include <sys/socket.h>
	#include <netinet/in.h>
	#include <netinet/tcp.h>
	#include <sys/time.h>
	#include <unistd.h>
	#include <errno.h>
}

// C.timeval is used only for SO_RCVTIMEO on POSIX systems.
pub struct C.timeval {
pub:
	tv_sec  u64
	tv_usec u64
}

fn open_tcp_listener(addr &net.Addr, backlog int) !int {
	fd := C.socket(addr.family(), net.SocketType.tcp, 0)
	if fd < 0 {
		return error('http: socket() failed (${net.error_code()})')
	}
	set_reuse_addr(fd)
	$if macos || ios {
		one := i32(1)
		C.setsockopt(fd, C.SOL_SOCKET, C.SO_NOSIGPIPE, voidptr(&one), sizeof(one))
	}
	if C.bind(fd, addr, addr.len()) != 0 {
		code := net.error_code()
		close_socket(fd)
		return error('http: bind() failed (${code})')
	}
	if C.listen(fd, backlog) != 0 {
		code := net.error_code()
		close_socket(fd)
		return error('http: listen() failed (${code})')
	}
	return fd
}

fn set_reuse_addr(fd int) {
	one := i32(1)
	C.setsockopt(fd, C.SOL_SOCKET, C.SO_REUSEADDR, voidptr(&one), sizeof(one))
}

fn set_accept_timeout(fd int, ms int) {
	if ms <= 0 {
		return
	}
	$if windows {
		value := u32(ms)
		C.setsockopt(fd, C.SOL_SOCKET, C.SO_RCVTIMEO, voidptr(&value), sizeof(value))
	} $else {
		tv := C.timeval{
			tv_sec:  u64(ms / 1000)
			tv_usec: u64((ms % 1000) * 1000)
		}
		C.setsockopt(fd, C.SOL_SOCKET, C.SO_RCVTIMEO, voidptr(&tv), sizeof(tv))
	}
}

fn accept_socket(fd int) int {
	mut addr := net.Addr{}
	mut addrlen := u32(sizeof(net.Addr))
	return C.accept(fd, &addr, &addrlen)
}

fn peer_string(fd int) string {
	return net.addr_from_socket_handle(fd).str()
}

fn recv_some(fd int, mut buf []u8) int {
	if buf.len == 0 {
		return 0
	}
	return C.recv(fd, voidptr(buf.data), usize(buf.len), 0)
}

fn send_all(fd int, data []u8) ! {
	mut offset := 0
	for offset < data.len {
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
	C.shutdown(fd, 2)
}

fn close_socket(fd int) {
	if fd < 0 {
		return
	}
	$if windows {
		C.closesocket(fd)
	} $else {
		C.close(fd)
	}
}
