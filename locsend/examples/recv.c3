module locsend_recv;
import locsend;
import std::io;
import std::os;
import std::collections::object;

fn bool accept_all(locsend::Session* s, locsend::DeviceInfo* peer, std::collections::object::Object* files_obj, void* user_data)
{
	io::printfn("[recv] accept from %s (%s) files=%d bytes=%d",
		peer.alias_name, peer.fingerprint, (int)s.files.len(), (long)s.total_bytes);
	return true;
}

fn void main()
{
	locsend::Config cfg = locsend::default_config();
	cfg.alias_name = "c3-recv";
	cfg.save_dir = "downloads";
	cfg.https = true;
	cfg.auto_accept = false;

	locsend::Server server;
	server.init(cfg);
	server.set_accept_callback(&accept_all, null);
	if (catch err = server.prepare())
	{
		io::printn("[recv] prepare failed");
		return;
	}
	if (catch err = server.listen())
	{
		io::printn("[recv] listen failed");
		return;
	}
	defer (void)server.close();
	io::printn("[recv] ready (Ctrl+C to stop)");
	while (true)
	{
		if (catch err = server.accept_once())
		{
			// continue on transient errors
		}
	}
}
