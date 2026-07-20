import AppKit
import ApplicationServices

// 私有 API:从 AXUIElement 取得 CGWindowID。没有公开替代品,
// Rectangle / yabai 等主流窗口管理器都依赖它。
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

enum AX {
    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var windowID: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &windowID) == .success, windowID != 0 else { return nil }
        return windowID
    }

    static func pid(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return nil }
        return pid
    }

    static func value(of element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else { return nil }
        return ref
    }

    static func element(of parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let ref = value(of: parent, attribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    static func point(of element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let ref = value(of: element, attribute), CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(ref as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func size(of element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let ref = value(of: element, attribute), CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(ref as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    static func set(_ element: AXUIElement, _ attribute: String, point: CGPoint) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        _ = AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }

    static func set(_ element: AXUIElement, _ attribute: String, size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        _ = AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }
}

/// 一个可以通过辅助功能 API 控制的窗口
struct AXWindow {
    let element: AXUIElement
    let windowID: CGWindowID
    let pid: pid_t

    /// 某个应用当前的所有标准窗口(跳过浮动面板、调色板等)
    static func standardWindows(ofApp pid: pid_t) -> [AXWindow] {
        let appElement = AXUIElementCreateApplication(pid)
        guard let elements = AX.value(of: appElement, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return elements.compactMap { element in
            let subrole = AX.value(of: element, kAXSubroleAttribute) as? String
            guard subrole == nil || subrole == kAXStandardWindowSubrole else { return nil }
            guard let windowID = AX.windowID(of: element) else { return nil }
            return AXWindow(element: element, windowID: windowID, pid: pid)
        }
    }

    var title: String {
        (AX.value(of: element, kAXTitleAttribute) as? String) ?? ""
    }

    var isMinimized: Bool {
        (AX.value(of: element, kAXMinimizedAttribute) as? Bool) ?? false
    }

    /// 窗口当前的全局框架(CG 坐标,左上原点);查询失败返回 nil
    var frame: CGRect? {
        guard let origin = AX.point(of: element, kAXPositionAttribute),
              let size = AX.size(of: element, kAXSizeAttribute) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func setMinimized(_ minimized: Bool) {
        _ = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString,
                                         minimized ? kCFBooleanTrue : kCFBooleanFalse)
    }

    /// 等同于点击窗口左上角的关闭按钮。是否真正关闭(例如有未保存文档时)
    /// 仍由所属应用决定。
    @discardableResult
    func requestClose() -> Bool {
        guard let closeButton = AX.element(of: element, kAXCloseButtonAttribute) else { return false }
        return AXUIElementPerformAction(closeButton, kAXPressAction as CFString) == .success
    }

    /// 把窗口提到本应用窗口的最前(需配合激活应用才能跨应用置前)
    func raise() {
        _ = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }
}
