#ifndef _REPROC_P_H_
#define _REPROC_P_H_

#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>


#if defined(_WIN32)
typedef void *process_type; // `HANDLE`
#else
typedef int process_type; // fd
#endif

#ifdef _WIN64
typedef uint64_t pipe_type; // `SOCKET`
#elif _WIN32
typedef uint32_t pipe_type; // `SOCKET`
#else
typedef int pipe_type; // fd
#endif

enum {
  STATUS_NOT_STARTED = -1,
  STATUS_IN_PROGRESS = -2,
  STATUS_IN_CHILD = -3,
};

#include <reproc/reproc.h>
#include <reproc/drain.h>

struct reproc_t_emu {
  process_type handle;

  struct {
    pipe_type in;
    pipe_type out;
    pipe_type err;
    pipe_type exit_;
  } pipe;

  int status;
  struct reproc_stop_actions stop;
  int64_t deadline;
  bool nonblocking;

  struct {
    pipe_type out;
    pipe_type err;
  } child;
};

/* ---------- 运行时结构布局检测 ----------
 * 在真实库创建的对象上核对模拟结构的字段值与大小：
 *   - 哨兵值；
 *   - 分配大小上界（malloc_usable_size / malloc_size / _msize）；
 *   - 末字段 child.err 的偏移（reproc_poll 读取它决定 exit 管道）。
 * 0 表示可安全使用，否则为不匹配的位掩码。
 */

#if defined(_WIN32)
  #include <malloc.h>
#elif defined(__APPLE__)
  #include <malloc/malloc.h>
#elif defined(__linux__) || defined(__ANDROID__)
  #include <malloc.h>
#endif
#if !defined(_WIN32)
  #include <unistd.h>
#endif

enum {
  REPROC_FROM_BAD_LIB      = 1 << 0,
  REPROC_FROM_BAD_SENTINEL = 1 << 1,
  REPROC_FROM_BAD_SIZE     = 1 << 2,
  REPROC_FROM_BAD_TAIL     = 1 << 3,
};

static inline size_t reproc_ptrsize(const void *ptr) {
#if defined(_WIN32)
  return _msize((void *) ptr);
#elif defined(__APPLE__)
  return malloc_size(ptr);
#elif defined(__linux__) || defined(__ANDROID__)
  return malloc_usable_size((void *) ptr);
#else
  (void) ptr;
  return 0;
#endif
}


/* pid 分类：0 无效，1 特殊（init/自身），2 普通。 */
static inline int reproc_pid_kind(process_type handle) {
#if defined(_WIN32)
  if (handle == NULL) return 0;
  return 2;
#else
  if (handle <= 0) return 0;
  if (handle == 1 || handle == getpid()) return 1;
  return 2;
#endif
}

static inline int reproc_dyn_from_check(void) {
  static int cached = -1;
  if (cached >= 0) {
    return cached;
  }

  reproc_t *process = reproc_new();
  if (!process) {
    cached = REPROC_FROM_BAD_LIB;
    return cached;
  }

  struct reproc_t_emu *emu = (struct reproc_t_emu *) process;
  int bits = 0;

#if defined(_WIN32)
  process_type invalid_handle = NULL;
#else
  process_type invalid_handle = (process_type) -1;
#endif

  if (emu->handle != invalid_handle ||
      emu->pipe.in != (pipe_type) -1 || emu->pipe.out != (pipe_type) -1 ||
      emu->pipe.err != (pipe_type) -1 || emu->pipe.exit_ != (pipe_type) -1 ||
      emu->child.out != (pipe_type) -1 ||
      emu->child.err != (pipe_type) -1 || emu->status != -1 ||
      emu->deadline != -1) {
    bits |= REPROC_FROM_BAD_SENTINEL;
  }

  size_t usable = reproc_ptrsize(process);
  if (usable != 0 && sizeof(struct reproc_t_emu) > usable) {
    bits |= REPROC_FROM_BAD_SIZE;
  }

#if !defined(_WIN32)
  /* exit 管道无数据：偏移正确返回 0，偏移错误则没有可 poll 的管道、返回 EPIPE。 */
  if (bits == 0) {
    int fds[2];
    if (pipe(fds) == 0) {
      emu->pipe.exit_ = fds[0];
      emu->child.err = fds[1];
      reproc_event_source source = { process, REPROC_EVENT_ERR, 0 };
      int r = reproc_poll(&source, 1, 0);
      if (r != 0) {
        bits |= REPROC_FROM_BAD_TAIL;
      }
      emu->pipe.exit_ = (pipe_type) -1;
      emu->child.err = (pipe_type) -1;
      close(fds[0]);
      close(fds[1]);
    }
  }
#endif

  reproc_destroy(process);
  cached = bits;
  return cached;
}

/* 真实结构与模拟结构是否精确相等：末字段偏移已验证，且可用大小恰好相等。 */
static inline bool reproc_dyn_from_exact(void) {
  if (reproc_dyn_from_check() != 0) {
    return false;
  }
  reproc_t *process = reproc_new();
  if (!process) {
    return false;
  }
  size_t usable = reproc_ptrsize(process);
  reproc_destroy(process);
  return usable != 0 && usable == sizeof(struct reproc_t_emu);
}



/* 返回零初始化的 reproc_options，避免 V 侧初始化 C 结构体的字段名问题。 */
static inline reproc_options reproc_options_zero(void) {
  reproc_options options = { 0 };
  return options;
}

/* reproc_dyn.c: 读取目标库的数据符号（错误常量等），不产生链接依赖。 */
int reproc_dyn_const(const char *name);

/* 创建一个无效但可交给 reproc_destroy 的对象（reproc_new 失败时使用）。 */
static inline struct reproc_t_emu *reproc_emu_invalid(void) {
  struct reproc_t_emu *process = (struct reproc_t_emu *) calloc(1, sizeof(struct reproc_t_emu));
  if (!process) {
    return NULL;
  }
#if defined(_WIN32)
  process->handle = NULL;
#else
  process->handle = (process_type) -1;
#endif
  process->pipe.in = (pipe_type) -1;
  process->pipe.out = (pipe_type) -1;
  process->pipe.err = (pipe_type) -1;
  process->pipe.exit_ = (pipe_type) -1;
  process->child.out = (pipe_type) -1;
  process->child.err = (pipe_type) -1;
  process->status = -1;
  process->deadline = -1;
  return process;
}

#endif _REPROC_P_H_
