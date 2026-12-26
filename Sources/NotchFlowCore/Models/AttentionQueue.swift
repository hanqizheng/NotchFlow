import Foundation

public enum IslandPrivacy: String, Codable, Sendable, CaseIterable {
    case minimal, standard, detailed
}

/// One ordering for alert batches, compact status and the expanded list.
public enum GlancePriority: Int, Sendable {
    case waiting, failure, completion, concern, running, deferred
}

/// Alert policy is independent of tracking. Muting a peek never removes a pending decision.
public struct AttentionPreferences: Codable, Equatable, Sendable {
    public var enabled = true
    public var permissions = true
    public var questions = true
    public var confirmations = true
    public var failures = true
    public var suppressFrontmost = true
    public var prominentWhenUnfocused = true
    public var remindOnce = true
    public var privacy: IslandPrivacy = .standard
    public var showDetails: Bool {
        get { privacy == .detailed }
        set { privacy = newValue ? .detailed : .minimal }
    }

    private enum LegacyKey: CodingKey { case showDetails }
    public var autoReturn = false
    public var progressAlerts = true
    public var completions = true
    public var whileHidden = true
    public var persistent = true
    public var followDisplay = true
    public var sound = false
    public var notifications = false
    public var recap = true

    public init() {}

    // Keep the rest of settings.json usable across additions to the alert policy.
    private enum CodingKeys: String, CodingKey {
        case enabled, permissions, questions, confirmations, failures, suppressFrontmost, remindOnce, privacy
        case prominentWhenUnfocused
        case autoReturn, progressAlerts, completions, whileHidden, persistent, followDisplay, sound, notifications, recap
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        permissions = try c.decodeIfPresent(Bool.self, forKey: .permissions) ?? permissions
        questions = try c.decodeIfPresent(Bool.self, forKey: .questions) ?? questions
        confirmations = try c.decodeIfPresent(Bool.self, forKey: .confirmations) ?? confirmations
        failures = try c.decodeIfPresent(Bool.self, forKey: .failures) ?? failures
        prominentWhenUnfocused = try c.decodeIfPresent(Bool.self, forKey: .prominentWhenUnfocused) ?? prominentWhenUnfocused
        suppressFrontmost = try c.decodeIfPresent(Bool.self, forKey: .suppressFrontmost) ?? suppressFrontmost
        remindOnce = try c.decodeIfPresent(Bool.self, forKey: .remindOnce) ?? remindOnce
        if let mode = try c.decodeIfPresent(IslandPrivacy.self, forKey: .privacy) {
            privacy = mode
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKey.self)
            privacy = try legacy.decodeIfPresent(Bool.self, forKey: .showDetails) == true ? .detailed : .minimal
        }
        autoReturn = try c.decodeIfPresent(Bool.self, forKey: .autoReturn) ?? autoReturn
        progressAlerts = try c.decodeIfPresent(Bool.self, forKey: .progressAlerts) ?? progressAlerts
        completions = try c.decodeIfPresent(Bool.self, forKey: .completions) ?? completions
        whileHidden = try c.decodeIfPresent(Bool.self, forKey: .whileHidden) ?? whileHidden
        persistent = try c.decodeIfPresent(Bool.self, forKey: .persistent) ?? persistent
        followDisplay = try c.decodeIfPresent(Bool.self, forKey: .followDisplay) ?? followDisplay
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? sound
        notifications = try c.decodeIfPresent(Bool.self, forKey: .notifications) ?? notifications
        recap = try c.decodeIfPresent(Bool.self, forKey: .recap) ?? recap
    }

    public func allows(_ event: AttentionEvent) -> Bool {
        guard enabled else { return false }
        if event.concern != nil { return progressAlerts }
        if event.failed { return failures }
        if event.completed { return completions }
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
    public let status: WorkflowStatus
    public let concern: ProgressConcern?
    public fileprivate(set) var snoozedUntil: Date?
    public var failed: Bool { status == .failed }
    public var completed: Bool { status == .succeeded }
    public var isResult: Bool { status.isTerminal }
    public var priority: GlancePriority {
        if status == .waitingForInput { return .waiting }
        if failed { return .failure }
        if completed { return .completion }
        return .concern
    }

    public var wasShown: Bool { firstShown != nil }
    public var escalated: Bool { repeated }
    public fileprivate(set) var seen = false
    fileprivate let requestID: RequestIdentity?
    fileprivate var firstShown: Date?
    fileprivate var repeated = false
    fileprivate var promoted = false

    /// Only decisions and confirmed failures warrant interrupting another app.
    public var warrantsProminence: Bool {
        status == .waitingForInput || failed || concern == .repeatedFailures
    }

    fileprivate func due(_ preferences: AttentionPreferences) -> Date? {
        guard !seen, preferences.allows(self) else { return nil }
        if concern != nil { return firstShown == nil ? since : nil }
        guard let firstShown else { return since.addingTimeInterval(isResult ? 0 : 1) }
        guard !isResult, preferences.remindOnce, !repeated else { return nil }
        return firstShown.addingTimeInterval(60)
    }
}

public enum TaskAlerts: Sendable {
    case normal, resultsOnly, muted
}

/// One live request per parent workflow. The engine remains the only authority on resolution.
/// Only identifiers and times are retained here, never prompts, commands or terminal output.
public struct AttentionQueue: Sendable {
    private var watches: [String: ProgressWatch] = [:]
    public private(set) var nextProgressCheck: Date?
    public private(set) var pinned = Set<String>()
    private var policies: [String: TaskAlerts] = [:]

    public func policy(for id: String) -> TaskAlerts { policies[id] ?? .normal }

    public mutating func setPolicy(_ policy: TaskAlerts, for id: String) {
        policies[id] = policy == .normal ? nil : policy
    }

    public mutating func togglePin(_ id: String) {
        if !pinned.insert(id).inserted { pinned.remove(id) }
    }

    public var nextSnooze: Date? { events.values.compactMap(\.snoozedUntil).min() }

    private mutating func expireSnoozes(at now: Date) {
        for event in events.values {
            if let until = event.snoozedUntil, until <= now {
                events[event.workflowID]?.snoozedUntil = nil
            }
        }
    }

    public func permits(_ event: AttentionEvent, at now: Date) -> Bool {
        if let until = event.snoozedUntil, until > now { return false }
        switch policy(for: event.workflowID) {
        case .normal: return true
        case .muted: return false
        case .resultsOnly: return event.isResult
        }
    }

    public mutating func snooze(_ id: UInt64, until: Date?) {
        guard let event = events.values.first(where: { $0.id == id }), !event.isResult else { return }
        events[event.workflowID]?.snoozedUntil = until
        events[event.workflowID]?.seen = false
        events[event.workflowID]?.firstShown = nil
        events[event.workflowID]?.repeated = false
        events[event.workflowID]?.promoted = false
        visible.removeAll { $0 == id }
        recap.removeAll { $0.id == id }
        if visible.isEmpty { hide() }
    }

    private var sequence: UInt64 = 0
    private var previouslyActive = Set<String>()
    private var events: [String: AttentionEvent] = [:]
    private var visible: [UInt64] = []
    private var prominentIDs = Set<UInt64>()
    public var prominentPeek: Bool {
        guard let lead = visible.first else { return false }
        return prominentIDs.contains(lead)
    }
    public static let prominentDuration: TimeInterval = 12
    public static let resultLifetime: TimeInterval = 15
    private var expires: Date?
    private var batchStart: Date?
    private var held = false
    private var away = false
    private var awayResults: [AttentionEvent] = []
    public private(set) var recap: [AttentionEvent] = []
    private var recapUntil: Date?

    public mutating func beginAbsence() {
        guard !away else { return }
        away = true
        watches.removeAll()
        nextProgressCheck = nil
        awayResults = recap.filter(\.isResult)
        hide()
        dismissRecap()
    }

    public mutating func endAbsence(now: Date, preferences: AttentionPreferences) {
        guard away else { return }
        away = false
        expireSnoozes(at: now)
        defer { awayResults.removeAll() }
        guard preferences.enabled, preferences.recap else { return }
        let waits = pending.filter { permits($0, at: now) && preferences.allows($0) && now.timeIntervalSince($0.since) >= 1 }
        let results = awayResults.filter { permits($0, at: now) && preferences.allows($0) }
        recap = waits + results.filter(\.failed) + results.filter(\.completed)
        guard !recap.isEmpty else { return }
        recapUntil = now.addingTimeInterval(12)
        // The digest replaces individual catch-up banners. Unseen decisions can still escalate.
        for event in recap where events[event.workflowID]?.id == event.id {
            events[event.workflowID]?.firstShown = now
            events[event.workflowID]?.promoted = true
        }
    }

    public mutating func dismissRecap() {
        recap = []
        recapUntil = nil
        held = false
    }

    public init() {}

    public var allEvents: [AttentionEvent] { events.values.sorted { $0.id < $1.id } }

    public var pending: [AttentionEvent] {
        events.values.filter { $0.status == .waitingForInput }.sorted {
            let left = pinned.contains($0.workflowID), right = pinned.contains($1.workflowID)
            return left == right ? $0.id < $1.id : left
        }
    }

    public var peek: [AttentionEvent] {
        guard !visible.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: events.values.map { ($0.id, $0) })
        return visible.compactMap { byID[$0] }
    }

    public func next(after id: UInt64?, now: Date = Date()) -> AttentionEvent? {
        let queue = pending.filter { permits($0, at: now) }
        guard let id, let index = queue.firstIndex(where: { $0.id == id }) else { return queue.first }
        return queue[(index + 1) % queue.count]
    }

    public mutating func reconcile(_ workflows: [WorkflowState], now: Date, monitorProgress: Bool = false) {
        var tracking: [String: ProgressWatch] = [:]
        nextProgressCheck = nil
        var live: [String: AttentionEvent] = [:]
        var active = Set<String>()
        for workflow in workflows {
            if !workflow.status.isTerminal { active.insert(workflow.id) }
            let result = workflow.status == .failed || workflow.status == .succeeded
            let key = workflow.id
            var concern: ProgressConcern?
            if monitorProgress, !away, let watch = ProgressWatch(workflow, previous: watches[key], now: now) {
                tracking[key] = watch
                concern = watch.concern(at: now)
                if concern == nil {
                    nextProgressCheck = min(nextProgressCheck ?? .distantFuture, watch.deadline)
                }
            }
            guard workflow.status == .waitingForInput || result || concern != nil else { continue }
            let kind = result ? nil : workflow.attentionKind
            let request = workflow.status == .waitingForInput ? workflow.waitingRequestID : nil
            if let current = events[key], current.status == workflow.status, current.kind == kind,
               current.requestID == request, current.concern == concern {
                live[key] = current
                continue
            }
            // A completed tab imported on startup is history, not a new failure.
            if result {
                guard previouslyActive.contains(key),
                      workflow.brand?.isAIAgent == true || !workflow.isActivityMode || workflow.isNativeHook == true
                else { continue }
            }
            sequence &+= 1
            let event = AttentionEvent(id: sequence, workflowID: key, since: tracking[key]?.since ?? now,
                                       kind: kind, status: workflow.status, concern: concern, requestID: request)
            live[key] = event
            if away && result {
                awayResults.removeAll { $0.workflowID == key }
                awayResults.append(event)
                if awayResults.count > 100 { awayResults.removeFirst() }
            }
        }
        watches = tracking
        previouslyActive = active
        events = live
        // Keep completed results through auto-dismiss, never through a new turn.
        let ids = Set(workflows.map(\.id))
        pinned.formIntersection(ids)
        let retained = ids.union(awayResults.map(\.workflowID))
        policies = policies.filter { retained.contains($0.key) }
        awayResults.removeAll { ids.contains($0.workflowID) && live[$0.workflowID]?.id != $0.id }
        recap.removeAll { event in
            if event.isResult && !ids.contains(event.workflowID) { return false }
            return live[event.workflowID]?.id != event.id
        }
        if recap.isEmpty { recapUntil = nil }
        if !visible.isEmpty {
            let liveIDs = Set(live.values.map(\.id))
            visible.removeAll { !liveIDs.contains($0) }
        }
        if visible.isEmpty && recap.isEmpty { hide() }
    }

    public mutating func acknowledge(_ id: UInt64) {
        guard let event = events.values.first(where: { $0.id == id }) else { return }
        events[event.workflowID]?.seen = true
        visible.removeAll { $0 == id }
        if visible.isEmpty { hide() }
    }

    public mutating func hide() {
        visible = []
        prominentIDs.removeAll()
        expires = nil
        batchStart = nil
        held = false
    }

    public mutating func hold(_ value: Bool, now: Date) {
        if !recap.isEmpty {
            held = value
            if !value { recapUntil = now.addingTimeInterval(2) }
            return
        }
        guard !visible.isEmpty else { return }
        held = value
        if !value { expires = now.addingTimeInterval(1) }
    }

    /// Advance only on a lifecycle change or the returned deadline. No periodic polling.
    @discardableResult
    public mutating func advance(
        now: Date, preferences: AttentionPreferences, foreground: Set<String> = [],
        background: Set<String> = [], paused: Bool = false
    ) -> Date? {
        expireSnoozes(at: now)
        if paused || away || !preferences.enabled {
            hide()
            dismissRecap()
            return nil
        }
        if !recap.isEmpty {
            let allowed = Set(recap.filter { permits($0, at: now) && preferences.allows($0) && preferences.recap }.map(\.id))
            recap.removeAll { !allowed.contains($0.id) }
            if !recap.isEmpty, let recapUntil, held || now < recapUntil {
                return held ? nil : recapUntil
            }
            dismissRecap()
        }
        let snoozeWake = nextSnooze
        let allowed = events.values.filter {
            permits($0, at: now) && preferences.allows($0) &&
            !(preferences.suppressFrontmost && foreground.contains($0.workflowID))
        }
        // After the input debounce, passive notices must not cover a pending decision.
        // A distinct confirmed failure still gets its own actionable alert.
        let hasDecision = allowed.contains { $0.priority == .waiting && now.timeIntervalSince($0.since) >= 1 }
        let eligible = allowed.filter {
            !$0.seen && (!hasDecision || $0.warrantsProminence) &&
            (!$0.isResult || $0.wasShown || now.timeIntervalSince($0.since) < Self.resultLifetime)
        }
        if !visible.isEmpty {
            let eligibleIDs = Set(eligible.map(\.id))
            visible.removeAll { !eligibleIDs.contains($0) }
        }
        if visible.isEmpty || (!held && (expires ?? .distantPast) <= now) { hide() }
        let strong = Set(eligible.filter {
            preferences.prominentWhenUnfocused && $0.warrantsProminence && background.contains($0.workflowID)
        }.map(\.id))
        let wasStrong = !prominentIDs.isEmpty
        prominentIDs.formIntersection(strong)
        prominentIDs.formIntersection(visible)
        if wasStrong && prominentIDs.isEmpty && !held, let first = peek.first {
            expires = min(expires ?? .distantFuture, now.addingTimeInterval(first.failed ? 3 : 5))
        }
        if held { return nil }

        // A preview seen only in the host can be promoted once on focus loss.
        // Switching back and forth must not restart the animation or the timer.
        let promotions = Set(eligible.filter {
            strong.contains($0.id) && $0.wasShown && !$0.promoted && !$0.escalated &&
                ($0.status == .waitingForInput || now.timeIntervalSince($0.since) < Self.resultLifetime)
        }.map(\.id))
        let candidates = eligible.compactMap { event -> (AttentionEvent, Date)? in
            if promotions.contains(event.id) { return (event, now) }
            guard let due = event.due(preferences) else { return nil }
            return (event, due)
        }
        let ready = candidates.filter { $0.1 <= now }.map(\.0).sorted {
            let left = pinned.contains($0.workflowID), right = pinned.contains($1.workflowID)
            return left == right ? $0.id < $1.id : left
        }
        let urgent = ready.min { $0.priority.rawValue < $1.priority.rawValue }
        if let current = peek.first, let urgent,
           urgent.priority.rawValue < current.priority.rawValue { hide() }
        let promoteVisible = !promotions.isDisjoint(with: visible)
        if visible.isEmpty || promoteVisible || now.timeIntervalSince(batchStart ?? .distantPast) <= 3 {
            let category = peek.first?.priority ?? urgent?.priority
            let batch = ready.filter { $0.priority == category }
            if !batch.isEmpty {
                if visible.isEmpty { batchStart = now }
                for event in batch {
                    if !visible.contains(event.id) { visible.append(event.id) }
                    if strong.contains(event.id) {
                        prominentIDs.insert(event.id)
                        events[event.workflowID]?.promoted = true
                    }
                    events[event.workflowID]?.snoozedUntil = nil
                    if event.firstShown == nil || promotions.contains(event.id) {
                        events[event.workflowID]?.firstShown = now
                    } else {
                        events[event.workflowID]?.repeated = true
                    }
                }
                if let lead = visible.firstIndex(where: { prominentIDs.contains($0) }), lead != 0 {
                    visible.insert(visible.remove(at: lead), at: 0)
                }
                let duration: TimeInterval = prominentPeek ? Self.prominentDuration : (category == .failure ? 3 : 5)
                expires = now.addingTimeInterval(duration)
            }
        }
        return ([expires, snoozeWake].compactMap { $0 } + candidates.map(\.1).filter { $0 > now }).min()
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
