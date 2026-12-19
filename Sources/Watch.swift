import SwiftUI
import AVFoundation

struct MovieSurface: NSViewRepresentable {
    var player: AVPlayer
    class VideoHost:NSView {
        override func makeBackingLayer()->CALayer {
            let v = AVPlayerLayer()
            v.videoGravity = .resizeAspect
            v.backgroundColor = NSColor.black.cgColor
            return v
        }
        override func hitTest(_ point: NSPoint)->NSView? {nil}
    }
    func makeNSView(context:Context)->VideoHost {
        let host = VideoHost(frame:.zero)
        host.wantsLayer = true
        (host.layer as? AVPlayerLayer)?.player = player
        return host
    }
    func updateNSView(_ v:VideoHost,context:Context) {
        if let l = v.layer as? AVPlayerLayer,l.player !== player {l.player = player}
    }
    static func dismantleNSView(_ v:VideoHost,coordinator:()) {(v.layer as? AVPlayerLayer)?.player = nil}
}
extension Notification.Name {
    static let playerKey = Notification.Name("AniFrame.PlayerKey")
}
struct WatchView:View {
    @EnvironmentObject var app:Store
    @ObservedObject var p:Playback
    @AppStorage("showDM") var showDM = true
    @AppStorage("dmOpacity") var opacity = 0.91
    @AppStorage("dmSize") var fontSize = 23.0
    @AppStorage("dmArea") var area = 0.63
    @AppStorage("dmDensity") var density = 0.8
    @AppStorage("episodePanel") var side = true
    @State var settings = false
    @State var fullscreen = false
    @State var sideBeforeFull = true
    @State var visible = true
    @State var held = false
    @State var hideTask:Task<Void,Never>?
    @State var message = ""
    @FocusState var writing:Bool
    var body:some View {
        VStack(spacing:0) {
            if visible || side || !p.playing || writing || settings || !p.error.isEmpty {header}
            HStack(spacing:0) {
                VStack(spacing:0) {
                    ZStack {
                        Color.black
                        MovieSurface(player:p.player).allowsHitTesting(false)
                        if showDM && !p.bullets.isEmpty {
                            BulletOverlay(bullets:p.bullets,player:p.player,opacity:opacity,fontSize:fontSize,area:area,delay:p.delay+p.adOffset,density:density)
                                .id(p.revision).allowsHitTesting(false)
                        }
                        Color.clear.contentShape(Rectangle()).onTapGesture(count:2){toggleFull()}.onTapGesture{writing = false; p.toggle();showControls()}
                        if p.skipped != nil {
                            VStack {Spacer();HStack {
                                Button {p.undoSkip()} label:{Label("已跳过标注广告 · 撤销",systemImage:"arrow.uturn.backward").label(12,.medium,.white).padding(12).tile(.black.opacity(0.64),10)}.buttonStyle(.plain)
                                Spacer()
                            }.padding(16)}
                        }
                        if !p.error.isEmpty {problem}
                        else if p.waiting {
                            VStack(spacing:13) {
                                ProgressView().colorScheme(.dark)
                                Text("正在缓冲 · "+p.source.provider).label(13,.medium,.white.opacity(0.85))
                            }.padding(23).tile(.black.opacity(0.55),14).allowsHitTesting(false)
                        } else if !p.playing {
                            Button {p.toggle()} label:{ Image(systemName:"play.fill").label(27,.bold,.white).frame(width:70,height:70).background(.black.opacity(0.46)).clipShape(Circle()) }.buttonStyle(.plain)
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                    if visible || side || !p.playing || writing || settings || !p.error.isEmpty {
                        controls.onHover {v in held = v;showControls()}
                    }
                }
                if side {EpisodePanel(p:p).frame(width:282)}
            }
        }.background(Color(0x121318)).foregroundColor(.white)
        .onContinuousHover {phase in if case .active = phase {showControls()}}
        .onChange(of:showDM) {on in if on {p.autoDM()}}
        .onChange(of:p.playing){_ in showControls()}
        .onAppear {fullscreen = NSApp.mainWindow?.styleMask.contains(.fullScreen) == true;showControls()}
        .onDisappear {hideTask?.cancel()}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didEnterFullScreenNotification)){_ in fullscreen = true;sideBeforeFull = side;side = false;showControls()}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didExitFullScreenNotification)){_ in fullscreen = false;side = sideBeforeFull;showControls()}
        .onReceive(NotificationCenter.default.publisher(for:.playerKey)){note in
            guard let key = note.object as? String,!app.checking,!settings,!writing else {return}
            switch key {
            case "space":p.toggle()
            case "left":p.seek(p.position-10)
            case "right":p.seek(p.position+10)
            case "up":p.volume = min(1,p.volume+0.05)
            case "down":p.volume = max(0,p.volume-0.05)
            case "f":toggleFull()
            case "d":showDM.toggle()
            case "esc":if fullscreen {toggleFull()} else {app.stop()}
            default:break
            }
            showControls()
        }
    }
    func showControls() {
        hideTask?.cancel()
        if !visible {visible = true}
        guard !side && !held && p.playing else {return}
        hideTask = Task {
            try? await Task.sleep(nanoseconds:3_100_000_000)
            if !Task.isCancelled && !side && !held && !settings && !writing {visible = false}
        }
    }
    func toggleFull(){NSApp.mainWindow?.toggleFullScreen(nil)}
    var header:some View {
        HStack(spacing:10) {
            if !fullscreen {Color.clear.frame(width:72,height:1)}
            IconTap(icon:"chevron.left",help:"返回选集",size:16,color:.white){if fullscreen {toggleFull()};app.stop()}
            Text(p.card.title).label(15,.semibold,.white).lineLimit(1)
            Text(p.source.local && p.source.episodes.count == 1 ? "":p.ep.name).label(13,.medium,.white.opacity(0.67)).lineLimit(1)
            Spacer()
            if app.autoPick {Image(systemName:"sparkles").label(12,.semibold,.pinky)}
            Text([p.source.provider,p.resolution].filter{!$0.isEmpty}.joined(separator:" · ")).label(12,.medium,.white.opacity(0.75))
            IconTap(icon:"star",help:"评分",color:.white){app.rating = p.card}
            IconTap(icon:"sidebar.right",help:side ? "收起选集" : "展开选集和线路",color:side ? .pinky:.white){side.toggle();showControls()}
        }.padding(.horizontal,14).frame(height:53).background(Color(0x18191F))
    }
    var controls:some View {
        VStack(spacing:5) {
            Scrub(p:p)
            HStack(spacing:9) {
                IconTap(icon:p.playing ? "pause.fill":"play.fill",help:"播放 / 暂停  空格",size:17,color:.white){p.toggle()}
                IconTap(icon:"forward.end.fill",help:"下一集",size:15,color:.white){app.playNext(p)}
                    .disabled(!app.canPlayNext(p))
                Text(clockText(p.position)+" / "+clockText(p.duration)).monospacedDigit().label(12,.medium,.white.opacity(0.88)).fixedSize()
                Spacer(minLength:0)
                Button {showDM.toggle()} label:{
                    Text("弹").label(13,.bold,showDM ? .pinky:.white.opacity(0.55)).frame(width:23,height:20)
                        .overlay(RoundedRectangle(cornerRadius:5).stroke(showDM ? Color.pinky:.white.opacity(0.55),lineWidth:1.4))
                }.buttonStyle(.plain).help("弹幕开关 D")
                IconTap(icon:"slider.horizontal.3",help:"弹幕设置与匹配",size:16,color:.white){settings.toggle()}
                    .popover(isPresented:$settings,arrowEdge:.top) {DMSettings(p:p,showDM:$showDM,opacity:$opacity,fontSize:$fontSize,area:$area,density:$density).environmentObject(app)}
                Menu {
                    ForEach([0.5,0.75,1.0,1.25,1.5,1.75,2.0],id:\.self) {s in
                        Button((p.speed == s ? "✓ " : "")+String(format:"%g×",s)){p.speed = s}
                    }
                } label:{Text(String(format:"%g×",p.speed)).label(14,.semibold,.white).frame(width:42)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("播放速度")
                if !p.subtitleOptions.isEmpty || p.audioOptions.count>1 {
                    Menu {
                        Section("字幕") {
                            Button("关闭字幕"){p.selectTrack(nil,audio:false)}
                            ForEach(p.subtitleOptions.indices,id:\.self){i in
                                let o = p.subtitleOptions[i]
                                Button((p.subtitleName == o.displayName ? "✓ " : "")+o.displayName){p.selectTrack(o,audio:false)}
                            }
                        }
                        Section("音轨") {
                            ForEach(p.audioOptions.indices,id:\.self){i in
                                let o = p.audioOptions[i]
                                Button((p.audioName == o.displayName ? "✓ " : "")+o.displayName){p.selectTrack(o,audio:true)}
                            }
                        }
                    } label:{Image(systemName:"captions.bubble").foregroundColor(.white)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                IconTap(icon:p.volume == 0 ? "speaker.slash.fill":"speaker.wave.2.fill",help:"静音",size:14,color:.white){p.volume = p.volume > 0 ? 0:0.6}
                Slider(value:$p.volume,in:0...1).frame(width:67).controlSize(.small).colorScheme(.dark)
                IconTap(icon:fullscreen ? "arrow.down.forward.and.arrow.up.backward":"arrow.up.left.and.arrow.down.right",help:"全屏 F",size:15,color:.white){toggleFull()}
            }
            HStack(spacing:12) {
                Button {settings = true} label:{
                    Text(p.dmBusy ? "匹配弹幕中…" : p.bullets.isEmpty ? "匹配弹幕" : "\(p.bullets.count) 条弹幕")
                        .label(12,.medium,.white.opacity(0.65))
                }.buttonStyle(.plain).help(p.dmMessage)
                HStack {
                    TextField("",text:$message,prompt:Text("写一条仅自己可见的弹幕").foregroundColor(.white.opacity(0.68)))
                        .textFieldStyle(.plain).font(.system(size:12)).foregroundColor(.white).colorScheme(.dark).focused($writing).onSubmit{send()}
                    Button("发送"){send()}.label(12,.semibold,.pinky).buttonStyle(.plain).disabled(message.trimmed.isEmpty)
                }.padding(.horizontal,14).frame(height:31).tile(.white.opacity(0.09),16)
                Menu {
                    Button("导入 XML / JSON"){showDM = true;p.pickDM()}
                    Button("打开本地视频"){app.pickFile()}
                    Button("播放设置"){app.navigate(.settings)}
                } label:{Image(systemName:"ellipsis").foregroundColor(.white)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }.padding(.horizontal,6).padding(.top,4)
        }.padding(.horizontal,16).padding(.bottom,13).background(Color(0x18191F))
    }
    func send() {
        guard !message.trimmed.isEmpty else {return}
        showDM = true;p.send(message);message = "";writing = false
    }
    var problem:some View {
        VStack(spacing:18) {
            Image(systemName:"exclamationmark.circle").label(28,.regular,.white)
            Text(p.error).label(14,.regular,.white).multilineTextAlignment(.center)
            HStack {
                ActionPill(name:"重试",icon:"arrow.clockwise",filled:true){app.play(p.source,p.index,at:p.position)}
                ActionPill(name:"返回选集",icon:"list.bullet"){app.stop()}
            }
            ForEach(app.choices.filter{$0.id != p.source.id}.prefix(4)) {s in
                Button("切换至 "+s.provider){p.changeSource(s)}.buttonStyle(.plain).label(13,.medium,.pinky)
            }
        }.padding(22).frame(maxWidth:450)
    }
}
struct Scrub: View {
    @ObservedObject var p:Playback
    @State var temp:Double?
    var body:some View {
        GeometryReader {g in
            let w = max(1,g.size.width)
            let ratio = min(1,max(0,(temp ?? p.position)/max(p.duration,1)))
            ZStack(alignment:.leading) {
                Capsule().foregroundColor(.white.opacity(0.25)).frame(height:4)
                Capsule().foregroundColor(.pinky).frame(width:w*ratio,height:4)
                Circle().fill(Color.white).frame(width:11,height:11).offset(x:w*ratio-5)
                if let temp {
                    Text(clockText(temp)).monospacedDigit().label(12,.medium,.white).padding(6).tile(.black.opacity(0.7),6)
                        .offset(x:max(0,min(w-65,w*ratio-26)),y:-23)
                }
            }.frame(height:g.size.height).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged {v in temp = min(1,max(0,v.location.x/w))*p.duration }
                    .onEnded {_ in if let temp {p.seek(temp)};temp = nil})
        }.frame(height:17)
    }
}
struct EpisodePanel:View {
    @EnvironmentObject var app:Store
    @ObservedObject var p:Playback
    @AppStorage("autoNext") var autoNext = true
    @State var jump = ""
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            let list = app.autoPick ? (app.selected ?? p.source) : p.source
            let current = list.index(matching:p.ep,fallback:p.index)
            if !p.source.local {
                HStack {
                    Text("播放线路").label(14,.semibold,.white)
                    Spacer()
                    Button {app.autoPick = true;app.qualityCache.removeAll();app.play(p.source,p.index,at:p.position)} label:{Label("优选高清",systemImage:"sparkles").label(12,.medium,.pinky)}.buttonStyle(.plain)
                }
                ForEach(app.choices.prefix(8)) {s in
                    let selected = s.id == p.source.id
                    let q = app.checks[s.id]
                    let i = s.index(matching:p.ep,fallback:p.index)
                    let locked = i.map{s.episodes[$0].locked} ?? true
                    Button {p.changeSource(s)} label:{
                        HStack {
                            if selected {Image(systemName:"waveform")}
                            Text(s.provider).lineLimit(1)
                            Spacer()
                            if selected {Text(p.resolution)}
                            else if locked {Text("未开放")}
                            else if let q {Text(q.success ? String(q.height)+"P" : "未出画面")}
                            else {Text(s.caption)}
                        }.label(12,.medium,selected ? .pinky : .white.opacity(locked ? 0.4:0.75)).frame(height:25).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(locked)
                }
                Color.white.opacity(0.12).frame(height:1)
            }
            HStack {
                Text("选集").label(15,.bold,.white)
                Text(String(list.episodes.count)).label(12,.medium,.white.opacity(0.52))
                Spacer()
                Toggle("自动连播",isOn:$autoNext).toggleStyle(.switch).controlSize(.small).label(12,.medium,.white.opacity(0.75))
            }
            ScrollViewReader {proxy in
                if list.episodes.count>80 {
                    TextField("输入集数并回车定位",text:$jump).textFieldStyle(.roundedBorder).colorScheme(.dark)
                        .onSubmit{if let n = Int(jump),let i = list.episodes.firstIndex(where:{$0.number == n}){proxy.scrollTo(i,anchor:.top)} else {app.toast("此线路没有该集")}}
                }
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:4) {
                        ForEach(list.episodes.indices,id:\.self) {idx in
                            let ep = list.episodes[idx]
                            let on = idx == current
                            let locked = ep.locked && (!app.autoPick || !app.hasAlternate(idx,ep))
                            Button {app.play(list,idx)} label:{
                                HStack {
                                    if on {Image(systemName:"play.fill").font(.system(size:11))}
                                    Text(app.autoPick && !locked ? (ep.name.components(separatedBy:" · ").first ?? ep.name) : ep.name).lineLimit(1)
                                    Spacer()
                                    if locked {Image(systemName:"lock.fill").font(.system(size:10))}
                                }.label(13,on ? .semibold:.regular,on ? .pinky:.white.opacity(locked ? 0.35 : 0.84))
                                    .padding(.horizontal,12).frame(height:37).tile(on ? Color.pinky.opacity(0.13) : .clear,8).contentShape(Rectangle())
                            }.buttonStyle(HoverButton()).disabled(locked || on).id(idx)
                        }
                    }
                }.onAppear {DispatchQueue.main.async {proxy.scrollTo(current ?? p.index,anchor:.center)}}
            }
        }.padding(16).background(Color(0x202128))
    }
}
struct DMSettings:View {
    @ObservedObject var p:Playback
    @Binding var showDM:Bool
    @Binding var opacity:Double
    @Binding var fontSize:Double
    @Binding var area:Double
    @Binding var density:Double
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("弹幕设置").label(16,.semibold)
                Spacer()
                Toggle("",isOn:$showDM).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            slider("不透明度",$opacity,0.2...1)
            slider("字号",$fontSize,14...36,unit:"pt")
            slider("覆盖区域",$area,0.2...1)
            slider("密度",$density,0.1...1)
            HStack(spacing:10) {
                Text("同步").label(13,.regular,.sub)
                Spacer()
                Button("提前 0.5s"){p.delay = max(-180,p.delay-0.5)}
                Text(String(format:"%+.1fs",p.delay)).monospacedDigit().label(12,.medium).frame(width:50)
                Button("延后 0.5s"){p.delay = min(180,p.delay+0.5)}
                Button("归零"){p.delay = 0}
            }.controlSize(.small)
            Slider(value:$p.delay,in:-120...120,step:0.5).controlSize(.small)
            Divider()
            HStack {
                Text(p.dmMessage).label(12,.medium,.sub).lineLimit(2)
                Spacer()
                if p.dmBusy {ProgressView().controlSize(.small)}
                Button("导入"){showDM = true;p.pickDM()}.help("支持 XML 和 JSON")
                Button("重置"){p.resetDM()}
            }
            HStack {
                TextField("番名、BV、ss、ep 或 cid:…",text:$p.manualQuery).textFieldStyle(.roundedBorder).onSubmit{p.searchTracks()}
                Button("搜索"){p.searchTracks()}
            }
            if !p.tracks.isEmpty {
                ScrollView {
                    VStack(spacing:7) {
                        ForEach(p.tracks) {t in
                            Button {showDM = true;p.loadDM(t.cid,manual:true)} label:{
                                HStack {
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(t.title).label(12,.semibold).lineLimit(1)
                                        Text(t.detail).label(11,.regular,.sub).lineLimit(1)
                                    }
                                    Spacer()
                                    if p.activeCID == t.cid {Image(systemName:"checkmark").foregroundColor(.pinky)}
                                }.padding(9).tile()
                            }.buttonStyle(HoverButton())
                        }
                    }
                }.frame(height:min(145,CGFloat(p.tracks.count*63)))
            }
        }.padding(20).frame(width:368).tint(.pinky).background(Color.surface)
    }
    func slider(_ title:String,_ binding:Binding<Double>,_ range:ClosedRange<Double>,unit:String = "%")->some View {
        HStack {
            Text(title).label(13,.regular,.sub).frame(width:65,alignment:.leading)
            Slider(value:binding,in:range,step:unit == "%" ? 0.05 : 1).controlSize(.small)
            Text("\(Int((binding.wrappedValue*(unit == "%" ? 100:1)).rounded()))\(unit)").monospacedDigit().label(12,.medium).frame(width:46,alignment:.trailing)
        }
    }
}
