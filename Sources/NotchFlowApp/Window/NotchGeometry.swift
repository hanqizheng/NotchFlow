import AppKit
import Foundation

public struct NotchMetrics: Equatable, Sendable {
    public let hasPhysicalNotch: Bool
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat
    public let notchCenterX: CGFloat
    public let screenFrame: CGRect
    public let earRadius: CGFloat

    public init(
        hasPhysicalNotch: Bool,
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        notchCenterX: CGFloat? = nil,
        screenFrame: CGRect,
        earRadius: CGFloat = 10
    ) {
        self.hasPhysicalNotch = hasPhysicalNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.notchCenterX = notchCenterX ?? screenFrame.midX
        self.screenFrame = screenFrame
        self.earRadius = earRadius
    }

    public var compactWingWidth: CGFloat {
        76
    }

    public func compactWingWidth(isActivityMode: Bool, stackedCount: Int = 1) -> CGFloat {
        if !isActivityMode {
            return compactWingWidth
        }
        switch stackedCount {
        case ...1:
            return 62
        case 2:
            return 66
        default:
            return 74
        }
    }

    public func compactWidth(isActivityMode: Bool, stackedCount: Int = 1) -> CGFloat {
        let wing = compactWingWidth(isActivityMode: isActivityMode, stackedCount: stackedCount)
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
        // Match the physical notch bottom edge exactly across all MacBook models and scaled resolutions.
        hasPhysicalNotch ? notchHeight : max(notchHeight, 34)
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
