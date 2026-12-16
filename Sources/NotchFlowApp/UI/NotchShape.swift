import SwiftUI

public struct NotchShape: InsettableShape {
    public var topCornerRadius: CGFloat
    public var bottomCornerRadius: CGFloat
    public var insetAmount: CGFloat = 0

    public init(topCornerRadius: CGFloat = 10, bottomCornerRadius: CGFloat = 18) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    public func inset(by amount: CGFloat) -> NotchShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let topR = min(topCornerRadius, insetRect.width / 6, insetRect.height / 2)
        let botR = min(bottomCornerRadius, (insetRect.width - topR * 2) / 2, max(0, insetRect.height - topR))

        var path = Path()
        // Start at top-left outer ear tip
        path.move(to: CGPoint(x: insetRect.minX, y: insetRect.minY))

        // Concave left ear transitioning down into body
        path.addQuadCurve(
            to: CGPoint(x: insetRect.minX + topR, y: insetRect.minY + topR),
            control: CGPoint(x: insetRect.minX + topR, y: insetRect.minY)
        )

        // Left vertical edge down to bottom-left corner
        path.addLine(to: CGPoint(x: insetRect.minX + topR, y: insetRect.maxY - botR))

        // Smooth bottom-left corner
        path.addQuadCurve(
            to: CGPoint(x: insetRect.minX + topR + botR, y: insetRect.maxY),
            control: CGPoint(x: insetRect.minX + topR, y: insetRect.maxY)
        )

        // Bottom edge
        path.addLine(to: CGPoint(x: insetRect.maxX - topR - botR, y: insetRect.maxY))

        // Smooth bottom-right corner
        path.addQuadCurve(
            to: CGPoint(x: insetRect.maxX - topR, y: insetRect.maxY - botR),
            control: CGPoint(x: insetRect.maxX - topR, y: insetRect.maxY)
        )

        // Right vertical edge up to concave right ear
        path.addLine(to: CGPoint(x: insetRect.maxX - topR, y: insetRect.minY + topR))

        // Concave right ear transitioning out to top-right tip
        path.addQuadCurve(
            to: CGPoint(x: insetRect.maxX, y: insetRect.minY),
            control: CGPoint(x: insetRect.maxX - topR, y: insetRect.minY)
        )

        path.closeSubpath()
        return path
    }
}

/// Single continuous path combining an active top folder-tab (with concave bottom ears matching `NotchShape`)
/// and the tab tray body underneath — zero seams, zero borders, and smoothly animatable across tabs.
public struct UnifiedWindowTrayShape: Shape {
    public var tabBarHeight: CGFloat
    public var activeTabMinX: CGFloat
    public var activeTabMaxX: CGFloat
    public var topTabRadius: CGFloat
    public var earRadius: CGFloat
    public var trayCornerRadius: CGFloat

    public init(
        tabBarHeight: CGFloat = 26,
        activeTabMinX: CGFloat,
        activeTabMaxX: CGFloat,
        topTabRadius: CGFloat = 9,
        earRadius: CGFloat = 9,
        trayCornerRadius: CGFloat = 11
    ) {
        self.tabBarHeight = tabBarHeight
        self.activeTabMinX = activeTabMinX
        self.activeTabMaxX = activeTabMaxX
        self.topTabRadius = topTabRadius
        self.earRadius = earRadius
        self.trayCornerRadius = trayCornerRadius
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(activeTabMinX, activeTabMaxX) }
        set {
            activeTabMinX = newValue.first
            activeTabMaxX = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        guard rect.width > 8, rect.height > tabBarHeight + 4 else {
            return Path(roundedRect: rect, cornerRadius: trayCornerRadius)
        }

        let x0 = rect.minX
        let x1 = rect.maxX
        let yTop = rect.minY
        let yMid = rect.minY + tabBarHeight
        let yBot = rect.maxY

        let minTabW: CGFloat = 24
        let tMin = max(x0, min(activeTabMinX, x1 - minTabW))
        let tMax = max(tMin + minTabW, min(activeTabMaxX, x1))

        let topR = min(topTabRadius, (tMax - tMin) / 2, tabBarHeight / 2)
        let bodyR = min(trayCornerRadius, (x1 - x0) / 2, (yBot - yMid) / 2)
        let maxEarR = min(earRadius, max(0, tabBarHeight - topR))

        let leftGap = max(0, tMin - x0)
        let leftScale = min(1.0, leftGap / max(1.0, bodyR + maxEarR))
        let leftEarR = maxEarR * leftScale
        let tlR = bodyR * leftScale

        let rightGap = max(0, x1 - tMax)
        let rightScale = min(1.0, rightGap / max(1.0, bodyR + maxEarR))
        let rightEarR = maxEarR * rightScale
        let trR = bodyR * rightScale

        var path = Path()

        // Start at bottom-left corner's vertical entry
        path.move(to: CGPoint(x: x0, y: yBot - bodyR))

        // Left wall up to tray top-left corner
        path.addLine(to: CGPoint(x: x0, y: yMid + tlR))

        if tlR > 0.01 {
            path.addQuadCurve(
                to: CGPoint(x: x0 + tlR, y: yMid),
                control: CGPoint(x: x0, y: yMid)
            )
        }

        // Tray top edge leading to left concave ear of the active window tab
        if tMin - leftEarR > x0 + tlR + 0.01 {
            path.addLine(to: CGPoint(x: tMin - leftEarR, y: yMid))
        }

        if leftEarR > 0.01 {
            path.addQuadCurve(
                to: CGPoint(x: tMin, y: yMid - leftEarR),
                control: CGPoint(x: tMin, y: yMid)
            )
        }

        // Active tab left wall -> top-left convex corner
        path.addLine(to: CGPoint(x: tMin, y: yTop + topR))
        path.addQuadCurve(
            to: CGPoint(x: tMin + topR, y: yTop),
            control: CGPoint(x: tMin, y: yTop)
        )

        // Active tab top edge -> top-right convex corner
        path.addLine(to: CGPoint(x: tMax - topR, y: yTop))
        path.addQuadCurve(
            to: CGPoint(x: tMax, y: yTop + topR),
            control: CGPoint(x: tMax, y: yTop)
        )

        // Active tab right wall -> right concave ear flowing into tray top edge
        path.addLine(to: CGPoint(x: tMax, y: yMid - rightEarR))
        if rightEarR > 0.01 {
            path.addQuadCurve(
                to: CGPoint(x: tMax + rightEarR, y: yMid),
                control: CGPoint(x: tMax, y: yMid)
            )
        }

        // Tray top edge -> top-right convex corner
        if x1 - trR > tMax + rightEarR + 0.01 {
            path.addLine(to: CGPoint(x: x1 - trR, y: yMid))
        }
        if trR > 0.01 {
            path.addQuadCurve(
                to: CGPoint(x: x1, y: yMid + trR),
                control: CGPoint(x: x1, y: yMid)
            )
        }

        // Right wall down to bottom-right corner
        path.addLine(to: CGPoint(x: x1, y: yBot - bodyR))
        path.addQuadCurve(
            to: CGPoint(x: x1 - bodyR, y: yBot),
            control: CGPoint(x: x1, y: yBot)
        )

        // Bottom edge to bottom-left corner
        path.addLine(to: CGPoint(x: x0 + bodyR, y: yBot))
        path.addQuadCurve(
            to: CGPoint(x: x0, y: yBot - bodyR),
            control: CGPoint(x: x0, y: yBot)
        )

        path.closeSubpath()
        return path
    }
}

public extension Color {
    static func fromHex(_ hex: String?, fallback: Color = Color(red: 0.19, green: 0.82, blue: 0.35)) -> Color {
        guard let hex else { return fallback }
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return fallback
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
