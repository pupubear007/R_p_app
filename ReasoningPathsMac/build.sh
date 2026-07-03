#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SRC_DIR/build"
APP_NAME="Reasoning Paths"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
HTML_SOURCE="$ROOT/RP_Walk_parametric_v9.html"
VENDOR_DIR="$BUILD_DIR/vendor"
THREE_VERSION="0.160.0"
DMG_PATH="$BUILD_DIR/ReasoningPaths.dmg"

echo "==> Preparing vendor libraries (Three.js r$THREE_VERSION)..."
rm -rf "$VENDOR_DIR"
mkdir -p "$VENDOR_DIR"

THREE_TARBALL="$(mktemp -t three-pack.XXXXXX.tgz)"
npm pack "three@${THREE_VERSION}" --silent --pack-destination "$(dirname "$THREE_TARBALL")" >/dev/null
mv "$(dirname "$THREE_TARBALL")/three-${THREE_VERSION}.tgz" "$THREE_TARBALL"

tar -xzf "$THREE_TARBALL" -C "$VENDOR_DIR" package/build/three.module.js package/examples/jsm
mv "$VENDOR_DIR/package/build/three.module.js" "$VENDOR_DIR/three.module.js"
mv "$VENDOR_DIR/package/examples/jsm" "$VENDOR_DIR/addons"
rm -rf "$VENDOR_DIR/package" "$THREE_TARBALL"

echo "==> Building app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources/vendor/addons"

cp "$SRC_DIR/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp -R "$VENDOR_DIR/." "$APP_BUNDLE/Contents/Resources/vendor/"

# Serve as index.html and point import map at bundled Three.js (works offline).
sed \
  -e 's|"three": "https://unpkg.com/three@0.160.0/build/three.module.js"|"three": "/vendor/three.module.js"|' \
  -e 's|"three/addons/": "https://unpkg.com/three@0.160.0/examples/jsm/"|"three/addons/": "/vendor/addons/"|' \
  "$HTML_SOURCE" > "$APP_BUNDLE/Contents/Resources/index.html"

swiftc \
  -O \
  -parse-as-library \
  -o "$APP_BUNDLE/Contents/MacOS/ReasoningPaths" \
  "$SRC_DIR/ReasoningPathsApp.swift" \
  "$SRC_DIR/LocalWebServer.swift" \
  -framework AppKit \
  -framework WebKit \
  -framework UniformTypeIdentifiers

chmod +x "$APP_BUNDLE/Contents/MacOS/ReasoningPaths"

echo "==> Ad-hoc signing app..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Creating DMG..."
DMG_STAGE="$BUILD_DIR/dmg-stage"
rm -rf "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"

hdiutil create \
  -volname "Reasoning Paths" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

rm -rf "$DMG_STAGE"

echo ""
echo "Done."
echo "App:  $APP_BUNDLE"
echo "DMG:  $DMG_PATH"
echo ""
echo "Install: open \"$DMG_PATH\""
echo "Then drag Reasoning Paths into Applications."