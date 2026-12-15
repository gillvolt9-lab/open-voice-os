#!/bin/sh
# Builds build/Open Voice OS.app, signed ad hoc for use on this Mac.
set -eu
cd "$(dirname "$0")/.."

swift build -c release
app="build/Open Voice OS.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$(swift build -c release --show-bin-path)/OpenVoice" "$app/Contents/MacOS/OpenVoice"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.gillvolt9-lab.open-voice-os</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleName</key><string>Open Voice OS</string>
  <key>CFBundleExecutable</key><string>OpenVoice</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3.1</string>
  <key>CFBundleVersion</key><string>5</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Open Voice OS listens only while you hold or lock a shortcut key.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Open Voice OS turns your speech into text on this Mac.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Open Voice OS adds the reminders you confirm.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Open Voice OS reads your upcoming events when you ask.</string>
  <key>NSCalendarsWriteOnlyAccessUsageDescription</key><string>Open Voice OS adds the events you confirm.</string>
  <key>NSAppleEventsUsageDescription</key><string>Open Voice OS uses Mail, Messages, Notes, Music and Spotify when you ask.</string>
</dict></plist>
PLIST

codesign --force --sign - "$app"
echo "Built $app"
