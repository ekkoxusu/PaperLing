import SwiftUI
import Translation
import AVFoundation

struct Entry:Codable,Identifiable {
    var id = UUID()
    let input:String,output:String
}
func copyText(_ s:String){
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s,forType:.string)
}
struct Job:Identifiable {
    let id = UUID()
    let text:String,from:String,to:String
}
struct AppleTask:View {
    let job:Job
    let model:Model
    var body:some View {
        Color.clear.frame(width:1,height:1)
            .translationTask(source:job.from=="auto" ? nil:Locale.Language(identifier:job.from=="zh" ? "zh-Hans":job.from),target:Locale.Language(identifier:job.to=="zh" ? "zh-Hans":job.to)){session in
                do {
                    let s = try await session.translate(job.text)
                    await MainActor.run {model.finish(job,s.targetText,0)}
                } catch {
                    await MainActor.run {model.failed(job,error)}
                }
            }
    }
}
@MainActor final class Model:ObservableObject {
    @Published var input = ""
    @Published var output = ""
    @Published var note = ""
    @Published var pinned = false
    @Published var src = 0
    @Published var dst = 1
    @Published var engine = prefs.integer(forKey:"engine")
    @Published var apple:Job?
    @Published var busy = false
    @Published var order = prefs.array(forKey:"order") as? [Int] ?? Array(providers.indices)
    @Published var history = (try? JSONDecoder().decode([Entry].self,from:prefs.data(forKey:"recent") ?? Data())) ?? [] {
        didSet {prefs.set(try? JSONEncoder().encode(history),forKey:"recent")}
    }
    var job:Job?
    var pending:Task<Void,Never>?
    var manual = false
    lazy var voice = AVSpeechSynthesizer()
    weak var editor:NSTextView?
    var resize:()->Void = {}
    var close:()->Void = {}
    var settings:()->Void = {}
    var expanded:Bool {!input.isEmpty || !note.isEmpty || pinned}
    var inputHeight:CGFloat {min(maxHeight/2-48,measure(input,18))}
    var outputHeight:CGFloat {min(maxHeight/2-48,max(42,measure(output,20)))}
    var maxHeight:CGFloat = 540
    func measure(_ s:String,_ size:CGFloat)->CGFloat {
        max(30,ceil((s as NSString).boundingRect(with:NSSize(width:420,height:10000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:NSFont.systemFont(ofSize:size,weight:.medium)]).height)+10)
    }
    var height:CGFloat {expanded ? 96+inputHeight+outputHeight:62}
    func cancel(){
        job = nil;pending?.cancel();apple = nil;busy = false
    }
    func reset(_ s:String){
        cancel();manual = false;src = 0;dst = max(1,prefs.integer(forKey:"target"))
        pinned = false;input = s;output = "";note = ""
        if !s.isEmpty {start(true)}
    }
    func start(_ immediate:Bool = false){
        cancel();output = "";note = "";resize()
        let q = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !q.isEmpty else{return}
        pending = Task {
            if !immediate {try? await Task.sleep(for:.milliseconds(300))}
            guard !Task.isCancelled else{return}
            let lang = src==0 ? detect(q):codes[src]
            if !manual {
                dst = max(1,prefs.integer(forKey:"target"))
                dst = (try? Core.call(["op":"target","lang":lang,"id":dst])) ?? dst
            }
            let task = Job(text:q,from:codes[src],to:codes[dst])
            job = task;busy = true
            if lang==task.to {finish(task,q,engine);return}
            if engine==0 {apple = task;return}
            let enabled = order.filter {prefs.bool(forKey:"configured\($0)")}
            let list:[Int] = (try? Core.call(["op":"plan","id":engine,"order":enabled,"fallback":prefs.bool(forKey:"fallback")])) ?? [engine]
            for id in list {
                guard !Task.isCancelled else{return}
                do {finish(task,try await Cloud.run(id,q,task.from,task.to),id);return}
                catch {if id==list.last {failed(task,error)}}
            }
        }
    }
    func finish(_ task:Job,_ result:String,_ id:Int){
        guard job?.id==task.id else{return}
        busy = false;output = result
        if id != engine {engine = id}
        if !CommandLine.arguments.contains("--verify") && !prefs.bool(forKey:"noHistory"){
            func row(_ e:Entry)->[String:String] {["id":e.id.uuidString,"input":e.input,"output":e.output]}
            let item = Entry(input:task.text,output:result)
            if let rows:[[String:String]] = try? Core.call(["op":"remember","items":history.map(row),"item":row(item)]) {
                history = rows.compactMap { r in
                    guard let id = UUID(uuidString:r["id"] ?? ""),let source = r["input"],let output = r["output"] else{return nil}
                    return Entry(id:id,input:source,output:output)
                }
            }
        }
        resize()
    }
    func failed(_ task:Job,_ error:Error){
        guard job?.id==task.id else{return}
        busy = false;note = engine==0 ? "系统翻译不可用，请检查语言包或切换引擎":error.localizedDescription
        resize()
    }
    func swap(){
        let old = src==0 ? codes.firstIndex(of:detect(input)) ?? 2:src
        src = dst;dst = old;manual = true
        if !output.isEmpty {input = output}
        start(true)
    }
    func speak(){
        if voice.isSpeaking {voice.stopSpeaking(at:.immediate);return}
        let utterance = AVSpeechUtterance(string:output)
        utterance.voice = AVSpeechSynthesisVoice(language:dst==1 ? "zh-CN":codes[dst])
        voice.speak(utterance)
    }
    func saveCopy(){
        if !output.isEmpty {copyText(output);close()}
    }
}
struct Editor:NSViewRepresentable {
    let model:Model
    func makeCoordinator()->Coordinator {Coordinator(model)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let v = scroll.documentView as! NSTextView
        v.isRichText = false;v.font = .systemFont(ofSize:18);v.textColor = .black
        v.isAutomaticQuoteSubstitutionEnabled = false;v.isAutomaticDashSubstitutionEnabled = false
        v.drawsBackground = false;scroll.drawsBackground = false;scroll.hasVerticalScroller = false
        v.textContainerInset = NSSize(width:0,height:3)
        v.allowsUndo = true;v.insertionPointColor = .systemOrange;v.delegate = context.coordinator
        model.editor = v
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context){
        let v = scroll.documentView as! NSTextView
        if !v.hasMarkedText(),v.string != model.input {v.string = model.input;v.setSelectedRange(NSRange(location:v.string.utf16.count,length:0))}
    }
    @MainActor class Coordinator:NSObject,NSTextViewDelegate {
        let m:Model
        init(_ m:Model){self.m = m}
        func textDidChange(_ n:Notification){
            guard let v = n.object as? NSTextView else{return}
            if v.hasMarkedText(){m.cancel();return}
            m.input = v.string;m.start()
        }
        func textView(_ textView:NSTextView,doCommandBy sel:Selector)->Bool {
            if sel == #selector(NSResponder.insertNewline(_:)){
                if NSEvent.modifierFlags.contains(.shift){textView.insertNewlineIgnoringFieldEditor(nil)}
                else {m.start(true)}
                return true
            }
            if sel == #selector(NSResponder.moveUp(_:)),m.input.isEmpty,let item = m.history.first {
                m.input = item.input;m.start(true);return true
            }
            return false
        }
    }
}
struct Bird:Shape {
    func path(in r:CGRect)->Path {
        var p = Path(); p.move(to:CGPoint(x:0,y:r.height*2/19))
        for (i,j) in [(8,5),(10,7),(13,3),(16,3),(19,5),(16,5),(14,12),(1,17),(6,11),(0,2),(10,7),(14,12),(6,11),(10,7),(13,3),(14,12),(16,3)] {
            p.addLine(to:CGPoint(x:CGFloat(i)*r.width/19,y:CGFloat(j)*r.height/19))
        }
        return p
    }
}
struct Launcher:View {
    @ObservedObject var m:Model
    func menu(_ title:String,_ items:[String],_ indices:[Int],_ change:@escaping(Int)->Void)->some View {
        Menu {ForEach(indices,id:\.self){i in Button(items[i]){change(i)}}}
        label:{HStack{Text(title);Image(systemName:"chevron.down").font(.caption)}}
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
    var body:some View {
        VStack(spacing:0){
            if m.expanded {
                HStack(spacing:15){
                    menu(languages[m.src],languages,Array(codes.indices)){m.src = $0;m.start(true)}
                    Button(action:m.swap){Image(systemName:"arrow.left.arrow.right")}.help("交换语言 ⌘R")
                    menu(languages[m.dst],languages,Array(1..<codes.count)){m.dst = $0;m.manual = true;m.start(true)}
                    Spacer()
                    menu(providers[m.engine],providers,m.order){m.engine = $0;prefs.set($0,forKey:"engine");m.start(true)}
                    Button {m.pinned.toggle();m.resize()} label:{Image(systemName:m.pinned ? "pin.fill":"pin")}
                }.padding(.horizontal,19).frame(height:44)
            }
            HStack(spacing:9){
                if !m.expanded {Bird().stroke(Color.orange,style:StrokeStyle(lineWidth:1.4,lineJoin:.round)).frame(width:27,height:27)}
                Editor(model:m).frame(height:m.inputHeight)
                    .background(alignment:.leading){if m.input.isEmpty {Text("输入或粘贴文本").font(.system(size:18)).foregroundStyle(.secondary).padding(.leading,9)}}
                if !m.expanded {Text(hotkeyText(0)).font(.system(size:14)).foregroundStyle(.secondary).padding(5).background(.black.opacity(0.05),in:RoundedRectangle(cornerRadius:6))}
            }.padding(.horizontal,17).frame(height:m.expanded ? m.inputHeight+24:62)
            if m.expanded {
                Divider().padding(.horizontal,22)
                HStack(spacing:14){
                    if m.busy {ProgressView().controlSize(.small);Text("翻译中…").foregroundStyle(.secondary)}
                    else if !m.note.isEmpty {Text(m.note).lineLimit(2).foregroundStyle(.secondary);Button("设置",action:m.settings).foregroundStyle(.blue)}
                    else {
                        ScrollView {Text(m.output).font(.system(size:20,weight:.semibold)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)}
                        if !m.output.isEmpty {
                            Button {copyText(m.output)} label:{Image(systemName:"doc.on.doc")}.help("复制译文")
                            Button(action:m.speak){Image(systemName:"speaker.wave.2")}.help("朗读")
                        }
                    }
                    Spacer(minLength:0)
                }.padding(.horizontal,22).padding(.vertical,13).frame(height:m.outputHeight+27)
            }
        }.font(.system(size:14)).buttonStyle(.plain).frame(width:560)
        .background(.white.opacity(0.36)).background(.ultraThinMaterial)
        .overlay {if let job = m.apple {AppleTask(job:job,model:m).id(job.id)}}
        .clipShape(RoundedRectangle(cornerRadius:m.expanded ? 21:31))
        .overlay(RoundedRectangle(cornerRadius:m.expanded ? 21:31).stroke(.white.opacity(0.85),lineWidth:1))
        .environment(\.colorScheme,.light)
    }
}
