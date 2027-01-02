import Foundation

struct ParsedLocationMessage {
    let latitude: Double
    let longitude: Double
    let poiName: String?
    let address: String?

    var displayTitle: String {
        if let p = poiName?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            return p
        }
        if let a = address?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
            return a
        }
        return "位置共享"
    }

    var latitudeText: String { String(format: "%.6f", latitude) }
    var longitudeText: String { String(format: "%.6f", longitude) }

    var appleMapsURL: URL? {
        var comps = URLComponents()
        comps.scheme = "maps"
        comps.queryItems = [
            URLQueryItem(name: "ll", value: "\(latitudeText),\(longitudeText)"),
            URLQueryItem(name: "q", value: displayTitle)
        ]
        return comps.url
    }

    var appleMapsWebURL: URL? {
        var comps = URLComponents(string: "https://maps.apple.com/")
        comps?.queryItems = [
            URLQueryItem(name: "ll", value: "\(latitudeText),\(longitudeText)"),
            URLQueryItem(name: "q", value: displayTitle)
        ]
        return comps?.url
    }
}

struct ParsedVoIPMessage {
    let displayText: String
    let isVideo: Bool
}

struct ParsedQuoteMessage {
    let quotedText: String
    let replyText: String
    var refServerId: String? = nil
    var refCreateTime: Int64? = nil
    var refLocalType: Int? = nil
    var refTimestampHint: Int64? = nil
    var refContentHint: String? = nil
}

enum TransferDirection {
    case received
    case sent
    case returned
    case unknown
}

struct ParsedTransferMessage {
    let direction: TransferDirection
    let amount: String?
    let title: String
    let subtitle: String
}

struct ParsedRedPacketMessage {
    let title: String
    let subtitle: String
}

struct ParsedLinkMessage {
    let title: String
    let details: String
    let url: URL
    let hostLabel: String
}

enum ParsedSpecialMessage {
    case location(ParsedLocationMessage)
    case quote(ParsedQuoteMessage)
    case transfer(ParsedTransferMessage)
    case redPacket(ParsedRedPacketMessage)
    case linkCard(ParsedLinkMessage)
    case voip(ParsedVoIPMessage)
    case cleanText(String)
    case plain
}

enum SpecialMessageParser {
    static func searchPreviewText(for raw: String, localType: Int = 0) -> String {
        switch parse(raw, localType: localType) {
        case .quote(let quote):
            let reply = quote.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
            let quoted = quote.quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !reply.isEmpty && !quoted.isEmpty {
                return "\(reply)（引用：\(quoted)）"
            }
            return reply.isEmpty ? quoted : reply
        case .transfer(let transfer):
            return "\(transfer.title) · \(transfer.subtitle)"
        case .redPacket(let packet):
            return packet.subtitle.isEmpty ? packet.title : "\(packet.title) · \(packet.subtitle)"
        case .linkCard(let link):
            return link.details.isEmpty ? link.title : "\(link.title) · \(link.details)"
        case .location(let loc):
            return loc.poiName ?? loc.address ?? "[位置]"
        case .voip(let call):
            return call.displayText
        case .cleanText(let cleaned):
            return WeChatEmojiMapper.replace(in: cleaned)
        case .plain:
            return WeChatEmojiMapper.replace(in: raw)
        }
    }

    /// Strip leading WeChat group chat sender prefix such as `wxid_xxx:\n` or `alias:\n`.
    static func stripGroupSenderPrefix(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"^(?!(?:https?|ftp):)[A-Za-z0-9_@.-]{3,64}:\r?\n"#,
            options: [.caseInsensitive]
        ) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    static func parse(_ raw: String, localType: Int = 0) -> ParsedSpecialMessage {
        let trimmed = stripGroupSenderPrefix(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plain }

        if trimmed.contains("<") {
            if trimmed.contains("<location ") || trimmed.contains("<location>") {
                let hasReplyAfterMsg: Bool = {
                    guard let msgEnd = trimmed.range(of: "</msg>", options: [.caseInsensitive, .backwards]) else {
                        return false
                    }
                    return !trimmed[msgEnd.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }()
                if !hasReplyAfterMsg, let loc = parseLocation(trimmed) {
                    return .location(loc)
                }
            }
            if trimmed.lowercased().contains("<voipmsg") || trimmed.contains("<VoIPBubbleMsg>") {
                if let call = parseVoIP(trimmed) {
                    return .voip(call)
                }
            }
            if let quote = parseQuoteXML(trimmed) {
                return .quote(quote)
            }
        }

        if let transfer = parseWeChatTransfer(trimmed) {
            return .transfer(transfer)
        }
        if let redPacket = parseWeChatRedPacket(trimmed, localType: localType) {
            return .redPacket(redPacket)
        }

        if let cleaned = stripWeChatTransferOrRedPacketURL(trimmed) {
            return .cleanText(cleaned)
        }

        if let linkCard = parseTextWithLink(trimmed) {
            return .linkCard(linkCard)
        }

        return .plain
    }

    private static func parseWeChatTransfer(_ text: String) -> ParsedTransferMessage? {
        let lower = text.lowercased()
        let hasXMLPay = lower.contains("<wcpayinfo") || lower.contains("<paysubtype>") || lower.contains("<pay_subtype>")
        let isTransferText =
            text.contains("微信转账") ||
            text.contains("收到转账") ||
            text.contains("发出转账") ||
            (text.contains("转账") && (text.contains("如需收钱") || text.contains("升级至最新版本")))

        guard hasXMLPay || isTransferText else { return nil }
        if !hasXMLPay && !text.contains("转账") { return nil }

        var direction: TransferDirection = .unknown
        if let rawSubtype = firstCapture(pattern: "<pay_?subtype>(.*?)</pay_?subtype>", in: text) {
            let cleaned = rawSubtype
                .replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch cleaned {
            case "1":
                direction = .sent
            case "3":
                direction = .received
            case "4":
                direction = .returned
            default:
                break
            }
        }

        var amount: String?
        if let feeDesc = firstCapture(pattern: "<feedesc>(.*?)</feedesc>", in: text) {
            let cleaned = feeDesc
                .replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let num = firstCapture(pattern: "(\\d+(?:\\.\\d{1,2})?)", in: cleaned) {
                amount = num
            }
        }
        if amount == nil {
            amount = firstCapture(pattern: "[￥¥]?\\s*(\\d+(?:\\.\\d{1,2})?)\\s*元", in: text)
                ?? firstCapture(pattern: "[￥¥]\\s*(\\d+(?:\\.\\d{1,2})?)", in: text)
        }

        let actionText: String
        switch direction {
        case .received:
            actionText = "收到转账"
        case .sent:
            actionText = "发出转账"
        case .returned:
            actionText = "转账已退回"
        case .unknown:
            actionText = "收到或发出转账"
        }
        let subtitle: String
        if let amount, !amount.isEmpty {
            subtitle = "\(actionText)￥\(amount)元。"
        } else {
            subtitle = "\(actionText)。"
        }
        return ParsedTransferMessage(
            direction: direction,
            amount: amount,
            title: "微信转账",
            subtitle: subtitle
        )
    }

    private static func parseWeChatRedPacket(_ text: String, localType: Int) -> ParsedRedPacketMessage? {
        let isRedPacket = localType == 8594229559345 ||
            text.contains("微信红包") ||
            text.contains("收到红包") ||
            text.contains("发出红包")
        guard isRedPacket else { return nil }
        let cleaned = text.replacingOccurrences(
            of: "https?://\\S+",
            with: "",
            options: .regularExpression
        )
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .filter { $0 != "微信红包" && $0 != "[微信红包]" && $0 != "[红包]" }
        let rawSub = lines.joined(separator: " ")
        let subtitle = WeChatEmojiMapper.replace(in: rawSub.isEmpty ? "恭喜发财，大吉大利" : rawSub)
        return ParsedRedPacketMessage(title: "微信红包", subtitle: subtitle)
    }

    private static func stripWeChatTransferOrRedPacketURL(_ text: String) -> String? {
        let lower = text.lowercased()
        let isTransferOrRedPacket =
            text.contains("微信转账") ||
            text.contains("收到转账") ||
            text.contains("微信红包") ||
            text.contains("收到红包") ||
            text.contains("发出红包") ||
            (text.contains("转账") && (text.contains("如需收钱") || text.contains("升级至最新版本"))) ||
            lower.contains("support.weixin.qq.com/cgi-bin/mmsupport-bin/readtemplate")

        guard isTransferOrRedPacket, lower.contains("http://") || lower.contains("https://") else {
            return nil
        }

        let cleaned = text.replacingOccurrences(
            of: "https?://\\S+",
            with: "",
            options: .regularExpression
        )
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let result = lines.joined(separator: "\n")
        return result.isEmpty ? nil : result
    }

    private static func parseTextWithLink(_ text: String) -> ParsedLinkMessage? {
        guard text.contains("http://") || text.contains("https://") else { return nil }
        guard let regex = try? NSRegularExpression(pattern: "https?://[^\\s]+") else { return nil }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard let lastMatch = matches.last else { return nil }
        let urlString = ns.substring(with: lastMatch.range)
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        let withoutURL = ns.replacingCharacters(in: lastMatch.range, with: "")
        let lines = withoutURL
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        let title = WeChatEmojiMapper.replace(in: lines[0])
        let host = (url.host ?? urlString).lowercased()
        let rawDetails = lines.count > 1 ? lines.dropFirst().joined(separator: "\n") : ""
        let isCompactShopCard = (host.contains("dianping.com") || host.contains("meituan.com"))
            && rawDetails.count <= 80
            && !rawDetails.contains("#")
        let details = isCompactShopCard ? WeChatEmojiMapper.replace(in: rawDetails) : ""
        return ParsedLinkMessage(title: title, details: details, url: url, hostLabel: url.host ?? urlString)
    }

    private static func parseQuoteXML(_ text: String) -> ParsedQuoteMessage? {
        guard let msgStart = text.range(of: "<msg", options: .caseInsensitive),
              let msgEnd = text.range(of: "</msg>", options: [.caseInsensitive, .backwards]),
              msgEnd.upperBound > msgStart.lowerBound else {
            return nil
        }
        let xmlBlock = String(text[msgStart.lowerBound..<msgEnd.upperBound])
        let lowerXML = xmlBlock.lowercased()
        let rawAfter = String(text[msgEnd.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        var replyText = WeChatEmojiMapper.replace(in: rawAfter)
        let outerWithoutRefer: String = {
            if let re = try? NSRegularExpression(pattern: "<refermsg\\b[^>]*>.*?</refermsg>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                return re.stringByReplacingMatches(in: xmlBlock, range: NSRange(xmlBlock.startIndex..., in: xmlBlock), withTemplate: "")
            }
            return xmlBlock
        }()
        let outerTitle: String? = {
            guard let t = firstCapture(pattern: "<title\\b[^>]*>(.*?)</title>", in: outerWithoutRefer) else { return nil }
            let cleaned = decodeXMLEntities(t)
                .replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }()

        var quoted = ""
        var refServerId: String?
        var refCreateTime: Int64?
        var refType: String?
        var refLocalType: Int?
        var refTimestampHint: Int64?
        var refContentHint: String?
        if let referBlock = firstCapture(pattern: "<refermsg\\b[^>]*>(.*?)</refermsg>", in: xmlBlock) {
            if let rawType = firstCapture(pattern: "<type\\b[^>]*>(.*?)</type>", in: referBlock) {
                let cleaned = rawType
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    refType = cleaned
                    switch cleaned {
                    case "3": refLocalType = 3
                    case "43", "62": refLocalType = 43
                    case "34": refLocalType = 34
                    case "47": refLocalType = 47
                    case "48": refLocalType = 48
                    case "49": refLocalType = 49
                    default: break
                    }
                }
            }
            if let rawSvr = firstCapture(pattern: "<svrid\\b[^>]*>(.*?)</svrid>", in: referBlock) {
                let cleaned = rawSvr
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty && cleaned != "0" {
                    refServerId = cleaned
                }
            }
            if let rawCt = firstCapture(pattern: "<createtime\\b[^>]*>(.*?)</createtime>", in: referBlock) {
                let cleaned = rawCt
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let ct = Int64(cleaned), ct > 0 {
                    refCreateTime = ct
                }
            }
            if let refContent = firstCapture(pattern: "<content\\b[^>]*>(.*?)</content>", in: referBlock) {
                let decoded = decodeXMLEntities(refContent).trimmingCharacters(in: .whitespacesAndNewlines)
                let decodedLower = decoded.lowercased()
                if !decoded.isEmpty && !decoded.hasPrefix("<msg") && !decoded.hasPrefix("<?xml") {
                    quoted = decoded
                } else if decodedLower.contains("<img") {
                    quoted = "[图片]"
                    if refLocalType == nil { refLocalType = 3 }
                } else if decodedLower.contains("<videomsg") {
                    quoted = "[视频]"
                    if refLocalType == nil { refLocalType = 43 }
                } else if decodedLower.contains("<voicemsg") {
                    quoted = "[语音]"
                    if refLocalType == nil { refLocalType = 34 }
                } else if decodedLower.contains("<emoji") {
                    quoted = "[表情]"
                    if refLocalType == nil { refLocalType = 47 }
                    if refContentHint == nil, let emojiTag = firstMatch(pattern: "<emoji\\b[^>]*>", in: decoded) {
                        refContentHint = xmlAttribute("md5", in: emojiTag)
                    }
                } else if decodedLower.contains("<location") {
                    quoted = "[位置]"
                    if refLocalType == nil { refLocalType = 48 }
                    if refContentHint == nil, let loc = parseLocation(decoded) {
                        refContentHint = loc.poiName ?? loc.address
                    }
                } else if decodedLower.contains("<appmsg"),
                          let innerTitle = firstCapture(pattern: "<title\\b[^>]*>(.*?)</title>", in: decoded) {
                    let t = decodeXMLEntities(innerTitle)
                        .replacingOccurrences(of: "<![CDATA[", with: "")
                        .replacingOccurrences(of: "]]>", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    quoted = t.isEmpty ? "[链接]" : t
                    if refLocalType == nil { refLocalType = 49 }
                }
            }
            if quoted.isEmpty, let rType = refType {
                switch rType {
                case "3": quoted = "[图片]"
                case "43", "62": quoted = "[视频]"
                case "34": quoted = "[语音]"
                case "47": quoted = "[表情]"
                case "48": quoted = "[位置]"
                case "49": quoted = "[链接]"
                default: break
                }
            }
        }
        if replyText.isEmpty, let outerTitle {
            replyText = WeChatEmojiMapper.replace(in: outerTitle)
        } else if quoted.isEmpty, let outerTitle {
            quoted = outerTitle
        }
        if refServerId == nil && refCreateTime == nil {
            if lowerXML.contains("<img ") || lowerXML.contains("<img>") {
                if refLocalType == nil { refLocalType = 3 }
                if refTimestampHint == nil { refTimestampHint = extractCDNTimestamp(from: xmlBlock) }
            } else if lowerXML.contains("<videomsg") {
                if refLocalType == nil { refLocalType = 43 }
                if refTimestampHint == nil { refTimestampHint = extractCDNTimestamp(from: xmlBlock) }
            } else if lowerXML.contains("<emoji") {
                if refLocalType == nil { refLocalType = 47 }
                if refContentHint == nil, let emojiTag = firstMatch(pattern: "<emoji\\b[^>]*>", in: xmlBlock) {
                    refContentHint = xmlAttribute("md5", in: emojiTag)
                }
            } else if lowerXML.contains("<location") {
                if refLocalType == nil { refLocalType = 48 }
                if refContentHint == nil, let loc = parseLocation(xmlBlock) {
                    refContentHint = loc.poiName ?? loc.address
                }
            }
        }
        if quoted.isEmpty {
            if lowerXML.contains("<img ") || lowerXML.contains("<img>") {
                quoted = "[图片]"
            } else if lowerXML.contains("<videomsg") {
                quoted = "[视频]"
            } else if lowerXML.contains("<voicemsg") {
                quoted = "[语音]"
            } else if lowerXML.contains("<emoji") {
                quoted = "[表情]"
            } else if lowerXML.contains("<location") {
                quoted = "[位置]"
            } else {
                quoted = "[引用消息]"
            }
        }
        return ParsedQuoteMessage(
            quotedText: WeChatEmojiMapper.replace(in: quoted),
            replyText: replyText,
            refServerId: refServerId,
            refCreateTime: refCreateTime,
            refLocalType: refLocalType,
            refTimestampHint: refTimestampHint,
            refContentHint: refContentHint
        )
    }

    private static func extractCDNTimestamp(from xml: String) -> Int64? {
        let attrNames = ["cdnthumburl", "cdnmidimgurl", "cdnbigimgurl", "cdnvideourl"]
        let minTs: Int64 = 1_350_000_000
        let maxTs: Int64 = 2_100_000_000
        for attr in attrNames {
            if let val = firstCapture(pattern: "\\b\(attr)\\s*=\\s*\"([^\"]*)\"", in: xml),
               let hex = firstCapture(pattern: "0204([0-9a-fA-F]{8})04", in: val),
               let ts = Int64(hex, radix: 16),
               ts >= minTs && ts <= maxTs {
                return ts
            }
        }
        return nil
    }

    private static func parseLocation(_ xml: String) -> ParsedLocationMessage? {
        guard let locTag = firstMatch(pattern: "<location\\b[^>]*>", in: xml),
              let xStr = xmlAttribute("x", in: locTag),
              let yStr = xmlAttribute("y", in: locTag),
              let lat = Double(xStr),
              let lng = Double(yStr) else {
            return nil
        }
        let poiName = xmlAttribute("poiname", in: locTag).map(decodeXMLEntities)
        let label = xmlAttribute("label", in: locTag).map(decodeXMLEntities)
        return ParsedLocationMessage(latitude: lat, longitude: lng, poiName: poiName, address: label)
    }

    private static func parseVoIP(_ xml: String) -> ParsedVoIPMessage? {
        let rawMsg = firstCapture(pattern: "<msg>\\s*<!\\[CDATA\\[(.*?)\\]\\]>\\s*</msg>", in: xml)
            ?? firstCapture(pattern: "<msg>(.*?)</msg>", in: xml)
        let status = rawMsg.map { decodeXMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let durationSec = firstCapture(pattern: "<duration>\\s*(\\d+)\\s*</duration>", in: xml).flatMap(Int.init) ?? 0
        let roomType = firstCapture(pattern: "<room_type>\\s*(\\d+)\\s*</room_type>", in: xml).flatMap(Int.init) ?? 1
        // WeChat XML: room_type 0 is typically video, 1 is voice (unless msg explicitly says 视频)
        let isVideo = status.contains("视频") || (roomType == 0 && !status.contains("语音"))

        let finalText: String
        if !status.isEmpty {
            if durationSec > 0 && !status.contains("时长") && !status.contains(":") {
                finalText = "\(status) · \(formatDuration(durationSec))"
            } else {
                finalText = status
            }
        } else if durationSec > 0 {
            finalText = "通话时长 \(formatDuration(durationSec))"
        } else {
            finalText = isVideo ? "视频通话" : "语音通话"
        }
        return ParsedVoIPMessage(displayText: finalText, isVideo: isVideo)
    }

    private static func formatDuration(_ totalSeconds: Int) -> String {
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private static func xmlAttribute(_ name: String, in tag: String) -> String? {
        firstCapture(pattern: "\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*\"([^\"]*)\"", in: tag)
            ?? firstCapture(pattern: "\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*'([^']*)'", in: tag)
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range),
              let r = Range(m.range, in: text) else {
            return nil
        }
        return String(text[r])
    }

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range),
              m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: text) else {
            return nil
        }
        return String(text[r])
    }

    private static func decodeXMLEntities(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }
}


enum WeChatEmojiMapper {
    private static let table: [String: String] = [
        "微笑": "🙂", "撇嘴": "😟", "色": "😍", "发呆": "😦", "得意": "😎",
        "流泪": "😭", "害羞": "😊", "闭嘴": "🤐", "睡": "😪", "大哭": "😢",
        "尴尬": "😅", "发怒": "😡", "调皮": "😛", "呲牙": "😁", "惊讶": "😲",
        "难过": "🙁", "酷": "😎", "冷汗": "😰", "抓狂": "😫", "吐": "🤮",
        "偷笑": "🤭", "可爱": "😊", "白眼": "🙄", "翻白眼": "🙄", "傲慢": "😕",
        "饥饿": "😋", "困": "😪", "惊恐": "😨", "流汗": "😓", "憨笑": "😀",
        "悠闲": "🚬", "奋斗": "💪", "咒骂": "🤬", "疑问": "❓", "嘘": "🤫",
        "晕": "😵", "折磨": "😣", "衰": "😢", "骷髅": "💀", "敲打": "🤕",
        "再见": "👋", "擦汗": "😅", "抠鼻": "🤭", "鼓掌": "👏", "糗大了": "😑",
        "坏笑": "😬", "左哼哼": "😤", "右哼哼": "😤", "哈欠": "🥱", "鄙视": "😒",
        "委屈": "🙁", "快哭了": "😥", "阴险": "😏", "亲亲": "😚", "吓": "😱",
        "可怜": "🥺", "菜刀": "🔪", "西瓜": "🍉", "啤酒": "🍺", "篮球": "🏀",
        "乒乓": "🏓", "咖啡": "☕", "饭": "🍚", "猪头": "🐷", "玫瑰": "🌹",
        "凋谢": "🥀", "示爱": "👄", "嘴唇": "👄", "爱心": "❤️", "心碎": "💔",
        "蛋糕": "🎂", "闪电": "⚡", "炸弹": "💣", "刀": "⚔️", "足球": "⚽",
        "瓢虫": "🐞", "便便": "💩", "月亮": "🌙", "太阳": "🌞", "礼物": "🎁",
        "拥抱": "🤗", "强": "👍", "赞": "👍", "弱": "👎", "踩": "👎",
        "握手": "🤝", "胜利": "✌️", "抱拳": "🙏", "勾引": "😏", "拳头": "✊",
        "差劲": "👎", "爱你": "🤟", "no": "🙅", "ok": "👌", "爱情": "💑",
        "飞吻": "😘", "跳跳": "💃", "发抖": "🥶", "怄火": "😠", "转圈": "💫",
        "磕头": "🙇", "回头": "👀", "跳绳": "🤸", "挥手": "👋", "激动": "😆",
        "街舞": "💃", "献吻": "😗", "左太极": "☯️", "右太极": "☯️",
        "笑脸": "😄", "开心": "😄", "生病": "😷", "破涕为笑": "😂", "吐舌": "😝",
        "脸红": "😳", "恐惧": "😱", "失望": "😔", "无语": "😒", "嘿哈": "🤪",
        "捂脸": "🤦", "奸笑": "😏", "机智": "🤓", "皱眉": "🥺", "耶": "✌️",
        "吃瓜": "🍉", "加油": "💪", "加油加油": "💪", "汗": "😓", "天啊": "😲",
        "emm": "😑", "社会社会": "😎", "旺柴": "🐶", "好的": "👌", "打脸": "🤕",
        "哇": "🤩", "裂开": "🤯", "苦涩": "😣", "叹气": "😮‍💨", "让我看看": "👀",
        "666": "6️⃣6️⃣6️⃣", "红包": "🧧", "發": "🀅", "发": "🀅", "福": "福",
        "烟花": "🎆", "爆竹": "🧨", "庆祝": "🎉", "合十": "🙏", "强壮": "💪",
        "鬼魂": "👻", "鸡": "🐥", "企鹅": "🐧", "小狗": "🐶"
    ]

    private static let regex = try? NSRegularExpression(pattern: "\\[([^\\[\\]]{1,8})\\]")

    static func replace(in input: String) -> String {
        guard input.contains("["), let regex = regex else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        let mutable = NSMutableString(string: input)
        for match in matches.reversed() {
            let name = ns.substring(with: match.range(at: 1))
            if let emoji = table[name] ?? table[name.lowercased()] {
                mutable.replaceCharacters(in: match.range, with: emoji)
            }
        }
        return mutable as String
    }
}
