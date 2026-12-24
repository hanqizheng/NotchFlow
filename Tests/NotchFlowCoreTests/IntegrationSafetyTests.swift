import Foundation
import XCTest
@testable import NotchFlowCore

final class IntegrationSafetyTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fm = FileManager.default
    private var context: IntegrationInstallContext {
        IntegrationInstallContext(homeDir: home, hookCommandPath: "/usr/local/bin/notchflow")
    }

    override func setUpWithError() throws {
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: home)
    }

    func testPiExtensionSerializesBridgeProcessesAndDrainsOnShutdown() throws {
        let bridge = home.appendingPathComponent("bridge")
        let output = home.appendingPathComponent("events")
        let script = """
        #!/bin/sh
        payload=$(cat)
        case "$payload" in *UserPromptSubmit*) sleep 0.1 ;; esac
        printf '%s\\n' "$payload" >> "$EVENTS"
        """
        try Data(script.utf8).write(to: bridge)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridge.path)
        let ctx = IntegrationInstallContext(homeDir: home, hookCommandPath: bridge.path)
        let adapter = PiAdapter()
        _ = try adapter.installIntegration(context: ctx)
        XCTAssertTrue(adapter.checkIntegration(context: ctx).installed)
        let harness = """
        if (!process.features.typescript) process.exit(77);
        const { default: install } = await import(process.env.EXTENSION);
        const callbacks = {};
        install({on: (key, fn) => callbacks[key] = fn});
        const ctx = {sessionManager: {getSessionId: () => "example"}};
        await callbacks.input({text: "hello"}, ctx);
        await callbacks.tool_execution_start({toolCallId: "t"}, ctx);
        await callbacks.tool_execution_end({toolCallId: "t"}, ctx);
        await callbacks.session_shutdown({}, ctx);
        process.exit(0);
        """
        let node = Process()
        node.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        node.arguments = ["node", "--input-type=module", "-e", harness]
        node.environment = ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin",
                            "EVENTS": output.path, "EXTENSION": adapter.hookConfigPath(in: home)]
        try node.run()
        node.waitUntilExit()
        if [77, 127].contains(node.terminationStatus) {
            throw XCTSkip("Pi extension execution requires Node with native TypeScript support")
        }
        XCTAssertEqual(node.terminationStatus, 0)
        let events = try String(contentsOf: output, encoding: .utf8).split(separator: "\n").map {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
        XCTAssertEqual(events.compactMap { $0?["hook_event_name"] as? String },
                       ["UserPromptSubmit", "PreToolUse", "PostToolUse", "StopCancelled"])
    }

    func testInvalidConfigurationIsNeverReplaced() throws {
        for adapter: any NativeHookInstallable in [ClaudeAdapter(), CodexAdapter(), AntigravityAdapter(), GrokAdapter()] {
            let url = URL(fileURLWithPath: adapter.hookConfigPath(in: home))
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            for raw in ["{bad", "[]", "null", ""] {
                let bytes = Data(raw.utf8)
                try bytes.write(to: url)
                XCTAssertThrowsError(try adapter.installIntegration(context: context))
                XCTAssertEqual(try Data(contentsOf: url), bytes)
            }
        }
    }

    func testUnexpectedHookShapeAbortsWithoutWriting() throws {
        let file = home.appendingPathComponent("settings.json")
        for raw in [#"{"hooks":"custom"}"#, #"{"hooks":{"Stop":{"user":true}}}"#] {
            try Data(raw.utf8).write(to: file)
            XCTAssertThrowsError(try IntegrationManager.mergeCommandHooks(
                filePath: file.path, events: ["Start", "Stop"], commandString: "notchflow hook-bridge claude",
                matchToken: "hook-bridge claude"
            ))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), raw)
        }
    }

    func testMixedGroupAndUnrelatedMentionsSurviveReinstallAndRemoval() throws {
        let file = home.appendingPathComponent("settings.json")
        let token = "hook-bridge claude"
        let command = "\(context.hookCommandPath) \(token)"
        let userEntries = [
            ["type": "command", "command": "echo hook-bridge claude"],
            ["type": "command", "command": "other", "comment": token]
        ]
        let entries = userEntries + [["type": "command", "command": command]]
        let group: [String: Any] = ["matcher": "Bash", "hooks": entries]
        let original: [String: Any] = ["theme": "dark", "hooks": ["Stop": [group], "Other": []]]
        try JSONSerialization.data(withJSONObject: original).write(to: file)
        for _ in 0..<2 {
            try IntegrationManager.mergeCommandHooks(filePath: file.path, events: ["Stop"], commandString: command, matchToken: token)
        }
        let installed = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let hooks = try XCTUnwrap(installed?["hooks"] as? [String: Any])
        XCTAssertEqual((hooks["Stop"] as? [Any])?.count, 2)
        XCTAssertTrue(try IntegrationManager.removeCommandHooks(filePath: file.path, matchToken: token, deleteFileWhenEmpty: true))
        let expected: NSDictionary = ["theme": "dark", "hooks": ["Stop": [["matcher": "Bash", "hooks": userEntries]], "Other": []]]
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary, expected)
    }

    func testUnownedExtensionAndAntigravityEntryArePreserved() throws {
        for adapter: any NativeHookInstallable in [PiAdapter(), AntigravityAdapter()] {
            let url = URL(fileURLWithPath: adapter.hookConfigPath(in: home))
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let original = Data(#"{"notchflow":{"custom":true}}"#.utf8)
            try original.write(to: url)
            XCTAssertThrowsError(try adapter.installIntegration(context: context))
            _ = try? adapter.uninstallIntegration(context: context)
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testZshrcRejectsInvalidBytesAndPreservesSymlinkAndUserLines() throws {
        let link = home.appendingPathComponent(".zshrc")
        let target = home.appendingPathComponent("dotfile")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try IntegrationManager.installITerm2Zsh(at: link.path))
        let bytes = Data([0xff, 0xfe, 0xab])
        try bytes.write(to: target)
        XCTAssertThrowsError(try IntegrationManager.installITerm2Zsh(at: link.path))
        XCTAssertEqual(try Data(contentsOf: target), bytes)
        let userText = "export USER_SETTING=keep\n"
        try Data(userText.utf8).write(to: target)
        _ = try IntegrationManager.installITerm2Zsh(at: link.path)
        _ = try IntegrationManager.installITerm2Zsh(at: link.path)
        let result = try String(contentsOf: target, encoding: .utf8)
        XCTAssertEqual(result.components(separatedBy: "notchflow shell-hook").count, 2)
        _ = try IntegrationManager.uninstallITerm2Zsh(at: link.path)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), target.path)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), userText)
    }

    func testLegacyZshBlockUpgradeKeepsSurroundingCommandsAndRejectsEdits() throws {
        let path = home.appendingPathComponent(".zshrc").path
        let legacy = """
        export FIRST=1
        # >>> NotchFlow iTerm2 Integration >>>
        if [[ "$TERM_PROGRAM" == "iTerm.app" ]] && command -v notchflow >/dev/null 2>&1; then
          eval "$(notchflow shell-hook zsh --threshold 3 --agent-threshold 1)"
        fi
        # <<< NotchFlow iTerm2 Integration <<<
        export SECOND=2

        """
        try legacy.write(toFile: path, atomically: true, encoding: .utf8)
        _ = try IntegrationManager.installITerm2Zsh(at: path)
        _ = try IntegrationManager.uninstallITerm2Zsh(at: path)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "export FIRST=1\nexport SECOND=2\n")
        let edited = legacy.replacingOccurrences(of: "\nfi\n", with: "\nexport CUSTOM=1\nfi\n")
        try edited.write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try IntegrationManager.installITerm2Zsh(at: path))
        XCTAssertThrowsError(try IntegrationManager.uninstallITerm2Zsh(at: path))
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), edited)
    }

    func testConcurrentConfigEditIsPreserved() throws {
        let url = home.appendingPathComponent("settings.json")
        try Data("{}".utf8).write(to: url)
        let file = try IntegrationFile(url.path)
        let edit = Data(#"{"user":"changed"}"#.utf8)
        try edit.write(to: url, options: .atomic)
        XCTAssertThrowsError(try file.writeJSON(["new": true]))
        XCTAssertThrowsError(try file.delete())
        XCTAssertEqual(try Data(contentsOf: url), edit)
    }

    func testGrokPreservesCustomGroupAndLegacyScript() throws {
        let adapter = GrokAdapter()
        let url = URL(fileURLWithPath: adapter.hookConfigPath(in: home))
        let legacy = url.deletingLastPathComponent().appendingPathComponent("notchflow-bridge.py")
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("custom".utf8).write(to: legacy)
        let seed = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}]}}"#.utf8)
        try seed.write(to: url)
        _ = try adapter.installIntegration(context: context)
        _ = try adapter.installIntegration(context: context)
        _ = try adapter.uninstallIntegration(context: context)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: seed) as? NSDictionary)
        XCTAssertEqual(try Data(contentsOf: legacy), Data("custom".utf8))
    }

    func testCLILinkPreservesFilesDirectoriesAndForeignLinks() throws {
        let path = home.appendingPathComponent("notchflow").path
        func install() throws {
            try IntegrationManager.ensureCLISymlink(targetBinaryPath: "/bin/echo", linkPath: path)
        }
        try "user script".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try install())
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "user script")
        try fm.removeItem(atPath: path)
        try fm.createDirectory(atPath: path, withIntermediateDirectories: false)
        try "keep".write(toFile: path + "/data", atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try install())
        XCTAssertTrue(fm.fileExists(atPath: path + "/data"))
        try fm.removeItem(atPath: path)
        for destination in ["/bin/zsh", "missing"] {
            try fm.createSymbolicLink(atPath: path, withDestinationPath: destination)
            XCTAssertThrowsError(try install())
            XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: path), destination)
            try fm.removeItem(atPath: path)
        }
    }

    func testCLILinkIsIdempotentAndCanRepairOldBundleLink() throws {
        let path = home.appendingPathComponent("notchflow").path
        try fm.createSymbolicLink(atPath: path, withDestinationPath: "/old/NotchFlow.app/Contents/MacOS/notchflow")
        XCTAssertThrowsError(try IntegrationManager.ensureCLISymlink(targetBinaryPath: path + ".missing", linkPath: path))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: path), "/old/NotchFlow.app/Contents/MacOS/notchflow")
        for _ in 0..<2 {
            try IntegrationManager.ensureCLISymlink(targetBinaryPath: "/bin/echo", linkPath: path)
            XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: path), "/bin/echo")
        }
    }
}

extension IntegrationSafetyTests {
    func testManualDisconnectSurvivesSetupUntilExplicitReinstall() throws {
        let manager = IntegrationManager.self
        _ = try manager.installNative(.claude, context: context, automatic: true)
        _ = try manager.disconnectNative(.claude, context: context)
        XCTAssertNil(try manager.installNative(.claude, context: context, automatic: true))
        XCTAssertFalse(ClaudeAdapter().checkIntegration(context: context).installed)
        XCTAssertNotNil(try manager.installNative(.codex, context: context, automatic: true))
        XCTAssertNotNil(try manager.installNative(.claude, context: context, automatic: false))
        XCTAssertTrue(ClaudeAdapter().checkIntegration(context: context).installed)
        _ = try ClaudeAdapter().uninstallIntegration(context: context)
        XCTAssertNotNil(try manager.installNative(.claude, context: context, automatic: true))
    }

    func testDoctorChecksEveryEventAndActualBridgeCommand() throws {
        for target in [IntegrationTarget.claude, .grok, .codex, .antigravity] {
            let adapter = try XCTUnwrap(AgentAdapterRegistry.hookInstaller(for: target))
            _ = try adapter.installIntegration(context: context)
            XCTAssertTrue(adapter.checkIntegration(context: context).installed)
            let config = URL(fileURLWithPath: adapter.hookConfigPath(in: home))
            let data = try Data(contentsOf: config)
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let key = target == .antigravity ? "notchflow" : "hooks"
            let hooks = try XCTUnwrap(root[key] as? [String: Any])
            for event in hooks.keys {
                var partial = hooks
                partial.removeValue(forKey: event)
                root[key] = partial
                try JSONSerialization.data(withJSONObject: root).write(to: config)
                XCTAssertFalse(adapter.checkIntegration(context: context).installed, "\(target) missing \(event)")
            }
            var fake = hooks
            fake["PreToolUse"] = [["hooks": [["type": "command", "command": "echo hook-bridge \(target.rawValue)"]]]]
            root[key] = fake
            try JSONSerialization.data(withJSONObject: root).write(to: config)
            XCTAssertFalse(adapter.checkIntegration(context: context).installed, "\(target)")
        }
    }

    func testDoctorRejectsPiExtensionWithMissingEvent() throws {
        let adapter = PiAdapter()
        _ = try adapter.installIntegration(context: context)
        let file = URL(fileURLWithPath: adapter.hookConfigPath(in: home))
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.replacingOccurrences(of: "pi.on(\"input\"", with: "pi.on(\"other\"")
            .write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(adapter.checkIntegration(context: context).installed)
    }

    func testLegacyThresholdMigrationLeavesUserCommandAlone() throws {
        let file = home.appendingPathComponent(".zshrc")
        let old = """
        # NotchFlow iTerm2/Zsh automatic workflow tracking
        if command -v notchflow >/dev/null 2>&1; then
          eval "$(notchflow shell-hook zsh --threshold 3)"
        fi
        alias custom='notchflow shell-hook zsh --threshold 3'
        """
        try Data(old.utf8).write(to: file)
        try IntegrationManager.refreshZshThresholds(at: file.path)
        XCTAssertTrue(try IntegrationManager.hasZshHook(at: file.path))
        let result = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(result.contains(#"eval "$(notchflow shell-hook zsh)""#))
        XCTAssertTrue(result.hasSuffix("alias custom='notchflow shell-hook zsh --threshold 3'"))
    }

    func testThresholdMigrationKeepsUserOverridesAndDoesNotReinstall() throws {
        let file = home.appendingPathComponent(".zshrc")
        try IntegrationManager.refreshZshThresholds(at: file.path)
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        let old = """
        echo before
        # >>> NotchFlow iTerm2 Integration >>>
        if command -v notchflow >/dev/null 2>&1; then
          eval "$(notchflow shell-hook zsh --threshold 3 --agent-threshold 1)"
        fi
        # <<< NotchFlow iTerm2 Integration <<<
        echo after
        """
        try Data(old.utf8).write(to: file)
        try IntegrationManager.refreshZshThresholds(at: file.path)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8),
                       old.replacingOccurrences(of: " --threshold 3 --agent-threshold 1", with: ""))
        XCTAssertTrue(try IntegrationManager.hasZshHook(at: file.path))
        _ = try IntegrationManager.uninstallITerm2Zsh(at: file.path)
        try IntegrationManager.refreshZshThresholds(at: file.path)
        XCTAssertFalse(try IntegrationManager.hasZshHook(at: file.path))
        try Data("# notchflow shell-hook zsh\n".utf8).write(to: file)
        XCTAssertFalse(try IntegrationManager.hasZshHook(at: file.path))
    }
}
