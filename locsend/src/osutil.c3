module locsend;

import libc;
import std::core::mem;

extern fn CInt c_mkdir(ZString path, uint mode) @cname("mkdir");
extern fn CInt c_rename(ZString oldpath, ZString newpath) @cname("rename");
extern fn CInt c_unlink(ZString path) @cname("unlink");

fn void mkdir_p(String path)
{
	if (path.len == 0) return;
	char[] buf = mem::new_array(char, path.len + 1);
	defer mem::free(buf.ptr);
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
	return c_rename(old_path.zstr_tcopy(), new_path.zstr_tcopy()) == 0;
}

fn void remove_path(String path)
{
	(void)c_unlink(path.zstr_tcopy());
}
