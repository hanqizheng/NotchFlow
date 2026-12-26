import Foundation

public enum ProgressConcern: Equatable, Sendable {
    case quiet
    case repeatedFailures
}

/// Compare meaningful activity, not the time of the last tab discovery pass.
/// No command text or conversation data is retained by the monitor.
struct ProgressWatch: Sendable {
    let fingerprint: Int
    let since: Date
    let deadline: Date
    let repeated: Bool

    init?(_ item: WorkflowState, previous: Self?, now: Date) {
        guard item.status == .running, item.brand?.isAIAgent == true || item.isNativeHook == true else { return nil }
        var hash = Hasher()
        hash.combine(item.startedAt)
        hash.combine(item.currentAction)
        hash.combine(item.currentDetail)
        for entry in item.activityLog {
            hash.combine(entry.id)
            hash.combine(entry.status)
            hash.combine(entry.timestamp)
        }
        for child in item.subagents {
            hash.combine(child.id)
            hash.combine(child.updatedAt)
        }
        for step in item.steps {
            hash.combine(step.id)
            hash.combine(step.status)
            hash.combine(step.progress)
            hash.combine(step.detail)
        }
        let key = hash.finalize()
        if let previous, previous.fingerprint == key {
            self = previous
            return
        }
        fingerprint = key
        since = now
        let action = [item.currentAction, item.currentDetail].compactMap { $0 }.joined(separator: " ").lowercased()
        let longTask = ["build", "test", "compile", "install", "download", "编译", "测试", "下载", "安装"]
            .contains { action.contains($0) }
        deadline = now.addingTimeInterval(longTask ? 900 : 300)

        // Require three distinct, consecutive failures of the same operation in this turn.
        let latest = item.activityLog.sorted { $0.timestamp > $1.timestamp }.prefix(3)
        repeated = Set(latest.map(\.id)).count == 3 && latest.allSatisfy {
            $0.status == .failed && $0.timestamp >= item.startedAt && $0.timestamp <= now &&
            now.timeIntervalSince($0.timestamp) <= 120 && $0.label == latest.first?.label &&
            !$0.label.isEmpty && $0.detail == latest.first?.detail
        }
    }

    func concern(at now: Date) -> ProgressConcern? {
        if repeated { return .repeatedFailures }
        return now >= deadline ? .quiet : nil
    }
}

/// Today's observed wait intervals. Parallel requests contribute independently.
/// Only closed intervals are persisted, as aggregates without task identifiers.
public struct WaitStatistics: Codable, Equatable, Sendable {
    public private(set) var day: Date
    public private(set) var count = 0
    public private(set) var total: TimeInterval = 0
    public private(set) var longest: TimeInterval = 0
    public var average: TimeInterval { count == 0 ? 0 : total / Double(count) }

    public init(now: Date = Date(), calendar: Calendar = .current) {
        day = calendar.startOfDay(for: now)
    }

    public mutating func record(ended: [AttentionEvent], now: Date, calendar: Calendar = .current) {
        if day != calendar.startOfDay(for: now) { self = Self(now: now, calendar: calendar) }
        for event in ended where event.status == .waitingForInput {
            let elapsed = max(0, now.timeIntervalSince(max(day, event.since)))
            count += 1
            total += elapsed
            longest = max(longest, elapsed)
        }
    }

    public func including(_ live: [AttentionEvent], now: Date, calendar: Calendar = .current) -> Self {
        var snapshot = self
        snapshot.record(ended: live, now: now, calendar: calendar)
        return snapshot
    }
}
