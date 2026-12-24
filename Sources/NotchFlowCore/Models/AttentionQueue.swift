import Foundation

/// Alert policy is independent of tracking. Muting a peek never removes a pending decision.
public struct AttentionPreferences: Codable, Equatable, Sendable {
    public var enabled = true
    public var permissions = true
    public var questions = true
    public var confirmations = true
    public var failures = true
    public var suppressFrontmost = true
    public var remindOnce = true
    public var showDetails = false

    public init() {}

    // Keep the rest of settings.json usable across additions to the alert policy.
    private enum CodingKeys: String, CodingKey {
        case enabled, permissions, questions, confirmations, failures, suppressFrontmost, remindOnce, showDetails
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        permissions = try c.decodeIfPresent(Bool.self, forKey: .permissions) ?? permissions
        questions = try c.decodeIfPresent(Bool.self, forKey: .questions) ?? questions
        confirmations = try c.decodeIfPresent(Bool.self, forKey: .confirmations) ?? confirmations
        failures = try c.decodeIfPresent(Bool.self, forKey: .failures) ?? failures
        suppressFrontmost = try c.decodeIfPresent(Bool.self, forKey: .suppressFrontmost) ?? suppressFrontmost
        remindOnce = try c.decodeIfPresent(Bool.self, forKey: .remindOnce) ?? remindOnce
        showDetails = try c.decodeIfPresent(Bool.self, forKey: .showDetails) ?? showDetails
    }

    public func allows(_ event: AttentionEvent) -> Bool {
        guard enabled else { return false }
        if event.failed { return failures }
        switch event.kind {
        case .permission: return permissions
        case .question: return questions
        case .confirmation, nil: return confirmations
        }
    }
}

public struct AttentionEvent: Identifiable, Sendable, Equatable {
    public let id: UInt64
    public let workflowID: String
    public let since: Date
    public let kind: AttentionKind?
    public let failed: Bool
    public fileprivate(set) var seen = false
    fileprivate let requestID: RequestIdentity?
    fileprivate var firstShown: Date?
    fileprivate var repeated = false

    fileprivate func due(_ preferences: AttentionPreferences) -> Date? {
        guard !seen, preferences.allows(self) else { return nil }
        guard let firstShown else { return since.addingTimeInterval(failed ? 0 : 1) }
        guard !failed, preferences.remindOnce, !repeated else { return nil }
        return firstShown.addingTimeInterval(60)
    }
}

/// One live request per parent workflow. The engine remains the only authority on resolution.
/// Only identifiers and times are retained here, never prompts, commands or terminal output.
public struct AttentionQueue: Sendable {
    private var sequence: UInt64 = 0
    private var previouslyActive = Set<String>()
    private var events: [String: AttentionEvent] = [:]
    private var visible: [UInt64] = []
    private var expires: Date?
    private var batchStart: Date?
    private var held = false

    public init() {}

    public var allEvents: [AttentionEvent] { events.values.sorted { $0.id < $1.id } }

    public var pending: [AttentionEvent] {
        events.values.filter { !$0.failed }.sorted { $0.id < $1.id }
    }

    public var peek: [AttentionEvent] {
        guard !visible.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: events.values.map { ($0.id, $0) })
        return visible.compactMap { byID[$0] }
    }

    public func next(after id: UInt64?) -> AttentionEvent? {
        let queue = pending
        guard let id, let index = queue.firstIndex(where: { $0.id == id }) else { return queue.first }
        return queue[(index + 1) % queue.count]
    }

    public mutating func reconcile(_ workflows: [WorkflowState], now: Date) {
        var live: [String: AttentionEvent] = [:]
        var active = Set<String>()
        for workflow in workflows {
            if !workflow.status.isTerminal { active.insert(workflow.id) }
            let failed = workflow.status == .failed
            guard workflow.status == .waitingForInput || failed else { continue }
            let key = workflow.id
            let kind = failed ? nil : workflow.attentionKind
            let request = failed ? nil : workflow.waitingRequestID
            if let current = events[key], current.failed == failed, current.kind == kind,
               current.requestID == request {
                live[key] = current
                continue
            }
            // A completed tab imported on startup is history, not a new failure.
            if failed {
                guard previouslyActive.contains(key),
                      workflow.brand?.isAIAgent == true || !workflow.isActivityMode || workflow.isNativeHook == true
                else { continue }
            }
            sequence &+= 1
            live[key] = AttentionEvent(id: sequence, workflowID: key, since: now,
                                       kind: kind, failed: failed, requestID: request)
        }
        previouslyActive = active
        events = live
        if !visible.isEmpty {
            let liveIDs = Set(live.values.map(\.id))
            visible.removeAll { !liveIDs.contains($0) }
        }
        if visible.isEmpty { hide() }
    }

    public mutating func acknowledge(_ id: UInt64) {
        guard let event = events.values.first(where: { $0.id == id }) else { return }
        events[event.workflowID]?.seen = true
        visible.removeAll { $0 == id }
        if visible.isEmpty { hide() }
    }

    public mutating func hide() {
        visible = []
        expires = nil
        batchStart = nil
        held = false
    }

    public mutating func hold(_ value: Bool, now: Date) {
        guard !visible.isEmpty else { return }
        held = value
        if !value { expires = now.addingTimeInterval(1) }
    }

    /// Advance only on a lifecycle change or the returned deadline. No periodic polling.
    @discardableResult
    public mutating func advance(
        now: Date, preferences: AttentionPreferences, foreground: Set<String> = [], paused: Bool = false
    ) -> Date? {
        if paused || !preferences.enabled {
            hide()
            return nil
        }
        let eligible = events.values.filter {
            !$0.seen && preferences.allows($0) &&
            !(preferences.suppressFrontmost && foreground.contains($0.workflowID)) &&
            (!$0.failed || now.timeIntervalSince($0.since) < 10)
        }
        if !visible.isEmpty {
            let eligibleIDs = Set(eligible.map(\.id))
            visible.removeAll { !eligibleIDs.contains($0) }
        }
        if visible.isEmpty || (!held && (expires ?? .distantPast) <= now) { hide() }
        if held { return nil }

        let candidates = eligible.compactMap { event -> (AttentionEvent, Date)? in
            guard let due = event.due(preferences) else { return nil }
            return (event, due)
        }
        let ready = candidates.filter { $0.1 <= now }.map(\.0).sorted { $0.id < $1.id }
        let hasWait = ready.contains { !$0.failed }
        if hasWait && peek.first?.failed == true { hide() }
        if visible.isEmpty || now.timeIntervalSince(batchStart ?? .distantPast) <= 3 {
            let showFailures = peek.first?.failed ?? !hasWait
            let batch = ready.filter { $0.failed == showFailures }
            if !batch.isEmpty {
                if visible.isEmpty { batchStart = now }
                for event in batch {
                    visible.append(event.id)
                    if event.firstShown == nil {
                        events[event.workflowID]?.firstShown = now
                    } else {
                        events[event.workflowID]?.repeated = true
                    }
                }
                expires = now.addingTimeInterval(showFailures ? 3 : 5)
            }
        }
        return ([expires].compactMap { $0 } + candidates.map(\.1).filter { $0 > now }).min()
    }
}

fileprivate enum RequestIdentity: Equatable, Sendable {
    case step(String)
    case tool(String)
    case anonymous(Int)
}

extension WorkflowState {
    fileprivate var waitingRequestID: RequestIdentity {
        if let step = steps.first(where: { $0.status == .waitingForInput }) { return .step(step.id) }
        if let entry = activityLog.last(where: { $0.status == .waitingForInput }),
           !entry.id.hasPrefix("act-"), !entry.id.hasPrefix("attn-") {
            return .tool(entry.id)
        }
        // A new anonymous question can replace a previous one without a running event.
        // Use an ephemeral comparison key so repeated reports do not reset the clock.
        var key = Hasher()
        key.combine(currentAction)
        key.combine(currentDetail)
        return .anonymous(key.finalize())
    }
}
