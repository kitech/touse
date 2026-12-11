module dtray;

import std::os;
import std::io;
import std::io::file;
import std::encoding::xml;
import std::collections::list;
import std::os::posix;

// ==================== dbus_abi.c3 ====================

const int DBUS_BUS_SESSION = 0;
const uint DBUS_NAME_FLAG_DO_NOT_QUEUE = 4;
const int DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER = 1;
const int DBUS_REQUEST_NAME_REPLY_ALREADY_OWNER = 4;

const int DBUS_MESSAGE_TYPE_METHOD_CALL = 1;
const int DBUS_MESSAGE_TYPE_METHOD_RETURN = 2;
const int DBUS_MESSAGE_TYPE_ERROR = 3;
const int DBUS_MESSAGE_TYPE_SIGNAL = 4;

const int DBUS_TYPE_INVALID = 0;
const int DBUS_TYPE_BYTE = 0x79;
const int DBUS_TYPE_BOOLEAN = 0x62;
const int DBUS_TYPE_INT32 = 0x69;
const int DBUS_TYPE_UINT32 = 0x75;
const int DBUS_TYPE_STRING = 0x73;
const int DBUS_TYPE_OBJECT_PATH = 0x6f;
const int DBUS_TYPE_SIGNATURE = 0x67;
const int DBUS_TYPE_ARRAY = 0x61;
const int DBUS_TYPE_VARIANT = 0x76;
const int DBUS_TYPE_STRUCT = 0x72;
const int DBUS_TYPE_DICT_ENTRY = 0x65;

struct DbusError
{
	ZString name;
	ZString message;
	uint dummy;
	void* padding1;
}

struct DbusMessageIter
{
	void* dummy1;
	void* dummy2;
	uint dummy3;
	int dummy4;
	int dummy5;
	int dummy6;
	int dummy7;
	int dummy8;
	int dummy9;
	int dummy10;
	int dummy11;
	int pad1;
	void* pad2;
	void* pad3;
}

alias DbusErrorInit = fn void(DbusError*);
alias DbusErrorFree = fn void(DbusError*);
alias DbusErrorIsSet = fn int(DbusError*);
alias DbusBusGetPrivate = fn void*(int, DbusError*);
alias DbusBusGetUniqueName = fn ZString(void*);
alias DbusBusRequestName = fn int(void*, ZString, uint, DbusError*);
alias DbusBusReleaseName = fn int(void*, ZString, DbusError*);
alias DbusBusNameHasOwner = fn int(void*, ZString, DbusError*);
alias DbusConnectionSetExit = fn void(void*, int);
alias DbusConnectionReadWrite = fn int(void*, int);
alias DbusConnectionPopMessage = fn void*(void*);
alias DbusConnectionSend = fn int(void*, void*, uint*);
alias DbusConnectionFlush = fn void(void*);
alias DbusConnectionClose = fn void(void*);
alias DbusConnectionUnref = fn void(void*);
alias DbusConnectionSendWithReply = fn void*(void*, void*, int, DbusError*);
alias DbusMessageNewMethodCall = fn void*(ZString, ZString, ZString, ZString);
alias DbusMessageNewMethodReturn = fn void*(void*);
alias DbusMessageNewSignal = fn void*(ZString, ZString, ZString);
alias DbusMessageNewError = fn void*(void*, ZString, ZString);
alias DbusMessageUnref = fn void(void*);
alias DbusMessageGetType = fn int(void*);
alias DbusMessageGetString = fn ZString(void*);
alias DbusMessageIsMethodCall = fn int(void*, ZString, ZString);
alias DbusMessageIsSignal = fn int(void*, ZString, ZString);
alias DbusIterInit = fn int(void*, DbusMessageIter*);
alias DbusIterHasNext = fn int(DbusMessageIter*);
alias DbusIterNext = fn int(DbusMessageIter*);
alias DbusIterGetArgType = fn int(DbusMessageIter*);
alias DbusIterGetElementType = fn int(DbusMessageIter*);
alias DbusIterGetSignature = fn ZString(DbusMessageIter*);
alias DbusIterRecurse = fn void(DbusMessageIter*, DbusMessageIter*);
alias DbusIterGetBasic = fn void(DbusMessageIter*, void*);
alias DbusIterGetFixedArray = fn void(DbusMessageIter*, void*, int*);
alias DbusIterInitAppend = fn void(void*, DbusMessageIter*);
alias DbusIterAppendBasic = fn int(DbusMessageIter*, int, void*);
alias DbusIterAppendFixedArray = fn int(DbusMessageIter*, int, void*, int);
alias DbusIterOpenContainer = fn int(DbusMessageIter*, int, ZString, DbusMessageIter*);
alias DbusIterCloseContainer = fn int(DbusMessageIter*, DbusMessageIter*);
alias DbusIterAbandonContainer = fn void(DbusMessageIter*, DbusMessageIter*);

struct DbusApi
{
	DbusErrorInit error_init;
	DbusErrorFree error_free;
	DbusErrorIsSet error_is_set;
	DbusBusGetPrivate bus_get_private;
	DbusBusGetUniqueName bus_get_unique_name;
	DbusBusRequestName bus_request_name;
	DbusBusReleaseName bus_release_name;
	DbusBusNameHasOwner bus_name_has_owner;
	DbusConnectionSetExit connection_set_exit_on_disconnect;
	DbusConnectionReadWrite connection_read_write;
	DbusConnectionPopMessage connection_pop_message;
	DbusConnectionSend connection_send;
	DbusConnectionFlush connection_flush;
	DbusConnectionClose connection_close;
	DbusConnectionUnref connection_unref;
	DbusConnectionSendWithReply connection_send_with_reply_and_block;
	DbusMessageNewMethodCall message_new_method_call;
	DbusMessageNewMethodReturn message_new_method_return;
	DbusMessageNewSignal message_new_signal;
	DbusMessageNewError message_new_error;
	DbusMessageUnref message_unref;
	DbusMessageGetType message_get_type;
	DbusMessageGetString message_get_path;
	DbusMessageGetString message_get_interface;
	DbusMessageGetString message_get_member;
	DbusMessageGetString message_get_sender;
	DbusMessageGetString message_get_signature;
	DbusMessageIsMethodCall message_is_method_call;
	DbusMessageIsSignal message_is_signal;
	DbusIterInit iter_init;
	DbusIterHasNext iter_has_next;
	DbusIterNext iter_next;
	DbusIterGetArgType iter_get_arg_type;
	DbusIterGetElementType iter_get_element_type;
	DbusIterGetSignature iter_get_signature;
	DbusIterRecurse iter_recurse;
	DbusIterGetBasic iter_get_basic;
	DbusIterGetFixedArray iter_get_fixed_array;
	DbusIterInitAppend iter_init_append;
	DbusIterAppendBasic iter_append_basic;
	DbusIterAppendFixedArray iter_append_fixed_array;
	DbusIterOpenContainer iter_open_container;
	DbusIterCloseContainer iter_close_container;
	DbusIterAbandonContainer iter_abandon_container;
}

// ==================== dbus_loader.c3 ====================


struct DbusLoader
{
	DylibHandle handle;
	DbusApi api;
	String last_error;
}

fn bool DbusLoader.init(&self)
{
	self.last_error = "";
	DylibHandle handle = os::dlopen_any("libdbus-1.so.3", "libdbus-1.so", "libdbus-1.dylib") ?? null;
	if (!handle)
	{
		self.last_error = "libdbus-1 not found";
		return false;
	}
	self.handle = handle;

	self.api.error_init = (DbusErrorInit)os::dlsym(self.handle, "dbus_error_init");
	self.api.error_free = (DbusErrorFree)os::dlsym(self.handle, "dbus_error_free");
	self.api.error_is_set = (DbusErrorIsSet)os::dlsym(self.handle, "dbus_error_is_set");
	self.api.bus_get_private = (DbusBusGetPrivate)os::dlsym(self.handle, "dbus_bus_get_private");
	self.api.bus_get_unique_name = (DbusBusGetUniqueName)os::dlsym(self.handle, "dbus_bus_get_unique_name");
	self.api.bus_request_name = (DbusBusRequestName)os::dlsym(self.handle, "dbus_bus_request_name");
	self.api.bus_release_name = (DbusBusReleaseName)os::dlsym(self.handle, "dbus_bus_release_name");
	self.api.bus_name_has_owner = (DbusBusNameHasOwner)os::dlsym(self.handle, "dbus_bus_name_has_owner");
	self.api.connection_set_exit_on_disconnect = (DbusConnectionSetExit)os::dlsym(self.handle, "dbus_connection_set_exit_on_disconnect");
	self.api.connection_read_write = (DbusConnectionReadWrite)os::dlsym(self.handle, "dbus_connection_read_write");
	self.api.connection_pop_message = (DbusConnectionPopMessage)os::dlsym(self.handle, "dbus_connection_pop_message");
	self.api.connection_send = (DbusConnectionSend)os::dlsym(self.handle, "dbus_connection_send");
	self.api.connection_flush = (DbusConnectionFlush)os::dlsym(self.handle, "dbus_connection_flush");
	self.api.connection_close = (DbusConnectionClose)os::dlsym(self.handle, "dbus_connection_close");
	self.api.connection_unref = (DbusConnectionUnref)os::dlsym(self.handle, "dbus_connection_unref");
	self.api.connection_send_with_reply_and_block = (DbusConnectionSendWithReply)os::dlsym(self.handle, "dbus_connection_send_with_reply_and_block");
	self.api.message_new_method_call = (DbusMessageNewMethodCall)os::dlsym(self.handle, "dbus_message_new_method_call");
	self.api.message_new_method_return = (DbusMessageNewMethodReturn)os::dlsym(self.handle, "dbus_message_new_method_return");
	self.api.message_new_signal = (DbusMessageNewSignal)os::dlsym(self.handle, "dbus_message_new_signal");
	self.api.message_new_error = (DbusMessageNewError)os::dlsym(self.handle, "dbus_message_new_error");
	self.api.message_unref = (DbusMessageUnref)os::dlsym(self.handle, "dbus_message_unref");
	self.api.message_get_type = (DbusMessageGetType)os::dlsym(self.handle, "dbus_message_get_type");
	self.api.message_get_path = (DbusMessageGetString)os::dlsym(self.handle, "dbus_message_get_path");
	self.api.message_get_interface = (DbusMessageGetString)os::dlsym(self.handle, "dbus_message_get_interface");
	self.api.message_get_member = (DbusMessageGetString)os::dlsym(self.handle, "dbus_message_get_member");
	self.api.message_get_sender = (DbusMessageGetString)os::dlsym(self.handle, "dbus_message_get_sender");
	self.api.message_get_signature = (DbusMessageGetString)os::dlsym(self.handle, "dbus_message_get_signature");
	self.api.message_is_method_call = (DbusMessageIsMethodCall)os::dlsym(self.handle, "dbus_message_is_method_call");
	self.api.message_is_signal = (DbusMessageIsSignal)os::dlsym(self.handle, "dbus_message_is_signal");
	self.api.iter_init = (DbusIterInit)os::dlsym(self.handle, "dbus_message_iter_init");
	self.api.iter_has_next = (DbusIterHasNext)os::dlsym(self.handle, "dbus_message_iter_has_next");
	self.api.iter_next = (DbusIterNext)os::dlsym(self.handle, "dbus_message_iter_next");
	self.api.iter_get_arg_type = (DbusIterGetArgType)os::dlsym(self.handle, "dbus_message_iter_get_arg_type");
	self.api.iter_get_element_type = (DbusIterGetElementType)os::dlsym(self.handle, "dbus_message_iter_get_element_type");
	self.api.iter_get_signature = (DbusIterGetSignature)os::dlsym(self.handle, "dbus_message_iter_get_signature");
	self.api.iter_recurse = (DbusIterRecurse)os::dlsym(self.handle, "dbus_message_iter_recurse");
	self.api.iter_get_basic = (DbusIterGetBasic)os::dlsym(self.handle, "dbus_message_iter_get_basic");
	self.api.iter_get_fixed_array = (DbusIterGetFixedArray)os::dlsym(self.handle, "dbus_message_iter_get_fixed_array");
	self.api.iter_init_append = (DbusIterInitAppend)os::dlsym(self.handle, "dbus_message_iter_init_append");
	self.api.iter_append_basic = (DbusIterAppendBasic)os::dlsym(self.handle, "dbus_message_iter_append_basic");
	self.api.iter_append_fixed_array = (DbusIterAppendFixedArray)os::dlsym(self.handle, "dbus_message_iter_append_fixed_array");
	self.api.iter_open_container = (DbusIterOpenContainer)os::dlsym(self.handle, "dbus_message_iter_open_container");
	self.api.iter_close_container = (DbusIterCloseContainer)os::dlsym(self.handle, "dbus_message_iter_close_container");
	self.api.iter_abandon_container = (DbusIterAbandonContainer)os::dlsym(self.handle, "dbus_message_iter_abandon_container");

	if (!self.api.error_init || !self.api.bus_get_private || !self.api.connection_read_write)
	{
		self.last_error = "libdbus-1 is missing required symbols";
		return false;
	}
	return true;
}

// ==================== dbus_bus.c3 ====================

struct DbusBus
{
	DbusLoader* loader;
	void* conn;
	String unique_name;
	String last_error;
}

fn String zstr_view(ZString s)
{
	if (!s) return "";
	return s.str_view();
}

fn String dberr_string(DbusLoader* loader, DbusError* err)
{
	if (!loader.api.error_is_set(err)) return "unknown dbus error";
	String name = zstr_view(err.name);
	String msg = zstr_view(err.message);
	if (name.len == 0) return msg;
	if (msg.len == 0) return name;
	return string::format(mem, "%s: %s", name, msg);
}

fn bool DbusBus.connect(&self, DbusLoader* loader)
{
	self.loader = loader;
	self.last_error = "";
	DbusError err;
	loader.api.error_init(&err);
	self.conn = loader.api.bus_get_private(DBUS_BUS_SESSION, &err);
	if (!self.conn)
	{
		self.last_error = string::format(mem, "cannot connect to session bus: %s", dberr_string(loader, &err));
		loader.api.error_free(&err);
		return false;
	}
	loader.api.error_free(&err);
	loader.api.connection_set_exit_on_disconnect(self.conn, 0);
	self.unique_name = zstr_view(loader.api.bus_get_unique_name(self.conn));
	return true;
}

fn bool DbusBus.request_name(&self, String name)
{
	self.last_error = "";
	DbusError err;
	self.loader.api.error_init(&err);
	int rv = self.loader.api.bus_request_name(self.conn, name.zstr_tcopy(), DBUS_NAME_FLAG_DO_NOT_QUEUE, &err);
	if (rv != DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER && rv != DBUS_REQUEST_NAME_REPLY_ALREADY_OWNER)
	{
		self.last_error = string::format(mem, "request_name failed (%d): %s", rv, dberr_string(self.loader, &err));
		self.loader.api.error_free(&err);
		return false;
	}
	self.loader.api.error_free(&err);
	return true;
}

fn bool DbusBus.name_has_owner(&self, String name)
{
	self.last_error = "";
	DbusError err;
	self.loader.api.error_init(&err);
	int rv = self.loader.api.bus_name_has_owner(self.conn, name.zstr_tcopy(), &err);
	if (self.loader.api.error_is_set(&err))
	{
		self.last_error = string::format(mem, "name_has_owner failed: %s", dberr_string(self.loader, &err));
		self.loader.api.error_free(&err);
		return false;
	}
	self.loader.api.error_free(&err);
	return rv != 0;
}

fn bool DbusBus.read_write(&self, int timeout_ms)
{
	bool ok = self.loader.api.connection_read_write(self.conn, timeout_ms) != 0;
	if (!ok) self.last_error = "connection closed while waiting for messages";
	return ok;
}

fn void* DbusBus.pop_message(&self)
{
	return self.loader.api.connection_pop_message(self.conn);
}

fn bool DbusBus.send(&self, void* msg)
{
	if (!msg)
	{
		self.last_error = "cannot send nil message";
		return false;
	}
	uint serial;
	if (!self.loader.api.connection_send(self.conn, msg, &serial))
	{
		self.last_error = "dbus_connection_send failed";
		return false;
	}
	self.loader.api.connection_flush(self.conn);
	return true;
}

fn void* DbusBus.send_with_reply(&self, void* msg, int timeout_ms)
{
	self.last_error = "";
	if (!msg)
	{
		self.last_error = "cannot send nil message";
		return null;
	}
	DbusError err;
	self.loader.api.error_init(&err);
	void* reply = self.loader.api.connection_send_with_reply_and_block(self.conn, msg, timeout_ms, &err);
	self.loader.api.message_unref(msg);
	if (!reply)
	{
		self.last_error = string::format(mem, "dbus call failed: %s", dberr_string(self.loader, &err));
		self.loader.api.error_free(&err);
		return null;
	}
	self.loader.api.error_free(&err);
	return reply;
}

fn void DbusBus.close(&self)
{
	if (self.conn)
	{
		self.loader.api.connection_close(self.conn);
		self.loader.api.connection_unref(self.conn);
		self.conn = null;
	}
}

fn void DbusBus.release_name(&self, String name)
{
	DbusError err;
	self.loader.api.error_init(&err);
	self.loader.api.bus_release_name(self.conn, name.zstr_tcopy(), &err);
	self.loader.api.error_free(&err);
}

// ==================== dbus_msg.c3 ====================


struct DbusIter
{
	DbusLoader* loader;
	DbusMessageIter it;
}

fn void* new_method_call(DbusLoader* loader, String dest, String path, String iface, String method)
{
	return loader.api.message_new_method_call(dest.zstr_tcopy(), path.zstr_tcopy(), iface.zstr_tcopy(), method.zstr_tcopy());
}

fn void* new_method_return(DbusLoader* loader, void* call)
{
	return loader.api.message_new_method_return(call);
}

fn void* new_signal(DbusLoader* loader, String path, String iface, String name)
{
	return loader.api.message_new_signal(path.zstr_tcopy(), iface.zstr_tcopy(), name.zstr_tcopy());
}

fn void* new_error(DbusLoader* loader, void* call, String name, String message)
{
	return loader.api.message_new_error(call, name.zstr_tcopy(), message.zstr_tcopy());
}

fn void msg_unref(DbusLoader* loader, void* msg)
{
	if (msg) loader.api.message_unref(msg);
}

fn void iter_init_append(DbusLoader* loader, void* msg, DbusMessageIter* it)
{
	loader.api.iter_init_append(msg, it);
}

fn bool DbusIter.init(&self, DbusLoader* loader, void* msg)
{
	self.loader = loader;
	return loader.api.iter_init(msg, &self.it) != 0;
}

fn bool DbusIter.next(&self)
{
	return self.loader.api.iter_next(&self.it) != 0;
}

fn int DbusIter.arg_type(&self)
{
	return self.loader.api.iter_get_arg_type(&self.it);
}

fn String DbusIter.get_string(&self)
{
	ZString p;
	self.loader.api.iter_get_basic(&self.it, &p);
	return zstr_view(p);
}

fn int DbusIter.get_int(&self)
{
	int v;
	self.loader.api.iter_get_basic(&self.it, &v);
	return v;
}

fn uint DbusIter.get_uint(&self)
{
	uint v;
	self.loader.api.iter_get_basic(&self.it, &v);
	return v;
}

fn bool DbusIter.get_bool(&self)
{
	uint v;
	self.loader.api.iter_get_basic(&self.it, &v);
	return v != 0;
}

fn void DbusIter.recurse(&self, DbusMessageIter* sub)
{
	self.loader.api.iter_recurse(&self.it, sub);
}

fn void append_string(DbusLoader* loader, DbusMessageIter* it, String s)
{
	ZString p = s.zstr_tcopy();
	loader.api.iter_append_basic(it, DBUS_TYPE_STRING, &p);
}

fn void append_object_path(DbusLoader* loader, DbusMessageIter* it, String s)
{
	ZString p = s.zstr_tcopy();
	loader.api.iter_append_basic(it, DBUS_TYPE_OBJECT_PATH, &p);
}

fn void append_int32(DbusLoader* loader, DbusMessageIter* it, int v)
{
	loader.api.iter_append_basic(it, DBUS_TYPE_INT32, &v);
}

fn void append_uint32(DbusLoader* loader, DbusMessageIter* it, uint v)
{
	loader.api.iter_append_basic(it, DBUS_TYPE_UINT32, &v);
}

fn void append_bool(DbusLoader* loader, DbusMessageIter* it, bool v)
{
	uint b = v ? 1 : 0;
	loader.api.iter_append_basic(it, DBUS_TYPE_BOOLEAN, &b);
}

fn void open_container(DbusLoader* loader, DbusMessageIter* it, int typ, String sig, DbusMessageIter* sub)
{
	ZString z = sig.len == 0 ? null : sig.zstr_tcopy();
	loader.api.iter_open_container(it, typ, z, sub);
}

fn void close_container(DbusLoader* loader, DbusMessageIter* it, DbusMessageIter* sub)
{
	loader.api.iter_close_container(it, sub);
}

fn void append_empty_string_array(DbusLoader* loader, DbusMessageIter* it)
{
	DbusMessageIter sub;
	open_container(loader, it, DBUS_TYPE_ARRAY, "s", &sub);
	close_container(loader, it, &sub);
}

fn void append_empty_pixmaps(DbusLoader* loader, DbusMessageIter* it)
{
	DbusMessageIter sub;
	open_container(loader, it, DBUS_TYPE_ARRAY, "(iiay)", &sub);
	close_container(loader, it, &sub);
}

fn void append_empty_int_array(DbusLoader* loader, DbusMessageIter* it)
{
	DbusMessageIter sub;
	open_container(loader, it, DBUS_TYPE_ARRAY, "i", &sub);
	close_container(loader, it, &sub);
}

fn String get_string(DbusLoader* loader, DbusMessageIter* it)
{
	ZString p;
	loader.api.iter_get_basic(it, &p);
	return zstr_view(p);
}

fn int get_int32(DbusLoader* loader, DbusMessageIter* it)
{
	int v;
	loader.api.iter_get_basic(it, &v);
	return v;
}

fn uint get_uint32(DbusLoader* loader, DbusMessageIter* it)
{
	uint v;
	loader.api.iter_get_basic(it, &v);
	return v;
}

fn bool get_bool(DbusLoader* loader, DbusMessageIter* it)
{
	uint v;
	loader.api.iter_get_basic(it, &v);
	return v != 0;
}

fn void iter_recurse(DbusLoader* loader, DbusMessageIter* it, DbusMessageIter* sub)
{
	loader.api.iter_recurse(it, sub);
}

fn void get_string_array(DbusLoader* loader, DbusMessageIter* it, List{String}* out)
{
	if (loader.api.iter_get_arg_type(it) != DBUS_TYPE_ARRAY) return;
	if (loader.api.iter_get_element_type(it) != DBUS_TYPE_STRING) return;
	DbusMessageIter sub;
	iter_recurse(loader, it, &sub);
	while (true)
	{
		if (loader.api.iter_get_arg_type(&sub) != DBUS_TYPE_STRING) break;
		out.push(get_string(loader, &sub));
		if (!loader.api.iter_next(&sub)) break;
	}
}

fn void get_int_array(DbusLoader* loader, DbusMessageIter* it, List{int}* out)
{
	if (loader.api.iter_get_arg_type(it) != DBUS_TYPE_ARRAY) return;
	if (loader.api.iter_get_element_type(it) != DBUS_TYPE_INT32) return;
	DbusMessageIter sub;
	iter_recurse(loader, it, &sub);
	while (true)
	{
		if (loader.api.iter_get_arg_type(&sub) != DBUS_TYPE_INT32) break;
		out.push(get_int32(loader, &sub));
		if (!loader.api.iter_next(&sub)) break;
	}
}

// ==================== protocol.c3 ====================


struct PropertyInfo
{
	String name;
	String typ;
	String access;
}

struct InterfaceInfo
{
	String name;
	XmlDocument* doc;
	List{String} methods;
	List{PropertyInfo} properties;
	List{String} signals;
}

struct Protocols
{
	InterfaceInfo sni;
	InterfaceInfo sni_fdo;
	InterfaceInfo menu;
	InterfaceInfo notify;
}

fn bool InterfaceInfo.load(&self, String path, String iface_name)
{
	char[] data = file::load_temp(path) ?? "";
	if (data.len == 0)
	{
		io::printfn("dtray: cannot read %s", path);
		return false;
	}
	XmlDocument* doc = xml::parse(mem, (String)data) ?? null;
	if (!doc)
	{
		io::printfn("dtray: cannot parse %s", path);
		return false;
	}
	self.doc = doc;
	self.name = iface_name;
	self.methods.init(mem);
	self.properties.init(mem);
	self.signals.init(mem);

	XmlNode* root = self.doc.root;
	XmlNode* iface = null;
	if (root.name == "interface")
	{
		iface = root;
	}
	else
	{
		foreach (child : root.children)
		{
			if (child.name == "interface")
			{
				if (try name = child.attr("name"))
				{
					if (name == iface_name)
					{
						iface = child;
						break;
					}
				}
			}
		}
	}
	if (!iface)
	{
		io::printfn("dtray: interface %s not found in %s", iface_name, path);
		return false;
	}
	foreach (child : iface.children)
	{
		if (child.name == "method")
		{
			if (try name = child.attr("name")) self.methods.push(name);
		}
		else if (child.name == "property")
		{
			PropertyInfo p;
			if (try name = child.attr("name")) p.name = name;
			if (try typ = child.attr("type")) p.typ = typ;
			if (try access = child.attr("access")) p.access = access;
			self.properties.push(p);
		}
		else if (child.name == "signal")
		{
			if (try name = child.attr("name")) self.signals.push(name);
		}
	}
	return true;
}

fn bool Protocols.load(&self)
{
	if (!self.sni.load("xml/org.kde.StatusNotifierItem.xml", "org.kde.StatusNotifierItem")) return false;
	if (!self.sni_fdo.load("xml/org.freedesktop.StatusNotifierItem.xml", "org.freedesktop.StatusNotifierItem")) return false;
	if (!self.menu.load("xml/com.canonical.dbusmenu.xml", "com.canonical.dbusmenu")) return false;
	if (!self.notify.load("xml/org.freedesktop.Notifications.xml", "org.freedesktop.Notifications")) return false;
	return true;
}

fn String InterfaceInfo.property_signature(&self, String prop)
{
	foreach (p : self.properties)
	{
		if (p.name == prop) return p.typ;
	}
	return "";
}

fn void InterfaceInfo.free(&self)
{
	self.methods.free();
	self.properties.free();
	self.signals.free();
	if (self.doc)
	{
		self.doc.free();
		self.doc = null;
	}
}

fn void Protocols.free(&self)
{
	self.sni.free();
	self.sni_fdo.free();
	self.menu.free();
	self.notify.free();
}

// ==================== menu.c3 ====================


enum MenuKind
{
	NORMAL,
	CHECK,
	RADIO,
	SEPARATOR,
	SUBMENU,
}

alias MenuCallback = fn void(void*, int, bool);

struct MenuItem
{
	int id;
	String label;
	MenuKind kind;
	bool enabled;
	bool visible;
	bool checked;
	String icon_name;
	List{MenuItem} children;
	MenuCallback on_click;
	void* user_data;
}

struct Menu
{
	List{MenuItem} items;
	int next_id;
}

struct MenuSnapshot
{
	int id;
	String label;
	MenuKind kind;
	bool checked;
	MenuCallback on_click;
	void* user_data;
}

fn MenuItem menu_item_new(String label, MenuKind kind, MenuCallback cb)
{
	MenuItem item;
	item.label = label;
	item.kind = kind;
	item.enabled = true;
	item.visible = true;
	item.on_click = cb;
	item.children.init(mem);
	return item;
}

fn void Menu.init(&self)
{
	self.items.init(mem);
	self.next_id = 1;
}

fn int Menu.add_item(&self, String label, MenuCallback cb)
{
	self.items.push(menu_item_new(label, MenuKind.NORMAL, cb));
	return (int)self.items.len() - 1;
}

fn int Menu.add_check(&self, String label, bool checked, MenuCallback cb)
{
	MenuItem item = menu_item_new(label, MenuKind.CHECK, cb);
	item.checked = checked;
	self.items.push(item);
	return (int)self.items.len() - 1;
}

fn int Menu.add_radio(&self, String label, bool checked, MenuCallback cb)
{
	MenuItem item = menu_item_new(label, MenuKind.RADIO, cb);
	item.checked = checked;
	self.items.push(item);
	return (int)self.items.len() - 1;
}

fn int Menu.add_separator(&self)
{
	self.items.push(menu_item_new("", MenuKind.SEPARATOR, null));
	return (int)self.items.len() - 1;
}

fn int Menu.add_submenu(&self, String label)
{
	self.items.push(menu_item_new(label, MenuKind.SUBMENU, null));
	return (int)self.items.len() - 1;
}

fn void Menu.add_child(&self, int parent, MenuItem item)
{
	if (parent < 0 || parent >= (int)self.items.len()) return;
	self.items.entries[parent].children.push(item);
}

fn void assign_children(List{MenuItem}* items, int* next, List{MenuSnapshot}* snap)
{
	for (int i = 0; i < (int)items.len(); i++)
	{
		MenuItem* item = &items.entries[i];
		if (item.id == 0)
		{
			item.id = *next;
			*next = *next + 1;
		}
		MenuSnapshot s;
		s.id = item.id;
		s.label = item.label;
		s.kind = item.kind;
		s.checked = item.checked;
		s.on_click = item.on_click;
		s.user_data = item.user_data;
		snap.push(s);
		if (item.children.len() > 0)
		{
			assign_children(&item.children, next, snap);
		}
	}
}

fn List{MenuSnapshot} Menu.assign_ids(&self)
{
	List{MenuSnapshot} snap;
	snap.init(mem);
	int next = self.next_id;
	if (next < 1) next = 1;
	assign_children(&self.items, &next, &snap);
	self.next_id = next;
	return snap;
}

fn bool remove_from(List{MenuItem}* items, int id)
{
	for (int i = 0; i < (int)items.len(); i++)
	{
		if (items.entries[i].id == id)
		{
			items.entries[i].free();
			items.remove_at((sz)i);
			return true;
		}
		if (items.entries[i].children.len() > 0)
		{
			if (remove_from(&items.entries[i].children, id)) return true;
		}
	}
	return false;
}

fn bool Menu.remove(&self, int id)
{
	return remove_from(&self.items, id);
}

fn bool Menu.set_enabled(&self, int id, bool enabled)
{
	MenuItem* item = find_item(&self.items, id);
	if (!item) return false;
	item.enabled = enabled;
	return true;
}

fn bool Menu.set_visible(&self, int id, bool visible)
{
	MenuItem* item = find_item(&self.items, id);
	if (!item) return false;
	item.visible = visible;
	return true;
}

fn bool Menu.set_checked(&self, int id, bool checked)
{
	MenuItem* item = find_item(&self.items, id);
	if (!item) return false;
	item.checked = checked;
	return true;
}

fn MenuItem* find_item(List{MenuItem}* items, int id)
{
	for (int i = 0; i < (int)items.len(); i++)
	{
		if (items.entries[i].id == id) return &items.entries[i];
		if (items.entries[i].children.len() > 0)
		{
			MenuItem* found = find_item(&items.entries[i].children, id);
			if (found) return found;
		}
	}
	return null;
}

fn bool wants_prop(List{String}* names, String name)
{
	if (names.len() == 0) return true;
	for (int i = 0; i < (int)names.len(); i++)
	{
		if (names.entries[i] == name) return true;
	}
	return false;
}

fn void append_dict_string(DbusLoader* loader, DbusMessageIter* arr, String key, String value)
{
	DbusMessageIter entry;
	open_container(loader, arr, DBUS_TYPE_DICT_ENTRY, "", &entry);
	append_string(loader, &entry, key);
	DbusMessageIter v;
	open_container(loader, &entry, DBUS_TYPE_VARIANT, "s", &v);
	append_string(loader, &v, value);
	close_container(loader, &entry, &v);
	close_container(loader, arr, &entry);
}

fn void append_dict_bool(DbusLoader* loader, DbusMessageIter* arr, String key, bool value)
{
	DbusMessageIter entry;
	open_container(loader, arr, DBUS_TYPE_DICT_ENTRY, "", &entry);
	append_string(loader, &entry, key);
	DbusMessageIter v;
	open_container(loader, &entry, DBUS_TYPE_VARIANT, "b", &v);
	append_bool(loader, &v, value);
	close_container(loader, &entry, &v);
	close_container(loader, arr, &entry);
}

fn void append_dict_int(DbusLoader* loader, DbusMessageIter* arr, String key, int value)
{
	DbusMessageIter entry;
	open_container(loader, arr, DBUS_TYPE_DICT_ENTRY, "", &entry);
	append_string(loader, &entry, key);
	DbusMessageIter v;
	open_container(loader, &entry, DBUS_TYPE_VARIANT, "i", &v);
	append_int32(loader, &v, value);
	close_container(loader, &entry, &v);
	close_container(loader, arr, &entry);
}

fn void append_menu_props(DbusLoader* loader, DbusMessageIter* it, MenuItem* item, List{String}* names)
{
	DbusMessageIter arr;
	open_container(loader, it, DBUS_TYPE_ARRAY, "{sv}", &arr);
	if (wants_prop(names, "label") && item.kind != MenuKind.SEPARATOR) append_dict_string(loader, &arr, "label", item.label);
	if (wants_prop(names, "enabled")) append_dict_bool(loader, &arr, "enabled", item.enabled);
	if (wants_prop(names, "visible")) append_dict_bool(loader, &arr, "visible", item.visible);
	if (wants_prop(names, "type")) append_dict_string(loader, &arr, "type", item.kind == MenuKind.SEPARATOR ? "separator" : "standard");
	if (wants_prop(names, "toggle-type"))
	{
		if (item.kind == MenuKind.CHECK)
		{
			append_dict_string(loader, &arr, "toggle-type", "checkmark");
		}
		else if (item.kind == MenuKind.RADIO)
		{
			append_dict_string(loader, &arr, "toggle-type", "radio");
		}
	}
	if (wants_prop(names, "toggle-state") && (item.kind == MenuKind.CHECK || item.kind == MenuKind.RADIO))
	{
		append_dict_int(loader, &arr, "toggle-state", item.checked ? 1 : 0);
	}
	if (wants_prop(names, "children-display") && item.children.len() > 0) append_dict_string(loader, &arr, "children-display", "submenu");
	if (wants_prop(names, "icon-name") && item.icon_name.len > 0) append_dict_string(loader, &arr, "icon-name", item.icon_name);
	close_container(loader, it, &arr);
}

fn void append_layout_item(DbusLoader* loader, DbusMessageIter* it, MenuItem* item, List{String}* names)
{
	DbusMessageIter st;
	open_container(loader, it, DBUS_TYPE_STRUCT, "", &st);
	append_int32(loader, &st, item.id);
	append_menu_props(loader, &st, item, names);
	DbusMessageIter children;
	open_container(loader, &st, DBUS_TYPE_ARRAY, "v", &children);
	for (int i = 0; i < (int)item.children.len(); i++)
	{
		DbusMessageIter v;
		open_container(loader, &children, DBUS_TYPE_VARIANT, "(ia{sv}av)", &v);
		append_layout_item(loader, &v, &item.children.entries[i], names);
		close_container(loader, &children, &v);
	}
	close_container(loader, &st, &children);
	close_container(loader, it, &st);
}

fn void append_menu_layout(DbusLoader* loader, DbusMessageIter* it, Menu* menu, List{String}* names)
{
	DbusMessageIter st;
	open_container(loader, it, DBUS_TYPE_STRUCT, "", &st);
	append_int32(loader, &st, 0);
	DbusMessageIter props;
	open_container(loader, &st, DBUS_TYPE_ARRAY, "{sv}", &props);
	close_container(loader, &st, &props);
	DbusMessageIter children;
	open_container(loader, &st, DBUS_TYPE_ARRAY, "v", &children);
	for (int i = 0; i < (int)menu.items.len(); i++)
	{
		DbusMessageIter v;
		open_container(loader, &children, DBUS_TYPE_VARIANT, "(ia{sv}av)", &v);
		append_layout_item(loader, &v, &menu.items.entries[i], names);
		close_container(loader, &children, &v);
	}
	close_container(loader, &st, &children);
	close_container(loader, it, &st);
}

fn void append_menu_item_props(DbusLoader* loader, DbusMessageIter* it, MenuItem* item, List{String}* names)
{
	DbusMessageIter st;
	open_container(loader, it, DBUS_TYPE_STRUCT, "", &st);
	append_int32(loader, &st, item.id);
	append_menu_props(loader, &st, item, names);
	close_container(loader, it, &st);
}

fn void MenuItem.free(&self)
{
	for (int i = 0; i < (int)self.children.len(); i++)
	{
		self.children.entries[i].free();
	}
	self.children.free();
}

fn void Menu.free(&self)
{
	for (int i = 0; i < (int)self.items.len(); i++)
	{
		self.items.entries[i].free();
	}
	self.items.free();
}

// ==================== dtray.c3 ====================


const String ITEM_PATH = "/StatusNotifierItem";
const String MENU_PATH = "/MenuBar";
const String WATCHER_PATH = "/StatusNotifierWatcher";
const String NOTIFY_PATH = "/org/freedesktop/Notifications";

struct TrayOptions
{
	String id;
	String title;
	String category;
	String icon_name;
}

struct Tray
{
	TrayOptions opts;
	DbusLoader loader;
	DbusBus bus;
	Protocols protocols;
	String item_name;
	String watcher_name;
	bool host_registered;
	String icon_name;
	String title;
	String tooltip_title;
	String tooltip_body;
	String status;
	Menu* menu;
	uint menu_revision;
	List{MenuSnapshot} snapshot;
	bool running;
	String last_error;
}

fn String Tray.init(&self, TrayOptions opts)
{
	self.opts = opts;
	self.last_error = "";
	self.snapshot.init(mem);
	if (!self.loader.init())
	{
		self.last_error = self.loader.last_error;
		return self.last_error;
	}
	if (!self.protocols.load())
	{
		self.last_error = "cannot load protocol XML";
		return self.last_error;
	}
	if (!self.bus.connect(&self.loader))
	{
		self.last_error = self.bus.last_error;
		return self.last_error;
	}
	self.item_name = string::format(mem, "org.kde.StatusNotifierItem-%d-1", posix::getpid());
	if (!self.bus.request_name(self.item_name))
	{
		self.last_error = self.bus.last_error;
		self.bus.close();
		return self.last_error;
	}
	self.icon_name = opts.icon_name;
	self.title = opts.title;
	self.status = "Active";
	self.running = true;
	String err = self.register();
	if (err.len > 0)
	{
		self.last_error = err;
		self.bus.close();
		return err;
	}
	return "";
}

fn String Tray.find_watcher(&self)
{
	if (self.bus.name_has_owner("org.kde.StatusNotifierWatcher")) return "org.kde.StatusNotifierWatcher";
	if (self.bus.last_error.len > 0)
	{
		self.last_error = self.bus.last_error;
		return "";
	}
	if (self.bus.name_has_owner("org.freedesktop.StatusNotifierWatcher")) return "org.freedesktop.StatusNotifierWatcher";
	if (self.bus.last_error.len > 0)
	{
		self.last_error = self.bus.last_error;
		return "";
	}
	return "";
}

fn String watcher_iface(String name)
{
	if (name == "org.freedesktop.StatusNotifierWatcher") return "org.freedesktop.StatusNotifierWatcher";
	return "org.kde.StatusNotifierWatcher";
}

fn bool Tray.query_host_registered(&self, String watcher)
{
	void* msg = new_method_call(&self.loader, watcher, WATCHER_PATH, "org.freedesktop.DBus.Properties", "Get");
	if (!msg)
	{
		self.last_error = "cannot create IsStatusNotifierHostRegistered request";
		return false;
	}
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_string(&self.loader, &it, watcher_iface(watcher));
	append_string(&self.loader, &it, "IsStatusNotifierHostRegistered");
	void* reply = self.bus.send_with_reply(msg, 5000);
	if (!reply)
	{
		self.last_error = self.bus.last_error;
		return false;
	}
	DbusIter args;
	if (!args.init(&self.loader, reply))
	{
		self.last_error = "IsStatusNotifierHostRegistered reply has no arguments";
		msg_unref(&self.loader, reply);
		return false;
	}
	if (args.arg_type() != DBUS_TYPE_VARIANT)
	{
		self.last_error = "IsStatusNotifierHostRegistered reply is not a variant";
		msg_unref(&self.loader, reply);
		return false;
	}
	DbusMessageIter sub;
	args.recurse(&sub);
	bool host = get_bool(&self.loader, &sub);
	msg_unref(&self.loader, reply);
	return host;
}

fn bool Tray.call_register(&self, String watcher)
{
	void* msg = new_method_call(&self.loader, watcher, WATCHER_PATH, watcher_iface(watcher), "RegisterStatusNotifierItem");
	if (!msg)
	{
		self.last_error = "cannot create RegisterStatusNotifierItem request";
		return false;
	}
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_string(&self.loader, &it, self.item_name);
	void* reply = self.bus.send_with_reply(msg, 5000);
	if (!reply)
	{
		self.last_error = self.bus.last_error;
		return false;
	}
	msg_unref(&self.loader, reply);
	return true;
}

fn String Tray.register(&self)
{
	String watcher = self.find_watcher();
	if (watcher.len == 0)
	{
		if (self.last_error.len > 0) return self.last_error;
		return "no StatusNotifierWatcher on the session bus";
	}
	self.watcher_name = watcher;
	if (!self.query_host_registered(watcher))
	{
		if (self.last_error.len > 0) return self.last_error;
		return string::format(mem, "StatusNotifierHost is not registered on %s", watcher);
	}
	if (!self.call_register(watcher))
	{
		if (self.last_error.len > 0) return self.last_error;
		return "RegisterStatusNotifierItem failed";
	}
	self.host_registered = true;
	return "";
}

fn void Tray.emit_simple(&self, String path, String iface, String name)
{
	void* msg = new_signal(&self.loader, path, iface, name);
	if (!msg) return;
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.set_icon_name(&self, String name)
{
	self.icon_name = name;
	self.emit_simple(ITEM_PATH, "org.kde.StatusNotifierItem", "NewIcon");
}

fn void Tray.set_tooltip(&self, String title, String body)
{
	self.tooltip_title = title;
	self.tooltip_body = body;
	self.emit_simple(ITEM_PATH, "org.kde.StatusNotifierItem", "NewToolTip");
}

fn void Tray.emit_layout_updated(&self, int parent)
{
	void* msg = new_signal(&self.loader, MENU_PATH, "com.canonical.dbusmenu", "LayoutUpdated");
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_uint32(&self.loader, &it, self.menu_revision);
	append_int32(&self.loader, &it, parent);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.set_menu(&self, Menu* menu)
{
	self.menu = menu;
	self.refresh_menu();
}

fn void Tray.refresh_menu(&self)
{
	if (!self.menu) return;
	self.snapshot = self.menu.assign_ids();
	self.menu_revision++;
	self.emit_layout_updated(0);
}

fn void Tray.emit_item_bool_updated(&self, int id, String prop, bool value)
{
	void* msg = new_signal(&self.loader, MENU_PATH, "com.canonical.dbusmenu", "ItemsPropertiesUpdated");
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	DbusMessageIter arr;
	open_container(&self.loader, &it, DBUS_TYPE_ARRAY, "(ia{sv})", &arr);
	DbusMessageIter st;
	open_container(&self.loader, &arr, DBUS_TYPE_STRUCT, "", &st);
	append_int32(&self.loader, &st, id);
	DbusMessageIter props;
	open_container(&self.loader, &st, DBUS_TYPE_ARRAY, "{sv}", &props);
	append_dict_bool(&self.loader, &props, prop, value);
	close_container(&self.loader, &st, &props);
	close_container(&self.loader, &arr, &st);
	close_container(&self.loader, &it, &arr);
	append_empty_int_array(&self.loader, &it);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn int Tray.add_item(&self, String label, MenuCallback cb)
{
	if (!self.menu) return -1;
	int idx = self.menu.add_item(label, cb);
	self.refresh_menu();
	return self.menu.items.entries[idx].id;
}

fn int Tray.add_check(&self, String label, bool checked, MenuCallback cb)
{
	if (!self.menu) return -1;
	int idx = self.menu.add_check(label, checked, cb);
	self.refresh_menu();
	return self.menu.items.entries[idx].id;
}

fn int Tray.add_radio(&self, String label, bool checked, MenuCallback cb)
{
	if (!self.menu) return -1;
	int idx = self.menu.add_radio(label, checked, cb);
	self.refresh_menu();
	return self.menu.items.entries[idx].id;
}

fn int Tray.add_separator(&self)
{
	if (!self.menu) return -1;
	int idx = self.menu.add_separator();
	self.refresh_menu();
	return self.menu.items.entries[idx].id;
}

fn int Tray.add_submenu(&self, String label)
{
	if (!self.menu) return -1;
	int idx = self.menu.add_submenu(label);
	self.refresh_menu();
	return self.menu.items.entries[idx].id;
}

fn bool Tray.remove_menu_item(&self, int id)
{
	if (!self.menu) return false;
	if (!self.menu.remove(id)) return false;
	self.refresh_menu();
	return true;
}

fn bool Tray.set_menu_item_enabled(&self, int id, bool enabled)
{
	if (!self.menu) return false;
	if (!self.menu.set_enabled(id, enabled)) return false;
	self.emit_item_bool_updated(id, "enabled", enabled);
	return true;
}

fn bool Tray.set_menu_item_visible(&self, int id, bool visible)
{
	if (!self.menu) return false;
	if (!self.menu.set_visible(id, visible)) return false;
	self.emit_item_bool_updated(id, "visible", visible);
	return true;
}

fn bool Tray.set_menu_item_checked(&self, int id, bool checked)
{
	if (!self.menu) return false;
	if (!self.menu.set_checked(id, checked)) return false;
	self.emit_items_updated(id, checked);
	return true;
}

fn void Tray.emit_items_updated(&self, int id, bool checked)
{
	void* msg = new_signal(&self.loader, MENU_PATH, "com.canonical.dbusmenu", "ItemsPropertiesUpdated");
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	DbusMessageIter arr;
	open_container(&self.loader, &it, DBUS_TYPE_ARRAY, "(ia{sv})", &arr);
	DbusMessageIter st;
	open_container(&self.loader, &arr, DBUS_TYPE_STRUCT, "", &st);
	append_int32(&self.loader, &st, id);
	DbusMessageIter props;
	open_container(&self.loader, &st, DBUS_TYPE_ARRAY, "{sv}", &props);
	append_dict_int(&self.loader, &props, "toggle-state", checked ? 1 : 0);
	close_container(&self.loader, &st, &props);
	close_container(&self.loader, &arr, &st);
	close_container(&self.loader, &it, &arr);
	append_empty_int_array(&self.loader, &it);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn bool Tray.show_message(&self, String title, String body, int timeout_ms)
{
	void* msg = new_method_call(&self.loader, "org.freedesktop.Notifications", NOTIFY_PATH, "org.freedesktop.Notifications", "Notify");
	if (!msg)
	{
		self.last_error = "cannot create Notify request";
		return false;
	}
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_string(&self.loader, &it, self.opts.id);
	append_uint32(&self.loader, &it, 0);
	append_string(&self.loader, &it, self.icon_name);
	append_string(&self.loader, &it, title);
	append_string(&self.loader, &it, body);
	append_empty_string_array(&self.loader, &it);
	DbusMessageIter hints;
	open_container(&self.loader, &it, DBUS_TYPE_ARRAY, "{sv}", &hints);
	close_container(&self.loader, &it, &hints);
	append_int32(&self.loader, &it, timeout_ms);
	void* reply = self.bus.send_with_reply(msg, 5000);
	if (!reply)
	{
		self.last_error = self.bus.last_error;
		return false;
	}
	uint id = 0;
	DbusIter args;
	if (args.init(&self.loader, reply))
	{
		id = args.get_uint();
	}
	msg_unref(&self.loader, reply);
	return true;
}

fn void Tray.reply_empty(&self, void* call)
{
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.reply_string(&self, void* call, String s)
{
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_string(&self.loader, &it, s);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.reply_error(&self, void* call, String name, String message)
{
	void* msg = new_error(&self.loader, call, name, message);
	if (!msg) return;
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn String Tray.property_signature(&self, String iface, String prop)
{
	if (iface == "com.canonical.dbusmenu") return self.protocols.menu.property_signature(prop);
	String sig = self.protocols.sni.property_signature(prop);
	if (sig.len > 0) return sig;
	return self.protocols.sni_fdo.property_signature(prop);
}

fn void Tray.append_tooltip(&self, DbusMessageIter* it)
{
	DbusMessageIter st;
	open_container(&self.loader, it, DBUS_TYPE_STRUCT, "", &st);
	append_string(&self.loader, &st, self.icon_name);
	append_empty_pixmaps(&self.loader, &st);
	append_string(&self.loader, &st, self.tooltip_title);
	append_string(&self.loader, &st, self.tooltip_body);
	close_container(&self.loader, it, &st);
}

fn void Tray.append_property(&self, DbusMessageIter* it, String iface, String prop)
{
	if (iface == "com.canonical.dbusmenu")
	{
		if (prop == "Version")
		{
			append_uint32(&self.loader, it, 3);
		}
		else if (prop == "TextDirection")
		{
			append_string(&self.loader, it, "ltr");
		}
		else if (prop == "Status")
		{
			append_string(&self.loader, it, "normal");
		}
		else if (prop == "IconThemePath")
		{
			append_empty_string_array(&self.loader, it);
		}
		return;
	}
	if (prop == "Category")
	{
		append_string(&self.loader, it, self.opts.category);
	}
	else if (prop == "Id")
	{
		append_string(&self.loader, it, self.opts.id);
	}
	else if (prop == "Title")
	{
		append_string(&self.loader, it, self.title);
	}
	else if (prop == "Status")
	{
		append_string(&self.loader, it, self.status);
	}
	else if (prop == "WindowId")
	{
		append_uint32(&self.loader, it, 0);
	}
	else if (prop == "IconName")
	{
		append_string(&self.loader, it, self.icon_name);
	}
	else if (prop == "IconPixmap")
	{
		append_empty_pixmaps(&self.loader, it);
	}
	else if (prop == "OverlayIconName")
	{
		append_string(&self.loader, it, "");
	}
	else if (prop == "OverlayIconPixmap")
	{
		append_empty_pixmaps(&self.loader, it);
	}
	else if (prop == "AttentionIconName")
	{
		append_string(&self.loader, it, "");
	}
	else if (prop == "AttentionIconPixmap")
	{
		append_empty_pixmaps(&self.loader, it);
	}
	else if (prop == "AttentionMovieName")
	{
		append_string(&self.loader, it, "");
	}
	else if (prop == "ToolTip")
	{
		self.append_tooltip(it);
	}
	else if (prop == "ItemIsMenu")
	{
		append_bool(&self.loader, it, false);
	}
	else if (prop == "Menu")
	{
		append_object_path(&self.loader, it, MENU_PATH);
	}
}

fn void Tray.handle_properties_get(&self, void* call)
{
	DbusIter args;
	if (!args.init(&self.loader, call))
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "missing arguments");
		return;
	}
	String iface = args.get_string();
	args.next();
	String prop = args.get_string();
	String sig = self.property_signature(iface, prop);
	if (sig.len == 0)
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.UnknownProperty", "unknown property");
		return;
	}
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	DbusMessageIter sub;
	open_container(&self.loader, &it, DBUS_TYPE_VARIANT, sig, &sub);
	self.append_property(&sub, iface, prop);
	close_container(&self.loader, &it, &sub);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.handle_properties_get_all(&self, void* call)
{
	DbusIter args;
	if (!args.init(&self.loader, call))
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "missing arguments");
		return;
	}
	String iface = args.get_string();
	List{PropertyInfo}* props = &self.protocols.sni.properties;
	if (iface == "com.canonical.dbusmenu")
	{
		props = &self.protocols.menu.properties;
	}
	else if (iface == "org.freedesktop.StatusNotifierItem")
	{
		props = &self.protocols.sni_fdo.properties;
	}
	if (props.len() == 0)
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.UnknownInterface", "unknown interface");
		return;
	}
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	DbusMessageIter arr;
	open_container(&self.loader, &it, DBUS_TYPE_ARRAY, "{sv}", &arr);
	foreach (p : *props)
	{
		DbusMessageIter entry;
		open_container(&self.loader, &arr, DBUS_TYPE_DICT_ENTRY, "", &entry);
		append_string(&self.loader, &entry, p.name);
		DbusMessageIter v;
		open_container(&self.loader, &entry, DBUS_TYPE_VARIANT, p.typ, &v);
		self.append_property(&v, iface, p.name);
		close_container(&self.loader, &entry, &v);
		close_container(&self.loader, &arr, &entry);
	}
	close_container(&self.loader, &it, &arr);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.handle_get_layout(&self, void* call)
{
	DbusIter args;
	if (!args.init(&self.loader, call))
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "missing arguments");
		return;
	}
	int parent = args.get_int();
	args.next();
	args.next();
	List{String} names;
	names.init(mem);
	get_string_array(&self.loader, &args.it, &names);
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_uint32(&self.loader, &it, self.menu_revision);
	if (self.menu && parent == 0)
	{
		append_menu_layout(&self.loader, &it, self.menu, &names);
	}
	else if (self.menu)
	{
		MenuItem* item = find_item(&self.menu.items, parent);
		if (item)
		{
			append_layout_item(&self.loader, &it, item, &names);
		}
		else
		{
			append_menu_layout(&self.loader, &it, self.menu, &names);
		}
	}
	else
	{
		Menu empty;
		empty.init();
		append_menu_layout(&self.loader, &it, &empty, &names);
	}
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.handle_get_group_properties(&self, void* call)
{
	DbusIter args;
	if (!args.init(&self.loader, call))
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "missing arguments");
		return;
	}
	List{int} ids;
	ids.init(mem);
	get_int_array(&self.loader, &args.it, &ids);
	args.next();
	List{String} names;
	names.init(mem);
	get_string_array(&self.loader, &args.it, &names);
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	DbusMessageIter arr;
	open_container(&self.loader, &it, DBUS_TYPE_ARRAY, "(ia{sv})", &arr);
	if (self.menu)
	{
		for (int i = 0; i < (int)ids.len(); i++)
		{
			MenuItem* item = find_item(&self.menu.items, ids.entries[i]);
			if (item) append_menu_item_props(&self.loader, &arr, item, &names);
		}
	}
	close_container(&self.loader, &it, &arr);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.handle_get_property(&self, void* call)
{
	DbusIter args;
	if (!args.init(&self.loader, call))
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "missing arguments");
		return;
	}
	int id = args.get_int();
	args.next();
	String name = args.get_string();
	if (!self.menu)
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "no menu");
		return;
	}
	MenuItem* item = find_item(&self.menu.items, id);
	if (!item)
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "unknown id");
		return;
	}
	String sig = "";
	if (name == "label")
	{
		sig = "s";
	}
	else if (name == "enabled" || name == "visible")
	{
		sig = "b";
	}
	else if (name == "type" || name == "toggle-type" || name == "children-display" || name == "icon-name")
	{
		sig = "s";
	}
	else if (name == "toggle-state")
	{
		sig = "i";
	}
	if (sig.len == 0)
	{
		self.reply_error(call, "org.freedesktop.DBus.Error.InvalidArgs", "unknown property");
		return;
	}
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	DbusMessageIter sub;
	open_container(&self.loader, &it, DBUS_TYPE_VARIANT, sig, &sub);
	if (name == "label")
	{
		append_string(&self.loader, &sub, item.label);
	}
	else if (name == "enabled")
	{
		append_bool(&self.loader, &sub, item.enabled);
	}
	else if (name == "visible")
	{
		append_bool(&self.loader, &sub, item.visible);
	}
	else if (name == "type")
	{
		append_string(&self.loader, &sub, item.kind == MenuKind.SEPARATOR ? "separator" : "standard");
	}
	else if (name == "toggle-type")
	{
		if (item.kind == MenuKind.CHECK)
		{
			append_string(&self.loader, &sub, "checkmark");
		}
		else if (item.kind == MenuKind.RADIO)
		{
			append_string(&self.loader, &sub, "radio");
		}
		else
		{
			append_string(&self.loader, &sub, "");
		}
	}
	else if (name == "toggle-state")
	{
		append_int32(&self.loader, &sub, item.checked ? 1 : 0);
	}
	else if (name == "children-display")
	{
		append_string(&self.loader, &sub, item.children.len() > 0 ? "submenu" : "");
	}
	else if (name == "icon-name")
	{
		append_string(&self.loader, &sub, item.icon_name);
	}
	close_container(&self.loader, &it, &sub);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.handle_event(&self, void* call)
{
	DbusIter args;
	if (!args.init(&self.loader, call)) return;
	int id = args.get_int();
	args.next();
	String event_id = args.get_string();
	if (event_id != "clicked") return;
	for (int i = 0; i < (int)self.snapshot.len(); i++)
	{
		MenuSnapshot* s = &self.snapshot.entries[i];
		if (s.id != id) continue;
		if (s.kind == MenuKind.CHECK || s.kind == MenuKind.RADIO)
		{
			s.checked = !s.checked;
			if (self.menu)
			{
				MenuItem* item = find_item(&self.menu.items, id);
				if (item) item.checked = s.checked;
			}
		}
		if (s.on_click) s.on_click(s.user_data, id, s.checked);
		self.emit_items_updated(id, s.checked);
		return;
	}
}

fn void Tray.handle_about_to_show(&self, void* call)
{
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_bool(&self.loader, &it, true);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.handle_about_to_show_group(&self, void* call)
{
	void* msg = new_method_return(&self.loader, call);
	if (!msg) return;
	DbusMessageIter it;
	iter_init_append(&self.loader, msg, &it);
	append_empty_int_array(&self.loader, &it);
	append_empty_int_array(&self.loader, &it);
	self.bus.send(msg);
	msg_unref(&self.loader, msg);
}

fn void Tray.handle_message(&self, void* msg)
{
	String path = zstr_view(self.loader.api.message_get_path(msg));
	String iface = zstr_view(self.loader.api.message_get_interface(msg));
	String member = zstr_view(self.loader.api.message_get_member(msg));
	int mtype = self.loader.api.message_get_type(msg);
	if (mtype != DBUS_MESSAGE_TYPE_METHOD_CALL) return;

	if (iface == "org.freedesktop.DBus.Properties")
	{
		if (member == "Get")
		{
			self.handle_properties_get(msg);
		}
		else if (member == "GetAll")
		{
			self.handle_properties_get_all(msg);
		}
		else
		{
			self.reply_error(msg, "org.freedesktop.DBus.Error.UnknownMethod", "unknown Properties method");
		}
		return;
	}
	if (iface == "org.freedesktop.DBus.Introspectable" && member == "Introspect")
	{
		self.reply_string(msg, introspect_xml(path));
		return;
	}
	if (iface == "org.freedesktop.DBus.Peer" && member == "Ping")
	{
		self.reply_empty(msg);
		return;
	}
	if (iface == "org.kde.StatusNotifierItem" || iface == "org.freedesktop.StatusNotifierItem")
	{
		if (member == "Activate" || member == "SecondaryActivate" || member == "ContextMenu" || member == "Scroll")
		{
			self.reply_empty(msg);
		}
		else
		{
			self.reply_error(msg, "org.freedesktop.DBus.Error.UnknownMethod", "unknown item method");
		}
		return;
	}
	if (iface == "com.canonical.dbusmenu")
	{
		if (member == "GetLayout")
		{
			self.handle_get_layout(msg);
		}
		else if (member == "GetGroupProperties")
		{
			self.handle_get_group_properties(msg);
		}
		else if (member == "GetProperty")
		{
			self.handle_get_property(msg);
		}
		else if (member == "Event")
		{
			self.handle_event(msg);
		}
		else if (member == "EventGroup")
		{
			self.reply_empty(msg);
		}
		else if (member == "AboutToShow")
		{
			self.handle_about_to_show(msg);
		}
		else if (member == "AboutToShowGroup")
		{
			self.handle_about_to_show_group(msg);
		}
		else
		{
			self.reply_error(msg, "org.freedesktop.DBus.Error.UnknownMethod", "unknown menu method");
		}
		return;
	}
	self.reply_error(msg, "org.freedesktop.DBus.Error.UnknownMethod", "unknown interface");
}

fn bool Tray.poll(&self, int timeout_ms)
{
	if (!self.bus.read_write(timeout_ms))
	{
		self.last_error = self.bus.last_error;
		self.running = false;
		return false;
	}
	while (true)
	{
		void* msg = self.bus.pop_message();
		if (!msg) break;
		self.handle_message(msg);
		msg_unref(&self.loader, msg);
	}
	return self.running;
}

fn void Tray.run(&self)
{
	while (self.running)
	{
		if (!self.poll(100)) break;
	}
}

fn void Tray.cleanup(&self)
{
	if (self.bus.conn)
	{
		self.bus.release_name(self.item_name);
		self.bus.close();
	}
	self.running = false;
}

fn String introspect_xml(String path)
{
	String body = "";
	if (path == MENU_PATH)
	{
		body = "<node><interface name=\"com.canonical.dbusmenu\"></interface></node>";
	}
	else
	{
		body = "<node><interface name=\"org.kde.StatusNotifierItem\"></interface></node>";
	}
	return body;
}

fn void Tray.stop(&self)
{
	self.running = false;
}

fn String Tray.error(&self)
{
	return self.last_error;
}

