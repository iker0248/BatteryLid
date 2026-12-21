# BatteryLid

[简体中文](README.zh-CN.md) · macOS 14+ · [MIT](LICENSE)

Keep a build, download, or local job running when you close your MacBook on battery power. BatteryLid lives in the menu bar and leaves **Apple menu → Sleep** available. Open the lid again and your existing idle sleep settings apply.

**Experimental.** BatteryLid uses a low-level macOS interface. Test it on your Mac before relying on it for a long job. Keep the Mac on a ventilated surface and [put it to sleep](https://support.apple.com/guide/mac-help/mh10330/mac) before putting it in a bag. Closing the lid with BatteryLid active does not guarantee that the screen locks.

| Condition | What BatteryLid does |
| --- | --- |
| On battery, lid open | Prepares for lid closure. Allows idle sleep. |
| On battery, lid closed | Requests continued operation and prevents idle sleep. |
| Plugged in or paused | Leaves sleep behavior to macOS. |
| Battery at 10% or below, serious thermal pressure, or missing lid or power data | Releases its sleep controls. Other apps may still keep the Mac awake. |

## Install from source

Use a MacBook with macOS 14 or later and Apple's Command Line Tools. If the tools are missing, run `xcode-select --install` first. The build uses native system frameworks and local ad hoc signing.

```sh
git clone https://github.com/iker0248/BatteryLid.git
cd BatteryLid
make test check
make install
```

The installer runs as your user, places the app in `~/Applications`, and registers `~/Library/LaunchAgents/local.batterylid.app.plist` for automatic startup at login. It does not use sudo or change your power preferences.

To try it for one session, run `make` and `open build/BatteryLid.app` instead of installing. Quit that copy before installing. Use one lid-control app at a time.

## Check your Mac

1. Unplug the charger with the lid open and the battery above 10%. Check for **Ready for lid close** in the laptop menu bar icon.
2. Start a disposable job, such as `while true; do date; sleep 2; done`. Close the lid for 30 seconds on a desk, then reopen it. Stop the job with Control-C.
3. Check the timestamps for a gap and the BatteryLid menu for its last closure report. A continuous series of timestamps is stronger evidence than the menu alone. Try **Apple menu → Sleep** separately when it is safe to interrupt your work.

Use **Pause automatic control** to let macOS handle the lid. **Quit BatteryLid** ends this session. An installed copy starts again at the next login. To update, run `make uninstall`, `git pull --ff-only`, then `make install`. To remove the app and its login item, run `make uninstall` from this directory.

## How it works and where it can fail

BatteryLid uses the [XNU lid switch](https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/RootDomainUserClient.cpp) (`kPMSetClamshellSleepState`) before closure. It holds a separate `PreventUserIdleSystemSleep` assertion only while the lid is closed on battery. The [system power service](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmconfigd/PMAssertions.c) shares the lid switch. Connecting power or displays while closed can interrupt a job. Future macOS releases may change this behavior.

- **Global sleep disabled?** Check `pmset -g` for `SleepDisabled 1`. BatteryLid stands down while this override is present. Undo the override using the tool that set it.
- **After a crash**, reopen BatteryLid and quit normally with the lid open. If the lid still behaves unexpectedly, restart macOS to clear the temporary switch.
- **Local data.** The app keeps a lock and one status snapshot under `~/Library/Caches/local.batterylid.app.*` for diagnostics and crash recovery. It sends no telemetry.
- **Test coverage.** `make test` checks the build, resources, script syntax, and 7,416 simulated policy inputs. `make check` reads the current hardware state and prints the planned behavior without applying it. These checks cannot confirm physical lid behavior.
