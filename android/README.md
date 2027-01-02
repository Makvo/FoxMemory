# FoxMemory Android

配合 **FoxMemory Studio** 与 **FoxMemory iOS** 使用的本地微信聊天记录归档查阅 App（Kotlin + Jetpack Compose，原生 SQLite）。

- **Application ID / Package**: `com.ming.foxmemory`
- **工程目录**: `android/`

## 构建

1. **Android Studio**：打开本仓库中的 `android/` 目录，等待 Gradle 同步完成后点击 **Build → Build Bundle(s) / APK(s) → Build APK(s)**。
2. **命令行**：
   ```bash
   cd android
   ./gradlew assembleDebug
   ```

## 数据目录

应用数据目录位于：
`Android/data/com.ming.foxmemory/files/`

支持通过 **FoxMemory Studio** 或 iOS 端的 **Wi-Fi 互传** 直接同步 `foxmemory_indexed.db` 与 `media/` 目录。
