#!/bin/bash
# 构建 dist/WindowMaster.app
set -euo pipefail
cd "$(dirname "$0")/.."

# CommandLineTools 的 SwiftPM 清单库有兼容问题,优先用完整 Xcode 工具链
if [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swift build -c release

APP="dist/WindowMaster.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/WindowMaster "$APP/Contents/MacOS/WindowMaster"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# 优先用名为 "WindowMaster Dev" 的自签名证书(见 README):签名稳定,
# 重新构建后辅助功能授权不会失效。没有证书时退回临时签名(每次重建需重新授权)。
SIGN_ID="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "WindowMaster Dev"; then
    SIGN_ID="WindowMaster Dev"
fi
codesign --force --sign "$SIGN_ID" "$APP"

echo "构建完成: $APP (签名: $SIGN_ID)"
