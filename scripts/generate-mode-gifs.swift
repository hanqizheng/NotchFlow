#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import SwiftUI

// Renders two crisp, authentic macOS Dynamic Island showcase GIFs directly using
// NotchFlow's real SVG brand assets, NotchShape geometry, and exact color/typography specs.
// Usage: swift scripts/generate-mode-gifs.swift <output-dir>

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "assets"
let fm = FileManager.default
try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let brandsDir = URL(fileURLWithPath: "Sources/NotchFlowApp/Resources/Brands")
let menuBarDir = URL(fileURLWithPath: "Sources/NotchFlowApp/Resources/MenuBar")

@MainActor
final class AssetCache {
    static let shared = AssetCache()
    private var svgs: [String: NSImage] = [:]

    func brandImage(_ name: String) -> NSImage? {
        if let cached = svgs[name] { return cached }
        let url = brandsDir.appendingPathComponent("\(name).svg")
        guard let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = false
        svgs[name] = img
        return img
    }

    func menuBarWave() -> NSImage? {
        let url = menuBarDir.appendingPathComponent("MenuBarTemplate@2x.png")
        guard let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
        return img
    }
}

struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let topR = min(topCornerRadius, rect.width / 6, rect.height / 2)
        let botR = min(bottomCornerRadius, (rect.width - topR * 2) / 2, max(0, rect.height - topR))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

enum Palette {
    static let runningCyan = Color(red: 0.16, green: 0.78, blue: 0.96)
    static let waitingAmber = Color(red: 1.0, green: 0.64, blue: 0.12)
    static let succeededEmerald = Color(red: 0.2, green: 0.84, blue: 0.52)
    static let failedCoral = Color(red: 0.96, green: 0.3, blue: 0.42)
    static let claudeOrange = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let grokWhite = Color(red: 0.95, green: 0.95, blue: 0.97)
    static let piCoral = Color(red: 0.94, green: 0.56, blue: 0.51)
    static let idleSlate = Color(red: 0.58, green: 0.64, blue: 0.72)
}

enum DemoStatus {
    case running, waiting, succeeded, pending
}

struct SpinArc: View {
    let color: Color
    let lineWidth: CGFloat
    let size: CGFloat
    let phase: Double
    var centerDot: Bool = false

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.08, to: 0.68)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(phase * 360))
                .frame(width: size, height: size)
            if centerDot {
                Circle()
                    .fill(color)
                    .frame(width: size * 0.32, height: size * 0.32)
            }
        }
    }
}

struct BrandTile: View {
    let svgName: String
    let tileBg: Color
    let glowColor: Color
    let status: DemoStatus
    let statusColor: Color
    let size: CGFloat
    let enableNeon: Bool
    let spinPhase: Double

    var body: some View {
        let badgeSize = max(7.5, size * 0.42)
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                if enableNeon {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [glowColor.opacity(0.18), Color.clear],
                                center: .center,
                                startRadius: size * 0.12,
                                endRadius: size * 0.62
                            )
                        )
                        .frame(width: size * 1.18, height: size * 1.18)
                }
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(tileBg)
                    .frame(width: size, height: size)
                if let img = AssetCache.shared.brandImage(svgName) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size * 0.88, height: size * 0.88)
                }
            }
            .frame(width: size, height: size)

            ZStack {
                Circle()
                    .fill(Color.black)
                    .frame(width: badgeSize + 2.4, height: badgeSize + 2.4)
                switch status {
                case .running:
                    Circle()
                        .fill(statusColor.opacity(0.24))
                        .frame(width: badgeSize, height: badgeSize)
                    SpinArc(
                        color: statusColor.opacity(0.95),
                        lineWidth: max(1.2, badgeSize * 0.18),
                        size: badgeSize * 0.86,
                        phase: spinPhase
                    )
                case .waiting:
                    Circle()
                        .fill(statusColor.opacity(0.92))
                        .frame(width: badgeSize, height: badgeSize)
                    Image(systemName: "exclamationmark")
                        .font(.system(size: badgeSize * 0.58, weight: .heavy))
                        .foregroundStyle(.black)
                case .succeeded:
                    Circle()
                        .fill(statusColor.opacity(0.88))
                        .frame(width: badgeSize, height: badgeSize)
                    Image(systemName: "checkmark")
                        .font(.system(size: badgeSize * 0.56, weight: .heavy))
                        .foregroundStyle(.black)
                case .pending:
                    Circle()
                        .fill(Palette.idleSlate.opacity(0.6))
                        .frame(width: badgeSize, height: badgeSize)
                }
            }
            .offset(x: badgeSize * 0.24, y: badgeSize * 0.22)
        }
        .frame(width: size, height: size)
    }
}

struct StepDot: View {
    let status: DemoStatus
    let accent: Color
    let size: CGFloat
    let spinPhase: Double

    var body: some View {
        ZStack {
            switch status {
            case .pending:
                Circle()
                    .fill(Palette.idleSlate.opacity(0.38))
                    .frame(width: size * 0.4, height: size * 0.4)
            case .running:
                SpinArc(color: accent, lineWidth: 1.9, size: size * 0.88, phase: spinPhase, centerDot: true)
            case .waiting:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: size * 0.86, weight: .semibold))
                    .foregroundStyle(Palette.waitingAmber)
                    .shadow(color: Palette.waitingAmber.opacity(0.38), radius: 2.4)
            case .succeeded:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size * 0.86, weight: .semibold))
                    .foregroundStyle(Palette.succeededEmerald)
                    .shadow(color: Palette.succeededEmerald.opacity(0.38), radius: 2.4)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Studio Wallpaper + macOS Menu Bar Backdrop

struct MacDesktopBackdrop<Content: View>: View {
    let canvasSize: CGSize
    let content: Content

    init(canvasSize: CGSize, @ViewBuilder content: () -> Content) {
        self.canvasSize = canvasSize
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Clean solid dark studio backdrop for razor-sharp UI & small GIF size
            Color(red: 0.082, green: 0.098, blue: 0.132)

            // macOS top menu bar strip
            VStack(spacing: 0) {
                ZStack {
                    Rectangle()
                        .fill(Color.black.opacity(0.34))
                        .frame(height: 32)
                    HStack {
                        HStack(spacing: 13) {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 13, weight: .medium))
                            Text("iTerm2")
                                .font(.system(size: 12.5, weight: .bold))
                            Text("Shell")
                                .font(.system(size: 12.5, weight: .regular))
                                .opacity(0.85)
                            Text("Edit")
                                .font(.system(size: 12.5, weight: .regular))
                                .opacity(0.85)
                        }
                        Spacer()
                        HStack(spacing: 11) {
                            if let wave = AssetCache.shared.menuBarWave() {
                                Image(nsImage: wave)
                                    .renderingMode(.template)
                                    .resizable()
                                    .frame(width: 15, height: 15)
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                            Image(systemName: "wifi")
                                .font(.system(size: 11.5, weight: .semibold))
                            Image(systemName: "battery.100")
                                .font(.system(size: 13))
                            Text("Tue 9:41")
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 16)
                }
                Spacer()
            }

            // Island anchored to top-center notch
            content
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Mode 1: Activity Mode (Live AI CLI & iTerm2)

struct ActivityFrameSpec {
    let expandProgress: CGFloat // 0 = compact, 1 = expanded
    let spinPhase: Double
    let elapsedText: String
    let activeTab: Int // 0 = Claude, 1 = Grok
    let claudeStatus: DemoStatus
    let grokStatus: DemoStatus
    let currentAction: String
    let currentDetail: String
    let history: [(DemoStatus, String, String, String)]
    let compactRightText: String
}

struct ActivitySceneView: View {
    let spec: ActivityFrameSpec
    let canvasSize = CGSize(width: 680, height: 310)

    var body: some View {
        let p = spec.expandProgress
        let compactW: CGFloat = 318
        let expandedW: CGFloat = 508
        let compactH: CGFloat = 36
        let expandedH: CGFloat = 246
        let w = compactW + (expandedW - compactW) * p
        let h = compactH + (expandedH - compactH) * p
        let topEar = 10 + 4 * p
        let botR = 16 + 8 * p
        let shape = NotchShape(topCornerRadius: topEar, bottomCornerRadius: botR)

        let activeStatus = spec.activeTab == 0 ? spec.claudeStatus : spec.grokStatus
        let activeColor = colorFor(status: activeStatus, tab: spec.activeTab)

        MacDesktopBackdrop(canvasSize: canvasSize) {
            ZStack(alignment: .top) {
                shape.fill(Color.black)

                if p < 0.35 {
                    compactContent(activeStatus: activeStatus, activeColor: activeColor)
                        .opacity(Double(max(0, 1 - p * 3.2)))
                }

                if p > 0.45 {
                    expandedContent(activeStatus: activeStatus, activeColor: activeColor)
                        .opacity(Double(min(1, (p - 0.45) / 0.45)))
                }
            }
            .frame(width: w, height: h, alignment: .top)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.45 * Double(p)), radius: 18 * p, x: 0, y: 10 * p)
        }
    }

    private func colorFor(status: DemoStatus, tab: Int) -> Color {
        switch status {
        case .running: return tab == 0 ? Palette.claudeOrange : Palette.grokWhite
        case .waiting: return Palette.waitingAmber
        case .succeeded: return Palette.succeededEmerald
        case .pending: return Palette.idleSlate
        }
    }

    private func compactContent(activeStatus: DemoStatus, activeColor: Color) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                BrandTile(
                    svgName: spec.activeTab == 0 ? "claude-code" : "grok-build",
                    tileBg: spec.activeTab == 0 ? Palette.claudeOrange.opacity(0.16) : Color.white.opacity(0.11),
                    glowColor: activeColor,
                    status: activeStatus,
                    statusColor: activeColor,
                    size: 20,
                    enableNeon: false,
                    spinPhase: spec.spinPhase
                )
            }
            .frame(width: 62, alignment: .leading)
            .padding(.leading, 10)

            Spacer().frame(width: 174)

            VStack(alignment: .trailing, spacing: 2.5) {
                Text(spec.compactRightText)
                    .font(.system(size: activeStatus == .waiting ? 12 : 12.5, weight: activeStatus == .waiting ? .semibold : .bold, design: activeStatus == .waiting ? .rounded : .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(activeStatus == .running ? .white.opacity(0.95) : activeColor)

                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1.5).fill(spec.activeTab == 0 ? activeColor : colorFor(status: spec.claudeStatus, tab: 0).opacity(0.4))
                        .frame(width: spec.activeTab == 0 ? 10 : 4, height: 2.8)
                    RoundedRectangle(cornerRadius: 1.5).fill(spec.activeTab == 1 ? activeColor : colorFor(status: spec.grokStatus, tab: 1).opacity(0.4))
                        .frame(width: spec.activeTab == 1 ? 10 : 4, height: 2.8)
                }
            }
            .frame(width: 62, alignment: .trailing)
            .padding(.trailing, 10)
        }
        .frame(height: 36)
        .padding(.horizontal, 10)
    }

    private func expandedContent(activeStatus: DemoStatus, activeColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 38)

            // Tab bar
            HStack(spacing: 6) {
                tabPill(
                    svgName: "claude-code",
                    tileBg: Palette.claudeOrange.opacity(0.16),
                    title: "Refactor auth middleware",
                    status: spec.claudeStatus,
                    color: colorFor(status: spec.claudeStatus, tab: 0),
                    selected: spec.activeTab == 0
                )
                tabPill(
                    svgName: "grok-build",
                    tileBg: Color.white.opacity(0.11),
                    title: "Ship v0.1.0 release",
                    status: spec.grokStatus,
                    color: colorFor(status: spec.grokStatus, tab: 1),
                    selected: spec.activeTab == 1
                )
                Image(systemName: "eye.slash")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.96, green: 0.56, blue: 0.36).opacity(0.72))
                    .frame(width: 20, height: 18)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.96, green: 0.56, blue: 0.36).opacity(0.10)))
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            // Header
            HStack(spacing: 12) {
                BrandTile(
                    svgName: spec.activeTab == 0 ? "claude-code" : "grok-build",
                    tileBg: spec.activeTab == 0 ? Palette.claudeOrange.opacity(0.16) : Color.white.opacity(0.11),
                    glowColor: activeStatus == .waiting ? Palette.waitingAmber : (spec.activeTab == 0 ? Palette.claudeOrange : Palette.grokWhite),
                    status: activeStatus,
                    statusColor: activeColor,
                    size: 34,
                    enableNeon: true,
                    spinPhase: spec.spinPhase
                )
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 3) {
                    Text(spec.activeTab == 0 ? "Refactor auth middleware" : "Ship v0.1.0 release")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(.white)
                    Text(spec.activeTab == 0 ? "api-gateway" : "NotchFlow")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.54))
                }

                Spacer()

                Text(spec.elapsedText)
                    .font(.system(size: 21, weight: .heavy, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(activeColor)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 11)

            // Current action card + history
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    StepDot(status: activeStatus, accent: activeColor, size: 18, spinPhase: spec.spinPhase)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spec.currentAction)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                        Text(spec.currentDetail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.56))
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.075)))

                VStack(spacing: 3) {
                    ForEach(Array(spec.history.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 9) {
                            StepDot(status: row.0, accent: activeColor, size: 14, spinPhase: spec.spinPhase)
                            Text(row.1)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                            Text(row.2)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.42))
                                .lineLimit(1)
                            Spacer()
                            Text(row.3)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.35))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3.5)
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.horizontal, 14)
    }

    private func tabPill(svgName: String, tileBg: Color, title: String, status: DemoStatus, color: Color, selected: Bool) -> some View {
        HStack(spacing: 6) {
            BrandTile(
                svgName: svgName,
                tileBg: tileBg,
                glowColor: color,
                status: status,
                statusColor: color,
                size: 16,
                enableNeon: false,
                spinPhase: spec.spinPhase
            )
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.62))
                .lineLimit(1)
            Spacer(minLength: 2)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? .white.opacity(0.15) : .white.opacity(0.055))
        )
    }
}

// MARK: - Mode 2: Structured Workflow Mode

struct StructuredStepSpec {
    let title: String
    let detail: String
    let status: DemoStatus
    let progress: CGFloat // 0..1
    let meta: String
}

struct StructuredFrameSpec {
    let expandProgress: CGFloat
    let spinPhase: Double
    let overallStatus: DemoStatus
    let percent: Int
    let stepIndexText: String
    let elapsedText: String
    let steps: [StructuredStepSpec]
}

struct StructuredSceneView: View {
    let spec: StructuredFrameSpec
    let canvasSize = CGSize(width: 680, height: 340)

    var body: some View {
        let p = spec.expandProgress
        let compactW: CGFloat = 346
        let expandedW: CGFloat = 508
        let compactH: CGFloat = 36
        let expandedH: CGFloat = 290
        let w = compactW + (expandedW - compactW) * p
        let h = compactH + (expandedH - compactH) * p
        let topEar = 10 + 4 * p
        let botR = 16 + 8 * p
        let shape = NotchShape(topCornerRadius: topEar, bottomCornerRadius: botR)
        let accent = spec.overallStatus == .succeeded ? Palette.succeededEmerald : Palette.runningCyan

        MacDesktopBackdrop(canvasSize: canvasSize) {
            ZStack(alignment: .top) {
                shape.fill(Color.black)

                if p < 0.35 {
                    compactContent(accent: accent)
                        .opacity(Double(max(0, 1 - p * 3.2)))
                }

                if p > 0.45 {
                    expandedContent(accent: accent)
                        .opacity(Double(min(1, (p - 0.45) / 0.45)))
                }
            }
            .frame(width: w, height: h, alignment: .top)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.45 * Double(p)), radius: 18 * p, x: 0, y: 10 * p)
        }
    }

    private func compactContent(accent: Color) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                ZStack {
                    if spec.overallStatus == .succeeded {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                    } else {
                        SpinArc(color: accent, lineWidth: 1.6, size: 15, phase: spec.spinPhase)
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 7.5, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
                .frame(width: 16, height: 16)

                HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                    let parts = spec.stepIndexText.split(separator: "/")
                    Text(parts.first.map(String.init) ?? "1")
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .foregroundStyle(spec.overallStatus == .succeeded ? accent : .white)
                    Text("/\(parts.last.map(String.init) ?? "4")")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
            .frame(width: 76, alignment: .leading)
            .padding(.leading, 9)

            Spacer().frame(width: 174)

            Text("\(spec.percent)%")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(spec.overallStatus == .succeeded ? accent : .white.opacity(0.95))
                .frame(width: 76, alignment: .trailing)
                .padding(.trailing, 10)
        }
        .frame(height: 36)
        .padding(.horizontal, 10)
    }

    private func expandedContent(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 40)

            // Header
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [accent.opacity(0.18), .clear], center: .center, startRadius: 4, endRadius: 20))
                        .frame(width: 38, height: 38)
                    if spec.overallStatus == .succeeded {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(accent)
                            .shadow(color: accent.opacity(0.42), radius: 2.8)
                    } else {
                        SpinArc(color: accent, lineWidth: 2.8, size: 32, phase: spec.spinPhase)
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accent)
                            .shadow(color: accent.opacity(0.42), radius: 2.5)
                    }
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Production Release")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(.white)
                    HStack(spacing: 8) {
                        Text("main @ v0.1.0")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.56))
                        Text(spec.stepIndexText)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(spec.percent)%")
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                    Text(spec.elapsedText)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 11)

            // Segmented Neon Progress Bar
            HStack(spacing: 5) {
                ForEach(Array(spec.steps.enumerated()), id: \.offset) { _, step in
                    let segColor: Color = {
                        switch step.status {
                        case .succeeded: return Palette.succeededEmerald
                        case .running: return accent
                        default: return Palette.idleSlate.opacity(0.4)
                        }
                    }()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.10))
                            if step.progress > 0 {
                                ZStack {
                                    Capsule().fill(segColor)
                                    Capsule().fill(Color.white.opacity(0.14)).padding(.vertical, 1.5).padding(.horizontal, 1.5)
                                }
                                .frame(width: max(5, geo.size.width * step.progress), height: 5)
                                .shadow(color: segColor.opacity(0.55), radius: 1.5)
                                .shadow(color: segColor.opacity(0.28), radius: 3.2)
                            }
                        }
                    }
                    .frame(height: 5)
                }
            }
            .frame(height: 5)
            .padding(.horizontal, 18)
            .padding(.bottom, 11)

            // Steps list
            VStack(spacing: 4) {
                ForEach(Array(spec.steps.enumerated()), id: \.offset) { idx, step in
                    let stepColor: Color = step.status == .succeeded ? Palette.succeededEmerald : (step.status == .running ? accent : Palette.idleSlate)
                    HStack(spacing: 11) {
                        ZStack {
                            if idx > 0 {
                                Rectangle()
                                    .fill(step.status == .pending ? .white.opacity(0.08) : stepColor.opacity(0.45))
                                    .frame(width: 1.5, height: 14)
                                    .offset(y: -15)
                            }
                            if idx < spec.steps.count - 1 {
                                Rectangle()
                                    .fill(step.status == .succeeded ? Palette.succeededEmerald.opacity(0.5) : .white.opacity(0.08))
                                    .frame(width: 1.5, height: 14)
                                    .offset(y: 15)
                            }
                            StepDot(status: step.status, accent: accent, size: 18, spinPhase: spec.spinPhase)
                        }
                        .frame(width: 20, height: 22)

                        VStack(alignment: .leading, spacing: 3.5) {
                            HStack(spacing: 7) {
                                Text(step.title)
                                    .font(.system(size: step.status == .running ? 13.5 : 12.5, weight: step.status == .running ? .bold : .medium))
                                    .foregroundStyle(step.status == .running ? .white : (step.status == .succeeded ? .white.opacity(0.88) : .white.opacity(0.45)))
                                Text(step.detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.50))
                                    .lineLimit(1)
                            }
                            if step.status == .running {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(.white.opacity(0.10))
                                        Capsule().fill(accent)
                                            .frame(width: max(5, geo.size.width * step.progress), height: 3)
                                            .shadow(color: accent.opacity(0.55), radius: 1.8)
                                    }
                                }
                                .frame(height: 3)
                            }
                        }

                        Spacer()

                        Text(step.meta)
                            .font(.system(size: step.status == .running ? 13 : 11, weight: step.status == .running ? .bold : .regular, design: step.status == .running ? .rounded : .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(step.status == .running ? accent : (step.status == .pending ? .white.opacity(0.32) : .white.opacity(0.46)))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(step.status == .running ? .white.opacity(0.07) : .clear)
                    )
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.horizontal, 14)
    }
}

// MARK: - Frame Rendering + FFmpeg Palette GIF Export

@MainActor
func renderView<V: View>(_ view: V, to url: URL, scale: CGFloat = 2.0) throws {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    guard let cgImage = renderer.cgImage else {
        throw NSError(domain: "GifGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to render CGImage"])
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GifGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try png.write(to: url)
}

func easeInOutCubic(_ t: Double) -> CGFloat {
    let x = max(0, min(1, t))
    return CGFloat(x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2)
}

func encodeGif(framesDir: URL, fps: Int, outPath: String) throws {
    let palettePath = framesDir.appendingPathComponent("palette.png").path
    let pattern = framesDir.appendingPathComponent("frame_%04d.png").path

    func runFFmpeg(_ args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "FFmpeg", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "ffmpeg failed"])
        }
    }

    try runFFmpeg([
        "-y", "-framerate", "\(fps)", "-i", pattern,
        "-vf", "scale=680:-1:flags=lanczos,palettegen=max_colors=128:stats_mode=diff",
        palettePath
    ])
    try runFFmpeg([
        "-y", "-framerate", "\(fps)", "-i", pattern, "-i", palettePath,
        "-lavfi", "scale=680:-1:flags=lanczos[x];[x][1:v]paletteuse=dither=none:diff_mode=rectangle",
        "-loop", "0",
        outPath
    ])
}

@MainActor
func generateActivityGif(outputPath: String) throws {
    let fps = 15
    let totalFrames = 96 // ~6.4s loop
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nf-gif-activity-\(UUID().uuidString)")
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    for i in 0..<totalFrames {
        let t = Double(i) / Double(fps)
        let spin = (t / 1.25).truncatingRemainder(dividingBy: 1.0)

        let expand: CGFloat
        if t < 1.0 {
            expand = 0.0
        } else if t < 1.55 {
            expand = easeInOutCubic((t - 1.0) / 0.55)
        } else if t < 5.2 {
            expand = 1.0
        } else if t < 5.7 {
            expand = 1.0 - easeInOutCubic((t - 5.2) / 0.5)
        } else {
            expand = 0.0
        }

        let sec = 18 + Int(t)
        let elapsed = "\(sec)s"

        let claudeStatus: DemoStatus
        let grokStatus: DemoStatus
        let action: String
        let detail: String
        let compactRight: String
        let history: [(DemoStatus, String, String, String)]

        if t < 2.6 {
            claudeStatus = .running
            grokStatus = .succeeded
            action = "Edit"
            detail = "Sources/Auth/SessionMiddleware.swift"
            compactRight = elapsed
            history = [
                (.succeeded, "Grep", "verifySessionToken", "4s ago"),
                (.succeeded, "Read", "TokenVerifier.swift", "11s ago")
            ]
        } else if t < 4.3 {
            claudeStatus = .waiting
            grokStatus = .succeeded
            action = "AskQuestion"
            detail = "Keep backward-compatible JWT fallback?"
            compactRight = "Reply?"
            history = [
                (.succeeded, "Edit", "SessionMiddleware.swift", "2s ago"),
                (.succeeded, "Grep", "verifySessionToken", "7s ago")
            ]
        } else if t < 5.15 {
            claudeStatus = .running
            grokStatus = .succeeded
            action = "Bash"
            detail = "swift test --filter AuthMiddlewareTests"
            compactRight = elapsed
            history = [
                (.succeeded, "AskQuestion", "Keep backward-compatible JWT fallback?", "1s ago"),
                (.succeeded, "Edit", "SessionMiddleware.swift", "4s ago")
            ]
        } else {
            claudeStatus = .succeeded
            grokStatus = .succeeded
            action = "Bash"
            detail = "14 tests passed in 0.42s"
            compactRight = "23s"
            history = [
                (.succeeded, "AskQuestion", "Keep backward-compatible JWT fallback?", "2s ago"),
                (.succeeded, "Edit", "SessionMiddleware.swift", "5s ago")
            ]
        }

        let spec = ActivityFrameSpec(
            expandProgress: expand,
            spinPhase: spin,
            elapsedText: claudeStatus == .succeeded ? "23s" : elapsed,
            activeTab: 0,
            claudeStatus: claudeStatus,
            grokStatus: grokStatus,
            currentAction: action,
            currentDetail: detail,
            history: history,
            compactRightText: compactRight
        )

        let url = tmp.appendingPathComponent(String(format: "frame_%04d.png", i))
        try renderView(ActivitySceneView(spec: spec), to: url, scale: 2.0)
    }

    try encodeGif(framesDir: tmp, fps: fps, outPath: outputPath)
}

@MainActor
func generateStructuredGif(outputPath: String) throws {
    let fps = 15
    let totalFrames = 96 // ~6.4s loop
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nf-gif-structured-\(UUID().uuidString)")
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    for i in 0..<totalFrames {
        let t = Double(i) / Double(fps)
        let spin = (t / 1.25).truncatingRemainder(dividingBy: 1.0)

        let expand: CGFloat
        if t < 0.9 {
            expand = 0.0
        } else if t < 1.45 {
            expand = easeInOutCubic((t - 0.9) / 0.55)
        } else if t < 5.25 {
            expand = 1.0
        } else if t < 5.75 {
            expand = 1.0 - easeInOutCubic((t - 5.25) / 0.5)
        } else {
            expand = 0.0
        }

        let s1: StructuredStepSpec
        let s2: StructuredStepSpec
        let s3: StructuredStepSpec
        let s4: StructuredStepSpec
        let overallStatus: DemoStatus
        let stepIndex: String
        let pct: Int
        let elapsed: String

        if t < 2.2 {
            let p2 = CGFloat(min(1.0, max(0.18, (t - 0.0) / 2.2)))
            s1 = StructuredStepSpec(title: "Compile Release", detail: "Swift 6 arm64", status: .succeeded, progress: 1.0, meta: "8s")
            s2 = StructuredStepSpec(title: "Run Test Suite", detail: "Passed \(Int(p2 * 64))/64", status: .running, progress: p2, meta: "\(Int(p2 * 100))%")
            s3 = StructuredStepSpec(title: "Package DMG", detail: "UDZO + SHA-256", status: .pending, progress: 0.0, meta: "Pending")
            s4 = StructuredStepSpec(title: "Publish Release", detail: "GitHub v0.1.0", status: .pending, progress: 0.0, meta: "Pending")
            overallStatus = .running
            stepIndex = "2/4"
            pct = Int(round((1.0 + Double(p2)) / 4.0 * 100))
            elapsed = "\(9 + Int(t * 2))s"
        } else if t < 3.6 {
            let p3 = CGFloat(min(1.0, max(0.15, (t - 2.2) / 1.4)))
            s1 = StructuredStepSpec(title: "Compile Release", detail: "Swift 6 arm64", status: .succeeded, progress: 1.0, meta: "8s")
            s2 = StructuredStepSpec(title: "Run Test Suite", detail: "64/64 passed", status: .succeeded, progress: 1.0, meta: "6s")
            s3 = StructuredStepSpec(title: "Package DMG", detail: "Compressing UDZO...", status: .running, progress: p3, meta: "\(Int(p3 * 100))%")
            s4 = StructuredStepSpec(title: "Publish Release", detail: "GitHub v0.1.0", status: .pending, progress: 0.0, meta: "Pending")
            overallStatus = .running
            stepIndex = "3/4"
            pct = Int(round((2.0 + Double(p3)) / 4.0 * 100))
            elapsed = "\(14 + Int((t - 2.2) * 3))s"
        } else if t < 4.7 {
            let p4 = CGFloat(min(1.0, max(0.2, (t - 3.6) / 1.1)))
            s1 = StructuredStepSpec(title: "Compile Release", detail: "Swift 6 arm64", status: .succeeded, progress: 1.0, meta: "8s")
            s2 = StructuredStepSpec(title: "Run Test Suite", detail: "64/64 passed", status: .succeeded, progress: 1.0, meta: "6s")
            s3 = StructuredStepSpec(title: "Package DMG", detail: "3.1 MB verified", status: .succeeded, progress: 1.0, meta: "4s")
            s4 = StructuredStepSpec(title: "Publish Release", detail: "Uploading assets...", status: .running, progress: p4, meta: "\(Int(p4 * 100))%")
            overallStatus = .running
            stepIndex = "4/4"
            pct = Int(round((3.0 + Double(p4)) / 4.0 * 100))
            elapsed = "\(18 + Int((t - 3.6) * 3))s"
        } else {
            s1 = StructuredStepSpec(title: "Compile Release", detail: "Swift 6 arm64", status: .succeeded, progress: 1.0, meta: "8s")
            s2 = StructuredStepSpec(title: "Run Test Suite", detail: "64/64 passed", status: .succeeded, progress: 1.0, meta: "6s")
            s3 = StructuredStepSpec(title: "Package DMG", detail: "3.1 MB verified", status: .succeeded, progress: 1.0, meta: "4s")
            s4 = StructuredStepSpec(title: "Publish Release", detail: "v0.1.0 live", status: .succeeded, progress: 1.0, meta: "3s")
            overallStatus = .succeeded
            stepIndex = "4/4"
            pct = 100
            elapsed = "21s"
        }

        let spec = StructuredFrameSpec(
            expandProgress: expand,
            spinPhase: spin,
            overallStatus: overallStatus,
            percent: pct,
            stepIndexText: stepIndex,
            elapsedText: elapsed,
            steps: [s1, s2, s3, s4]
        )

        let url = tmp.appendingPathComponent(String(format: "frame_%04d.png", i))
        try renderView(StructuredSceneView(spec: spec), to: url, scale: 2.0)
    }

    try encodeGif(framesDir: tmp, fps: fps, outPath: outputPath)
}

// Initialize NSApplication for AppKit/SwiftUI offscreen rendering
MainActor.assumeIsolated {
    let _ = NSApplication.shared

    let activityOut = URL(fileURLWithPath: outDir).appendingPathComponent("mode-activity.gif").path
    let structuredOut = URL(fileURLWithPath: outDir).appendingPathComponent("mode-structured.gif").path

    do {
        print("Rendering Activity Mode GIF -> \(activityOut)")
        try generateActivityGif(outputPath: activityOut)

        print("Rendering Structured Workflow Mode GIF -> \(structuredOut)")
        try generateStructuredGif(outputPath: structuredOut)

        print("Done.")
    } catch {
        fputs("Error: \(error)\n", stderr)
        exit(1)
    }
}
