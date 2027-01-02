#!/usr/bin/env bash
set -euo pipefail

# 在本地 Mac (已安装 Xcode + iPhoneOS SDK + CMake) 一键编译 llama.cpp iOS 18+ arm64 Metal XCFramework。
# 产物位置：ios/Frameworks/llama.xcframework
# 说明：llama.cpp 采用 MIT 协议，允许商用上架（需在 App「关于 / 开源许可」保留版权声明）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORK_DIR="${IOS_DIR}/build/llama_cpp_build"
SRC_DIR="${WORK_DIR}/llama.cpp"
OUT_DIR="${IOS_DIR}/Frameworks"
XCFRAMEWORK_PATH="${OUT_DIR}/llama.xcframework"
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
  echo "==> 克隆 llama.cpp 源码..."
  git clone --depth 1 https://github.com/ggml-org/llama.cpp.git "${SRC_DIR}"
else
  echo "==> 复用已有 llama.cpp 源码目录: ${SRC_DIR}"
fi

BUILD_IOS="${WORK_DIR}/build-ios-arm64"
rm -rf "${BUILD_IOS}" "${XCFRAMEWORK_PATH}"

echo "==> 编译 iOS ${MIN_IOS_VERSION}+ arm64 (Metal 加速)..."
cmake -S "${SRC_DIR}" -B "${BUILD_IOS}" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${MIN_IOS_VERSION}" \
  -DCMAKE_OSX_ARCHITECTURES="arm64" \
  -DGGML_METAL=ON \
  -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_OPENMP=OFF \
  -DBUILD_SHARED_LIBS=OFF \
  -DLLAMA_BUILD_COMMON=OFF \
  -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_APP=OFF \
  -DLLAMA_BUILD_UI=OFF

cmake --build "${BUILD_IOS}" --config Release --target llama -- -sdk iphoneos CODE_SIGNING_ALLOWED=NO

echo "==> 合并静态库并生成 llama.xcframework..."
MERGED_LIB="${BUILD_IOS}/libllama_merged.a"
libtool -static -o "${MERGED_LIB}" \
  "${BUILD_IOS}/src/Release-iphoneos/libllama.a" \
  "${BUILD_IOS}/ggml/src/Release-iphoneos/libggml.a" \
  "${BUILD_IOS}/ggml/src/Release-iphoneos/libggml-base.a" \
  "${BUILD_IOS}/ggml/src/Release-iphoneos/libggml-cpu.a" \
  "${BUILD_IOS}/ggml/src/ggml-metal/Release-iphoneos/libggml-metal.a" \
  "${BUILD_IOS}/ggml/src/ggml-blas/Release-iphoneos/libggml-blas.a"

HEADERS_DIR="${BUILD_IOS}/headers"
rm -rf "${HEADERS_DIR}"
mkdir -p "${HEADERS_DIR}"
cp "${SRC_DIR}/include/llama.h" "${HEADERS_DIR}/"
cp "${SRC_DIR}/ggml/include/"*.h "${HEADERS_DIR}/"

xcodebuild -create-xcframework \
  -library "${MERGED_LIB}" \
  -headers "${HEADERS_DIR}" \
  -output "${XCFRAMEWORK_PATH}"

echo "==> 完成！已生成: ${XCFRAMEWORK_PATH}"
echo "后续步骤: 在 Xcode 中将该 XCFramework 拖入 Frameworks, Libraries, and Embedded Content（Do Not Embed）。"
