module dwarf

// The C shim lives at the top of dwarf.v (it must be emitted before any call
// site). These declarations give V the signatures to type-check those calls.

fn C.vbi_dwarf_open(path &char, dbg_out voidptr) int
fn C.vbi_dwarf_close(dbg voidptr)
fn C.vbi_dwarf_free_die(dbg voidptr, p voidptr)
fn C.vbi_dwarf_free_attr(dbg voidptr, p voidptr)
fn C.vbi_dwarf_next_cu(dbg voidptr, die_out voidptr) int
fn C.vbi_dwarf_child(die voidptr, child_out voidptr) int
fn C.vbi_dwarf_sibling(dbg voidptr, die voidptr, sib_out voidptr) int
fn C.vbi_dwarf_tag(die voidptr, tag_out voidptr) int
fn C.vbi_dwarf_offset(die voidptr, off_out voidptr) int
fn C.vbi_dwarf_name(die voidptr, name_out voidptr) int
fn C.vbi_dwarf_attr(die voidptr, attrnum int, attr_out voidptr) int
fn C.vbi_dwarf_formstring(attr voidptr, str_out voidptr) int
fn C.vbi_dwarf_formudata(attr voidptr, val_out voidptr) int
fn C.vbi_dwarf_formsdata(attr voidptr, val_out voidptr) int
fn C.vbi_dwarf_global_formref(attr voidptr, off_out voidptr) int
fn C.vbi_dwarf_bytesize(die voidptr, size_out voidptr) int
fn C.vbi_dwarf_bitsize(die voidptr, size_out voidptr) int
fn C.vbi_dwarf_bitoffset(die voidptr, off_out voidptr) int
fn C.vbi_dwarf_offdie(dbg voidptr, off u64, die_out voidptr) int
fn C.vbi_dwarf_exprloc_offset(attr voidptr, off_out voidptr) int
fn C.vbi_tag_name(tag u32) &char
fn C.vbi_at_name(at u32) &char
