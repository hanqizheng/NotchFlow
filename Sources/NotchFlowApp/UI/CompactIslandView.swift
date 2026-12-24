import NotchFlowCore
import SwiftUI

struct CompactIslandView: View {
    let workflow: WorkflowState
    let allWorkflows: [WorkflowState]
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    let statusColor: Color
    let language: AppLanguage

    private var stackedWorkflows: [WorkflowState] {
        [workflow] + WorkflowState.prioritizedForCompactStack(
            allWorkflows.filter { $0.id != workflow.id && $0.isCompactCandidate }
        )
    }

    private var waitingCount: Int { allWorkflows.filter { $0.status.needsUserAttention }.count }

    private var hasAnyLiveTimer: Bool {
        waitingCount == 0 && workflow.showsLiveTabDuration
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: hasAnyLiveTimer ? 1.0 : 3600.0)) { context in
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

    // MARK: - Left Wing (Overlapping Priority Brand Stack)

    private var leftWing: some View {
        HStack(spacing: 5) {
            if workflow.isActivityMode {
                overlappingBrandStack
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
        .padding(.leading, 9)
        .padding(.trailing, 4)
    }

    /// Renders up to 3 overlapping brand badges ordered by priority (`waitingForInput` > `failed` > `running` > `succeeded`).
    /// Index 0 (highest priority) sits on the leftmost/frontmost layer (`x = 0`) and each lower-priority icon
    /// peeks out to the right so every badge's bottom-right corner status dot stays unobstructed.
    private var overlappingBrandStack: some View {
        let stack = stackedWorkflows
        let visible = Array(stack.prefix(3))
        let overflowCount = max(0, stack.count - visible.count)
        let badgeSize: CGFloat = visible.count > 1 ? 19 : 20
        let overlapStep: CGFloat = visible.count >= 3 ? 11 : 12
        let totalStackWidth = badgeSize + CGFloat(max(0, visible.count - 1)) * overlapStep

        // Draw lowest priority (rightmost) first and highest priority (leftmost) last so the left icon overlaps the right icon's left edge.
        let drawOrder = Array(visible.enumerated().reversed())

        return HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                ForEach(drawOrder, id: \.element.id) { priorityIndex, item in
                    let itemColor = NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)
                    let isTop = priorityIndex == 0
                    BrandIconBadge(
                        brand: item.brand ?? .terminal,
                        status: item.status,
                        statusColor: itemColor,
                        size: badgeSize,
                        enableNeon: false,
                        showStatusDot: true,
                        opaqueCutout: visible.count > 1 && priorityIndex < visible.count - 1
                    )
                    .opacity(isTop ? 1.0 : 0.94)
                    .offset(x: CGFloat(priorityIndex) * overlapStep)
                    .zIndex(Double(visible.count - priorityIndex))
                }
            }
            .frame(width: totalStackWidth + 2, height: badgeSize + 2, alignment: .leading)

            if overflowCount > 0 {
                Text("+\(overflowCount)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText())
            }
        }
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

    // MARK: - Right Wing (Tracks Top-Most Workflow in Stack)

    private func rightWing(now: Date) -> some View {
        VStack(alignment: .trailing, spacing: 2.5) {
            if waitingCount > 0 {
                let label = waitingCount == 1 && workflow.status == .waitingForInput
                    ? L10n.attentionCompactBadge(workflow.attentionKind, lang: language)
                    : (language == .zhHans ? "\(waitingCount) 待办" : "\(waitingCount) pending")
                Text(label)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(NeonPalette.waitingAmber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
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
        let visible = [workflow] + WorkflowState.prioritizedForCompactStack(allWorkflows.filter { $0.id != workflow.id }).prefix(4)
        return HStack(spacing: 3) {
            ForEach(visible) { item in
                let isLead = item.id == workflow.id
                let isActive = item.isCompactCandidate
                let itemColor = NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)
                let fillOpacity: Double = isLead ? 1.0 : (isActive ? 0.82 : 0.28)
                let dotWidth: CGFloat = isLead ? 10 : (isActive ? 5.5 : 3.5)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(itemColor.opacity(fillOpacity))
                    .frame(width: dotWidth, height: 2.8)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isLead)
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
            // Always match the top-most (highest-priority) workflow in the overlapping stack.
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
