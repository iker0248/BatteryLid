# Build BatteryLid from source

[Home](../README.md) · [简体中文](build.zh-CN.md)

Use a MacBook with macOS 14 or later and Apple's Command Line Tools. If the tools are missing, run `xcode-select --install` first. The build uses native system frameworks and local ad hoc signing.

```sh
git clone https://github.com/iker0248/BatteryLid.git
cd BatteryLid
make test check
make install
```

The installer runs as your user, places the app in `~/Applications`, and registers `~/Library/LaunchAgents/local.batterylid.app.plist` for automatic startup at login. It does not use sudo or change your power preferences.

To try it for one session, run `make` and `open build/BatteryLid.app` instead of installing. Quit that copy before installing. Use one lid-control app at a time.

To update, run `make uninstall`, `git pull --ff-only`, then `make install`. To remove the app and its login item, run `make uninstall` from this directory.

## Tests

`make test` checks the build, resources, script syntax, 7,416 simulated sleep decisions, pause and timer behavior, and 142 power input cases. `make check` reads the current hardware state and prints the planned behavior without applying it. These checks cannot confirm physical lid behavior. See the [lid test](check.md).

## Package a universal DMG

Run these commands from the main branch. The script builds the app from the specified tag for both Apple silicon and Intel. It creates a DMG and SHA-256 checksum under `build/`. The app is ad hoc signed and has no Apple notarization.

```sh
python3 -m venv build/venv
. build/venv/bin/activate
python -m pip install dmgbuild==1.6.5
scripts/dmg/build.sh v0.3.0
```
