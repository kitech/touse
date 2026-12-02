# pushc

Mozilla Web Push / Autopush 的 C SDK（源码形式交付），当前版本 `0.2.0`。

- 发送：RFC 8291 `aes128gcm` + RFC 8292 VAPID，使用 libcurl HTTPS POST。
- 接收：Mozilla Autopush WebSocket UA 协议（`hello/register/unregister/notification/ack/ping/error`）。
- 依赖：OpenSSL + libcurl（运行期检测，最低 `7.86.0`，WS 接收需 `ws/wss` 支持）。
- JSON：内置 vendored `cJSON`（MIT，`third_party/cJSON.c,h`）。
- 交付形式：SDK 源码，不产动态库/静态库；直接把 `include/`、`src/`、`third_party/` 加入你的项目源码树编译。
- V 封装：同目录提供单文件 `pushc.v`，通过 C 绑定复用该实现。
- C3 封装：同目录提供单文件 `pushc.c3`，通过 C 绑定复用该实现。

## 目录

```text
pushc/
  include/pushc.h          # 公共 API
  src/pushc_internal.h     # 内部声明
  src/pushc_crypto.c       # base64url/P-256/HKDF/AES-128-GCM/ECE/VAPID
  src/pushc_proto.c        # Autopush JSON 协议
  src/pushc_transport.c    # curl 运行期检测/HTTP 发送/WS 接收
  third_party/cJSON.c
  third_party/cJSON.h
  pushc.v                 # V 封装（单文件）
  pushc_test.v            # V 测试
  pushc.c3                # C3 封装（单文件）
  tests/
  examples/
  Makefile                 # 仅用于本仓库验证，不是 CMake
```

## 构建验证

```bash
make test      # 编译并运行单元测试
make examples  # 编译 demo
make vobjs     # 编译 V 封装所需 C 对象文件
make vtest     # 运行 V 测试（依赖 vobjs）
make c3-test   # 编译并运行 C3 @test 测试
make c3-check  # c3-test 别名
make clean
```

需要系统已安装 OpenSSL 和 libcurl 开发包。Makefile 默认使用 `pkg-config` 获取编译参数。

## 集成到你的项目

把以下文件加入你的源码树并一起编译：

- `include/pushc.h`
- `src/pushc_internal.h`
- `src/pushc_crypto.c`
- `src/pushc_proto.c`
- `src/pushc_transport.c`
- `third_party/cJSON.c`
- `third_party/cJSON.h`

编译参数示例：

```bash
cc -Iinclude -Isrc -Ithird_party your_app.c \
  src/pushc_crypto.c src/pushc_proto.c src/pushc_transport.c third_party/cJSON.c \
  $(pkg-config --cflags --libs openssl libcurl) -o your_app
```

## 运行期 curl 检查

```c
pushc_curl_info ci;
if (pushc_curl_check(&ci) != PUSHC_OK || !ci.meets_minimum) {
    /* runtime curl < 7.86.0 or missing ws/wss */
}
```

WS 接收在编译期若 libcurl 头文件 `< 7.86.0`，相关 WS 函数返回 `PUSHC_ERR_UNSUPPORTED`；运行期也会检查 `ws/wss` 协议支持。

## 错误码

| 值 | 名称 | 含义 |
| --- | --- | --- |
| 0 | `PUSHC_OK` | 成功 |
| 1 | `PUSHC_ERR_INVALID` | 参数无效 |
| 2 | `PUSHC_ERR_NOMEM` | 内存不足 |
| 3 | `PUSHC_ERR_CRYPTO` | 加密/解密/VAPID 失败 |
| 4 | `PUSHC_ERR_CURL` | libcurl 调用失败 |
| 5 | `PUSHC_ERR_PROTO` | 协议/响应校验失败，或服务端返回 `messageType=error` |
| 6 | `PUSHC_ERR_STATE` | 状态不允许当前操作 |
| 7 | `PUSHC_ERR_UNSUPPORTED` | libcurl 版本或协议能力不足 |
| 8 | `PUSHC_ERR_TIMEOUT` | 等待可写/响应超时 |
| 9 | `PUSHC_ERR_CLOSED` | WebSocket 已关闭 |
| 10 | `PUSHC_ERR_IO` | 底层 I/O 失败 |
| 11 | `PUSHC_ERR_LIMIT` | 入站队列超过 `PUSHC_WS_QUEUE_MAX`（256） |

用 `pushc_errstr(err)` 获取稳定文本；V/C3 封装分别提供 `errstr()`。

## 代理

`pushc_send_req.proxy` 与 `pushc_ws_cfg.proxy` 为显式代理：

- 非空：直接作为 `CURLOPT_PROXY`，优先于环境变量。
- `NULL`/空串：按 URL scheme 读取环境变量，小写和大写变量都识别。

环境变量选择顺序：

```text
wss://  wss_proxy  > https_proxy  > ALL_PROXY
ws://   ws_proxy   > http_proxy   > ALL_PROXY
https:// https_proxy > ALL_PROXY
http://  http_proxy  > ALL_PROXY
```

`NO_PROXY`/`no_proxy` 由 libcurl 处理；显式代理同样受 `NO_PROXY` 排除规则影响。WSS 经 HTTP 代理时，libcurl 使用 `CONNECT` 建立隧道。

## 发送示例

```c
pushc_sub_keys sub;
pushc_vapid_keys vapid;
pushc_send_req req = {0};
pushc_send_resp resp = {0};

pushc_sub_keys_generate(&sub);
pushc_vapid_keys_generate(&vapid);

req.endpoint = "https://updates.push.services.mozilla.com/wpush/v2/...";
req.p256dh_b64url = "<subscription p256dh>";
req.auth_b64url = "<subscription auth>";
req.payload = (const uint8_t *)"hello";
req.payload_len = 5;
req.ttl = 60;
req.vapid = &vapid;
req.vapid_sub = "mailto:admin@example.com";

if (pushc_webpush_send(&req, &resp) == PUSHC_OK) {
    /* resp.http_status, resp.body */
}
pushc_send_resp_free(&resp);
```

## 接收示例（Autopush WS）

```c
pushc_ws *ws = NULL;
pushc_ws_cfg cfg = {0};
char uaid[128] = {0};
char endpoint1[1024] = {0};
char endpoint2[1024] = {0};
pushc_msg msg = {0};

cfg.endpoint = "wss://push.services.mozilla.com/";
pushc_ws_connect(&cfg, &ws);
pushc_ws_hello_ex(ws, "", NULL, 0, uaid, sizeof(uaid), 15000);
if (pushc_ws_uaid_changed(ws)) {
    /* 服务端更换 UAID：丢弃旧 UAID 下的 channelIDs/version，重新 hello/register。 */
}
pushc_ws_register_ex(ws, "<chid-1>", endpoint1, sizeof(endpoint1), 15000);
pushc_ws_register_ex(ws, "<chid-2>", endpoint2, sizeof(endpoint2), 15000); /* 同一 ws 可多频道 */

if (pushc_ws_recv(ws, &msg, 30000) == PUSHC_OK) {
    if (msg.type == PUSHC_MSG_NOTIFICATION) {
        uint8_t *plain = NULL; size_t plain_len = 0;
        pushc_webpush_decrypt(&sub, msg.data, msg.data_len, &plain, &plain_len);
        pushc_ack ack = { msg.chid, msg.version };
        pushc_ws_ack_many(ws, &ack, 1); /* 或一次批量 ack 多条 */
        pushc_free(plain);
    } else if (msg.type == PUSHC_MSG_ERROR) {
        /* 服务端 error；msg.raw_json 保留原始内容。 */
    }
}
pushc_msg_free(&msg);
pushc_ws_close(ws);
```

## API 说明

- `pushc_curl_check`：检查运行期 libcurl 版本与 `https/ws/wss` 能力。
- `pushc_sub_keys_generate` / `pushc_vapid_keys_generate`：生成 P-256 订阅密钥/VAPID 密钥。
- `pushc_webpush_encrypt` / `pushc_webpush_decrypt`：RFC 8291 `aes128gcm` 加解密。
- `pushc_vapid_build_auth`：构造 VAPID `Authorization`/`Crypto-Key` 头。
- `pushc_webpush_send`：发送 Web Push 请求。
- `pushc_ws_connect` / `pushc_ws_close`：建立/关闭 WebSocket。
- `pushc_ws_hello_ex`：hello，返回 UAID；`pushc_ws_uaid_changed` 表示 UAID 已变化。
- `pushc_ws_register_ex` / `pushc_ws_unregister_ex`：带超时的 register/unregister，并校验响应。
- `pushc_ws_recv`：接收 `notification/ping/register/hello/error`；队列满返回 `PUSHC_ERR_LIMIT`。
- `pushc_ws_ack_many`：批量 ack。

### WebSocket 协议契约

- hello 响应必须是 `messageType=hello`，`uaid` 非空；若带 `status`，必须为 `200`，否则 `PUSHC_ERR_PROTO`。
- register 响应必须是 `messageType=register`，`status=200` 且 `pushEndpoint` 非空，否则 `PUSHC_ERR_PROTO`。
- unregister 响应必须是 `messageType=unregister` 且 `status=200`，否则 `PUSHC_ERR_PROTO`。
- 等待 hello/register/unregister 期间，若收到 `messageType=error`，立即返回 `PUSHC_ERR_PROTO`；该 error 消息保留在队列中，随后可由 `pushc_ws_recv` 以 `PUSHC_MSG_ERROR` 取出。
- 等待期间收到的 notification/ping 等消息按到达顺序入队；入站队列上限 `PUSHC_WS_QUEUE_MAX`（256），超限返回 `PUSHC_ERR_LIMIT`。
- 发送遇到 `CURLE_AGAIN` 时等待 socket 可写，最长 5 秒；超时返回 `PUSHC_ERR_TIMEOUT`。
- UAID 变化时应用必须丢弃旧 UAID 下的 channelIDs/version，重新 hello/register。

## V 封装

`pushc.v` 为单文件 V 封装，直接绑定 C SDK，不重复实现加密/协议。

```bash
cd /home/gzleo/aprog/touse/pushc
make vobjs
v test .
```

```v
import pushc

sub := pushc.generate_sub_keys()!
vapid := pushc.generate_vapid_keys()!
resp := pushc.send(pushc.SendRequest{
	endpoint: 'https://updates.push.services.mozilla.com/wpush/v2/...'
	p256dh_b64url: '<p256dh>'
	auth_b64url: '<auth>'
	payload: 'hello'.bytes()
	ttl: 60
	vapid: vapid
	vapid_sub: 'mailto:admin@example.com'
})!
println(resp.http_status)
```

## C3 封装

`pushc.c3` 为单文件 C3 封装，直接绑定 C SDK。

```bash
cd /home/gzleo/aprog/touse/pushc
make c3-test
```

## 注意事项

- 本 SDK 只实现 Mozilla Autopush UA 的 WebSocket 接收路径；无官方 UA HTTP long-poll 接收依据。
- 同一 `pushc_ws` 可注册多个 channel；`recv` 通过 `msg.chid` 分发。`hello/register/unregister` 内部做响应匹配，穿插的 notification/ping 会入队，避免多频道时误判。
- 当前 WS API 按单连接单线程使用设计；并发收发需外部同步。
- `curl` WebSocket 支持在旧版本中不完整，运行期低于 7.86.0 或缺少 `ws/wss` 时 WS API 返回 `PUSHC_ERR_UNSUPPORTED`。
- 入站队列上限为 256；应用应持续 `recv` 消费，避免长期积压导致 `PUSHC_ERR_LIMIT`。
- 发送/接收的密钥、UAID、channelID 应由应用持久化；UAID 变化后需要重新注册频道。
- 代理默认走环境变量；需要强制指定时设置 `pushc_send_req.proxy` / `pushc_ws_cfg.proxy`。
- 示例中的网络 demo 需要真实 Mozilla Push 服务与有效订阅。

## 参考资料

- RFC 8030 Generic Event Delivery Using HTTP Push: https://www.rfc-editor.org/rfc/rfc8030
- RFC 8291 Message Encryption for Web Push: https://www.rfc-editor.org/rfc/rfc8291
- RFC 8292 Voluntary Application Server Identification (VAPID): https://www.rfc-editor.org/rfc/rfc8292
- Mozilla Autopush HTTP Endpoints: https://mozilla-services.github.io/autopush-rs/http.html
- Mozilla Push Service: https://mozilla-push-service.readthedocs.io/en/latest/
- cJSON: https://github.com/DaveGamble/cJSON
- libcurl WebSocket: https://curl.se/libcurl/c/libcurl-ws.html
