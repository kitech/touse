# xcgo

语言无关的 **cgo 风格 C 绑定生成器**，用 V 编写。

输入一段 C preamble 和要绑定的符号，`xcgo` 让系统 C 编译器生成探针目标文件，再用 DWARF 读出类型与布局，转换成语言无关的 IR，最后生成目标语言代码。

支持的输出语言：**V、C、Go、C3、Zig、Goose**（Goose 互操作仅支持 `extern fn`）。

> 受 Go `cgo` 的机制启发（探针 + DWARF），但不是 cgo 的替代品，也不依赖 Go。

## 构建

```sh
# 在 touse 根目录
v -o xcgo-bin xcgo/
./xcgo-bin --help
```

## 快速开始

```sh
xcgo --preamble '#include <stdio.h>' \
     --symbol puts --symbol stdout \
     --lang v --out /tmp/bindings --package demo
```

生成 `/tmp/bindings/v/demo.v`。

也可以使用 spec 文件：

```sh
xcgo spec.json
xcgo --interactive
```

## 命令行

```
xcgo [options] [spec.json]

  --preamble <code|@file>   C 代码或头文件（@file 表示读取文件）
  --symbol <name>           要绑定的符号，可重复
  --lang <list>             v,go,c,c3,zig（可重复或逗号分隔）
  --out <dir>               输出根目录（默认 bindings/）
  --package <name>          生成代码的包/模块名（默认 bindings）
  --cc <compiler>           探针编译器（默认 cc）
  --cflags <flag>           传给 C 编译器的参数，可重复
  --emit-ir <file>          只生成 IR
  --print-ir                把 IR 打印到 stdout
  --interactive             缺少参数时逐项询问
  --verbose / --quiet
  --help / --version
```

示例：

```sh
xcgo --preamble '@sys/stat.h' --symbol 'struct stat' --symbol errno \
     --lang c,v,zig --package demo --out bindings
```

## 输入

- `preamble`：内联 C 代码，或 `@path` 读取文件。
- `symbols`：函数、变量、常量、结构体名均可。
- `cc` / `cflags`：探针编译环境；默认 `cc`。
- 目标平台默认取当前运行平台。

完整规范见 [SPEC.md](SPEC.md)。

## 输出

- 语言无关的 IR（JSON），可单独输出。
- 每种语言一个文件，放在 `<out>/<lang>/` 下。
- 生成的文件见 [SPEC.md](SPEC.md#后端输出)。

## 多编译器支持

发现 C 符号与类型时自动识别并适配：

| 编译器 | 探针参数 |
|---|---|
| gcc | `-g -O0 -c` |
| clang | `-g -O0 -c` |
| tcc | `-gdwarf=5 -c`（不支持时 `-gdwarf`） |

> tcc 默认 `-g` 输出 stabs，xcgo 会显式要求 DWARF。

## 依赖

- V 编译器
- libdwarf（通过 `dwarf/` 模块）
- 一个 C 编译器（gcc / clang / tcc）
- 各输出语言的编译器（可选，仅用于验证生成结果）

## 路线图

| 阶段 | 内容 |
|---|---|
| P1 | `dwarf/` 封装 + 多编译器解析测试 |
| P2 | 发现层 + IR + CLI |
| P3 | V 后端、C 后端 |
| P4 | Go 后端、Zig 后端 |
| P5 | C3 后端、交互模式 |
| P6 | 位域/union/回调/多平台 |

后续工作（批量探测、测试矩阵、`--prefix`、函数指针等）见 [SPEC.md](SPEC.md#后续工作b3-剩余)。

## 限制

- 只生成**裸绑定**，不生成各语言的惯用封装（所有权、GC、生命周期）。
- 宏只在能作为整数/浮点/字符串常量时才能绑定；函数式宏需要 C wrapper。
- MSVC 的 PDB 暂不支持（需要 CodeView/PDB 后端）。
- 生成的 Go 代码是 cgo，Windows 上仍需要 MinGW-w64；本机无 Go 工具链，尚未编译验证。
- Zig 仅支持 `extern` 模式（Zig 0.17 移除了 `@cImport`）。
- 使用 `__global` 的 V 代码需要 `-enable-globals`。

## 测试

```sh
v test dwarf/
v test xcgo/
```
