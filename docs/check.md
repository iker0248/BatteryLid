# Lid test and troubleshooting

[Home](../README.md) · [简体中文](check.zh-CN.md)

## Test a running job

With the battery above 10%, disconnect the charger and any USB-C devices that supply power. Click the laptop icon in the menu bar and look for **Ready for lid close**.

Run this command in Terminal to print the time every two seconds.

```sh
while true; do date; sleep 2; done
```

Leave the Mac on a ventilated desk, close the lid for 30 seconds, then reopen it. Press Control-C. A gap of about 30 seconds suggests the job paused. The menu shows the last closure and any sleep notification the app received. Check the actual timestamps as well.

Try **Apple menu → Sleep** separately when it is safe to interrupt your work. Closing the lid may leave the Mac unlocked. Press Control-Command-Q to lock it before walking away.

## Which cable is powering my Mac?

The menu shows the source the Mac selected. For example, “Display power · Right USB-C” points to the cable on the right. “Limit 60 W” is the negotiated maximum. “Input now 18.4 W” includes battery charging. Port position is shown only when macOS reports it.

BatteryLid infers display power when the USB-C port supplying power also carries a single, apparently direct video link. Some docks can look like a direct connection. When the source is unclear, the menu says USB-C or external power. Sleep decisions use the power state reported by macOS, independently of these labels and readings.

## When will the Mac sleep?

| Condition | What BatteryLid does |
| --- | --- |
| On battery, lid open | Prepares for lid closure. Allows idle sleep. |
| On battery, lid closed | Requests continued operation and prevents idle sleep. |
| Plugged in or paused | Leaves sleep behavior to macOS. |
| Battery at 10% or below, serious thermal pressure, or missing lid or power data | Releases its sleep controls. Other apps may still keep the Mac awake. |

**Pause for 30 minutes** shows a resume time. You can resume early. If the Mac is asleep at that time, BatteryLid waits until it wakes. **Pause automatic control** lasts until you resume or relaunch the app.

BatteryLid listens for power, lid, thermal and display changes. It normally checks once a minute as a fallback on external power or while paused. On battery with automatic control enabled, it keeps a three-second lid check. It samples ports and watts every three seconds only while the menu is open on external power.

The DMG installation starts manually unless you add BatteryLid to [Login Items](https://support.apple.com/guide/mac-help/mh15189/mac). To uninstall, quit the app, remove any login item you added, then move the app to the Trash. For a source installation, follow the [build guide](build.md).

## Troubleshooting and limitations

BatteryLid uses the [XNU lid switch](https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/RootDomainUserClient.cpp) (`kPMSetClamshellSleepState`) before closure. It holds a separate `PreventUserIdleSystemSleep` assertion only while the lid is closed on battery. The [system power service](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmconfigd/PMAssertions.c) shares the lid switch. Connecting power or displays while closed can interrupt a job. Future macOS releases may change this behavior.

- **Global sleep disabled?** Check `pmset -g` for `SleepDisabled 1`. BatteryLid stands down while this override is present. Undo the override using the tool that set it.
- **After a crash**, reopen BatteryLid and quit normally with the lid open. If the lid still behaves unexpectedly, restart macOS to clear the temporary switch.
- **Local data.** The app keeps a lock and one status snapshot under `~/Library/Caches/local.batterylid.app.*` for diagnostics and crash recovery. It sends no telemetry.
