#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="/Applications/ClipCast.app"

MODE="install"
VERSION="1.0.0"

if [[ "${1:-}" == "--release" ]]; then
  MODE="release"
  VERSION="${2:-1.0.0}"
  VERSION="${VERSION#v}"
elif [[ "${1:-}" == "--bundle-only" ]]; then
  MODE="bundle"
  VERSION="${2:-1.0.0}"
  VERSION="${VERSION#v}"
fi

SOURCES=(
  "$ROOT_DIR/Sources/Models.swift"
  "$ROOT_DIR/Sources/HotKeyManager.swift"
  "$ROOT_DIR/Sources/PasteHelper.swift"
  "$ROOT_DIR/Sources/ClipCellView.swift"
  "$ROOT_DIR/Sources/ClipboardPanelController.swift"
  "$ROOT_DIR/Sources/SpotlightChordMonitor.swift"
  "$ROOT_DIR/Sources/AppDelegate.swift"
  "$ROOT_DIR/Sources/main.swift"
)

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/ClipCast.app/Contents/MacOS" "$BUILD_DIR/ClipCast.app/Contents/Resources"

# Generate crisp app icon using CoreGraphics + iconutil
ICONSET="$BUILD_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
swift - <<'SWIFT' "$ICONSET"
import Cocoa

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, name) in sizes {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: s * 0.08, y: s * 0.08, width: s * 0.84, height: s * 0.84)
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    let grad = NSGradient(
        starting: NSColor(srgbRed: 0.14, green: 0.17, blue: 0.24, alpha: 1.0),
        ending: NSColor(srgbRed: 0.25, green: 0.34, blue: 0.56, alpha: 1.0)
    )!
    grad.draw(in: bgPath, angle: -55)

    let boardRect = NSRect(x: s * 0.28, y: s * 0.20, width: s * 0.44, height: s * 0.54)
    let boardPath = NSBezierPath(roundedRect: boardRect, xRadius: s * 0.06, yRadius: s * 0.06)
    NSColor.white.withAlphaComponent(0.92).setFill()
    boardPath.fill()

    let clipRect = NSRect(x: s * 0.39, y: s * 0.69, width: s * 0.22, height: s * 0.10)
    let clipPath = NSBezierPath(roundedRect: clipRect, xRadius: s * 0.035, yRadius: s * 0.035)
    NSColor(srgbRed: 0.98, green: 0.55, blue: 0.22, alpha: 1.0).setFill()
    clipPath.fill()

    NSColor(srgbRed: 0.22, green: 0.28, blue: 0.42, alpha: 0.75).setFill()
    for (i, w) in [0.28, 0.28, 0.18].enumerated() {
        let ly = s * (0.52 - CGFloat(i) * 0.10)
        let lineRect = NSRect(x: s * 0.36, y: ly, width: s * w, height: max(1.5, s * 0.042))
        NSBezierPath(roundedRect: lineRect, xRadius: s * 0.02, yRadius: s * 0.02).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    }
}
SWIFT

iconutil -c icns "$ICONSET" -o "$BUILD_DIR/ClipCast.app/Contents/Resources/AppIcon.icns"

compile_slice() {
  local arch="$1"
  local out="$2"
  swiftc \
    -O \
    -target "${arch}-apple-macosx12.0" \
    -framework Cocoa \
    -framework Carbon \
    -framework ApplicationServices \
    "${SOURCES[@]}" \
    -o "$out"
}

if [[ "$MODE" == "release" ]]; then
  compile_slice "x86_64" "$BUILD_DIR/ClipCast-x86_64"
  compile_slice "arm64" "$BUILD_DIR/ClipCast-arm64"
  lipo -create "$BUILD_DIR/ClipCast-x86_64" "$BUILD_DIR/ClipCast-arm64" \
    -output "$BUILD_DIR/ClipCast.app/Contents/MacOS/ClipCast"
else
  ARCH="$(uname -m)"
  if [[ "$ARCH" != "arm64" && "$ARCH" != "x86_64" ]]; then
    ARCH="x86_64"
  fi
  compile_slice "$ARCH" "$BUILD_DIR/ClipCast.app/Contents/MacOS/ClipCast"
fi

cp "$ROOT_DIR/Resources/Info.plist" "$BUILD_DIR/ClipCast.app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$BUILD_DIR/ClipCast.app/Contents/Info.plist"

SIGN_ID="${SIGNING_IDENTITY:--}"
codesign --force --deep --sign "$SIGN_ID" "$BUILD_DIR/ClipCast.app"
codesign --verify --deep --strict "$BUILD_DIR/ClipCast.app"

if [[ "$MODE" == "release" ]]; then
  rm -rf "$DIST_DIR"
  mkdir -p "$DIST_DIR"

  ZIP_NAME="ClipCast-${VERSION}-universal.zip"
  DMG_NAME="ClipCast-${VERSION}-universal.dmg"

  ditto -c -k --sequesterRsrc --keepParent "$BUILD_DIR/ClipCast.app" "$DIST_DIR/$ZIP_NAME"

  DMG_STAGING="$BUILD_DIR/dmg-staging"
  mkdir -p "$DMG_STAGING"
  ditto "$BUILD_DIR/ClipCast.app" "$DMG_STAGING/ClipCast.app"
  ln -s /Applications "$DMG_STAGING/Applications"
  hdiutil create -volname "ClipCast ${VERSION}" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DIST_DIR/$DMG_NAME"

  (
    cd "$DIST_DIR"
    shasum -a 256 "$ZIP_NAME" "$DMG_NAME" > SHA256SUMS.txt
  )

  echo "Release artifacts created in: $DIST_DIR"
  ls -lh "$DIST_DIR"
elif [[ "$MODE" == "bundle" ]]; then
  echo "Built bundle: $BUILD_DIR/ClipCast.app"
else
  pkill -x ClipCast >/dev/null 2>&1 || true
  rm -rf "$APP_BUNDLE"
  ditto "$BUILD_DIR/ClipCast.app" "$APP_BUNDLE"
  codesign --verify --deep --strict "$APP_BUNDLE"
  echo "Built and installed: $APP_BUNDLE"
fi
