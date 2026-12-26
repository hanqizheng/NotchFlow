import Darwin
import Foundation

extension HostAppKind {
    internal static let desktopBundles: [HostAppKind: [String]] = {
        let hosts: [HostAppKind] = [.antigravityApp, .antigravityIDE, .deepseekHarness]
        return Dictionary(
            uniqueKeysWithValues: hosts.map { host in
                (host, host.appPaths.compactMap { Bundle(path: $0)?.bundleIdentifier })
            })
    }()

    public static func fromApplicationPath(_ path: String?) -> Self? {
        guard let path else { return nil }
        let app = path.components(separatedBy: "/").first { $0.hasSuffix(".app") }
        guard let app else { return nil }
        return allCases.first { $0.appPaths.contains { $0.hasSuffix("/" + app) } }
    }

    // Cursor and Grok Build can share a bundle ID. Keep focus and jump scoped to the actual app.
    public var focusIdentifiers: [String] {
        self == .cursor || self == .grokBuild ? [groupKey] : bundleIdentifiers
    }

    public static func focusIdentifier(bundle: String?, path: String?) -> String? {
        if let host = fromApplicationPath(path), host == .cursor || host == .grokBuild {
            return host.groupKey
        }
        return bundle
    }

    public static func isApplicationExecutable(_ path: String) -> Bool {
        guard let boundary = path.range(of: ".app/Contents/") else { return false }
        let component = path[boundary.upperBound...]
        return component.hasPrefix("MacOS/") || component.hasPrefix("Frameworks/")
    }

    public static func parentApplication() -> Self? {
        var pid = getppid()
        var bytes = [CChar](repeating: 0, count: 4096)
        for _ in 0..<16 {
            guard pid > 1 else { break }
            guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { break }
            let path = bytes.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            // An embedded CLI can be invoked from a shell outside the app.
            if isApplicationExecutable(path) {
                return fromApplicationPath(path)
            }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { break }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }

    public static func resolve(
        brand: BrandKind, event: [String: Any], context: HookBridgeContext,
        workspace: String?
    ) -> Self? {
        let env = detect(environment: context.environment, workspaceRoot: workspace)
        if brand == .deepseek,
            context.environment["DSH_DESKTOP_NODE_EXECUTABLE"]?.contains("/DeepSeek Harness.app/") == true
        {
            return .deepseekHarness
        }
        if env == .orca || context.parentHost == .orca { return .orca }
        if brand == .antigravity,
            let transcript = (event["transcriptPath"] ?? event["transcript_path"]) as? String
        {
            let prefix = context.homeDir.appendingPathComponent(".gemini").path + "/"
            if transcript.hasPrefix(prefix + "antigravity/brain/") { return .antigravityApp }
            if transcript.hasPrefix(prefix + "antigravity-ide/brain/") { return .antigravityIDE }
            if transcript.hasPrefix(prefix + "antigravity-cli/brain/") {
                return [.antigravityApp, .antigravityIDE].contains(env) ? nil : env
            }
        }
        if context.grokDesktop {
            if let host = context.parentHost, host == .cursor || host == .grokBuild { return host }
            if env == .cursor || env == .grokBuild { return env }
            if grokBuild.isInstalledOnSystem != cursor.isInstalledOnSystem {
                return grokBuild.isInstalledOnSystem ? .grokBuild : .cursor
            }
            return nil
        }
        if context.terminalTTY != nil, env == .chatgpt || env == .deepseekHarness { return nil }
        return context.parentHost ?? env
    }
}
