import AppKit
import Foundation

public struct NotchMetrics: Equatable, Sendable {
    public let hasPhysicalNotch: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat
    public let screenFrame: CGRect
    public let earRadius: CGFloat

    public init(
        hasPhysicalNotch: Bool,
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        screenFrame: CGRect,
        earRadius: CGFloat = 10
    ) {
        self.hasPhysicalNotch = hasPhysicalNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.screenFrame = screenFrame
        self.earRadius = earRadius
    }

    public var compactWingWidth: CGFloat {
        76
    }

    public func compactWingWidth(isActivityMode: Bool) -> CGFloat {
        isActivityMode ? 62 : compactWingWidth
    }

    public func compactWidth(isActivityMode: Bool) -> CGFloat {
        let wing = compactWingWidth(isActivityMode: isActivityMode)
        let natural = notchWidth + (wing * 2) + (compactEarRadius * 2)
        return min(max(natural, notchWidth + 96), screenFrame.width - 80)
    }

    public var compactEarRadius: CGFloat {
        10
    }

    public var expandedEarRadius: CGFloat {
        14
    }

    public var compactWidth: CGFloat {
        let natural = notchWidth + (compactWingWidth * 2) + (compactEarRadius * 2)
        return min(max(natural, 336), screenFrame.width - 80)
    }

    public var compactHeight: CGFloat {
        max(notchHeight, 36)
    }

    public var expandedWidth: CGFloat {
        min(max(notchWidth + 300, 512), screenFrame.width - 48)
    }

    public func expandedHeight(stepCount: Int, hasMultiWorkflowBar: Bool) -> CGFloat {
        let clampedSteps = min(max(stepCount, 1), 6)
        let topClearance = max(notchHeight + 4, 40)
        let tabBarHeight: CGFloat = hasMultiWorkflowBar ? 42 : 0
        let headerHeight: CGFloat = 52
        let progressBarHeight: CGFloat = 16
        let stepsHeight = CGFloat(clampedSteps) * 39
        let bottomPadding: CGFloat = 16
        return topClearance + tabBarHeight + headerHeight + progressBarHeight + stepsHeight + bottomPadding
    }

    public var panelCanvasSize: CGSize {
        CGSize(width: max(expandedWidth + 76, 600), height: 580)
    }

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
            let computedNotchWidth = frame.width - leftArea.width - rightArea.width
            let clampedWidth = max(140, min(260, computedNotchWidth))
            let clampedHeight = max(28, min(44, topInset))
            return NotchMetrics(
                hasPhysicalNotch: true,
                notchWidth: clampedWidth,
                notchHeight: clampedHeight,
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
