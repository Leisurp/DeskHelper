#!/bin/zsh
# Stops WinTab, removes it, and makes sure the normal macOS Cmd+Tab is back on.
LABEL=com.user.wintab
APP="$HOME/Applications/WinTab.app"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
[[ -x "$APP/Contents/MacOS/WinTab" ]] && "$APP/Contents/MacOS/WinTab" --restore
rm -rf "$APP" "$HOME/Library/LaunchAgents/$LABEL.plist"
echo "Uninstalled. Normal Cmd+Tab restored."
