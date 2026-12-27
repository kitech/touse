module locsend;

import std::core::mem;
import std::io;
import std::net;

struct Discovery
{
	Runtime* rt;
	bool running;
	Socket udp_sock;
}

fn void Discovery.init(&self, Runtime* rt)
{
	self.rt = rt;
	self.running = false;
}

fn void? Discovery.start(&self)
{
	self.udp_sock = udp_bind("0.0.0.0", (ushort)self.rt.config.port)!;
	self.udp_sock.set_reuseaddr(true)!;
	udp_join_multicast(&self.udp_sock, MULTICAST_GROUP, "0.0.0.0")!;
	udp_set_multicast_loop(&self.udp_sock, true)!;
	self.running = true;
}

fn void Discovery.close(&self)
{
	self.running = false;
	(void)self.udp_sock.close();
}

fn void? Discovery.announce(&self, bool announce = true)
{
	String body = make_multicast_body(&self.rt.self_info, announce, tmem);
	udp_send_to(&self.udp_sock, MULTICAST_GROUP, (ushort)self.rt.config.port, (char[])body)!;
}

fn void? Discovery.respond(&self, String ip, ushort port)
{
	String body = make_multicast_body(&self.rt.self_info, false, tmem);
	udp_send_to(&self.udp_sock, ip, port, (char[])body)!;
}

fn void Discovery.poll_once(&self, long timeout_ms = 500)
{
	Poll[1] polls;
	polls[0] = { .socket = self.udp_sock.sock, .events = net::PollSubscribe.ANY_READ };
	ulong? n = net::poll_ms(polls[..], timeout_ms);
	if (catch n) return;
	if (n == 0) return;
	if ((ushort)polls[0].revents & (ushort)net::PollEvent.READ == 0) return;

	char[64 * 1024] buf;
	String ip = "";
	ushort port = 0;
	usz? got = udp_recv_from(&self.udp_sock, buf[..], &ip, &port);
	if (catch got) return;
	String body = (String)buf[:got];
	MulticastMessage msg = parse_multicast_message(body, mem);
	if (!msg.valid) return;
	if (msg.info.fingerprint == self.rt.self_info.fingerprint) return;

	Peer p;
	p.info = msg.info;
	p.ip = ip;
	p.last_seen_ms = now_ms();
	self.rt.peers.set(msg.info.fingerprint.copy(mem), p);

	if (msg.announce)
	{
		// Best-effort UDP response + HTTP register fallback.
		(void)self.respond(ip, (ushort)msg.info.port);
		String base = make_base_url(msg.info.protocol, ip, msg.info.port, tmem);
		(void)client_register(base, &self.rt.self_info);
	}
}

fn void? Discovery.run_loop(&self)
{
	while (self.running)
	{
		self.poll_once(500);
	}
}
