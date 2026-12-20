import Foundation

/// Seconds from the beginning of the video. Colors are 24-bit RGB.
/// Modes 1, 4, 5 and 6 are scrolling, bottom, top and reverse, respectively.
struct Bullet: Identifiable, Sendable, Codable {
    let id: Int
    let time: Double
    let text: String
    let color: UInt32
    let mode: Int
}

struct BulletTrack: Identifiable, Sendable, Hashable {
    var id: String { "bili:\(cid)" }
    let title: String
    let detail: String
    let cid: Int64
    let duration: Double
    let matched: Bool
}

enum Danmu {
    private enum Problem: LocalizedError {
        case service, format, size
        var errorDescription: String? {
            switch self {
            case .service: return "暂时无法读取哔哩哔哩弹幕，可稍后重试或导入本地文件。"
            case .format: return "未读到可用弹幕。请使用哔哩哔哩 XML 或弹幕 JSON 文件。"
            case .size: return "弹幕文件过大，请选择 32 MB 以内的文件。"
            }
        }
    }

    private static let byteLimit = 32 * 1024 * 1024
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpMaximumConnectionsPerHost = 3
        c.httpAdditionalHeaders = ["User-Agent": "MacAnimeClient/1.0"]
        c.timeoutIntervalForRequest = 9
        c.timeoutIntervalForResource = 18
        return URLSession(configuration: c)
    }()

    private static func fetch(_ url: String) async throws -> Data {
        try Task.checkCancellation()
        guard let url = URL(string: url) else { throw Problem.service }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.service }
        guard data.count <= byteLimit else { throw Problem.size }
        try Task.checkCancellation()
        return data
    }

    private static func json(_ path: String) async throws -> [String: Any] {
        let data = try await fetch("https://api.bilibili.com/" + path)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["code"] as? Int == 0 else { throw Problem.service }
        return obj
    }

    private static func capture(_ pattern: String, _ input: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let hit = regex.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)),
              let r = Range(hit.range(at: 1), in: input) else { return nil }
        return String(input[r])
    }

    private static func key(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        return String(folded.filter { $0.isLetter || $0.isNumber })
            .replacingOccurrences(of: "第一季$", with: "", options: .regularExpression)
    }

    private struct Season: Sendable {
        let id: Int64
        let title: String
        let index: Int
    }

    /// Read server-rendered, public links only. Never execute scripts in search results.
    private static func seasons(_ query: String) async throws -> [Season] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return [] }
        let data = try await fetch("https://search.bilibili.com/bangumi?keyword=" + encoded)
        let html = String(decoding: data, as: UTF8.self)
        let anchor = try NSRegularExpression(pattern: #"<a\b[^>]{0,1200}/bangumi/play/ss([0-9]+)[^>]{0,600}>"#, options: .caseInsensitive)
        var seasons: [Season] = []
        var seen = Set<Int64>()
        for link in anchor.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(link.range(at: 1), in: html), let id = Int64(html[r]),
                  let linkRange = Range(link.range, in: html),
                  let title = capture(#"\btitle=["']([^"']+)["']"#, String(html[linkRange])),
                  seen.insert(id).inserted else { continue }
            seasons.append(.init(id: id, title: title, index: seasons.count))
        }
        let q = key(query)
        func rank(_ name: String) -> Int {
            let n = key(name)
            if n == q { return 0 }
            if n.hasPrefix(q) { return 1 }
            return n.contains(q) ? 2 : 3
        }
        return seasons.sorted { (rank($0.title), $0.index) < (rank($1.title), $1.index) }
    }

    private static func seasonTrack(_ id: Int64, number: Int, query: String?, byEpisode: Bool = false) async throws -> BulletTrack? {
        let path = "pgc/view/web/season?" + (byEpisode ? "ep_id=" : "season_id=")
        let info = try await json(path + String(id))
        guard let result = info["result"] as? [String: Any],
              let list = result["episodes"] as? [[String: Any]] else { return nil }
        let episodes = list.filter { ep in
            let rights = ep["rights"] as? [String: Any]
            return ep["pv"] as? Int != 1 && rights?["allow_dm"] as? Int != 0
        }
        let exact = episodes.first { ep in
            if byEpisode { return (ep["id"] as? NSNumber)?.int64Value == id }
            return Int(ep["title"] as? String ?? "") == number
        }
        let fallback = episodes.indices.contains(number - 1) && !byEpisode ? episodes[number - 1] : nil
        guard let ep = exact ?? fallback, let cid = (ep["cid"] as? NSNumber)?.int64Value, cid > 0 else { return nil }
        let title = result["title"] as? String ?? result["season_title"] as? String ?? "哔哩哔哩"
        let label = ep["show_title"] as? String ?? ep["title"] as? String ?? "第 \(number) 集"
        let duration = (ep["duration"] as? NSNumber)?.doubleValue ?? 0
        let sameTitle = query.map { key($0) == key(title) } ?? true
        return BulletTrack(title: title, detail: "哔哩哔哩 · \(label)", cid: cid, duration: duration / 1000,
                           matched: sameTitle && (exact != nil || episodes.count == 1))
    }

    /// Match title/episode or explicitly select a CID, BVID, season (ss) or episode (ep).
    /// Only the requested numeric ID is used when pasting a URL. No arbitrary URL is fetched.
    static func tracks(title: String, episode: Int) async throws -> [BulletTrack] {
        let query = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        guard !query.isEmpty else { return [] }
        let number = max(1, episode)
        if let value = capture(#"^cid[:：= ]*([0-9]+)$"#, query), let cid = Int64(value), cid > 0 {
            return [.init(title: "哔哩哔哩", detail: "CID \(cid)", cid: cid, duration: 0, matched: true)]
        }
        if let value = capture(#"(?:^|/)((?:ss|ep)[0-9]+)(?:$|[/?#])"#, query),
           let id = Int64(value.dropFirst(2)) {
            let track = try await seasonTrack(id, number: number, query: nil, byEpisode: value.lowercased().hasPrefix("ep"))
            return [track].compactMap { $0 }
        }
        if let bvid = capture(#"(?:^|/)(BV[a-zA-Z0-9]{10})(?:$|[/?#])"#, query) {
            let p = capture(#"[?&]p=([0-9]+)"#, query).flatMap(Int.init) ?? number
            let response = try await json("x/player/pagelist?bvid=BV" + String(bvid.dropFirst(2)))
            let pages = response["data"] as? [[String: Any]] ?? []
            return pages.compactMap { page -> BulletTrack? in
                guard let cid = (page["cid"] as? NSNumber)?.int64Value, cid > 0 else { return nil }
                let index = page["page"] as? Int ?? 1
                return .init(title: page["part"] as? String ?? bvid, detail: "哔哩哔哩 · P\(index)",
                             cid: cid, duration: (page["duration"] as? NSNumber)?.doubleValue ?? 0,
                             matched: pages.count == 1 || p == index)
            }.sorted { $0.matched && !$1.matched }
        }
        var options = try await seasons(query)
        if options.isEmpty {
            // Different distributors often append a season or language label.
            let shorter = query.replacingOccurrences(of: #"\s*(?:第[一二三四五六七八九十0-9]+季|日语版|国语版|中配版|中字版)$"#,
                                                      with: "", options: .regularExpression)
            if !shorter.isEmpty && shorter != query { options = try await seasons(shorter) }
        }
        if options.isEmpty { return [] }
        var results: [(Int, BulletTrack)] = []
        var failed = 0
        await withTaskGroup(of: (Int, BulletTrack?, Bool).self) { group in
            for (i, option) in options.prefix(4).enumerated() {
                group.addTask {
                    do { return (i, try await seasonTrack(option.id, number: number, query: query), false) }
                    catch { return (i, nil, true) }
                }
            }
            for await (i, track, error) in group {
                if error { failed += 1 }
                if let track { results.append((i, track)) }
            }
        }
        try Task.checkCancellation()
        if failed == min(options.count, 4) { throw Problem.service }
        return results.sorted {
            ($0.1.matched ? 0 : 1, $0.0) < ($1.1.matched ? 0 : 1, $1.0)
        }.map { $0.1 }
    }

    static func load(_ track: BulletTrack) async throws -> [Bullet] {
        try await bilibili(cid: track.cid)
    }

    private actor Recent {
        private var list: [(Int64, [Bullet])] = []
        func read(_ cid:Int64)->[Bullet]? {list.first{$0.0 == cid}?.1}
        func store(_ cid:Int64,_ data:[Bullet]) {
            guard !data.isEmpty else {return}
            list.removeAll{$0.0 == cid}
            list.insert((cid,data),at:0)
            if list.count>6 {list.removeLast()}
        }
    }
    private static let recent = Recent()
    static func bilibili(cid: Int64) async throws -> [Bullet] {
        guard cid > 0 else { return [] }
        if let cached = await recent.read(cid) {return cached}
        let url = "https://comment.bilibili.com/\(cid).xml"
        let data:Data
        do {data = try await fetch(url)}
        catch let issue as URLError where [.timedOut,.networkConnectionLost].contains(issue.code) {
            try await Task.sleep(nanoseconds:450_000_000)
            data = try await fetch(url)
        }
        let parsed = try decode(data)
        await recent.store(cid,parsed)
        return parsed
    }

    /// Accept Bilibili XML / JSON, dandanplay, AcFun, DPlayer and timestamped JSON objects.
    static func parse(_ data: Data) throws -> [Bullet] {
        let bullets = try decode(data)
        guard !bullets.isEmpty else { throw Problem.format }
        return bullets
    }

    private static func decode(_ data: Data) throws -> [Bullet] {
        guard data.count <= byteLimit else { throw Problem.size }
        let start = data.drop(while: { [0xEF, 0xBB, 0xBF, 0x20, 0x0A, 0x0D, 0x09].contains($0) }).first
        let reader = Reader()
        if start == 0x3C {
            // Do not permit imported files to load other resources or expand a DTD.
            guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, !data.contains(0) else { throw Problem.format }
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            parser.delegate = reader
            let ok = parser.parse()
            guard ok || reader.full else { throw Problem.format }
        } else if let root = try? JSONSerialization.jsonObject(with: data) {
            reader.read(root)
        } else { throw Problem.format }
        try Task.checkCancellation()
        return reader.items.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private var params: String?
        private var value = ""
        private(set) var items: [Bullet] = []
        var full: Bool { items.count >= 100_000 }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if full || Task.isCancelled { parser.abortParsing(); return }
            if name == "d" { params = attributes["p"]; value = "" }
        }

        func parser(_ parser: XMLParser, foundCharacters text: String) {
            if params != nil && value.utf8.count < 4096 { value += text }
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "d", let p = params {
                addPacked(p, value, bili: true)
                params = nil
            }
        }

        private func add(_ time: Double?, _ text: String, _ color: Any?, _ mode: Int) {
            guard !full, let time, time.isFinite, time >= 0, time < 604_800, (0...6).contains(mode) else { return }
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            items.append(.init(id: items.count, time: time, text: String(text.prefix(300)),
                               color: Self.rgb(color), mode: mode > 3 ? mode : 1))
        }

        private static func rgb(_ value: Any?) -> UInt32 {
            if let n = value as? NSNumber { return n.uint32Value & 0xFFFFFF }
            let s = (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("#") {
                let digits = String(s.dropFirst())
                let color = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : digits
                return (UInt32(color, radix: 16) ?? 0xFFFFFF) & 0xFFFFFF
            }
            return (UInt32(s) ?? UInt32(s, radix: 16) ?? 0xFFFFFF) & 0xFFFFFF
        }

        private func addPacked(_ p: String, _ text: String, bili: Bool) {
            let f = p.components(separatedBy: ",")
            guard f.count >= (bili ? 4 : 3) else { return }
            add(Double(f[0]), text, f[bili ? 3 : 2], Int(f[1]) ?? 1)
        }

        private func seconds(_ value: Any?) -> Double? {
            if let n = value as? NSNumber { return n.doubleValue }
            guard let s = value as? String else { return nil }
            return Double(s)
        }

        private func mode(_ value: Any?, compact: Bool) -> Int {
            if let s = value as? String, let m = ["top": 5, "bottom": 4, "right": 1, "left": 6][s] { return m }
            let n = (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Int.init) ?? 0
            if compact { return n == 1 ? 5 : n == 2 ? 4 : n }
            return n
        }

        func read(_ root: Any, depth: Int = 0) {
            guard depth < 8, !full, !Task.isCancelled else { return }
            if let array = root as? [Any] {
                if array.count >= 5, let t = seconds(array[0]), let text = array[4] as? String {
                    add(t, text, array[2], mode(array[1], compact: true))
                } else {
                    for obj in array {
                        if full || Task.isCancelled { break }
                        read(obj, depth: depth + 1)
                    }
                }
                return
            }
            guard let obj = root as? [String: Any] else { return }
            for name in ["comments", "danmaku", "danmakus", "elems", "data", "list", "result"] {
                if let child = obj[name], child is [Any] || child is [String: Any] {
                    read(child, depth: depth + 1)
                    return
                }
            }
            guard let text = (obj["m"] ?? obj["text"] ?? obj["content"] ?? obj["message"]) as? String else { return }
            if let p = obj["p"] as? String {
                addPacked(p, text, bili: p.components(separatedBy: ",").count >= 7)
            } else if let c = obj["c"] as? String {
                let f = c.components(separatedBy: ",")
                if f.count >= 3 { add(Double(f[0]), text, f[1], Int(f[2]) ?? 1) }
            } else {
                let time = seconds(obj["progress"]).map { $0 / 1000 } ?? seconds(obj["time"] ?? obj["t"] ?? obj["timestamp"])
                add(time, text, obj["color"], mode(obj["mode"] ?? obj["type"], compact: obj["mode"] == nil))
            }
        }
    }
}
