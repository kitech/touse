# locsend（C3 核心 + C ABI + V 包装类）

纯 C3 实现的 LocalSend v2 核心协议，并提供 C ABI（`src/capi.c3` + `src/locsend.h`）
以及 V 语言的类风格包装（`locsend.v`，模块名 `locsend`）。

## 已实现范围

- 设备信息：`alias` / `version` / `deviceModel` / `deviceType` / `fingerprint` / `port` / `protocol` / `download`
- 自签名证书与私钥生成/加载（OpenSSL FFI），指纹 = 证书 DER 的 SHA-256 hex
- UDP 组播发现：`224.0.0.167:53317`（announce/response，忽略自身 fingerprint）
- HTTP(S) 服务端同端口，按首字节 `0x16` 识别 TLS/HTTP（LocalSend 默认 HTTPS）
- 接口：
  - `GET /api/localsend/v2/info`（兼容 v1）
  - `POST /api/localsend/v2/register`（兼容 v1）
  - `POST /api/localsend/v2/prepare-upload`
  - `POST /api/localsend/v2/upload?sessionId=...&fileId=...&token=...`
  - `POST /api/localsend/v2/cancel?sessionId=...`
- 客户端（使用 C3 官方 vendored `curl.c3l` 绑定）：`info`、`register`、`send_prepare`、`send_upload`、`cancel`、`send_files`
- 客户端补充：文本消息（`preview`）发送、HTTP/HTTPS 协议自动探测、反向下载调用（`prepare-download`/`download`）
- 服务端 `max_sessions` 限制生效
- 会话/token 校验、文件名安全处理、`.part` 临时文件 + SHA-256 校验 + 原子改名、基础大小/超时限制
- JSON 使用 C3 标准库 `std::encoding::json`（没有自写 JSON 解析器）

## 未实现（TODO）

- 反向下载服务端接口：`POST/GET /api/localsend/v2/prepare-download`、`GET /api/localsend/v2/download` 以及浏览器接收页面（客户端调用已有）。服务端仅留 TODO 标记。

## 构建

依赖：`c3c`、系统 `libcurl` / `libssl` / `libcrypto`。

```sh
# 1) 生成 C3 静态库 + 供 V/默认 TCC 链接的兼容对象（改过 C3 源码后必须先跑）
./build.sh

# 2) C3 原生目标
c3c build locsend_recv -O0
c3c build locsend_send -O0
c3c build locsend_discover -O0
c3c test

# 3) V 包装器（默认 bundled TCC，禁止 -cc gcc）
v test locsend_test.v
v run demo.vsh
```

说明：

- `build.sh` 实际执行 `c3c build locsend -O0 -g0 --reloc=none --function-sections=no --data-sections=no`，
  然后把 `build/obj/.../locsend.o` 做少量 ELF 后处理，输出 `build/locsend_tcc.o`。
  原始 LLVM 产物 `build/locsend.a` 保留给 C3 原生可执行程序使用。
- 必须保留 `-O0`（用户要求：`build -O0` 用于快速编译迭代）。
- **不使用 C3 的 `--backend=c`**（试验性 C 后端，还不成熟）；不使用 GCC 扩展 atomic。

## V 包装器

- `locsend/locsend.v`：`module locsend`，类风格 API（`Server`、`Client`、`Discovery`、`DeviceInfo`、
  `SendOptions`、`JsonObject`、`UdpSocket`、`SslContext` 等）。
- 通过 `#flag -I@DIR/src` + `#include "locsend.h"` 调用 C ABI，链接 `@DIR/build/locsend_tcc.o`。
- 所有导出函数的完整 C 原型都在 `src/locsend.h` 中。**这是必须的**：V 里的
  `fn C.locsend_xxx()` 不会在生成的 C 代码里生成原型，TCC 会按隐式 `int` 处理，导致指针返回值被截断。

## 两种测试/演示方式对比（均使用默认 TCC）

### 1. `v run locsend/demo.vsh`（推荐日常快速验证）

- 脚本内容在 `demo.vsh`，顶层直接执行；包含常量、工具函数、JSON/HTTP 解析，
  以及真实的本机回环 HTTPS 发送/接收（后台线程 `accept_n(2)`，主线程 `send_file`，校验 SHA 内容）。
- 直接 `v run locsend/demo.vsh` 即可，不需要测试框架参与。
- 实测（缓存预热后）：约 1.2s 墙钟时间；首次编译约 1.7s。
- 注意 `v run` 会在 `locsend/` 下生成 `demo` 可执行文件，可手动删除。

### 2. `v test locsend/locsend_test.v`

- 覆盖 8 个测试函数：常量/版本、工具函数、设备信息 JSON、JSON/HTTP 辅助、
  网络与 UDP 回环、证书、Server/Discovery 生命周期、HTTP 错误路径、回环文件收发。
- 实测（缓存预热后）：约 2.9s 墙钟时间（V test 自身会加 `-g -cg` 等参数，编译期开销更大）。
- 测试运行本身约 0.7s。两者功能等价，`.vsh` 方式更轻、更接近直接运行脚本。

> 重建 `build/locsend_tcc.o` 后，如果 V 仍表现出旧行为，请删除 V 模块缓存：
> `rm -f ~/.vmodules/.cache/72/*.module.locsend.o`（或 touch 一下 `locsend.v`）。

## 踩坑总结（重要）

### 坑 1：TCC 链接 C3 `tlocal` COMDAT TLS 段（`@require "!self.derived" violated` / 启动崩溃）

**现象（仅默认 V/TCC；GCC/Clang 或 C3 原生程序正常）：**

```
ERROR: '@require "!self.derived" violated.'
  in std.core.string.format ...
  in locsend_parse_device_info_field ... capi.c3:212
```

或者启动时在 `std.core.mem.allocators.push_pool` / `TempAllocator.derive_allocator` 里 SIGSEGV。
这不是 C3 inline 优化问题，也不是我们的 C ABI 代码问题，而是 C3 标准库
`std::core::mem::allocators` 的 TLS 变量 `%fs` 偏移在 TCC 下算错了。

**根因：**

1. C3 给每个 `tlocal` 单独发一个 COMDAT 段：
   - 有初值：`.tdata.<sym>`（`SHT_PROGBITS | SHF_TLS`）
   - 零初始化：`.tbss.<sym>`（`SHT_NOBITS | SHF_TLS`）
   例如 `current_temp`/`thread_allocator` 在 `.tdata.*`，`top_temp`/`auto_create_temp` 在 `.tbss.*`。
2. GNU ld 生成 TLS 段时会把所有 TLS 段都计入大小（我们的对象：`filesz=0x40, memsz=0x110`），
   `ld.so` 给每个变量的 TP 相对偏移互不重叠：
   `top_temp=-0x110, auto_create_temp=-0x100, current_temp=-0xf0, thread_allocator=-0xe0`。
3. V 自带 TCC（`0.9.28rc mob`）的 `layout_sections` 处理 `SHT_NOBITS` TLS 段有 bug：
   不会推进 TLS 偏移，所有 `.tbss.<sym>` 都被放到同一地址，并与普通 `.tbss` 重叠
   （实测链接结果：`filesz=0x20, memsz=0xf0`，三个 `.tbss*` 都在 `0x170200`）。
   随后 TCC 用 `st_value - tcc_tls_end` 计算 `R_X86_64_TPOFF32`，得到重叠/错误的 `%fs` 偏移，
   导致 `TempAllocator` 的 TLS 槽互相覆盖，触发 `@require "!self.derived" violated` 或空指针崩溃。
4. 另外 TCC 对 LLVM 生成的 initial-exec `R_X86_64_TLSGD` 序列支持不完整；需要把它改写为
   本地执行序列 `mov %fs:0,%rax; lea disp(%rax),%rax` 并改用 `R_X86_64_TPOFF32`。

**修复（`build.sh` 中必须保留的后处理，也就是看起来“hack”的代码的原因）：**

- **关键步骤**：把 `.tbss.<sym>`（`SHT_NOBITS`）改成 `SHT_PROGBITS` 并在文件尾补零。
  这样 TCC 会按顺序给所有 TLS 段分配地址，`tls_end` 与 GNU ld/`ld.so` 的布局一致，
  `TPOFF32 = st_value - tls_end` 恰好等于 `ld.so` 使用的负偏移。
  验证：去掉这一步后二进制立即崩溃（exit 139）；加上后 `v test` 全过。
- 把 16 字节 `TLSGD` 序列改写为 local-exec 序列，并把两个重定位（TLSGD 19 + 后续 PLT32 4）
  合并为一个 `R_X86_64_TPOFF32`（23），addend 必须为 `0`
  （之前 addend `-0x10` 是在错误布局上做的补偿，会导致 `current_temp` 偏移错位）。
- 用 `objcopy` 把 `.init_array.1` / `.init_array.101` 改名为 `.init_array`：
  C3 的动态分发构造函数放在带后缀的 init_array 段里，而 TCC 只执行普通 `.init_array`。
- 之所以只能用 Perl 直接改 ELF 对象：V 的 TCC 没有链接脚本钩子，`objcopy` 又无法删除 COMDAT 段
  或合并重定位；`--backend=c` 后端尚不成熟且不采用，所以只能对 LLVM 产出的对象做最小补丁。

> 另外注意：先跑 `./build.sh` 再跑 V 编译/测试；V 会缓存链接结果，重建对象后需清缓存。

### 坑 2：C3 切片语法（`[start:len]` 与 `[start..end]` 语义不同）

- `s[a:b]` 的第二个参数是**长度**，不是结束下标。
- `s[a..b]` 是**闭区间**，包含下标 `b`；`s[a..]` 表示从 `a` 到末尾；`s[:n]` 表示前 n 个字符。
- 实际踩坑：
  - `line[sp1 + 1:sp2]` 本意取到空格前，结果多截了字符，Web 请求 path 变成
    `/api/localsend/v2/info HTT`，导致服务端所有路由 404。
    正确写法：`line[sp1 + 1:sp2rel]` 或 `line[sp1 + 1..sp2 - 1]`。
  - `qs[start:i]` 本意取 `start..i`，实际是 `start` 起长度 `i`，在 `parse_query` 中触发
    “End index out of bounds” 越界 panic。正确写法：`qs[start:i - start]`（或注意闭区间的 `..`）。

### 坑 3：V 新线程调用 C3 库时缺少临时分配器（`@pool_init` 报错）

现象：在 V `spawn` 出的线程里调用服务端 `accept_once()`，C3 的 `string::format`
内部使用 `@pool()`，而新线程没有初始化 temp allocator，报：

```
Use '@pool_init()' to enable the temp allocator on a new thread.
```

修复：在 `src/util.c3` 提供 `fmt_alloc(allocator, fmt, args...)`，用
`string::bformat(char[4096], fmt, ...)` + `copy(allocator)`，不依赖隐式 `@pool()`；
把 `src/*.c3` 中所有 `string::format` 调用替换成 `fmt_alloc`。这样 C ABI 函数可以在任意线程调用。

### 坑 4：`locsend.h` 必须有完整 C 原型

V 里的 `fn C.xxx()` 不会输出 C 原型，TCC 默认按返回 `int` 处理。指针返回函数会被截断。
因此 `locsend/src/locsend.h` 中必须列出全部 `locsend_*` 导出函数原型，并在 `locsend.v`
中 `#include "locsend.h"`。

## 其他说明

- 纯 C3 源码实现协议核心；没有额外 C 包装工程，仅在 `locsend/src/` 内保留最小 OpenSSL
  `extern fn` 声明与 C ABI 头文件。
- 使用 vendored `curl.c3l`（模块 `curl`）做 HTTP 客户端。
- 默认模式优先兼容 LocalSend（53317 端口 HTTPS）；配置中可切换为 `http`。
