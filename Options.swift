import SwiftUI
import ServiceManagement
struct Options:View {
    private static let logo: NSImage = {
        if let url = Bundle.main.url(forResource:"App",withExtension:"icns"),
           let icon = NSImage(contentsOf:url), icon.isValid {return icon}
        return NSWorkspace.shared.icon(forFile:Bundle.main.bundlePath)
    }()
    @ObservedObject var m:Model
    let shell:Shell
    let history:Bool
    @State private var page = CommandLine.arguments.contains("--engines") ? 1 : 0
    @State var query = ""
    #if PAPERLING_TEST
    @State var selected = providers.indices.first { CommandLine.arguments.contains("--guide-\($0)") } ?? 0
    #else
    @State var selected = 0
    #endif
    @State var values = ["",""]
    @State var message = ""
    @State var version = 0
    @State var launch = SMAppService.mainApp.status == .enabled
    @AppStorage("target") var target = 1
    @AppStorage("noHistory") var disabled = false
    @AppStorage("fallback") var fallback = false
    @AppStorage("engine") var engine = 0
    @State var clear = false
    var body:some View {
        Group {
            if history {
                VStack {
                    TextField("搜索原文或译文",text:$query).textFieldStyle(.roundedBorder)
                    List(m.history.filter{query.isEmpty || ($0.input+$0.output).localizedCaseInsensitiveContains(query)}){item in
                        HStack {
                            VStack(alignment:.leading,spacing:4){
                                Text(item.input).foregroundStyle(.secondary)
                                Text(item.output).fontWeight(.medium)
                            }.textSelection(.enabled)
                            Spacer()
                            Button {copyText(item.output)} label:{Image(systemName:"doc.on.doc")}
                            Button {m.history.removeAll{$0.id==item.id}} label:{Image(systemName:"trash")}
                        }.buttonStyle(.borderless).padding(.vertical,6)
                    }.overlay {if m.history.isEmpty {Text("暂无翻译记录").foregroundStyle(.secondary)}}
                    HStack {Text("本机仅保留最近 20 条");Spacer();Button("清空"){clear = true}.disabled(m.history.isEmpty)}
                        .confirmationDialog("清空全部翻译记录？",isPresented:$clear){Button("清空",role:.destructive){m.history = []}}
                }.padding()
            } else {
                VStack(spacing: 8) {
                    Picker("设置页面", selection: $page) {
                        Text("通用").tag(0)
                        Text("翻译引擎").tag(1)
                        Text("快捷键").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:340)
                    if page == 0 {
                    Form {
                        HStack {Image(nsImage:Self.logo).resizable().scaledToFit().frame(width:58,height:58).accessibilityLabel("纸译折纸鸟");Text("纸译 PaperLing").font(.title2.bold())}
                        Picker("默认目标语言",selection:$target){ForEach(1..<codes.count,id:\.self){Text(languages[$0]).tag($0)}}
                        Toggle("保存历史记录（本机最近 20 条）",isOn:Binding(get:{!disabled},set:{disabled = !$0}))
                        Toggle("登录时启动",isOn:$launch).onChange(of:launch){_,on in
                            do {if on {try SMAppService.mainApp.register()} else {try SMAppService.mainApp.unregister()}}
                            catch {message = error.localizedDescription;launch = SMAppService.mainApp.status == .enabled}
                        }
                        if !message.isEmpty {Text(message)}
                        PermissionSection()
                    }.formStyle(.grouped)
                    } else if page == 1 { engines } else {
                    Form {
                        ForEach(0..<3,id:\.self){i in
                            HStack {
                                Text(actions[i]);Spacer()
                                Picker("",selection:binding(i,true)){ForEach(modNames.indices,id:\.self){Text(modNames[$0]).tag($0)}}.frame(width:110)
                                Picker("",selection:binding(i,false)){ForEach(keyNames.indices,id:\.self){Text(keyNames[$0]).tag($0)}}.frame(width:110)
                                if shell.keys[i]==nil {Text("冲突").foregroundStyle(.red)}
                            }
                        }
                        Text("回车立即翻译  ·  ⇧ 回车换行  ·  ⌘ 回车复制并关闭\n⌘ R 交换语言  ·  空白时 ↑ 恢复上条  ·  Esc 隐藏").lineSpacing(6)
                    }.id(version).formStyle(.grouped)
                    }
                }.padding()
            }
        }.frame(width:history ? 600 : 700,height:history ? 520 : 584).preferredColorScheme(.light)
    }
    func binding(_ i:Int,_ mod:Bool)->Binding<Int>{
        Binding(get:{mod ? modIndex(i):keyIndex(i)},set:{v in
            prefs.set(v,forKey:(mod ? "mod":"key")+String(i));shell.register();version += 1
        })
    }
    var engines:some View {
        HStack {
            VStack {
                List(selection:Binding<Int?>(get:{selected},set:{if let id = $0 {
                    selected = id;values = ["",""];message = ""
                }})){
                    ForEach(m.order,id:\.self){i in
                        HStack {Text(providers[i]);Spacer();if engine==i {Image(systemName:"checkmark")}}.tag(i)
                    }.onMove{a,b in m.order.move(fromOffsets:a,toOffset:b);prefs.set(m.order,forKey:"order")}
                }
                Button("设为默认引擎"){engine = selected;m.engine = selected}
            }.frame(width:160)
            Form {
                SetupHelp(provider: selected).id(selected)
                if selected != 0 {
                    ForEach(fields[selected].indices,id:\.self){j in
                        SecureField(fields[selected][j],text:$values[j])
                    }
                    HStack {
                        Button("保存"){store(false)}
                        Button("测试连接"){
                            let id = selected,k = credentials
                            message = "正在测试…"
                            Task {
                                do {
                                    let s = try await Cloud.run(id,"Hello","en","zh",k.allSatisfy{$0.isEmpty} ? nil:k)
                                    if selected==id {message = "连接成功 · "+s}
                                } catch {if selected==id {message = error.localizedDescription}}
                            }
                        }
                        Button("移除",role:.destructive){store(true)}
                    }
                    Text(prefs.bool(forKey:"configured\(selected)") ? "已存入钥匙串，留空可测试已存密钥":"请填写官方 API 凭据").foregroundStyle(.secondary)
                    if !message.isEmpty {Text(message)}
                }
                Toggle("第三方引擎失败时自动切换",isOn:$fallback)
                Text("启用后，原文会按左侧拖动顺序发给其他已配置的云服务。Apple 翻译不自动转发。").font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped)
        }
    }
    var credentials:[String] {Array(values.prefix(fields[selected].count)).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}}
    func store(_ remove:Bool){
        if !remove && credentials.contains("") {message = "请填写完整";return}
        do {
            try Vault.save(selected,remove ? []:credentials)
            prefs.set(!remove,forKey:"configured\(selected)")
            values = ["",""];message = remove ? "已移除":"已保存"
        } catch {message = error.localizedDescription}
    }
}

private struct PermissionSection: View {
    @State private var accessibility = false
    @State private var recording = false
    @State private var failure = ""

    private func refresh() {
        accessibility = AXIsProcessTrusted()
        recording = CGPreflightScreenCaptureAccess()
    }

    private func openSettings(_ isAX: Bool) {
        failure = ""
        if isAX && !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
        } else if !isAX && !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
        let pane = isAX ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?" + pane)!
        if !NSWorkspace.shared.open(url) {
            failure = "请打开系统设置 → 隐私与安全 → " + (isAX ? "辅助功能" : "屏幕与系统音频录制")
        }
        refresh()
    }

    private func row(_ isAX: Bool) -> some View {
        let granted = isAX ? accessibility : recording
        return HStack(spacing: 10) {
            Image(systemName: isAX ? "accessibility" : "viewfinder")
                .foregroundStyle(.blue).frame(width:22)
            VStack(alignment:.leading, spacing:3) {
                Text(isAX ? "辅助功能" : "屏幕录制")
                Text(isAX ? "读取选中文字，用于划词翻译" : "框选屏幕区域，在本机识别文字")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Label(granted ? "已授权" : "未授权", systemImage:granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? Color.green : Color.secondary).font(.callout)
            Button(granted ? "管理权限" : "去授权") {openSettings(isAX)}
                .buttonStyle(.bordered).frame(width:84)
        }
    }

    var body: some View {
        Section {
            row(true)
            row(false)
            if !failure.isEmpty {Text(failure).foregroundStyle(.red)}
        } header: {
            HStack {
                Text("系统权限")
                Spacer()
                Button(action: refresh) {Label("刷新",systemImage:"arrow.clockwise")}
                    .buttonStyle(.borderless)
            }
        } footer: {
            Text("请在系统设置中打开「纸译」的开关。若录屏授权未生效，请退出并重新打开纸译。")
        }
        .onAppear(perform:refresh)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didBecomeKeyNotification)) { _ in refresh() }
    }
}

private struct SetupHelp: View {
    let provider: Int
    @State private var copied = false
    private var guide: SetupGuide { SetupGuide.all[provider] }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(providers[provider]).font(.headline)

            HStack(spacing: 14) {
                Link(destination: guide.url) {
                    Label(guide.action, systemImage: "arrow.up.right.square")
                }
                .help(guide.url.absoluteString)
                Spacer()
                Button {
                    copyText(guide.prompt(for: provider))
                    copied = true
                } label: {
                    Label(copied ? "已复制，粘贴到 AI" : "复制 AI 提示词",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .help(guide.prompt(for: provider))
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copied = false }
                }
            }
            Text(guide.prompt(for: provider).replacingOccurrences(of: "（" + guide.url.absoluteString + "）", with: ""))
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 4)
    }
}
