# FoxMemory iOS

仿 iMessage 风格的微信聊天记录本地查阅 App（iOS 18.0+，零第三方依赖，基于 SwiftUI + 原生 `SQLite3` + `AVKit` + `CryptoKit` + `ImageIO`）。

- **Bundle Identifier**: `com.ming.foxmemory`
- **Xcode 工程**: `ios/FoxMemory.xcodeproj`
- **当前版本**: `1.3.5`（构建号 `59`）

## 编译与打包未签名 `.ipa`

推荐使用项目自带的一键打包脚本：

```bash
cd ios
bash build_ipa.sh
```

也可以手动执行 `xcodebuild` 生成 `build/FoxMemory-1.3.5.ipa`：

```bash
cd ios
xcodebuild -project FoxMemory.xcodeproj -scheme FoxMemory \
  -configuration Release -destination "generic/platform=iOS" \
  -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGNING_IDENTITY="" build
rm -rf build/Payload build/FoxMemory-1.3.5.ipa && mkdir -p build/Payload
cp -R build/dd/Build/Products/Release-iphoneos/FoxMemory.app build/Payload/
cd build && zip -qry FoxMemory-1.3.5.ipa Payload && cd ..
```

也可以直接用 Xcode 打开 `ios/FoxMemory.xcodeproj`，在 `Signing & Capabilities` 中选择你的开发团队后真机运行。

## 导入聊天记录

将通过 **FoxMemory Studio**（`desktop/`）生成的以下文件/目录拖入 Finder → iPhone →「文件」→ **FoxMemory**：
- `foxmemory_indexed.db`（或加密后的 `.enc`）
- `media/`（及可选的 `media-extra/`、`avatars/`）

或在同一局域网下使用 **FoxMemory Studio** / Android 端的「Wi-Fi 局域网握手互传」直接同步。

> **注意**：`.wxgf`（WXAM/HEVC）图片需先在桌面端转换（仅适用于从 iPhone 或 iPad 备份中导出的聊天记录包）；客户端已按「主图 > 非 `.wxgf.` > 非 `thumb`」优先级自动选取高清原图。
