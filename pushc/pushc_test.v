module pushc

fn test_b64url_roundtrip() ! {
	raw := [u8(0xfb), 0xff, 0x00, 0x10, 0x41]
	enc := b64url_encode(raw)!
	assert enc == '-_8AEEE'
	dec := b64url_decode(enc)!
	assert dec == raw

	dec2 := b64url_decode('-_8AEEE=')!
	assert dec2 == raw
}

fn test_keygen_and_vapid() ! {
	sub := generate_sub_keys()!
	p256dh := b64url_encode(sub.p256dh_public[..])!
	auth := b64url_encode(sub.auth[..])!
	assert p256dh.len > 80
	assert auth.len > 20

	vapid := generate_vapid_keys()!
	pubk := vapid.public_b64url()!
	assert pubk.len > 80

	auth_hdr, ck_hdr := vapid.build_auth('https://updates.push.services.mozilla.com/wpush/v2/token',
		'mailto:test@example.com', u64(1735689600))!
	assert auth_hdr.starts_with('vapid t=')
	assert auth_hdr.contains(', k=')
	assert ck_hdr.starts_with('p256ecdsa=')
}

fn test_encrypt_decrypt_roundtrip() ! {
	sub := generate_sub_keys()!
	p256dh := b64url_encode(sub.p256dh_public[..])!
	auth := b64url_encode(sub.auth[..])!
	plain := 'hello webpush'.bytes()
	cipher := webpush_encrypt(p256dh, auth, plain)!
	assert cipher.len > plain.len
	dec := sub.decrypt(cipher)!
	assert dec == plain
}

fn test_curl_check() ! {
	ci := curl_check()!
	assert ci.runtime_version.len > 0
	assert ci.runtime_version_num > 0
	_ = ci.meets_minimum
}

fn test_version_errstr() {
	assert version().len > 0
	assert errstr(.ok) == 'ok'
}
