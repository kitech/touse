module dwarf

// Attribute numbers from the DWARF specification (stable values).
pub const at_name = 0x03
pub const at_byte_size = 0x0b
pub const at_bit_offset = 0x0c
pub const at_bit_size = 0x0d
pub const at_const_value = 0x1c
pub const at_lower_bound = 0x22
pub const at_upper_bound = 0x2f
pub const at_count = 0x37
pub const at_data_member_location = 0x38
pub const at_encoding = 0x3e
pub const at_type = 0x49

// Unit is one DWARF compilation unit.
pub struct Unit {
pub:
	offset u64
	die    u64
	name   string
}

// Type is the language-neutral description of a C type.
pub struct Type {
pub mut:
	kind     string // base/pointer/typedef/struct/union/enum/array/function/incomplete
	name     string
	size     i64
	align    i64
	signed   bool
	encoding string
	base     u64
	fields   []Field
	items    []EnumItem
	params   []Param
	result   u64
	elem     u64
	count    i64 = -1
}

pub struct Field {
pub mut:
	name       string
	offset     i64
	size       i64
	bit_size   i64
	bit_offset i64
	type_off   u64
	typ        Type
}

pub struct EnumItem {
pub mut:
	name  string
	value i64
}

pub struct Param {
pub mut:
	name    string
	type_id u64
}

fn encoding_name(enc int) string {
	return match enc {
		1 { 'address' }
		2 { 'boolean' }
		3 { 'complex_float' }
		4 { 'float' }
		5 { 'signed' }
		6 { 'signed_char' }
		7 { 'unsigned' }
		8 { 'unsigned_char' }
		else { 'unknown' }
	}
}
