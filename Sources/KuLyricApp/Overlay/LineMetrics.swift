import AppKit
import CoreText
import KuLyricCore

/// Only re-shape when a line or its font changes. Boundaries are UTF-16 indices, not character counts.
@MainActor
final class LineMetrics {
    private var cached: LyricLine?
    private var font: NSFont?
    private var tracking = 0.0
    private var edges: [Double] = []

    func progress(for line: LyricLine, at time: Int, config: LyricAppearanceConfig) -> Double {
        guard !line.words.isEmpty,
              let resolved = LyricFontBuilder.resolveNSFont(familyOrName: config.fontName, size: config.fontSize,
                                                           weight: LyricFontBuilder.mapNSWeight(config.fontWeight)) else {
            return line.progress(atTimeMs: time)
        }
        if cached != line || font != resolved || tracking != config.letterSpacing {
            cached = line
            font = resolved
            tracking = config.letterSpacing
            let attributed = NSAttributedString(string: line.text, attributes: [.font: resolved, .kern: tracking])
            let layout = CTLineCreateWithAttributedString(attributed)
            let width = max(1, CTLineGetTypographicBounds(layout, nil, nil, nil))
            var index = 0
            edges = [0]
            for word in line.words {
                index += word.text.utf16.count
                let end = CTLineGetOffsetForStringIndex(layout, min(index, attributed.length), nil) / width
                edges.append(min(1, max(edges.last ?? 0, end)))
            }
            edges[edges.count - 1] = 1
        }
        let elapsed = time - line.startMs
        for (index, word) in line.words.enumerated() where elapsed < word.endOffsetMs {
            let fraction = line.wordProgress(at: index, timeMs: time)
            return edges[index] + (edges[index + 1] - edges[index]) * fraction
        }
        return 1
    }
}
