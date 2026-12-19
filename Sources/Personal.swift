import SwiftUI

struct PersonalPage:View {
    @EnvironmentObject var app:Store
    let columns:Int
    @State var shelf:Shelf?
    @State var minimum = 0
    @State var byScore = true
    @State var confirm = false
    var filtered:[Entry] {
        if app.page == .ratings {
            let items = app.shelves.filter{$0.review.score > 0 && $0.review.score >= Double(minimum)}
            return byScore ? items.sorted{$0.review.score > $1.review.score} : items
        }
        return app.shelves.filter{$0.status != nil && (shelf == nil || $0.status == shelf)}
    }
    var body:some View {
        BlockTitle(title:app.page.rawValue) {
            if app.page == .history && !app.timeline.isEmpty {
                Button {confirm = true} label:{Label("清空历史",systemImage:"trash").label(12,.regular,.sub)}.buttonStyle(HoverButton())
                    .alert("清空全部播放历史？",isPresented:$confirm) {
                        Button("取消",role:.cancel){}
                        Button("清空历史",role:.destructive){app.lib.history.removeAll();app.save()}
                    } message:{Text("这会一并移除续播记录。追番和评分将保留。")}
            } else if app.page == .ratings {
                Picker("",selection:$byScore){Text("评分最高").tag(true);Text("最近记录").tag(false)}.labelsHidden().frame(width:117)
            }
        }
        if app.page == .history {
            if app.timeline.isEmpty {StateHint(icon:"clock",title:"暂无播放记录",detail:"观看后，点这里的海报就能继续播放。")}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:17),count:columns),spacing:22) {
                ForEach(app.timeline) {p in
                    Poster(card:p.card,caption:"第 \(p.episode.number ?? p.index+1) 集 · \(clockText(p.position))",badge:p.provider,progress:p.fraction,resume:true)
                        .overlay(alignment:.topTrailing) {
                            Button {app.lib.history[p.id] = nil;app.save()} label:{Image(systemName:"xmark").label(10,.bold,.white).frame(width:21,height:21).background(.black.opacity(0.52)).clipShape(Circle())}
                                .buttonStyle(.plain).padding(7).help("移除此记录")
                        }
                }
            }
        } else {
            HStack(spacing:6) {
                if app.page == .ratings {
                    ForEach([0,9,8,7,6],id:\.self){s in Chip(name:s == 0 ? "全部" : "\(s) 分以上",on:minimum == s){minimum = s}}
                } else {
                    Chip(name:"全部",on:shelf == nil){shelf = nil}
                    ForEach(Shelf.allCases,id:\.self){s in Chip(name:s.rawValue,on:shelf == s){shelf = s}}
                }
                Spacer()
                Text("\(filtered.count) 部").label(12,.medium,.sub)
            }
            if filtered.isEmpty {
                StateHint(icon:app.page.symbol,title:app.page == .ratings ? "这里还没有评分" : "这个分类还没有番剧",detail:"在番剧详情页评分或选择追番状态，记录会留在这台 Mac 上。")
            } else {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:17),count:columns),spacing:22) {
                    ForEach(filtered) {item in
                        let review = item.review
                        let badge = app.page == .ratings ? String(format:"我评 %.1f",review.score) : item.status?.rawValue ?? ""
                        Poster(card:item.card,caption:app.page == .ratings && !review.note.isEmpty ? review.note : item.card.info,badge:badge)
                            .id(item.card.id)
                            .overlay(alignment:.topTrailing){
                                if app.page == .ratings {
                                    Button {app.rating = item.card} label:{Image(systemName:"pencil").label(12,.semibold,.white).frame(width:23,height:23).background(.black.opacity(0.52)).clipShape(Circle())}.buttonStyle(.plain).padding(7).help("修改评分")
                                }
                            }
                    }
                }
            }
        }
    }
}
struct RatingSheet:View {
    @EnvironmentObject var app:Store
    let card:Card
    @State var entry:Entry
    @State private var hovering = 0
    init(card:Card,entry:Entry?) {
        self.card = card;self._entry = State(initialValue:entry ?? Entry(card:card))
    }
    let dimensions = ["剧情","角色","画面","音乐"]
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            HStack(spacing:13) {
                Art(url:card.cover).frame(width:49,height:66).round(7)
                VStack(alignment:.leading,spacing:6) {
                    Text(card.title).label(17,.semibold).lineLimit(1)
                    HStack {
                        if let s = card.score {Text("B 站评分").label(12,.medium,.sub);ScoreLabel(score:s)}
                        if let n = card.votes {Text(votesText(n)).label(12,.regular,.sub)}
                    }
                }
                Spacer()
                IconTap(icon:"xmark",help:"取消"){app.rating = nil}
            }
            HStack {
                Text("我的评分").label(16,.semibold)
                Spacer()
                Picker("",selection:$entry.review.detail) {
                    Text("直接打分").tag(false);Text("分项打分").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:184)
            }
            if entry.review.detail {
                VStack(spacing:10) {
                    ForEach(dimensions.indices,id:\.self) {i in
                        HStack(spacing:14) {
                            Text(dimensions[i]).label(13,.medium,.sub)
                            Slider(value:Binding(get:{Double(entry.review.parts[i])},set:{entry.review.parts[i] = Int($0)}),in:1...10,step:1)
                            Text("\(entry.review.parts[i])").monospacedDigit().label(14,.semibold).frame(width:25)
                        }
                    }
                    HStack {Text("四项平均").label(12,.regular,.sub);Spacer();ScoreLabel(score:entry.review.score,size:20)}
                }
            } else {
                HStack(spacing:6) {
                    ForEach(1...10,id:\.self) {i in
                        let active = (hovering == 0 ? entry.review.stars : hovering) >= i
                        Button {entry.review.stars = i} label:{
                            Image(systemName:active ? "star.fill":"star").label(23,.medium,active ? .gold:.faint).frame(width:27,height:35)
                        }.buttonStyle(.plain).onHover{v in hovering = v ? i : 0}.help("\(i) 分")
                    }
                    Spacer()
                    Text(entry.review.stars == 0 && hovering == 0 ? "待评分" : "\(hovering == 0 ? entry.review.stars : hovering) 分").label(16,.bold,.gold)
                }
            }
            HStack {
                Text("追番状态").label(14,.medium)
                Spacer()
                Picker("",selection:$entry.status) {
                    Text("未加入").tag(nil as Shelf?)
                    ForEach(Shelf.allCases,id:\.self) {s in Text(s.rawValue).tag(Optional(s))}
                }.labelsHidden().frame(width:125)
            }
            TextField("写一句短评，仅自己可见",text:$entry.review.note,axis:.vertical).textFieldStyle(.plain).lineLimit(2...4).padding(12).tile()
            HStack {
                if app.lib.entries[card.key]?.review.score ?? 0 > 0 {
                    Button("清除评分"){entry.review = Review()}.buttonStyle(.plain).label(13,.medium,.sub)
                }
                Spacer()
                Button("取消"){app.rating = nil}.keyboardShortcut(.cancelAction)
                Button("保存") {
                    entry.date = Date()
                    entry.card = card.filled(using:entry.card)
                    entry.review.note = String(entry.review.note.trimmed.prefix(500))
                    app.put(entry);app.rating = nil;app.toast("记录已保存")
                }.keyboardShortcut(.defaultAction).disabled(entry.review.score == 0 && entry.status == nil && app.lib.entries[card.key] == nil)
            }
        }.padding(27).frame(width:486).background(Color.surface).tint(.pinky)
    }
}
struct SettingsPage:View {
    @EnvironmentObject var app:Store
    @AppStorage("appearance") var appearance = 0
    @AppStorage("showDM") var showDM = true
    @AppStorage("onlineDM") var onlineDM = true
    @AppStorage("autoNext") var autoNext = true
    @AppStorage("skipMarkedAds") var skipMarkedAds = true
    @AppStorage("autoHD") var autoHD = true
    @State var sourceName = ""
    @State var api = ""
    @State var adding = false
    @State var issue = ""
    var body:some View {
        BlockTitle(title:"偏好设置"){Text("AniFrame 1.0.1").label(12,.medium,.faint)}
        GroupBox {
            VStack(spacing:16) {
                HStack {
                    Text("外观").label(14,.medium)
                    Spacer()
                    Picker("",selection:$appearance){Text("跟随系统").tag(0);Text("浅色").tag(1);Text("深色").tag(2)}.labelsHidden().pickerStyle(.segmented).frame(width:240)
                }
                row("优先最高画质","打开详情时后台检测各线路，同季复用 12 小时。检测会额外消耗流量。",$autoHD)
                row("仅跳过明确标注的广告","只处理片源明确标为广告且起止时间可核对的 HLS 片段。其余内容保持原样。",$skipMarkedAds)
                row("自动播放下一集","当前集播放结束后继续下一集。",$autoNext)
                row("显示弹幕","播放中可以随时关闭，调整字号、密度和时间偏移。",$showDM)
                row("在线匹配弹幕","为网络番剧匹配哔哩哔哩弹幕。本地视频可主动匹配或导入。",$onlineDM)
            }.padding(12)
        }
        HStack {
            Text("搜索来源").label(16,.semibold)
            Spacer()
            Button {adding.toggle()} label:{Label(adding ? "收起" : "添加来源",systemImage:adding ? "chevron.up" : "plus").label(13,.medium,.roseText)}.buttonStyle(.plain)
        }
        VStack(alignment:.leading,spacing:15) {
            if adding {
                HStack {
                    TextField("来源名称",text:$sourceName).frame(width:115)
                    TextField("https://…/api.php/provide/vod/",text:$api)
                    Button("添加"){add()}
                }.textFieldStyle(.roundedBorder)
                if !issue.isEmpty {Text(issue).label(12,.regular,.roseText)}
                Text("支持公开的 MacCMS JSON 接口，仅读取 HTTPS 视频直链。").label(12,.regular,.sub)
            }
            sourceRow(id:"bili",name:biliName,url:"番剧与 BV 号搜索 · 游客公开画质",custom:false)
            ForEach(app.sites) {s in
                Divider()
                sourceRow(id:s.id,name:s.name,url:s.api,custom:app.lib.customSites.contains(s))
            }
        }.padding(18).tile(.side,13)
        Text("搜索词会发送给启用的片源。首页海报、索引、评分与放送表来自哔哩哔哩，弹幕匹配单独控制。请仅使用有权观看的内容，第三方线路的可用性和质量由对应站点决定。").lineSpacing(5).label(12,.regular,.sub)
        HStack {
            Text("追番、评分、历史和本地弹幕仅保存在此 Mac。").label(12,.regular,.sub)
            Spacer()
            Button("打开数据目录"){app.save();NSWorkspace.shared.open(LibraryDisk.folder)}
        }
    }
    func row(_ title:String,_ caption:String,_ active:Binding<Bool>)->some View {
        HStack {
            VStack(alignment:.leading,spacing:4){Text(title).label(14,.medium);Text(caption).label(12,.regular,.sub)}
            Spacer()
            Toggle("",isOn:active).toggleStyle(.switch).labelsHidden()
        }
    }
    func sourceRow(id:String,name:String,url:String,custom:Bool)->some View {
        HStack(spacing:16) {
            Text(name).frame(width:110,alignment:.leading).label(14,.semibold)
            Text(url).label(12,.regular,.sub).lineLimit(1).textSelection(.enabled)
            Spacer()
            if custom {IconTap(icon:"trash",help:"删除来源"){
                app.lib.customSites.removeAll{$0.id == id};app.lib.disabled.remove(id);app.save()
            }}
            Toggle("",isOn:Binding(get:{!app.lib.disabled.contains(id)},set:{on in
                if on {app.lib.disabled.remove(id)} else {app.lib.disabled.insert(id)}
                app.save()
            })).labelsHidden().toggleStyle(.switch)
        }
    }
    func add() {
        let name = sourceName.trimmed
        guard !name.isEmpty,name.count<=10,name != biliName,!app.sites.contains(where:{$0.name == name || $0.api == api.trimmed}) else {issue = "请输入不重复的名称和接口，名称限 10 字。";return}
        guard WebSources.validAPI(api.trimmed) else {issue = "请填写公网 HTTPS 接口地址。";return}
        app.lib.customSites.append(WebSite(id:UUID().uuidString,name:name,api:api.trimmed))
        app.save();sourceName = "";api = "";adding = false;issue = ""
    }
}
