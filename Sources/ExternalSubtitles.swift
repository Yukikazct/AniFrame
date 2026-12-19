import Foundation
import SwiftUI

/// Sidecar subtitles stay independent of AVPlayerItem, so changing the stream
/// or seeking only requires a new lookup against the video clock.
struct SubtitleTrack: Sendable {
    private struct Cue: Sendable {
        let start: Double
        let end: Double
        let text: String
        var latestEnd: Double = 0
    }

    private enum ImportError: LocalizedError {
        case oversized, undecodable, empty

        var errorDescription: String? {
            switch self {
            case .oversized: return "字幕文件超过 8 MB 或包含过多字幕条目。"
            case .undecodable: return "无法识别字幕编码，请另存为 UTF-8 后重试。"
            case .empty: return "未找到有效字幕，请选择 SRT、VTT、ASS 或 SSA 文件。"
            }
        }
    }

    static let maxBytes = 8 * 1024 * 1024
    let name: String
    private let cues: [Cue]
    var count: Int { cues.count }

    /// File importers can hand us a security-scoped URL on either platform.
    /// Bound the actual read, independent of any size reported by the picker.
    static func load(from url: URL) throws -> Self {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        return try parse(data, name: url.lastPathComponent)
    }

    func text(at seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        var low = 0, high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= seconds { low = middle + 1 } else { high = middle }
        }
        // A short line may end before an earlier, longer one. Stop only when
        // every earlier line is known to have ended.
        var lines: [String] = []
        while low > 0 && cues[low - 1].latestEnd > seconds && lines.count < 8 {
            low -= 1
            let cue = cues[low]
            if cue.end > seconds && !lines.contains(cue.text) { lines.append(cue.text) }
        }
        return lines.reversed().joined(separator: "\n")
    }

    static func parse(_ data: Data, name: String) throws -> Self {
        guard data.count <= maxBytes else { throw ImportError.oversized }
        let raw = try decode(data)
        let ext = (name as NSString).pathExtension.lowercased()
        let isASS = ext == "ass" || ext == "ssa" || raw.hasPrefix("[Script Info]")
        var cues: [Cue] = []
        var dialogue = DialogueFormat()
        var timing: (Double, Double)?
        var body = ""
        var skipping = false

        func finishCue() {
            defer { timing = nil; body = "" }
            guard let (start, end) = timing else { return }
            let text = plainText(body)
            if !text.isEmpty { cues.append(Cue(start: start, end: end, text: text)) }
        }

        raw.enumerateLines { line, stop in
            if cues.count > 100_000 { stop = true; return }
            guard line.utf8.count <= 16_384 else { return }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if isASS {
                if let cue = dialogue.read(trimmed) { cues.append(cue) }
            } else if trimmed.isEmpty {
                finishCue()
                skipping = false
            } else if skipping {
                return
            } else if timing == nil && ["NOTE", "STYLE", "REGION"].contains(trimmed.prefix { !$0.isWhitespace }) {
                skipping = true
            } else if let arrow = trimmed.range(of: "-->") {
                finishCue()
                let first = trimmed[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
                let last = trimmed[arrow.upperBound...].split(whereSeparator: \.isWhitespace).first
                if let start = seconds(first), let last, let end = seconds(String(last)), end > start {
                    timing = (start, end)
                }
            } else if timing != nil && body.utf8.count + trimmed.utf8.count <= 16_384 {
                if !body.isEmpty { body.append("\n") }
                body.append(trimmed)
            }
        }
        finishCue()
        guard !cues.isEmpty else { throw ImportError.empty }
        guard cues.count <= 100_000 else { throw ImportError.oversized }
        cues.sort { $0.start < $1.start }
        var latest = 0.0
        for index in cues.indices {
            latest = max(latest, cues[index].end)
            cues[index].latestEnd = latest
        }
        return Self(name: name, cues: cues)
    }

    private static func decode(_ data: Data) throws -> String {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]),
           let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .utf8) {
            return text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text
        }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let text = String(data: data, encoding: .init(rawValue: gb)) { return text }
        throw ImportError.undecodable
    }

    /// Accept h:mm:ss.cc (ASS), hh:mm:ss,mmm (SRT) and [hh:]mm:ss.mmm (VTT).
    /// Use integer milliseconds so adjacent cues agree on the exact boundary.
    private static func seconds(_ value: String) -> Double? {
        func number(_ part: Substring) -> Int? {
            guard (1...3).contains(part.utf8.count), part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        let pieces = value.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard pieces.count == 2, let fraction = number(pieces[1]) else { return nil }
        let fields = pieces[0].split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 2 || fields.count == 3,
              let hours = fields.count == 3 ? number(fields[0]) : 0,
              let minutes = number(fields[fields.count - 2]), minutes < 60,
              let seconds = number(fields[fields.count - 1]), seconds < 60 else { return nil }
        let millis = fraction * [100, 10, 1][pieces[1].utf8.count - 1]
        return Double(((hours * 60 + minutes) * 60 + seconds) * 1000 + millis) / 1000
    }

    /// ASS and SSA use a comma-separated event format. The last field contains
    /// arbitrary text, including unescaped commas. Never render embedded assets.
    private struct DialogueFormat {
        var start = 1, end = 2, text = 9

        mutating func read(_ line: String) -> Cue? {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let field = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...]
            if field == "format" {
                let keys = value.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if keys.last == "text", let a = keys.firstIndex(of: "start"), let b = keys.firstIndex(of: "end") {
                    start = a; end = b; text = keys.count - 1
                }
                return nil
            }
            guard field == "dialogue" else { return nil }
            let fields = value.split(separator: ",", maxSplits: text, omittingEmptySubsequences: false)
            guard fields.count > text,
                  let a = seconds(fields[start].trimmingCharacters(in: .whitespaces)),
                  let b = seconds(fields[end].trimmingCharacters(in: .whitespaces)), b > a else { return nil }
            let label = plainText(String(fields[text]))
            return label.isEmpty ? nil : Cue(start: a, end: b, text: label)
        }
    }

    private static func plainText(_ raw: String) -> String {
        var text = raw
        if text.contains("{") {
            // Skip ASS vector drawing instructions between \p1 (or higher) and \p0.
            text = text.replacingOccurrences(of: #"\{[^{}]*\\p[1-9][^{}]*\}.*?(?:\{[^{}]*\\p0[^{}]*\}|$)"#,
                                             with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\{[^{}]*\}"#, with: "", options: .regularExpression)
        }
        if text.contains("\\") {
            text = text.replacingOccurrences(of: #"\N"#, with: "\n")
                       .replacingOccurrences(of: #"\n"#, with: "\n")
                       .replacingOccurrences(of: #"\h"#, with: " ")
        }
        if text.contains("<") {
            text = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
                       .replacingOccurrences(of: #"</?[a-zA-Z0-9][^<>]*>"#, with: "", options: .regularExpression)
        }
        if text.contains("&") {
            for (entity, value) in [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&quot;", "\""),
                                    ("&apos;", "'"), ("&#39;", "'"), ("&amp;", "&")] {
                text = text.replacingOccurrences(of: entity, with: value)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SubtitleOverlay: View {
    let text: String
    let fontSize: Double

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(8)
            .minimumScaleFactor(0.7)
            .shadow(color: .black, radius: 0.6, x: -1)
            .shadow(color: .black, radius: 0.6, x: 1)
            .shadow(color: .black, radius: 0.6, y: -1)
            .shadow(color: .black, radius: 1, y: 1)
            .allowsHitTesting(false)
    }
}
