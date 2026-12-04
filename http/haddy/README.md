# touse/http/haddy

`haddy` 是一个 Caddy 风格的启动器：用一份配置把多个 HTTP 站点、路由和内置 handler
组合起来，并在同一个进程里提供管理 API 与热重载。

它构建在 `touse.http` 之上，**不使用 `net.http`**：

- 每个 `listen` 只创建一个 `http.Server`，用 `mount('/')` 挂一个动态分发表。
- 路由表是只读快照，重载时整体替换；正在处理的请求继续使用旧表。
- 反向代理用原始 TCP 实现 HTTP/1.1 客户端，不引入 `net.http` / mbedtls。

## 构建与运行

```bash
# 编译 .vsh（不加任何额外编译参数）
v -skip-running haddy.vsh

# 使用示例配置
./haddy http/examples/Haddyfile

# 或直接使用默认配置：127.0.0.1:8080 返回 "haddy\n"
./haddy

# 默认把当前目录作为静态站点
./haddy --root ./public --listen 127.0.0.1:8080

# 关闭管理 API
./haddy --admin off
```

`http/haddy.vsh` 是指向仓库根目录 `haddy.vsh` 的符号链接；在 `http/` 或仓库根目录
执行 `v -skip-running haddy.vsh` 都可以，生成的二进制在仓库根目录 `./haddy`。

命令行选项：

| 选项 | 说明 |
|---|---|
| `-c, --config <path>` | Haddyfile 或 `.json` 配置；缺省查找 `./Haddyfile`、`./haddy.json` |
| `-l, --listen <addr>` | 覆盖配置中第一个站点的监听地址 |
| `-a, --admin <addr>` | 管理 API 地址，或 `off` |
| `-t, --token <token>` | 管理 API token |
| `-r, --root <dir>` | 无配置文件时用 `static` handler 服务该目录 |
| `-h, --help` | 帮助 |

值支持 `--config path`、`--config=path`、`-c path`、`-c=path` 和短选项紧跟值
`-cpath`；`--` 之后全部按位置参数处理。

## 配置模型

```v
pub struct Config {
pub mut:
	admin    AdminConfig
	sites    []Site
	base_dir string // 由 load_config 填入，JSON 中忽略
}

pub struct AdminConfig {
pub mut:
	enabled bool = true
	listen  string = '127.0.0.1:2019'
	token   string
}

pub struct Site {
pub mut:
	listen string
	hosts  []string
	routes []Route
}

pub struct Route {
pub mut:
	match   Match
	handler HandlerConfig
}

pub struct Match {
pub mut:
	path    string = '/*'
	methods []string
	hosts   []string
	headers map[string]string
}
```

`HandlerConfig` 是所有内置 handler 的扁平联合，用 `type`（JSON）/ handler 名
（Haddyfile）选择：`static`、`dav`、`filemanager`、`proxy`、`redirect`、`respond`、
`health`。

兼容别名：`file_server` → `static`、`reverse_proxy` → `proxy`、`redir` → `redirect`。

## Haddyfile

```text
{
	# 可选的全局块
	admin 127.0.0.1:2019
	admin_token change-me
}

127.0.0.1:8080 {
	host localhost

	route /files/* {
		filemanager {
			root ./public
			title "Haddy Files"
			allow_upload
			auth_user admin
			auth_pass change-me
		}
	}

	route /api/* {
		proxy {
			upstream http://127.0.0.1:9000
			strip_prefix /api
			preserve_host
			timeout_ms 30000
		}
	}

	route /old/* {
		redirect {
			to "https://example.com{uri}"
			status 301
		}
	}

	route GET /health {
		health {
			body "ok\n"
		}
	}

	# 站点级简写：省略 route，直接写 handler
	static {
		root ./public
		listing
	}
}
```

规则：

- 顶层第一个 `{` 是全局块，只接受 `admin` 和 `admin_token`。
- 站点地址支持 `:8080`、`8080`、`host:8080`、`[::1]:8080`。
- 站点指令：`host`、`route <matcher> { <handler> { ... } }`，以及省略 `route` 的
  handler 简写。
- 匹配器：单个 token 是路径；两个 token 时第一个可写成 `GET,POST` 方法列表，
  第二个是路径。
- `#` 开始行注释；字符串可用单/双引号，支持 `\n`、`\r`、`\t`、`\\`、引号转义。
- `{uri}`、`{path}`、`{query}` 只用于 `redirect.to` 占位替换；如果放在未加引号的
  token 中会被 `{`/`}` 拆开，请用引号。

## JSON

```json
{
  "admin": { "enabled": true, "listen": "127.0.0.1:2019", "token": "change-me" },
  "sites": [
    {
      "listen": "127.0.0.1:8080",
      "hosts": ["localhost"],
      "routes": [
        { "match": { "path": "/files/*" },
          "handler": { "type": "filemanager", "root": "./public" } },
        { "match": { "path": "/api/*" },
          "handler": { "type": "proxy", "upstream": "http://127.0.0.1:9000" } },
        { "match": { "path": "/*" },
          "handler": { "type": "respond", "body": "fallback\n" } }
      ]
    }
  ]
}
```

`load_config` 依据扩展名选择解析器：`.json`（大小写不敏感）走 JSON，其余走 Haddyfile。
相对路径（`root`）相对于配置文件所在目录解析。

## 匹配语义

- **首个匹配的 route 生效**，顺序即配置顺序。
- 站点 `hosts` 与 route `hosts` 都必须匹配（空表示任意）。
- 路径：`/*` 是前缀匹配（`/x`、`/x/...`）；结尾单个 `*` 是前缀；其他 `*`/`?`
  走 glob；没有通配符时精确相等。
- 方法：空表示任意；`*` 表示任意；大小写不敏感。
- Host：`*.example.com` 只匹配**恰好一层**子域；空/`*` 任意。
- Header：`*` 表示存在；可带 glob；前缀 `!` 表示“缺失或不匹配”。
- 未匹配任何 route → `404 not found`。

如果 handler `prefix` 未显式设置，会从 match 路径推导：`/files/*` → `/files`，
`/*` → `/`。内置 handler 需要该前缀来剥离 URL。

## 内置 handler

| type | 主要字段 | 说明 |
|---|---|---|
| `static` | `root`、`prefix`、`index`、`listing` | 静态文件、目录列表、Range、条件请求 |
| `dav` | `root`、`prefix`、`realm` | WebDAV class 1 读写 |
| `filemanager` | `root`、`prefix`、`title`、`read_only`、`allow_upload`、`max_edit_size`、`max_upload_size` | 服务端渲染文件管理器（HTML 4.01 + CSS 2.1，无 JS） |
| `proxy` | `upstream`、`strip_prefix`、`preserve_host`、`timeout_ms` | HTTP/1.1 反向代理（仅 `http://`） |
| `redirect` | `to`、`status` | 302/301 等重定向，支持 `{uri}`/`{path}`/`{query}` |
| `respond` | `status`、`body`、`headers` | 直接返回固定内容 |
| `health` | `status`、`body`、`headers` | 健康检查，默认 `ok\n` |

所有 handler 还支持：

- `header <name> <value>`：在响应上追加/覆盖 header；可重复。
- `auth_user` / `auth_pass` / `auth_bearer`：通用静态认证。
- `basic_challenge` / `bearer_challenge`：控制 `401` 的 `WWW-Authenticate`。

认证包裹顺序：先执行 handler，再加 `headers`，最后是认证。也就是说认证失败会覆盖
handler 的响应；认证通过后 header 才生效（实际实现是 `with_headers` 包在
`with_auth` 内层，因此 header 同时作用于成功响应和认证失败响应）。

## 反向代理限制

代理在 `proxy.v` 中实现，直接用 `net.dial_tcp` 发送 HTTP/1.1 请求：

- 只支持 `http://` upstream；`https://` 在请求时返回 `502`，并说明 TLS 不可用。
- 请求使用 `Connection: close`；响应支持 `Content-Length`、`chunked` 和读到 EOF
  三种 body 读取方式。
- 请求/响应都会过滤 hop-by-hop header（`connection`、`transfer-encoding`、
  `content-length` 等）。
- `touse.http.Response` 每个 header 只保存一个值：响应中的多个 `Set-Cookie`
  只会转发最后一个。
- `timeout_ms` 同时用于连接读写超时；`preserve_host` 保留客户端 `Host`，否则使用
  upstream 的 host。
- `tls_verify` 目前无作用（因为没有 TLS）。

## 管理 API

默认监听 `127.0.0.1:2019`。非 loopback 地址**必须**配置 `admin.token`，否则
`validate()` 拒绝启动。

认证方式（二选一）：

```bash
curl -H 'X-Admin-Token: change-me' http://127.0.0.1:2019/health
curl -H 'Authorization: Bearer change-me' http://127.0.0.1:2019/health
```

| 方法 | 路径 | 说明 |
|---|---|---|
| `GET` | `/health` | `{"status":"ok"}` |
| `GET` | `/status` | 站点数、监听列表、admin 地址 |
| `GET` | `/config` | 当前完整配置（JSON） |
| `POST` | `/load` | 用请求体替换配置并热应用 |
| `POST` | `/reload` | 重新读取启动时的配置文件并热应用 |

`/load` 的 body 是 JSON（`Content-Type` 含 `json` 或以 `{` 开头）或 Haddyfile。
相对路径以配置文件目录（无配置文件时用进程 cwd）为基准。

热重载行为：

- 已有 `listen`：只替换路由表，端口不变，不中断监听。
- 新增 `listen`：启动新监听。
- 删除 `listen`：停止旧监听并等待线程退出。
- 校验失败时返回 `400`，旧配置继续服务。

## 测试

```bash
v test http/haddy/
v -stats test http/haddy/
```

测试覆盖：`parse_listen`、JSON/Haddyfile 解析、匹配器、upstream 解析、内置 handler
（static/redirect/respond/health/filemanager）、真实 TCP 代理、管理 API 鉴权与
`/load`、`/reload` 热重载、示例配置校验。

## 文件

```text
http/haddy/
├── config.v       # Config/Site/Route/Match/HandlerConfig、JSON/Haddyfile 入口、校验
├── haddyfile.v    # Haddyfile tokenizer/parser
├── match.v        # 路由/路径/host/header 匹配
├── handlers.v     # build_handler、static/dav/filemanager/proxy/redirect/respond/health、包装
├── proxy.v        # 原始 TCP HTTP/1.1 反向代理
├── launcher.v     # RouteStore、Launcher、per-listen Server、热替换
├── admin.v        # 管理 API 与鉴权
└── haddy_test.v   # 测试
```

相关：`http/filemanager.v`、`http/auth.v`、`http/static.v`、`http/dav.v`。
