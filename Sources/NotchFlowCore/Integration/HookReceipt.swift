import Foundation

/// Receipt filenames use fixed enum values only. Their modification dates are
/// the last successful IPC deliveries, independent of hook configuration.
public struct HookReceipt: Sendable, Equatable {
    public let target: IntegrationTarget
    public let host: HostAppKind?
    public let date: Date

    public static var directory: URL {
        IntegrationManager.homeDir.appendingPathComponent("Library/Caches/NotchFlow/receipts")
    }

    public static func record(_ target: IntegrationTarget, host: HostAppKind?, in dir: URL = directory) {
        let file = dir.appendingPathComponent(target.rawValue + "." + (host?.rawValue ?? "local"))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data().write(to: file, options: .atomic)
    }

    public static func read(in dir: URL = directory) -> [Self] {
        let urls =
            (try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.compactMap { url in
            let key = url.pathExtension
            let host = HostAppKind(rawValue: key)
            guard host != nil || key == "local",
                let target = IntegrationTarget(rawValue: url.deletingPathExtension().lastPathComponent),
                let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return nil }
            return Self(target: target, host: host, date: date)
        }.sorted { $0.date > $1.date }
    }

    public static func summary(_ rows: [Self], chinese: Bool) -> String {
        guard !rows.isEmpty else { return chinese ? "尚未收到事件" : "No events received" }
        return (chinese ? "最近收到 " : "Last received ")
            + rows.map {
                ($0.host?.displayName ?? (chinese ? "本地" : "Local")) + " "
                    + $0.date.formatted(date: .numeric, time: .shortened)
            }.joined(separator: " · ")
    }
}

extension IntegrationTarget {
    public var capabilities: String {
        switch self {
        case .grokDesktop: return "Agents Window · turns, tool results, cancellation · no permission hooks"
        case .deepseek: return "dsh · turns, approvals, questions · requires profile activation"
        case .codex: return "Codex / ChatGPT Work · local turns, tools, approvals, interruption"
        case .antigravity: return "CLI / App / IDE · turns, tools, local waiting state when available"
        case .iterm2Zsh: return "Shell · command start and exit"
        default: return "Native · turns, tools, prompts"
        }
    }
}
