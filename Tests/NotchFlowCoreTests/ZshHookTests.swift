import Foundation
import XCTest
@testable import NotchFlowCLI
import NotchFlowCore

final class ZshHookTests: XCTestCase {
    private func run(_ script: String, program: String = "", kitty: String = "") throws -> String {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", script]
        process.environment = ["HOME": home.path, "TERM_PROGRAM": program, "ITERM_SESSION_ID": "session",
                               "KITTY_WINDOW_ID": kitty, "PATH": "/usr/bin:/bin"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: data, as: UTF8.self)
    }

    func testDisabledTerminalCannotBypassGuardViaSessionVariables() throws {
        let probe = "\nif (( ${preexec_functions[(I)__nf_preexec]} )); then print loaded; fi\nprint after"
        let script = ZshHookGenerator.script(enabledTerminals: [.kitty]) + probe
        XCTAssertEqual(try run(script), "after\n")
        XCTAssertEqual(try run(script, program: "iTerm.app", kitty: "1"), "after\n")
        XCTAssertEqual(try run(script, kitty: "1"), "loaded\nafter\n")
        let iterm = ZshHookGenerator.script(enabledTerminals: [.iterm2])
        XCTAssertEqual(try run(iterm + probe), "loaded\nafter\n")
        let disabled = ZshHookGenerator.script(enabledTerminals: [])
        XCTAssertEqual(try run(iterm + "\n" + disabled + probe), "after\n")
    }

    func testLiveThresholdsFollowAtomicUpdatesAndRespectExplicitFlags() throws {
        let actions = """

        dir="$HOME/Library/Application Support/NotchFlow"
        mkdir -p "$dir"
        for threshold in 5 9; do
          printf '{"terminalDurationThresholdSeconds":%s,"agentDurationThresholdSeconds":2}' "$threshold" > "$dir/new"
          mv "$dir/new" "$dir/settings.json"
          __nf_refresh_thresholds
          print "$__nf_threshold $__nf_agent_threshold"
        done
        """
        XCTAssertEqual(try run(ZshHookGenerator.script() + actions), "5 2\n9 2\n")
        XCTAssertEqual(try run(ZshHookGenerator.script(thresholdSeconds: 7, followTerminalThreshold: false) + actions),
                       "7 2\n7 2\n")
    }
}
