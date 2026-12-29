module locsend;

import libc;
import std::core::mem;
import std::core::mem::alloc;

extern fn CInt c_mkdir(ZString path, uint mode) @cname("mkdir");
extern fn CInt c_rename(ZString oldpath, ZString newpath) @cname("rename");
extern fn CInt c_unlink(ZString path) @cname("unlink");

fn void mkdir_p(String path)
{
	if (path.len == 0) return;
	char[] buf = alloc::new_array(LOCSEND_ALLOC, char, path.len + 1);
	defer libc::free(buf.ptr);
	mem::copy(buf.ptr, path.ptr, (sz)path.len);
	buf[path.len] = 0;
	usz i = 0;
	if (buf[i] == '/') i++;
	for (; i <= path.len; i++)
	{
		if (i == path.len || buf[i] == '/')
		{
			char saved = buf[i];
			buf[i] = 0;
			(void)c_mkdir((ZString)buf.ptr, 0o755);
			buf[i] = saved;
		}
	}
}

fn bool rename_path(String old_path, String new_path)
{
	ZString a = old_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)a);
	ZString b = new_path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)b);
	return c_rename(a, b) == 0;
}

fn void remove_path(String path)
{
	ZString p = path.zstr_copy(LOCSEND_ALLOC);
	defer libc::free((void*)p);
	(void)c_unlink(p);
}
