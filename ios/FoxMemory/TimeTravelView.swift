import SwiftUI
import Combine

// MARK: - Data Models

struct TimeTravelContactStat: Identifiable {
    let id: String
    let displayName: String
    let messageCount: Int
    let mediaCount: Int
}

struct TimeTravelDaySummary {
    let dateKey: String // "YYYY-MM-DD"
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
            return "这一天十分安静，也许我在认真享受现实世界的美好时光。"
        }
        let topName = topContacts.first?.displayName ?? "重要的人"
        let mediaParts = mediaSummaryParts()
        let mediaSentence = mediaParts.isEmpty
            ? "这一天主要用纯粹的文字记录下彼此的心情。"
            : "这一天还分享了\(mediaParts.joined(separator: "、"))，让对话格外鲜活。"
        let specialParts = specialSummaryParts()
        let specialSentence = specialParts.isEmpty
            ? ""
            : "同时还留下了\(specialParts.joined(separator: "、"))等特别足迹。"
        let peakSentence: String = {
            guard let h = peakHour else { return "" }
            switch h {
            case 5..<11: return "最热闹的时刻落在清晨 \(h) 点前后，充满崭新的活力。"
            case 11..<14: return "午间 \(h) 点左右互动最频繁，像是忙碌中温暖的小憩。"
            case 14..<18: return "下午 \(h) 点前后聊得最投机，节奏舒缓又充实。"
            case 18..<22: return "傍晚 \(h) 点左右最为热闹，烟火气与陪伴感刚刚好。"
            default: return "深夜 \(h) 点依然有人与我相伴聊天，温柔而踏实。"
            }
        }()

        switch tone {
        case .warm:
            return "这一天共留下 \(totalMessages) 条对话，跨过 \(activeSessionCount) 段会话。与「\(topName)」互动最多（\(topContacts.first?.messageCount ?? 0) 次）。\(mediaSentence)\(specialSentence)\(peakSentence)"
        case .lively:
            return "这天一共产生 \(totalMessages) 条消息，活跃会话 \(activeSessionCount) 个，「\(topName)」是当天聊得最多的人。\(mediaSentence)\(specialSentence)\(peakSentence)"
        case .poetic:
            return "\(dateKey) 共保存 \(totalMessages) 条对话，串联 \(activeSessionCount) 处会话，「\(topName)」出现最频繁。\(mediaSentence)\(specialSentence)\(peakSentence)"
        case .spicy:
            return "\(dateKey) 一共刷了 \(totalMessages) 条消息、\(activeSessionCount) 个会话，跟「\(topName)」聊得最多（\(topContacts.first?.messageCount ?? 0) 次）。\(mediaSentence)\(specialSentence)\(peakSentence)"
        }
    }

    func buildModelPrompt(tone: TimeTravelTone) -> String {
        let styleInstruction: String
        switch tone {
        case .warm:
            styleInstruction = "语言温和自然、克制真诚，像翻看自己写下的简短随笔，不要空喊鸡汤或堆砌形容词。"
        case .lively:
            styleInstruction = "语言轻松明快、自然利落，抓住重点和有意思的地方带过，不要夸张喊口号。"
        case .poetic:
            styleInstruction = "语言有文学感和节奏感，凝练克制，扎根于真实发生的主题与氛围，不要写空洞抒情套话。"
        case .spicy:
            styleInstruction = "用犀利、直白、带点幽默吐槽的口吻点评当天的聊天主题与状态，有梗但必须基于真实事实，不要编造或人身攻击。"
        }
        var lines: [String] = [
            "请深入理解以下 \(dateKey) 的聊天记录，为我写一段高度凝练、自然流畅的总结回顾。",
            "核心要求：\n1. 主要是总结与归纳：提炼当天真正聊到的主题、发生的事情、达成的决定或关系互动的脉络，展现对对话背后含义的理解。绝不要像流水账一样按顺序逐条复述聊天记录或照搬原话。\n2. 篇幅随内容而定：如果当天发生的事情不多，或者大多是日常琐事，只需简短几句话概括即可，千万不要硬凑字数或把小事展开长篇大论。\n3. 情绪洞察（仅在有依据时）：如果对话中确实有明显可察觉的情绪表达（例如开心、放松、焦虑、疲惫、期待、委屈、摩擦或关心），可以结合语境简要分析当时的情绪或心态；如果只是平淡日常、没有明显情绪波动，就不要硬写情绪分析。\n4. 统计数据（如消息条数、最常联系）仅作背景参考，不要在正文里机械报账。",
            "文风要求：\(styleInstruction)",
            "称谓与视角要求：全文统一使用第一人称“我”来指代聊天记录的拥有者（即我本人），不要使用“你”“您”或“用户”来称呼我，例如写成“我那天主要在和XX商量……”“整体聊得挺轻松”。",
            "禁止事项：不要自我介绍（例如不要说“我是Fox”“以XX口吻为您总结”），不要出现“根据提供的信息”等套话，不要逐句抄录原话，不要编造未出现的事实。",
            "背景参考：总消息 \(totalMessages) 条（我发 \(sentByMe) / 收到 \(received)），活跃会话 \(activeSessionCount) 个，最常联系「\(topContacts.first?.displayName ?? "无")」（\(topContacts.first?.messageCount ?? 0) 条）。"
        ]
        if let h = peakHour {
            lines.append("互动高峰：\(h) 点前后。")
        }
        let media = mediaSummaryParts()
        if !media.isEmpty {
            lines.append("媒体与语音：\(media.joined(separator: "、"))。")
        }
        let special = specialSummaryParts()
        if !special.isEmpty {
            lines.append("特殊消息：\(special.joined(separator: "、"))。")
        }
        if !voiceSampleLines.isEmpty {
            lines.append("语音转写摘录：")
            for v in voiceSampleLines.prefix(16) { lines.append("- \(v)") }
        }
        if !specialMessageHighlights.isEmpty {
            lines.append("特殊消息摘要：")
            for s in specialMessageHighlights.prefix(20) { lines.append("- \(s)") }
        }
        if !sampleLines.isEmpty {
            lines.append("文本对话摘录：")
            for t in sampleLines.prefix(32) { lines.append("- \(t)") }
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
    case spicy = "spicy"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .warm: return "温暖治愈"
        case .lively: return "活力元气"
        case .poetic: return "诗意回望"
        case .spicy: return "辛辣评判"
        }
    }
}

// MARK: - Preset Recommended Models (Latest Release Direct Links)

struct TimeTravelModelRecommendation: Identifiable {
    let id: String
    let name: String
    let repoId: String
    let fileName: String
    let badge: String
    let params: String
    let quantizedSizeLabel: String
    let sizeGB: Double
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
            sizeGB: 0.23,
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
            sizeGB: 0.19,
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
            sizeGB: 0.06,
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
            sizeGB: 0.57,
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
            sizeGB: 1.88,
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
            id: "qwen3.5-0.8b",
            name: "Qwen3.5-0.8B (Q4_K_M)",
            repoId: "unsloth/Qwen3.5-0.8B-GGUF",
            fileName: "Qwen3.5-0.8B-Q4_K_M.gguf",
            badge: "手机超轻首选",
            params: "0.8B",
            quantizedSizeLabel: "533 MB",
            sizeGB: 0.53,
            ramRequirement: "4 GB+ 内存",
            modalities: "文字 / 图片 / 特殊消息总结",
            license: "Apache 2.0",
            isCommercialFriendly: true,
            features: "体积仅 533 MB，中文日常对话归纳快，可处理语音转写文本与引用/卡片/位置等结构化提示。",
            advice: "推荐绝大多数手机用户作为首选；如需离线识别无转写语音，可搭配 Whisper.cpp Base。",
            repoURL: "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF"
        ),
        TimeTravelModelRecommendation(
            id: "qwen3.5-2b",
            name: "Qwen3.5-2B (Q4_K_M)",
            repoId: "unsloth/Qwen3.5-2B-GGUF",
            fileName: "Qwen3.5-2B-Q4_K_M.gguf",
            badge: "均衡推荐",
            params: "2B",
            quantizedSizeLabel: "1.28 GB",
            sizeGB: 1.28,
            ramRequirement: "6 GB+ 内存",
            modalities: "文字 / 图片 / 特殊消息总结",
            license: "Apache 2.0",
            isCommercialFriendly: true,
            features: "总结口吻自然、逻辑更稳，对长聊天摘录、合并转发及多类型消息的提炼更细腻。",
            advice: "6 GB 以上内存手机或 Mac 的主力推荐，兼顾体积、速度与文采。",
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
            sizeGB: 3.11,
            ramRequirement: "8 GB+ 内存",
            modalities: "文字 / 图片 / 音频原生输入",
            license: "Apache 2.0",
            isCommercialFriendly: true,
            features: "Google 原生多模态系列，同时支持文字、图像与音频理解，适合直接分析语音消息与媒体。",
            advice: "体积略超 3 GB 移动端警戒线，建议仅在 8 GB+ 内存设备或 Wi-Fi 下按需下载。",
            repoURL: "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF"
        ),
        TimeTravelModelRecommendation(
            id: "whisper-base-q5",
            name: "Whisper.cpp Base (q5_1)",
            repoId: "ggerganov/whisper.cpp",
            fileName: "ggml-base-q5_1.bin",
            badge: "语音转写搭档",
            params: "Base (q5_1)",
            quantizedSizeLabel: "59.7 MB",
            sizeGB: 0.06,
            ramRequirement: "任意设备",
            modalities: "离线语音转文字 (ASR)",
            license: "MIT",
            isCommercialFriendly: true,
            features: "超轻量化本地语音识别权重，仅 59.7 MB，可将无内置转写的聊天语音转为文本后再交由小模型总结。",
            advice: "强烈建议与 Qwen3.5-0.8B / 2B 搭配下载，补齐纯语音消息分析能力，几乎不占空间。",
            repoURL: "https://huggingface.co/ggerganov/whisper.cpp/tree/main"
        )
    ]
}

// MARK: - Model Manager, Update Checker & Settings Store

@MainActor
final class TimeTravelModelManager: ObservableObject {
    static let shared = TimeTravelModelManager()
    static let mobileWarningThresholdBytes: Int64 = 3 * 1024 * 1024 * 1024 // 3 GB
    static let updateCheckIntervalSec: TimeInterval = 6 * 3600

    private enum Keys {
        static let enabled = "timetravel_enabled"
        static let tone = "timetravel_tone"
        static let customURL = "timetravel_custom_url"
        static let selectedModelId = "timetravel_selected_model_id"
        static let downloadedFileName = "timetravel_downloaded_file"
        static let downloadedFileSize = "timetravel_downloaded_size"
        static let downloadedASRFileName = "timetravel_downloaded_asr_file"
        static let downloadedASRFileSize = "timetravel_downloaded_asr_size"
        static let lastUpdateCheck = "timetravel_last_update_check"
        static let knownVersions = "timetravel_known_model_versions"
        static let latestVersions = "timetravel_latest_model_versions"
        static let updatedModelIds = "timetravel_updated_model_ids"
        static let inferenceBaseURL = "timetravel_inference_base_url"
        static let inferenceModelName = "timetravel_inference_model_name"
        static let inferenceAPIKey = "timetravel_inference_api_key"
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
    @Published var inferenceBaseURL: String {
        didSet { UserDefaults.standard.set(inferenceBaseURL, forKey: Keys.inferenceBaseURL) }
    }
    @Published var inferenceModelName: String {
        didSet { UserDefaults.standard.set(inferenceModelName, forKey: Keys.inferenceModelName) }
    }
    @Published var inferenceAPIKey: String {
        didSet { UserDefaults.standard.set(inferenceAPIKey, forKey: Keys.inferenceAPIKey) }
    }
    @Published var isTestingInference = false
    @Published var inferenceTestStatus: String?
    @Published var selectedModelId: String {
        didSet { UserDefaults.standard.set(selectedModelId, forKey: Keys.selectedModelId) }
    }
    @Published var downloadedFileName: String {
        didSet { UserDefaults.standard.set(downloadedFileName, forKey: Keys.downloadedFileName) }
    }
    @Published var downloadedFileSize: Int64 {
        didSet { UserDefaults.standard.set(downloadedFileSize, forKey: Keys.downloadedFileSize) }
    }
    @Published var downloadedASRFileName: String {
        didSet { UserDefaults.standard.set(downloadedASRFileName, forKey: Keys.downloadedASRFileName) }
    }
    @Published var downloadedASRFileSize: Int64 {
        didSet { UserDefaults.standard.set(downloadedASRFileSize, forKey: Keys.downloadedASRFileSize) }
    }

    @Published var isCheckingSize = false
    @Published var checkedSizeBytes: Int64?
    @Published var sizeCheckMessage: String?
    @Published var sizeCheckIsWarning = false

    @Published var isDownloading = false
    @Published var downloadProgress: Double = 0
    @Published var downloadedBytesWritten: Int64 = 0
    @Published var expectedBytesTotal: Int64 = 0
    @Published var downloadStatus: String?
    @Published var downloadedModels: [DownloadedModelFile] = []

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
    private var downloadSession: URLSession?
    private var downloadDelegate: ModelDownloadDelegate?
    private var knownVersions: [String: String] = [:]

    var availableUpdateCount: Int { updatedModelIds.count }

    private init() {
        let ud = UserDefaults.standard
        if ud.object(forKey: Keys.enabled) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = ud.bool(forKey: Keys.enabled)
        }
        let toneRaw = ud.string(forKey: Keys.tone) ?? TimeTravelTone.warm.rawValue
        self.tone = TimeTravelTone(rawValue: toneRaw) ?? .warm
        self.customURLString = ud.string(forKey: Keys.customURL) ?? ""
        self.inferenceBaseURL = ud.string(forKey: Keys.inferenceBaseURL) ?? ""
        self.inferenceModelName = ud.string(forKey: Keys.inferenceModelName) ?? ""
        self.inferenceAPIKey = ud.string(forKey: Keys.inferenceAPIKey) ?? ""
        self.selectedModelId = ud.string(forKey: Keys.selectedModelId) ?? "qwen3.5-0.8b"
        self.downloadedFileName = ud.string(forKey: Keys.downloadedFileName) ?? ""
        self.downloadedFileSize = Int64(ud.integer(forKey: Keys.downloadedFileSize))
        self.downloadedASRFileName = ud.string(forKey: Keys.downloadedASRFileName) ?? ""
        self.downloadedASRFileSize = Int64(ud.integer(forKey: Keys.downloadedASRFileSize))
        self.knownVersions = (ud.dictionary(forKey: Keys.knownVersions) as? [String: String]) ?? [:]
        self.latestVersions = (ud.dictionary(forKey: Keys.latestVersions) as? [String: String]) ?? [:]
        self.updatedModelIds = Set(ud.stringArray(forKey: Keys.updatedModelIds) ?? [])
        let ts = ud.double(forKey: Keys.lastUpdateCheck)
        if ts > 0 {
            self.lastUpdateCheckDate = Date(timeIntervalSince1970: ts)
        }
        self.refreshDownloadedModels()
    }

    var modelsDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("models", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    var hasLocalModel: Bool {
        guard !downloadedFileName.isEmpty else { return false }
        let url = modelsDirectoryURL.appendingPathComponent(downloadedFileName)
        return FileManager.default.fileExists(atPath: url.path)
    }

    var hasLocalASRModel: Bool {
        guard !downloadedASRFileName.isEmpty else { return false }
        let url = modelsDirectoryURL.appendingPathComponent(downloadedASRFileName)
        return FileManager.default.fileExists(atPath: url.path)
    }

    var localGGUFModelURL: URL? {
        guard !downloadedFileName.isEmpty,
              downloadedFileName.lowercased().hasSuffix(".gguf") else { return nil }
        let url = modelsDirectoryURL.appendingPathComponent(downloadedFileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func isEmbeddingFileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard lower.hasSuffix(".gguf") else { return false }
        return lower.contains("embed") || lower.contains("bge-") || lower.contains("nomic") || lower.contains("gte-") || lower.contains("e5-")
    }

    var localEmbeddingModelURL: URL? {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: modelsDirectoryURL, includingPropertiesForKeys: nil) else {
            return nil
        }
        return files.first { isEmbeddingFileName($0.lastPathComponent) }
    }

    var isLocalInferenceAvailable: Bool {
        LlamaBridge.isAvailable() && localGGUFModelURL != nil
    }

    var hasInferenceEndpoint: Bool {
        isLocalInferenceAvailable || resolvedChatCompletionsURL != nil
    }

    var resolvedChatCompletionsURL: URL? {
        let trimmed = inferenceBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return nil }
        let endpoint: String
        if trimmed.hasSuffix("/chat/completions") {
            endpoint = trimmed
        } else if trimmed.hasSuffix("/v1") {
            endpoint = trimmed + "/chat/completions"
        } else {
            endpoint = trimmed + "/v1/chat/completions"
        }
        guard let url = URL(string: endpoint),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    func requestChatCompletion(
        systemPrompt: String,
        userPrompt: String,
        onUpdate: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        if let localURL = localGGUFModelURL, LlamaBridge.isAvailable() {
            let modelPath = localURL.path
            return try await Task.detached(priority: .userInitiated) {
                let out = try LlamaBridge.generate(
                    withModelPath: modelPath,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    maxTokens: 0,
                    onUpdate: onUpdate
                )
                let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
                throw NSError(domain: "FoxMemoryLLM", code: -10, userInfo: [NSLocalizedDescriptionKey: "本地模型未返回有效内容"])
            }.value
        }

        guard let url = resolvedChatCompletionsURL else {
            throw NSError(domain: "FoxMemoryLLM", code: -1, userInfo: [NSLocalizedDescriptionKey: "未启用本地 .gguf 模型，且未配置有效的推理服务地址"])
        }
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = inferenceAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let model = inferenceModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (downloadedFileName.isEmpty ? "qwen3.5-0.8b" : downloadedFileName)
            : inferenceModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: Any] = [
            "model": model,
            "temperature": 0.4,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw NSError(domain: "FoxMemoryLLM", code: -2, userInfo: [NSLocalizedDescriptionKey: "推理服务未返回有效 HTTP 响应"])
        }
        guard (200...299).contains(http.statusCode) else {
            let errBody = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw NSError(domain: "FoxMemoryLLM", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "推理服务返回状态码 \(http.statusCode)：\(errBody)"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw NSError(domain: "FoxMemoryLLM", code: -3, userInfo: [NSLocalizedDescriptionKey: "推理服务返回格式不支持（缺少 choices[0].message.content）"])
        }
        let finalText = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finalText.isEmpty {
            onUpdate?(finalText)
        }
        return finalText
    }

    func testInferenceConnection() {
        guard resolvedChatCompletionsURL != nil else {
            inferenceTestStatus = "请先填写有效的 HTTPS 或局域网推理服务地址"
            return
        }
        isTestingInference = true
        inferenceTestStatus = "正在测试连接…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let reply = try await self.requestChatCompletion(
                    systemPrompt: "你是连接测试助手，请只回复 OK。",
                    userPrompt: "ping"
                )
                await MainActor.run {
                    self.isTestingInference = false
                    self.inferenceTestStatus = "连接成功：\(reply.prefix(40))"
                }
            } catch {
                await MainActor.run {
                    self.isTestingInference = false
                    self.inferenceTestStatus = "连接失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func isASRFileName(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        if TimeTravelModelRecommendation.curatedASR.contains(where: { rec in
            let urlName = URL(string: rec.downloadURL)?.lastPathComponent.lowercased() ?? ""
            return (!urlName.isEmpty && lower == urlName) || lower.contains(rec.id.lowercased())
        }) {
            return true
        }
        return lower.hasSuffix(".onnx")
            || lower.contains("whisper")
            || lower.contains("sensevoice")
            || lower.contains("paraformer")
            || lower.contains("funasr")
            || lower.contains("moonshine")
            || lower.contains("asr")
    }

    func selectPreset(_ model: TimeTravelModelRecommendation, autoStartDownload: Bool = false) {
        selectedModelId = model.id
        customURLString = model.downloadURL
        sizeCheckMessage = nil
        if autoStartDownload {
            startDownloadCustomModel()
        }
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
                    if force {
                        self.updateCheckMessage = "暂无法连接模型元数据接口，稍后再试。"
                    }
                    return
                }

                var newUpdated = self.updatedModelIds
                for (id, token) in fetched {
                    self.latestVersions[id] = token
                    if baselineEmpty {
                        self.knownVersions[id] = token
                    } else if let known = self.knownVersions[id] {
                        if known != token {
                            newUpdated.insert(id)
                        }
                    } else {
                        self.knownVersions[id] = token
                    }
                }

                self.updatedModelIds = newUpdated
                UserDefaults.standard.set(self.knownVersions, forKey: Keys.knownVersions)
                UserDefaults.standard.set(self.latestVersions, forKey: Keys.latestVersions)
                UserDefaults.standard.set(Array(self.updatedModelIds), forKey: Keys.updatedModelIds)

                if newUpdated.isEmpty {
                    self.updateCheckMessage = "已检测 \(successCount) 个预置模型，当前均为最新版本。"
                } else {
                    self.updateCheckMessage = "检测到 \(newUpdated.count) 个模型有新版本发布，可在下方按需更新。"
                }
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
        if updatedModelIds.isEmpty {
            updateCheckMessage = "所有模型更新提示已清除。"
        }
    }

    func markAllUpdatesSeen() {
        for (id, latest) in latestVersions {
            knownVersions[id] = latest
        }
        updatedModelIds.removeAll()
        UserDefaults.standard.set(knownVersions, forKey: Keys.knownVersions)
        UserDefaults.standard.set([], forKey: Keys.updatedModelIds)
        updateCheckMessage = "已标记当前版本为已知最新。"
    }

    func shortVersionLabel(for modelId: String) -> String? {
        guard let raw = latestVersions[modelId], !raw.isEmpty else { return nil }
        if raw.count >= 10, raw.contains("-") {
            return String(raw.prefix(10))
        }
        return String(raw.prefix(8))
    }

    func checkCustomURLSize() {
        let trimmed = customURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), (scheme == "https" || scheme == "http") else {
            checkedSizeBytes = nil
            sizeCheckIsWarning = true
            sizeCheckMessage = "请输入有效的 http/https 模型权重直链（如 .gguf / .safetensors / .bin）。"
            return
        }
        if scheme == "http" {
            sizeCheckIsWarning = true
            sizeCheckMessage = "提示：当前为非加密 HTTP 链接，建议优先使用 HTTPS 来源。"
        } else {
            sizeCheckIsWarning = false
            sizeCheckMessage = nil
        }

        isCheckingSize = true
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "HEAD"

        URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isCheckingSize = false
                if let error {
                    self.checkedSizeBytes = nil
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "检测失败：\(error.localizedDescription)"
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    self.checkedSizeBytes = nil
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "未收到有效响应，请确认链接可直接访问。"
                    return
                }
                guard (200...399).contains(http.statusCode) else {
                    self.checkedSizeBytes = nil
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "链接返回状态码 \(http.statusCode)，请检查权限或地址是否正确。"
                    return
                }
                let contentLength = http.expectedContentLength
                if contentLength <= 0 {
                    self.checkedSizeBytes = nil
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "服务器未提供 Content-Length，无法预先判断体积；手机端建议控制在 3 GB 以内。"
                    return
                }
                self.checkedSizeBytes = contentLength
                let formatted = ByteCountFormatter.string(fromByteCount: contentLength, countStyle: .file)
                if contentLength > Self.mobileWarningThresholdBytes {
                    self.sizeCheckIsWarning = true
                    self.sizeCheckMessage = "体积偏大（\(formatted)）：超过手机端建议上限 3 GB，可能导致内存不足或闪退。建议改用 Qwen3.5-0.8B / 2B 量化版。"
                } else {
                    self.sizeCheckIsWarning = (scheme == "http")
                    self.sizeCheckMessage = "检测到文件大小约 \(formatted)，适合当前移动端本地存放。"
                }
            }
        }.resume()
    }

    func startDownloadCustomModel() {
        let trimmed = customURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), (scheme == "https" || scheme == "http") else {
            downloadStatus = "无效的模型链接，无法开始下载。"
            return
        }
        cancelDownload()
        isDownloading = true
        downloadProgress = 0
        downloadedBytesWritten = 0
        expectedBytesTotal = 0
        downloadStatus = "正在连接并准备下载…"

        let fileName = url.lastPathComponent.isEmpty ? "custom_model.gguf" : url.lastPathComponent
        let destURL = modelsDirectoryURL.appendingPathComponent(fileName)

        let delegate = ModelDownloadDelegate(
            onProgress: { [weak self] written, total in
                Task { @MainActor [weak self] in
                    guard let self, self.isDownloading else { return }
                    self.downloadedBytesWritten = written
                    self.expectedBytesTotal = total
                    let wStr = ByteCountFormatter.string(fromByteCount: written, countStyle: .file)
                    if total > 0 {
                        let pct = min(1.0, max(0.0, Double(written) / Double(total)))
                        self.downloadProgress = pct
                        let tStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                        self.downloadStatus = "正在下载：\(wStr) / \(tStr)（\(Int(pct * 100))%）"
                    } else {
                        self.downloadStatus = "正在下载：已接收 \(wStr)"
                    }
                }
            },
            onFinished: { [weak self] tempURL, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.downloadDelegate = nil
                    self.downloadSession?.invalidateAndCancel()
                    self.downloadSession = nil
                    self.downloadTask = nil
                    self.isDownloading = false
                    if let error {
                        if (error as NSError).code != NSURLErrorCancelled {
                            self.downloadStatus = "下载失败：\(error.localizedDescription)"
                        }
                        return
                    }
                    guard let tempURL else {
                        self.downloadStatus = "下载未返回有效文件。"
                        return
                    }
                    do {
                        if FileManager.default.fileExists(atPath: destURL.path) {
                            try FileManager.default.removeItem(at: destURL)
                        }
                        try FileManager.default.moveItem(at: tempURL, to: destURL)
                        let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
                        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                        self.downloadProgress = 1.0
                        self.refreshDownloadedModels()
                        self.activateModel(fileName: fileName)
                        if let matched = TimeTravelModelRecommendation.curated.first(where: { $0.downloadURL == trimmed }) {
                            self.markModelSeen(matched.id)
                        }
                        let formatted = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                        self.downloadStatus = "下载完成并已启用：\(fileName)（\(formatted)）"
                    } catch {
                        self.downloadStatus = "保存失败：\(error.localizedDescription)"
                    }
                }
            }
        )
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: url)
        downloadDelegate = delegate
        downloadSession = session
        downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadDelegate = nil
        isDownloading = false
        downloadProgress = 0
        downloadedBytesWritten = 0
        expectedBytesTotal = 0
    }

    func refreshDownloadedModels() {
        let fm = FileManager.default
        let dir = modelsDirectoryURL
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            downloadedModels = []
            return
        }
        var items: [DownloadedModelFile] = []
        for url in urls {
            let name = url.lastPathComponent
            if name.hasSuffix(".tmp") || name.hasSuffix(".part") { continue }
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            if vals?.isRegularFile == false { continue }
            let size = Int64(vals?.fileSize ?? 0)
            let modified = vals?.contentModificationDate ?? Date.distantPast
            items.append(DownloadedModelFile(fileName: name, sizeBytes: size, modifiedAt: modified))
        }
        items.sort { $0.modifiedAt > $1.modifiedAt }
        downloadedModels = items
        if !downloadedFileName.isEmpty && !items.contains(where: { $0.fileName == downloadedFileName }) {
            downloadedFileName = ""
            downloadedFileSize = 0
        }
        if !downloadedASRFileName.isEmpty && !items.contains(where: { $0.fileName == downloadedASRFileName }) {
            downloadedASRFileName = ""
            downloadedASRFileSize = 0
        }
    }

    func activateModel(fileName: String) {
        let url = modelsDirectoryURL.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        if isASRFileName(fileName) {
            downloadedASRFileName = fileName
            downloadedASRFileSize = size
            downloadStatus = "已启用语音转文字模型：\(fileName)（可与时间旅行模型同时启用）"
        } else {
            downloadedFileName = fileName
            downloadedFileSize = size
            downloadStatus = "已启用时间旅行模型：\(fileName)（可与语音转文字模型同时启用）"
        }
    }

    func deleteModel(fileName: String) {
        let url = modelsDirectoryURL.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
        if downloadedFileName == fileName {
            downloadedFileName = ""
            downloadedFileSize = 0
        }
        if downloadedASRFileName == fileName {
            downloadedASRFileName = ""
            downloadedASRFileSize = 0
        }
        refreshDownloadedModels()
        downloadStatus = "已删除模型文件：\(fileName)"
    }

    func deleteDownloadedModel() {
        if !downloadedFileName.isEmpty {
            deleteModel(fileName: downloadedFileName)
        } else {
            downloadedFileName = ""
            downloadedFileSize = 0
            downloadStatus = "已清除本地模型权重。"
        }
    }
}

struct DownloadedModelFile: Identifiable {
    var id: String { fileName }
    let fileName: String
    let sizeBytes: Int64
    let modifiedAt: Date
}

private final class ModelDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Int64, Int64) -> Void
    private let onFinished: (URL?, Error?) -> Void
    private var copiedTempURL: URL?

    init(
        onProgress: @escaping (Int64, Int64) -> Void,
        onFinished: @escaping (URL?, Error?) -> Void
    ) {
        self.onProgress = onProgress
        self.onFinished = onFinished
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let stableTmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("foxmodel_\(UUID().uuidString).tmp")
        do {
            if FileManager.default.fileExists(atPath: stableTmp.path) {
                try FileManager.default.removeItem(at: stableTmp)
            }
            try FileManager.default.copyItem(at: location, to: stableTmp)
            copiedTempURL = stableTmp
        } catch {
            copiedTempURL = nil
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        onFinished(error == nil ? copiedTempURL : nil, error)
    }
}

// MARK: - Glowing Orb Button (Inspired by Fox.png)

struct TimeTravelOrbButton: View {
    var isRunning: Bool = false
    let action: () -> Void
    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            ZStack {
                // 使用单层 Canvas 绘制光晕、光环与球体，避免 iOS 液态玻璃工具栏下
                // RadialGradient + shadow + rotationEffect 动画触发的方形青色贴图闪烁。
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let outerR = min(size.width, size.height) * 0.46

                    // 1. 柔和径向光晕（严格限制在圆形边界内）
                    let haloRect = CGRect(
                        x: center.x - outerR,
                        y: center.y - outerR,
                        width: outerR * 2,
                        height: outerR * 2
                    )
                    ctx.fill(
                        Path(ellipseIn: haloRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color(red: 0.26, green: 0.85, blue: 0.84).opacity(isRunning ? 0.55 : 0.34),
                                Color(red: 0.04, green: 0.16, blue: 0.19).opacity(0.0)
                            ]),
                            center: center,
                            startRadius: 2,
                            endRadius: outerR
                        )
                    )

                    // 2. 倾斜星环（使用路径变换而非 View.rotationEffect，避免产生矩形离屏层）
                    var ringCtx = ctx
                    ringCtx.translateBy(x: center.x, y: center.y)
                    ringCtx.rotate(by: .degrees(-26))
                    let ringRect = CGRect(x: -11.5, y: -4.2, width: 23, height: 8.4)
                    ringCtx.stroke(
                        Path(ellipseIn: ringRect),
                        with: .linearGradient(
                            Gradient(colors: [
                                Color(red: 0.65, green: 0.95, blue: 0.93).opacity(0.92),
                                Color(red: 0.26, green: 0.85, blue: 0.84).opacity(0.40),
                                Color.white.opacity(0.95)
                            ]),
                            startPoint: CGPoint(x: -11.5, y: -4.2),
                            endPoint: CGPoint(x: 11.5, y: 4.2)
                        ),
                        lineWidth: 1.35
                    )

                    // 3. 球体核心
                    let sphereR: CGFloat = 7.6
                    let sphereRect = CGRect(
                        x: center.x - sphereR,
                        y: center.y - sphereR,
                        width: sphereR * 2,
                        height: sphereR * 2
                    )
                    ctx.fill(
                        Path(ellipseIn: sphereRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color.white,
                                Color(red: 0.90, green: 0.98, blue: 0.98),
                                Color(red: 0.26, green: 0.85, blue: 0.84),
                                Color(red: 0.06, green: 0.23, blue: 0.26)
                            ]),
                            center: CGPoint(x: center.x - sphereR * 0.26, y: center.y - sphereR * 0.28),
                            startRadius: 0.8,
                            endRadius: sphereR * 1.15
                        )
                    )
                }
                .frame(width: 32, height: 32)
                .scaleEffect(pulse ? 1.0 : 0.90)
            }
            .frame(width: 32, height: 32)
            .clipShape(Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("时间旅行光球")
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

// MARK: - Time Travel Sheet

struct TimeTravelSheet: View {
    var onSelectSession: ((ChatSession) -> Void)? = nil
    var onSelectMessageHit: ((GlobalSearchHit) -> Void)? = nil

    @EnvironmentObject var db: DatabaseManager
    @ObservedObject private var modelManager = TimeTravelModelManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var activeDates: [String] = []
    @State private var selectedDate: Date = Date()
    @State private var summary: TimeTravelDaySummary?
    @State private var aiSummaryText: String?
    @State private var aiSummaryError: String?
    @State private var isLoading = false
    @State private var hasLoadedDates = false
    @State private var showSettings = false
    @State private var showDayChatsSheet = false
    @State private var dayChatsDateKey: String? = nil
    @State private var travelTask: Task<Void, Never>? = nil
    @State private var suppressDateChangeCancel = false

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .current
        return f
    }()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroHeader

                    if !modelManager.isEnabled {
                        disabledNoticeCard
                    } else {
                        FoxMemoryChatQACard(
                            onJumpToDate: { dateKey in
                                dayChatsDateKey = dateKey
                                showDayChatsSheet = true
                            },
                            onSelectMessageHit: onSelectMessageHit
                        )
                        actionControlsCard
                        if isLoading && (aiSummaryText == nil || summary == nil) {
                            HStack(spacing: 10) {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(.teal)
                                    .modifier(PulseSymbolModifier(isActive: isLoading))
                                Text("Fox 正在翻阅那一天的记忆…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 28)
                            .transition(.opacity)
                        } else if let summary {
                            summaryResultCard(summary)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        } else if hasLoadedDates && activeDates.isEmpty {
                            Text("当前账号还没有可用于时间旅行的聊天记录。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 28)
                        } else if hasLoadedDates {
                            VStack(spacing: 8) {
                                Image(systemName: "calendar.badge.clock")
                                    .font(.title2)
                                    .foregroundStyle(.teal.opacity(0.8))
                                Text("请选择一个日期，或点击「时间裂缝」")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text("共检测到 \(activeDates.count) 个有聊天记录的日期")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .padding()
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: isLoading)
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: summary?.dateKey)
            .navigationTitle("时间旅行")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3")
                            if modelManager.availableUpdateCount > 0 {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 7, height: 7)
                            }
                        }
                    }
                    .accessibilityLabel("时间旅行设置")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    TimeTravelSettingsView()
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { showSettings = false }
                            }
                        }
                }
            }
            .task {
                await loadInitialDates()
            }
            .sheet(isPresented: $showDayChatsSheet) {
                if let dateKey = dayChatsDateKey ?? summary?.dateKey {
                    DayChatsListSheet(dateKey: dateKey) { session in
                        showDayChatsSheet = false
                        onSelectSession?(session)
                    }
                    .environmentObject(db)
                }
            }
        }
    }

    private var heroHeader: some View {
        HStack(spacing: 14) {
            TimeTravelOrbButton(isRunning: isLoading) {}
                .scaleEffect(1.35)
                .allowsHitTesting(false)
                .frame(width: 48, height: 48)
                .compositingGroup()
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text("让 Fox 带你回到那一天")
                    .font(.headline)
                Text(modelManager.hasLocalModel
                     ? "本地离线分析 · 已启用模型 \(modelManager.downloadedFileName)"
                     : "未启用本地模型 · 仅显示当日消息统计")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding()
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.16, blue: 0.19).opacity(0.95),
                    Color(red: 0.06, green: 0.23, blue: 0.26).opacity(0.85)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var disabledNoticeCard: some View {
        VStack(spacing: 10) {
            Text("时间旅行功能当前已关闭")
                .font(.headline)
            Text("前往设置页的「时间旅行」选项重新开启。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("打开设置") { showSettings = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var actionControlsCard: some View {
        VStack(spacing: 12) {
            HStack {
                DatePicker("选择日期", selection: $selectedDate, displayedComponents: .date)
                    .labelsHidden()
                    .onChange(of: selectedDate) { _, _ in
                        if suppressDateChangeCancel {
                            suppressDateChangeCancel = false
                            return
                        }
                        if isLoading || travelTask != nil {
                            travelTask?.cancel()
                            travelTask = nil
                            isLoading = false
                        }
                    }
                Spacer()
                Text(activeDates.isEmpty ? "暂无记录日期" : "共 \(activeDates.count) 天有记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button {
                    guard !isLoading else { return }
                    let key = Self.dayFormatter.string(from: selectedDate)
                    startTravelTask(dateKey: key)
                } label: {
                    Group {
                        if isLoading {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("穿梭中")
                            }
                        } else {
                            Label("回到那一天", systemImage: "calendar.badge.clock")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.11, green: 0.56, blue: 0.58))
                .disabled(isLoading)

                Button {
                    guard !isLoading else { return }
                    jumpRandomDay()
                } label: {
                    Group {
                        if isLoading {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("穿梭中")
                            }
                        } else {
                            Label("时间裂缝", systemImage: "sparkles")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(activeDates.isEmpty || isLoading)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func summaryResultCard(_ item: TimeTravelDaySummary) -> some View {
        let hasModel = modelManager.hasLocalModel
        let hasAI = aiSummaryText != nil
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(item.dateKey)
                    .font(.title3.bold())
                Spacer()
                if hasAI {
                    Text("AI 推理 · \(modelManager.tone.title)")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(red: 0.26, green: 0.85, blue: 0.84).opacity(0.18))
                        .foregroundStyle(Color(red: 0.08, green: 0.45, blue: 0.47))
                        .clipShape(Capsule())
                } else if hasModel {
                    Text("本地模板 · \(modelManager.tone.title)")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16))
                        .foregroundStyle(Color.orange)
                        .clipShape(Capsule())
                } else {
                    Text("仅统计模式")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill))
                        .foregroundStyle(.secondary)
                        .clipShape(Capsule())
                }
            }

            if let aiText = aiSummaryText {
                Text(aiText)
                    .font(.body)
                    .lineSpacing(4)
            } else if hasModel {
                Text(item.buildPositiveSummary(tone: modelManager.tone))
                    .font(.body)
                    .lineSpacing(4)
                if let aiErr = aiSummaryError {
                    Text("AI 推理未完成（\(aiErr)），当前回退为本地统计模板。")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else if !modelManager.hasInferenceEndpoint {
                    Text("请先在设置中下载并启用任意 .gguf 本地模型，即可直接使用端侧 Metal 离线推理。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("未启用本地模型或推理服务，当前仅展示该日期的消息统计。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button {
                showDayChatsSheet = true
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        metricPill("总消息", "\(item.totalMessages)")
                        metricPill("我发送", "\(item.sentByMe)")
                        metricPill("收到", "\(item.received)")
                        metricPill("会话", "\(item.activeSessionCount)")
                    }
                    HStack {
                        Text("点击查看 \(item.dateKey) 的全部聊天列表")
                            .font(.caption2)
                            .foregroundStyle(.teal)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.teal)
                    }
                }
            }
            .buttonStyle(.plain)

            if item.totalMediaCount > 0 || item.totalSpecialCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当日媒体、语音与特殊消息统计")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 6)], alignment: .leading, spacing: 6) {
                        if item.imageCount > 0 { mediaTag("图片 \(item.imageCount)", icon: "photo") }
                        if item.videoCount > 0 { mediaTag("视频 \(item.videoCount)", icon: "video") }
                        if item.voiceCount > 0 {
                            let dur = item.formattedVoiceDuration()
                            mediaTag(dur.isEmpty ? "语音 \(item.voiceCount)" : "语音 \(item.voiceCount) (\(dur))", icon: "waveform")
                        }
                        if item.emojiCount > 0 { mediaTag("表情 \(item.emojiCount)", icon: "face.smiling") }
                        if item.linkQuoteCount > 0 { mediaTag("链接/引用 \(item.linkQuoteCount)", icon: "link") }
                        if item.fileCount > 0 { mediaTag("文件 \(item.fileCount)", icon: "doc") }
                        if item.redPacketTransferCount > 0 { mediaTag("红包/转账 \(item.redPacketTransferCount)", icon: "gift") }
                        if item.locationCount > 0 { mediaTag("位置 \(item.locationCount)", icon: "mappin.and.ellipse") }
                        if item.callCount > 0 { mediaTag("通话 \(item.callCount)", icon: "phone") }
                        if item.miniProgramCount > 0 { mediaTag("小程序 \(item.miniProgramCount)", icon: "app.dashed") }
                        if item.mergedForwardCount > 0 { mediaTag("合并转发 \(item.mergedForwardCount)", icon: "rectangle.stack") }
                        if item.channelsVideoCount > 0 { mediaTag("视频号 \(item.channelsVideoCount)", icon: "play.square") }
                        if item.contactCardCount > 0 { mediaTag("名片 \(item.contactCardCount)", icon: "person.crop.square") }
                        if item.patPatRecallCount > 0 { mediaTag("拍一拍/系统 \(item.patPatRecallCount)", icon: "bell.badge") }
                    }
                }
            }

            if hasModel && !item.voiceSampleLines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("语音消息摘录")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    ForEach(item.voiceSampleLines.prefix(4), id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(.primary.opacity(0.88))
                            .lineLimit(2)
                    }
                }
            }

            if hasModel && !item.specialMessageHighlights.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("特殊消息摘要")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    ForEach(item.specialMessageHighlights.prefix(6), id: \.self) { line in
                        Text("· \(line)")
                            .font(.footnote)
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(2)
                    }
                }
            }

            if !item.topContacts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("那天最常联系")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    ForEach(item.topContacts.prefix(5)) { contact in
                        HStack {
                            Text(contact.displayName)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                            Text("\(contact.messageCount) 条")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if contact.mediaCount > 0 {
                                Text("· \(contact.mediaCount) 媒体")
                                    .font(.caption)
                                    .foregroundStyle(.teal)
                            }
                        }
                    }
                }
            }

            if hasModel && !item.sampleLines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("拾起的对话碎片（仅本地展示）")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    ForEach(item.sampleLines.prefix(4), id: \.self) { line in
                        Text("“\(line)”")
                            .font(.footnote)
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func metricPill(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func mediaTag(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.teal.opacity(0.12))
            .foregroundStyle(.teal)
            .clipShape(Capsule())
    }

    private func loadInitialDates() async {
        let dates = await db.fetchActiveDates()
        activeDates = dates
        hasLoadedDates = true
        // 默认不自动分析任何日期，仅记录默认可选日期，等待用户主动选择或点击「时间裂缝」
        if let first = dates.first, let d = Self.dayFormatter.date(from: first) {
            selectedDate = d
        }
    }

    private func startTravelTask(dateKey: String) {
        travelTask?.cancel()
        travelTask = Task {
            await analyze(dateKey: dateKey)
            await MainActor.run {
                travelTask = nil
            }
        }
    }

    private func jumpRandomDay() {
        guard let pick = activeDates.randomElement() else { return }
        if let d = Self.dayFormatter.date(from: pick) {
            suppressDateChangeCancel = true
            selectedDate = d
        }
        startTravelTask(dateKey: pick)
    }

    private func analyze(dateKey: String) async {
        guard let d = Self.dayFormatter.date(from: dateKey) else { return }
        isLoading = true
        aiSummaryText = nil
        aiSummaryError = nil
        let cal = Calendar.current
        let start = Int64(cal.startOfDay(for: d).timeIntervalSince1970)
        let end = start + 86400
        let result = await db.fetchDayArchive(dateKey: dateKey, dayStartSec: start, dayEndSec: end)
        if Task.isCancelled { return }
        summary = result
        if modelManager.hasInferenceEndpoint && result.totalMessages > 0 {
            do {
                let prompt = result.buildModelPrompt(tone: modelManager.tone)
                let reply = try await modelManager.requestChatCompletion(
                    systemPrompt: "你是擅长深度理解并提炼日常对话的记忆总结助手。你的任务是对当天的聊天内容进行归纳与总结，绝不能写成流水账或逐条搬运原话。如果当天只是日常琐事或事情不多，请简短概括；只在对话中真的存在可察觉的情绪表达时，才自然地分析情绪与氛围，没有就不要硬凑。全文必须以第一人称“我”指代用户本人（避免出现“你”“您”“用户”），语言自然流畅，像我自己在回望那一天。禁止任何自我介绍或“以XX口吻”开场，不要编造未出现的事实。",
                    userPrompt: prompt,
                    onUpdate: { partial in
                        Task { @MainActor in
                            if !Task.isCancelled && isLoading {
                                aiSummaryText = partial
                            }
                        }
                    }
                )
                if Task.isCancelled { return }
                aiSummaryText = reply
            } catch {
                if Task.isCancelled { return }
                aiSummaryError = error.localizedDescription
            }
        }
        if !Task.isCancelled {
            isLoading = false
        }
    }
}

// MARK: - Settings View (Non-popup Update Notification)

struct TimeTravelSettingsView: View {
    @ObservedObject private var modelManager = TimeTravelModelManager.shared
    @State private var pendingDeleteModelFileName: String?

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
                Section("模型更新提示") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                .foregroundStyle(.orange)
                            Text("检测到 \(modelManager.availableUpdateCount) 个预置模型有新版本发布")
                                .font(.subheadline.bold())
                        }
                        Text("预置链接始终指向各仓库最新 Release（resolve/main）。可点击下方对应模型的「下载最新」更新，或先忽略此提示。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("我知道了") {
                                modelManager.markAllUpdatesSeen()
                            }
                            .buttonStyle(.bordered)
                            Spacer()
                            Button("重新检测") {
                                modelManager.checkForModelUpdatesIfNeeded(force: true)
                            }
                            .disabled(modelManager.isCheckingUpdates)
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section {
                TextField("粘贴模型权重直链（如 .gguf / .bin HTTPS URL）", text: $modelManager.customURLString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                HStack {
                    Button {
                        modelManager.checkCustomURLSize()
                    } label: {
                        if modelManager.isCheckingSize {
                            ProgressView()
                        } else {
                            Text("检测文件大小")
                        }
                    }
                    .disabled(modelManager.isCheckingSize || modelManager.customURLString.trimmingCharacters(in: .whitespaces).isEmpty)

                    Spacer()

                    if modelManager.isDownloading {
                        Button("取消下载", role: .destructive) {
                            modelManager.cancelDownload()
                        }
                    } else {
                        Button("下载到本地") {
                            modelManager.startDownloadCustomModel()
                        }
                        .disabled(modelManager.customURLString.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                if let msg = modelManager.sizeCheckMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(modelManager.sizeCheckIsWarning ? .orange : .green)
                }

                if modelManager.isDownloading {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: modelManager.downloadProgress)
                            .progressViewStyle(.linear)
                        HStack {
                            Text(modelManager.downloadStatus ?? "正在下载模型…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if modelManager.expectedBytesTotal > 0 {
                                Text("\(Int(modelManager.downloadProgress * 100))%")
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundStyle(.teal)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                } else if let status = modelManager.downloadStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !modelManager.downloadedModels.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        let llmLabel = modelManager.downloadedFileName.isEmpty ? "未启用" : modelManager.downloadedFileName
                        let asrLabel = modelManager.downloadedASRFileName.isEmpty ? "未启用" : modelManager.downloadedASRFileName
                        Text("当前已启用（可同时开启）：时间旅行：\(llmLabel) · 语音转文字：\(asrLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        Text("已下载模型（按类型独立启用）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(modelManager.downloadedModels) { file in
                            let isASR = modelManager.isASRFileName(file.fileName)
                            let isActive = isASR
                                ? (modelManager.downloadedASRFileName == file.fileName)
                                : (modelManager.downloadedFileName == file.fileName)
                            let roleText = isASR ? "语音转文字" : "时间旅行"
                            let roleColor: Color = isASR ? .indigo : .teal

                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(file.fileName)
                                            .font(.footnote.bold())
                                            .lineLimit(1)
                                        Text(roleText)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(roleColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(roleColor.opacity(0.14), in: Capsule())
                                    }
                                    Text("\(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file)) · 已下载")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isActive {
                                    Label("已启用", systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.green)
                                } else {
                                    Button("启用") {
                                        modelManager.activateModel(fileName: file.fileName)
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.teal)
                                }
                                Button("删除", role: .destructive) {
                                    pendingDeleteModelFileName = file.fileName
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(.red)
                            }
                            .contentShape(Rectangle())
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("模型下载（默认指向最新 Release）")
            } footer: {
                Text("移动端建议下载体积不超过 3 GB 的 4-bit 量化模型（如 GGUF）。应用内不捆绑大体积权重，避免安装包臃肿及存储浪费。未启用本地模型时，时间旅行仅显示消息统计。")
            }
            .alert(
                "确认删除模型？",
                isPresented: Binding(
                    get: { pendingDeleteModelFileName != nil },
                    set: { if !$0 { pendingDeleteModelFileName = nil } }
                ),
                presenting: pendingDeleteModelFileName
            ) { fileName in
                Button("取消", role: .cancel) {
                    pendingDeleteModelFileName = nil
                }
                Button("确认删除", role: .destructive) {
                    modelManager.deleteModel(fileName: fileName)
                    pendingDeleteModelFileName = nil
                }
            } message: { fileName in
                Text("将永久删除本地模型文件「\(fileName)」，删除后需重新下载才能使用。")
            }

            Section {
                HStack {
                    Button {
                        modelManager.checkForModelUpdatesIfNeeded(force: true)
                    } label: {
                        HStack(spacing: 6) {
                            if modelManager.isCheckingUpdates {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(modelManager.isCheckingUpdates ? "正在检测更新…" : "立即检查更新")
                        }
                    }
                    .disabled(modelManager.isCheckingUpdates)
                    Spacer()
                    if let d = modelManager.lastUpdateCheckDate {
                        Text("上次：\(d.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if let msg = modelManager.updateCheckMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(modelManager.availableUpdateCount > 0 ? Color.orange : Color.secondary)
                }

                ForEach(TimeTravelModelRecommendation.curated, id: \.id) { m in
                    modelRow(m)
                }
            } header: {
                Text("预置推荐模型（5 款，最新 Release 直链）")
            }

            Section("语音转文字模型（ASR，独立下载与更新）") {
                Text("纯文本模型（Qwen3.5）无法直接听取原始音频，如需离线转写无 <voicetrans> 的聊天语音，建议配置下方轻量 ASR 模型：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(TimeTravelModelRecommendation.curatedASR, id: \.id) { asr in
                    let isSelected = modelManager.selectedASRModelId == asr.id
                    let hasUpdate = modelManager.updatedModelIds.contains(asr.id)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(asr.name).font(.subheadline.weight(.semibold))
                            Spacer()
                            if isSelected {
                                Text("当前选用")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.teal)
                            }
                            if hasUpdate {
                                Text("有新版本")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text("\(asr.badge) · \(asr.quantizedSizeLabel) · \(asr.modalities)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(asr.features)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("建议：\(asr.advice) · 许可：\(asr.license)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        HStack(spacing: 12) {
                            Button(isSelected ? "已设为默认" : "设为默认 ASR") {
                                modelManager.selectASRModel(asr)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            if let url = URL(string: asr.repoURL) {
                                Link("打开仓库 / 下载", destination: url).font(.caption)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            Section {
                TextField("推理服务 Base URL（如局域网 llama-server / Ollama /v1）", text: $modelManager.inferenceBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("模型名称（留空则默认使用已启用文件名）", text: $modelManager.inferenceModelName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Key（本地服务可留空）", text: $modelManager.inferenceAPIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Button {
                        modelManager.testInferenceConnection()
                    } label: {
                        if modelManager.isTestingInference {
                            ProgressView()
                        } else {
                            Text("测试推理连接")
                        }
                    }
                    .disabled(modelManager.isTestingInference || modelManager.inferenceBaseURL.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    if modelManager.hasInferenceEndpoint {
                        Label("已配置", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                if let status = modelManager.inferenceTestStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(status.hasPrefix("连接成功") ? Color.green : Color.secondary)
                }
            } header: {
                Text("推理服务连接（可选 · OpenAI 兼容）")
            } footer: {
                Text("已集成 llama.xcframework（Metal 加速）。下载并启用本地 .gguf 模型后，将直接在本机进程内纯离线推理，无需连接互联网。如需改用外部推理服务，也可在此填写 OpenAI 兼容的 /v1/chat/completions 地址。")
            }

            Section("隐私与合规说明") {
                Text("所有聊天记录、语音转写与特殊消息分析均在设备本地离线完成，不会上传任何对话内容。启动时的模型更新检测仅向 Hugging Face 公开 API 请求模型版本号元数据。预置推荐仅包含允许商用的开源模型（Apache 2.0 / MIT / FunASR v1.1）；用户自行通过链接添加的模型不受此限制。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("时间旅行")
        .onAppear {
            modelManager.checkForModelUpdatesIfNeeded()
        }
    }

    @ViewBuilder
    private func modelRow(_ m: TimeTravelModelRecommendation) -> some View {
        let hasUpdate = modelManager.updatedModelIds.contains(m.id)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(m.name)
                    .font(.subheadline.bold())
                if hasUpdate {
                    Text("有新版本")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
                }
                Spacer()
                Text(m.badge)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(m.isCommercialFriendly ? Color.teal.opacity(0.15) : Color.orange.opacity(0.15))
                    .foregroundStyle(m.isCommercialFriendly ? .teal : .orange)
                    .clipShape(Capsule())
            }
            Text("\(m.params) · \(m.quantizedSizeLabel) · \(m.ramRequirement) · \(m.license)")
                .font(.caption)
                .foregroundStyle(m.isCommercialFriendly ? Color.secondary : Color.orange)
            Text("能力：\(m.modalities)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("特点：\(m.features)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("建议：\(m.advice)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let ver = modelManager.shortVersionLabel(for: m.id) {
                Text("远端最新标识：\(ver)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            HStack(spacing: 12) {
                Button(hasUpdate ? "下载最新" : "使用此链接") {
                    modelManager.selectPreset(m, autoStartDownload: hasUpdate)
                }
                .font(.caption.bold())
                .buttonStyle(.bordered)
                .tint(hasUpdate ? .orange : .teal)

                if let url = URL(string: m.repoURL) {
                    Link("查看仓库", destination: url)
                        .font(.caption)
                }
                Spacer()
                if hasUpdate {
                    Button("忽略") {
                        modelManager.markModelSeen(m.id)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
    }
}

private struct PulseSymbolModifier: ViewModifier {
    let isActive: Bool

    func body(content: Content) -> some View {
        content.symbolEffect(.pulse, isActive: isActive)
    }
}


// MARK: - Natural-Language Orb Q&A Card

private struct FoxMemoryChatQACard: View {
    @EnvironmentObject var db: DatabaseManager
    @ObservedObject private var modelManager = TimeTravelModelManager.shared
    @ObservedObject private var memoryIndex = MemoryIndexManager.shared
    let onJumpToDate: (String) -> Void
    var onSelectMessageHit: ((GlobalSearchHit) -> Void)? = nil

    @State private var question = ""
    @State private var isSearching = false
    @State private var statusHint: String = "Fox 正在检索本地聊天记录…"
    @State private var lastAnswer: FoxMemoryQAResult?
    @State private var aiAnswerText: String?
    @State private var aiErrorText: String?

    private let presets: [String] = [
        "我上次生病是什么时候？",
        "我聊得最多的是哪一天？",
        "帮我找一下上次提到的体检/医院",
        "我最常联系谁？"
    ]

    private static let hitTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .current
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("问问 Fox（自然语言对话）", systemImage: "bubble.left.and.text.bubble.right.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.teal)
                    .modifier(PulseSymbolModifier(isActive: isSearching))
                Spacer()
                Text(modelManager.hasInferenceEndpoint ? "AI 记忆检索" : "本地段落检索")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(modelManager.hasInferenceEndpoint ? Color.teal : Color.secondary)
            }

            HStack(spacing: 8) {
                if memoryIndex.isIndexing {
                    ProgressView(value: memoryIndex.progress)
                        .tint(.teal)
                        .frame(maxWidth: 90)
                    Text(memoryIndex.statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("取消") {
                        memoryIndex.cancelIndexing()
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                } else {
                    Image(systemName: memoryIndex.chunkCount > 0 ? "brain.head.profile" : "sparkle.magnifyingglass")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                    Text(memoryIndex.statusText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(memoryIndex.chunkCount > 0 ? "重建索引" : "建立索引") {
                        memoryIndex.rebuildIndex(db: db, embeddingModelURL: modelManager.localEmbeddingModelURL)
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.teal)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.teal.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .onAppear {
                memoryIndex.refreshStats(accountId: db.activeAccountId)
                if memoryIndex.chunkCount == 0 && !memoryIndex.isIndexing && !db.sessions.isEmpty {
                    memoryIndex.startIncrementalIndex(db: db, embeddingModelURL: modelManager.localEmbeddingModelURL)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { p in
                        Button {
                            question = p
                            askFox(p)
                        } label: {
                            Text(p)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.teal.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("比如：我上次生病是什么时候？", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { askFox(question) }
                Button {
                    askFox(question)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(question.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.teal)
                }
                .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
            }

            if isSearching && (aiAnswerText == nil || aiAnswerText?.isEmpty == true) {
                ProgressView(statusHint)
                    .font(.caption)
            }

            if let res = lastAnswer, !res.answer.isEmpty || (aiAnswerText != nil && !(aiAnswerText!.isEmpty)) {
                VStack(alignment: .leading, spacing: 10) {
                    if let aiText = aiAnswerText, !aiText.isEmpty {
                        Text(aiText)
                            .font(.subheadline)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                        if isSearching {
                            Text("正在继续生成完整回答…")
                                .font(.caption2)
                                .foregroundStyle(.teal)
                        }
                    } else {
                        Text(res.answer)
                            .font(.subheadline)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }

                    if let aiErr = aiErrorText {
                        Text("AI 推理失败（\(aiErr)），当前展示本地检索结果。")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    if !res.matchedHits.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("相关聊天记录（点击进入对话）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(res.matchedHits.sorted { $0.message.createTime > $1.message.createTime }.prefix(8)) { hit in
                                NavigationLink {
                                    ChatDetailView(session: hit.session)
                                } label: {
                                    HStack(alignment: .top, spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(Self.hitTimeFormatter.string(from: hit.message.date)) · \(hit.session.title)（\(hit.message.isFromMe ? "我" : "对方")）")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.teal)
                                                .lineLimit(1)
                                            Text(SpecialMessageParser.searchPreviewText(for: hit.message.content))
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                            .padding(.top, 4)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if !res.matchedSnippets.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(res.matchedSnippets.prefix(6), id: \.self) { s in
                                Text("• \(s)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: aiAnswerText ?? lastAnswer?.answer)
        .padding()
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.teal.opacity(0.2), lineWidth: 1)
        )
    }

    private func askFox(_ q: String) {
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        statusHint = modelManager.hasInferenceEndpoint ? "Fox 正在理解问题并提取检索关键词…" : "Fox 正在翻找本地记忆…"
        aiAnswerText = nil
        aiErrorText = nil
        lastAnswer = nil

        Task {
            var extractedKeywords: [String]? = nil
            let isAggregateQuery = trimmed.contains("聊得最多") || trimmed.contains("话最多") || trimmed.contains("最热闹")
                || trimmed.contains("最常联系") || trimmed.contains("联系最多") || trimmed.contains("聊天最多的人")

            if modelManager.hasInferenceEndpoint && !isAggregateQuery {
                let kwPrompt = """
                用户想在聊天记录中查找问题：\(trimmed)
                请提取 1 到 4 个最有可能出现在原始聊天记录里的简短中文或英文搜索关键词（例如问“我上次生病是什么时候”，可以输出：生病 发烧 感冒 医院 药）。
                只输出关键词，用空格分隔，不要解释，不要加标点或序号。
                """
                if let rawKW = try? await modelManager.requestChatCompletion(
                    systemPrompt: "你是聊天记录检索关键词提取器。只输出以空格分隔的简短关键词。",
                    userPrompt: kwPrompt
                ) {
                    let kwStop: Set<String> = [
                        "我", "你", "他", "她", "它", "上次", "最近", "时候", "什么时候", "哪天", "哪里",
                        "怎么", "什么", "哪些", "帮我", "找一下", "查一下", "聊天", "记录", "对话", "消息",
                        "一下", "之前", "以前", "今天", "昨天", "去年", "今年", "的", "了", "吗", "呢"
                    ]
                    let cleaned = rawKW
                        .replacingOccurrences(of: "[,，、。；;：:\"'`\\n\\r\\t]+", with: " ", options: .regularExpression)
                        .split(whereSeparator: { $0.isWhitespace })
                        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && $0.count >= 2 && $0.count <= 12 && !kwStop.contains($0) }
                    if !cleaned.isEmpty {
                        extractedKeywords = Array(cleaned.prefix(5))
                    }
                }
            }

            await MainActor.run {
                statusHint = modelManager.hasInferenceEndpoint
                    ? "Fox 正在搜索过往聊天记录…"
                    : "Fox 正在翻找本地记忆…"
            }

            let fallbackKeywords = extractedKeywords ?? trimmed
                .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                .filter { !$0.isEmpty }
            let memoryOut: MemorySearchOutput? = isAggregateQuery
                ? nil
                : await memoryIndex.search(
                    db: db,
                    query: trimmed,
                    keywords: fallbackKeywords,
                    embeddingModelURL: modelManager.localEmbeddingModelURL,
                    limit: 8
                )

            let result: FoxMemoryQAResult
            if let mem = memoryOut, (!mem.contextSnippets.isEmpty || mem.answerHint != nil) {
                let modeLabel = mem.usedStructuredQuery
                    ? "结构化记录"
                    : (mem.usedVectorSearch ? "语义向量 + 段落上下文" : "段落上下文")
                let defaultAns = mem.answerHint ?? "我从本地记忆库中通过「\(modeLabel)」找到了 \(mem.matchedHits.count) 段最相关的对话。点击下方记录可直接进入对应对话。"
                result = FoxMemoryQAResult(
                    answer: defaultAns,
                    suggestedDateKeys: mem.suggestedDateKeys,
                    matchedSnippets: mem.contextSnippets,
                    matchedHits: mem.matchedHits
                )
            } else {
                result = await db.searchArchiveForMemory(
                    query: trimmed,
                    keywordsOverride: extractedKeywords,
                    limit: 16
                )
            }

            await MainActor.run {
                lastAnswer = result
                if modelManager.hasInferenceEndpoint {
                    statusHint = "Fox 正在分析匹配到的聊天记录…"
                }
            }

            var generated: String?
            var errMsg: String?
            if modelManager.hasInferenceEndpoint {
                let snippetsText = result.matchedSnippets.prefix(14).map { "- \($0)" }.joined(separator: "\n")
                let datesText = result.suggestedDateKeys.isEmpty ? "无" : result.suggestedDateKeys.joined(separator: "、")
                let systemPrompt = """
                你是 FoxMemory 的本地记忆分析助手，能直接理解自然语言提问，阅读提供的真实微信聊天记录片段，用自然、清晰、有条理的简体中文回答。
                严格遵守：
                - 称谓统一使用第一人称“我”来指代用户本人（例如“我上次……”“我在 2021-11-17 提到……”），禁止使用“你”“您”或“用户”来称呼我，营造第一视角的记忆回溯体验。
                - 直接回答核心问题（如时间、原因、结论、过程、人物关系），自然流畅地叙述，不要机械罗列关键词统计或条目数量。
                - 严格依据聊天记录中真实出现的内容，必要时引用关键原话或具体日期，绝不编造。
                - 不要进行自我介绍或开场客套；如果证据不足，直接说明哪些信息无法确认并给出更合适的提问方向。
                """
                let userPrompt = """
                我的问题：\(trimmed)
                相关日期：\(datesText)
                检索到的真实聊天记录片段：
                \(snippetsText.isEmpty ? "（未检索到直接相关的聊天记录）" : snippetsText)

                请理解我的问题意图，结合以上聊天记录进行分析，并全程以第一人称“我”指代我本人，直接用自然语言写出回答。
                """
                do {
                    generated = try await modelManager.requestChatCompletion(
                        systemPrompt: systemPrompt,
                        userPrompt: userPrompt,
                        onUpdate: { partial in
                            Task { @MainActor in
                                aiAnswerText = partial
                            }
                        }
                    )
                } catch {
                    errMsg = error.localizedDescription
                }
            }

            await MainActor.run {
                aiAnswerText = generated ?? aiAnswerText
                aiErrorText = errMsg
                isSearching = false
            }
        }
    }
}

private struct DayChatsListSheet: View {
    let dateKey: String
    var onSelectSession: ((ChatSession) -> Void)? = nil

    @EnvironmentObject var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("foxmemory.bgColor") private var bgColorHex: String = "default"
    @AppStorage("foxmemory.textColor") private var textColorHex: String = "auto"

    @State private var entries: [DayChatSessionEntry] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载 \(dateKey) 的会话列表…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entries.isEmpty {
                    ContentUnavailableView(
                        "当天暂无聊天",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("未在 \(dateKey) 找到任何消息记录。")
                    )
                } else {
                    let titleColor = ThemePalette.primaryTextColor(for: textColorHex, bgHex: bgColorHex)
                    List(entries) { entry in
                        NavigationLink {
                            ChatDetailView(session: entry.session)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.session.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(titleColor)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text("\(entry.messageCount) 条消息")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if entry.mediaCount > 0 {
                                            Text("· \(entry.mediaCount) 条媒体")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Spacer()
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("\(dateKey) 聊天列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                isLoading = true
                entries = await db.fetchSessionsOnDate(dateKey: dateKey)
                isLoading = false
            }
        }
    }
}
