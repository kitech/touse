# flomo — flomo Web 内部 API

仅提供 API 层封装，不接入 XpiMerge 插件 / UI / 事件处理。基于 `vcp.curlv`，并统一走 `touse/webapi` 的浏览器头与 Cookie/Bearer 处理。

## 认证

`login(email,password) !string` 返回 `data.access_token`（失败抛带数字 `code` 的错误）。
请求头 `Authorization: Bearer <token>`，并带 `platform: Web`、`device-id`、`device-model`。
可选 Cookie 透传（写入 `web.cookie`）。

## 已封装接口

- `POST /api/v1/user/login_by_email` — 返回 token
- `GET  /api/v1/user/me`
- `GET  /api/v1/memo/latest_updated_desc?limit=`
- `GET  /api/v1/memo/updated/?limit=&latest_updated_at=&latest_slug=&tz=`
- `GET  /api/v1/memo/{slug}` · `GET /api/v1/memo/{slug}/recommended`
- `GET  /api/v1/tag/tree` · `POST /api/v1/tag/rename`
- `PUT  /api/v1/memo`（创建）· `PUT /api/v1/memo/{slug}`（更新）
  - `create_memo(content,created_at,file_ids)` / `update_memo(slug,content,pin,file_ids)`
  - `file_ids []string` 同时参与 MD5 签名（按 `file_ids[]=<id>` 展开）与 JSON body
- `DELETE /api/v1/memo/{slug}`
- `upload(path)` — 图片上传端点走 `Client.upload_path`，URL 带完整签名参数，multipart 文件字段 `file`
- 所有请求带 MD5 签名：`api_key=flomo_web`、`app_version=4.0`、`platform=web`、`webp=1`、`timestamp`；
  响应业务码按数字校验（`code != 0` 即抛错）

## 参考来源（同一来源只列一行）

| 来源 | 覆盖内容 |
|---|---|
| https://github.com/dulk-dev/flomo-cli | `docs/flomo-api-analysis.md`（login_by_email 返回 access_token、user/me 签名、PUT /memo、MD5 算法）；`flomo_cli/client.py`（数字 code 检查、latest_updated_desc、memo/updated/、memo/{slug}、create/update、delete、tag/rename） |
| https://github.com/godisabug/flomo-web-cli | 浏览器 Authorization 获取方法、端点覆盖变量、凭据配置 |
| https://github.com/partme-ai/opencli/blob/main/docs/adapters/browser/flomo.md | localStorage token、图片 CDN URL、限流说明、`file_ids` 用法 |
| https://help.flomoapp.com/advance/mcp/connect-openclaw.html | 官方 Bearer Token 格式与注销方式 |

## 未决点

固定 `sign_secret` 来自逆向分析，前端升级后可能失效；图片上传端点未公开，需抓包校准 `upload_path`
及 multipart 字段名。
