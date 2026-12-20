import SwiftUI

/// Attach only to blank header spacers. AppKit handles moving and edge resizing.
struct WindowDragArea: NSViewRepresentable {
    final class Surface: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            window.performDrag(with: event)
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) {}
}

struct Root:View {
    @EnvironmentObject var app:Store
    @AppStorage("appearance") var mode = 0
    @State var dropping = false
    var body:some View {
        ZStack {
            if let p = app.playback {
                WatchView(p:p).id(p.id)
            } else {
                HStack(spacing:0) {
                    Sidebar().frame(width:166)
                    Color.line.frame(width:1)
                    VStack(spacing:0) {
                        TopBar()
                        GeometryReader {g in
                            let columns = min(8,max(4,Int((g.size.width-32)/154)))
                            ScrollViewReader {proxy in
                                ScrollView {
                                    VStack(alignment:.leading,spacing:24) {
                                        switch app.page {
                                        case .home: Home(columns:columns)
                                        case .index: BrowserPage(columns:columns)
                                        case .week: WeekPage(columns:columns)
                                        case .collection,.ratings,.history: PersonalPage(columns:columns)
                                        case .detail: DetailPage()
                                        case .search: ResultsPage(columns:columns)
                                        case .offline: OfflinePage(library:app.offline)
                                        case .settings: SettingsPage()
                                        }
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                        .padding(.horizontal,28).padding(.top,8).padding(.bottom,32)
                                }
                                .id(app.page)
                                .onAppear {
                                    if let dest = app.scrollID[app.page] {
                                        DispatchQueue.main.async {proxy.scrollTo(dest)}
                                    }
                                }
                            }
                        }
                    }
                }
                .background(Color.surface)
            }
            if app.checking {QualityDialog()}
            if dropping {
                ZStack {
                    Color.surface.opacity(0.93)
                    StateHint(icon:"film.stack",title:app.playback == nil ? "松开以播放本地视频" : "松开以导入字幕、弹幕或播放视频",
                              detail:app.playback == nil ? "MP4、MOV、M4V 等系统支持的格式" : "字幕 SRT、VTT、ASS、SSA · 弹幕 XML、JSON")
                }.padding(12).overlay(RoundedRectangle(cornerRadius:15).stroke(Color.pinky,style:StrokeStyle(lineWidth:2,dash:[6,6])).padding(12))
            }
        }
        .overlay(alignment:app.playback == nil ? .bottom : .top) {
            if !app.notice.isEmpty {
                Text(app.notice).label(13,.medium,.white).padding(.vertical,10).padding(.horizontal,18).tile(.black.opacity(0.82),20).padding(app.playback == nil ? .bottom : .top,app.playback == nil ? 36 : 66).allowsHitTesting(false)
            }
        }
        .onDrop(of:[.fileURL],isTargeted:$dropping) {items in
            Task { @MainActor in
                var urls:[URL] = []
                for item in items {
                    let file = await withCheckedContinuation { (cont:CheckedContinuation<URL?,Never>) in
                        item.loadItem(forTypeIdentifier:"public.file-url",options:nil) {value,_ in
                            if let data = value as? Data {cont.resume(returning:URL(dataRepresentation:data,relativeTo:nil))}
                            else {cont.resume(returning:value as? URL)}
                        }
                    }
                    if let file,file.isFileURL {urls.append(file)}
                }
                if urls.count == 1,let first = urls.first,["srt","vtt","ass","ssa"].contains(first.pathExtension.lowercased()) {
                    if let p = app.playback {p.importSubtitle(first)}
                    else {app.toast("请先播放视频，再拖入字幕文件")}
                } else if urls.count == 1,let first = urls.first,["xml","json"].contains(first.pathExtension.lowercased()) {
                    if let p = app.playback {p.readDM(first,copy:true);app.toast("正在导入弹幕")}
                    else {app.toast("请先播放视频，再拖入弹幕文件")}
                } else {app.openFiles(urls.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending})}
            }
            return true
        }
        .sheet(item:$app.rating) { card in RatingSheet(card:card,entry:app.lib.entries[card.key]).environmentObject(app)}
        .tint(.pinky).foregroundColor(.ink)
        .preferredColorScheme(mode == 1 ? .light : mode == 2 ? .dark : nil)
        .frame(minWidth:960,minHeight:640)
        .ignoresSafeArea()
    }
}
struct Sidebar:View {
    @EnvironmentObject var app:Store
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:8) {
                if let path = Bundle.main.url(forResource:"Mark",withExtension:"png"),let icon = NSImage(contentsOf:path) {
                    Image(nsImage:icon).resizable().frame(width:36,height:36)
                }
                Text("AniFrame").font(.system(size:18,weight:.bold,design:.rounded)).tracking(-0.45).foregroundColor(.ink).lineLimit(1).minimumScaleFactor(0.9)
            }.padding(.leading,9).padding(.top,46).padding(.bottom,25)
            ForEach([Page.home,.index,.week]) {page in NavItem(page:page)}
            Text("我的").label(11,.medium,.faint).padding(.leading,15).padding(.top,27).padding(.bottom,5)
            ForEach([Page.collection,.ratings,.history,.offline]) {page in NavItem(page:page)}
            Spacer()
            if let last = app.timeline.first {
                Button {app.open(last.card,resume:true)} label:{
                    VStack(alignment:.leading,spacing:6) {
                        ZStack {
                            Art(url:last.card.wide.isEmpty ? last.card.cover : last.card.wide).frame(height:69)
                            Color.black.opacity(0.25)
                            Image(systemName:"play.circle.fill").label(24,.semibold,.white)
                        }.frame(height:69).round(8)
                        Text(last.card.title).label(12,.medium).lineLimit(1)
                        Text("继续观看 · \(clockText(last.position))").label(11,.regular,.sub)
                    }.contentShape(Rectangle())
                }.buttonStyle(HoverButton()).padding(.horizontal,9).padding(.bottom,14)
            }
            NavItem(page:.settings)
        }.padding(.horizontal,12).padding(.bottom,18).background(Color.side)
    }
}
struct NavItem: View {
    @EnvironmentObject var app: Store
    var page:Page
    @State var hover = false
    var selected:Bool {app.page == page}
    var body:some View {
        Button {
            if app.page == page {app.scrollID[page] = nil}
            app.navigate(page)
        } label:{
            HStack(spacing:12) {
                Image(systemName:page.symbol).font(.system(size:16,weight:selected ? .semibold:.regular)).frame(width:20)
                    .symbolVariant(selected ? .fill : .none)
                Text(page.rawValue).font(.system(size:14,weight:selected ? .semibold:.medium))
                Spacer(minLength:0)
            }.foregroundColor(selected ? Color.roseText : Color(0x515565,0xC2C6D0))
            .padding(.horizontal,14).frame(height:41).tile(selected ? .roseBG : hover ? Color.sub.opacity(0.09) : .clear,10)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
    }
}
struct TopBar:View {
    @EnvironmentObject var app:Store
    @FocusState private var focus:Bool
    @State var showHistory = false
    var body: some View {
        HStack(spacing:14) {
            IconTap(icon:"chevron.left",help:"返回",size:15,color:.ink){app.back()}.disabled(app.path.isEmpty && app.page == .home)
            HStack(spacing:9) {
                Image(systemName:"magnifyingglass").label(15,.medium,focus ? .pinky : .sub)
                TextField("搜索番剧名、BV 号或视频链接",text:$app.text)
                    .textFieldStyle(.plain).font(.system(size:14))
                    .focused($focus).onSubmit {focus = false;app.search(app.text)}
                    .onChange(of:app.focusSearch){_ in focus = true}
                if !app.text.isEmpty {Button {app.text = "";focus = true} label:{Image(systemName:"xmark.circle.fill").foregroundColor(.faint)}.buttonStyle(.plain)}
                else {Text("⌘ F").label(11,.medium,.faint).padding(.horizontal,6).padding(.vertical,2).tile(.surface,4)}
                Button {showHistory.toggle()} label:{Image(systemName:"chevron.down").label(11,.medium,.sub).frame(width:18,height:25)}
                    .help("最近搜索").buttonStyle(.plain).popover(isPresented:$showHistory,arrowEdge:.bottom) {
                        VStack(alignment:.leading,spacing:13) {
                            HStack {
                                Text("最近搜索").label(14,.semibold)
                                Spacer()
                                Button("清空"){app.lib.searches = [];app.save()}.buttonStyle(.plain).label(12,.medium,.sub)
                            }
                            if app.lib.searches.isEmpty {Text("还没有搜索记录").label(13,.regular,.sub)}
                            ForEach(app.lib.searches.prefix(9),id:\.self) {s in
                                Button {showHistory = false;app.text = s;app.search(s)} label:{Label(s,systemImage:"clock").lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())}.buttonStyle(HoverButton())
                            }
                        }.padding(18).frame(width:300)
                    }
            }.padding(.horizontal,13).frame(maxWidth:428).frame(height:38).background(Color.panel).clipShape(Capsule())
                .overlay(Capsule().stroke(focus ? Color.pinky.opacity(0.55) : .clear,lineWidth:1))
            Spacer().frame(minWidth:60,maxHeight:.infinity).background(WindowDragArea()).layoutPriority(-1)
            Button {app.pickFile()} label:{
                HStack(spacing:6) {Image(systemName:"folder");Text("本地视频")}.label(13,.medium,.sub)
            }.buttonStyle(HoverButton()).help("打开本地视频 ⌘O")
            Color.line.frame(width:1,height:18)
            Button {app.navigate(.collection)} label:{
                HStack(spacing:6) {Image(systemName:"heart.fill");Text("我的追番")}.label(13,.semibold,.roseText)
                    .padding(.horizontal,15).frame(height:34).background(Color.roseBG).clipShape(Capsule())
            }.buttonStyle(HoverButton())
        }.padding(.leading,21).padding(.trailing,28).frame(height:76)
    }
}
