import KuLyricCore
import SwiftUI

/// Horizontal desktop lyrics renderer supporting single-line, two-line, alternating karaoke,
/// word-by-word sweep, gradient/rainbow/glow/stroke/shadow effects, and bilingual sublines.
public struct HorizontalLyricView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    public var isHoveringUnlocked: Bool

    public let maxContentWidth: CGFloat

    public init(coordinator: LyricCoordinator, isHoveringUnlocked: Bool, maxContentWidth: CGFloat = 980) {
        self.coordinator = coordinator
        self.isHoveringUnlocked = isHoveringUnlocked
        self.maxContentWidth = maxContentWidth
    }

    private var config: LyricAppearanceConfig { coordinator.config }
    private var snapshot: LyricSnapshot { coordinator.snapshot }

    public var body: some View {
        let primaryFont = LyricFontBuilder.swiftUIFont(
            name: config.fontName,
            size: config.fontSize,
            weight: config.fontWeight
        )
        let secondaryFont = LyricFontBuilder.swiftUIFont(
            name: config.secondaryFontName,
            size: config.secondaryFontSize,
            weight: .medium
        )

        LyricBackdropContainer(config: config, isHoveredUnlocked: isHoveringUnlocked) {
            VStack(alignment: swiftAlignment, spacing: config.lineSpacing) {
                switch config.horizontalLayout {
                case .singleLine:
                    activePrimaryLineView(font: primaryFont)
                    subLinesView(font: secondaryFont)

                case .twoLine:
                    activePrimaryLineView(font: primaryFont)
                    subLinesView(font: secondaryFont)
                    if !snapshot.isBeforeFirstLine, let next = snapshot.nextLine {
                        secondaryPreviewLine(next.text, font: secondaryFont)
                    }

                case .alternatingTwoLine:
                    alternatingRows(primaryFont: primaryFont, secondaryFont: secondaryFont)
                    subLinesView(font: secondaryFont)
                }
            }
            .frame(minWidth: config.horizontalLayout == .alternatingTwoLine ? min(520, maxContentWidth) : 220, alignment: frameAlignment)
            .frame(maxWidth: maxContentWidth, alignment: frameAlignment)
            .animation(lineAnimation, value: snapshot.currentIndex)
            .environment(\.lyricPhase, config.rainbowFlowEnabled ? Double(max(0, snapshot.effectiveTimeMs)) * 0.00022 : 0)
        }
    }

    private var swiftAlignment: HorizontalAlignment {
        switch config.horizontalAlignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private var frameAlignment: Alignment {
        switch config.horizontalAlignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private var lineAnimation: Animation? {
        switch config.transitionStyle {
        case .none: return nil
        case .fade: return .easeInOut(duration: 0.24)
        case .slide: return .spring(response: 0.34, dampingFraction: 0.84)
        case .scaleBreath: return .spring(response: 0.36, dampingFraction: 0.72)
        }
    }

    @ViewBuilder
    private func activePrimaryLineView(font: Font) -> some View {
        if let line = snapshot.currentLine {
            KaraokeHorizontalLine(
                text: line.text,
                progress: config.karaokeEnabled ? snapshot.lineProgress : 1.0,
                font: font,
                config: config,
                isActive: true
            )
            .id("h-line-\(line.id)")
            .transition(lineTransition)
        } else if snapshot.isBeforeFirstLine, let upcoming = snapshot.nextLine {
            VStack(spacing: 4) {
                Text(headerTrackCaption)
                    .font(LyricFontBuilder.swiftUIFont(name: config.secondaryFontName, size: max(13, config.secondaryFontSize - 2), weight: .medium))
                    .foregroundStyle(Color(hex: config.secondaryColorHex).opacity(0.85))
                KaraokeHorizontalLine(
                    text: upcoming.text,
                    progress: 0,
                    font: font,
                    config: config,
                    isActive: false
                )
            }
        } else {
            KaraokeHorizontalLine(
                text: headerTrackCaption,
                progress: 1.0,
                font: font,
                config: config,
                isActive: true
            )
        }
    }

    @ViewBuilder
    private func alternatingRows(primaryFont: Font, secondaryFont: Font) -> some View {
        let idx = snapshot.currentIndex ?? 0
        let isEven = (idx % 2 == 0)
        let activeLine = snapshot.currentLine
        let nextLine = snapshot.nextLine

        VStack(spacing: config.lineSpacing + 2) {
            HStack {
                if isEven {
                    if let activeLine {
                        KaraokeHorizontalLine(
                            text: activeLine.text,
                            progress: config.karaokeEnabled ? snapshot.lineProgress : 1.0,
                            font: primaryFont,
                            config: config,
                            isActive: true
                        )
                    } else {
                        KaraokeHorizontalLine(text: headerTrackCaption, progress: 1, font: primaryFont, config: config, isActive: true)
                    }
                } else if let nextLine {
                    KaraokeHorizontalLine(
                        text: nextLine.text,
                        progress: 0,
                        font: primaryFont,
                        config: config,
                        isActive: false
                    )
                    .opacity(0.75)
                }
                Spacer(minLength: 24)
            }

            HStack {
                Spacer(minLength: 24)
                if !isEven {
                    if let activeLine {
                        KaraokeHorizontalLine(
                            text: activeLine.text,
                            progress: config.karaokeEnabled ? snapshot.lineProgress : 1.0,
                            font: primaryFont,
                            config: config,
                            isActive: true
                        )
                    }
                } else if let nextLine {
                    KaraokeHorizontalLine(
                        text: nextLine.text,
                        progress: 0,
                        font: primaryFont,
                        config: config,
                        isActive: false
                    )
                    .opacity(0.75)
                }
            }
        }
    }

    @ViewBuilder
    private func subLinesView(font: Font) -> some View {
        if config.showRomanization, let roma = snapshot.currentLine?.romanization, !roma.isEmpty {
            secondaryPreviewLine(roma, font: font.italic())
        }
        if config.showTranslation, let tr = snapshot.currentLine?.translation, !tr.isEmpty {
            secondaryPreviewLine(tr, font: font)
        }
    }

    private func secondaryPreviewLine(_ text: String, font: Font) -> some View {
        ZStack {
            StrokedLyricText(
                text: text,
                font: font,
                letterSpacing: config.letterSpacing * 0.5,
                strokeEnabled: config.strokeEnabled,
                strokeColor: Color(hex: config.strokeColorHex).opacity(0.8),
                strokeWidth: max(0.5, config.strokeWidth * 0.7)
            )
            Text(text)
                .font(font)
                .tracking(config.letterSpacing * 0.5)
                .foregroundStyle(Color(hex: config.secondaryColorHex).opacity(config.secondaryOpacity))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .shadow(
            color: config.shadowEnabled ? Color(hex: config.shadowColorHex).opacity(config.shadowOpacity * 0.8) : .clear,
            radius: config.shadowRadius * 0.7,
            x: 0,
            y: 1
        )
    }

    private var headerTrackCaption: String {
        if coordinator.isPreviewDemoActive {
            return "KuLyric · 酷狗桌面歌词预览"
        }
        if let t = coordinator.currentTrack, t.isValidTrack {
            return "\(t.displayTitle) — \(t.displayArtist)"
        }
        return "等待酷狗音乐播放…"
    }

    private var lineTransition: AnyTransition {
        switch config.transitionStyle {
        case .none: return .identity
        case .fade: return .opacity
        case .slide: return .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .move(edge: .top).combined(with: .opacity))
        case .scaleBreath: return .scale(scale: 0.94).combined(with: .opacity)
        }
    }
}

/// Core single-line horizontal karaoke renderer with word sweep, glow, stroke, and shadow.
public struct KaraokeHorizontalLine: View {
    public let text: String
    public let progress: Double
    public let font: Font
    public let config: LyricAppearanceConfig
    public let isActive: Bool

    public init(text: String, progress: Double, font: Font, config: LyricAppearanceConfig, isActive: Bool) {
        self.text = text
        self.progress = progress
        self.font = font
        self.config = config
        self.isActive = isActive
    }

    public var body: some View {
        let clamped = min(1.0, max(0.0, progress))
        ZStack {
            // 1. Crisp outline stroke behind text
            StrokedLyricText(
                text: text,
                font: font,
                letterSpacing: config.letterSpacing,
                strokeEnabled: config.strokeEnabled,
                strokeColor: Color(hex: config.strokeColorHex),
                strokeWidth: config.strokeWidth
            )

            // 2. Unplayed base text
            baseText
                .foregroundStyle(Color(hex: config.unplayedColorHex).opacity(config.unplayedOpacity))

            // 3. Played karaoke overlay with horizontal progressive mask
            if isActive && clamped > 0 {
                baseText
                    .overlay(
                        PlayedFillStyle(config: config, isVertical: false)
                            .mask(baseText)
                    )
                    .mask(
                        GeometryReader { geo in
                            Rectangle()
                                .frame(width: max(0, geo.size.width * clamped), height: geo.size.height * 1.4)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        }
                    )
                    .shadow(
                        color: config.glowEnabled ? Color(hex: config.glowColorHex).opacity(0.72) : .clear,
                        radius: config.glowEnabled ? config.glowRadius : 0,
                        x: 0,
                        y: 0
                    )
                    .shadow(
                        color: config.glowEnabled ? Color(hex: config.glowColorHex).opacity(0.35) : .clear,
                        radius: config.glowEnabled ? config.glowRadius * 1.8 : 0,
                        x: 0,
                        y: 0
                    )
            }
        }
        .shadow(
            color: config.shadowEnabled ? Color(hex: config.shadowColorHex).opacity(config.shadowOpacity) : .clear,
            radius: config.shadowEnabled ? config.shadowRadius : 0,
            x: 0,
            y: 2
        )
        .scaleEffect(isActive && config.transitionStyle == .scaleBreath ? 1.02 : 1.0)
    }

    private var baseText: some View {
        Text(text)
            .font(font)
            .tracking(config.letterSpacing)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }
}
