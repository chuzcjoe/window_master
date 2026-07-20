import AppKit
import Combine

struct SwitcherItem: Identifiable {
    let id: CGWindowID
    let appName: String
    let title: String
    let icon: NSImage?
}

/// 缩略图切换条的数据源,由 WindowManager 更新、SwiftUI 视图订阅
final class SwitcherModel: ObservableObject {
    @Published var items: [SwitcherItem] = []
    @Published var activeID: CGWindowID?
    var onSelect: ((CGWindowID) -> Void)?
    var onClose: ((CGWindowID) -> Void)?
    var onUngroup: ((CGWindowID) -> Void)?
    /// 用户拖动缩略图重排后回调新的 id 顺序,由 ScreenStack 写回 order
    var onReorder: (([CGWindowID]) -> Void)?

    func select(_ id: CGWindowID) {
        onSelect?(id)
    }

    func close(_ id: CGWindowID) {
        onClose?(id)
    }

    func ungroup(_ id: CGWindowID) {
        onUngroup?(id)
    }

    /// 把某张卡片移到目标下标,并把新顺序通知出去
    func move(id: CGWindowID, to destination: Int) {
        guard let source = items.firstIndex(where: { $0.id == id }), source != destination else { return }
        var newItems = items
        let moved = newItems.remove(at: source)
        newItems.insert(moved, at: min(max(destination, 0), newItems.count))
        items = newItems
        onReorder?(newItems.map(\.id))
    }
}
