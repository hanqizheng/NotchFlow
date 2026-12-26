import NotchFlowCore
import SwiftUI

struct WorkOverviewView: View {
    let store: WorkflowStore
    let metrics: NotchMetrics
    private var zh: Bool { store.settingsStore.language == .zhHans }

    var body: some View {
        let overview = store.overview
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                let waiting = overview.rows.filter { $0.group == .waiting }.count
                let failed = overview.rows.filter { $0.group == .failure }.count
                let running = overview.rows.filter { $0.item.status == .running }.count
                if waiting > 0 {
                    Text(zh ? "\(waiting) 待处理" : "\(waiting) pending").foregroundStyle(NeonPalette.waitingAmber)
                }
                if failed > 0 {
                    Text(zh ? "\(failed) 失败" : "\(failed) failed").foregroundStyle(NeonPalette.failedCoral)
                }
                if running > 0 {
                    Text(zh ? "\(running) 运行中" : "\(running) running").foregroundStyle(NeonPalette.runningCyan)
                }
                if waiting + failed + running == 0 {
                    Text(zh ? "\(overview.rows.count) 个任务" : "\(overview.rows.count) tasks")
                }
                Spacer(minLength: 0)
                if store.privacy != .minimal && overview.rows.count > 1 {
                    Button { store.groupByProject.toggle() } label: {
                        Image(systemName: store.groupByProject ? "list.bullet" : "folder")
                            .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel(store.groupByProject ? (zh ? "按状态分组" : "Group by status") : (zh ? "按项目分组" : "Group by project"))
                }
                Button { store.collapse() } label: {
                    Image(systemName: "chevron.up").frame(width: 24, height: 24)
                }
                .accessibilityLabel(zh ? "收起" : "Collapse")
            }
            .font(.system(size: 13, weight: .semibold))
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
