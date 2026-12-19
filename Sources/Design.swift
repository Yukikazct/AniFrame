import SwiftUI
import ImageIO

extension NSColor {
    convenience init(hex:Int) {
        self.init(srgbRed:CGFloat((hex>>16)&255)/255, green:CGFloat((hex>>8)&255)/255, blue:CGFloat(hex&255)/255,alpha:1)
    }
}
extension Color {
    init(_ code:Int) {self.init(nsColor:NSColor(hex:code))}
    init(_ light:Int,_ dark:Int) {
        self.init(nsColor:NSColor(name:nil) {appearance in
            NSColor(hex:appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light)
        })
    }
    static let pinky = Color(0xFB5687,0xFF769F)
    static let roseText = Color(0xE84478,0xFF86AA)
    static let roseBG = Color(0xFFEBF2,0x432532)
    static let ink = Color(0x222432,0xF8F8FA)
    static let sub = Color(0x737887,0xAFB2BF)
    static let faint = Color(0x9499A7,0x9398A4)
    static let surface = Color(0xffffff,0x191A1F)
    static let panel = Color(0xF6F7FA,0x24262D)
    static let side = Color(0xF8F9FB,0x202128)
    static let line = Color(0xEBEDF2,0x35373F)
    static let gold = Color(0xF79F29,0xFFBE54)
    static let sky = Color(0x12A7D6,0x51CEF6)
}
extension View {
    func round(_ r:CGFloat) -> some View {clipShape(RoundedRectangle(cornerRadius:r,style:.continuous))}
    func label(_ size:CGFloat = 13,_ weight:Font.Weight = .medium,_ color:Color = .ink) -> some View {
        self.font(.system(size:size,weight:weight)).foregroundColor(color)
    }
    func tile(_ fill:Color = .panel,_ radius:CGFloat = 10) -> some View {background(fill).round(radius)}
}
struct HoverButton: ButtonStyle {
    var accent = false
    func makeBody(configuration:Configuration) -> some View {
        HoverContent(configuration:configuration,accent:accent)
    }
    struct HoverContent: View {
        let configuration:ButtonStyle.Configuration
        let accent:Bool
        @State private var over = false
        func cursor(_ v:Bool) {over = v}
        var body: some View {
            configuration.label.contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.62 : (over && !accent ? 0.79 : 1))
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .onHover(perform:cursor)
        }
    }
}
struct ActionPill: View {
    var name:String
    var icon:String
    var filled = false
    var action:()->Void
    @State private var over = false
    var body: some View {
        Button(action:action) {
            HStack(spacing:6) {
                if !icon.isEmpty {Image(systemName:icon).font(.system(size:13,weight:.semibold))}
                Text(name).lineLimit(1)
            }.label(14,.semibold,filled ? .white : .roseText)
            .padding(.horizontal,18).frame(height:38)
            .background(filled ? Color.pinky : Color.roseBG).clipShape(Capsule())
            .brightness(over ? -0.035 : 0)
        }.buttonStyle(.plain).onHover{over = $0}
    }
}
struct IconTap: View {
    var icon:String
    var help:String
    var size:CGFloat = 16
    var color:Color = .sub
    var action:()->Void
    @State private var hover = false
    var body: some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:size,weight:.medium))
                .foregroundColor(hover ? .pinky : color)
                .frame(width:32,height:32).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help).onHover{hover = $0}
    }
}
struct Chip: View {
    var name:String
    var on:Bool
    var compact = false
    var action:()->Void
    @State private var over = false
    var body: some View {
        Button(action:action) {
            Text(name).lineLimit(1).fixedSize()
                .label(compact ? 12 : 13,on ? .semibold : .medium,on || over ? .roseText : .sub)
                .padding(.horizontal,compact ? 10 : 13).frame(height:compact ? 26 : 30)
                .background(on ? Color.roseBG : (over ? Color.panel : Color.clear))
                .clipShape(Capsule()).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{over = $0}
    }
}
struct BlockTitle<Trailing:View>: View {
    let title:String
    var symbol = ""
    @ViewBuilder var trailing:()->Trailing
    var body: some View {
        HStack(spacing:9) {
            if !symbol.isEmpty {Image(systemName:symbol).label(18,.semibold,.pinky)}
            Text(title).label(20,.bold)
            Spacer()
            trailing()
        }
    }
}
struct StateHint: View {
    var icon:String
    var title:String
    var detail:String = ""
    var body: some View {
        VStack(spacing:10) {
            if icon.isEmpty {ProgressView().controlSize(.regular).padding(6)}
            else {Image(systemName:icon).label(29,.regular,.pinky).padding(18).background(Color.roseBG).clipShape(Circle())}
            Text(title).label(15,.semibold)
            if !detail.isEmpty {Text(detail).label(13,.regular,.sub).multilineTextAlignment(.center)}
        }.frame(maxWidth:.infinity).padding(.vertical,36)
    }
}
enum Artwork {
    static let memory: NSCache<NSString,CGImage> = {
        let cache = NSCache<NSString,CGImage>()
        cache.totalCostLimit = 90*1024*1024
        return cache
    }()
    static let session:URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        cfg.urlCache = URLCache(memoryCapacity:12*1024*1024,diskCapacity:120*1024*1024,directory:FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("app.fanyu.mac/art"))
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 15
        cfg.httpMaximumConnectionsPerHost = 5
        return URLSession(configuration:cfg)
    }()
    static func load(_ urlText:String,hero:Bool) async -> CGImage? {
        let key = (urlText+(hero ? ":lg":"")) as NSString
        if let hit = memory.object(forKey:key) {return hit}
        guard let url = URL(string:urlText.https),url.scheme=="https" else {return nil}
        let canScale = url.host?.hasSuffix(".hdslb.com") == true && url.query == nil && !urlText.contains("@")
        var urls = [url]
        if canScale,let small = URL(string:url.absoluteString+(hero ? "@1440w.webp" : "@440w.webp")) {urls.insert(small,at:0)}
        for u in urls {
            if Task.isCancelled {return nil}
            var req = URLRequest(url:u,cachePolicy:.returnCacheDataElseLoad)
            if canScale {req.setValue(Bili.referer,forHTTPHeaderField:"Referer")}
            guard let (data,resp) = try? await session.data(for:req),(resp as? HTTPURLResponse)?.statusCode == 200,
                  data.count < 12*1024*1024, let src = CGImageSourceCreateWithData(data as CFData,nil) else {continue}
            let opts: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:hero ? 1600 : 600,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true]
            if let bitmap = CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary) {
                let im = bitmap
                memory.setObject(im,forKey:key,cost:bitmap.bytesPerRow*bitmap.height)
                return im
            }
        }
        return nil
    }
}
struct Art: View {
    let url:String
    var hero = false
    @State private var image:NSImage?
    @State private var loaded = ""
    var body: some View {
        GeometryReader {g in
            ZStack {
                LinearGradient(colors:[Color(0xFCE9F1,0x393440),Color(0xE7ECFA,0x292934)],startPoint:.topLeading,endPoint:.bottomTrailing)
                if let image,loaded == url {
                    Image(nsImage:image).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height)
                } else {
                    Image(systemName:"play.tv").font(.system(size:min(g.size.height*0.32,25))).foregroundColor(.pinky.opacity(0.6))
                }
            }.frame(width:g.size.width,height:g.size.height).clipped()
        }.task(id:url) {
            if let picture = await Artwork.load(url,hero:hero),!Task.isCancelled {image = NSImage(cgImage:picture,size:.zero);loaded = url}
        }
    }
}
struct ScoreLabel:View {
    var score:Double
    var size:CGFloat = 13
    var color:Color = .gold
    var body: some View {
        HStack(spacing:3) {
            Image(systemName:"star.fill").font(.system(size:size*0.81))
            Text(String(format:"%.1f",score)).font(.system(size:size,weight:.bold,design:.rounded))
        }.foregroundColor(color).fixedSize()
    }
}
struct Poster: View {
    @EnvironmentObject var app:Store
    let card:Card
    var caption:String = ""
    var badge:String = ""
    var progress:Double? = nil
    var resume = false
    @State private var hover = false
    var body: some View {
        Button {app.open(card,resume:resume)} label:{
            VStack(alignment:.leading,spacing:6) {
                Color.panel.aspectRatio(0.722,contentMode:.fit)
                    .overlay(Art(url:card.cover).scaleEffect(hover ? 1.045 : 1))
                    .overlay(alignment:.bottom) {
                        LinearGradient(colors:[.clear,.black.opacity(0.62)],startPoint:.top,endPoint:.bottom).frame(height:56)
                    }
                    .overlay(alignment:.bottom) {
                        HStack(spacing:3) {
                            Text(card.note).label(11,.medium,.white).lineLimit(1)
                            Spacer(minLength:1)
                            if let score = card.score,score > 0 {ScoreLabel(score:score,size:14,color:Color(0xFFCC65))}
                        }.padding(.horizontal,9).padding(.bottom,8)
                    }
                    .overlay(alignment:.topLeading) {
                        if !badge.isEmpty {
                            Text(badge).label(11,.semibold,.white).padding(.horizontal,7).padding(.vertical,4).tile(.pinky,6).padding(7)
                        }
                    }
                    .overlay(alignment:.bottomLeading) {
                        if let progress {GeometryReader {g in Color.pinky.frame(width:g.size.width*progress)}.frame(height:3)}
                    }
                    .overlay {if hover {Image(systemName:"play.fill").label(17,.bold,.white).frame(width:44,height:44).background(Color.black.opacity(0.46)).clipShape(Circle())}}
                    .round(11).padding(.bottom,3)
                Text(card.title).label(14,.semibold,hover ? .roseText : .ink).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                Text(caption.isEmpty ? (card.info.isEmpty ? card.subtitle : card.info) : caption)
                    .label(12,.regular,.sub).lineLimit(1).frame(height:16)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover {v in withAnimation(.easeOut(duration:0.17)) {hover = v}}
        .help(card.title)
        .contextMenu {
            Button("查看选集") {app.open(card)}
            Menu("追番状态") {
                ForEach(Shelf.allCases,id:\.self){s in Button(s.rawValue){app.status(s,for:card)}}
                if app.lib.entries[card.key]?.status != nil {Button("移除追番"){app.status(nil,for:card)}}
            }
            Button("我的评分"){app.rating = card}
        }
    }
}
struct GridItems: View {
    var cards:[Card]
    var columns:Int
    var body:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:17,alignment:.top),count:columns),spacing:23) {
            ForEach(cards) {c in Poster(card:c).id(c.id)}
        }
    }
}
