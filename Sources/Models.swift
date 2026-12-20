import Foundation

let biliName = "哔哩哔哩"
struct Episode: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let name: String
    let url: String
    var cid: Int64? = nil
    var bvid: String? = nil
    var epid: Int64? = nil
    var locked: Bool { id.hasPrefix("bili:") && (name.hasSuffix(" · 会员") || name.hasSuffix(" · 受限")) }
    // Cache the number on creation. On a long-running title the picker redraws
    // frequently, so matching must not repeatedly run regexes on thousands of rows.
    private var serial: Int?
    var number: Int? { serial ?? Self.parseNumber(name) }
    init(id:String,name:String,url:String,cid:Int64? = nil,bvid:String? = nil,epid:Int64? = nil) {
        self.id = id; self.name = name; self.url = url
        self.cid = cid; self.bvid = bvid; self.epid = epid
        serial = Self.parseNumber(name)
    }
    private static func parseNumber(_ text:String) -> Int? {
        var name = text[...]
        if name.first == "第" { name = name.dropFirst() }
        else if name.prefix(2).lowercased() == "ep" {name = name.dropFirst(2)}
        else if let c = name.first, "pPeE".contains(c) {name = name.dropFirst()}
        name = name.drop(while: \.isWhitespace)
        let digits = name.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 5, let value = Int(digits) else {return nil}
        let rest = name.dropFirst(digits.count)
        if let c = rest.first, !c.isWhitespace {
            if ".-".contains(c) && rest.dropFirst().first?.isNumber == true {return nil}
            guard "话話集期回·:：._-".contains(c) else {return nil}
        }
        return value
    }
    mutating func useSeasonNumber(_ value:Int) {serial = value}
    var extraName:String {
        let label = name.components(separatedBy:" · ").first ?? name
        if label.contains("国语") || label.contains("普通话") {return "国语"}
        if label.contains("粤语") {return "粤语"}
        if label.contains("日语") || label.contains("原声") || label.contains("中字") {return "原声"}
        return label.lowercased().filter{ !$0.isWhitespace }
    }
}
struct ShowSource: Identifiable, Hashable, Sendable, Codable {
    let id: String
    let provider: String
    let title: String
    let image: String
    let year: String
    let category: String
    let remarks: String
    let summary: String
    var episodes: [Episode]
    var score: Double? = nil
    var votes: Int? = nil
    var tags: [String] = []
    var relatedSeasons:[Int64]? = nil
    var sid: Int64? { id.hasPrefix("bili:ss") ? Int64(id.dropFirst(7)) : nil }
    var local: Bool { isOffline || id.hasPrefix("file:") || id.hasPrefix("link:") }
    var caption: String {
        if provider == biliName {return remarks}
        let line = remarks.hasPrefix("线路") ? String(remarks.prefix(4)) + " · " : ""
        return line + "\(episodes.count) 集"
    }
    var card: Card {
        Card(sid: sid, title: title, cover: image, summary: summary, year: year, tags: tags, note: episodes.count > 1 ? "\(episodes.count) 集" : remarks, score: score, votes: votes, special: local || category == "公开视频" ? id : nil, relatedSeasons:relatedSeasons)
    }
    func index(matching old: Episode?, fallback: Int) -> Int? {
        guard let old else {return episodes.indices.contains(fallback) ? fallback : nil}
        // A web ID includes the item's raw list position. It may now refer to a
        // different episode after a provider inserts a trailer or fixes a gap.
        if local || category == "公开视频" { return episodes.firstIndex(where:{$0.id == old.id}) }
        if let n = old.number {
            if episodes.indices.contains(fallback), episodes[fallback].id == old.id, episodes[fallback].number == n {return fallback}
            var candidate:Int?
            for (i,ep) in episodes.enumerated() where ep.number == n {
                if ep.id == old.id || ep.name == old.name {return i}
                // Two different titles with the same number are ambiguous.
                if candidate != nil {return nil}
                candidate = i
            }
            return candidate
        }
        let label = old.extraName
        if let i = episodes.firstIndex(where:{$0.name == old.name && $0.id == old.id}) {return i}
        return episodes.firstIndex(where:{$0.number == nil && $0.extraName == label})
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var webQuery: String {
        switch trimmed.lowercased() {
        case "charlotte":return "夏洛特"
        case "路人超能100(灵能百分百)":return "灵能百分百"
        case "overlord ⅲ":return "不死者之王第三季"
        case "darker than black -流星的双子-":return "黑之契约者2"
        case "辉夜大小姐想让我告白？～天才们的恋爱头脑战～":return "辉夜大小姐想让我告白：天才们的恋爱头脑战第二季"
        case "辉夜大小姐想让我告白～天才们的恋爱头脑战～":return "辉夜大小姐想让我告白"
        default:return trimmed.trimmingCharacters(in:CharacterSet(charactersIn:"！!。"))
        }
    }
    var key: String {
        var s = webQuery.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier:"zh_CN"))
            .filter { $0.isLetter || $0.isNumber }
        for (n, cn) in ["一","二","三","四","五","六","七","八","九","十"].enumerated() {
            s = s.replacingOccurrences(of: "第\(n+1)季", with: "第\(cn)季")
        }
        if s.hasSuffix("第一季") {s.removeLast(3)}
        if s == "charlotte夏洛特" {return "夏洛特"}
        if s == "路人超能100" {return "灵能百分百"}
        if s == "黑之契约者2流星的双子" {return "黑之契约者2"}
        if s == "辉夜大小姐想让我告白天才们的恋爱头脑战" {return "辉夜大小姐想让我告白"}
        return s.isEmpty ? self : s
    }
    var https: String { hasPrefix("http://") ? "https://" + dropFirst(7) : self }
}
func clockText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0, seconds < 1e9 else {return "00:00"}
    let s = Int(seconds)
    return s >= 3600 ? String(format:"%d:%02d:%02d",s/3600,s/60%60,s%60) : String(format:"%02d:%02d",s/60,s%60)
}
func votesText(_ n: Int) -> String { n < 10000 ? "\(n) 人评分" : String(format:"%.1f 万人评分",Double(n)/10000) }

struct Card: Codable, Hashable, Identifiable, Sendable {
    var sid: Int64? = nil
    var title: String
    var cover: String
    var wide: String = ""
    var summary: String = ""
    var subtitle: String = ""
    var year: String = ""
    var tags: [String] = []
    var note: String = ""
    var score: Double? = nil
    var votes: Int? = nil
    var special: String? = nil
    var relatedSeasons:[Int64]? = nil
    var id: String {special ?? sid.map { "ss\($0)" } ?? title.key }
    var key: String {special ?? title.key}
    var genres: [String] {tags.filter { !["漫画改","小说改","游戏改","声控","原创"].contains($0) }}
    var info: String { ([year]+Array(genres.prefix(2))).filter{!$0.isEmpty}.joined(separator:" · ") }
    func filled(using other: Card) -> Card {
        var out = self
        if out.sid == nil {out.sid = other.sid}
        if out.relatedSeasons == nil {out.relatedSeasons = other.relatedSeasons}
        if out.cover.isEmpty {out.cover = other.cover}
        if out.wide.isEmpty {out.wide = other.wide}
        if out.tags.isEmpty {out.tags = other.tags}
        if out.year.isEmpty {out.year = other.year}
        if out.note.isEmpty {out.note = other.note}
        if out.summary.isEmpty {out.summary = other.summary}
        if out.score == nil {out.score = other.score}
        if out.votes == nil {out.votes = other.votes}
        return out
    }
}
enum Shelf: String, CaseIterable, Codable { case wish = "想看", watching = "在看", done = "看过", later = "搁置", dropped = "弃番" }
struct Review: Codable, Equatable {
    var stars = 0
    var detail = false
    var parts = [8, 8, 8, 8]
    var note = ""
    var score: Double {detail ? Double(parts.reduce(0,+))/4 : Double(stars)}
}
struct Entry: Codable, Identifiable {
    var card: Card
    var status: Shelf? = nil
    var review = Review()
    var date = Date()
    var id: String {card.key}
}
struct ProgressRecord: Identifiable, Codable {
    var card: Card
    var source: String
    var provider: String
    var index: Int
    var episode: Episode
    var position: Double
    var duration: Double
    var date = Date()
    var local: ShowSource? = nil
    var id: String {card.key}
    var fraction: Double {duration > 0 ? min(1,position/duration) : 0}
    var resume: Double {fraction >= 0.98 ? 0 : position}
}
struct NoteBullet: Codable {
    let time: Double
    let text: String
}
struct Library: Codable {
    var entries: [String:Entry] = [:]
    var history: [String:ProgressRecord] = [:]
    var notes: [String:[NoteBullet]] = [:]
    var customSites: [WebSite] = []
    var disabled: Set<String> = []
    var searches: [String] = []
    var locals: [String:ShowSource] = [:]
    var preferences: [String:String] = [:]
    var chosenTracks: [String:Int64] = [:]
    var timing: [String:Double] = [:]
}
enum Page: String, CaseIterable, Identifiable {
    case home="发现", index="番剧索引", week="每周放送", collection="我的追番", ratings="我的评分", history="播放历史", offline="离线缓存", settings="偏好设置", search="搜索", detail="番剧详情"
    var id: String {rawValue}
    var symbol: String {
        switch self {
        case .home:return "house"
        case .index:return "square.grid.2x2"
        case .week:return "calendar"
        case .collection:return "heart"
        case .ratings:return "star"
        case .history:return "clock.arrow.circlepath"
        case .offline:return "arrow.down.circle"
        case .settings:return "gearshape"
        case .search:return "magnifyingglass"
        case .detail:return "tv"
        }
    }
}

enum LibraryDisk {
    #if QA
    static let folder = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/TestLibrary",isDirectory:true)
    #else
    // Keep the existing library path when upgrading to AniFrame.
    static let folder = FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0].appendingPathComponent("FanYu",isDirectory:true)
    #endif
    static let path = folder.appendingPathComponent("library.json")
    static func load() -> Library {
        guard let data = try? Data(contentsOf:path) else {return Library()}
        do {return try JSONDecoder().decode(Library.self,from:data)}
        catch {
            let backup = folder.appendingPathComponent("library-\(Int(Date().timeIntervalSince1970)).backup")
            try? data.write(to:backup,options:.atomic)
            return Library()
        }
    }
    static func save(_ library:Library) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try JSONEncoder().encode(library).write(to:path,options:.atomic)
    }
}
