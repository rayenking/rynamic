import AppKit

if CommandLine.arguments.contains("--nc-dump") {
    AXDebug.runPanel()
    Thread.sleep(forTimeInterval: 0.3)
    exit(0)
}
if CommandLine.arguments.contains("--ax-dump") {
    AXDebug.run()
    Thread.sleep(forTimeInterval: 0.3)   // give the log time to be written
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
