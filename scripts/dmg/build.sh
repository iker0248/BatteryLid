#!/bin/zsh -f
# Requires Apple's Command Line Tools and dmgbuild 1.6.5 on PATH.
# Usage: scripts/dmg/build.sh [tag]   (defaults to the current checkout)
set -eu
set -o pipefail
cd "${0:A:h}/../.."
root=$PWD
tool=$(command -v dmgbuild) || { echo "Install dmgbuild 1.6.5 in a virtual environment first." >&2; exit 1; }
tool="${tool:a}"
mkdir -p build
tmp=$(mktemp -d "$root/build/dmg.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
if [[ $# == 1 ]]; then
    mkdir -p "$tmp/src"
    git archive --format=tar "refs/tags/$1" | tar -xf - -C "$tmp/src"
    src="$tmp/src"
else
    src="$root"
fi
version=$(plutil -extract CFBundleShortVersionString raw "$src/Resources/Info.plist")
[[ "$version" == <->.<->.<-> ]] || { echo 'Unexpected version string.' >&2; exit 1; }
name="BatteryLid-$version-universal.dmg"
cd "$tmp"
xcrun clang -fobjc-arc -O2 -framework AppKit "$root/scripts/dmg/art.m" -o render
./render
iconutil -c icns BatteryLid.iconset

bundle=BatteryLid.app/Contents
exe="$bundle/MacOS/BatteryLid"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
sources=("$src/Sources/BatteryLid.m")
# Earlier releases used just BatteryLid.m.
if [[ -f "$src/Sources/PowerInput.m" ]]; then sources+=("$src/Sources/PowerInput.m"); fi
if [[ -f "$src/Sources/MenuHeader.m" ]]; then sources+=("$src/Sources/MenuHeader.m"); fi
xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fobjc-arc -O2 -Wall \
    "${sources[@]}" -framework Cocoa -framework IOKit -framework CoreGraphics -o "$exe"
archs=" $(lipo -archs "$exe") "
[[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]] || exit 1
cp "$src/Resources/Info.plist" "$bundle/Info.plist"
plutil -insert CFBundleIconFile -string BatteryLid.icns "$bundle/Info.plist"
cp -R "$src"/Resources/*.lproj "$bundle/Resources/"
cp BatteryLid.icns "$src/LICENSE" "$bundle/Resources/"
codesign --force --sign - BatteryLid.app
codesign --verify --strict --all-architectures BatteryLid.app
"$exe" --self-test
"$tool" --detach-retries 8 -s "$root/scripts/dmg/layout.py" BatteryLid "$tmp/$name"
hdiutil verify "$tmp/$name"
shasum -a 256 "$name" > "$name.sha256"
mv "$name" "$name.sha256" "$root/build/"
echo "Created build/$name and its SHA-256 checksum."
