import Foundation
import AVFoundation
import CoreVideo

/// Compile alongside the app's Models, Catalog, WebSources, Bili and Danmu files.
/// Offline by default. --online contacts the public services and briefly plays muted video.
@main
struct IntegrationTests {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func check(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message) }
    }

    private static func web() throws {
        let site = WebSite(id: "fixture", name: "示例", api: "https://anime.example.org/api.php/provide/vod/")
        guard let base = URL(string: site.api) else { throw Failure("无效测试地址") }
        try check(WebSources.validAPI(site.api), "未能识别 HTTPS 接口")
        for invalid in ["http://example.org/", "https://127.0.0.1/", "https://host.local/",
                        "https://[::1]/", "https://user:pass@example.org/", "file:///tmp/movie.mp4"] {
            try check(!WebSources.validAPI(invalid), "误接受不安全地址 \(invalid)")
        }
        let entry: [String: Any] = [
            "vod_id": 12, "vod_name": "<b>测试</b>动画", "vod_pic": "//img.example.org/demo.jpg",
            "vod_year": 2024, "type_name": "日韩动漫", "vod_remarks": "全3集",
            "vod_content": "<script>hide</script><p>简介&nbsp;&amp; &#x43;&#111;.</p>",
            "vod_play_url": "试看$https://vod.example.org/share/demo$$$第10集$/10.m3u8#第1集$/1.m3u8#第2集$/2.m3u8?a=1&amp;b=2#第03集$http://example.org/3.mp4#第04集$file:///tmp/4.mp4#第05集$https://127.0.0.1/5.mp4#重复$/1.m3u8$$$第10集$/10.m3u8#第11集$/11.mov$$$第10集$/10.m3u8#第11集$/11.mov"
        ]
        let other = entry.merging(["vod_id": 13, "vod_name": "其他"]) { $1 }
        let live = entry.merging(["vod_id": 14, "type_name": "日本剧"]) { $1 }
        let data = try JSONSerialization.data(withJSONObject: ["code": 1, "list": [entry, entry, other, live]])
        let result = try WebSources.parse(data, keyword: "测试", site: site, base: base)
        try check(result.count == 2 && Set(result.map(\.id)).count == 2, "线路去重或类型过滤错误")
        let first = result[0]
        try check(first.title.key == "测试动画" && first.year == "2024" && first.provider == "示例", "标题、年份或来源错误")
        try check(first.image == "https://img.example.org/demo.jpg" && first.summary == "简介 & Co.", "封面或 HTML 清理错误")
        try check(first.episodes.map(\.name) == ["第1集", "第2集", "第10集"], "分集排序或直链过滤错误")
        try check(first.episodes[1].url == "https://anime.example.org/2.m3u8?a=1&b=2", "相对地址或查询参数损坏")
        try check(Set(result.flatMap(\.episodes).map(\.id)).count == 5, "分集 ID 冲突")
        try check(first.index(matching: result[1].episodes.first, fallback: 0) == 2, "换源后未保持集号")
        try check((try? WebSources.parse(Data(), keyword: "测试", site: site, base: base)) == nil, "未拒绝无效 JSON")
    }

    private static func bili() async throws {
        let rows: [[String: Any]] = [
            ["id": 10, "title": "1", "status": 2, "cid": 123, "bvid": "BV1234567890"],
            ["id": 10, "title": "重复条目", "status": 2, "cid": 123],
            ["id": 11, "title": "2", "status": 13, "badge": "会员", "cid": 124],
            ["id": 12, "title": "3", "status": 2, "cid": 125, "rights": ["area_limit": 1]],
            ["id": 13, "title": "4", "status": 2, "cid": 126, "showDrmLoginDialog": true],
            ["id": 14, "title": "5", "status": 2, "cid": 0],
            ["id": 15, "pv": 1, "title": "预告"],
            ["id": 16, "section_type": 1, "title": "花絮"]
        ]
        // JSONSerialization produces NSNumber-backed IDs, just like a live response.
        let fixture: [String: Any] = ["season_id": 789, "title": "测试动画 第一季", "type": 4,
                                      "rating": ["score": 9.2, "count": 235], "styles": ["奇幻", "原创"],
                                      "publish": ["pub_time": "2023-01-01"], "episodes": rows]
        let data = try JSONSerialization.data(withJSONObject: fixture)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let show = try Bili.makeSeason(root)
        try check(show.sid == 789 && show.category == "国创" && show.year == "2023", "番剧元数据错误")
        try check(show.score == 9.2 && show.votes == 235 && show.card.genres == ["奇幻"], "评分或标签错误")
        try check(show.card.key == "测试动画" && show.episodes.count == 5, "首季匹配或正片去重错误")
        try check(show.episodes.map(\.locked) == [false, true, true, true, true], "授权状态标记错误")
        try check(show.episodes[0].cid == 123 && show.episodes[0].number == 1, "分集或弹幕编号错误")
        // A locked episode without stream identifiers is sufficient to test local refusal.
        let locked = Episode(id: "bili:ep1", name: "第1话 · 会员", url: "")
        try check((try? await Bili.resolve(locked)) == nil, "误解析会员播放地址")
        try check((try? Bili.makeSeason([:])) == nil, "未拒绝不完整的番剧资料")
    }

    private static func catalog() throws {
        let rows: [[String: Any]] = [
            ["season_id": Int64(100), "title": "甲", "score": "9.5", "cover": "http://img.example.org/1.jpg"],
            ["season_id": Int64(101), "title": "乙", "score": 9.0],
            ["season_id": Int64(102), "title": "丙", "score": "8.9"],
            ["season_id": Int64(103), "title": "丁"]
        ]
        let page: [String: Any] = ["data": ["has_next": 1, "list": rows]]
        var filter = IndexFilter()
        let all = try Catalog.parseIndex(page, filter)
        try check(all.0.count == 4 && all.1, "默认索引遗漏未评分剧目或分页标记")
        filter.minScore = 9
        filter.year = 2023
        let filtered = try Catalog.parseIndex(page, filter)
        try check(filtered.0.map(\.title) == ["甲", "乙"] && filtered.1, "最低分筛选不正确")
        try check(filtered.0[0].year == "2023" && filtered.0[0].cover.hasPrefix("https://"), "年份或封面错误")
        filter.sort = 4
        let byScore = try Catalog.parseIndex(page, filter)
        try check(!byScore.1, "按评分降序时应在低于阈值后停止翻页")
        try check((try? Catalog.parseIndex([:], filter)) == nil, "无效索引未报错")
    }

    private static func comments() async throws {
        let xml = #"<i><d p="20,1,25,16777215,123,0,id,123">B &amp; C</d><d p="5.75,4,25,123"><![CDATA[有<趣>！]]></d><d p="1,7,25,888">跳过</d></i>"#
        let result = try Danmu.parse(Data(xml.utf8))
        try check(result.count == 2 && result[0].text == "有<趣>！" && result[0].time == 5.75, "XML 内容或排序错误")
        try check(result[0].mode == 4 && result[0].color == 123 && result[1].text == "B & C", "XML 弹幕样式或实体错误")
        let json = ##"""
        {"data":[{"progress":4500,"mode":5,"content":"顶部"},
                 {"p":"2.5,1,16777215,123","m":"滚动"},
                 {"c":"3,123,5,25,123456789","m":"固定"},
                 [40,2,2147483647,"id","底部"],
                 {"time":1,"color":"#f81","text":"逆向","mode":6},
                 {"time":-1,"text":"非法时间"}]}
        """##
        let items = try Danmu.parse(Data(json.utf8))
        try check(items.map(\.time) == [1, 2.5, 3, 4.5, 40], "JSON 时间单位或排序错误")
        try check(items.map(\.mode) == [6, 1, 5, 5, 4] && items[0].color == 0xff8811, "JSON 弹幕类型或颜色错误")
        for invalid in ["", "{}", "<!DOCTYPE x><i/>", #"<i><d p="nan,1,25,123">异常</d></i>"#] {
            try check((try? Danmu.parse(Data(invalid.utf8))) == nil, "未拒绝无效弹幕")
        }
        let direct = try await Danmu.tracks(title: "CID：123456", episode: 1)
        try check(direct.count == 1 && direct[0].cid == 123456 && direct[0].matched, "显式 CID 没有匹配")
    }

    private static func library() throws {
        let card = Card(title: "测试 第一季", cover: "")
        let episode = Episode(id: "demo:2", name: "第02话", url: "https://example.org/2.m3u8")
        var db = Library()
        db.entries[card.key] = Entry(card: card, status: .watching, review: Review(stars: 8, detail: true, parts: [7, 8, 9, 10], note: "笔记"))
        db.history[card.key] = ProgressRecord(card: card, source: "demo", provider: "示例", index: 1, episode: episode, position: 100, duration: 200)
        db.preferences[card.key] = "demo"
        db.notes[episode.id] = [NoteBullet(time: 3.5, text: "本地弹幕")]
        db.timing[episode.id] = -1.5
        // Only in memory. Never read or change the user's Application Support files.
        let decoded = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(db))
        try check(decoded.entries["测试"]?.review.score == 8.5 && decoded.entries["测试"]?.status == .watching, "评分或追番状态丢失")
        try check(decoded.preferences[card.key] == "demo" && decoded.history[card.key]?.resume == 100, "片源或播放进度丢失")
        try check(decoded.notes[episode.id]?.first?.text == "本地弹幕" && decoded.timing[episode.id] == -1.5, "本地弹幕或偏移丢失")
        var done = decoded.history[card.key]
        done?.position = 198
        try check(done?.resume == 0 && clockText(3661) == "1:01:01" && clockText(.nan) == "00:00", "续播或时间格式化错误")
    }

    @MainActor private static func play(_ url: URL, fromBili: Bool) async throws -> String {
        let options: [String: Any] = fromBili ? [AVURLAssetHTTPUserAgentKey: Bili.userAgent,
                                                 "AVURLAssetHTTPHeaderFieldsKey": ["Referer": Bili.referer]] : [:]
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        item.preferredForwardBufferDuration = 3
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = false
        defer { player.pause(); player.replaceCurrentItem(with: nil) }
        player.playImmediately(atRate: 1)
        let start = ProcessInfo.processInfo.systemUptime
        var geometry = ""
        while ProcessInfo.processInfo.systemUptime - start < 35 {
            try await Task.sleep(nanoseconds: 150_000_000)
            if let error = item.error ?? player.error { throw error }
            let time = item.currentTime()
            if geometry.isEmpty, time.seconds > 0, output.hasNewPixelBuffer(forItemTime: time),
               let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                geometry = "\(CVPixelBufferGetWidth(buffer))×\(CVPixelBufferGetHeight(buffer))"
            }
            if time.seconds >= 1, !geometry.isEmpty, item.duration.seconds.isFinite, item.duration.seconds > 20 {
                return "\(geometry)，总时长 \(clockText(item.duration.seconds))，已解码并静音播放 \(String(format: "%.1f",time.seconds)) 秒"
            }
            if player.rate == 0 && item.status == .readyToPlay { player.playImmediately(atRate: 1) }
        }
        throw Failure("35 秒内未成功解码并播放。请检查网络和片源可用性。")
    }

    @MainActor private static func online(_ site: WebSite?) async throws -> String {
        let title = site == nil ? "月刊少女野崎君" : "葬送的芙莉莲"
        let results: [ShowSource]
        if let site { results = try await WebSources.search(title, site: site) }
        else { results = try await Bili.search(title) }
        guard let show = results.first(where: { $0.title.key == title.key }),
              let episode = show.episodes.first(where: { !$0.locked }) else { throw Failure("未找到《\(title)》的公开可播剧集") }
        let url: URL
        if site == nil { url = try await Bili.resolve(episode) }
        else if let link = URL(string: episode.url), link.scheme == "https" { url = link }
        else { throw Failure("片源未提供 HTTPS 播放地址") }
        let summary = try await play(url, fromBili: site == nil)
        return "《\(show.title)》共 \(show.episodes.count) 集，\(summary)"
    }

    private static func onlineComments() async throws -> String {
        let tracks = try await Danmu.tracks(title: "葬送的芙莉莲", episode: 1)
        guard let matched = tracks.first(where: { $0.matched }) else { throw Failure("弹幕未精确匹配") }
        let list = try await Danmu.load(matched)
        try check(!list.isEmpty && zip(list, list.dropFirst()).allSatisfy { $0.time <= $1.time }, "弹幕为空或时间轴无序")
        let before = Date()
        let second = try await Danmu.load(matched)
        try check(second.count == list.count && second.first?.text == list.first?.text && Date().timeIntervalSince(before)<0.5, "未命中当前集弹幕缓存")
        return "《\(matched.title)》第 1 集，\(list.count) 条弹幕，同集换源缓存通过"
    }

    private static func onlineCatalog() async throws -> String {
        var filter = IndexFilter()
        filter.minScore = 8
        filter.genre = 10018
        let (cards, _) = try await Catalog.index(filter, page: 1)
        try check(!cards.isEmpty && cards.allSatisfy { ($0.score ?? 0) >= 8 }, "实际筛选结果为空或低于阈值")
        let week = try await Catalog.week()
        try check(!week.isEmpty && week.allSatisfy { (1...7).contains($0.weekday) }, "每周放送数据异常")
        return "奇幻分类首屏 \(cards.count) 部达到 8 分，放送表 \(week.count) 天"
    }

    @MainActor static func main() async {
        var passed = 0, failed = 0
        func run(_ label: String, _ test: () async throws -> String) async {
            do {
                let result = try await test()
                print("通过  \(label)\(result.isEmpty ? "" : "　" + result)")
                passed += 1
            } catch {
                print("失败  \(label)　\(error.localizedDescription)")
                failed += 1
            }
            fflush(stdout)
        }
        await run("MacCMS 搜索结果、分集、线路与地址校验") { try web(); return "" }
        await run("哔哩哔哩番剧、评分、分集与授权状态") { try await bili(); return "" }
        await run("分类索引、最低分与翻页") { try catalog(); return "" }
        await run("本地 XML、JSON 弹幕和 CID 选择") { try await comments(); return "" }
        await run("追番、评分、续播及本地弹幕存档") { try library(); return "" }
        await run("放送表与倒计时") { try AiringChecks.run() }
        await run("独立字幕与时间轴") { try SubtitleChecks.run() }
        await run("配音匹配与播放选项") { try MediaChecks.run() }
        await run("同季线路缓存") { try QualityCacheChecks.run() }
        await run("直链离线缓存") { try await FileOfflineChecks.run() }
        await run("自动清晰度优选") { try await QualityPickerChecks.run() }
        await run("只跳过明确标注的广告") {
            let zero = Date(timeIntervalSince1970:100)
            func mark(_ name:String,_ start:Double,_ end:Double?,_ id:String = "A")->AdMarkers.Mark {
                AdMarkers.Mark(id:id,label:name,start:zero.addingTimeInterval(start),end:end.map{zero.addingTimeInterval($0)})
            }
            func verified(_ list:[AdMarkers.Mark])->[AdMarkers.Interval] {
                AdMarkers.verified(list,origin:zero,duration:120)
            }
            let ad = mark("advertisement",6,18)
            try check(verified([ad]) == [AdMarkers.Interval(id:"A",start:6,end:18)],"未识别完整标注")
            for kind in ["chapter","discontinuity","ad-break","adventure","com.apple.hls.interstitial","op","preview",""] {
                try check(verified([mark(kind,6,18)]).isEmpty,"非明确标注被误识别")
            }
            for bad in [mark("ad",0,nil),mark("ad",10,9),mark("ad",70,130),mark("ad",-3,5),mark("ad",2,10,"")] {
                try check(verified([bad]).isEmpty,"非法时间或无标识被误识别")
            }
            try check(verified([ad,mark("chapter",15,24,"B")]).isEmpty && verified([ad,ad]).isEmpty,"重叠标注未忽略")
            return "已拒绝模糊标签、范围异常、重叠、缺少时间和重复 ID"
        }
        await run("换源集数匹配") {
            let episodes = ["第01集","第03集","第10.5集","第1085集"].enumerated().map { Episode(id:String($0.offset),name:$0.element,url:"") }
            let source = ShowSource(id:"s",provider:"站点",title:"剧名",image:"",year:"",category:"番剧",remarks:"",summary:"",episodes:episodes)
            try check(source.index(matching:Episode(id:"1",name:"第02集",url:""),fallback:1)==nil,"缺集误匹配")
            try check(source.index(matching:Episode(id:"q",name:"第3话",url:""),fallback:2)==1,"按集号匹配失败")
            try check(episodes[2].number == nil && episodes[3].number == 1085,"特别篇与长篇分集错误")
            return ""
        }
        if CommandLine.arguments.contains("--online") {
            await run("网络索引与每周放送") { try await onlineCatalog() }
            await run("联网弹幕匹配") { try await onlineComments() }
            await run("哔哩哔哩") { try await online(nil) }
            for site in WebSources.defaults {
                await run(site.name) { try await online(site) }
            }
        }
        print("共 \(passed + failed) 组，通过 \(passed) 组，失败 \(failed) 组。")
        if failed > 0 { exit(1) }
    }
}
