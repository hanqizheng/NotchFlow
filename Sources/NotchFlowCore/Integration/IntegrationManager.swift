import Foundation

public enum IntegrationTarget: String, CaseIterable, Sendable {
    case iterm2Zsh = "iterm2-zsh"
    case grok = "grok"
    case claude = "claude"
    case pi = "pi"
    case antigravity = "antigravity"
    case codex = "codex"

    public var isNativeHook: Bool {
        switch self {
        case .grok, .claude, .pi, .antigravity, .codex: return true
        case .iterm2Zsh: return false
        }
    }

    public var displayName: String {
        switch self {
        case .iterm2Zsh: return "Zsh Shell Hook (iTerm2 / Terminal / Ghostty / WezTerm / Kitty / Warp)"
        case .grok: return "Grok Build CLI (Native Hook)"
        case .claude: return "Claude Code (Native Hook)"
        case .pi: return "Pi Agent (Native Extension)"
        case .antigravity: return "Antigravity CLI (Native Hook)"
        case .codex: return "Codex CLI (Native Hook)"
        }
    }
}

public struct IntegrationStatusItem: Sendable, Equatable {
    public let target: IntegrationTarget
    /// Whether the host application / CLI was detected on this Mac.
    public let detected: Bool
    /// Whether NotchFlow's hook/integration is currently wired up.
    public let installed: Bool
    public let detail: String
    public let detectedPath: String?
}

public enum IntegrationManager {
    private static let zshMarkerStart = "# >>> NotchFlow iTerm2 Integration >>>"
    private static let zshMarkerEnd = "# <<< NotchFlow iTerm2 Integration <<<"

    public static var homeDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    public static var cliLinkPath: String {
        homeDir.appendingPathComponent(".local/bin/notchflow").path
    }

    public static var zshrcPath: String {
        homeDir.appendingPathComponent(".zshrc").path
    }

    public static var grokHookPath: String {
        homeDir.appendingPathComponent(".grok/hooks/notchflow.json").path
    }

    public static var claudeSettingsPath: String {
        homeDir.appendingPathComponent(".claude/settings.json").path
    }

    public static var piExtensionPath: String {
        homeDir.appendingPathComponent(".pi/agent/extensions/notchflow.ts").path
    }

    public static var antigravityHookPath: String {
        homeDir.appendingPathComponent(".gemini/config/hooks.json").path
    }

    public static var codexHookPath: String {
        homeDir.appendingPathComponent(".codex/hooks.json").path
    }

    public static var hookCommandPath: String {
        cliLinkPath
    }

    public static func statusAll() -> [IntegrationStatusItem] {
        [
            checkITerm2Zsh(),
            checkGrok(),
            checkClaude(),
            checkPi(),
            checkAntigravity(),
            checkCodex()
        ]
    }

    /// Scans the machine for installed native-hook CLIs (Grok Build, Claude Code, Pi)
    /// and connects any detected host that is not yet wired up.
    @discardableResult
    public static func autoConnectDetectedNativeHooks(cliBinaryPath: String) throws -> [IntegrationTarget] {
        try ensureCLISymlink(targetBinaryPath: cliBinaryPath)
        var newlyConnected: [IntegrationTarget] = []
        for item in statusAll() where item.target.isNativeHook && item.detected && !item.installed {
            _ = try install(target: item.target, cliBinaryPath: cliBinaryPath)
            newlyConnected.append(item.target)
        }
        return newlyConnected
    }

    /// Installs all targets whose host environment is detected on this Mac.
    public static func installDetectedAll(cliBinaryPath: String) throws -> [String] {
        try ensureCLISymlink(targetBinaryPath: cliBinaryPath)
        var logs: [String] = []
        for item in statusAll() where item.detected {
            logs.append(try install(target: item.target, cliBinaryPath: cliBinaryPath))
        }
        return logs
    }

    public static func installAll(cliBinaryPath: String) throws -> [String] {
        try installDetectedAll(cliBinaryPath: cliBinaryPath)
    }

    public static func install(target: IntegrationTarget, cliBinaryPath: String) throws -> String {
        try ensureCLISymlink(targetBinaryPath: cliBinaryPath)
        switch target {
        case .iterm2Zsh:
            return try installITerm2Zsh()
        case .grok:
            return try installGrokHook()
        case .claude:
            return try installClaudeHook()
        case .pi:
            return try installPiExtension()
        case .antigravity:
            return try installAntigravityHook()
        case .codex:
            return try installCodexHook()
        }
    }

    public static func uninstall(target: IntegrationTarget) throws -> String {
        switch target {
        case .iterm2Zsh:
            return try uninstallITerm2Zsh()
        case .grok:
            return try uninstallGrokHook()
        case .claude:
            return try uninstallClaudeHook()
        case .pi:
            return try uninstallPiExtension()
        case .antigravity:
            return try uninstallAntigravityHook()
        case .codex:
            return try uninstallCodexHook()
        }
    }

    public static func ensureCLISymlink(targetBinaryPath: String) throws {
        let fm = FileManager.default
        let resolvedBinary = URL(fileURLWithPath: targetBinaryPath).resolvingSymlinksInPath().path
        guard resolvedBinary != cliLinkPath else { return }

        let binDir = URL(fileURLWithPath: cliLinkPath).deletingLastPathComponent()
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: cliLinkPath) || (try? fm.attributesOfItem(atPath: cliLinkPath)) != nil {
            try fm.removeItem(atPath: cliLinkPath)
        }
        try fm.createSymbolicLink(atPath: cliLinkPath, withDestinationPath: resolvedBinary)
    }

    // MARK: - Local Host Auto-Detection Helpers

    private static func findExecutable(names: [String], extraPaths: [String] = []) -> String? {
        let fm = FileManager.default
        let pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        let standardDirs = [
            homeDir.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin"
        ]
        let searchDirs = Array(NSOrderedSet(array: standardDirs + pathDirs)).compactMap { $0 as? String }

        for extra in extraPaths where fm.isExecutableFile(atPath: extra) {
            return extra
        }
        for dir in searchDirs {
            for name in names {
                let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    // MARK: - Multi-Terminal Zsh Layer

    private static func checkITerm2Zsh() -> IntegrationStatusItem {
        let detectedApps = TerminalAppKind.allCases.filter(\.isInstalledOnSystem)
        let detectedPath = detectedApps.first?.appPaths.first(where: { FileManager.default.fileExists(atPath: $0) })
        let text = (try? String(contentsOfFile: zshrcPath, encoding: .utf8)) ?? ""
        let installed = text.contains(zshMarkerStart) || text.contains("notchflow shell-hook")
        return IntegrationStatusItem(
            target: .iterm2Zsh,
            detected: !detectedApps.isEmpty,
            installed: installed,
            detail: installed ? "~/.zshrc (Multi-Terminal)" : "Not installed",
            detectedPath: detectedPath
        )
    }

    private static func installITerm2Zsh() throws -> String {
        let fm = FileManager.default
        var content = (try? String(contentsOfFile: zshrcPath, encoding: .utf8)) ?? ""

        content = stripManagedZshBlock(from: content)
        content = stripLegacyZshSnippet(from: content)

        let saved = SettingsRepository.load()
        let block = """
        \(zshMarkerStart)
        if command -v notchflow >/dev/null 2>&1; then
          eval "$(notchflow shell-hook zsh --threshold \(saved.terminalDurationThresholdSeconds) --agent-threshold \(saved.agentDurationThresholdSeconds))"
        fi
        \(zshMarkerEnd)
        """

        if !content.hasSuffix("\n") && !content.isEmpty {
            content.append("\n")
        }
        content.append("\n\(block)\n")
        try content.write(toFile: zshrcPath, atomically: true, encoding: .utf8)
        if !fm.fileExists(atPath: zshrcPath) {
            throw NSError(domain: "NotchFlow", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to write ~/.zshrc"])
        }
        return "Zsh Shell Hook: installed in ~/.zshrc"
    }

    private static func uninstallITerm2Zsh() throws -> String {
        guard var content = try? String(contentsOfFile: zshrcPath, encoding: .utf8) else {
            return "iTerm2/Zsh: ~/.zshrc not found"
        }
        content = stripManagedZshBlock(from: content)
        content = stripLegacyZshSnippet(from: content)
        try content.write(toFile: zshrcPath, atomically: true, encoding: .utf8)
        return "iTerm2/Zsh: removed from ~/.zshrc"
    }

    private static func stripManagedZshBlock(from text: String) -> String {
        guard let startRange = text.range(of: zshMarkerStart),
              let endRange = text.range(of: zshMarkerEnd, range: startRange.upperBound..<text.endIndex) else {
            return text
        }
        var result = text
        var removalStart = startRange.lowerBound
        if removalStart > result.startIndex {
            let prev = result.index(before: removalStart)
            if result[prev] == "\n" {
                removalStart = prev
            }
        }
        var removalEnd = endRange.upperBound
        if removalEnd < result.endIndex && result[removalEnd] == "\n" {
            removalEnd = result.index(after: removalEnd)
        }
        result.removeSubrange(removalStart..<removalEnd)
        return result
    }

    private static func stripLegacyZshSnippet(from text: String) -> String {
        let legacy = """
        # NotchFlow iTerm2/Zsh automatic workflow tracking
        if command -v notchflow >/dev/null 2>&1; then
          eval "$(notchflow shell-hook zsh --threshold 3)"
        fi
        """
        return text.replacingOccurrences(of: "\n" + legacy + "\n", with: "\n")
            .replacingOccurrences(of: legacy, with: "")
    }

    // MARK: - Grok Build CLI Native Hook

    private static func checkGrok() -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = homeDir.appendingPathComponent(".grok").path
        let exe = findExecutable(names: ["grok", "grok-build"])
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)
        let raw = (try? String(contentsOfFile: grokHookPath, encoding: .utf8)) ?? ""
        let installed = fm.fileExists(atPath: grokHookPath) && raw.contains("\"Notification\"")
        return IntegrationStatusItem(
            target: .grok,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.grok/hooks/notchflow.json" : "Not installed",
            detectedPath: detectedPath
        )
    }

    private static func installGrokHook() throws -> String {
        let fm = FileManager.default
        let hooksDir = URL(fileURLWithPath: grokHookPath).deletingLastPathComponent()
        try fm.createDirectory(at: hooksDir, withIntermediateDirectories: true)

        let legacyPy = hooksDir.appendingPathComponent("notchflow-bridge.py").path
        if fm.fileExists(atPath: legacyPy) {
            try? fm.removeItem(atPath: legacyPy)
        }

        let events = [
            "UserPromptSubmit",
            "PreToolUse",
            "PostToolUse",
            "PostToolUseFailure",
            "Notification",
            "PermissionDenied",
            "Stop",
            "StopFailure",
            "StopCancelled"
        ]
        var hooksDict: [String: Any] = [:]
        for ev in events {
            hooksDict[ev] = [
                [
                    "hooks": [
                        [
                            "type": "command",
                            "command": hookCommandPath,
                            "args": ["hook-bridge", "grok"],
                            "timeout": 2
                        ]
                    ]
                ]
            ]
        }
        let payload: [String: Any] = ["hooks": hooksDict]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: grokHookPath), options: .atomic)
        return "Grok Build: installed ~/.grok/hooks/notchflow.json"
    }

    private static func uninstallGrokHook() throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: grokHookPath) {
            try fm.removeItem(atPath: grokHookPath)
        }
        return "Grok Build: removed ~/.grok/hooks/notchflow.json"
    }

    // MARK: - Claude Code Native Hook

    private static func checkClaude() -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = homeDir.appendingPathComponent(".claude").path
        let exe = findExecutable(names: ["claude", "claude-code"])
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: claudeSettingsPath)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return IntegrationStatusItem(
                target: .claude,
                detected: detectedPath != nil,
                installed: false,
                detail: "Not installed",
                detectedPath: detectedPath
            )
        }
        let serialized = (try? JSONSerialization.data(withJSONObject: hooks))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let hasPermissionHook = hooks["PermissionRequest"] != nil
            && hooks["Notification"] != nil
            && hooks["StopFailure"] != nil
        let installed = serialized.contains("hook-bridge claude") && hasPermissionHook
        return IntegrationStatusItem(
            target: .claude,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.claude/settings.json" : "Not installed",
            detectedPath: detectedPath
        )
    }

    private static func installClaudeHook() throws -> String {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: claudeSettingsPath).deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if let existing = try? Data(contentsOf: URL(fileURLWithPath: claudeSettingsPath)),
           let obj = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
            root = obj
        }

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let cmdString = "\(hookCommandPath) hook-bridge claude"
        let events = [
            "UserPromptSubmit",
            "PreToolUse",
            "PostToolUse",
            "PostToolUseFailure",
            "PermissionRequest",
            "Notification",
            "Stop",
            "StopFailure"
        ]

        for ev in events {
            var groups = (hooks[ev] as? [[String: Any]]) ?? []
            groups.removeAll { group in
                guard let str = (try? JSONSerialization.data(withJSONObject: group))
                    .flatMap({ String(data: $0, encoding: .utf8) }) else {
                    return false
                }
                return str.contains("hook-bridge claude")
            }
            groups.append([
                "hooks": [
                    [
                        "type": "command",
                        "command": cmdString,
                        "timeout": 2
                    ]
                ]
            ])
            hooks[ev] = groups
        }

        root["hooks"] = hooks
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: claudeSettingsPath), options: .atomic)
        return "Claude Code: merged hooks into ~/.claude/settings.json"
    }

    private static func uninstallClaudeHook() throws -> String {
        guard let existing = try? Data(contentsOf: URL(fileURLWithPath: claudeSettingsPath)),
              var root = try? JSONSerialization.jsonObject(with: existing) as? [String: Any],
              var hooks = root["hooks"] as? [String: Any] else {
            return "Claude Code: hook not found"
        }

        for (ev, rawVal) in hooks {
            guard var groups = rawVal as? [[String: Any]] else { continue }
            groups.removeAll { group in
                guard let str = (try? JSONSerialization.data(withJSONObject: group))
                    .flatMap({ String(data: $0, encoding: .utf8) }) else {
                    return false
                }
                return str.contains("hook-bridge claude")
            }
            if groups.isEmpty {
                hooks.removeValue(forKey: ev)
            } else {
                hooks[ev] = groups
            }
        }

        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }

        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: claudeSettingsPath), options: .atomic)
        return "Claude Code: removed hooks from ~/.claude/settings.json"
    }

    // MARK: - Pi Agent Native Extension (~/.pi/agent/extensions/notchflow.ts)

    private static func checkPi() -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = homeDir.appendingPathComponent(".pi/agent").path
        let exe = findExecutable(
            names: ["pi"],
            extraPaths: [homeDir.appendingPathComponent(".pi/agent/bin/pi").path]
        )
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)
        let raw = (try? String(contentsOfFile: piExtensionPath, encoding: .utf8)) ?? ""
        let installed = fm.fileExists(atPath: piExtensionPath)
            && raw.contains("ui_prompt_start")
            && raw.contains("last_assistant_message")
        return IntegrationStatusItem(
            target: .pi,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.pi/agent/extensions/notchflow.ts" : "Not installed",
            detectedPath: detectedPath
        )
    }

    private static func installPiExtension() throws -> String {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: piExtensionPath).deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let extSource = """
        // Auto-generated by NotchFlow — native Pi lifecycle extension.
        // Streams real-time tool calls, interactive UI prompts, error details, and turn summaries over NotchFlow's Unix socket.
        import { spawn } from "node:child_process";
        import path from "node:path";

        const NOTCHFLOW_BIN = "\(hookCommandPath)";
        const SESSION_ID = `pi-${process.pid}`;

        function pushBridge(payload: Record<string, unknown>) {
          try {
            const child = spawn(NOTCHFLOW_BIN, ["hook-bridge", "pi"], {
              stdio: ["pipe", "ignore", "ignore"],
              detached: false,
            });
            child.on("error", () => {});
            child.stdin?.end(JSON.stringify(payload));
          } catch {
            // Silently ignore if NotchFlow is not running
          }
        }

        function extractContentText(content: unknown): string | undefined {
          if (typeof content === "string") {
            const trimmed = content.trim();
            return trimmed || undefined;
          }
          if (Array.isArray(content)) {
            for (const block of content) {
              if (block && typeof block === "object" && (block as any).type === "text") {
                const text = typeof (block as any).text === "string" ? (block as any).text.trim() : "";
                if (text) return text;
              }
            }
          }
          return undefined;
        }

        function extractToolErrorText(result: unknown): string {
          if (typeof result === "string" && result.trim()) {
            return result.trim();
          }
          if (result && typeof result === "object") {
            const obj = result as Record<string, unknown>;
            const fromContent = extractContentText(obj.content);
            if (fromContent) return fromContent;
            for (const key of ["error", "errorMessage", "message"]) {
              if (typeof obj[key] === "string" && (obj[key] as string).trim()) {
                return (obj[key] as string).trim();
              }
            }
          }
          return "tool error";
        }

        export default function (pi: any) {
          let cwd = process.cwd();
          let activeTitle = path.basename(cwd);
          let turnActive = false;
          let lastAssistantText: string | undefined;
          let lastErrorText: string | undefined;
          const toolArgsById = new Map<string, Record<string, unknown>>();

          pi.on("input", async (event: any) => {
            const text = typeof event?.text === "string" ? event.text.trim() : "";
            if (!text || text.startsWith("/")) return;
            cwd = process.cwd();
            activeTitle = text;
            turnActive = true;
            lastAssistantText = undefined;
            lastErrorText = undefined;
            toolArgsById.clear();
            pushBridge({
              hook_event_name: "UserPromptSubmit",
              session_id: SESSION_ID,
              cwd,
              prompt: text,
            });
          });

          pi.on("tool_execution_start", async (event: any) => {
            const toolCallId = typeof event?.toolCallId === "string" ? event.toolCallId : `pi-tool-${Date.now()}`;
            const args = event?.args && typeof event.args === "object" ? event.args : {};
            toolArgsById.set(toolCallId, args);
            pushBridge({
              hook_event_name: "PreToolUse",
              session_id: SESSION_ID,
              cwd,
              tool_use_id: toolCallId,
              tool_name: event?.toolName ?? "tool",
              tool_input: args,
            });
          });

          pi.on("tool_execution_end", async (event: any) => {
            const toolCallId = typeof event?.toolCallId === "string" ? event.toolCallId : `pi-tool-${Date.now()}`;
            const savedArgs = toolArgsById.get(toolCallId) ?? (event?.args && typeof event.args === "object" ? event.args : {});
            toolArgsById.delete(toolCallId);
            if (event?.isError) {
              pushBridge({
                hook_event_name: "PostToolUseFailure",
                session_id: SESSION_ID,
                cwd,
                tool_use_id: toolCallId,
                tool_name: event?.toolName ?? "tool",
                tool_input: savedArgs,
                error: extractToolErrorText(event?.result),
              });
            } else {
              pushBridge({
                hook_event_name: "PostToolUse",
                session_id: SESSION_ID,
                cwd,
                tool_use_id: toolCallId,
                tool_name: event?.toolName ?? "tool",
                tool_input: savedArgs,
                tool_response: { exit_code: 0 },
              });
            }
          });

          pi.on("message_end", async (event: any) => {
            const msg = event?.message;
            if (!msg || msg.role !== "assistant") return;
            const text = extractContentText(msg.content);
            if (text) {
              lastAssistantText = text;
            }
            if (msg.stopReason === "error") {
              const err = typeof msg.errorMessage === "string" && msg.errorMessage.trim()
                ? msg.errorMessage.trim()
                : text;
              if (err) {
                lastErrorText = err;
              }
            } else if (msg.stopReason === "stop") {
              lastErrorText = undefined;
            }
          });

          // Official Pi interactive dialog lifecycle (select / confirm / input / editor / custom).
          // Guaranteed symmetric: ui_prompt_end always fires on answer, cancel, Escape, or timeout.
          pi.on("ui_prompt_start", async (event: any) => {
            pushBridge({
              hook_event_name: "UIPromptStart",
              session_id: SESSION_ID,
              cwd,
              kind: typeof event?.kind === "string" ? event.kind : "custom",
              title: typeof event?.title === "string" ? event.title : undefined,
            });
          });

          pi.on("ui_prompt_end", async (event: any, ctx: any) => {
            const isIdle = typeof ctx?.isIdle === "function" ? Boolean(ctx.isIdle()) : !turnActive;
            pushBridge({
              hook_event_name: "UIPromptEnd",
              session_id: SESSION_ID,
              cwd,
              kind: typeof event?.kind === "string" ? event.kind : "custom",
              title: typeof event?.title === "string" ? event.title : undefined,
              is_idle: isIdle,
            });
          });

          pi.on("agent_settled", async (event: any) => {
            turnActive = false;
            if (event?.aborted) {
              pushBridge({
                hook_event_name: "StopCancelled",
                session_id: SESSION_ID,
                cwd,
                prompt: activeTitle,
                reason: "user_interrupt",
                last_assistant_message: lastAssistantText,
              });
            } else if (lastErrorText) {
              pushBridge({
                hook_event_name: "StopFailure",
                session_id: SESSION_ID,
                cwd,
                prompt: activeTitle,
                error_details: lastErrorText,
                last_assistant_message: lastAssistantText,
              });
            } else {
              pushBridge({
                hook_event_name: "Stop",
                session_id: SESSION_ID,
                cwd,
                prompt: activeTitle,
                last_assistant_message: lastAssistantText,
              });
            }
            lastAssistantText = undefined;
            lastErrorText = undefined;
            toolArgsById.clear();
          });

          pi.on("session_shutdown", async () => {
            if (!turnActive) return;
            turnActive = false;
            pushBridge({
              hook_event_name: "StopCancelled",
              session_id: SESSION_ID,
              cwd,
              reason: "shutdown",
            });
          });
        }
        """

        try extSource.write(toFile: piExtensionPath, atomically: true, encoding: .utf8)
        return "Pi Agent: installed ~/.pi/agent/extensions/notchflow.ts"
    }

    private static func uninstallPiExtension() throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: piExtensionPath) {
            try fm.removeItem(atPath: piExtensionPath)
        }
        return "Pi Agent: removed ~/.pi/agent/extensions/notchflow.ts"
    }

    // MARK: - Antigravity CLI Native Hook (~/.gemini/config/hooks.json)

    private static func checkAntigravity() -> IntegrationStatusItem {
        let fm = FileManager.default
        let cliDir = homeDir.appendingPathComponent(".gemini/antigravity-cli").path
        let appDir = homeDir.appendingPathComponent(".gemini/antigravity").path
        let exe = findExecutable(names: ["agy", "antigravity"])
        let detectedPath = exe
            ?? (fm.fileExists(atPath: cliDir) ? cliDir : nil)
            ?? (fm.fileExists(atPath: appDir) ? appDir : nil)

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: antigravityHookPath)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root["notchflow"] as? [String: Any] else {
            return IntegrationStatusItem(
                target: .antigravity,
                detected: detectedPath != nil,
                installed: false,
                detail: "Not installed",
                detectedPath: detectedPath
            )
        }
        let serialized = (try? JSONSerialization.data(withJSONObject: entry))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let installed = serialized.contains("hook-bridge antigravity")
            && entry["PreInvocation"] != nil
            && entry["PreToolUse"] != nil
            && entry["Stop"] != nil
        return IntegrationStatusItem(
            target: .antigravity,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.gemini/config/hooks.json" : "Not installed",
            detectedPath: detectedPath
        )
    }

    private static func installAntigravityHook() throws -> String {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: antigravityHookPath).deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if let existing = try? Data(contentsOf: URL(fileURLWithPath: antigravityHookPath)),
           let obj = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
            root = obj
        }

        let cmdString = "\(hookCommandPath) hook-bridge antigravity"
        let flatHandler: [[String: Any]] = [
            [
                "type": "command",
                "command": cmdString,
                "timeout": 2
            ]
        ]
        let toolGroup: [[String: Any]] = [
            [
                "matcher": "*",
                "hooks": flatHandler
            ]
        ]
        root["notchflow"] = [
            "enabled": true,
            "SessionStart": flatHandler,
            "PreInvocation": flatHandler,
            "PreToolUse": toolGroup,
            "PostToolUse": toolGroup,
            "Stop": flatHandler
        ]

        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: antigravityHookPath), options: .atomic)
        return "Antigravity CLI: merged hooks into ~/.gemini/config/hooks.json"
    }

    private static func uninstallAntigravityHook() throws -> String {
        let fm = FileManager.default
        guard let existing = try? Data(contentsOf: URL(fileURLWithPath: antigravityHookPath)),
              var root = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] else {
            return "Antigravity CLI: hook not found"
        }
        root.removeValue(forKey: "notchflow")
        if root.isEmpty {
            try? fm.removeItem(atPath: antigravityHookPath)
        } else {
            let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: URL(fileURLWithPath: antigravityHookPath), options: .atomic)
        }
        return "Antigravity CLI: removed hooks from ~/.gemini/config/hooks.json"
    }

    // MARK: - Codex CLI Native Hook (~/.codex/hooks.json)

    private static func checkCodex() -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = homeDir.appendingPathComponent(".codex").path
        let exe = findExecutable(
            names: ["codex", "codex-cli"],
            extraPaths: [
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
            ]
        )
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: codexHookPath)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return IntegrationStatusItem(
                target: .codex,
                detected: detectedPath != nil,
                installed: false,
                detail: "Not installed",
                detectedPath: detectedPath
            )
        }
        let serialized = (try? JSONSerialization.data(withJSONObject: hooks))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let installed = serialized.contains("hook-bridge codex")
            && hooks["UserPromptSubmit"] != nil
            && hooks["PreToolUse"] != nil
            && hooks["PermissionRequest"] != nil
            && hooks["Stop"] != nil
            && hooks["Interrupt"] != nil
        return IntegrationStatusItem(
            target: .codex,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.codex/hooks.json" : "Not installed",
            detectedPath: detectedPath
        )
    }

    private static func installCodexHook() throws -> String {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: codexHookPath).deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if let existing = try? Data(contentsOf: URL(fileURLWithPath: codexHookPath)),
           let obj = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
            root = obj
        }

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let cmdString = "\(hookCommandPath) hook-bridge codex"
        let events = [
            "UserPromptSubmit",
            "PreToolUse",
            "PostToolUse",
            "PermissionRequest",
            "Stop",
            "Interrupt",
            "SessionEnd"
        ]

        for ev in events {
            var groups = (hooks[ev] as? [[String: Any]]) ?? []
            groups.removeAll { group in
                guard let str = (try? JSONSerialization.data(withJSONObject: group))
                    .flatMap({ String(data: $0, encoding: .utf8) }) else {
                    return false
                }
                return str.contains("hook-bridge codex")
            }
            groups.append([
                "hooks": [
                    [
                        "type": "command",
                        "command": cmdString,
                        "timeout": 2
                    ]
                ]
            ])
            hooks[ev] = groups
        }

        root["hooks"] = hooks
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: codexHookPath), options: .atomic)
        return "Codex CLI: merged hooks into ~/.codex/hooks.json"
    }

    private static func uninstallCodexHook() throws -> String {
        let fm = FileManager.default
        guard let existing = try? Data(contentsOf: URL(fileURLWithPath: codexHookPath)),
              var root = try? JSONSerialization.jsonObject(with: existing) as? [String: Any],
              var hooks = root["hooks"] as? [String: Any] else {
            return "Codex CLI: hook not found"
        }

        for (ev, rawVal) in hooks {
            guard var groups = rawVal as? [[String: Any]] else { continue }
            groups.removeAll { group in
                guard let str = (try? JSONSerialization.data(withJSONObject: group))
                    .flatMap({ String(data: $0, encoding: .utf8) }) else {
                    return false
                }
                return str.contains("hook-bridge codex")
            }
            if groups.isEmpty {
                hooks.removeValue(forKey: ev)
            } else {
                hooks[ev] = groups
            }
        }

        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }

        if root.isEmpty {
            try? fm.removeItem(atPath: codexHookPath)
        } else {
            let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: URL(fileURLWithPath: codexHookPath), options: .atomic)
        }
        return "Codex CLI: removed hooks from ~/.codex/hooks.json"
    }
}
