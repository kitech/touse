# libcfd (V wrapper)

V 风格高层封装：`libcfd-rsc`（Rust `libcfd` 的 C ABI 包装，Cloudflare Tunnel 客户端）。

目录包含：
- `libcfd.v`：封装（单文件）
- `libcfd_test.v`：本地测试（单文件）
- `README.md`

## 依赖

- 头文件：`/opt/vcpkg/installed/x64-linux-dynamic/include/libcfd-rsc.h`
- 动态库：`/opt/vcpkg/installed/x64-linux-dynamic/lib/libcfd-rsc.so`
- vcpkg 包：`libcfd-rsc` 0.4.1
- RS 源码（参考）：`~/aprog/cxvendor/vcpkgs/libcfd-rsc/crate/src/lib.rs`
  - 头文件副本：`~/aprog/cxvendor/vcpkgs/libcfd-rsc/crate/libcfd-rsc.h`

封装通过 `#flag` 绑定上述 include/lib，并 `#include "libcfd-rsc.h"`。

## API（V 风格 / 类方式）

主要类型：
- `Tunnel`：quick/named/tunnel-json 创建与字段读取，`free()` 释放
- `Connector`：边缘连接配置/回调，`free()` 释放
- `Origin`：HTTP/WS/TCP handler 注册（buffered / stream），`free()` 释放
- `StopToken`：停止令牌，`fire()` / `free()`
- `Stream`：`Stream.from_tcp_fd(fd)`，由 responder 消费或 `free()`
- `BodyReader`：`read()` / `read_all()` / `free()`
- `HttpResponder` / `WsResponder` / `TcpResponder`：一次性响应对象

V handler（高层，不直接暴露裸 C 函数给业务）：
- `HttpHandler = fn(req &HttpRequest, mut resp HttpResponder, userdata voidptr)`
- `HttpStreamHandler = fn(req &HttpRequestMeta, mut body BodyReader, mut resp HttpResponder, userdata voidptr)`
- WS/TCP 同理（对应 `WsResponder` / `TcpResponder`）

工具函数：
- `version() string`
- `last_error() string`
- `websocket_accept(key string) !string`
- `run(conn Connector, tun Tunnel, origin Origin, stop StopToken) !`

## `cfd_result` 解包规则

C 原结构（`libcfd-rsc.h`）：

```c
typedef struct cfd_result {
    int64_t code;   // CFD_OK / CFD_ERR / CFD_EINVAL / CFD_EPANIC
    char   *errmsg; // library-owned, may be NULL
    void   *data;   // library-owned, may be NULL
    size_t  len;    // bytes in data (string includes trailing NUL)
} cfd_result;
```

封装行为：
- 每次调用返回的 `cfd_result` 都会被解包并 `cfd_free_result()`（成功/失败都释放，避免泄漏/双释放）。
- `unwrap_void()`：`code == CFD_OK` 成功，否则返回错误。
- `unwrap_string()`：成功时复制 `data/len` 为 V `string`（去掉尾部 NUL）；`data==NULL/len==0` 返回空字符串。
- `unwrap_bytes()`：成功时按原始字节复制（不按 NUL 截断），用于 `Tunnel.secret()`。
- `unwrap_ptr()`：校验 code 后释放 result，返回 out 指针（NULL 视为错误）。
- 错误消息优先级：`errmsg` -> `cfd_last_error()` -> `code=<n>`。

> 实现说明：`cfd_result.data` / `errmsg` 由库持有，`cfd_free_result()` 会释放它们；因此必须先复制数据（`cstring_to_vstring`/`vmemcpy`）再释放，避免悬垂指针（use-after-free）。字符串结果用 `cstring_to_vstring` 拷贝，字节结果用 `vmemcpy` 按长度拷贝；对外 API/语义不变。

## 备注

- `QuickTunnelOptions` 封装了 `service_url`/`http_timeout_ms`/`configure_socket`（本地测试不创建 quick tunnel）。
- `EdgeOptions.on_remote_config` 收到的是解析后的 `RemoteConfig`（从 JSON 事件解析）。
- origin websocket handler 需要自行完成 RFC6455 握手/帧处理（库只交付字节流）；可用 `libcfd.websocket_accept(key)` 计算 `Sec-WebSocket-Accept`。

## 注意事项（与 C 头一致）

- `cfd_quick_tunnel_create()` / `cfd_run()` 会阻塞内部 runtime；不要在已有 Tokio runtime 线程中调用。
- buffered handler 的请求体在回调前已完整读取（上限 64 MiB）；stream handler 通过 `BodyReader` 读取。
- responder 必须且只能响应一次（`respond/fail/upgrade/stream` 会消费）；重复消费/并发消费是未定义行为。
- `Origin`/`Connector` 内部保存回调 box；`run()` 活跃期间不要释放/修改 origin/connector/tunnel/stop。
- `userdata` 生命周期与线程安全由调用方保证。

## 最小示例（quick tunnel）

```v
import libcfd

fn on_http(req &libcfd.HttpRequest, mut resp libcfd.HttpResponder, _userdata voidptr) {
	resp.respond_bytes(200, [], 'hello from V\n'.bytes())
}

fn main() {
	mut tun := libcfd.Tunnel.quick(libcfd.QuickTunnelOptions{}) or { panic(err) }
	defer { tun.free() }

	url := tun.url() or { '' }
	println('public url: ${url}')

	mut origin := libcfd.Origin.new_http(on_http, unsafe { nil }) or { panic(err) }
	defer { origin.free() }

	mut conn := libcfd.Connector.new(libcfd.EdgeOptions{}) or { panic(err) }
	defer { conn.free() }

	mut stop := libcfd.StopToken.new() or { panic(err) }
	defer { stop.free() }

	// stop.fire() 可在其他线程调用以停止 run()
	libcfd.run(conn, tun, origin, stop) or { panic(err) }
}
```

## 测试

本地测试不访问网络（不创建 quick tunnel / 不调用 `run()`）：

```sh
LD_LIBRARY_PATH=/opt/vcpkg/installed/x64-linux-dynamic/lib \
  v -cc tcc test touse/libcfd/libcfd_test.v
```
