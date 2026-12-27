import NotchFlowCore
import SwiftUI

struct NotchIslandView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let store: WorkflowStore
    let metricsProvider: () -> NotchMetrics
    var onSizeChanged: (() -> Void)?

    var body: some View {
        let metrics = metricsProvider()
        let state = store.presentationState
        let primary = store.primaryWorkflow
        let islandSize = store.islandSize(in: metrics)
        let topEarRadius: CGFloat = state != .compact && state != .idle ? metrics.expandedEarRadius : metrics.compactEarRadius
        let bottomRadius: CGFloat = state != .compact && state != .idle ? 24 : 16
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

                if state == .recap {
                    ReturnSummaryView(store: store, metrics: metrics)
                        .frame(width: islandSize.width)
                } else if let primary {
                    switch state {
                    case .reminder:
                        if let event = store.reminders.first {
                            WaitingReminder(store: store, event: event, workflow: primary)
                                .frame(width: islandSize.width)
                                .padding(.top, metrics.topClearance)
                        }
                    case .idle, .recap:
                        EmptyView()
                    case .compact:
                        CompactIslandView(
                            rows: store.compactRows,
                            notchWidth: metrics.notchWidth,
                            wingWidth: (islandSize.width - metrics.notchWidth - (topEarRadius * 2)) / 2,
                            language: store.settingsStore.language
                        )
                        .frame(height: metrics.compactHeight)
                        .padding(.horizontal, topEarRadius)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { store.toggleExpanded() }
                        .transition(.opacity)
                    case .peek:
                        if let event = store.peek.first {
                            if store.attention.queue.prominentPeek {
                                ProminentPeek(store: store, event: event, workflow: primary, metrics: metrics)
                                    .frame(width: islandSize.width, alignment: .top)
                                    .transition(reduceMotion ? .opacity : .asymmetric(
                                        insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                            } else {
                                AttentionPeek(store: store, event: event, workflow: primary, notchHeight: metrics.notchHeight)
                                    .frame(width: islandSize.width, alignment: .top)
                                    .transition(.opacity)
                            }
                        }
                    case .expanded:
                        WorkOverviewView(store: store, metrics: metrics)
                            .frame(width: metrics.expandedWidth - (metrics.expandedEarRadius * 2), alignment: .topLeading)
                            .padding(.horizontal, metrics.expandedEarRadius)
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
                    withAnimation(reduceMotion ? nil : stateSpring) {
                        store.toggleExpanded()
                    }
                }
            }
            .onChange(of: islandSize) { _, _ in onSizeChanged?() }
            .animation(reduceMotion ? nil : stateSpring, value: state)
            .animation(reduceMotion ? nil : sizeSpring, value: islandSize.width)
            .animation(reduceMotion ? nil : sizeSpring, value: islandSize.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .onExitCommand {
            if state == .peek { store.dismissPeek() }
            if state == .recap { store.attention.closeRecap() }
            if state == .expanded { store.collapse() }
        }
    }
}
