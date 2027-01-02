#!/usr/bin/env bash
set -euo pipefail

# 在本地 Mac (已安装 Xcode + iPhoneOS SDK + CMake) 一键编译 whisper.cpp iOS 18+ arm64 XCFramework。
# 产物位置：ios/Frameworks/whisper.xcframework
# 重要：本工程已集成包含 ggml 的 llama.xcframework，因此 whisper.xcframework 仅打包 libwhisper.a 与 whisper.h，
#       复用 llama.xcframework 中的 ggml 符号，避免重复符号链接冲突。
# 说明：whisper.cpp 采用 MIT 协议，允许商用上架（需在 App「关于 / 开源许可」保留版权声明）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORK_DIR="${IOS_DIR}/build/whisper_cpp_build"
SRC_DIR="${WORK_DIR}/whisper.cpp"
OUT_DIR="${IOS_DIR}/Frameworks"
XCFRAMEWORK_PATH="${OUT_DIR}/whisper.xcframework"
MIN_IOS_VERSION="18.0"

echo "==> 检查依赖工具 (git, cmake, xcodebuild)..."
for tool in git cmake xcodebuild; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "错误: 缺少 ${tool}，请先安装后重试 (brew install cmake)" >&2
    exit 1
  fi
done

mkdir -p "${WORK_DIR}" "${OUT_DIR}"

if [ ! -d "${SRC_DIR}/.git" ]; then
  echo "==> 克隆 whisper.cpp 源码..."
  git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git "${SRC_DIR}"
else
  echo "==> 复用已有 whisper.cpp 源码目录: ${SRC_DIR}"
fi

BUILD_IOS="${WORK_DIR}/build-ios-arm64"
rm -rf "${BUILD_IOS}" "${XCFRAMEWORK_PATH}"

echo "==> 编译 whisper.cpp iOS ${MIN_IOS_VERSION}+ arm64..."
cmake -S "${SRC_DIR}" -B "${BUILD_IOS}" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${MIN_IOS_VERSION}" \
  -DCMAKE_OSX_ARCHITECTURES="arm64" \
  -DGGML_METAL=ON \
  -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_OPENMP=OFF \
  -DBUILD_SHARED_LIBS=OFF \
  -DWHISPER_BUILD_TESTS=OFF \
  -DWHISPER_BUILD_EXAMPLES=OFF \
  -DWHISPER_BUILD_SERVER=OFF

cmake --build "${BUILD_IOS}" --config Release --target whisper -- -sdk iphoneos CODE_SIGNING_ALLOWED=NO

WHISPER_LIB="${BUILD_IOS}/src/Release-iphoneos/libwhisper.a"
if [ ! -f "${WHISPER_LIB}" ]; then
  echo "错误: 未找到产物 ${WHISPER_LIB}" >&2
  exit 1
fi

HEADERS_DIR="${BUILD_IOS}/headers"
rm -rf "${HEADERS_DIR}"
mkdir -p "${HEADERS_DIR}"
cp "${SRC_DIR}/include/whisper.h" "${HEADERS_DIR}/"

xcodebuild -create-xcframework \
  -library "${WHISPER_LIB}" \
  -headers "${HEADERS_DIR}" \
  -output "${XCFRAMEWORK_PATH}"

echo "==> 完成！已生成: ${XCFRAMEWORK_PATH}"
echo "后续步骤: 在 Xcode 中将该 XCFramework 拖入 Frameworks, Libraries, and Embedded Content（Do Not Embed），"
echo "         并在 Build Settings -> Header Search Paths 添加 \$(PROJECT_DIR)/Frameworks/whisper.xcframework/ios-arm64/Headers。"
