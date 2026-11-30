CC ?= cc
AR ?= ar
PKG_CONFIG ?= pkg-config

CFLAGS ?= -O2 -Wall -Wextra -Wpedantic -std=c11
CPPFLAGS ?= -Iinclude -Isrc -Ithird_party
LDFLAGS ?=
LDLIBS ?=

OPENSSL_CFLAGS := $(shell $(PKG_CONFIG) --cflags openssl 2>/dev/null)
OPENSSL_LIBS   := $(shell $(PKG_CONFIG) --libs openssl 2>/dev/null)
CURL_CFLAGS    := $(shell $(PKG_CONFIG) --cflags libcurl 2>/dev/null)
CURL_LIBS      := $(shell $(PKG_CONFIG) --libs libcurl 2>/dev/null)

ifeq ($(strip $(OPENSSL_LIBS)),)
OPENSSL_LIBS := -lssl -lcrypto
endif
ifeq ($(strip $(CURL_LIBS)),)
CURL_LIBS := -lcurl
endif

ALL_CFLAGS := $(CFLAGS) $(CPPFLAGS) $(OPENSSL_CFLAGS) $(CURL_CFLAGS)
ALL_LIBS := $(LDFLAGS) $(CURL_LIBS) $(OPENSSL_LIBS) -lpthread -ldl

SRC := \
	src/pushc_crypto.c \
	src/pushc_proto.c \
	src/pushc_transport.c \
	third_party/cJSON.c

OBJ := $(SRC:.c=.o)

TESTS := \
	build/test_b64 \
	build/test_ece \
	build/test_vapid \
	build/test_proto \
	build/test_main

EXAMPLES := \
	build/keygen_demo \
	build/send_demo \
	build/recv_demo

.PHONY: all test examples clean dirs

all: dirs $(TESTS) $(EXAMPLES)

dirs:
	@mkdir -p build src third_party tests examples

%.o: %.c
	$(CC) $(ALL_CFLAGS) -c $< -o $@

build/test_%: tests/test_%.c $(OBJ)
	$(CC) $(ALL_CFLAGS) $^ -o $@ $(ALL_LIBS)

build/test_main: tests/test_main.c $(OBJ)
	$(CC) $(ALL_CFLAGS) $^ -o $@ $(ALL_LIBS)

build/%_demo: examples/%_demo.c $(OBJ)
	$(CC) $(ALL_CFLAGS) $^ -o $@ $(ALL_LIBS)

test: dirs $(TESTS)
	@set -e; \
	for t in $(TESTS); do \
		echo "==> $$t"; \
		./$$t; \
	done; \
	echo "ALL TESTS PASSED"

examples: dirs $(EXAMPLES)

clean:
	rm -f $(OBJ) $(TESTS) $(EXAMPLES)
	rm -rf build
