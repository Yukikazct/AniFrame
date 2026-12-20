import Foundation

extension ShowSource {
    var isOffline:Bool {id.hasPrefix("offline:")}
}

@MainActor extension Store {
    private func cacheRoutes(_ source:ShowSource, _ index:Int, automatic:Bool) -> [OfflineChoice] {
        guard source.episodes.indices.contains(index),!source.isOffline else {return []}
        let options: [QualityCache.Option]
        if automatic && !source.local {options = qualityOptions(source,index)}
        else {options = [(StreamCandidate(source:source,index:index),checks[source.id])]}
        return options.compactMap { candidate, check in
            let src = candidate.source
            let option = OfflineChoice(sourceID:src.id,provider:src.provider,episode:src.episodes[candidate.index],
                                       height:check?.success == true ? check?.height : nil)
            return option.url == nil ? nil : option
        }
    }
    func canCache(_ source:ShowSource,_ index:Int) -> Bool {
        !cacheRoutes(source,index,automatic:autoPick).isEmpty
    }
    func cache(_ p:Playback) {
        guard playback === p,!p.isOffline else {return}
        let routes = cacheRoutes(p.source,p.index,automatic:false)
        guard !routes.isEmpty else {toast("当前线路不提供可缓存的视频，请选择支持离线保存的来源");return}
        let entry = OfflineItem(key:p.key,card:p.card,episode:p.ep,routes:routes,
                                maximumHeight:p.qualityLimit.map{Int($0.size.height)},provider:p.source.provider,
                                quality:p.resolution)
        addToCache([entry])
        p.snapshotComments()
    }
    func cacheEpisodes(_ source:ShowSource, indices:[Int]) {
        guard let card,choices.contains(where:{$0.id == source.id}) else {return}
        let batch:[OfflineItem] = Set(indices).sorted().compactMap { i in
            let routes = cacheRoutes(source,i,automatic:autoPick)
            guard let first = routes.first else {return nil}
            return OfflineItem(key:episodeKey(source,i),card:card,episode:first.episode,
                               routes:routes,provider:first.provider)
        }
        guard !batch.isEmpty else {toast("所选集数没有可缓存的线路");return}
        if autoPick,let pending = qualityPreload {
            // Wait for probes that were already running at selection time.
            // Never probe every episode or rebuild the catalog during a batch.
            let snapshot = choices
            addToCache(batch) { [weak self] item in
                await pending.value
                guard let self else {return item.routes}
                let cache = self.qualityCache
                let list = item.routes.compactMap { route -> StreamCandidate? in
                    guard let src = snapshot.first(where:{$0.id == route.sourceID}),
                          let i = src.episodes.firstIndex(where:{$0.id == route.episode.id}) else {return nil}
                    return StreamCandidate(source:src,index:i)
                }
                return cache.ranked(list,group:item.card.key).compactMap { candidate,check in
                    guard var route = item.routes.first(where:{$0.sourceID == candidate.source.id}) else {return nil}
                    if let check,check.success {route.height = check.height}
                    return route
                }
            }
        } else {addToCache(batch)}
    }
    private func addToCache(_ batch:[OfflineItem],rank:OfflineLibrary.Ranking? = nil) {
        do {
            let count = try offline.enqueue(batch,rank:rank)
            toast(count == 0 ? "已经在缓存列表中" : "已加入离线缓存 · \(count) 集")
        } catch {toast("无法保存缓存任务，请检查剩余空间")}
    }
    func retryCache(_ item:OfflineItem) {
        do {try offline.retry(item.id)}
        catch {toast("无法重新缓存，请检查剩余空间或重新选择线路")}
    }
    func removeCache(_ item:OfflineItem) {
        if playback?.offlineItem?.id == item.id {toast("请先退出这集的离线播放");return}
        do {try offline.remove(item.id)}
        catch {toast("无法清理该缓存，请稍后重试")}
    }

    func playCached(_ item:OfflineItem) {
        guard let actual = offline.item(for:item.key),actual.id == item.id,offline.localURL(actual) != nil else {
            offline.checkAvailability()
            toast("视频缓存已失效，请重新缓存")
            return
        }
        let episodes = offline.items.filter { row in
            row.card.key == actual.card.key && row.status == .ready && offline.localURL(row) != nil
        }.sorted { a,b in
            if let x = a.episode.number,let y = b.episode.number,x != y {return x < y}
            return a.episode.name.localizedStandardCompare(b.episode.name) == .orderedAscending
        }.map { row in
            // Do not put absolute paths to the app's temporary data container in history.
            Episode(id:row.key,name:row.episode.name,url:"",cid:row.episode.cid)
        }
        guard let i = episodes.firstIndex(where:{$0.id == actual.key}) else {return}
        let src = ShowSource(id:"offline:"+actual.card.key,provider:"离线缓存",title:actual.card.title,
                             image:actual.card.cover,year:actual.card.year,category:"缓存",remarks:"",summary:"",
                             episodes:episodes)
        startCached(actual,source:src,index:i,at:nil)
    }
    func startCached(_ item:OfflineItem,source:ShowSource,index:Int,at position:Double?) {
        cancelHD()
        fallback = []
        let record = lib.history[item.card.key]
        let resume = record.map{ $0.episode.id == item.episode.id ||
            (item.episode.number != nil && $0.episode.number == item.episode.number) ? $0.resume : 0 } ?? 0
        playback?.stop()
        let p = Playback(store:self,card:item.card,source:source,index:index,offlineItem:item)
        playback = p
        p.start(at:position ?? resume)
    }
}
