#!/bin/zsh
# Stops DeskHelper, removes it, and makes sure the normal macOS Cmd+Tab is back on.
LABEL=com.user.deskhelper
APP="$HOME/Applications/DeskHelper.app"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
[[ -x "$APP/Contents/MacOS/DeskHelper" ]] && "$APP/Contents/MacOS/DeskHelper" --restore
rm -rf "$APP" "$HOME/Library/LaunchAgents/$LABEL.plist"
echo "Uninstalled. Normal Cmd+Tab restored."
