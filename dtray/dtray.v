module dtray

import os
import time
import vcp.rtld
import touse.xml

// ==================== dbus_abi.v ====================
// D-Bus ABI definitions used through vcp/rtld.
// No libdbus headers are included and libdbus is not linked at build time.

pub const (
	dbus_bus_session = 0

	dbus_name_flag_allow_replacement = 0x1
	dbus_name_flag_replace_existing  = 0x2
	dbus_name_flag_do_not_queue      = 0x4

	dbus_request_name_reply_primary_owner = 1
	dbus_request_name_reply_in_queue      = 2
	dbus_request_name_reply_exists        = 3
	dbus_request_name_reply_already_owner = 4

	dbus_message_type_invalid       = 0
	dbus_message_type_method_call   = 1
	dbus_message_type_method_return = 2
	dbus_message_type_error         = 3
	dbus_message_type_signal        = 4

	dbus_type_invalid     = 0
	dbus_type_byte        = 0x79 // y
	dbus_type_boolean     = 0x62 // b
	dbus_type_int16       = 0x6e // n
	dbus_type_uint16      = 0x71 // q
	dbus_type_int32       = 0x69 // i
	dbus_type_uint32      = 0x75 // u
	dbus_type_int64       = 0x78 // x
	dbus_type_uint64      = 0x74 // t
	dbus_type_double      = 0x64 // d
	dbus_type_string      = 0x73 // s
	dbus_type_object_path = 0x6f // o
	dbus_type_signature   = 0x67 // g
	dbus_type_unix_fd     = 0x68 // h
	dbus_type_array       = 0x61 // a
	dbus_type_variant     = 0x76 // v
	dbus_type_struct      = 0x72 // r
	dbus_type_dict_entry  = 0x65 // e
)

// layout mirrors struct DBusError from dbus-errors.h on 64-bit.
pub struct DBusError {
pub mut:
	name     charptr
	message  charptr
	dummy    u32
	padding1 voidptr
}

// layout mirrors struct DBusMessageIter from dbus-message.h on 64-bit.
// On 32-bit the C struct is different; dtray currently targets 64-bit.
pub struct DBusMessageIter {
pub mut:
	dummy1  voidptr
	dummy2  voidptr
	dummy3  u32
	dummy4  int
	dummy5  int
	dummy6  int
	dummy7  int
	dummy8  int
	dummy9  int
	dummy10 int
	dummy11 int
	pad1    int
	pad2    voidptr
	pad3    voidptr
}

pub type FnErrorInit = fn (err &DBusError)
pub type FnErrorFree = fn (err &DBusError)
pub type FnErrorIsSet = fn (err &DBusError) int

pub type FnBusGetPrivate = fn (bus_type int, err &DBusError) voidptr
pub type FnBusGetUniqueName = fn (conn voidptr) charptr
pub type FnBusRequestName = fn (conn voidptr, name charptr, flags u32, err &DBusError) int
pub type FnBusReleaseName = fn (conn voidptr, name charptr, err &DBusError) int
pub type FnBusNameHasOwner = fn (conn voidptr, name charptr, err &DBusError) int

pub type FnConnectionSetExitOnDisconnect = fn (conn voidptr, exit_on_disconnect int)
pub type FnConnectionReadWrite = fn (conn voidptr, timeout_ms int) int
pub type FnConnectionPopMessage = fn (conn voidptr) voidptr
pub type FnConnectionSend = fn (conn voidptr, msg voidptr, serial &u32) int
pub type FnConnectionFlush = fn (conn voidptr)
pub type FnConnectionClose = fn (conn voidptr)
pub type FnConnectionUnref = fn (conn voidptr)
pub type FnConnectionSendWithReplyAndBlock = fn (conn voidptr, msg voidptr, timeout_ms int, err &DBusError) voidptr

pub type FnMessageNewMethodCall = fn (bus_name charptr, path charptr, iface charptr, method charptr) voidptr
pub type FnMessageNewMethodReturn = fn (call voidptr) voidptr
pub type FnMessageNewSignal = fn (path charptr, iface charptr, name charptr) voidptr
pub type FnMessageNewError = fn (call voidptr, name charptr, message charptr) voidptr
pub type FnMessageUnref = fn (msg voidptr)
pub type FnMessageGetType = fn (msg voidptr) int
pub type FnMessageGetString = fn (msg voidptr) charptr
pub type FnMessageIsMethodCall = fn (msg voidptr, iface charptr, member charptr) int
pub type FnMessageIsSignal = fn (msg voidptr, iface charptr, member charptr) int

pub type FnIterInit = fn (msg voidptr, iter &DBusMessageIter) int
pub type FnIterHasNext = fn (iter &DBusMessageIter) int
pub type FnIterNext = fn (iter &DBusMessageIter) int
pub type FnIterGetArgType = fn (iter &DBusMessageIter) int
pub type FnIterGetElementType = fn (iter &DBusMessageIter) int
pub type FnIterGetSignature = fn (iter &DBusMessageIter) charptr
pub type FnIterRecurse = fn (iter &DBusMessageIter, sub &DBusMessageIter)
pub type FnIterGetBasic = fn (iter &DBusMessageIter, value voidptr)
pub type FnIterGetFixedArray = fn (iter &DBusMessageIter, value voidptr, n &int)
pub type FnIterInitAppend = fn (msg voidptr, iter &DBusMessageIter)
pub type FnIterAppendBasic = fn (iter &DBusMessageIter, typ int, value voidptr) int
pub type FnIterAppendFixedArray = fn (iter &DBusMessageIter, elem_type int, value voidptr, n int) int
pub type FnIterOpenContainer = fn (iter &DBusMessageIter, typ int, contained_sig charptr, sub &DBusMessageIter) int
pub type FnIterCloseContainer = fn (iter &DBusMessageIter, sub &DBusMessageIter) int
pub type FnIterAbandonContainer = fn (iter &DBusMessageIter, sub &DBusMessageIter)

pub struct DBusApi {
pub mut:
	error_init                         FnErrorInit
	error_free                         FnErrorFree
	error_is_set                       FnErrorIsSet
	bus_get_private                    FnBusGetPrivate
	bus_get_unique_name                FnBusGetUniqueName
	bus_request_name                   FnBusRequestName
	bus_release_name                   FnBusReleaseName
	bus_name_has_owner                 FnBusNameHasOwner
	connection_set_exit_on_disconnect  FnConnectionSetExitOnDisconnect
	connection_read_write              FnConnectionReadWrite
	connection_pop_message             FnConnectionPopMessage
	connection_send                    FnConnectionSend
	connection_flush                   FnConnectionFlush
	connection_close                   FnConnectionClose
	connection_unref                   FnConnectionUnref
	connection_send_with_reply_and_block FnConnectionSendWithReplyAndBlock
	message_new_method_call            FnMessageNewMethodCall
	message_new_method_return          FnMessageNewMethodReturn
	message_new_signal                 FnMessageNewSignal
	message_new_error                  FnMessageNewError
	message_unref                      FnMessageUnref
	message_get_type                   FnMessageGetType
	message_get_path                   FnMessageGetString
	message_get_interface              FnMessageGetString
	message_get_member                 FnMessageGetString
	message_get_sender                 FnMessageGetString
	message_get_signature              FnMessageGetString
	message_is_method_call             FnMessageIsMethodCall
	message_is_signal                  FnMessageIsSignal
	iter_init                          FnIterInit
	iter_has_next                      FnIterHasNext
	iter_next                          FnIterNext
	iter_get_arg_type                  FnIterGetArgType
	iter_get_element_type              FnIterGetElementType
	iter_get_signature                 FnIterGetSignature
	iter_recurse                       FnIterRecurse
	iter_get_basic                     FnIterGetBasic
	iter_get_fixed_array               FnIterGetFixedArray
	iter_init_append                   FnIterInitAppend
	iter_append_basic                  FnIterAppendBasic
	iter_append_fixed_array            FnIterAppendFixedArray
	iter_open_container                FnIterOpenContainer
	iter_close_container               FnIterCloseContainer
	iter_abandon_container             FnIterAbandonContainer
}

// ==================== dbus_rtld.v ====================
// Runtime loading of libdbus-1 through vcp/rtld.
// The dtray binary must not have libdbus-1 in DT_NEEDED.


pub struct LibDBus {
pub mut:
	ld  &rtld.Linker
	api DBusApi
}

fn add_common_libpaths(ld &rtld.Linker) {
	ld.add_libpath('/usr/lib/x86_64-linux-gnu')
	ld.add_libpath('/lib/x86_64-linux-gnu')
	ld.add_libpath('/usr/lib/aarch64-linux-gnu')
	ld.add_libpath('/lib/aarch64-linux-gnu')
	ld.add_libpath('/usr/lib/arm-linux-gnueabihf')
	ld.add_libpath('/lib/arm-linux-gnueabihf')
	ld.add_libpath('/usr/lib/riscv64-linux-gnu')
	ld.add_libpath('/lib/riscv64-linux-gnu')
	ld.add_libpath('/opt/vcpkg/installed/x64-linux-dynamic/lib')
}

pub fn load_dbus() !&LibDBus {
	ld := rtld.new(true)
	add_common_libpaths(ld)
	mut lib := &LibDBus{
		ld: ld
	}
	lib.ld.link('dbus-1', rtld.LinkOption{}) or {
		return error('libdbus-1 not found: $err')
	}

	lib.ld.resolve('dbus_error_init', &lib.api.error_init) or {
		return error('libdbus-1 missing dbus_error_init: $err')
	}
	lib.ld.resolve('dbus_error_free', &lib.api.error_free) or {
		return error('libdbus-1 missing dbus_error_free: $err')
	}
	lib.ld.resolve('dbus_error_is_set', &lib.api.error_is_set) or {
		return error('libdbus-1 missing dbus_error_is_set: $err')
	}
	lib.ld.resolve('dbus_bus_get_private', &lib.api.bus_get_private) or {
		return error('libdbus-1 missing dbus_bus_get_private: $err')
	}
	lib.ld.resolve('dbus_bus_get_unique_name', &lib.api.bus_get_unique_name) or {
		return error('libdbus-1 missing dbus_bus_get_unique_name: $err')
	}
	lib.ld.resolve('dbus_bus_request_name', &lib.api.bus_request_name) or {
		return error('libdbus-1 missing dbus_bus_request_name: $err')
	}
	lib.ld.resolve('dbus_bus_release_name', &lib.api.bus_release_name) or {
		return error('libdbus-1 missing dbus_bus_release_name: $err')
	}
	lib.ld.resolve('dbus_bus_name_has_owner', &lib.api.bus_name_has_owner) or {
		return error('libdbus-1 missing dbus_bus_name_has_owner: $err')
	}
	lib.ld.resolve('dbus_connection_set_exit_on_disconnect', &lib.api.connection_set_exit_on_disconnect) or {
		return error('libdbus-1 missing dbus_connection_set_exit_on_disconnect: $err')
	}
	lib.ld.resolve('dbus_connection_read_write', &lib.api.connection_read_write) or {
		return error('libdbus-1 missing dbus_connection_read_write: $err')
	}
	lib.ld.resolve('dbus_connection_pop_message', &lib.api.connection_pop_message) or {
		return error('libdbus-1 missing dbus_connection_pop_message: $err')
	}
	lib.ld.resolve('dbus_connection_send', &lib.api.connection_send) or {
		return error('libdbus-1 missing dbus_connection_send: $err')
	}
	lib.ld.resolve('dbus_connection_flush', &lib.api.connection_flush) or {
		return error('libdbus-1 missing dbus_connection_flush: $err')
	}
	lib.ld.resolve('dbus_connection_close', &lib.api.connection_close) or {
		return error('libdbus-1 missing dbus_connection_close: $err')
	}
	lib.ld.resolve('dbus_connection_unref', &lib.api.connection_unref) or {
		return error('libdbus-1 missing dbus_connection_unref: $err')
	}
	lib.ld.resolve('dbus_connection_send_with_reply_and_block', &lib.api.connection_send_with_reply_and_block) or {
		return error('libdbus-1 missing dbus_connection_send_with_reply_and_block: $err')
	}
	lib.ld.resolve('dbus_message_new_method_call', &lib.api.message_new_method_call) or {
		return error('libdbus-1 missing dbus_message_new_method_call: $err')
	}
	lib.ld.resolve('dbus_message_new_method_return', &lib.api.message_new_method_return) or {
		return error('libdbus-1 missing dbus_message_new_method_return: $err')
	}
	lib.ld.resolve('dbus_message_new_signal', &lib.api.message_new_signal) or {
		return error('libdbus-1 missing dbus_message_new_signal: $err')
	}
	lib.ld.resolve('dbus_message_new_error', &lib.api.message_new_error) or {
		return error('libdbus-1 missing dbus_message_new_error: $err')
	}
	lib.ld.resolve('dbus_message_unref', &lib.api.message_unref) or {
		return error('libdbus-1 missing dbus_message_unref: $err')
	}
	lib.ld.resolve('dbus_message_get_type', &lib.api.message_get_type) or {
		return error('libdbus-1 missing dbus_message_get_type: $err')
	}
	lib.ld.resolve('dbus_message_get_path', &lib.api.message_get_path) or {
		return error('libdbus-1 missing dbus_message_get_path: $err')
	}
	lib.ld.resolve('dbus_message_get_interface', &lib.api.message_get_interface) or {
		return error('libdbus-1 missing dbus_message_get_interface: $err')
	}
	lib.ld.resolve('dbus_message_get_member', &lib.api.message_get_member) or {
		return error('libdbus-1 missing dbus_message_get_member: $err')
	}
	lib.ld.resolve('dbus_message_get_sender', &lib.api.message_get_sender) or {
		return error('libdbus-1 missing dbus_message_get_sender: $err')
	}
	lib.ld.resolve('dbus_message_get_signature', &lib.api.message_get_signature) or {
		return error('libdbus-1 missing dbus_message_get_signature: $err')
	}
	lib.ld.resolve('dbus_message_is_method_call', &lib.api.message_is_method_call) or {
		return error('libdbus-1 missing dbus_message_is_method_call: $err')
	}
	lib.ld.resolve('dbus_message_is_signal', &lib.api.message_is_signal) or {
		return error('libdbus-1 missing dbus_message_is_signal: $err')
	}
	lib.ld.resolve('dbus_message_iter_init', &lib.api.iter_init) or {
		return error('libdbus-1 missing dbus_message_iter_init: $err')
	}
	lib.ld.resolve('dbus_message_iter_has_next', &lib.api.iter_has_next) or {
		return error('libdbus-1 missing dbus_message_iter_has_next: $err')
	}
	lib.ld.resolve('dbus_message_iter_next', &lib.api.iter_next) or {
		return error('libdbus-1 missing dbus_message_iter_next: $err')
	}
	lib.ld.resolve('dbus_message_iter_get_arg_type', &lib.api.iter_get_arg_type) or {
		return error('libdbus-1 missing dbus_message_iter_get_arg_type: $err')
	}
	lib.ld.resolve('dbus_message_iter_get_element_type', &lib.api.iter_get_element_type) or {
		return error('libdbus-1 missing dbus_message_iter_get_element_type: $err')
	}
	lib.ld.resolve('dbus_message_iter_get_signature', &lib.api.iter_get_signature) or {
		return error('libdbus-1 missing dbus_message_iter_get_signature: $err')
	}
	lib.ld.resolve('dbus_message_iter_recurse', &lib.api.iter_recurse) or {
		return error('libdbus-1 missing dbus_message_iter_recurse: $err')
	}
	lib.ld.resolve('dbus_message_iter_get_basic', &lib.api.iter_get_basic) or {
		return error('libdbus-1 missing dbus_message_iter_get_basic: $err')
	}
	lib.ld.resolve('dbus_message_iter_get_fixed_array', &lib.api.iter_get_fixed_array) or {
		return error('libdbus-1 missing dbus_message_iter_get_fixed_array: $err')
	}
	lib.ld.resolve('dbus_message_iter_init_append', &lib.api.iter_init_append) or {
		return error('libdbus-1 missing dbus_message_iter_init_append: $err')
	}
	lib.ld.resolve('dbus_message_iter_append_basic', &lib.api.iter_append_basic) or {
		return error('libdbus-1 missing dbus_message_iter_append_basic: $err')
	}
	lib.ld.resolve('dbus_message_iter_append_fixed_array', &lib.api.iter_append_fixed_array) or {
		return error('libdbus-1 missing dbus_message_iter_append_fixed_array: $err')
	}
	lib.ld.resolve('dbus_message_iter_open_container', &lib.api.iter_open_container) or {
		return error('libdbus-1 missing dbus_message_iter_open_container: $err')
	}
	lib.ld.resolve('dbus_message_iter_close_container', &lib.api.iter_close_container) or {
		return error('libdbus-1 missing dbus_message_iter_close_container: $err')
	}
	lib.ld.resolve('dbus_message_iter_abandon_container', &lib.api.iter_abandon_container) or {
		return error('libdbus-1 missing dbus_message_iter_abandon_container: $err')
	}

	return lib
}

pub fn (lib &LibDBus) loaded_paths() []string {
	return rtld.ldd()
}

pub fn (lib &LibDBus) pid() int {
	return os.getpid()
}

// ==================== dbus_bus.v ====================
// Minimal private session-bus connection wrapper over libdbus loaded by rtld.

pub fn ptr_to_string(p charptr) string {
	if p == charptr(0) {
		return ''
	}
	return unsafe { cstring_to_vstring(p) }
}

pub fn dbus_error_string(lib &LibDBus, err &DBusError) string {
	if lib.api.error_is_set(err) == 0 {
		return 'unknown dbus error'
	}
	name := ptr_to_string(err.name)
	msg := ptr_to_string(err.message)
	if name == '' {
		return msg
	}
	if msg == '' {
		return name
	}
	return '${name}: ${msg}'
}

pub struct Bus {
pub mut:
	lib         &LibDBus
	conn        voidptr
	unique_name string
}

pub fn connect_session(lib &LibDBus) !&Bus {
	mut err := DBusError{}
	lib.api.error_init(&err)
	conn := lib.api.bus_get_private(dbus_bus_session, &err)
	if conn == voidptr(0) {
		msg := dbus_error_string(lib, &err)
		lib.api.error_free(&err)
		return error('cannot connect to session bus: $msg')
	}
	lib.api.error_free(&err)
	lib.api.connection_set_exit_on_disconnect(conn, 0)
	unique := ptr_to_string(lib.api.bus_get_unique_name(conn))
	return &Bus{
		lib:         lib
		conn:        conn
		unique_name: unique
	}
}

pub fn (mut b Bus) request_name(name string, flags u32) ! {
	mut err := DBusError{}
	b.lib.api.error_init(&err)
	rv := b.lib.api.bus_request_name(b.conn, charptr(name.str), flags, &err)
	if rv != dbus_request_name_reply_primary_owner && rv != dbus_request_name_reply_already_owner {
		msg := dbus_error_string(b.lib, &err)
		b.lib.api.error_free(&err)
		return error('cannot request name $name (reply $rv): $msg')
	}
	b.lib.api.error_free(&err)
}

pub fn (mut b Bus) release_name(name string) ! {
	mut err := DBusError{}
	b.lib.api.error_init(&err)
	rv := b.lib.api.bus_release_name(b.conn, charptr(name.str), &err)
	if rv < 0 {
		msg := dbus_error_string(b.lib, &err)
		b.lib.api.error_free(&err)
		return error('cannot release name $name: $msg')
	}
	b.lib.api.error_free(&err)
}

pub fn (mut b Bus) name_has_owner(name string) !bool {
	mut err := DBusError{}
	b.lib.api.error_init(&err)
	rv := b.lib.api.bus_name_has_owner(b.conn, charptr(name.str), &err)
	if b.lib.api.error_is_set(&err) != 0 {
		msg := dbus_error_string(b.lib, &err)
		b.lib.api.error_free(&err)
		return error('cannot query name $name: $msg')
	}
	b.lib.api.error_free(&err)
	return rv != 0
}

pub fn (mut b Bus) read_write(timeout_ms int) !bool {
	rv := b.lib.api.connection_read_write(b.conn, timeout_ms)
	return rv != 0
}

pub fn (mut b Bus) pop_message() voidptr {
	return b.lib.api.connection_pop_message(b.conn)
}

pub fn (mut b Bus) send(msg voidptr) ! {
	if msg == voidptr(0) {
		return error('cannot send nil message')
	}
	mut serial := u32(0)
	ok := b.lib.api.connection_send(b.conn, msg, &serial)
	if ok == 0 {
		return error('dbus_connection_send failed')
	}
	b.lib.api.connection_flush(b.conn)
}

pub fn (mut b Bus) call(dest string, path string, iface string, method string, timeout_ms int, build fn (lib &LibDBus, msg voidptr) !) !voidptr {
	msg := b.lib.api.message_new_method_call(charptr(dest.str), charptr(path.str), charptr(iface.str), charptr(method.str))
	if msg == voidptr(0) {
		return error('cannot create method call ${iface}.${method}')
	}
	build(b.lib, msg) or {
		b.lib.api.message_unref(msg)
		return err
	}
	mut err := DBusError{}
	b.lib.api.error_init(&err)
	reply := b.lib.api.connection_send_with_reply_and_block(b.conn, msg, timeout_ms, &err)
	b.lib.api.message_unref(msg)
	if reply == voidptr(0) {
		emsg := dbus_error_string(b.lib, &err)
		b.lib.api.error_free(&err)
		return error('call ${iface}.${method} failed: $emsg')
	}
	b.lib.api.error_free(&err)
	return reply
}

pub fn (mut b Bus) send_with_reply(msg voidptr, timeout_ms int) !voidptr {
	if msg == voidptr(0) {
		return error('cannot send nil message')
	}
	mut err := DBusError{}
	b.lib.api.error_init(&err)
	reply := b.lib.api.connection_send_with_reply_and_block(b.conn, msg, timeout_ms, &err)
	b.lib.api.message_unref(msg)
	if reply == voidptr(0) {
		emsg := dbus_error_string(b.lib, &err)
		b.lib.api.error_free(&err)
		return error('dbus call failed: $emsg')
	}
	b.lib.api.error_free(&err)
	return reply
}

pub fn (mut b Bus) close() {
	if b.conn != voidptr(0) {
		b.lib.api.connection_close(b.conn)
		b.lib.api.connection_unref(b.conn)
		b.conn = voidptr(0)
	}
}

// ==================== dbus_msg.v ====================
// D-Bus message/iterator helpers.  All libdbus calls go through LibDBus.api,
// which was resolved by vcp/rtld at runtime.

pub struct Iter {
pub mut:
	lib &LibDBus
	it  DBusMessageIter
}

pub fn new_method_call(lib &LibDBus, dest string, path string, iface string, method string) !voidptr {
	msg := lib.api.message_new_method_call(charptr(dest.str), charptr(path.str), charptr(iface.str), charptr(method.str))
	if msg == voidptr(0) {
		return error('cannot create method call ${iface}.${method}')
	}
	return msg
}

pub fn new_method_return(lib &LibDBus, call voidptr) !voidptr {
	msg := lib.api.message_new_method_return(call)
	if msg == voidptr(0) {
		return error('cannot create method return')
	}
	return msg
}

pub fn new_signal(lib &LibDBus, path string, iface string, name string) !voidptr {
	msg := lib.api.message_new_signal(charptr(path.str), charptr(iface.str), charptr(name.str))
	if msg == voidptr(0) {
		return error('cannot create signal ${iface}.${name}')
	}
	return msg
}

pub fn new_error(lib &LibDBus, call voidptr, name string, message string) !voidptr {
	msg := lib.api.message_new_error(call, charptr(name.str), charptr(message.str))
	if msg == voidptr(0) {
		return error('cannot create error reply')
	}
	return msg
}

pub fn msg_unref(lib &LibDBus, msg voidptr) {
	if msg != voidptr(0) {
		lib.api.message_unref(msg)
	}
}

pub fn msg_iter(lib &LibDBus, msg voidptr) !Iter {
	mut it := DBusMessageIter{}
	if lib.api.iter_init(msg, &it) == 0 {
		return error('message has no arguments')
	}
	return Iter{
		lib: lib
		it:  it
	}
}

pub fn append_string(lib &LibDBus, it &DBusMessageIter, s string) ! {
	p := charptr(s.str)
	if lib.api.iter_append_basic(it, dbus_type_string, voidptr(&p)) == 0 {
		return error('append string failed')
	}
}

pub fn append_object_path(lib &LibDBus, it &DBusMessageIter, s string) ! {
	p := charptr(s.str)
	if lib.api.iter_append_basic(it, dbus_type_object_path, voidptr(&p)) == 0 {
		return error('append object path failed')
	}
}

pub fn append_signature(lib &LibDBus, it &DBusMessageIter, s string) ! {
	p := charptr(s.str)
	if lib.api.iter_append_basic(it, dbus_type_signature, voidptr(&p)) == 0 {
		return error('append signature failed')
	}
}

pub fn append_int32(lib &LibDBus, it &DBusMessageIter, v int) ! {
	if lib.api.iter_append_basic(it, dbus_type_int32, voidptr(&v)) == 0 {
		return error('append int32 failed')
	}
}

pub fn append_uint32(lib &LibDBus, it &DBusMessageIter, v u32) ! {
	if lib.api.iter_append_basic(it, dbus_type_uint32, voidptr(&v)) == 0 {
		return error('append uint32 failed')
	}
}

pub fn append_bool(lib &LibDBus, it &DBusMessageIter, v bool) ! {
	b := u32(if v { 1 } else { 0 })
	if lib.api.iter_append_basic(it, dbus_type_boolean, voidptr(&b)) == 0 {
		return error('append bool failed')
	}
}

pub fn open_container(lib &LibDBus, it &DBusMessageIter, typ int, sig string, sub &DBusMessageIter) ! {
	s := if sig == '' { charptr(0) } else { charptr(sig.str) }
	if lib.api.iter_open_container(it, typ, s, sub) == 0 {
		return error('open container $typ failed')
	}
}

pub fn close_container(lib &LibDBus, it &DBusMessageIter, sub &DBusMessageIter) ! {
	if lib.api.iter_close_container(it, sub) == 0 {
		return error('close container failed')
	}
}

pub fn abandon_container(lib &LibDBus, it &DBusMessageIter, sub &DBusMessageIter) {
	lib.api.iter_abandon_container(it, sub)
}

pub fn append_empty_string_array(lib &LibDBus, it &DBusMessageIter) ! {
	mut sub := DBusMessageIter{}
	open_container(lib, it, dbus_type_array, 's', &sub)!
	close_container(lib, it, &sub)!
}

pub fn append_empty_pixmaps(lib &LibDBus, it &DBusMessageIter) ! {
	mut sub := DBusMessageIter{}
	open_container(lib, it, dbus_type_array, '(iiay)', &sub)!
	close_container(lib, it, &sub)!
}

pub fn append_empty_int_array(lib &LibDBus, it &DBusMessageIter) ! {
	mut sub := DBusMessageIter{}
	open_container(lib, it, dbus_type_array, 'i', &sub)!
	close_container(lib, it, &sub)!
}

pub fn iter_init_append(lib &LibDBus, msg voidptr) DBusMessageIter {
	mut it := DBusMessageIter{}
	lib.api.iter_init_append(msg, &it)
	return it
}

pub fn append_byte_array(lib &LibDBus, it &DBusMessageIter, data []u8) ! {
	mut sub := DBusMessageIter{}
	open_container(lib, it, dbus_type_array, 'y', &sub)!
	if data.len > 0 {
		if lib.api.iter_append_fixed_array(&sub, dbus_type_byte, voidptr(data.data), data.len) == 0 {
			abandon_container(lib, it, &sub)
			return error('append byte array failed')
		}
	}
	close_container(lib, it, &sub)!
}

pub fn get_arg_type(lib &LibDBus, it &DBusMessageIter) int {
	return lib.api.iter_get_arg_type(it)
}

pub fn iter_next(lib &LibDBus, it &DBusMessageIter) bool {
	return lib.api.iter_next(it) != 0
}

pub fn get_string(lib &LibDBus, it &DBusMessageIter) string {
	mut p := charptr(0)
	lib.api.iter_get_basic(it, voidptr(&p))
	return ptr_to_string(p)
}

pub fn get_object_path(lib &LibDBus, it &DBusMessageIter) string {
	return get_string(lib, it)
}

pub fn get_int32(lib &LibDBus, it &DBusMessageIter) int {
	mut v := int(0)
	lib.api.iter_get_basic(it, voidptr(&v))
	return v
}

pub fn get_uint32(lib &LibDBus, it &DBusMessageIter) u32 {
	mut v := u32(0)
	lib.api.iter_get_basic(it, voidptr(&v))
	return v
}

pub fn get_bool(lib &LibDBus, it &DBusMessageIter) bool {
	mut v := u32(0)
	lib.api.iter_get_basic(it, voidptr(&v))
	return v != 0
}

pub fn iter_recurse(lib &LibDBus, it &DBusMessageIter, sub &DBusMessageIter) {
	lib.api.iter_recurse(it, sub)
}

pub fn get_string_array(lib &LibDBus, it &DBusMessageIter) []string {
	mut out := []string{}
	mut sub := DBusMessageIter{}
	iter_recurse(lib, it, &sub)
	for {
		if get_arg_type(lib, &sub) != dbus_type_string {
			break
		}
		out << get_string(lib, &sub)
		if !iter_next(lib, &sub) {
			break
		}
	}
	return out
}

pub fn get_int_array(lib &LibDBus, it &DBusMessageIter) []int {
	mut out := []int{}
	mut sub := DBusMessageIter{}
	iter_recurse(lib, it, &sub)
	for {
		if get_arg_type(lib, &sub) != dbus_type_int32 {
			break
		}
		out << get_int32(lib, &sub)
		if !iter_next(lib, &sub) {
			break
		}
	}
	return out
}

// ==================== protocol.v ====================
// Runtime XML protocol metadata, parsed with touse/xml.


pub const sni_xml = $embed_file('xml/org.kde.StatusNotifierItem.xml').to_string()
pub const sni_fdo_xml = $embed_file('xml/org.freedesktop.StatusNotifierItem.xml').to_string()
pub const dbusmenu_xml = $embed_file('xml/com.canonical.dbusmenu.xml').to_string()
pub const notify_xml = $embed_file('xml/org.freedesktop.Notifications.xml').to_string()

pub const std_props_xml = '<interface name="org.freedesktop.DBus.Properties">' +
	'<method name="Get"><arg name="interface_name" type="s" direction="in"/>' +
	'<arg name="property_name" type="s" direction="in"/><arg name="value" type="v" direction="out"/></method>' +
	'<method name="GetAll"><arg name="interface_name" type="s" direction="in"/>' +
	'<arg name="properties" type="a{sv}" direction="out"/></method>' +
	'<method name="Set"><arg name="interface_name" type="s" direction="in"/>' +
	'<arg name="property_name" type="s" direction="in"/><arg name="value" type="v" direction="in"/></method>' +
	'<signal name="PropertiesChanged"><arg name="interface_name" type="s"/>' +
	'<arg name="changed_properties" type="a{sv}"/><arg name="invalidated_properties" type="as"/></signal>' +
	'</interface>'

pub const std_introspect_xml = '<interface name="org.freedesktop.DBus.Introspectable">' +
	'<method name="Introspect"><arg name="xml_data" type="s" direction="out"/></method></interface>'

pub const std_peer_xml = '<interface name="org.freedesktop.DBus.Peer">' +
	'<method name="Ping"/><method name="GetMachineId"><arg name="machine_uuid" type="s" direction="out"/></method>' +
	'</interface>'

pub struct ArgDef {
pub:
	name      string
	typ       string
	direction string
}

pub struct MethodDef {
pub:
	name string
	args []ArgDef
}

pub struct PropertyDef {
pub:
	name   string
	typ    string
	access string
}

pub struct SignalDef {
pub:
	name string
	args []ArgDef
}

pub struct InterfaceDef {
pub:
	name       string
	xml        string
	methods    []MethodDef
	properties []PropertyDef
	signals    []SignalDef
}

pub struct ProtocolSet {
pub:
	sni      InterfaceDef
	sni_fdo  InterfaceDef
	dbusmenu InterfaceDef
	notify   InterfaceDef
}

fn xml_attr(node &xml.Node2, key string) string {
	for i := 0; i < node.attr_count(); i++ {
		if node.attr_name(i) == key {
			return node.attr_value(i)
		}
	}
	return ''
}

fn parse_arg_nodes(node &xml.Node2) []ArgDef {
	mut args := []ArgDef{}
	for i := 0; i < node.count(); i++ {
		child := node.at(i)
		if child.name() != 'arg' {
			continue
		}
		args << ArgDef{
			name:      xml_attr(child, 'name')
			typ:       xml_attr(child, 'type')
			direction: xml_attr(child, 'direction')
		}
	}
	return args
}

fn interface_from_node(node &xml.Node2, wanted string) !InterfaceDef {
	name := xml_attr(node, 'name')
	if name != wanted {
		return error('interface $name != $wanted')
	}
	mut def := InterfaceDef{
		name: name
	}
	for i := 0; i < node.count(); i++ {
		child := node.at(i)
		match child.name() {
			'method' {
				def.methods << MethodDef{
					name: xml_attr(child, 'name')
					args: parse_arg_nodes(child)
				}
			}
			'property' {
				def.properties << PropertyDef{
					name:   xml_attr(child, 'name')
					typ:    xml_attr(child, 'type')
					access: xml_attr(child, 'access')
				}
			}
			'signal' {
				def.signals << SignalDef{
					name: xml_attr(child, 'name')
					args: parse_arg_nodes(child)
				}
			}
			else {}
		}
	}
	return def
}

pub fn parse_interface_xml(text string, wanted string) !InterfaceDef {
	doc := xml.parse_document(text)
	if doc == vnil {
		return error('XML parse failed: ${xml.last_error()}')
	}
	defer { doc.free() }
	root := doc.root()
	if root.name() == 'interface' {
		mut def := interface_from_node(root, wanted)!
		def.xml = text
		return def
	}
	for i := 0; i < root.count(); i++ {
		child := root.at(i)
		if child.name() == 'interface' && xml_attr(child, 'name') == wanted {
			mut def := interface_from_node(child, wanted)!
			def.xml = text
			return def
		}
	}
	return error('interface $wanted not found')
}

pub fn parse_protocols() !ProtocolSet {
	sni := parse_interface_xml(sni_xml, 'org.kde.StatusNotifierItem')!
	sni_fdo := parse_interface_xml(sni_fdo_xml, 'org.freedesktop.StatusNotifierItem')!
	menu := parse_interface_xml(dbusmenu_xml, 'com.canonical.dbusmenu')!
	notify := parse_interface_xml(notify_xml, 'org.freedesktop.Notifications')!
	return ProtocolSet{
		sni:      sni
		sni_fdo:  sni_fdo
		dbusmenu: menu
		notify:   notify
	}
}

pub fn introspect_sni() string {
	return '<node>' + std_props_xml + std_introspect_xml + std_peer_xml + sni_xml +
		sni_fdo_xml + '</node>'
}

pub fn introspect_menu() string {
	return '<node>' + std_props_xml + std_introspect_xml + std_peer_xml + dbusmenu_xml + '</node>'
}

// ==================== dbusmenu.v ====================
// Menu model and com.canonical.dbusmenu encoding.

pub enum MenuItemKind {
	normal
	check
	radio
	separator
	submenu
}

pub type MenuCallback = fn (user_data voidptr, item_id int, checked bool)

pub struct MenuItem {
pub mut:
	id        int
	label     string
	kind      MenuItemKind = .normal
	enabled   bool         = true
	visible   bool         = true
	checked   bool
	icon_name string
	children  []MenuItem
	on_click  MenuCallback
	user_data voidptr
}

pub struct Menu {
pub mut:
	items   []MenuItem
	next_id int
}

pub struct MenuSnapshot {
pub:
	id        int
	label     string
	kind      MenuItemKind
	checked   bool
	on_click  MenuCallback
	user_data voidptr
}

pub fn (mut m Menu) add_item(label string, cb MenuCallback) int {
	m.items << MenuItem{
		label:    label
		on_click: cb
	}
	return m.items.len - 1
}

pub fn (mut m Menu) add_check(label string, checked bool, cb MenuCallback) int {
	m.items << MenuItem{
		label:    label
		kind:     .check
		checked:  checked
		on_click: cb
	}
	return m.items.len - 1
}

pub fn (mut m Menu) add_radio(label string, checked bool, cb MenuCallback) int {
	m.items << MenuItem{
		label:    label
		kind:     .radio
		checked:  checked
		on_click: cb
	}
	return m.items.len - 1
}

pub fn (mut m Menu) add_separator() int {
	m.items << MenuItem{
		kind: .separator
	}
	return m.items.len - 1
}

pub fn (mut m Menu) add_submenu(label string) int {
	m.items << MenuItem{
		label: label
		kind:  .submenu
	}
	return m.items.len - 1
}

pub fn (mut m Menu) add_child(parent int, item MenuItem) {
	if parent >= 0 && parent < m.items.len {
		m.items[parent].children << item
	}
}

fn assign_children(mut items []MenuItem, mut next &int, mut snap map[int]MenuSnapshot) {
	for i in 0 .. items.len {
		if items[i].id == 0 {
			items[i].id = *next
			*next = *next + 1
		}
		snap[items[i].id] = MenuSnapshot{
			id:        items[i].id
			label:     items[i].label
			kind:      items[i].kind
			checked:   items[i].checked
			on_click:  items[i].on_click
			user_data: items[i].user_data
		}
		if items[i].children.len > 0 {
			assign_children(mut items[i].children, mut next, mut snap)
		}
	}
}

pub fn (mut m Menu) assign_ids() map[int]MenuSnapshot {
	mut snap := map[int]MenuSnapshot{}
	mut next := m.next_id
	if next < 1 {
		next = 1
	}
	assign_children(mut m.items, mut next, mut snap)
	m.next_id = next
	return snap
}

fn remove_from(mut items []MenuItem, id int) bool {
	for i in 0 .. items.len {
		if items[i].id == id {
			items.delete(i)
			return true
		}
		if items[i].children.len > 0 {
			if remove_from(mut items[i].children, id) {
				return true
			}
		}
	}
	return false
}

pub fn (mut m Menu) remove(id int) bool {
	return remove_from(mut m.items, id)
}

pub fn (mut m Menu) set_enabled(id int, enabled bool) bool {
	if mut item := find_item(m.items, id) {
		item.enabled = enabled
		return true
	}
	return false
}

pub fn (mut m Menu) set_visible(id int, visible bool) bool {
	if mut item := find_item(m.items, id) {
		item.visible = visible
		return true
	}
	return false
}

pub fn (mut m Menu) set_checked(id int, checked bool) bool {
	if mut item := find_item(m.items, id) {
		item.checked = checked
		return true
	}
	return false
}

fn find_item(items []MenuItem, id int) ?&MenuItem {
	for i in 0 .. items.len {
		if items[i].id == id {
			return &items[i]
		}
		if items[i].children.len > 0 {
			if found := find_item(items[i].children, id) {
				return found
			}
		}
	}
	return none
}

fn wants_prop(names []string, name string) bool {
	return names.len == 0 || name in names
}

fn append_menu_props(lib &LibDBus, it &DBusMessageIter, item &MenuItem, names []string) ! {
	mut arr := DBusMessageIter{}
	open_container(lib, it, dbus_type_array, '{sv}', &arr)!
	if wants_prop(names, 'label') && item.kind != .separator {
		append_dict_string(lib, &arr, 'label', item.label)!
	}
	if wants_prop(names, 'enabled') {
		append_dict_bool(lib, &arr, 'enabled', item.enabled)!
	}
	if wants_prop(names, 'visible') {
		append_dict_bool(lib, &arr, 'visible', item.visible)!
	}
	if wants_prop(names, 'type') {
		typ := if item.kind == .separator { 'separator' } else { 'standard' }
		append_dict_string(lib, &arr, 'type', typ)!
	}
	if wants_prop(names, 'toggle-type') {
		if item.kind == .check {
			append_dict_string(lib, &arr, 'toggle-type', 'checkmark')!
		} else if item.kind == .radio {
			append_dict_string(lib, &arr, 'toggle-type', 'radio')!
		}
	}
	if wants_prop(names, 'toggle-state') && (item.kind == .check || item.kind == .radio) {
		append_dict_int(lib, &arr, 'toggle-state', if item.checked { 1 } else { 0 })!
	}
	if wants_prop(names, 'children-display') && item.children.len > 0 {
		append_dict_string(lib, &arr, 'children-display', 'submenu')!
	}
	if wants_prop(names, 'icon-name') && item.icon_name != '' {
		append_dict_string(lib, &arr, 'icon-name', item.icon_name)!
	}
	close_container(lib, it, &arr)!
}

fn append_dict_entry(lib &LibDBus, arr &DBusMessageIter, key string) !DBusMessageIter {
	mut entry := DBusMessageIter{}
	open_container(lib, arr, dbus_type_dict_entry, '', &entry)!
	append_string(lib, &entry, key)!
	return entry
}

pub fn append_dict_string(lib &LibDBus, arr &DBusMessageIter, key string, value string) ! {
	mut entry := append_dict_entry(lib, arr, key)!
	mut v := DBusMessageIter{}
	open_container(lib, &entry, dbus_type_variant, 's', &v)!
	append_string(lib, &v, value)!
	close_container(lib, &entry, &v)!
	close_container(lib, arr, &entry)!
}

pub fn append_dict_bool(lib &LibDBus, arr &DBusMessageIter, key string, value bool) ! {
	mut entry := append_dict_entry(lib, arr, key)!
	mut v := DBusMessageIter{}
	open_container(lib, &entry, dbus_type_variant, 'b', &v)!
	append_bool(lib, &v, value)!
	close_container(lib, &entry, &v)!
	close_container(lib, arr, &entry)!
}

pub fn append_dict_int(lib &LibDBus, arr &DBusMessageIter, key string, value int) ! {
	mut entry := append_dict_entry(lib, arr, key)!
	mut v := DBusMessageIter{}
	open_container(lib, &entry, dbus_type_variant, 'i', &v)!
	append_int32(lib, &v, value)!
	close_container(lib, &entry, &v)!
	close_container(lib, arr, &entry)!
}

fn append_layout_item(lib &LibDBus, it &DBusMessageIter, item &MenuItem, names []string) ! {
	mut st := DBusMessageIter{}
	open_container(lib, it, dbus_type_struct, '', &st)!
	append_int32(lib, &st, item.id)!
	append_menu_props(lib, &st, item, names)!
	mut children := DBusMessageIter{}
	open_container(lib, &st, dbus_type_array, 'v', &children)!
	for child in item.children {
		mut v := DBusMessageIter{}
		open_container(lib, &children, dbus_type_variant, '(ia{sv}av)', &v)!
		append_layout_item(lib, &v, child, names)!
		close_container(lib, &children, &v)!
	}
	close_container(lib, &st, &children)!
	close_container(lib, it, &st)!
}

pub fn append_menu_layout(lib &LibDBus, it &DBusMessageIter, menu &Menu, names []string) ! {
	mut st := DBusMessageIter{}
	open_container(lib, it, dbus_type_struct, '', &st)!
	append_int32(lib, &st, 0)!
	mut props := DBusMessageIter{}
	open_container(lib, &st, dbus_type_array, '{sv}', &props)!
	close_container(lib, &st, &props)!
	mut children := DBusMessageIter{}
	open_container(lib, &st, dbus_type_array, 'v', &children)!
	for item in menu.items {
		mut v := DBusMessageIter{}
		open_container(lib, &children, dbus_type_variant, '(ia{sv}av)', &v)!
		append_layout_item(lib, &v, item, names)!
		close_container(lib, &children, &v)!
	}
	close_container(lib, &st, &children)!
	close_container(lib, it, &st)!
}

pub fn append_menu_item_props(lib &LibDBus, it &DBusMessageIter, item &MenuItem, names []string) ! {
	mut st := DBusMessageIter{}
	open_container(lib, it, dbus_type_struct, '', &st)!
	append_int32(lib, &st, item.id)!
	append_menu_props(lib, &st, item, names)!
	close_container(lib, it, &st)!
}

// ==================== sni.v ====================
// StatusNotifierItem + dbusmenu + Notifications implementation.


pub struct TrayOptions {
pub:
	id        string = 'dtray'
	title     string = 'dtray'
	category  string = 'ApplicationStatus'
	icon_name string
	icon_theme_path string
}

pub struct Tray {
pub mut:
	opts           TrayOptions
	lib            &LibDBus
	bus            &Bus
	protocols      ProtocolSet
	item_name      string
	watcher_name   string
	host_registered bool
	icon_name      string
	icon_theme_path string
	title          string
	tooltip_title  string
	tooltip_body   string
	status         string
	menu           &Menu = nil
	menu_revision  u32
	snapshot       map[int]MenuSnapshot
	running        bool
}

pub const item_path = '/StatusNotifierItem'
pub const menu_path = '/MenuBar'
pub const watcher_path = '/StatusNotifierWatcher'
pub const notifications_path = '/org/freedesktop/Notifications'

pub fn new(opts TrayOptions) !&Tray {
	lib := load_dbus()!
	protocols := parse_protocols()!
	bus := connect_session(lib)!
	item_name := 'org.kde.StatusNotifierItem-${os.getpid()}-1'
	bus.request_name(item_name, dbus_name_flag_do_not_queue)!
	mut t := &Tray{
		opts:            opts
		lib:             lib
		bus:             bus
		protocols:       protocols
		item_name:       item_name
		watcher_name:    ''
		host_registered: false
		icon_name:       opts.icon_name
		icon_theme_path: opts.icon_theme_path
		title:           opts.title
		tooltip_title:   ''
		tooltip_body:    ''
		status:          'Active'
		menu:            vnil
		menu_revision:   0
		snapshot:        map[int]MenuSnapshot{}
		running:         true
	}
	t.register() or {
		t.bus.close()
		return err
	}
	return t
}

fn (mut t Tray) find_watcher() !string {
	for name in ['org.kde.StatusNotifierWatcher', 'org.freedesktop.StatusNotifierWatcher'] {
		if t.bus.name_has_owner(name)! {
			return name
		}
	}
	return error('no StatusNotifierWatcher on the session bus')
}

fn watcher_iface(name string) string {
	if name == 'org.freedesktop.StatusNotifierWatcher' {
		return 'org.freedesktop.StatusNotifierWatcher'
	}
	return 'org.kde.StatusNotifierWatcher'
}

fn (mut t Tray) query_host_registered(watcher string) !bool {
	msg := new_method_call(t.lib, watcher, watcher_path, 'org.freedesktop.DBus.Properties', 'Get')!
	mut it := iter_init_append(t.lib, msg)
	append_string(t.lib, &it, watcher_iface(watcher)) or {
		msg_unref(t.lib, msg)
		return err
	}
	append_string(t.lib, &it, 'IsStatusNotifierHostRegistered') or {
		msg_unref(t.lib, msg)
		return err
	}
	reply := t.bus.send_with_reply(msg, 5000)!
	defer { msg_unref(t.lib, reply) }
	mut args := msg_iter(t.lib, reply)!
	if get_arg_type(t.lib, &args.it) != dbus_type_variant {
		return error('IsStatusNotifierHostRegistered reply is not a variant')
	}
	mut sub := DBusMessageIter{}
	iter_recurse(t.lib, &args.it, &sub)
	return get_bool(t.lib, &sub)
}

fn (mut t Tray) call_register(watcher string) ! {
	msg := new_method_call(t.lib, watcher, watcher_path, watcher_iface(watcher), 'RegisterStatusNotifierItem')!
	mut it := iter_init_append(t.lib, msg)
	append_string(t.lib, &it, t.item_name) or {
		msg_unref(t.lib, msg)
		return err
	}
	reply := t.bus.send_with_reply(msg, 5000)!
	msg_unref(t.lib, reply)
}

pub fn (mut t Tray) register() ! {
	watcher := t.find_watcher()!
	t.watcher_name = watcher
	if !t.query_host_registered(watcher)! {
		return error('StatusNotifierHost is not registered on $watcher')
	}
	t.call_register(watcher)!
	t.host_registered = true
}

pub fn (mut t Tray) set_icon_name(name string) ! {
	t.icon_name = name
	t.emit_simple_signal(item_path, 'org.kde.StatusNotifierItem', 'NewIcon')
}

pub fn (mut t Tray) set_tooltip(title string, body string) ! {
	t.tooltip_title = title
	t.tooltip_body = body
	t.emit_simple_signal(item_path, 'org.kde.StatusNotifierItem', 'NewToolTip')
}

pub fn (mut t Tray) set_menu(menu &Menu) ! {
	t.menu = menu
	t.refresh_menu()
}

fn (mut t Tray) refresh_menu() {
	if t.menu == unsafe { nil } {
		return
	}
	t.snapshot = t.menu.assign_ids()
	t.menu_revision++
	t.emit_layout_updated(0)
}

pub fn (mut t Tray) add_item(label string, cb MenuCallback) int {
	if t.menu == unsafe { nil } {
		return -1
	}
	idx := t.menu.add_item(label, cb)
	t.refresh_menu()
	return t.menu.items[idx].id
}

pub fn (mut t Tray) add_check(label string, checked bool, cb MenuCallback) int {
	if t.menu == unsafe { nil } {
		return -1
	}
	idx := t.menu.add_check(label, checked, cb)
	t.refresh_menu()
	return t.menu.items[idx].id
}

pub fn (mut t Tray) add_radio(label string, checked bool, cb MenuCallback) int {
	if t.menu == unsafe { nil } {
		return -1
	}
	idx := t.menu.add_radio(label, checked, cb)
	t.refresh_menu()
	return t.menu.items[idx].id
}

pub fn (mut t Tray) add_separator() int {
	if t.menu == unsafe { nil } {
		return -1
	}
	idx := t.menu.add_separator()
	t.refresh_menu()
	return t.menu.items[idx].id
}

pub fn (mut t Tray) add_submenu(label string) int {
	if t.menu == unsafe { nil } {
		return -1
	}
	idx := t.menu.add_submenu(label)
	t.refresh_menu()
	return t.menu.items[idx].id
}

pub fn (mut t Tray) remove_menu_item(id int) bool {
	if t.menu == unsafe { nil } {
		return false
	}
	if !t.menu.remove(id) {
		return false
	}
	t.refresh_menu()
	return true
}

pub fn (mut t Tray) set_menu_item_enabled(id int, enabled bool) bool {
	if t.menu == unsafe { nil } || !t.menu.set_enabled(id, enabled) {
		return false
	}
	t.emit_item_bool_updated(id, 'enabled', enabled)
	return true
}

pub fn (mut t Tray) set_menu_item_visible(id int, visible bool) bool {
	if t.menu == unsafe { nil } || !t.menu.set_visible(id, visible) {
		return false
	}
	t.emit_item_bool_updated(id, 'visible', visible)
	return true
}

pub fn (mut t Tray) set_menu_item_checked(id int, checked bool) bool {
	if t.menu == unsafe { nil } || !t.menu.set_checked(id, checked) {
		return false
	}
	t.emit_items_properties_updated(id, checked)
	return true
}

pub fn (mut t Tray) show_message(title string, body string, timeout_ms int) !u32 {
	msg := new_method_call(t.lib, 'org.freedesktop.Notifications', notifications_path,
		'org.freedesktop.Notifications', 'Notify')!
	mut it := iter_init_append(t.lib, msg)
	append_string(t.lib, &it, t.opts.id) or { msg_unref(t.lib, msg); return err }
	append_uint32(t.lib, &it, 0) or { msg_unref(t.lib, msg); return err }
	append_string(t.lib, &it, t.icon_name) or { msg_unref(t.lib, msg); return err }
	append_string(t.lib, &it, title) or { msg_unref(t.lib, msg); return err }
	append_string(t.lib, &it, body) or { msg_unref(t.lib, msg); return err }
	append_empty_string_array(t.lib, &it) or { msg_unref(t.lib, msg); return err }
	mut hints := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_array, '{sv}', &hints) or { msg_unref(t.lib, msg); return err }
	close_container(t.lib, &it, &hints) or { msg_unref(t.lib, msg); return err }
	append_int32(t.lib, &it, timeout_ms) or { msg_unref(t.lib, msg); return err }
	reply := t.bus.send_with_reply(msg, 5000)!
	defer { msg_unref(t.lib, reply) }
	mut args := msg_iter(t.lib, reply)!
	return get_uint32(t.lib, &args.it)
}

pub fn (mut t Tray) poll(timeout_ms int) !bool {
	ok := t.bus.read_write(timeout_ms)!
	if !ok {
		t.running = false
		return false
	}
	for {
		msg := t.bus.pop_message()
		if msg == voidptr(0) {
			break
		}
		t.handle_message(msg)
		msg_unref(t.lib, msg)
	}
	return t.running
}

pub fn (mut t Tray) run() ! {
	for t.running {
		_ := t.poll(100)!
	}
}

pub fn (mut t Tray) stop() {
	t.running = false
}

pub fn (mut t Tray) cleanup() {
	if t.bus.conn != voidptr(0) {
		t.bus.release_name(t.item_name) or {}
		t.bus.close()
	}
	t.running = false
}

pub fn (t &Tray) host_available() bool {
	return t.host_registered
}

fn (mut t Tray) send_msg(msg voidptr) {
	t.bus.send(msg) or {}
	msg_unref(t.lib, msg)
}

fn (mut t Tray) reply_empty(call voidptr) {
	msg := new_method_return(t.lib, call) or { return }
	t.send_msg(msg)
}

fn (mut t Tray) reply_int_array(call voidptr, values []int) {
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	mut sub := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_array, 'i', &sub) or { msg_unref(t.lib, msg); return }
	for value in values {
		append_int32(t.lib, &sub, value) or { msg_unref(t.lib, msg); return }
	}
	close_container(t.lib, &it, &sub) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) reply_string(call voidptr, s string) {
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	append_string(t.lib, &it, s) or {
		msg_unref(t.lib, msg)
		return
	}
	t.send_msg(msg)
}

fn (mut t Tray) reply_error(call voidptr, name string, message string) {
	msg := new_error(t.lib, call, name, message) or { return }
	t.send_msg(msg)
}

fn (mut t Tray) emit_simple_signal(path string, iface string, name string) {
	msg := new_signal(t.lib, path, iface, name) or { return }
	t.send_msg(msg)
}

fn (mut t Tray) emit_new_status(status string) {
	msg := new_signal(t.lib, item_path, 'org.kde.StatusNotifierItem', 'NewStatus') or { return }
	mut it := iter_init_append(t.lib, msg)
	append_string(t.lib, &it, status) or {
		msg_unref(t.lib, msg)
		return
	}
	t.send_msg(msg)
}

fn (mut t Tray) emit_layout_updated(parent int) {
	msg := new_signal(t.lib, menu_path, 'com.canonical.dbusmenu', 'LayoutUpdated') or { return }
	mut it := iter_init_append(t.lib, msg)
	append_uint32(t.lib, &it, t.menu_revision) or { msg_unref(t.lib, msg); return }
	append_int32(t.lib, &it, parent) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) emit_items_properties_updated(id int, checked bool) {
	msg := new_signal(t.lib, menu_path, 'com.canonical.dbusmenu', 'ItemsPropertiesUpdated') or { return }
	mut it := iter_init_append(t.lib, msg)
	mut arr := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_array, '(ia{sv})', &arr) or {
		msg_unref(t.lib, msg)
		return
	}
	mut st := DBusMessageIter{}
	open_container(t.lib, &arr, dbus_type_struct, '', &st) or {
		msg_unref(t.lib, msg)
		return
	}
	append_int32(t.lib, &st, id) or { msg_unref(t.lib, msg); return }
	mut props := DBusMessageIter{}
	open_container(t.lib, &st, dbus_type_array, '{sv}', &props) or { msg_unref(t.lib, msg); return }
	append_dict_int(t.lib, &props, 'toggle-state', if checked { 1 } else { 0 }) or {
		msg_unref(t.lib, msg)
		return
	}
	close_container(t.lib, &st, &props) or { msg_unref(t.lib, msg); return }
	close_container(t.lib, &arr, &st) or { msg_unref(t.lib, msg); return }
	close_container(t.lib, &it, &arr) or { msg_unref(t.lib, msg); return }
	append_empty_int_array(t.lib, &it) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) emit_item_bool_updated(id int, prop string, value bool) {
	msg := new_signal(t.lib, menu_path, 'com.canonical.dbusmenu', 'ItemsPropertiesUpdated') or { return }
	mut it := iter_init_append(t.lib, msg)
	mut arr := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_array, '(ia{sv})', &arr) or {
		msg_unref(t.lib, msg)
		return
	}
	mut st := DBusMessageIter{}
	open_container(t.lib, &arr, dbus_type_struct, '', &st) or {
		msg_unref(t.lib, msg)
		return
	}
	append_int32(t.lib, &st, id) or { msg_unref(t.lib, msg); return }
	mut props := DBusMessageIter{}
	open_container(t.lib, &st, dbus_type_array, '{sv}', &props) or { msg_unref(t.lib, msg); return }
	append_dict_bool(t.lib, &props, prop, value) or { msg_unref(t.lib, msg); return }
	close_container(t.lib, &st, &props) or { msg_unref(t.lib, msg); return }
	close_container(t.lib, &arr, &st) or { msg_unref(t.lib, msg); return }
	close_container(t.lib, &it, &arr) or { msg_unref(t.lib, msg); return }
	append_empty_int_array(t.lib, &it) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (t &Tray) property_names(iface string) []string {
	if iface == 'com.canonical.dbusmenu' {
		return ['Version', 'TextDirection', 'Status', 'IconThemePath']
	}
	if iface == 'org.kde.StatusNotifierItem' || iface == 'org.freedesktop.StatusNotifierItem' {
		return ['Category', 'Id', 'Title', 'Status', 'WindowId', 'IconName', 'IconThemePath', 'IconPixmap',
			'OverlayIconName', 'OverlayIconPixmap', 'AttentionIconName', 'AttentionIconPixmap',
			'AttentionMovieName', 'ToolTip', 'ItemIsMenu', 'Menu']
	}
	return []
}

fn property_signature(iface string, prop string) string {
	if iface == 'com.canonical.dbusmenu' {
		return match prop {
			'Version' { 'u' }
			'TextDirection' { 's' }
			'Status' { 's' }
			'IconThemePath' { 'as' }
			else { '' }
		}
	}
	return match prop {
		'Category' { 's' }
		'Id' { 's' }
		'Title' { 's' }
		'Status' { 's' }
		'WindowId' { 'u' }
		'IconName' { 's' }
		'IconThemePath' { 's' }
		'IconPixmap' { 'a(iiay)' }
		'OverlayIconName' { 's' }
		'OverlayIconPixmap' { 'a(iiay)' }
		'AttentionIconName' { 's' }
		'AttentionIconPixmap' { 'a(iiay)' }
		'AttentionMovieName' { 's' }
		'ToolTip' { '(sa(iiay)ss)' }
		'ItemIsMenu' { 'b' }
		'Menu' { 'o' }
		else { '' }
	}
}

fn (t &Tray) append_tooltip(lib &LibDBus, it &DBusMessageIter) ! {
	mut st := DBusMessageIter{}
	open_container(lib, it, dbus_type_struct, '', &st)!
	append_string(lib, &st, t.icon_name)!
	append_empty_pixmaps(lib, &st)!
	append_string(lib, &st, t.tooltip_title)!
	append_string(lib, &st, t.tooltip_body)!
	close_container(lib, it, &st)!
}

fn (t &Tray) append_property_value(lib &LibDBus, it &DBusMessageIter, iface string, prop string) ! {
	if iface == 'com.canonical.dbusmenu' {
		match prop {
			'Version' { append_uint32(lib, it, 3)! }
			'TextDirection' { append_string(lib, it, 'ltr')! }
			'Status' { append_string(lib, it, 'normal')! }
			'IconThemePath' { append_empty_string_array(lib, it)! }
			else { return error('unknown dbusmenu property $prop') }
		}
		return
	}
	match prop {
		'Category' { append_string(lib, it, t.opts.category)! }
		'Id' { append_string(lib, it, t.opts.id)! }
		'Title' { append_string(lib, it, t.title)! }
		'Status' { append_string(lib, it, t.status)! }
		'WindowId' { append_uint32(lib, it, 0)! }
		'IconName' { append_string(lib, it, t.icon_name)! }
		'IconThemePath' { append_string(lib, it, t.icon_theme_path)! }
		'IconPixmap' { append_empty_pixmaps(lib, it)! }
		'OverlayIconName' { append_string(lib, it, '')! }
		'OverlayIconPixmap' { append_empty_pixmaps(lib, it)! }
		'AttentionIconName' { append_string(lib, it, '')! }
		'AttentionIconPixmap' { append_empty_pixmaps(lib, it)! }
		'AttentionMovieName' { append_string(lib, it, '')! }
		'ToolTip' { t.append_tooltip(lib, it)! }
		'ItemIsMenu' { append_bool(lib, it, false)! }
		'Menu' { append_object_path(lib, it, menu_path)! }
		else { return error('unknown status notifier property $prop') }
	}
}

fn (mut t Tray) handle_properties_get(call voidptr) {
	mut args := msg_iter(t.lib, call) or {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing arguments')
		return
	}
	iface := get_string(t.lib, &args.it)
	if !iter_next(t.lib, &args.it) {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing property name')
		return
	}
	prop := get_string(t.lib, &args.it)
	sig := property_signature(iface, prop)
	if sig == '' {
		t.reply_error(call, 'org.freedesktop.DBus.Error.UnknownProperty', 'unknown property $prop')
		return
	}
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	mut sub := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_variant, sig, &sub) or { msg_unref(t.lib, msg); return }
	t.append_property_value(t.lib, &sub, iface, prop) or { msg_unref(t.lib, msg); return }
	close_container(t.lib, &it, &sub) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) handle_properties_get_all(call voidptr) {
	mut args := msg_iter(t.lib, call) or {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing arguments')
		return
	}
	iface := get_string(t.lib, &args.it)
	names := t.property_names(iface)
	if names.len == 0 {
		t.reply_error(call, 'org.freedesktop.DBus.Error.UnknownInterface', 'unknown interface $iface')
		return
	}
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	mut arr := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_array, '{sv}', &arr) or { msg_unref(t.lib, msg); return }
	for name in names {
		sig := property_signature(iface, name)
		mut entry := DBusMessageIter{}
		open_container(t.lib, &arr, dbus_type_dict_entry, '', &entry) or { msg_unref(t.lib, msg); return }
		append_string(t.lib, &entry, name) or { msg_unref(t.lib, msg); return }
		mut v := DBusMessageIter{}
		open_container(t.lib, &entry, dbus_type_variant, sig, &v) or { msg_unref(t.lib, msg); return }
		t.append_property_value(t.lib, &v, iface, name) or { msg_unref(t.lib, msg); return }
		close_container(t.lib, &entry, &v) or { msg_unref(t.lib, msg); return }
		close_container(t.lib, &arr, &entry) or { msg_unref(t.lib, msg); return }
	}
	close_container(t.lib, &it, &arr) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) handle_get_layout(call voidptr) {
	mut args := msg_iter(t.lib, call) or {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing arguments')
		return
	}
	parent := get_int32(t.lib, &args.it)
	if !iter_next(t.lib, &args.it) {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing depth')
		return
	}
	_ := get_int32(t.lib, &args.it)
	if !iter_next(t.lib, &args.it) {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing property names')
		return
	}
	names := get_string_array(t.lib, &args.it)
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	append_uint32(t.lib, &it, t.menu_revision) or { msg_unref(t.lib, msg); return }
	if t.menu != nil && parent != 0 {
		if item := find_item(t.menu.items, parent) {
			append_layout_item(t.lib, &it, item, names) or { msg_unref(t.lib, msg); return }
		} else {
			t.append_empty_layout(t.lib, &it, names) or { msg_unref(t.lib, msg); return }
		}
	} else if t.menu != nil {
		append_menu_layout(t.lib, &it, t.menu, names) or { msg_unref(t.lib, msg); return }
	} else {
		t.append_empty_layout(t.lib, &it, names) or { msg_unref(t.lib, msg); return }
	}
	t.send_msg(msg)
}

fn (t &Tray) append_empty_layout(lib &LibDBus, it &DBusMessageIter, names []string) ! {
	mut st := DBusMessageIter{}
	open_container(lib, it, dbus_type_struct, '', &st)!
	append_int32(lib, &st, 0)!
	append_menu_props(lib, &st, &MenuItem{}, names)!
	mut children := DBusMessageIter{}
	open_container(lib, &st, dbus_type_array, 'v', &children)!
	close_container(lib, &st, &children)!
	close_container(lib, it, &st)!
}

fn menu_prop_signature(name string) string {
	return match name {
		'label' { 's' }
		'enabled' { 'b' }
		'visible' { 'b' }
		'type' { 's' }
		'toggle-type' { 's' }
		'toggle-state' { 'i' }
		'children-display' { 's' }
		'icon-name' { 's' }
		else { '' }
	}
}

fn append_menu_item_prop_value(lib &LibDBus, it &DBusMessageIter, item &MenuItem, name string) ! {
	match name {
		'label' { append_string(lib, it, item.label)! }
		'enabled' { append_bool(lib, it, item.enabled)! }
		'visible' { append_bool(lib, it, item.visible)! }
		'type' { append_string(lib, it, if item.kind == .separator { 'separator' } else { 'standard' })! }
		'toggle-type' {
			if item.kind == .check {
				append_string(lib, it, 'checkmark')!
			} else if item.kind == .radio {
				append_string(lib, it, 'radio')!
			} else {
				append_string(lib, it, '')!
			}
		}
		'toggle-state' { append_int32(lib, it, if item.checked { 1 } else { 0 })! }
		'children-display' { append_string(lib, it, if item.children.len > 0 { 'submenu' } else { '' })! }
		'icon-name' { append_string(lib, it, item.icon_name)! }
		else { return error('unknown menu property $name') }
	}
}

fn (mut t Tray) handle_get_property(call voidptr) {
	mut args := msg_iter(t.lib, call) or {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing arguments')
		return
	}
	id := get_int32(t.lib, &args.it)
	if !iter_next(t.lib, &args.it) {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing property')
		return
	}
	name := get_string(t.lib, &args.it)
	if t.menu == nil {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'no menu')
		return
	}
	item := find_item(t.menu.items, id) or {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'unknown id $id')
		return
	}
	sig := menu_prop_signature(name)
	if sig == '' {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'unknown property $name')
		return
	}
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	mut sub := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_variant, sig, &sub) or { msg_unref(t.lib, msg); return }
	append_menu_item_prop_value(t.lib, &sub, item, name) or { msg_unref(t.lib, msg); return }
	close_container(t.lib, &it, &sub) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) handle_get_group_properties(call voidptr) {
	mut args := msg_iter(t.lib, call) or {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing arguments')
		return
	}
	ids := get_int_array(t.lib, &args.it)
	if !iter_next(t.lib, &args.it) {
		t.reply_error(call, 'org.freedesktop.DBus.Error.InvalidArgs', 'missing property names')
		return
	}
	names := get_string_array(t.lib, &args.it)
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	mut arr := DBusMessageIter{}
	open_container(t.lib, &it, dbus_type_array, '(ia{sv})', &arr) or { msg_unref(t.lib, msg); return }
	if t.menu != nil {
		for id in ids {
			if item := find_item(t.menu.items, id) {
				append_menu_item_props(t.lib, &arr, item, names) or { msg_unref(t.lib, msg); return }
			}
		}
	}
	close_container(t.lib, &it, &arr) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) dispatch_event(id int, event_id string) bool {
	if id !in t.snapshot {
		return false
	}
	if event_id != 'clicked' {
		return true
	}
	mut s := t.snapshot[id]
	if s.kind == .check || s.kind == .radio {
		s.checked = !s.checked
		t.snapshot[id] = s
		if t.menu != nil {
			if item := find_item(t.menu.items, id) {
				item.checked = s.checked
			}
		}
	}
	if s.on_click != nil {
		s.on_click(s.user_data, id, s.checked)
	}
	t.emit_items_properties_updated(id, s.checked)
	return true
}

fn (mut t Tray) handle_event(call voidptr) {
	mut args := msg_iter(t.lib, call) or { return }
	id := get_int32(t.lib, &args.it)
	if !iter_next(t.lib, &args.it) {
		return
	}
	event_id := get_string(t.lib, &args.it)
	t.dispatch_event(id, event_id)
}

fn (mut t Tray) handle_event_group(call voidptr) {
	mut args := msg_iter(t.lib, call) or { return }
	mut errors := []int{}
	if get_arg_type(t.lib, &args.it) == dbus_type_array {
		mut sub := DBusMessageIter{}
		iter_recurse(t.lib, &args.it, &sub)
		for {
			if get_arg_type(t.lib, &sub) != dbus_type_struct { break }
			mut st := DBusMessageIter{}
			iter_recurse(t.lib, &sub, &st)
			id := get_int32(t.lib, &st)
			mut event_id := ''
			if iter_next(t.lib, &st) {
				event_id = get_string(t.lib, &st)
			}
			if !t.dispatch_event(id, event_id) {
				errors << id
			}
			if !iter_next(t.lib, &sub) { break }
		}
	}
	t.reply_int_array(call, errors)
}

fn (mut t Tray) handle_about_to_show(call voidptr) {
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	append_bool(t.lib, &it, true) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) handle_about_to_show_group(call voidptr) {
	msg := new_method_return(t.lib, call) or { return }
	mut it := iter_init_append(t.lib, msg)
	append_empty_int_array(t.lib, &it) or { msg_unref(t.lib, msg); return }
	append_empty_int_array(t.lib, &it) or { msg_unref(t.lib, msg); return }
	t.send_msg(msg)
}

fn (mut t Tray) handle_message(msg voidptr) {
	path := ptr_to_string(t.lib.api.message_get_path(msg))
	iface := ptr_to_string(t.lib.api.message_get_interface(msg))
	member := ptr_to_string(t.lib.api.message_get_member(msg))
	mtype := t.lib.api.message_get_type(msg)
	if mtype == dbus_message_type_signal {
		t.handle_signal(msg, path, iface, member)
		return
	}
	if mtype != dbus_message_type_method_call {
		return
	}
	if iface == 'org.freedesktop.DBus.Properties' {
		if member == 'Get' {
			t.handle_properties_get(msg)
		} else if member == 'GetAll' {
			t.handle_properties_get_all(msg)
		} else {
			t.reply_error(msg, 'org.freedesktop.DBus.Error.UnknownMethod', 'unknown Properties method $member')
		}
		return
	}
	if iface == 'org.freedesktop.DBus.Introspectable' && member == 'Introspect' {
		xml_text := if path == menu_path { introspect_menu() } else { introspect_sni() }
		t.reply_string(msg, xml_text)
		return
	}
	if iface == 'org.freedesktop.DBus.Peer' && member == 'Ping' {
		t.reply_empty(msg)
		return
	}
	if iface == 'org.kde.StatusNotifierItem' || iface == 'org.freedesktop.StatusNotifierItem' {
		match member {
			'Activate', 'SecondaryActivate', 'ContextMenu', 'Scroll' { t.reply_empty(msg) }
			else { t.reply_error(msg, 'org.freedesktop.DBus.Error.UnknownMethod', 'unknown item method $member') }
		}
		return
	}
	if iface == 'com.canonical.dbusmenu' {
		match member {
			'GetLayout' { t.handle_get_layout(msg) }
			'GetGroupProperties' { t.handle_get_group_properties(msg) }
			'GetProperty' { t.handle_get_property(msg) }
			'Event' { t.handle_event(msg) }
			'EventGroup' { t.handle_event_group(msg) }
			'AboutToShow' { t.handle_about_to_show(msg) }
			'AboutToShowGroup' { t.handle_about_to_show_group(msg) }
			else { t.reply_error(msg, 'org.freedesktop.DBus.Error.UnknownMethod', 'unknown menu method $member') }
		}
		return
	}
	t.reply_error(msg, 'org.freedesktop.DBus.Error.UnknownMethod', 'unknown interface $iface')
}

fn (mut t Tray) handle_signal(msg voidptr, path string, iface string, member string) {
	if iface == 'org.freedesktop.DBus' && member == 'NameOwnerChanged' {
		mut args := msg_iter(t.lib, msg) or { return }
		name := get_string(t.lib, &args.it)
		if name != t.watcher_name {
			return
		}
		_ := path
		_ = iter_next(t.lib, &args.it)
		old := get_string(t.lib, &args.it)
		_ = iter_next(t.lib, &args.it)
		new_owner := get_string(t.lib, &args.it)
		if new_owner == '' {
			t.host_registered = false
		} else if old == '' {
			t.register() or {}
		}
	}
}

pub fn (mut t Tray) sleep_ms(ms int) {
	time.sleep(ms * time.millisecond)
}

