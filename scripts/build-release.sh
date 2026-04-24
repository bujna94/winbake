#!/usr/bin/env bash
#
# Build + sign a Release universal binary locally. Intended to mirror
# what .github/workflows/release.yml does so you can test releases
# without pushing a tag.
#
# Requires:
#   - Xcode installed
#   - XcodeGen on PATH (brew install xcodegen)
#   - A "Developer ID Application" cert in the login keychain
#   - DEVELOPMENT_TEAM set (or edited into project.yml)
#
# Usage:
#   ./scripts/build-release.sh
#   DEVELOPMENT_TEAM=ABCD123456 ./scripts/build-release.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."

: "${DEVELOPMENT_TEAM:=XXXXXXXXXX}"
if [ "$DEVELOPMENT_TEAM" = "XXXXXXXXXX" ]; then
  echo "warning: DEVELOPMENT_TEAM is unset; using placeholder" >&2
fi

BUILD_DIR="build"
ARCHIVE_PATH="$BUILD_DIR/Winbake.xcarchive"
EXPORT_PATH="$BUILD_DIR/Export"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

# Pull version from project.yml so the DMG filename tracks the release
# automatically — one source of truth (CFBundleShortVersionString).
VERSION=$(awk '/CFBundleShortVersionString:/ {gsub(/"/, "", $2); print $2; exit}' project.yml)
if [ -z "$VERSION" ]; then
  echo "error: couldn't parse CFBundleShortVersionString from project.yml" >&2
  exit 1
fi
echo "==> Version: $VERSION"

echo "==> Regenerating Winbake.xcodeproj"
xcodegen generate

echo "==> Archiving (universal)"
xcodebuild \
  -project Winbake.xcodeproj \
  -scheme Winbake \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH" \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  archive

echo "==> Exporting Developer ID app"
cat > "$BUILD_DIR/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$DEVELOPMENT_TEAM</string>
  <key>signingStyle</key><string>manual</string>
</dict></plist>
EOF

xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_PATH" \
  -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist"

APP_PATH="$EXPORT_PATH/Winbake.app"
echo "==> Built: $APP_PATH"

echo "==> Building .dmg"
DMG_PATH="$BUILD_DIR/Winbake-$VERSION.dmg"
rm -f "$DMG_PATH"

# create-dmg (brew install create-dmg) gives us the classic
# "drag Winbake into Applications" layout — far more obvious than
# a plain hdiutil image. Window is sized so both icons sit side by
# side without cropping on default-resolution displays.
if ! command -v create-dmg >/dev/null; then
  echo "error: create-dmg not installed. Run: brew install create-dmg" >&2
  exit 1
fi

create-dmg \
  --volname "Winbake $VERSION" \
  --window-pos 200 120 \
  --window-size 540 380 \
  --icon-size 100 \
  --icon "Winbake.app" 140 190 \
  --app-drop-link 400 190 \
  --no-internet-enable \
  --hdiutil-quiet \
  "$DMG_PATH" \
  "$APP_PATH"

codesign --sign "Developer ID Application" --timestamp "$DMG_PATH" || true

echo "==> Done. Next: run ./scripts/notarize.sh $DMG_PATH"
