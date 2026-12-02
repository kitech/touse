CC ?= cc
AR ?= ar
PKG_CONFIG ?= pkg-config

CFLAGS ?= -O2 -Wall -Wextra -Wpedantic -std=c11
CJSON_DIR := $(if $(wildcard third_party/cJSON.c),third_party,$(if $(wildcard src/cJSON/cJSON.c),src/cJSON,third_party))
CPPFLAGS ?= -Iinclude -Isrc -Ithird_party -Isrc/cJSON
LDFLAGS ?=
LDLIBS ?=
HDRS := include/pushc.h src/pushc_internal.h $(CJSON_DIR)/cJSON.h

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
	$(CJSON_DIR)/cJSON.c

OBJ := $(SRC:.c=.o)

TESTS := \
	build/test_b64 \
	build/test_ece \
	build/test_vapid \
	build/test_proto \
	build/test_transport \
	build/test_main

EXAMPLES := \
	build/keygen_demo \
	build/send_demo \
	build/recv_demo

VOBJS := $(OBJ)

.PHONY: all test examples clean dirs vobjs vtest c3-check c3-test

all: dirs $(TESTS) $(EXAMPLES)

dirs:
	@mkdir -p build src third_party tests examples

%.o: %.c $(HDRS)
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

vobjs: $(VOBJS)

vtest: vobjs
	v test .

c3-test: vobjs
	@mkdir -p build/c3
	@ar rcs build/c3/libpushc.a $(OBJ)
	@c3c compile-test pushc.c3 pushc_test.c3 \
		-L build/c3 -l pushc -l ssl -l crypto -l curl -l pthread -l dl \
		-o build/c3/pushc_c3_test

c3-check: c3-test

clean:
	rm -f $(OBJ) $(TESTS) $(EXAMPLES)
	rm -rf build
