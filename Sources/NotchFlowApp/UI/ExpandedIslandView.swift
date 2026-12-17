import AppKit
import NotchFlowCore
import SwiftUI

private struct WindowTabAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ExpandedIslandView: View {
    let workflow: WorkflowState
    let allWorkflows: [WorkflowState]
    let notchHeight: CGFloat
    let neonColor: Color
    let language: AppLanguage
    let multiWindowPolicy: MultiWindowPolicy
    let windowAutomationEnabled: Bool
    let hideShortcutLabel: String
    let jumpShortcutLabel: String
    let onSelectWorkflow: (String) -> Void
    let onFocusTerminalTab: (WorkflowState) -> Void
    let onHideIsland: () -> Void
    let onCollapse: () -> Void

    @State private var showOverflowList = false
    @State private var showWindowOverflowList = false
    @State private var isTitleHovered = false
    @State private var hoveredWindowId: String?

    private static let windowOverflowAnchorId = "__window_overflow__"

    private struct WindowGroup: Identifiable {
        let id: String
        let windowIndex: Int?
        let terminalApp: TerminalAppKind?
        let label: String
        let items: [WorkflowState]

        var indicatorColor: Color {
            if items.contains(where: { $0.status == .waitingForInput }) {
                return NeonPalette.waitingAmber
            }
            if items.contains(where: { $0.status == .running }) {
                return NeonPalette.runningCyan
            }
            if items.contains(where: { $0.status == .failed }) {
                return NeonPalette.failedCoral
            }
            return .white.opacity(0.32)
        }

        var displaySortPriority: Int {
            items.map(\.status.displaySortPriority).min() ?? WorkflowStatus.succeeded.displaySortPriority
        }
    }

    private var windowGroups: [WindowGroup] {
        var order: [String] = []
        var buckets: [String: [WorkflowState]] = [:]
        for item in allWorkflows {
            let key = item.terminalWindowId ?? "other"
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(item)
        }
        let distinctApps = Set(allWorkflows.compactMap(\.terminalApp))
        let multiApps = distinctApps.count > 1

        let rawGroups: [WindowGroup] = order.enumerated().compactMap { idx, key in
            guard let rawItems = buckets[key], let first = rawItems.first else { return nil }
            let items = WorkflowState.prioritizedForDisplay(rawItems)
            let stableNum = idx + 1
            let prefix: String
            if let app = first.terminalApp {
                prefix = multiApps ? "\(app.displayName) W\(stableNum)" : "W\(stableNum)"
            } else {
                prefix = language == .zhHans ? "其他" : "Other"
            }
            let contextName = rawItems.compactMap { item -> String? in
                if let sub = item.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
                    return sub
                }
                let t = item.tabDisplayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }.first
            let label: String
            if let contextName, !contextName.isEmpty {
                let shortCtx = contextName.count > 10 ? String(contextName.prefix(9)) + "…" : contextName
                label = "\(prefix) · \(shortCtx)"
            } else {
                label = prefix
            }
            return WindowGroup(
                id: key,
                windowIndex: stableNum,
                terminalApp: first.terminalApp,
                label: label,
                items: items
            )
        }

        // Prioritize windows containing active/waiting tasks ahead of idle windows while preserving stable W1/W2 numbering.
        return rawGroups.enumerated().sorted { lhs, rhs in
            let lp = lhs.element.displaySortPriority
            let rp = rhs.element.displaySortPriority
            if lp != rp {
                return lp < rp
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private var displayedWindowGroups: [WindowGroup] {
        let maxVisible = 3
        guard windowGroups.count > maxVisible else { return windowGroups }
        var visible = Array(windowGroups.prefix(maxVisible))
        if !visible.contains(where: { $0.id == resolvedActiveWindowKey }),
           let active = windowGroups.first(where: { $0.id == resolvedActiveWindowKey }) {
            visible[maxVisible - 1] = active
        }
        return visible
    }

    private var overflowWindowGroups: [WindowGroup] {
        let shownIds = Set(displayedWindowGroups.map(\.id))
        return windowGroups.filter { !shownIds.contains($0.id) }
    }

    private var hasMultipleWindows: Bool {
        let winIds = Set(allWorkflows.compactMap(\.terminalWindowId))
        return winIds.count > 1
    }

    private var isTwoLevelWindowMode: Bool {
        multiWindowPolicy == .groupByWindow && hasMultipleWindows && windowGroups.count > 1
    }

    private var activeWindowKey: String {
        workflow.terminalWindowId ?? "other"
    }

    /// Always resolves to a real group ID present in `windowGroups` so the active window tab and tray highlight never disappear.
    private var resolvedActiveWindowKey: String {
        if windowGroups.contains(where: { $0.id == activeWindowKey }) {
            return activeWindowKey
        }
        return windowGroups.first?.id ?? activeWindowKey
    }

    private var scopedWorkflows: [WorkflowState] {
        guard isTwoLevelWindowMode else {
            return WorkflowState.prioritizedForDisplay(allWorkflows)
        }
        return windowGroups.first(where: { $0.id == resolvedActiveWindowKey })?.items
            ?? WorkflowState.prioritizedForDisplay(allWorkflows)
    }

    /// Guaranteed active workflow ID within `scopedWorkflows` so a tab is always highlighted in expanded mode.
    private var activeTabWorkflowId: String {
        if scopedWorkflows.contains(where: { $0.id == workflow.id }) {
            return workflow.id
        }
        return scopedWorkflows.first?.id ?? workflow.id
    }

    private var canJumpToTerminal: Bool {
        windowAutomationEnabled
            && (workflow.terminalApp?.supportsWindowAutomation ?? false)
            && !(workflow.terminalTTY ?? "").isEmpty
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: !workflow.status.isTerminal ? 1.0 : 3600.0)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                    .frame(height: max(notchHeight + 4, 40))

                if isTwoLevelWindowMode {
                    unifiedWindowTray(now: now)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .zIndex(3)
                } else if scopedWorkflows.count > 1 {
                    topTabStrip(now: now, showHideButton: true, embeddedInTray: false)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .zIndex(2)

                    if showOverflowList && scopedWorkflows.count > 3 {
                        overflowTabGrid(now: now, embeddedInTray: false)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                            .clipped()
                            .zIndex(1)
                            .transition(.opacity)
                    }
                }

                headerSection(now: now)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 11)

                if workflow.isActivityMode {
                    activityStreamSection(now: now)
                        .padding(.horizontal, 14)
                } else {
                    segmentedProgressSection
                        .padding(.horizontal, 14)
                        .padding(.bottom, 11)

                    stepsSection(now: now)
                        .padding(.horizontal, 14)
                }
            }
            .padding(.bottom, 16)
            .onChange(of: scopedWorkflows.count) { _, newCount in
                if newCount <= 3 {
                    showOverflowList = false
                }
            }
            .onChange(of: activeWindowKey) { _, _ in
                showOverflowList = false
                showWindowOverflowList = false
            }
            .onChange(of: windowGroups.count) { _, newCount in
                if newCount <= 3 {
                    showWindowOverflowList = false
                }
            }
        }
    }

    // MARK: - Unified Concave-Ear Window Tray (Group-by-Window Mode)

    private func unifiedWindowTray(now: Date) -> some View {
        let tabBarHeight: CGFloat = 26
        let visibleWindows = displayedWindowGroups
        let hiddenWindows = overflowWindowGroups
        let activeWinKey = resolvedActiveWindowKey
        let isWindowOverflowOpen = showWindowOverflowList && !hiddenWindows.isEmpty
        let activeTrayKey = isWindowOverflowOpen ? Self.windowOverflowAnchorId : activeWinKey
        let windowTabMaxWidth: CGFloat = hiddenWindows.isEmpty ? 132 : 114

        return VStack(alignment: .leading, spacing: 0) {
            // Top window folder-tab row (capped at 3 visible windows + overflow trigger so it never clips off-screen)
            HStack(spacing: 2) {
                HStack(spacing: 2) {
                    ForEach(visibleWindows) { group in
                        let isWindowActive = group.id == activeWinKey
                        let isTrayTabActive = group.id == activeTrayKey
                        let isHovered = hoveredWindowId == group.id
                        Button {
                            if isWindowOverflowOpen {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
                                    showWindowOverflowList = false
                                }
                            }
                            if !isWindowActive {
                                selectWindowGroup(group)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(group.indicatorColor)
                                    .frame(width: 5.5, height: 5.5)

                                Text(group.label)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(
                                        isTrayTabActive
                                            ? .white
                                            : (isWindowActive
                                                ? .white.opacity(isHovered ? 0.85 : 0.70)
                                                : .white.opacity(isHovered ? 0.78 : 0.48))
                                    )
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .layoutPriority(1)

                                Text("\(group.items.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(isTrayTabActive ? .white.opacity(0.65) : .white.opacity(0.30))
                                    .fixedSize()
                            }
                            .padding(.horizontal, 9)
                            .frame(maxWidth: windowTabMaxWidth, alignment: .leading)
                            .frame(height: tabBarHeight)
                            .contentShape(Rectangle())
                            .anchorPreference(key: WindowTabAnchorKey.self, value: .bounds) { [group.id: $0] }
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredWindowId = hovering ? group.id : (hoveredWindowId == group.id ? nil : hoveredWindowId)
                        }
                    }
                }

                if !hiddenWindows.isEmpty {
                    let isOverflowHovered = hoveredWindowId == Self.windowOverflowAnchorId
                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
                            showWindowOverflowList.toggle()
                            if showWindowOverflowList {
                                showOverflowList = false
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("+\(hiddenWindows.count)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Image(systemName: isWindowOverflowOpen ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(
                            isWindowOverflowOpen
                                ? .white
                                : .white.opacity(isOverflowHovered ? 0.82 : 0.54)
                        )
                        .padding(.horizontal, 9)
                        .frame(height: tabBarHeight)
                        .contentShape(Rectangle())
                        .anchorPreference(key: WindowTabAnchorKey.self, value: .bounds) { [Self.windowOverflowAnchorId: $0] }
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .onHover { hovering in
                        hoveredWindowId = hovering
                            ? Self.windowOverflowAnchorId
                            : (hoveredWindowId == Self.windowOverflowAnchorId ? nil : hoveredWindowId)
                    }
                }

                Spacer(minLength: 4)

                SubtleHeaderActionButton(
                    symbol: "eye.slash",
                    isCaution: true,
                    tooltip: L10n.hideIslandTooltip(hideShortcutLabel, language),
                    action: onHideIsland
                )
            }
            .frame(height: tabBarHeight)

            // Seamless tray body joined to the active folder tab (window or +N overflow) via concave ears
            VStack(alignment: .leading, spacing: 4) {
                if isWindowOverflowOpen {
                    windowOverflowGrid(hiddenWindows)
                } else {
                    topTabStrip(now: now, showHideButton: false, embeddedInTray: true)

                    if showOverflowList && scopedWorkflows.count > 3 {
                        overflowTabGrid(now: now, embeddedInTray: true)
                            .clipped()
                            .transition(.opacity)
                    }
                }
            }
            .padding(4)
            .transaction { tx in
                // Keep inner tray swap crisp without horizontal slide/jitter when switching windows or +N.
                tx.animation = nil
            }
        }
        .backgroundPreferenceValue(WindowTabAnchorKey.self) { anchors in
            GeometryReader { proxy in
                let activeRect: CGRect? = {
                    guard let anchor = anchors[activeTrayKey]
                        ?? anchors[activeWinKey]
                        ?? visibleWindows.first.flatMap({ anchors[$0.id] }) else {
                        return nil
                    }
                    return proxy[anchor]
                }()
                if let activeRect {
                    UnifiedWindowTrayShape(
                        tabBarHeight: tabBarHeight,
                        activeTabMinX: activeRect.minX,
                        activeTabMaxX: activeRect.maxX,
                        topTabRadius: 9,
                        earRadius: 9,
                        trayCornerRadius: 11
                    )
                    .fill(Color.white.opacity(0.085))
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func selectWindowGroup(_ group: WindowGroup) {
        let target = group.items.first(where: { $0.status.needsUserAttention })
            ?? group.items.first(where: { !$0.status.isTerminal })
            ?? group.items.first
        if let target {
            onSelectWorkflow(target.id)
        }
    }

    private func windowOverflowGrid(_ groups: [WindowGroup]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(groups) { group in
                Button {
                    showWindowOverflowList = false
                    selectWindowGroup(group)
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(group.indicatorColor)
                            .frame(width: 6, height: 6)

                        Text(group.label)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(1)

                        Spacer()

                        Text("\(group.items.count)")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.42))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.white.opacity(0.055))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Top Workflow Tab Bar

    private func topTabStrip(now: Date, showHideButton: Bool, embeddedInTray: Bool) -> some View {
        let visibleTabs = displayedTabs
        let overflowCount = max(0, scopedWorkflows.count - visibleTabs.count)
        let capSingleTabWidth = visibleTabs.count == 1
        let selectedTabId = activeTabWorkflowId

        return HStack(spacing: 6) {
            HStack(spacing: embeddedInTray ? 4 : 5) {
                ForEach(Array(visibleTabs.enumerated()), id: \.element.id) { idx, item in
                    // In flattened multi-window mode, insert a subtle 1px divider where adjacent tabs belong to different windows.
                    if !isTwoLevelWindowMode && hasMultipleWindows && idx > 0 {
                        let prevWin = visibleTabs[idx - 1].terminalWindowId
                        if prevWin != item.terminalWindowId {
                            Rectangle()
                                .fill(Color.white.opacity(0.14))
                                .frame(width: 1, height: 14)
                                .padding(.horizontal, 1)
                        }
                    }

                    WorkflowTabButton(
                        item: item,
                        now: now,
                        isSelected: item.id == selectedTabId,
                        embeddedInTray: embeddedInTray,
                        maxWidth: capSingleTabWidth ? 200 : nil,
                        onSelect: { onSelectWorkflow(item.id) }
                    )
                }
            }

            if capSingleTabWidth {
                Spacer(minLength: 0)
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
                    .frame(height: embeddedInTray ? 28 : 30)
                    .background(
                        RoundedRectangle(cornerRadius: embeddedInTray ? 7 : 8, style: .continuous)
                            .fill(showOverflowList ? .white.opacity(0.16) : .white.opacity(embeddedInTray ? 0.06 : 0.08))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
            }

            if showHideButton {
                SubtleHeaderActionButton(
                    symbol: "eye.slash",
                    isCaution: true,
                    tooltip: L10n.hideIslandTooltip(hideShortcutLabel, language),
                    action: onHideIsland
                )
            }
        }
    }

    private var displayedTabs: [WorkflowState] {
        guard scopedWorkflows.count > 3 else { return scopedWorkflows }
        let selectedTabId = activeTabWorkflowId
        var tabs = Array(scopedWorkflows.prefix(3))
        if !tabs.contains(where: { $0.id == selectedTabId }),
           let active = scopedWorkflows.first(where: { $0.id == selectedTabId }) {
            tabs[2] = active
        }
        return tabs
    }

    private func overflowTabGrid(now: Date, embeddedInTray: Bool) -> some View {
        let shownIds = Set(displayedTabs.map(\.id))
        let remaining = scopedWorkflows.filter { !shownIds.contains($0.id) }
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(remaining) { item in
                overflowRow(item: item, now: now, embeddedInTray: embeddedInTray)
            }
        }
    }

    private func overflowRow(item: WorkflowState, now: Date, embeddedInTray: Bool) -> some View {
        let itemColor = NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)
        return HStack(spacing: 8) {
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

                    if hasMultipleWindows, multiWindowPolicy != .groupByWindow, let wIdx = item.terminalWindowIndex {
                        Text("W\(wIdx)")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.38))
                    }

                    Spacer()

                    Text(tabRightMeta(for: item, now: now))
                        .font(.system(size: 11, weight: .semibold, design: item.isActivityMode ? .monospaced : .rounded))
                        .monospacedDigit()
                        .foregroundStyle(itemColor)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: embeddedInTray ? 7 : 8, style: .continuous)
                .fill(.white.opacity(embeddedInTray ? 0.045 : 0.06))
        )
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
                    enableNeon: true,
                    showStatusDot: false
                )
                .fixedSize()
            } else {
                AnimatedStatusLogo(
                    status: workflow.status,
                    iconName: workflow.icon,
                    neonColor: neonColor,
                    size: 34,
                    enableNeon: true
                )
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(workflow.tabDisplayTitle)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)

                    if canJumpToTerminal {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(isTitleHovered ? 0.85 : 0.24))
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                let subText = displayedSubtitle
                let showSteps = !workflow.isActivityMode && !workflow.steps.isEmpty
                if subText != nil || showSteps {
                    HStack(spacing: 8) {
                        if let sub = subText {
                            Text(sub)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(canJumpToTerminal && isTitleHovered ? 0.78 : 0.56))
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(canJumpToTerminal && isTitleHovered ? Color.white.opacity(0.11) : Color.clear)
            )
            .padding(.horizontal, -7)
            .padding(.vertical, -4)
            .contentShape(Rectangle())
            .help(canJumpToTerminal ? L10n.jumpToTerminalHint(jumpShortcutLabel, language) : "")
            .onHover { hovering in
                guard canJumpToTerminal else { return }
                withAnimation(.easeOut(duration: 0.14)) {
                    isTitleHovered = hovering
                }
            }
            .onDisappear {
                isTitleHovered = false
            }
            .onTapGesture {
                if canJumpToTerminal {
                    onFocusTerminalTab(workflow)
                }
            }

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
                        SubtleHeaderActionButton(
                            symbol: "chevron.up",
                            isCaution: false,
                            tooltip: L10n.collapseTooltip(language),
                            action: onCollapse
                        )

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

    private var displayedSubtitle: String? {
        let base = filteredSubtitle
        // In flattened multi-window mode, append a subtle window tag (e.g. "NotchFlow · W1" or "W1").
        if hasMultipleWindows && !isTwoLevelWindowMode, let wIdx = workflow.terminalWindowIndex {
            let tag = "W\(wIdx)"
            if let base {
                return "\(base) · \(tag)"
            }
            return tag
        }
        return base
    }

    private var filteredSubtitle: String? {
        // Keep header subtitle strictly for workspace/context when activity card already displays statusMessage.
        let raw: String?
        if workflow.isActivityMode,
           let statusMsg = workflow.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !statusMsg.isEmpty,
           (statusMsg == workflow.liveActionTitle || statusMsg == workflow.liveActionDetail) {
            raw = workflow.subtitle
        } else {
            raw = workflow.statusMessage ?? workflow.subtitle
        }
        guard let raw else { return nil }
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

    /// Treats `detail` as redundant when it repeats the same text as `title` (including truncated `"…"` prefixes).
    private func isRedundantDetail(_ detail: String?, title: String) -> Bool {
        guard let rawDetail = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDetail.isEmpty else {
            return true
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawDetail == cleanTitle { return true }
        let titleStem = cleanTitle.hasSuffix("…") ? String(cleanTitle.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) : cleanTitle
        let detailStem = rawDetail.hasSuffix("…") ? String(rawDetail.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) : rawDetail
        guard titleStem.count >= 6 && detailStem.count >= 6 else { return false }
        return detailStem.hasPrefix(titleStem) || titleStem.hasPrefix(detailStem)
    }

    // MARK: - Activity Mode (Clean Live Stream without Indeterminate Bar)

    private func activityStreamSection(now: Date) -> some View {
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
                        .foregroundStyle(.white)
                        .lineLimit(workflow.liveActionDetail == nil || isRedundantDetail(workflow.liveActionDetail, title: workflow.liveActionTitle) ? 2 : 1)
                        .truncationMode(.tail)

                    if let detail = workflow.liveActionDetail,
                       !detail.isEmpty,
                       !isRedundantDetail(detail, title: workflow.liveActionTitle),
                       detail != workflow.tabDisplayTitle,
                       !detail.hasPrefix("ttys") {
                        Text(detail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(
                                workflow.status == .failed
                                    ? NeonPalette.failedCoral
                                    : .white.opacity(0.56)
                            )
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(0.075))
            )

            let reversedLog = Array(workflow.activityLog.suffix(6).reversed())
            let heroShowsLatestLog = reversedLog.first.map {
                $0.label == workflow.liveActionTitle && $0.detail == workflow.liveActionDetail
            } ?? false
            let historyRows = Array((heroShowsLatestLog ? reversedLog.dropFirst() : ArraySlice(reversedLog)).prefix(4))
            if !historyRows.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(historyRows) { entry in
                        HStack(spacing: 10) {
                            AnimatedStepLogo(
                                status: entry.status,
                                accentColor: neonColor,
                                size: 14
                            )
                            .frame(width: 18, alignment: .center)
                            .fixedSize()

                            Text(entry.label)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .layoutPriority(1)

                            if let detail = entry.detail, !detail.isEmpty, !isRedundantDetail(detail, title: entry.label) {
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
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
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

