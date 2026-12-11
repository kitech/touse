module main

import touse.dtray

#flag -lgc

fn on_click(data voidptr, id int, checked bool) {
	println('菜单项 id=$id checked=$checked')
}

fn on_quit(data voidptr, id int, checked bool) {
	println('退出 id=$id')
	if data != voidptr(0) {
		t := unsafe { &dtray.Tray(data) }
		t.stop()
	}
}

fn main() {
	mut menu := dtray.Menu{}
	menu.add_item('问候 / Say hello', on_click)
	menu.add_check('中文勾选项', false, on_click)
	menu.add_radio('中文单选项 A', true, on_click)
	menu.add_radio('中文单选项 B', false, on_click)
	menu.add_separator()
	quit_idx := menu.add_item('退出（中文）', on_quit)

	mut tray := dtray.new(dtray.TrayOptions{
		id:        'dtray-demo'
		title:     'dtray 中文演示'
		icon_name: 'application-x-executable'
	}) or {
		eprintln('dtray: ${err}')
		return
	}

	menu.items[quit_idx].user_data = tray
	tray.set_icon_name('application-x-executable') or { eprintln('set_icon: $err') }
	tray.set_tooltip('dtray 托盘', '中文工具提示 / D-Bus StatusNotifierItem demo') or {
		eprintln('set_tooltip: $err')
	}
	tray.set_menu(&menu) or { eprintln('set_menu: $err') }

	dyn := tray.add_item('动态中文项', on_click)
	if dyn > 0 {
		_ := tray.set_menu_item_enabled(dyn, false)
	}
	dyn2 := tray.add_item('动态删除项', on_click)
	if dyn2 > 0 {
		_ := tray.remove_menu_item(dyn2)
	}

	tray.show_message('dtray 中文气泡', '托盘已启动，这是中文测试消息。', 3000) or {
		eprintln('notify: $err')
	}

	tray.run() or { eprintln('run: $err') }
	tray.cleanup()
	println('bye')
}
