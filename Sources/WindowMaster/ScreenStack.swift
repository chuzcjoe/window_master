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
    /// 当前分组内用户给 Tab 设置的名称；窗口离组后随成员一起清理。
    private var customNames: [CGWindowID: String] = [:]
    private let focusObserver = FocusObserver()
    private let panel = SwitcherPanel()
    private let model = SwitcherModel()
    /// 程序自己批量收放窗口时,短暂忽略焦点回调,避免把中间状态当成用户切换
    private var focusHandlingSuspendedUntil = Date.distantPast
    /// 每次切换递增；延迟回调只处理最新一次点击，避免快速点击时旧动画覆盖新状态。
    private var transitionRevision: UInt = 0

    /// 跨应用切换时先等目标应用真正成为前台，再恢复它的窗口，避免窗口先以
    /// “未激活”样式出现、随后又重绘成激活样式所造成的闪烁。
    private static let activationPollInterval: TimeInterval = 0.016
    private static let maximumActivationWait: TimeInterval = 0.16
    private static let revealSettleDelay: TimeInterval = 0.06
    private static let backgroundCleanupDelay: TimeInterval = 0.10

    var count: Int { order.count }

    init(screen: NSScreen) {
        self.screen = screen
        model.onSelect = { [weak self] id in self?.selectWindow(id) }
        model.onRename = { [weak self] id, name in self?.renameWindow(id, to: name) }
        model.onClose = { [weak self] id in self?.closeWindow(id) }
        model.onUngroup = { [weak self] id in self?.ungroupWindow(id) }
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
        cancelPendingTransition()
        panel.hide()
        focusObserver.stop()
        suspendFocusHandling(for: 1.5)
        for id in order {
            entries[id]?.setMinimized(false)
        }
        entries.removeAll()
        order.removeAll()
        customNames.removeAll()
        model.items = []
        model.activeID = nil
        isActive = false
        onStateChange?()
    }

    // MARK: - 切换

    private func selectWindow(_ id: CGWindowID) {
        guard isActive, let window = entries[id] else { return }
        cancelPendingTransition()
        let revision = transitionRevision
        suspendFocusHandling(for: 0.9)

        if id == model.activeID, !window.isMinimized {
            // 再点一次当前窗口:收起,回到清空状态
            window.setMinimized(true)
            model.activeID = nil
            return
        }

        // 卡片先立即响应。窗口要等所属应用成为前台后再恢复，避免非激活/激活
        // 两种外观在极短时间内连续绘制而闪一下。
        model.activeID = id
        activateApplication(for: window)
        let activationDeadline = Date().addingTimeInterval(Self.maximumActivationWait)
        revealWindowWhenApplicationIsReady(id: id,
                                           revision: revision,
                                           deadline: activationDeadline)
    }

    private func revealWindowWhenApplicationIsReady(id: CGWindowID,
                                                     revision: UInt,
                                                     deadline: Date) {
        guard isCurrentTransition(revision, targetID: id),
              let target = entries[id] else { return }

        let app = NSRunningApplication(processIdentifier: target.pid)
        guard app == nil || app?.isActive == true || Date() >= deadline else {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.activationPollInterval) { [weak self] in
                self?.revealWindowWhenApplicationIsReady(id: id,
                                                         revision: revision,
                                                         deadline: deadline)
            }
            return
        }

        target.setMinimized(false)

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.revealSettleDelay) { [weak self] in
            guard let self,
                  self.isCurrentTransition(revision, targetID: id),
                  let target = self.entries[id] else { return }

            target.raise()

            // 目标窗口已经位于最前，此时旧窗口的最小化动画会发生在它后面。
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.backgroundCleanupDelay) { [weak self] in
                guard let self, self.isCurrentTransition(revision, targetID: id) else { return }
                var departed: [CGWindowID] = []
                for (otherID, otherWindow) in self.entries where otherID != id && !otherWindow.isMinimized {
                    if self.isStillOnManagedScreen(otherWindow) {
                        otherWindow.setMinimized(true)
                    } else {
                        // 已被拖到其他显示器的窗口不动它,请它出栈。
                        departed.append(otherID)
                    }
                }
                for departedID in departed {
                    self.removeWindow(departedID)
                }
            }
        }
    }

    private func activateApplication(for window: AXWindow) {
        guard let app = NSRunningApplication(processIdentifier: window.pid) else { return }
        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: [])
        }
    }

    private func cancelPendingTransition() {
        transitionRevision &+= 1
    }

    private func isCurrentTransition(_ revision: UInt, targetID: CGWindowID) -> Bool {
        isActive && transitionRevision == revision && model.activeID == targetID && entries[targetID] != nil
    }

    // MARK: - Tab 上下文操作

    private func renameWindow(_ id: CGWindowID, to name: String?) {
        guard isActive, entries[id] != nil else { return }
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedName, !trimmedName.isEmpty {
            customNames[id] = trimmedName
        } else {
            customNames[id] = nil
        }
        refreshModel(activeID: model.activeID)
        schedulePanelRefresh()
    }

    private func closeWindow(_ id: CGWindowID) {
        guard isActive, let window = entries[id] else { return }
        cancelPendingTransition()
        suspendFocusHandling(for: 0.9)
        // 销毁通知到达后 removeWindow 会刷新 Tab；若应用弹出保存确认，
        // 窗口仍留在堆栈中，避免提前丢失控制。
        window.requestClose()
    }

    private func ungroupWindow(_ id: CGWindowID) {
        guard isActive, let window = entries.removeValue(forKey: id) else { return }
        cancelPendingTransition()
        suspendFocusHandling(for: 0.9)
        order.removeAll { $0 == id }
        customNames[id] = nil

        let remainingActiveID = model.activeID == id ? nil : model.activeID
        model.activeID = remainingActiveID

        // 被移出的窗口立即恢复，后续不再由本 ScreenStack 最小化或监听。
        window.setMinimized(false)
        activateApplication(for: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.revealSettleDelay) {
            window.raise()
        }

        if entries.count <= 1 {
            // 保持现有约定：受控窗口不足两个时结束本屏幕的堆栈。
            restore()
            return
        }

        // FocusObserver 之前仍登记着被移出的窗口，按剩余成员重建监听。
        startObserving()
        refreshModel(activeID: remainingActiveID)
        schedulePanelRefresh()
        onStateChange?()
    }

    /// 堆叠只登记堆叠那一刻位于本屏幕的窗口,但之后用户可能把窗口拖去别的
    /// 显示器。这样的窗口不再归本堆叠管:聚焦它不应收起本屏幕展开的窗口,
    /// 清理时也不应把它最小化。
    private func isStillOnManagedScreen(_ window: AXWindow) -> Bool {
        guard let frame = window.frame else { return true } // 查询失败按"仍在"处理,避免误踢
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return ScreenGeometry.cgFrame(of: screen).contains(center)
    }

    /// 用户绕过缩略图把某个堆叠窗口调出来(Dock、Cmd-Tab)时,维持"同时只开一个"的约定
    private func handleFocusChange(_ id: CGWindowID?) {
        guard isActive, Date() > focusHandlingSuspendedUntil else { return }
        guard let id, let window = entries[id], id != model.activeID else { return }
        // Chromium 系应用激活时可能把仍处于最小化的窗口报成焦点窗口;真被用户
        // 调出的窗口此刻必然已不是最小化状态,幻影事件直接忽略。
        guard !window.isMinimized else { return }
        // 已被拖到其他显示器的窗口:请它出栈,并且不动本屏幕当前展开的窗口。
        guard isStillOnManagedScreen(window) else {
            removeWindow(id)
            return
        }
        cancelPendingTransition()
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
                                customName: customNames[id],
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
        customNames[id] = nil
        didShrink()
    }

    private func removeApp(_ pid: pid_t) {
        guard isActive else { return }
        let ids = entries.filter { $0.value.pid == pid }.map(\.key)
        guard !ids.isEmpty else { return }
        for id in ids {
            entries.removeValue(forKey: id)
            customNames[id] = nil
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
