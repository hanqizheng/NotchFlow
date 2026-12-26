import Foundation
import NotchFlowCore

/// A session keeps its number as activity, focus and queue order change.
struct SessionNumbers {
    private var entries: [String: (key: String, number: Int)] = [:]

    mutating func update(_ items: [WorkflowState], privacy: IslandPrivacy) {
        let keys = Dictionary(uniqueKeysWithValues: items.map { item in
            let name = item.glanceIdentity(privacy)
            return (item.id, name.isEmpty ? item.brand?.displayName ?? "" : name)
        })
        entries = entries.filter { keys[$0.key] == $0.value.key }
        var next = [String: Int]()
        for entry in entries.values { next[entry.key] = max(next[entry.key] ?? 0, entry.number) }
        for item in items.sorted(by: { $0.startedAt == $1.startedAt ? $0.id < $1.id : $0.startedAt < $1.startedAt }) {
            guard entries[item.id] == nil, let key = keys[item.id] else { continue }
            next[key, default: 0] += 1
            entries[item.id] = (key, next[key, default: 1])
        }
    }

    func number(_ id: String) -> Int? {
        guard let entry = entries[id], entry.number > 1 else { return nil }
        return entry.number
    }
}

struct WorkOverview {
    struct Row: Identifiable {
        var id: String { item.id }
        let item: WorkflowState
        let event: AttentionEvent?
        let group: GlancePriority
        let pinned: Bool

        var since: Date {
            if item.status.isTerminal { return item.finishedAt ?? event?.since ?? item.updatedAt }
            return event?.since ?? item.startedAt
        }

        var progress: Int? {
            guard !item.isActivityMode, !item.steps.isEmpty, !item.status.isTerminal else { return nil }
            return Int((item.overallProgress * 100).rounded())
        }

        func status(_ language: AppLanguage) -> String {
            if event?.concern == .quiet { return language == .zhHans ? "未更新" : "No updates" }
            if event?.concern == .repeatedFailures { return language == .zhHans ? "连续失败" : "Repeated failures" }
            if item.status == .waitingForInput, let kind = event?.kind ?? item.attentionKind {
                return L10n.attentionCompactBadge(kind, lang: language)
            }
            return event?.label(language) ?? L10n.status(item.status, lang: language)
        }

        func age(at now: Date, language: AppLanguage) -> String {
            let seconds = max(0, Int(now.timeIntervalSince(since)))
            let duration = seconds < 3600 ? "\(seconds / 60)m" : "\(seconds / 3600)h \(seconds / 60 % 60)m"
            if item.status.isTerminal {
                if seconds < 60 { return language == .zhHans ? "刚刚" : "Just now" }
                return duration + (language == .zhHans ? " 前" : " ago")
            }
            if seconds < 60 { return item.status == .waitingForInput ? "\(seconds)s" : "<1m" }
            return duration
        }
    }

    struct Section: Identifiable {
        let id: String
        let rows: [Row]
    }

    let rows: [Row]
    let sections: [Section]
    let compact: [Row]
    var first: Row? { rows.first }
    var contentHeight: CGFloat {
        CGFloat(rows.count) * NotchMetrics.pendingRowHeight + CGFloat(sections.count > 1 ? sections.count * 24 : 0)
    }

    func viewport(_ metrics: NotchMetrics) -> CGFloat {
        min(contentHeight, max(1, metrics.maximumExpandedHeight - metrics.topClearance
                               - NotchMetrics.pendingHeaderHeight - NotchMetrics.pendingBottomInset))
    }

    init(active: [WorkflowState], queue: AttentionQueue, byProject: Bool, language: AppLanguage,
         privacy: IslandPrivacy = .standard, now: Date = Date()) {
        let events = Dictionary(uniqueKeysWithValues: queue.allEvents.map { ($0.workflowID, $0) })
        rows = active.map { item in
            let event = events[item.id]
            let group: GlancePriority
            if let event, !queue.permits(event, at: now) { group = .deferred }
            else if item.status.isTerminal {
                if let event, now.timeIntervalSince(event.since) < AttentionQueue.resultLifetime { group = event.priority }
                else { group = .deferred }
            } else { group = event?.priority ?? (item.status == .waitingForInput ? .waiting : .running) }
            return Row(item: item, event: event, group: group, pinned: queue.pinned.contains(item.id))
        }.sorted { left, right in
            if left.group != right.group { return left.group.rawValue < right.group.rawValue }
            if left.pinned != right.pinned { return left.pinned }
            if left.group == .waiting { return (left.event?.id ?? 0) < (right.event?.id ?? 0) }
            return left.item.updatedAt > right.item.updatedAt
        }
        if let first = rows.first, first.group != .deferred {
            compact = Array(rows.prefix { $0.group == first.group })
        } else { compact = [] }

        if byProject && privacy != .minimal {
            let groups = Dictionary(grouping: rows) { $0.item.projectName ?? (language == .zhHans ? "其他" : "Other") }
            var seen = Set<String>()
            sections = rows.compactMap { row in
                let key = row.item.projectName ?? (language == .zhHans ? "其他" : "Other")
                return seen.insert(key).inserted ? Section(id: key, rows: groups[key] ?? []) : nil
            }
        } else {
            sections = [Section(id: "", rows: rows)]
        }
    }
}
