#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
label=com.aeroefb.sync
domain=gui/$(id -u)
plist="$HOME/Library/LaunchAgents/$label.plist"
worker="$HOME/Library/Application Support/AeroEFB/update.sh"
mkdir -p "$(dirname "$plist")" "$(dirname "$worker")"
install -m 700 "$root/tools/sync/update.sh" "$worker"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
plutil -create xml1 "$tmp"
plutil -insert Label -string "$label" "$tmp"
plutil -insert ProgramArguments -json '["/bin/sh"]' "$tmp"
plutil -insert ProgramArguments.1 -string "$worker" "$tmp"
plutil -insert ProgramArguments.2 -string "$root" "$tmp"
plutil -insert StartInterval -integer 60 "$tmp"
plutil -insert RunAtLoad -bool YES "$tmp"
plutil -lint "$tmp"
install -m 600 "$tmp" "$plist"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label"
fi
launchctl bootstrap "$domain" "$plist"
