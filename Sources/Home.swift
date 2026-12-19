import SwiftUI

struct Home: View {
    @EnvironmentObject var app:Store
    let columns:Int
    var body: some View {
        VStack(alignment:.leading,spacing:25) {
            HStack(spacing:24) {
                Feature()
                Chart().frame(width:columns >= 6 ? 265 : 228)
            }.frame(height:columns >= 6 ? 287 : 258)
            VStack(alignment:.leading,spacing:16) {
                HStack(spacing:5) {
                    Image(systemName:"flame.fill").label(19,.bold,.pinky)
                    Text("热门番剧").label(20,.bold).padding(.trailing,10)
                    ForEach(Array(["精选","最近更新","免费专区","国创"].enumerated()),id:\.offset){i,tag in
                        Chip(name:tag,on:app.homeTab == i){app.changeTab(i)}
                    }
                    Spacer()
                    Button {
                        var f = IndexFilter()
                        if app.homeTab == 2 {f.free = true}
                        if app.homeTab == 3 {f.region = 4}
                        if app.homeTab == 1 {f.sort = 0}
                        app.indexFilter = f;app.fetchIndex(reset:true);app.navigate(.index)
                    } label:{HStack(spacing:4){Text("全部番剧");Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))}.label(13,.medium,.sub)}.buttonStyle(HoverButton())
                }
                if app.homeTab == 0 {
                    GridItems(cards:featured,columns:columns)
                } else if !app.updateError.isEmpty {
                    Button {app.changeTab(app.homeTab)} label:{StateHint(icon:"arrow.clockwise",title:app.updateError,detail:"点击重试")}.buttonStyle(HoverButton())
                } else if app.updated.isEmpty {StateHint(icon:"",title:"正在更新番剧…")}
                else {GridItems(cards:app.updated,columns:columns)}
            }
        }
    }
    var featured:[Card] {
        let first:[Int64] = [41410,26801,43164,3398,21542,34430,36198,1660,1699,39462,2572,1173]
        return first.compactMap{id in Catalog.selection.first(where:{$0.sid == id})} + Catalog.selection.filter{!first.contains($0.sid ?? 0)}
    }
}
struct Feature: View {
    @EnvironmentObject var app:Store
    @State private var index = 0
    @State private var hover = false
    private var picks:[Card] {Array(Catalog.selection.prefix(5))}
    var body:some View {
        GeometryReader {g in
            if picks.indices.contains(index) {
                let card = picks[index]
                let followed = app.lib.entries[card.key]?.status != nil
                ZStack(alignment:.leading) {
                    let base = Color([0x402844,0x423133,0x332350,0x142E56,0x262E44][index])
                    base
                    HStack(spacing:0) {
                        Spacer(minLength:0)
                        Art(url:card.wide,hero:true)
                            .frame(width:g.size.width*0.83,height:g.size.height)
                            .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.42)],startPoint:.leading,endPoint:.trailing))
                    }
                    LinearGradient(stops:[.init(color:base.opacity(0.94),location:0),.init(color:base.opacity(0.66),location:0.27),.init(color:.clear,location:0.69)],startPoint:.leading,endPoint:.trailing)
                    LinearGradient(colors:[.clear,.black.opacity(0.36)],startPoint:.center,endPoint:.bottom)
                    VStack(alignment:.leading,spacing:0) {
                        HStack(spacing:5) {
                            Image(systemName:"sparkles").font(.system(size:12))
                            Text("编辑精选").kerning(1.2)
                        }.label(12,.semibold,.white).padding(.horizontal,11).frame(height:26).background(.white.opacity(0.18)).clipShape(Capsule())
                        Spacer()
                        Text(card.title).font(.system(size:g.size.width<590 ? 29 : 35,weight:.heavy)).lineLimit(1).foregroundColor(.white)
                            .shadow(color:.black.opacity(0.14),radius:5,x:1,y:3)
                        HStack(spacing:11) {
                            if let score = card.score {ScoreLabel(score:score,size:15,color:Color(0xFFD172))}
                            Text(card.note)
                            Divider().overlay(.white.opacity(0.6)).frame(height:12)
                            Text(card.genres.prefix(3).joined(separator:"  "))
                        }.label(13,.medium,.white).padding(.top,10)
                        Text(card.subtitle).label(14,.medium,.white.opacity(0.85)).padding(.top,10)
                        Spacer()
                        HStack(spacing:10) {
                            ActionPill(name:"选集播放",icon:"play.fill",filled:true) {app.open(card)}
                            Button {app.status(followed ? nil : .wish,for:card)} label:{
                                HStack(spacing:6) {Image(systemName:followed ? "checkmark" : "plus");Text(followed ? "已追番" : "追番")}
                                    .label(14,.semibold,.white).padding(.horizontal,17).frame(height:38)
                                    .background(.white.opacity(0.2)).clipShape(Capsule())
                            }.buttonStyle(HoverButton())
                        }
                    }.padding(.vertical,27).padding(.horizontal,28)
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            HStack(spacing:5) {
                                ForEach(picks.indices,id:\.self) {i in
                                    Button {index = i} label:{
                                        Capsule().fill(Color.white.opacity(i == index ? 1 : 0.58)).frame(width:i == index ? 18 : 6,height:6).frame(height:22)
                                    }.buttonStyle(.plain).help(picks[i].title)
                                }
                            }.padding(.horizontal,12).background(.black.opacity(0.16)).clipShape(Capsule())
                        }
                    }.padding(.trailing,19).padding(.bottom,17)
                    if hover {
                        HStack {Spacer()
                            Button {index = (index+1)%picks.count} label:{
                                Image(systemName:"chevron.right").label(14,.semibold,.white).frame(width:30,height:42).tile(.black.opacity(0.28),9)
                            }.buttonStyle(.plain).padding(.trailing,10).help("下一部")
                        }
                    }
                }.frame(width:g.size.width,height:g.size.height).round(17)
                    .contentShape(Rectangle()).onTapGesture{app.open(card)}.onHover{hover = $0}
            }
        }
    }
}
struct Chart: View {
    @EnvironmentObject var app:Store
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            Button {
                var f = IndexFilter();f.sort = 4;app.indexFilter = f
                app.fetchIndex(reset:true);app.navigate(.index)
            } label:{
                HStack(spacing:7) {
                    Image(systemName:"trophy.fill").label(17,.semibold,.gold)
                    Text("精选高分榜").label(17,.bold)
                    Spacer()
                    Image(systemName:"chevron.right").label(12,.semibold,.sub)
                }.contentShape(Rectangle())
            }.buttonStyle(HoverButton()).help("查看全部高分番剧")
            ForEach(Array(ranked.prefix(4).enumerated()),id:\.offset) {index,card in
                Spacer(minLength:4)
                Button {app.open(card)} label:{
                    HStack(spacing:10) {
                        Text("\(index+1)").italic().font(.system(size:19,weight:.black,design:.rounded))
                            .foregroundColor([Color(0xFF537A),Color(0xFF8B48),Color(0xEEAF47),Color.faint][index]).frame(width:15)
                        Art(url:card.cover).frame(width:35,height:46).round(6)
                        VStack(alignment:.leading,spacing:5) {
                            Text(card.title).label(13,.semibold).lineLimit(1)
                            if let n = card.votes {Text(votesText(n)).label(11,.regular,.faint)}
                        }
                        Spacer(minLength:0)
                        Text(String(format:"%.1f",card.score ?? 0)).font(.system(size:16,weight:.bold,design:.rounded)).foregroundColor(.gold)
                    }.contentShape(Rectangle())
                }.buttonStyle(HoverButton())
            }
        }.padding(.vertical,3)
    }
    var ranked:[Card] {
        Catalog.selection.sorted {a,b in a.score == b.score ? (a.votes ?? 0) > (b.votes ?? 0) : (a.score ?? 0) > (b.score ?? 0)}
    }
}
struct BrowserPage: View {
    @EnvironmentObject var app:Store
    let columns:Int
    @State var moreStyles = false
    var f:IndexFilter {app.indexFilter}
    var body: some View {
        BlockTitle(title:"番剧索引") {
            Picker("",selection:$app.indexFilter.region) {Text("番剧").tag(1);Text("国创").tag(4)}
                .labelsHidden().pickerStyle(.segmented).frame(width:135)
        }
        VStack(alignment:.leading,spacing:9) {
            HStack(alignment:.top,spacing:6) {
                category("题材")
                LazyVGrid(columns:[GridItem(.adaptive(minimum:49),spacing:3)],alignment:.leading,spacing:5) {
                    ForEach(Array(IndexFilter.genres.prefix(moreStyles ? 99 : 8)),id:\.0) {g in
                        Chip(name:g.1,on:f.genre == g.0,compact:true){app.indexFilter.genre = g.0}
                    }
                }
                Spacer(minLength:0)
                Button {moreStyles.toggle()} label:{Label(moreStyles ? "收起" : "更多",systemImage:moreStyles ? "chevron.up":"chevron.down").label(12,.medium,.sub)}.buttonStyle(HoverButton()).frame(height:26)
            }
            HStack(spacing:6) {
                category("年份")
                Chip(name:"全部",on:f.year == -1,compact:true){app.indexFilter.year = -1}
                ForEach(0..<6,id:\.self) {n in
                    let y = IndexFilter.thisYear-n
                    Chip(name:"\(String(y))",on:f.year == y,compact:true){app.indexFilter.year = y}
                }
                Menu(f.year != -1 && f.year<IndexFilter.thisYear-5 ? String(f.year) : "更早") {
                    ForEach(Array((1970...IndexFilter.thisYear-6).reversed()),id:\.self) {y in Button(String(y)){app.indexFilter.year = y}}
                }.menuStyle(.borderlessButton).frame(width:65)
            }
            HStack(spacing:6) {
                category("评分")
                ForEach([0.0,9.8,9.5,9.0,8.0,7.0],id:\.self) {s in
                    Chip(name:s == 0 ? "全部" : String(format:"%.1f+",s),on:f.minScore == s,compact:true){app.indexFilter.minScore = s}
                }
            }
            HStack(spacing:6) {
                category("状态")
                ForEach([(-1,"全部"),(0,"连载中"),(1,"已完结")],id:\.0){v in
                    Chip(name:v.1,on:f.finished == v.0,compact:true){app.indexFilter.finished = v.0}
                }
                Toggle("仅看 B 站免费",isOn:$app.indexFilter.free).toggleStyle(.checkbox).padding(.leading,15).label(12,.medium,.sub)
                Spacer()
                Button("重置筛选"){app.indexFilter = IndexFilter()}.buttonStyle(.plain).label(12,.medium,.roseText)
            }
        }.padding(17).tile(.side,14)
        .onChange(of:app.indexFilter){_ in app.fetchIndex(reset:true)}
        HStack(spacing:2) {
            ForEach(IndexFilter.sorts,id:\.0) {v in Chip(name:v.1,on:f.sort == v.0){app.indexFilter.sort = v.0}}
            Spacer()
            Text("数据来自哔哩哔哩").label(11,.regular,.faint)
        }
        GridItems(cards:app.indexResults,columns:columns)
        HStack {
            Spacer()
            if app.indexLoading {ProgressView().controlSize(.small)}
            else if !app.indexError.isEmpty {ActionPill(name:"\(app.indexError) · 重试",icon:"arrow.clockwise"){app.fetchIndex(reset:false)}}
            else if app.indexMore {ActionPill(name:app.indexResults.isEmpty ? "继续查找符合条件的番剧" : "加载更多",icon:"chevron.down"){app.fetchIndex(reset:false)}}
            else {Text(app.indexResults.isEmpty ? "没有符合条件的番剧" : "已显示全部结果").label(13,.regular,.sub)}
            Spacer()
        }
    }
    func category(_ s:String) -> some View {Text(s).label(12,.medium,.sub).frame(width:42,height:26,alignment:.leading)}
}
struct WeekPage: View {
    @EnvironmentObject var app: Store
    let columns: Int
    private var today: Int { app.days.firstIndex(where: \.today) ?? 0 }
    private var upcoming: Bool { app.selectedDay >= today }

    var body: some View {
        BlockTitle(title:"每周放送") {
            if today > 0 {
                Chip(name:"往期回顾", on:!upcoming) { app.selectedDay = today - 1 }
                Chip(name:"今天及以后", on:upcoming) { app.selectedDay = today }
            }
            Text("哔哩哔哩 · 本地时间").label(12,.regular,.faint)
            if app.weekLoading {
                ProgressView().controlSize(.small).frame(width:32,height:32)
            } else {
                IconTap(icon:"arrow.clockwise",help:"刷新放送表") { app.fetchWeek() }
            }
        }
        .task {
            // Refresh only while this page is visible. The clock runs locally.
            app.fetchWeek()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
                app.fetchWeek()
            }
        }
        if app.days.isEmpty {
            StateHint(icon:app.weekError.isEmpty ? "" : "wifi.exclamationmark",title:app.weekError.isEmpty ? "正在加载放送表…" : app.weekError)
        } else {
            if !app.weekError.isEmpty {
                Text("放送表刷新失败，仍显示上次的排期").label(12,.medium,.sub)
            }
            if upcoming {
                NextRelease(days:app.days)
            }
            HStack(spacing:10) {
                ForEach(upcoming ? today..<app.days.count : 0..<today, id:\.self) { i in
                    let day = app.days[i]
                    let on = app.selectedDay == i
                    Button { app.selectedDay = i } label:{
                        VStack(spacing:5) {
                            Text(day.today ? "今天" : "周" + ["日","一","二","三","四","五","六"][day.weekday % 7]).label(14,.semibold,on ? .white : .ink)
                            Text(day.date).label(12,.regular,on ? .white : .sub)
                        }.frame(maxWidth:.infinity).frame(height:58).tile(on ? .pinky : .panel,12)
                    }.buttonStyle(HoverButton())
                }
            }
            if app.days.indices.contains(app.selectedDay) {
                let events = app.days[app.selectedDay].events
                if events.isEmpty { StateHint(icon:"calendar",title:"当天暂无排期") }
                else {
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:17,alignment:.top),count:columns),spacing:23) {
                        ForEach(events) { event in
                            if event.countdown(at:Date()) != nil {
                                TimelineView(.periodic(from:.now, by:1)) { context in
                                    poster(event, at:context.date)
                                }
                            } else { poster(event, at:Date()) }
                        }
                    }
                }
            }
        }
    }

    private func poster(_ event: Airing, at now: Date) -> some View {
        let caption = [event.delayed ? "" : event.time, event.status(at:now)].filter { !$0.isEmpty }.joined(separator:" · ")
        return Poster(card:event.card, caption:caption, badge:event.countdown(at:now) ?? "")
    }
}

private struct NextRelease: View {
    @EnvironmentObject var app: Store
    let days: [DayList]

    var body: some View {
        TimelineView(.periodic(from:.now, by:1)) { context in
            if let event = Airing.next(in:days, at:context.date),
               let date = event.date, let countdown = event.countdown(at:context.date) {
                Button { app.open(event.card) } label:{
                    HStack(spacing:15) {
                        Art(url:event.card.cover).frame(width:44,height:60).round(7)
                        VStack(alignment:.leading,spacing:7) {
                            HStack(spacing:8) {
                                Text("即将更新").label(12,.semibold,.roseText)
                                Text(date,format:.dateTime.month(.twoDigits).day(.twoDigits))
                                Text(event.time)
                            }.label(12,.medium,.sub)
                            Text([event.card.title,event.card.note].filter { !$0.isEmpty }.joined(separator:" · "))
                                .label(17,.bold).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName:"timer").label(19,.semibold,.roseText)
                        Text(countdown).font(.system(size:26,weight:.bold,design:.rounded))
                            .monospacedDigit().foregroundColor(.roseText).fixedSize()
                        Image(systemName:"chevron.right").label(12,.semibold,.roseText)
                    }.padding(.vertical,12).padding(.horizontal,17).tile(.roseBG,14)
                }.buttonStyle(HoverButton()).help("查看番剧详情")
            }
        }
    }
}
