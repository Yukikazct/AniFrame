import AVFoundation
import Foundation

enum OfflineChecks {
    private struct Failure:LocalizedError {
        let errorDescription:String?
        init(_ message:String) {errorDescription = message}
    }
    @MainActor static func run(root:URL, directory:URL) async throws {
        let cache = OfflineLibrary(folder:directory)
        let app = Store(offline:cache)
        app.lib = Library()
        let eps = (1...3).map {n in
            Episode(id:"fixture-\(n)",name:"第\(n)集",url:root.appendingPathComponent("sample\(n).mp4").absoluteString)
        }
        let source = ShowSource(id:"web:offline",provider:"本地测试服务",title:"本地缓存测试",image:"",year:"",category:"测试",remarks:"",summary:"",episodes:eps)
        let restricted = ShowSource(id:"bili:ss1234",provider:biliName,title:source.title,image:"",year:"",category:"番剧",remarks:"",summary:"",episodes:eps)
        app.groups = [Group(card:source.card,sources:[restricted,source])]
        app.target = source.card
        app.autoPick = false
        guard !app.canCache(restricted,0),app.canCache(source,0),!app.canCache(source,5) else {
            throw Failure("错误的缓存资格")
        }
        app.autoPick = true
        app.cacheEpisodes(restricted,indices:[0,0,1,2])
        guard cache.items.count == 3 else {throw Failure("选集缓存去重错误")}
        try cache.remove(cache.items[1].id)
        for _ in 0..<200 where cache.items.contains(where:{$0.status == .downloading || $0.status == .queued}) {
            try await Task.sleep(nanoseconds:50_000_000)
        }
        guard cache.items.count == 2,cache.items.allSatisfy({$0.status == .ready && $0.bytes > 0 && $0.quality == "180P"}) else {
            throw Failure("缓存队列未正确完成")
        }
        let first = cache.items[0]
        cache.storeComments([Bullet(id:1,time:0.2,text:"测试弹幕",color:0xffffff,mode:1)],for:first.key)
        let restored = OfflineLibrary(folder:directory)
        guard restored.items.count == 2,let local = restored.localURL(first) else {throw Failure("重启后缓存丢失")}
        let store = Store(offline:restored)
        store.lib = Library()
        store.playCached(first)
        guard let player = store.playback,player.isOffline,!store.canPlayNext(player) else {
            throw Failure("离线分集丢失或跳过了未缓存集")
        }
        for _ in 0..<70 where !player.ready || player.bullets.isEmpty {
            try await Task.sleep(nanoseconds:50_000_000)
        }
        guard player.ready, (player.player.currentItem?.asset as? AVURLAsset)?.url.isFileURL == true,
              player.bullets.first?.text == "测试弹幕" else {throw Failure("离线视频和弹幕回放失败")}
        store.stop()
        try restored.remove(first.id)
        guard !FileManager.default.fileExists(atPath:local.path),!FileManager.default.fileExists(atPath:restored.commentsURL(first).path) else {
            throw Failure("删除缓存未释放空间")
        }
        let remaining = restored.items[0]
        guard let url = restored.localURL(remaining) else {throw Failure("误删其他分集")}
        try FileManager.default.removeItem(at:url)
        restored.checkAvailability()
        guard restored.items[0].status == .failed else {throw Failure("文件缺失时仍显示已缓存")}
        try restored.retry(remaining.id)
        for _ in 0..<100 where restored.items[0].status != .ready {try await Task.sleep(nanoseconds:50_000_000)}
        guard restored.items[0].status == .ready else {throw Failure("重试未恢复缓存")}
        try restored.remove(remaining.id)
        guard OfflineLibrary(folder:directory).items.isEmpty else {throw Failure("删除后索引仍有记录")}
    }
}
