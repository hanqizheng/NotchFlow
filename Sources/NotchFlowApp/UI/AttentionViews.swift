import NotchFlowCore
import SwiftUI

extension AttentionEvent {
    func label(_ lang: AppLanguage) -> String {
        if concern == .quiet { return lang == .zhHans ? "长时间无新活动" : "No recent activity" }
        if concern == .repeatedFailures { return lang == .zhHans ? "相同操作连续失败" : "Repeated failures" }
        if completed { return lang == .zhHans ? "已完成" : "Completed" }
        if failed { return lang == .zhHans ? "执行失败" : "Failed" }
        switch kind {
        case .permission: return lang == .zhHans ? "需要授权" : "Permission needed"
        case .question: return lang == .zhHans ? "需要回答" : "Question"
        case .confirmation: return lang == .zhHans ? "需要确认" : "Confirm"
        case nil: return lang == .zhHans ? "等待输入" : "Input needed"
        }
    }
}

struct RequestIcon: View {
    let workflow: WorkflowState
    var size: CGFloat = 24
    var accent: Color? = nil

    var body: some View {
        let color = accent ?? NeonPalette.color(for: workflow.status, customAccentHex: workflow.accentColorHex)
        if let brand = workflow.brand {
            BrandIconBadge(brand: brand, status: workflow.status, statusColor: color,
                           size: size, enableNeon: false, showStatusDot: true)
                .accessibilityLabel(brand.displayName)
        } else {
            AnimatedStatusLogo(status: workflow.status, iconName: workflow.icon, neonColor: color,
                               size: size * 0.85, enableNeon: false)
                .frame(width: size, height: size)
        }
    }
}

struct ProminentPeek: View {
    let store: WorkflowStore
    let event: AttentionEvent
    let workflow: WorkflowState
    let metrics: NotchMetrics

    var body: some View {
        AlertRows(store: store, event: event, workflow: workflow, prominent: true)
            .frame(height: metrics.prominentSize.height - metrics.topClearance)
            .padding(.top, metrics.topClearance)
    }
}

struct AttentionPeek: View {
    let store: WorkflowStore
    let event: AttentionEvent
    let workflow: WorkflowState
    let notchHeight: CGFloat

    var body: some View {
        AlertRows(store: store, event: event, workflow: workflow, prominent: false)
            .frame(height: 88)
            .padding(.top, max(40, notchHeight + 4))
    }
}

private struct AlertRows: View {
    let store: WorkflowStore
    let event: AttentionEvent
    let workflow: WorkflowState
    let prominent: Bool

    var body: some View {
        let zh = store.settingsStore.language == .zhHans
        let overview = store.overview
        let batch = store.peek.compactMap { request in overview.rows.first { $0.event?.id == request.id } }
        let lead = batch.first ?? WorkOverview.Row(item: workflow, event: event, group: event.priority, pinned: false)
        HStack(spacing: 2) {
            if prominent && batch.count > 1 {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(batch) { row in
                            GlanceRow(store: store, row: row).frame(height: 62)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: 124)
            } else {
                GlanceRow(store: store, row: lead, prominent: prominent)
                    .frame(height: prominent ? 96 : 62)
            }
            VStack(spacing: 8) {
                Button { store.dismissPeek() } label: {
                    Image(systemName: "xmark").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .accessibilityLabel(zh ? "收起提示" : "Dismiss preview")
                let remaining = batch.count - (prominent ? 2 : 1)
                if remaining > 0 {
                    Button { store.openQueue() } label: {
                        Text(zh ? "另 \(remaining) 项" : "\(remaining) more")
                            .font(.caption.bold()).monospacedDigit().fixedSize()
                            .frame(minWidth: 28, minHeight: 28).contentShape(Rectangle())
                    }
                    .accessibilityLabel(zh ? "另有 \(remaining) 条提示" :
                        (remaining == 1 ? "1 more alert" : "\(remaining) more alerts"))
                    .accessibilityHint(zh ? "打开任务总览" : "Open task overview")
                }
            }
        }
        .padding(.horizontal, 22)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}
