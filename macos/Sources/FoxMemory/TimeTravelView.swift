import SwiftUI
import Combine
import AppKit

// MARK: - Data Models

struct TimeTravelContactStat: Identifiable {
    let id: String
    let displayName: String
    let messageCount: Int
    let mediaCount: Int
}

struct TimeTravelDaySummary {
    let dateKey: String
    let totalMessages: Int
    let sentByMe: Int
    let received: Int
    let activeSessionCount: Int
    let peakHour: Int?
    let imageCount: Int
    let videoCount: Int
    let voiceCount: Int
    let voiceTotalDurationSec: Int
    let voiceSampleLines: [String]
    let emojiCount: Int
    let linkQuoteCount: Int
    let fileCount: Int
    let redPacketTransferCount: Int
    let locationCount: Int
    let callCount: Int
    let miniProgramCount: Int
    let mergedForwardCount: Int
    let channelsVideoCount: Int
    let contactCardCount: Int
    let patPatRecallCount: Int
    let specialMessageHighlights: [String]
    let topContacts: [TimeTravelContactStat]
    let sampleLines: [String]
    let mediaThumbPaths: [URL]

    var totalMediaCount: Int {
        imageCount + videoCount + voiceCount + emojiCount + linkQuoteCount + fileCount
    }

    var totalSpecialCount: Int {
        redPacketTransferCount + locationCount + callCount + miniProgramCount + mergedForwardCount + channelsVideoCount + contactCardCount + patPatRecallCount
    }

    func formattedVoiceDuration() -> String {
        guard voiceTotalDurationSec > 0 else { return "" }
        let mins = voiceTotalDurationSec / 60
        let secs = voiceTotalDurationSec % 60
        if mins > 0 {
            return secs > 0 ? "\(mins)分\(secs)秒" : "\(mins)分钟"
        }
        return "\(secs)秒"
    }

    func buildPositiveSummary(tone: TimeTravelTone) -> String {
        guard totalMessages > 0 else {
            return "这一天十分安静，也许你在认真享受现实世界的美好时光。"
        }
        let topName = topContacts.first?.displayName ?? "重要的人"
        let parts = mediaSummaryParts()
        let mediaSentence = parts.isEmpty
            ? "这一天主要用纯粹的文字记录下彼此的心情。"
            : "你们还分享了\(parts.joined(separator: "、"))，让对话格外鲜活。"
        let sParts = specialSummaryParts()
        let specialSentence = sParts.isEmpty ? "" : "同时还留下了\(sParts.joined(separator: "、"))等特别足迹。"
        let peakSentence: String = {
            guard let h = peakHour else { return "" }
            switch h {
            case 5..<11: return "最热闹的时刻落在清晨 \(h) 点前后，充满崭新的活力。"
            case 11..<14: return "午间 \(h) 点左右互动最频繁，像是忙碌中温暖的小憩。"
            case 14..<18: return "下午 \(h) 点前后聊得最投机，节奏舒缓又充实。"
            case 18..<22: return "傍晚 \(h) 点左右最为热闹，烟火气与陪伴感刚刚好。"
            default: return "深夜 \(h) 点依然有人与你相伴聊天，温柔而踏实。"
            }
        }()
        switch tone {
        case .warm:
            return "这一天共留下 \(totalMessages) 条珍贵对话，跨过 \(activeSessionCount) 段会话。与「\(topName)」的交流尤为温暖，共互动 \(topContacts.first?.messageCount ?? 0) 次。\(mediaSentence)\(specialSentence)\(peakSentence)每一个被认真回应的瞬间，都是生活馈赠的小确幸。"
        case .lively:
            return "哇！这天能量满满，一口气产生了 \(totalMessages) 条消息，点亮了 \(activeSessionCount) 个对话窗口！「\(topName)」是当天的最佳拍档。\(mediaSentence)\(specialSentence)\(peakSentence)快乐被放大，日常闪闪发光！"
        case .poetic:
            return "时光折叠于此，\(dateKey) 保存着 \(totalMessages) 段文字与光影，串联起 \(activeSessionCount) 处相逢。「\(topName)」的回响最常出现。\(mediaSentence)\(specialSentence)\(peakSentence)那些当时看似寻常的片段，如今都酿成了温柔的回甘。"
        }
    }

    func buildModelPrompt(tone: TimeTravelTone) -> String {
        var lines: [String] = [
            "你是一个温暖、积极、善解人意的本地记忆助手 Fox。",
            "请仅基于以下离线统计和摘录，以「\(tone.title)」的口吻为 \(dateKey) 写一段简洁积极的中文回顾（120–200 字，不要编造未出现的事实）。",
            "基础统计：总消息 \(totalMessages) 条（我发 \(sentByMe) / 收到 \(received)），活跃会话 \(activeSessionCount) 个，最常联系「\(topContacts.first?.displayName ?? "无")」。"
        ]
        if let h = peakHour { lines.append("互动高峰：\(h) 点前后。") }
        let m = mediaSummaryParts()
        if !m.isEmpty { lines.append("媒体与语音：\(m.joined(separator: "、"))。") }
        let s = specialSummaryParts()
        if !s.isEmpty { lines.append("特殊消息：\(s.joined(separator: "、"))。") }
        if !voiceSampleLines.isEmpty {
            lines.append("语音转写摘录：")
            for v in voiceSampleLines.prefix(5) { lines.append("- \(v)") }
        }
        if !specialMessageHighlights.isEmpty {
            lines.append("特殊消息摘要：")
            for sh in specialMessageHighlights.prefix(8) { lines.append("- \(sh)") }
        }
        if !sampleLines.isEmpty {
            lines.append("文本对话摘录：")
            for t in sampleLines.prefix(8) { lines.append("- \(t)") }
        }
        return lines.joined(separator: "\n")
    }

    private func mediaSummaryParts() -> [String] {
        var parts: [String] = []
        if imageCount > 0 { parts.append("\(imageCount) 张图片") }
        if videoCount > 0 { parts.append("\(videoCount) 段视频") }
        if voiceCount > 0 {
            let dur = formattedVoiceDuration()
            parts.append(dur.isEmpty ? "\(voiceCount) 条语音" : "\(voiceCount) 条语音（共 \(dur)）")
        }
        if emojiCount > 0 { parts.append("\(emojiCount) 个表情") }
        if linkQuoteCount > 0 { parts.append("\(linkQuoteCount) 次引用/链接") }
        if fileCount > 0 { parts.append("\(fileCount) 份文件") }
        return parts
    }

    private func specialSummaryParts() -> [String] {
        var parts: [String] = []
        if redPacketTransferCount > 0 { parts.append("\(redPacketTransferCount) 次红包/转账") }
        if locationCount > 0 { parts.append("\(locationCount) 处位置分享") }
        if callCount > 0 { parts.append("\(callCount) 次音视频通话") }
        if miniProgramCount > 0 { parts.append("\(miniProgramCount) 个小程序") }
        if mergedForwardCount > 0 { parts.append("\(mergedForwardCount) 条合并转发") }
        if channelsVideoCount > 0 { parts.append("\(channelsVideoCount) 条视频号") }
        if contactCardCount > 0 { parts.append("\(contactCardCount) 张名片") }
        if patPatRecallCount > 0 { parts.append("\(patPatRecallCount) 条拍一拍/系统提醒") }
        return parts
    }
}

enum TimeTravelTone: String, CaseIterable, Identifiable {
    case warm = "warm"
    case lively = "lively"
    case poetic = "poetic"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .warm: return "温暖治愈"
        case .lively: return "活力元气"
        case .poetic: return "诗意回望"
        }
    }
}

struct TimeTravelModelRecommendation: Identifiable {
    let id: String
    let name: String
    let repoId: String
    let fileName: String
    let badge: String
    let params: String
    let quantizedSizeLabel: String
    let ramRequirement: String
    let modalities: String
    let license: String
    let isCommercialFriendly: Bool
    let features: String
    let advice: String
    let repoURL: String

    var downloadURL: String {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "huggingface.co"
        comps.path = "/\(repoId)/resolve/main/\(fileName)"
        return comps.string ?? repoURL
    }

    var apiURL: String {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "huggingface.co"
        comps.path = "/api/models/\(repoId)"
        return comps.string ?? ""
    }

    static let curatedASR: [TimeTravelModelRecommendation] = [
        TimeTravelModelRecommendation(
            id: "sensevoice-small-onnx",
            name: "SenseVoiceSmall (INT8 ONNX)",
            repoId: "DennisHuang648/SenseVoiceSmall-onnx",
            fileName: "model_quant.onnx",
            badge: "中文极速首选",
            params: "Small (INT8)",
            quantizedSizeLabel: "~230 MB",
            ramRequirement: "2 GB+ 内存",
            modalities: "中/粤/英/日/韩 ASR + 标点/情绪",
            license: "FunASR Model License v1.1（允许商用，需署名）",
            isCommercialFriendly: true,
            features: "阿里通义非自回归 CTC 语音模型，CPU 推理极快，支持标点恢复、ITN 与情绪标签。",
            advice: "普通话/中英混杂聊天语音首选，体积小且速度远快于 Whisper。",
            repoURL: "https://huggingface.co/DennisHuang648/SenseVoiceSmall-onnx"
        ),
        TimeTravelModelRecommendation(
            id: "whisper-small-q5",
            name: "Whisper.cpp Small (q5_1)",
            repoId: "ggerganov/whisper.cpp",
            fileName: "ggml-small-q5_1.bin",
            badge: "轻量均衡",
            params: "Small (q5_1)",
            quantizedSizeLabel: "190 MB",
            ramRequirement: "2 GB+ 内存",
            modalities: "多语种离线语音转文字 (ASR)",
            license: "MIT",
            isCommercialFriendly: true,
            features: "生态最成熟，中文准确率明显优于 Base，190 MB 适合随手机常驻。",
            advice: "如果你已在项目中使用 whisper.cpp，这是手机端性价比最高的档位。",
            repoURL: "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        ),
        TimeTravelModelRecommendation(
            id: "whisper-base-q5",
            name: "Whisper.cpp Base (q5_1)",
            repoId: "ggerganov/whisper.cpp",
            fileName: "ggml-base-q5_1.bin",
            badge: "超轻备用",
            params: "Base (q5_1)",
            quantizedSizeLabel: "59.7 MB",
            ramRequirement: "任意设备",
            modalities: "离线语音转文字 (ASR)",
            license: "MIT",
            isCommercialFriendly: true,
            features: "仅 59.7 MB，低端机也能极快完成语音转写。",
            advice: "存储空间紧张或只需粗略听清关键词时可选用。",
            repoURL: "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        ),
        TimeTravelModelRecommendation(
            id: "whisper-turbo-q5",
            name: "Whisper.cpp Large-v3-Turbo (q5_0)",
            repoId: "ggerganov/whisper.cpp",
            fileName: "ggml-large-v3-turbo-q5_0.bin",
            badge: "高准确率推荐",
            params: "Turbo (q5_0)",
            quantizedSizeLabel: "574 MB",
            ramRequirement: "4 GB+ 内存",
            modalities: "99 语种高精度离线 ASR",
            license: "MIT",
            isCommercialFriendly: true,
            features: "接近 Large-v3 的准确率且解码速度快得多，复杂口音和长语音更稳。",
            advice: "Mac 桌面端与高配手机强烈推荐。",
            repoURL: "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        ),
        TimeTravelModelRecommendation(
            id: "qwen3-asr-0.6b",
            name: "Qwen3-ASR 0.6B",
            repoId: "Qwen/Qwen3-ASR-0.6B",
            fileName: "config.json",
            badge: "方言/粤语最强",
            params: "0.6B",
            quantizedSizeLabel: "~0.8–1.88 GB",
            ramRequirement: "4–6 GB 内存",
            modalities: "30 语言 + 22 种中文方言 ASR",
            license: "Apache 2.0",
            isCommercialFriendly: true,
            features: "2026 年 1 月发布，专门针对中文与方言优化，粤语、川渝、闽南等口音表现突出。",
            advice: "有方言/粤语语音转写需求时可从官方仓库选用对应量化版（如 ONNX/GGUF）。",
            repoURL: "https://huggingface.co/Qwen/Qwen3-ASR-0.6B"
        )
    ]

    static let curated: [TimeTravelModelRecommendation] = [
        TimeTravelModelRecommendation(
            id: "qwen3.5-2b",
            name: "Qwen3.5-2B (Q4_K_M)",
            repoId: "unsloth/Qwen3.5-2B-GGUF",
            fileName: "Qwen3.5-2B-Q4_K_M.gguf",
            badge: "桌面均衡首选",
            params: "2B",
            quantizedSizeLabel: "1.28 GB",
            ramRequirement: "6 GB+ 内存",
            modalities: "文字 / 图片 / 特殊消息总结",
            license: "Apache 2.0",
            isCommercialFriendly: true,
            features: "响应极快、总结口吻自然，对长聊天摘录与多类型特殊消息提炼稳定。",
            advice: "macOS 日常回顾首选，兼顾速度、内存占用与表达质量。",
            repoURL: "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF"
        ),
        TimeTravelModelRecommendation(
            id: "gemma4-e2b",
            name: "Gemma 4 E2B (Q4_K_M)",
            repoId: "unsloth/gemma-4-E2B-it-GGUF",
            fileName: "gemma-4-E2B-it-Q4_K_M.gguf",
            badge: "原生多模态 · 含音频",
            params: "E2B",
            quantizedSizeLabel: "3.11 GB",
            ramRequirement: "8 GB+ 内存",
            modalities: "文字 / 图片 / 音频原生输入",
            license: "Apache 2.0",
            isCommercialFriendly: true,
            features: "Google 原生多模态系列，同时支持文字、图像与音频理解，适合直接分析语音消息。",
            advice: "Apple Silicon Mac 运行流畅，是桌面端商用友好的全能多模态选择。",
            repoURL: "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF"
        ),
        TimeTravelModelRecommendation(
            id: "qwen3.5-0.8b",
            name: "Qwen3.5-0.8B (Q4_K_M)",
            repoId: "unsloth/Qwen3.5-0.8B-GGUF",
            fileName: "Qwen3.5-0.8B-Q4_K_M.gguf",
            badge: "超轻量",
            params: "0.8B",
            quantizedSizeLabel: "533 MB",
            ramRequirement: "4 GB+ 内存",
            modalities: "文字 / 图片 / 特殊消息总结",
            license: "Apache 2.0",
            isCommercialFriendly: true,
            features: "仅 533 MB，几乎瞬时加载，适合老款 Mac 快速翻阅历史记录。",
            advice: "内存紧张或希望零负担体验时推荐。",
            repoURL: "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF"
        ),
        TimeTravelModelRecommendation(
            id: "whisper-base-q5",
            name: "Whisper.cpp Base (q5_1)",
            repoId: "ggerganov/whisper.cpp",
            fileName: "ggml-base-q5_1.bin",
            badge: "语音转写搭档",
            params: "Base (q5_1)",
            quantizedSizeLabel: "59.7 MB",
            ramRequirement: "任意设备",
            modalities: "离线语音转文字 (ASR)",
            license: "MIT",
            isCommercialFriendly: true,
            features: "超轻量化本地语音识别权重，将无内置转写的微信语音转文字后交由小模型归纳。",
            advice: "建议与 Qwen3.5-0.8B / 2B 搭配使用，补齐纯语音消息分析。",
            repoURL: "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        )
    ]
}

@MainActor
final class TimeTravelModelManager: ObservableObject {
    static let shared = TimeTravelModelManager()
    static let desktopWarningThresholdBytes: Int64 = 8 * 1024 * 1024 * 1024 // 8 GB
    static let updateCheckIntervalSec: TimeInterval = 6 * 3600

    private enum Keys {
        static let enabled = "timetravel_enabled"
        static let tone = "timetravel_tone"
        static let customURL = "timetravel_custom_url"
        static let downloadedFileName = "timetravel_downloaded_file"
        static let downloadedFileSize = "timetravel_downloaded_size"
        static let lastUpdateCheck = "timetravel_last_update_check"
        static let knownVersions = "timetravel_known_model_versions"
        static let latestVersions = "timetravel_latest_model_versions"
        static let updatedModelIds = "timetravel_updated_model_ids"
    }

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.enabled) }
    }
    @Published var tone: TimeTravelTone {
        didSet { UserDefaults.standard.set(tone.rawValue, forKey: Keys.tone) }
    }
    @Published var customURLString: String {
        didSet { UserDefaults.standard.set(customURLString, forKey: Keys.customURL) }
    }
    @Published var downloadedFileName: String {
        didSet { UserDefaults.standard.set(downloadedFileName, forKey: Keys.downloadedFileName) }
    }
    @Published var downloadedFileSize: Int64 {
        didSet { UserDefaults.standard.set(downloadedFileSize, forKey: Keys.downloadedFileSize) }
    }

    @Published var isCheckingSize = false
    @Published var sizeCheckMessage: String?
    @Published var sizeCheckIsWarning = false
    @Published var isDownloading = false
    @Published var downloadStatus: String?

    @Published var isCheckingUpdates = false
    @Published var updatedModelIds: Set<String> = []
    @Published var latestVersions: [String: String] = [:]
    @Published var lastUpdateCheckDate: Date?
    @Published var updateCheckMessage: String?
    @Published var selectedASRModelId: String = UserDefaults.standard.string(forKey: "foxmemory.timetravel.asrModelId") ?? "sensevoice-small-onnx"

    var selectedASRModel: TimeTravelModelRecommendation? {
        TimeTravelModelRecommendation.curatedASR.first { $0.id == selectedASRModelId }
    }

    func selectASRModel(_ model: TimeTravelModelRecommendation) {
        selectedASRModelId = model.id
        UserDefaults.standard.set(model.id, forKey: "foxmemory.timetravel.asrModelId")
        selectPreset(model, autoStartDownload: false)
    }

    private var downloadTask: URLSessionDownloadTask?
    private var knownVersions: [String: String] = [:]

    var availableUpdateCount: Int { updatedModelIds.count }

    private init() {
        let ud = UserDefaults.standard
        self.isEnabled = ud.object(forKey: Keys.enabled) == nil ? true : ud.bool(forKey: Keys.enabled)
        self.tone = TimeTravelTone(rawValue: ud.string(forKey: Keys.tone) ?? "warm") ?? .warm
        self.customURLString = ud.string(forKey: Keys.customURL) ?? ""
        self.downloadedFileName = ud.string(forKey: Keys.downloadedFileName) ?? ""
        self.downloadedFileSize = Int64(ud.integer(forKey: Keys.downloadedFileSize))
        self.knownVersions = (ud.dictionary(forKey: Keys.knownVersions) as? [String: String]) ?? [:]
        self.latestVersions = (ud.dictionary(forKey: Keys.latestVersions) as? [String: String]) ?? [:]
        self.updatedModelIds = Set(ud.stringArray(forKey: Keys.updatedModelIds) ?? [])
        let ts = ud.double(forKey: Keys.lastUpdateCheck)
        if ts > 0 { self.lastUpdateCheckDate = Date(timeIntervalSince1970: ts) }
    }

    var modelsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("FoxMemory/models", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    var hasLocalModel: Bool {
        guard !downloadedFileName.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: modelsDirectoryURL.appendingPathComponent(downloadedFileName).path)
    }

    func selectPreset(_ model: TimeTravelModelRecommendation, autoStartDownload: Bool = false) {
        customURLString = model.downloadURL
        sizeCheckMessage = nil
        if autoStartDownload { startDownloadCustomModel() }
    }

    func checkForModelUpdatesIfNeeded(force: Bool = false) {
        guard !isCheckingUpdates else { return }
        if !force, let last = lastUpdateCheckDate, Date().timeIntervalSince(last) < Self.updateCheckIntervalSec {
            return
        }
        isCheckingUpdates = true
        updateCheckMessage = force ? "正在检测模型更新…" : nil
        let models = TimeTravelModelRecommendation.curated
        let baselineEmpty = knownVersions.isEmpty

        Task { [weak self] in
            var fetched: [String: String] = [:]
            var successCount = 0
            await withTaskGroup(of: (String, String?).self) { group in
                for m in models {
                    group.addTask {
                        guard let url = URL(string: m.apiURL) else { return (m.id, nil) }
                        var req = URLRequest(url: url, timeoutInterval: 10)
                        req.setValue("application/json", forHTTPHeaderField: "Accept")
                        do {
                            let (data, resp) = try await URLSession.shared.data(for: req)
                            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                                return (m.id, nil)
                            }
                            let lm = (json["lastModified"] as? String) ?? ""
                            let sha = (json["sha"] as? String) ?? ""
                            let token = lm.isEmpty ? sha : lm
                            return (m.id, token.isEmpty ? nil : token)
                        } catch {
                            return (m.id, nil)
                        }
                    }
                }
                for await (id, versionToken) in group {
                    if let versionToken {
                        fetched[id] = versionToken
                        successCount += 1
                    }
                }
            }

            await MainActor.run {
                guard let self else { return }
                self.isCheckingUpdates = false
                let now = Date()
                self.lastUpdateCheckDate = now
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Keys.lastUpdateCheck)

                if successCount == 0 {
                    if force { self.updateCheckMessage = "暂无法连接模型元数据接口，稍后再试。" }
                    return
                }

                var newUpdated = self.updatedModelIds
                for (id, token) in fetched {
                    self.latestVersions[id] = token
                    if baselineEmpty {
                        self.knownVersions[id] = token
                    } else if let known = self.knownVersions[id] {
                        if known != token { newUpdated.insert(id) }
                    } else {
                        self.knownVersions[id] = token
                    }
                }
                self.updatedModelIds = newUpdated
                UserDefaults.standard.set(self.knownVersions, forKey: Keys.knownVersions)
                UserDefaults.standard.set(self.latestVersions, forKey: Keys.latestVersions)
                UserDefaults.standard.set(Array(self.updatedModelIds), forKey: Keys.updatedModelIds)
                self.updateCheckMessage = newUpdated.isEmpty
                    ? "已检测 \(successCount) 个预置模型，当前均为最新版本。"
                    : "检测到 \(newUpdated.count) 个模型有新版本发布，可在下方按需更新。"
            }
        }
    }

    func markModelSeen(_ id: String) {
        if let latest = latestVersions[id] {
            knownVersions[id] = latest
            UserDefaults.standard.set(knownVersions, forKey: Keys.knownVersions)
        }
        updatedModelIds.remove(id)
        UserDefaults.standard.set(Array(updatedModelIds), forKey: Keys.updatedModelIds)
        if updatedModelIds.isEmpty { updateCheckMessage = "所有模型更新提示已清除。" }
    }

    func markAllUpdatesSeen() {
        for (id, latest) in latestVersions { knownVersions[id] = latest }
        updatedModelIds.removeAll()
        UserDefaults.standard.set(knownVersions, forKey: Keys.knownVersions)
        UserDefaults.standard.set([], forKey: Keys.updatedModelIds)
        updateCheckMessage = "已标记当前版本为已知最新。"
    }

    func shortVersionLabel(for modelId: String) -> String? {
        guard let raw = latestVersions[modelId], !raw.isEmpty else { return nil }
        return (raw.count >= 10 && raw.contains("-")) ? String(raw.prefix(10)) : String(raw.prefix(8))
    }

    func checkCustomURLSize() {
        let trimmed = customURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), (scheme == "https" || scheme == "http") else {
            sizeCheckIsWarning = true
            sizeCheckMessage = "请输入有效的 http/https 模型权重直链。"
            return
        }
        isCheckingSize = true
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: req) { [weak self] _, response, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isCheckingSize = false
                if let error {
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "检测失败：\(error.localizedDescription)"
                    return
                }
                guard let http = response as? HTTPURLResponse, (200...399).contains(http.statusCode) else {
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "链接无法访问或返回非 2xx 状态码。"
                    return
                }
                let len = http.expectedContentLength
                if len <= 0 {
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "服务器未返回 Content-Length，桌面端建议控制在 8 GB 以内。"
                    return
                }
                let formatted = ByteCountFormatter.string(fromByteCount: len, countStyle: .file)
                if len > Self.desktopWarningThresholdBytes {
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "体积偏大（\(formatted)）：超过桌面端建议上限 8 GB，请留意统一内存与磁盘空间。"
                } else {
                    self.sizeCheckIsWarning = (scheme == "http")
                    self.sizeCheckMessage = "检测到文件大小约 \(formatted)，适合 macOS 本地运行。"
                }
            }
        }.resume()
    }

    func startDownloadCustomModel() {
        let trimmed = customURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), (scheme == "https" || scheme == "http") else {
            downloadStatus = "无效的模型链接。"
            return
        }
        cancelDownload()
        isDownloading = true
        downloadStatus = "正在下载最新模型权重…"
        let fileName = url.lastPathComponent.isEmpty ? "custom_model.gguf" : url.lastPathComponent
        let dest = modelsDirectoryURL.appendingPathComponent(fileName)
        let task = URLSession.shared.downloadTask(with: url) { [weak self] tempURL, _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isDownloading = false
                if let error {
                    self.downloadStatus = "下载失败：\(error.localizedDescription)"
                    return
                }
                guard let tempURL else {
                    self.downloadStatus = "未返回有效文件。"
                    return
                }
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.moveItem(at: tempURL, to: dest)
                    let size = (try FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
                    self.downloadedFileName = fileName
                    self.downloadedFileSize = size
                    if let matched = TimeTravelModelRecommendation.curated.first(where: { $0.downloadURL == trimmed }) {
                        self.markModelSeen(matched.id)
                    }
                    self.downloadStatus = "已保存本地模型：\(fileName)（\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))）"
                } catch {
                    self.downloadStatus = "保存失败：\(error.localizedDescription)"
                }
            }
        }
        downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
    }

    func deleteDownloadedModel() {
        if !downloadedFileName.isEmpty {
            try? FileManager.default.removeItem(at: modelsDirectoryURL.appendingPathComponent(downloadedFileName))
        }
        downloadedFileName = ""
        downloadedFileSize = 0
        downloadStatus = "已清除本地模型权重。"
    }
}

struct TimeTravelOrbButton: View {
    let action: () -> Void
    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.26, green: 0.85, blue: 0.84).opacity(pulse ? 0.55 : 0.30),
                                Color(red: 0.04, green: 0.16, blue: 0.19).opacity(0.0)
                            ],
                            center: .center,
                            startRadius: 3,
                            endRadius: 15
                        )
                    )
                    .frame(width: 28, height: 28)

                Ellipse()
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(red: 0.65, green: 0.95, blue: 0.93).opacity(0.9),
                                Color(red: 0.26, green: 0.85, blue: 0.84).opacity(0.35),
                                Color.white.opacity(0.85)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.3
                    )
                    .frame(width: 24, height: 9)
                    .rotationEffect(.degrees(pulse ? -24 : -28))

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white,
                                Color(red: 0.90, green: 0.98, blue: 0.98),
                                Color(red: 0.26, green: 0.85, blue: 0.84),
                                Color(red: 0.06, green: 0.23, blue: 0.26)
                            ],
                            center: UnitPoint(x: 0.38, y: 0.35),
                            startRadius: 1,
                            endRadius: 9
                        )
                    )
                    .frame(width: 15, height: 15)
                    .shadow(color: Color(red: 0.26, green: 0.85, blue: 0.84).opacity(0.75), radius: pulse ? 5 : 2)
            }
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("时间旅行：回到那一天 / 时间裂缝")
        .onAppear {
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

struct TimeTravelSheet: View {
    @EnvironmentObject var db: DatabaseManager
    @ObservedObject private var modelManager = TimeTravelModelManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var activeDates: [String] = []
    @State private var selectedDate: Date = Date()
    @State private var summary: TimeTravelDaySummary?
    @State private var isLoading = false

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .current
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TimeTravelOrbButton {}
                    .scaleEffect(1.3)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("让 Fox 带你回到那一天").font(.headline)
                    Text(modelManager.hasLocalModel
                         ? "本地离线分析 · 已挂载 \(modelManager.downloadedFileName)"
                         : "本地离线分析 · 支持文字 / 语音转写 / 特殊消息归纳")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.04, green: 0.16, blue: 0.19),
                        Color(red: 0.06, green: 0.23, blue: 0.26)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .foregroundStyle(.white)

            ScrollView {
                VStack(spacing: 14) {
                    if !modelManager.isEnabled {
                        Text("时间旅行当前已关闭，请在偏好设置 → 时间旅行中开启。")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 32)
                    } else {
                        HStack(spacing: 10) {
                            DatePicker("日期", selection: $selectedDate, displayedComponents: .date)
                                .labelsHidden()
                            Button("回到那一天") {
                                let key = Self.dayFormatter.string(from: selectedDate)
                                Task { await analyze(dateKey: key) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(red: 0.11, green: 0.56, blue: 0.58))

                            Button {
                                if let pick = activeDates.randomElement() {
                                    if let d = Self.dayFormatter.date(from: pick) { selectedDate = d }
                                    Task { await analyze(dateKey: pick) }
                                }
                            } label: {
                                Label("时间裂缝", systemImage: "sparkles")
                            }
                            .disabled(activeDates.isEmpty)

                            Spacer()
                            Text(activeDates.isEmpty ? "暂无记录日期" : "共 \(activeDates.count) 天")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding()
                        .background(Color.secondary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        if isLoading {
                            ProgressView("正在翻阅那一天的记忆…")
                                .padding(.vertical, 30)
                        } else if let s = summary {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text(s.dateKey).font(.title3.bold())
                                    Spacer()
                                    Text(modelManager.tone.title)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.teal.opacity(0.16))
                                        .foregroundStyle(.teal)
                                        .clipShape(Capsule())
                                }
                                Text(s.buildPositiveSummary(tone: modelManager.tone))
                                    .font(.body)
                                    .lineSpacing(4)
                                HStack(spacing: 8) {
                                    chip("总消息", "\(s.totalMessages)")
                                    chip("我发送", "\(s.sentByMe)")
                                    chip("收到", "\(s.received)")
                                    chip("会话", "\(s.activeSessionCount)")
                                }
                                if s.totalMediaCount > 0 || s.totalSpecialCount > 0 {
                                    let tags = footprintTags(s)
                                    if !tags.isEmpty {
                                        Text("当日足迹：\(tags.joined(separator: " · "))")
                                            .font(.caption)
                                            .foregroundStyle(.teal)
                                    }
                                }
                                if !s.voiceSampleLines.isEmpty {
                                    Text("语音消息摘录").font(.caption.bold()).foregroundStyle(.secondary)
                                    ForEach(s.voiceSampleLines.prefix(4), id: \.self) { line in
                                        Text(line).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                                if !s.specialMessageHighlights.isEmpty {
                                    Text("特殊消息摘要").font(.caption.bold()).foregroundStyle(.secondary)
                                    ForEach(s.specialMessageHighlights.prefix(6), id: \.self) { line in
                                        Text("· \(line)").font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                                if !s.topContacts.isEmpty {
                                    Text("那天最常联系").font(.caption.bold()).foregroundStyle(.secondary)
                                    ForEach(s.topContacts.prefix(5)) { c in
                                        HStack {
                                            Text(c.displayName).lineLimit(1)
                                            Spacer()
                                            Text("\(c.messageCount) 条").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                if !s.sampleLines.isEmpty {
                                    Text("拾起的对话碎片（仅本地展示）").font(.caption.bold()).foregroundStyle(.secondary)
                                    ForEach(s.sampleLines.prefix(4), id: \.self) { line in
                                        Text("“\(line)”").font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding()
            }
        }
        .frame(width: 580, height: 560)
        .task {
            let dates = await db.fetchActiveDates()
            activeDates = dates
            if let first = dates.first, let d = Self.dayFormatter.date(from: first) {
                selectedDate = d
                await analyze(dateKey: first)
            }
        }
    }

    private func footprintTags(_ s: TimeTravelDaySummary) -> [String] {
        var tags: [String] = []
        if s.imageCount > 0 { tags.append("图片 \(s.imageCount)") }
        if s.videoCount > 0 { tags.append("视频 \(s.videoCount)") }
        if s.voiceCount > 0 {
            let dur = s.formattedVoiceDuration()
            tags.append(dur.isEmpty ? "语音 \(s.voiceCount)" : "语音 \(s.voiceCount)(\(dur))")
        }
        if s.emojiCount > 0 { tags.append("表情 \(s.emojiCount)") }
        if s.linkQuoteCount > 0 { tags.append("引用/链接 \(s.linkQuoteCount)") }
        if s.fileCount > 0 { tags.append("文件 \(s.fileCount)") }
        if s.redPacketTransferCount > 0 { tags.append("红包/转账 \(s.redPacketTransferCount)") }
        if s.locationCount > 0 { tags.append("位置 \(s.locationCount)") }
        if s.callCount > 0 { tags.append("通话 \(s.callCount)") }
        if s.miniProgramCount > 0 { tags.append("小程序 \(s.miniProgramCount)") }
        if s.mergedForwardCount > 0 { tags.append("合并转发 \(s.mergedForwardCount)") }
        if s.channelsVideoCount > 0 { tags.append("视频号 \(s.channelsVideoCount)") }
        if s.contactCardCount > 0 { tags.append("名片 \(s.contactCardCount)") }
        if s.patPatRecallCount > 0 { tags.append("拍一拍/系统 \(s.patPatRecallCount)") }
        return tags
    }

    private func chip(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func analyze(dateKey: String) async {
        guard let d = Self.dayFormatter.date(from: dateKey) else { return }
        isLoading = true
        let start = Int64(Calendar.current.startOfDay(for: d).timeIntervalSince1970)
        summary = await db.fetchDayArchive(dateKey: dateKey, dayStartSec: start, dayEndSec: start + 86400)
        isLoading = false
    }
}

struct TimeTravelSettingsTab: View {
    @ObservedObject private var modelManager = TimeTravelModelManager.shared

    var body: some View {
        Form {
            Section("基础设置") {
                Toggle("启用首页光球与时间旅行", isOn: $modelManager.isEnabled)
                Picker("总结口吻", selection: $modelManager.tone) {
                    ForEach(TimeTravelTone.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
            }

            if modelManager.availableUpdateCount > 0 {
                Section("模型更新提示（非弹框）") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("检测到 \(modelManager.availableUpdateCount) 个预置模型有新版本发布")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                        Text("预置链接始终指向各仓库最新 Release（resolve/main）。可点击下方对应模型的「下载最新」更新。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("我知道了") { modelManager.markAllUpdatesSeen() }
                            Button("重新检测") { modelManager.checkForModelUpdatesIfNeeded(force: true) }
                                .disabled(modelManager.isCheckingUpdates)
                        }
                    }
                }
            }

            Section("模型下载（默认最新 Release，桌面端建议 ≤ 8 GB）") {
                TextField("模型权重 HTTPS 直链（.gguf / .bin）", text: $modelManager.customURLString)
                HStack {
                    Button(modelManager.isCheckingSize ? "检测中…" : "检测文件大小") {
                        modelManager.checkCustomURLSize()
                    }
                    .disabled(modelManager.isCheckingSize || modelManager.customURLString.trimmingCharacters(in: .whitespaces).isEmpty)

                    if modelManager.isDownloading {
                        Button("取消下载", role: .destructive) { modelManager.cancelDownload() }
                    } else {
                        Button("下载到本地") { modelManager.startDownloadCustomModel() }
                            .disabled(modelManager.customURLString.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if modelManager.hasLocalModel {
                        Button("删除已下载模型", role: .destructive) { modelManager.deleteDownloadedModel() }
                    }
                }
                if let msg = modelManager.sizeCheckMessage {
                    Text(msg).font(.caption).foregroundStyle(modelManager.sizeCheckIsWarning ? .orange : .green)
                }
                if let status = modelManager.downloadStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if modelManager.hasLocalModel {
                    Text("已挂载：\(modelManager.downloadedFileName)（\(ByteCountFormatter.string(fromByteCount: modelManager.downloadedFileSize, countStyle: .file))）")
                        .font(.caption)
                }
            }

            Section("预置推荐模型（5 款，最新 Release 直链）") {
                HStack {
                    Button(modelManager.isCheckingUpdates ? "检测更新中…" : "立即检查更新") {
                        modelManager.checkForModelUpdatesIfNeeded(force: true)
                    }
                    .disabled(modelManager.isCheckingUpdates)
                    Spacer()
                    if let d = modelManager.lastUpdateCheckDate {
                        Text("上次检测：\(d.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if let msg = modelManager.updateCheckMessage {
                    Text(msg).font(.caption).foregroundStyle(modelManager.availableUpdateCount > 0 ? .orange : .secondary)
                }

                ForEach(TimeTravelModelRecommendation.curated) { m in
                    let hasUpdate = modelManager.updatedModelIds.contains(m.id)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(m.name).font(.subheadline.bold())
                            if hasUpdate {
                                Text("有新版本")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Text(m.badge)
                                .font(.caption2)
                                .foregroundStyle(m.isCommercialFriendly ? .teal : .orange)
                        }
                        Text("\(m.params) · \(m.quantizedSizeLabel) · \(m.ramRequirement) · \(m.license)")
                            .font(.caption)
                            .foregroundStyle(m.isCommercialFriendly ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        Text("能力：\(m.modalities)").font(.caption2).foregroundStyle(.secondary)
                        Text("特点：\(m.features)").font(.caption2).foregroundStyle(.secondary)
                        Text("建议：\(m.advice)").font(.caption2).foregroundStyle(.secondary)
                        if let ver = modelManager.shortVersionLabel(for: m.id) {
                            Text("远端最新标识：\(ver)").font(.caption2).foregroundStyle(.tertiary)
                        }
                        HStack(spacing: 10) {
                            Button(hasUpdate ? "下载最新" : "使用此链接") {
                                modelManager.selectPreset(m, autoStartDownload: hasUpdate)
                            }
                            .buttonStyle(.bordered)
                            .tint(hasUpdate ? .orange : .teal)
                            if let url = URL(string: m.repoURL) {
                                Link("打开仓库", destination: url).font(.caption)
                            }
                            if hasUpdate {
                                Button("忽略") { modelManager.markModelSeen(m.id) }
                                    .font(.caption2)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 3)
                }
            }
            Section("语音转文字模型（ASR，独立下载与更新）") {
                Text("纯文本模型无法直接听取原始音频，如需离线转写无 <voicetrans> 的微信语音，建议配置下方轻量 ASR 模型：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(TimeTravelModelRecommendation.curatedASR) { asr in
                    let isSelected = modelManager.selectedASRModelId == asr.id
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(asr.name).font(.subheadline.weight(.semibold))
                            Spacer()
                            if isSelected {
                                Text("当前选用").font(.caption2.weight(.semibold)).foregroundStyle(.teal)
                            }
                        }
                        Text("\(asr.badge) · \(asr.quantizedSizeLabel) · \(asr.modalities)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("建议：\(asr.advice) · 许可：\(asr.license)")
                            .font(.caption2).foregroundStyle(.tertiary)
                        HStack(spacing: 10) {
                            Button(isSelected ? "已设为默认" : "设为默认 ASR") {
                                modelManager.selectASRModel(asr)
                            }
                            .buttonStyle(.bordered)
                            if let url = URL(string: asr.repoURL) {
                                Link("打开仓库 / 下载", destination: url).font(.caption)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            modelManager.checkForModelUpdatesIfNeeded()
        }
    }
}
