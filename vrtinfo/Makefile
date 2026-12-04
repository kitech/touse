CXX ?= g++
CC ?= cc

CXXFLAGS ?= -std=c++11 -O2 -Wall -Wextra -pedantic
CFLAGS ?= -std=c11 -O2 -Wall -Wextra -Wpedantic
CXXFLAGS += -MMD -MP
CFLAGS += -MMD -MP
CPPFLAGS += -I. -I../3rdparty/cJSON -I../ntipc/include -I../ntipc/src

ifeq ($(OS),Windows_NT)
NTIPC_PIPE := ../ntipc/src/pipe_windows.c
LDFLAGS += -ladvapi32
EXEEXT := .exe
else
NTIPC_PIPE := ../ntipc/src/pipe_posix.c
CFLAGS += -D_POSIX_C_SOURCE=200809L
UNAME_S := $(shell uname -s 2>/dev/null || echo Unknown)
ifeq ($(UNAME_S),Darwin)
LDFLAGS += -lpthread
else
LDFLAGS += -lpthread -lrt
endif
endif

OBJDIR ?= build
TARGET := vrtinfo_client$(EXEEXT)

OBJS := \
	$(OBJDIR)/client.o \
	$(OBJDIR)/client_demo.o \
	$(OBJDIR)/cJSON.o \
	$(OBJDIR)/ntipc_common.o \
	$(OBJDIR)/ntipc_pipe.o

DEPS := $(OBJS:.o=.d)

all: $(TARGET)

$(TARGET): $(OBJS)
	$(CXX) $(CXXFLAGS) -o $@ $(OBJS) $(LDFLAGS)

$(OBJDIR):
	mkdir -p $(OBJDIR)

$(OBJDIR)/client.o: client.cpp client.hpp | $(OBJDIR)
	$(CXX) $(CXXFLAGS) $(CPPFLAGS) -c -o $@ client.cpp

$(OBJDIR)/client_demo.o: client_demo.cpp client.hpp | $(OBJDIR)
	$(CXX) $(CXXFLAGS) $(CPPFLAGS) -c -o $@ client_demo.cpp

$(OBJDIR)/cJSON.o: ../3rdparty/cJSON/cJSON.c | $(OBJDIR)
	$(CC) $(CFLAGS) $(CPPFLAGS) -c -o $@ $<

$(OBJDIR)/ntipc_common.o: ../ntipc/src/common.c | $(OBJDIR)
	$(CC) $(CFLAGS) $(CPPFLAGS) -c -o $@ $<

$(OBJDIR)/ntipc_pipe.o: $(NTIPC_PIPE) | $(OBJDIR)
	$(CC) $(CFLAGS) $(CPPFLAGS) -c -o $@ $(NTIPC_PIPE)

clean:
	rm -rf $(OBJDIR) $(TARGET)

-include $(DEPS)

.PHONY: all clean
