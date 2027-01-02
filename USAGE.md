# FoxMemory 使用指南（USAGE）

开发者：**小宗Makvo**

本指南介绍如何通过 **FoxMemory Studio** 导出聊天记录归档，并在 **iOS / Android / macOS** 客户端中导入、查阅与维护。

## 整体流程

```text
第一步：在 FoxMemory Studio 解密并导出标准归档（foxmemory.db + foxmemory_indexed.db + media/）
  ↓
第二步：通过 Wi-Fi 局域网互传或数据线将归档导入手机 / 电脑客户端
  ↓
第三步：在 FoxMemory 中浏览会话、搜索消息、查看图片/视频/表情与文件
```

## 第一步：使用 FoxMemory Studio 导出归档

1. 打开 **FoxMemory Studio**（macOS 端可在 `desktop/dist/FoxMemory Studio.app` 找到）。
2. **环境与密钥准备**：
   - 先打开微信但保持未登录状态，点击「检测环境与账号」。
   - 点击捕获数据库密钥并按提示输入 Mac 密码，扫码登录微信后在聊天窗口点开 1～2 张图片以获取/校验图片 V2 密钥。
   - 若自动获取的图片密钥提示「未找到本地样本校验」，可在导出前核对 `image_key` 与 `image_xor`（十六进制，如 `0x9a`）。
3. **导出 FoxMemory 归档**：
   - 选择导出目录，在第二步点击 **「解密并直出 SQL 归档」**。
   - Studio 会自动解密消息数据库与 `.dat` 图片、复制视频与文件、补全联系人头像与表情包，并生成索引库与清单文件。

导出完成后，输出目录结构如下：

```text
Export/
├── foxmemory.db             # 聊天记录主数据库
├── foxmemory_indexed.db     # 预建媒体与会话索引库（客户端优先读取）
├── resource-report.jsonl    # 媒体与表情资源索引报告
├── sync_manifest.json       # 导出统计与版本清单
└── media/
    ├── _avatars/            # 联系人与群聊头像
    ├── _emojis/             # 表情包缓存
    ├── <chat_md5>/image/    # 解密后的聊天图片
    ├── video/               # 聊天视频
    └── file/                # 聊天文件
```

> 导出结束后可留意进度提示或 `sync_manifest.json` 中的 `media_stats` 字段：如出现 `images_failed_bad_key > 0`，说明图片密钥与当前 `.dat` 文件不匹配，重新获取并校验密钥后再次导出即可。

## 第二步：将归档导入到手机

### 方式 A：Wi-Fi 局域网互传（推荐）

1. 确保手机与电脑处于同一 Wi-Fi 网络。
2. 在手机端打开 **FoxMemory → 设置 → 聊天记录管理**，开启局域网无线接收并记下 4 位 PIN 码。
3. 在 **FoxMemory Studio** 中选择导出目录并输入 PIN，按提示传输即可。

### 方式 B：数据线拷贝

- **iPhone**：连接 Mac 访达（或 Windows Apple 设备 / iTunes），打开 iPhone 的「文件」共享，将导出目录内的 `foxmemory_indexed.db`、`foxmemory.db`、`resource-report.jsonl`、`sync_manifest.json` 与 `media/` 拷入 **FoxMemory** 应用根目录。
- **Android**：将导出目录拷入手机内部存储后，在 App 内选择导入或通过文件管理器放置到应用数据目录。

## 第三步：在客户端查阅

- **iOS / Android**：打开 FoxMemory 后自动加载 `foxmemory_indexed.db`（或加密后的 `.enc`），即可查看所有会话、图片、视频、文件、表情包及群聊昵称/头像。
- **macOS 原生客户端**：直接打开导出目录即可浏览与搜索。

## 后续更新：增量合并

1. 用 FoxMemory Studio 按新时间范围导出一份增量归档目录。
2. 在 Studio 或客户端的「增量合并」功能中，分别选择「现有主归档目录」与「新增增量归档目录」。
3. 建议保留勾选「合并前自动备份原 `foxmemory.db`」。合并过程会自动去重消息、复制新增媒体并重建 `foxmemory_indexed.db`。

## 进阶功能

- **时间旅行与本地离线 AI**：在设置中按需加载兼容的开源 GGUF 模型后，可在设备端离线检索记忆并问答。
- **本地离线语音转文字**：在设置中下载或导入兼容的 `whisper.cpp` GGML 模型（如 `ggml-base-q5_1.bin`），即可在本地转写语音消息。
- **收藏夹与按日期查阅**：在设置页可进入独立收藏夹或按日期定位历史聊天。
- **赞助开发者**：在手机端 **「设置 → 赞助开发者」** 页面可保存微信收款码或跳转微信扫码支持项目持续维护。

## 常见问题

- **导入后看不到聊天图片？**
  请检查导出目录下的 `sync_manifest.json` 中 `media_stats`：若 `images_failed_bad_key > 0` 或 `media/ ` 下没有 `<chat_md5>/image/` 目录，说明导出阶段图片密钥未匹配，需在 Studio 填入正确的 `image_key` 与 `image_xor` 后重新导出。
- **群聊消息气泡上方显示昵称/备注，气泡内还有 `wxid_` 前缀怎么办？**
  最新 Studio 导出端和 App 读取端均已内置群聊发送者前缀剥离逻辑，重新导出并使用新版 App 打开即可消除。
- **提示找不到 `foxmemory.db` 或 `foxmemory_indexed.db`？**
  请确认选中的是直接包含 `foxmemory.db` / `foxmemory_indexed.db` 的那一层文件夹，而非外层空目录。
