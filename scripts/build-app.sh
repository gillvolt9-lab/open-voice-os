#!/bin/sh
# Builds build/Saybar.app, signed ad hoc for use on this Mac.
set -eu
cd "$(dirname "$0")/.."

swift build -c release
app=build/Saybar.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Saybar" "$app/Contents/MacOS/Saybar"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.saybar.Saybar</string>
  <key>CFBundleName</key><string>Saybar</string>
  <key>CFBundleExecutable</key><string>Saybar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Saybar listens only while you hold or lock a shortcut key.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Saybar turns your speech into text on this Mac.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Saybar adds the reminders you confirm.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Saybar reads your upcoming events when you ask.</string>
  <key>NSCalendarsWriteOnlyAccessUsageDescription</key><string>Saybar adds the events you confirm.</string>
  <key>NSAppleEventsUsageDescription</key><string>Saybar uses Mail, Messages, Notes, Music and Spotify when you ask.</string>
</dict></plist>
PLIST

codesign --force --sign - "$app"
echo "Built $app"
