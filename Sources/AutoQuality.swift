import SwiftUI

extension Store {
    func hasAlternate(_ idx:Int,_ ep:Episode)->Bool {
        choices.contains { src in
            guard let i = src.index(matching:ep,fallback:idx) else {return false}
            return !src.episodes[i].locked
        }
    }
    func cancelHD() {
        qualityTask?.cancel()
        qualityTask = nil
        checking = false
    }
    func manualPlay(_ candidate:StreamCandidate) {
        cancelHD()
        choose(candidate.source)
        play(candidate.source,candidate.index)
    }
    func findHD(_ original:ShowSource,_ idx:Int,at seconds:Double?) {
        cancelHD()
        if let playback,playback.playing {playback.toggle()}
        fallback = []
        candidates = []
        checks = [:]
        checking = true
        let episode = original.episodes[idx]
        checkingTitle = "\(original.title) · " + (episode.number.map{"第 \($0) 集"} ?? episode.name)
        qualityTask = Task {
            let start = Date()
            while busy && Date().timeIntervalSince(start) < 5.5 {
                try? await Task.sleep(nanoseconds:100_000_000)
                if Task.isCancelled {return}
            }
            guard !Task.isCancelled else {return}
            candidates = choices.compactMap { source in
                guard let i = source.index(matching:episode,fallback:idx),!source.episodes[i].locked else {return nil}
                return StreamCandidate(source:source,index:i)
            }
            guard let first = candidates.first else {
                checking = false;toast("当前没有免费开放的线路，请手动选择来源");return
            }
            if candidates.count == 1 {
                checking = false
                begin(first.source,first.index,at:seconds)
                return
            }
            let key = candidates.map{$0.source.episodes[$0.index].url}.sorted().joined(separator:"|")
            let ranked:[StreamCheck]
            if let hit = qualityCache[key], Date().timeIntervalSince(hit.0) < 180 {
                ranked = hit.1
                for r in ranked {checks[r.sourceID] = r}
            } else {
                ranked = await QualityPicker.ranked(candidates) { [weak self] check in self?.checks[check.sourceID] = check }
                guard !Task.isCancelled else {return}
                if !ranked.isEmpty && ranked.count == candidates.count {
                    qualityCache = qualityCache.filter{Date().timeIntervalSince($0.value.0) < 180}
                    qualityCache[key] = (Date(),ranked)
                }
            }
            checking = false
            var winners = ranked.compactMap { r in candidates.first(where:{$0.source.id == r.sourceID}) }
            if winners.isEmpty {
                toast("试播未完成，将直接尝试线路，可随时手动切换")
                winners = candidates
            }
            guard let best = winners.first else {return}
            fallback = Array(winners.dropFirst())
            begin(best.source,best.index,at:seconds)
        }
    }
}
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
