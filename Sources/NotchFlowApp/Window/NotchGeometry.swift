import AppKit
import NotchFlowCore

extension NotchMetrics {
    public static func detect(for screen: NSScreen? = nil) -> NotchMetrics {
        let targetScreen = screen ?? preferredNotchScreen() ?? NSScreen.main
        guard let targetScreen else {
            return NotchMetrics(
                hasPhysicalNotch: false,
                notchWidth: 184,
                notchHeight: 32,
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982)
            )
        }

        let frame = targetScreen.frame
        let topInset = targetScreen.safeAreaInsets.top

        if topInset > 0,
           let leftArea = targetScreen.auxiliaryTopLeftArea,
           let rightArea = targetScreen.auxiliaryTopRightArea {
            let computedNotchWidth = rightArea.minX - leftArea.maxX
            let clampedWidth = max(120, min(320, computedNotchWidth))
            let auxHeight = min(leftArea.height, rightArea.height)
            let rawHeight = auxHeight > 0 ? min(topInset, auxHeight) : topInset
            let clampedHeight = max(24, min(64, rawHeight))
            let computedCenterX = (leftArea.maxX + rightArea.minX) / 2.0
            return NotchMetrics(
                hasPhysicalNotch: true,
                notchWidth: clampedWidth,
                notchHeight: clampedHeight,
                notchCenterX: computedCenterX,
                screenFrame: frame
            )
        }

        return NotchMetrics(
            hasPhysicalNotch: false,
            notchWidth: 176,
            notchHeight: 32,
            screenFrame: frame
        )
    }

    public static func preferredNotchScreen() -> NSScreen? {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}
