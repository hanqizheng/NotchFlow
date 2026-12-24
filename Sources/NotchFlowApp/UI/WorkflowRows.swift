import AppKit
import NotchFlowCore
import SwiftUI

struct WorkflowTabButton: View {
    let item: WorkflowState
    let isSelected: Bool
    var embeddedInTray: Bool = false
    var maxWidth: CGFloat? = nil
    let onSelect: () -> Void

    @State private var hovered = false

    private var fillOpacity: Double {
        if embeddedInTray {
            if isSelected { return 0.12 }
            return hovered ? 0.055 : 0.0
        }
        if isSelected { return 0.15 }
        return hovered ? 0.09 : 0.055
    }

    var body: some View {
        let itemColor = NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)

        Button(action: onSelect) {
            HStack(spacing: 6) {
                if let brand = item.brand {
                    BrandIconBadge(
                        brand: brand,
                        status: item.status,
                        statusColor: itemColor,
                        size: 16,
                        enableNeon: false
                    )
                    .fixedSize()
                } else {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(itemColor)
                        .frame(width: 6, height: 6)
                }

                Text(item.tabDisplayTitle)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.tail)

                if !item.isActivityMode {
                    Text("\(Int((item.overallProgress * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? itemColor : .white.opacity(0.42))
                        .fixedSize()
                } else if item.activeSubagentCount > 0 {
                    Text("+\(item.activeSubagentCount)")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? itemColor.opacity(0.85) : .white.opacity(0.42))
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .frame(minWidth: maxWidth != nil ? 96 : nil, maxWidth: maxWidth ?? .infinity, alignment: .leading)
            .frame(height: embeddedInTray ? 28 : 30)
            .background(
                RoundedRectangle(cornerRadius: embeddedInTray ? 7 : 8, style: .continuous)
                    .fill(.white.opacity(fillOpacity))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hovered = isHovering
        }
    }
}

struct StepRowView: View {
    let index: Int
    let total: Int
    let step: WorkflowStepState
    let workflowAccent: Color
    let language: AppLanguage
    let now: Date

    var body: some View {
        let stepNeon = NeonPalette.color(for: step.status, workflowAccent: workflowAccent)

        HStack(alignment: .center, spacing: 11) {
            ZStack {
                if index > 0 {
                    Rectangle()
                        .fill(step.status == .pending ? .white.opacity(0.08) : stepNeon.opacity(0.45))
                        .frame(width: 1.5, height: 14)
                        .offset(y: -15)
                }
                if index < total - 1 {
                    Rectangle()
                        .fill(step.status == .succeeded ? NeonPalette.succeededEmerald.opacity(0.5) : .white.opacity(0.08))
                        .frame(width: 1.5, height: 14)
                        .offset(y: 15)
                }

                AnimatedStepLogo(
                    status: step.status,
                    accentColor: workflowAccent,
                    size: 18
                )
            }
            .frame(width: 20, height: 22)
            .fixedSize()

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 7) {
                    Text(step.title)
                        .font(.system(size: step.status == .running ? 13.5 : 12.5, weight: step.status == .running ? .bold : .medium))
                        .foregroundStyle(titleColor(stepNeon: stepNeon))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)

                    if let detail = step.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(step.status == .failed ? NeonPalette.failedCoral : .white.opacity(0.5))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                if step.status == .running, let p = step.progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.1))
                            FocusedNeonTube(color: stepNeon, height: 3)
                                .frame(width: max(5, geo.size.width * p))
                                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: p)
                        }
                    }
                    .frame(height: 3)
                }
            }

            Spacer(minLength: 6)

            rightMeta(stepNeon: stepNeon)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(step.status == .running ? .white.opacity(0.07) : .clear)
        )
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: step.status)
    }

    @ViewBuilder
    private func rightMeta(stepNeon: Color) -> some View {
        switch step.status {
        case .running, .waitingForInput:
            if step.status == .waitingForInput {
                Text(L10n.status(.waitingForInput, lang: language))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(NeonPalette.waitingAmber)
            } else if let progress = step.progress {
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(stepNeon)
                    .contentTransition(.numericText())
            } else if let duration = step.duration(at: now) {
                Text(DurationFormatter.compact(duration))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.58))
            }
        case .succeeded, .failed:
            if let duration = step.duration(at: now) {
                Text(DurationFormatter.compact(duration))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(step.status == .failed ? NeonPalette.failedCoral : .white.opacity(0.46))
            }
        case .pending:
            Text(L10n.stepPending(language))
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.32))
        case .skipped:
            Text(L10n.stepSkipped(language))
                .font(.system(size: 10.5))
                .foregroundStyle(NeonPalette.cancelledAmber.opacity(0.75))
        }
    }

    private func titleColor(stepNeon: Color) -> Color {
        switch step.status {
        case .running, .waitingForInput:
            return .white
        case .succeeded:
            return .white.opacity(0.88)
        case .failed:
            return stepNeon
        case .pending, .skipped:
            return .white.opacity(0.45)
        }
    }
}

struct SubtleHeaderActionButton: View {
    let symbol: String
    let isCaution: Bool
    let tooltip: String
    let action: () -> Void

    @State private var isHovered = false

    private var cautionColor: Color {
        Color(red: 0.96, green: 0.56, blue: 0.36)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(foregroundColor)
                .frame(width: 20, height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(backgroundColor)
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(tooltip)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }

    private var foregroundColor: Color {
        if isCaution {
            return isHovered ? cautionColor : cautionColor.opacity(0.68)
        }
        return isHovered ? .white.opacity(0.88) : .white.opacity(0.46)
    }

    private var backgroundColor: Color {
        if isCaution {
            return isHovered ? cautionColor.opacity(0.20) : cautionColor.opacity(0.08)
        }
        return isHovered ? .white.opacity(0.14) : .clear
    }
}
