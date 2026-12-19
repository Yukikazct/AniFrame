import Foundation

/// 只访问公开剧目、剧集和游客可用的 MP4。播放 URL 有时效，收藏里只保留网页地址和剧集 ID。
enum Bili {
    static let userAgent = "Mac Anime/1.0"
    static let referer = "https://www.bilibili.com/"
    private static let provider = "哔哩哔哩"
    private typealias Object = [String: Any]

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()

    private static func fetch(_ path: String, _ params: [String: String]) async throws -> Data {
        var parts = URLComponents(string: path)
        parts?.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = encoded
        guard let url = parts?.url else { throw Failure("无法生成哔哩哔哩请求。") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else {
            throw Failure("哔哩哔哩暂时无法访问，请稍后再试。")
        }
        return data
    }

    private static func api(_ path: String, _ params: [String: String]) async throws -> Object {
        let data = try await fetch("https://api.bilibili.com" + path, params)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw Failure("哔哩哔哩返回内容无法识别，请稍后再试。")
        }
        guard let code = json["code"] as? Int, code == 0,
              let result = json["result"] as? Object ?? json["data"] as? Object else {
            let message = json["message"] as? String ?? ""
            if !message.isEmpty && message != "0" && message != "success" {
                throw Failure("哔哩哔哩提示「\(message.prefix(90))」。")
            }
            throw Failure("哔哩哔哩暂无可用资源，请前往原站查看。")
        }
        return result
    }

    private static func cover(_ value: Any?) -> String {
        guard let raw = value as? String else { return "" }
        if raw.hasPrefix("//") { return "https:" + raw }
        if raw.hasPrefix("http://") { return "https://" + raw.dropFirst(7) }
        return raw.hasPrefix("https://") ? raw : ""
    }

    private static func normalized(_ title: String) -> String {
        title.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "zh_CN"))
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    // 使用番剧分区的搜索结果。综合搜索只展示少量剧目，经常缺少第一季或原声版。
    private static func matches(_ query: String) async throws -> [Int64] {
        let page = try await fetch("https://search.bilibili.com/bangumi", ["keyword": query])
        let html = String(decoding: page, as: UTF8.self)
        let link = try NSRegularExpression(pattern: #"<a\b[^>]*\bhref="(?:https:)?//www\.bilibili\.com/bangumi/play/ss(\d+)[^"]*"[^>]*>"#)
        var items = [(id: Int64, title: String)]()
        var seen = Set<Int64>()
        for m in link.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let idRange = Range(m.range(at: 1), in: html), let id = Int64(html[idRange]),
                  let r = Range(m.range, in: html) else { continue }
            let title = capture(#"\btitle="([^"]+)""#, in: String(html[r]))
            if let title, seen.insert(id).inserted { items.append((id, title)) }
        }
        if items.isEmpty {
            // 搜索页未渲染剧目时，从公开综合搜索结果里只挑番剧和国创。
            let result = try await api("/x/web-interface/search/all/v2", ["keyword": query])
            let groups = result["result"] as? [Object] ?? []
            for group in groups where group["result_type"] as? String == "media_bangumi" {
                for entry in group["data"] as? [Object] ?? [] {
                    guard let id = entry["season_id"] as? Int64, let title = entry["title"] as? String,
                          seen.insert(id).inserted else { continue }
                    items.append((id, title.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)))
                }
            }
        }
        let key = normalized(query)
        func rank(_ title: String) -> Int {
            let value = normalized(title)
            return value == key ? 0 : value.hasPrefix(key) ? 1 : value.contains(key) ? 2 : 3
        }
        return items.sorted { rank($0.title) < rank($1.title) }.prefix(12).map(\.id)
    }

    static func search(_ query: String) async throws -> [ShowSource] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var code = q
        if let url = URL(string: q), let host = url.host?.lowercased(),
           host == "bilibili.com" || host.hasSuffix(".bilibili.com") {
            code = url.lastPathComponent
        }
        if let raw = capture(#"(?i)^ss(\d+)$"#, in: code), let id = Int64(raw) { return [try await season(id)] }
        if let raw = capture(#"(?i)^ep(\d+)$"#, in: code) {
            return [try makeSeason(try await api("/pgc/view/web/season", ["ep_id": raw]))]
        }
        if let suffix = capture(#"(?i)^bv([0-9a-z]{10})$"#, in: code) {
            return [try await publicVideo("BV" + suffix)]
        }
        let ids = try await matches(q)
        var shows = [Int64: ShowSource]()
        var failure: Error?
        await withTaskGroup(of: (Int64, Result<ShowSource, Error>).self) { group in
            // 限制并发，某一季下架不影响其他季。
            func start(_ id: Int64) {
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        return (id, .success(try await season(id)))
                    } catch { return (id, .failure(error)) }
                }
            }
            var pending = ids.makeIterator()
            for _ in 0..<3 { if let id = pending.next() { start(id) } }
            for await (id, result) in group {
                switch result {
                case .success(let show): shows[id] = show
                case .failure(let error): failure = error
                }
                if !Task.isCancelled, let next = pending.next() { start(next) }
            }
        }
        try Task.checkCancellation()
        if shows.isEmpty, let failure { throw failure }
        return ids.compactMap { shows[$0] }
    }

    static func season(_ id: Int64) async throws -> ShowSource {
        try makeSeason(try await api("/pgc/view/web/season", ["season_id": String(id)]))
    }

    static func makeSeason(_ data: [String:Any]) throws -> ShowSource {
        guard let sid = data["season_id"] as? Int64, let title = data["title"] as? String,
              let rows = data["episodes"] as? [Object] else { throw Failure("哔哩哔哩暂无正片。") }
        let canWatch = (data["rights"] as? Object)?["can_watch"] as? Int != 0
        var seen = Set<Int64>()
        var free = 0
        var episodes = [Episode]()
        for row in rows {
            let badge = row["badge"] as? String ?? ""
            guard (row["section_type"] as? Int ?? 0) == 0, (row["pv"] as? Int ?? 0) == 0,
                  !badge.contains("预告"), !(row["is_view_hide"] as? Bool ?? false),
                  let id = row["id"] as? Int64, id > 0, seen.insert(id).inserted else { continue }
            let cid = row["cid"] as? Int64
            let number = row["title"] as? String ?? String(episodes.count + 1)
            var name = (row["show_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if name.isEmpty { name = Int(number) == nil ? number : "第\(number)话" }
            let status = row["status"] as? Int
            if status == 13 || badge.contains("会员") {
                name += " · 会员"
            } else if status != 2 || !canWatch || (cid ?? 0) <= 0 || badge.contains("付费")
                        || ((row["rights"] as? Object)?["area_limit"] as? Int ?? 0) != 0
                        || (row["showDrmLoginDialog"] as? Bool ?? false) {
                name += " · 受限"
            } else { free += 1 }
            episodes.append(Episode(id: "bili:ep\(id)", name: name, url: referer + "bangumi/play/ep\(id)",
                                    cid: cid, bvid: row["bvid"] as? String, epid: id))
        }
        guard !episodes.isEmpty else { throw Failure("哔哩哔哩暂无正片。") }
        let date = (data["publish"] as? Object)?["pub_time"] as? String ?? ""
        let rating = data["rating"] as? Object
        let category = (data["type"] as? Int) == 4 ? "国创" : "番剧"
        let note = free == episodes.count ? "\(free) 集免费" : free > 0 ? "\(free) / \(episodes.count) 集免费" : "需授权"
        return ShowSource(id: "bili:ss\(sid)", provider: provider, title: title,
                          image: cover(data["cover"]), year: String(date.prefix(4)), category: category,
                          remarks: note, summary: data["evaluate"] as? String ?? "", episodes: episodes,
                          score: rating?["score"] as? Double, votes: rating?["count"] as? Int,
                          tags: data["styles"] as? [String] ?? [],
                          relatedSeasons: (data["seasons"] as? [Object])?.compactMap{$0["season_id"] as? Int64})
    }

    // 仅在用户明确粘贴 BV 号或视频地址时获取普通投稿，不把剪辑和解说混入番剧结果。
    private static func publicVideo(_ bvid: String) async throws -> ShowSource {
        let data = try await api("/x/web-interface/view", ["bvid": bvid])
        if let target = data["redirect_url"] as? String,
           let ep = capture(#"/bangumi/play/ep(\d+)"#, in: target) {
            return try makeSeason(try await api("/pgc/view/web/season", ["ep_id": ep]))
        }
        guard let title = data["title"] as? String, let pages = data["pages"] as? [Object],
              let rights = data["rights"] as? Object, (data["state"] as? Int) == 0,
              !["pay", "ugc_pay", "ugc_pay_preview", "arc_pay"].contains(where: { (rights[$0] as? Int ?? 0) != 0 }),
              !["is_upower_exclusive", "is_upower_preview", "is_chargeable_season"].contains(where: { data[$0] as? Bool == true })
        else { throw Failure("此投稿需要授权，请前往哔哩哔哩查看。") }
        var seen = Set<Int64>()
        let episodes = pages.compactMap { row -> Episode? in
            guard let cid = row["cid"] as? Int64, cid > 0, seen.insert(cid).inserted,
                  let page = row["page"] as? Int else { return nil }
            let part = row["part"] as? String ?? ""
            return Episode(id: "bili:\(bvid):\(cid)", name: part.isEmpty ? "P\(page)" : "P\(page) \(part)",
                           url: referer + "video/\(bvid)?p=\(page)", cid: cid, bvid: bvid)
        }
        guard !episodes.isEmpty else { throw Failure("哔哩哔哩暂无可用分集。") }
        var year = ""
        if let stamp = data["pubdate"] as? Double {
            year = String(Calendar(identifier: .gregorian).component(.year, from: Date(timeIntervalSince1970: stamp)))
        }
        return ShowSource(id: "bili:\(bvid)", provider: provider, title: title, image: cover(data["pic"]),
                          year: year, category: "公开视频", remarks: "\(episodes.count) 个分集",
                          summary: data["desc"] as? String ?? "", episodes: episodes)
    }

    static func resolve(_ episode: Episode) async throws -> URL {
        guard !episode.name.hasSuffix(" · 会员"), !episode.name.hasSuffix(" · 受限") else {
            throw Failure("哔哩哔哩未免费开放本集，请换源或前往原站。")
        }
        guard let cid = episode.cid, cid > 0 else { throw Failure("此集缺少播放信息，请重新搜索。") }
        var params = ["cid": String(cid), "qn": "64", "fnval": "1", "fnver": "0"]
        let path: String
        if let ep = episode.epid {
            params["ep_id"] = String(ep)
            path = "/pgc/player/web/playurl"
        } else if let bv = episode.bvid {
            params["bvid"] = bv
            path = "/x/player/playurl"
        } else { throw Failure("此集缺少播放信息，请重新搜索。") }
        let data = try await api(path, params)
        guard (data["is_preview"] as? Int ?? 0) == 0, data["is_drm"] as? Bool != true,
              let files = data["durl"] as? [Object], files.count == 1, let raw = files.first?["url"] as? String,
              let url = URL(string: raw), url.scheme == "https", let host = url.host?.lowercased(),
              host.hasSuffix(".bilivideo.com") || host.hasSuffix(".bilivideo.cn") || host.hasSuffix(".bilibili.com")
        else { throw Failure("哔哩哔哩未提供本集的完整公开 MP4，请换源或前往原站。") }
        return url
    }
}
