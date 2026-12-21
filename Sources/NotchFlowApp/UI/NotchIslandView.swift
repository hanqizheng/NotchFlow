import NotchFlowCore
import SwiftUI

private struct ExpandedContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

struct NotchIslandView: View {
    let store: WorkflowStore
    let metricsProvider: () -> NotchMetrics

    var body: some View {
        let metrics = metricsProvider()
        let state = store.presentationState
        let primary = store.primaryWorkflow
        let statusColor = primary.map {
            NeonPalette.color(for: $0.status, customAccentHex: $0.accentColorHex)
        } ?? NeonPalette.runningCyan

        let islandSize = targetSize(for: state, workflow: primary, metrics: metrics)
        let topEarRadius: CGFloat = state == .expanded ? metrics.expandedEarRadius : metrics.compactEarRadius
        let bottomRadius: CGFloat = state == .expanded ? 24 : 16
        let isVisible = state != .idle
        let shape = NotchShape(topCornerRadius: topEarRadius, bottomCornerRadius: bottomRadius)

        // Critically damped spring for height/width so shrinking never undershoots below the physical notch.
        let sizeSpring = Animation.spring(response: 0.34, dampingFraction: 1.0)
        let stateSpring = Animation.spring(response: 0.32, dampingFraction: 0.96)

        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                shape
                    .fill(Color.black)

                if let primary {
                    switch state {
                    case .idle:
                        EmptyView()
                    case .compact:
                        CompactIslandView(
                            workflow: primary,
                            allWorkflows: store.activeWorkflows,
                            notchWidth: metrics.notchWidth,
                            wingWidth: (islandSize.width - metrics.notchWidth - (topEarRadius * 2)) / 2,
                            statusColor: statusColor,
                            language: store.settingsStore.language
                        )
                        .frame(height: metrics.compactHeight)
                        .padding(.horizontal, topEarRadius)
                        .transition(.opacity)
                    case .expanded:
                        ExpandedIslandView(
                            workflow: primary,
                            allWorkflows: store.activeWorkflows,
                            notchHeight: metrics.notchHeight,
                            neonColor: statusColor,
                            language: store.settingsStore.language,
                            multiWindowPolicy: store.settingsStore.multiWindowPolicy,
                            windowAutomationEnabled: store.settingsStore.enableWindowAutomation,
                            hideShortcutLabel: store.settingsStore.toggleShortcut.displayLabel,
                            jumpShortcutLabel: store.settingsStore.jumpShortcut.displayLabel,
                            onSelectWorkflow: { id in
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.96)) {
                                    store.select(workflowId: id)
                                }
                            },
                            onFocusTerminalTab: { wf in
                                withAnimation(stateSpring) {
                                    store.focusTerminalTab(for: wf)
                                }
                            },
                            onHideIsland: {
                                withAnimation(stateSpring) {
                                    store.settingsStore.islandEnabled = false
                                }
                            },
                            onCollapse: {
                                withAnimation(stateSpring) {
                                    store.collapse()
                                }
                            }
                        )
                        .frame(width: metrics.expandedWidth - (metrics.expandedEarRadius * 2), alignment: .topLeading)
                        .padding(.horizontal, metrics.expandedEarRadius)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(key: ExpandedContentHeightKey.self, value: geo.size.height)
                            }
                        )
                        .transition(.opacity)
                    }
                }
            }
            .frame(
                width: max(metrics.notchWidth, islandSize.width),
                height: max(metrics.notchHeight, islandSize.height),
                alignment: .top
            )
            .clipShape(shape)
            .shadow(
                color: state == .expanded ? .black.opacity(0.45) : .clear,
                radius: state == .expanded ? 20 : 0,
                x: 0,
                y: state == .expanded ? 10 : 0
            )
            .opacity(isVisible ? 1.0 : 0.0)
            .contentShape(shape)
            .onTapGesture {
                if state == .compact {
                    withAnimation(stateSpring) {
                        store.toggleExpanded()
                    }
                }
            }
            .onPreferenceChange(ExpandedContentHeightKey.self) { height in
                guard height > 0 else { return }
                let rounded = ceil(height)
                if store.measuredExpandedHeight != rounded {
                    store.measuredExpandedHeight = rounded
                }
            }
            .onChange(of: state) { _, newState in
                if newState != .expanded {
                    store.measuredExpandedHeight = nil
                }
            }
            .animation(stateSpring, value: state)
            .animation(sizeSpring, value: islandSize.width)
            .animation(sizeSpring, value: islandSize.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func targetSize(
        for state: IslandPresentationState,
        workflow: WorkflowState?,
        metrics: NotchMetrics
    ) -> CGSize {
        switch state {
        case .idle:
            return CGSize(width: metrics.notchWidth, height: metrics.notchHeight)
        case .compact:
            let isActivity = workflow?.isActivityMode ?? false
            let stackCandidates = store.activeWorkflows.filter { !$0.status.isTerminal || $0.status == .failed }
            let stackedCount = max(1, min(stackCandidates.count, 3))
            return CGSize(
                width: metrics.compactWidth(isActivityMode: isActivity, stackedCount: stackedCount),
                height: max(metrics.notchHeight, metrics.compactHeight)
            )
        case .expanded:
            let stepCount = workflow?.steps.count ?? 1
            let hasMultiBar = store.activeWorkflows.count > 1
            let fallbackHeight = metrics.expandedHeight(
                stepCount: stepCount,
                hasMultiWorkflowBar: hasMultiBar
            )
            let exactHeight = store.measuredExpandedHeight ?? fallbackHeight
            return CGSize(
                width: metrics.expandedWidth,
                height: max(metrics.notchHeight, min(exactHeight, metrics.panelCanvasSize.height - 24))
            )
        }
    }
}
