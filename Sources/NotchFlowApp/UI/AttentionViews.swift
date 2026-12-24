import NotchFlowCore
import SwiftUI

extension AttentionEvent {
    func label(_ lang: AppLanguage) -> String {
        if failed { return lang == .zhHans ? "执行失败" : "Failed" }
        switch kind {
        case .permission: return lang == .zhHans ? "需要授权" : "Permission needed"
        case .question: return lang == .zhHans ? "需要回答" : "Question"
        case .confirmation: return lang == .zhHans ? "需要确认" : "Confirm"
        case nil: return lang == .zhHans ? "等待输入" : "Input needed"
        }
    }

    func summary(_ item: WorkflowState, showDetails: Bool, language: AppLanguage) -> String {
        let zh = language == .zhHans
        if showDetails {
            let step = item.steps.first { $0.status == .waitingForInput }
            let candidates = failed ? [item.statusMessage] :
                [step?.detail, step?.title, item.currentDetail, item.currentAction]
            for case let value? in candidates {
                let line = value.prefix(200).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !line.isEmpty && line != item.tabDisplayTitle { return line }
            }
        }
        if let source = item.terminalApp?.displayName ?? item.hostApp?.displayName {
            return zh ? "在 \(source) 中查看" : "Review in \(source)"
        }
        return zh ? "打开任务查看详情" : "Open task details"
    }
}

private struct RequestIcon: View {
    let workflow: WorkflowState

    var body: some View {
        let color = NeonPalette.color(for: workflow.status, customAccentHex: workflow.accentColorHex)
        if let brand = workflow.brand {
            BrandIconBadge(brand: brand, status: workflow.status, statusColor: color,
                           size: 24, enableNeon: false, showStatusDot: true)
        } else {
            Image(systemName: workflow.status == .failed ? "exclamationmark.circle" : "ellipsis.message")
                .font(.system(size: 21)).foregroundStyle(color).frame(width: 24)
        }
    }
}

struct AttentionPeek: View {
    let store: WorkflowStore
    let event: AttentionEvent
    let workflow: WorkflowState
    let notchHeight: CGFloat

    var body: some View {
        let settings = store.settingsStore
        let lang = settings.language
        let zh = lang == .zhHans
        let details = settings.attention.showDetails
        let count = event.failed ? store.peek.count : store.pending.count
        let accent = NeonPalette.color(for: workflow.status, customAccentHex: nil)
        HStack(spacing: 12) {
            Button { store.visit(event) } label: {
                HStack(spacing: 12) {
                    RequestIcon(workflow: workflow)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text(event.label(lang))
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(accent).fixedSize()
                            if details {
                                Text(workflow.tabDisplayTitle)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                            }
                        }
                        Text(event.summary(workflow, showDetails: details, language: lang))
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(settings.jumpShortcut.displayLabel)
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.65)).fixedSize()
                }
                .frame(height: 54)
                .contentShape(Rectangle())
            }
            .help(store.destinationLabel(for: workflow))

            Button {
                if event.failed { store.showDetail(workflow.id) } else { store.openQueue() }
            } label: {
                HStack(spacing: 3) {
                    if count > 1 { Text("+\(count - 1)").monospacedDigit() }
                    Image(systemName: "chevron.down")
                }
                .padding(4)
            }
            .help(zh ? "展开查看" : "Expand")
            Button { store.dismissPeek() } label: {
                Image(systemName: "xmark").padding(4)
            }
            .help(zh ? "收起提示，保留待办" : "Dismiss preview and keep requests")
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, 28)
        .frame(height: 72)
        .padding(.top, max(notchHeight + 4, 40))
        .environment(\.colorScheme, .dark)
    }
}

/// Shared navigation when reading a task. New requests never replace an open detail view.
struct AttentionNavigation: View {
    let store: WorkflowStore
    let workflow: WorkflowState

    var body: some View {
        let zh = store.settingsStore.language == .zhHans
        if !store.pending.isEmpty {
            Button { store.openQueue() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "tray.full")
                    Text(zh ? "\(store.pending.count) 项待处理" : "\(store.pending.count) pending")
                    Spacer()
                    Text(store.settingsStore.nextPendingShortcut.displayLabel)
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(NeonPalette.waitingAmber)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
        }
        if store.jumpFailedID == workflow.id {
            HStack {
                Text(store.unavailableLabel(for: workflow))
                    .foregroundStyle(.white.opacity(0.76))
                Spacer(minLength: 4)
                if workflow.terminalApp?.supportsWindowAutomation == true {
                    Button(zh ? "打开设置" : "Settings") { store.settingsStore.openAttentionSettings?() }
                        .buttonStyle(.plain).foregroundStyle(NeonPalette.runningCyan)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 18).padding(.bottom, 10)
        }
    }
}

struct PendingQueueView: View {
    let store: WorkflowStore
    let metrics: NotchMetrics

    var body: some View {
        let lang = store.settingsStore.language
        let zh = lang == .zhHans
        let events = store.pending
        let height = metrics.pendingViewport(count: events.count)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(zh ? "需要你处理" : "Needs your attention")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(events.count)").monospacedDigit().foregroundStyle(NeonPalette.waitingAmber)
                Spacer()
                Button { store.nextPending() } label: {
                    Text((zh ? "下一项  " : "Next  ") + store.settingsStore.nextPendingShortcut.displayLabel)
                }
                Button { store.collapse() } label: {
                    Image(systemName: "chevron.up").frame(width: 24, height: 24)
                }
                .help(zh ? "收起" : "Collapse")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 18)
            .frame(height: NotchMetrics.pendingHeaderHeight)

            TimelineView(.periodic(from: .now, by: 1)) { tick in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(events) { event in
                            if let item = store.workflow(event.workflowID) {
                                PendingRow(store: store, workflow: item, event: event, now: tick.date)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(height: height)
        }
        .buttonStyle(.plain)
        .padding(.top, metrics.topClearance)
        .padding(.bottom, NotchMetrics.pendingBottomInset)
        .environment(\.colorScheme, .dark)
    }
}

private struct PendingRow: View {
    let store: WorkflowStore
    let workflow: WorkflowState
    let event: AttentionEvent
    let now: Date
    @State private var hovering = false
    @State private var visible = false

    var body: some View {
        let lang = store.settingsStore.language
        HStack(spacing: 10) {
            Button { store.showDetail(workflow.id) } label: {
                HStack(spacing: 12) {
                    RequestIcon(workflow: workflow)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(workflow.tabDisplayTitle)
                                .font(.system(size: 13, weight: .semibold))
                            Text(event.label(lang))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(NeonPalette.waitingAmber)
                                .fixedSize()
                        }
                        Text(event.summary(workflow, showDetails: true, language: lang))
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(DurationFormatter.compact(max(0, now.timeIntervalSince(event.since))))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .frame(height: 60)
                .contentShape(Rectangle())
            }
            .help(lang == .zhHans ? "任务详情" : "Task details")
            Button { store.visit(event) } label: {
                Image(systemName: store.canFocusTerminalTab(for: workflow) ? "arrow.up.forward" : "chevron.right")
                    .frame(width: 28, height: 36).contentShape(Rectangle())
            }
            .help(store.destinationLabel(for: workflow))
            .accessibilityLabel(store.destinationLabel(for: workflow))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(hovering ? 0.08 : 0)))
        .frame(height: NotchMetrics.pendingRowHeight)
        .onHover { hovering = $0 }
        .onGeometryChange(for: Bool.self) { proxy in
            guard let viewport = proxy.bounds(of: .scrollView) else { return false }
            return viewport.intersection(CGRect(origin: .zero, size: proxy.size)).height >= 44
        } action: { visible = $0 }
        .task(id: visible) {
            guard visible, !event.seen else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            if store.showingQueue { store.attention.viewed(event.id) }
        }
    }
}
