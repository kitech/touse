# ntipc

纯 C 的 Pipe 层实现，基于 [DimensionscapeOrg/native-ipc](https://github.com/DimensionscapeOrg/native-ipc)（Apache 2.0, commit `39fc532`）。只保留 Pipe（listener/connection 传输原语），不包含 Channel/SharedMemory 层。

## 范围

- **包含**：`include/ntipc.h`、`src/common.c`、`src/pipe_posix.c`、`src/pipe_windows.c`
- **不包含**：原项目的 Channel（线程+事件队列）、SharedMemory（命名共享 payload）
- **API 前缀**：`ntipc_*` / `NTIPC_*`（与原 `native_ipc_*` 对应，语义一致）
- **OS 对象名**：仍沿用协议规定的 `native-ipc-*` 名字空间，目的是保持与上游 C++ 实现的对象/协议互通

## 协议

见 `PROTOCOL.md`（原样保留）。重点：

- Unix：`AF_UNIX` `SOCK_STREAM`，字节流；应用层用 `hello` + `[u32 len][payload]` 分帧。
- Windows：byte-mode named pipe（`PIPE_TYPE_BYTE | PIPE_READMODE_BYTE`），同样是字节流，同一套分帧。
- hello：16 字节，`"NIPC" + u16 version + u16 flags + u64 id`，client 发后 listener 回显 id。
- frame payload 最大 8 MiB。

## 运行目录（Unix）

目录不再写死，运行时自动选择，并在其下创建 `native-ipc-<uid>`：

- 通用覆盖：`NTIPC_RUNTIME_DIR`（可选）。
- Android APK：运行时从 `/proc/self/cmdline` 取包名、按 `geteuid()` 取 userId，自动使用自身 `/data/user/<userId>/<package>/cache`（回退 `files`、`/data/data/<package>/cache`），适用于同一 APK/UID 内多进程。
- Android Termux：运行时识别 Termux，自动使用 `$TMPDIR`（默认 `/data/data/com.termux/files/usr/tmp`），回退 `$PREFIX/tmp`。
- Linux/Unix：`$XDG_RUNTIME_DIR` → `$TMPDIR` → `$TMP` → `$XDG_CACHE_HOME` → `$HOME/.cache` → `_PATH_TMP`。
- macOS：`confstr(_CS_DARWIN_USER_TEMP_DIR)` → `$TMPDIR` → `$HOME/Library/Caches` → `_PATH_TMP`。

跨 App（APK↔Termux、APK↔APK）：Binder / AIDL / ContentProvider 可传 fd/socketpair，不走 TCP。Linux/Android `sun_path` 上限 108 字节，macOS 104 字节，超长会失败。

## 列出监听端

```c
void* list = ntipc_list_servers();
int count = ntipc_server_list_count(list);
for (int i = 0; i < count; i++)
{
	const char* name = ntipc_server_list_get(list, i);
	printf("%s\n", name);
}
ntipc_server_list_free(list);
```

仅列出当前用户当前运行目录中仍持有 `.lock` 的活跃 listener。POSIX 返回协议规定的 canonical socket 名；Windows 返回 pipe 后缀中的原名。

## 构建（Linux/macOS）

```sh
make
./ntipc-test
```

或 CMake：

```sh
cmake -S . -B build -DBUILD_TESTING=ON
cmake --build build
ctest --test-dir build --output-on-failure
```

## Windows

- 目标最低：WinXP SP3 / Server 2003+ API 集（`CreateNamedPipeA`, `PIPE_REJECT_REMOTE_CLIENTS`, `InterlockedIncrement`, QPC）。
- Windows 分支不包含 pthread；连接 id 计数使用 32 位 `InterlockedIncrement`（XP+）。POSIX 分支使用 pthread mutex，以兼容 V 默认的 TCC。
- 不使用 `GetTickCount64`、`Interlocked*64` / `_Interlocked*64`。
- 当前环境未做 Windows 编译/运行实测；Linux 已实测。

## 许可

- 原项目：Apache 2.0，Copyright Dimensionscape contributors（见 `LICENSE`）。
- 纯 C 重写改动：同样 Apache 2.0，保留原版权与 NOTICE 要求。