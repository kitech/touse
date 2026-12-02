# flowus — FlowUs Web/API

仅提供 API 层封装，不接入 XpiMerge 插件 / UI / 事件处理。基于 `vcp.curlv`，并统一走 `touse/webapi` 的浏览器头与 Cookie/Bearer 处理。

## 认证

`Authorization: Bearer <token>`（设置 → 集成 → 创建机器人集成）。
V2 base `https://api.flowus.cn`，前缀 `/v2`。

## 已封装接口

- `GET  /v2/users/me`（连通性检查）
- `POST /v2/search`
- `GET  /v2/pages/{id}` · `GET /v2/blocks/{id}/children`
- `GET  /v2/pages/{id}/content/markdown`
- `POST /v2/pages` — `title` 为 `RichTextInput[]`，`children` 为 `paragraph` 块数组；
  `create_page(parent_id,title,children)`；`create_page_markdown(parent_id,title,markdown)`（与 `children` 互斥）
- `POST /v2/blocks/{id}/children` — `children` 同样转 paragraph 块
- `POST /v2/files/upload-url` — 请求体 `{filename,content_type,content_length,parent:{type:"page_id",page_id}}`；
  `upload_url(...,page_id) !UploadTicket` 返回 `upload_url`/`oss_name`/`file_url`/`content_length`/`parent`/`headers`

上传：`upload(ticket,path)` 对 `ticket.upload_url` 做预签名 `PUT`，原样回传 `ticket.headers`
（含 `Content-Type`、`x-cos-callback`），且**不带本站 Bearer**；成功后再把 `oss_name` 与 `size` 传给文件/图片块接口。

## 参考来源（同一来源只列一行）

| 来源 | 覆盖内容 |
|---|---|
| https://flowus.cn/developer-api/v2/zh/getting-started/overview | V2 base、Bearer 认证、接口分类、search、pages、blocks、markdown 读取 |
| https://flowus.cn/developer-api/v2/zh/getting-started/authentication-and-scopes | Bearer 严格格式、免费计划 403、401/403 排查 |
| https://flowus.cn/developer-api/v2/zh/getting-started/make-your-first-request | `/v2/users/me` 连通性检查 |
| https://flowus.cn/developer-api/v2/zh/write/create-page | `POST /v2/pages`、title 用 `RichTextInput[]`、children 块、幂等键 |
| https://flowus.cn/developer-api/v2/zh/advanced/file-upload | `/v2/files/upload-url` 必填 `content_length`/`parent`、预签名 PUT 回传 headers（含 `x-cos-callback`）、MIME 白名单、100MB 限制 |
| https://flowus.cn/developer-api/v2/zh/reference/openapi | OpenAPI 元数据路由（`CreatePageRequestInput` / `FileUploadRequest` schema） |
| https://flowus.cn/share/2ae7e334-147f-4eae-b318-10aa1d19804a | `GET /blocks/{pageId}/children` 分页参数 |
| https://github.com/next-space/flowus-api-sdk | 官方多语言 SDK、字段与块类型模型 |

## 未决点

免费计划对 V2 返回 403 是服务端限制，本模块不绕过；网页版内部接口未找到可靠公开资料。
上传成功后创建 file/image 块的接口本模块未封装，需调用方按 `oss_name` + `size` 自行构造块请求。
