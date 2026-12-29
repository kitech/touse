module locsend_test;
import locsend;
import std::core::test;
import std::core::mem;

fn void test_device_json_roundtrip() @test
{
	locsend::DeviceInfo info = {
		.alias_name = "test",
		.version = "2.1",
		.device_type = locsend::DeviceType.DESKTOP,
		.fingerprint = "abc123",
		.port = 53317,
		.protocol = locsend::PROTOCOL_HTTPS,
		.download = false,
	};
	String json = locsend::device_info_to_json(&info, mem);
	defer free(json.ptr);
	locsend::DeviceInfo? parsed = locsend::device_info_from_json(json, mem);
	test::eq(@ok(parsed), true);
	locsend::DeviceInfo p = parsed!!;
	defer
	{
		free(p.alias_name.ptr);
		free(p.version.ptr);
		if (p.has_device_model) free(p.device_model.ptr);
		free(p.fingerprint.ptr);
		free(p.protocol.ptr);
	}
	test::eq(p.alias_name, "test");
	test::eq(p.fingerprint, "abc123");
	test::eq(p.port, 53317);
	test::eq(p.protocol, "https");
}

fn void test_sanitize_filename() @test
{
	String s = locsend::sanitize_filename("../a/b:c?.txt", mem);
	defer free(s.ptr);
	test::eq(s.len > 0, true);
	test::eq(s.contains("/"), false);
}
