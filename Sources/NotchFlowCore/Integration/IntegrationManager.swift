import Darwin
import Foundation

public enum IntegrationTarget: String, CaseIterable, Sendable {
    case iterm2Zsh = "iterm2-zsh"
    case grok = "grok"
    case grokDesktop = "grok-desktop"
    case deepseek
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
        case .grokDesktop: return "Grok Build / Cursor (Agents Window)"
        case .deepseek: return "DeepSeek Harness (Plugin)"
        case .grok: return "Grok Build CLI (Native Hook)"
        case .claude: return "Claude Code (Native Hook)"
        case .pi: return "Pi Agent (Native Extension)"
        case .antigravity: return "Antigravity CLI / App / IDE (Native Hook)"
        case .codex: return "Codex / ChatGPT Work (Native Hook)"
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
    private var receipts: [HookReceipt] = []

    public func receiptSummary(chinese: Bool) -> String { HookReceipt.summary(receipts, chinese: chinese) }

    fileprivate func withReceipts(_ rows: [HookReceipt]) -> Self {
        var item = self
        item.receipts = rows.filter { $0.target == target }
        return item
    }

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
        let receipts = HookReceipt.read()
        return IntegrationTarget.allCases.map { target in
            if target == .iterm2Zsh {
                return checkITerm2Zsh()
            }
            if let installer = AgentAdapterRegistry.hookInstaller(for: target) {
                return installer.checkIntegration(context: ctx).withReceipts(receipts)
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
        let context = defaultInstallContext
        var newlyConnected: [IntegrationTarget] = []
        var firstError: Error?
        for item in statusAll() where item.target.isNativeHook && item.detected && !item.installed {
            do {
                if try installNative(item.target, context: context, automatic: true) != nil {
                    newlyConnected.append(item.target)
                }
            } catch {
                // A malformed config in one host must not prevent other hosts from connecting.
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
        return newlyConnected
    }

    /// Setup and upgrades respect manual disconnects, including when run by another process.
    public static func installDetectedAll(cliBinaryPath: String) throws -> [String] {
        try ensureCLISymlink(targetBinaryPath: cliBinaryPath)
        return try statusAll().filter(\.detected).compactMap { item in
            if item.target == .iterm2Zsh { return try installITerm2Zsh() }
            return try installNative(item.target, context: defaultInstallContext, automatic: true)
        }
    }

    public static func installAll(cliBinaryPath: String) throws -> [String] {
        try statusAll().filter(\.detected).map { try install(target: $0.target, cliBinaryPath: cliBinaryPath) }
    }

    public static func install(target: IntegrationTarget, cliBinaryPath: String) throws -> String {
        try ensureCLISymlink(targetBinaryPath: cliBinaryPath)
        if target == .iterm2Zsh { return try installITerm2Zsh() }
        guard let result = try installNative(target, context: defaultInstallContext, automatic: false) else {
            throw CocoaError(.featureUnsupported)
        }
        return result
    }

    private static func disconnectMarker(_ target: IntegrationTarget, in home: URL) throws -> IntegrationFile {
        try IntegrationFile(home.appendingPathComponent("Library/Application Support/NotchFlow/disabled-hooks")
            .appendingPathComponent(target.rawValue).path)
    }

    static func installNative(
        _ target: IntegrationTarget, context: IntegrationInstallContext, automatic: Bool
    ) throws -> String? {
        let marker = try disconnectMarker(target, in: context.homeDir)
        if automatic, try marker.text() != nil { return nil }
        guard let installer = AgentAdapterRegistry.hookInstaller(for: target) else {
            throw CocoaError(.featureUnsupported)
        }
        let result = try installer.installIntegration(context: context)
        if !automatic { try marker.delete() }
        return result
    }

    public static func uninstall(target: IntegrationTarget) throws -> String {
        if target == .iterm2Zsh { return try uninstallITerm2Zsh() }
        return try disconnectNative(target, context: defaultInstallContext)
    }

    static func disconnectNative(_ target: IntegrationTarget, context: IntegrationInstallContext) throws -> String {
        guard let installer = AgentAdapterRegistry.hookInstaller(for: target) else {
            throw CocoaError(.featureUnsupported)
        }
        let marker = try disconnectMarker(target, in: context.homeDir)
        let result = try installer.uninstallIntegration(context: context)
        try marker.write(Data("disabled\n".utf8))
        return result
    }

    public static func ensureCLISymlink(targetBinaryPath: String) throws {
        try ensureCLISymlink(targetBinaryPath: targetBinaryPath, linkPath: cliLinkPath)
    }

    static func ensureCLISymlink(targetBinaryPath: String, linkPath: String) throws {
        let fm = FileManager.default
        let target = URL(fileURLWithPath: targetBinaryPath).resolvingSymlinksInPath().path
        let link = URL(fileURLWithPath: linkPath)
        guard fm.isExecutableFile(atPath: target),
              try URL(fileURLWithPath: target).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: target])
        }
        if target == link.path { return }
        let directory = link.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var info = stat()
        guard lstat(linkPath, &info) == 0 else {
            guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: target)
            return
        }
        let conflict = CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: linkPath])
        guard info.st_mode & S_IFMT == S_IFLNK else { throw conflict }
        if link.resolvingSymlinksInPath().path == target { return }
        let old = try fm.destinationOfSymbolicLink(atPath: linkPath)
        guard old.hasSuffix("/NotchFlow.app/Contents/MacOS/notchflow") else { throw conflict }

        // Stage the replacement beside the link so failed updates leave the old CLI usable.
        let staging = directory.appendingPathComponent(".notchflow-\(UUID().uuidString)").path
        try fm.createSymbolicLink(atPath: staging, withDestinationPath: target)
        defer { unlink(staging) }
        guard try fm.destinationOfSymbolicLink(atPath: linkPath) == old else { throw conflict }
        guard rename(staging, linkPath) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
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

    /// Only an unrestricted command handler in the correct event counts as installed.
    static func hasCommandHooks(
        _ hooks: [String: Any], events: [String], command: String, arguments: [String]? = nil,
        flatEvents: Set<String> = []
    ) -> Bool {
        events.allSatisfy { event in
            guard let groups = hooks[event] as? [[String: Any]] else { return false }
            return groups.contains { group in
                if let matcher = group["matcher"], matcher as? String != "*" { return false }
                let handlers = flatEvents.contains(event) ? [group] : group["hooks"] as? [[String: Any]] ?? []
                return handlers.contains { entry in
                    guard entry["type"] as? String == "command", entry["command"] as? String == command else {
                        return false
                    }
                    if let arguments { return entry["args"] as? [String] == arguments }
                    return entry["args"] == nil
                }
            }
        }
    }

    /// Non-destructively merges NotchFlow command hook entries into a `{"hooks": { <event>: [ ... ] }}` JSON config,
    /// preserving all unrelated user settings and third-party hooks.
    public static func mergeCommandHooks(
        filePath: String,
        events: [String],
        commandString: String,
        matchToken: String,
        timeout: Int = 2,
        arguments: [String]? = nil
    ) throws {
        let file = try IntegrationFile(filePath)
        var root = try file.json()
        guard var hooks = (root["hooks"] ?? [:]) as? [String: Any] else { throw file.invalidFormat() }
        var entry: [String: Any] = ["type": "command", "command": commandString, "timeout": timeout]
        if let arguments { entry["args"] = arguments }
        for event in events {
            guard let groups = (hooks[event] ?? []) as? [[String: Any]] else { throw file.invalidFormat() }
            var kept = removingBridge(from: groups, matchToken: matchToken).groups
            kept.append(["hooks": [entry]])
            hooks[event] = kept
        }
        root["hooks"] = hooks
        try file.writeJSON(root)
    }

    /// Match the command itself, never a matcher, description or a substring in another shell command.
    static func isBridge(_ entry: [String: Any], matchToken: String) -> Bool {
        guard entry["type"] as? String == "command", let command = entry["command"] as? String else { return false }
        let executable: String
        if let args = entry["args"] as? [String] {
            guard args == matchToken.split(separator: " ").map(String.init) else { return false }
            executable = command
        } else {
            let suffix = " " + matchToken
            guard command.hasSuffix(suffix) else { return false }
            executable = String(command.dropLast(suffix.count))
        }
        return executable == "notchflow" || executable == cliLinkPath ||
            (executable.hasPrefix("/") && executable.hasSuffix("/notchflow")
                && !executable.contains { $0.isWhitespace || ";&|$".contains($0) })
    }

    private static func removingBridge(
        from groups: [[String: Any]], matchToken: String
    ) -> (groups: [[String: Any]], changed: Bool) {
        var changed = false
        let remaining = groups.compactMap { group -> [String: Any]? in
            guard let entries = group["hooks"] as? [[String: Any]] else { return group }
            let kept = entries.filter { !isBridge($0, matchToken: matchToken) }
            guard kept.count != entries.count else { return group }
            changed = true
            guard !kept.isEmpty else { return nil }
            var updated = group
            updated["hooks"] = kept
            return updated
        }
        return (remaining, changed)
    }

    @discardableResult
    public static func removeCommandHooks(
        filePath: String,
        matchToken: String,
        deleteFileWhenEmpty: Bool
    ) throws -> Bool {
        let file = try IntegrationFile(filePath)
        var root = try file.json()
        guard var hooks = root["hooks"] as? [String: Any] else { return false }
        var changed = false
        for (event, raw) in hooks {
            guard let groups = raw as? [[String: Any]] else { continue }
            let (kept, removed) = removingBridge(from: groups, matchToken: matchToken)
            guard removed else { continue }
            changed = true
            if kept.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = kept
            }
        }
        guard changed else { return false }
        root["hooks"] = hooks.isEmpty ? nil : hooks
        try file.writeJSON(root, deleteIfEmpty: deleteFileWhenEmpty)
        return true
    }

    // MARK: - Multi-Terminal Zsh Layer

    private static func checkITerm2Zsh() -> IntegrationStatusItem {
        let detectedApps = TerminalAppKind.allCases.filter(\.isInstalledOnSystem)
        let detectedPath = detectedApps.first?.appPaths.first(where: { FileManager.default.fileExists(atPath: $0) })
        let installed = (try? hasZshHook(at: zshrcPath)) == true
        return IntegrationStatusItem(
            target: .iterm2Zsh,
            detected: !detectedApps.isEmpty,
            installed: installed,
            detail: installed ? "~/.zshrc (Multi-Terminal)" : "Not installed",
            detectedPath: detectedPath
        )
    }

    static func hasZshHook(at path: String) throws -> Bool {
        let file = try IntegrationFile(path)
        guard let text = try file.text() else { return false }
        let stripped = try stripManagedZshBlock(from: text, file: file)
        return stripped != text || stripLegacyZshSnippet(from: text) != text
    }

    /// Migrate only the invocation in a verified managed block. Preserve its position and user overrides.
    public static func refreshZshThresholds(at path: String = zshrcPath) throws {
        let file = try IntegrationFile(path)
        guard let text = try file.text() else { return }
        if !text.contains(zshMarkerStart) {
            let migrated = text.replacingOccurrences(of: legacyZshSnippet, with: managedZshBlock)
            if migrated != text { try file.write(Data(migrated.utf8)) }
            return
        }
        guard try stripManagedZshBlock(from: text, file: file) != text else { return }
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: zshMarkerStart) else { return }
        lines[start + 2] = #"  eval "$(notchflow shell-hook zsh)""#
        try file.write(Data(lines.joined(separator: "\n").utf8))
    }

    private static let managedZshBlock = """
        \(zshMarkerStart)
        if command -v notchflow >/dev/null 2>&1; then
          eval "$(notchflow shell-hook zsh)"
        fi
        \(zshMarkerEnd)
        """

    static func installITerm2Zsh(at path: String = zshrcPath) throws -> String {
        let file = try IntegrationFile(path)
        var content = try file.text() ?? ""

        content = try stripManagedZshBlock(from: content, file: file)
        content = stripLegacyZshSnippet(from: content)

        if !content.hasSuffix("\n") && !content.isEmpty {
            content.append("\n")
        }
        content.append("\n\(managedZshBlock)\n")
        try file.write(Data(content.utf8))
        return "Zsh Shell Hook: installed in ~/.zshrc"
    }

    static func uninstallITerm2Zsh(at path: String = zshrcPath) throws -> String {
        let file = try IntegrationFile(path)
        guard var content = try file.text() else {
            return "iTerm2/Zsh: ~/.zshrc not found"
        }
        content = try stripManagedZshBlock(from: content, file: file)
        content = stripLegacyZshSnippet(from: content)
        try file.write(Data(content.utf8))
        return "iTerm2/Zsh: removed from ~/.zshrc"
    }

    private static func stripManagedZshBlock(from text: String, file: IntegrationFile) throws -> String {
        var lines = text.components(separatedBy: "\n")
        let starts = lines.indices.filter { lines[$0] == zshMarkerStart }
        let ends = lines.indices.filter { lines[$0] == zshMarkerEnd }
        guard !starts.isEmpty || !ends.isEmpty else { return text }
        // An unmatched marker or a manually edited block may surround unrelated commands.
        let guards = [
            "if command -v notchflow >/dev/null 2>&1; then",
            #"if [[ "$TERM_PROGRAM" == "iTerm.app" ]] && command -v notchflow >/dev/null 2>&1; then"#
        ]
        let invocation = #"^\s*eval "\$\(notchflow shell-hook zsh( --threshold \d+( --agent-threshold \d+)?)?\)"$"#
        guard starts.count == 1, ends.count == 1, let start = starts.first, let end = ends.first,
              end == start + 4, guards.contains(lines[start + 1]),
              lines[start + 2].range(of: invocation, options: .regularExpression) != nil,
              lines[start + 3] == "fi" else { throw file.invalidFormat() }
        let first = start > 0 && lines[start - 1].isEmpty ? start - 1 : start
        lines.removeSubrange(first...end)
        return lines.joined(separator: "\n")
    }

    private static let legacyZshSnippet = """
        # NotchFlow iTerm2/Zsh automatic workflow tracking
        if command -v notchflow >/dev/null 2>&1; then
          eval "$(notchflow shell-hook zsh --threshold 3)"
        fi
        """

    private static func stripLegacyZshSnippet(from text: String) -> String {
        return text.replacingOccurrences(of: "\n" + legacyZshSnippet + "\n", with: "\n")
            .replacingOccurrences(of: legacyZshSnippet, with: "")
    }
}
