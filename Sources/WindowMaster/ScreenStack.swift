import AppKit

/// 单个屏幕上的窗口堆叠。每个显示器一份独立实例,互不影响:
/// 各自的缩略图条、各自的"同时只开一个窗口"规则。
final class ScreenStack {
    let screen: NSScreen
    private(set) var isActive = false
    /// 窗口数变化或自动恢复时通知协调者
    var onStateChange: (() -> Void)?

    /// 缩略图显示顺序(堆叠时的 z 序,保持稳定)
    private var order: [CGWindowID] = []
    private var entries: [CGWindowID: AXWindow] = [:]
    private let focusObserver = FocusObserver()
    private let panel = SwitcherPanel()
    private let model = SwitcherModel()
    /// 程序自己批量收放窗口时,短暂忽略焦点回调,避免把中间状态当成用户切换
    private var focusHandlingSuspendedUntil = Date.distantPast

    var count: Int { order.count }

    init(screen: NSScreen) {
        self.screen = screen
        model.onSelect = { [weak self] id in self?.selectWindow(id) }
        model.onReorder = { [weak self] ids in self?.applyReorder(ids) }
    }

    /// 用户拖动缩略图重排后,把新顺序写回 order,使后续刷新保持该顺序
    private func applyReorder(_ ids: [CGWindowID]) {
        let filtered = ids.filter { entries[$0] != nil }
        guard filtered.count == order.count else { return }
        order = filtered
    }

    /// 堆叠本屏幕的窗口;可堆叠窗口不足 2 个时返回 false,不产生任何副作用
    func activate() -> Bool {
        let screenFrame = ScreenGeometry.cgFrame(of: screen)
        let infos = WindowEnumerator.visibleWindows(onScreen: screenFrame)
        guard infos.count >= 2 else { return false }

        var axByID: [CGWindowID: AXWindow] = [:]
        for pid in Set(infos.map(\.pid)) {
            for window in AXWindow.standardWindows(ofApp: pid) {
                axByID[window.windowID] = window
            }
        }

        entries = [:]
        order = []
        for info in infos { // infos 已按 z 序从前到后
            guard let window = axByID[info.id] else { continue }
            entries[info.id] = window
            order.append(info.id)
        }
        guard order.count >= 2 else {
            entries = [:]
            order = []
            return false
        }

        suspendFocusHandling(for: 1.5)
        // 从最底层开始收,视觉上更顺
        for id in order.reversed() {
            entries[id]?.setMinimized(true)
        }
        isActive = true
        refreshModel(activeID: nil)
        panel.show(on: screen, model: model)
        schedulePanelRefresh()
        startObserving()
        return true
    }

    /// 把本屏幕上新出现的窗口也收进堆叠
    func restack() {
        guard isActive else { return }
        let screenFrame = ScreenGeometry.cgFrame(of: screen)
        let infos = WindowEnumerator.visibleWindows(onScreen: screenFrame)

        var axByID: [CGWindowID: AXWindow] = [:]
        for pid in Set(infos.map(\.pid)) {
            for window in AXWindow.standardWindows(ofApp: pid) {
                axByID[window.windowID] = window
            }
        }

        suspendFocusHandling(for: 1.5)
        var added = false
        for info in infos where entries[info.id] == nil {
            guard let window = axByID[info.id] else { continue }
            entries[info.id] = window
            order.append(info.id)
            window.setMinimized(true)
            added = true
        }
        guard added else { return }
        startObserving()
        refreshModel(activeID: model.activeID)
        schedulePanelRefresh()
        onStateChange?()
    }

    func restore() {
        guard isActive else { return }
        panel.hide()
        focusObserver.stop()
        suspendFocusHandling(for: 1.5)
        for id in order {
            entries[id]?.setMinimized(false)
        }
        entries.removeAll()
        order.removeAll()
        model.items = []
        model.activeID = nil
        isActive = false
        onStateChange?()
    }

    // MARK: - 切换

    private func selectWindow(_ id: CGWindowID) {
        guard isActive, let window = entries[id] else { return }
        suspendFocusHandling()

        if id == model.activeID, !window.isMinimized {
            // 再点一次当前窗口:收起,回到清空状态
            window.setMinimized(true)
            model.activeID = nil
            return
        }

        // 先收起上一个,再展开新的
        if let currentID = model.activeID, currentID != id {
            entries[currentID]?.setMinimized(true)
        }
        window.setMinimized(false)
        window.raise()
        if let app = NSRunningApplication(processIdentifier: window.pid) {
            if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: [])
            }
        }
        model.activeID = id
    }

    /// 用户绕过缩略图把某个堆叠窗口调出来(Dock、Cmd-Tab)时,维持"同时只开一个"的约定
    private func handleFocusChange(_ id: CGWindowID?) {
        guard isActive, Date() > focusHandlingSuspendedUntil else { return }
        guard let id, entries[id] != nil, id != model.activeID else { return }
        if let currentID = model.activeID {
            entries[currentID]?.setMinimized(true)
        }
        model.activeID = id
    }

    private func suspendFocusHandling(for interval: TimeInterval = 0.6) {
        focusHandlingSuspendedUntil = Date().addingTimeInterval(interval)
    }

    private func refreshModel(activeID: CGWindowID?) {
        model.items = order.compactMap { id in
            guard let window = entries[id] else { return nil }
            let app = NSRunningApplication(processIdentifier: window.pid)
            return SwitcherItem(id: id,
                                appName: app?.localizedName ?? "App",
                                title: window.title,
                                icon: app?.icon)
        }
        model.activeID = activeID
    }

    /// SwiftUI 布局落定后再按内容尺寸调整面板框架
    private func schedulePanelRefresh() {
        DispatchQueue.main.async { [weak self] in
            self?.panel.refresh()
        }
    }

    // MARK: - 成员变化

    private func startObserving() {
        focusObserver.onFocusChange = { [weak self] id in self?.handleFocusChange(id) }
        focusObserver.onWindowDestroyed = { [weak self] id in self?.removeWindow(id) }
        focusObserver.onAppTerminated = { [weak self] pid in self?.removeApp(pid) }
        focusObserver.start(windows: order.compactMap { entries[$0] })
    }

    private func removeWindow(_ id: CGWindowID) {
        guard isActive, entries.removeValue(forKey: id) != nil else { return }
        order.removeAll { $0 == id }
        didShrink()
    }

    private func removeApp(_ pid: pid_t) {
        guard isActive else { return }
        let ids = entries.filter { $0.value.pid == pid }.map(\.key)
        guard !ids.isEmpty else { return }
        for id in ids {
            entries.removeValue(forKey: id)
        }
        order.removeAll { ids.contains($0) }
        didShrink()
    }

    private func didShrink() {
        if entries.count <= 1 {
            restore()
            return
        }
        let active = model.activeID.flatMap { entries[$0] != nil ? $0 : nil }
        refreshModel(activeID: active)
        schedulePanelRefresh()
        onStateChange?()
    }
}
