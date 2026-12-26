import CoreGraphics
import Foundation

public enum IslandPresentationState: Equatable, Sendable {
    case idle
    case compact
    case peek
    case reminder
    case recap
    case expanded
}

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

    public var maximumExpandedHeight: CGFloat {
        max(notchHeight, min(panelCanvasSize.height, screenFrame.height) - 24)
    }

    public var topClearance: CGFloat { max(40, notchHeight + 4) }
    public static let pendingRowHeight: CGFloat = 64
    public static let pendingHeaderHeight: CGFloat = 36
    public static let pendingBottomInset: CGFloat = 16

    public func pendingViewport(count: Int) -> CGFloat {
        let available = maximumExpandedHeight - topClearance - Self.pendingHeaderHeight - Self.pendingBottomInset
        return min(max(1, available), CGFloat(count) * Self.pendingRowHeight)
    }

    public func pendingHeight(count: Int) -> CGFloat {
        topClearance + Self.pendingHeaderHeight + pendingViewport(count: count) + Self.pendingBottomInset
    }

    public var prominentSize: CGSize {
        CGSize(width: min(expandedWidth, 512), height: min(maximumExpandedHeight, topClearance + 148))
    }

    public func recapSize(count: Int) -> CGSize {
        CGSize(width: min(476, expandedWidth),
               height: min(maximumExpandedHeight, topClearance + 52 + CGFloat(min(4, count)) * 48))
    }

    public func islandSize(
        for state: IslandPresentationState,
        workflow: WorkflowState?,
        workflows: [WorkflowState],
        measuredHeight: CGFloat?
    ) -> CGSize {
        if state == .recap {
            return recapSize(count: 1)
        }
        if state == .reminder {
            return CGSize(width: min(368, expandedWidth), height: topClearance + 36)
        }
        guard let workflow, state != .idle else { return CGSize(width: notchWidth, height: notchHeight) }
        if state == .peek {
            return CGSize(width: min(472, expandedWidth), height: topClearance + 88)
        }
        if state == .compact {
            let count = workflows.lazy.filter { $0.id == workflow.id || $0.isCompactCandidate }.prefix(3).count
            return CGSize(width: compactWidth(isActivityMode: workflow.isActivityMode, stackedCount: count),
                          height: compactHeight)
        }
        let height = measuredHeight ?? expandedHeight(stepCount: workflow.steps.count,
                                                      hasMultiWorkflowBar: workflows.count > 1)
        return CGSize(width: expandedWidth, height: min(maximumExpandedHeight, max(notchHeight, height)))
    }

    public func hitRect(for size: CGSize, expanded: Bool) -> CGRect {
        let padding: CGFloat = expanded ? 10 : 6
        return CGRect(x: notchCenterX - size.width / 2, y: screenFrame.maxY - size.height,
                      width: size.width, height: size.height).insetBy(dx: -padding, dy: -padding)
    }

    public static func detailHeightLimit(maximum: CGFloat, navigation: CGFloat) -> CGFloat {
        max(1, maximum - navigation - 16)
    }
}
