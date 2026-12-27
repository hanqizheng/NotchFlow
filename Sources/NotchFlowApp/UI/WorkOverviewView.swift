import NotchFlowCore
import SwiftUI

struct WorkOverviewView: View {
    let store: WorkflowStore
    let metrics: NotchMetrics
    private var zh: Bool { store.settingsStore.language == .zhHans }

    var body: some View {
        let overview = store.overview
        let counts = overview.counts
        let total = zh ? "\(overview.rows.count) 个任务" : (overview.rows.count == 1 ? "1 task" : "\(overview.rows.count) tasks")
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        if counts.waiting > 0 {
                            Text(zh ? "\(counts.waiting) 待处理" : "\(counts.waiting) pending")
                                .foregroundStyle(NeonPalette.waitingAmber)
                        }
                        if counts.failed > 0 {
                            Text(zh ? "\(counts.failed) 失败" : "\(counts.failed) failed")
                                .foregroundStyle(NeonPalette.failedCoral)
                        }
                        if counts.running > 0 {
                            Text(zh ? "\(counts.running) 运行中" : "\(counts.running) running")
                                .foregroundStyle(NeonPalette.runningCyan)
                        }
                        if counts.waiting + counts.failed + counts.running == 0 { Text(total) }
                    }.fixedSize()
                    Text(total)
                }
                Spacer(minLength: 0)
                if counts.finished > 0 {
                    Button { store.dismissCompleted() } label: {
                        Text(zh ? "清除已结束" : "Clear finished")
                            .font(.system(size: 12, weight: .medium))
                            .frame(minHeight: 28).contentShape(Rectangle())
                    }
                    .accessibilityLabel(zh ? "清除 \(counts.finished) 个已结束任务" :
                        (counts.finished == 1 ? "Clear 1 finished task" : "Clear \(counts.finished) finished tasks"))
                    .accessibilityHint(zh ? "保留待处理和运行中的任务" : "Keeps pending and running tasks")
                    .fixedSize()
                }
                if store.privacy != .minimal && overview.rows.count > 1 {
                    Button { store.groupByProject.toggle() } label: {
                        Image(systemName: store.groupByProject ? "list.bullet" : "folder")
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .accessibilityLabel(store.groupByProject ? (zh ? "按状态分组" : "Group by status") : (zh ? "按项目分组" : "Group by project"))
                }
                Button { store.collapse() } label: {
                    Image(systemName: "chevron.up").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .accessibilityLabel(zh ? "收起" : "Collapse")
            }
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(height: NotchMetrics.pendingHeaderHeight)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(overview.sections) { section in
                            if overview.sections.count > 1 {
                                Text(section.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    .padding(.leading, 8).frame(height: 24)
                            }
                            ForEach(section.rows) { row in
                                GlanceRow(store: store, row: row).frame(height: NotchMetrics.pendingRowHeight)
                                    .id(row.id)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .id(store.groupByProject)
                .onChange(of: store.focusedRowID, initial: true) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .top) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: overview.viewport(metrics))
        }
        .buttonStyle(.plain)
        .padding(.top, metrics.topClearance)
        .padding(.bottom, NotchMetrics.pendingBottomInset)
        .environment(\.colorScheme, .dark)
    }
}
