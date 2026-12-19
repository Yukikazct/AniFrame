import Foundation

struct WebSite: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let api: String
}

/// MacCMS JSON feeds. Only direct media URLs are returned, never HTML players or scripts.
enum WebSources {
    static let defaults = [
        WebSite(id: "ff", name: "非凡", api: "https://api.ffzyapi.com/api.php/provide/vod/"),
        WebSite(id: "modu", name: "魔都", api: "https://caiji.moduapi.cc/api.php/provide/vod/"),
        WebSite(id: "zy360", name: "360 资源", api: "https://360zy.com/api.php/provide/vod/")
    ]

    private enum Failure: LocalizedError {
        case endpoint, status(Int), tooLarge, format, timeout, offline, unavailable
        var errorDescription: String? {
            switch self {
            case .endpoint: return "请填写有效的公网 HTTPS 片源接口"
            case .status(let code): return "片源请求失败（HTTP \(code)）"
            case .tooLarge: return "片源返回的数据过大，请用更完整的番名搜索"
            case .format: return "片源未返回有效的 MacCMS JSON 数据"
            case .timeout: return "片源响应超时，请稍后再试"
            case .offline: return "当前没有网络连接"
            case .unavailable: return "暂时无法连接该片源"
            }
        }
    }

    // Keep credentials, IP literals, local names and non-HTTPS redirects out of feeds.
    private static func remote(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), host.utf8.count <= 253,
              (1...65535).contains(url.port ?? 443) else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.first?.isLetter == true,
              !["local", "localhost", "internal", "lan", "home", "arpa", "test", "invalid", "onion"].contains(String(tld)),
              labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" })
        else { return false }
        return host.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }
    }

    static func validAPI(_ address: String) -> Bool {
        guard address.utf8.count <= 4096, !address.contains("\\"), !address.contains(where: { $0.isWhitespace }),
              let url = URL(string: address), url.fragment == nil else { return false }
        return remote(url)
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map(WebSources.remote) == true ? request : nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: Redirects(), delegateQueue: nil)
    }()

    static func search(_ query: String, site: WebSite) async throws -> [ShowSource] {
        let raw = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let keyword = raw.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? raw
        let api = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key(keyword).isEmpty else { return [] }
        guard validAPI(api), let url = URL(string: api) else { throw Failure.endpoint }
        do {
            // Sites disagree on spacing, season notation and whether the first season is numbered.
            if let (series, season) = seasonSuffix(keyword) {
                let matches = try await page(series, site: site, url: url).filter { item in
                    let title = key(item.title)
                    return title.contains(key(series) + "第" + season + "季")
                        || (season == "一" && title == key(series))
                }
                if !matches.isEmpty { return matches }
            }
            let first = try await page(keyword, site: site, url: url)
            guard first.isEmpty else { return first }
            // Some feeds use literal substring matching, e.g. “番名 第二季” vs “番名第二季”.
            let compact = keyword.filter { !$0.isWhitespace }
            if compact != keyword && compact.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }) {
                return try await page(compact, site: site, url: url)
            }
            return []
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            if error is Failure { throw error }
            switch (error as? URLError)?.code {
            case .timedOut: throw Failure.timeout
            case .notConnectedToInternet: throw Failure.offline
            default: throw Failure.unavailable
            }
        }
    }

    private static func seasonSuffix(_ keyword: String) -> (String, String)? {
        guard let range = keyword.range(of: #"(?i)(第[一二三四五六七八九十0-9]{1,3}季|(?<![a-z])s[0-9]{1,2})$"#, options: .regularExpression) else { return nil }
        let series = keyword[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        guard series.count >= 2 else { return nil }
        let value = String(keyword[range].dropFirst()).replacingOccurrences(of: "季", with: "")
        let numerals = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        if let index = Int(value), (1...10).contains(index) { return (series, numerals[index]) }
        return (series, value)
    }

    private static func page(_ keyword: String, site: WebSite, url: URL) async throws -> [ShowSource] {
        try Task.checkCancellation()
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw Failure.endpoint }
        var items = (parts.queryItems ?? []).filter { !["ac", "wd", "pg", "ids"].contains($0.name.lowercased()) }
        items += [URLQueryItem(name: "ac", value: "detail"), URLQueryItem(name: "wd", value: keyword)]
        parts.queryItems = items
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let endpoint = parts.url else { throw Failure.endpoint }
        var request = URLRequest(url: endpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (stream, response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw Failure.format }
        guard (200...299).contains(http.statusCode) else { throw Failure.status(http.statusCode) }
        let limit = 4 * 1024 * 1024
        guard response.expectedContentLength <= limit else { throw Failure.tooLarge }
        var data = Data()
        data.reserveCapacity(max(8192, Int(response.expectedContentLength)))
        for try await byte in stream {
            if data.count == limit { throw Failure.tooLarge }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try parse(data, keyword: keyword, site: site, base: http.url ?? url)
    }

    private static func key(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func string(_ object: Any?) -> String {
        (object as? String) ?? (object as? NSNumber)?.stringValue ?? ""
    }

    private static let entities = [
        "&nbsp;": " ", "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">",
        "&middot;": "·", "&hellip;": "…", "&mdash;": "—", "&amp;": "&"
    ]

    private static func plain(_ raw: String, _ limit: Int) -> String {
        var value = String(raw.prefix(limit * 6))
        if value.contains("&") {
            for (entity, replacement) in entities {
                value = value.replacingOccurrences(of: entity, with: replacement)
            }
            let pattern = #"&#(x[0-9a-fA-F]{1,6}|[0-9]{1,7});"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let matches = regex.matches(in: value, range: NSRange(value.startIndex..., in: value))
                for match in matches.reversed() {
                    guard let range = Range(match.range, in: value), let digits = Range(match.range(at: 1), in: value) else { continue }
                    let code = value[digits]
                    let number = code.first == "x" ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
                    if let number, let scalar = UnicodeScalar(number), number >= 32 {
                        value.replaceSubrange(range, with: String(scalar))
                    }
                }
            }
        }
        if value.contains("<") {
            value = value.replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?</\1\s*>"#, with: " ", options: .regularExpression)
            value = value.replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
        }
        value = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return ["内详", "暂无", "暂无简介", "暂无剧情介绍"].contains(value) ? "" : String(value.prefix(limit))
    }

    private static func link(_ raw: String, base: URL) -> URL? {
        guard !raw.isEmpty, raw.utf8.count < 8192 else { return nil }
        let path = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&")
        guard !path.contains("\\"), !path.isEmpty,
              let url = URL(string: path, relativeTo: base)?.absoluteURL, remote(url) else { return nil }
        return url
    }

    private static func episodes(_ line: String, id: String, base: URL) -> [Episode] {
        var episodes: [Episode] = []
        var seen = Set<String>()
        for (index, item) in line.split(separator: "#", maxSplits: 5000).enumerated() {
            let pair = item.split(separator: "$", maxSplits: 1, omittingEmptySubsequences: false)
            guard let raw = pair.last, let url = link(String(raw), base: base),
                  ["m3u8", "mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()),
                  seen.insert(url.absoluteString).inserted else { continue }
            let label = pair.count == 2 ? plain(String(pair[0]), 64) : ""
            let name = label.isEmpty ? "第\(index + 1)集" : label
            episodes.append(Episode(id: "\(id):\(index)", name: name, url: url.absoluteString))
        }
        // Some feeds sort strings as 10, 11, 1, 2. Keep the original order for specials and films.
        if episodes.count > 1 {
            let positions = episodes.compactMap { Int($0.name.trimmingCharacters(in: CharacterSet(charactersIn: "第集话話 "))) }
            if positions.count == episodes.count && !positions.elementsEqual(positions.sorted()) {
                return zip(positions, episodes).sorted(by: { $0.0 < $1.0 }).map(\.1)
            }
        }
        return episodes
    }

    static func parse(_ data: Data, keyword: String, site: WebSite, base: URL) throws -> [ShowSource] {
        guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let records = response["list"] as? [[String: Any]] else { throw Failure.format }
        let term = key(keyword)
        var result = [ShowSource]()
        var seen = Set<String>()
        for record in records.prefix(80) {
            try Task.checkCancellation()
            let title = plain(string(record["vod_name"]), 160)
            let category = plain(string(record["type_name"]), 48)
            let genre = category + " " + plain(string(record["vod_class"]), 100)
            guard !title.isEmpty, !["成人", "伦理", "情色", "里番", "写真", "解说", "真人版"].contains(where: genre.contains),
                  ["动漫", "动画", "番剧", "国创", "日漫", "国漫", "美漫", "剧场版", "動畫", "動漫", "番劇", "anime", "animation"]
                    .contains(where: genre.lowercased().contains) || genre == " " else { continue }
            let aliases = [title, plain(string(record["vod_sub"]), 300), plain(string(record["vod_en"]), 300)]
            guard aliases.contains(where: { key($0).contains(term) }) else { continue }
            let image = link(string(record["vod_pic"]), base: base)?.absoluteString ?? ""
            let remarks = plain(string(record["vod_remarks"]), 80)
            let year = plain(string(record["vod_year"]), 12)
            let summary = ["vod_content", "vod_blurb"].lazy.map { plain(string(record[$0]), 1000) }.first { !$0.isEmpty } ?? ""
            let videoID = plain(string(record["vod_id"]), 64)
            let prefix = "web:\(site.id):\(videoID.isEmpty ? title + year : videoID)"
            let routes = string(record["vod_play_url"]).components(separatedBy: "$$$").prefix(12)
            var groups: [(String, [Episode])] = []
            var unique = Set<[String]>()
            for (index, route) in routes.enumerated() {
                let id = "\(prefix):\(index)"
                let list = episodes(route, id: id, base: base)
                guard !list.isEmpty, unique.insert(list.map(\.url)).inserted, seen.insert(id).inserted else { continue }
                groups.append((id, list))
            }
            for (index, group) in groups.enumerated() {
                let label = groups.count > 1 ? ["线路 \(index + 1)", remarks].filter { !$0.isEmpty }.joined(separator: " · ") : remarks
                result.append(ShowSource(id: group.0, provider: site.name, title: title, image: image,
                                         year: year, category: category, remarks: label, summary: summary, episodes: group.1))
            }
        }
        // Place an exact title before specials and related films, preserving source order within each group.
        return result.filter { key($0.title) == term } + result.filter { key($0.title) != term }
    }
}
