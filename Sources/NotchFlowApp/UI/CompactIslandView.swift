import NotchFlowCore
import SwiftUI

struct CompactIslandView: View {
    let workflow: WorkflowState
    let allWorkflows: [WorkflowState]
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    let statusColor: Color
    let language: AppLanguage

    /// Workflows ordered strictly by compact-stack priority:
    /// `failed` > `waitingForInput` > `running` > `succeeded` > `cancelled`.
    private var compactOrderedWorkflows: [WorkflowState] {
        WorkflowState.prioritizedForCompactStack(allWorkflows, preferredId: workflow.id)
    }

    /// Workflows eligible for the overlapping icon stack: failed, waitingForInput, and running.
    /// Falls back to `[leadWorkflow]` when all tabs are idle/completed so idle mode stays minimal.
    private var stackedWorkflows: [WorkflowState] {
        let notable = compactOrderedWorkflows.filter { !$0.status.isTerminal || $0.status == .failed }
        if !notable.isEmpty {
            return notable
        }
        return [leadWorkflow]
    }

    /// The top-most workflow in the stack (highest status priority). Right-wing duration/status always tracks this item.
    private var leadWorkflow: WorkflowState {
        compactOrderedWorkflows.first ?? workflow
    }

    private var leadStatusColor: Color {
        NeonPalette.color(for: leadWorkflow.status, customAccentHex: leadWorkflow.accentColorHex)
    }

    private var hasAnyLiveTimer: Bool {
        stackedWorkflows.contains(where: { $0.isActivityMode && !$0.status.isTerminal })
            || (leadWorkflow.isActivityMode && !leadWorkflow.status.isTerminal)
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
            if leadWorkflow.isActivityMode {
                overlappingBrandStack
            } else {
                if let brand = leadWorkflow.brand {
                    BrandIconBadge(
                        brand: brand,
                        status: leadWorkflow.status,
                        statusColor: leadStatusColor,
                        size: 20,
                        enableNeon: false
                    )
                    .fixedSize()
                } else {
                    AnimatedStatusLogo(
                        status: leadWorkflow.status,
                        iconName: leadWorkflow.icon,
                        neonColor: leadStatusColor,
                        size: 14,
                        enableNeon: false
                    )
                    .fixedSize()
                }

                stepCounterView
            }
        }
        .padding(.leading, leadWorkflow.isActivityMode ? 9 : 9)
        .padding(.trailing, 4)
    }

    /// Renders up to 3 overlapping brand badges ordered by priority (`failed` > `waitingForInput` > `running` > `succeeded`).
    /// Index 0 (highest priority) sits on the leftmost/frontmost layer (`x = 0`) and each lower-priority icon
    /// peeks out to the right so every badge's bottom-right corner status dot stays unobstructed.
    private var overlappingBrandStack: some View {
        let visible = Array(stackedWorkflows.prefix(3))
        let overflowCount = max(0, stackedWorkflows.count - visible.count)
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
                .foregroundStyle(leadWorkflow.status.isTerminal ? leadStatusColor : .white)
                .contentTransition(.numericText())

            Text("/\(leadWorkflow.steps.count)")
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
            if leadWorkflow.status == .waitingForInput {
                Text(L10n.attentionCompactBadge(leadWorkflow.attentionKind, lang: language))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(NeonPalette.waitingAmber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } else {
                Text(rightCompactLabel(now: now))
                    .font(.system(
                        size: leadWorkflow.isActivityMode ? 12.5 : 14,
                        weight: .bold,
                        design: leadWorkflow.isActivityMode ? .monospaced : .rounded
                    ))
                    .monospacedDigit()
                    .foregroundStyle(leadWorkflow.status.isTerminal ? leadStatusColor : .white.opacity(0.95))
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
        let visible = Array(compactOrderedWorkflows.prefix(5))
        return HStack(spacing: 3) {
            ForEach(visible) { item in
                let isLead = item.id == leadWorkflow.id
                let isActive = !item.status.isTerminal || item.status == .failed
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
        if leadWorkflow.status == .succeeded {
            return leadWorkflow.steps.count
        }
        if let idx = leadWorkflow.steps.firstIndex(where: { $0.status == .running }) {
            return idx + 1
        }
        return leadWorkflow.completedStepCount
    }

    private func rightCompactLabel(now: Date) -> String {
        if leadWorkflow.isActivityMode {
            // Always match the top-most (highest-priority) workflow in the overlapping stack.
            return DurationFormatter.compact(leadWorkflow.elapsedDuration(at: now))
        }

        switch leadWorkflow.status {
        case .running:
            return "\(Int((leadWorkflow.overallProgress * 100).rounded()))%"
        case .waitingForInput:
            return L10n.attentionCompactBadge(leadWorkflow.attentionKind, lang: language)
        case .succeeded:
            return "100%"
        case .failed:
            return L10n.status(.failed, lang: language)
        case .cancelled:
            return L10n.status(.cancelled, lang: language)
        }
    }
}
