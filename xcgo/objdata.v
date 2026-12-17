module main

import os

struct ElfSection {
	name    u32
	typ     u32
	offset  u64
	size    u64
	link    u32
	entsize u64
}

struct ElfSymRef {
	shndx int
	value u64
	size  u64
	info  u8
}

fn rd_u16(b []u8, off int) u16 {
	if off + 2 > b.len {
		return 0
	}
	return u16(b[off]) | (u16(b[off + 1]) << 8)
}

fn rd_u32(b []u8, off int) u32 {
	if off + 4 > b.len {
		return 0
	}
	return u32(b[off]) | (u32(b[off + 1]) << 8) | (u32(b[off + 2]) << 16) | (u32(b[off + 3]) << 24)
}

fn rd_u64(b []u8, off int) u64 {
	if off + 8 > b.len {
		return 0
	}
	return u64(rd_u32(b, off)) | (u64(rd_u32(b, off + 4)) << 32)
}

fn rd_u8(b []u8, off int) u8 {
	if off >= b.len {
		return 0
	}
	return b[off]
}

fn cstr_at(data []u8, off int) string {
	if off < 0 || off >= data.len {
		return ''
	}
	mut end := off
	for end < data.len && data[end] != 0 {
		end++
	}
	return data[off..end].bytestr()
}

fn check_elf(data []u8) ! {
	if data.len < 64 || data[0] != 0x7f || data[1] != 69 || data[2] != 76 || data[3] != 70 {
		return error('not an ELF file')
	}
	if data[5] != 1 {
		return error('only little-endian ELF is supported')
	}
}

fn elf_sections64(data []u8) ![]ElfSection {
	shoff := int(rd_u64(data, 0x28))
	shentsize := int(rd_u16(data, 0x3a))
	shnum := int(rd_u16(data, 0x3c))
	if shentsize <= 0 {
		shentsize = 64
	}
	mut sections := []ElfSection{cap: shnum}
	for i in 0 .. shnum {
		off := shoff + i * shentsize
		sections << ElfSection{
			name:    rd_u32(data, off)
			typ:     rd_u32(data, off + 4)
			offset:  rd_u64(data, off + 24)
			size:    rd_u64(data, off + 32)
			link:    rd_u32(data, off + 40)
			entsize: rd_u64(data, off + 56)
		}
	}
	return sections
}

fn elf_sections32(data []u8) ![]ElfSection {
	shoff := int(rd_u32(data, 0x20))
	shentsize := int(rd_u16(data, 0x2e))
	shnum := int(rd_u16(data, 0x30))
	if shentsize <= 0 {
		shentsize = 40
	}
	mut sections := []ElfSection{cap: shnum}
	for i in 0 .. shnum {
		off := shoff + i * shentsize
		sections << ElfSection{
			name:    rd_u32(data, off)
			typ:     rd_u32(data, off + 4)
			offset:  u64(rd_u32(data, off + 16))
			size:    u64(rd_u32(data, off + 20))
			link:    rd_u32(data, off + 24)
			entsize: u64(rd_u32(data, off + 36))
		}
	}
	return sections
}

fn find_sym64(data []u8, sections []ElfSection, symname string) ?ElfSymRef {
	for sec in sections {
		if sec.typ != 2 || int(sec.link) >= sections.len {
			continue
		}
		strtab := sections[sec.link]
		entsize := if sec.entsize > 0 { int(sec.entsize) } else { 24 }
		for i in 0 .. int(sec.size) / entsize {
			off := int(sec.offset) + i * entsize
			if cstr_at(data, int(strtab.offset) + int(rd_u32(data, off))) != symname {
				continue
			}
			return ElfSymRef{
				shndx: int(rd_u16(data, off + 6))
				value: rd_u64(data, off + 8)
				size:  rd_u64(data, off + 16)
				info:  rd_u8(data, off + 4)
			}
		}
	}
	return none
}

fn find_sym32(data []u8, sections []ElfSection, symname string) ?ElfSymRef {
	for sec in sections {
		if sec.typ != 2 || int(sec.link) >= sections.len {
			continue
		}
		strtab := sections[sec.link]
		entsize := if sec.entsize > 0 { int(sec.entsize) } else { 16 }
		for i in 0 .. int(sec.size) / entsize {
			off := int(sec.offset) + i * entsize
			if cstr_at(data, int(strtab.offset) + int(rd_u32(data, off))) != symname {
				continue
			}
			return ElfSymRef{
				shndx: int(rd_u16(data, off + 14))
				value: u64(rd_u32(data, off + 4))
				size:  u64(rd_u32(data, off + 8))
				info:  rd_u8(data, off + 12)
			}
		}
	}
	return none
}

// read_symbol_bytes returns the raw bytes of an ELF symbol from the object file.
pub fn read_symbol_bytes(path string, symname string, want int) ![]u8 {
	data := os.read_bytes(path)!
	check_elf(data)!
	if data[4] == 2 {
		sections := elf_sections64(data)!
		s := find_sym64(data, sections, symname) or { return error('symbol not found: ${symname}') }
		if s.shndx <= 0 || s.shndx >= sections.len {
			return error('symbol ${symname} has no section')
		}
		target := sections[s.shndx]
		start := int(target.offset) + int(s.value)
		size := if want > 0 { want } else { int(s.size) }
		if start + size > data.len {
			return error('symbol data out of bounds: ${symname}')
		}
		return data[start..start + size].clone()
	}
	sections := elf_sections32(data)!
	s := find_sym32(data, sections, symname) or { return error('symbol not found: ${symname}') }
	if s.shndx <= 0 || s.shndx >= sections.len {
		return error('symbol ${symname} has no section')
	}
	target := sections[s.shndx]
	start := int(target.offset) + int(s.value)
	size := if want > 0 { want } else { int(s.size) }
	if start + size > data.len {
		return error('symbol data out of bounds: ${symname}')
	}
	return data[start..start + size].clone()
}

// symbol_is_local reports defined STB_LOCAL symbols, i.e. C `static`.
pub fn symbol_is_local(path string, symname string) bool {
	data := os.read_bytes(path) or { return false }
	check_elf(data) or { return false }
	if data[4] == 2 {
		sections := elf_sections64(data) or { return false }
		s := find_sym64(data, sections, symname) or { return false }
		return (s.info >> 4) == 0 && s.shndx != 0
	}
	sections := elf_sections32(data) or { return false }
	s := find_sym32(data, sections, symname) or { return false }
	return (s.info >> 4) == 0 && s.shndx != 0
}
