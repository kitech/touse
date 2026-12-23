# 当前先用 gcc 编译（后续可切换 CC=tcc2g）；外部可覆盖：make CC=xxx
ifeq ($(origin CC),default)
CC = tcc2g
endif

.PHONY: build build-fp test test-fp clean

build:
	CC=$(CC) go build -v .

build-fp:
	CC=$(CC) go build -v -tags curlfp .

test:
	CC=$(CC) go test -v -p 1 ./...

test-fp:
	CC=$(CC) go test -v -p 1 -tags curlfp ./...

clean:
	rm -f curlfp.test
