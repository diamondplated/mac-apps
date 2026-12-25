import Foundation

/// Where the preview sits next to its Dock icon.
enum PreviewPlacement {
    static func origin(size: CGSize, dockFrame: CGRect, orientation: DockOrientation, visibleFrame: CGRect) -> CGPoint {
        var origin = CGPoint.zero
        switch orientation {
        case .bottom:
            origin.x = clampX(dockFrame.midX - size.width / 2, width: size.width, in: visibleFrame)
            origin.y = min(dockFrame.maxY + 14, visibleFrame.maxY - size.height - 10)
        case .left:
            origin.x = min(dockFrame.maxX + 14, visibleFrame.maxX - size.width - 10)
            origin.y = clampY(dockFrame.midY - size.height / 2, height: size.height, in: visibleFrame)
        case .right:
            origin.x = max(dockFrame.minX - size.width - 14, visibleFrame.minX + 10)
            origin.y = clampY(dockFrame.midY - size.height / 2, height: size.height, in: visibleFrame)
        }
        return origin
    }

    /// The origin after a control changed what the preview shows. The cards stay where
    /// they were instead of re-centring, so the next one slides under the pointer. If the
    /// preview shrank out from under the pointer, its trailing edge stays put instead.
    static func origin(
        keeping current: CGRect, pointer: CGPoint, size: CGSize,
        dockFrame: CGRect, orientation: DockOrientation, visibleFrame: CGRect
    ) -> CGPoint {
        var origin = origin(size: size, dockFrame: dockFrame, orientation: orientation, visibleFrame: visibleFrame)
        switch orientation {
        case .bottom:
            let leading = current.minX
            let trailing = current.maxX - size.width
            origin.x = clampX(pointer.x > leading + size.width ? trailing : leading, width: size.width, in: visibleFrame)
        case .left, .right:
            origin.y = clampY(current.maxY - size.height, height: size.height, in: visibleFrame)
        }
        return origin
    }

    private static func clampX(_ x: CGFloat, width: CGFloat, in visible: CGRect) -> CGFloat {
        max(visible.minX + 16, min(x, visible.maxX - width - 16))
    }

    private static func clampY(_ y: CGFloat, height: CGFloat, in visible: CGRect) -> CGFloat {
        max(visible.minY + 16, min(y, visible.maxY - height - 16))
    }
}
