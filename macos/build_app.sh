#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

IOS_PLIST="../ios/FoxMemory/Info.plist"
EXPECTED_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${IOS_PLIST}")"
EXPECTED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${IOS_PLIST}")"

echo "==> 构建 FoxMemory macOS 原生端: ${EXPECTED_VER} (${EXPECTED_BUILD})"

# 自动选择可用的 DEVELOPER_DIR（优先 Xcode，回退 CommandLineTools）
if [[ -d "/Applications/Xcode.app/Contents/Developer" && -r "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
elif [[ -d "/Library/Developer/CommandLineTools" ]]; then
  export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
fi

# 构建 Release 二进制
swift build -c release --arch arm64

BIN_PATH=".build/arm64-apple-macosx/release/FoxMemory"
if [[ ! -f "${BIN_PATH}" ]]; then
  BIN_PATH=".build/release/FoxMemory"
fi

APP_DIR="build/FoxMemory.app"
rm -rf "${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"

cp "${BIN_PATH}" "${APP_DIR}/Contents/MacOS/FoxMemory"
chmod +x "${APP_DIR}/Contents/MacOS/FoxMemory"

# 复用与手机端同款的圆角 AppIcon.icns（优先使用预生成的 AppIcon.icns）
if [[ -f "AppIcon.icns" ]]; then
  cp "AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"
elif [[ -f "../ios/FoxMemory/Assets.xcassets/AppIcon.appiconset/AppIcon.png" ]]; then
  ICON_SRC="../ios/FoxMemory/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
  ICONSET="build/AppIcon.iconset"
  rm -rf "${ICONSET}"
  mkdir -p "${ICONSET}"
  sips -z 16 16     "${ICON_SRC}" --out "${ICONSET}/icon_16x16.png"      >/dev/null
  sips -z 32 32     "${ICON_SRC}" --out "${ICONSET}/icon_16x16@2x.png"   >/dev/null
  sips -z 32 32     "${ICON_SRC}" --out "${ICONSET}/icon_32x32.png"      >/dev/null
  sips -z 64 64     "${ICON_SRC}" --out "${ICONSET}/icon_32x32@2x.png"   >/dev/null
  sips -z 128 128   "${ICON_SRC}" --out "${ICONSET}/icon_128x128.png"    >/dev/null
  sips -z 256 256   "${ICON_SRC}" --out "${ICONSET}/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "${ICON_SRC}" --out "${ICONSET}/icon_256x256.png"    >/dev/null
  sips -z 512 512   "${ICON_SRC}" --out "${ICONSET}/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "${ICON_SRC}" --out "${ICONSET}/icon_512x512.png"    >/dev/null
  sips -z 1024 1024 "${ICON_SRC}" --out "${ICONSET}/icon_512x512@2x.png" >/dev/null
  iconutil -c icns "${ICONSET}" -o "${APP_DIR}/Contents/Resources/AppIcon.icns"
  rm -rf "${ICONSET}"
fi

cat > "${APP_DIR}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>FoxMemory</string>
    <key>CFBundleExecutable</key>
    <string>FoxMemory</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.ming.foxmemory.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>FoxMemory</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${EXPECTED_VER}</string>
    <key>CFBundleVersion</key>
    <string>${EXPECTED_BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>用于在局域网 Wi-Fi 下发现附近的 FoxMemory 设备（iOS / Android / 电脑端）并互传聊天记录包</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_foxmemory._tcp</string>
    </array>
</dict>
</plist>
EOF

# Ad-hoc 签名，避免 macOS 报损坏
codesign --force --deep --sign - "${APP_DIR}" >/dev/null 2>&1 || true

echo "==> 打包成功: macos/${APP_DIR} (${EXPECTED_VER} / build ${EXPECTED_BUILD})"
