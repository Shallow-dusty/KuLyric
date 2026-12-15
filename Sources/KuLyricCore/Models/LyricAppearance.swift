import Foundation

public enum LyricOrientation: String, CaseIterable, Codable, Sendable, Identifiable {
    case horizontal
    case vertical

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .horizontal: return "横屏歌词"
        case .vertical: return "竖屏歌词"
        }
    }
}

public enum HorizontalLayoutMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case singleLine
    case twoLine
    case alternatingTwoLine

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .singleLine: return "单行精简"
        case .twoLine: return "双行（当前 + 下一句）"
        case .alternatingTwoLine: return "经典卡拉OK双行交替"
        }
    }
}

public enum VerticalDirection: String, CaseIterable, Codable, Sendable, Identifiable {
    case rightToLeft
    case leftToRight

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .rightToLeft: return "从右向左（古风卷轴）"
        case .leftToRight: return "从左向右（现代排布）"
        }
    }
}

public enum LyricTextAlignment: String, CaseIterable, Codable, Sendable, Identifiable {
    case leading
    case center
    case trailing

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .leading: return "左对齐"
        case .center: return "居中"
        case .trailing: return "右对齐"
        }
    }
}

public enum LyricFontWeightOption: String, CaseIterable, Codable, Sendable, Identifiable {
    case light
    case regular
    case medium
    case semibold
    case bold
    case heavy

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .light: return "细体 Light"
        case .regular: return "常规 Regular"
        case .medium: return "中等 Medium"
        case .semibold: return "半粗 Semibold"
        case .bold: return "粗体 Bold"
        case .heavy: return "特粗 Heavy"
        }
    }
}

public enum BackdropStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case frostedGlass
    case darkGlass
    case solidPill

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .none: return "纯文字无背景"
        case .frostedGlass: return "浅色毛玻璃"
        case .darkGlass: return "深色液态玻璃"
        case .solidPill: return "半透明纯色胶囊"
        }
    }
}

public enum LineTransitionStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case fade
    case slide
    case scaleBreath

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .none: return "无动画"
        case .fade: return "柔和淡入"
        case .slide: return "顺滑上移"
        case .scaleBreath: return "弹性呼吸"
        }
    }
}

public enum HeatmapColorScheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case kugouBlue
    case emerald
    case amberSunset
    case amethyst

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .kugouBlue: return "酷狗蓝"
        case .emerald: return "森系绿"
        case .amberSunset: return "琥珀橙"
        case .amethyst: return "紫罗兰"
        }
    }
}

public struct WindowRect: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct LyricAppearanceConfig: Equatable, Codable, Sendable {
    // MARK: - Orientation & Layout
    public var orientation: LyricOrientation = .horizontal
    public var horizontalLayout: HorizontalLayoutMode = .twoLine
    public var horizontalAlignment: LyricTextAlignment = .center
    public var verticalDirection: VerticalDirection = .rightToLeft
    public var verticalShowNextLine: Bool = true
    public var verticalMaxCharsPerColumn: Int = 18
    public var showTranslation: Bool = true
    public var showRomanization: Bool = false

    // MARK: - Typography
    public var fontName: String = "PingFang SC"
    public var fontSize: Double = 32
    public var fontWeight: LyricFontWeightOption = .semibold
    public var secondaryFontName: String = "PingFang SC"
    public var secondaryFontSize: Double = 17
    public var letterSpacing: Double = 1.2
    public var lineSpacing: Double = 8
    public var verticalCharSpacing: Double = 2.0
    public var verticalColumnSpacing: Double = 16.0

    // MARK: - Colors & Effects
    public var karaokeEnabled: Bool = true
    public var playedColorHex: String = "#38BDF8"
    public var playedGradientEndHex: String = "#818CF8"
    public var useGradientFill: Bool = true
    public var rainbowFlowEnabled: Bool = false
    public var unplayedColorHex: String = "#F8FAFC"
    public var unplayedOpacity: Double = 0.62
    public var secondaryColorHex: String = "#CBD5E1"
    public var secondaryOpacity: Double = 0.78

    public var glowEnabled: Bool = true
    public var glowColorHex: String = "#38BDF8"
    public var glowRadius: Double = 10

    public var strokeEnabled: Bool = true
    public var strokeColorHex: String = "#0F172A"
    public var strokeWidth: Double = 1.2

    public var shadowEnabled: Bool = true
    public var shadowColorHex: String = "#000000"
    public var shadowRadius: Double = 6
    public var shadowOpacity: Double = 0.55

    public var backdropStyle: BackdropStyle = .darkGlass
    public var backdropColorHex: String = "#0B1120"
    public var backdropOpacity: Double = 0.45
    public var backdropCornerRadius: Double = 18
    public var backdropPaddingH: Double = 26
    public var backdropPaddingV: Double = 14

    public var overallOpacity: Double = 0.96
    public var transitionStyle: LineTransitionStyle = .slide
    public var activePresetId: String? = "kugou-cyan"

    // MARK: - Interaction & Kugou Behavior
    public var isVisible: Bool = true
    public var isLocked: Bool = false
    public var fadeOnHoverWhenLocked: Bool = true
    public var hoverFadeOpacity: Double = 0.18
    public var hideInScreenCapture: Bool = false
    public var onlyShowForKugou: Bool = true
    public var allowOtherPlayerSearch: Bool = false
    public var autoHideWhenPaused: Bool = true
    public var pauseHideDelaySeconds: Double = 4.0
    public var preferLocalKugouCache: Bool = true
    public var globalOffsetMs: Int = 0
    public var heatmapScheme: HeatmapColorScheme = .kugouBlue

    // MARK: - Independent Saved Window Geometry
    public var horizontalFrame: WindowRect? = nil
    public var verticalFrame: WindowRect? = nil

    public init() {}

    public mutating func apply(preset: LyricThemePreset) {
        self.activePresetId = preset.id
        self.fontName = preset.fontName
        self.fontSize = preset.fontSize
        self.fontWeight = preset.fontWeight
        self.secondaryFontName = preset.secondaryFontName
        self.secondaryFontSize = preset.secondaryFontSize
        self.playedColorHex = preset.playedColorHex
        self.playedGradientEndHex = preset.playedGradientEndHex
        self.useGradientFill = preset.useGradientFill
        self.rainbowFlowEnabled = preset.rainbowFlowEnabled
        self.unplayedColorHex = preset.unplayedColorHex
        self.unplayedOpacity = preset.unplayedOpacity
        self.secondaryColorHex = preset.secondaryColorHex
        self.glowEnabled = preset.glowEnabled
        self.glowColorHex = preset.glowColorHex
        self.glowRadius = preset.glowRadius
        self.strokeEnabled = preset.strokeEnabled
        self.strokeColorHex = preset.strokeColorHex
        self.strokeWidth = preset.strokeWidth
        self.shadowEnabled = preset.shadowEnabled
        self.shadowRadius = preset.shadowRadius
        self.backdropStyle = preset.backdropStyle
        self.backdropColorHex = preset.backdropColorHex
        self.backdropOpacity = preset.backdropOpacity
        self.backdropCornerRadius = preset.backdropCornerRadius
    }
}

public struct LyricThemePreset: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var subtitle: String
    public var fontName: String
    public var fontSize: Double
    public var fontWeight: LyricFontWeightOption
    public var secondaryFontName: String
    public var secondaryFontSize: Double
    public var playedColorHex: String
    public var playedGradientEndHex: String
    public var useGradientFill: Bool
    public var rainbowFlowEnabled: Bool
    public var unplayedColorHex: String
    public var unplayedOpacity: Double
    public var secondaryColorHex: String
    public var glowEnabled: Bool
    public var glowColorHex: String
    public var glowRadius: Double
    public var strokeEnabled: Bool
    public var strokeColorHex: String
    public var strokeWidth: Double
    public var shadowEnabled: Bool
    public var shadowRadius: Double
    public var backdropStyle: BackdropStyle
    public var backdropColorHex: String
    public var backdropOpacity: Double
    public var backdropCornerRadius: Double

    public static let builtIns: [LyricThemePreset] = [
        LyricThemePreset(
            id: "kugou-cyan",
            name: "酷狗天青",
            subtitle: "蓝紫流光 · 深色液态玻璃",
            fontName: "PingFang SC",
            fontSize: 32,
            fontWeight: .semibold,
            secondaryFontName: "PingFang SC",
            secondaryFontSize: 17,
            playedColorHex: "#38BDF8",
            playedGradientEndHex: "#818CF8",
            useGradientFill: true,
            rainbowFlowEnabled: false,
            unplayedColorHex: "#F8FAFC",
            unplayedOpacity: 0.62,
            secondaryColorHex: "#CBD5E1",
            glowEnabled: true,
            glowColorHex: "#38BDF8",
            glowRadius: 10,
            strokeEnabled: true,
            strokeColorHex: "#0F172A",
            strokeWidth: 1.2,
            shadowEnabled: true,
            shadowRadius: 6,
            backdropStyle: .darkGlass,
            backdropColorHex: "#0B1120",
            backdropOpacity: 0.45,
            backdropCornerRadius: 18
        ),
        LyricThemePreset(
            id: "frost-white",
            name: "极简冰白",
            subtitle: "原生 macOS 极简 · 无背板纯字",
            fontName: "PingFang SC",
            fontSize: 34,
            fontWeight: .bold,
            secondaryFontName: "PingFang SC",
            secondaryFontSize: 18,
            playedColorHex: "#FFFFFF",
            playedGradientEndHex: "#E2E8F0",
            useGradientFill: false,
            rainbowFlowEnabled: false,
            unplayedColorHex: "#E2E8F0",
            unplayedOpacity: 0.45,
            secondaryColorHex: "#E2E8F0",
            glowEnabled: false,
            glowColorHex: "#FFFFFF",
            glowRadius: 4,
            strokeEnabled: true,
            strokeColorHex: "#000000",
            strokeWidth: 1.4,
            shadowEnabled: true,
            shadowRadius: 8,
            backdropStyle: .none,
            backdropColorHex: "#000000",
            backdropOpacity: 0.0,
            backdropCornerRadius: 16
        ),
        LyricThemePreset(
            id: "ink-scroll",
            name: "宣纸水墨",
            subtitle: "宋体古韵 · 竖排歌词绝配",
            fontName: "Songti SC",
            fontSize: 30,
            fontWeight: .bold,
            secondaryFontName: "Songti SC",
            secondaryFontSize: 16,
            playedColorHex: "#B91C1C",
            playedGradientEndHex: "#D97706",
            useGradientFill: true,
            rainbowFlowEnabled: false,
            unplayedColorHex: "#1C1917",
            unplayedOpacity: 0.72,
            secondaryColorHex: "#57534E",
            glowEnabled: false,
            glowColorHex: "#B91C1C",
            glowRadius: 4,
            strokeEnabled: false,
            strokeColorHex: "#FFFFFF",
            strokeWidth: 0,
            shadowEnabled: false,
            shadowRadius: 2,
            backdropStyle: .solidPill,
            backdropColorHex: "#F5F0E6",
            backdropOpacity: 0.86,
            backdropCornerRadius: 14
        ),
        LyricThemePreset(
            id: "sunset-amber",
            name: "落日琥珀",
            subtitle: "暖金橙红渐变 · 氛围感拉满",
            fontName: "PingFang SC",
            fontSize: 32,
            fontWeight: .semibold,
            secondaryFontName: "PingFang SC",
            secondaryFontSize: 17,
            playedColorHex: "#FBBF24",
            playedGradientEndHex: "#FB7185",
            useGradientFill: true,
            rainbowFlowEnabled: false,
            unplayedColorHex: "#FEF3C7",
            unplayedOpacity: 0.52,
            secondaryColorHex: "#FDE68A",
            glowEnabled: true,
            glowColorHex: "#F59E0B",
            glowRadius: 12,
            strokeEnabled: true,
            strokeColorHex: "#27130A",
            strokeWidth: 1.0,
            shadowEnabled: true,
            shadowRadius: 6,
            backdropStyle: .darkGlass,
            backdropColorHex: "#1C100B",
            backdropOpacity: 0.42,
            backdropCornerRadius: 20
        ),
        LyricThemePreset(
            id: "jade-bamboo",
            name: "翡翠竹韵",
            subtitle: "清雅青绿渐变 · 护眼柔和",
            fontName: "Kaiti SC",
            fontSize: 33,
            fontWeight: .bold,
            secondaryFontName: "PingFang SC",
            secondaryFontSize: 16,
            playedColorHex: "#34D399",
            playedGradientEndHex: "#2DD4BF",
            useGradientFill: true,
            rainbowFlowEnabled: false,
            unplayedColorHex: "#ECFDF5",
            unplayedOpacity: 0.56,
            secondaryColorHex: "#A7F3D0",
            glowEnabled: true,
            glowColorHex: "#10B981",
            glowRadius: 9,
            strokeEnabled: true,
            strokeColorHex: "#06281E",
            strokeWidth: 1.1,
            shadowEnabled: true,
            shadowRadius: 5,
            backdropStyle: .darkGlass,
            backdropColorHex: "#061B15",
            backdropOpacity: 0.45,
            backdropCornerRadius: 18
        ),
        LyricThemePreset(
            id: "cyber-neon",
            name: "赛博流光",
            subtitle: "流动彩虹霓虹 · 动感舞台",
            fontName: "PingFang SC",
            fontSize: 34,
            fontWeight: .heavy,
            secondaryFontName: "PingFang SC",
            secondaryFontSize: 17,
            playedColorHex: "#F472B6",
            playedGradientEndHex: "#22D3EE",
            useGradientFill: true,
            rainbowFlowEnabled: true,
            unplayedColorHex: "#E2E8F0",
            unplayedOpacity: 0.48,
            secondaryColorHex: "#C4B5FD",
            glowEnabled: true,
            glowColorHex: "#E879F9",
            glowRadius: 14,
            strokeEnabled: true,
            strokeColorHex: "#090418",
            strokeWidth: 1.3,
            shadowEnabled: true,
            shadowRadius: 8,
            backdropStyle: .darkGlass,
            backdropColorHex: "#0C061C",
            backdropOpacity: 0.52,
            backdropCornerRadius: 20
        )
    ]
}

public final class ConfigStore: @unchecked Sendable {
    public let configURL: URL
    public let offsetsURL: URL

    public init(baseDirectory: URL? = nil) {
        let dir: URL
        if let baseDirectory {
            dir = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            dir = appSupport.appendingPathComponent("KuLyric", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.configURL = dir.appendingPathComponent("config.json")
        self.offsetsURL = dir.appendingPathComponent("track-offsets.json")
    }

    private func protectOriginal(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            try FileManager.default.copyItem(at: url, to: url.appendingPathExtension(UUID().uuidString + ".bak"))
            return true
        } catch { return false }
    }

    private let lock = NSLock()
    private var protected = Set<URL>()
    private func preserve(_ url: URL) {
        lock.withLock { if !protectOriginal(url) { protected.insert(url) } }
    }

    public func loadConfig() -> LyricAppearanceConfig {
        let defaults = LyricAppearanceConfig()
        guard FileManager.default.fileExists(atPath: configURL.path) else { return defaults }
        do {
            let data = try Data(contentsOf: configURL)
            guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var merged = try JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) as? [String: Any] else {
                preserve(configURL); return defaults
            }
            if (raw["schemaVersion"] as? Int ?? 1) > 2 {
                lock.withLock { _ = protected.insert(configURL) }
            }
            merged.removeValue(forKey: "activePresetId")
            merged.merge(raw) { _, new in new }
            let decoded = try JSONDecoder().decode(LyricAppearanceConfig.self, from: JSONSerialization.data(withJSONObject: merged))
            var result = decoded
            result.fontSize = min(72, max(16, result.fontSize))
            result.secondaryFontSize = min(36, max(11, result.secondaryFontSize))
            result.verticalMaxCharsPerColumn = min(32, max(8, result.verticalMaxCharsPerColumn))
            result.globalOffsetMs = min(5000, max(-5000, result.globalOffsetMs))
            result.pauseHideDelaySeconds = min(20, max(1, result.pauseHideDelaySeconds))
            result.overallOpacity = min(1, max(0.25, result.overallOpacity))
            result.hoverFadeOpacity = min(0.6, max(0.05, result.hoverFadeOpacity))
            result.verticalCharSpacing = min(14, max(0, result.verticalCharSpacing))
            result.verticalColumnSpacing = min(40, max(6, result.verticalColumnSpacing))
            result.backdropPaddingH = min(54, max(8, result.backdropPaddingH))
            result.backdropPaddingV = min(32, max(4, result.backdropPaddingV))
            result.letterSpacing = min(10, max(0, result.letterSpacing))
            result.lineSpacing = min(28, max(0, result.lineSpacing))
            result.shadowRadius = min(18, max(0, result.shadowRadius))
            result.glowRadius = min(24, max(0, result.glowRadius))
            result.strokeWidth = min(3.5, max(0, result.strokeWidth))
            result.unplayedOpacity = min(1, max(0, result.unplayedOpacity))
            result.secondaryOpacity = min(1, max(0, result.secondaryOpacity))
            result.shadowOpacity = min(1, max(0, result.shadowOpacity))
            result.backdropOpacity = min(1, max(0, result.backdropOpacity))
            result.backdropCornerRadius = min(32, max(0, result.backdropCornerRadius))
            return result
        } catch {
            preserve(configURL)
            return defaults
        }
    }

    public func saveConfig(_ config: LyricAppearanceConfig) {
        guard !lock.withLock({ protected.contains(configURL) }) else { return }
        do {
            var raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any] ?? [:]
            raw["schemaVersion"] = 2
            try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]).write(to: configURL, options: .atomic)
        } catch { NSLog("KuLyric: cannot save configuration: %@", error.localizedDescription) }
    }

    public func loadTrackOffsets() -> [String: Int] {
        guard let data = try? Data(contentsOf: offsetsURL),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else {
            preserve(offsetsURL)
            return [:]
        }
        return decoded.mapValues { min(60_000, max(-60_000, $0)) }
    }

    public func saveTrackOffsets(_ offsets: [String: Int]) {
        guard !lock.withLock({ protected.contains(offsetsURL) }), let data = try? JSONEncoder().encode(offsets) else { return }
        do { try data.write(to: offsetsURL, options: .atomic) }
        catch { NSLog("KuLyric: cannot save track offsets: %@", error.localizedDescription) }
    }
}
