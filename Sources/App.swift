import SwiftUI
import AppKit

@main
@MainActor final class FanApp:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let store = Store()
    var window:NSWindow!
    var monitor:Any?
    var pending:[URL] = []
    static func main() {
        let app = NSApplication.shared
        let delegate = FanApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate){app.run()}
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        let size = NSScreen.main?.visibleFrame.size ?? NSSize(width:1366,height:830)
        let frame = NSRect(x:0,y:0,width:min(1260,max(960,size.width-66)),height:min(840,max(640,size.height-64)))
        let root = Root().environmentObject(store)
        let host = NSHostingView(rootView:root)
        window = NSWindow(contentRect:frame,styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title = "AniFrame"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width:960,height:640)
        // The scrubber and sliders need all their drag events, even over empty tracks.
        window.isMovableByWindowBackground = false
        window.backgroundColor = .windowBackgroundColor
        window.titlebarSeparatorStyle = .none
        window.delegate = self
        window.contentView = host
        window.center()
        window.setFrameAutosaveName("Main")
        window.collectionBehavior.insert(.fullScreenPrimary)
        configureMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self,self.window.isKeyWindow, self.window.attachedSheet == nil else {return event}
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53 && self.store.checking {self.store.cancelHD();return nil}
            if self.store.checking || self.store.rating != nil {return event}
            if mods.contains(.command) || mods.contains(.option) || mods.contains(.control) {return event}
            if self.window.firstResponder is NSTextView {return event}
            if event.keyCode == 53 && self.store.playback == nil && self.store.page != .home {self.store.back();return nil}
            if self.store.playback != nil,let key = [49:"space",123:"left",124:"right",125:"down",126:"up",3:"f",2:"d",53:"esc"][Int(event.keyCode)] {
                NotificationCenter.default.post(name:.playerKey,object:key)
                return nil
            }
            return event
        }
        if !pending.isEmpty {store.openFiles(pending);pending = []}
        #if QA
        Task {await runUIChecks(self)}
        #endif
    }
    func application(_ sender:NSApplication,open urls:[URL]) {
        let files = urls.filter{$0.isFileURL}
        guard !files.isEmpty else {return}
        if window == nil {pending += files}
        else {store.openFiles(files);window.makeKeyAndOrderFront(nil)}
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationWillTerminate(_ notification:Notification){store.stop()}
    @objc func openMovie(){store.cancelHD();store.pickFile()}
    @objc func search(){store.cancelHD();store.stop();store.focusSearch += 1}
    @objc func showSettings(){store.cancelHD();store.navigate(.settings)}
    @objc func goBack(){if store.checking {store.cancelHD()} else {store.back()}}
    func configureMenu() {
        let main = NSMenu()
        func add(_ name:String)->NSMenu {
            let m = NSMenu(title:name)
            let item = NSMenuItem();item.submenu = m;main.addItem(item)
            return m
        }
        func item(_ m:NSMenu,_ title:String,_ selector:Selector,_ key:String,_ target:AnyObject? = nil) {
            let x = NSMenuItem(title:title,action:selector,keyEquivalent:key)
            x.target = target;m.addItem(x)
        }
        let menu = add("AniFrame")
        item(menu,"关于 AniFrame",#selector(NSApplication.orderFrontStandardAboutPanel(_:)),"")
        item(menu,"偏好设置…",#selector(showSettings),",",self)
        menu.addItem(.separator())
        item(menu,"隐藏 AniFrame",#selector(NSApplication.hide(_:)),"h")
        item(menu,"退出 AniFrame",#selector(NSApplication.terminate(_:)),"q")
        let file = add("文件")
        item(file,"打开本地视频…",#selector(openMovie),"o",self)
        item(file,"搜索番剧",#selector(search),"f",self)
        item(file,"返回",#selector(goBack),"[",self)
        item(file,"关闭窗口",#selector(NSWindow.performClose(_:)),"w")
        let edit = add("编辑")
        item(edit,"撤销",Selector(("undo:")),"z")
        item(edit,"重做",Selector(("redo:")),"Z")
        edit.addItem(.separator())
        item(edit,"剪切",#selector(NSText.cut(_:)),"x")
        item(edit,"复制",#selector(NSText.copy(_:)),"c")
        item(edit,"粘贴",#selector(NSText.paste(_:)),"v")
        item(edit,"全选",#selector(NSText.selectAll(_:)),"a")
        let windows = add("窗口")
        item(windows,"最小化",#selector(NSWindow.performMiniaturize(_:)),"m")
        item(windows,"缩放",#selector(NSWindow.performZoom(_:)),"")
        let full = NSMenuItem(title:"进入全屏幕",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f")
        full.keyEquivalentModifierMask = [.command,.control];windows.addItem(full)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
    }
}
