import AppKit
import SwiftUI

/// 缩略图切换条的基准布局常量(实际尺寸 = 基准 × AppSettings.thumbnailScale)
enum SwitcherMetrics {
    static let baseCardWidth: CGFloat = 76
    static let baseCardHeight: CGFloat = 40
    static let baseTitleBarHeight: CGFloat = 8
    static let baseAppIconSize: CGFloat = 32
    /// 图标最终显示尺寸的硬上限；最右档也维持紧凑比例。
    static let maxAppIconDisplaySize: CGFloat = 32
    static let baseAppIconInset: CGFloat = 3
    static let spacing: CGFloat = 6
    static let padding: CGFloat = 6
}

/// 左上角的缩略图切换条,对应设计稿 Window Stack Manager.dc.html。
/// 支持拖动卡片重新排序;高度由菜单里的滑块实时调节。
struct SwitcherStripView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject private var settings = AppSettings.shared
    @State private var draggingID: CGWindowID?
    @State private var dragStartIndex: Int?
    @State private var dragOffset: CGFloat = 0

    private var scale: CGFloat { settings.thumbnailScale }
    private var cardWidth: CGFloat { SwitcherMetrics.baseCardWidth * scale }
    /// 缩小时连同间距和外围留白一起收紧；放大时不额外扩大空隙。
    private var compactScale: CGFloat { min(scale, 1) }
    private var spacing: CGFloat { max(2, SwitcherMetrics.spacing * compactScale) }
    private var padding: CGFloat { max(2, SwitcherMetrics.padding * compactScale) }
    /// 每张卡片占据的水平步进(卡片宽 + 间距)
    private var slotWidth: CGFloat { cardWidth + spacing }

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(model.items) { item in
                ThumbnailView(item: item,
                              isActive: item.id == model.activeID,
                              isDragging: item.id == draggingID,
                              scale: scale,
                              action: { model.select(item.id) },
                              renameAction: { model.rename(item.id, to: $0) },
                              closeAction: { model.close(item.id) },
                              ungroupAction: { model.ungroup(item.id) })
                .offset(x: item.id == draggingID ? dragOffset : 0)
                .zIndex(item.id == draggingID ? 1 : 0)
                .gesture(dragGesture(for: item))
            }
        }
        .padding(padding)
        .fixedSize()
    }

    private func dragGesture(for item: SwitcherItem) -> some Gesture {
        // 关键:用 .global 坐标系。默认的 .local 坐标系会随卡片在 HStack 里的
        // 布局位置移动 —— 一旦重排,被拖卡片的本地原点跳一个槽位,手不动 translation
        // 也会跳变,从而反复触发反向 move,两张卡片黏在一起来回抖动。
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                if draggingID != item.id {
                    draggingID = item.id
                    dragStartIndex = model.items.firstIndex(where: { $0.id == item.id })
                }
                // 目标位置只由「固定的起始下标 + 绝对位移」决定,
                // 不用会随交换变化的当前下标,否则会左右横跳。
                guard let start = dragStartIndex else { return }
                let current = model.items.firstIndex(where: { $0.id == item.id }) ?? start
                // 滞后:处在某个槽位后,需要多越过 hysteresis 个槽宽才切到下一槽,
                // 避免指针恰好停在半个槽位边界上时反复翻。
                let hysteresis: CGFloat = 0.2
                let currentShift = CGFloat(current - start)
                let raw = value.translation.width / slotWidth
                let biased = raw > currentShift ? raw - hysteresis : raw + hysteresis
                let shift = Int(biased.rounded())
                let target = min(max(start + shift, 0), model.items.count - 1)
                if current != target {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        model.move(id: item.id, to: target)
                    }
                }
                // 卡片现处于 target 槽位,其基准相对起点移动了 (target-start) 个槽位,补偿掉即停在指针下
                dragOffset = value.translation.width - CGFloat(target - start) * slotWidth
            }
            .onEnded { _ in
                draggingID = nil
                dragStartIndex = nil
                dragOffset = 0
            }
    }
}

private struct ThumbnailView: View {
    let item: SwitcherItem
    let isActive: Bool
    let isDragging: Bool
    let scale: CGFloat
    let action: () -> Void
    let renameAction: (String?) -> Void
    let closeAction: () -> Void
    let ungroupAction: () -> Void
    @State private var hovering = false

    private var lifted: Bool { hovering || isDragging }
    private var width: CGFloat { SwitcherMetrics.baseCardWidth * scale }
    private var height: CGFloat { SwitcherMetrics.baseCardHeight * scale }
    private var compactScale: CGFloat { min(scale, 1) }
    private var labelSpacing: CGFloat { max(1, 3 * compactScale) }
    private var labelFontSize: CGFloat { max(7, 9 * compactScale) }

    /// card 会在末端整体 scale，因此先把“屏幕上的 48pt 上限”换算回基准坐标。
    /// 同时给图标底部和右侧预留 inset，任何缩放倍率下都不会越过内容区。
    private var appIconBaseSize: CGFloat {
        let contentHeight = SwitcherMetrics.baseCardHeight - SwitcherMetrics.baseTitleBarHeight
        let boundaryLimitedSize = contentHeight - SwitcherMetrics.baseAppIconInset
        let displayCapInBaseCoordinates = SwitcherMetrics.maxAppIconDisplaySize / max(scale, 0.01)
        return min(SwitcherMetrics.baseAppIconSize,
                   boundaryLimitedSize,
                   displayCapInBaseCoordinates)
    }

    var body: some View {
        VStack(spacing: labelSpacing) {
            // 卡片按基准尺寸绘制,再整体缩放,内部元素比例保持不变;外层 frame 预留缩放后的布局尺寸
            card
                .frame(width: SwitcherMetrics.baseCardWidth, height: SwitcherMetrics.baseCardHeight)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(isActive ? Color(red: 0.04, green: 0.52, blue: 1.0) : Color.black.opacity(0.12),
                                lineWidth: isActive ? 2 : 1)
                )
                .animation(.easeInOut(duration: 0.20), value: isActive)
                .scaleEffect(scale, anchor: .center)
                .frame(width: width, height: height)
                .shadow(color: .black.opacity(lifted ? 0.32 : 0.22), radius: isDragging ? 12 : (hovering ? 8 : 4), y: lifted ? 6 : 2)
                .scaleEffect(isDragging ? 1.05 : 1)
                .offset(y: hovering && !isDragging ? -2 : 0)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.easeOut(duration: 0.15), value: isDragging)
            Text(item.displayName)
                .font(.system(size: labelFontSize, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                .lineLimit(1)
                .frame(maxWidth: width)
        }
        .contentShape(Rectangle())
        .overlay(
            SecondaryClickMenuCatcher(currentName: item.displayName,
                                      defaultName: item.appName,
                                      renameAction: renameAction,
                                      closeAction: closeAction,
                                      ungroupAction: ungroupAction)
        )
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .help(item.title.isEmpty ? item.appName : item.title)
    }

    /// 迷你窗口卡片:红绿灯标题栏 + 骨架内容 + 右下角 app 图标
    private var card: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 3.5, height: 3.5)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 3.5, height: 3.5)
                Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 3.5, height: 3.5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .frame(height: SwitcherMetrics.baseTitleBarHeight)
            .background(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.91)],
                                       startPoint: .top, endPoint: .bottom))

            ZStack(alignment: .bottomTrailing) {
                Color.white
                VStack(alignment: .leading, spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.89)).frame(width: 32, height: 4)
                    RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.93)).frame(width: 46, height: 4)
                    Spacer(minLength: 0)
                }
                .padding(5)
                .frame(maxWidth: .infinity, alignment: .leading)

                Group {
                    if let icon = item.icon {
                        Image(nsImage: icon).resizable().interpolation(.high)
                    } else {
                        RoundedRectangle(cornerRadius: 4).fill(Color.gray)
                    }
                }
                .frame(width: appIconBaseSize, height: appIconBaseSize)
                .padding([.trailing, .bottom], SwitcherMetrics.baseAppIconInset)
            }
        }
    }
}

/// SwiftUI contextMenu 在 nonactivating NSPanel 中会和外层 DragGesture 争抢
/// 次要点击。这里直接接住 AppKit 的右键事件；普通点击、悬停和拖动都返回 nil，
/// 继续由下层 SwiftUI 视图处理。
private struct SecondaryClickMenuCatcher: NSViewRepresentable {
    let currentName: String
    let defaultName: String
    let renameAction: (String?) -> Void
    let closeAction: () -> Void
    let ungroupAction: () -> Void

    func makeNSView(context: Context) -> SecondaryClickCatcherView {
        let view = SecondaryClickCatcherView()
        view.updateActions(currentName: currentName,
                           defaultName: defaultName,
                           rename: renameAction,
                           close: closeAction,
                           ungroup: ungroupAction)
        return view
    }

    func updateNSView(_ nsView: SecondaryClickCatcherView, context: Context) {
        nsView.updateActions(currentName: currentName,
                             defaultName: defaultName,
                             rename: renameAction,
                             close: closeAction,
                             ungroup: ungroupAction)
    }
}

private final class SecondaryClickCatcherView: NSView {
    private let menuTarget = SecondaryClickMenuTarget()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func updateActions(currentName: String,
                       defaultName: String,
                       rename: @escaping (String?) -> Void,
                       close: @escaping () -> Void,
                       ungroup: @escaping () -> Void) {
        menuTarget.currentName = currentName
        menuTarget.defaultName = defaultName
        menuTarget.renameAction = rename
        menuTarget.closeAction = close
        menuTarget.ungroupAction = ungroup
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point), let event = NSApp.currentEvent else { return nil }
        switch event.type {
        case .rightMouseDown, .rightMouseUp:
            return self
        case .leftMouseDown, .leftMouseUp:
            return event.modifierFlags.contains(.control) ? self : nil
        default:
            return nil
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        showMenu(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.control) else {
            super.mouseDown(with: event)
            return
        }
        showMenu(with: event)
    }

    private func showMenu(with event: NSEvent) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let renameItem = NSMenuItem(title: "重命名",
                                    action: #selector(SecondaryClickMenuTarget.performRename),
                                    keyEquivalent: "")
        renameItem.target = menuTarget
        menu.addItem(renameItem)
        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: "关闭窗口",
                                   action: #selector(SecondaryClickMenuTarget.performClose),
                                   keyEquivalent: "")
        closeItem.target = menuTarget
        menu.addItem(closeItem)
        menu.addItem(.separator())

        let ungroupItem = NSMenuItem(title: "取消分组",
                                     action: #selector(SecondaryClickMenuTarget.performUngroup),
                                     keyEquivalent: "")
        ungroupItem.target = menuTarget
        menu.addItem(ungroupItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

private final class SecondaryClickMenuTarget: NSObject {
    var currentName = ""
    var defaultName = ""
    var renameAction: (String?) -> Void = { _ in }
    var closeAction: () -> Void = {}
    var ungroupAction: () -> Void = {}

    @objc func performRename() {
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = currentName
        input.placeholderString = defaultName

        let alert = NSAlert()
        alert.messageText = "重命名 Tab"
        alert.informativeText = "输入空白名称将恢复显示应用名称。"
        alert.alertStyle = .informational
        alert.accessoryView = input
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.window.level = .floating
        alert.window.initialFirstResponder = input

        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            input.selectText(nil)
        }

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let trimmedName = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        renameAction(trimmedName.isEmpty ? nil : trimmedName)
    }

    @objc func performClose() {
        closeAction()
    }

    @objc func performUngroup() {
        ungroupAction()
    }
}
