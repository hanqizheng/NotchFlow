import Foundation
import XCTest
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
}
