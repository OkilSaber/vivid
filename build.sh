#!/bin/zsh
# Compile Vivid.app (Apple silicon + Intel) et l'archive build/Vivid.zip pour les releases.
set -e
cd "$(dirname "$0")"
VERSION=$(cat VERSION)
APP=build/Vivid.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos14 main.swift Updater.swift -o build/obj/Vivid-$arch
done
lipo -create build/obj/Vivid-arm64 build/obj/Vivid-x86_64 -output "$APP/Contents/MacOS/Vivid"
rm -rf build/obj
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.vivid.menubar</string>
  <key>CFBundleName</key><string>Vivid</string>
  <key>CFBundleDisplayName</key><string>Vivid</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Vivid</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --deep --sign - "$APP"
ditto -c -k --keepParent "$APP" build/Vivid.zip
echo "Built $APP ($VERSION) et build/Vivid.zip"
