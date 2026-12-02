# ntfyc

ntfy（https://ntfy.sh）C 客户端 SDK，源码形式交付。

- 发布：HTTP POST 到 topic（支持常用 headers/auth）
- 订阅：JSON stream（`/json`）与 poll（`poll=1`），支持同实例多 topic
- 代理：显式 `proxy` 或环境变量
- 依赖：libcurl + `../3rdparty/cJSON`（不复制 cJSON）
- 与 `pushc` 分离：`pushc` 是 Mozilla Web Push/Autopush；`ntfyc` 是 ntfy pub/sub

## 构建

```bash
cd /home/gzleo/aprog/touse/ntfyc
make test
make examples
make vobjs
make vtest
make c3-test
```

## 目录

```text
ntfyc/
  include/ntfyc.h
  src/ntfyc_internal.h
  src/ntfyc_proto.c
  src/ntfyc_http.c
  tests/
  examples/
  ntfyc.v
  ntfyc_test.v
  ntfyc.c3
  ntfyc_test.c3
  Makefile
```

## API

- `ntfyc_publish` / `ntfyc_publish_resp_free`
- `ntfyc_poll` / `ntfyc_msgs_free`
- `ntfyc_subscribe_json`（回调返回 0 继续，非 0 停止）
- `ntfyc_parse_msg_json`（低层 JSON 消息解析）
- `ntfyc_msg_free`、`ntfyc_errstr`、`ntfyc_version`

## 多 topic 订阅

`ntfyc_sub_req.topic` 支持逗号分隔：

```c
ntfyc_sub_req req = {0};
req.base_url = "https://ntfy.sh";
req.topic = "topic-a,topic-b";
req.since = "all";
req.poll = 1;
ntfyc_poll(&req, &msgs, &nmsgs);
```

C 层按 topic 逐段转义后用逗号拼接；逗号保留为多 topic 分隔符，因此
`a,b` 表示两个 topic，而 topic 内的空格、`/` 等字符会正常转义。
`ntfyc_subscribe_json` 同样支持多 topic，回调里按 `msg->topic` 分发。

## 代理

- `ntfyc_publish_req.proxy` / `ntfyc_sub_req.proxy` 非空时显式使用该代理。
- `NULL` 或空串时回退环境变量：
  - `https://`：`https_proxy` > `HTTPS_PROXY` > `all_proxy` > `ALL_PROXY`
  - `http://`：`http_proxy` > `HTTP_PROXY` > `all_proxy` > `ALL_PROXY`
  - `ws://` / `wss://` 预留，当前分别回退到 http/https 与 all_proxy/ALL_PROXY。
- 示例程序读取 `NTFYC_PROXY` 环境变量并填入 `req.proxy`。

## V 封装（单文件）

```bash
make vobjs
v -stats test .
# 或
make vtest
```

```v
import ntfyc

msg := ntfyc.parse_msg_json('{"id":"1","event":"message","topic":"t","message":"hi"}')!
println(msg.message)
```

暴露：`version/errstr/parse_msg_json/publish/poll/subscribe_json`。

`subscribe_json(req, cb)` 的回调类型为 `ntfyc.MessageCallback = fn (Message) int`，
返回非 0 停止订阅：

```v
fn on_msg(msg ntfyc.Message) int {
	println(msg.topic + ': ' + msg.message)
	return 0
}

ntfyc.subscribe_json(ntfyc.SubRequest{
	topic: 'a,b'
	since: 'all'
}, on_msg)!
```

V 回调中的字符串由 V 管理，回调返回后仍可安全保存；底层 C 消息在桥接层已转换。

## C3 封装（单文件）

```bash
make c3-test
```

```c3
import ntfyc;

fn void main()
{
    ntfyc::Message? msg = ntfyc::parse_msg_json("{\"id\":\"1\",\"event\":\"message\"}");
    if (catch err = msg) return;
    defer msg.free();
}
```

暴露：`version/errstr/parse_msg_json/publish/poll/subscribe_json`，`@test` 通过
`compile-test` 运行。C3 文件不含 `main()`，可作为源码导入其他 C3 项目。

`subscribe_json(req, cb)` 的回调类型为 `ntfyc::MessageCallback = fn CInt(Message*)`，
返回非 0 停止订阅：

```c3
fn CInt on_msg(Message* msg)
{
    io::printfn("%s: %s", msg.topic, msg.message);
    return 0;
}

ntfyc::subscribe_json(ntfyc::SubRequest{
    .topic = "a,b",
    .since = "all",
}, &on_msg);
```

注意：C3 回调收到的 `Message` 字符串在回调返回后释放；需要长期保存时请自行复制。
`PublishResponse` 使用后需 `resp.free()`；`poll` 返回的 `Message[]` 需释放元素与数组
（可用 `free_messages(msgs)`）。C3 `PublishRequest/SubRequest` 字段为 `ZString/零值`，
无 V 默认 `base_url`，调用方需显式设置 `base_url/topic` 等必要字段；传给 C 的
`String -> ZString` 参数应保证空终止（字面量通常可用）。

## 说明 / 已知缺口

- 当前版本 `0.2.0`。
- 已做：多 topic 路径编码、代理显式/环境变量、header/auth CRLF 与长度检查、
  publish `Content-Type: text/plain; charset=utf-8`、`CURLOPT_NOSIGNAL`、
  `ntfyc_subscribe_json` 非 2xx 不触发消息回调、poll 默认 timeout
  （`poll=1` 且未设置时默认 15000ms）。
- 未实现：SSE/raw/WS 订阅、附件二进制上传、ntfy E2E 加密、高级 JSON publish 全字段、
  自动重连、独立代理认证字段、TLS/CA 细粒度配置。
- 测试：当前为本地单元测试（proto + transport：URL/多 topic/HTTP 状态/代理环境变量），
  无本地 mock HTTP/代理集成测试；真实网络 demo 需要 ntfy 服务可达。
- 运行时注意：使用 libcurl，多线程场景需遵循 libcurl 全局初始化/句柄使用约定。
- 错误行为：HTTP 非 2xx 返回 `NTFYC_ERR_HTTP`，publish 响应仍可能保留 body/id/time
  （若可解析）；订阅在非 2xx 时不回调消息。
- 跨平台注意：C 结构中 `time/expires/http_status/timeout_ms` 使用 `long`，
  V 封装按 `i64` 声明；在 LLP64（如 Windows）下宽度不一致，后续可统一为 `int64_t`。
