module dtray;

import std::io;

fn void on_click(void* data, int id, bool checked)
{
	io::printfn("菜单项 id=%d checked=%d", id, checked ? 1 : 0);
}

fn void on_quit(void* data, int id, bool checked)
{
	if (data)
	{
		Tray* tray = (Tray*)data;
		tray.stop();
	}
}

fn void main()
{
	Menu menu;
	menu.init();
	menu.add_item("问候 / Say hello", &on_click);
	menu.add_check("中文勾选项", false, &on_click);
	menu.add_radio("中文单选项 A", true, &on_click);
	menu.add_radio("中文单选项 B", false, &on_click);
	menu.add_separator();
	int quit_idx = menu.add_item("退出（中文）", &on_quit);

	Tray tray;
	TrayOptions opts;
	opts.id = "dtray-c3";
	opts.title = "dtray 中文演示";
	opts.category = "ApplicationStatus";
	opts.icon_name = "application-x-executable";
	String err = tray.init(opts);
	if (err.len > 0)
	{
		io::printfn("dtray: %s", err);
		return;
	}
	menu.items.entries[quit_idx].user_data = &tray;
	tray.set_icon_name("application-x-executable");
	tray.set_tooltip("dtray 托盘", "中文工具提示 / D-Bus StatusNotifierItem demo in C3");
	tray.set_menu(&menu);

	int dyn = tray.add_item("动态中文项", &on_click);
	if (dyn > 0) tray.set_menu_item_enabled(dyn, false);
	int dyn2 = tray.add_item("动态删除项", &on_click);
	if (dyn2 > 0) tray.remove_menu_item(dyn2);

	tray.show_message("dtray 中文气泡", "托盘已启动，这是中文测试消息。", 3000);
	tray.run();
	tray.cleanup();
	io::printn("bye");
}
