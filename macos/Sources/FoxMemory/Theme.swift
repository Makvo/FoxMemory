import SwiftUI

struct ThemeSwatch: Identifiable {
    let id: String
    let name: String
    let hex: String
    let color: Color
    var isSystemDefault: Bool = false
}

struct ThemePreset: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let bgHex: String
    let bubbleHex: String
    let textHex: String
    let accentHex: String
    let schemeRaw: String // "system" | "light" | "dark"
}

enum ThemePalette {
    static let presets: [ThemePreset] = [
        ThemePreset(
            id: "system",
            name: "系统默认",
            subtitle: "跟随深浅模式",
            bgHex: "default",
            bubbleHex: "#007AFF",
            textHex: "auto",
            accentHex: "#007AFF",
            schemeRaw: "system"
        ),
        ThemePreset(
            id: "wechat",
            name: "微信经典",
            subtitle: "清爽浅底绿泡",
            bgHex: "#F5F5F7",
            bubbleHex: "#07C160",
            textHex: "#111111",
            accentHex: "#07C160",
            schemeRaw: "light"
        ),
        ThemePreset(
            id: "ocean",
            name: "海雾清蓝",
            subtitle: "宁静青蓝阅读",
            bgHex: "#E8F1F2",
            bubbleHex: "#0A4D8C",
            textHex: "#1A365D",
            accentHex: "#0A4D8C",
            schemeRaw: "light"
        ),
        ThemePreset(
            id: "paper",
            name: "暖纸书卷",
            subtitle: "柔和象牙护眼",
            bgHex: "#FBF8F1",
            bubbleHex: "#4A3426",
            textHex: "#2C2C2E",
            accentHex: "#8C5A3C",
            schemeRaw: "light"
        ),
        ThemePreset(
            id: "mint",
            name: "薄荷森绿",
            subtitle: "轻盈自然色调",
            bgHex: "#EDF4F0",
            bubbleHex: "#1E4631",
            textHex: "#1E4631",
            accentHex: "#2B7A54",
            schemeRaw: "light"
        ),
        ThemePreset(
            id: "sakura",
            name: "樱花粉黛",
            subtitle: "温柔玫瑰氛围",
            bgHex: "#FCEFF2",
            bubbleHex: "#FF2D55",
            textHex: "#2C2C2E",
            accentHex: "#FF2D55",
            schemeRaw: "light"
        ),
        ThemePreset(
            id: "slate",
            name: "深空石板",
            subtitle: "低对比度暗色",
            bgHex: "#2C2F36",
            bubbleHex: "#007AFF",
            textHex: "#F5F5F7",
            accentHex: "#4A9EFF",
            schemeRaw: "dark"
        ),
        ThemePreset(
            id: "midnight",
            name: "午夜曜黑",
            subtitle: "沉浸深紫夜景",
            bgHex: "#1C1C1E",
            bubbleHex: "#5856D6",
            textHex: "#F2EFE9",
            accentHex: "#7A78F0",
            schemeRaw: "dark"
        )
    ]

    static func accentColor(for hex: String) -> Color {
        if hex.isEmpty || hex == "default" {
            return .accentColor
        }
        return Color(hex: hex)
    }

    static func preferredColorScheme(for presetId: String) -> ColorScheme? {
        guard let preset = presets.first(where: { $0.id == presetId }) else { return nil }
        switch preset.schemeRaw {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    static let backgroundSwatches: [ThemeSwatch] = [
        ThemeSwatch(id: "default", name: "系统", hex: "default", color: Color(nsColor: .windowBackgroundColor), isSystemDefault: true),
        ThemeSwatch(id: "#FFFFFF", name: "纯白", hex: "#FFFFFF", color: Color(hex: "#FFFFFF")),
        ThemeSwatch(id: "#FBF8F1", name: "象牙", hex: "#FBF8F1", color: Color(hex: "#FBF8F1")),
        ThemeSwatch(id: "#F5F5F7", name: "浅灰", hex: "#F5F5F7", color: Color(hex: "#F5F5F7")),
        ThemeSwatch(id: "#F8F4EC", name: "暖米", hex: "#F8F4EC", color: Color(hex: "#F8F4EC")),
        ThemeSwatch(id: "#F3EAE0", name: "杏仁", hex: "#F3EAE0", color: Color(hex: "#F3EAE0")),
        ThemeSwatch(id: "#EDF4F0", name: "薄荷", hex: "#EDF4F0", color: Color(hex: "#EDF4F0")),
        ThemeSwatch(id: "#E8F1F2", name: "海雾", hex: "#E8F1F2", color: Color(hex: "#E8F1F2")),
        ThemeSwatch(id: "#EEF3FB", name: "雾蓝", hex: "#EEF3FB", color: Color(hex: "#EEF3FB")),
        ThemeSwatch(id: "#E6EEFA", name: "冰蓝", hex: "#E6EEFA", color: Color(hex: "#E6EEFA")),
        ThemeSwatch(id: "#F5EFFA", name: "淡紫", hex: "#F5EFFA", color: Color(hex: "#F5EFFA")),
        ThemeSwatch(id: "#FCEFF2", name: "樱粉", hex: "#FCEFF2", color: Color(hex: "#FCEFF2")),
        ThemeSwatch(id: "#2C2F36", name: "石板", hex: "#2C2F36", color: Color(hex: "#2C2F36")),
        ThemeSwatch(id: "#1C1C1E", name: "深灰", hex: "#1C1C1E", color: Color(hex: "#1C1C1E")),
        ThemeSwatch(id: "#0B0B0D", name: "纯黑", hex: "#0B0B0D", color: Color(hex: "#0B0B0D"))
    ]

    static let textSwatches: [ThemeSwatch] = [
        ThemeSwatch(id: "auto", name: "自动", hex: "auto", color: Color(nsColor: .labelColor), isSystemDefault: true),
        ThemeSwatch(id: "#111111", name: "曜黑", hex: "#111111", color: Color(hex: "#111111")),
        ThemeSwatch(id: "#2C2C2E", name: "深炭", hex: "#2C2C2E", color: Color(hex: "#2C2C2E")),
        ThemeSwatch(id: "#48484A", name: "石板灰", hex: "#48484A", color: Color(hex: "#48484A")),
        ThemeSwatch(id: "#6E6E73", name: "中灰", hex: "#6E6E73", color: Color(hex: "#6E6E73")),
        ThemeSwatch(id: "#FFFFFF", name: "纯白", hex: "#FFFFFF", color: Color(hex: "#FFFFFF")),
        ThemeSwatch(id: "#F2EFE9", name: "象牙白", hex: "#F2EFE9", color: Color(hex: "#F2EFE9")),
        ThemeSwatch(id: "#1A365D", name: "海蓝", hex: "#1A365D", color: Color(hex: "#1A365D")),
        ThemeSwatch(id: "#1E4631", name: "墨绿", hex: "#1E4631", color: Color(hex: "#1E4631")),
        ThemeSwatch(id: "#4A3426", name: "暖棕", hex: "#4A3426", color: Color(hex: "#4A3426"))
    ]

    static let bubbleSwatches: [ThemeSwatch] = [
        ThemeSwatch(id: "#FFFFFF", name: "纯白", hex: "#FFFFFF", color: Color(hex: "#FFFFFF")),
        ThemeSwatch(id: "#F2F2F7", name: "浅灰", hex: "#F2F2F7", color: Color(hex: "#F2F2F7")),
        ThemeSwatch(id: "#FFF3D6", name: "奶油", hex: "#FFF3D6", color: Color(hex: "#FFF3D6")),
        ThemeSwatch(id: "#007AFF", name: "经典蓝", hex: "#007AFF", color: Color(hex: "#007AFF")),
        ThemeSwatch(id: "#0A4D8C", name: "深海蓝", hex: "#0A4D8C", color: Color(hex: "#0A4D8C")),
        ThemeSwatch(id: "#07C160", name: "微信绿", hex: "#07C160", color: Color(hex: "#07C160")),
        ThemeSwatch(id: "#34C759", name: "翠绿", hex: "#34C759", color: Color(hex: "#34C759")),
        ThemeSwatch(id: "#65C466", name: "青柠", hex: "#65C466", color: Color(hex: "#65C466")),
        ThemeSwatch(id: "#00B8D9", name: "晴青", hex: "#00B8D9", color: Color(hex: "#00B8D9")),
        ThemeSwatch(id: "#5856D6", name: "靛紫", hex: "#5856D6", color: Color(hex: "#5856D6")),
        ThemeSwatch(id: "#AF52DE", name: "兰紫", hex: "#AF52DE", color: Color(hex: "#AF52DE")),
        ThemeSwatch(id: "#FF2D55", name: "玫瑰", hex: "#FF2D55", color: Color(hex: "#FF2D55")),
        ThemeSwatch(id: "#FF6B57", name: "珊瑚", hex: "#FF6B57", color: Color(hex: "#FF6B57")),
        ThemeSwatch(id: "#FF9500", name: "琥珀", hex: "#FF9500", color: Color(hex: "#FF9500")),
        ThemeSwatch(id: "#3A3A3C", name: "石墨", hex: "#3A3A3C", color: Color(hex: "#3A3A3C"))
    ]

    static func backgroundColor(for hex: String) -> Color {
        if hex == "default" || hex.isEmpty {
            return Color(nsColor: .windowBackgroundColor)
        }
        return Color(hex: hex)
    }

    static func bubbleColor(for hex: String) -> Color {
        if hex.isEmpty {
            return Color(hex: "#007AFF")
        }
        return Color(hex: hex)
    }

    static func isLightHex(_ hex: String) -> Bool {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return false }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.60
    }

    static func isLightBackground(for bgHex: String) -> Bool {
        if bgHex == "default" || bgHex.isEmpty { return true }
        return isLightHex(bgHex)
    }

    static func primaryTextColor(for textHex: String, bgHex: String) -> Color {
        if textHex == "auto" || textHex.isEmpty {
            if bgHex == "default" || bgHex.isEmpty {
                return .primary
            }
            return isLightHex(bgHex) ? Color(hex: "#111111") : Color(hex: "#F5F5F7")
        }
        return Color(hex: textHex)
    }

    static func secondaryTextColor(for textHex: String, bgHex: String) -> Color {
        if textHex == "auto" || textHex.isEmpty {
            if bgHex == "default" || bgHex.isEmpty {
                return .secondary
            }
            return isLightHex(bgHex) ? Color(hex: "#5E6066") : Color(hex: "#A1A1A6")
        }
        return Color(hex: textHex).opacity(0.68)
    }

    static func bubbleTextColor(for bubbleHex: String) -> Color {
        return isLightHex(bubbleHex) ? Color(hex: "#111111") : .white
    }
}


extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r, g, b: UInt64
        switch clean.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 122, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

