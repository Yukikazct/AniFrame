import SwiftUI
import AVFoundation

struct VoiceList:View {
    @EnvironmentObject var app:Store
    let dismiss:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("配音版本").label(14,.semibold)
                Spacer()
                if app.voiceBusy || app.busy {ProgressView().controlSize(.small)}
            }
            if app.voices.count < 2 {
                Text(app.voiceBusy || app.busy ? "正在匹配相同季度…" : "未找到其他配音版本").label(12,.regular,.sub)
            } else {
                ForEach(app.voices,id:\.key) {card in
                    let active = card.key == app.card?.key
                    Button {dismiss();app.switchVoice(card)} label:{
                        HStack {
                            Text(card.voice).label(13,.semibold,active ? .roseText : .ink)
                            Text(card.title).label(12,.regular,.sub).lineLimit(1)
                            Spacer()
                            if active {Image(systemName:"checkmark").foregroundColor(.pinky)}
                        }.padding(9).tile(active ? .roseBG : .panel,8)
                    }.buttonStyle(HoverButton()).disabled(active)
                }
            }
        }.onAppear{app.fetchVoices()}.onChange(of:app.busy){if !$0 {app.fetchVoices()}}
    }
}

struct TrackControls:View {
    @EnvironmentObject var app:Store
    @ObservedObject var p:Playback
    @Binding var presented:Bool
    @AppStorage("captionSize") var size = 22.0
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("字幕与配音").label(16,.semibold)
                Spacer()
                Button("导入字幕…"){presented = false;p.pickSubtitle()}.help("SRT、VTT、ASS、SSA")
            }
            Picker("字幕",selection:Binding(get:{
                if let i = p.externalIndex {return "ext:\(i)"}
                if let i = p.subtitleOptions.firstIndex(where:{$0.displayName == p.subtitleName}) {return "sub:\(i)"}
                return "off"
            },set:{ tag in
                if let i = Int(tag.dropFirst(4)),tag.hasPrefix("ext:") {p.selectExternal(i)}
                else if let i = Int(tag.dropFirst(4)),p.subtitleOptions.indices.contains(i) {p.selectTrack(p.subtitleOptions[i],audio:false)}
                else {p.selectExternal(nil)}
            })) {
                Text("关闭字幕").tag("off")
                ForEach(p.subtitleOptions.indices,id:\.self){i in Text(p.subtitleOptions[i].displayName).tag("sub:\(i)")}
                ForEach(p.subtitleTracks.indices,id:\.self){i in Text(p.subtitleTracks[i].name).tag("ext:\(i)")}
            }
            if p.externalIndex != nil {
                HStack {
                    Text("字号").label(13,.regular,.sub)
                    Slider(value:$size,in:14...42,step:1).controlSize(.small)
                    Text("\(Int(size)) pt").label(12,.medium)
                }
                HStack {
                    Text("偏移").label(13,.regular,.sub)
                    Spacer()
                    Button("提前 0.5s"){p.subtitleDelay = max(-120,p.subtitleDelay-0.5)}
                    Text(String(format:"%+.1fs",p.subtitleDelay)).monospacedDigit().label(12,.medium).frame(width:50)
                    Button("延后 0.5s"){p.subtitleDelay = min(120,p.subtitleDelay+0.5)}
                    Button("归零"){p.subtitleDelay = 0}
                }.controlSize(.small)
            } else {
                Text("可拖入 SRT、VTT、ASS 或 SSA 字幕").label(12,.regular,.sub)
            }
            Divider()
            if !p.audioOptions.isEmpty {
                Picker("音轨",selection:Binding(get:{
                    p.audioOptions.firstIndex(where:{$0.displayName == p.audioName}) ?? 0
                },set:{ i in
                    if p.audioOptions.indices.contains(i) {p.selectTrack(p.audioOptions[i],audio:true)}
                })) {
                    ForEach(p.audioOptions.indices,id:\.self){i in Text(p.audioOptions[i].displayName).tag(i)}
                }.disabled(p.audioOptions.count == 1)
            } else {Text("当前视频仅有默认音轨").label(13,.regular,.sub)}
            if !p.source.local && p.source.category != "公开视频" {
                VoiceList{presented = false}
            }
        }.padding(20).frame(width:354).tint(.pinky).background(Color.surface)
    }
}

struct ResolutionMenu:View {
    @EnvironmentObject var app:Store
    @ObservedObject var p:Playback
    var body:some View {
        Menu {
            ForEach(p.qualityOptions) {option in
                Button((option.id == p.qualityID ? "✓ " : "") + option.label){p.selectQuality(option)}
            }
            if !p.source.local {
                Divider()
                Button("重新检测线路"){app.recheckHD(p.source,p.index,at:p.position)}
            } else if p.tiers.count < 2 {
                Text("当前视频仅提供一种画质")
            }
        } label:{
            HStack(spacing:5) {
                if app.autoPick && !p.isOffline && p.qualityLimit == nil {Image(systemName:"sparkles").label(12,.semibold,.pinky)}
                Text(p.resolution.isEmpty ? "画质" : p.resolution).label(13,.semibold,.white)
                Image(systemName:"chevron.down").label(9,.semibold,.white.opacity(0.65))
            }.padding(.horizontal,9).frame(height:26).tile(.white.opacity(0.1),7)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("选择清晰度")
    }
}
