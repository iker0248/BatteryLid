# 从源码构建 BatteryLid

[返回首页](../README.zh-CN.md) · [English](build.md)

需要一台运行 macOS 14 或更高版本的 MacBook，以及 Apple 命令行工具。若尚未安装工具，先执行 `xcode-select --install`。构建只使用系统框架，在本机完成临时签名。

```sh
git clone https://github.com/iker0248/BatteryLid.git
cd BatteryLid
make test check
make install
```

安装程序将应用放到 `~/Applications`，并通过 `~/Library/LaunchAgents/local.batterylid.app.plist` 设置登录时启动。全程无需管理员权限，也不会修改系统电源偏好设置。

只想试用一次，可以跳过安装，执行 `make` 和 `open build/BatteryLid.app`。正式安装前请先退出试用的副本。避免同时运行多个合盖控制工具。

更新时，依次运行 `make uninstall`、`git pull --ff-only` 和 `make install`。要移除源码安装的应用和登录启动项，在项目目录执行 `make uninstall`。

## 测试

`make test` 检查构建、资源、脚本语法和 7,416 组合盖策略输入，验证暂停和定时检查逻辑，并对供电识别做 142 项检查。`make check` 只读当前硬件状态，打印计划采取的行为。两项检查都无法代替真实合盖测试。参阅[合盖实测](check.zh-CN.md)。

## 构建通用 DMG

在仓库的 `main` 分支上运行以下命令。打包脚本从指定标签读取应用源码，生成包含 Apple 芯片和 Intel 两种架构的临时签名应用、DMG 及 SHA-256 校验文件。输出位于 `build/`，未经过 Apple 公证。

```sh
python3 -m venv build/venv
. build/venv/bin/activate
python -m pip install dmgbuild==1.6.5
scripts/dmg/build.sh v0.3.0
```
