module locsend_discover;
import locsend;
import std::io;
import std::core::mem;

fn void main()
{
	locsend::Config cfg = locsend::default_config();
	cfg.alias_name = "c3-discover";
	cfg.https = false; // discovery works either way
	locsend::Runtime rt;
	rt.init(cfg);
	rt.self_info = rt.build_self_info("local-test-fingerprint");

	locsend::Discovery d;
	d.init(&rt);
	if (catch err = d.start())
	{
		io::printn("[discover] failed to start udp discovery");
		return;
	}
	defer d.close();
	(void)d.announce(true);
	io::printn("[discover] listening for LocalSend announces (Ctrl+C to stop)...");
	while (true)
	{
		d.poll_once(1000);
		// Print known peers count (simple poll loop; peers stored in rt.peers)
		if (rt.peers.len() > 0)
		{
			io::printfn("[discover] known peers: %d", (int)rt.peers.len());
		}
	}
}
