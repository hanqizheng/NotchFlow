import Foundation

public enum IntegrationTarget: String, CaseIterable, Sendable {
    case iterm2Zsh = "iterm2-zsh"
    case grok = "grok"
    case claude = "claude"
    case pi = "pi"
    case antigravity = "antigravity"
    case codex = "codex"

    public var isNativeHook: Bool {
        AgentAdapterRegistry.hookInstaller(for: self) != nil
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

    public init(
        target: IntegrationTarget,
        detected: Bool,
        installed: Bool,
        detail: String,
        detectedPath: String?
    ) {
        self.target = target
        self.detected = detected
        self.installed = installed
        self.detail = detail
        self.detectedPath = detectedPath
    }
}

/// Orchestrates CLI symlink management, multi-terminal Zsh shell-hook installation,
/// and native agent hook lifecycle via `AgentAdapterRegistry` (`NativeHookInstallable`).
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
        GrokAdapter().hookConfigPath(in: homeDir)
    }

    public static var claudeSettingsPath: String {
        ClaudeAdapter().hookConfigPath(in: homeDir)
    }

    public static var piExtensionPath: String {
        PiAdapter().hookConfigPath(in: homeDir)
    }

    public static var antigravityHookPath: String {
        AntigravityAdapter().hookConfigPath(in: homeDir)
    }

    public static var codexHookPath: String {
        CodexAdapter().hookConfigPath(in: homeDir)
    }

    public static var hookCommandPath: String {
        cliLinkPath
    }

    private static var defaultInstallContext: IntegrationInstallContext {
        IntegrationInstallContext(homeDir: homeDir, hookCommandPath: hookCommandPath)
    }

    public static func statusAll() -> [IntegrationStatusItem] {
        let ctx = defaultInstallContext
        return IntegrationTarget.allCases.map { target in
            if target == .iterm2Zsh {
                return checkITerm2Zsh()
            }
            if let installer = AgentAdapterRegistry.hookInstaller(for: target) {
                return installer.checkIntegration(context: ctx)
            }
            return IntegrationStatusItem(
                target: target,
                detected: false,
                installed: false,
                detail: "Unsupported target",
                detectedPath: nil
            )
        }
    }

    /// Scans the machine for installed native-hook CLIs and connects any detected host that is not yet wired up.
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
        if target == .iterm2Zsh {
            return try installITerm2Zsh()
        }
        guard let installer = AgentAdapterRegistry.hookInstaller(for: target) else {
            throw NSError(
                domain: "NotchFlow",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "No adapter installer registered for \(target.rawValue)"]
            )
        }
        return try installer.installIntegration(context: defaultInstallContext)
    }

    public static func uninstall(target: IntegrationTarget) throws -> String {
        if target == .iterm2Zsh {
            return try uninstallITerm2Zsh()
        }
        guard let installer = AgentAdapterRegistry.hookInstaller(for: target) else {
            return "\(target.rawValue): no adapter installer registered"
        }
        return try installer.uninstallIntegration(context: defaultInstallContext)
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

    // MARK: - Shared Helpers for NativeHookInstallable Adapters

    public static func findExecutable(
        names: [String],
        extraPaths: [String] = [],
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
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

    /// Non-destructively merges NotchFlow command hook entries into a `{"hooks": { <event>: [ ... ] }}` JSON config,
    /// preserving all unrelated user settings and third-party hooks.
    public static func mergeCommandHooks(
        filePath: String,
        events: [String],
        commandString: String,
        matchToken: String,
        timeout: Int = 2
    ) throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if let existing = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
           let obj = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
            root = obj
        }

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for ev in events {
            var groups = (hooks[ev] as? [[String: Any]]) ?? []
            groups.removeAll { group in
                guard let str = (try? JSONSerialization.data(withJSONObject: group))
                    .flatMap({ String(data: $0, encoding: .utf8) }) else {
                    return false
                }
                return str.contains(matchToken)
            }
            groups.append([
                "hooks": [
                    [
                        "type": "command",
                        "command": commandString,
                        "timeout": timeout
                    ]
                ]
            ])
            hooks[ev] = groups
        }

        root["hooks"] = hooks
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: filePath), options: .atomic)
    }

    /// Non-destructively removes NotchFlow command hook entries matching `matchToken` from a
    /// `{"hooks": { <event>: [ ... ] }}` JSON config, returning `false` if no hooks config existed.
    @discardableResult
    public static func removeCommandHooks(
        filePath: String,
        matchToken: String,
        deleteFileWhenEmpty: Bool
    ) throws -> Bool {
        let fm = FileManager.default
        guard let existing = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
              var root = try? JSONSerialization.jsonObject(with: existing) as? [String: Any],
              var hooks = root["hooks"] as? [String: Any] else {
            return false
        }

        for (ev, rawVal) in hooks {
            guard var groups = rawVal as? [[String: Any]] else { continue }
            groups.removeAll { group in
                guard let str = (try? JSONSerialization.data(withJSONObject: group))
                    .flatMap({ String(data: $0, encoding: .utf8) }) else {
                    return false
                }
                return str.contains(matchToken)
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

        if deleteFileWhenEmpty && root.isEmpty {
            try? fm.removeItem(atPath: filePath)
        } else {
            let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try out.write(to: URL(fileURLWithPath: filePath), options: .atomic)
        }
        return true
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
}
