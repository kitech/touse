# wznote — 为知笔记 Web/REST API

仅提供 API 层封装，不接入 XpiMerge 插件 / UI / 事件处理。基于 `vcp.curlv`，并统一走 `touse/webapi` 的浏览器头与 Cookie/Bearer 处理。

## 认证

`POST https://as.wiz.cn/as/user/login`，body `{userId, password}`；
返回 `token`、`kbServer`、`kbGuid`、`maxAge=900`。
后续请求打 `kbServer`，头带 `X-Wiz-Token`。已持有 token 可直接 `new_with_token()`。
所有响应按信封校验 `returnCode`（数字，期望 `200`），失败抛 `returnMessage`。

## 已封装接口

- `POST /as/user/login` — 登录（`AS_URL` 固定为 `https://as.wiz.cn`）
- `GET  /ks/category/all/{kbGuid}` — 文件夹列表；`POST /ks/category/create/{kbGuid}` — 建文件夹（`{parent,child}`）
- `GET  /ks/note/list/category/{kbGuid}?start=&count=&category=&orderBy=created`（`list_notes(category,start,count)`）
- `GET  /ks/note/list/tag/{kbGuid}?tag=&start=&count=`（`list_notes_by_tag()`）
- `GET  /ks/note/download/{kbGuid}/{docGuid}?downloadInfo=1&downloadData=1`
- `GET  /ks/note/info/{kbGuid}/{docGuid}` · `/ks/note/view/{kbGuid}/{docGuid}/` · `/ks/note/abstract/{kbGuid}/{docGuid}`
- `GET  /ks/object/download/{kbGuid}/{docGuid}?objType=document|attachment|resource&objId=`（`download_object()`）
- `GET  /ks/history/list/{kbGuid}/{docGuid}?objType=&objGuid=`（`history_list()`）
- `POST /ks/note/create/{kbGuid}` — body 含 `kbGuid,title,category,html`
- `PUT  /ks/note/save/{kbGuid}/{docGuid}` — body 含 `kbGuid,docGuid,html,resources`
- `DELETE /ks/note/delete/{kbGuid}/{docGuid}/`
- `POST /ks/resource/upload/{kbGuid}/{docGuid}` — multipart 字段 `kbGuid`/`docGuid`，文件字段名 `data`
- `GET  /ks/note/attachments/{kbGuid}/{docGuid}`

## 参考来源（同一来源只列一行）

| 来源 | 覆盖内容 |
|---|---|
| https://www.cnblogs.com/drcode/p/18455353 | `AS_URL`、`returnCode=200` 信封、category/all\|create、note/list/category\|tag、note/download\|info\|view\|abstract、object/download、history/list、note/create\|save\|delete、resource/upload 的 `data` 文件字段与 note/attachments |
| https://www.wiz.cn/docs/restapi/index.html | 登录响应字段、X-Wiz-Token、kbServer/kbGuid、maxAge=900 |
| https://www.wiz.cn/wapp/pages/book/bb8f0f10-48ca-11ea-b27a-ef51fb9d4bb4/475c9ef0-4e1a-11ea-8f5c-a7618da01da2 | 官方「笔记相关」接口索引 |
| https://github.com/Shinku-Chen/wiznote-skill | 资源上传、附件等非官方补充端点 |
| https://github.com/damoncui668/wiznote-clipper | `/ks/note/create` + `X-Wiz-Token` 实战（MV3 版） |

## 未决点

token 15 分钟过期需重新 login；私有云部署时替换 `kbServer`；
`save` 返回的待上传 resource 列表需调用方自行对接 `upload_resource()`。
