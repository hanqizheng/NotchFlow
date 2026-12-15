import AppKit
import NotchFlowCore
import SwiftUI

enum BrandSVGLoader {
    @MainActor
    private static var cache: [BrandKind: NSImage] = [:]

    @MainActor
    static func image(for brand: BrandKind) -> NSImage? {
        if let cached = cache[brand] {
            return cached
        }
        guard let url = svgURL(for: brand),
              let img = NSImage(contentsOf: url) else {
            return nil
        }
        img.isTemplate = false
        cache[brand] = img
        return img
    }

    private static func svgURL(for brand: BrandKind) -> URL? {
        let name = brand.svgFileName
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("Brands/\(name).svg"),
            Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "Brands"),
            Bundle.main.resourceURL?.appendingPathComponent("NotchFlow_NotchFlowApp.bundle/Brands/\(name).svg")
        ]
        for candidate in candidates {
            if let url = candidate, FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}

struct BrandIconBadge: View {
    let brand: BrandKind
    let status: WorkflowStatus
    let statusColor: Color
    let size: CGFloat
    var enableNeon: Bool = false

    var body: some View {
        let brandColor = Self.brandPrimaryColor(for: brand)
        let badgeSize = max(7.5, size * 0.42)

        ZStack(alignment: .bottomTrailing) {
            ZStack {
                if status == .waitingForInput {
                    HardwareAttentionPulseView(
                        color: statusColor,
                        size: size * 1.32,
                        isAnimating: true
                    )
                    .frame(width: size * 1.32, height: size * 1.32)
                } else if enableNeon {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    brandColor.opacity(status == .running ? 0.18 : 0.12),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: size * 0.12,
                                endRadius: size * 0.62
                            )
                        )
                        .frame(width: size * 1.18, height: size * 1.18)
                }

                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(status == .waitingForInput ? statusColor.opacity(0.24) : tileBackground(for: brand))
                    .frame(width: size, height: size)

                brandGlyphView(size: size * 0.90)
            }
            .frame(width: size, height: size)

            SubduedCornerStatusDot(
                status: status,
                color: statusColor,
                size: badgeSize
            )
            .offset(x: badgeSize * 0.24, y: badgeSize * 0.22)
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func brandGlyphView(size glyphSize: CGFloat) -> some View {
        if let nsImage = BrandSVGLoader.image(for: brand) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: glyphSize, height: glyphSize)
        } else {
            Image(systemName: "terminal.fill")
                .font(.system(size: glyphSize * 0.60, weight: .semibold))
                .foregroundStyle(Self.brandPrimaryColor(for: brand))
        }
    }

    private func tileBackground(for brand: BrandKind) -> Color {
        switch brand {
        case .claude:
            return Color(red: 0.85, green: 0.47, blue: 0.34).opacity(0.16)
        case .grok, .codex, .rust:
            return Color.white.opacity(0.11)
        case .antigravity, .pi:
            return Color.white.opacity(0.10)
        case .deepseek:
            return Color(red: 0.30, green: 0.42, blue: 1.0).opacity(0.16)
        case .node:
            return Color(red: 0.37, green: 0.63, blue: 0.31).opacity(0.16)
        case .go:
            return Color(red: 0.0, green: 0.68, blue: 0.85).opacity(0.16)
        case .terminal:
            return Color(red: 0.38, green: 0.76, blue: 0.96).opacity(0.16)
        }
    }

    static func brandPrimaryColor(for brand: BrandKind) -> Color {
        switch brand {
        case .claude:
            return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .grok:
            return Color(red: 0.95, green: 0.95, blue: 0.97)
        case .codex:
            return Color(red: 0.95, green: 0.96, blue: 0.98)
        case .antigravity:
            return Color(red: 0.19, green: 0.53, blue: 1.0)
        case .pi:
            return Color(red: 0.94, green: 0.56, blue: 0.51)
        case .deepseek:
            return Color(red: 0.30, green: 0.42, blue: 1.0)
        case .node:
            return Color(red: 0.37, green: 0.63, blue: 0.31)
        case .go:
            return Color(red: 0.0, green: 0.68, blue: 0.85)
        case .rust:
            return Color(red: 0.95, green: 0.65, blue: 0.14)
        case .terminal:
            return Color(red: 0.38, green: 0.76, blue: 0.96)
        }
    }
}

struct PureBrandLogoView: View {
    let brand: BrandKind
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: size, height: size)

            if let img = BrandSVGLoader.image(for: brand) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 0.88, height: size * 0.88)
            } else {
                Image(systemName: "terminal.fill")
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(BrandIconBadge.brandPrimaryColor(for: brand))
            }
        }
        .frame(width: size, height: size)
    }
}

private struct SubduedCornerStatusDot: View {
    let status: WorkflowStatus
    let color: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black)
                .frame(width: size + 2.4, height: size + 2.4)

            switch status {
            case .running:
                Circle()
                    .fill(color.opacity(0.24))
                    .frame(width: size, height: size)
                HardwareSpinnerView(
                    color: color.opacity(0.92),
                    lineWidth: max(1.2, size * 0.18),
                    size: size * 0.92,
                    duration: 1.35,
                    isAnimating: true
                )
                .frame(width: size * 0.92, height: size * 0.92)

            case .waitingForInput:
                Circle()
                    .fill(color)
                    .frame(width: size * 1.1, height: size * 1.1)
                Image(systemName: "exclamationmark")
                    .font(.system(size: size * 0.66, weight: .black))
                    .foregroundStyle(.black)

            case .succeeded:
                Circle()
                    .fill(color.opacity(0.88))
                    .frame(width: size, height: size)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.56, weight: .heavy))
                    .foregroundStyle(.black)

            case .failed:
                Circle()
                    .fill(color.opacity(0.9))
                    .frame(width: size, height: size)
                Image(systemName: "xmark")
                    .font(.system(size: size * 0.54, weight: .heavy))
                    .foregroundStyle(.black)

            case .cancelled:
                Circle()
                    .fill(color.opacity(0.82))
                    .frame(width: size, height: size)
                RoundedRectangle(cornerRadius: 1)
                    .fill(.black)
                    .frame(width: size * 0.48, height: max(1.3, size * 0.16))
            }
        }
    }
}
