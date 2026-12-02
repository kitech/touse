# shimo — 石墨文档 Web 内部 API

仅提供 API 层封装，不接入 XpiMerge 插件 / UI / 事件处理。基于 `vcp.curlv`，并统一走 `touse/webapi` 的浏览器头与 Cookie/Bearer 处理。

## 认证

浏览器会话 token → `Authorization: Bearer <token>`（`/lizard-api/*`、`/sdk/v2/*`）；
`/api/sas/*` 改用裸 token（`Authorization: <token>`，由 `sas_web()` 处理）。
另需 `x-shimo-api-key`（默认值取自 rush-shimo-cli，可用 `set_api_key()` 覆盖）。
base 默认 `https://shimo.im`，企业实例可传 `new_with_token()`/`new_with_base()` 指定。

## 已封装接口

- `GET /lizard-api/users/me`
- `GET /lizard-api/files[?folder=]` · `/lizard-api/files/recent` · `/lizard-api/files/{id}`
- `GET /sdk/v2/collab-files/{id}/plain-text`
- `GET /lizard-api/files/{id}/content`（表格）
- `GET /api/sas/files/{id}/sheets/values?range=`（裸 token）
- `GET /sdk/v2/collab-files/{id}/doc-sidebar-info?pageSize=20`（`doc_sidebar_info(file_id,page_size)`，默认 20）
- `GET /sdk/v2/collab-files/{id}/mention-at-list` · `/comment-count`
- 写/传图路径通过 `Client.save_path`、`Client.upload_path` 覆盖，需自行抓包校准

## 参考来源（同一来源只列一行）

| 来源 | 覆盖内容 |
|---|---|
| https://github.com/kanyun-inc/rush-shimo-cli | `src/client.ts`：Bearer 与 `/api/sas/*` 裸 token 分层、users/me、files、files/recent、files/{id}、plain-text、content、sheets/values、`doc-sidebar-info?pageSize=20`、mention-at-list、comment-count；`src/config.ts`：base、默认 api key、token 来源 |
| https://github.com/pine-chen/shimo-mcp | 浏览器登录态文件 `~/.shimo-mcp/auth/shimo.json` |
| https://shimo.im/help/articles/AVKGCDV2ABOGS.html | 官方说明：个人版不开放 API |
| https://open.shimo.im/docs/SDK-3.12/apis | 中台 SDK 接口格式参考（个人版不适用） |

## 未决点

个人版写文档/图片上传端点未公开，`save_path` / `upload_path` 需在浏览器 Network 中抓包后填入。
