import SwiftUI

extension Store {
    func hasAlternate(_ idx:Int,_ ep:Episode)->Bool {
        choices.contains { src in
            guard let i = src.index(matching:ep,fallback:idx) else {return false}
            return !src.episodes[i].locked
        }
    }

    func qualityOptions(_ source: ShowSource, _ index: Int) -> [QualityCache.Option] {
        guard let card else { return [] }
        let list = QualityCache.candidates(choices, for: source, index: index)
        return qualityCache.ranked(list, group: card.key)
    }

    func invalidateHD(_ source: ShowSource, _ index: Int) {
        guard !source.local, let card, source.episodes.indices.contains(index) else { return }
        cancelHD()
        qualityCache.failed(StreamCandidate(source: source, index: index), group: card.key)
        checks[source.id] = nil
    }

    func cancelHD() {
        qualityTask?.cancel()
        qualityTask = nil
        qualityPreload?.cancel()
        qualityPreload = nil
        if let old = qualityPaused, old === playback, old.error.isEmpty, !old.playing { old.toggle() }
        qualityPaused = nil
        qualityResume = nil
        if checking { checking = false }
    }

    func manualPlay(_ candidate: StreamCandidate) {
        let position = qualityResume
        cancelHD()
        choose(candidate.source)
        play(candidate.source, candidate.index, at: position)
    }

    private func defaultProbe() -> StreamCandidate? {
        guard let source = selected, !source.local, !source.episodes.isEmpty else { return nil }
        if let record = preferred {
            if record.fraction >= 0.98,
               let next = nextEpisode(source, after: record.episode, index: record.index) { return next }
            for option in [source] + choices.filter({ $0.id != source.id }) {
                if let i = option.index(matching: record.episode, fallback: record.index) {
                    return StreamCandidate(source: option, index: i)
                }
            }
        }
        return StreamCandidate(source: source, index: source.episodes.firstIndex(where: { $0.number == 1 }) ?? 0)
    }

    // Probe just one representative episode per route. Do not start more players
    // when the user opens a later episode while this task is still running.
    func preloadHD() {
        guard page == .detail, playback == nil, autoPick, !checking, qualityPreload == nil else { return }
        qualityPreload = Task {
            defer { if !Task.isCancelled { qualityPreload = nil } }
            guard !Task.isCancelled, !busy, choices.count > 1, let sample = defaultProbe(), let card else { return }
            let list = QualityCache.samples(choices, preferred: sample)
            let options = qualityCache.ranked(list, group: card.key)
            if !checking { showOptions(options) }
            guard options.count > 1 else { return }
            let missing = options.filter { $0.check == nil }.map(\.candidate)
            guard !missing.isEmpty else { return }
            await measure(missing, group: card.key)
        }
    }

    private func showOptions(_ options: [QualityCache.Option]) {
        candidates = options.map(\.candidate)
        checks = Dictionary(uniqueKeysWithValues: options.compactMap(\.check).map { ($0.sourceID, $0) })
    }

    private func measure(_ list: [StreamCandidate], group: String) async {
        guard !list.isEmpty, !Task.isCancelled else { return }
        var results: [String: StreamCheck] = [:]
        _ = await QualityPicker.ranked(list) { [weak self] result in
            guard !Task.isCancelled, let self, self.card?.key == group else { return }
            results[result.sourceID] = result
            self.checks[result.sourceID] = result
        }
        // Publish the ranking atomically. A partial result must never outrank
        // another route that is still being measured.
        guard !Task.isCancelled, card?.key == group else { return }
        qualityCache.store(results, for: list, group: group)
    }

    func recheckHD(_ source: ShowSource, _ index: Int, at seconds: Double?) {
        guard !source.local, source.episodes.indices.contains(index) else { return }
        autoPick = true
        findHD(source, index, at: seconds, force: true)
    }

    func findHD(_ original: ShowSource, _ idx: Int, at seconds: Double?, force: Bool = false) {
        guard let group = card?.key, original.episodes.indices.contains(idx) else { return }
        if checking || force { cancelHD() }
        let episode = original.episodes[idx]
        let options = qualityOptions(original, idx)
        let measured = options.first?.check?.success == true
        if !force, !options.isEmpty, measured || (!busy && (options.count == 1 || options.allSatisfy({ $0.check != nil }))) {
            startRanked(options, at: seconds)
            return
        }
        if let old = playback, old.playing {
            qualityPaused = old
            old.toggle()
        }
        qualityResume = seconds
        checkingTitle = "\(original.title) · " + (episode.number.map { "第 \($0) 集" } ?? episode.name)
        checking = true
        showOptions(options)
        qualityTask = Task {
            let start = Date()
            while busy && Date().timeIntervalSince(start) < 5.5 {
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
            guard !Task.isCancelled else { return }
            if let preload = qualityPreload { await preload.value }
            guard !Task.isCancelled else { return }
            guard card?.key == group else { cancelHD(); return }
            let available = qualityOptions(original, idx)
            guard !available.isEmpty else {
                cancelHD()
                toast("当前没有免费开放的线路，请手动选择来源")
                return
            }
            showOptions(available)
            if force { checks = [:] }
            if force || (available.count > 1 && available.first?.check?.success != true) {
                let missing = available.filter { force || $0.check == nil }.map(\.candidate)
                await measure(missing, group: group)
            }
            guard !Task.isCancelled else { return }
            guard card?.key == group else { cancelHD(); return }
            startRanked(qualityOptions(original, idx), at: seconds)
        }
    }

    private func startRanked(_ options: [QualityCache.Option], at seconds: Double?) {
        guard let first = options.first else { cancelHD(); return }
        showOptions(options)
        if first.check?.success == false {
            toast("试播未完成，将直接尝试线路，可随时手动切换")
        }
        fallback = options.dropFirst().map(\.candidate)
        if let old = qualityPaused, old === playback { old.playing = true }
        qualityPaused = nil
        qualityResume = nil
        qualityTask = nil
        checking = false
        begin(first.candidate.source, first.candidate.index, at: seconds)
    }
}

#if os(macOS)
struct QualityDialog:View {
    @EnvironmentObject var app:Store
    var body:some View {
        ZStack {
            Color.black.opacity(0.42).ignoresSafeArea().onTapGesture{}
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在优选最高画质").label(17,.semibold)
                    Spacer()
                    IconTap(icon:"xmark",help:"取消试播"){app.cancelHD()}
                }
                Text(app.checkingTitle).label(13,.regular,.sub).lineLimit(1)
                if app.candidates.isEmpty {
                    Text("正在收集可用的播放来源…").label(13,.medium,.sub).padding(.vertical,15)
                } else {
                    ScrollView {
                      VStack(spacing:10) {
                       ForEach(app.candidates,id:\.source.id) {c in
                        let q = app.checks[c.source.id]
                        HStack {
                            Text(c.source.provider).label(14,.medium).frame(width:92,alignment:.leading)
                            if let q {
                                if q.success {Text("\(String(q.height))P").label(14,.bold,.sky)}
                                else {Text("未出画面").label(12,.medium,.sub)}
                            } else {Text("试播中…").label(12,.regular,.sub)}
                            Spacer()
                            Button("直接播放"){app.manualPlay(c)}.buttonStyle(.plain).label(12,.semibold,.roseText)
                        }.padding(.horizontal,13).frame(height:41).tile()
                       }
                      }
                    }.frame(height:min(300,CGFloat(app.candidates.count*51-10)))
                }
                Text("按实际画面分辨率选择，同分辨率优先高码率。").label(12,.regular,.sub)
            }.padding(26).frame(width:395).tile(.surface,18).shadow(color:.black.opacity(0.13),radius:25,y:12)
        }
    }
}
#endif
