#!/usr/bin/env swift
import AppKit
import Foundation

// swift scripts/generate-logo.swift [--blueprint construction.png] [--variants exports]
// The same tangent arcs drive Icon Composer, the construction sheet and both
// template masks. Only the build-time PNG export requires Icon Composer.
typealias Point = CGPoint
let pi = CGFloat.pi
let side: CGFloat = 32           // one unit = 32 px in the 1024 px master
let space = CGColorSpace(name: CGColorSpace.sRGB)!

struct Arc {
    let center: Point
    let radius: CGFloat
    let start, end: CGFloat

    init(_ center: Point, _ radius: CGFloat, _ start: CGFloat, _ end: CGFloat) {
        precondition(radius > 0 && abs(end - start) <= pi + 1e-8)
        self.center = center
        self.radius = radius
        self.start = start
        self.end = end
    }

    func point(_ angle: CGFloat) -> Point {
        Point(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    var tangent: CGFloat { start + (end > start ? pi/2 : -pi/2) }
    var endTangent: CGFloat { end + (end > start ? pi/2 : -pi/2) }
}

struct Stream {
    let arcs: [Arc]

    init(_ arcs: [Arc]) {
        // Join consecutive arcs either directly or by their common tangent.
        for (a,b) in zip(arcs, arcs.dropFirst() + arcs.prefix(1)) {
            let p = a.point(a.end), q = b.point(b.start)
            precondition(abs(cos(a.endTangent - b.tangent)-1) < 1e-8, "Non-tangent arcs")
            if hypot(p.x-q.x, p.y-q.y) > 1e-8 {
                let direction = atan2(q.y-p.y, q.x-p.x)
                precondition(abs(cos(a.endTangent-direction)-1) < 1e-8, "Non-tangent line")
            }
        }
        self.arcs = arcs
    }

    var path: CGPath {
        let p = CGMutablePath()
        for a in arcs {
            p.addArc(center:a.center, radius:a.radius, startAngle:a.start,
                     endAngle:a.end, clockwise:a.end < a.start)
        }
        p.closeSubpath()
        return p
    }

    var svg: String {
        var d = ""
        var last: Point?
        for a in arcs {
            let from = a.point(a.start), to = a.point(a.end)
            if let last {
                if hypot(from.x-last.x, from.y-last.y) > 1e-8 { d += " L \(pair(from))" }
            } else { d = "M \(pair(from))" }
            let r = num(a.radius)
            d += " A \(r) \(r) 0 0 \(a.end > a.start ? 1 : 0) \(pair(to))"
            last = to
        }
        return d + " Z"
    }
}

func num(_ x: CGFloat) -> String { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double(x)) }
func pair(_ p: Point) -> String { "\(num(p.x)) \(num(p.y))" }

// Coordinates are in a 32-unit Cartesian grid with +y down. A wave is one
// closed contour. The two lower sheets roll under the same lip and share a
// circular keel. All seams are tangent, including the little radii at the tips.
struct Circle {
    let c: Point
    let r: CGFloat

    init(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        self.c = Point(x: x, y: y)
        self.r = r
    }

    func angle(_ other: Circle) -> CGFloat { atan2(other.c.y - c.y, other.c.x - c.x) }

    // Fillet with internal contact on self and external contact on other.
    // The cosine rule fixes the angle between the two lines of centers.
    func fillet(_ other: Circle, radius: CGFloat, branch: CGFloat) -> Circle {
        let a = r - radius, b = other.r + radius
        let d = hypot(c.x - other.c.x, c.y - other.c.y)
        precondition(abs(a-b) < d && d < a+b, "Invalid fillet")
        let angle = angle(other) + branch * acos((a*a + d*d - b*b) / (2*a*d))
        return Circle(c.x + a * cos(angle), c.y + a * sin(angle), radius)
    }
}

// Bound each signed sweep to half a turn for the tangency checks.
func sweep(_ circle: Circle, _ a: CGFloat, _ b: CGFloat, positive: Bool = true) -> [Arc] {
    var span = b - a
    while span < 0 { span += 2*pi }
    while span >= 2*pi { span -= 2*pi }
    if !positive { span -= 2*pi }
    let n = max(1, Int(ceil(abs(span) / pi)))
    return (0..<n).map { i in
        Arc(circle.c, circle.r, a + span * CGFloat(i) / CGFloat(n), a + span * CGFloat(i+1) / CGFloat(n))
    }
}

let phi = (1 + sqrt(CGFloat(5))) / 2
let width: CGFloat = 26, level: CGFloat = 16.5
let bottom = level + width/(phi*phi)
let pitch: CGFloat = 1.5
let theta = pi/8
let crest = Circle(17, 12.5, 8)
let hollow = Circle(20, 14.5, 3.5)
let shoulder: CGFloat = 1.5
let trough: Circle = {
    let x = (side-width)/2 + shoulder
    let dx = crest.c.x - x, dy = crest.c.y - level
    let r = (dx*cos(theta) + dy*sin(theta) - crest.r) / (1-sin(theta))
    return Circle(x, level-r, r)
}()
let front: Circle = {
    let x = (side+width)/2 - shoulder
    let u = x - hollow.c.x, v = level - hollow.c.y
    let r = (u*u + v*v - hollow.r*hollow.r) / (2*(hollow.r - v))
    return Circle(x, level + r, r)
}()

extension Circle {
    func inset(_ distance: CGFloat) -> Circle {
        Circle(c.x, c.y, r-distance)
    }
}

func wave(_ depth: CGFloat = 0, tip: CGFloat = 0.875) -> Stream {
    // Exact parallel offsets. The four centers never move. Concave radii
    // grow by d as convex radii shrink by d. All three tip centers lie on
    // one ellipse with foci C and H, since |CN| + |HN| = Rc + Rh.
    let d = depth*pitch
    let c = crest.inset(d), h = hollow.inset(-d)
    let t = trough.inset(-d), f = front.inset(d)
    let nose = c.fillet(h, radius: tip, branch: -1)
    let left = Circle(t.c.x, level+d+shoulder, shoulder)
    let right = Circle(f.c.x, level+d+shoulder, shoulder)
    let baseRadius = 2*shoulder
    let foot = Circle((side+width)/2-baseRadius, bottom-baseRadius, baseRadius)
    let heel = Circle((side-width)/2+baseRadius, bottom-baseRadius, baseRadius)
    var arcs = sweep(left, pi, 3*pi/2)
    arcs += sweep(t, pi/2, theta, positive: false)
    arcs += sweep(c, theta+pi, c.angle(nose))
    arcs += sweep(nose, c.angle(nose), nose.angle(h))
    arcs += sweep(h, h.angle(nose), h.angle(f), positive: false)
    arcs += sweep(f, f.angle(h), -pi/2)
    arcs += sweep(right, -pi/2, 0)
    arcs += sweep(foot, 0, pi/2)
    arcs += sweep(heel, pi/2, pi)
    return Stream(arcs)
}

func streams() -> [Stream] {
    [wave(), wave(1), wave(2)]
}

// Equally spaced HSV hue angles in sRGB. Each adjacent pair shares a stop.
// Saturation grows by 45 percentage points until it reaches 100%.
struct Ink {
    let rgb: [CGFloat]

    init(_ index: Int, saturation: CGFloat? = nil, brightness: CGFloat = 1) {
        let hue = CGFloat(160 + 20*index) / 360
        let s = saturation ?? min(1, 0.10 + 0.45 * CGFloat(index))
        let c = NSColor(hue: hue, saturation: s, brightness: brightness, alpha: 1).usingColorSpace(.sRGB)!
        rgb = [c.redComponent, c.greenComponent, c.blueComponent]
    }

    var hex: String { "#" + rgb.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined() }
    var composer: String {
        let components = rgb.map { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double($0)) }
        return "srgb:" + components.joined(separator: ",") + ",1"
    }
    var cg: CGColor { CGColor(colorSpace: space, components: rgb + [1])! }
}

let palette = (0...3).map { Ink($0) }
let sky = [Ink(3, saturation: 0.8, brightness: 0.42), Ink(4, saturation: 0.8, brightness: 0.16)]
let master = streams()

// The spray and right shoulder share a vertical axis. Centers are 2 pitches
// apart, with radii in the golden ratio. Only the larger drop survives
// the optical reduction to an 18 pt menu-bar symbol.
let spray = [Circle(front.c.x, crest.c.y-2*pitch, 1.25), Circle(front.c.x, crest.c.y, 1.25/phi)]

func writeComposer(_ folder: URL) throws {
    var groups = [[String: Any]]()
    for (i, stream) in master.enumerated() {
        let stem = "wave\(i+1)", file = "\(i+1)-\(stem).svg"
        let drops = i == 1 ? spray.map { drop in
            "<circle cx=\"\(drop.c.x)\" cy=\"\(drop.c.y)\" r=\"\(drop.r)\" fill=\"\(palette[i].hex)\"/>"
        }.joined(separator: "\n  ") : ""
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 32 32">
          <defs>
            <linearGradient id="water" x1="0%" y1="0%" x2="0%" y2="100%">
              <stop offset="0" stop-color="\(palette[i].hex)"/>
              <stop offset="1" stop-color="\(palette[i+1].hex)"/>
            </linearGradient>
          </defs>
          <path fill="url(#water)" d="\(stream.svg)"/>
          \(drops)
        </svg>

        """
        try svg.replacingOccurrences(of: "\n  \n", with: "\n").write(to: folder.appendingPathComponent("Assets/\(file)"), atomically: true, encoding: .utf8)
        groups.append([
            "name": stem, "layers": [["name": stem, "image-name": file, "glass": true]],
            "shadow": ["kind": "neutral", "opacity": 0.25], "specular": true,
            "translucency": ["enabled": true, "value": 0.0625]
        ])
    }
    // Icon Composer lists the foreground first. Keep the smaller offsets behind.
    let document: [String: Any] = [
        "fill": ["linear-gradient": sky.map(\.composer)], "groups": Array(groups.reversed()),
        "supported-platforms": ["squares": ["macOS"]]
    ]
    var data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
    data.append(10)
    try data.write(to: folder.appendingPathComponent("icon.json"), options: .atomic)
}

func bitmap(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func save(_ ctx: CGContext, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url, options: .atomic)
}

func menuMask(_ pixels: Int, hidden: Bool) -> CGContext {
    let high = pixels * 8, ctx = bitmap(high)
    ctx.translateBy(x: 0, y: CGFloat(high))
    ctx.scaleBy(x: CGFloat(high)/side, y: -CGFloat(high)/side)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.saveGState()
    ctx.translateBy(x: 16, y: 16)
    ctx.scaleBy(x: 1.125, y: 1.125)
    ctx.translateBy(x: -16, y: -16)
    ctx.addPath(wave().path)
    ctx.fillPath()
    let drop = spray[0], radius = drop.r * 1.5
    ctx.fillEllipse(in: CGRect(x: drop.c.x-radius, y: drop.c.y-radius, width: 2*radius, height: 2*radius))
    if !hidden {
        // A single cut follows the same family of curves as the water. The
        // slashed variant omits it to keep adequate weight at 18 points.
        let middle = wave(1.875)
        let channel = CGMutablePath()
        let lower = middle.arcs[1], upper = middle.arcs[2]
        channel.move(to: Point(x: 0, y: lower.point(lower.start).y))
        channel.addArc(center: lower.center, radius: lower.radius, startAngle: lower.start,
                       endAngle: lower.end, clockwise: true)
        channel.addArc(center: upper.center, radius: upper.radius, startAngle: upper.start,
                       endAngle: 3*pi/2, clockwise: false)
        ctx.setBlendMode(.clear)
        ctx.setLineCap(.round)
        ctx.setLineWidth(1.875)
        ctx.addPath(channel)
        ctx.strokePath()
    }
    ctx.restoreGState()
    if hidden {
        ctx.setLineCap(.round)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
        for width: CGFloat in [7, 3] {
            ctx.setBlendMode(width == 7 ? .clear : .normal)
            ctx.setLineWidth(width)
            ctx.move(to: Point(x: 4, y: 4))
            ctx.addLine(to: Point(x: 28, y: 28))
            ctx.strokePath()
        }
    }
    let out = bitmap(pixels)
    out.interpolationQuality = .high
    out.draw(ctx.makeImage()!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return out
}

// Output an editable, unmasked line drawing. The SVG path data is the same
// data sent to Icon Composer, including all arcs, straight tangents and fillets.
func wireframe() -> String {
    var parts = ["""
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 35" width="1024" height="1120" fill="none">
          <title>NotchFlow · 32-unit construction</title>
          <g id="construction" stroke="#71ADC9" stroke-width="0.035" stroke-dasharray=".16 .12">
        """]
    for circle in [trough, crest, hollow, front] {
        for i in 0...2 {
            let d = CGFloat(i)*pitch
            let r = circle.c == crest.c || circle.c == front.c ? circle.r-d : circle.r+d
            parts.append("    <circle cx=\"\(num(circle.c.x))\" cy=\"\(num(circle.c.y))\" r=\"\(num(r))\"/>")
        }
    }
    let a = master[0].arcs
    for (p,q) in [(trough.c, a[1].point(a[1].end)), (crest.c, a[2].point(a[2].start)),
                  (hollow.c, front.c), (Point(x: front.c.x,y: 4),front.c)] {
        parts.append("    <path d=\"M \(pair(p)) L \(pair(q))\"/>")
    }
    parts += ["  </g>", "  <g id=\"artwork\" stroke=\"#122C49\" stroke-width=\".12\">"]
    for stream in master { parts.append("    <path d=\"\(stream.svg)\"/>") }
    for drop in spray {
        parts.append("    <circle cx=\"\(num(drop.c.x))\" cy=\"\(num(drop.c.y))\" r=\"\(num(drop.r))\"/>")
    }
    parts += ["  </g>", "</svg>"]
    return parts.joined(separator: "\n") + "\n"
}

let page = CGRect(x: 0, y: 0, width: 1440, height: 980)
func drawConstruction(_ ctx: CGContext) {
    let navy = 0x102F4C, ink = 0x365975, cyan = 0x007B99, guide = 0x8AB9D0
    func color(_ n: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(n >> 16)/255, green: CGFloat((n >> 8) & 255)/255, blue: CGFloat(n & 255)/255, alpha: 1)
    }
    ctx.setFillColor(color(0xF9FCFF).cgColor)
    ctx.fill(page)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    defer { NSGraphicsContext.restoreGraphicsState() }
    func text(_ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ hex: Int,
              _ weight: NSFont.Weight = .regular, centered: Bool = false) {
        let s = NSAttributedString(string: value, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color(hex)
        ])
        s.draw(at: Point(x: x - (centered ? s.size().width/2 : 0), y: page.height-y-s.size().height/2))
    }
    text("NotchFlow", 60, 60, 42, navy, .bold)
    text("海浪几何构造", 310, 64, 26, ink, .medium)
    text("32 × 32     /     1 u = 32 px", 1090, 64, 24, cyan, .medium)
    let scale: CGFloat = 23, ox: CGFloat = 60, oy: CGFloat = 125
    func xy(_ p: Point) -> Point { Point(x: ox+scale*p.x, y: oy+scale*p.y) }
    ctx.saveGState()
    ctx.translateBy(x: ox, y: page.height-oy)
    ctx.scaleBy(x: scale, y: -scale)
    func stroke(_ hex: Int, _ weight: CGFloat, _ dash: [CGFloat] = []) {
        ctx.setStrokeColor(color(hex).cgColor)
        ctx.setLineWidth(weight)
        ctx.setLineDash(phase: 0, lengths: dash)
    }
    func segment(_ a: Point, _ b: Point) { ctx.strokeLineSegments(between: [a,b]) }
    func ring(_ p: Point, _ r: CGFloat, fill: Int? = nil) {
        let rect = CGRect(x:p.x-r, y:p.y-r, width:2*r, height:2*r)
        if let fill {
            ctx.setFillColor(color(fill).cgColor)
            ctx.fillEllipse(in:rect)
        } else { ctx.strokeEllipse(in: rect) }
    }
    for i in 0...32 {
        let k = CGFloat(i)
        stroke(i % 4 == 0 ? 0xD0E2ED : 0xE6EFF6, 0.035)
        segment(Point(x:k,y:0), Point(x:k,y:32))
        segment(Point(x:0,y:k), Point(x:32,y:k))
    }
    ctx.saveGState()
    ctx.clip(to: CGRect(x:0, y:0, width:32, height:32))
    stroke(guide, 0.042, [0.18,0.14])
    for stream in master {
        for arc in stream.arcs {
            ring(arc.center, arc.radius)
        }
    }
    ctx.restoreGState()

    // The locus of all nose centers is an ellipse with foci C and H.
    ctx.saveGState()
    ctx.translateBy(x:(crest.c.x+hollow.c.x)/2, y:(crest.c.y+hollow.c.y)/2)
    ctx.rotate(by:crest.angle(hollow))
    let a = (crest.r+hollow.r)/2
    let b = sqrt(a*a - (pow(crest.c.x-hollow.c.x,2)+pow(crest.c.y-hollow.c.y,2))/4)
    stroke(0xCB905A, 0.06, [0.19,0.16])
    ctx.strokeEllipse(in:CGRect(x:-a,y:-b,width:2*a,height:2*b))
    ctx.restoreGState()
    stroke(cyan, 0.052)
    for arc in master[0].arcs {
        segment(arc.center,arc.point(arc.start))
        segment(arc.center,arc.point(arc.end))
    }
    stroke(cyan, 0.05, [0.28,0.14])
    segment(Point(x:front.c.x,y:5), front.c)
    segment(hollow.c, front.c)
    for y in [level,bottom] {
        segment(Point(x:1,y:y),Point(x:31,y:y))
    }
    for stream in master {
        let arc = stream.arcs[2]
        stroke(navy,0.115)
        ctx.addPath(stream.path)
        ctx.strokePath()
        // Right angle marker at each crest's entry tangent.
        let p = arc.point(arc.start)
        let n = Point(x:cos(theta)*0.34,y:sin(theta)*0.34)
        let v = Point(x:-n.y,y:n.x)
        stroke(cyan,0.055)
        let q = Point(x:p.x+n.x+v.x,y:p.y+n.y+v.y)
        segment(Point(x:p.x+n.x,y:p.y+n.y),q)
        segment(q,Point(x:p.x+v.x,y:p.y+v.y))
        for i in [1,2,3] {
            let joint = stream.arcs[i]
            ring(joint.point(joint.end),0.105,fill:cyan)
        }
        ring(stream.arcs[3].center,0.11,fill:0xC07130)
    }
    stroke(navy,0.115)
    for drop in spray { ring(drop.c,drop.r) }
    for c in [crest, hollow, front, trough] { ring(c.c,0.15,fill:cyan) }
    stroke(cyan,0.06)
    segment(Point(x:3,y:29),Point(x:29,y:29))
    for x: CGFloat in [3,29] { segment(Point(x:x,y:23.5),Point(x:x,y:29.5)) }
    ctx.restoreGState()

    for (label,c) in [("T",trough),("C",crest),("H",hollow),("F",front)] {
        let p = xy(c.c)
        let offset: (CGFloat, CGFloat)
        switch label {
        case "C": offset = (-26,-30)
        case "H": offset = (15,8)
        default: offset = (9,-14)
        }
        text(label,p.x+offset.0,p.y+offset.1,20,cyan,.bold)
    }
    for (i,stream) in master.enumerated() {
        let p = xy(stream.arcs[3].center)
        let shifts: [(CGFloat,CGFloat)] = [(37,9),(-29,-13),(-25,18)]
        let q = Point(x:p.x+shifts[i].0, y:p.y+shifts[i].1)
        stroke(0xC07130,0.9)
        segment(Point(x:p.x,y:page.height-p.y),Point(x:p.x+0.60*shifts[i].0,y:page.height-p.y-0.60*shifts[i].1))
        text(["N₀", "N₁", "N₂"][i], q.x,q.y, 15, 0x9D5624, .semibold, centered:true)
    }
    text("W = 26 u",ox+16*scale,oy+30*scale,19,cyan,.semibold,centered:true)
    let x: CGFloat = 854
    text("01    三层等距，圆心固定",x,162,27,navy,.semibold)
    text("每层沿法线偏移 1.5 u。四组圆弧分别同心。",x,212,21,ink)
    text("T  左侧波谷      C  浪峰      H  浪腹      F  右侧水面",x,251,19,ink)
    text("R(C) = 8 − d      R(H) = 3.5 + d      d ∈ {0, 1.5, 3}",x,295,21,cyan,.medium)
    text("02    平行与相切",x,375,27,navy,.semibold)
    text("三条斜边与水平线成 67.5°，切点半径垂直于斜边。",x,424,20,ink)
    text("浪尖统一用半径 0.875 u 的圆弧收口。",x,461,20,ink)
    text("三个圆心 N 都落在以 C、H 为焦点的同一椭圆上。",x,498,20,ink)
    text("|CN| + |HN| = 11.5 u",x,542,23,0xAE6326,.medium)
    text("03    基线与比例",x,620,27,navy,.semibold)
    text("底边水平长 20 u，两端圆角半径均为 3 u。",x,668,20,ink)
    text("水面到底边的高度取总宽的 1 / φ²。",x,705,20,ink)
    text("两点浪花与 F 共用垂线，半径之比为 φ。",x,742,20,ink)
    text("φ = (1 + √5) / 2      26 / φ² ≈ 9.931 u",x,785,22,cyan,.medium)
    text("原点在画板左上角，横轴向右，纵轴向下。",x,895,18,ink)
}

func blueprint(_ output: URL) throws {
    let ctx = CGContext(data:nil, width:Int(page.width), height:Int(page.height), bitsPerComponent:8,
                        bytesPerRow:0, space:space, bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    drawConstruction(ctx)
    try save(ctx, to:output)
    let stem = output.deletingPathExtension()
    var bounds = page
    guard let pdf = CGContext(stem.appendingPathExtension("pdf") as CFURL, mediaBox:&bounds, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    pdf.beginPDFPage(nil)
    drawConstruction(pdf)
    pdf.endPDFPage()
    pdf.closePDF()
    try wireframe().write(to:stem.appendingPathExtension("svg"), atomically:true, encoding:.utf8)
}

// Use Icon Composer itself for the README and legacy fallback. Its macOS
// export is full-bleed, so place the 824 px tile inside the classic 1024 px canvas.
func composerTool() throws -> URL {
    let select = Process(), pipe = Pipe()
    select.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    select.arguments = ["-p"]
    select.standardOutput = pipe
    try select.run()
    select.waitUntilExit()
    let developer = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let tool = URL(fileURLWithPath: developer).deletingLastPathComponent()
        .appendingPathComponent("Applications/Icon Composer.app/Contents/Executables/ictool")
    guard select.terminationStatus == 0, FileManager.default.isExecutableFile(atPath: tool.path) else {
        throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: tool.path])
    }
    return tool
}

func exportIcon(_ folder: URL, using tool: URL, to output: URL) throws {
    let fm = FileManager.default
    let temp = fm.temporaryDirectory.appendingPathComponent("NotchFlow-\(UUID().uuidString).png")
    defer { try? fm.removeItem(at: temp) }
    let exporter = Process()
    exporter.executableURL = tool
    exporter.arguments = [folder.path, "--export-image", "--output-file", temp.path, "--platform", "macOS",
                          "--rendition", "Default", "--width", "824", "--height", "824", "--scale", "1"]
    try exporter.run()
    exporter.waitUntilExit()
    guard exporter.terminationStatus == 0, let tile = NSBitmapImageRep(data: try Data(contentsOf: temp))?.cgImage,
          tile.width == 824, tile.height == 824 else { throw CocoaError(.fileReadCorruptFile) }
    let ctx = bitmap(1024)
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: CGColor(gray: 0, alpha: 0.24))
    ctx.draw(tile, in: CGRect(x: 100, y: 100, width: 824, height: 824))
    try save(ctx, to: output)
}

// Use the platform renderer for all six presentations. Tinted variants
// preview one hue only. At runtime the system applies the user's own tint.
func variants(_ folder: URL, using tool: URL, to directory: URL) throws {
    let names = ["Default", "Dark", "ClearLight", "ClearDark", "TintedLight", "TintedDark"]
    for generation in ["26", "27"] {
        let output = directory.appendingPathComponent("macOS-" + generation)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for name in names {
            let path = output.appendingPathComponent(name + ".png")
            let export = Process()
            export.executableURL = tool
            var arguments = [folder.path, "--export-image", "--output-file", path.path,
                                "--platform", "macOS", "--rendition", name,
                                "--width", "1024", "--height", "1024", "--scale", "1",
                                "--design-generation", generation]
            if name.hasPrefix("Tinted") {
                arguments += ["--tint-color", "0.55", "--tint-strength", "0.8"]
            }
            export.arguments = arguments
            try export.run()
            export.waitUntilExit()
            guard export.terminationStatus == 0, let image = NSBitmapImageRep(data: try Data(contentsOf: path)),
                  image.pixelsWide == 1024, image.pixelsHigh == 1024 else { throw CocoaError(.fileReadCorruptFile) }
        }
    }
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let folder = root.appendingPathComponent("assets/AppIcon.icon")
let menu = root.appendingPathComponent("Sources/NotchFlowApp/Resources/MenuBar")
do {
    let tool = try composerTool()
    try writeComposer(folder)
    try wireframe().write(to: root.appendingPathComponent("assets/NotchFlow-Geometry.svg"),
                          atomically: true, encoding: .utf8)
    try exportIcon(folder, using: tool, to: root.appendingPathComponent("assets/AppIcon.png"))
    for hidden in [false, true] {
        let base = hidden ? "MenuBarHiddenTemplate" : "MenuBarTemplate"
        for scale in [1, 2] {
            let file = base + (scale == 1 ? ".png" : "@2x.png")
            try save(menuMask(18 * scale, hidden: hidden), to: menu.appendingPathComponent(file))
        }
    }
    if let i = CommandLine.arguments.firstIndex(of: "--blueprint"), i+1 < CommandLine.arguments.count {
        try blueprint(URL(fileURLWithPath: CommandLine.arguments[i+1]))
    }
    if let i = CommandLine.arguments.firstIndex(of: "--variants"), i+1 < CommandLine.arguments.count {
        try variants(folder, using: tool, to: URL(fileURLWithPath: CommandLine.arguments[i+1]))
    }
    print("Generated AppIcon.icon, AppIcon.png and menu bar templates.")
} catch {
    FileHandle.standardError.write(Data("Could not generate icons: \(error.localizedDescription)\n".utf8))
    exit(1)
}
