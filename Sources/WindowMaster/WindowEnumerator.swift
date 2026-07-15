import AppKit
import CoreGraphics

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect // CG 全局坐标(左上原点)
}

enum WindowEnumerator {
    /// 当前桌面(空间)中位于指定屏幕上的普通窗口,按 z 序从前到后排列。
    /// 只读取窗口元数据,不需要屏幕录制权限(不读窗口标题)。
    static func visibleWindows(onScreen screenFrame: CGRect) -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        var windows: [WindowInfo] = []
        for entry in list {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != myPID,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0 { continue }
            // 过滤小弹窗、工具条
            guard bounds.width >= 120, bounds.height >= 90 else { continue }
            guard screenFrame.contains(CGPoint(x: bounds.midX, y: bounds.midY)) else { continue }
            windows.append(WindowInfo(id: id, pid: pid, bounds: bounds))
        }
        return windows
    }
}
