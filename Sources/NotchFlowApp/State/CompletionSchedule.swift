import Foundation
import NotchFlowCore

/// IPC and discovery share one deadline. A held result is reconsidered when
/// its preview, recap or hover ends, without a one-second polling task.
@MainActor
final class CompletionSchedule {
    private struct Result {
        let turn: Date
        let entered: Date
    }
    private var results: [String: Result] = [:]
    private var wake: Date?
    private var timer: Task<Void, Never>?

    func update(items: [WorkflowState], settings: NotchFlowSettings, held: Bool, protected: [AttentionEvent],
                remove: @escaping @MainActor ([String]) -> Void) {
        guard !results.isEmpty || items.contains(where: { $0.status.isTerminal }) else { return }
        let now = Date()
        var current: [String: Result] = [:]
        var deadlines: [String: Date] = [:]
        for item in items where item.status.isTerminal {
            let prior = results[item.id]
            let result = prior.flatMap { $0.turn == item.startedAt ? $0 : nil }
                ?? Result(turn: item.startedAt, entered: now)
            current[item.id] = result
            guard !held, !protected.contains(where: { $0.workflowID == item.id }) else { continue }
            let delay: Double
            if let seconds = item.autoDismissSeconds, seconds > 0 {
                delay = seconds
            } else if !settings.retainCompletedWorkflows {
                delay = max(1, settings.defaultAutoDismissSeconds)
            } else { continue }
            deadlines[item.id] = result.entered.addingTimeInterval(delay)
        }
        results = current
        let next = deadlines.values.min()
        // A task may join or leave a group sharing the same deadline.
        pending = deadlines
        guard wake != next else { return }
        timer?.cancel()
        wake = next
        guard let next else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.wake = nil
            let now = max(next, Date())
            let ready = self.pending.compactMap { $0.value <= now ? $0.key : nil }
            if !ready.isEmpty { remove(ready) }
        }
    }

    private var pending: [String: Date] = [:]
}
