"""Finder layout for dmgbuild, run from the packaging directory."""

format = "UDZO"
filesystem = "HFS+"
size = "20M"
files = ["BatteryLid.app"]
symlinks = {"Applications": "/Applications"}
icon = "BatteryLid.icns"
background = "Installer.png"
window_rect = ((160, 150), (620, 370))
icon_size = 112
text_size = 13
icon_locations = {"BatteryLid.app": (158, 224), "Applications": (462, 224)}
