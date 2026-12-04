#!/bin/zsh
# Builds DeskHelper.app, puts it in ~/Applications, and starts it as a login agent
# (starts at login, restarts itself if it ever crashes; "Quit" in its panel stops it until next login).
set -e
cd "${0:A:h}"
LABEL=com.user.deskhelper
APP="$HOME/Applications/DeskHelper.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true

# Remove the older apps that DeskHelper replaces, if they are installed
# (WinTab is DeskHelper's old name; Desk Helper and nova-autoswitch were merged into it).
for OLD in com.user.wintab com.user.desk-helper com.user.nova-autoswitch; do
  launchctl bootout "gui/$(id -u)/$OLD" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$OLD.plist"
done
rm -rf "$HOME/Applications/WinTab.app" "$HOME/Applications/Desk Helper.app" "$HOME/.local/bin/desk-helper" "$HOME/.local/bin/nova-autoswitch"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "${PLIST:h}"
swiftc -O -swift-version 5 -import-objc-header bridge.h *.swift -o "$APP/Contents/MacOS/DeskHelper"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$LABEL</string>
  <key>CFBundleName</key><string>DeskHelper</string>
  <key>CFBundleDisplayName</key><string>DeskHelper</string>
  <key>CFBundleExecutable</key><string>DeskHelper</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PL
# Sign with the fixed certificate from setup-signing.sh if you have it, so macOS keeps the
# permissions across rebuilds. Otherwise sign ad hoc (permissions must be re-granted per build).
# A certificate made when the app was still called WinTab works too.
SIGNED=""
for CERT in "DeskHelper Signing" "WinTab Signing"; do
  if security find-certificate -c "$CERT" >/dev/null 2>&1; then
    codesign --force --sign "$CERT" "$APP" && SIGNED=1 && break
  fi
done
if [[ -z "$SIGNED" ]]; then
  codesign --force --sign - "$APP"
  echo "Note: signed ad hoc. Run ./setup-signing.sh once to keep permissions across rebuilds."
fi

cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/DeskHelper</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/deskhelper.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/deskhelper.log</string>
</dict></plist>
PL

launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed and running. Log: ~/Library/Logs/deskhelper.log"
