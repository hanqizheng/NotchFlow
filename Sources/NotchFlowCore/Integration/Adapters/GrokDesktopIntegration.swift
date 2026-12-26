import Foundation

/// Agents Window uses a different protocol from the Grok CLI. Never register
/// preToolUse or any hook whose output must make a permission decision.
struct GrokDesktopIntegration: NativeHookInstallable {
    let integrationTarget = IntegrationTarget.grokDesktop
    static let events = ["beforeSubmitPrompt", "postToolUse", "postToolUseFailure", "stop", "sessionEnd"]

    func hookConfigPath(in homeDir: URL) -> String {
        homeDir.appendingPathComponent(".cursor/hooks.json").path
    }

    private func command(_ context: IntegrationInstallContext) -> String {
        let path = context.hookCommandPath
        let safe = path.allSatisfy { $0.isLetter || $0.isNumber || "/._-".contains($0) }
        let exe = safe ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return exe + " hook-bridge grok-desktop"
    }

    private func owns(_ row: [String: Any], context: IntegrationInstallContext) -> Bool {
        if row["command"] as? String == command(context) { return true }
        var entry = row
        entry["type"] = "command"
        return IntegrationManager.isBridge(entry, matchToken: "hook-bridge grok-desktop")
    }

    func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem {
        let path = [HostAppKind.grokBuild, .cursor].flatMap(\.appPaths)
            .first(where: FileManager.default.fileExists(atPath:))
        let root = try? IntegrationFile(hookConfigPath(in: context.homeDir)).json()
        let hooks = root?["hooks"] as? [String: Any]
        let installed =
            root?["version"] as? Int == 1
            && Self.events.allSatisfy { event in
                let rows = (hooks?[event] as? [[String: Any]] ?? []).filter { owns($0, context: context) }
                return rows.count == 1 && rows[0]["command"] as? String == command(context)
                    && rows[0]["matcher"] == nil
            }
        return IntegrationStatusItem(
            target: integrationTarget, detected: path != nil, installed: installed,
            detail: installed ? "~/.cursor/hooks.json" : "Agents Window hook missing or outdated", detectedPath: path)
    }

    func installIntegration(context: IntegrationInstallContext) throws -> String {
        try update(context, install: true)
    }

    func uninstallIntegration(context: IntegrationInstallContext) throws -> String {
        try update(context, install: false)
    }

    private func update(_ context: IntegrationInstallContext, install: Bool) throws -> String {
        let file = try IntegrationFile(hookConfigPath(in: context.homeDir))
        var root = try file.json()
        guard root["version"] == nil || root["version"] as? Int == 1,
            var hooks = (root["hooks"] ?? [:]) as? [String: Any]
        else { throw file.invalidFormat() }
        var changed = false
        for key in Self.events {
            guard var rows = (hooks[key] ?? []) as? [[String: Any]] else { throw file.invalidFormat() }
            let original = rows.count
            rows.removeAll { owns($0, context: context) }
            if install { rows.append(["command": command(context)]) }
            guard install || rows.count != original else { continue }
            changed = true
            if rows.isEmpty { hooks.removeValue(forKey: key) } else { hooks[key] = rows }
        }
        if changed {
            if install { root["version"] = 1 }
            root["hooks"] = hooks
            try file.writeJSON(root)
        }
        return install ? "Agents Window hooks installed" : "Agents Window hooks removed"
    }

    static func normalize(_ raw: [String: Any]) -> HookNormalizationResult {
        guard let id = raw["conversation_id"] as? String, !id.isEmpty,
            (raw["subagent_id"] as? String ?? "").isEmpty,
            (raw["subagent_type"] as? String ?? "").isEmpty,
            (raw["subagentType"] as? String ?? "").isEmpty,
            let name = raw["hook_event_name"] as? String
        else { return .ignored() }
        let generation = raw["generation_id"] as? String
        let event: NormalizedHookEvent
        switch name {
        case "beforeSubmitPrompt":
            event = .turnStarted(prompt: raw["prompt"] as? String, promptId: generation, onlyIfNotStarted: false)
        case "postToolUse", "postToolUseFailure":
            if ["cancelled", "permission_denied"].contains(raw["failure_type"] as? String ?? "")
                || raw["is_interrupt"] as? Bool == true
            {
                event = .turnCancelled(message: nil, promptId: generation)
            } else {
                event = .toolFinished(
                    id: raw["tool_use_id"] as? String, action: raw["tool_name"] as? String ?? "Tool",
                    detail: nil, failed: name == "postToolUseFailure")
            }
        case "stop", "sessionEnd":
            switch (raw["status"] ?? raw["reason"]) as? String {
            case "error": event = .turnFailed(message: nil, promptId: generation)
            case "completed": event = .turnFinished(summary: nil, promptId: generation)
            case "aborted", "window_close", "user_close": event = .turnCancelled(message: nil, promptId: generation)
            default: return .ignored()
            }
        default: return .ignored()
        }
        return HookNormalizationResult(
            sessionId: "desktop-" + id,
            workspaceRoot: (raw["workspace_roots"] as? [String])?.first ?? raw["cwd"] as? String,
            event: event, promptId: generation,
            stdoutText: name == "beforeSubmitPrompt" ? "{\"continue\":true}\n" : "{}\n")
    }
}
