import Foundation
import XCTest
import os
@testable import NotchFlowCLI
@testable import NotchFlowCore

final class CommandRunnerTests: XCTestCase {
    private func runCLI(_ arguments: [String], status: Int32 = 0) throws -> String {
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("notchflow")
        let process = Process()
        process.executableURL = executable
        process.arguments = ["run"] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "NOTCHFLOW_SOCKET": "/tmp/nf-\(UUID().uuidString).sock",
                               "ZDOTDIR": "/var/empty"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, status)
        return String(decoding: data, as: UTF8.self)
    }

    func testRunPreservesEachArgumentWithoutShellExpansion() throws {
        let values = ["A B", "", "中文 C", #"{"key":"x y"}"#, "'quoted'", "$HOME", "$(echo changed)", "*", ";", "--step", "--socket", "--"]
        let output = try runCLI(["--title", "Quoted command", "--", "printf", "<%s>"] + values)
        XCTAssertEqual(output, values.map { "<\($0)>" }.joined())
    }

    func testRunImplicitCommandForwardsFlagsAndExitCode() throws {
        XCTAssertEqual(try runCLI(["/usr/bin/printf", "%s,", "--file", "A B", "--", "C"]), "--file,A B,--,C,")
        XCTAssertEqual(try runCLI(["--", "/bin/sh", "-c", "printf ok; exit 7"], status: 7), "ok")
    }

    func testExecutablePathIsLiteralAndMissingProgramFails() throws {
        let executable = FileManager.default.temporaryDirectory.appendingPathComponent("printf test=\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(atPath: executable.path, withDestinationPath: "/usr/bin/printf")
        defer { try? FileManager.default.removeItem(at: executable) }
        XCTAssertEqual(try runCLI(["--", executable.path, "%s", "A B"]), "A B")
        XCTAssertEqual(try runCLI(["--", "missing=program"], status: 127), "")
    }

    func testRunnerDrainsLargeOutputAndHandlesSignalExit() throws {
        let output = try runCLI(["--", "/bin/sh", "-c", "printf '%100000s' x; printf tail"])
        XCTAssertEqual(output.count, 100004)
        XCTAssertTrue(output.hasSuffix("xtail"))
        XCTAssertEqual(try runCLI(["--", "/bin/sh", "-c", "kill -TERM $$"], status: 143), "")
    }

    func testExplicitWorkflowStepsStillUseShellSyntax() throws {
        XCTAssertEqual(try runCLI(["--step", "Build:printf 'A B' | tr ' ' _", "--step", "Test:printf ' C'"]), "A_B C")
    }

    func testInvalidScriptUpdatesAreRejectedBeforeIPC() {
        let flags = ["--id", "job", "--socket", "/tmp/nf-\(UUID().uuidString).sock"]
        for invalid in ["-1", "50", "nan", "inf"] {
            XCTAssertThrowsError(try NotchFlowCLI.run(arguments: ["step", "--step", "test", "--progress", invalid] + flags)) {
                XCTAssertTrue($0.localizedDescription.contains("Invalid --progress"))
            }
        }
        for option in ["--attention", "--status"] {
            XCTAssertThrowsError(try NotchFlowCLI.run(arguments: ["activity", "--action", "Test", option, "typo"] + flags)) {
                XCTAssertTrue($0.localizedDescription.contains("Invalid \(option)"))
            }
        }
    }

    func testBlockedReporterCoalescesOutputAndPreservesLifecycleOrder() {
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let delivered = OSAllocatedUnfairLock(initialState: [IPCRequest]())
        let reporter = RunReporter { request, _ in
            if case .start = request {
                entered.signal()
                XCTAssertEqual(release.wait(timeout: .now() + 3), .success)
            }
            delivered.withLock { $0.append(request) }
        }
        let start = IPCRequest.start(workflow: .init(id: "run", title: "Build"))
        let done = IPCRequest.finish(workflowId: "run", message: nil)
        func update(_ text: String, _ fraction: Double? = nil, status: StepStatus = .running) -> IPCRequest {
            .step(workflowId: "run", stepId: "build", status: status, progress: fraction, detail: text, title: nil)
        }
        reporter.push(start)
        XCTAssertEqual(entered.wait(timeout: .now() + 3), .success)
        for index in 0..<10_000 {
            reporter.push(update("\(index)", index == 12 ? 0.4 : nil), output: true)
        }
        let completed = update("ok", 1, status: .succeeded)
        reporter.push(completed)
        reporter.push(done)
        release.signal()
        reporter.flush()
        XCTAssertEqual(delivered.withLock { $0 }, [start, update("9999", 0.4), completed, done])
    }

    func testInterruptingWrapperCancelsItsOwnRunAndSkipsRemainingSteps() throws {
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("nf-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("ipc.sock").path
        let ready = expectation(description: "Child has printed its first output")
        let cancelled = expectation(description: "Runner sent cancellation")
        let received = OSAllocatedUnfairLock(initialState: [IPCRequest]())
        let server = UnixSocketServer(socketPath: path) { request in
            received.withLock { $0.append(request) }
            if case .step(_, _, .running, _, "ready", _) = request { ready.fulfill() }
            if case .cancel = request { cancelled.fulfill() }
            return .success()
        }
        try server.start()
        defer { server.stop() }
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("notchflow")
        process.arguments = ["run", "--step", "Build:printf ready; exec /bin/sleep 5", "--step", "Next:printf wrong"]
        process.environment = ["PATH": "/usr/bin:/bin", "NOTCHFLOW_SOCKET": path, "ZDOTDIR": "/var/empty"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        wait(for: [ready], timeout: 3)
        if process.isRunning { process.terminate() }
        wait(for: [cancelled], timeout: 3)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .exit)
        XCTAssertEqual(process.terminationStatus, 128 + SIGTERM)
        let events = received.withLock { $0 }
        guard case .start(let workflow) = events.first else { return XCTFail("missing start") }
        XCTAssertEqual(events.last, .cancel(workflowId: workflow.id, message: nil))
        for event in events {
            if case .step(_, let id, let status, _, _, _) = event {
                XCTAssertEqual(id, "step-1")
                XCTAssertEqual(status, .running)
            }
        }
    }
}
