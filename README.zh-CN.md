# BatteryLid 电池合盖助手

[English](README.md) · macOS 14 及以上 · [MIT 许可](LICENSE)

在 MacBook 上跑编译、下载或其他长任务时，拔掉充电器，合上盖子，BatteryLid 会尝试让任务继续运行。打开盖子后，系统继续沿用原来的空闲睡眠设置。需要让电脑睡眠时，仍然可以选择 **苹果菜单 → 睡眠**。

**目前是实验版。** 合盖控制依赖 macOS 的底层接口，建议先在自己的电脑上验证。请在通风的桌面上使用，装包前先[手动睡眠](https://support.apple.com/zh-cn/guide/mac-help/mh10330/mac)。合盖运行时无法保证自动锁屏，离开前可先按 Control-Command-Q 锁屏。

| 使用场景 | 助手的行为 |
| --- | --- |
| 用电池，盖子打开 | 提前准备合盖控制，允许系统空闲睡眠 |
| 用电池，盖子合上 | 请求保持运行，并阻止空闲睡眠 |
| 接上电源，或手动暂停 | 由 macOS 管理睡眠 |
| 电量 ≤ 10%、系统报告温度过高，或无法读取合盖或供电状态 | 解除助手施加的限制。其他应用仍可能阻止睡眠 |

## 从源码安装

需要一台运行 macOS 14 或更高版本的 MacBook，以及 Apple 命令行工具。若尚未安装工具，先执行 `xcode-select --install`。构建只使用系统框架，在本机完成临时签名。

```sh
git clone https://github.com/iker0248/BatteryLid.git
cd BatteryLid
make test check
make install
```

安装程序将应用放到 `~/Applications`，并通过 `~/Library/LaunchAgents/local.batterylid.app.plist` 设置登录时启动。全程无需管理员权限，也不会修改系统电源偏好设置。

只想试用一次，可以跳过安装，执行 `make` 和 `open build/BatteryLid.app`。正式安装前请先退出试用的副本。避免同时运行多个合盖控制工具。

## 实测一次合盖

1. 电量高于 10% 时，保持开盖，拔掉充电器。点菜单栏的笔记本图标，确认显示“电池供电，合盖将保持运行”。
2. 在终端执行 `while true; do date; sleep 2; done`，让电脑每两秒打印一次时间。把电脑放在桌上，合盖 30 秒后重新打开，按 Control-C 停止。
3. 检查时间戳是否连续，再查看菜单里的上次合盖记录。菜单只能显示助手收到的睡眠通知，任务有没有中断以实际运行记录为准。待工作可以中断时，再单独测试 **苹果菜单 → 睡眠**。

菜单中选择“暂停自动切换”即可交回系统管理。选择“退出 BatteryLid”会结束本次运行。已安装的版本会在下次登录时启动。

更新时，依次运行 `make uninstall`、`git pull --ff-only` 和 `make install`。要移除应用和登录启动项，在项目目录执行 `make uninstall`。

## 工作原理与限制

助手在合盖前通过 [XNU 合盖接口](https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/RootDomainUserClient.cpp) 设置 `kPMSetClamshellSleepState`，仅在用电池且已合盖时申请 `PreventUserIdleSystemSleep`。[系统电源服务](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmconfigd/PMAssertions.c) 也会操作同一个合盖开关。合盖后插拔电源或显示器可能中断任务，macOS 更新也可能改变行为。

- **系统仍禁用睡眠**。若 `pmset -g` 显示 `SleepDisabled 1`，助手会暂停控制。请用原来禁用睡眠的工具撤销设置。
- **异常退出后**，请开盖重新启动助手，再从菜单正常退出。若合盖行为仍然异常，可重启 macOS 清除临时开关。
- **本地数据**。助手只在 `~/Library/Caches/local.batterylid.app.*` 保存运行锁和一份最新状态，供诊断与异常恢复使用。应用不上传遥测数据。
- **测试范围**。`make test` 检查构建、资源、脚本语法和 7,416 组模拟输入。`make check` 只读当前硬件状态，打印计划采取的行为。两项检查都无法代替真实合盖测试。
