import Darwin
import Foundation

/// Only an active desktop hook can opt a conversation into step observation.
/// Check the database and WAL timestamps before opening SQLite read-only.
public struct AntigravityDesktopProbe: Sendable {
    public let workflowID: String
    public let host: HostAppKind
    private let conversation: String
    private let directory: URL
    private let startedAt: Date
    private var lastChange: Date?
    private var waiting = false
    private var unavailableReads = 0

    public init?(_ workflow: WorkflowState, home: URL = IntegrationManager.homeDir) {
        let prefix = "antigravity-"
        guard workflow.brand == .antigravity, workflow.isNativeHook == true,
            let host = workflow.hostApp, host == .antigravityApp || host == .antigravityIDE,
            !workflow.status.isTerminal, workflow.id.hasPrefix(prefix)
        else { return nil }
        let id = String(workflow.id.dropFirst(prefix.count))
        guard UUID(uuidString: id) != nil else { return nil }
        self.host = host
        workflowID = workflow.id
        conversation = id
        startedAt = workflow.startedAt
        let folder = host == .antigravityIDE ? "antigravity-ide" : "antigravity"
        directory = home.appendingPathComponent(".gemini/\(folder)/conversations")
    }

    public mutating func change() -> IPCRequest? {
        let path = directory.appendingPathComponent(conversation + ".db").path
        let dates = [path, path + "-wal"].compactMap { file -> Date? in
            var info = stat()
            guard lstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            let time = info.st_mtimespec
            return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
        }
        guard let latest = dates.max(), latest != lastChange, latest >= startedAt.addingTimeInterval(-1) else {
            return nil
        }

        let entry = "antigravity-step"
        switch AntigravityAdapter.observeStep(conversationId: conversation, conversationsDir: directory) {
        case .unavailable:
            // Retry transient contention once. Unknown schemas wait for a fresh write.
            unavailableReads += 1
            if unavailableReads >= 2 {
                lastChange = latest
                unavailableReads = 0
            }
            return nil
        case .running:
            lastChange = latest
            unavailableReads = 0
            guard waiting else { return nil }
            waiting = false
            return .activity(
                workflowId: workflowID, entryId: entry, action: "Antigravity", detail: nil, status: .succeeded)
        case .waiting(let step):
            lastChange = latest
            unavailableReads = 0
            guard !waiting else { return nil }
            waiting = true
            return .activity(
                workflowId: workflowID, entryId: entry, action: step.action ?? "Antigravity",
                detail: step.detail, status: .waitingForInput, attentionKind: step.kind)
        }
    }
}
