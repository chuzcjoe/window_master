import AppKit
import SwiftUI
import Combine

/// 承载缩略图切换条的悬浮面板:无边框、不抢焦点、浮在普通窗口之上
final class SwitcherPanel {
    private var panel: NSPanel?
    /// 所在屏幕的完整 frame 与可见区(Cocoa 坐标),按停靠角落定位面板。
    /// 左右和底边用完整 frame 以贴住真实屏幕角;顶边用可见区以避开菜单栏。
    private var screenFrame: CGRect = .zero
    private var visibleFrame: CGRect = .zero
    private var cancellables: Set<AnyCancellable> = []
    /// 面板距屏幕边缘的留白
    private let margin: CGFloat = 8

    func show(on screen: NSScreen, model: SwitcherModel) {
        hide()
        let hosting = FirstMouseHostingView(rootView: SwitcherStripView(model: model))
        let panel = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
        panel.contentView = hosting

        screenFrame = screen.frame
        visibleFrame = screen.visibleFrame
        self.panel = panel
        refresh()
        panel.orderFrontRegardless()

        // 高度或停靠角落变化时,等 SwiftUI 重排完再按新尺寸/位置调整面板框架
        AppSettings.shared.$thumbnailHeight.dropFirst().map { _ in () }
            .merge(with: AppSettings.shared.$stripCorner.dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                DispatchQueue.main.async { self?.refresh() }
            }
            .store(in: &cancellables)
    }

    /// 按 SwiftUI 内容的自适应尺寸、以及所选角落重设面板框架
    func refresh() {
        guard let panel, let hosting = panel.contentView else { return }
        let size = hosting.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let corner = AppSettings.shared.stripCorner
        let x = corner.isRight ? screenFrame.maxX - margin - size.width : screenFrame.minX + margin
        // 顶边避开菜单栏(用可见区),底边贴住真实屏幕底(用完整 frame,即使有 Dock)
        let y = corner.isTop ? visibleFrame.maxY - margin - size.height : screenFrame.minY + margin
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    func hide() {
        cancellables.removeAll()
        panel?.orderOut(nil)
        panel = nil
    }
}

/// 面板不是 key window 时,第一次点击也要直接命中缩略图
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    required init(rootView: Content) {
        super.init(rootView: rootView)
    }

    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
