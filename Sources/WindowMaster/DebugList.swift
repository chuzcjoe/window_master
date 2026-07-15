import AppKit

/// `WindowMaster --list`:在终端打印各屏幕可堆叠的窗口,用于调试(不需要任何权限)
enum DebugList {
    static func run() {
        for (index, screen) in NSScreen.screens.enumerated() {
            let frame = ScreenGeometry.cgFrame(of: screen)
            let visible = ScreenGeometry.cgVisibleFrame(of: screen)
            print("屏幕 \(index): \(screen.localizedName)")
            print("  CG frame: \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))  可见区: \(Int(visible.width))x\(Int(visible.height))")
            let windows = WindowEnumerator.visibleWindows(onScreen: frame)
            if windows.isEmpty {
                print("  (无可堆叠窗口)")
                continue
            }
            for (order, info) in windows.enumerated() {
                let appName = NSRunningApplication(processIdentifier: info.pid)?.localizedName ?? "pid \(info.pid)"
                print("  z\(order)  [\(appName)] id=\(info.id) at \(Int(info.bounds.minX)),\(Int(info.bounds.minY)) \(Int(info.bounds.width))x\(Int(info.bounds.height))")
            }
        }
    }
}
