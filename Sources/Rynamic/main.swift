import AppKit

// The old copy of an update, helping the new one start (see UpdateInstaller).
if CommandLine.arguments.dropFirst().first == "--finish-update" {
    UpdateInstaller.finish(Array(CommandLine.arguments.dropFirst(2)))
}
// Would an installed Rynamic accept this app as an update? CI asks this before it publishes.
if CommandLine.arguments.dropFirst().first == "--verify-update", CommandLine.arguments.count == 4 {
    do {
        try UpdateInstaller.verify(URL(fileURLWithPath: CommandLine.arguments[2]), version: CommandLine.arguments[3])
        print("OK")
        exit(0)
    } catch {
        print((error as? UpdateInstaller.Failure)?.message ?? "\(error)")
        exit(1)
    }
}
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
