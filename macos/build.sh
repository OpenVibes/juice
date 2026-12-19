#!/bin/bash
# Builds dist/Juice.app and dist/Juice-<version>.dmg.
#   ./build.sh            build the app and the DMG
#   ./build.sh app        build only the app
#   ./build.sh install    build, then copy the app to /Applications
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.2.0"
BUILD="2"
APP="dist/Juice.app"
DMG="dist/Juice-$VERSION.dmg"
MODE="${1:-all}"

echo "▸ compiling (release)"
if swift build -c release --arch arm64 --arch x86_64 2>/tmp/juice-build-universal.log; then
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Juice"
  echo "  universal binary (arm64 + x86_64)"
else
  echo "  universal build failed (see /tmp/juice-build-universal.log), building for this Mac only"
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/Juice"
fi

if [ ! -f ../brand/AppIcon.icns ]; then
  echo "▸ drawing the icon"
  swift ../brand/make-icon.swift
fi

echo "▸ assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Juice"
cp ../brand/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>Juice</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>com.openvibes.juice</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Juice</string>
  <key>CFBundleDisplayName</key><string>Juice</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <!-- a Juice server is plain HTTP on a private address; only this key, NSAllowsLocalNetworking would switch it off -->
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
  <key>NSHumanReadableCopyright</key><string>© OpenVibes. MIT licence.</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ signing (ad hoc)"
codesign --force --deep -s - "$APP"
codesign --verify --deep --strict "$APP" && echo "  signature ok"

if [ "$MODE" != "app" ]; then
  echo "▸ making $DMG"
  rm -f "$DMG"
  STAGE="$(mktemp -d)"
  cp -R "$APP" "$STAGE/Juice.app"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Juice" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  echo "  $(du -h "$DMG" | cut -f1)  $DMG"
fi

if [ "$MODE" = "install" ]; then
  echo "▸ installing to /Applications"
  rm -rf /Applications/Juice.app
  cp -R "$APP" /Applications/Juice.app
  echo "  installed"
fi
echo "✓ done"
