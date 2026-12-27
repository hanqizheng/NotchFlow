import Foundation
import NotchFlowCore
@testable import NotchFlowApp
import XCTest

final class SettingsRecoveryTests: XCTestCase {
    private func temporarySettings() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("settings.json")
    }

    func testMissingAndUnreadableConfigurationsHaveDifferentDefaults() throws {
        let url = try temporarySettings()
        let missing = SettingsRepository.snapshot(at: url)
        XCTAssertNil(missing.issue)
        XCTAssertNil(missing.revision)
        XCTAssertEqual(missing.settings, NotchFlowSettings())

        for bytes in [Data(), Data("{".utf8), Data([0xff, 0xfe]), Data("[]".utf8)] {
            try bytes.write(to: url)
            let snapshot = SettingsRepository.snapshot(at: url)
            XCTAssertNotNil(snapshot.issue)
            XCTAssertNotNil(snapshot.revision)
            XCTAssertFalse(snapshot.settings.autoConnectNativeHooks)
            XCTAssertFalse(snapshot.settings.terminalTrackingEnabled)
            XCTAssertFalse(snapshot.settings.attention.enabled)
            XCTAssertEqual(snapshot.settings.attention.privacy, .minimal)
            XCTAssertThrowsError(try SettingsRepository.save(NotchFlowSettings(), at: url))
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
    }

    func testMissingOptInOrInvalidDurationCannotReconnectHooks() throws {
        let url = try temporarySettings()
        try Data("{}".utf8).write(to: url)
        XCTAssertFalse(SettingsRepository.snapshot(at: url).settings.autoConnectNativeHooks)
        for raw in [#"{"autoConnectNativeHooks":null}"#,
                    #"{"autoConnectNativeHooks":true,"defaultAutoDismissSeconds":1e100}"#] {
            try Data(raw.utf8).write(to: url)
            let snapshot = SettingsRepository.snapshot(at: url)
            XCTAssertNotNil(snapshot.issue)
            XCTAssertFalse(snapshot.settings.autoConnectNativeHooks)
        }
    }

    @MainActor
    func testIncompatibleFieldsKeepOtherSettingsAndRequireExplicitBackup() async throws {
        let url = try temporarySettings()
        let original = Data("""
        {"language":"en","islandEnabled":false,"autoConnectNativeHooks":true,
         "terminalSyncMode":"future_mode","attention":{"privacy":"future_level","permissions":false},
         "ignoredCommands":["temporary"],"hoverExpandDelayMs":240}
        """.utf8)
        try original.write(to: url)
        let store = SettingsStore(url: url)
        store.integrationWritesAllowed = true
        XCTAssertNotNil(store.configurationIssue)
        XCTAssertTrue(store.canRepairConfiguration)
        XCTAssertFalse(store.autoConnectNativeHooks)
        XCTAssertFalse(store.canModifyIntegrations)
        XCTAssertEqual(store.language, .en)
        XCTAssertFalse(store.islandEnabled)
        XCTAssertEqual(store.hoverExpandDelayMs, 240)
        XCTAssertEqual(store.ignoredCommands, ["temporary"])
        XCTAssertEqual(store.attention.privacy, .minimal)
        XCTAssertFalse(store.attention.permissions)

        store.hoverExpandDelayMs = 220
        store.retrySave()
        XCTAssertEqual(try Data(contentsOf: url), original)
        store.repairConfiguration()
        XCTAssertNil(store.configurationIssue)
        XCTAssertFalse(store.autoConnectNativeHooks)
        XCTAssertTrue(store.canModifyIntegrations)
        XCTAssertEqual(SettingsRepository.snapshot(at: url).settings.hoverExpandDelayMs, 220)
        let backups = try FileManager.default.contentsOfDirectory(
            at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasSuffix(".backup.json") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), original)
    }

    func testRepairRefusesToOverwriteANewerCopy() throws {
        let url = try temporarySettings()
        try Data("{".utf8).write(to: url)
        let revision = try XCTUnwrap(SettingsRepository.snapshot(at: url).revision)
        let newer = Data(#"{"language":"en"}"#.utf8)
        try newer.write(to: url, options: .atomic)
        XCTAssertThrowsError(try SettingsRepository.repair(NotchFlowSettings(), at: url, expected: revision))
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testNormalSavePreservesUnrecognizedValuesAndNestedPreferences() throws {
        let url = try temporarySettings()
        let bytes = Data(#"{"extra":[1,2],"attention":{"unknown":true,"permissions":false}}"#.utf8)
        try bytes.write(to: url)
        var settings = SettingsRepository.snapshot(at: url).settings
        settings.language = .en
        try SettingsRepository.save(settings, at: url)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(root["extra"] as? [Int], [1, 2])
        XCTAssertEqual((root["attention"] as? [String: Any])?["unknown"] as? Bool, true)
        XCTAssertEqual(SettingsRepository.snapshot(at: url).settings, settings)
    }

    @MainActor
    func testSaveFailureHoldsEditsUntilRetryAndBlocksHooks() async throws {
        var shouldFail = true
        var writes: [NotchFlowSettings] = []
        let store = SettingsStore(settings: NotchFlowSettings()) { settings in
            if shouldFail { throw CocoaError(.fileWriteNoPermission) }
            writes.append(settings)
        }
        store.integrationWritesAllowed = true
        var count = 0
        store.onRetentionChanged = { count += 1 }
        store.retainCompletedWorkflows = false
        XCTAssertFalse(store.retainCompletedWorkflows)
        XCTAssertTrue(store.canRetrySave)
        XCTAssertFalse(store.canModifyIntegrations)
        XCTAssertFalse(store.autoConnectNativeHooks)
        XCTAssertTrue(writes.isEmpty)
        shouldFail = false
        store.retrySave()
        XCTAssertEqual(writes, [store.settings])
        XCTAssertEqual(count, 1)
        XCTAssertNil(store.configurationIssue)
        XCTAssertTrue(store.canModifyIntegrations)
        store.integrationWritesAllowed = false
        XCTAssertFalse(store.canModifyIntegrations)
    }

    @MainActor
    func testPassiveReloadNotifiesOnceAndProtectsLastKnownGoodValues() async throws {
        let url = try temporarySettings()
        try SettingsRepository.save(NotchFlowSettings(), at: url)
        let store = SettingsStore(url: url)
        store.integrationWritesAllowed = true
        var retention = 0
        var sync = 0
        store.onRetentionChanged = { retention += 1 }
        store.onTerminalSyncSettingsChanged = { sync += 1 }
        var changed = store.settings
        changed.terminalSyncMode = .agentsOnly
        changed.retainCompletedWorkflows = false
        changed.defaultAutoDismissSeconds = 10
        try SettingsRepository.save(changed, at: url)
        let externalRevision = SettingsRepository.revision(at: url)
        store.reloadIfChanged()
        store.reloadIfChanged()
        XCTAssertEqual(store.settings, changed)
        XCTAssertEqual(retention, 1)
        XCTAssertEqual(sync, 1)
        XCTAssertEqual(SettingsRepository.revision(at: url), externalRevision)

        try Data("{".utf8).write(to: url, options: .atomic)
        store.reloadIfChanged()
        XCTAssertFalse(store.canModifyIntegrations)
        XCTAssertFalse(store.autoConnectNativeHooks)
        XCTAssertEqual(store.settings, changed)
        XCTAssertEqual(sync, 1)
        let fixed = try JSONEncoder().encode(changed)
        try fixed.write(to: url, options: .atomic)
        store.reloadIfChanged()
        XCTAssertNil(store.configurationIssue)
        XCTAssertEqual(sync, 1)
        XCTAssertEqual(try Data(contentsOf: url), fixed)
    }

    @MainActor
    func testDeletedConfigurationStaysMissingUntilExplicitRecovery() async throws {
        let url = try temporarySettings()
        try SettingsRepository.save(NotchFlowSettings(language: .en, islandEnabled: false), at: url)
        let store = SettingsStore(url: url)
        try FileManager.default.removeItem(at: url)
        store.reloadIfChanged()
        XCTAssertTrue(store.configurationMissing)
        XCTAssertFalse(store.autoConnectNativeHooks)
        store.hoverToExpand = false
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        store.repairConfiguration()
        XCTAssertNil(store.configurationIssue)
        XCTAssertFalse(store.configurationMissing)
        XCTAssertEqual(store.language, .en)
        XCTAssertFalse(store.islandEnabled)
        XCTAssertFalse(store.hoverToExpand)
        XCTAssertFalse(store.autoConnectNativeHooks)
        XCTAssertEqual(SettingsRepository.snapshot(at: url).settings, store.settings)
    }

    @MainActor
    func testConflictRequiresExplicitDiscardBeforeReload() async throws {
        let url = try temporarySettings()
        let store = SettingsStore(url: url)
        let external = Data(#"{"language":"en","hoverToExpand":false}"#.utf8)
        try external.write(to: url)
        store.islandEnabled = false
        XCTAssertTrue(store.canRetrySave)
        store.reloadIfChanged()
        XCTAssertFalse(store.islandEnabled)
        XCTAssertEqual(try Data(contentsOf: url), external)
        store.reloadIfChanged(force: true)
        XCTAssertTrue(store.islandEnabled)
        XCTAssertFalse(store.hoverToExpand)
        XCTAssertNil(store.configurationIssue)
        XCTAssertEqual(try Data(contentsOf: url), external)
    }

    @MainActor
    func testArrowShortcutsOptInAndLegacyBindingCanBeDisabledIndependently() async throws {
        let fresh = NotchFlowSettings()
        XCTAssertFalse(fresh.switchTabPrevShortcut.isEnabled)
        XCTAssertFalse(fresh.switchTabNextShortcut.isEnabled)
        XCTAssertFalse(fresh.switchWindowPrevShortcut.isEnabled)
        XCTAssertFalse(fresh.switchWindowNextShortcut.isEnabled)
        XCTAssertTrue(fresh.jumpShortcut.isEnabled)
        let data = Data(#"{"switchTabPrevShortcut":{"keyCode":33,"carbonModifiers":2560,"displayLabel":"⌥⇧["}}"#.utf8)
        let decoded = try JSONDecoder().decode(NotchFlowSettings.self, from: data)
        XCTAssertTrue(decoded.switchTabPrevShortcut.isEnabled)
        var saves: [NotchFlowSettings] = []
        let store = SettingsStore(settings: decoded) { saves.append($0) }
        var callbacks: [ShortcutBinding] = []
        store.onSwitchTabPrevShortcutChanged = { callbacks.append($0) }
        store.switchTabPrevShortcut.isEnabled = false
        XCTAssertEqual(callbacks.count, 1)
        XCTAssertEqual(callbacks.first?.displayLabel, "⌥⇧[")
        XCTAssertEqual(saves.first?.switchTabPrevShortcut.isEnabled, false)
        let encoded = try JSONEncoder().encode(store.settings)
        XCTAssertEqual(try JSONDecoder().decode(NotchFlowSettings.self, from: encoded), store.settings)
        let manager = GlobalHotKeyManager()
        var cleared = false
        manager.onRegistrationResult = { action, failure in cleared = action == .switchTabPrev && failure == nil }
        manager.register(action: .switchTabPrev, binding: store.switchTabPrevShortcut) { XCTFail("Disabled shortcut") }
        XCTAssertTrue(cleared)
        store.resetAllShortcuts()
        XCTAssertEqual(saves.count, 2)
        XCTAssertEqual(store.switchTabPrevShortcut, .defaultSwitchTabPrev)
    }

    func testSearchFindsSpecificRowsAcrossLanguages() {
        XCTAssertTrue(SettingsSearchHit.matches("privacy", language: .zhHans).contains {
            $0.section == .attention && $0.title == "灵动岛信息"
        })
        XCTAssertEqual(SettingsSearchHit.matches("悬停延迟", language: .en).first?.title, L10n.hoverDelayTitle(.en))
        XCTAssertEqual(SettingsSearchHit.matches("codex hook", language: .en).first?.section, .agentsHooks)
        XCTAssertEqual(SettingsSearchHit.matches("next task tab", language: .en).first?.section, .shortcuts)
        XCTAssertTrue(SettingsSearchHit.matches("  ", language: .en).isEmpty)
    }

    func testIntegrationFailureShowsChangedHostsAndUnderlyingError() {
        let result = IntegrationWorker.Result(items: [], changed: [.codex], error: "could not read another host")
        let message = result.summary(for: .automatic, language: .en)
        XCTAssertTrue(message.contains("codex"))
        XCTAssertTrue(message.contains("could not read another host"))
    }
}
