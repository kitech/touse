module haddy

import sync
import time
import touse.http

struct RouteEntry {
	site_hosts []string
	match      Match
	handler    http.Handler
}

// RouteStore holds one listener's route table. The table is replaced as a
// whole on reload; in-flight requests keep using the table they started with.
pub struct RouteStore {
mut:
	mu      &sync.RwMutex = unsafe { nil }
	entries []RouteEntry
}

struct ListenerState {
mut:
	store  &RouteStore
	server &http.Server
	worker thread
	port   int
}

// Launcher owns every listener described by a Config plus the admin listener.
pub struct Launcher {
pub mut:
	config      Config
	config_path string
mut:
	listeners    map[string]&ListenerState
	admin_server &http.Server = unsafe { nil }
	admin_worker thread
	admin_on     bool
	mu           &sync.Mutex = unsafe { nil }
	apply_mu     &sync.Mutex = unsafe { nil }
}

// new_launcher creates a stopped launcher for cfg.
pub fn new_launcher(cfg Config, config_path string) &Launcher {
	return &Launcher{
		config:      cfg
		config_path: config_path
		listeners:   map[string]&ListenerState{}
		mu:          sync.new_mutex()
		apply_mu:    sync.new_mutex()
	}
}

// start validates the config, starts every listener and the admin API.
pub fn (mut l Launcher) start() ! {
	cfg := l.config
	cfg.validate()!
	for listen in listen_keys(&cfg) {
		if l.has_listener(listen) {
			continue
		}
		entries := build_entries(&cfg, listen)!
		l.start_listener(&cfg, listen, entries)!
	}
	l.start_admin()!
}

// run starts the launcher and blocks forever. Ctrl+C is handled by the
// process default.
pub fn (mut l Launcher) run() ! {
	l.start()!
	for {
		time.sleep(1 * time.second)
	}
}

// stop asks every listener and the admin server to exit.
pub fn (mut l Launcher) stop() {
	l.mu.lock()
	states := l.listeners.values()
	l.mu.unlock()
	for state in states {
		state.server.stop()
	}
	if l.admin_on && l.admin_server != unsafe { nil } {
		l.admin_server.stop()
	}
}

// wait joins every listener thread plus the admin thread.
pub fn (mut l Launcher) wait() {
	l.mu.lock()
	states := l.listeners.values()
	l.mu.unlock()
	for state in states {
		state.worker.wait()
	}
	if l.admin_on {
		l.admin_worker.wait()
	}
}

// port returns the bound port for a configured listen address. It differs
// from the configured port when the config used port 0.
pub fn (l &Launcher) port(listen string) !int {
	if state := l.listeners[listen] {
		return state.port
	}
	return error('no listener for ${listen}')
}

// listens returns the configured listen addresses in sorted order.
pub fn (l &Launcher) listens() []string {
	l.mu.lock()
	mut out := []string{}
	for key, _ in l.listeners {
		out << key
	}
	l.mu.unlock()
	out.sort()
	return out
}

// reload re-reads config_path and hot-swaps the running listeners.
pub fn (mut l Launcher) reload() ! {
	if l.config_path.trim_space() == '' {
		return error('no config path is associated with this launcher')
	}
	cfg := load_config(l.config_path)!
	l.apply(cfg)!
}

// apply validates cfg, swaps the route table of existing listeners, starts
// new listeners and stops removed ones. Existing listeners are never closed
// during a swap, so their bound ports stay the same.
pub fn (mut l Launcher) apply(cfg Config) ! {
	l.apply_mu.lock()
	defer {
		l.apply_mu.unlock()
	}
	cfg.validate()!
	new_keys := listen_keys(&cfg)
	old_keys := l.listens()
	for listen in new_keys {
		entries := build_entries(&cfg, listen)!
		if l.has_listener(listen) {
			l.mu.lock()
			state := l.listeners[listen]
			l.mu.unlock()
			state.store.replace(entries)
		} else {
			l.start_listener(&cfg, listen, entries)!
		}
	}
	for listen in old_keys {
		if listen in new_keys {
			continue
		}
		l.remove_listener(listen)
	}
	l.config = cfg
}

fn (l &Launcher) has_listener(listen string) bool {
	l.mu.lock()
	ok := listen in l.listeners
	l.mu.unlock()
	return ok
}

fn (mut l Launcher) start_listener(cfg &Config, listen string, entries []RouteEntry) ! {
	store := new_store(entries)
	host, port := parse_listen(listen)!
	mut server := http.new_server(http.Config{
		host:              host
		port:              port
		accept_timeout_ms: 20
	})
	server.mount('/', store.handler())
	server.listen()!
	bound := server.bound_port()!
	mut state := &ListenerState{
		store:  store
		server: server
		port:   bound
	}
	state.worker = spawn serve_listener(mut server)
	l.mu.lock()
	l.listeners[listen] = state
	l.mu.unlock()
}

fn (mut l Launcher) remove_listener(listen string) {
	l.mu.lock()
	state := l.listeners[listen] or { unsafe { nil } }
	l.listeners.delete(listen)
	l.mu.unlock()
	if state != unsafe { nil } {
		state.server.stop()
		state.worker.wait()
	}
}

fn serve_listener(mut server http.Server) {
	server.run() or {}
}

fn new_store(entries []RouteEntry) &RouteStore {
	return &RouteStore{
		mu:      sync.new_rwmutex()
		entries: entries
	}
}

fn (store &RouteStore) handler() http.Handler {
	return fn [store] (mut req http.Request, mut res http.Response) ! {
		store.dispatch(mut req, mut res)!
	}
}

fn (store &RouteStore) replace(entries []RouteEntry) {
	store.mu.lock()
	store.entries = entries
	store.mu.unlock()
}

fn (store &RouteStore) dispatch(mut req http.Request, mut res http.Response) ! {
	store.mu.rlock()
	entries := store.entries
	store.mu.runlock()
	host := request_host(&req)
	for entry in entries {
		if !match_any_host(entry.site_hosts, host) {
			continue
		}
		if !match_request(&entry.match, &req) {
			continue
		}
		entry.handler(mut req, mut res)!
		return
	}
	res.set_status(404)
	res.header('Content-Type', 'text/plain; charset=utf-8')
	res.write('not found\n'.bytes())
}

fn build_entries(cfg &Config, listen string) ![]RouteEntry {
	mut entries := []RouteEntry{}
	for site in cfg.sites {
		if site.listen != listen {
			continue
		}
		for route in site.routes {
			handler := build_handler(cfg, route)!
			entries << RouteEntry{
				site_hosts: site.hosts
				match:      route.match
				handler:    handler
			}
		}
	}
	if entries.len == 0 {
		return error('listen ${listen}: no routes')
	}
	return entries
}

fn listen_keys(cfg &Config) []string {
	mut seen := map[string]bool{}
	mut out := []string{}
	for site in cfg.sites {
		if site.listen !in seen {
			seen[site.listen] = true
			out << site.listen
		}
	}
	out.sort()
	return out
}
