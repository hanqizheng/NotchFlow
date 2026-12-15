import NotchFlowCore
import SwiftUI

struct CompactIslandView: View {
    let workflow: WorkflowState
    let allWorkflows: [WorkflowState]
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    let statusColor: Color
    let language: AppLanguage

    var body: some View {
        TimelineView(.periodic(from: .now, by: (workflow.isActivityMode && !workflow.status.isTerminal) ? 1.0 : 3600.0)) { context in
            HStack(spacing: 0) {
                leftWing
                    .frame(width: wingWidth, alignment: .leading)

                Color.clear
                    .frame(width: notchWidth)

                rightWing(now: context.date)
                    .frame(width: wingWidth, alignment: .trailing)
            }
        }
    }

    private var leftWing: some View {
        HStack(spacing: 6) {
            if workflow.isActivityMode {
                BrandIconBadge(
                    brand: workflow.brand ?? .terminal,
                    status: workflow.status,
                    statusColor: statusColor,
                    size: 20,
                    enableNeon: false
                )
                .fixedSize()
            } else {
                if let brand = workflow.brand {
                    BrandIconBadge(
                        brand: brand,
                        status: workflow.status,
                        statusColor: statusColor,
                        size: 20,
                        enableNeon: false
                    )
                    .fixedSize()
                } else {
                    AnimatedStatusLogo(
                        status: workflow.status,
                        iconName: workflow.icon,
                        neonColor: statusColor,
                        size: 14,
                        enableNeon: false
                    )
                    .fixedSize()
                }

                stepCounterView
            }
        }
        .padding(.leading, workflow.isActivityMode ? 10 : 9)
        .padding(.trailing, 4)
    }

    @ViewBuilder
    private var stepCounterView: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1.5) {
            Text("\(currentStepNumber)")
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(workflow.status.isTerminal ? statusColor : .white)
                .contentTransition(.numericText())

            Text("/\(workflow.steps.count)")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.48))
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func rightWing(now: Date) -> some View {
        VStack(alignment: .trailing, spacing: 2.5) {
            if workflow.status == .waitingForInput {
                Text(L10n.attentionCompactBadge(workflow.attentionKind, lang: language))
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(NeonPalette.waitingAmber)
                    )
            } else {
                Text(rightCompactLabel(now: now))
                    .font(.system(
                        size: workflow.isActivityMode ? 12.5 : 14,
                        weight: .bold,
                        design: workflow.isActivityMode ? .monospaced : .rounded
                    ))
                    .monospacedDigit()
                    .foregroundStyle(workflow.status.isTerminal ? statusColor : .white.opacity(0.95))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.numericText())
            }

            if allWorkflows.count > 1 {
                workflowPagerDots
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 10)
    }

    private var workflowPagerDots: some View {
        let visible = Array(allWorkflows.prefix(5))
        return HStack(spacing: 3) {
            ForEach(visible) { item in
                let isSelected = item.id == workflow.id
                let itemColor = NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(isSelected ? itemColor : itemColor.opacity(0.4))
                    .frame(width: isSelected ? 10 : 4, height: 2.8)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isSelected)
            }
        }
    }

    private var currentStepNumber: Int {
        if workflow.status == .succeeded {
            return workflow.steps.count
        }
        if let idx = workflow.steps.firstIndex(where: { $0.status == .running }) {
            return idx + 1
        }
        return workflow.completedStepCount
    }

    private func rightCompactLabel(now: Date) -> String {
        if workflow.isActivityMode {
            // Terminal / live activity processes always display elapsed duration
            return DurationFormatter.compact(workflow.elapsedDuration(at: now))
        }

        switch workflow.status {
        case .running:
            return "\(Int((workflow.overallProgress * 100).rounded()))%"
        case .waitingForInput:
            return L10n.attentionCompactBadge(workflow.attentionKind, lang: language)
        case .succeeded:
            return "100%"
        case .failed:
            return L10n.status(.failed, lang: language)
        case .cancelled:
            return L10n.status(.cancelled, lang: language)
        }
    }
}
