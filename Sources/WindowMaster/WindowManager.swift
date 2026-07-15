import AppKit

/// 协调者:每个显示器一份独立的 ScreenStack。
/// 堆叠 / 恢复 / 重新堆叠都作用于**鼠标所在的屏幕**,各屏幕互不影响。
final class WindowManager {
    private(set) var statusMessage = "未堆叠 · 按 ⌥⌘S 堆叠鼠标所在屏幕"
    var onStateChange: (() -> Void)?

    private var stacks: [CGDirectDisplayID: ScreenStack] = [:]

    var hasActiveStack: Bool {
        stacks.contains { $0.value.isActive }
    }

    /// 每个屏幕的堆叠状态,用于菜单展示
    var summaries: [String] {
        NSScreen.screens.map { screen in
            if let stack = stacks[displayID(of: screen)], stack.isActive {
                return "\(screen.localizedName):已堆叠 \(stack.count) 个窗口"
            }
            return "\(screen.localizedName):未堆叠"
        }
    }

    func toggle() {
        guard let screen = mouseScreen() else { return }
        let id = displayID(of: screen)
        if let stack = stacks[id], stack.isActive {
            stacks[id] = nil
            stack.restore()
            statusMessage = "已恢复「\(screen.localizedName)」的窗口"
        } else {
            let stack = ScreenStack(screen: screen)
            stack.onStateChange = { [weak self] in self?.pruneAndNotify() }
            if stack.activate() {
                stacks[id] = stack
                statusMessage = "已堆叠「\(screen.localizedName)」\(stack.count) 个窗口"
            } else {
                statusMessage = "「\(screen.localizedName)」可堆叠窗口不足 2 个"
                NSSound.beep()
            }
        }
        onStateChange?()
    }

    func restack() {
        guard let screen = mouseScreen() else { return }
        if let stack = stacks[displayID(of: screen)], stack.isActive {
            stack.restack()
            statusMessage = "已堆叠「\(screen.localizedName)」\(stack.count) 个窗口"
            onStateChange?()
        } else {
            toggle()
        }
    }

    func restoreAll() {
        let active = Array(stacks.values)
        stacks.removeAll()
        for stack in active {
            stack.restore()
        }
        statusMessage = "已恢复所有屏幕 · 按 ⌥⌘S 重新堆叠"
        onStateChange?()
    }

    /// 某个堆叠自动恢复(窗口只剩一个)或数量变化后,清理并刷新菜单
    private func pruneAndNotify() {
        stacks = stacks.filter { $0.value.isActive }
        onStateChange?()
    }

    private func mouseScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
