import Foundation

extension WorkflowState {
    public var showsLiveTabDuration: Bool { isActivityMode && status == .running }
    public var isCompactCandidate: Bool { !status.isTerminal || status == .failed }

    /// Returns workflows ordered with urgent/running tasks first while preserving stable
    /// relative order within the same priority tier so mapping by `id` / `terminalTTY` stays untouched.
    public static func prioritizedForDisplay(_ workflows: [WorkflowState]) -> [WorkflowState] {
        workflows.enumerated().sorted { lhs, rhs in
            let lp = lhs.element.status.displaySortPriority
            let rp = rhs.element.status.displaySortPriority
            if lp != rp {
                return lp < rp
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Orders workflows for compact overlapping logo stack:
    /// `waitingForInput` > `failed` > `running` > `succeeded` > `cancelled`.
    /// Within the same priority tier, the currently selected workflow (`preferredId`) rises to the front,
    /// followed by original order.
    public static func prioritizedForCompactStack(
        _ workflows: [WorkflowState],
        preferredId: String? = nil
    ) -> [WorkflowState] {
        workflows.enumerated().sorted { lhs, rhs in
            let lp = lhs.element.status.compactStackPriority
            let rp = rhs.element.status.compactStackPriority
            if lp != rp {
                return lp < rp
            }
            if let preferredId {
                let lPref = lhs.element.id == preferredId
                let rPref = rhs.element.id == preferredId
                if lPref != rPref {
                    return lPref
                }
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Groups workflows by terminal window key with active/urgent windows prioritized first
    /// while keeping stable `1`-based window numbers.
    public static func prioritizedWindowGroups(_ workflows: [WorkflowState]) -> [(key: String, stableNumber: Int, items: [WorkflowState])] {
        var order: [String] = []
        var buckets: [String: [WorkflowState]] = [:]
        for item in workflows {
            let key = item.windowGroupKey
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(item)
        }
        let raw: [(key: String, stableNumber: Int, items: [WorkflowState])] = order.enumerated().compactMap { idx, key in
            guard let rawItems = buckets[key], !rawItems.isEmpty else { return nil }
            return (key: key, stableNumber: idx + 1, items: prioritizedForDisplay(rawItems))
        }
        return raw.enumerated().sorted { lhs, rhs in
            let lp = lhs.element.items.map(\.status.displaySortPriority).min() ?? WorkflowStatus.succeeded.displaySortPriority
            let rp = rhs.element.items.map(\.status.displaySortPriority).min() ?? WorkflowStatus.succeeded.displaySortPriority
            if lp != rp {
                return lp < rp
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Picks the adjacent workflow ID when cycling tabs (`step: -1` for previous, `+1` for next).
    /// Scoped to the active window when `groupByWindow` has >=2 windows.
    public static func adjacentTabWorkflowId(
        in workflows: [WorkflowState],
        currentId: String?,
        multiWindowPolicy: MultiWindowPolicy,
        step: Int = 1
    ) -> String? {
        guard workflows.count > 1 else { return nil }
        let groups = prioritizedWindowGroups(workflows)
        let isTwoLevel = multiWindowPolicy == .groupByWindow && groups.count > 1

        let scoped: [WorkflowState]
        if isTwoLevel {
            let currentKey = workflows.first(where: { $0.id == currentId })?.windowGroupKey ?? "other"
            scoped = groups.first(where: { $0.key == currentKey })?.items ?? prioritizedForDisplay(workflows)
        } else {
            scoped = prioritizedForDisplay(workflows)
        }

        guard scoped.count > 1 else { return nil }
        let delta = step < 0 ? -1 : 1
        if let currentId, let idx = scoped.firstIndex(where: { $0.id == currentId }) {
            let targetIndex = (idx + delta + scoped.count) % scoped.count
            return scoped[targetIndex].id
        }
        return delta < 0 ? scoped.last?.id : scoped.first?.id
    }

    /// Picks the representative workflow ID of the adjacent terminal window group (`step: -1` for previous, `+1` for next).
    public static func adjacentWindowWorkflowId(
        in workflows: [WorkflowState],
        currentId: String?,
        step: Int = 1
    ) -> String? {
        let groups = prioritizedWindowGroups(workflows)
        guard groups.count > 1 else { return nil }
        let currentKey = workflows.first(where: { $0.id == currentId })?.windowGroupKey ?? "other"
        let delta = step < 0 ? -1 : 1
        let targetIndex: Int
        if let idx = groups.firstIndex(where: { $0.key == currentKey }) {
            targetIndex = (idx + delta + groups.count) % groups.count
        } else {
            targetIndex = delta < 0 ? groups.count - 1 : 0
        }
        let targetGroup = groups[targetIndex]
        return targetGroup.items.first(where: { $0.status.needsUserAttention })?.id
            ?? targetGroup.items.first(where: { !$0.status.isTerminal })?.id
            ?? targetGroup.items.first?.id
    }
}
