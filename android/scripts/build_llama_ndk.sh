#!/usr/bin/env bash
set -euo pipefail

# 在本地 Mac (已安装 Android NDK + CMake) 一键编译 llama.cpp Android API 33+ arm64-v8a 动态库。
# 产物位置：android/app/src/main/jniLibs/arm64-v8a/libllama.so 等
# 说明：llama.cpp 采用 MIT 协议，允许商用上架（需在 App「关于 / 开源许可」保留版权声明）。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ANDROID_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORK_DIR="${ANDROID_DIR}/build/llama_cpp_build"
SRC_DIR="${WORK_DIR}/llama.cpp"
OUT_DIR="${ANDROID_DIR}/app/src/main/jniLibs/arm64-v8a"
ANDROID_API="33"

NDK_HOME="${ANDROID_NDK_HOME:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/latest}"
if [ ! -d "${NDK_HOME}" ]; then
  NDK_PARENT="${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk"
  if [ -d "${NDK_PARENT}" ]; then
    NDK_HOME="$(ls -1d "${NDK_PARENT}"/* 2>/dev/null | sort -V | tail -n 1 || true)"
  fi
fi

if [ -z "${NDK_HOME}" ] || [ ! -f "${NDK_HOME}/build/cmake/android.toolchain.cmake" ]; then
  echo "错误: 未找到 Android NDK，请设置 ANDROID_NDK_HOME 后重试。" >&2
  exit 1
fi

for tool in git cmake; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "错误: 缺少 ${tool}，请先安装后重试。" >&2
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

BUILD_DIR="${WORK_DIR}/build-android-arm64-v8a"
rm -rf "${BUILD_DIR}"

echo "==> 使用 NDK ${NDK_HOME} 编译 arm64-v8a (android-${ANDROID_API})..."
cmake -S "${SRC_DIR}" -B "${BUILD_DIR}" \
  -DCMAKE_TOOLCHAIN_FILE="${NDK_HOME}/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a \
  -DANDROID_PLATFORM="android-${ANDROID_API}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=ON \
  -DGGML_OPENMP=OFF \
  -DLLAMA_BUILD_COMMON=OFF \
  -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_APP=OFF \
  -DLLAMA_BUILD_UI=OFF

cmake --build "${BUILD_DIR}" --config Release --target llama -j"$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

echo "==> 拷贝 .so 到 jniLibs/arm64-v8a..."
cp -f "${BUILD_DIR}/bin/lib"*.so "${OUT_DIR}/"

echo "==> 完成！动态库已输出到: ${OUT_DIR}"
