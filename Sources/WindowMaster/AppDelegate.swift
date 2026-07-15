import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let manager = WindowManager()
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        promptForAccessibilityIfNeeded()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.toolTip = "WindowMaster — 窗口堆叠"
        manager.onStateChange = { [weak self] in self?.refreshUI() }
        HotKeyCenter.shared.register(keyCode: kVK_ANSI_S, modifiers: cmdKey | optionKey) { [weak self] in
            self?.toggleStack()
        }
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        manager.restoreAll()
    }

    private func promptForAccessibilityIfNeeded() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @objc private func toggleStack() {
        guard AXIsProcessTrusted() else {
            promptForAccessibilityIfNeeded()
            return
        }
        manager.toggle()
    }

    @objc private func restack() {
        manager.restack()
    }

    @objc private func restoreAll() {
        manager.restoreAll()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func refreshUI() {
        if let button = statusItem.button {
            let symbol = manager.hasActiveStack ? "square.stack.3d.down.right.fill" : "square.stack.3d.down.right"
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "WindowMaster")
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: manager.statusMessage, action: nil, keyEquivalent: ""))
        for summary in manager.summaries {
            menu.addItem(NSMenuItem(title: "　\(summary)", action: nil, keyEquivalent: ""))
        }
        menu.addItem(.separator())
        menu.addItem(makeHeightSliderItem())
        menu.addItem(makeCornerMenuItem())
        menu.addItem(.separator())

        let toggleItem = NSMenuItem(title: "堆叠 / 恢复(鼠标所在屏幕)", action: #selector(toggleStack), keyEquivalent: "s")
        toggleItem.keyEquivalentModifierMask = [.command, .option]
        toggleItem.target = self
        menu.addItem(toggleItem)

        if manager.hasActiveStack {
            let restackItem = NSMenuItem(title: "重新堆叠(纳入新窗口)", action: #selector(restack), keyEquivalent: "")
            restackItem.target = self
            menu.addItem(restackItem)

            let restoreItem = NSMenuItem(title: "恢复所有屏幕", action: #selector(restoreAll), keyEquivalent: "")
            restoreItem.target = self
            menu.addItem(restoreItem)
        }

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 WindowMaster", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    /// 菜单里的"缩略图高度"滑块,拖动时实时调节切换条卡片高度
    private func makeHeightSliderItem() -> NSMenuItem {
        let item = NSMenuItem()
        let width: CGFloat = 220
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 48))

        let label = NSTextField(labelWithString: "缩略图高度")
        label.font = .menuFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.frame = NSRect(x: 14, y: 26, width: width - 28, height: 16)
        container.addSubview(label)

        let slider = NSSlider(value: Double(AppSettings.shared.thumbnailHeight),
                              minValue: Double(AppSettings.minHeight),
                              maxValue: Double(AppSettings.maxHeight),
                              target: self, action: #selector(thumbnailHeightChanged(_:)))
        slider.isContinuous = true
        slider.frame = NSRect(x: 14, y: 6, width: width - 28, height: 20)
        container.addSubview(slider)

        item.view = container
        return item
    }

    @objc private func thumbnailHeightChanged(_ sender: NSSlider) {
        AppSettings.shared.thumbnailHeight = CGFloat(sender.doubleValue)
    }

    /// 菜单里的"缩略图位置"子菜单,四角切换,当前项打勾
    private func makeCornerMenuItem() -> NSMenuItem {
        let parent = NSMenuItem(title: "缩略图位置", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for corner in StripCorner.allCases {
            let item = NSMenuItem(title: corner.title, action: #selector(cornerSelected(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = corner.rawValue
            item.state = (AppSettings.shared.stripCorner == corner) ? .on : .off
            submenu.addItem(item)
        }
        parent.submenu = submenu
        return parent
    }

    @objc private func cornerSelected(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let corner = StripCorner(rawValue: raw) else { return }
        AppSettings.shared.stripCorner = corner
        refreshUI()
    }
}
