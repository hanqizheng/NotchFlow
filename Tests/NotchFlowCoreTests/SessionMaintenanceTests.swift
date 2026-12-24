import Darwin
import Foundation
import XCTest
@testable import NotchFlowCore

final class SessionMaintenanceTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let now = Date()
    private let fm = FileManager.default

    override func setUpWithError() throws {
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: home)
    }

    @discardableResult
    private func save(_ id: String, days: Int, status: WorkflowStatus = .succeeded) throws -> URL {
        let key = "pi-" + id
        var state = HookBridgeSessionState(workflowId: key, started: !status.isTerminal, lastStatus: status)
        state.nativeSessionId = id
        HookBridgeProcessor.saveState(state, for: key, in: home)
        let file = HookBridgeProcessor.stateURL(for: key, in: home)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-86400 * Double(days))], ofItemAtPath: file.path)
        return file
    }

    func testPruneByAgeAndCountPreservesRunningAndWaitingSessions() throws {
        let expired = try save("expired", days: 31)
        let excess = try save(String(repeating: "a", count: 80), days: 4)
        let retained = try save("new", days: 1)
        let running = try save("run", days: 90, status: .running)
        let waiting = try save("wait", days: 100, status: .waitingForInput)
        XCTAssertEqual(try HookSessionCache.prune(in: home, now: now, maxInactive: 1), 2)
        for file in [expired, excess] { XCTAssertFalse(fm.fileExists(atPath: file.path)) }
        for file in [retained, running, waiting] { XCTAssertTrue(fm.fileExists(atPath: file.path)) }
        XCTAssertEqual(try HookSessionCache.prune(in: home, maxInactive: 0), 1)
        XCTAssertTrue(fm.fileExists(atPath: running.path))
        XCTAssertTrue(fm.fileExists(atPath: waiting.path))
    }

    func testPruneSkipsLockedForeignMalformedAndLinkedFiles() throws {
        let file = try save("locked", days: 35)
        let lock = try XCTUnwrap(HookSessionLock(file: file, wait: true))
        defer { lock.release() }
        let foreign = home.appendingPathComponent("other.json")
        let malformed = home.appendingPathComponent("codex-bad.json")
        let link = home.appendingPathComponent("pi-other.json")
        let wrongName = home.appendingPathComponent("pi-mismatch.json")
        try fm.copyItem(at: file, to: foreign)
        try fm.copyItem(at: file, to: wrongName)
        try Data("{bad".utf8).write(to: malformed)
        try fm.createSymbolicLink(at: link, withDestinationURL: foreign)
        XCTAssertEqual(try HookSessionCache.prune(in: home, maxInactive: 0), 0)
        for url in [file, foreign, malformed, link, wrongName] { XCTAssertTrue(fm.fileExists(atPath: url.path)) }
    }

    func testExpiredLegacyEntryAndLockAreRemovedAndCanBeRecreated() throws {
        let key = "claude-legacy"
        let file = HookBridgeProcessor.stateURL(for: key, in: home)
        HookBridgeProcessor.saveState(.init(workflowId: key, lastStatus: .failed), for: key, in: home)
        let lock = try XCTUnwrap(HookSessionLock(file: file, wait: true))
        lock.release()
        XCTAssertEqual(try HookSessionCache.prune(in: home, now: now.addingTimeInterval(40 * 86400)), 1)
        XCTAssertFalse(fm.fileExists(atPath: lock.path))
        let next = try XCTUnwrap(HookSessionLock(file: file, wait: true))
        next.release()
    }

    func testPrivateModeRedactsCacheButPreservesLiveOutputAndAttention() throws {
        let ctx = HookBridgeContext(stateDir: home, homeDir: home, currentDirectoryPath: "/tmp/sensitive",
                                    environment: ["NOTCHFLOW_PRIVATE": "1"])
        func feed(_ name: String) throws -> HookBridgeOutcome {
            let json = try JSONSerialization.data(withJSONObject: [
                "session_id": "privacy", "hook_event_name": name, "prompt": "sensitive title",
                "title": "sensitive question", "kind": "select", "last_assistant_message": "sensitive answer"
            ])
            return HookBridgeProcessor.process(brand: .pi, stdinData: json, context: ctx)
        }
        guard case .start(let definition) = try feed("UserPromptSubmit").requests.first else { return XCTFail() }
        XCTAssertEqual(definition.title, "sensitive title")
        _ = try feed("UIPromptStart")
        let state = try XCTUnwrap(HookBridgeProcessor.cachedState(for: "pi-privacy", in: home))
        XCTAssertEqual(state.lastStatus, .waitingForInput)
        XCTAssertEqual(state.attentionKind, .question)
        let file = HookBridgeProcessor.stateURL(for: "pi-privacy", in: home)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("sensitive"))
        _ = try feed("Stop")
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("sensitive"))
    }

    @MainActor
    func testProcessExitBurstCoalescesAndStopCancelsPendingScan() async throws {
        let debounce = ProcessExitDebouncer()
        var scans: [Int] = []
        for n in 0..<20 { debounce.schedule { scans.append(n) } }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(scans, [19])
        debounce.schedule { scans.append(20) }
        debounce.cancel()
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(scans, [19])
    }

    func testClaudeFingerprintsUseMetadataOnlyAndFullScansDecodeOnlyChanges() throws {
        let sessions = home.appendingPathComponent(".claude/sessions")
        try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
        let index = ClaudeSessionIndex()
        for pid in 1...100 {
            let data = try JSONSerialization.data(withJSONObject: [
                "pid": pid, "cwd": "/project", "sessionId": "sid-\(pid)", "status": pid == 1 ? "busy" : "idle"
            ])
            try data.write(to: sessions.appendingPathComponent("\(pid).json"))
        }
        let dir = ClaudeAdapter.subagentDirectory(cwd: "/project", sessionId: "sid-1", homeDir: home)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let transcript = dir.appendingPathComponent("agent-worker.jsonl")
        try Data("one".utf8).write(to: transcript)
        // Cold fingerprints cannot have found the child path by decoding JSON.
        XCTAssertEqual(index.fingerprint(homeDir: home).count, 100)
        var reads = 0
        func scan() -> Int {
            index.sessions(homeDir: home) { file in
                reads += 1
                return try Data(contentsOf: file)
            }.count
        }
        XCTAssertEqual(scan(), 100)
        XCTAssertEqual(reads, 100)
        let warm = index.fingerprint(homeDir: home)
        XCTAssertEqual(warm.count, 101)
        XCTAssertEqual(index.fingerprint(homeDir: home), warm)
        try Data("two".utf8).write(to: transcript, options: .atomic)
        XCTAssertNotEqual(index.fingerprint(homeDir: home), warm)
        XCTAssertEqual(scan(), 100)
        XCTAssertEqual(reads, 100)
        try Data("{}".utf8).write(to: sessions.appendingPathComponent("2.json"), options: .atomic)
        try fm.removeItem(at: sessions.appendingPathComponent("3.json"))
        XCTAssertEqual(scan(), 98)
        XCTAssertEqual(reads, 101)
        XCTAssertTrue(AgentAdapterRegistry.activeBrands(forProcessComms: ["node"]).isEmpty)
    }
}
