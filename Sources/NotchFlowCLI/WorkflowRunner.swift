import Foundation
import NotchFlowCore

struct WorkflowRunStepSpec: Decodable {
    let id: String?
    let title: String
    let command: String
    let detail: String?
    let weight: Double?
    let cwd: String?
    let continueOnError: Bool?
}

struct WorkflowRunSpec: Decodable {
    let id: String?
    let title: String
    let subtitle: String?
    let icon: String?
    let accentColor: String?
    let autoDismissSeconds: Double?
    let cwd: String?
    let steps: [WorkflowRunStepSpec]
}

enum WorkflowRunner {
    static func runFromFile(path: String, socketPath: String) throws -> Int32 {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let spec = try JSONDecoder().decode(WorkflowRunSpec.self, from: data)
        return try execute(spec: spec, socketPath: socketPath)
    }

    static func runInline(
        title: String,
        subtitle: String?,
        icon: String?,
        accentColor: String?,
        stepSpecs: [String],
        socketPath: String
    ) throws -> Int32 {
        let parsedSteps: [WorkflowRunStepSpec] = stepSpecs.enumerated().map { idx, raw in
            if let colon = raw.firstIndex(of: ":") {
                let name = String(raw[..<colon]).trimmingCharacters(in: .whitespaces)
                let cmd = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty && !cmd.isEmpty {
                    return WorkflowRunStepSpec(
                        id: "step-\(idx + 1)",
                        title: name,
                        command: cmd,
                        detail: nil,
                        weight: nil,
                        cwd: nil,
                        continueOnError: nil
                    )
                }
            }
            return WorkflowRunStepSpec(
                id: "step-\(idx + 1)",
                title: summarizeCommand(raw),
                command: raw,
                detail: nil,
                weight: nil,
                cwd: nil,
                continueOnError: nil
            )
        }

        let spec = WorkflowRunSpec(
            id: nil,
            title: title,
            subtitle: subtitle ?? FileManager.default.currentDirectoryPath,
            icon: icon ?? "terminal.fill",
            accentColor: accentColor,
            autoDismissSeconds: nil,
            cwd: nil,
            steps: parsedSteps
        )
        return try execute(spec: spec, socketPath: socketPath)
    }

    static func wrapSingleCommand(
        title: String?,
        arguments: [String],
        socketPath: String
    ) throws -> Int32 {
        guard let name = arguments.first, let executable = resolveExecutable(name) else {
            fputs("notchflow: command not found: \(arguments.first ?? "")\n", stderr)
            return 127
        }
        let command = arguments.joined(separator: " ") // Display only.
        let displayTitle = title ?? summarizeCommand(command)
        let cwdPath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let subtitle: String? = (cwdPath == homePath) ? nil : URL(fileURLWithPath: cwdPath).lastPathComponent
        let brand = BrandKind.detect(fromCommand: command) ?? .terminal
        return try executeActivityCommand(
            title: displayTitle,
            subtitle: subtitle,
            brand: brand,
            executable: executable,
            arguments: arguments,
            socketPath: socketPath
        )
    }

    private static func resolveExecutable(_ name: String) -> String? {
        if name.contains("/") { return URL(fileURLWithPath: name).path }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        for directory in path.split(separator: ":", omittingEmptySubsequences: false) {
            let base = directory.isEmpty ? "." : String(directory)
            let candidate = URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(name).path
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate, isDirectory: &isDirectory),
               !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func executeActivityCommand(
        title: String,
        subtitle: String?,
        brand: BrandKind,
        executable: String,
        arguments: [String],
        socketPath: String
    ) throws -> Int32 {
        let workflowId = "act-\(brand.rawValue)-\(ProcessInfo.processInfo.processIdentifier)-\(Int(Date().timeIntervalSince1970))"
        let client = UnixSocketClient(socketPath: socketPath)
        let connected: Bool
        do {
            try client.connect()
            connected = true
        } catch {
            connected = false
        }
        defer { client.disconnect() }

        let pushQueue = DispatchQueue(label: "com.notchflow.cli.activity.push")
        @Sendable func push(_ req: IPCRequest) {
            guard connected else { return }
            pushQueue.sync {
                _ = try? client.send(req)
            }
        }

        push(.start(workflow: WorkflowDefinition(
            id: workflowId,
            title: title,
            subtitle: subtitle,
            icon: "terminal.fill",
            brand: brand,
            mode: .activity,
            accentColor: brand.defaultAccentHex,
            autoDismissSeconds: nil,
            currentAction: title,
            currentDetail: arguments.joined(separator: " "),
            steps: []
        )))

        let result = runProcess(
            executable: executable, arguments: Array(arguments.dropFirst()),
            cwd: nil,
            onOutputLine: { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let clipped = trimmed.count > 64 ? String(trimmed.prefix(64)) + "…" : trimmed
                push(.activity(
                    workflowId: workflowId,
                    entryId: "live-output",
                    action: summarizeCommand(clipped),
                    detail: clipped,
                    status: .running
                ))
            }
        )

        if result.exitCode == 0 {
            push(.finish(workflowId: workflowId, message: result.lastLine))
        } else {
            let err = result.lastErrorLine ?? result.lastLine ?? "exit \(result.exitCode)"
            push(.fail(workflowId: workflowId, message: err))
        }
        return result.exitCode
    }

    private static func execute(spec: WorkflowRunSpec, socketPath: String) throws -> Int32 {
        let workflowId = spec.id ?? "run-\(ProcessInfo.processInfo.processIdentifier)-\(Int(Date().timeIntervalSince1970))"
        let stepIds = spec.steps.enumerated().map { idx, step in
            step.id ?? "step-\(idx + 1)"
        }

        let client = UnixSocketClient(socketPath: socketPath)
        let connected: Bool
        do {
            try client.connect()
            connected = true
        } catch {
            // Run the commands even if NotchFlow.app isn't open so terminal workflows never break.
            fputs("notchflow: warning: NotchFlow.app is not running (\(error.localizedDescription)); executing commands locally.\n", stderr)
            connected = false
        }
        defer { client.disconnect() }

        let pushQueue = DispatchQueue(label: "com.notchflow.cli.push")
        @Sendable func push(_ req: IPCRequest) {
            guard connected else { return }
            pushQueue.sync {
                _ = try? client.send(req)
            }
        }

        let definitions = zip(stepIds, spec.steps).map { sid, step in
            WorkflowStepDefinition(
                id: sid,
                title: step.title,
                detail: step.detail ?? step.command,
                weight: step.weight
            )
        }

        push(.start(workflow: WorkflowDefinition(
            id: workflowId,
            title: spec.title,
            subtitle: spec.subtitle,
            icon: spec.icon ?? "terminal.fill",
            accentColor: spec.accentColor,
            autoDismissSeconds: spec.autoDismissSeconds,
            steps: definitions
        )))

        var finalExitCode: Int32 = 0
        for (idx, step) in spec.steps.enumerated() {
            let sid = stepIds[idx]
            push(.step(
                workflowId: workflowId,
                stepId: sid,
                status: .running,
                progress: nil,
                detail: step.detail ?? step.command,
                title: nil
            ))

            let result = runProcess(
                executable: "/bin/zsh", arguments: ["-lc", step.command],
                cwd: step.cwd ?? spec.cwd,
                onOutputLine: { line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let clipped = trimmed.count > 64 ? String(trimmed.prefix(64)) + "…" : trimmed
                    push(.step(
                        workflowId: workflowId,
                        stepId: sid,
                        status: .running,
                        progress: parsePercent(from: trimmed),
                        detail: clipped,
                        title: nil
                    ))
                }
            )

            if result.exitCode == 0 {
                push(.step(
                    workflowId: workflowId,
                    stepId: sid,
                    status: .succeeded,
                    progress: 1.0,
                    detail: result.lastLine ?? "完成",
                    title: nil
                ))
            } else {
                let errSummary = result.lastErrorLine ?? result.lastLine ?? "退出码 \(result.exitCode)"
                push(.step(
                    workflowId: workflowId,
                    stepId: sid,
                    status: .failed,
                    progress: nil,
                    detail: errSummary,
                    title: nil
                ))
                finalExitCode = result.exitCode
                if step.continueOnError != true {
                    push(.fail(workflowId: workflowId, message: "\(step.title) 失败（exit \(result.exitCode)）"))
                    return finalExitCode
                }
            }
        }

        if finalExitCode == 0 {
            push(.finish(workflowId: workflowId, message: "全部 \(spec.steps.count) 步执行成功"))
        } else {
            push(.fail(workflowId: workflowId, message: "部分步骤失败（exit \(finalExitCode)）"))
        }
        return finalExitCode
    }

    private struct CommandResult {
        let exitCode: Int32
        let lastLine: String?
        let lastErrorLine: String?
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        cwd: String?,
        onOutputLine: @escaping @Sendable (String) -> Void
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let cwd, !cwd.isEmpty {
            process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let capture = OutputCapture(onOutputLine: onOutputLine)

        do {
            try process.run()
        } catch {
            fputs("notchflow: \(error.localizedDescription)\n", stderr)
            return CommandResult(exitCode: 127, lastLine: nil, lastErrorLine: error.localizedDescription)
        }

        // One reader per stream, through EOF. A trailing read must not race an
        // outstanding readability callback or deliver output after completion.
        let readers = DispatchGroup()
        for (pipe, isError) in [(outPipe, false), (errPipe, true)] {
            let handle = pipe.fileHandleForReading
            DispatchQueue.global(qos: .userInitiated).async(group: readers) {
                while let data = try? handle.read(upToCount: 16 * 1024), !data.isEmpty {
                    capture.handleChunk(data, isStdErr: isError)
                }
            }
        }
        process.waitUntilExit()
        readers.wait()
        let (finalOut, finalErr) = capture.snapshot()

        return CommandResult(
            exitCode: process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus,
            lastLine: finalOut,
            lastErrorLine: finalErr
        )
    }

    private final class OutputCapture: @unchecked Sendable {
        private let lock = NSLock()
        private let onOutputLine: @Sendable (String) -> Void
        private var lastLine: String?
        private var lastErrLine: String?
        private var lastEmitTime = Date.distantPast

        init(onOutputLine: @escaping @Sendable (String) -> Void) {
            self.onOutputLine = onOutputLine
        }

        func handleChunk(_ data: Data, isStdErr: Bool) {
            if isStdErr {
                FileHandle.standardError.write(data)
            } else {
                FileHandle.standardOutput.write(data)
            }
            guard let text = String(data: data, encoding: .utf8) else { return }
            let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map(String.init)
            guard let newest = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                return
            }
            var shouldEmit = false
            lock.lock()
            if isStdErr {
                lastErrLine = newest
            } else {
                lastLine = newest
            }
            let now = Date()
            if now.timeIntervalSince(lastEmitTime) >= 0.18 {
                lastEmitTime = now
                shouldEmit = true
            }
            lock.unlock()

            if shouldEmit {
                onOutputLine(newest)
            }
        }

        func snapshot() -> (String?, String?) {
            lock.lock()
            defer { lock.unlock() }
            return (lastLine, lastErrLine)
        }
    }

    private static func parsePercent(from line: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)%"#) else {
            return nil
        }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let numRange = Range(match.range(at: 1), in: line),
              let value = Double(line[numRange]),
              value >= 0, value <= 100 else {
            return nil
        }
        return value / 100.0
    }

    private static func summarizeCommand(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 26 {
            return trimmed
        }
        return String(trimmed.prefix(25)) + "…"
    }
}
