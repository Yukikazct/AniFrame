import SwiftUI

private func bytesLabel(_ n:Int64) -> String {
    ByteCountFormatter.string(fromByteCount:max(0,n),countStyle:.file)
}

struct OfflinePage:View {
    @EnvironmentObject var app:Store
    @ObservedObject var library:OfflineLibrary
    @State private var filter = 0
    @State private var removing:OfflineItem?
    private var ready:[OfflineItem] {library.items.filter{$0.status == .ready}}
    private var pending:[OfflineItem] {library.items.filter{$0.status == .queued || $0.status == .downloading}}
    private var list:[OfflineItem] {
        switch filter {
        case 1:return ready
        case 2:return pending
        case 3:return library.items.filter{$0.status == .failed}
        default:return library.items
        }
    }
    var body:some View {
        BlockTitle(title:"离线缓存",symbol:"arrow.down.circle.fill") {
            if !library.items.isEmpty {
                Text("已完成 \(ready.count) 集  ·  "+bytesLabel(library.items.reduce(0){$0 + $1.bytes}))
                    .label(13,.medium,.sub)
            }
        }
        if library.items.isEmpty {
            StateHint(icon:"arrow.down.to.line",title:"还没有缓存的剧集",detail:"在番剧详情页选择「缓存选集」，或在播放时点顶部下载图标。\n完成后可以在这里断网播放。")
            ActionPill(name:"去发现",icon:"play.fill",filled:true){app.navigate(.home)}.frame(maxWidth:.infinity)
        } else {
            HStack(spacing:4) {
                ForEach(["全部","已完成","缓存中","失败"].indices,id:\.self) {i in
                    Chip(name:["全部","已完成","缓存中","失败"][i],on:filter == i){filter = i}
                }
                Spacer()
                if !pending.isEmpty {
                    Text("还剩 \(pending.count) 集 · 请保持应用运行").label(12,.regular,.sub)
                }
            }.padding(7).tile(.side)
            if list.isEmpty {
                StateHint(icon:"tray",title:"没有符合条件的任务")
            } else {
                let groups = Dictionary(grouping:list,by:{$0.card.key})
                let order = list.reversed().map(\.card.key).reduce(into:[String]()){if !$0.contains($1) {$0.append($1)}}
                ForEach(order,id:\.self) {key in
                    if let entries = groups[key],let first = entries.first {
                        VStack(alignment:.leading,spacing:13) {
                            HStack(alignment:.center,spacing:13) {
                                Art(url:first.card.cover).frame(width:44,height:59).round(7)
                                VStack(alignment:.leading,spacing:5) {
                                    Text(first.card.title).label(16,.bold).lineLimit(1)
                                    Text("\(entries.count) 集  ·  "+bytesLabel(entries.reduce(0){$0+$1.bytes})).label(12,.medium,.sub)
                                }
                                Spacer()
                                if let last = app.lib.history[key],
                                   let recent = entries.first(where:{$0.status == .ready && $0.episode.id == last.episode.id}),last.resume > 0 {
                                    ActionPill(name:"继续观看",icon:"play.fill"){app.playCached(recent)}
                                }
                            }
                            LazyVStack(spacing:1) {
                                ForEach(entries.sorted{($0.episode.number ?? Int.max) < ($1.episode.number ?? Int.max)}) {row in
                                    offlineRow(row)
                                }
                            }.tile(.panel,12)
                        }
                    }
                }
            }
        }
        Color.clear.frame(height:1)
            .onAppear{library.checkAvailability()}
            .alert("删除此集的离线缓存？",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) { item in
                Button("取消",role:.cancel){}
                Button("删除",role:.destructive){app.removeCache(item)}
            } message:{item in Text(item.card.title+" · "+item.episode.name+"\n将释放 "+bytesLabel(item.bytes)+"，保留追番和播放进度。")}
    }
    private func offlineRow(_ row:OfflineItem) -> some View {
        HStack(spacing:13) {
            Button {app.playCached(row)} label:{
                HStack(spacing:12) {
                    Image(systemName: row.status == .ready ? "play.circle.fill" : row.status == .failed ? "exclamationmark.circle" : "arrow.down.circle")
                        .label(21,.medium,row.status == .ready ? .roseText : .sub)
                    VStack(alignment:.leading,spacing:5) {
                        Text(row.episode.name).label(13,.semibold).lineLimit(1)
                        let info = [row.provider,row.quality,row.duration > 0 ? clockText(row.duration) : "",row.bytes > 0 ? bytesLabel(row.bytes) : ""]
                        Text(info.filter{!$0.isEmpty}.joined(separator:" · ")).label(12,.regular,.sub).lineLimit(1)
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(HoverButton()).disabled(row.status != .ready)
            switch row.status {
            case .ready:
                Button("播放"){app.playCached(row)}.buttonStyle(.plain).label(13,.semibold,.roseText)
                IconTap(icon:"trash",help:"删除缓存",size:14){removing = row}
            case .failed:
                Text(row.message).lineLimit(2).label(12,.regular,.sub).frame(maxWidth:228,alignment:.trailing).help(row.message)
                Button("重试"){app.retryCache(row)}.buttonStyle(.plain).label(13,.semibold,.roseText)
                IconTap(icon:"xmark",help:"移除任务",size:13){app.removeCache(row)}
            case .queued,.downloading:
                if row.status == .queued {Text("排队中").label(12,.medium,.sub)}
                else if row.progress > 0 {
                    ProgressView(value:row.progress).frame(width:130)
                    Text("\(Int(row.progress*100))%").label(12,.semibold,.roseText).monospacedDigit().frame(width:38)
                } else {
                    ProgressView().controlSize(.small)
                    Text("缓存中").label(12,.medium,.sub)
                }
                IconTap(icon:"xmark.circle",help:"取消缓存"){app.removeCache(row)}
            }
        }.padding(.horizontal,15).frame(height:60)
    }
}

struct CachePicker:View {
    @EnvironmentObject var app:Store
    @Environment(\.dismiss) var dismiss
    @ObservedObject var library:OfflineLibrary
    let source:ShowSource
    @State private var selection:Set<Int> = []
    @State private var eligible:[Int] = []
    @State private var loading = true
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("缓存选集").label(19,.bold)
                Spacer()
                IconTap(icon:"xmark",help:"关闭"){dismiss()}
            }
            Text(source.title+"  ·  "+(app.autoPick ? "自动优选高清" : source.provider)).label(14,.semibold).lineLimit(1)
            HStack {
                Text("可缓存 \(eligible.count) 集").label(12,.medium,.sub)
                Spacer()
                Button("前 3 集"){selection = Set(eligible.prefix(3))}.disabled(eligible.count <= 3)
                Button(selection.count == eligible.count && !eligible.isEmpty ? "取消全选":"全选") {
                    selection = selection.count == eligible.count ? [] : Set(eligible)
                }.disabled(eligible.isEmpty)
            }.buttonStyle(.plain).label(13,.semibold,.roseText)
            ScrollView {
                if loading {ProgressView("正在匹配剧集…").padding(30)}
                else if eligible.isEmpty {
                    StateHint(icon:"tray",title:"没有新的可缓存剧集",detail:"已加入的剧集可以在「离线缓存」中查看。\n也可返回详情，切换到支持缓存的来源。")
                } else {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:104),spacing:9)],spacing:9) {
                        ForEach(eligible,id:\.self) {idx in
                            let ep = source.episodes[idx]
                            let title = ep.number.map{"第 \($0) 集"} ?? ep.name
                            EpisodeButton(name:title,locked:false,selected:selection.contains(idx)) {
                                if !selection.insert(idx).inserted {selection.remove(idx)}
                            }.help(ep.name)
                        }
                    }
                }
            }.frame(height:225)
            Divider()
            HStack {
                Text("仅缓存你有权保存的内容。\n缓存需要流量和本机空间，请保持应用运行。").label(12,.regular,.sub).lineSpacing(3)
                Spacer()
                ActionPill(name:selection.isEmpty ? "请选择剧集" : "缓存 \(selection.count) 集",icon:"arrow.down.to.line",filled:true){
                    app.cacheEpisodes(source,indices:Array(selection))
                    dismiss()
                }.disabled(selection.isEmpty).opacity(selection.isEmpty ? 0.48 : 1)
            }
        }.padding(23).frame(width:548).background(Color.surface)
        .task {
            var seen = Set(library.items.map(\.key))
            var ids:[Int] = []
            for i in source.episodes.indices {
                if i % 40 == 0 {await Task.yield()}
                if Task.isCancelled {return}
                if app.canCache(source,i),seen.insert(app.episodeKey(source,i)).inserted {ids.append(i)}
            }
            eligible = ids
            loading = false
        }
    }
}

struct CacheControl:View {
    @EnvironmentObject var app:Store
    @ObservedObject var library:OfflineLibrary
    @ObservedObject var p:Playback
    @State private var confirm = false
    var body:some View {
        if p.isOffline {
            Label("离线",systemImage:"checkmark.circle.fill").label(12,.semibold,.pinky)
        } else if let item = library.item(for:p.key) {
            switch item.status {
            case .ready:IconTap(icon:"checkmark.circle.fill",help:"已缓存，打开离线缓存",color:.pinky){app.navigate(.offline)}
            case .failed:IconTap(icon:"arrow.clockwise",help:"重试缓存",color:.pinky){app.retryCache(item)}
            case .queued,.downloading:
                Menu {
                    Button("查看离线缓存"){app.navigate(.offline)}
                    Button("取消缓存"){app.removeCache(item)}
                } label:{
                    Text(item.status == .queued ? "排队中" : item.progress > 0 ? "\(Int(item.progress*100))%" : "缓存中").label(12,.semibold,.pinky)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        } else if !p.source.id.hasPrefix("file:") {
            IconTap(icon:"arrow.down.circle",help:"缓存当前集",color:.white) {
                if p.source.provider == biliName {app.toast("此线路未提供离线下载授权，请换一条可缓存的线路")}
                else {confirm = true}
            }.alert("缓存当前集？",isPresented:$confirm) {
                Button("取消",role:.cancel){}
                Button("开始缓存"){app.cache(p)}
            } message:{Text(p.card.title+" · "+p.ep.name+"\n仅缓存你有权保存的内容，下载期间请保持应用运行。")}
        }
    }
}
