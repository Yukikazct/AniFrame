import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct VideoQuality:Identifiable {
    let id:String
    let label:String
    var size:CGSize = .zero
    var peak:Double = 0
    var candidate:StreamCandidate?

    static func variants(in asset:AVURLAsset) async -> [VideoQuality] {
        guard let variants = try? await asset.load(.variants) else {return []}
        var tiers:[Int:VideoQuality] = [:]
        for variant in variants {
            guard let size = variant.videoAttributes?.presentationSize,
                  size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height >= 32, size.height < 32768 else {continue}
            let height = Int(size.height.rounded())
            let peak = variant.peakBitRate ?? 0
            if let previous = tiers[height],previous.peak >= peak {continue}
            tiers[height] = VideoQuality(id:"hls:\(height)", label:"\(height)P · 自适应上限", size:size, peak:peak)
        }
        return tiers.values.sorted{$0.size.height > $1.size.height}
    }

    func apply(to item:AVPlayerItem) {
        item.preferredMaximumResolution = size
        item.preferredPeakBitRate = peak.isFinite && peak > 0 ? peak : 0
    }
}

@MainActor extension Playback {
    var qualityID:String {
        if let limit = qualityLimit {return limit.id}
        if let store,!store.autoPick,!source.local {return "line:"+source.id}
        return "auto"
    }
    var qualityOptions:[VideoQuality] {
        var choices = [VideoQuality(id:"auto",label:source.local ? "自动" : "自动 · 优先高清")]
        if tiers.count > 1 {choices.append(contentsOf:tiers)}
        guard let store,!source.local else {return choices}
        for (option,check) in store.qualityOptions(source,index) {
            let line = option.source
            let current = line.id == source.id
            let height = current && !resolution.isEmpty ? resolution :
                (check?.success == true ? "\(check?.height ?? 0)P" : "")
            guard !height.isEmpty || current else {continue}
            let measured = current || height.isEmpty ? height : "约 "+height
            let label = [measured,line.provider].filter{!$0.isEmpty}.joined(separator:" · ")
            choices.append(VideoQuality(id:"line:"+line.id,label:label,candidate:option))
        }
        return choices
    }
    func selectQuality(_ q:VideoQuality) {
        guard let store,store.playback === self else {return}
        if q.id == "auto" {
            qualityLimit = nil
            if let item = player.currentItem {q.apply(to:item)}
            if !store.autoPick && !source.local {
                store.autoPick = true
                store.play(source,index,at:position)
            }
        } else if let line = q.candidate {
            qualityLimit = nil
            if line.source.id == source.id {
                store.choose(source)
                if let item = player.currentItem {q.apply(to:item)}
            } else {changeSource(line.source)}
        } else if let item = player.currentItem,let tier = tiers.first(where:{$0.id == q.id}) {
            qualityLimit = tier
            tier.apply(to:item)
        }
    }
    func inheritSettings(from old:Playback) {
        subtitleTracks = old.subtitleTracks
        externalIndex = old.externalIndex
        subtitleDelay = old.subtitleDelay
        if old.error.isEmpty {playing = old.playing}
    }
    var externalText:String {
        guard let i = externalIndex,subtitleTracks.indices.contains(i) else {return ""}
        return subtitleTracks[i].text(at:position - subtitleDelay - adOffset)
    }
    func selectExternal(_ index:Int?) {
        guard index.map({subtitleTracks.indices.contains($0)}) ?? true else {return}
        if let subGroup {player.currentItem?.select(nil,in:subGroup)}
        subtitleName = ""
        externalIndex = index
    }
    func importSubtitle(_ url:URL) {
        Task {
            do {
                let track = try await Task.detached(priority:.userInitiated) {
                    try SubtitleTrack.load(from:url)
                }.value
                guard let store,store.playback === self else {return}
                if let i = subtitleTracks.firstIndex(where:{$0.name == track.name}) {
                    subtitleTracks[i] = track
                    selectExternal(i)
                } else {
                    guard subtitleTracks.count < 12 else {store.toast("每集最多导入 12 个字幕文件");return}
                    subtitleTracks.append(track)
                    selectExternal(subtitleTracks.count-1)
                }
                subtitleDelay = 0
                store.toast("已载入 \(track.name) · \(track.count) 条字幕")
            } catch {
                if store?.playback === self {store?.toast(error.localizedDescription)}
            }
        }
    }
    #if os(macOS)
    func pickSubtitle() {
        let panel = NSOpenPanel()
        panel.title = "导入外挂字幕"
        panel.allowedContentTypes = ["srt","vtt","ass","ssa"].compactMap{UTType(filenameExtension:$0)}
        if panel.runModal() == .OK,let url = panel.url {importSubtitle(url)}
    }
    #endif
}
