# ntfyc

ntfy（https://ntfy.sh）C 客户端 SDK，源码形式交付。

- 发布：HTTP POST 到 topic（支持常用 headers/auth）
- 订阅：JSON stream（`/json`）与 poll（`poll=1`）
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

MVP 暴露：`version/errstr/parse_msg_json/publish/poll`。`subscribe_json` 回调桥接暂未封装。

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

MVP 暴露：`version/errstr/parse_msg_json/publish/poll`，`@test` 通过 `compile-test` 运行。C3 文件不含 `main()`，可作为源码导入其他 C3 项目。

注意：`PublishResponse` 使用后需 `resp.free()`；`poll` 返回的 `Message[]` 需释放元素与数组（可用 `free_messages(msgs)`）。C3 `PublishRequest/SubRequest` 字段为 `ZString/零值`，无 V 默认 `base_url`，调用方需显式设置 `base_url/topic` 等必要字段；传给 C 的 `String -> ZString` 参数应保证空终止（字面量通常可用）。

## 说明 / 已知缺口

- MVP：已做基本 URL query 转义、header CRLF 校验、poll 默认 timeout（`poll=1` 且未设置时默认 15000ms）。
- 未实现：SSE/raw/WS 订阅、附件上传、ntfy E2E 加密、高级 JSON publish 全字段。
- V/C3 封装：`subscribe_json` 回调桥接暂未封装（MVP 仅 `version/errstr/parse_msg_json/publish/poll`）；C3 调用方需按约定释放 `Message/PublishResponse/Message[]`。
- 多 topic 订阅：topic 当前整体做 `curl_easy_escape`，逗号会被转义，`a,b` 多 topic 语义需后续细化处理。
- 测试：当前仅本地 proto 单测，缺本地 mock HTTP 集成测试；真实网络 demo 需要 ntfy 服务可达。
- 运行时注意：使用 libcurl，多线程场景需遵循 libcurl 全局初始化/句柄使用约定。
- 错误行为：HTTP 非 2xx 返回 `NTFYC_ERR_HTTP`，publish 响应仍可能保留 body/id/time（若可解析）；具体错误码映射后续可细化。
