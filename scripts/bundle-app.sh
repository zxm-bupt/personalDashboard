#!/usr/bin/env bash
# 把 SwiftPM 构建出的可执行文件组装成 .app，再打成 DMG。只能在 macOS 上运行（CI 用）。
#
#   scripts/bundle-app.sh [输出目录，默认 dist]
#
# 不用 .xcodeproj：SwiftPM 编译，这里补上 Info.plist、图标和签名。
# 没有 APPLE_SIGNING_IDENTITY 时做 ad-hoc 签名（arm64 上必须有签名才能运行）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/dist}"
APP_NAME="个人工作台"
EXECUTABLE="PersonalWorkbench"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/App/Info.plist")"

cd "$ROOT"
swift build -c release --arch arm64 --product "$EXECUTABLE"
BIN="$(swift build -c release --arch arm64 --show-bin-path)/$EXECUTABLE"

rm -rf "$OUT"
APP="$OUT/stage/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXECUTABLE"
cp App/Info.plist "$APP/Contents/Info.plist"
cp App/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

IDENTITY="${APPLE_SIGNING_IDENTITY:--}"
codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

ln -s /Applications "$OUT/stage/Applications"
DMG="$OUT/personal-workbench_${VERSION}_macos-arm64.dmg"
hdiutil create -volname "$APP_NAME" -srcfolder "$OUT/stage" -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$OUT/stage"
echo "$DMG"
