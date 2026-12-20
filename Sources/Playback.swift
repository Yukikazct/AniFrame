import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

@MainActor final class Playback: ObservableObject, Identifiable {
    let id = UUID()
    weak var store:Store?
    let card:Card
    let source:ShowSource
    let index:Int
    let offlineItem:OfflineItem?
    var isOffline:Bool {offlineItem != nil}
    let player = AVPlayer()
    var ep:Episode {source.episodes[index]}
    var key:String {offlineItem?.key ?? store?.episodeKey(source,index) ?? "\(card.key)/\(index)"}
    private let adMarkers = AdMarkers()
    private var undoTask:Task<Void,Never>?
    @Published var skipped:AdMarkers.Interval?
    @Published var adOffset = 0.0
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var waiting = true
    @Published var ready = false
    @Published var playing = true
    @Published var error = ""
    @Published var speed = UserDefaults.standard.double(forKey:"speed") {
        didSet {
            UserDefaults.standard.set(speed,forKey:"speed")
            if playing {player.rate = Float(speed)}
        }
    }
    @Published var volume = (UserDefaults.standard.object(forKey:"volume") as? Double) ?? 0.65 {
        didSet {player.volume = Float(volume);UserDefaults.standard.set(volume,forKey:"volume")}
    }
    @Published var resolution = ""
    @Published var bullets: [Bullet] = []
    @Published var revision = UUID()
    @Published var tracks: [BulletTrack] = []
    @Published var dmMessage = "尚未载入弹幕"
    @Published var dmBusy = false
    @Published var delay = 0.0 {
        didSet {store?.lib.timing[card.key] = delay}
    }
    @Published var activeCID:Int64?
    @Published var cachedName = ""
    @Published var manualQuery = ""
    @Published var audioOptions:[AVMediaSelectionOption] = []
    @Published var subtitleOptions:[AVMediaSelectionOption] = []
    @Published var audioName = ""
    @Published var subtitleName = ""
    private var audioGroup:AVMediaSelectionGroup?
    @Published var tiers:[VideoQuality] = []
    @Published var qualityLimit:VideoQuality?
    @Published var subtitleTracks:[SubtitleTrack] = []
    @Published var externalIndex:Int?
    @Published var subtitleDelay = 0.0
    var subGroup:AVMediaSelectionGroup?
    private var tick:Timer?
    private var lastSave = -1.0
    private var lastTime = 0.0
    private var lastMovement = Date()
    private var startPosition = 0.0
    private var seekPending = false
    private var seekID = 0
    private var finished = false
    private var loadTask: Task<Void,Never>?
    private var dmTask: Task<Void,Never>?
    private var endToken:NSObjectProtocol?
    private var remote:[Bullet] = []
    private var hasLoadedDM = false
    var cachedURL: URL {
        let name = Data(key.utf8).base64EncodedString().replacingOccurrences(of:"/",with:"_")
        return LibraryDisk.folder.appendingPathComponent("Tracks").appendingPathComponent(String(name.prefix(156)) + "-" + String(name.suffix(36)) + ".data")
    }
    init(store:Store,card:Card,source:ShowSource,index:Int,offlineItem:OfflineItem? = nil) {
        self.offlineItem = offlineItem
        self.store = store;self.card = card;self.source = source;self.index = index
        if ![0.5,0.75,1,1.25,1.5,1.75,2].contains(speed) {speed = 1}
        delay = store.lib.timing[card.key] ?? 0
        manualQuery = card.title
        player.volume = Float(volume)
        #if QA
        player.isMuted = true
        #endif
        player.automaticallyWaitsToMinimizeStalling = true
    }
    func start(at seconds:Double) {
        startPosition = max(0,seconds)
        position = startPosition
        if UserDefaults.standard.object(forKey:"showDM") as? Bool != false {autoDM()}
        loadTask = Task { [weak self] in
            guard let self else {return}
            do {
                let url:URL
                var opts:[String:Any] = [:]
                if let offlineItem {
                    guard let cached = store?.offline.localURL(offlineItem) else {
                        fail("离线文件不存在，请重新缓存。");return
                    }
                    url = cached
                } else if source.provider == biliName {
                    url = try await Bili.resolve(ep)
                    opts[AVURLAssetHTTPUserAgentKey] = Bili.userAgent
                    opts["AVURLAssetHTTPHeaderFieldsKey"] = ["Referer":Bili.referer]
                } else if let video = URL(string:ep.url),video.scheme == "https" || (source.local && video.isFileURL) {
                    if video.isFileURL && !FileManager.default.fileExists(atPath:video.path) {
                        fail("本地文件已移动或删除，请重新打开文件。");return
                    }
                    url = video
                } else {fail("没有可播放的地址，请换一个来源。");return}
                try Task.checkCancellation()
                let asset = AVURLAsset(url:url,options:opts)
                let item = AVPlayerItem(asset:asset)
                item.preferredForwardBufferDuration = 6
                if ["m3u8","movpkg"].contains(url.pathExtension.lowercased()) && UserDefaults.standard.object(forKey:"skipMarkedAds") as? Bool != false {
                    adMarkers.attach(item)
                }
                player.replaceCurrentItem(with:item)
                endToken = NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main) { [weak self] _ in
                    Task { @MainActor in self?.ended() }
                }
                lastMovement = Date()
                tick = Timer(timeInterval:0.25,repeats:true) { [weak self] _ in
                    Task { @MainActor in self?.sample() }
                }
                RunLoop.main.add(tick!,forMode:.common)
                if startPosition < 1 && playing {player.playImmediately(atRate:Float(speed))}
                if url.pathExtension.lowercased() == "m3u8" {
                    tiers = await VideoQuality.variants(in:asset)
                    if let previous = qualityLimit {
                        qualityLimit = tiers.first(where:{$0.id == previous.id})
                        qualityLimit?.apply(to:item)
                    }
                }
                try Task.checkCancellation()
                audioGroup = try? await asset.loadMediaSelectionGroup(for:.audible)
                subGroup = try? await asset.loadMediaSelectionGroup(for:.legible)
                try Task.checkCancellation()
                audioOptions = audioGroup?.options ?? []
                subtitleOptions = subGroup?.options ?? []
                if let g = audioGroup {
                    if let saved = store?.audioPreference[card.key],let option = audioOptions.first(where:{$0.displayName == saved}) {
                        selectTrack(option,audio:true)
                    } else {audioName = item.currentMediaSelection.selectedMediaOption(in:g)?.displayName ?? ""}
                }
                if externalIndex != nil {selectExternal(externalIndex);return}
                if let g = subGroup {subtitleName = item.currentMediaSelection.selectedMediaOption(in:g)?.displayName ?? ""}
            } catch {if !Task.isCancelled {fail(error.localizedDescription)}}
        }
    }
    func selectTrack(_ option:AVMediaSelectionOption?, audio:Bool) {
        if !audio {externalIndex = nil;subtitleName = ""}
        guard let group = audio ? audioGroup : subGroup else {return}
        player.currentItem?.select(option,in:group)
        if audio {
            audioName = option?.displayName ?? ""
            store?.audioPreference[card.key] = option?.displayName
        } else {subtitleName = option?.displayName ?? ""}
    }
    private func sample() {
        guard let item = player.currentItem,error.isEmpty else {return}
        if item.status == .failed {
            let code = (item.error as NSError?)?.code ?? 0
            fail("此视频无法载入（\(code)）。请切换线路，或打开系统支持的 MP4、MOV 文件。")
            return
        }
        if playing && Date().timeIntervalSince(lastMovement)>35 {fail("这条线路响应超时，请重试或切换来源。");return}
        guard item.status == .readyToPlay else {return}
        if item.duration.seconds.isFinite && duration != item.duration.seconds {duration = max(0,item.duration.seconds)}
        if !ready {
            ready = true
            if startPosition >= 1 {seek(startPosition);return}
            if playing {player.playImmediately(atRate:Float(speed))}
        }
        if item.presentationSize.height>0 {
            let label = "\(Int(item.presentationSize.height))P"
            if resolution != label {resolution = label}
        }
        guard !seekPending else {return}
        let t = item.currentTime().seconds
        guard t.isFinite && t>=0 else {return}
        if playing && player.timeControlStatus == .playing,
           let mark = adMarkers.update(item:item,seconds:t,duration:duration) {
            skipped = mark
            seek(mark.end,exact:true)
            undoTask?.cancel()
            undoTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds:6_000_000_000)
                if !Task.isCancelled {self?.skipped = nil}
            }
            return
        }
        let shift = adMarkers.offset(at:t)
        if adOffset != shift {adOffset = shift}
        let moving = abs(t-lastTime)>0.01
        if moving {lastMovement = Date();lastTime = t;position = t}
        let slow = playing && !moving && Date().timeIntervalSince(lastMovement)>0.5
        if waiting != slow {waiting = slow}
        if playing && player.rate == 0 && !finished && player.timeControlStatus == .paused {player.playImmediately(atRate:Float(speed))}
        if moving && t > 0.2 && (lastSave < 0 || abs(lastSave-t)>6) {remember()}
    }
    func undoSkip() {
        if let skipped {seek(skipped.start,exact:true); self.skipped = nil}
    }
    func seek(_ time:Double,exact:Bool = false) {
        guard ready,time.isFinite else {return}
        let t = min(max(0,time),duration>0 ? max(0,duration-0.05) : max(0,time))
        finished = false
        position = t
        lastMovement = Date()
        seekPending = true
        seekID &+= 1
        let request = seekID
        let tolerance = exact ? CMTime.zero : CMTime(seconds:0.3,preferredTimescale:600)
        player.seek(to:CMTime(seconds:t,preferredTimescale:600),toleranceBefore:tolerance,toleranceAfter:tolerance) { [weak self] success in
            Task { @MainActor in
                guard let self, self.player.currentItem != nil, request == self.seekID else {return}
                self.seekPending = false
                if success && self.playing {self.player.playImmediately(atRate:Float(self.speed))}
            }
        }
    }
    func toggle() {
        if finished {seek(0)}
        playing.toggle()
        lastMovement = Date()
        if playing {player.playImmediately(atRate:Float(speed))}
        else {player.pause();waiting = false;remember()}
    }
    func remember() {
        guard let store,store.playback === self,ready,position > 0.1,!seekPending else {return}
        lastSave = position
        var original = source.isOffline ? store.lib.history[card.key]?.local : (source.local ? source : nil)
        if source.isOffline,let entry = offlineItem,let id = entry.sourceID,id.hasPrefix("link:") {
            original = ShowSource(id:id,provider:entry.provider,title:card.title,image:"",year:"",category:"视频",
                                  remarks:"1 个视频",summary:"",episodes:[entry.episode])
        }
        let state = ProgressRecord(card:card,source:offlineItem?.sourceID ?? source.id,provider:offlineItem?.provider ?? source.provider,
                                   index:index,episode:offlineItem?.episode ?? ep,position:position,duration:duration,local:original)
        store.lib.history[card.key] = state
        if store.lib.entries[card.key]?.status == .wish {store.lib.entries[card.key]?.status = .watching}
        if store.lib.history.count > 250,let last = store.timeline.last { store.lib.history.removeValue(forKey:last.id) }
        store.save()
    }
    private func ended() {
        guard let store,store.playback === self else {return}
        finished = true;playing = false
        if duration>0 {position = duration}
        remember()
        if UserDefaults.standard.object(forKey:"autoNext") as? Bool != false && store.canPlayNext(self) {
            store.playNext(self)
        }
    }
    func fail(_ message:String) {
        error = message;waiting = false;playing = false;player.pause()
        tick?.invalidate();tick = nil
        if isOffline {store?.offline.checkAvailability();return}
        if let store,store.playback === self {store.invalidateHD(source,index)}
        if let store,store.playback === self,store.autoPick,!store.fallback.isEmpty {
            let next = store.fallback.removeFirst()
            store.toast("当前线路失败，已切换到"+next.source.provider)
            store.begin(next.source,next.index,at:position)
        }
    }
    func stop() {
        remember()
        loadTask?.cancel();dmTask?.cancel();undoTask?.cancel();adMarkers.detach()
        tick?.invalidate();tick = nil
        if let endToken {NotificationCenter.default.removeObserver(endToken)}
        endToken = nil
        player.pause()
        player.replaceCurrentItem(with:nil)
        store?.save()
    }
    func changeSource(_ new:ShowSource) {
        guard let store else {return}
        guard let i = new.index(matching:ep,fallback:index) else {store.toast("该线路没有对应集数");return}
        if new.episodes[i].locked {store.toast("此集需在原站授权，请选择其他线路");return}
        store.choose(new)
        store.play(new,i,at:position)
    }
    func autoDM() {
        guard !hasLoadedDM else {return}
        hasLoadedDM = true
        rebuild()
        if FileManager.default.fileExists(atPath:cachedURL.path) {readDM(cachedURL,copy:false);return}
        if let offlineItem,let store {
            let url = store.offline.commentsURL(offlineItem)
            guard FileManager.default.fileExists(atPath:url.path) else {dmMessage = "没有已保存的弹幕，可导入本地弹幕";return}
            dmBusy = true
            dmTask = Task {
                defer {if !Task.isCancelled {dmBusy = false}}
                let saved = await Task.detached(priority:.userInitiated) {
                    try? JSONDecoder().decode([Bullet].self,from:Data(contentsOf:url))
                }.value
                guard !Task.isCancelled else {return}
                remote = saved ?? []
                cachedName = "离线弹幕"
                dmMessage = "离线弹幕 · \(remote.count) 条"
                rebuild()
            }
            return
        }
        if source.local && store?.lib.chosenTracks[key] == nil {dmMessage = "可以搜索匹配或导入本地弹幕";return}
        guard UserDefaults.standard.object(forKey:"onlineDM") as? Bool != false else {dmMessage = "已关闭在线匹配";return}
        let counterpart = store?.choices.first(where:{$0.provider == biliName})
        var cid = store?.lib.chosenTracks[key] ?? ep.cid
        if cid == nil,let counterpart,let i = counterpart.index(matching:ep,fallback:index) {cid = counterpart.episodes[i].cid}
        if cid == nil && ep.number == nil && source.episodes.count > 1 {
            dmMessage = "特别篇或不同配音，请手动选择对应的弹幕";return
        }
        if let cid {loadDM(cid)}
        else {searchTracks(automatic:true)}
    }
    func searchTracks(automatic:Bool = false) {
        dmTask?.cancel()
        let q = manualQuery.trimmed
        guard !q.isEmpty else {dmBusy = false;return}
        dmBusy = true
        dmMessage = "正在匹配第 \(ep.number ?? index+1) 集…"
        dmTask = Task {
            do {
                let results = try await Danmu.tracks(title:q,episode:ep.number ?? index+1)
                try Task.checkCancellation()
                tracks = results
                dmBusy = false
                if automatic, let exact = results.first(where:{$0.matched}) {
                    loadDM(exact.cid)
                } else {dmMessage = results.isEmpty ? "没有匹配的弹幕，可导入 XML 或 JSON" : "请选择对应版本"}
            } catch {dmFailed(error)}
        }
    }
    func loadDM(_ cid:Int64,manual:Bool = false) {
        dmTask?.cancel();dmBusy = true;dmMessage = "正在载入弹幕…"
        dmTask = Task {
            do {
                let data = try await Danmu.bilibili(cid:cid)
                try Task.checkCancellation()
                if manual {
                    store?.lib.chosenTracks[key] = cid
                    try? FileManager.default.removeItem(at:cachedURL)
                    store?.save()
                }
                remote = data
                snapshotComments()
                activeCID = cid
                cachedName = "哔哩哔哩"
                dmMessage = "哔哩哔哩 · \(data.count) 条"
                dmBusy = false
                rebuild()
            } catch {dmFailed(error)}
        }
    }
    #if os(macOS)
    func pickDM() {
        let p = NSOpenPanel()
        p.title = "导入弹幕文件"
        p.allowedContentTypes = [.xml,.json]
        if p.runModal() == .OK,let url = p.url {readDM(url,copy:true)}
    }
    #endif
    func readDM(_ url:URL,copy:Bool) {
        dmTask?.cancel();dmBusy = true;dmMessage = "读取本地弹幕…"
        let dest = cachedURL
        dmTask = Task {
            do {
                let work = Task.detached(priority:.userInitiated) {() throws -> [Bullet] in
                    let access = url.startAccessingSecurityScopedResource()
                    defer {if access {url.stopAccessingSecurityScopedResource()}}
                    let file = try FileHandle(forReadingFrom:url)
                    defer {try? file.close()}
                    let data = try file.read(upToCount:32*1024*1024+1) ?? Data()
                    let parsed = try Danmu.parse(data)
                    if copy {
                        try FileManager.default.createDirectory(at:dest.deletingLastPathComponent(),withIntermediateDirectories:true)
                        try data.write(to:dest,options:.atomic)
                    }
                    return parsed
                }
                let result = try await work.value
                try Task.checkCancellation()
                remote = result
                cachedName = "本地弹幕"
                activeCID = nil
                dmMessage = "已导入 \(result.count) 条弹幕"
                dmBusy = false
                rebuild()
            } catch {dmFailed(error)}
        }
    }
    func resetDM() {
        dmTask?.cancel()
        dmBusy = false
        try? FileManager.default.removeItem(at:cachedURL)
        store?.lib.chosenTracks[key] = nil
        store?.save()
        activeCID = nil;remote = [];cachedName = "";hasLoadedDM = false
        autoDM()
    }
    private func dmFailed(_ error:Error) {
        guard !Task.isCancelled else {return}
        dmBusy = false;dmMessage = error.localizedDescription
    }
    func snapshotComments() {
        guard !isOffline,store?.playback === self else {return}
        store?.offline.storeComments(remote,for:key)
    }
    func send(_ text:String) {
        guard !text.trimmed.isEmpty else {return}
        store?.lib.notes[key,default:[]].append(NoteBullet(time:max(0,position-delay-adOffset+0.15),text:String(text.trimmed.prefix(80))))
        store?.save();rebuild()
    }
    private func rebuild() {
        var all = remote
        for (i,n) in (store?.lib.notes[key] ?? []).enumerated() {
            all.append(Bullet(id:-i-1,time:n.time,text:n.text,color:0xffb4d1,mode:5))
        }
        bullets = all.sorted{$0.time<$1.time}
        revision = UUID()
    }
}
