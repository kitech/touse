# touse/http

一个 tinyhttpd 风格的阻塞式 HTTP/1.x 服务器，用 V 实现：

- `accept` 阻塞、每连接阻塞读写、一次请求后关闭连接（没有 keep-alive / pipelining）。
- 请求行与请求头由 **C 原版 picohttpparser** 解析（vendored 在 `thirdparty/picohttpparser/`）。
- 带 handler 注册、简化 JSON 请求/响应，JSON 解析失败自动 `400`。
- socket 直接调用 C 的 `socket/bind/listen/accept/recv/send`，POSIX 与 Windows 双分支，
  不依赖 `net.http`。
- `on_accept` 钩子可替换：默认每连接一个线程，也可以 inline 或接自己的线程池。
- 默认输出 nginx combined 风格的 access log，可用 `access_log` / `on_access_log` 控制。
- 内置 WebDAV class 1 读侧子集（`server.dav(...)`），XML 由系统 expat 解析，需要链接 `-lexpat`。

## 快速开始

```v
import touse.http

struct Message {
	name string
}

fn hello(mut req http.Request, mut res http.Response) ! {
	res.json(Message{ name: 'touse' })
}

fn echo(mut req http.Request, mut res http.Response) ! {
	msg := req.json[Message]()! // 失败会变成 400
	res.json(msg)
}

fn main() {
	mut server := http.new_server(http.Config{
		host: '127.0.0.1'
		port: 8080
	})
	server.get('/hello', hello)
	server.post('/echo', echo)
	server.run() or { eprintln('http: ${err}') }
}
```

运行示例：

```bash
v run http/example
curl -i http://127.0.0.1:8080/hello
curl -i -X POST -d '{"name":"v"}' http://127.0.0.1:8080/echo
```

## 监听地址（host）

- `''`：双栈通配，优先 `::`（`IPV6_V6ONLY=0`），IPv6 不可用时回退 `0.0.0.0`。
- `'0.0.0.0'` / `'::'`：明确的 IPv4 / IPv6 通配。
- IPv4/IPv6 字面量；IPv6 可带方括号，如 `'[::1]'`。
- `'localhost'`：映射到 `127.0.0.1`。
- 其他主机名：用 `getaddrinfo` 解析，端口由配置直接写入，取第一个可用地址。

## 路由与 handler

```v
pub type Handler = fn (mut req Request, mut res Response) !
```

- `server.get/post/put/patch/delete/head(path, handler)`
- `server.any(path, handler)`：匹配任意方法
- `server.route(method, path, handler)`：显式注册

匹配规则：method + path 精确匹配；`*` 匹配任意方法。
`HEAD` 没有显式路由时复用 `GET`，只发送响应头。
路径存在但方法不匹配时返回 `405`，并带 `Allow`。

## 静态文件

```v
server.static(StaticOptions{
	prefix:  '/static'     // URL 前缀
	dir:     './public'    // 本地目录
	index:   'index.html'  // 目录索引
	listing: false         // 默认 false：无 index 时 403
})!
```

- `dir` 必须存在且是目录；`prefix` 不能包含 `..`、`?`、`#`、反斜杠或控制字符；同前缀重复注册返回错误。
- 只处理 `GET` / `HEAD`，其他方法返回 `405`。
- `GET /static/sub` → `301` 到 `/static/sub/`。
- 设置 `Content-Type`、`Last-Modified`、`ETag`、`Accept-Ranges`。
- 条件请求：`If-None-Match`、`If-Modified-Since` → `304`。
- Range：单段 `bytes=start-end` / `bytes=start-` / `bytes=-suffix` → `206`；
  不可满足 → `416`；多段或非法 Range 忽略，返回 `200` 完整内容。
- 目录无 `index.html` 时：
  - `listing: false` → `403`
  - `listing: true` → HTML 目录列表
- 路径会 percent-decode，拒绝 `..`、反斜杠、`%00`，并用 `real_path` 校验不逃出根目录。
- 文件按 64 KiB 分块发送，不整体读入内存。

底层 API：

```v
server.mount('/assets', static_handler(StaticOptions{
	dir:    './assets'
	prefix: '/assets'
}))
```

## 文件管理器

`filemanager_handler` 提供一个嵌入式、服务端渲染的文件管理器，面向 NetSurf 等简单
浏览器：HTML 4.01 + CSS 2.1 子集，默认零 JavaScript，所有操作通过表单完成。

```v
server.filemanager(http.FileManagerOptions{
	root:             './data'
	prefix:           '/files'
	title:            'Files'
	read_only:        false
	allow_upload:     true
	max_edit_size:    1024 * 1024
	max_upload_size:  8 * 1024 * 1024
	realm:            'File Manager'
})!
```

也可以直接挂载：

```v
server.mount('/files', http.filemanager_handler(http.FileManagerOptions{
	root:   './data'
	prefix: '/files'
}))
```

- 功能：目录列表、下载（`Content-Disposition: attachment`）、新建目录/文件、
  查看/编辑/保存文本、上传、删除、重命名；支持 `application/x-www-form-urlencoded`
  与 `multipart/form-data`。
- 安全：每次页面带 CSRF token（Cookie + hidden field，也接受 `X-CSRF-Token`）；
  路径规范化并校验 `realpath`  containment，拒绝 `..`、`%00`、反斜杠和符号链接逃逸；
  编辑/上传有独立大小上限；写入使用同目录临时文件 + `rename` 原子替换；默认不覆盖
  已存在文件。
- `read_only: true` 隐藏并拒绝所有写操作；`allow_upload: false` 隐藏上传表单。
- 认证：`FileManagerOptions.auth` 是可选回调；也可以使用 Haddy 的静态认证包裹。

## 认证辅助

`http/auth.v` 提供 DAV / 文件管理器 / Haddy 共用的认证结构：

```v
pub struct AuthOptions {
pub:
	user, pass, bearer, path, query, ip, cookie, ua, ref string
	port      int
	via_proxy bool
	headers   map[string]string
}

pub type AuthHook = fn (auth AuthOptions) bool

pub fn auth_options(req &Request) AuthOptions
pub fn auth_unauthorized(realm string, basic bool, bearer bool, mut res Response)
pub fn auth_challenge_header(realm string, basic bool, bearer bool) string
```

`auth_options()` 解析 Basic/Bearer、客户端地址、Cookie 与常用代理头；`auth_unauthorized()`
按开关生成 `WWW-Authenticate` 并写 `401`。具体用户库、限速和审计仍由调用方负责。

## WebDAV

`server.dav()` 在挂载前缀下提供 **WebDAV class 1** 读写能力（含 dead properties），后端是本地目录：

```v
mut server := http.new_server(http.Config{
	host: '127.0.0.1'
	port: 8080
})
server.dav(http.DavOptions{
	root:   './data'   // 本地目录
	prefix: '/dav'     // URL 前缀
})!
```

`root` 必须存在且是目录；`prefix` 规则与 `server.static` 相同；同前缀重复注册返回错误。

也可以直接挂载：

```v
server.mount('/dav', http.dav_handler(http.DavOptions{
	root:   './data'
	prefix: '/dav'
}))
```

- `OPTIONS` 返回 `DAV: 1`、`Allow`、`MS-Author-Via: DAV`。
- 支持 `OPTIONS`、`GET`、`HEAD`、`PROPFIND`、`PROPPATCH`、`MKCOL`、`PUT`、`DELETE`、`COPY`、`MOVE`。
- 所有 DAV 响应带 `Cache-Control: no-cache`。
- 支持 dead properties，存储在挂载根的 `.touse-dav-props`；该路径对 DAV 客户端保留并隐藏。
- 不实现 `LOCK` / `UNLOCK` 和 class 2；保留 `DAV: 1` 只为兼容 Windows/macOS 客户端的 class 1 探测。其余未实现的扩展见文末 TODO。
- 默认无认证、无 TLS；可配置 `auth` 回调（见下文），但回调本身不提供 TLS，不要直接暴露到公网。

### 认证

`DavOptions.auth` 是可选回调，签名为 `fn (auth AuthOptions) bool`。返回 `true` 放行，
返回 `false` 统一返回 `401`：

```v
server.dav(http.DavOptions{
	root:   './data'
	prefix: '/dav'
	realm:  'touse-dav'
	auth:   fn (a http.AuthOptions) bool {
		// 来自本机反向代理 + 会话 Cookie
		if a.via_proxy && a.ip == '127.0.0.1' && a.cookie.contains('sid=valid') {
			return true
		}
		// 签名 URL（query 保持原始编码；集合根不含尾斜杠）
		if (a.path == '/dav/shared' || a.path.starts_with('/dav/shared/'))
			&& a.query.contains('sig=valid') {
			return true
		}
		// Bearer token
		if a.bearer == 'secret-token' {
			return true
		}
		// 回退到 Basic
		return a.user == 'alice' && a.pass == 'secret'
	}
})!
```

`AuthOptions` 字段：

| 字段 | 类型 | 说明 |
|---|---|---|
| `user` | `string` | Basic 用户名；无凭据、非 Basic、解析失败时为空 |
| `pass` | `string` | Basic 密码；按第一个 `:` 切分，密码可含 `:`；无凭据时为空 |
| `bearer` | `string` | 原始 Bearer token；非 Bearer、缺少或 token 为空时为空 |
| `path` | `string` | 百分号解码并规范化后的路径，不含 query；保留前导 `/`，去掉末尾 `/`（挂载根为 `/`） |
| `query` | `string` | `?` 之后的原始内容，不含 `?`，不做百分号解码 |
| `ip` | `string` | 直连对端 IP，不含端口 |
| `port` | `int` | 直连对端端口；解析失败为 `0` |
| `cookie` | `string` | 原始 `Cookie` 头；没有时为空 |
| `via_proxy` | `bool` | 带代理相关请求头时为 `true` |
| `ua` | `string` | 原始 `User-Agent` 头；没有时为空 |
| `ref` | `string` | 原始 `Referer` 头；没有时为空 |
| `headers` | `map[string]string` | 全部请求头快照；键小写，值已 `trim`，同名头按 `, ` 合并；含 `authorization` / `cookie` |

`headers` 是副本，回调中修改它不会影响本次 DAV 处理；因为包含 `Authorization` / `Cookie`，
不要把整个 map 原样写入日志。

`bearer` 是 `Authorization: Bearer` 后的原始 token，不解析 JWT，也不校验签名；由回调决定是否接受。

行为：

- 未配置 `auth`：行为与之前完全一致。
- 配置 `auth`：所有 DAV 请求（含 `OPTIONS`）都会调用回调。
- `COPY` / `MOVE` 会额外用 `Destination` 的规范化路径再调用一次回调；任一目标被拒绝都返回 `401`，
  且不会读写目标。`headers` 快照保持不变，第二次调用的 `path` 是目标路径，`query` 为空。
- 没有 `Authorization` 时 `user` / `pass` / `bearer` 为空，仍会调用回调，便于 Cookie / IP / 路径认证。
- 回调返回 `false` → `401`，不执行任何 DAV 方法。
- `basic_challenge` 默认 `true`，`bearer_challenge` 默认 `true`；`401` 的 `WWW-Authenticate` 按开关组合：
  - 都开启：`Basic realm="<realm>", Bearer realm="<realm>"`
  - 只开 `basic_challenge`：`Basic realm="<realm>"`
  - 只开 `bearer_challenge`：`Bearer realm="<realm>"`
  - 都关闭：不发送 `WWW-Authenticate`

> 升级提示：默认会同时发送 Basic 和 Bearer challenge；需要保持旧的仅 Basic 行为时设置 `bearer_challenge: false`。

- `realm` 默认 `DAV`；响应头中的 `"` 和 `\` 会转义。
- 不内置用户库、限速、审计；认证逻辑由回调负责。

`path` 与 DAV handler 使用同一套规范化规则，避免 `.`、重复 `/` 和尾斜杠差异绕过允许/拒绝规则：

| 请求路径 | `AuthOptions.path` |
|---|---|
| `/dav/a%20b.txt` | `/dav/a b.txt` |
| `/dav/./sub/` | `/dav/sub` |
| `/dav//x` | `/dav/x` |
| `/dav/` | `/dav` |
| `/dav/../secret` | 无法规范化，随后 DAV 返回 `403` |

集合的 `/dav/sub` 与 `/dav/sub/` 指向同一资源，因此回调只看到 `/dav/sub`；根挂载 `/` 仍为 `/`。
需要区分文件与集合时请使用 `PROPFIND` 结果，不要依赖尾斜杠。

`via_proxy` 只检查以下请求头是否存在且非空：`Via`、`Forwarded`、`X-Forwarded-For`、
`X-Forwarded-Proto`、`X-Real-IP`。

安全边界：

- Basic 凭据是明文，**只有套在 TLS 后面才有意义**。
- Bearer token 和 Basic 凭据一样是明文凭据，必须走 TLS，不要写入日志。
- `via_proxy`、`ua`、`ref` 都可被客户端伪造；信任边界应由前置代理保证。
- `ip` / `port` 是直连对端地址，不是 `X-Forwarded-For` 中的客户端地址。
- 密码比较、登录限速、审计由使用端负责；长期密码建议使用常量时间比较。

### PROPFIND

- 缺省 `Depth` 按 `Depth: 1` 处理；仅接受 `0` / `1`；显式 `infinity` → `403` +
  `<D:propfind-finite-depth/>`；其他值 → `400`。
- RFC 4918 §9.1 要求缺省等同 `infinity`；本实现对 class 1 客户端默认按 `1`，兼容不发送 `Depth` 的客户端。
- 空 body 等价 `allprop`；`prop` / `allprop` / `propname` 三选一，缺失或重复 → `400`。
- 内置 live 属性：`resourcetype`、`displayname`、`getcontentlength`（仅文件）、`getcontenttype`、
  `getlastmodified`、`getetag`、`creationdate`（取 `mtime`，避免 `ctime` 在复制后变化）。
- `allprop` 同时返回 dead properties；`propname` 也返回 dead 属性名。
- `allprop` 可带 `<D:include>` 追加属性；`include` 只允许与 `allprop` 组合，否则 `400`。
- 未知属性放入 `404 Not Found` 的 `propstat`；`propname` 只返回空元素名。
- `Depth: 1` 的子项按名称排序；符号链接或越界子项在 `207` 中单独返回 `403`。

### PROPPATCH 与 dead properties

- 支持 `DAV:set` / `DAV:remove`；成功返回 `207`，每个属性一个 `200 OK` 的 `propstat`。
- dead properties 按资源相对路径保存在 `<root>/.touse-dav-props`；文件格式内部使用 base64 字段，
  写入采用临时文件 + `rename` 原子替换。
- live 属性（`resourcetype`、`displayname`、`getcontentlength`、`getcontenttype`、
  `getlastmodified`、`getetag`、`creationdate`）受保护：请求中只要包含受保护属性，整个 `PROPPATCH`
  不落盘；受保护属性返回 `403` + `<D:cannot-modify-protected-property/>`，其余属性返回 `424`
  （`Failed Dependency`）。
- `PROPPATCH` 目标是目录或文件均可；目标不存在 → `404`；XML 非法、缺少 `set`/`remove`/`prop`
  或空 body → `400`。
- `DELETE` 会一并删除该资源及其子树的 dead properties。
- `COPY` 复制源子树的 dead properties；`Depth: 0` 的集合 `COPY` 只复制集合自身的属性。
  `MOVE` 移动属性并清理源；覆盖目标时先清理目标原有 dead properties。
- `.touse-dav-props`、其临时文件及子路径对 DAV 客户端保留：不出现在 `PROPFIND` 子项中，
  直接访问返回 `403`。

### URL 规范化

- 已存在的集合不带尾斜杠（如 `/dav/sub`）：
  - `GET` / `HEAD` → `301`，`Location` 与 `Content-Location` 指向规范 URL
    （如 `/dav/sub/`），query 原样保留；
  - 其他 DAV 方法直接按集合处理，成功时返回 2xx 并带
    `Content-Location: /dav/sub/`（不含 query），避免客户端在 301 后丢失方法和请求体。
- 已存在的非集合带尾斜杠（如 `/dav/index.txt/`）→ `404`，避免同一文件出现两个可访问 URL。
- 不存在的目标不做重定向：`MKCOL /dav/new` 与 `/dav/new/` 都按现有逻辑创建集合。
- `Destination` 同样先做百分号解码与规范化：
  - 不存在的文件目标带尾斜杠（`PUT` / `COPY` / `MOVE` 的源是文件）→ `409`；
    集合目标带尾斜杠是合法的，会创建集合。
  - 相对路径、非法百分号转义 → `400`；跨 origin、跨挂载前缀或路径穿越 → `502`。
  - `https` 绝对 URI 仅在请求带 `X-Forwarded-Proto: https` 时接受，否则 `502`。
- 规范化在认证之后执行；`AuthOptions.path` 始终不含尾斜杠（挂载根为 `/`）。

### 写入与移动

- `PUT`：同目录临时文件 + 原子 `rename`；新建 `201`，覆盖 `204`；带 `Content-Range` → `400`；
  目标是目录 → `405`；父目录不存在 → `409`；不存在的目标带尾斜杠 → `409`。
- `PUT` 条件请求：`If-Match` 使用强比较（`W/` 弱标签不匹配），`If-None-Match` 使用弱比较；
  `If-None-Match: *` 表示仅新建；条件不满足 → `412`，且内容与版本保持不变。
- `MKCOL`：带 body → `415`；已存在 → `405`；父目录不存在 → `409`；成功 `201`。
- `DELETE`：集合 `Depth` 非 `infinity` → `400`；删除成功 `204`；删除挂载根本身 → `403`。
  `If-Match` / `If-None-Match` / `If-Unmodified-Since` 不满足 → `412`，文件与 dead properties 均保持不变。
- `GET` / `HEAD`：`If-Match` 不满足 → `412`；`If-None-Match` 匹配 → `304`；
  `If-Unmodified-Since` 不满足 → `412`。
- `COPY` / `MOVE`：
  - 缺失 `Destination`、相对路径、非法转义 → `400`；跨 host / 跨挂载前缀 / 路径穿越 → `502`；
    源与目标相同 → `403`；`Destination` 需要认证但被拒绝 → `401`。
  - 目标在源内或源在目标内 → `409`。
  - `Overwrite` 缺省为 `T`；`F` 且目标存在 → `412`。
  - 源资源的 `If-Match` / `If-None-Match` / `If-Unmodified-Since` 不满足 → `412`，不创建或移动任何内容。
  - 覆盖先写入 `<目标>.davtmp-<nano>`；目标已存在时先 `rename` 到 `<目标>.davbak-<nano>`，
    替换成功后再删除备份；失败时回滚，旧目标不会提前丢失。
  - 新建 `201`，覆盖 `204`；部分失败返回 `207`，目标保持原样，不残留临时/备份文件。
  - 集合 `COPY` 缺省 `Depth: infinity`，也接受 `0`；集合 `MOVE` 只接受 `infinity` / 缺省，`0` → `400`。
  - `MOVE` 优先 `rename` 到临时位置，失败再递归复制并删源。
- 所有 DAV 方法都拒绝路径中任一组件为符号链接（包括父目录），返回 `403`；`PROPFIND` 子项中的
  符号链接在 `207` 中单独报告 `403`。
- `ETag` 由 `size`、`mtime` 与 `inode` 组成，覆盖同一秒内同尺寸改写也能区分。

### XML 与限制

- XML 由系统 **expat** 解析（`xml/expat/` 子包，`#flag -lexpat`），不手写解析器。
- 响应 XML（`multistatus` 与 `<D:error>`）按 2 空格缩进、逐元素换行，响应体末尾带 `\n`。
- 拒绝 `DOCTYPE`、外部实体；限制元素深度、节点数和文本总量。
- 请求 body 沿用全局 `max_body_size`（默认 8 MiB）；`Transfer-Encoding` 仍返回 `501`，没有流式 `PUT`。
- 构建需要 libexpat 开发头文件；`import touse.http` 会链接 `-lexpat`。

### 未实现的 DAV 扩展（TODO）

当前只声明 `DAV: 1` 并实现 class 1 子集，以下 RFC 扩展尚未实现；依赖这些能力的客户端会降级或失败：

- **RFC 4918 class 2 / class 3（锁定与完整 RFC 4918 兼容）**：`LOCK` / `UNLOCK`、`DAV: 2`、
  `DAV: supportedlock`、`DAV: lockdiscovery`、`If` 头中的 lock token、`Timeout` /
  `Lock-Token`；以及 class 3 要求的其余 RFC 4918 行为。
- **RFC 3253（版本控制）**：`VERSION-CONTROL`、`CHECKOUT`、`CHECKIN`、`UNCHECKOUT`、
  `MKWORKSPACE`、`UPDATE`、`LABEL`、`MERGE`、`REPORT`，以及 version-controlled
  collection、`DAV: checked-in` / `DAV: checked-out` / `DAV: version-history` 等属性。
- **RFC 3744（ACL）**：`ACL` 方法、`DAV: acl`、
  `DAV: principal-collection-set`、`DAV: supported-privilege-set`、
  `DAV: current-user-privilege-set`、`DAV: acl-principal-prop-set`。
- **RFC 4331（配额）**：`DAV: quota-available-bytes`、`DAV: quota-used-bytes`。
- **RFC 5323（搜索）**：`SEARCH` 方法、`DAV: search`、`DAV: basicsearch`、
  `DAV: query-schema-discovery`。
- **RFC 5842（绑定）**：`BIND` / `UNBIND` / `REBIND` 方法及 `DAV: bind` 合规类。
- **RFC 6578（同步）**：`REPORT` + `DAV: sync-collection`、`DAV: sync-token`。
- **RFC 3648（有序集合）**：`ORDERPATCH`、`Position` / `Ordering-Type` 头、
  `DAV: ordering-type`、`ordered-collections` 合规类。
- **RFC 4437（重定向引用）**：`MKREDIRECTREF` / `UPDATEREDIRECTREF`、
  `Apply-To-Redirect-Ref` / `Redirect-Ref` 头、`DAV: redirectref` /
  `DAV: reftarget` / `DAV: redirect-lifetime`。
- **RFC 5397（当前用户主体）**：`DAV: current-user-principal` 属性（返回当前认证用户对应的主体 URL）。
- **CalDAV / CardDAV（RFC 4791 / RFC 6352）**：日历/联系人集合与 `REPORT` 查询；
  属于上层应用协议，不在通用 HTTP/DAV 计划内。

## Request

```v
pub struct Request {
pub mut:
	method       string
	path         string      // 不含 query
	raw_target   string      // 原始 target
	query_string string      // '?' 之后的部分
	version      string      // 例如 '1.1'
	headers      map[string]string // key 为小写
	body         []u8
	remote       string
}

pub fn (r &Request) header(name string) ?string
pub fn (r &Request) body_text() string
pub fn (r &Request) json[T]() !T
```

重复的普通 header 会用 `, ` 拼接。`Content-Length` 重复、非法，或
`Transfer-Encoding` 出现时不会被静默接受。

## Response

```v
pub struct Response {
pub mut:
	status      int = 200
	headers     map[string]string
	body        []u8
	file_path   string
	file_size   i64
	file_offset i64
	file_length i64
}

pub fn (mut r Response) set_status(code int)
pub fn (mut r Response) header(name string, value string)
pub fn (mut r Response) text(body string)
pub fn (mut r Response) html(body string)
pub fn (mut r Response) json[T](value T)
pub fn (mut r Response) write(body []u8)
pub fn (mut r Response) redirect(location string)
pub fn (mut r Response) redirect_with_status(location string, status int)
pub fn (mut r Response) send_file(path string) !
pub fn (r &Response) body_len() int
```

`send_file()` 会把文件作为流式 body 发送；`body_len()` 返回实际发送的字节数
（文件响应为 `file_length`，普通响应为 `body.len`）。

服务器统一写入 `Date`（UTC）、`Server`、`Content-Length`、`Connection: close`。
body 非空且 handler 未设置 `Content-Type` 时，会按内容补默认类型（JSON / HTML / text）。
`HEAD`、`204`、`304`、`1xx` 不发送 body。
handler 返回错误时：`json2.JsonDecodeError` → `400`，其他错误 → `500`。
header 名/值里的 CR/LF 会被替换为空格，避免响应拆分。

## 自定义 on_accept

```v
pub type AcceptHook = fn (c Conn)
```

默认是 `spawn_accept`（每连接一个线程）。也可以：

```v
mut server := http.new_server(http.Config{
	on_accept: http.inline_accept // 在 accept 循环里直接处理
})
```

或者实现自己的线程池：把 `c` 放进队列，工作线程调用公开的 `c.serve()`。

```v
fn my_accept(c http.Conn) {
	queue.push(c)
}

fn worker() {
	for {
		c := queue.pop()
		c.serve()
	}
}
```

## 访问日志（access log）

默认每个响应打印一行 nginx combined 风格日志到 stdout：

```text
127.0.0.1:54321 - - [03/Dec/2026:19:47:39 +0800] "GET /hello?x=1 HTTP/1.1" 200 16 "-" "curl/8.0"
```

字段顺序与 nginx 一致：

```text
$remote_addr - $remote_user [$time_local] "$request" $status $body_bytes_sent "$http_referer" "$http_user_agent"
```

- `$remote_addr` 实际是 `host:port`（`net.Addr.str()`）。
- `$body_bytes_sent`：`HEAD`、`1xx`、`204`、`304` 记为 `0`。
- 日志里的 CR/LF/TAB/双引号会被替换，避免日志注入。
- 默认多线程写日志有互斥锁，避免行交错。
- 关闭：`http.Config{ access_log: false }`。
- 追加 `$request_time`（秒，3 位小数）：`http.Config{ access_log_request_time: true }`。
- 自定义输出（写文件、转发等）：

```v
mut server := http.new_server(http.Config{
	on_access_log: fn (e http.AccessEntry) {
		println(e.line()) // 或写入自己的 writer
	}
})
```

`AccessEntry` 暴露 `remote/method/target/version/status/body_bytes/referer/user_agent/time/duration`。

## 请求限制

| 项 | 默认值 | 超限响应 |
| --- | --- | --- |
| `max_header_size` | 16 KiB | `431` |
| `max_body_size` | 8 MiB | `413` |
| `read_header_timeout_ms` | `60000` | `408` |
| `read_timeout_ms` | `60000` | `408` |
| `write_timeout_ms` | `60000` | 关闭连接 |
| `accept_timeout_ms` | `0`（内部 200ms 轮询） | 仅用于 accept 唤醒/测试 |

- `accept_timeout_ms` 为 `0` 时内部每 200ms 轮询一次，`stop()` 最多约 200ms 生效。

- `read_header_timeout_ms`：从连接开始读到 header 完整的总时长。
- `read_timeout_ms`：从连接开始读到 body 读完的总时长（Go `ReadTimeout` 语义）。
- `write_timeout_ms`：从开始写响应到写完的总时长（Go `WriteTimeout` 语义）。
- 三者设为 `0` 表示关闭。默认值对齐 nginx 的 `client_header_timeout` / `client_body_timeout` / `send_timeout`。
- 任何 `Transfer-Encoding` 都返回 `501`（未实现 chunked）。
- `Content-Length` 重复、非数字、负数 → `400`。
- `Expect: 100-continue` 会先发送 `100 Continue` 再读 body；其他 `Expect` → `417`。
- 请求 target 必须是以 `/` 开头的 path（或 `*`）。
- HTTP/1.1 缺少 `Host` 头返回 `400`。
- 响应始终 `Connection: close`，一个连接只处理一个请求。

## Haddy 启动器

`touse.http.haddy` 是一个 Caddy 风格的多站点启动器，用一份 Haddyfile 或 JSON 配置
组合多个站点、路由和内置 handler，并提供管理 API 与热重载。完整文档见
[`http/haddy/README.md`](haddy/README.md)。

```bash
v -skip-running haddy.vsh
./haddy http/examples/Haddyfile
```

最小 Haddyfile：

```text
{
	admin 127.0.0.1:2019
	admin_token change-me
}

127.0.0.1:8080 {
	route /files/* {
		filemanager {
			root ./public
		}
	}
	route /api/* {
		proxy {
			upstream http://127.0.0.1:9000
			strip_prefix /api
		}
	}
	route /* {
		respond {
			body "hello\n"
		}
	}
}
```

内置 handler：`static`、`dav`、`filemanager`、`proxy`、`redirect`、`respond`、`health`。
代理只支持 `http://` upstream，直接使用 `net` 的 TCP 实现 HTTP/1.1，不导入
`net.http`。管理 API 默认在 `127.0.0.1:2019`，提供 `GET /health`、`GET /status`、
`GET /config`、`POST /load`、`POST /reload`；非 loopback 监听必须配置 token。

## 构建与测试

```bash
v fmt -verify http
v test ./http ./http/haddy
v -o /tmp/touse_http_example http/example
v -skip-running haddy.vsh
```

WebDAV 需要系统 libexpat 开发包（如 Debian/Ubuntu 的 `libexpat1-dev`）；没有 expat 时
`touse.http` 无法链接。`xml/expat/` 中的 `#flag -lexpat` 会作用于最终程序。

## 目录

```text
http/
├── pico.v                 # picohttpparser C FFI + 解析结果
├── request.v              # Request
├── response.v             # Response
├── socket.v               # 跨平台 C socket 封装
├── server.v               # Server / 路由 / accept 循环 / on_accept
├── auth.v                 # AuthOptions / AuthHook / 401 challenge
├── static.v               # 静态文件 / 目录列表 / Range / 条件请求
├── filemanager.v          # 嵌入式文件管理器（HTML 4.01 + CSS 2.1，无 JS）
├── dav.v                  # WebDAV 方法 / 路由 / Destination / COPY / MOVE
├── dav_xml.v              # PROPFIND / PROPPATCH 解析、dead properties 与 multistatus 输出
├── dav_test.v             # WebDAV 测试
├── filemanager_test.v     # 文件管理器测试
├── http_test.v            # 测试
├── haddy.vsh              # -> ../haddy.vsh（Haddy 入口）
├── example/main.v         # 示例
├── examples/              # Haddyfile / haddy.json / public 示例
├── haddy/                 # 多站点启动器模块（详见 haddy/README.md）
│   ├── config.v
│   ├── haddyfile.v
│   ├── match.v
│   ├── handlers.v
│   ├── proxy.v
│   ├── launcher.v
│   ├── admin.v
│   └── haddy_test.v
└── thirdparty/picohttpparser/
    ├── picohttpparser.c   # 原样复制
    ├── picohttpparser.h   # 原样复制
    └── README.md          # 上游 README
```

WebDAV 的 XML 绑定在独立子包：

```text
xml/expat/
└── expat.v                # expat FFI 绑定与命名空间 DOM
```

## 第三方

`thirdparty/picohttpparser/` 来自 picohttpparser（Kazuho Oku 等，MIT / Perl 双许可），
`picohttpparser.c` 与 `picohttpparser.h` 为原样复制，未修改。

WebDAV 的 XML 解析使用系统 **expat**（MIT 许可）。本仓库只包含 FFI 绑定
`xml/expat/expat.v`，不 vendored expat 源码。

## 说明

- 这是 tinyhttpd 模型：简单、阻塞、每连接一个线程（默认）。适合小规模工具/内网服务，
  不适合高并发生产入口。
- Windows 分支已按 Winsock2 编写，但本仓库当前只在 Linux 上实测；Windows 需在
  目标环境用 MSVC 或 mingw 再跑一遍测试。
