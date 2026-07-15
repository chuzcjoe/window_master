import AppKit

if CommandLine.arguments.contains("--list") {
    DebugList.run()
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // 菜单栏常驻,不占 Dock
let delegate = AppDelegate()
app.delegate = delegate
app.run()
