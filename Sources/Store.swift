import SwiftUI
import UniformTypeIdentifiers

struct Group: Identifiable {
    var card: Card
    var sources: [ShowSource]
    private(set) var catalogueIndex = 0
    var id: String {card.key}
    var catalogue: ShowSource? {sources.indices.contains(catalogueIndex) ? sources[catalogueIndex] : nil}

    init(card:Card,sources:[ShowSource]) {self.card = card;self.sources = sources}

    // Keep remakes and movies out of the same quality competition as a TV series.
    // A one-year discrepancy is common for December premieres on different sites.
    static func merged(_ rows:[ShowSource]) -> [Group] {
        var result:[Group] = []
        let rows = rows.filter{!$0.episodes.isEmpty}
        let byTitle = Dictionary(grouping:rows,by:{$0.card.key})
        var seen = Set<String>()
        for row in rows {
            let key = row.card.key
            guard seen.insert(key).inserted,let related = byTitle[key] else {continue}
            var versions:[Group] = []
            for source in related {
                let info = source.card
                let year = Int(info.year) ?? 0
                let i = versions.firstIndex { group in
                    guard let base = group.sources.first else {return false}
                    let release = Int(group.card.year) ?? 0
                    if year > 1900 && release > 1900 && abs(year-release)>1 {return false}
                    if let sid = info.sid,let other = group.card.sid,sid != other {return false}
                    let isFilm = { (s:ShowSource) -> Bool in
                        s.episodes.count <= 3 && s.episodes.allSatisfy{$0.number == nil} &&
                        (s.category.contains("电影") || s.category == "动画片" || s.episodes.contains{$0.name.hasPrefix("HD")})
                    }
                    return !((isFilm(base) && source.episodes.count>3) || (isFilm(source) && base.episodes.count>3))
                }
                if let i {
                    versions[i].card = versions[i].card.filled(using:info)
                    versions[i].sources.append(source)
                } else {versions.append(Group(card:info,sources:[source]))}
            }
            versions.sort {
                if ($0.card.sid != nil) != ($1.card.sid != nil) {return $0.card.sid != nil}
                return ($0.sources.map{$0.episodes.count}.max() ?? 0) > ($1.sources.map{$0.episodes.count}.max() ?? 0)
            }
            var ids:Set<String> = [key]
            for i in versions.indices {
                versions[i].prepareCatalogue()
                if i != 0 {
                    let variant = key + ":version:" + versions[i].card.year
                    versions[i].card.special = ids.insert(variant).inserted ? variant : variant + ":" + versions[i].sources[0].id
                }
                result.append(versions[i])
            }
        }
        return result
    }

    mutating func prepareCatalogue() {
        // A few providers keep counting from the previous season. Convert only
        // two complete equal-length lists in an explicitly named later season.
        let key = card.title.key
        if key.range(of:#"第[二三四五六七八九十]+季"#,options:.regularExpression) != nil {
            let lengths = Set(sources.filter{source in
                source.episodes.enumerated().allSatisfy{$0.element.number == $0.offset+1}
            }.map{$0.episodes.count})
            for i in sources.indices {
                let eps = sources[i].episodes
                guard eps.count>=3,lengths.contains(eps.count),let start = eps.first?.number,start>=6,start>eps.count,
                      eps.enumerated().allSatisfy({$0.element.number == $0.offset+start}) else {continue}
                for j in eps.indices {sources[i].episodes[j].useSeasonNumber(j+1)}
            }
        }
        var best = (-1,-1,-1,-1)
        for (i,src) in sources.enumerated() {
            let numbers = src.episodes.compactMap(\.number).filter{$0>0}
            let unique = Set(numbers)
            var consecutive = 0
            while unique.contains(consecutive+1) {consecutive += 1}
            let score = (consecutive,unique.count,src.provider == biliName ? 1 : 0,-(numbers.count-unique.count))
            if score > best {best = score;catalogueIndex = i}
        }
        if let catalogue {
            card.note = catalogue.card.note
            if card.cover.isEmpty {card.cover = catalogue.image}
        }
    }
}
struct SiteResponse: Identifiable {
    let id: String
    var shows: [ShowSource] = []
    var error: String? = nil
    var finished = false
}
@MainActor final class Store: ObservableObject {
    let offline:OfflineLibrary
    init(offline:OfflineLibrary? = nil) {self.offline = offline ?? OfflineLibrary()}
    @Published var autoPick = true {
        didSet {
            if autoPick != oldValue {
                if autoPick {preloadHD()} else {cancelHD()}
            }
        }
    }
    @Published var checking = false
    @Published var checkingTitle = ""
    @Published var candidates: [StreamCandidate] = []
    @Published var checks: [String:StreamCheck] = [:]
    var qualityTask: Task<Void,Never>?
    var fallback: [StreamCandidate] = []
    var qualityCache = QualityCache()
    var qualityPreload: Task<Void,Never>?
    weak var qualityPaused: Playback?
    var qualityResume: Double?
    @Published var page: Page = .home {
        didSet {if page != .detail {cancelHD()}}
    }
    @Published var path: [Page] = []
    @Published var voiceBusy = false
    var voiceTask:Task<Void,Never>?
    var voiceQuery = ""
    var audioPreference:[String:String] = [:]
    @Published var text = ""
    @Published var term = ""
    @Published var lib = LibraryDisk.load()
    @Published var responses: [SiteResponse] = []
    @Published var groups: [Group] = []
    @Published var target: Card? {
        didSet {
            if oldValue?.key != target?.key || oldValue?.id != target?.id {
                cancelHD()
                candidates = []; checks = [:]
                preloadHD()
            }
        }
    }
    @Published var chosen = ""
    @Published var rating: Card?
    @Published var notice = ""
    @Published var indexFilter = IndexFilter()
    @Published var indexResults: [Card] = []
    @Published var indexError = ""
    @Published var indexMore = true
    @Published var indexLoading = false
    @Published var indexPage = 0
    @Published var days: [DayList] = []
    @Published var weekError = ""
    @Published private(set) var weekLoading = false
    @Published var playback: Playback?
    @Published var focusSearch = 0
    @Published var selectedDay = -1
    @Published var scrollID: [Page:String] = [:]
    @Published var homeTab = 0
    @Published var updated: [Card] = []
    @Published var updateError = ""
    private var toastTask: Task<Void,Never>?
    private var searchTask: Task<Void,Never>?
    private var indexTask: Task<Void,Never>?
    private var loadTask: Task<Void,Never>?
    private var localOnly: ShowSource?
    private var replayWhenReady = false
    private var searchSites: [String] {
        (useBili ? ["bili"] : []) + activeSites.map(\.id)
    }
    private var previousSearchSites = [String]()
    var sites: [WebSite] {WebSources.defaults + lib.customSites}
    var activeSites: [WebSite] {sites.filter{!lib.disabled.contains($0.id)}}
    var useBili: Bool {!lib.disabled.contains("bili")}
    var busy: Bool {responses.contains{!$0.finished}}
    var timeline: [ProgressRecord] {lib.history.values.sorted{$0.date > $1.date}}
    var shelves: [Entry] {lib.entries.values.sorted{$0.date > $1.date}}
    var matching: Group? {
        guard let target else {return nil}
        if let sid = target.sid,let hit = groups.first(where:{$0.card.sid == sid}) {return hit}
        if !target.year.isEmpty,let hit = groups.first(where:{
            $0.card.title.key == target.title.key && $0.card.year == target.year && ($0.id == target.key || $0.id.contains(":version:") || target.key.contains(":version:"))
        }) {return hit}
        return groups.first(where:{
            guard $0.id == target.key else {return false}
            if let y = Int(target.year),let other = Int($0.card.year),y>1900 && other>1900 {return abs(y-other)<=1}
            return true
        })
    }
    var card: Card? {
        guard let target else {return nil}
        guard let group = matching else {return target}
        return group.card.filled(using:target)
    }
    var choices: [ShowSource] { matching?.sources ?? [] }
    var selected: ShowSource? {
        if let p = playback,p.source.isOffline {return p.source}
        if autoPick {return matching?.catalogue}
        return choices.first(where:{$0.id == chosen}) ?? choices.first
    }
    var preferred: ProgressRecord? { card.flatMap{lib.history[$0.key]} }
    func save() {
        do {try LibraryDisk.save(lib)}
        catch {toast("保存失败，请检查可用磁盘空间或文件权限")}
    }
    func toast(_ value:String) {
        toastTask?.cancel()
        notice = value
        toastTask = Task {
            try? await Task.sleep(nanoseconds:2_600_000_000)
            if !Task.isCancelled {notice = ""}
        }
    }
    func navigate(_ next:Page) {
        if playback != nil {stop()}
        if page != next {
            if page == .detail && next != .search {path.removeAll()}
            else if next == .detail || next == .search || next == .settings || next == .index {
                if page != .detail { path.append(page) }
            } else {path = []}
            page = next
        }
        if next != .detail { replayWhenReady = false }
        if next == .week && days.isEmpty {fetchWeek()}
        if next == .index && indexPage == 0 && !indexLoading {fetchIndex(reset:true)}
    }
    func back() {
        if playback != nil {stop();return}
        replayWhenReady = false
        page = path.popLast() ?? .home
        if page == .search {
            text = term
            // Returning from source settings must not offer a now-disabled stream.
            if !term.isEmpty && previousSearchSites != searchSites {start(term)}
        }
    }
    func fetchIndex(reset:Bool) {
        if reset {
            indexTask?.cancel()
            indexResults = []
            indexMore = true
            indexPage = 0
        } else if indexLoading || !indexMore {return}
        indexLoading = true
        indexError = ""
        let filter = indexFilter
        indexTask = Task {
            defer {if !Task.isCancelled {indexLoading = false}}
            do {
                for _ in 0..<4 {
                    let (batch, more) = try await Catalog.index(filter,page:indexPage+1)
                    try Task.checkCancellation()
                    var known = Set(indexResults.map(\.id))
                    let fresh = batch.filter{known.insert($0.id).inserted}
                    indexResults += fresh
                    indexPage += 1
                    indexMore = more
                    if !more || !fresh.isEmpty {break}
                }
            } catch {if !Task.isCancelled {indexError = error.localizedDescription}}
        }
    }
    func fetchWeek() {
        guard !weekLoading else {return}
        weekLoading = true
        weekError = ""
        Task {
            defer {weekLoading = false}
            do {
                let updated = try await Catalog.week()
                let selected = days.indices.contains(selectedDay) ? days[selectedDay] : nil
                let keep = selected?.today == false ? selected?.id : nil
                days = updated
                selectedDay = updated.firstIndex(where:{$0.id == keep}) ?? updated.firstIndex(where:{$0.today}) ?? 0
            } catch {weekError = error.localizedDescription}
        }
    }
    func changeTab(_ i:Int) {
        homeTab = i
        if i == 0 {return}
        loadTask?.cancel()
        updated = []
        updateError = ""
        var filter = IndexFilter()
        if i == 1 {filter.sort = 0}
        if i == 2 {filter.free = true}
        if i == 3 {filter.region = 4}
        loadTask = Task {
            do {
                let (cards,_) = try await Catalog.index(filter,page:1)
                if !Task.isCancelled {updated = cards}
            } catch {if !Task.isCancelled {updateError = error.localizedDescription}}
        }
    }
    func status(_ value:Shelf?, for card:Card) {
        var entry = lib.entries[card.key] ?? Entry(card:card)
        entry.card = card.filled(using:entry.card)
        entry.status = value
        entry.date = Date()
        put(entry)
        toast(value.map{"已加入「\($0.rawValue)」"} ?? "已从追番移除")
    }
    func put(_ entry:Entry) {
        let empty = entry.status == nil && entry.review.score == 0 && entry.review.note.trimmed.isEmpty
        lib.entries[entry.id] = empty ? nil : entry
        if !empty, let local = localOnly, local.card.key == entry.id {lib.locals[entry.id] = local}
        if empty {lib.locals[entry.id] = nil}
        save()
    }
    func search(_ input:String) {
        let raw = input.trimmed
        guard !raw.isEmpty else {focusSearch += 1;return}
        // A signed media URL may be far longer than a search term. Keep its full
        // query string locally and never forward it to the search providers.
        if raw.contains("://") {
            guard let u = URL(string:raw),let host = u.host?.lowercased(),u.user == nil,u.password == nil else {
                toast("请输入有效的视频地址");return
            }
            if u.scheme?.lowercased() == "https",["m3u8","mp4","m4v","mov"].contains(u.pathExtension.lowercased()) {
                openFiles([u]);text = "";return
            }
            guard host == "bilibili.com" || host.hasSuffix(".bilibili.com") else {
                toast("支持哔哩哔哩页面或 HTTPS 的 M3U8、MP4、M4V、MOV 直链");return
            }
        }
        let query = String(raw.prefix(180))
        if page == .detail {path.removeAll(where:{$0 == .search})}
        navigate(.search)
        target = nil
        chosen = ""
        text = query
        lib.searches.removeAll{$0 == query}
        lib.searches.insert(query,at:0)
        lib.searches = Array(lib.searches.prefix(16))
        save()
        start(query)
    }
    func open(_ candidate:Card, resume:Bool = false) {
        cancelHD()
        autoPick = UserDefaults.standard.object(forKey:"autoHD") as? Bool != false
        candidates = []; checks = [:]
        if resume,let last = lib.history[candidate.key],
           let cached = offline.items.first(where: { row in
               row.card.key == candidate.key && row.status == .ready &&
               (row.episode.id == last.episode.id || (last.episode.number != nil && row.episode.number == last.episode.number))
           }),offline.localURL(cached) != nil {
            if last.fraction < 0.98 {
                playCached(cached)
                return
            }
            if let n = cached.episode.number,
               let next = offline.items.first(where:{$0.card.key == candidate.key && $0.episode.number == n+1 && $0.status == .ready}),
               offline.localURL(next) != nil {
                playCached(next)
                return
            }
        }
        let local = lib.locals[candidate.key] ?? lib.history[candidate.key]?.local
        let reuse = page == .search && groups.contains(where:{$0.id == candidate.key})
        scrollID[page] = candidate.id
        navigate(.detail)
        chosen = ""
        target = candidate
        replayWhenReady = resume
        if let local {setLocal(local);return}
        if reuse {decide();return}
        let q = candidate.special?.hasPrefix("bili:") == true ? String(candidate.special!.dropFirst(5)) : candidate.title
        start(q,sid:candidate.sid)
    }
    func refresh() {
        if let t = target, page == .detail {open(t)}
        else if page == .search && !term.isEmpty {search(term)}
    }
    private func start(_ q:String,sid:Int64? = nil) {
        searchTask?.cancel()
        resetVoices()
        previousSearchSites = searchSites
        term = q
        groups = []
        localOnly = nil
        let isCode = q.range(of:#"^(?:(?:https?://)|(?:BV[0-9a-z]{10}|(?:ep|ss)\d+)$)"#,options:[.regularExpression,.caseInsensitive]) != nil
        let webs = isCode ? [] : activeSites
        let bili = useBili
        responses = (bili ? [SiteResponse(id:biliName)] : []) + webs.map {SiteResponse(id:$0.name)}
        searchTask = Task {
            await withTaskGroup(of:SiteResponse.self) { job in
                if bili {
                    job.addTask {
                        do {
                            let found:[ShowSource]
                            if let sid {found = [try await Bili.season(sid)]}
                            else {found = try await Bili.search(q)}
                            return SiteResponse(id:biliName, shows:found,finished:true)
                        } catch {return SiteResponse(id:biliName,error:error.localizedDescription,finished:true)}
                    }
                }
                for site in webs {
                    job.addTask {
                        do {
                            var result = try await WebSources.search(q.webQuery,site:site)
                            if result.isEmpty && sid != nil {
                                let base = q.components(separatedBy:CharacterSet(charactersIn:" ～：:！!（(。")).first ?? ""
                                if base.count >= 2 && base != q {
                                    let extra = try await WebSources.search(base,site:site)
                                    result = extra.filter{$0.title.key == q.key || $0.title.key == base.key}
                                }
                            }
                            return SiteResponse(id:site.name,shows:result,finished:true)
                        } catch {return SiteResponse(id:site.name,error:error.localizedDescription,finished:true)}
                    }
                }
                for await response in job {
                    guard !Task.isCancelled else {return}
                    if let i = responses.firstIndex(where:{$0.id == response.id}) {responses[i] = response}
                    combine()
                    decide()
                }
            }
        }
    }
    func combine() {
        let sets = Group.merged(responses.flatMap(\.shows))
        let key = term.key
        func rank(_ x:Group) -> Int {
            x.id == key ? 0 : x.id.hasPrefix(key) ? 1 : x.id.contains(key) ? 2 : 3
        }
        groups = sets.sorted { rank($0) < rank($1) }
    }
    private func decide() {
        guard page == .detail, let card = card else {return}
        if replayWhenReady && busy {return}
        let requested = lib.preferences[card.key] ?? preferred?.source
        if chosen.isEmpty {
            if let requested,choices.contains(where:{$0.id == requested}) { chosen = requested }
            else if busy && (requested != nil || replayWhenReady) {return}
            else if let src = choices.first(where:{$0.episodes.allSatisfy{!$0.locked}}) ?? choices.first {chosen = src.id}
        }
        if replayWhenReady && !choices.isEmpty {
            replayWhenReady = false
            playDefault()
        } else if !busy {preloadHD()}
    }
    func choose(_ src:ShowSource) {
        guard let card else {return}
        replayWhenReady = false
        autoPick = false
        chosen = src.id
        lib.preferences[card.key] = src.id
        save()
    }
    #if os(macOS)
    func pickFile() {
        let panel = NSOpenPanel()
        panel.title = "打开本地视频"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie,.mpeg4Movie,.quickTimeMovie,UTType(filenameExtension:"m4v")!]
        guard panel.runModal() == .OK else {return}
        let files = panel.urls.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
        openFiles(files)
    }
    #endif
    func openFiles(_ files:[URL]) {
        guard let first = files.first else {return}
        let title = files.count == 1 ? first.deletingPathExtension().lastPathComponent : first.deletingLastPathComponent().lastPathComponent
        let eps = files.enumerated().map {i,url in Episode(id:url.absoluteString,name:files.count == 1 ? title : "P\(i+1) \(url.lastPathComponent)",url:url.absoluteString)}
        let src = ShowSource(id:(first.isFileURL ? "file:" : "link:")+first.absoluteString,provider:first.isFileURL ? "本地视频" : "网络直链",title:title,image:"",year:"",category:"视频",remarks:"\(files.count) 个视频",summary:"",episodes:eps)
        navigate(.detail)
        replayWhenReady = true
        setLocal(src)
    }
    func setLocal(_ src:ShowSource) {
        searchTask?.cancel()
        resetVoices()
        localOnly = src
        autoPick = false
        term = src.title
        responses = []
        groups = [Group(card:src.card,sources:[src])]
        target = src.card
        chosen = src.id
        decide()
    }
    func playDefault() {
        guard let src = selected else {return}
        if autoPick && busy {replayWhenReady = true;toast("正在匹配各线路的剧集…");return}
        guard let record = preferred else {
            let first = src.local ? 0 : src.episodes.firstIndex(where:{$0.number == 1}) ?? 0
            play(src,first)
            return
        }
        if record.fraction >= 0.98,let next = nextEpisode(src,after:record.episode,index:record.index) {
            play(next.source,next.index,at:0)
            return
        }
        let options = autoPick ? [src] + choices.filter{$0.id != src.id} : [src]
        for source in options {
            guard let i = source.index(matching:record.episode,fallback:record.index) else {continue}
            if !autoPick && source.episodes[i].locked {toast("此集未开放，请换源或在原站查看");return}
            play(source,i)
            return
        }
        toast("当前线路没有上次观看的集数，请换源或重新选集")
    }
    /// Stable per episode, including sources with missing episodes, a trailer or an OVA.
    func episodeKey(_ source:ShowSource,_ index:Int) -> String {
        guard source.episodes.indices.contains(index) else {return "\(source.id)/\(index)"}
        let episode = source.episodes[index]
        if source.local || source.category == "公开视频" {return episode.id}
        let title = card?.key ?? source.card.key
        if let n = episode.number {return "\(title)/ep\(n)"}
        return "\(title)/extra:\(episode.extraName)"
    }
    func nextEpisode(_ source:ShowSource,after ep:Episode,index:Int) -> StreamCandidate? {
        let base = autoPick && !source.isOffline ? (selected ?? source) : source
        guard let i = base.index(matching:ep,fallback:index),base.episodes.indices.contains(i+1) else {return nil}
        let next = base.episodes[i+1]
        if (!source.local || source.isOffline),source.category != "公开视频" {
            if let n = ep.number,let successor = next.number,successor != n+1 {return nil}
            if ep.number == nil && next.number == nil && ["国语","粤语","原声"].contains(ep.extraName) {return nil}
        }
        if next.locked && !(autoPick && hasAlternate(i+1,next)) {return nil}
        return StreamCandidate(source:base,index:i+1)
    }
    func canPlayNext(_ p:Playback) -> Bool {
        !checking && nextEpisode(p.source,after:p.ep,index:p.index) != nil
    }
    func playNext(_ p:Playback) {
        guard playback === p,!checking,let next = nextEpisode(p.source,after:p.ep,index:p.index) else {return}
        play(next.source,next.index,at:0)
    }
    func play(_ src:ShowSource,_ index:Int, at position:Double? = nil) {
        guard src.episodes.indices.contains(index) else {return}
        if src.isOffline {
            guard let entry = offline.item(for:src.episodes[index].id),offline.localURL(entry) != nil else {
                toast("此集缓存已失效");return
            }
            startCached(entry,source:src,index:index,at:position)
            return
        }
        guard let card else {return}
        replayWhenReady = false
        if let cached = offline.item(for:episodeKey(src,index)),cached.card.key == card.key,
           offline.localURL(cached) != nil,autoPick || src.id == cached.sourceID {
            let original = choices.first(where:{$0.id == cached.sourceID}) ?? src
            if let newIndex = original.index(matching:src.episodes[index],fallback:index) {
                startCached(cached,source:original,index:newIndex,at:position)
                return
            }
        }
        if autoPick && !src.local {
            findHD(src,index,at:position)
            return
        }
        cancelHD()
        fallback = []
        begin(src,index,at:position)
    }
    func begin(_ src:ShowSource,_ index:Int,at position:Double? = nil) {
        guard let card,src.episodes.indices.contains(index) else {return}
        let ep = src.episodes[index]
        if ep.locked {
            if let url = URL(string:ep.url) {
                #if os(macOS)
                NSWorkspace.shared.open(url)
                #else
                UIApplication.shared.open(url)
                #endif
            }
            return
        }
        let last = preferred
        let matches = last.map{src.index(matching:$0.episode,fallback:$0.index) == index} ?? false
        let start = position ?? (matches ? last?.resume ?? 0 : 0)
        let old = playback
        old?.stop()
        chosen = src.id
        let p = Playback(store:self,card:card,source:src,index:index)
        if let old, src.index(matching:old.ep,fallback:old.index) == index,
           old.card.key == card.key || old.card.isVoiceVersion(of:card) {
            p.inheritSettings(from:old)
        }
        if let old,old.source.id == src.id,URL(string:ep.url)?.pathExtension.lowercased() == "m3u8" {
            p.qualityLimit = old.qualityLimit
        }
        playback = p
        p.start(at:start)
    }
    func stop() {
        cancelHD()
        playback?.stop()
        playback = nil
    }
}
