import NotchFlowCore
import SwiftUI

/// The row itself is the destination. Reminder controls sit outside its hit area.
struct GlanceRow: View {
    let store: WorkflowStore
    let row: WorkOverview.Row
    var prominent = false
    var allowSnooze = true
    var recap = false
    @State private var hovering = false

    private var item: WorkflowState { row.item }
    private var language: AppLanguage { store.settingsStore.language }
    private var zh: Bool { language == .zhHans }

    private func visit() {
        if let event = row.event {
            if recap { store.openRecapEvent(event) } else { store.visit(event) }
        } else if store.canFocusTerminalTab(for: item) {
            store.focusTerminalTab(for: item)
        } else {
            store.select(workflowId: item.id)
        }
    }

    var body: some View {
        let policy = store.attention.queue.policy(for: item.id)
        let name = store.identity(item)
        let summary = store.jumpFailedID == item.id ? store.unavailableLabel(for: item)
            : row.summary(store.privacy, language: language)
        HStack(spacing: 10) {
            Button(action: visit) {
                HStack(spacing: 10) {
                    RequestIcon(workflow: item, size: prominent ? 34 : 23, accent: row.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(row.status(language))
                                .font(.system(size: prominent ? 19 : 13, weight: .semibold))
                                .foregroundStyle(row.accent).fixedSize()
                            if !name.isEmpty {
                                Text(name).font(.system(size: prominent ? 15 : 13, weight: .medium))
                                    .truncationMode(.middle)
                            }
                            if row.pinned { Image(systemName: "pin.fill").font(.caption2) }
                            if policy != .normal {
                                Image(systemName: policy == .muted ? "bell.slash" : "bell.badge").font(.caption)
                            }
                            if let progress = row.progress {
                                Text("\(progress)%").font(.caption.monospacedDigit()).fixedSize()
                            }
                        }
                        if !summary.isEmpty {
                            Text(summary).font(.system(size: prominent ? 14 : 12))
                                .foregroundStyle(store.jumpFailedID == item.id ? NeonPalette.waitingAmber : .white.opacity(0.72))
                        }
                        if row.progress != nil { WorkflowProgress(row: row) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    GlanceTimeLabel(row: row, language: language)
                        .font(.system(size: prominent ? 15 : 12)).fixedSize()
                    if store.canFocusTerminalTab(for: item) {
                        Image(systemName: "arrow.up.forward").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityHint(store.destinationLabel(for: item))
            if allowSnooze, let event = row.event, event.status == .waitingForInput, policy == .normal {
                let snoozed = event.snoozedUntil != nil
                Button { store.attention.snooze(event.id, minutes: snoozed ? nil : 5) } label: {
                    Text(snoozed ? (zh ? "取消延时" : "Unsnooze") : (zh ? "稍后 5 分钟" : "Snooze 5m"))
                        .font(.system(size: 11, weight: .medium)).fixedSize()
                        .frame(minHeight: 28).contentShape(Rectangle())
                }
                .foregroundStyle(NeonPalette.waitingAmber)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(
            store.focusedRowID == item.id ? 0.12 : (hovering ? 0.07 : 0))))
        .onHover { hovering = $0 }
    }
}
