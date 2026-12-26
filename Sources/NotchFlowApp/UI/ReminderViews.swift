import NotchFlowCore
import SwiftUI

struct WaitingReminder: View {
    let store: WorkflowStore
    let event: AttentionEvent
    let workflow: WorkflowState

    var body: some View {
        let language = store.settingsStore.language
        let count = store.reminders.count
        let row = WorkOverview.Row(item: workflow, event: event, group: .waiting, pinned: false)
        Button {
            if count > 1 { store.openQueue() } else { store.visit(event) }
        } label: {
            HStack(spacing: 9) {
                RequestIcon(workflow: workflow, size: 20)
                GlanceTimeLabel(row: row, language: language, compactCount: count).fixedSize()
                if count == 1 { Text(store.identity(workflow)).lineLimit(1).truncationMode(.middle) }
                Spacer(minLength: 0)
                if count > 1 {
                    GlanceTimeLabel(row: row, language: language)
                    Image(systemName: "chevron.down")
                } else if store.canFocusTerminalTab(for: workflow) {
                    Image(systemName: "arrow.up.forward")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 26)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
    }
}

struct ReturnSummaryView: View {
    let store: WorkflowStore
    let metrics: NotchMetrics

    var body: some View {
        let events = store.recap
        let lang = store.settingsStore.language
        let zh = lang == .zhHans
        let waits = events.filter { !$0.isResult }.count
        let failures = events.filter(\.failed).count
        let done = events.count - waits - failures
        let overview = store.overview
        let live = store.liveRecap
        let height = metrics.recapSize(count: live.count).height
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(zh ? "离开期间" : "While away").font(.system(size: 14, weight: .semibold))
                Spacer()
                if waits > 0 {
                    Text(zh ? "\(waits) 待办" : "\(waits) pending").foregroundStyle(NeonPalette.waitingAmber)
                }
                if failures > 0 {
                    Text(zh ? "\(failures) 失败" : "\(failures) failed").foregroundStyle(.red)
                }
                if done > 0 {
                    Text(zh ? "\(done) 完成" : "\(done) done").foregroundStyle(.green)
                }
                Button { store.attention.closeRecap() } label: {
                    Image(systemName: "xmark").frame(width: 24, height: 24)
                }
                .accessibilityLabel(zh ? "关闭汇总" : "Close summary")
            }
            .frame(height: 36)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(live) { event in
                        if let row = overview.rows.first(where: { $0.event?.id == event.id }) {
                            GlanceRow(store: store, row: row, allowSnooze: false, recap: true).frame(height: 48)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: max(0, height - metrics.topClearance - 52))
        }
        .font(.system(size: 12, weight: .medium))
        .buttonStyle(.plain)
        .padding(.top, metrics.topClearance)
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .environment(\.colorScheme, .dark)
    }

}
