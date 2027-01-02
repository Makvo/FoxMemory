#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

EXPECTED_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' FoxMemory/Info.plist)"
EXPECTED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' FoxMemory/Info.plist)"

echo "==> 目标版本: ${EXPECTED_VER} (${EXPECTED_BUILD})"

# 删除旧的产物，防止编译失败时误打旧包
rm -rf build/Payload "build/FoxMemory-${EXPECTED_VER}.ipa" build/dd/Build/Products/Release-iphoneos/FoxMemory.app

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project FoxMemory.xcodeproj -scheme FoxMemory \
  -configuration Release -destination "generic/platform=iOS" \
  -derivedDataPath build/dd \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGNING_IDENTITY="" build

APP_PLIST="build/dd/Build/Products/Release-iphoneos/FoxMemory.app/Info.plist"
BUILT_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_PLIST}")"
BUILT_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${APP_PLIST}")"

if [[ "${BUILT_VER}" != "${EXPECTED_VER}" || "${BUILT_BUILD}" != "${EXPECTED_BUILD}" ]]; then
  echo "ERROR: 版本不一致！期望 ${EXPECTED_VER} (${EXPECTED_BUILD})，实际产物 ${BUILT_VER} (${BUILT_BUILD})" >&2
  exit 1
fi

mkdir -p build/Payload
cp -R build/dd/Build/Products/Release-iphoneos/FoxMemory.app build/Payload/
(cd build && zip -qry "FoxMemory-${EXPECTED_VER}.ipa" Payload)

echo "==> 打包成功: ios/build/FoxMemory-${EXPECTED_VER}.ipa (${BUILT_VER} / build ${BUILT_BUILD})"
