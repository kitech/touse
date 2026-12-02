# wolai — 我来 Web 内部 API

仅提供 API 层封装，不接入 XpiMerge 插件 / UI / 事件处理。基于 `vcp.curlv`，并统一走 `touse/webapi` 的浏览器头与 Cookie/Bearer 处理。

## 认证

浏览器 Cookie：`isg`、`token`、`wolai_client_id`（完整 Cookie 串直接透传）。
请求头补 `Origin/Referer`、`host`、`Sec-Fetch-Dest/Site/Mode`、`wolai-*`（含 `wolai-client-version`）、
`x-client-*`、`reqId`。响应按数字 `code` 校验（`1000` 或 `0` 为成功）。
签名文件/图片下载需先调 `getSignedDisplayUrl` 换临时 URL。

## 已封装接口

- `POST /v1/authentication/user/getUserInfo`
- `POST /v1/workspace/getTeams` · `/workspace/getWorkspace` · `/workspace/getWorkspacePages`
  - 后两者 body 用 `{"spaceId":"..."}`（`workspaces(space_id)` / `workspace_pages(space_id)`）
- `POST /v1/exportMarkdown` · `/v1/exportHtml`
  - body `{pageId,pageTitle,options:{recoverTree:true,generateToc:"all",includeSubPage}}`
  - `export_markdown(page_id,page_title,include_sub_page)` / `export_html(...)` 返回 `data` 中的下载 URL
  - 导出为异步任务，服务端可能返回“导出频率过快”，需延时重试
- `POST /v1/file/getSignedDisplayUrl`（multipart：filename/bucket/blockId）
- 写页面路径通过 `Client.create_path`、`Client.update_path` 覆盖，需抓包校准

## 参考来源（同一来源只列一行）

| 来源 | 覆盖内容 |
|---|---|
| https://github.com/tengfei-xy/wolai | `user.go`（getUserInfo）、`team.go`（getTeams）、`workspace.go`（`spaceId`、getWorkspace、getWorkspacePages、完整请求头含 host/reqId/wolai-client-version）、`md.go`/`html.go`（导出参数与下载 URL）、`README.md`（Cookie 配置格式） |
| https://github.com/lennonli/wolai-downloader/blob/main/references/api_reference.md | `getSignedDisplayUrl` multipart 流程、403 原因与签名 URL |
| https://github.com/WuChaoli/wolai-mcp | 官方 Open API 路径说明（需 App ID/Secret，本模块不用） |

## 未决点

写页面/块端点未公开，需浏览器 Network 抓包后填 `create_path` / `update_path`；
导出的下载 URL 有效期与频率限制需按服务端提示重试。
