import Foundation

enum SubtitleChecks {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func run() throws -> String {
        let srt = """
        1
        00:00:02,050 --> 00:00:03,000
        <i>第二行</i>

        2
        00:00:01,000 --> 00:00:05,000
        早上好
        おはよう

        3
        00:00:05,000 --> 00:00:06,200
        A &amp; B
        """
        let windows = "\u{feff}" + srt.replacingOccurrences(of: "\n", with: "\r\n")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("双语.SRT")
        try Data(windows.utf8).write(to: file)
        let track = try SubtitleTrack.load(from: file)
        guard track.count == 3, track.name == "双语.SRT",
              track.text(at: 2.05) == "早上好\nおはよう\n第二行",
              track.text(at: 3) == "早上好\nおはよう", track.text(at: 5) == "A & B",
              track.text(at: 6.2).isEmpty, track.text(at: 1) == "早上好\nおはよう",
              track.text(at: -1).isEmpty, track.text(at: .nan).isEmpty else {
            throw Failure("SRT 乱序、重叠、换行或跳转错误")
        }
        let vtt = """
        WEBVTT

        NOTE 不应当作字幕
        00:01.000 --> 00:02.000
        忽略

        cc-1
        00:01.020 --> 00:03.000 line:80% align:center
        <v A><c.yellow>Hi</c> &lt;3<00:01.500>!

        cc-2
        01:00:00.001 --> 01:00:01.000
        完
        """
        guard let encoded = vtt.data(using: .utf16) else { throw Failure("无法编码测试字幕") }
        let web = try SubtitleTrack.parse(encoded, name: "en.vtt")
        guard web.count == 2, web.text(at: 1).isEmpty, web.text(at: 1.02) == "Hi <3!",
              web.text(at: 3600.001) == "完" else { throw Failure("VTT 注释、设置或时间错误") }

        let ass = #"""
        [Script Info]
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,备注
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\p1}m 1 2 l 3 4{\p0}
        Dialogue: 0,0:00:01.25,0:00:03.00,Default,,0,0,0,,{\an8\bord3}你好, 世界\NHello,\hworld
        """#
        let styled = try SubtitleTrack.parse(Data(ass.utf8), name: "双语.ass")
        guard styled.count == 1, styled.text(at: 1.24).isEmpty, styled.text(at: 1.25) == "你好, 世界\nHello, world"
        else { throw Failure("ASS 格式、绘图或双语文本错误") }

        let ssa = """
        [Events]
        Format: Start, End, Text
        Dialogue: 0:00:00.10,0:00:01.50,字幕
        """
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        guard let chinese = ssa.data(using: .init(rawValue: gb)) else { throw Failure("无法编码 GB18030 测试字幕") }
        let legacy = try SubtitleTrack.parse(chinese, name: "中文.ssa")
        guard legacy.text(at: 0.1) == "字幕" else { throw Failure("SSA 字段顺序或中文编码错误") }

        let invalid = """
        00:00:03,000 --> 00:00:01,000
        反向时间

        00:90:01,000 --> 00:99:02,000
        非法分钟

        00:00:00,000 --> 00:00:01,000
        <b></b>
        """
        for data in [Data(), Data(invalid.utf8), Data(count: SubtitleTrack.maxBytes + 1)] {
            guard (try? SubtitleTrack.parse(data, name: "无效.srt")) == nil else { throw Failure("无效字幕未拒绝") }
        }
        return "SRT、VTT、ASS、SSA 解析及编码、重叠、跳转和错误处理通过"
    }
}
