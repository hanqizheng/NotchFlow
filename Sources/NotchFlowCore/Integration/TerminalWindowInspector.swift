import Foundation

/// Event-driven window & tab layout metadata queried on-demand from supported terminal apps
/// (iTerm2 and Apple Terminal). Never polled on a fast timer — invoked only when the TTY set changes
/// or the user activates/switches terminal windows, and gracefully degrades if Automation permission is denied.
public struct TerminalWindowTabMeta: Sendable, Equatable {
    public let terminalApp: TerminalAppKind
    public let tty: String
    public let windowId: String
    public let windowTitle: String?
    public let windowIndex: Int
    public let tabIndex: Int
    public let isFocusedWindow: Bool
    public let isActiveTab: Bool

    public init(
        terminalApp: TerminalAppKind,
        tty: String,
        windowId: String,
        windowTitle: String? = nil,
        windowIndex: Int,
        tabIndex: Int,
        isFocusedWindow: Bool,
        isActiveTab: Bool = false
    ) {
        self.terminalApp = terminalApp
        self.tty = tty
        self.windowId = windowId
        self.windowTitle = windowTitle
        self.windowIndex = windowIndex
        self.tabIndex = tabIndex
        self.isFocusedWindow = isFocusedWindow
        self.isActiveTab = isActiveTab
    }
}

public enum TerminalWindowInspector {
    /// Fetches window/tab order and focus info for all requested automation-capable terminals.
    /// Returns a map keyed by normalized short tty name (e.g. "ttys003").
    public static func inspectWindows(for apps: Set<TerminalAppKind>) -> [String: TerminalWindowTabMeta] {
        var result: [String: TerminalWindowTabMeta] = [:]
        if apps.contains(.iterm2) {
            for (tty, meta) in inspectITerm2() {
                result[tty] = meta
            }
        }
        if apps.contains(.appleTerminal) {
            for (tty, meta) in inspectAppleTerminal() {
                result[tty] = meta
            }
        }
        return result
    }

    /// Focuses the specific window and tab owning `tty` in a supported terminal app.
    @discardableResult
    public static func focusTab(app: TerminalAppKind, tty: String) -> Bool {
        let shortTTY = normalizeTTY(tty)
        let fullTTY = shortTTY.hasPrefix("/dev/") ? shortTTY : "/dev/\(shortTTY)"
        let safeTTY = fullTTY.replacingOccurrences(of: "\"", with: "")
        switch app {
        case .iterm2:
            let script = """
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            try
                                if (tty of s) is "\(safeTTY)" then
                                    select t
                                    select s
                                    select w
                                    activate
                                    return "ok"
                                end if
                            end try
                        end repeat
                    end repeat
                end repeat
            end tell
            return "not_found"
            """
            return runAppleScript(script)?.trimmingCharacters(in: .whitespacesAndNewlines) == "ok"
        case .appleTerminal:
            let script = """
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        try
                            if (tty of t) is "\(safeTTY)" then
                                set selected of t to true
                                set index of w to 1
                                activate
                                return "ok"
                            end if
                        end try
                    end repeat
                end repeat
            end tell
            return "not_found"
            """
            return runAppleScript(script)?.trimmingCharacters(in: .whitespacesAndNewlines) == "ok"
        default:
            return false
        }
    }

    private static func inspectITerm2() -> [String: TerminalWindowTabMeta] {
        let script = """
        if application "iTerm2" is not running then return ""
        tell application "iTerm2"
            set outLines to {}
            set frontId to ""
            try
                set frontId to (id of current window) as text
            end try
            set wIdx to 0
            repeat with w in windows
                set wIdx to wIdx + 1
                set wId to ""
                set wName to ""
                try
                    set wId to (id of w) as text
                end try
                try
                    set wName to (name of w) as text
                end try
                set isFront to (wId is frontId and frontId is not "")
                set curSid to ""
                try
                    set curSid to (unique id of current session of current tab of w) as text
                end try
                set tIdx to 0
                repeat with t in tabs of w
                    set tIdx to tIdx + 1
                    repeat with s in sessions of t
                        try
                            set sTty to (tty of s) as text
                            set sUid to (unique id of s) as text
                            set isAct to (curSid is not "" and sUid is curSid)
                            set end of outLines to (wId & "\t" & wIdx & "\t" & tIdx & "\t" & isFront & "\t" & isAct & "\t" & sTty & "\t" & wName)
                        end try
                    end repeat
                end repeat
            end repeat
            set AppleScript's text item delimiters to linefeed
            return outLines as text
        end tell
        """
        return parseInspectionOutput(runAppleScript(script), app: .iterm2)
    }

    private static func inspectAppleTerminal() -> [String: TerminalWindowTabMeta] {
        let script = """
        if application "Terminal" is not running then return ""
        tell application "Terminal"
            set outLines to {}
            set wIdx to 0
            repeat with w in windows
                set wIdx to wIdx + 1
                set wId to ""
                set wName to ""
                try
                    set wId to (id of w) as text
                end try
                try
                    set wName to (name of w) as text
                end try
                set isFront to (wIdx is 1)
                set tIdx to 0
                repeat with t in tabs of w
                    set tIdx to tIdx + 1
                    try
                        set tTty to (tty of t) as text
                        set isAct to (selected of t)
                        set end of outLines to (wId & "\t" & wIdx & "\t" & tIdx & "\t" & isFront & "\t" & isAct & "\t" & tTty & "\t" & wName)
                    end try
                end repeat
            end repeat
            set AppleScript's text item delimiters to linefeed
            return outLines as text
        end tell
        """
        return parseInspectionOutput(runAppleScript(script), app: .appleTerminal)
    }

    private static func parseInspectionOutput(
        _ output: String?,
        app: TerminalAppKind
    ) -> [String: TerminalWindowTabMeta] {
        guard let output, !output.isEmpty else { return [:] }
        var map: [String: TerminalWindowTabMeta] = [:]
        for rawLine in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let cols = rawLine.split(separator: "\t", maxSplits: 6, omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 6 else { continue }
            let windowId = cols[0].isEmpty ? "w-\(cols[1])" : cols[0]
            let windowIndex = Int(cols[1]) ?? 1
            let tabIndex = Int(cols[2]) ?? 1
            let isFront = cols[3].lowercased() == "true"
            let isActiveTab = cols[4].lowercased() == "true"
            let tty = normalizeTTY(cols[5])
            guard !tty.isEmpty else { continue }
            let rawName = cols.count >= 7 ? cols[6].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let windowTitle = rawName.isEmpty ? nil : rawName
            map[tty] = TerminalWindowTabMeta(
                terminalApp: app,
                tty: tty,
                windowId: "\(app.rawValue)-\(windowId)",
                windowTitle: windowTitle,
                windowIndex: windowIndex,
                tabIndex: tabIndex,
                isFocusedWindow: isFront,
                isActiveTab: isActiveTab
            )
        }
        return map
    }

    private static func normalizeTTY(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("/dev/") {
            return String(trimmed.dropFirst(5))
        }
        return trimmed
    }

    private static func runAppleScript(_ source: String, timeoutSeconds: Double = 1.2) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if proc.isRunning {
            proc.terminate()
            return nil
        }
        guard proc.terminationStatus == 0 else { return nil }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}
