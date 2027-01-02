import SwiftUI
import Carbon
import Vision

let keyNames = ["Space","D","S","A","B","C","E","F","G","H","I","J","K","L","M","N","O","P","Q","R","T","U","V","W","X","Y","Z"]
let keyCodes:[UInt32] = [49,2,1,0,11,8,14,3,5,4,34,38,40,37,46,45,31,35,12,15,17,32,9,13,7,16,6]
let modNames = ["⌥","⌃⌥","⌘⇧","⌘⌥","⌃⇧"]
let modCodes = [optionKey,controlKey|optionKey,cmdKey|shiftKey,cmdKey|optionKey,controlKey|shiftKey]
let actions = ["翻译","划词翻译","截图翻译"]
func keyIndex(_ i:Int)->Int {prefs.object(forKey:"key\(i)") as? Int ?? i}
func modIndex(_ i:Int)->Int {prefs.integer(forKey:"mod\(i)")}
func hotkeyText(_ i:Int)->String {modNames[modIndex(i)]+" "+keyNames[keyIndex(i)]}

func selection()->String? {
    guard AXIsProcessTrusted() else{return nil}
    let sys = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(sys,0.06)
    var focus:CFTypeRef?,value:CFTypeRef?
    guard AXUIElementCopyAttributeValue(sys,kAXFocusedUIElementAttribute as CFString,&focus) == .success,let focus else{return nil}
    let elem = focus as! AXUIElement
    AXUIElementSetMessagingTimeout(elem,0.06)
    guard AXUIElementCopyAttributeValue(elem,kAXSelectedTextAttribute as CFString,&value) == .success else{return nil}
    return value as? String
}
func captureText() throws ->String? {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
    defer {try? FileManager.default.removeItem(at:file)}
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
    proc.arguments = ["-i","-x",file.path]
    try proc.run();proc.waitUntilExit()
    guard FileManager.default.fileExists(atPath:file.path) else{return nil}
    let request = VNRecognizeTextRequest()
    request.automaticallyDetectsLanguage = true
    request.recognitionLanguages = ["zh-Hans","en-US","ja-JP","ko-KR","fr-FR","de-DE","es-ES"]
    try VNImageRequestHandler(url:file).perform([request])
    return request.results?.compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n") ?? ""
}
class Floating:NSPanel {
    override var canBecomeKey:Bool {true}
    override func animationResizeTime(_ newFrame:NSRect) -> TimeInterval {0.15}
}
@MainActor class Shell:NSObject,NSApplicationDelegate,NSWindowDelegate {
    let m = Model()
    var status:NSStatusItem!
    var panel:Floating!
    var other:NSWindow?
    var keys = [EventHotKeyRef?](repeating:nil,count:3)
    var top:CGFloat = 0
    var screen = NSRect.zero
    var outside:Any?
    var capturing = false
    func applicationDidFinishLaunching(_ notification:Notification){
        NSApp.appearance = NSAppearance(named:.aqua)
        NSApp.setActivationPolicy(.accessory)
        status = NSStatusBar.system.statusItem(withLength:28)
        let image = ImageRenderer(content:Bird().stroke(.black,style:StrokeStyle(lineWidth:1.3,lineJoin:.round)).frame(width:19,height:19).padding(1))
        image.scale = 2
        let mark = image.nsImage;mark?.isTemplate = true
        status.button?.image = mark;status.button?.toolTip = "纸译 PaperLing"
        panel = Floating(contentRect:NSRect(x:0,y:0,width:560,height:62),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.level = .floating;panel.isOpaque = false;panel.backgroundColor = .clear;panel.hasShadow = true
        panel.isReleasedWhenClosed = false;panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        let host = NSHostingView(rootView:Launcher(m:m))
        host.sizingOptions = []
        panel.contentView = host
        m.close = {[weak self] in self?.hide()}
        m.resize = {[weak self] in self?.resize()}
        m.settings = {[weak self] in self?.preferences()}
        var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),{_,event,ptr in
            var id = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&id) == noErr,let ptr else{return OSStatus(eventNotHandledErr)}
            let owner = Unmanaged<Shell>.fromOpaque(ptr).takeUnretainedValue()
            let index = Int(id.id)
            DispatchQueue.main.async {owner.trigger(index)}
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),nil)
        register()
        outside = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]){[weak self] _ in
            guard let self,self.panel.isVisible,!self.m.pinned,self.panel.attachedSheet==nil else{return}
            self.hide()
        }
        NSEvent.addLocalMonitorForEvents(matching:[.keyDown]){[weak self] e in
            guard let self,self.panel.isKeyWindow,self.m.editor?.hasMarkedText() != true else{return e}
            if e.keyCode==53 {self.hide();return nil}
            if e.modifierFlags.contains(.command) {
                if e.keyCode==36 {self.m.saveCopy();return nil}
                if e.keyCode==15 {self.m.swap();return nil}
                if let v = self.m.editor,self.panel.firstResponder === v {
                    switch e.keyCode {
                    case 0:v.selectAll(nil)
                    case 8:v.copy(nil)
                    case 9:v.paste(nil)
                    case 7:v.cut(nil)
                    default:return e
                    }
                    return nil
                }
            }
            return e
        }
        let main = NSMenu(),edit = NSMenu()
        main.addItem(withTitle:"编辑",action:nil,keyEquivalent:"").submenu = edit
        for (title,cmd,key) in [("复制","copy:","c"),("粘贴","paste:","v"),("剪切","cut:","x"),("全选","selectAll:","a"),("撤销","undo:","z")]{
            edit.addItem(withTitle:title,action:NSSelectorFromString(cmd),keyEquivalent:key)
        }
        NSApp.mainMenu = main
        if CommandLine.arguments.contains("--show") || (!prefs.bool(forKey:"seen") && !CommandLine.arguments.contains("--verify")) {
            show("");prefs.set(true,forKey:"seen")
        }
        if CommandLine.arguments.contains("--settings") || CommandLine.arguments.contains("--engines") { preferences() }
        #if PAPERLING_TEST
        if CommandLine.arguments.contains("--verify") {verify()}
        #endif
    }
    func register(){
        for k in keys {if let k {UnregisterEventHotKey(k)}}
        let menu = NSMenu()
        menu.addItem(withTitle:"纸译 PaperLing",action:nil,keyEquivalent:"")
        menu.addItem(.separator())
        for i in 0..<3 {
            keys[i] = nil
            let ok = RegisterEventHotKey(keyCodes[keyIndex(i)],UInt32(modCodes[modIndex(i)]),EventHotKeyID(signature:0x504C4E47,id:UInt32(i)),GetApplicationEventTarget(),0,&keys[i]) == noErr
            let item = menu.addItem(withTitle:actions[i]+"     "+hotkeyText(i)+(ok ? "":"（冲突）"),action:#selector(click(_:)),keyEquivalent:"")
            item.target = self;item.tag = i;item.image = NSImage(systemSymbolName:["character.bubble","selection.pin.in.out","viewfinder"][i],accessibilityDescription:nil)
        }
        menu.addItem(.separator())
        for (i,title) in ["历史记录","设置…","退出纸译"].enumerated(){
            let item = menu.addItem(withTitle:title,action:#selector(click(_:)),keyEquivalent:["",",","q"][i])
            item.tag = i+3;item.target = self;item.image = NSImage(systemSymbolName:["clock","gearshape","power"][i],accessibilityDescription:nil)
        }
        status.menu = menu
    }
    @objc func click(_ item:NSMenuItem){trigger(item.tag)}
    func trigger(_ i:Int){
        switch i {
        case 0,1:
            if panel.isVisible && i==0 {hide();return}
            let s = selection() ?? ""
            show(s,near:i==1 || !s.isEmpty)
            if i==1 && s.isEmpty {
                m.note = AXIsProcessTrusted() ? "未读取到选区，请复制后粘贴":"请在系统设置 → 隐私与安全 → 辅助功能中允许纸译"
                resize()
                if !AXIsProcessTrusted(){_ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)}
            }
        case 2:
            guard !capturing else{return}
            hide()
            guard CGPreflightScreenCaptureAccess() else {
                _ = CGRequestScreenCaptureAccess()
                show("");m.note = "请在系统设置中允许录屏权限后重试";resize();return
            }
            capturing = true
            Task {
                defer {capturing = false}
                do {
                    if let s = try await Task.detached(operation:{try captureText()}).value {
                        show(s);if s.isEmpty {m.note = "未识别到文字";resize()}
                    }
                } catch {show("");m.note = "识别失败，请重试";resize()}
            }
        case 3: preferences(true)
        case 4: preferences()
        default:NSApp.terminate(nil)
        }
    }
    func preferences(_ history:Bool = false){
        hide()
        other?.close()
        let win = NSWindow(contentRect:.zero,styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        win.isReleasedWhenClosed = false;win.title = history ? "历史记录":"纸译 PaperLing"
        win.contentView = NSHostingView(rootView:Options(m:m,shell:self,history:history))
        win.center();other = win;NSApp.activate(ignoringOtherApps:true);win.makeKeyAndOrderFront(nil)
    }
    func show(_ text:String,near:Bool = false){
        let point = NSEvent.mouseLocation
        screen = (NSScreen.screens.first{$0.frame.contains(point)} ?? NSScreen.main!).visibleFrame
        top = near ? point.y-14:screen.maxY-screen.height*0.26
        m.maxHeight = screen.height*0.7
        m.editor?.inputContext?.discardMarkedText()
        m.editor?.unmarkText()
        m.editor?.string = text
        m.editor?.undoManager?.removeAllActions()
        m.editor?.setSelectedRange(NSRange(location:text.utf16.count,length:0))
        m.engine = prefs.integer(forKey:"engine")
        m.reset(text)
        let x = near ? point.x-100:screen.midX-280
        panel.setFrame(NSRect(x:max(screen.minX,min(x,screen.maxX-560)),y:top-m.height,width:560,height:m.height),display:false)
        resize();panel.makeKeyAndOrderFront(nil);panel.contentView?.layoutSubtreeIfNeeded();panel.makeFirstResponder(m.editor)
        DispatchQueue.main.async { [weak self] in guard let self,self.panel.isVisible else{return};self.panel.makeFirstResponder(self.m.editor) }
    }
    func resize(){
        var f = panel.frame;f.size.height = m.height;f.origin.y = max(screen.minY,top-m.height)
        guard f != panel.frame else{return}
        if panel.isVisible && panel.isKeyWindow && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                panel.animator().setFrame(f,display:true)
            }
        } else {panel.setFrame(f,display:true)}
    }
    func hide(){m.cancel();panel.orderOut(nil)}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show("");return true}
}
