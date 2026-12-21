# 合盖测试与常见问题

[返回首页](../README.zh-CN.md) · [English](check.md)

## 验证任务能否继续运行

电量高于 10% 时，拔掉充电器，点菜单栏里的笔记本图标。确认显示“电池供电，合盖将保持运行”。

在终端运行下面的命令，每两秒打印一次时间。

```sh
while true; do date; sleep 2; done
```

把电脑放在通风的桌面上，合盖 30 秒再打开，按 Control-C 停止。时间戳应该连续。如果中间有约 30 秒的空档，任务可能暂停过。菜单里的上次合盖记录只能显示助手收到的睡眠通知，请以任务的实际运行为准。

没有重要任务运行时，可再选择 **苹果菜单 → 睡眠** 测试手动睡眠。合盖运行时无法保证自动锁屏，离开前可按 Control-Command-Q 锁屏。

## 什么时候会睡眠？

| 使用场景 | 助手的行为 |
| --- | --- |
| 用电池，盖子打开 | 提前准备合盖控制，允许系统空闲睡眠 |
| 用电池，盖子合上 | 请求保持运行，并阻止空闲睡眠 |
| 接上电源，或手动暂停 | 由 macOS 管理睡眠 |
| 电量 ≤ 10%、系统报告温度过高，或无法读取合盖或供电状态 | 解除助手施加的限制。其他应用仍可能阻止睡眠 |

选择“暂停自动切换”即可让系统管理合盖。从 DMG 安装的版本默认不会自动启动，按需添加到[登录项](https://support.apple.com/zh-cn/guide/mac-help/mh15189/mac)。卸载前先退出助手，移除自行添加的登录项，再将应用移到废纸篓。源码安装请参阅[构建与卸载](build.zh-CN.md)。

## 接口与故障排查

助手在合盖前通过 [XNU 合盖接口](https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/RootDomainUserClient.cpp) 设置 `kPMSetClamshellSleepState`，仅在用电池且已合盖时申请 `PreventUserIdleSystemSleep`。[系统电源服务](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmconfigd/PMAssertions.c) 也会操作同一个合盖开关。合盖后插拔电源或显示器可能中断任务，macOS 更新也可能改变行为。

- **系统仍禁用睡眠**。若 `pmset -g` 显示 `SleepDisabled 1`，助手会暂停控制。请用原来禁用睡眠的工具撤销设置。
- **异常退出后**，请开盖重新启动助手，再从菜单正常退出。若合盖行为仍然异常，可重启 macOS 清除临时开关。
- **本地数据**。助手只在 `~/Library/Caches/local.batterylid.app.*` 保存运行锁和一份最新状态，供诊断与异常恢复使用。应用不上传遥测数据。
