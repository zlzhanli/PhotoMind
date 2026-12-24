#!/usr/bin/env bash
# Temporary unsigned/ad-hoc macOS DMG for GitHub Releases (not notarized).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DERIVED="$ROOT/build/DerivedData"
APP_SRC="$DERIVED/Build/Products/Release/PhotoMind-macOS.app"
STAGE="$ROOT/dist/dmg-root"
DMG_OUT="$ROOT/dist/PhotoMind-macOS-unsigned.dmg"

mkdir -p "$ROOT/dist" "$ROOT/build"

xcodebuild \
  -project PhotoMind.xcodeproj \
  -scheme PhotoMind-macOS \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  DEVELOPMENT_TEAM= \
  ONLY_ACTIVE_ARCH=NO \
  build

rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP_SRC" "$STAGE/PhotoMind.app"
codesign --force --deep --sign - --options runtime \
  --entitlements Apps/PhotoMind-macOS/PhotoMind-macOS.entitlements \
  --timestamp=none \
  "$STAGE/PhotoMind.app"

cat > "$STAGE/如何打开.txt" <<'EOF'
PhotoMind（临时未公证版）

系统要求：macOS 14 或更高。

第一次打开若提示「无法验证开发者」或「已损坏」：
1. 把 PhotoMind.app 拖到「应用程序」文件夹（或任意本地文件夹）
2. 按住 Control 键点击 PhotoMind.app → 选择「打开」→ 再点「打开」
3. 若仍被拦：打开「系统设置」→「隐私与安全性」→ 拉到下方点「仍要打开」

本包未做 Apple 公证，仅供临时试用。照片权限弹窗请选择允许。
EOF

ln -sf /Applications "$STAGE/Applications"
rm -f "$DMG_OUT"
hdiutil create -volname "PhotoMind" -srcfolder "$STAGE" -ov -format UDZO "$DMG_OUT"
ls -lh "$DMG_OUT"
echo "Ready: $DMG_OUT"
