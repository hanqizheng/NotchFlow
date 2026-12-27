import AppKit
import QuartzCore
import SwiftUI

/// GPU-composited spinning arc rendered on a standalone CAShapeLayer / CABasicAnimation.
/// Runs entirely inside WindowServer's Core Animation render server with ~0.0% main-thread CPU
/// (unlike SwiftUI `withAnimation(.repeatForever)` which triggers 60fps NSDisplayCycle layout passes).
struct HardwareSpinnerView: NSViewRepresentable {
    let color: Color
    let lineWidth: CGFloat
    let size: CGFloat
    let duration: Double
    let isAnimating: Bool
    var showCenterDot: Bool = false

    func makeNSView(context: Context) -> SpinnerLayerView {
        let view = SpinnerLayerView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.configure(
            color: NSColor(color),
            lineWidth: lineWidth,
            size: size,
            duration: duration,
            isAnimating: isAnimating && !context.environment.accessibilityReduceMotion,
            showCenterDot: showCenterDot
        )
        return view
    }

    func updateNSView(_ nsView: SpinnerLayerView, context: Context) {
        nsView.configure(
            color: NSColor(color),
            lineWidth: lineWidth,
            size: size,
            duration: duration,
            isAnimating: isAnimating && !context.environment.accessibilityReduceMotion,
            showCenterDot: showCenterDot
        )
    }
}

final class SpinnerLayerView: NSView {
    private let arcLayer = CAShapeLayer()
    private let dotLayer = CAShapeLayer()
    private var currentSize: CGFloat = 0
    private var currentLineWidth: CGFloat = 0
    private var currentColor: NSColor?
    private var currentDuration: Double = 1.2
    private var currentAnimating = false
    private var currentShowDot = false

    private static let spinKey = "notchflow.hw.spin"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        arcLayer.fillColor = NSColor.clear.cgColor
        arcLayer.lineCap = .round
        arcLayer.strokeStart = 0.08
        arcLayer.strokeEnd = 0.66
        layer?.addSublayer(arcLayer)

        dotLayer.isHidden = true
        layer?.addSublayer(dotLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func configure(
        color: NSColor,
        lineWidth: CGFloat,
        size: CGFloat,
        duration: Double,
        isAnimating: Bool,
        showCenterDot: Bool
    ) {
        let geometryChanged = (size != currentSize || lineWidth != currentLineWidth || showCenterDot != currentShowDot)
        let colorChanged = (currentColor != color)

        if geometryChanged {
            currentSize = size
            currentLineWidth = lineWidth
            currentShowDot = showCenterDot

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            arcLayer.frame = bounds
            let inset = max(1.0, lineWidth * 0.7)
            let circleRect = bounds.insetBy(dx: inset, dy: inset)
            arcLayer.path = CGPath(ellipseIn: circleRect, transform: nil)
            arcLayer.lineWidth = lineWidth

            if showCenterDot {
                let dotSize = size * 0.34
                let dotRect = CGRect(
                    x: (size - dotSize) / 2,
                    y: (size - dotSize) / 2,
                    width: dotSize,
                    height: dotSize
                )
                dotLayer.frame = bounds
                dotLayer.path = CGPath(ellipseIn: dotRect, transform: nil)
                dotLayer.isHidden = false
            } else {
                dotLayer.isHidden = true
            }
            CATransaction.commit()
        }

        if colorChanged {
            currentColor = color
            let cgColor = color.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arcLayer.strokeColor = cgColor
            dotLayer.fillColor = cgColor
            CATransaction.commit()
        }

        if isAnimating != currentAnimating || duration != currentDuration {
            currentAnimating = isAnimating
            currentDuration = duration
            if isAnimating {
                if arcLayer.animation(forKey: Self.spinKey) == nil {
                    let anim = CABasicAnimation(keyPath: "transform.rotation.z")
                    anim.fromValue = 0.0
                    anim.toValue = Double.pi * 2.0
                    anim.duration = max(0.4, duration)
                    anim.repeatCount = .infinity
                    anim.isRemovedOnCompletion = false
                    arcLayer.add(anim, forKey: Self.spinKey)
                }
            } else {
                arcLayer.removeAnimation(forKey: Self.spinKey)
            }
        }
    }
}
