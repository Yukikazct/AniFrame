import SwiftUI
import AVFoundation

@MainActor func runUIChecks(_ controller:FanApp) async {
    let app = controller.store
    let w = controller.window!
    let base = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/captures")
    try? FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
    func pause(_ s:Double) async {try? await Task.sleep(nanoseconds:UInt64(s*1e9))}
    func log(_ s:String) {print("QA:",s);fflush(stdout)}
    func capture(_ name:String) {
        guard let v = w.contentView,let image = v.bitmapImageRepForCachingDisplay(in:v.bounds) else {return}
        v.cacheDisplay(in:v.bounds,to:image)
        try? image.representation(using:.png,properties:[:])?.write(to:base.appendingPathComponent(name+".png"))
        log(name+" "+v.bounds.debugDescription)
    }
    if CommandLine.arguments.contains("--manual") {return}
    app.lib = Library()
    if CommandLine.arguments.contains("--watch") {
        app.open(Catalog.selection[0],resume:true)
        return
    }
    w.setContentSize(NSSize(width:1240,height:820));w.center()
    await pause(3)
    capture("home")
    log("home drag region=\(WindowChecks.verify(w,playing:false))")
    app.navigate(.index)
    await pause(2)
    capture("index")
    app.indexFilter.genre = 10018;app.indexFilter.minScore = 9.5
    await pause(2)
    log("filter hits \(app.indexResults.count)")
    app.navigate(.week)
    await pause(1.8)
    capture("week")
    app.search("葬送的芙莉莲")
    for _ in 1...75 where app.busy {await pause(0.15)}
    await pause(1)
    capture("results")
    log(app.groups.map{"\($0.card.title) \($0.sources.count)"}.joined(separator:"  "))
    guard let first = app.groups.first else {log("FAILED empty search");NSApp.terminate(nil);return}
    app.open(first.card)
    await pause(1)
    capture("detail")
    let rating = Review(stars:9,detail:true,parts:[10,9,9,8],note:"分项测试")
    app.put(Entry(card:first.card,status:.wish,review:rating))
    app.rating = first.card
    await pause(1)
    app.rating = nil
    await pause(0.5)
    app.playDefault()
    await pause(1)
    capture("pick")
    for _ in 1...160 where app.checking {await pause(0.15)}
    log("checks \(app.checks)")
    for _ in 1...180 where (app.playback?.position ?? 0) < 2 && app.playback?.error == "" {await pause(0.15)}
    await pause(1.5)
    capture("movie")
    guard let p = app.playback else {log("FAILED empty player");NSApp.terminate(nil);return}
    log("playing \(p.source.provider) \(p.duration), \(p.resolution), \(p.position)s, \(p.bullets.count) bullets, error=\(p.error)")
    func surfaces(_ view:NSView)->[NSView] {
        [view]+view.subviews.flatMap(surfaces)
    }
    if let v = w.contentView {
        for s in surfaces(v) {
            if let host = s as? MovieSurface.VideoHost, let item = host.layer as? AVPlayerLayer {log("video layer ready=\(item.isReadyForDisplay), size=\(host.bounds.size)")}
            if let layer = s as? BulletOverlay.Surface {
                log("overlay \(layer.bounds.size), active bullet layers=\(layer.layer?.sublayers?.first?.sublayers?.first?.sublayers?.count ?? -1)")
            }
        }
    }
    log("player drag region=\(WindowChecks.verify(w,playing:true))")
    log("scrub without moving window=\(await WindowChecks.scrub(w,player:p))")
    p.seek(122);await pause(4);p.toggle();log("seek \(p.position)")
    p.send("测试本地弹幕")
    await pause(0.6)
    let sample = base.appendingPathComponent("test.srt")
    try? Data("1\n00:00:00,000 --> 01:00:00,000\n外挂字幕 · 测试\n".utf8).write(to:sample)
    p.importSubtitle(sample)
    await pause(0.5)
    log("sidecar=\(p.externalText)")
    w.setContentSize(NSSize(width:960,height:640));await pause(0.6)
    capture("paused")
    app.stop()
    app.navigate(.history)
    await pause(0.7);capture("history")
    app.navigate(.ratings);await pause(0.6);capture("rating")
    app.navigate(.settings);await pause(0.6);capture("settings")
    w.setContentSize(NSSize(width:960,height:640));app.navigate(.home);await pause(0.7);capture("small")
    let lib = LibraryDisk.load()
    log("persisted history=\(lib.history.count) entry=\(lib.entries.count) notes=\(lib.notes.count)")
    log("score=\(lib.entries[first.card.key]?.review.score ?? 0)")
    NSApp.terminate(nil)
}
