import AppKit

// 两套全局坐标系的换算:
// CG/AX 坐标原点在主屏左上角、y 轴向下;Cocoa(NSScreen)原点在主屏左下角、y 轴向上。
enum ScreenGeometry {
    private static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.maxY ?? 0
    }

    static func cgRect(fromCocoa rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func cgFrame(of screen: NSScreen) -> CGRect {
        cgRect(fromCocoa: screen.frame)
    }

    /// 可见区域(去掉菜单栏和 Dock),CG 坐标
    static func cgVisibleFrame(of screen: NSScreen) -> CGRect {
        cgRect(fromCocoa: screen.visibleFrame)
    }

    static func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { cgFrame(of: $0).contains(point) }
    }
}
