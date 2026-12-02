#!/bin/zsh
# Builds DesktopNames.app into ~/Applications.
# Signs with the certificate below if it's in your keychain, so macOS sees every build as the same
# app and the Accessibility permission carries over. Without it, signs ad hoc (see README.md).
set -e
IDENTITY="DesktopNames Local Signing"
cd "${0:A:h}"
APP=~/Applications/DesktopNames.app
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.desktopnames</string>
  <key>CFBundleName</key><string>DesktopNames</string>
  <key>CFBundleExecutable</key><string>DesktopNames</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
pkill -x DesktopNames || true
swiftc -O main.swift -o "$APP/Contents/MacOS/DesktopNames"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
  # The old permission belongs to the previous build; clear it so macOS asks again.
  tccutil reset Accessibility local.desktopnames >/dev/null 2>&1 || true
  echo "No signing certificate: switch DesktopNames on in Accessibility again after each build."
fi
open "$APP"
echo "Built $APP"
