import KuLyricCore
import SwiftUI

/// True vertical typography desktop lyrics renderer (古典卷轴 / 日系竖排).
/// Uses stable glyph identities (zero 30fps view churn) and dynamically fits vertical height without clipping.
public struct VerticalLyricView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    public var isHoveringUnlocked: Bool

    @State private var cache = ColumnCache()
    public let maxAvailableHeight: CGFloat
    public let maxAvailableWidth: CGFloat

    public init(coordinator: LyricCoordinator, isHoveringUnlocked: Bool, maxAvailableHeight: CGFloat = 560, maxAvailableWidth: CGFloat = 900) {
        self.coordinator = coordinator
        self.isHoveringUnlocked = isHoveringUnlocked
        self.maxAvailableHeight = maxAvailableHeight
        self.maxAvailableWidth = maxAvailableWidth
    }

    private var config: LyricAppearanceConfig { coordinator.config }
    private var snapshot: LyricSnapshot { coordinator.snapshot }

    public var body: some View {
        let availableInnerHeight = max(140, maxAvailableHeight - config.backdropPaddingV * 2 - 8)
        let rawCellStep = CGFloat(config.fontSize * 1.08 + config.verticalCharSpacing)
        let maxFittingChars = max(1, Int(floor(availableInnerHeight / max(12, rawCellStep))))
        let effectiveMaxChars = min(max(6, config.verticalMaxCharsPerColumn), maxFittingChars)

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

        let secondaryLimit = max(1, Int(availableInnerHeight / (config.secondaryFontSize * 1.12 + max(1, config.verticalCharSpacing * 0.6))))
        let key = ColumnKey(active: snapshot.currentLine, next: snapshot.nextLine, fallback: fallback,
                            primaryLimit: effectiveMaxChars, secondaryLimit: secondaryLimit,
                            translated: config.showTranslation, preview: config.verticalShowNextLine,
                            rightToLeft: config.verticalDirection == .rightToLeft)
        let columns = cache.layout(key)
        let spacing = config.verticalColumnSpacing * Double(max(0, columns.count - 1))
        let width = columns.reduce(spacing) { $0 + ($1.kind == .primary ? config.fontSize * 1.08 : config.secondaryFontSize * 1.12) }
        let scale = min(1, max(1, maxAvailableWidth - config.backdropPaddingH * 2 - 12) / max(1, width))

        LyricBackdropContainer(config: config, isHoveredUnlocked: isHoveringUnlocked) {
            HStack(alignment: .top, spacing: config.verticalColumnSpacing) {
                ForEach(columns) { col in
                    VerticalLyricColumnView(
                        column: col,
                        time: snapshot.effectiveTimeMs,
                        primaryFont: primaryFont,
                        secondaryFont: secondaryFont,
                        config: config
                    )
                }
            }
            .fixedSize()
            .scaleEffect(scale, anchor: .top)
            .frame(width: width * scale)
            .environment(\.lyricPhase, config.rainbowFlowEnabled ? Double(max(0, snapshot.effectiveTimeMs)) * 0.00022 : 0)
            .animation(lineAnimation, value: snapshot.currentIndex)
        }
        .fixedSize(horizontal: true, vertical: true)
    }

    private var lineAnimation: Animation? {
        switch config.transitionStyle {
        case .none: return nil
        case .fade: return .easeInOut(duration: 0.25)
        case .slide, .scaleBreath: return .spring(response: 0.35, dampingFraction: 0.84)
        }
    }

    private var fallback: String {
        guard snapshot.currentLine == nil else { return "" }
        if let next = snapshot.nextLine { return next.text }
        if let track = coordinator.currentTrack { return "\(track.displayTitle)·\(track.displayArtist)" }
        return "等待酷狗音乐"
    }
}

private struct ColumnKey: Equatable {
    let active: LyricLine?, next: LyricLine?, fallback: String
    let primaryLimit: Int, secondaryLimit: Int
    let translated: Bool, preview: Bool, rightToLeft: Bool
}

private final class ColumnCache {
    private var key: ColumnKey?
    private var columns: [VerticalColumnModel] = []

    func layout(_ input: ColumnKey) -> [VerticalColumnModel] {
        if key == input { return columns }
        key = input
        columns = []
        func append(_ text: String, _ kind: VerticalColumnKind, limit: Int, line: LyricLine? = nil) {
            var glyphs: [VerticalGlyph] = []
            func flush() {
                guard !glyphs.isEmpty else { return }
                let id = "\(input.active?.id ?? -1)-\(columns.count)"
                columns.append(VerticalColumnModel(id: id, kind: kind, glyphs: glyphs))
                glyphs = []
            }
            func run(_ value: String, start: Int, duration: Int) {
                let step = Double(duration) / Double(max(1, value.count))
                for (i, ch) in value.enumerated() {
                    if glyphs.count == limit { flush() }
                    if ch == " " && glyphs.isEmpty { continue }
                    glyphs.append(VerticalGlyph(id: glyphs.count, char: ch, start: Double(start) + Double(i) * step, duration: step))
                }
            }
            if let line, !line.words.isEmpty {
                for word in line.words { run(word.text, start: line.startMs + word.offsetMs, duration: word.durationMs) }
            } else {
                run(text, start: line?.startMs ?? -1, duration: line?.durationMs ?? 0)
            }
            flush()
        }
        if let active = input.active {
            append(active.text, .primary, limit: input.primaryLimit, line: active)
            if input.translated, let translation = active.translation {
                append(translation, .translation, limit: input.secondaryLimit)
            }
            if input.preview, let next = input.next {
                append(next.text, .nextPreview, limit: input.secondaryLimit)
            }
        } else { append(input.fallback, .primary, limit: input.primaryLimit) }
        if input.rightToLeft { columns.reverse() }
        return columns
    }
}

private struct VerticalGlyph: Identifiable, Equatable {
    let id: Int
    let char: Character
    let start: Double, duration: Double

    func progress(at time: Int) -> Double {
        if start < 0 { return 1 }
        return min(1, max(0, (Double(time) - start) / max(0.001, duration)))
    }
}

private enum VerticalColumnKind {
    case primary
    case nextPreview
    case translation
}

private struct VerticalColumnModel: Identifiable {
    let id: String
    let kind: VerticalColumnKind
    let glyphs: [VerticalGlyph]
}

private struct VerticalLyricColumnView: View {
    let column: VerticalColumnModel
    let time: Int
    let primaryFont: Font
    let secondaryFont: Font
    let config: LyricAppearanceConfig

    private var isPrimary: Bool { column.kind == .primary }

    var body: some View {
        VStack(spacing: isPrimary ? config.verticalCharSpacing : max(1, config.verticalCharSpacing * 0.6)) {
            ForEach(column.glyphs) { glyph in
                verticalCharView(glyph)
            }
        }
        .opacity(columnOpacity)
    }

    private var columnOpacity: Double {
        switch column.kind {
        case .primary: return 1.0
        case .nextPreview: return 0.72
        case .translation: return 0.78
        }
    }

    @ViewBuilder
    private func verticalCharView(_ glyph: VerticalGlyph) -> some View {
        let progress = config.karaokeEnabled ? glyph.progress(at: time) : 1
        let mapped = mapVerticalPunctuation(glyph.char)
        let isLatinOrDigit = glyph.char.isASCII && (glyph.char.isLetter || glyph.char.isNumber)
        let font = isPrimary ? primaryFont : secondaryFont
        let cellSide = CGFloat(isPrimary ? config.fontSize * 1.08 : config.secondaryFontSize * 1.12)

        if glyph.char == " " {
            Color.clear.frame(width: cellSide, height: cellSide * 0.42)
        } else {
            ZStack {
                if config.strokeEnabled && config.strokeWidth > 0.1 {
                    let d = CGFloat(isPrimary ? config.strokeWidth : config.strokeWidth * 0.65)
                    let strokeColor = Color(hex: config.strokeColorHex)
                    Group {
                        Text(mapped).offset(x: d, y: 0)
                        Text(mapped).offset(x: -d, y: 0)
                        Text(mapped).offset(x: 0, y: d)
                        Text(mapped).offset(x: 0, y: -d)
                        Text(mapped).offset(x: d * 0.72, y: d * 0.72)
                        Text(mapped).offset(x: -d * 0.72, y: d * 0.72)
                        Text(mapped).offset(x: d * 0.72, y: -d * 0.72)
                        Text(mapped).offset(x: -d * 0.72, y: -d * 0.72)
                    }
                    .font(font)
                    .foregroundStyle(strokeColor)
                }

                // Base unplayed glyph
                Text(mapped)
                    .font(font)
                    .foregroundStyle(
                        isPrimary
                            ? Color(hex: config.unplayedColorHex).opacity(config.unplayedOpacity)
                            : Color(hex: config.secondaryColorHex).opacity(config.secondaryOpacity)
                    )

                // Played karaoke top-to-bottom fill sweep
                if isPrimary && progress > 0 {
                    Text(mapped)
                        .font(font)
                        .overlay(
                            PlayedFillStyle(config: config, isVertical: true)
                                .mask(Text(mapped).font(font))
                        )
                        .mask(
                            GeometryReader { geo in
                                Rectangle()
                                    .frame(width: geo.size.width * 1.4, height: max(0, geo.size.height * progress))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            }
                        )
                        .shadow(
                            color: config.glowEnabled ? Color(hex: config.glowColorHex).opacity(0.70) : .clear,
                            radius: config.glowEnabled ? config.glowRadius * 0.85 : 0,
                            x: 0,
                            y: 0
                        )
                }
            }
            .rotationEffect(isLatinOrDigit ? .degrees(90) : .degrees(0))
            .frame(width: cellSide, height: cellSide)
            .shadow(
                color: config.shadowEnabled ? Color(hex: config.shadowColorHex).opacity(config.shadowOpacity) : .clear,
                radius: config.shadowEnabled ? config.shadowRadius * 0.8 : 0,
                x: 0,
                y: 1
            )
        }
    }

    private func mapVerticalPunctuation(_ ch: Character) -> String {
        switch ch {
        case "(", "（": return "︵"
        case ")", "）": return "︶"
        case "「": return "﹁"
        case "」": return "﹂"
        case "『": return "﹃"
        case "』": return "﹄"
        case "《": return "︽"
        case "》": return "︾"
        case "【": return "︻"
        case "】": return "︼"
        case "—", "–", "-": return "︱"
        case "…": return "⋮"
        default: return String(ch)
        }
    }
}
