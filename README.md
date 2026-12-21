<img src="docs/icon.png" align="right" width="96" alt="">

# BatteryLid

Close your MacBook and let a build finish on battery power. No external display required.

**[Download BatteryLid v0.2.0](https://github.com/iker0248/BatteryLid/releases/download/v0.2.0/BatteryLid-0.2.0-universal.dmg)** · macOS 14+ · Apple silicon and Intel · [简体中文](README.zh-CN.md)

The first fix was `pmset disablesleep 1`. It worked a little too well. The Mac stayed awake with the lid shut, but once the job finished, **Sleep** in the Apple menu was disabled too.

BatteryLid only prevents idle sleep while the lid is closed and you're on battery. Open the lid and your usual timers take over. You can choose **Apple menu → Sleep** at any time.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/menu-dark.png">
  <img src="docs/menu.png" width="465" alt="The menu shows a 60 W display supplying 18.4 W to the Mac.">
</picture>

Charger unplugged but the Mac still says “Plugged in”? Check the USB-C cable to your display. In the example above, the display can supply up to 60 W and the Mac is drawing 18.4 W.

## Using BatteryLid

Open the DMG, drag BatteryLid to Applications, then open it from there. The app lives in the menu bar, so you won't see a window open. Add it to [Login Items](https://support.apple.com/guide/mac-help/mh15189/mac) if you want it to start automatically.

Click the menu bar icon to see how long the lid was shut and whether BatteryLid detected sleep.

**A moon means macOS controls sleep again.** One easy way to pause a job by accident is to plug in the charger after closing the lid. BatteryLid also lets the Mac sleep when the battery drops to 10% or the Mac gets too hot.

Put your Mac to sleep before carrying it in a bag.

> This build hasn't been notarized by Apple. If macOS blocks the first launch, see [Apple's guide](https://support.apple.com/guide/mac-help/mh40616/mac) or [build it yourself](docs/build.md).

[User guide and troubleshooting](docs/check.md) · [Releases](https://github.com/iker0248/BatteryLid/releases) · [MIT license](LICENSE)
