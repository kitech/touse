module locsend;

import std::collections::map;
import std::collections::object;
import std::core::mem::allocators;
import std::net;
import std::net::tcp;
import std::thread;

// Non-thread-local libc-backed allocator: C3's default `mem` is a `tlocal`
// initialized by C3 startup, which does not run when linked into a V binary.
const Allocator LOCSEND_ALLOC = &allocators::LIBC_ALLOCATOR;

const String PROTOCOL_VERSION = "2.1";
const String PROTOCOL_HTTP = "http";
const String PROTOCOL_HTTPS = "https";
const int DEFAULT_PORT = 53317;
const String MULTICAST_GROUP = "224.0.0.167";

const usz MAX_HEADER_BYTES = 64 * 1024;
const usz MAX_JSON_BYTES = 1024 * 1024;
const usz MAX_FILES = 1024;
const ulong MAX_FILE_BYTES = 20UL * 1024UL * 1024UL * 1024UL;
const ulong MAX_BODY_BYTES = MAX_FILE_BYTES;
const long DEFAULT_IDLE_MS = 30_000;
const long DEFAULT_APPROVAL_TIMEOUT_MS = 60_000;

faultdef
	INVALID,
	NOMEM,
	IO_ERROR,
	CURL_ERROR,
	CRYPTO_ERROR,
	PROTO_ERROR,
	TIMEOUT,
	CLOSED,
	REJECTED,
	PIN_REQUIRED,
	BUSY,
	TOO_MANY,
	NOT_FOUND;

enum DeviceType : char
{
	MOBILE,
	DESKTOP,
	WEB,
	HEADLESS,
	SERVER,
}

struct DeviceInfo
{
	String alias_name;
	String version;
	String device_model;
	bool has_device_model;
	DeviceType device_type;
	String fingerprint;
	int port;
	String protocol;
	bool download;
}

struct Peer
{
	DeviceInfo info;
	String ip;
	long last_seen_ms;
}

struct FileMeta
{
	String id;
	String file_name;
	ulong size;
	String file_type;
	String sha256;
	bool has_sha256;
	String preview;
	bool has_preview;
	long modified;
	bool has_modified;
	long accessed;
	bool has_accessed;
}

struct Session
{
	String session_id;
	String peer_ip;
	long created_ms;
	long last_active_ms;
	bool accepted;
	bool canceled;
	bool finished;
	HashMap{String, FileMeta} files;
	HashMap{String, String} tokens;
	HashMap{String, bool} done_files;
	ulong total_bytes;
	ulong done_bytes;
}

struct Config
{
	String alias_name;
	DeviceType device_type;
	String device_model;
	int port;
	bool https;
	String cert_file;
	String key_file;
	String save_dir;
	bool auto_accept;
	String pin_code;
	bool has_pin;
	long approval_timeout_ms;
	long idle_timeout_ms;
	usz max_sessions;
}

alias AcceptFn = fn bool(Session* session, DeviceInfo* peer, Object* files_obj, void* user_data);

struct Runtime
{
	Config config;
	DeviceInfo self_info;
	bool running;
	Socket udp_sock;
	TcpServerSocket tcp_sock;
	void* ssl_ctx; // SSL_CTX*
	String cert_pem_path;
	String key_pem_path;
	Mutex mu;
	HashMap{String, Session} sessions;
	HashMap{String, Peer} peers;
	AcceptFn accept_cb;
	void* accept_user_data;
}

fn Config default_config()
{
	return {
		.alias_name = "c3-locsend",
		.device_type = DeviceType.DESKTOP,
		.device_model = "C3",
		.port = DEFAULT_PORT,
		.https = true,
		.cert_file = "locsend-cert.pem",
		.key_file = "locsend-key.pem",
		.save_dir = "downloads",
		.auto_accept = false,
		.pin_code = "",
		.has_pin = false,
		.approval_timeout_ms = DEFAULT_APPROVAL_TIMEOUT_MS,
		.idle_timeout_ms = DEFAULT_IDLE_MS,
		.max_sessions = 64,
	};
}

fn void Runtime.init(&self, Config config)
{
	*self = {};
	self.config = config;
	self.ssl_ctx = null;
	self.mu.init()!!;
	self.sessions.init(LOCSEND_ALLOC);
	self.peers.init(LOCSEND_ALLOC);
}

fn void Runtime.free(&self)
{
	foreach (e : self.sessions.iter())
	{
		e.value.files.free();
		e.value.tokens.free();
		e.value.done_files.free();
	}
	self.sessions.free();
	self.peers.free();
	self.mu.destroy();
}

fn DeviceInfo Runtime.build_self_info(&self, String fingerprint)
{
	return {
		.alias_name = self.config.alias_name,
		.version = PROTOCOL_VERSION,
		.device_model = self.config.device_model,
		.has_device_model = self.config.device_model.len > 0,
		.device_type = self.config.device_type,
		.fingerprint = fingerprint,
		.port = self.config.port,
		.protocol = self.config.https ? PROTOCOL_HTTPS : PROTOCOL_HTTP,
		.download = false,
	};
}

fn String device_type_name(DeviceType type)
{
	switch (type)
	{
		case MOBILE: return "mobile";
		case DESKTOP: return "desktop";
		case WEB: return "web";
		case HEADLESS: return "headless";
		case SERVER: return "server";
		default: return "desktop";
	}
}

fn DeviceType device_type_parse(String name)
{
	if (name == "mobile") return DeviceType.MOBILE;
	if (name == "web") return DeviceType.WEB;
	if (name == "headless") return DeviceType.HEADLESS;
	if (name == "server") return DeviceType.SERVER;
	return DeviceType.DESKTOP;
}

fn String protocol_name(bool https)
{
	return https ? PROTOCOL_HTTPS : PROTOCOL_HTTP;
}
