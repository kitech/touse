module ntfyc

fn test_version_errstr() {
	assert version().len > 0
	assert errstr(.ok) == 'ok'
	assert errstr(.invalid) == 'invalid'
}

fn test_parse_msg_json() ! {
	msg := parse_msg_json('{"id":"abc","time":1,"event":"message","topic":"t","message":"hi","tags":["a","b"],"priority":4}')!
	assert msg.id == 'abc'
	assert msg.event == 'message'
	assert msg.topic == 't'
	assert msg.message == 'hi'
	assert msg.tags == 'a,b'
	assert msg.priority == 4
	assert msg.time == 1
}

fn test_parse_msg_json_bad() {
	if _ := parse_msg_json('{bad json}') {
		assert false
	} else {
		assert err.msg().len > 0
	}
}

fn test_proxy_fields() {
	sub := SubRequest{
		topic: 't'
		proxy: 'http://127.0.0.1:3128'
	}
	assert sub.proxy == 'http://127.0.0.1:3128'

	preq := PublishRequest{
		topic: 't'
		proxy: 'socks5://127.0.0.1:1080'
	}
	assert preq.proxy == 'socks5://127.0.0.1:1080'

	plain := SubRequest{
		topic: 't'
	}
	assert plain.proxy == ''
}

fn stop_cb(m Message) int {
	return 1
}

fn test_subscribe_json_invalid() {
	if _ := subscribe_json(SubRequest{}, stop_cb) {
		assert false
	} else {
		assert err.msg().len > 0
	}
}
