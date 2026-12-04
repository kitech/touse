#ifndef VRTINFO_CLIENT_HPP
#define VRTINFO_CLIENT_HPP

#include <cstddef>
#include <stdexcept>
#include <string>

namespace vrtinfo {

constexpr int kVersion = 1;
constexpr std::size_t kMaxRequest = 64 * 1024;
constexpr std::size_t kMaxResponse = 1024 * 1024;
constexpr int kRequestTimeoutMs = 30000;

struct Reply {
	std::string id;
	bool ok = false;
	std::string data = "{}";
	int err_code = 0;
	std::string err_msg;
};

class Error : public std::runtime_error {
public:
	explicit Error(const std::string& what) : std::runtime_error(what) {}
};

// Client speaks the vrtinfo application protocol over an ntipc connection.
// It is move-only and is not safe for concurrent use.
class Client {
public:
	Client() = default;
	~Client();

	Client(Client&& other) noexcept;
	Client& operator=(Client&& other) noexcept;

	Client(const Client&) = delete;
	Client& operator=(const Client&) = delete;

	// Connects to the ntipc service `name`, waiting up to `timeout_ms`
	// (0 or less waits forever). Throws Error on failure.
	static Client connect(const std::string& name, int timeout_ms);

	void close();
	bool is_open() const;

	// Sends one request and waits for one reply. Throws Error on I/O or
	// protocol failure.
	Reply request(const std::string& id, const std::string& cmd,
		const std::string& args = "{}");

	const std::string& name() const {
		return name_;
	}

private:
	Client(std::string name, void* handle);

	std::string name_;
	void* conn_ = nullptr;
};

} // namespace vrtinfo

#endif
