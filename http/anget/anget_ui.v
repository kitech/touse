module anget

import os
import sync
import vcp.json

// UiStore persists page settings server-side so they survive browsers,
// origins and disabled localStorage.
pub struct UiStore {
pub mut:
	path string
mut:
	mu   &sync.Mutex = unsafe { nil }
	text string
}

pub fn new_ui_store(dir string) &UiStore {
	return &UiStore{
		path: os.join_path(dir, 'ui.json')
		mu:   sync.new_mutex()
	}
}

pub fn (u &UiStore) load() {
	if !os.exists(u.path) {
		return
	}
	text := os.read_file(u.path) or { return }
	u.mu.lock()
	u.text = text
	u.mu.unlock()
}

pub fn (u &UiStore) get() string {
	u.mu.lock()
	defer {
		u.mu.unlock()
	}
	return u.text.clone()
}

pub fn (u &UiStore) set(text string) ! {
	u.mu.lock()
	u.text = text
	u.mu.unlock()
	tmp := u.path + '.tmp'
	os.write_file(tmp, text)!
	os.mv(tmp, u.path)!
}

struct UiEntry {
	key   string
	value string
}

// json_entries flattens a JSON object into key/raw-value pairs.
fn json_entries(jo &json.JSON) []UiEntry {
	mut out := []UiEntry{}
	mut ch := jo.child()
	for ch != unsafe { nil } {
		out << UiEntry{
			key:   unsafe { cstring_to_vstring(ch.string()) }
			value: ch.json_str()
		}
		ch = ch.next()
	}
	return out
}

// merge applies a JSON patch to the stored object: existing keys are replaced,
// a null value removes the key (same semantics as qBittorrent clientdata).
pub fn (u &UiStore) merge(patch_text string) !string {
	patch := json.parse(patch_text) or { return error('invalid json: ${err}') }
	if !patch.isObject() {
		return error('ui settings must be a JSON object')
	}
	u.mu.lock()
	old_text := u.text.clone()
	u.mu.unlock()
	mut entries := map[string]string{}
	if old_text != '' {
		if old := json.parse(old_text) {
			if old.isObject() {
				for e in json_entries(old) {
					entries[e.key] = e.value
				}
			}
		}
	}
	for e in json_entries(patch) {
		if e.value == 'null' {
			entries.delete(e.key)
		} else {
			entries[e.key] = e.value
		}
	}
	mut keys := entries.keys()
	keys.sort()
	mut parts := []string{}
	for k in keys {
		parts << json.encode(k) + ':' + entries[k]
	}
	merged := '{' + parts.join(',') + '}'
	u.set(merged)!
	return merged
}
