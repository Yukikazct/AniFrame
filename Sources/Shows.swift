import SwiftUI

struct ResultsPage:View {
    @EnvironmentObject var app:Store
    var columns:Int
    @State private var provider = ""
    var visible:[Group] {app.groups.filter{group in provider.isEmpty || group.sources.contains(where:{$0.provider == provider})}}
    var body:some View {
        BlockTitle(title:"搜索「\(String(app.term.prefix(24)))」") {
            if app.busy {ProgressView().controlSize(.small)}
            Text("\(visible.count) 部番剧").label(13,.medium,.sub)
            IconTap(icon:"arrow.clockwise",help:"重新搜索"){app.refresh()}
        }
        HStack(spacing:7) {
            Chip(name:"全部来源",on:provider.isEmpty){provider = ""}
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:3) {
                    ForEach(app.responses) {r in
                        let status = r.finished ? (r.error == nil ? " \(r.shows.count)" : " !") : " …"
                        Chip(name:r.id+status,on:r.id == provider){provider = provider == r.id ? "" : r.id}
                            .help(r.error ?? r.id)
                    }
                }
            }
            IconTap(icon:"slider.horizontal.3",help:"管理片源"){app.navigate(.settings)}
        }.padding(7).tile(.side).onChange(of:app.term){_ in provider = ""}
        if let problem = app.responses.first(where:{$0.id == provider})?.error {Text(problem).label(13,.regular,.sub)}
        if visible.isEmpty {
            if app.busy {StateHint(icon:"",title:"正在搜索各个来源…")}
            else {
                StateHint(icon:"magnifyingglass",title:app.responses.isEmpty ? "没有可用的搜索来源" : "没有找到相关番剧",detail:"可以尝试缩短番名、换个译名，或在偏好设置里启用其他来源。")
                ForEach(app.responses.filter{$0.error != nil}) {r in Text("\(r.id) · \(r.error ?? "")").label(12,.medium,.sub)}
            }
        } else {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:17),count:columns),spacing:22) {
                ForEach(visible) {group in
                    let count = group.sources.count
                    let caption = group.card.info.isEmpty ? group.sources.first?.category ?? "" : group.card.info
                    Poster(card:group.card,caption:caption,badge:"\(count) 个来源").id(group.card.id)
                    .simultaneousGesture(TapGesture().onEnded {
                        if let src = group.sources.first(where:{$0.provider == provider}) {
                            DispatchQueue.main.async {app.choose(src)}
                        }
                    })
                }
            }
        }
    }
}
struct DetailPage:View {
    @EnvironmentObject var app:Store
    @State private var full = false
    @State private var chunk = 0
    @State private var showProblem = false
    @State private var voicePanel = false
    @State private var cachePicker = false
    @State private var seekEpisode = ""
    var body:some View {
        if let card = app.card {
            VStack(alignment:.leading,spacing:24) {
                HStack(alignment:.top,spacing:25) {
                    Art(url:card.cover).frame(width:166,height:230).round(13)
                    VStack(alignment:.leading,spacing:12) {
                        HStack(alignment:.firstTextBaseline,spacing:14) {
                            Text(card.title).label(25,.bold).lineLimit(2).textSelection(.enabled)
                            Spacer()
                            if let score = card.score,score > 0 {
                                VStack(alignment:.trailing,spacing:3) {
                                    ScoreLabel(score:score,size:23)
                                    Text("B 站" + (card.votes.map{" · "+votesText($0)} ?? "")).label(11,.regular,.sub).fixedSize()
                                }
                            }
                        }
                        let meta = ([card.year,card.note]+card.tags).filter{!$0.isEmpty}
                        if !meta.isEmpty {Text(meta.joined(separator:"   ·   ")).label(13,.medium,.sub).lineLimit(1)}
                        if !card.summary.isEmpty {
                            Button {full.toggle()} label:{
                                Text(card.summary.trimmed.replacingOccurrences(of:"\n\n",with:"\n"))
                                    .label(13,.regular,.sub).lineSpacing(5).multilineTextAlignment(.leading)
                                    .lineLimit(full ? nil : 3).frame(maxWidth:.infinity,alignment:.leading)
                            }.buttonStyle(.plain).help("点击展开或收起简介")
                        }
                        Spacer(minLength:4)
                        HStack(spacing:11) {
                            if let sel = app.selected {
                                let hist = app.preferred
                                let name = hist == nil ? "立即播放" : "续播 · 第 \(hist?.episode.number ?? ((hist?.index ?? 0)+1)) 集"
                                ActionPill(name:name,icon:"play.fill",filled:true){app.playDefault()}
                                    .disabled(!app.autoPick && (sel.episodes.first?.locked ?? true) && hist == nil)
                            } else if app.busy {ProgressView().controlSize(.small)}
                            if let src = app.selected,!src.isOffline,!src.id.hasPrefix("file:") {
                                Button {cachePicker = true} label:{
                                    Label("缓存选集",systemImage:"arrow.down.circle").label(13,.semibold,.roseText)
                                        .padding(.horizontal,11).frame(height:38).background(Color.roseBG).clipShape(Capsule())
                                }.buttonStyle(HoverButton()).disabled(app.busy)
                                .sheet(isPresented:$cachePicker){CachePicker(library:app.offline,source:src).environmentObject(app)}
                            }
                            StatusButton(card:card)
                            let rating = app.lib.entries[card.key]?.review.score ?? 0
                            ActionPill(name:rating == 0 ? "评分" : String(format:"我的 %.1f",rating),icon:rating == 0 ? "star" : "star.fill"){app.rating = card}
                        }
                    }.frame(minHeight:230,alignment:.top)
                }
                Color.line.frame(height:1)
                HStack {
                    Text("播放来源").label(17,.bold)
                    if app.busy {ProgressView().controlSize(.small)}
                    Spacer()
                    if let current = app.selected,!current.local,current.category != "公开视频" {
                        Button {voicePanel.toggle()} label:{
                            Label(app.voices.count > 1 ? "配音 · "+card.voice : "配音版本",systemImage:"waveform").label(12,.medium,.roseText)
                        }.buttonStyle(HoverButton()).popover(isPresented:$voicePanel){
                            VoiceList{voicePanel = false}.environmentObject(app).padding(17).frame(width:320)
                        }
                    }
                    if !app.responses.isEmpty {
                        Button {showProblem.toggle()} label:{Label("来源状态",systemImage:"info.circle").label(12,.regular,.sub)}.buttonStyle(HoverButton())
                            .popover(isPresented:$showProblem) {
                                VStack(alignment:.leading,spacing:12) {
                                    ForEach(app.responses) {result in
                                        HStack {
                                            Text(result.id).label(13,.medium)
                                            Text(result.error ?? (result.finished ? "\(result.shows.count) 项结果" : "查询中…")).label(12,.regular,.sub)
                                        }
                                    }
                                }.padding(18).frame(maxWidth:400)
                            }
                        IconTap(icon:"arrow.clockwise",help:"刷新线路"){app.refresh()}
                    }
                }
                if app.choices.isEmpty {
                    if app.busy {StateHint(icon:"",title:"正在查找可用线路…")}
                    else {
                        StateHint(icon:"play.slash",title:"暂未匹配到此版本",detail:"可换个关键词搜索，也可以在偏好设置里管理来源。")
                    }
                } else if let src = app.selected {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:10) {
                            if !src.local {
                                SourceButton(title:"自动 · 最高画质",note:"同季复用检测结果",selected:app.autoPick,auto:true){app.autoPick = true}
                            }
                            ForEach(app.choices) {s in
                                let quality = app.checks[s.id]
                                let hint = quality?.success == true ? "约 "+String(quality?.height ?? 0)+"P · "+s.caption : s.caption
                                SourceButton(title:s.provider,note:hint,selected:(!app.autoPick || src.local) && src.id == s.id){app.choose(s)}
                            }
                        }
                    }
                    HStack {
                        Text("选集").label(17,.bold)
                        Text("\(src.episodes.count) 集").label(12,.medium,.sub)
                        if !src.local {Text(app.autoPick ? "按集匹配各线路" : "已指定 \(src.provider)").label(12,.medium,.sub)}
                        Spacer()
                        if src.episodes.count>60 {
                            TextField("跳到集数",text:$seekEpisode).textFieldStyle(.roundedBorder).frame(width:85).onSubmit {
                                if let n = Int(seekEpisode),let idx = src.episodes.firstIndex(where:{$0.number == n}) {chunk = idx/60} else {app.toast("此线路没有该集")}
                            }
                            Picker("",selection:$chunk) {
                                ForEach(0..<((src.episodes.count+59)/60),id:\.self) {i in Text("\(i*60+1) – \(min((i+1)*60,src.episodes.count))").tag(i)}
                            }.labelsHidden().frame(width:115)
                        }
                        if !app.autoPick && src.provider == biliName {Text("锁标集数在原站打开").label(11,.regular,.sub)}
                    }
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:src.local ? 190 : 94),spacing:9)],spacing:9) {
                        ForEach(Array(src.episodes.indices.dropFirst(chunk*60).prefix(60)),id:\.self) {idx in
                            let ep = src.episodes[idx]
                            let forceExternal = ep.locked && (!app.autoPick || !app.hasAlternate(idx,ep))
                            let recent = app.preferred.map{src.index(matching:$0.episode,fallback:$0.index) == idx} ?? false
                            EpisodeButton(name:ep.name.components(separatedBy:" · ").first ?? ep.name,locked:forceExternal,selected:recent) {
                                if forceExternal,let url = URL(string:ep.url) {NSWorkspace.shared.open(url)}
                                else {app.play(src,idx)}
                            }
                        }
                    }.onAppear {chunk = min((app.preferred.flatMap{src.index(matching:$0.episode,fallback:$0.index)} ?? 0)/60,max(0,(src.episodes.count-1)/60))}
                    .onChange(of:src.id){_ in chunk = min((app.preferred.flatMap{src.index(matching:$0.episode,fallback:$0.index)} ?? 0)/60,max(0,(src.episodes.count-1)/60))}
                }
                if !app.busy && !app.groups.filter({$0.id != card.key}).isEmpty {
                    Text("相关版本").label(16,.semibold)
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:225),spacing:10)],spacing:10) {
                        ForEach(app.groups.filter{$0.id != card.key}.prefix(20)) {g in
                            Button {app.target = g.card;app.chosen = "";chunk = 0;app.autoPick = true} label:{
                                HStack {
                                    Art(url:g.card.cover).frame(width:38,height:52).round(6)
                                    VStack(alignment:.leading,spacing:6) {
                                        Text(g.card.title).label(13,.semibold).lineLimit(1)
                                        Text("\(g.card.year)   \(g.sources.count) 个来源").label(12,.regular,.sub)
                                    }
                                    Spacer()
                                }.padding(9).tile()
                            }.buttonStyle(HoverButton())
                        }
                    }
                }
            }.padding(.top,4)
        }
    }
}
struct SourceButton:View {
    let title:String
    let note:String
    let selected:Bool
    var auto = false
    var action:()->Void
    var body:some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:6) {
                HStack(spacing:5) {
                    if auto {Image(systemName:"sparkles")}
                    Text(title)
                    if selected {Image(systemName:"checkmark.circle.fill").font(.system(size:12))}
                }.label(13,.semibold,selected ? .roseText : .ink)
                Text(note).label(11,.medium,selected ? .roseText : .sub)
            }.padding(.horizontal,15).frame(minWidth:114,minHeight:60,alignment:.leading)
                .tile(selected ? .roseBG : .panel).overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? Color.pinky.opacity(0.7) : Color.clear))
        }.buttonStyle(HoverButton())
    }
}
struct EpisodeButton:View {
    let name:String
    var locked:Bool
    var selected:Bool
    var action:()->Void
    @State var hover = false
    var body:some View {
        Button(action:action) {
            HStack(spacing:4) {
                if locked {Image(systemName:"lock.fill").font(.system(size:10))}
                if selected {Image(systemName:"play.fill").font(.system(size:10))}
                Text(name).lineLimit(1)
            }.padding(.horizontal,5).frame(maxWidth:.infinity).frame(height:38)
                .label(13,.medium,locked ? .faint : (selected || hover) ? .roseText : .ink)
                .tile(selected || hover ? .roseBG : .panel,8)
        }.buttonStyle(.plain).onHover{hover = $0}.help(locked ? "\(name) · 在原站查看" : name)
    }
}
struct StatusButton:View {
    @EnvironmentObject var app:Store
    let card:Card
    var status:Shelf? {app.lib.entries[card.key]?.status}
    var body:some View {
        Menu {
            ForEach(Shelf.allCases,id:\.self) {s in Button((status == s ? "✓ " : "")+s.rawValue){app.status(s,for:card)}}
            if status != nil {Divider();Button("取消追番"){app.status(nil,for:card)}}
        } label:{
            HStack(spacing:6) {
                Image(systemName:status == nil ? "plus" : "heart.fill")
                Text(status?.rawValue ?? "追番")
                Image(systemName:"chevron.down").font(.system(size:9))
            }.label(14,.semibold,.roseText).frame(width:98,height:38).background(Color.roseBG).clipShape(Capsule())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}
