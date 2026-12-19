#!/usr/bin/env bash
# 在 macOS 上一条命令出未签名 IPA
set -euo pipefail
cd "$(dirname "$0")"
command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
xcodegen generate
rm -rf build out
xcodebuild archive \
  -project RuoDianToolbox.xcodeproj -scheme RuoDianToolbox \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath build/RuoDianToolbox.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
APP="build/RuoDianToolbox.xcarchive/Products/Applications/RuoDianToolbox.app"
[ -d "$APP" ] || { echo "构建产物不存在：$APP"; exit 1; }
mkdir -p out/Payload
cp -R "$APP" out/Payload/
(cd out && zip -qry RuoDianToolbox-1.0.0-unsigned.ipa Payload)
echo "完成：out/RuoDianToolbox-1.0.0-unsigned.ipa"
