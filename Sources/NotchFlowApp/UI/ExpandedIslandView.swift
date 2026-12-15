import NotchFlowCore
import SwiftUI

struct ExpandedIslandView: View {
    let workflow: WorkflowState
    let allWorkflows: [WorkflowState]
    let notchHeight: CGFloat
    let neonColor: Color
    let language: AppLanguage
    let hideShortcutLabel: String
    let onSelectWorkflow: (String) -> Void
    let onDismissWorkflow: (String) -> Void
    let onHideIsland: () -> Void
    let onCollapse: () -> Void

    @State private var showOverflowList = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: !workflow.status.isTerminal ? 1.0 : 3600.0)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                    .frame(height: max(notchHeight + 4, 40))

                if allWorkflows.count > 1 {
                    topTabStrip(now: now)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .zIndex(2)

                    if showOverflowList && allWorkflows.count > 3 {
                        overflowTabGrid(now: now)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                            .clipped()
                            .zIndex(1)
                            .transition(.opacity)
                    }
                }

                headerSection(now: now)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 11)

                if workflow.isActivityMode {
                    activityStreamSection(now: now)
                        .padding(.horizontal, 14)
                } else {
                    segmentedProgressSection
                        .padding(.horizontal, 18)
                        .padding(.bottom, 11)

                    stepsSection(now: now)
                        .padding(.horizontal, 14)
                }
            }
            .padding(.bottom, 16)
            .onChange(of: allWorkflows.count) { _, newCount in
                if newCount <= 3 {
                    showOverflowList = false
                }
            }
        }
    }

    // MARK: - Top Workflow Tab Bar

    private func topTabStrip(now: Date) -> some View {
        let visibleTabs = displayedTabs
        let overflowCount = max(0, allWorkflows.count - visibleTabs.count)

        return HStack(spacing: 6) {
            HStack(spacing: 5) {
                ForEach(visibleTabs) { item in
                    WorkflowTabButton(
                        item: item,
                        now: now,
                        isSelected: item.id == workflow.id,
                        onSelect: { onSelectWorkflow(item.id) },
                        onClose: { onDismissWorkflow(item.id) }
                    )
                }
            }

            if overflowCount > 0 {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 1.0)) {
                        showOverflowList.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("+\(overflowCount)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Image(systemName: showOverflowList ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(showOverflowList ? .white.opacity(0.16) : .white.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
            }

            // Subtle separated hide action on the right of the tab bar
            SubtleHeaderActionButton(
                symbol: "eye.slash",
                isCaution: true,
                tooltip: L10n.hideIslandTooltip(hideShortcutLabel, language),
                action: onHideIsland
            )
        }
    }

    private var displayedTabs: [WorkflowState] {
        guard allWorkflows.count > 3 else { return allWorkflows }
        var tabs = Array(allWorkflows.prefix(3))
        if !tabs.contains(where: { $0.id == workflow.id }),
           let active = allWorkflows.first(where: { $0.id == workflow.id }) {
            tabs[2] = active
        }
        return tabs
    }

    private func overflowTabGrid(now: Date) -> some View {
        let shownIds = Set(displayedTabs.map(\.id))
        let remaining = allWorkflows.filter { !shownIds.contains($0.id) }
        return VStack(spacing: 4) {
            ForEach(remaining) { item in
                let itemColor = NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)
                HStack(spacing: 8) {
                    Button {
                        onSelectWorkflow(item.id)
                        withAnimation(.spring(response: 0.26, dampingFraction: 1.0)) {
                            showOverflowList = false
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if let brand = item.brand {
                                BrandIconBadge(
                                    brand: brand,
                                    status: item.status,
                                    statusColor: itemColor,
                                    size: 16,
                                    enableNeon: false
                                )
                            } else {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(itemColor)
                                    .frame(width: 6, height: 6)
                            }

                            Text(item.tabDisplayTitle)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)

                            Spacer()

                            Text(tabRightMeta(for: item, now: now))
                                .font(.system(size: 11, weight: .semibold, design: item.isActivityMode ? .monospaced : .rounded))
                                .monospacedDigit()
                                .foregroundStyle(itemColor)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        onDismissWorkflow(item.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 18, height: 18)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(.white.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.white.opacity(0.06))
                )
            }
        }
    }

    private func tabRightMeta(for item: WorkflowState, now: Date) -> String {
        if item.status == .waitingForInput {
            return L10n.attentionCompactBadge(item.attentionKind, lang: language)
        }
        if item.isActivityMode {
            return DurationFormatter.compact(item.elapsedDuration(at: now))
        }
        return "\(Int((item.overallProgress * 100).rounded()))%"
    }

    // MARK: - Active Workflow Header (Information-Only, Zero Redundant Labels)

    private func headerSection(now: Date) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if let brand = workflow.brand {
                BrandIconBadge(
                    brand: brand,
                    status: workflow.status,
                    statusColor: neonColor,
                    size: 34,
                    enableNeon: true
                )
                .frame(width: 38, height: 38)
                .fixedSize()
            } else {
                AnimatedStatusLogo(
                    status: workflow.status,
                    iconName: workflow.icon,
                    neonColor: neonColor,
                    size: 32,
                    enableNeon: true
                )
                .frame(width: 36, height: 36)
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(workflow.tabDisplayTitle)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)

                let subText = filteredSubtitle
                let showSteps = !workflow.isActivityMode && !workflow.steps.isEmpty
                if subText != nil || showSteps {
                    HStack(spacing: 8) {
                        if let sub = subText {
                            Text(sub)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.56))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if showSteps {
                            Text(workflow.currentStepIndexDisplay)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.45))
                                .fixedSize()
                        }
                    }
                }
            }

            Spacer(minLength: 10)

            HStack(alignment: .center, spacing: 10) {
                if workflow.isActivityMode {
                    Text(DurationFormatter.compact(workflow.elapsedDuration(at: now)))
                        .font(.system(size: 21, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(neonColor)
                        .fixedSize()
                        .contentTransition(.numericText())
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(Int((workflow.overallProgress * 100).rounded()))%")
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(neonColor)
                            .fixedSize()
                            .contentTransition(.numericText())

                        Text(DurationFormatter.compact(workflow.elapsedDuration(at: now)))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.48))
                            .fixedSize()
                    }
                }

                if allWorkflows.count == 1 {
                    VStack(spacing: 3) {
                        if workflow.status.isTerminal {
                            SubtleHeaderActionButton(
                                symbol: "xmark",
                                isCaution: false,
                                tooltip: L10n.close(language),
                                action: { onDismissWorkflow(workflow.id) }
                            )
                        } else {
                            SubtleHeaderActionButton(
                                symbol: "chevron.up",
                                isCaution: false,
                                tooltip: L10n.collapseTooltip(language),
                                action: onCollapse
                            )
                        }

                        SubtleHeaderActionButton(
                            symbol: "eye.slash",
                            isCaution: true,
                            tooltip: L10n.hideIslandTooltip(hideShortcutLabel, language),
                            action: onHideIsland
                        )
                    }
                }
            }
        }
    }

    private var filteredSubtitle: String? {
        guard let raw = workflow.statusMessage ?? workflow.subtitle else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if workflow.isActivityMode {
            if trimmed == workflow.tabDisplayTitle || trimmed == workflow.title {
                return nil
            }
            let username = NSUserName()
            let homeName = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
            if trimmed == username || trimmed == homeName {
                return nil
            }
        }
        return trimmed
    }

    // MARK: - Activity Mode (Clean Live Stream without Indeterminate Bar)

    private func activityStreamSection(now: Date) -> some View {
        let isWaiting = workflow.status == .waitingForInput
        let currentStepStatus: StepStatus = {
            switch workflow.status {
            case .running: return .running
            case .waitingForInput: return .waitingForInput
            case .succeeded: return .succeeded
            case .failed: return .failed
            case .cancelled: return .skipped
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: isWaiting ? 6 : 0) {
                if isWaiting {
                    HStack(spacing: 6) {
                        Image(systemName: workflow.attentionKind == .permission ? "lock.shield.fill" : "questionmark.bubble.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.black)
                        Text(L10n.attentionExpandedBanner(workflow.attentionKind, lang: language))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.black)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule().fill(NeonPalette.waitingAmber)
                    )
                }

                HStack(spacing: 10) {
                    AnimatedStepLogo(
                        status: currentStepStatus,
                        accentColor: neonColor,
                        size: 18
                    )
                    .fixedSize()

                    VStack(alignment: .leading, spacing: 2) {
                        Text(workflow.liveActionTitle)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(isWaiting ? NeonPalette.waitingAmber : .white)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let detail = workflow.liveActionDetail,
                           !detail.isEmpty,
                           detail != workflow.liveActionTitle,
                           detail != workflow.tabDisplayTitle,
                           !detail.hasPrefix("ttys") {
                            Text(detail)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(
                                    workflow.status == .failed
                                        ? NeonPalette.failedCoral
                                        : (isWaiting ? .white.opacity(0.84) : .white.opacity(0.56))
                                )
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 4)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, isWaiting ? 10 : 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isWaiting ? NeonPalette.waitingAmber.opacity(0.16) : .white.opacity(0.075))
            )

            let historyEntries = Array(workflow.activityLog.suffix(5).reversed())
            if historyEntries.count > 1 {
                VStack(spacing: 3) {
                    ForEach(historyEntries.dropFirst()) { entry in
                        HStack(spacing: 9) {
                            AnimatedStepLogo(
                                status: entry.status,
                                accentColor: neonColor,
                                size: 14
                            )
                            .fixedSize()

                            Text(entry.label)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)

                            if let detail = entry.detail, !detail.isEmpty, detail != entry.label {
                                Text(detail)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.42))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }

                            Spacer(minLength: 4)

                            Text(L10n.relativeTime(deltaSeconds: max(0, Int(now.timeIntervalSince(entry.timestamp))), lang: language))
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.35))
                                .fixedSize()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    // MARK: - Structured Mode (Segmented Progress Bar + Steps Timeline)

    private var segmentedProgressSection: some View {
        HStack(spacing: 5) {
            ForEach(workflow.steps) { step in
                let segColor = NeonPalette.color(for: step.status, workflowAccent: neonColor)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.1))
                        if step.effectiveProgress > 0 {
                            FocusedNeonTube(color: segColor, height: 5)
                                .frame(width: max(5, geo.size.width * step.effectiveProgress))
                                .animation(.spring(response: 0.38, dampingFraction: 0.84), value: step.effectiveProgress)
                        }
                    }
                }
                .frame(height: 5)
            }
        }
        .frame(height: 5)
    }

    private func stepsSection(now: Date) -> some View {
        let needsScroll = workflow.steps.count > 6
        return Group {
            if needsScroll {
                ScrollView(.vertical, showsIndicators: false) {
                    stepsList(now: now)
                }
                .frame(maxHeight: 260)
            } else {
                stepsList(now: now)
            }
        }
    }

    private func stepsList(now: Date) -> some View {
        VStack(spacing: 4) {
            ForEach(Array(workflow.steps.enumerated()), id: \.element.id) { index, step in
                StepRowView(
                    index: index,
                    total: workflow.steps.count,
                    step: step,
                    workflowAccent: neonColor,
                    language: language,
                    now: now
                )
            }
        }
    }
}

private struct WorkflowTabButton: View {
    let item: WorkflowState
    let now: Date
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var hovered = false

    var body: some View {
        let itemColor = NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)

        HStack(spacing: 6) {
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
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if item.status.isTerminal || hovered || isSelected {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isSelected ? .white.opacity(0.72) : .white.opacity(0.48))
                        .frame(width: 16, height: 16)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(.white.opacity(hovered ? 0.16 : 0.08))
                        )
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    item.status == .waitingForInput
                        ? NeonPalette.waitingAmber.opacity(isSelected ? 0.24 : 0.14)
                        : (isSelected ? .white.opacity(0.15) : .white.opacity(hovered ? 0.09 : 0.055))
                )
        )
        .onHover { isHovering in
            hovered = isHovering
        }
    }
}

private struct StepRowView: View {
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
                        .fixedSize(horizontal: true, vertical: false)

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
        case .running:
            return .white
        case .waitingForInput:
            return NeonPalette.waitingAmber
        case .succeeded:
            return .white.opacity(0.88)
        case .failed:
            return stepNeon
        case .pending, .skipped:
            return .white.opacity(0.45)
        }
    }
}

private struct SubtleHeaderActionButton: View {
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

