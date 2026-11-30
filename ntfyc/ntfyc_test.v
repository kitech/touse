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
