#!/bin/zsh
# Builds WinTab.app, puts it in ~/Applications, and starts it as a login agent
# (starts at login, restarts itself if it ever crashes; "Quit" in its menu stops it until next login).
set -e
cd "${0:A:h}"
LABEL=com.user.wintab
APP="$HOME/Applications/WinTab.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true

# Remove the older separate helper apps that WinTab now includes, if they are installed.
for OLD in com.user.desk-helper com.user.nova-autoswitch; do
  launchctl bootout "gui/$(id -u)/$OLD" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$OLD.plist"
done
rm -rf "$HOME/Applications/Desk Helper.app" "$HOME/.local/bin/desk-helper" "$HOME/.local/bin/nova-autoswitch"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "${PLIST:h}"
swiftc -O -swift-version 5 *.swift -o "$APP/Contents/MacOS/WinTab"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$LABEL</string>
  <key>CFBundleName</key><string>WinTab</string>
  <key>CFBundleDisplayName</key><string>WinTab</string>
  <key>CFBundleExecutable</key><string>WinTab</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleShortVersionString</key><string>2.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PL
# Sign with the fixed certificate from setup-signing.sh if you have it, so macOS keeps the
# permissions across rebuilds. Otherwise sign ad hoc (permissions must be re-granted per build).
if security find-certificate -c "WinTab Signing" >/dev/null 2>&1; then
  codesign --force --sign "WinTab Signing" "$APP"
else
  codesign --force --sign - "$APP"
  echo "Note: signed ad hoc. Run ./setup-signing.sh once to keep permissions across rebuilds."
fi

cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/WinTab</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/wintab.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/wintab.log</string>
</dict></plist>
PL

launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed and running. Log: ~/Library/Logs/wintab.log"
