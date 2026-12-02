module pushc;

import std::core::mem;

fn void test_version() @test
{
	String ver = version();
	defer if (ver.ptr != null) mem::free(ver.ptr);
	assert(ver.len > 0);
}

fn void test_curl_check() @test
{
	CurlInfo? ci = curl_check();
	if (catch err = ci)
	{
		assert(false, "curl_check failed");
	}
	defer if (ci.runtime_version.ptr != null) mem::free(ci.runtime_version.ptr);
	assert(ci.runtime_version.len > 0);
	assert(ci.runtime_version_num > 0);
}

fn void test_b64url_roundtrip() @test
{
	char[] raw = { (char)0xfb, (char)0xff, 0x00, 0x10, 0x41 };
	String? enc = b64url_encode(raw);
	if (catch err = enc) { assert(false, "b64 encode failed"); }
	defer if (enc.ptr != null) mem::free(enc.ptr);
	assert(enc == "-_8AEEE");

	char[]? dec = b64url_decode(enc);
	if (catch err = dec) { assert(false, "b64 decode failed"); }
	defer mem::free(dec.ptr);
	assert(dec.len == raw.len);
	assert(dec[0] == raw[0]);
	assert(dec[4] == raw[4]);

	char[]? dec2 = b64url_decode("-_8AEEE=");
	if (catch err = dec2) { assert(false, "b64 decode padding failed"); }
	defer mem::free(dec2.ptr);
	assert(dec2.len == raw.len);
}

fn void test_keygen_and_vapid() @test
{
	SubKeys? sub = generate_sub_keys();
	if (catch err = sub) { assert(false, "sub keygen failed"); }
	VapidKeys? vapid = generate_vapid_keys();
	if (catch err = vapid) { assert(false, "vapid keygen failed"); }

	String? p256dh = b64url_encode(sub.p256dh_public[..]);
	String? auth = b64url_encode(sub.auth[..]);
	if (catch err = p256dh) { assert(false, "p256dh encode failed"); }
	if (catch err = auth) { assert(false, "auth encode failed"); }
	defer if (p256dh.ptr != null) mem::free(p256dh.ptr);
	defer if (auth.ptr != null) mem::free(auth.ptr);
	assert(p256dh.len > 80);
	assert(auth.len > 20);

	String? pubk = vapid.public_b64url();
	if (catch err = pubk) { assert(false, "vapid pub failed"); }
	defer if (pubk.ptr != null) mem::free(pubk.ptr);
	assert(pubk.len > 80);

	String ck;
	String? auth_hdr = vapid.build_auth("https://updates.push.services.mozilla.com/wpush/v2/token", "mailto:test@example.com", 1735689600, &ck);
	if (catch err = auth_hdr) { assert(false, "vapid auth failed"); }
	defer if (auth_hdr.ptr != null) mem::free(auth_hdr.ptr);
	defer if (ck.ptr != null) mem::free(ck.ptr);
	assert(auth_hdr.starts_with("vapid t="));
	assert(auth_hdr.contains(", k="));
	assert(ck.starts_with("p256ecdsa="));
}

fn void test_err_limit() @test
{
	String s = errstr(11);
	defer mem::free(s.ptr);
	assert(s == "queue limit");
	assert((int)MsgType.ERROR == 5);
}

fn void test_ws_guards() @test
{
	Ws ws;
	ws.handle = null;
	bool failed;

	failed = false;
	if (catch err = ws.hello("")) failed = true;
	assert(failed);

	failed = false;
	if (catch err = ws.register("c1")) failed = true;
	assert(failed);

	failed = false;
	if (catch err = ws.register_ex("c1", 1000)) failed = true;
	assert(failed);

	failed = false;
	if (catch err = ws.unregister("c1")) failed = true;
	assert(failed);

	failed = false;
	if (catch err = ws.unregister_ex("c1", 1000)) failed = true;
	assert(failed);

	failed = false;
	if (catch err = ws.recv(1)) failed = true;
	assert(failed);

	assert(!ws.uaid_changed());
	assert(ws.uaid().len == 0);
}

fn void test_encrypt_decrypt_roundtrip() @test
{
	SubKeys? sub = generate_sub_keys();
	if (catch err = sub) { assert(false, "sub keygen failed"); }

	String? p256dh = b64url_encode(sub.p256dh_public[..]);
	String? auth = b64url_encode(sub.auth[..]);
	if (catch err = p256dh) { assert(false, "p256dh encode failed"); }
	if (catch err = auth) { assert(false, "auth encode failed"); }
	defer if (p256dh.ptr != null) mem::free(p256dh.ptr);
	defer if (auth.ptr != null) mem::free(auth.ptr);

	char[] plain = "hello webpush";
	char[]? cipher = webpush_encrypt(p256dh, auth, plain);
	if (catch err = cipher) { assert(false, "encrypt failed"); }
	defer mem::free(cipher.ptr);
	assert(cipher.len > plain.len);

	char[]? plain2 = sub.decrypt(cipher);
	if (catch err = plain2) { assert(false, "decrypt failed"); }
	defer mem::free(plain2.ptr);
	assert(plain2.len == plain.len);
	for (usz i = 0; i < plain.len; i++)
	{
		assert(plain2[i] == plain[i]);
	}
}
