import AppKit
import KuLyricCore
import SwiftUI

@MainActor
public enum LyricFontBuilder {
    private struct Key: Hashable {
        let name: String, size: CGFloat, weight: CGFloat
    }
    private static var fonts: [Key: NSFont] = [:]
    public static func swiftUIFont(name: String, size: Double, weight: LyricFontWeightOption) -> Font {
        let nsWeight = mapNSWeight(weight)
        let cgSize = CGFloat(max(8, size))
        if let nsFont = resolveNSFont(familyOrName: name, size: cgSize, weight: nsWeight) {
            return Font(nsFont)
        }
        return Font.system(size: cgSize, weight: mapSwiftUIWeight(weight))
    }

    public static func resolveNSFont(familyOrName: String, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        let key = Key(name: familyOrName, size: size, weight: weight.rawValue)
        if let cached = fonts[key] { return cached }
        let result = makeFont(familyOrName, size: size, weight: weight)
        if fonts.count >= 128 { fonts.removeAll(keepingCapacity: true) }
        fonts[key] = result
        return result
    }

    private static func makeFont(_ familyOrName: String, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        let trimmed = familyOrName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "System" || trimmed == "系统默认" {
            return NSFont.systemFont(ofSize: size, weight: weight)
        }
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: trimmed,
            .traits: [NSFontDescriptor.TraitKey.weight: weight]
        ])
        if let f = NSFont(descriptor: descriptor, size: size),
           f.familyName?.caseInsensitiveCompare(trimmed) == .orderedSame
            || f.fontName.lowercased().contains(trimmed.lowercased().replacingOccurrences(of: " ", with: "")) {
            return f
        }
        if let direct = NSFont(name: trimmed, size: size) {
            return direct
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    public static func mapNSWeight(_ w: LyricFontWeightOption) -> NSFont.Weight {
        switch w {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }

    public static func mapSwiftUIWeight(_ w: LyricFontWeightOption) -> Font.Weight {
        switch w {
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }

    public static func availableSystemFontFamilies() -> [String] {
        let families = NSFontManager.shared.availableFontFamilies
        // Put popular Chinese & macOS fonts near top in a predictable order when browsing
        let preferred = [
            "PingFang SC", "Songti SC", "Kaiti SC", "Heiti SC", "STSong", "STKaiti",
            "STFangsong", "Hiragino Sans GB", "Yuanti SC", "SF Pro Display", "Avenir Next", "Georgia"
        ]
        let existingSet = Set(families)
        let top = preferred.filter { existingSet.contains($0) }
        let rest = families.filter { !top.contains($0) }.sorted()
        return ["系统默认"] + top + rest
    }
}

/// Renders crisp stroked text with optional drop shadow.
public struct StrokedLyricText: View {
    public let text: String
    public let font: Font
    public let letterSpacing: Double
    public let strokeEnabled: Bool
    public let strokeColor: Color
    public let strokeWidth: Double

    public init(
        text: String,
        font: Font,
        letterSpacing: Double,
        strokeEnabled: Bool,
        strokeColor: Color,
        strokeWidth: Double
    ) {
        self.text = text
        self.font = font
        self.letterSpacing = letterSpacing
        self.strokeEnabled = strokeEnabled
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
    }

    public var body: some View {
        ZStack {
            if strokeEnabled && strokeWidth > 0.1 {
                let d = CGFloat(strokeWidth)
                let diag = d * 0.72
                Group {
                    baseText.offset(x: d, y: 0)
                    baseText.offset(x: -d, y: 0)
                    baseText.offset(x: 0, y: d)
                    baseText.offset(x: 0, y: -d)
                    baseText.offset(x: diag, y: diag)
                    baseText.offset(x: -diag, y: diag)
                    baseText.offset(x: diag, y: -diag)
                    baseText.offset(x: -diag, y: -diag)
                }
                .foregroundStyle(strokeColor)
            }
        }
    }

    private var baseText: some View {
        Text(text)
            .font(font)
            .tracking(letterSpacing)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }
}

extension EnvironmentValues {
    @Entry var lyricPhase: Double = 0
}

/// Builds the active played fill brush (solid, dual-color gradient, or animated rainbow flow).
public struct PlayedFillStyle: View {
    public let config: LyricAppearanceConfig
    @Environment(\.lyricPhase) private var phase
    public let isVertical: Bool

    public init(config: LyricAppearanceConfig, isVertical: Bool = false) {
        self.config = config
        self.isVertical = isVertical
    }

    public var body: some View {
        if config.rainbowFlowEnabled {
            LinearGradient(colors: rainbowColors(phase: phase),
                           startPoint: isVertical ? .top : .leading,
                           endPoint: isVertical ? .bottom : .trailing)
        } else if config.useGradientFill {
            LinearGradient(
                colors: [Color(hex: config.playedColorHex), Color(hex: config.playedGradientEndHex)],
                startPoint: isVertical ? .top : .leading,
                endPoint: isVertical ? .bottom : .trailing
            )
        } else {
            Color(hex: config.playedColorHex)
        }
    }

    private func rainbowColors(phase: Double) -> [Color] {
        let stops = 6
        return (0..<stops).map { idx in
            let hue = (phase + Double(idx) / Double(stops)).truncatingRemainder(dividingBy: 1.0)
            return Color(hue: hue, saturation: 0.78, brightness: 0.98)
        }
    }
}

/// Backdrop container matching macOS glass / pill / frameless modes.
public struct LyricBackdropContainer<Content: View>: View {
    public let config: LyricAppearanceConfig
    public let isHoveredUnlocked: Bool
    @ViewBuilder public let content: () -> Content

    public init(
        config: LyricAppearanceConfig,
        isHoveredUnlocked: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.config = config
        self.isHoveredUnlocked = isHoveredUnlocked
        self.content = content
    }

    public var body: some View {
        content()
            .padding(.horizontal, config.backdropPaddingH)
            .padding(.vertical, config.backdropPaddingV)
            .background(backdropView)
            .clipShape(RoundedRectangle(cornerRadius: config.backdropCornerRadius, style: .continuous))
            .overlay(borderOverlay)
    }

    @ViewBuilder
    private var backdropView: some View {
        switch config.backdropStyle {
        case .none:
            if isHoveredUnlocked {
                RoundedRectangle(cornerRadius: config.backdropCornerRadius, style: .continuous)
                    .fill(Color.black.opacity(0.24))
            } else {
                // Nearly invisible hit fill within the lyric pill only so frameless text gaps remain draggable
                Color.white.opacity(0.008)
            }
        case .frostedGlass:
            ZStack {
                NativeVisualEffectView(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    appearanceName: .aqua
                )
                Color.white.opacity(config.backdropOpacity * 0.25)
            }
        case .darkGlass:
            ZStack {
                NativeVisualEffectView(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    appearanceName: .vibrantDark
                )
                Color(hex: config.backdropColorHex).opacity(config.backdropOpacity * 0.55)
            }
        case .solidPill:
            Color(hex: config.backdropColorHex).opacity(config.backdropOpacity)
        }
    }

    @ViewBuilder
    private var borderOverlay: some View {
        if config.backdropStyle != .none || isHoveredUnlocked {
            RoundedRectangle(cornerRadius: config.backdropCornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isHoveredUnlocked ? 0.34 : 0.20),
                            Color.white.opacity(0.05)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
        }
    }
}

private struct OverlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 22, height: 20)
            .contentShape(Rectangle())
            .background(.white.opacity(configuration.isPressed ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 5))
            .opacity(enabled ? 1 : 0.4)
    }
}

/// Compact floating controls bar shown only when hovering an unlocked lyric window.
public struct OverlayQuickControlsBar: View {
    @ObservedObject public var coordinator: LyricCoordinator
    public let compact: Bool

    public init(coordinator: LyricCoordinator, compact: Bool = false) {
        self.coordinator = coordinator
        self.compact = compact
    }

    public var body: some View {
        Group {
            if compact {
                // Two rows keep the controls compact on vertical lyrics.
                VStack(spacing: 5) {
                    HStack(spacing: 10) {
                        Button(action: { coordinator.previousTrack() }) { Image(systemName: "backward.fill") }
                            .help("上一首")
                            .disabled(!coordinator.canControlPlayback)
                        Button(action: { coordinator.togglePlayPause() }) {
                            Image(systemName: coordinator.currentTrack?.isPlaying == true ? "pause.fill" : "play.fill")
                        }
                        .help("播放 / 暂停")
                        .disabled(!coordinator.canControlPlayback)
                        Button(action: { coordinator.nextTrack() }) { Image(systemName: "forward.fill") }
                            .help("下一首")
                            .disabled(!coordinator.canControlPlayback)
                        Button(action: { coordinator.toggleOrientation() }) { Image(systemName: "text.aligncenter") }
                            .help("切换横屏歌词")
                    }
                    HStack(spacing: 10) {
                        Button(action: { coordinator.config.fontSize = max(16, coordinator.config.fontSize - 2) }) {
                            Image(systemName: "textformat.size.smaller")
                        }
                        .help("缩小字号 (也可 ⌘+滚轮)")
                        Button(action: { coordinator.config.fontSize = min(72, coordinator.config.fontSize + 2) }) {
                            Image(systemName: "textformat.size.larger")
                        }
                        .help("放大字号 (也可 ⌘+滚轮)")
                        Button(action: { coordinator.toggleLock() }) { Image(systemName: "lock.open.fill") }
                            .help("锁定位置并开启点击穿透 (⌃⌥⌘K)")
                        Button(action: { coordinator.toggleVisibility() }) { Image(systemName: "xmark") }
                            .help("隐藏桌面歌词 (⌃⌥⌘L)")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.66))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                )
            } else {
                HStack(spacing: 10) {
                    Button(action: { coordinator.previousTrack() }) { Image(systemName: "backward.fill") }
                        .help("上一首")
                        .disabled(!coordinator.canControlPlayback)
                    Button(action: { coordinator.togglePlayPause() }) {
                        Image(systemName: coordinator.currentTrack?.isPlaying == true ? "pause.fill" : "play.fill")
                    }
                    .help("播放 / 暂停")
                    .disabled(!coordinator.canControlPlayback)
                    Button(action: { coordinator.nextTrack() }) { Image(systemName: "forward.fill") }
                        .help("下一首")
                        .disabled(!coordinator.canControlPlayback)

                    Divider().frame(height: 11).opacity(0.35)

                    Button(action: { coordinator.toggleOrientation() }) { Image(systemName: "text.alignright") }
                        .help("切换竖屏歌词")
                    Button(action: { coordinator.config.fontSize = max(16, coordinator.config.fontSize - 2) }) {
                        Image(systemName: "textformat.size.smaller")
                    }
                    .help("缩小字号 (也可 ⌘+滚轮)")
                    Button(action: { coordinator.config.fontSize = min(72, coordinator.config.fontSize + 2) }) {
                        Image(systemName: "textformat.size.larger")
                    }
                    .help("放大字号 (也可 ⌘+滚轮)")

                    Divider().frame(height: 11).opacity(0.35)

                    Button(action: { coordinator.toggleLock() }) { Image(systemName: "lock.open.fill") }
                        .help("锁定位置并开启点击穿透 (⌃⌥⌘K)")
                    Button(action: { coordinator.toggleVisibility() }) { Image(systemName: "xmark") }
                        .help("隐藏桌面歌词 (⌃⌥⌘L)")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.66))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                )
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white.opacity(0.92))
        .buttonStyle(OverlayButtonStyle())
    }
}
