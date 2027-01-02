# FoxMemory

一款**纯免费、本地离线**的跨平台聊天记录归档与查阅工具，支持 **iOS**、**Android**、**macOS 原生客户端** 与 **Desktop Studio**。所有聊天数据库、联系人、头像、表情包及媒体文件均保存在用户设备本地，不上传任何服务器。

- **开发者**：小宗Makvo
- **项目地址**：`https://github.com/Makvo/FoxMemory`
- **当前版本**：`v1.3.5 (59)`
- **支持平台**：iOS 18.0+ / Android 13 (API 33)+ / macOS 13+

## 核心特性

- **统一归档格式**：由 FoxMemory Studio 导出标准化的本地 SQLite 归档（`foxmemory.db` / `foxmemory_indexed.db`）、媒体目录 `media/`、`resource-report.jsonl` 与 `sync_manifest.json`，四端无缝读取。
- **macOS 微信 4.x 直连解密与导出**：Desktop Studio 支持自动检测 `xwechat_files` 账号目录、捕获数据库与图片 V2 密钥、校验并解密数据库与 `.dat` 图片，自动补全联系人头像与表情包，并将结果直出为 FoxMemory 归档。
- **原生聊天浏览体验**：支持会话列表搜索与排序、群聊发送者备注/昵称与头像显示、引用回复、图片/视频/文件/表情包原生预览、收藏夹及按日期快速查阅。
- **安全与隐私保护**：内置本地保险库加密（FMX1 / 加密数据库）、可选生物识别与密码锁；所有数据处理均在本地完成。
- **局域网无线互传**：支持桌面端与 iOS / Android 客户端通过 Wi-Fi 局域网安全同步归档（含 4 位 PIN 校验）。
- **可选本地离线 AI 与语音转文字**：基于内置 `llama.cpp` / `whisper.cpp` 原生框架，用户可按需加载兼容的 GGUF / GGML 开源模型，在设备端离线完成时间旅行记忆检索与语音转文字。
- **增量合并**：支持将后续新导出的归档按主键与消息去重合并进现有主归档，并在合并前自动备份原 `foxmemory.db`。

## 仓库结构

```text
FoxMemory/
├── desktop/                # FoxMemory Studio 桌面端（Python + Web UI + macOS/Windows 打包脚本）
│   ├── core/               # 数据源发现、解密导出、图片处理、远程头像/表情补全、索引与增量合并
│   ├── web/                # Studio 图形界面
│   └── packaging/          # macOS .app / Windows 打包脚本
├── ios/                    # iOS 原生客户端（SwiftUI，iOS 18.0+）
│   ├── FoxMemory/          # 源码与 Assets.xcassets
│   ├── Frameworks/         # llama.xcframework / whisper.xcframework
│   └── build_ipa.sh        # 一键构建脚本
├── macos/                  # macOS 原生客户端（SwiftUI，macOS 13+）
├── android/                # Android 原生客户端（Kotlin + Jetpack Compose，API 33+）
│   └── app/src/main/       # 源码、JNI 桥接（llama / whisper）与 arm64-v8a 动态库
└── scripts/                # 辅助与演示资源脚本
```

## 快速构建与部署

### 桌面端（FoxMemory Studio）

打包 macOS 原生 `.app`：
```bash
bash desktop/packaging/build_mac_app.sh
```
> 若需使用 macOS 微信 4.x 数据库解密导出，请先安装：`brew install sqlcipher zstd`。如需转换 `.wxgf` 私有图片，请安装：`brew install ffmpeg`。

### macOS 原生客户端

```bash
cd macos
swift build -c release
```

### iOS 端

详见 `ios/README_DEPLOY.md`。一键构建未签名 `.ipa`：
```bash
bash ios/build_ipa.sh
```

### Android 端

详见 `android/README.md`。命令行构建 Debug APK：
```bash
cd android
./gradlew assembleDebug
```
产物输出至 `android/app/build/outputs/apk/debug/app-debug.apk`。

> **提示**：请勿将仓库放在开启了 iCloud Drive 同步的 `Documents/` 目录下，以免同步冲突文件导致 Android 构建失败。

## 隐私与安全声明

本仓库**不包含**任何个人聊天记录、联系人信息、媒体文件、收款密钥或本地隐私路径。所有本地数据均由用户自行管理。

## 赞助开发者

FoxMemory 为纯免费开源项目。如果这个工具对你有帮助，欢迎在手机端 App 的 **「设置 → 赞助开发者」** 页面请开发者喝一杯咖啡。

## 开源致谢与许可声明

FoxMemory 在构建过程中使用或按需调用了以下开源项目与系统组件，谨向原作者及开源社区致以诚挚感谢。所有组件均遵循其各自的开源协议：

| 项目 / 组件 | 许可证 | 用途与集成方式 |
| --- | --- | --- |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) / ggml | MIT License | 端侧离线 GGUF 模型推理（iOS `llama.xcframework` / Android `libllama.so`, `libggml*.so`） |
| [whisper.cpp](https://github.com/ggml-org/whisper.cpp) | MIT License | 端侧离线语音转文字（iOS `whisper.xcframework` / Android `libwhisper.so`） |
| [AndroidX / Jetpack Compose](https://developer.android.com/jetpack) | Apache License 2.0 | Android 端 UI 与架构组件 |
| [kotlinx.coroutines](https://github.com/Kotlin/kotlinx.coroutines) | Apache License 2.0 | Android 端异步协程支持 |
| [SQLite](https://www.sqlite.org/) | Public Domain | 四端本地归档数据库存储与查询 |
| [SQLCipher](https://github.com/sqlcipher/sqlcipher) | BSD-style License | 桌面端按需外部调用（不内置二进制），用于解密本地数据库 |
| [zstd](https://github.com/facebook/zstd) | BSD License | 桌面端按需外部调用（不内置二进制），用于解压消息体 |
| [FFmpeg](https://ffmpeg.org/) | LGPL / GPL | 桌面端按需外部调用（不内置二进制），用于 `.wxgf` 媒体转码 |
| [OpenSSL](https://www.openssl.org/) / LibreSSL | Apache 2.0 / BSD | 桌面端调用系统命令完成 AES-128-ECB 图片解密 |
| [Qwen](https://huggingface.co/Qwen) / [Gemma 4](https://huggingface.co/google) | Apache License 2.0 | 可选外部下载模型（本仓库不内置权重文件） |

以及 Apple SwiftUI / UIKit / AppKit / CryptoKit / AVFoundation 与 Python 标准库。

FoxMemory 自身源码不包含第三方聊天导出工具代码。用户在 App 内通过「设置 → 关于 → 开源许可与版权声明」亦可查看完整版权声明摘要。
