module anget

import os
import sync
import vcp.json

// EngineConfig is the server-side anget configuration (config.json).
pub struct EngineConfig {
pub mut:
	backend          string = 'libcurl'
	download_dir     string
	max_concurrent   int = 2
	global_max_speed i64
	user_agent       string = 'anget/0.1'
	proxy            string
	connect_timeout  int = 30
	allow_cors       bool
	ui_poll_default  int = 1000
	aria2_path       string = 'aria2c'
	split            int = 5
	max_connection_per_server int = 1
	min_split_size   string = '20M'
	block_private_hosts bool
	max_tasks        int = 1000
	max_urls         int = 16
	discard_partial  bool
	auto_retry       bool
	retry_max        int = 3
	retry_wait       int = 5
	ytdlp_path          string = 'yt-dlp'
	ytdlp_format        string = 'bv*+ba/b'
	ytdlp_extra_args    string
	ytdlp_cookies       string
	ytdlp_playlist      bool
	ytdlp_external      string
	ytdlp_external_args string = '-x16 -s16 -k1M'
}

// ConfigPatchResult reports what a config update changed.
pub struct ConfigPatchResult {
pub mut:
	config           EngineConfig
	applied          []string
	restart_required []string
}

// ConfigStore owns the configuration behind one mutex.
pub struct ConfigStore {
pub mut:
	path string
mut:
	mu  &sync.Mutex = unsafe { nil }
	cfg EngineConfig
}

pub fn new_config_store(dir string) &ConfigStore {
	return &ConfigStore{
		path: os.join_path(dir, 'config.json')
		mu:   sync.new_mutex()
	}
}

pub fn (c &ConfigStore) get() EngineConfig {
	c.mu.lock()
	defer {
		c.mu.unlock()
	}
	return c.cfg
}

pub fn (c &ConfigStore) load() ! {
	if !os.exists(c.path) {
		return
	}
	text := os.read_file(c.path)!
	cfg := json.decode[EngineConfig](text) or { return error('config.json: ${err}') }
	c.mu.lock()
	// 旧配置可能缺少新字段：先取默认值，再用非空/非零值覆盖，避免被零值冲掉。
	mut next := EngineConfig{}
	if cfg.backend != '' {
		next.backend = cfg.backend
	}
	next.download_dir = cfg.download_dir
	if cfg.max_concurrent > 0 {
		next.max_concurrent = cfg.max_concurrent
	}
	next.global_max_speed = cfg.global_max_speed
	if cfg.user_agent != '' {
		next.user_agent = cfg.user_agent
	}
	next.proxy = cfg.proxy
	if cfg.connect_timeout > 0 {
		next.connect_timeout = cfg.connect_timeout
	}
	next.allow_cors = cfg.allow_cors
	if cfg.ui_poll_default > 0 {
		next.ui_poll_default = cfg.ui_poll_default
	}
	if cfg.aria2_path != '' {
		next.aria2_path = cfg.aria2_path
	}
	if cfg.split > 0 {
		next.split = cfg.split
	}
	if cfg.max_connection_per_server > 0 {
		next.max_connection_per_server = cfg.max_connection_per_server
	}
	if cfg.min_split_size != '' {
		next.min_split_size = cfg.min_split_size
	}
	next.block_private_hosts = cfg.block_private_hosts
	if cfg.max_tasks > 0 {
		next.max_tasks = cfg.max_tasks
	}
	if cfg.max_urls > 0 {
		next.max_urls = cfg.max_urls
	}
	next.discard_partial = cfg.discard_partial
	next.auto_retry = cfg.auto_retry
	if cfg.retry_max > 0 {
		next.retry_max = cfg.retry_max
	}
	if cfg.retry_wait > 0 {
		next.retry_wait = cfg.retry_wait
	}
	if cfg.ytdlp_path != '' {
		next.ytdlp_path = cfg.ytdlp_path
	}
	if cfg.ytdlp_format != '' {
		next.ytdlp_format = cfg.ytdlp_format
	}
	next.ytdlp_extra_args = cfg.ytdlp_extra_args
	next.ytdlp_cookies = cfg.ytdlp_cookies
	next.ytdlp_playlist = cfg.ytdlp_playlist
	next.ytdlp_external = cfg.ytdlp_external
	if cfg.ytdlp_external_args != '' {
		next.ytdlp_external_args = cfg.ytdlp_external_args
	}
	if next.max_concurrent < 1 {
		next.max_concurrent = 1
	}
	if next.max_concurrent > 16 {
		next.max_concurrent = 16
	}
	c.cfg = next
	c.mu.unlock()
}

pub fn (c &ConfigStore) save() ! {
	c.mu.lock()
	text := json.encode(c.cfg)
	c.mu.unlock()
	tmp := c.path + '.tmp'
	mut f := os.create(tmp)!
	f.write_string(text)!
	f.flush()
	C.fsync(f.fd)
	f.close()
	os.mv(tmp, c.path)!
}

// update applies a form-encoded patch. Unknown keys are reported as failures
// by the caller through the returned applied list.
pub fn (c &ConfigStore) update(patch map[string][]string) ConfigPatchResult {
	mut result := ConfigPatchResult{}
	c.mu.lock()
	mut next := c.cfg
	for key, values in patch {
		value := if values.len > 0 { values[0] } else { '' }
		match key {
			'backend' {
				if value in ['libcurl', 'aria2'] {
					next.backend = value
					result.restart_required << key
				}
			}
			'download_dir' {
				if value != '' {
					next.download_dir = value
					result.applied << key
				}
			}
			'max_concurrent' {
				n := value.int()
				if n >= 1 && n <= 16 {
					next.max_concurrent = n
					result.applied << key
				}
			}
			'global_max_speed' {
				next.global_max_speed = parse_size(value)
				result.applied << key
			}
			'user_agent' {
				next.user_agent = value
				result.applied << key
			}
			'proxy' {
				next.proxy = value
				result.applied << key
			}
			'connect_timeout' {
				n := value.int()
				if n > 0 {
					next.connect_timeout = n
					result.applied << key
				}
			}
			'allow_cors' {
				next.allow_cors = value in ['1', 'true', 'yes', 'on']
				result.applied << key
			}
			'ui_poll_default' {
				n := value.int()
				if n >= 250 {
					next.ui_poll_default = n
					result.applied << key
				}
			}
			'aria2_path' {
				if value != '' {
					next.aria2_path = value
					result.restart_required << key
				}
			}
			'split' {
				n := value.int()
				if n >= 1 {
					next.split = n
					result.applied << key
				}
			}
			'max_connection_per_server' {
				n := value.int()
				if n >= 1 && n <= 16 {
					next.max_connection_per_server = n
					result.applied << key
				}
			}
			'min_split_size' {
				if value != '' {
					next.min_split_size = value
					result.applied << key
				}
			}
			'block_private_hosts' {
				next.block_private_hosts = value in ['1', 'true', 'yes', 'on']
				result.applied << key
			}
			'max_tasks' {
				n := value.int()
				if n >= 1 {
					next.max_tasks = n
					result.applied << key
				}
			}
			'max_urls' {
				n := value.int()
				if n >= 1 {
					next.max_urls = n
					result.applied << key
				}
			}
			'discard_partial' {
				next.discard_partial = value in ['1', 'true', 'yes', 'on']
				result.applied << key
			}
			'auto_retry' {
				next.auto_retry = value in ['1', 'true', 'yes', 'on']
				result.applied << key
			}
			'retry_max' {
				n := value.int()
				if n >= 1 {
					next.retry_max = n
					result.applied << key
				}
			}
			'retry_wait' {
				n := value.int()
				if n >= 0 {
					next.retry_wait = n
					result.applied << key
				}
			}
			'ytdlp_path' {
				if value != '' {
					next.ytdlp_path = value
					result.applied << key
				}
			}
			'ytdlp_format' {
				next.ytdlp_format = value
				result.applied << key
			}
			'ytdlp_extra_args' {
				next.ytdlp_extra_args = value
				result.applied << key
			}
			'ytdlp_cookies' {
				next.ytdlp_cookies = value
				result.applied << key
			}
			'ytdlp_playlist' {
				next.ytdlp_playlist = value in ['1', 'true', 'yes', 'on']
				result.applied << key
			}
			'ytdlp_external' {
				next.ytdlp_external = value
				result.applied << key
			}
			'ytdlp_external_args' {
				next.ytdlp_external_args = value
				result.applied << key
			}
			else {}
		}
	}
	c.cfg = next
	c.mu.unlock()
	result.config = next
	c.save() or {}
	return result
}

// parse_size parses "123", "10K", "5M", "1G" into bytes.
pub fn parse_size(s string) i64 {
	t := s.trim_space()
	if t == '' {
		return 0
	}
	last := t[t.len - 1]
	mult := i64(1)
	num := t
	if last in [`k`, `K`] {
		mult = 1024
		num = t[..t.len - 1]
	} else if last in [`m`, `M`] {
		mult = 1024 * 1024
		num = t[..t.len - 1]
	} else if last in [`g`, `G`] {
		mult = 1024 * 1024 * 1024
		num = t[..t.len - 1]
	}
	base := num.i64()
	if base < 0 {
		return 0
	}
	return base * mult
}
