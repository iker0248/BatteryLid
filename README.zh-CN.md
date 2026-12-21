<img src="docs/icon.png" align="right" width="96" alt="">

# BatteryLid

MacBook 不插电、不接显示器，合上盖子也能继续跑任务。

**[下载 BatteryLid v0.1.0](https://github.com/iker0248/BatteryLid/releases/download/v0.1.0/BatteryLid-0.1.0-universal.dmg)**　macOS 14 及以上，支持 Apple 芯片和 Intel　[English](README.md)

最早试的是 `pmset disablesleep 1`。合盖确实不睡了。等任务跑完，想让电脑睡一会儿，才发现苹果菜单里的「睡眠」也用不了了。

所以做了 BatteryLid。它只在用电池、盖子合上时阻止空闲睡眠。掀开盖子，原来的睡眠设置照常生效。想让电脑立刻睡，直接选 **苹果菜单 → 睡眠** 就行。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/menu-dark.zh-CN.png">
  <img src="docs/menu.zh-CN.png" width="383" alt="菜单预览。用电池时显示笔记本图标，可以暂停自动切换或退出 BatteryLid。">
</picture>

## 装好以后

打开 DMG，把 BatteryLid 拖进「应用程序」，再从那里打开。它只在菜单栏放一个图标，没有主窗口。想让它自动启动，可以把它加到[登录项](https://support.apple.com/zh-cn/guide/mac-help/mh15189/mac)。

重新开盖后，点一下菜单栏里的笔记本图标，能看到刚才合盖了多久、期间有没有检测到睡眠。

**月亮图标表示合盖由 macOS 接管。** 比如你合上盖子再插上电源，任务反而有可能暂停。电量降到 10% 或电脑过热时，BatteryLid 也会允许睡眠。

准备把电脑放进包里时，记得先手动睡眠。

> v0.1.0 还没经过 Apple 公证。首次打开如果被拦截，请参考 [Apple 的说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)，也可以[自己编译](docs/build.zh-CN.md)。

[使用指南与常见问题](docs/check.zh-CN.md) · [版本记录](https://github.com/iker0248/BatteryLid/releases) · [MIT 许可](LICENSE)
