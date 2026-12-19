import Foundation
import ImageIO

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
