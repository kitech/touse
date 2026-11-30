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
  Makefile
```

## API

- `ntfyc_publish` / `ntfyc_publish_resp_free`
- `ntfyc_poll` / `ntfyc_msgs_free`
- `ntfyc_subscribe_json`（回调返回 0 继续，非 0 停止）
- `ntfyc_parse_msg_json`（低层 JSON 消息解析）
- `ntfyc_msg_free`、`ntfyc_errstr`、`ntfyc_version`

## 说明 / 已知缺口

- MVP：已做基本 URL query 转义、header CRLF 校验、poll 默认 timeout（`poll=1` 且未设置时默认 15000ms）。
- 未实现：SSE/raw/WS 订阅、附件上传、ntfy E2E 加密、高级 JSON publish 全字段。
- 多 topic 订阅：topic 当前整体做 `curl_easy_escape`，逗号会被转义，`a,b` 多 topic 语义需后续细化处理。
- 测试：当前仅本地 proto 单测，缺本地 mock HTTP 集成测试；真实网络 demo 需要 ntfy 服务可达。
- 运行时注意：使用 libcurl，多线程场景需遵循 libcurl 全局初始化/句柄使用约定。
- 错误行为：HTTP 非 2xx 返回 `NTFYC_ERR_HTTP`，publish 响应仍可能保留 body/id/time（若可解析）；具体错误码映射后续可细化。
