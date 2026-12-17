# touse.dwarf

V 对 **libdwarf** 的轻量封装，供 `xcgo` 等工具读取 C/C++ 调试信息中的类型、结构体布局与符号。

## 依赖

- libdwarf（开发头文件 + 库）
- 有 pkg-config 时自动使用：

  ```v
  #pkgconfig libdwarf
  #include <dwarf.h>
  #include <libdwarf.h>
  ```

  没有 pkg-config 时手动指定：

  ```v
  #flag -I/usr/include/libdwarf-2
  #flag -ldwarf
  ```

## 快速开始

```v
import touse.dwarf

mut d := dwarf.open('/tmp/probe.o')!
defer {
	d.close()
}
for unit in d.units()! {
	println('CU ${unit.name} at ${unit.offset}')
	die := d.unit_die(unit)!
	for child in d.children(die) {
		if d.tag(child)! == 'DW_TAG_structure_type' {
			t := d.type_of(child)!
			println('struct ${t.name}: size=${t.size}')
			for f in t.fields {
				println('  ${f.name} @ ${f.offset} (${f.size})')
			}
		}
	}
}
```

## 公共 API

| 函数 | 说明 |
|---|---|
| `open(path string) !&Dwarf` | 打开 ELF / Mach-O / PE |
| `(d &Dwarf) close()` | 释放 libdwarf 资源 |
| `(d &Dwarf) units() ![]Unit` | 所有编译单元 |
| `(d &Dwarf) unit_die(u Unit) !u64` | CU 根 DIE |
| `(d &Dwarf) children(die u64) ![]u64` | 直接子节点 |
| `(d &Dwarf) tag(die u64) !string` | 例如 `DW_TAG_member` |
| `(d &Dwarf) tag_num(die u64) !int` | 原始 tag 数值 |
| `(d &Dwarf) name(die u64) string` | `DW_AT_name`，缺失为空 |
| `(d &Dwarf) attr_str(die u64, attr int) ?string` | 字符串属性 |
| `(d &Dwarf) attr_u64(die u64, attr int) ?u64` | 无符号常量属性 |
| `(d &Dwarf) type_ref(die u64) ?u64` | `DW_AT_type` 引用 |
| `(d &Dwarf) type_of(die u64) !Type` | 递归解析为 V 类型模型 |

属性编号直接使用 `dwarf.h` 常量，例如 `dwarf.C.DW_AT_byte_size`。

## 类型模型

```v
pub struct Type {
pub mut:
	kind   string // base / pointer / typedef / struct / union / enum / array / function
	name   string
	size   i64
	align  i64
	signed bool
	base   u64
	fields []Field
	items  []EnumItem
}

pub struct Field {
pub mut:
	name   string
	offset i64
	size   i64
	typ    Type
}

pub struct EnumItem {
pub mut:
	name  string
	value i64
}
```

## 支持的 DWARF 信息

- `DW_TAG_base_type`：编码、大小、有符号性
- `DW_TAG_pointer_type`、`DW_TAG_typedef`
- `DW_TAG_structure_type` / `union_type` / `class_type`：成员偏移、位域
- `DW_TAG_enumeration_type` + `enumerator`
- `DW_TAG_array_type` + `subrange_type`
- `DW_TAG_subroutine_type`：参数与返回类型

未知 tag/form 会被安全跳过，不中断解析。

## 编译器支持

| 编译器 | 参数 | 说明 |
|---|---|---|
| gcc | `-g` | DWARF 4/5 |
| clang | `-g` | DWARF 4/5 |
| tcc | `-gdwarf` | 默认 `-g` 是 stabs；部分 tcc 构建会忽略 `-gdwarf=N` |

tcc 生成的 DWARF 有个别属性 form 不规范，模块内的静默错误处理器会忽略它们，不影响正常类型解析。

## 测试

```sh
v test dwarf/
```

若本机使用动态 Boehm GC（`libgc.a` 是空占位符），直接编译运行：

```sh
v -d dynamic_boehm -o /tmp/dwarf_test dwarf/dwarf_test.v && /tmp/dwarf_test
```


测试用同一段 C 代码分别由 gcc、clang、tcc 编译，断言结构体大小、字段偏移、基础类型与枚举值一致；tcc 默认 stabs 时返回明确错误。
