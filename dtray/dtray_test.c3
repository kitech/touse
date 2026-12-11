module dtray;

import std::collections::list;

// ==================== xml_test.c3 ====================

fn void test_protocols() @test
{
	Protocols p;
	assert(p.load());
	assert(p.sni.methods.len() == 4);
	assert(p.sni.properties.len() == 15);
	assert(p.sni.signals.len() == 6);
	assert(p.menu.methods.len() == 7);
	assert(p.menu.properties.len() == 4);
	assert(p.notify.methods.len() == 4);
	assert(p.menu.property_signature("Version") == "u");
	p.free();
}

// ==================== msg_test.c3 ====================

fn void test_message_cjk() @test
{
	DbusLoader loader;
	assert(loader.init());
	assert(loader.last_error.len == 0);
	void* msg = new_method_call(&loader, "org.example.Test", "/x", "org.example.Test", "Ping");
	assert(msg != null);
	DbusMessageIter it;
	iter_init_append(&loader, msg, &it);
	append_string(&loader, &it, "中文气泡消息");
	append_string(&loader, &it, "动态菜单：启用/禁用/删除");
	DbusIter args;
	assert(args.init(&loader, msg));
	assert(args.get_string() == "中文气泡消息");
	args.next();
	assert(args.get_string() == "动态菜单：启用/禁用/删除");
	msg_unref(&loader, msg);
}

// ==================== menu_test.c3 ====================


fn void test_menu_dynamic_cjk() @test
{
	Menu menu;
	menu.init();
	int a = menu.add_item("中文一", null);
	int b = menu.add_check("中文二", false, null);
	List{MenuSnapshot} snap = menu.assign_ids();
	assert(snap.len() == 2);
	assert(menu.items.entries[a].id == 1);
	assert(menu.items.entries[b].id == 2);
	assert(menu.items.entries[b].label == "中文二");

	assert(menu.set_enabled(2, false));
	assert(!menu.items.entries[b].enabled);
	assert(menu.set_enabled(2, true));
	assert(menu.items.entries[b].enabled);
	assert(menu.set_visible(2, false));
	assert(!menu.items.entries[b].visible);
	assert(menu.set_visible(2, true));
	assert(menu.set_checked(2, true));
	assert(menu.items.entries[b].checked);

	assert(menu.remove(1));
	assert(menu.items.len() == 1);
	snap.free();
	snap = menu.assign_ids();
	assert(menu.items.entries[0].id == 2);

	int c = menu.add_item("中文三", null);
	snap.free();
	snap = menu.assign_ids();
	assert(menu.items.entries[c].id == 3);
	assert(menu.items.entries[c].label == "中文三");
	snap.free();
	menu.free();
}

// ==================== integration_test.c3 ====================

fn void test_loader_and_protocols() @test
{
	DbusLoader loader;
	assert(loader.init());
	assert(loader.last_error.len == 0);
	Protocols p;
	assert(p.load());
	p.free();
}

