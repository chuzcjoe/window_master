import Foundation
import Combine
import CoreGraphics

/// 切换条停靠的屏幕角落
enum StripCorner: String, CaseIterable {
    case topLeft, bottomLeft, topRight, bottomRight

    var title: String {
        switch self {
        case .topLeft: return "Top left"
        case .bottomLeft: return "Bottom left"
        case .topRight: return "Top right"
        case .bottomRight: return "Bottom right"
        }
    }

    var isRight: Bool { self == .topRight || self == .bottomRight }
    var isTop: Bool { self == .topLeft || self == .topRight }
}

/// 全局可调设置。缩略图高度、停靠角落由菜单调节,持久化到 UserDefaults,
/// SwiftUI 视图与悬浮面板都订阅它以实时更新。
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let minHeight: CGFloat = 16
    /// 保持紧凑的可调范围；滑杆全程按实际高度线性变化。
    static let maxHeight: CGFloat = 30
    static let defaultHeight: CGFloat = 23

    private static let heightKey = "thumbnailHeight"
    private static let cornerKey = "stripCorner"

    /// 缩略图卡片高度(pt);宽度按基准比例跟随
    @Published var thumbnailHeight: CGFloat {
        didSet { UserDefaults.standard.set(Double(thumbnailHeight), forKey: Self.heightKey) }
    }

    /// 切换条停靠的屏幕角落
    @Published var stripCorner: StripCorner {
        didSet { UserDefaults.standard.set(stripCorner.rawValue, forKey: Self.cornerKey) }
    }

    private init() {
        let stored = UserDefaults.standard.double(forKey: Self.heightKey)
        let value = stored > 0 ? CGFloat(stored) : Self.defaultHeight
        thumbnailHeight = min(max(value, Self.minHeight), Self.maxHeight)

        let rawCorner = UserDefaults.standard.string(forKey: Self.cornerKey)
        stripCorner = rawCorner.flatMap(StripCorner.init(rawValue:)) ?? .topLeft
    }

    /// 相对基准卡片尺寸的缩放系数
    var thumbnailScale: CGFloat {
        thumbnailHeight / SwitcherMetrics.baseCardHeight
    }
}
