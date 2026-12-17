module main

import math
import os

struct ElfSection {
	name    u32
	typ     u32
	offset  u64
	size    u64
	link    u32
	entsize u64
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

// read_symbol_bytes returns the raw bytes of an ELF symbol from the object file.
pub fn read_symbol_bytes(path string, symname string, want int) ![]u8 {
	data := os.read_bytes(path)!
	if data.len < 64 || data[0] != 0x7f || data[1] != 69 || data[2] != 76 || data[3] != 70 {
		return error('not an ELF file: ${path}')
	}
	if data[5] != 1 {
		return error('only little-endian ELF is supported')
	}
	if data[4] == 2 {
		return read_symbol_elf64(data, symname, want)
	}
	if data[4] == 1 {
		return read_symbol_elf32(data, symname, want)
	}
	return error('unknown ELF class')
}

fn read_symbol_elf64(data []u8, symname string, want int) ![]u8 {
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
	for sec in sections {
		if sec.typ != 2 || int(sec.link) >= sections.len {
			continue
		}
		strtab := sections[sec.link]
		entsize := if sec.entsize > 0 { int(sec.entsize) } else { 24 }
		for i in 0 .. int(sec.size) / entsize {
			off := int(sec.offset) + i * entsize
			st_name := rd_u32(data, off)
			st_shndx := int(rd_u16(data, off + 6))
			st_value := rd_u64(data, off + 8)
			st_size := rd_u64(data, off + 16)
			if cstr_at(data, int(strtab.offset) + int(st_name)) != symname {
				continue
			}
			if st_shndx <= 0 || st_shndx >= sections.len {
				return error('symbol ${symname} has no section')
			}
			target := sections[st_shndx]
			start := int(target.offset) + int(st_value)
			size := if want > 0 { want } else { int(st_size) }
			if start + size > data.len {
				return error('symbol data out of bounds: ${symname}')
			}
			return data[start..start + size].clone()
		}
	}
	return error('symbol not found: ${symname}')
}

fn read_symbol_elf32(data []u8, symname string, want int) ![]u8 {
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
	for sec in sections {
		if sec.typ != 2 || int(sec.link) >= sections.len {
			continue
		}
		strtab := sections[sec.link]
		entsize := if sec.entsize > 0 { int(sec.entsize) } else { 16 }
		for i in 0 .. int(sec.size) / entsize {
			off := int(sec.offset) + i * entsize
			st_name := rd_u32(data, off)
			st_value := rd_u32(data, off + 4)
			st_size := rd_u32(data, off + 8)
			st_shndx := int(rd_u16(data, off + 14))
			if cstr_at(data, int(strtab.offset) + int(st_name)) != symname {
				continue
			}
			if st_shndx <= 0 || st_shndx >= sections.len {
				return error('symbol ${symname} has no section')
			}
			target := sections[st_shndx]
			start := int(target.offset) + int(st_value)
			size := if want > 0 { want } else { int(st_size) }
			if start + size > data.len {
				return error('symbol data out of bounds: ${symname}')
			}
			return data[start..start + size].clone()
		}
	}
	return error('symbol not found: ${symname}')
}
