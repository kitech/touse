# dtray

D-Bus `StatusNotifierItem` 托盘库，包含 **V** 和 **C3** 两套实现，位于同一目录。

共同点：

- 只走 D-Bus/SNI，不使用 X11/Xft/XEmbed。
- 编译期不链接 `libdbus-1`，运行时通过 `dlopen` 加载。
- 菜单、tooltip、通知都由桌面 panel / notification daemon 渲染。
- 支持中文 UTF-8 菜单、tooltip、气泡消息。
- 支持动态添加/删除/禁用/启用/勾选菜单项，ID 单调分配，不因增删而重排。
- 不使用 GLib/GIO/GDBus/GLX。

## 文件

- V：`dtray.v`（库）、`dtray_test.v`（测试）、`examples/demo.v`（demo）
- C3：`dtray.c3`（库）、`dtray_test.c3`（测试）、`demo.c3`（demo）

## V 版

- 传输层：`vcp/rtld` 动态加载 `libdbus-1`。
- XML：`touse/xml` 解析 `xml/*.xml`。
- 构建/测试：

```bash
V=~/bprog/vlang-20261206-0.5.0/v
$V test dtray/
$V -o /tmp/dtray_v_demo dtray/examples/demo.v
```

动态菜单 API：

```v
mut tray := dtray.new(opts)!
mut menu := dtray.Menu{}
tray.set_menu(&menu)!

id := tray.add_item('动态中文项', cb)
tray.set_menu_item_enabled(id, false)
tray.set_menu_item_visible(id, false)
tray.set_menu_item_checked(id, true)
tray.remove_menu_item(id)
```

## C3 版

- 传输层：`std::os::dlopen/dlsym` 动态加载 `libdbus-1`。
- XML：`std::encoding::xml` 解析 `xml/*.xml`。
- 构建/测试：

```bash
cd dtray
c3c build dtray_demo
c3c build dtray_lib
c3c test
```

动态菜单 API：

```c3
Menu menu; menu.init();
Tray tray; tray.init(opts);
tray.set_menu(&menu);

int id = tray.add_item("动态中文项", &cb);
tray.set_menu_item_enabled(id, false);
tray.set_menu_item_visible(id, false);
tray.set_menu_item_checked(id, true);
tray.remove_menu_item(id);
```

## 实测对比（XFCE，图标 + 菜单 + tooltip + 中文气泡）

| 实现 | RSS | PSS | PSS Anon | PSS File |
|---|---:|---:|---:|---:|
| V (`dtray_v_demo`) | 5.7 MB | 2.73 MB | 848 KB | 1.88 MB |
| C3 (`dtray_demo`) | 3.9 MB | 1.05 MB | 440 KB | 613 KB |

`DT_NEEDED`：

- V：`libgc`、`libffi`、`libsigsegv`、`libroxml`、`libc` 等；**无 libdbus**。
- C3：只有 `libm`、`libc`；**无 libdbus、无 libgc、无 libroxml、无 GLib**。

运行时 `libdbus-1.so.3` 由 `dlopen` 加载，PSS 约 40 KB。

## 测试覆盖

- XML 解析与接口元数据
- D-Bus 基础类型/中文 UTF-8 round-trip
- 菜单 ID 稳定性、动态添加/删除
- enable/visible/checked 切换
- C3 `c3c test` 无泄漏；V `v test dtray/`
- 桌面 smoke：XFCE 当前环境；KDE/GNOME/Wayland 使用同一 SNI 协议

## CJK

菜单 label、tooltip title/body、通知 body 全部按 UTF-8 原样发送给 D-Bus；
实际字体由 panel/notification daemon 渲染。示例和测试包含：

- `中文勾选项`
- `中文单选项 A`
- `退出（中文）`
- `中文气泡消息`
- `动态菜单：启用/禁用/删除`

## 错误处理

- 不做 `DBUS_SESSION_BUS_ADDRESS` 预检查，让 libdbus 自己尝试连接。
- V：`Tray.new` / `Bus.connect_session` 通过 `!` 返回完整 `DBusError.name/message`。
- C3：`Tray.init` 返回 `String`，空串表示成功，非空为错误文本；内部 `DbusBus.last_error`
  也保留最近一次错误。示例：

```c3
String err = tray.init(opts);
if (err.len > 0)
{
    io::printfn("dtray: %s", err);
    return;
}
```

实测错误地址：

```text
DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent DISPLAY= ./dtray_demo
dtray: cannot connect to session bus: org.freedesktop.DBus.Error.FileNotFound: ...
```

## Wayland

两版都只走 D-Bus，不依赖 X11/Xft/XEmbed：

- KDE Plasma Wayland：原生 SNI，直接可用。
- GNOME Wayland：需要 AppIndicator/KStatusNotifierItem 扩展。
- Sway/wlroots + Waybar/SFWBar：使用其 tray/SNI 支持。
- 无 StatusNotifierHost 的纯 compositor：没有托盘，但 D-Bus 连接错误会正常返回。
- `WindowId` 固定为 `0`；`Activate/ContextMenu` 坐标只作为提示，不使用。
