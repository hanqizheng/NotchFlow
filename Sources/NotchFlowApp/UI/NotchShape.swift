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
