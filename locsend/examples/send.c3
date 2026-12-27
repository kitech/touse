module locsend_send;
import locsend;
import std::io;
import std::os;

fn void main(String[] args)
{
	if (args.len < 3)
	{
		io::printn("Usage: locsend_send <target-ip[:port]> <file-path> [pin]");
		return;
	}
	String target = args[1];
	String file_path = args[2];
	String pin = args.len > 3 ? args[3] : "";
	bool has_pin = pin.len > 0;

	String host = target;
	int port = locsend::DEFAULT_PORT;
	if (try idx = target.index_of_char(':'))
	{
		host = target[:(usz)idx];
		port = (int)(target[(usz)idx + 1..].to_long() ?? locsend::DEFAULT_PORT);
	}

	locsend::Config cfg = locsend::default_config();
	cfg.alias_name = "c3-send";
	cfg.https = true;
	locsend::Runtime rt;
	rt.init(cfg);
	rt.self_info = rt.build_self_info("local-send-ephemeral");

	String base = locsend::make_base_url("https", host, port, tmem);
	if (catch err = locsend::client_send_file(base, &rt.self_info, file_path, pin, has_pin))
	{
		io::printn("[send] failed");
		return;
	}
}
