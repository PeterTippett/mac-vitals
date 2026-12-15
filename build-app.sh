#!/bin/bash
# Builds "Mac Vitals.app" in ./build and, with --install, copies it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --product MacVitals
APP="build/Mac Vitals.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MacVitals "$APP/Contents/MacOS/MacVitals"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Mac Vitals</string>
  <key>CFBundleDisplayName</key><string>Mac Vitals</string>
  <key>CFBundleIdentifier</key><string>app.macvitals.MacVitals</string>
  <key>CFBundleExecutable</key><string>MacVitals</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc signature: enough to run on this Mac.
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Mac Vitals.app"
  cp -R "$APP" "$HOME/Applications/"
  echo "Installed to ~/Applications/Mac Vitals.app"
fi
