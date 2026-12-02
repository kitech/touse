module ntfyc;

import std::core::mem;

fn void test_version_errstr() @test
{
	String ver = version();
	defer if (ver.ptr != null) mem::free(ver.ptr);
	assert(ver.len > 0);

	String ok = errstr(0);
	defer if (ok.ptr != null) mem::free(ok.ptr);
	assert(ok == "ok");
}

fn void test_parse_msg_json() @test
{
	Message? msg = parse_msg_json("{\"id\":\"abc\",\"time\":1,\"event\":\"message\",\"topic\":\"t\",\"message\":\"hi\",\"tags\":[\"a\",\"b\"],\"priority\":4}");
	if (catch err = msg) assert(false, "parse failed");
	defer msg.free();
	assert(msg.id == "abc");
	assert(msg.event == "message");
	assert(msg.topic == "t");
	assert(msg.message == "hi");
	assert(msg.tags == "a,b");
	assert(msg.priority == 4);
	assert(msg.time == 1);
}

fn void test_parse_msg_json_bad() @test
{
	Message? msg = parse_msg_json("{bad json}");
	if (catch err = msg)
	{
		return;
	}
	msg.free();
	assert(false, "expected parse error");
}

fn void test_proxy_fields() @test
{
	SubRequest sub = {
		.topic = "t",
		.proxy = "http://127.0.0.1:3128",
	};
	assert(sub.proxy == "http://127.0.0.1:3128");

	PublishRequest pub = {
		.topic = "t",
		.proxy = "socks5://127.0.0.1:1080",
	};
	assert(pub.proxy == "socks5://127.0.0.1:1080");
}

fn CInt stop_cb(Message* m)
{
	return 1;
}

fn void test_subscribe_json_invalid() @test
{
	SubRequest req;
	if (catch err = subscribe_json(req, &stop_cb))
	{
		return;
	}
	assert(false, "expected invalid argument error");
}
