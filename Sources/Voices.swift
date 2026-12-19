import Foundation

extension Card {
    // Only remove explicit trailing dub labels. Keep the season, subtitle,
    // movie/OVA designation and any text which happens to mention a language.
    var voiceVersion:(base:String, name:String) {
        let value = title.trimmed
        let tags = [
            ("普通话配音","普通话"), ("中文配音","普通话"), ("国语配音","普通话"),
            ("汉语配音","普通话"), ("普通话","普通话"), ("国语","普通话"), ("中配","普通话"),
            ("粤语配音","粤语"), ("粤语","粤语"), ("粤配","粤语"),
            ("日语配音","日语"), ("日语","日语"), ("日配","日语"),
            ("英语配音","英语"), ("英语","英语"), ("英配","英语"), ("原声","原声")
        ]
        for (tag,label) in tags {
            for ending in ["版",""] {
                let suffix = tag+ending
                let bare = value.trimmingCharacters(in:CharacterSet(charactersIn:"】]）)"))
                guard bare.hasSuffix(suffix) else {continue}
                let base = String(bare.dropLast(suffix.count))
                    .trimmingCharacters(in:CharacterSet(charactersIn:" 【[（(·-　"))
                if !base.isEmpty {return (base,label)}
            }
        }
        return (value,"原版")
    }
    var voice:String {voiceVersion.name}
    func isVoiceVersion(of other:Card) -> Bool {
        let a = voiceVersion, b = other.voiceVersion
        guard a.name != b.name, a.base.key == b.base.key else {return false}
        // An official dub may be released several years after the original.
        // Prefer the platform's explicit links once title and season agree.
        if let sid,other.relatedSeasons?.contains(sid) == true {return true}
        if let sid = other.sid,relatedSeasons?.contains(sid) == true {return true}
        if let x = Int(year),let y = Int(other.year),x > 1900,y > 1900,abs(x-y)>1 {return false}
        return true
    }
}

@MainActor extension Store {
    var voices:[Card] {
        guard let card else {return []}
        if selected?.local == true || selected?.category == "公开视频" {return [card]}
        var names:Set<String> = [card.voice]
        return [card]+groups.map(\.card).filter {
            $0.key != card.key && $0.isVoiceVersion(of:card) && names.insert($0.voice).inserted
        }
    }
    func resetVoices() {
        voiceTask?.cancel()
        voiceTask = nil
        voiceBusy = false
        voiceQuery = ""
    }
    func fetchVoices() {
        guard let current = card, useBili, !voiceBusy, selected?.local == false,
              selected?.category != "公开视频", !busy, voices.count < 2 else {return}
        let q = current.voiceVersion.base
        guard !q.isEmpty, !q.contains("://"), voiceQuery != q else {return}
        voiceBusy = true
        voiceQuery = q
        voiceTask = Task {
            defer {if !Task.isCancelled {voiceBusy = false}}
            do {
                let more = try await Bili.search(q)
                guard !Task.isCancelled, useBili, card?.key == current.key,
                      let i = responses.firstIndex(where:{$0.id == biliName}) else {return}
                var existing = Set(responses[i].shows.map(\.id))
                let alternatives = more.filter{$0.card.isVoiceVersion(of:current) && existing.insert($0.id).inserted}
                if !alternatives.isEmpty {
                    responses[i].shows += alternatives
                    responses[i].error = nil
                    combine()
                }
            } catch {
                if !Task.isCancelled {voiceQuery = "";toast("配音版本查询失败，请稍后重试")}
            }
        }
    }
    func switchVoice(_ other:Card) {
        guard !checking,let current = card,other.isVoiceVersion(of:current),
              let group = groups.first(where:{$0.id == other.key}) else {return}
        let old = playback
        var next:StreamCandidate?
        if let old {
            for src in group.sources {
                guard let i = src.index(matching:old.ep,fallback:old.index), !src.episodes[i].locked else {continue}
                next = StreamCandidate(source:src,index:i)
                break
            }
            guard next != nil else {toast("这个配音的对应集数暂未开放，已保留当前播放");return}
        }
        cancelHD()
        target = group.card
        chosen = ""
        autoPick = true
        if let old,let next {
            // Reuse the other version's own ranking. Switch atomically, so
            // cancelling a probe cannot strand the UI on the wrong version.
            let ranked = qualityOptions(next.source,next.index)
            let best = ranked.first?.candidate ?? next
            candidates = ranked.map(\.candidate)
            checks = Dictionary(uniqueKeysWithValues:ranked.compactMap(\.check).map{($0.sourceID,$0)})
            fallback = Array(candidates.dropFirst())
            begin(best.source,best.index,at:old.position)
        }
    }
}
