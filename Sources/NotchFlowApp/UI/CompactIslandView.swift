import NotchFlowCore
import SwiftUI

/// Seconds matter during the first minute of a decision. All later ticks align
/// with elapsed minutes, without polling the workflow store.
struct GlanceSchedule: TimelineSchedule {
    let since: Date
    let waiting: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> some Sequence<Date> {
        sequence(first: startDate) { date in
            let elapsed = max(0, date.timeIntervalSince(since))
            let interval: Double = waiting && elapsed < 60 ? 1 : 60
            return since.addingTimeInterval((floor(elapsed / interval) + 1) * interval)
        }
    }
}

extension WorkOverview.Row {
    var accent: Color {
        if event?.concern == .repeatedFailures { return NeonPalette.failedCoral }
        if event?.concern == .quiet || item.status == .waitingForInput { return NeonPalette.waitingAmber }
        return NeonPalette.color(for: item.status, customAccentHex: item.accentColorHex)
    }

    func compactText(count: Int, at now: Date, language: AppLanguage) -> String {
        let zh = language == .zhHans
        switch group {
        case .waiting:
            if count > 1 { return zh ? "\(count) 待处理" : "\(count) pending" }
            return status(language) + " " + age(at: now, language: language)
        case .running:
            if count > 1 { return zh ? "\(count) 运行中" : "\(count) running" }
            if let progress { return "\(progress)%" }
            return age(at: now, language: language)
        default: return status(language)
        }
    }
}

struct GlanceTimeLabel: View {
    let row: WorkOverview.Row
    let language: AppLanguage
    var compactCount: Int? = nil

    var body: some View {
        let waiting = row.item.status == .waitingForInput
        TimelineView(GlanceSchedule(since: row.since, waiting: waiting)) { tick in
            let elapsed = waiting ? tick.date.timeIntervalSince(row.since) : 0
            let text = compactCount.map { row.compactText(count: $0, at: tick.date, language: language) }
                ?? row.age(at: tick.date, language: language)
            Text(text)
                .monospacedDigit()
                .fontWeight(elapsed >= 300 ? .heavy : elapsed >= 60 ? .bold : .medium)
                .foregroundStyle(elapsed >= 300 ? Color.orange :
                    (waiting || compactCount != nil ? row.accent : .white.opacity(0.65)))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

struct CompactIslandView: View {
    let rows: [WorkOverview.Row]
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    let language: AppLanguage

    var body: some View {
        if let first = rows.first {
            HStack(spacing: 0) {
                HStack(spacing: -5) {
                    ForEach(Array(rows.prefix(3).enumerated()), id: \.element.id) { index, row in
                        RequestIcon(workflow: row.item, size: 19, accent: row.accent)
                            .zIndex(Double(3 - index))
                    }
                }
                .padding(.leading, 9)
                .frame(width: wingWidth, alignment: .leading)
                Color.clear.frame(width: notchWidth)
                GlanceTimeLabel(row: first, language: language, compactCount: rows.count)
                    .font(.system(size: 12))
                    .padding(.trailing, 8)
                    .frame(width: wingWidth, alignment: .trailing)
            }
        }
    }
}
