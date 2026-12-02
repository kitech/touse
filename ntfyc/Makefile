CC ?= cc
PKG_CONFIG ?= pkg-config
CFLAGS ?= -O2 -Wall -Wextra -Wpedantic -std=c11
CPPFLAGS ?= -Iinclude -Isrc -I../3rdparty/cJSON
LDFLAGS ?=

CURL_CFLAGS := $(shell $(PKG_CONFIG) --cflags libcurl 2>/dev/null)
CURL_LIBS := $(shell $(PKG_CONFIG) --libs libcurl 2>/dev/null)
ifeq ($(strip $(CURL_LIBS)),)
CURL_LIBS := -lcurl
endif

ALL_CFLAGS := $(CFLAGS) $(CPPFLAGS) $(CURL_CFLAGS)
ALL_LIBS := $(LDFLAGS) $(CURL_LIBS) -lpthread

SRC := src/ntfyc_proto.c src/ntfyc_http.c ../3rdparty/cJSON/cJSON.c
OBJ := src/ntfyc_proto.o src/ntfyc_http.o build/cJSON.o

TESTS := build/test_proto build/test_transport
EXAMPLES := build/publish_demo build/sub_demo

.PHONY: all dirs test examples clean vobjs vtest c3-test c3-check

all: dirs $(TESTS) $(EXAMPLES)

dirs:
	@mkdir -p build src tests examples include

src/%.o: src/%.c
	$(CC) $(ALL_CFLAGS) -c $< -o $@

build/cJSON.o: ../3rdparty/cJSON/cJSON.c
	$(CC) $(ALL_CFLAGS) -c $< -o $@

build/test_%: tests/test_%.c $(OBJ)
	$(CC) $(ALL_CFLAGS) $^ -o $@ $(ALL_LIBS)

build/%_demo: examples/%_demo.c $(OBJ)
	$(CC) $(ALL_CFLAGS) $^ -o $@ $(ALL_LIBS)

test: dirs $(TESTS)
	@set -e; for t in $(TESTS); do echo "==> $$t"; ./$$t; done; echo "ALL TESTS PASSED"

examples: dirs $(EXAMPLES)

vobjs: $(OBJ)

vtest: vobjs
	v -stats test .

c3-test: vobjs
	@mkdir -p build/c3
	@ar rcs build/c3/libntfyc.a $(OBJ)
	@c3c compile-test ntfyc.c3 ntfyc_test.c3 \
		-L build/c3 -l ntfyc -l curl -l pthread \
		-o build/c3/ntfyc_c3_test

c3-check: c3-test

clean:
	rm -f src/*.o $(TESTS) $(EXAMPLES)
	rm -rf build
