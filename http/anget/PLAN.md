# anget 后台下载应用 — 实施计划

## 目标

在 `http/anget/` 实现一个后台下载应用，挂载在 `/anget/`：

- 默认页面为任务页面（列表 + 详情 + 设置）。
- 提供 HTTP API：页面调用，其他 app 可用 curl 添加任务。
- 后端可插拔：`libcurl`（默认）与 `aria2c`（RPC 守护进程）。
- 前端 HTML/CSS/JS 分为独立文件，编译时 `$embed_file` 嵌入 exe。
- 前端必须兼容 Opera 12.16（Presto 2.12）：ES5.1、CSS 2.1、HTML4 元素。
- `haddy.vsh` 增加 `--noanget` 开关控制是否启动。

## 已确认决策

| 项 | 决定 |
|---|---|
| 目录 | `http/anget/`（模块 `touse.http.anget`） |
| URL 前缀 | `/anget/` |
| 持久化/断点续传 | 需要 |
| aria2 后端 | 常驻 RPC 守护进程 |
| libcurl 后端 | 每任务一个 `Curl` 实例（`vcp/curlv`） |

## 目录与文件

```
http/anget/
├── PLAN.md            # 本文档
├── anget.v            # handler 入口与 /anget/ 路由分发
├── anget_api.v        # HTTP API v1
├── anget_task.v       # Task、状态机、TaskManager、持久化
├── anget_queue.v      # 队列与并发调度
├── anget_backend.v    # Backend 接口与注册
├── anget_libcurl.v    # libcurl 后端（默认）
├── anget_aria2.v      # aria2 JSON-RPC 后端
├── anget_config.v     # 服务器配置 schema 与读写
├── anget_render.v     # $embed_file 前端资源
├── anget.html         # 任务页面
├── anget.css
└── anget.js
```

数据与配置（默认 `~/anget/`，可用 `--anget-dir` 覆盖）：

```
~/anget/config.json
~/anget/tasks.json
~/anget/anget.log
~/anget/<下载的文件>     # 下载目录默认就是数据目录本身，可在设置中修改
```

下载目录默认等于 anget 数据目录（不是 `downloads/` 子目录）。

## 架构

```
haddy Launcher ──mount──► anget.Handler
                              │
                    ┌─────────┴─────────┐
                    │   TaskManager     │
                    │  (mutex + rev)    │
                    │   Queue/Scheduler │
                    └─────────┬─────────┘
           ┌──────────────────┴──────────────────┐
           │                                     │
    LibcurlBackend                         Aria2Backend
  (每任务一个 Curl + 线程)              (aria2c --enable-rpc + JSON-RPC)
```

- 所有共享状态由 `sync.Mutex` 保护；`rev` 每次变更自增。
- 调度器从等待队列取任务，受 `max_concurrent` 限制。
- 后端接口：

```v
pub interface Backend {
	name() string
	available() bool
	add(task &Task) !
	pause(id string) !
	resume(id string) !
	cancel(id string) !
}
```

## API v1

基础：`/anget/api/v1/`，响应 `application/json; charset=utf-8`，`Cache-Control: no-store`。

- UI 请求：`application/x-www-form-urlencoded`（Opera 12 原生支持）。
- 其他 app：同上或 `application/json`。

信封：

```json
{"ok":true,"data":...,"rev":42}
{"ok":false,"error":{"code":"not_found","message":"..."},"rev":42}
```

认证：启动时读取环境变量 `ANGET_TOKEN`；为空则关闭认证，非空则开启，与是否 loopback 监听无关。客户端用 `X-Anget-Token`、`Authorization: Bearer` 或 `?token=` 传入。

### 元信息

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/ping` | 版本、rev、认证状态 |
| GET | `/stats` | 总速度、各状态数量、今日下载量、运行时长 |
| GET | `/backends` | 后端可用性、版本、RPC 状态 |
| GET | `/capabilities` | 当前后端支持的选项与限制 |
| GET | `/dirs?path=` | 浏览下载目录（“保存到”选择用） |
| GET | `/log?tail=200` | 服务日志尾部 |

### 任务

| 方法 | 路径 | 参数 |
|---|---|---|
| GET | `/tasks` | `status`、`q`、`backend`、`sort`、`order`、`limit`、`offset`、`since` |
| POST | `/tasks` | 见下 |
| GET | `/tasks/{id}` | 详情 |
| PATCH | `/tasks/{id}` | `max_speed`、`priority`、`out`（未开始） |
| DELETE | `/tasks/{id}` | `delete_data=true` |
| POST | `/tasks/{id}/pause` | |
| POST | `/tasks/{id}/resume` | |
| POST | `/tasks/{id}/retry` | |
| POST | `/tasks/{id}/cancel` | |
| POST | `/tasks/{id}/move` | `position` 或 `before_id` |
| POST | `/tasks/{id}/update` | `PATCH /tasks/{id}` 的 Opera 兼容别名 |
| POST | `/tasks/{id}/delete` | `DELETE /tasks/{id}` 的 Opera 兼容别名 |
| GET | `/tasks/{id}/files` | 多文件列表 |
| GET | `/tasks/{id}/log?tail=100` | 日志尾部 |
| GET | `/tasks/{id}/file` | 已完成文件流（支持 Range） |
| POST | `/tasks/bulk` | `action`、`ids`（或 `filter` + `select_all=true`） |
| POST | `/tasks/clear` | `status=complete\|error\|all` |

`GET /tasks` 排序参数：

```
sort  = created | name | size | progress | speed | eta | status | priority
order = asc | desc
```

`GET /tasks` 响应为 `{tasks, total, removed, rev}`：

- `removed`：自 `since` 以来被删除的 id 列表（软删除的 tombstone）。
- 每个任务带 `updated_rev`；`limit` 有上限（默认 50，最大 200）。

`POST /tasks` 参数：`url`（必填，可重复/换行）、`out`、`backend`、`header`（可重复）、`cookie`、`referer`、`user_agent`、`proxy`、`max_speed`、`max_tries`、`pause`。任务级 `dir` 不支持，下载目录由 `/config` 的 `download_dir` 统一配置。

`POST /tasks/bulk`：

```
action     = pause | resume | retry | cancel | delete
ids        = t1,t2,t3
filter     可选：status=error&q=...（配合 select_all=true 作用于全部匹配项）
```

响应：

```json
{"ok":true,"data":{"ok":["t1","t2"],"failed":[{"id":"t3","error":"conflict"}]}}
```

示例：

```sh
curl -X POST 'http://127.0.0.1:8080/anget/api/v1/tasks' \
  -d 'url=https://example.com/a.iso' -d 'out=a.iso' -d 'max_speed=1M'

curl -X POST 'http://127.0.0.1:8080/anget/api/v1/tasks/bulk' \
  -d 'action=pause' -d 'ids=t1,t2'
```

任务对象：

```json
{"id":"t1","gid":"2089b05ecca3d829","backend":"libcurl","status":"running",
 "phase":"downloading","urls":["https://example.com/a.iso"],"out":"a.iso",
 "dir":"/data/dl","total":734003200,"done":440401920,"speed":122880,
 "avg_speed":110000,"eta":2390,"connections":1,"resumable":true,
 "priority":0,"max_speed":1048576,"error":{"code":"","message":""},
 "created":"...","started":"...","finished":"",
 "files":[{"index":1,"path":"a.iso","total":734003200,"done":440401920,
           "selected":true,"complete":false}],
 "speed_history":[122880,120000,0]}
```

状态机：

```
waiting → running → complete
   ↑         ├→ paused → running
   └─────────┼→ error → retry → waiting
             └→ canceled
```

取消/删除语义：

- `cancel`：停止下载，任务保留为 `canceled`，记录与 `.part` 保留（`delete_data=true` 才删文件）。
- `delete`：软删除。任务从默认列表移除，但 `tasks.json` 保留 tombstone（`deleted=true`、`deleted_at`），供 `since` 增量同步和历史查询（`include_deleted=true`）。
- `/tasks/clear` 或显式 purge 才物理清除 tombstone；`delete_data=true` 同时删除文件。

### 配置

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/config` | 当前值 |
| GET | `/config/schema` | `type/default/min/max/scope/restart_required` |
| PATCH | `/config` | 部分更新（UI 亦可用 POST） |
| POST | `/config/update` | `PATCH /config` 的 Opera 兼容别名 |
| POST | `/config/reset` | `key` 恢复默认 |

| 组 | 键 |
|---|---|
| engine | `backend`、`dir`、`max_concurrent`（默认 2，1–16）、`global_max_speed`、`retry_max`、`retry_wait`、`keep_partial`、`auto_retry` |
| libcurl | `user_agent`、`proxy`、`connect_timeout`、`low_speed_limit`、`low_speed_time`、`follow_redirects`、`ca_bundle` |
| aria2 | `rpc_url`、`rpc_secret`、`aria2_path`、`split`、`max_connection_per_server`、`min_split_size`、`file_allocation`、`disk_cache` |
| http | `allow_cors`、`ui_poll_default` |

运行中修改语义：

- `max_concurrent` 调高立即启动等待任务；调低不终止活动任务。
- `global_max_speed`：aria2 用 `aria2.changeGlobalOption`；libcurl 对活动任务用 pause + `setopt`，不支持则标 `restart_required`。
- `backend`、`dir`、`rpc_url` 等返回 `restart_required`。

### 页面设置（localStorage，`anget.ui`）

```json
{"view_mode":"detailed","poll_ms":1000,"page_size":50,
 "columns":["sel","name","size","progress","speed","eta","status","actions"],
 "sort":"created","order":"desc","filter":"all","theme":"dark",
 "compact":false,"confirm_delete":true,"auto_refresh":true,
 "show_speed_chart":false,"detail_hash":true}
```

- `view_mode`：`simple`（紧凑：文件名、进度、速度、状态、主操作）或 `detailed`（全部列 + 每任务副行：URL、大小、ETA、连接数、后端、错误摘要）。
- 支持导入/导出（JSON 文本框）与恢复默认。
- 详情页使用 hash 路由 `#/task/{id}`。

### 错误码

| code | HTTP | 场景 |
|---|---|---|
| `bad_request` | 400 | 缺 url、非法参数 |
| `not_found` | 404 | 任务/接口不存在 |
| `conflict` | 409 | 状态冲突、重名 |
| `backend_unavailable` | 503 | aria2c 缺失或 RPC 断线 |
| `unsupported` | 400 | 后端不支持该选项 |
| `io_error` | 500 | 磁盘错误 |
| `internal` | 500 | 其他 |

## UI 布局与交互

```
+--------------------------------------------------------------------+
| anget 下载      后端: libcurl v  3 个活动  1.2 MB/s  [简/详] [设置] |
+--------------------------------------------------------------------+
| URL: [____________________________________]  保存到: [____________] |
| 文件名: [______________]  后端: [默认 v]            [ 添加任务 ]     |
+--------------------------------------------------------------------+
| [x] 全选  全部 | 下载中 | 等待 | 已完成 | 失败      [刷新] [清除]   |
| 已选 2 项: [暂停] [继续] [重试] [取消] [删除]                        |
+--------------------------------------------------------------------+
| [x] 文件名▲ / URL          大小     进度       速度    剩余  操作    |
| [ ] file.iso               700 MB  [====60%] 120KB/s 10:00  ⏸ ✕    |
| [x] big.tar.gz             1.2 GB  [==30%]   0 B/s   --     ▶ ✕    |
| [ ] doc.pdf                2 MB    [==100%]  --      --     ✕     |
+--------------------------------------------------------------------+
| 共 5 个任务 · 总速度 0.5 MB/s · 每 1s 刷新  视图: 详细 ▾             |
+--------------------------------------------------------------------+
```

### 视图模式

- **简单模式**：一行一个任务，只显示 文件名、进度条、速度、状态、暂停/取消。
- **详细模式**：全部列，另加副行（URL、总大小、已下载、ETA、连接数、后端、错误）。
- 顶部 `[简/详]` 按钮或页脚下拉切换；保存在 `anget.ui.view_mode`。

### 主题

- **默认 dark（深色）**，可在页面设置切换 light。
- 用 `body` 上的 class（`theme-dark` / `theme-light`）切换配色，两套规则都写在 `anget.css` 中。
- 不用 CSS 变量（Presto 不支持），公共结构样式与颜色规则分开。
- 深色调：背景 `#1e1e1e`、面板 `#252526`、文字 `#d4d4d4`、边框 `#3c3c3c`、强调 `#4ea1ff`；进度条按状态着色（蓝/橙/红/绿）。

### 排序

- 点击表头切换：文件名、大小、进度、速度、剩余时间、状态、创建时间。
- 表头显示 ▲/▼；点击同一列切换 asc/desc。
- 默认 `created desc`。
- 排序策略：当前页数据在客户端排序（受 `limit` 限制的数据量小）；同时把 `sort/order` 传给 API，保证翻页与服务端一致。

### 批量操作

- 每行复选框；表头全选（作用于当前过滤结果的所有任务，配合 `select_all=true`）。
- 选择状态跨轮询保留（按任务 id 集合）。
- 操作条：暂停、继续、重试、取消、删除。
- 破坏性操作（删除/取消）弹 `confirm()`；可在页面设置关闭确认。
- 调用 `POST /tasks/bulk`，响应中逐项显示成功/失败。

### 详情视图

点击任务行 → `#/task/{id}`：文件名、URL、后端、目录、大小、进度、速度、平均速度、ETA、连接数、可续传、时间戳、错误、headers、文件列表、日志尾部、单任务限速、优先级、暂停/继续/重试/取消/删除/下载文件。

### 设置视图

- **服务器设置**：读取 `/config/schema` 动态渲染表单，保存到 `/config`；标注 `restart_required`。
- **页面设置**：视图模式、轮询间隔、每页条数、列显示、主题、确认删除、速度图表、导入/导出、恢复默认。

### 兼容性

| 项 | 结论 |
|---|---|
| JS | 仅 ES5.1：`var`、`function`、`JSON`、`XMLHttpRequest`、`setInterval`、`localStorage`；不用 let/const/箭头/Promise/fetch/class/template literal |
| DOM | `getElementById`、`createElement`、`onclick`；不用 `classList`、`querySelector`（可选降级） |
| CSS | CSS 2.1；不用 flexbox、grid、calc()、自定义属性 |
| HTML | `<!DOCTYPE html>` + HTML4 元素（div/table/form/input/button） |
| 网络 | XHR2、WebSocket 均支持；本计划用 XHR 轮询 |
| 存储 | localStorage 支持 |
| 编码 | `<meta http-equiv="Content-Type" content="text/html; charset=utf-8">` |

## 并发模型

- 全局等待队列（FIFO + priority）。
- `max_concurrent` 控制同时运行任务数，默认 2（32 位地址空间有限）。
- 每任务连接数：aria2 用 `split` / `max-connection-per-server`；libcurl v1 单连接。
- 有效限速 = `min(global_max_speed, task.max_speed)`。
- 调度事件：任务添加、完成、失败、配置变更、再次入队。

## libcurl 后端要点

基于 `vcp/curlv`：

- `curlv.new()` 每任务一个实例；`get_tofile` / `get_tofd` 写文件。
- `progresscb` 获取 `dltotal/dlnow`，计算速度与 ETA。
- `max_rate`、`header`、`proxy`、`timeout` 可用。
- 缺口与补齐（允许直接扩展 `vcp/curlv`）：
  - `vcp/curlv` 增加 pause/resume/cancel 接口（内部 `curl_easy_pause`）。
  - 进度回调返回取消标志，或自带 C shim 覆盖 `XFERINFOFUNCTION`。
  - 续传：暴露 `CURLOPT_RESUME_FROM` / `Range` + 追加写 fd。
  - 主线程先调用一次 `curl_global_init`。

## aria2 后端要点

- 启动 `aria2c --enable-rpc --rpc-listen-port=<空闲端口> --rpc-secret=<随机> --save-session=...`。
- JSON-RPC：`addUri`、`tellStatus`、`pause`、`unpause`、`remove`、`changeGlobalOption`、`getGlobalStat`。
- 后端不可用时 API 返回 `backend_unavailable`，不阻塞 libcurl 任务。

## 安全与正确性要求

- 路径安全：`dir`/`out` 规范化，禁止 `..` 逃逸、NUL、符号链接；文件名清洗（保留名、长度 255）；重名自动加 `(1)` 后缀。
- URL 白名单：只允许 `http/https/ftp`；禁止 `file://`、`gopher://` 等；可选 `allow_private_hosts`。
- 写操作同源校验（`Origin`/`Referer`）；CORS 默认关闭；认证见 `ANGET_TOKEN`。
- 请求限制：body ≤ 1 MB、URL 数量/长度上限、任务总数上限（默认 1000）。
- 续传正确性：保存 `ETag`/`Last-Modified`，续传带 `If-Range`；`.part` + 元数据；完成时 `fsync` + 原子 rename。
- 磁盘：空间预检；写失败中止并保留 `.part`，标记 `io_error`。
- 进度回调节流（约 500 ms 一次 + 结束时一次），减少锁竞争。
- 优雅关闭：停止接受新任务 → 保存状态 → join 线程 → 处理 aria2 子进程。
- aria2 生命周期：空闲端口分配、secret 文件权限 600、退出策略、GID↔任务映射、`max-concurrent-downloads` 与全局并发同步。
- 持久化：原子写 + 备份 + 版本迁移；重启时 `running→waiting`；恢复 `rev`；损坏时从备份恢复。

## API/UI 完善项

API：

- `405 Method Not Allowed`、`HEAD`、`OPTIONS`。
- 表单数组语法：重复键或 `url[]=...`。
- `GET /tasks/{id}/file`：未完成 404、`Content-Disposition`、Range、文件名安全。
- `bulk` 支持 `dry_run` 与 `select_all` 数量上限。
- 重复 URL：提示但允许。
- `GET /capabilities` 反映后端差异（如 libcurl 不支持多连接）。

UI：

- 轮询失败显示“连接断开，重试中…”，成功后恢复。
- 分页控件（上一页/下一页/总数）。
- 空状态、加载中、操作错误条。
- 表单校验、防重复提交、按钮显式 `type=button`。
- 复制下载链接；完成通知用标题闪烁（不用 Notification API）。
- 浏览器标题显示活动数与速度。
- 详情：速度曲线（canvas）、headers、日志。
- 大小/时间/速度格式化辅助函数。
- 不用 `input type=number/date`；`localStorage` 异常兜底。
- XHR `timeout` 需实测，失败时指数退避。

## 里程碑

1. **M1**：TaskManager + libcurl 单任务 + `/tasks`、`/tasks/{id}` + 列表/详情页面（简单/详细）。
2. **M2**：`/config` + schema、运行时并发/限速、页面设置、排序、批量操作。
3. **M3**：aria2 RPC 后端 + `/backends` + 暂停/续传/取消。
4. **M4**：持久化、`since` 增量轮询、文件流接口、`ANGET_TOKEN` 认证。

## 集成 haddy

- `haddy.vsh`：`CliOptions` 增加 `noanget` 与 `anget_dir`，usage 增加：
  - `--noanget  Disable the /anget download app`
  - `--anget-dir <dir>  anget data directory (default ~/anget/)`
- 认证 token 来自环境变量 `ANGET_TOKEN`（空则关闭）。
- `haddy/launcher.v`：`Launcher` 增加 `pub mut: anget_enabled bool = true`，在 `start_listener` 中启用时 `server.mount('/anget/', anget.handler(...))`。
- `haddy.vsh`：`if opts.noanget { launcher.anget_enabled = false }`。
- 前端资源通过 `$embed_file` 嵌入（参考 `http/haplug/bigo_render.v`）。

## 验证

1. `v -o haddy -skip-running -d curlfp haddy.vsh` 编译通过。
2. `curl -X POST .../anget/api/v1/tasks -d 'url=...'` 添加任务，`GET /tasks` 看到状态变化。
3. 断点续传：中途暂停/杀进程后继续。
4. 并发：`max_concurrent=1` 与 `2` 对比同时运行数量。
5. 后端切换：`backend=aria2` 后任务由 aria2 RPC 执行；aria2c 缺失时报 `backend_unavailable`。
6. 排序：点击各表头验证 asc/desc 与 API 参数一致。
7. 批量：全选/部分选择后暂停、继续、删除，核对逐项结果。
8. 视图切换：简单/详细模式刷新后保持；主题默认 dark，切换 light 后刷新保持。
9. Opera 12.16 手工验证页面：添加、列表、详情、排序、批量、设置保存、深浅主题。
10. `--noanget` 启动后 `/anget/` 返回 404。

## 待确认

无。已确认：

1. `cancel` = 停止并保留 `canceled`；`delete` = 软删除并保留 tombstone（见“取消/删除语义”）。
2. `ANGET_TOKEN` 是唯一认证开关，与监听地址无关。
3. 高/中优先级审查项已并入“安全与正确性要求”“API/UI 完善项”。
