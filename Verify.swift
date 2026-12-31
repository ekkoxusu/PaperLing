#if PAPERLING_TEST
import AppKit
import Translation

extension Shell {
    func snapshot(_ name:String){
        guard let dir = ProcessInfo.processInfo.environment["PAPERLING_TEST_DIR"],let v = name == "general" ? other?.contentView : panel.contentView,
            let bitmap = v.bitmapImageRepForCachingDisplay(in:v.bounds) else{return}
        v.cacheDisplay(in:v.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:dir+"/"+name+".png"))
    }
    func verify(){
        Task {
            if CommandLine.arguments.contains("--settings") {
                try? await Task.sleep(for:.milliseconds(650))
                snapshot("general")
                NSApp.terminate(nil)
                return
            }
            let available = await LanguageAvailability().status(from:Locale.Language(identifier:"en"),to:Locale.Language(identifier:"zh-Hans"))
            print("en/zh",available)
            let t = ProcessInfo.processInfo.systemUptime
            show("")
            print("hotkeys",keys.map{$0 != nil},"focus",panel.firstResponder === m.editor,"ms",(ProcessInfo.processInfo.systemUptime-t)*1000)
            try? await Task.sleep(for:.milliseconds(200))
            snapshot("empty")
            print("key",panel.isKeyWindow,"focus",panel.firstResponder === m.editor)
            m.engine = 0
            m.editor?.insertText("See you tomorrow.",replacementRange:NSRange(location:0,length:0))
            if available != .installed {
                m.cancel()
                m.output = "明天见。";m.resize()
            }
            try? await Task.sleep(for:.seconds(2))
            print("panel",panel.frame,"input",m.input,"output",m.output,"note",m.note,"focus",panel.firstResponder === m.editor)
            snapshot("result")
            hide()
            show("")
            try? await Task.sleep(for:.milliseconds(250))
            print("reopen",panel.frame,m.editor?.string.count ?? -1,panel.firstResponder === m.editor)
            hide()
            preferences()
            preferences(true)
            m.input = String(repeating:"Long text ",count:350)
            m.output = m.input
            print("long",m.height,"limit",m.maxHeight)
            precondition(m.height <= m.maxHeight + 0.1)
            other?.close()
            NSApp.terminate(nil)
        }
    }
}
#endif
