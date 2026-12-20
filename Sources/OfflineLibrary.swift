import AVFoundation
import Foundation
import Combine

enum OfflineStatus: String, Codable, Sendable {
    case queued, downloading, ready, failed
}

struct OfflineChoice: Codable, Sendable {
    let sourceID: String
    let provider: String
    let episode: Episode
    var height: Int?
    var url: URL? {
        guard provider != biliName, !sourceID.hasPrefix("bili:"), !episode.locked,
              let url = URL(string: episode.url), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              ["mp4","m4v","mov","m3u8"].contains(url.pathExtension.lowercased()) else { return nil }
        #if QA
        if url.scheme == "http" && host == "127.0.0.1" { return url }
        #endif
        return url.scheme == "https" ? url : nil
    }
}

struct OfflineItem: Identifiable, Codable, Sendable {
    var id = UUID()
    let key: String
    let card: Card
    var episode: Episode
    var routes: [OfflineChoice]
    var maximumHeight: Int?
    var provider = ""
    var quality = ""
    var bytes: Int64 = 0
    var duration: Double = 0
    var status = OfflineStatus.queued
    var progress = 0.0
    var message = ""
    var packageKey: String?
    var fileExtension: String?
    var sourceID: String? { routes.first(where: { $0.provider == provider })?.sourceID }
}

@MainActor final class OfflineLibrary: ObservableObject {
    @Published private(set) var items: [OfflineItem] = []
    private let folder: URL
    private var manifest: URL { folder.appendingPathComponent("episodes.json") }
    private var worker: Task<Void,Never>?
    private var active: UUID?
    // Batch jobs can share an in-flight, user-initiated quality probe. They
    // snapshot their own candidate URLs, so navigation cannot change episodes.
    typealias Ranking = @MainActor (OfflineItem) async -> [OfflineChoice]
    private var rankings: [UUID: Ranking] = [:]

    init(folder: URL = LibraryDisk.folder.appendingPathComponent("Offline",isDirectory:true)) {
        self.folder = folder
        // A force-quit can leave the just-validated direct file in staging.
        if let files = try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
            for file in files where file.lastPathComponent.hasPrefix(".partial-") &&
                ["mov","mp4","m4v"].contains(file.pathExtension) &&
                UUID(uuidString:String(file.deletingPathExtension().lastPathComponent.dropFirst(9))) != nil {
                try? FileManager.default.removeItem(at:file)
            }
        }
        guard let data = try? Data(contentsOf: manifest) else { return }
        do {
            let saved = try JSONDecoder().decode([OfflineItem].self, from: data)
            var seen = Set<String>()
            var ids = Set<UUID>()
            for var item in saved where seen.insert(item.key).inserted && ids.insert(item.id).inserted {
                if item.status == .queued || item.status == .downloading {
                    item.status = .failed
                    item.message = "上次缓存中断，可重新下载"
                    item.bytes = 0
                    item.progress = 0
                    try? removeFiles(item, keepComments: true)
                } else if item.status == .ready && localURL(item) == nil {
                    item.status = .failed
                    item.message = "缓存文件已失效，请重新下载"
                    item.bytes = 0
                    item.progress = 0
                }
                items.append(item)
            }
        } catch {
            try? data.write(to: folder.appendingPathComponent("episodes-\(UUID().uuidString).backup"))
        }
    }

    func item(for key: String) -> OfflineItem? { items.first { $0.key == key } }

    func checkAvailability() {
        var changed = false
        for i in items.indices where items[i].status == .ready && localURL(items[i]) == nil {
            items[i].status = .failed
            items[i].message = "缓存文件已失效，请重新下载"
            items[i].bytes = 0
            items[i].progress = 0
            changed = true
        }
        if changed {try? save()}
    }

    private func save() throws {
        var root = folder
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? root.setResourceValues(flags)
        try JSONEncoder().encode(items).write(to:manifest,options:.atomic)
    }

    private func path(for id:UUID, suffix:String) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension(suffix)
    }
    private func managedURL(_ item:OfflineItem) -> URL? {
        if let key = item.packageKey { return HLSOffline.location(for:key) }
        guard let ext = item.fileExtension, ["mp4","mov","m4v"].contains(ext) else { return nil }
        return path(for:item.id,suffix:ext)
    }
    func localURL(_ item:OfflineItem) -> URL? {
        guard item.status == .ready, let location = managedURL(item),
              FileManager.default.fileExists(atPath:location.path) else { return nil }
        return location
    }

    private func removeFiles(_ item:OfflineItem, keepComments:Bool = false) throws {
        let fm = FileManager.default
        if let url = managedURL(item), fm.fileExists(atPath:url.path) {
            try fm.removeItem(at:url)
        }
        if !keepComments { try? fm.removeItem(at:path(for:item.id,suffix:"comments")) }
    }

    func storeComments(_ comments:[Bullet], for key:String) {
        guard !comments.isEmpty, let item = item(for:key) else {return}
        let url = path(for:item.id,suffix:"comments")
        // Snapshot only an already loaded track. Notes live in the normal
        // library and are added back at playback time, never duplicated.
        if let data = try? JSONEncoder().encode(comments), data.count <= 32*1024*1024 {
            try? data.write(to:url,options:.atomic)
        }
    }
    func commentsURL(_ item:OfflineItem) -> URL {path(for:item.id,suffix:"comments")}

    @discardableResult
    func enqueue(_ batch:[OfflineItem], rank:Ranking? = nil) throws -> Int {
        var known = Set(items.map(\.key))
        let fresh = batch.filter { !$0.routes.isEmpty && known.insert($0.key).inserted }
        if fresh.isEmpty {return 0}
        items.append(contentsOf:fresh)
        do {try save()} catch {items.removeLast(fresh.count);throw error}
        if let rank {for item in fresh {rankings[item.id] = rank}}
        advance()
        return fresh.count
    }

    func retry(_ id:UUID) throws {
        guard let i = items.firstIndex(where:{$0.id == id && $0.status == .failed}) else {return}
        try removeFiles(items[i],keepComments:true)
        let old = items[i]
        items[i].status = .queued
        items[i].message = ""
        items[i].progress = 0
        items[i].bytes = 0
        items[i].fileExtension = nil
        items[i].packageKey = nil
        do {try save()} catch {items[i] = old;throw error}
        advance()
    }

    func remove(_ id:UUID) throws {
        guard let i = items.firstIndex(where:{$0.id == id}) else {return}
        let previous = items[i]
        if active == id { worker?.cancel() }
        rankings[id] = nil
        if active == id {
            // The transfer owns pending files until it acknowledges cancellation.
            try? FileManager.default.removeItem(at:commentsURL(previous))
        } else {try removeFiles(previous)}
        items.remove(at:i)
        try save()
    }

    private func advance() {
        guard worker == nil, let next = items.first(where:{$0.status == .queued}) else {return}
        active = next.id
        worker = Task { [weak self] in
            guard let self else {return}
            defer {
                self.rankings[next.id] = nil
                self.active = nil
                self.worker = nil
                self.advance()
            }
            guard !Task.isCancelled else {return}
            let routes: [OfflineChoice]
            if let rank = rankings[next.id] {routes = await rank(next)}
            else {routes = next.routes}
            var failure = "当前来源不支持离线缓存"
            for route in routes {
                guard !Task.isCancelled, let i = index(next.id) else {return}
                var record = items[i]
                guard let url = route.url else {continue}
                record.status = .downloading
                record.message = ""
                record.progress = 0
                record.bytes = 0
                record.provider = route.provider
                record.episode = route.episode
                record.quality = (record.maximumHeight ?? route.height).map{"\($0)P"} ?? ""
                record.routes = [route] + routes.filter{$0.sourceID != route.sourceID}
                record.packageKey = nil
                record.fileExtension = url.pathExtension.lowercased() == "m3u8" ? nil : url.pathExtension.lowercased()
                items[i] = record
                do {
                    try save()
                    try await download(record, url:url)
                    return
                } catch {
                    if Task.isCancelled {return}
                    failure = error.localizedDescription
                    if let j = index(next.id) {try? removeFiles(items[j],keepComments:true)}
                }
            }
            if let i = index(next.id) {
                items[i].status = .failed
                items[i].message = failure
                items[i].progress = 0
                items[i].bytes = 0
                try? save()
            }
        }
    }
    private func index(_ id:UUID) -> Int? {items.firstIndex(where:{$0.id == id})}

    private func download(_ record:OfflineItem,url:URL) async throws {
        let id = record.id
        var lastUpdate = Date.distantPast
        let report: @MainActor (Double, Int64) -> Void = { [weak self] value,total in
            guard let self, self.active == id, let i = self.index(id),
                  self.items[i].status == .downloading,
                  value >= 1 || Date().timeIntervalSince(lastUpdate) >= 0.20 else {return}
            lastUpdate = Date()
            self.items[i].progress = value.isFinite ? max(0,min(0.999,value)) : 0
            self.items[i].bytes = max(0,total)
        }
        let output:URL
        if let ext = record.fileExtension {
            output = path(for:id,suffix:ext)
            try await FileOffline.download(request:URLRequest(url:url),destination:output,progress:report)
        } else {
            output = try await HLSOffline.download(url:url,title:record.card.title+" · "+record.episode.name,
                maximumHeight:record.maximumHeight,preparing:{ [weak self] key in
                    // Store the system destination before downloading. A forced
                    // restart must be able to clean up the unfinished package.
                    guard let self,let i = self.index(id),self.active == id else {return}
                    self.items[i].packageKey = key
                    try? self.save()
                },progress:report)
        }
        var saved = false
        defer {if !saved {try? FileManager.default.removeItem(at:output)}}
        try Task.checkCancellation()
        guard let i = index(id) else {throw CancellationError()}
        if record.fileExtension == nil {
            guard let key = HLSOffline.key(for:output) else {throw OfflineFailure("无法保存系统提供的离线地址")}
            items[i].packageKey = key
            try save()
        }
        let asset = AVURLAsset(url:output)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else {throw OfflineFailure("视频时长无效，未保存缓存")}
        let track = try? await asset.loadTracks(withMediaType:.video).first
        var size = try? await track?.load(.naturalSize)
        // HLS packages often expose no AVAssetTrack until AVPlayer prepares
        // the local variant. Read the presentation size without starting audio.
        if record.fileExtension == nil && (size?.height ?? 0) <= 0 {
            let item = AVPlayerItem(asset:asset)
            let inspector = AVPlayer(playerItem:item)
            inspector.isMuted = true
            inspector.allowsExternalPlayback = false
            defer {inspector.replaceCurrentItem(with:nil)}
            for _ in 0..<35 {
                if item.presentationSize.height > 0 {size = item.presentationSize;break}
                if item.status == .failed {throw OfflineFailure("离线视频无法解码")}
                try await Task.sleep(nanoseconds:50_000_000)
            }
        }
        let bytes = try await Task.detached(priority:.utility) {try Self.fileSize(output)}.value
        try Task.checkCancellation()
        guard let current = index(id),bytes > 0 else {throw OfflineFailure("缓存文件为空")}
        var completed = items[current]
        if let size,size.height.isFinite,size.height > 0,size.height < 32768 {
            completed.quality = "\(Int(size.height.rounded()))P"
        }
        completed.status = .ready
        completed.bytes = bytes
        completed.duration = duration
        completed.progress = 1
        completed.message = ""
        items[current] = completed
        try save()
        saved = true
    }

    nonisolated private static func fileSize(_ url:URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys:[.isDirectoryKey,.fileSizeKey])
        if values.isDirectory != true {return Int64(values.fileSize ?? 0)}
        let keys:[URLResourceKey] = [.fileSizeKey,.isRegularFileKey]
        guard let files = FileManager.default.enumerator(at:url,includingPropertiesForKeys:keys) else {return 0}
        var total:Int64 = 0
        for case let file as URL in files {
            let info = try file.resourceValues(forKeys:Set(keys))
            if info.isRegularFile == true {total += Int64(info.fileSize ?? 0)}
        }
        return total
    }
}

struct OfflineFailure: LocalizedError {
    let detail:String
    init(_ detail:String) {self.detail = detail}
    var errorDescription:String? {detail}
}
