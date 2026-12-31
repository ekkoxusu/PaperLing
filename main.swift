import AppKit
MainActor.assumeIsolated {
let app = NSApplication.shared
let shell = Shell()
app.delegate = shell
app.run()
}
