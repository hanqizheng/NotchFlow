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
            isAnimating: isAnimating,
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
            isAnimating: isAnimating,
            showCenterDot: showCenterDot
        )
    }
}

/// GPU-composited pulsing radar ring rendered on standalone CAShapeLayers.
/// Runs inside WindowServer's Core Animation render server with ~0.0% main-thread CPU
/// to deliver an unmistakable high-priority attention cue when an AI CLI waits for user approval or selection.
struct HardwareAttentionPulseView: NSViewRepresentable {
    let color: Color
    let size: CGFloat
    var isAnimating: Bool = true

    func makeNSView(context: Context) -> AttentionPulseLayerView {
        let view = AttentionPulseLayerView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.configure(color: NSColor(color), size: size, isAnimating: isAnimating)
        return view
    }

    func updateNSView(_ nsView: AttentionPulseLayerView, context: Context) {
        nsView.configure(color: NSColor(color), size: size, isAnimating: isAnimating)
    }
}

final class AttentionPulseLayerView: NSView {
    private let ringLayer = CAShapeLayer()
    private let glowLayer = CAShapeLayer()
    private var currentSize: CGFloat = 0
    private var currentColor: NSColor?
    private var currentAnimating = false

    private static let pulseKey = "notchflow.hw.attention.pulse"
    private static let glowKey = "notchflow.hw.attention.glow"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false

        glowLayer.fillColor = NSColor.clear.cgColor
        layer?.addSublayer(glowLayer)

        ringLayer.fillColor = NSColor.clear.cgColor
        ringLayer.lineWidth = 1.8
        layer?.addSublayer(ringLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func configure(color: NSColor, size: CGFloat, isAnimating: Bool) {
        if size != currentSize {
            currentSize = size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            glowLayer.frame = bounds
            ringLayer.frame = bounds
            let inset = max(1.0, size * 0.08)
            let circle = CGPath(ellipseIn: bounds.insetBy(dx: inset, dy: inset), transform: nil)
            glowLayer.path = circle
            ringLayer.path = circle
            ringLayer.lineWidth = max(1.4, size * 0.085)
            CATransaction.commit()
        }

        if currentColor != color {
            currentColor = color
            let cg = color.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ringLayer.strokeColor = cg
            glowLayer.fillColor = color.withAlphaComponent(0.26).cgColor
            CATransaction.commit()
        }

        if isAnimating != currentAnimating {
            currentAnimating = isAnimating
            if isAnimating {
                if ringLayer.animation(forKey: Self.pulseKey) == nil {
                    let scale = CABasicAnimation(keyPath: "transform.scale")
                    scale.fromValue = 0.88
                    scale.toValue = 1.48

                    let opacity = CABasicAnimation(keyPath: "opacity")
                    opacity.fromValue = 0.95
                    opacity.toValue = 0.0

                    let group = CAAnimationGroup()
                    group.animations = [scale, opacity]
                    group.duration = 1.35
                    group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    group.repeatCount = .infinity
                    group.isRemovedOnCompletion = false
                    ringLayer.add(group, forKey: Self.pulseKey)
                }
                if glowLayer.animation(forKey: Self.glowKey) == nil {
                    let breathe = CABasicAnimation(keyPath: "opacity")
                    breathe.fromValue = 0.35
                    breathe.toValue = 0.95
                    breathe.duration = 0.72
                    breathe.autoreverses = true
                    breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    breathe.repeatCount = .infinity
                    breathe.isRemovedOnCompletion = false
                    glowLayer.add(breathe, forKey: Self.glowKey)
                }
            } else {
                ringLayer.removeAnimation(forKey: Self.pulseKey)
                glowLayer.removeAnimation(forKey: Self.glowKey)
            }
        }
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
