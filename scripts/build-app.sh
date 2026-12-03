#!/usr/bin/env bash
# Builds Ping.app into ./build. Works with just the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."

# Flags: --zip  also write build/Ping-macos.zip (+ .sha256) for a GitHub release.
# Env:   VERSION=1.2.3   UNIVERSAL=1 (arm64 + x86_64 slices, merged with lipo; used by CI)
ZIP=0
for arg in "$@"; do
  case "$arg" in
    --zip) ZIP=1 ;;
    *) echo "unknown flag: $arg" >&2; exit 1 ;;
  esac
done

CONFIG="${CONFIG:-release}"
APP="build/Ping.app"
VERSION="${VERSION:-0.1.0}"

if [ "${UNIVERSAL:-0}" = 1 ]; then
  # One arch per build, then lipo: a single multi-arch `swift build` goes through
  # xcbuild, which can't resolve SwiftTerm's build plugin.
  SLICES=()
  for arch in arm64 x86_64; do
    echo "› swift build -c $CONFIG --arch $arch"
    swift build -c "$CONFIG" --arch "$arch"
    SLICES+=("$(swift build -c "$CONFIG" --arch "$arch" --show-bin-path)/Ping")
  done
  mkdir -p build
  BIN="build/Ping-universal"
  lipo -create "${SLICES[@]}" -output "$BIN"
else
  echo "› swift build -c $CONFIG"
  swift build -c "$CONFIG"
  BIN="$(swift build -c "$CONFIG" --show-bin-path)/Ping"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Ping"

echo "› rendering icons"
# Every Icons/*.png is a choice in Settings › App Icon; DEFAULT_ICON is the one the bundle ships with.
DEFAULT_ICON="green-cat"
ICONSETS="build/iconsets"
rm -rf "$ICONSETS"
# Compiled with the app's IconTile so build-time and uploaded icons are cut the same way.
swiftc -O -parse-as-library Sources/Ping/IconTile.swift scripts/make-icon.swift -o build/make-icon
build/make-icon Icons "$ICONSETS"
iconutil -c icns "$ICONSETS/$DEFAULT_ICON.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Resources/AppIcons"
for set in "$ICONSETS"/*.iconset; do
  cp "$set/icon_512x512@2x.png" "$APP/Contents/Resources/AppIcons/$(basename "$set" .iconset).png"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Ping</string>
  <key>CFBundleDisplayName</key><string>Ping</string>
  <key>CFBundleIdentifier</key><string>app.ping.client</string>
  <key>CFBundleExecutable</key><string>Ping</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>PingDefaultIcon</key><string>$DEFAULT_ICON</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Ping Request</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>CFBundleTypeExtensions</key><array><string>yml</string><string>yaml</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Folder</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.folder</string></array>
    </dict>
  </array>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP" >/dev/null
echo "✓ built $APP ($VERSION)"

if [ "$ZIP" = 1 ]; then
  rm -f build/Ping-macos.zip build/Ping-macos.zip.sha256
  ditto -c -k --sequesterRsrc --keepParent "$APP" build/Ping-macos.zip
  (cd build && shasum -a 256 Ping-macos.zip > Ping-macos.zip.sha256)
  echo "✓ build/Ping-macos.zip"
fi
echo "  open it:      open $APP"
echo "  install it:   cp -R $APP /Applications/"
