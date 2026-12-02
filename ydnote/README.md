# ydnote — 有道云笔记 Web API

仅提供 API 层封装，不接入 XpiMerge 插件 / UI / 事件处理。基于 `vcp.curlv`，并统一走 `touse/webapi` 的浏览器头与 Cookie/Bearer 处理。

## 认证

浏览器登录后从 Cookie 取 `YNOTE_CSTK`、`YNOTE_LOGIN`、`YNOTE_SESS`；
`YNOTE_CSTK` 同时作为每个请求的 `cstk` query 参数。不使用 OAuth / ConsumerKey。
`self()` 用 `GET /yws/api/self?method=get` 检查登录态并返回原始 JSON。

## 已封装接口

- `GET  /yws/api/self?method=get` — 当前用户信息（`self()`）
- `POST /yws/api/personal/file?method=listEntireByParentPath&path=/` — 根目录全部条目（`root() ![]FileInfo`）
- `POST /yws/api/personal/file/{id}?method=listPageByParentId` — 列目录
- `GET  /yws/api/personal/file/{id}?method=getById` — 文件详情
- `POST /yws/api/personal/sync?method=push`（表单）— 建目录 / 建笔记 / 存笔记
  - `dir=true` 建目录；`dir=false` + `bodyString` 建/存笔记；`fileId` 存在即为更新
  - `createDir/createNote/saveNote` 内部生成 `WEB` 前缀 `fileId`，时间字段为秒级 `unix()`
- `POST /yws/mapi/personal/sync`（表单 `method=delete`）— 删除
- `POST /yws/api/personal/sync?method=download`（表单）— 按 `fileId` 取原始字节（`download_file()`）
- 图片三步：`/yws/api/personal/sync/upload`（带 `File-Size`）→ `/sync/upload/{transmitId}` → `/sync?method=putResource`
  - `putResource` 的 `createTime`/`modifyTime` 为秒级；返回值优先取响应头 `url`，无头时回退 `resource_id`
- `GET /yws/res/{n}/{resourceId}` — 图片直链（`resource_url()`）

## 参考来源（同一来源只列一行）

| 来源 | 覆盖内容 |
|---|---|
| https://www.cnblogs.com/hellowshuo/p/15622128.html | `self`、listEntireByParentPath、listPageByParentId、getById、sync/push 表单字段（含 createTime/modifyTime 秒级）、sync/download、mapi/personal/sync 删除、图片三步上传与响应头 `url` |
| https://note.youdao.com/open/apidoc.html | 附件 URL 形态、数据模型与错误码（OpenAPI 文档，认证方式不同） |
| https://note.youdao.com/help-center-group/openapi_interface_demo.html | 文件上传路径风格参考（云协作版） |
| https://github.com/youdao-api/go-ynote/blob/master/ynote.go | 附件上传/下载实现参考 |

## 未决点

`domain` 参数语义（本封装固定为 `1`）、`editorVersion=1602642730000` 是否仍有效、图片响应头 `url` 是否总返回，
以及错误码 `error=207` / `duplicateFileId=20108` / `211`（版本冲突）。需真实 Cookie 实测。
