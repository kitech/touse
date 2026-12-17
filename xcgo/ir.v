module main

// Abi records the target facts needed by the backends.
pub struct Abi {
pub mut:
	os     string
	arch   string
	ptr    int = 8
	int    int = 4
	endian string = 'little'
}

// IrType is one entry of the type closure. ids are referenced everywhere.
pub struct IrType {
pub mut:
	id       string
	kind     string // base/pointer/typedef/struct/union/enum/array/function/incomplete
	name     string
	size     i64
	align    i64
	signed   bool
	encoding string
	base     string
	fields   []IrField
	items    []IrEnumItem
	params   []IrParam
	result   string
	elem     string
	count    i64 = -1
}

pub struct IrField {
pub mut:
	name       string
	offset     i64
	bit_size   i64
	bit_offset i64
	type_id    string
}

pub struct IrEnumItem {
pub mut:
	name  string
	value i64
}

pub struct IrParam {
pub mut:
	name    string
	type_id string
}

pub struct IrFunction {
pub mut:
	name      string
	cname     string
	type_id   string
	variadic  bool
	is_static bool
}

pub struct IrVariable {
pub mut:
	name      string
	cname     string
	type_id   string
	is_static bool
}

pub struct IrConstant {
pub mut:
	name  string
	kind  string
	value string
}

// Ir is the language-neutral output described in SPEC.md.
pub struct Ir {
pub mut:
	version   int = 1
	generator string = 'xcgo 0.1'
	abi       Abi
	types     []IrType
	functions []IrFunction
	variables []IrVariable
	constants []IrConstant
}
