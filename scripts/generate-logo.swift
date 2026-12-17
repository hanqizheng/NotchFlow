#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// ============================================================================
// NotchFlow Geometric Brand Asset Generator
// ============================================================================
// Canonical mathematical construction (1024 × 1024 artboard, 64px grid module):
//   - Every wave contour is strictly G1-continuous, composed exclusively of:
//       1. Circular arcs of uniform radius R = 128 px (= 1/8 canvas)
//       2. Exact Euclidean common internal tangents (straight lines) at ±36° (π/5, cos 36° = φ/2)
//   - Outputs:
//       - assets/AppIcon.icon/Assets/{1-wave1,2-wave2,3-wave3}.svg
//       - Sources/NotchFlowApp/Resources/MenuBar/MenuBar{,Hidden}Template{,@2x}.png
//       - (Optional) --blueprint <path> to render the mathematical construction sheet
//
// Usage:
//   swift scripts/generate-logo.swift
//   swift scripts/generate-logo.swift --blueprint /tmp/notchflow-blueprint.png

struct Vec2 {
    var x: Double
    var y: Double
    static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: Vec2, s: Double) -> Vec2 { Vec2(x: a.x * s, y: a.y * s) }
    var length: Double { hypot(x, y) }
    var angle: Double { atan2(y, x) }
}

enum FeatureKind {
    case crest
    case trough
}

struct CircleNode {
    let kind: FeatureKind
    let center: Vec2
    let radius: Double
}

struct TangentSegment {
    let start: Vec2
    let end: Vec2
    let startAngle: Double
    let endAngle: Double
}

func computeWaveTangent(from a: CircleNode, to b: CircleNode) -> TangentSegment {
    precondition(a.kind != b.kind, "Adjacent wave nodes must alternate between crest and trough")
    let delta = b.center - a.center
    let d = delta.length
    let rSum = a.radius + b.radius
    precondition(d > rSum + 1e-6, "Circles overlap: d=\(d), r1+r2=\(rSum)")
    let baseAngle = delta.angle
    let alpha = acos(rSum / d)
    let cand1 = baseAngle - alpha
    let cand2 = baseAngle + alpha
    let chosenAngle: Double = (a.kind == .crest)
        ? (sin(cand1) < sin(cand2) ? cand1 : cand2)
        : (sin(cand1) > sin(cand2) ? cand1 : cand2)
    let n = Vec2(x: cos(chosenAngle), y: sin(chosenAngle))
    let t1 = a.center + n * a.radius
    let t2 = b.center - n * b.radius
    return TangentSegment(start: t1, end: t2, startAngle: chosenAngle, endAngle: (t2 - b.center).angle)
}

struct GeometricWave {
    let name: String
    let nodes: [CircleNode]
    let segments: [TangentSegment]
    let svgPath: String
    let bottomY: Double

    init(name: String, nodes: [CircleNode], bottomY: Double = 1120) {
        self.name = name
        self.nodes = nodes
        self.bottomY = bottomY
        self.segments = (0..<(nodes.count - 1)).map { computeWaveTangent(from: nodes[$0], to: nodes[$0 + 1]) }

        func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
        var dParts: [String] = []
        let firstPt = segments[0].start
        dParts.append("M \(fmt(firstPt.x)) \(fmt(firstPt.y))")
        for i in 0..<segments.count {
            let seg = segments[i]
            dParts.append("L \(fmt(seg.end.x)) \(fmt(seg.end.y))")
            if i + 1 < segments.count {
                let node = nodes[i + 1]
                let nextSeg = segments[i + 1]
                let sweep = (node.kind == .crest) ? 1 : 0
                dParts.append("A \(fmt(node.radius)) \(fmt(node.radius)) 0 0 \(sweep) \(fmt(nextSeg.start.x)) \(fmt(nextSeg.start.y))")
            }
        }
        let lastPt = segments.last!.end
        self.svgPath = dParts.joined(separator: " ") + " L \(fmt(lastPt.x)) \(fmt(bottomY)) L \(fmt(firstPt.x)) \(fmt(bottomY)) Z"
    }

    func buildCGPath(closed: Bool) -> CGPath {
        let path = CGMutablePath()
        let firstPt = segments[0].start
        path.move(to: CGPoint(x: firstPt.x, y: firstPt.y))
        for i in 0..<segments.count {
            let seg = segments[i]
            path.addLine(to: CGPoint(x: seg.end.x, y: seg.end.y))
            if i + 1 < segments.count {
                let node = nodes[i + 1]
                let nextSeg = segments[i + 1]
                path.addArc(
                    center: CGPoint(x: node.center.x, y: node.center.y),
                    radius: node.radius,
                    startAngle: seg.endAngle,
                    endAngle: nextSeg.startAngle,
                    clockwise: node.kind == .trough
                )
            }
        }
        if closed {
            let lastPt = segments.last!.end
            path.addLine(to: CGPoint(x: lastPt.x, y: bottomY))
            path.addLine(to: CGPoint(x: firstPt.x, y: bottomY))
            path.closeSubpath()
        }
        return path
    }
}

func buildConstantSlopeWave(
    name: String,
    startX: Double,
    slopeDeg: Double,
    radius: Double,
    apexes: [(FeatureKind, Double)]
) -> GeometricWave {
    let theta = slopeDeg * .pi / 180.0
    let tanTheta = tan(theta)
    let halfTan = tan(theta / 2.0)
    let minH = 2.0 * radius * (1.0 - cos(theta)) + 1.0

    var nodes: [CircleNode] = []
    var curX = startX
    for (idx, (kind, apexY)) in apexes.enumerated() {
        if idx > 0 {
            let H = abs(apexY - apexes[idx - 1].1)
            precondition(H >= minH, "Wave \(name) seg \(idx): H=\(H) < minH=\(minH)")
            curX += H / tanTheta + 2.0 * radius * halfTan
        }
        let cy = (kind == .crest) ? (apexY + radius) : (apexY - radius)
        nodes.append(CircleNode(kind: kind, center: Vec2(x: curX, y: cy), radius: radius))
    }
    return GeometricWave(name: name, nodes: nodes)
}

func waveCenteredAt(
    name: String,
    anchorIndex: Int,
    anchorX: Double,
    slopeDeg: Double,
    radius: Double,
    apexes: [(FeatureKind, Double)]
) -> GeometricWave {
    let temp = buildConstantSlopeWave(name: name, startX: 0, slopeDeg: slopeDeg, radius: radius, apexes: apexes)
    let shift = anchorX - temp.nodes[anchorIndex].center.x
    return buildConstantSlopeWave(name: name, startX: shift, slopeDeg: slopeDeg, radius: radius, apexes: apexes)
}

// Canonical geometry constants
let arcRadius = 128.0 // 1/8 of 1024px artboard
let slopeDeg = 36.0   // π/5 (cos 36° = φ/2)

let wave1 = waveCenteredAt(
    name: "wave1",
    anchorIndex: 3,
    anchorX: 512,
    slopeDeg: slopeDeg,
    radius: arcRadius,
    apexes: [
        (.trough, 576),
        (.crest,  432),
        (.trough, 512),
        (.crest,  320),
        (.trough, 576),
        (.crest,  496),
        (.trough, 640),
    ]
)

let wave1MenuBar = waveCenteredAt(
    name: "wave1-menubar",
    anchorIndex: 1,
    anchorX: 512,
    slopeDeg: slopeDeg,
    radius: arcRadius,
    apexes: [
        (.trough, 640),
        (.crest,  320),
        (.trough, 640),
    ]
)

let wave2 = waveCenteredAt(
    name: "wave2",
    anchorIndex: 3,
    anchorX: 784,
    slopeDeg: slopeDeg,
    radius: arcRadius,
    apexes: [
        (.trough, 688),
        (.crest,  544),
        (.trough, 704),
        (.crest,  464),
        (.trough, 672),
        (.crest,  560),
    ]
)

let wave3 = waveCenteredAt(
    name: "wave3",
    anchorIndex: 1,
    anchorX: 320,
    slopeDeg: slopeDeg,
    radius: arcRadius,
    apexes: [
        (.trough, 800),
        (.crest,  608),
        (.trough, 816),
        (.crest,  688),
        (.trough, 864),
    ]
)

func makeBitmapContext(width: Int, height: Int) -> CGContext {
    let ctx = CGContext(
        data: nil, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    return ctx
}

func savePNG(_ ctx: CGContext, to path: String) throws {
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "NotchFlowLogo", code: 1)
    }
    try data.write(to: URL(fileURLWithPath: path))
}

func renderMenuBarTemplate(pixelSize: Int, hidden: Bool, to path: String) throws {
    let ss = 4
    let hi = pixelSize * ss
    let off = makeBitmapContext(width: hi, height: hi)
    off.translateBy(x: 0, y: CGFloat(hi))
    off.scaleBy(x: 1, y: -1)

    let pad = CGFloat(hi) * (1.0 / 18.0)
    let glyphSize = CGFloat(hi) - 2.0 * pad
    let scale = glyphSize / 1024.0
    let black = CGColor(gray: 0, alpha: 1)

    off.saveGState()
    off.translateBy(x: pad, y: pad)
    off.scaleBy(x: scale, y: scale)

    let squircle = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024), cornerWidth: 230, cornerHeight: 230, transform: nil)
    off.addPath(squircle)
    off.clip()
    off.translateBy(x: 0, y: -144)

    let gapStrokeWidth: CGFloat = 144.0

    off.addPath(wave1MenuBar.buildCGPath(closed: true))
    off.setFillColor(black)
    off.fillPath()

    for layer in [wave2, wave3] {
        off.setBlendMode(.clear)
        off.addPath(layer.buildCGPath(closed: false))
        off.setLineWidth(gapStrokeWidth)
        off.setLineCap(.round)
        off.setLineJoin(.round)
        off.strokePath()
        off.setBlendMode(.normal)
        off.addPath(layer.buildCGPath(closed: true))
        off.setFillColor(black)
        off.fillPath()
    }
    off.restoreGState()

    if hidden {
        off.saveGState()
        off.translateBy(x: pad, y: pad)
        off.scaleBy(x: scale, y: scale)

        let p0 = CGPoint(x: 128, y: 128)
        let p1 = CGPoint(x: 896, y: 896)

        off.setBlendMode(.clear)
        off.setLineWidth(216)
        off.setLineCap(.round)
        off.move(to: p0)
        off.addLine(to: p1)
        off.strokePath()

        off.setBlendMode(.normal)
        off.setStrokeColor(black)
        off.setLineWidth(92)
        off.setLineCap(.round)
        off.move(to: p0)
        off.addLine(to: p1)
        off.strokePath()

        off.restoreGState()
    }

    let out = makeBitmapContext(width: pixelSize, height: pixelSize)
    out.draw(off.makeImage()!, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    try savePNG(out, to: path)
}

func renderBlueprint(to path: String) throws {
    let size = 1024
    let ctx = makeBitmapContext(width: size, height: size)
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: 1, y: -1)

    ctx.setFillColor(CGColor(red: 0.969, green: 0.965, blue: 0.949, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

    ctx.setStrokeColor(CGColor(red: 0.78, green: 0.76, blue: 0.72, alpha: 0.45))
    ctx.setLineWidth(1)
    ctx.setLineDash(phase: 0, lengths: [4, 4])
    for k in stride(from: 64, to: size, by: 64) {
        ctx.move(to: CGPoint(x: k, y: 0)); ctx.addLine(to: CGPoint(x: k, y: size))
        ctx.move(to: CGPoint(x: 0, y: k)); ctx.addLine(to: CGPoint(x: size, y: k))
    }
    ctx.strokePath()

    ctx.setStrokeColor(CGColor(red: 0.58, green: 0.56, blue: 0.52, alpha: 0.5))
    ctx.setLineWidth(1.5)
    ctx.setLineDash(phase: 0, lengths: [8, 6])
    ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024), cornerWidth: 230, cornerHeight: 230, transform: nil))
    ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])

    let waves = [wave1, wave2, wave3]
    let fills: [CGColor] = [
        CGColor(red: 0.25, green: 0.76, blue: 0.44, alpha: 0.14),
        CGColor(red: 0.12, green: 0.56, blue: 0.30, alpha: 0.18),
        CGColor(red: 0.04, green: 0.34, blue: 0.18, alpha: 0.22),
    ]
    let strokes: [CGColor] = [
        CGColor(red: 0.20, green: 0.62, blue: 0.38, alpha: 0.9),
        CGColor(red: 0.10, green: 0.46, blue: 0.25, alpha: 0.95),
        CGColor(red: 0.04, green: 0.26, blue: 0.14, alpha: 1.0),
    ]

    for (idx, wave) in waves.enumerated() {
        ctx.addPath(wave.buildCGPath(closed: true))
        ctx.setFillColor(fills[idx])
        ctx.fillPath()
        ctx.addPath(wave.buildCGPath(closed: false))
        ctx.setStrokeColor(strokes[idx])
        ctx.setLineWidth(3.0)
        ctx.strokePath()
    }

    for (idx, wave) in waves.enumerated() {
        ctx.setStrokeColor(CGColor(red: 0.25, green: 0.25, blue: 0.28, alpha: 0.48 + Double(idx) * 0.12))
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        for node in wave.nodes {
            let r = node.radius
            ctx.addEllipse(in: CGRect(x: node.center.x - r, y: node.center.y - r, width: 2 * r, height: 2 * r))
        }
        ctx.strokePath()

        ctx.setStrokeColor(CGColor(red: 0.30, green: 0.30, blue: 0.34, alpha: 0.35))
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [3, 4])
        for seg in wave.segments {
            let dir = seg.end - seg.start
            let len = dir.length
            guard len > 1 else { continue }
            let u = dir * (1.0 / len)
            ctx.move(to: CGPoint(x: (seg.start - u * 120).x, y: (seg.start - u * 120).y))
            ctx.addLine(to: CGPoint(x: (seg.end + u * 120).x, y: (seg.end + u * 120).y))
        }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])

        for node in wave.nodes {
            ctx.setFillColor(CGColor(red: 0.969, green: 0.965, blue: 0.949, alpha: 1))
            ctx.setStrokeColor(CGColor(red: 0.2, green: 0.2, blue: 0.22, alpha: 0.8))
            ctx.setLineWidth(1.4)
            ctx.addEllipse(in: CGRect(x: node.center.x - 3.5, y: node.center.y - 3.5, width: 7, height: 7))
            ctx.drawPath(using: .fillStroke)
        }
        for seg in wave.segments {
            for pt in [seg.start, seg.end] {
                ctx.setFillColor(CGColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.92))
                ctx.addEllipse(in: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8))
                ctx.fillPath()
            }
        }
    }
    try savePNG(ctx, to: path)
}

// Execute
let rootDir = URL(fileURLWithPath: CommandLine.arguments[0])
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .path

let iconAssetsDir = "\(rootDir)/assets/AppIcon.icon/Assets"
let menuBarDir = "\(rootDir)/Sources/NotchFlowApp/Resources/MenuBar"

let svgSpecs: [(String, String, GeometricWave, Int, Int, String, String)] = [
    ("1-wave1.svg", "g1", wave1, 320, 920, "#B8F6C6", "#3DCE78"),
    ("2-wave2.svg", "g2", wave2, 464, 980, "#45C96E", "#178A42"),
    ("3-wave3.svg", "g3", wave3, 608, 1024, "#1C8146", "#0B3F22"),
]

for (filename, gradId, wave, y1, y2, stop0, stop1) in svgSpecs {
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs><linearGradient id="\(gradId)" x1="0" y1="\(y1)" x2="0" y2="\(y2)" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="\(stop0)"/><stop offset="1" stop-color="\(stop1)"/></linearGradient></defs><path d="\(wave.svgPath)" fill="url(#\(gradId))"/></svg>
    """
    try svg.write(toFile: "\(iconAssetsDir)/\(filename)", atomically: true, encoding: .utf8)
}

try renderMenuBarTemplate(pixelSize: 18, hidden: false, to: "\(menuBarDir)/MenuBarTemplate.png")
try renderMenuBarTemplate(pixelSize: 36, hidden: false, to: "\(menuBarDir)/MenuBarTemplate@2x.png")
try renderMenuBarTemplate(pixelSize: 18, hidden: true,  to: "\(menuBarDir)/MenuBarHiddenTemplate.png")
try renderMenuBarTemplate(pixelSize: 36, hidden: true,  to: "\(menuBarDir)/MenuBarHiddenTemplate@2x.png")

if let idx = CommandLine.arguments.firstIndex(of: "--blueprint"), idx + 1 < CommandLine.arguments.count {
    try renderBlueprint(to: CommandLine.arguments[idx + 1])
}

print("Generated canonical geometric NotchFlow SVGs and MenuBar template PNGs.")
