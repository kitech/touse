module locsend;

import std::core::mem;
import std::io;
import std::net;
import std::net::tcp;
import std::net::os;
import libc;

extern fn CInt setsockopt_int(NativeSocket socket, CInt level, CInt optname, void* optval, Socklen_t optlen) @cname("setsockopt");
extern fn sz c_sendto(NativeSocket sockfd, void* buf, usz len, CInt flags, void* dest_addr, Socklen_t addrlen) @cname("sendto");
extern fn sz c_recvfrom(NativeSocket sockfd, void* buf, usz len, CInt flags, void* src_addr, Socklen_t* addrlen) @cname("recvfrom");

const CInt IPPROTO_IP_L = 0;
const CInt IP_ADD_MEMBERSHIP_L = 35;
const CInt IP_MULTICAST_TTL_L = 33;
const CInt IP_MULTICAST_LOOP_L = 34;

struct IpMreq
{
	uint imr_multiaddr;
	uint imr_interface;
}

struct SockaddrIn
{
	ushort sin_family;
	ushort sin_port;
	uint sin_addr;
	char[8] sin_zero;
}

fn uint ipv4_u32_be(String ip)
{
	InetAddress? addr = net::ipv4_from_str(ip);
	if (catch addr) return 0;
	return ((uint)addr.ipv4.a << 24) | ((uint)addr.ipv4.b << 16) | ((uint)addr.ipv4.c << 8) | (uint)addr.ipv4.d;
}

fn uint htonl_u32(uint x)
{
	$if env::BIG_ENDIAN:
		return x;
	$else
		return ((x & 0x000000FFU) << 24) | ((x & 0x0000FF00U) << 8) | ((x & 0x00FF0000U) >> 8) | ((x & 0xFF000000U) >> 24);
	$endif
}

fn ushort htons_u16(ushort x)
{
	$if env::BIG_ENDIAN:
		return x;
	$else
		return (ushort)((x << 8) | (x >> 8));
	$endif
}

fn void? udp_join_multicast(Socket* sock, String group_ip, String iface_ip = "0.0.0.0")
{
	IpMreq mreq;
	mreq.imr_multiaddr = htonl_u32(ipv4_u32_be(group_ip));
	mreq.imr_interface = htonl_u32(ipv4_u32_be(iface_ip));
	if (setsockopt_int(sock.sock, IPPROTO_IP_L, IP_ADD_MEMBERSHIP_L, &mreq, (Socklen_t)@sizeof(mreq)) != 0)
	{
		return os::socket_error()~;
	}
}

fn void? udp_set_multicast_ttl(Socket* sock, int ttl)
{
	CInt value = (CInt)ttl;
	if (setsockopt_int(sock.sock, IPPROTO_IP_L, IP_MULTICAST_TTL_L, &value, (Socklen_t)@sizeof(value)) != 0)
	{
		return os::socket_error()~;
	}
}

fn void? udp_set_multicast_loop(Socket* sock, bool enabled)
{
	CInt value = (CInt)(enabled ? 1 : 0);
	if (setsockopt_int(sock.sock, IPPROTO_IP_L, IP_MULTICAST_LOOP_L, &value, (Socklen_t)@sizeof(value)) != 0)
	{
		return os::socket_error()~;
	}
}

fn Socket? udp_bind(String host, ushort port)
{
	NativeSocket fd = os::socket(os::AF_INET, os::SOCK_DGRAM, (AIProtocol)0);
	if (!fd.is_valid()) return os::socket_error()~;
	CInt yes = 1;
	(void)setsockopt_int(fd, os::SOL_SOCKET, os::SO_REUSEADDR, &yes, (Socklen_t)@sizeof(yes));
	$if env::LINUX:
		(void)setsockopt_int(fd, os::SOL_SOCKET, os::SO_REUSEPORT, &yes, (Socklen_t)@sizeof(yes));
	$endif
	SockaddrIn sa;
	sa.sin_family = (ushort)os::AF_INET;
	sa.sin_port = htons_u16(port);
	sa.sin_addr = htonl_u32(ipv4_u32_be(host));
	if (os::bind(fd, (SockAddrPtr)&sa, (Socklen_t)@sizeof(sa)) != 0)
	{
		NativeSocket tmp = fd;
		(void)tmp.close();
		return os::socket_error()~;
	}
	Socket s;
	s.sock = fd;
	s.addrlen = (Socklen_t)@sizeof(sa);
	mem::copy(&s.addr_storage, &sa, @sizeof(sa));
	return s;
}

fn void? udp_send_to(Socket* sock, String ip, ushort port, char[] data)
{
	SockaddrIn sa;
	sa.sin_family = (ushort)os::AF_INET;
	sa.sin_port = htons_u16(port);
	sa.sin_addr = htonl_u32(ipv4_u32_be(ip));
	sz n = c_sendto(sock.sock, data.ptr, data.len, 0, &sa, (Socklen_t)@sizeof(sa));
	if (n < 0) return os::socket_error()~;
}

fn usz? udp_recv_from(Socket* sock, char[] buf, String* out_ip, ushort* out_port)
{
	SockaddrIn sa;
	Socklen_t sl = (Socklen_t)@sizeof(sa);
	sz n = c_recvfrom(sock.sock, buf.ptr, buf.len, 0, &sa, &sl);
	if (n < 0) return os::socket_error()~;
	uint host_ip = htonl_u32(sa.sin_addr);
	@stack_mem(32; Allocator smem)
	{
		DString ds = dstring::new_with_capacity(smem, 16);
		ds.appendf("%d.%d.%d.%d",
			(int)((host_ip >> 24) & 0xFF),
			(int)((host_ip >> 16) & 0xFF),
			(int)((host_ip >> 8) & 0xFF),
			(int)(host_ip & 0xFF));
		*out_ip = ds.str_view().copy(LOCSEND_ALLOC);
	};
	*out_port = htons_u16(sa.sin_port);
	return (usz)n;
}

struct Conn
{
	bool is_tls;
	Socket sock;
	OsslSsl* ssl;
}

fn void Conn.close(&self)
{
	if (self.is_tls && self.ssl != null)
	{
		(void)ssl_shutdown(self.ssl);
		ssl_free(self.ssl);
		self.ssl = null;
	}
	(void)self.sock.close();
}

fn sz? Conn.read(&self, char[] buf)
{
	if (self.is_tls && self.ssl != null)
	{
		OssInt n = ssl_read(self.ssl, buf.ptr, (OssInt)buf.len);
		if (n <= 0) return IO_ERROR~;
		return (sz)n;
	}
	usz n = (usz)self.sock.read(buf)!;
	return (sz)n;
}

fn void? Conn.write_all(&self, char[] data)
{
	usz off = 0;
	while (off < data.len)
	{
		if (self.is_tls && self.ssl != null)
		{
			OssInt n = ssl_write(self.ssl, data.ptr + off, (OssInt)(data.len - off));
			if (n <= 0) return IO_ERROR~;
			off += (usz)n;
		}
		else
		{
			usz n = (usz)self.sock.write(data[off..])!;
			if (n == 0) return IO_ERROR~;
			off += n;
		}
	}
}

fn usz? find_header_end(char[] data)
{
	if (data.len < 4) return NOT_FOUND~;
	for (usz i = 0; i + 3 < data.len; i++)
	{
		if (data[i] == '\r' && data[i + 1] == '\n' && data[i + 2] == '\r' && data[i + 3] == '\n')
		{
			return i;
		}
	}
	return NOT_FOUND~;
}

fn long parse_content_length(String headers)
{
	usz pos = 0;
	while (pos <= headers.len)
	{
		usz line_end = headers.len;
		if (try nl = headers[pos..].index_of("\r\n"))
		{
			line_end = pos + (usz)nl;
		}
		if (line_end > headers.len) line_end = headers.len;
		if (pos > line_end) break;
		String line = headers[pos:line_end - pos];
		String lower = line.to_lower_copy(LOCSEND_ALLOC);
		defer libc::free(lower.ptr);
		if (lower.starts_with("content-length:"))
		{
			String v = line["content-length:".len..].trim();
			return v.to_long() ?? -1;
		}
		if (line_end >= headers.len) break;
		pos = line_end + 2;
	}
	return -1;
}

fn char[]? Conn.read_http_message(&self, Allocator allocator = LOCSEND_ALLOC)
{
	usz cap = MAX_HEADER_BYTES + MAX_JSON_BYTES;
	char* buf = (char*)libc::malloc((sz)cap);
	usz len = 0;
	usz header_end = 0;
	bool got_header = false;
	long need = 0;
	while (true)
	{
		if (len == cap)
		{
			usz newcap = cap * 2;
			if (!got_header && newcap > MAX_HEADER_BYTES) newcap = MAX_HEADER_BYTES;
			if (newcap <= cap)
			{
				libc::free(buf);
				return TOO_MANY~;
			}
			char* nb = (char*)libc::realloc(buf, (sz)newcap);
			buf = nb;
			cap = newcap;
		}
		usz remain = cap - len;
		usz chunk = remain > 16384 ? 16384 : remain;
		sz n = self.read(buf[len:chunk]) ?? -1;
		if (n <= 0) break;
		len += (usz)n;
		if (!got_header)
		{
			usz? he = find_header_end(buf[:len]);
			if (try he)
			{
				header_end = he;
				got_header = true;
				String head = (String)buf[:header_end];
				need = parse_content_length(head);
				if (need < 0) need = 0;
				if ((ulong)need > MAX_BODY_BYTES)
				{
					libc::free(buf);
					return TOO_MANY~;
				}
				usz total = header_end + 4 + (usz)need;
				if (total > cap)
				{
					char* nb = (char*)libc::realloc(buf, (sz)total);
					buf = nb;
					cap = total;
				}
				if (len >= total) return buf[:total];
			}
			else if (len >= MAX_HEADER_BYTES)
			{
				libc::free(buf);
				return TOO_MANY~;
			}
		}
		else
		{
			usz total = header_end + 4 + (usz)need;
			if (len >= total) return buf[:total];
		}
	}
	if (got_header)
	{
		usz total = header_end + 4 + (usz)(need < 0 ? 0 : need);
		if (total > len) total = len;
		return buf[:total];
	}
	libc::free(buf);
	return PROTO_ERROR~;
}
