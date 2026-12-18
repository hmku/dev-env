#!/bin/bash
# Turn on auto-sync for this Mac (safe to re-run). Turn it off with: autosync/install.sh --uninstall
set -euo pipefail
label="com.hmku.git-autosync"
plist="$HOME/Library/LaunchAgents/$label.plist"
script="$(cd "$(dirname "$0")" && pwd)/autosync.sh"
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
if [[ "${1:-}" == "--uninstall" ]]; then rm -f "$plist"; echo "Auto-sync is off."; exit 0; fi
mkdir -p "$HOME/Library/LaunchAgents"
cat >"$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$script</string></array>
  <key>StartInterval</key><integer>1800</integer>
  <key>RunAtLoad</key><true/>
</dict></plist>
EOF
plutil -lint -s "$plist"
for _ in 1 2 3 4 5; do launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null && break; sleep 1; done
launchctl print "gui/$(id -u)/$label" >/dev/null
echo "Auto-sync is on: every 30 minutes. Log: ~/Library/Logs/git-autosync.log"
