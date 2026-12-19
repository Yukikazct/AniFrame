import AVFoundation
import Foundation

enum MediaChecks {
    private struct Failure: LocalizedError {
        let errorDescription:String?
        init(_ message:String) {errorDescription = message}
    }
    @MainActor static func run() throws -> String {
        func card(_ title:String,_ year:String = "2023")->Card { Card(title:title,cover:"",year:year) }
        let base = card("旅途 第一季")
        guard base.isVoiceVersion(of:card("旅途 中配版")),base.isVoiceVersion(of:card("旅途（粤语版）")),
              card("旅途 第2季 中文配音").isVoiceVersion(of:card("旅途 第二季")),
              !base.isVoiceVersion(of:card("旅途 第二季 中配版")),
              !base.isVoiceVersion(of:card("旅途 剧场版 中文配音")),
              !base.isVoiceVersion(of:card("旅途 国语版","1997")),
              !base.isVoiceVersion(of:card("旅途 特别篇")),
              !base.isVoiceVersion(of:card("旅途 中文字幕")) else {throw Failure("错误的季度或配音匹配")}

        var dubbed = card("旅途 中配版","2025")
        dubbed.sid = 77
        var original = base
        original.relatedSeasons = [64,77]
        guard original.isVoiceVersion(of:dubbed) else {throw Failure("漏掉官方关联的晚发行配音")}
        let ep = Episode(id:"first",name:"第1话",url:"")
        let src = ShowSource(id:"lineA",provider:"测试",title:base.title,image:"",year:base.year,category:"番剧",remarks:"",summary:"",episodes:[ep])
        let app = Store()
        let player = Playback(store:app,card:base,source:src,index:0)
        let track = try SubtitleTrack.parse(Data("1\n00:00:01,000 --> 00:00:03,000\n字幕\n".utf8),name:"A")
        player.subtitleTracks = [track]
        player.selectExternal(0)
        player.position = 1.4
        guard player.externalText == "字幕" else {throw Failure("外挂字幕时间轴错误")}
        player.subtitleDelay = 0.5
        guard player.externalText.isEmpty else {throw Failure("字幕偏移无效")}
        let replacement = Playback(store:app,card:base,source:src,index:0)
        replacement.inheritSettings(from:player)
        replacement.position = 1.6
        guard replacement.externalText == "字幕" && replacement.subtitleDelay == 0.5 else {throw Failure("换源后字幕丢失")}
        replacement.selectTrack(nil,audio:false)
        guard replacement.externalText.isEmpty else {throw Failure("关闭字幕无效")}

        let item = AVPlayerItem(url:URL(fileURLWithPath:"/dev/null"))
        let tier = VideoQuality(id:"hls:720",label:"720P",size:CGSize(width:1280,height:720),peak:2800000)
        tier.apply(to:item)
        guard item.preferredMaximumResolution == tier.size,item.preferredPeakBitRate == tier.peak else {throw Failure("画质上限设置失败")}
        VideoQuality(id:"auto",label:"自动").apply(to:item)
        guard item.preferredMaximumResolution == .zero,item.preferredPeakBitRate == 0 else {throw Failure("未恢复自动清晰度")}
        return "已区分季度、电影、配音与字幕，换源保留字幕和偏移，画质上限可重置"
    }
}
