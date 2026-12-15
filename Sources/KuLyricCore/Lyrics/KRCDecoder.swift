import Foundation
import zlib

public enum KRCError: Error, LocalizedError, Equatable {
    case invalidHeader
    case decompressionFailed
    case invalidUTF8

    public var errorDescription: String? {
        switch self {
        case .invalidHeader: return "不是有效的 KRC 文件头（缺少 krc1 标识）"
        case .decompressionFailed: return "KRC zlib 解压失败"
        case .invalidUTF8: return "KRC 解码结果不是有效 UTF-8 文本"
        }
    }
}

public enum KRCDecoder {
    public static let maxFileBytes = 2 * 1024 * 1024
    private static let maxTextBytes = 4 * 1024 * 1024
    private static let maxTime = 604_800_000

    /// Standard Kugou KRC XOR key
    public static let xorKey: [UInt8] = [
        64, 71, 97, 119, 94, 50, 116, 71,
        81, 54, 49, 45, 206, 210, 110, 105
    ]

    /// Decrypts binary KRC data (starting with `krc1`) into UTF-8 text.
    public static func decryptKRC(_ data: Data) throws -> String {
        guard data.count > 4, data.count <= maxFileBytes else { throw KRCError.invalidHeader }
        let header = Array(data.prefix(4))
        // "krc1" = [107, 114, 99, 49]
        guard header == [107, 114, 99, 49] else {
            throw KRCError.invalidHeader
        }

        let encrypted = data.subdata(in: 4..<data.count)
        var xored = [UInt8](repeating: 0, count: encrypted.count)
        encrypted.withUnsafeBytes { rawBuf in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<encrypted.count {
                xored[i] = ptr[i] ^ xorKey[i & 15]
            }
        }

        guard let decompressed = inflateZlib(xored) else {
            throw KRCError.decompressionFailed
        }
        guard var text = String(data: decompressed, encoding: .utf8) else {
            throw KRCError.invalidUTF8
        }
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        return text
    }

    /// Encodes plain KRC text into binary KRC format (useful for testing & export).
    public static func encryptKRC(_ text: String) -> Data? {
        guard let rawData = text.data(using: .utf8),
              let compressed = deflateZlib(Array(rawData)) else {
            return nil
        }
        var output = Data([107, 114, 99, 49]) // "krc1"
        var xored = [UInt8](repeating: 0, count: compressed.count)
        for i in 0..<compressed.count {
            xored[i] = compressed[i] ^ xorKey[i & 15]
        }
        output.append(contentsOf: xored)
        return output
    }

    /// Parses decrypted KRC text into a `ParsedLyric` with word-level timings, translations, and romanizations.
    public static func parseKRCText(
        _ text: String,
        fallbackTitle: String = "",
        fallbackArtist: String = "",
        source: LyricSourceKind = .kugouOnlineKRC
    ) -> ParsedLyric {
        var title = fallbackTitle
        var artist = fallbackArtist
        var offsetMs = 0
        var translationLines: [String] = []
        var romanizationLines: [String] = []

        guard text.utf8.count <= maxTextBytes else { return ParsedLyric() }
        var rawTimedLines: [(line: LyricLine, rawIndex: Int)] = []
        var rawTimedCounter = 0

        let lineRegex = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#)
        let wordRegex = try! NSRegularExpression(pattern: #"<(\d+),(\d+),\d+>([^<]*)"#)

        let rawLines = text.components(separatedBy: .newlines)
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[ti:") && trimmed.hasSuffix("]") {
                let val = String(trimmed.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                if !val.isEmpty { title = val }
                continue
            }
            if trimmed.hasPrefix("[ar:") && trimmed.hasSuffix("]") {
                let val = String(trimmed.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                if !val.isEmpty { artist = val }
                continue
            }
            if trimmed.hasPrefix("[offset:") && trimmed.hasSuffix("]") {
                let val = String(trimmed.dropFirst(8).dropLast()).trimmingCharacters(in: .whitespaces)
                if let ms = Int(val) { offsetMs = ms }
                continue
            }
            if trimmed.hasPrefix("[language:") && trimmed.hasSuffix("]") {
                let b64 = String(trimmed.dropFirst(10).dropLast())
                let parsedLang = parseLanguageBlock(b64)
                if !parsedLang.translations.isEmpty {
                    translationLines = parsedLang.translations
                }
                if !parsedLang.romanizations.isEmpty {
                    romanizationLines = parsedLang.romanizations
                }
                continue
            }

            let nsLine = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            guard let match = lineRegex.firstMatch(in: trimmed, range: fullRange) else {
                continue
            }

            let currentRawIdx = rawTimedCounter
            rawTimedCounter += 1

            guard nsLine.length <= 32_768,
                  let startMs = Int(nsLine.substring(with: match.range(at: 1))), startMs <= maxTime,
                  let durationMs = Int(nsLine.substring(with: match.range(at: 2))), durationMs <= maxTime else { continue }
            let body = nsLine.substring(with: match.range(at: 3))

            let nsBody = body as NSString
            let wordMatches = wordRegex.matches(in: body, range: NSRange(location: 0, length: nsBody.length))

            var words: [LyricWord] = []
            var fullText = ""

            if !wordMatches.isEmpty {
                for wm in wordMatches {
                    guard let wOffset = Int(nsBody.substring(with: wm.range(at: 1))), wOffset <= maxTime,
                          let wDur = Int(nsBody.substring(with: wm.range(at: 2))), wDur <= maxTime else { continue }
                    let wText = nsBody.substring(with: wm.range(at: 3))
                    if !wText.isEmpty {
                        words.append(LyricWord(id: words.count, text: wText, offsetMs: wOffset, durationMs: wDur))

                    }
                }
                // Trim leading/trailing whitespace-only words so words[] and cleanText stay 1:1 aligned
                words = Array(words.drop { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                while let last = words.last, last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    words.removeLast()
                }
                if !words.isEmpty {
                    words[0].text = words[0].text.replacingOccurrences(of: #"^\s+"#, with: "", options: .regularExpression)
                    words[words.count - 1].text = words[words.count - 1].text.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
                    for idx in words.indices { words[idx].id = idx }
                    fullText = words.map(\.text).joined()
                } else {
                    fullText = ""
                }
            } else {
                fullText = body.trimmingCharacters(in: .whitespaces)
            }

            let cleanText = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanText.isEmpty || cleanText.count > 2048 { continue }

            let line = LyricLine(
                id: rawTimedLines.count,
                startMs: startMs,
                durationMs: durationMs,
                text: cleanText,
                words: words
            )
            rawTimedLines.append((line: line, rawIndex: currentRawIdx))
        }

        // Attach translations & romanizations using the original raw timed-line index (prevents drift after blank interlude lines)
        var parsedLines: [LyricLine] = rawTimedLines.map { entry in
            var line = entry.line
            let rawIdx = entry.rawIndex
            if rawIdx < translationLines.count {
                let tr = translationLines[rawIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !tr.isEmpty && tr.count <= 2048 && !isProviderWatermark(tr) {
                    line.translation = tr
                }
            }
            if rawIdx < romanizationLines.count {
                let roma = romanizationLines[rawIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !roma.isEmpty && roma.count <= 2048 {
                    line.romanization = roma
                }
            }
            return line
        }

        // Ensure sorted by startMs and fill missing durations
        parsedLines.sort { $0.startMs < $1.startMs }
        for i in parsedLines.indices {
            parsedLines[i].id = i
            if parsedLines[i].durationMs <= 0 {
                if i + 1 < parsedLines.count {
                    parsedLines[i].durationMs = max(500, parsedLines[i + 1].startMs - parsedLines[i].startMs)
                } else {
                    parsedLines[i].durationMs = 4000
                }
            }
        }

        let hasWordTiming = parsedLines.contains { !$0.words.isEmpty }
        return ParsedLyric(
            title: title,
            artist: artist,
            lines: parsedLines,
            hasWordTiming: hasWordTiming,
            source: source,
            offsetMs: offsetMs
        )
    }

    /// Parses standard LRC text (including multi-tag lines & same-timestamp bilingual lines).
    public static func parseLRCText(
        _ text: String,
        fallbackTitle: String = "",
        fallbackArtist: String = "",
        source: LyricSourceKind = .kugouOnlineLRC
    ) -> ParsedLyric {
        var title = fallbackTitle
        var artist = fallbackArtist
        var offsetMs = 0

        guard text.utf8.count <= maxTextBytes else { return ParsedLyric() }
        let tagRegex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
        var timedEntries: [(startMs: Int, text: String)] = []

        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[ti:") && trimmed.hasSuffix("]") {
                let v = String(trimmed.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { title = v }
                continue
            }
            if trimmed.hasPrefix("[ar:") && trimmed.hasSuffix("]") {
                let v = String(trimmed.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { artist = v }
                continue
            }
            if trimmed.hasPrefix("[offset:") && trimmed.hasSuffix("]") {
                let v = String(trimmed.dropFirst(8).dropLast()).trimmingCharacters(in: .whitespaces)
                if let ms = Int(v) { offsetMs = ms }
                continue
            }

            let nsLine = trimmed as NSString
            guard nsLine.length <= 32_768 else { continue }
            let matches = tagRegex.matches(in: trimmed, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }

            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let body = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty || body.count > 2048 || matches.count > 64 { continue }

            for m in matches {
                let min = Int(nsLine.substring(with: m.range(at: 1))) ?? 0
                let sec = Int(nsLine.substring(with: m.range(at: 2))) ?? 0
                var fracMs = 0
                if m.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: m.range(at: 3))
                    if fracStr.count == 1 { fracMs = (Int(fracStr) ?? 0) * 100 }
                    else if fracStr.count == 2 { fracMs = (Int(fracStr) ?? 0) * 10 }
                    else { fracMs = Int(fracStr.prefix(3)) ?? 0 }
                }
                let startMs = min * 60_000 + sec * 1000 + fracMs
                guard timedEntries.count < 50_000 else { return ParsedLyric() }
                timedEntries.append((startMs, body))
            }
        }

        timedEntries.sort { $0.startMs < $1.startMs }

        // Merge consecutive entries with identical timestamps as primary + translation
        var merged: [LyricLine] = []
        for entry in timedEntries {
            if let lastIdx = merged.indices.last, merged[lastIdx].startMs == entry.startMs {
                if merged[lastIdx].translation == nil {
                    merged[lastIdx].translation = entry.text
                }
            } else {
                merged.append(LyricLine(
                    id: merged.count,
                    startMs: entry.startMs,
                    durationMs: 0,
                    text: entry.text
                ))
            }
        }

        for i in merged.indices {
            if i + 1 < merged.count {
                merged[i].durationMs = max(400, merged[i + 1].startMs - merged[i].startMs)
            } else {
                merged[i].durationMs = 4500
            }
        }

        return ParsedLyric(
            title: title,
            artist: artist,
            lines: merged,
            hasWordTiming: false,
            source: source,
            offsetMs: offsetMs
        )
    }

    // MARK: - Private Helpers

    private struct LanguageBlock: Decodable {
        struct Entry: Decodable {
            let type: Int?
            let lyricContent: [[String]]?
        }
        let content: [Entry]?
    }

    private static func parseLanguageBlock(_ base64String: String) -> (translations: [String], romanizations: [String]) {
        guard let data = Data(base64Encoded: base64String),
              let block = try? JSONDecoder().decode(LanguageBlock.self, from: data),
              let entries = block.content else {
            return ([], [])
        }

        var translations: [String] = []
        var romanizations: [String] = []

        for entry in entries {
            guard let rows = entry.lyricContent else { continue }
            if entry.type == 1 {
                translations = rows.map { $0.joined().trimmingCharacters(in: .whitespaces) }
            } else if entry.type == 0 {
                romanizations = rows.map { $0.joined(separator: " ").trimmingCharacters(in: .whitespaces) }
            }
        }
        return (translations, romanizations)
    }

    private static func isProviderWatermark(_ text: String) -> Bool {
        text.contains("歌词翻译由") || text.contains("大模型提供")
    }

    private static func inflateZlib(_ input: [UInt8]) -> Data? {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let success: Bool = input.withUnsafeBufferPointer { srcPtr in
            guard let base = srcPtr.baseAddress else { return false }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(input.count)

            while true {
                let status: Int32 = buffer.withUnsafeMutableBufferPointer { dstPtr in
                    stream.next_out = dstPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
                guard output.count <= maxTextBytes else { return false }
                if status == Z_STREAM_END {
                    return true
                }
                if status != Z_OK {
                    return false
                }
            }
        }
        return success ? output : nil
    }

    private static func deflateZlib(_ input: [UInt8]) -> [UInt8]? {
        var stream = z_stream()
        let initStatus = deflateInit_(&stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output: [UInt8] = []
        let chunkSize = 16384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let success: Bool = input.withUnsafeBufferPointer { srcPtr in
            stream.next_in = UnsafeMutablePointer(mutating: srcPtr.baseAddress)
            stream.avail_in = uInt(input.count)

            while true {
                let status: Int32 = buffer.withUnsafeMutableBufferPointer { dstPtr in
                    stream.next_out = dstPtr.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
                if status == Z_STREAM_END {
                    return true
                }
                if status != Z_OK && status != Z_BUF_ERROR {
                    return false
                }
            }
        }
        return success ? output : nil
    }
}
