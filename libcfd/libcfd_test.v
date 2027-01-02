module libcfd

fn test_version_and_last_error() {
	v := version()
	assert v.len > 0
	_ = last_error()
}

fn test_constants() {
	assert int(Code.ok) == 0
	assert int(Code.err) == -1
	assert int(Code.einval) == -2
	assert int(Code.epanic) == -3
	assert int(Transport.auto) == 0
	assert int(Transport.quic) == 1
	assert int(Transport.h2) == 2
	assert int(TunnelKind.quick) == 1
	assert int(TunnelKind.named) == 2
	assert int(SocketKind.tcp) == 0
	assert int(SocketKind.udp) == 1
}

fn test_websocket_accept_rfc6455() {
	accept := websocket_accept('dGhlIHNhbXBsZSBub25jZQ==') or {
		assert false, err.msg()
		return
	}
	assert accept == 's3pPLMBiTxaQ9kYGzzhZRbK+xOo='
}

fn test_websocket_accept_empty_key() {
	// invalid/empty key should return an error (or library-specific result), but must not crash.
	websocket_accept('') or {
		assert err.msg().len > 0
		return
	}
	// If library accepts empty key, that's also acceptable as long as no crash.
	assert true
}

fn test_tunnel_named_from_file_error() {
	Tunnel.named_from_file('/no/such/libcfd-credentials.json') or {
		assert err.msg().len > 0
		return
	}
	assert false, 'expected error'
}

fn test_tunnel_named_from_token_error() {
	Tunnel.named_from_token('not-a-valid-token') or {
		assert err.msg().len > 0
		return
	}
	assert false, 'expected error'
}

fn test_tunnel_from_json_error() {
	Tunnel.from_json('{bad json') or {
		assert err.msg().len > 0
		return
	}
	assert false, 'expected error'
}

fn test_stop_token_lifecycle() {
	mut stop := StopToken.new() or {
		assert false, err.msg()
		return
	}
	stop.fire()
	stop.fire()
	stop.free()
	stop.free()
}

fn test_connector_default_lifecycle() {
	mut conn := Connector.new(EdgeOptions{}) or {
		assert false, err.msg()
		return
	}
	conn.free()
	conn.free()
}

fn dummy_http_handler(_req &HttpRequest, mut resp HttpResponder, _userdata voidptr) {
	resp.respond_bytes(200, [], 'ok'.bytes())
}

fn test_origin_lifecycle() {
	mut origin := Origin.new_http(dummy_http_handler, unsafe { nil }) or {
		assert false, err.msg()
		return
	}
	origin.set_websocket(unsafe { nil }, unsafe { nil }) or {
		assert false, err.msg()
		return
	}
	origin.set_tcp(unsafe { nil }, unsafe { nil }) or {
		assert false, err.msg()
		return
	}
	origin.free()
	origin.free()
}

fn test_tunnel_invalid_json_shape() {
	// syntactically valid JSON but wrong shape for libcfd Tunnel serde
	Tunnel.from_json('{"hello":"world"}') or {
		assert err.msg().len > 0
		return
	}
	assert false, 'expected error'
}
