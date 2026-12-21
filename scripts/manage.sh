#!/bin/zsh -f
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "${0:A:h}/.."

fail() { print -u2 -r -- "$1"; exit 1; }
[[ "$EUID" != 0 && "$HOME" = /* && "$HOME" != / ]] || fail 'Run as your logged-in user without sudo.'

label=local.batterylid.app
domain="gui/$UID"
app="$HOME/Applications/BatteryLid.app"
binary="$app/Contents/MacOS/BatteryLid"
agent="$HOME/Library/LaunchAgents/$label.plist"
cache="$HOME/Library/Caches/$label"

loaded()  { launchctl print "$domain/$label" >/dev/null 2>&1; }
running() { pgrep -x -u "$UID" BatteryLid >/dev/null; }
value()   { plutil -extract "$2" raw "$1"; }

write_agent() {
    local out="$1"
    plutil -insert ProgramArguments.0 -string "$binary" -o "$out" scripts/launch-agent.plist
    # An extra argument makes BatteryLid exit with EX_USAGE at every login.
    [[ "$(value "$out" ProgramArguments)" == 1 && "$(value "$out" ProgramArguments.0)" == "$binary" ]] ||
        fail 'Invalid login item arguments.'
}

if [[ "${1:-}" == --test-agent ]]; then
    stage=$(mktemp -d)
    trap 'rm -rf "$stage"' EXIT
    write_agent "$stage/agent.plist"
    plutil -lint "$stage/agent.plist"
    exit 0
fi

# Fail closed if an unrelated item occupies either destination.
[[ ! -L "$app" && ! -L "$agent" ]] || fail 'Refusing to modify a symbolic link.'
if [[ -e "$app" ]]; then
    info="$app/Contents/Info.plist"
    [[ -d "$app" && -O "$app" && "$(value "$info" CFBundleIdentifier)" = "$label" &&
       "$(value "$info" CFBundleExecutable)" = BatteryLid ]] || fail "Unrecognized app at $app"
fi
if [[ -e "$agent" ]]; then
    [[ -f "$agent" && -O "$agent" && "$(value "$agent" Label)" = "$label" &&
       "$(value "$agent" ProgramArguments.0)" = "$binary" ]] || fail "Unrecognized launch agent at $agent"
fi

case "${1:-}" in
    install)
        if [[ -e "$app" || -e "$agent" ]] || loaded; then
            fail 'BatteryLid is already installed. Run make uninstall before installing a new version.'
        fi
        if running; then fail 'Quit the running copy of BatteryLid first.'; fi
        launchctl print "$domain" >/dev/null 2>&1 || fail 'Install from a logged-in macOS desktop session.'
        codesign --verify --strict build/BatteryLid.app
        mkdir -p "${app:h}" "${agent:h}"
        stage=$(mktemp -d "${app:h}/.BatteryLid.XXXXXXXX")
        trap 'rm -rf "$stage"' EXIT
        ditto build/BatteryLid.app "$stage/BatteryLid.app"
        write_agent "$stage/agent.plist"
        chmod 644 "$stage/agent.plist"
        plutil -lint "$stage/agent.plist"
        mv -n "$stage/BatteryLid.app" "$app"
        [[ ! -e "$stage/BatteryLid.app" ]] || fail "Couldn't install at $app"
        mv -n "$stage/agent.plist" "$agent"
        [[ ! -e "$stage/agent.plist" ]] || fail "Couldn't install at $agent"
        if ! launchctl bootstrap "$domain" "$agent"; then
            fail 'Could not start BatteryLid. Check Login Items in System Settings or run make uninstall.'
        fi
        print -r -- "Installed $app and requested launch at login."
        ;;
    uninstall)
        if loaded; then
            [[ -f "$agent" ]] || fail 'Cannot verify the loaded job without its launch agent file.'
            launchctl bootout "$domain/$label"
            # Let the app release the shared lid flag before removing any files.
            for i in {1..50}; do
                running || break
                sleep 0.1
            done
        fi
        if running; then fail 'Quit BatteryLid from its menu, then run make uninstall again.'; fi
        # A crash can leave the shared kernel flag active until restart. Keep
        # the matching recovery record in that case so the app can release it.
        if [[ -f "$cache.status.json" && "$(value "$cache.status.json" lidMaskRequested)" == true ]]; then
            boot=$(sysctl -n kern.boottime | awk -F '[=,]' '{gsub(/ /, "", $2); print $2}')
            previous=$(value "$cache.status.json" bootTime)
            if [[ -z "$boot" || "$boot" == "$previous" || "$previous" == 0 ]]; then
                fail 'Lid control may still be active. Reopen BatteryLid and quit normally, or restart macOS, then run make uninstall again.'
            fi
        fi
        rm -f "$agent" "$cache.status.json" "$cache.lock"
        rm -rf "$app"
        print -r -- 'BatteryLid and its launch agent are removed.'
        ;;
    *) fail 'Usage: scripts/manage.sh install|uninstall' ;;
esac
