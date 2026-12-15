module main

import os

fn new_local_fixture(name string) string {
	root := os.join_path(os.temp_dir(), 'zpkg_cacheso_${name}')
	os.rmdir_all(root) or {}
	os.mkdir_all(root) or {}
	return root
}

fn local_touch(path string, body string) {
	os.mkdir_all(os.dir(path)) or {}
	os.write_file(path, body) or {}
}

fn test_go_module_unescape() {
	assert go_module_unescape('github.com/!burnt!sushi/toml') == 'github.com/BurntSushi/toml'
	assert go_module_unescape('gopkg.in/yaml.v3') == 'gopkg.in/yaml.v3'
	assert go_module_unescape('!azure/azure-sdk-for-go') == 'Azure/azure-sdk-for-go'
}

fn test_split_name_version() {
	n, v := split_name_version('foo-1.2.3') or { panic('split foo: $err') }
	assert n == 'foo'
	assert v == '1.2.3'
	n2, v2 := split_name_version('crossbeam-epoch-0.9.18') or { panic('split crossbeam: $err') }
	assert n2 == 'crossbeam-epoch'
	assert v2 == '0.9.18'
}

fn test_parse_wheel_filename() {
	n, v := parse_wheel_filename('compoundfiles-0.3-py3-none-any.whl') or { panic('$err') }
	assert n == 'compoundfiles'
	assert v == '0.3'
	n2, v2 := parse_wheel_filename('curl_cffi-0.15.0-cp310-abi3-manylinux.whl') or { panic('$err') }
	assert n2 == 'curl_cffi'
	assert v2 == '0.15.0'
}

fn test_pep503_name() {
	assert pep503_name('Foo_Bar.baz') == 'foo-bar-baz'
	assert pep503_name('zope.interface') == 'zope-interface'
}

fn test_parse_npm_key() {
	h := parse_npm_key('make-fetch-happen:request-cache:https://registry.npmjs.org/@aws-sdk/signature-v4-multi-region/-/signature-v4-multi-region-3.296.0.tgz', 'signature') or {
		panic('$err')
	}
	assert h.name == '@aws-sdk/signature-v4-multi-region'
	assert h.version == '3.296.0'
	h2 := parse_npm_key('make-fetch-happen:request-cache:https://registry.npmjs.org/rfdc/-/rfdc-1.4.1.tgz', 'rfdc') or {
		panic('$err')
	}
	assert h2.name == 'rfdc'
	assert h2.version == '1.4.1'
}

fn test_search_local_gopm_fixture() {
	root := new_local_fixture('gopm')
	defer {
		os.rmdir_all(root) or {}
	}
	local_touch('${root}/cache/download/github.com/!burnt!sushi/toml/@v/v1.3.2.info', '{"Version":"v1.3.2"}')
	local_touch('${root}/cache/download/github.com/!burnt!sushi/toml/@v/v1.2.0.info', '{"Version":"v1.2.0"}')
	local_touch('${root}/cache/download/gorm.io/gorm/@v/v1.25.9.info', '{}')
	r := search_local('gopm', 'burnt', 10, LocalSearchOptions{ roots: {'gopm': root} }) or {
		panic('$err')
	}
	assert r.items.len == 2
	assert r.items[0].name == 'github.com/BurntSushi/toml'
	assert r.items[0].version == 'v1.3.2'
	assert r.items[1].version == 'v1.2.0'
	r2 := search_local('gopm', 'burnt', 10, LocalSearchOptions{
		roots: {'gopm': root}
		latest: true
	}) or { panic('$err') }
	assert r2.items.len == 1
	assert r2.items[0].version == 'v1.3.2'
}

fn test_search_local_rspm_fixture() {
	root := new_local_fixture('rspm')
	defer {
		os.rmdir_all(root) or {}
	}
	local_touch('${root}/registry/cache/index.crates.io-abc/serde-1.0.210.crate', '')
	local_touch('${root}/registry/cache/index.crates.io-abc/serde_json-1.0.128.crate', '')
	r := search_local('rspm', 'serde', 10, LocalSearchOptions{ roots: {'rspm': root} }) or {
		panic('$err')
	}
	assert r.items.len == 2
	assert r.items[0].name == 'serde'
	assert r.items[0].version == '1.0.210'
}

fn test_search_local_jspm_fixture() {
	root := new_local_fixture('jspm')
	defer {
		os.rmdir_all(root) or {}
	}
	body := 'abc\t{"key":"make-fetch-happen:request-cache:https://registry.npmjs.org/rfdc/-/rfdc-1.4.1.tgz"}\ndef\t{"key":"make-fetch-happen:request-cache:https://registry.npmjs.org/youch/-/youch-3.3.4.tgz"}'
	local_touch('${root}/_cacache/index-v5/aa/bb/entry', body)
	r := search_local('jspm', 'rfdc', 10, LocalSearchOptions{ roots: {'jspm': root} }) or {
		panic('$err')
	}
	assert r.items.len == 1
	assert r.items[0].name == 'rfdc'
	assert r.items[0].version == '1.4.1'
}

fn test_search_local_pypi_fixture() {
	pip := new_local_fixture('pip')
	uv := new_local_fixture('uv')
	defer {
		os.rmdir_all(pip) or {}
		os.rmdir_all(uv) or {}
	}
	local_touch('${pip}/wheels/aa/bb/cc/hash/Foo_Bar-1.2.0-py3-none-any.whl', '')
	local_touch('${uv}/wheels-v7/index/hash/anyio/4.13.0-py3-none-any', '')
	local_touch('${uv}/wheels-v7/index/hash/anyio/4.13.0-py3-none-any.http', '')
	local_touch('${uv}/wheels-v7/index/hash/anyio/4.13.0-py3-none-any.lock', '')
	opts := LocalSearchOptions{ roots: {'pypi': pip, 'uv': uv} }
	r := search_local('pypi', 'anyio', 10, opts) or { panic('$err') }
	assert r.items.len == 1
	assert r.items[0].name == 'anyio'
	assert r.items[0].version == '4.13.0'
	r2 := search_local('pypi', 'foo_bar', 10, opts) or { panic('$err') }
	assert r2.items.len == 1
	assert r2.items[0].name == 'foo-bar'
}
