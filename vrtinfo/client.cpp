#include "client.hpp"

#include "cJSON.h"
#include "ntipc.h"

#include <cstdint>
#include <cstdlib>
#include <string>
#include <utility>

namespace {

constexpr int kIdlePollMs = 100;
constexpr std::size_t kReadChunk = 256;

std::string last_error_msg() {
	switch (ntipc_last_error()) {
	case NTIPC_ERROR_NONE:
		return "no error";
	case NTIPC_ERROR_FAILED:
		return "ntipc operation failed";
	case NTIPC_ERROR_NOT_OWNED:
		return "name belongs to another user";
	case NTIPC_ERROR_PROTOCOL:
		return "protocol mismatch";
	case NTIPC_ERROR_IN_USE:
		return "name already has a listener";
	case NTIPC_ERROR_TIMEOUT:
		return "ntipc operation timed out";
	default:
		return "ntipc operation failed";
	}
}

void put_u32_le(unsigned char* buf, std::uint32_t value) {
	buf[0] = static_cast<unsigned char>(value & 0xff);
	buf[1] = static_cast<unsigned char>((value >> 8) & 0xff);
	buf[2] = static_cast<unsigned char>((value >> 16) & 0xff);
	buf[3] = static_cast<unsigned char>((value >> 24) & 0xff);
}

std::uint32_t get_u32_le(const unsigned char* buf) {
	return static_cast<std::uint32_t>(buf[0]) |
	       (static_cast<std::uint32_t>(buf[1]) << 8) |
	       (static_cast<std::uint32_t>(buf[2]) << 16) |
	       (static_cast<std::uint32_t>(buf[3]) << 24);
}

void write_all(void* conn, const void* data, std::size_t len) {
	if (len == 0) {
		return;
	}
	if (!ntipc_write(conn, static_cast<const unsigned char*>(data), static_cast<int>(len))) {
		throw vrtinfo::Error(last_error_msg());
	}
}

void send_frame(void* conn, const std::string& payload) {
	if (payload.size() > static_cast<std::size_t>(NTIPC_MAX_FRAME_SIZE)) {
		throw vrtinfo::Error("frame too large");
	}
	unsigned char head[4];
	put_u32_le(head, static_cast<std::uint32_t>(payload.size()));
	write_all(conn, head, sizeof(head));
	write_all(conn, payload.data(), payload.size());
}

void read_exact(void* conn, unsigned char* buf, std::size_t len, int idle_limit_ms) {
	std::size_t off = 0;
	int idle = 0;
	while (off < len) {
		if (!ntipc_is_open(conn)) {
			throw vrtinfo::Error("connection closed");
		}
		std::size_t need = len - off;
		if (need > kReadChunk) {
			need = kReadChunk;
		}
		int n = ntipc_read_some(conn, buf + off, static_cast<int>(need));
		if (n > 0) {
			off += static_cast<std::size_t>(n);
			idle = 0;
			continue;
		}
		if (n < 0) {
			throw vrtinfo::Error(last_error_msg());
		}
		ntipc_wait_for_work(ntipc_descriptor_of(conn), true, false, kIdlePollMs);
		idle += kIdlePollMs;
		if (idle_limit_ms > 0 && idle >= idle_limit_ms) {
			throw vrtinfo::Error("read timeout");
		}
	}
}

std::string recv_frame(void* conn, std::size_t max_len, int idle_limit_ms) {
	unsigned char head[4];
	read_exact(conn, head, sizeof(head), idle_limit_ms);
	std::uint32_t n = get_u32_le(head);
	if (static_cast<std::size_t>(n) > max_len) {
		throw vrtinfo::Error("frame too large");
	}
	if (n == 0) {
		return std::string();
	}
	std::string payload(n, '\0');
	read_exact(conn, reinterpret_cast<unsigned char*>(&payload[0]), n, idle_limit_ms);
	return payload;
}

std::string jesc(const std::string& s) {
	std::string out;
	out.reserve(s.size() + 8);
	for (std::string::const_iterator it = s.begin(); it != s.end(); ++it) {
		char c = *it;
		switch (c) {
		case '\\':
			out += "\\\\";
			break;
		case '"':
			out += "\\\"";
			break;
		case '\n':
			out += "\\n";
			break;
		case '\r':
			out += "\\r";
			break;
		case '\t':
			out += "\\t";
			break;
		default:
			out += c;
			break;
		}
	}
	return out;
}

std::string jstr(const std::string& s) {
	return "\"" + jesc(s) + "\"";
}

std::string build_request(const std::string& id, const std::string& cmd,
	const std::string& args) {
	return "{\"v\":" + std::to_string(vrtinfo::kVersion) + ",\"id\":" + jstr(id) +
	       ",\"cmd\":" + jstr(cmd) + ",\"args\":" + args + "}";
}

std::string print_json(cJSON* node) {
	char* raw = cJSON_PrintUnformatted(node);
	if (raw == NULL) {
		throw vrtinfo::Error("internal error");
	}
	std::string out(raw);
	cJSON_free(raw);
	return out;
}

vrtinfo::Reply parse_reply(const std::string& raw) {
	cJSON* root = cJSON_Parse(raw.c_str());
	if (root == NULL) {
		throw vrtinfo::Error("invalid JSON response");
	}
	struct Guard {
		cJSON* node;
		~Guard() {
			if (node != NULL) {
				cJSON_Delete(node);
			}
		}
	} guard = { root };

	if (!cJSON_IsObject(root)) {
		throw vrtinfo::Error("response must be a JSON object");
	}
	cJSON* v = cJSON_GetObjectItemCaseSensitive(root, "v");
	if (!cJSON_IsNumber(v) || static_cast<int>(v->valuedouble) != vrtinfo::kVersion) {
		throw vrtinfo::Error("unsupported protocol version");
	}
	cJSON* idn = cJSON_GetObjectItemCaseSensitive(root, "id");
	if (!cJSON_IsString(idn) || idn->valuestring == NULL) {
		throw vrtinfo::Error("id must be a string");
	}
	cJSON* okn = cJSON_GetObjectItemCaseSensitive(root, "ok");
	if (!cJSON_IsBool(okn)) {
		throw vrtinfo::Error("ok must be a bool");
	}

	vrtinfo::Reply reply;
	reply.id = idn->valuestring;
	reply.ok = cJSON_IsTrue(okn) != 0;

	cJSON* data = cJSON_GetObjectItemCaseSensitive(root, "data");
	if (data != NULL) {
		reply.data = print_json(data);
	}
	cJSON* err = cJSON_GetObjectItemCaseSensitive(root, "err");
	if (err != NULL && cJSON_IsObject(err)) {
		cJSON* code = cJSON_GetObjectItemCaseSensitive(err, "code");
		cJSON* msg = cJSON_GetObjectItemCaseSensitive(err, "msg");
		if (cJSON_IsNumber(code)) {
			reply.err_code = static_cast<int>(code->valuedouble);
		}
		if (cJSON_IsString(msg) && msg->valuestring != NULL) {
			reply.err_msg = msg->valuestring;
		}
	}
	return reply;
}

} // namespace

namespace vrtinfo {

Client::Client(std::string name, void* handle)
	: name_(std::move(name)), conn_(handle) {}

Client::~Client() {
	close();
}

Client::Client(Client&& other) noexcept
	: name_(std::move(other.name_)), conn_(other.conn_) {
	other.conn_ = nullptr;
}

Client& Client::operator=(Client&& other) noexcept {
	if (this != &other) {
		close();
		name_ = std::move(other.name_);
		conn_ = other.conn_;
		other.conn_ = nullptr;
	}
	return *this;
}

Client Client::connect(const std::string& name, int timeout_ms) {
	void* handle = ntipc_connect(name.c_str(), timeout_ms);
	if (handle == NULL) {
		throw Error(last_error_msg());
	}
	return Client(name, handle);
}

void Client::close() {
	if (conn_ != nullptr) {
		ntipc_close(conn_);
		conn_ = nullptr;
	}
}

bool Client::is_open() const {
	return conn_ != nullptr && ntipc_is_open(conn_);
}

Reply Client::request(const std::string& id, const std::string& cmd,
	const std::string& args) {
	if (conn_ == nullptr) {
		throw Error("client is not connected");
	}
	std::string raw = build_request(id, cmd, args);
	send_frame(conn_, raw);
	std::string resp = recv_frame(conn_, kMaxResponse, kRequestTimeoutMs);
	return parse_reply(resp);
}

} // namespace vrtinfo
