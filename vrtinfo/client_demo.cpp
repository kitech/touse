#include "client.hpp"

#include <cstdlib>
#include <exception>
#include <iostream>
#include <string>

namespace {

void usage(const char* prog) {
	std::cerr << "usage: " << prog
	          << " -name <service> [-timeout <ms>] <cmd> [args-json]\n";
}

} // namespace

int main(int argc, char** argv) {
	std::string name;
	int timeout_ms = 2000;
	int i = 1;

	while (i < argc) {
		std::string arg = argv[i];
		if (arg == "-name" && i + 1 < argc) {
			name = argv[++i];
			++i;
			continue;
		}
		if (arg == "-timeout" && i + 1 < argc) {
			timeout_ms = std::atoi(argv[++i]);
			++i;
			continue;
		}
		if (arg == "-h" || arg == "--help") {
			usage(argv[0]);
			return 0;
		}
		break;
	}

	if (name.empty() || i >= argc) {
		usage(argv[0]);
		return 2;
	}
	std::string cmd = argv[i++];
	std::string args = "{}";
	if (i < argc) {
		args = argv[i++];
	}
	if (i < argc) {
		usage(argv[0]);
		return 2;
	}

	try {
		vrtinfo::Client cli = vrtinfo::Client::connect(name, timeout_ms);
		vrtinfo::Reply reply = cli.request("1", cmd, args);
		if (reply.ok) {
			std::cout << "ok: " << reply.data << "\n";
			return 0;
		}
		std::cerr << "err(" << reply.err_code << "): " << reply.err_msg << "\n";
		return 1;
	} catch (const std::exception& e) {
		std::cerr << "error: " << e.what() << "\n";
		return 1;
	}
}
