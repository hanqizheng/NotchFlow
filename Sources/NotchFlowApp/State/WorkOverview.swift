import Foundation
import NotchFlowCore

/// A session keeps its number as activity, focus and queue order change.
struct SessionNumbers {
    private struct Identity: Equatable {
        let title: String
        let subtitle: String?
        let brand: BrandKind?
        let source: String?

        init(_ item: WorkflowState) {
            title = item.title
            subtitle = item.subtitle
            brand = item.brand
            source = item.sourceName
        }
    }
    private var inputs: [String: Identity] = [:]
    private var names: [String: String] = [:]
    private var entries: [String: (key: String, number: Int)] = [:]
    private var mode: IslandPrivacy?
    private var locale: AppLanguage?

    func name(_ id: String) -> String? { names[id] }

    // Activity details, log output and selection cannot change a session label.
    func matches(_ items: [WorkflowState], privacy: IslandPrivacy, language: AppLanguage) -> Bool {
        mode == privacy && locale == language && inputs.count == items.count &&
            items.allSatisfy { inputs[$0.id] == Identity($0) }
    }

    mutating func update(_ items: [WorkflowState], privacy: IslandPrivacy, language: AppLanguage = .en) {
        mode = privacy
        locale = language
        inputs = Dictionary(uniqueKeysWithValues: items.map { ($0.id, Identity($0)) })
        names = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.glanceIdentity(privacy, language: language)) })
        let keys = Dictionary(uniqueKeysWithValues: items.map { item in
            let name = names[item.id] ?? ""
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

        var stepIndex: Int? {
            guard !item.isActivityMode, !item.steps.isEmpty, !item.status.isTerminal else { return nil }
            return item.steps.firstIndex { $0.status == .waitingForInput }
                ?? item.steps.firstIndex { $0.status == .running }
                ?? item.steps.firstIndex { $0.status == .pending }
        }

        var stepPosition: String? {
            stepIndex.map { "\($0 + 1)/\(item.steps.count)" }
        }

        /// A weighted percentage is meaningful only when every active step has
        /// reported a measurement. A step's start or title alone is insufficient.
        var measuredFraction: Double? {
            guard !item.isActivityMode, !item.status.isTerminal else { return nil }
            var measured = false
            for step in item.steps where step.status == .running || step.status == .waitingForInput {
                guard step.progress != nil else { return nil }
                measured = true
            }
            return measured ? item.overallProgress : nil
        }

        var progress: Int? {
            measuredFraction.map { Int(($0 * 100).rounded()) }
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

    struct Counts {
        var waiting = 0
        var running = 0
        var failed = 0
        var finished = 0
    }

    let rows: [Row]
    let sections: [Section]
    let compact: [Row]
    var first: Row? { rows.first }

    // Muting or snoozing changes alert priority, not the task's actual status.
    var counts: Counts {
        rows.reduce(into: Counts()) { counts, row in
            switch row.item.status {
            case .waitingForInput: counts.waiting += 1
            case .running: counts.running += 1
            case .succeeded, .failed, .cancelled:
                counts.finished += 1
                if row.item.status == .failed { counts.failed += 1 }
            }
        }
    }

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
            if left.group == .waiting {
                let lhs = left.event?.id ?? 0, rhs = right.event?.id ?? 0
                if lhs != rhs { return lhs < rhs }
            } else if left.group == .running {
                // New tasks appear first. Tool output must not move an existing
                // row under the pointer while the user is about to click it.
                if left.item.startedAt != right.item.startedAt { return left.item.startedAt > right.item.startedAt }
            } else if left.item.updatedAt != right.item.updatedAt {
                return left.item.updatedAt > right.item.updatedAt
            }
            return left.id < right.id
        }
        if let first = rows.first, first.group != .deferred {
            compact = Array(rows.prefix { $0.group == first.group })
        } else { compact = [] }

        if byProject && privacy != .minimal {
            var keys = [String]()
            var groups = [String: [Row]]()
            for row in rows {
                let key = row.item.projectName ?? (language == .zhHans ? "其他" : "Other")
                if groups[key] == nil { keys.append(key) }
                groups[key, default: []].append(row)
            }
            sections = keys.map { Section(id: $0, rows: groups[$0] ?? []) }
        } else {
            sections = [Section(id: "", rows: rows)]
        }
    }
}
