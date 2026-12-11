module dtray

// ==================== dbus_msg_test.v ====================

fn test_abi_sizes() {
	assert sizeof(DBusError) == 32
	assert sizeof(DBusMessageIter) == 72
}

fn test_message_roundtrip() {
	lib := load_dbus() or { panic(err) }
	msg := new_method_call(lib, 'org.example.Test', '/org/example/Test',
		'org.example.Test', 'Ping') or { panic(err) }
	defer { msg_unref(lib, msg) }

	mut it := iter_init_append(lib, msg)
	append_string(lib, &it, 'hello') or { panic(err) }
	append_uint32(lib, &it, 42) or { panic(err) }
	append_bool(lib, &it, true) or { panic(err) }

	mut args := msg_iter(lib, msg) or { panic(err) }
	assert get_arg_type(lib, &args.it) == dbus_type_string
	assert get_string(lib, &args.it) == 'hello'
	assert iter_next(lib, &args.it)
	assert get_uint32(lib, &args.it) == 42
	assert iter_next(lib, &args.it)
	assert get_bool(lib, &args.it)
}

fn test_message_cjk_roundtrip() {
	lib := load_dbus() or { panic(err) }
	msg := new_method_call(lib, 'org.example.Test', '/org/example/Test',
		'org.example.Test', 'Ping') or { panic(err) }
	defer { msg_unref(lib, msg) }

	mut it := iter_init_append(lib, msg)
	append_string(lib, &it, '中文气泡消息') or { panic(err) }
	append_string(lib, &it, '动态菜单：启用/禁用/删除') or { panic(err) }

	mut args := msg_iter(lib, msg) or { panic(err) }
	assert get_string(lib, &args.it) == '中文气泡消息'
	assert iter_next(lib, &args.it)
	assert get_string(lib, &args.it) == '动态菜单：启用/禁用/删除'
}

// ==================== menu_test.v ====================

fn test_menu_ids_and_snapshot() {
	mut menu := Menu{}
	a := menu.add_item('A', unsafe { nil })
	b := menu.add_check('B', false, unsafe { nil })
	menu.add_separator()
	c := menu.add_submenu('C')
	menu.add_child(c, MenuItem{ label: 'C1', kind: .normal })
	assert a == 0
	assert b == 1
	assert c == 3
	snap := menu.assign_ids()
	assert menu.items[0].id == 1
	assert menu.items[1].id == 2
	assert menu.items[2].id == 3
	assert menu.items[3].id == 4
	assert menu.items[3].children[0].id == 5
	assert snap.len == 5
	assert snap[2].kind == .check
	assert snap[4].kind == .submenu
}

fn test_find_item() {
	mut menu := Menu{}
	_ := menu.add_item('A', unsafe { nil })
	sub := menu.add_submenu('Sub')
	menu.add_child(sub, MenuItem{ label: 'Child', kind: .normal })
	menu.assign_ids()
	child := find_item(menu.items, 3) or { panic('id 3 not found') }
	assert child.label == 'Child'
}

fn test_menu_dynamic_cjk() {
	mut menu := Menu{}
	a := menu.add_item('中文一', unsafe { nil })
	b := menu.add_check('中文二', false, unsafe { nil })
	menu.assign_ids()
	id1 := menu.items[a].id
	id2 := menu.items[b].id
	assert id1 == 1
	assert id2 == 2
	assert menu.items[b].label == '中文二'

	assert menu.set_enabled(id2, false)
	assert !menu.items[b].enabled
	assert menu.set_enabled(id2, true)
	assert menu.items[b].enabled
	assert menu.set_visible(id2, false)
	assert !menu.items[b].visible
	assert menu.set_visible(id2, true)
	assert menu.set_checked(id2, true)
	assert menu.items[b].checked

	assert menu.remove(id1)
	assert menu.items.len == 1
	menu.assign_ids()
	assert menu.items[0].id == id2
	c := menu.add_item('中文三', unsafe { nil })
	menu.assign_ids()
	assert menu.items[c].id == 3
	assert menu.items[c].label == '中文三'
}

// ==================== protocol_test.v ====================

fn test_protocols_xml() {
	p := parse_protocols() or { panic(err) }
	assert p.sni.name == 'org.kde.StatusNotifierItem'
	assert p.sni_fdo.name == 'org.freedesktop.StatusNotifierItem'
	assert p.dbusmenu.name == 'com.canonical.dbusmenu'
	assert p.notify.name == 'org.freedesktop.Notifications'

	mut has_activate := false
	for m in p.sni.methods {
		if m.name == 'Activate' {
			has_activate = true
			assert m.args.len == 2
			assert m.args[0].typ == 'i'
			assert m.args[1].typ == 'i'
		}
	}
	assert has_activate

	mut has_get_layout := false
	for m in p.dbusmenu.methods {
		if m.name == 'GetLayout' {
			has_get_layout = true
			assert m.args.len == 5
			assert m.args[3].typ == 'u'
			assert m.args[4].typ == '(ia{sv}av)'
		}
	}
	assert has_get_layout

	mut has_notify := false
	for m in p.notify.methods {
		if m.name == 'Notify' {
			has_notify = true
			assert m.args.len == 9
		}
	}
	assert has_notify
}

fn test_introspect_xml() {
	sni := introspect_sni()
	assert sni.starts_with('<node>')
	assert sni.contains('org.kde.StatusNotifierItem')
	menu := introspect_menu()
	assert menu.contains('com.canonical.dbusmenu')
}

