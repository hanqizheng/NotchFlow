import Darwin
import Foundation
import NotchFlowCore
import os

/// A run has one producer for lifecycle events and two pipe readers for output.
/// Only the producer can experience backpressure, between commands. The latest
/// output for each step takes one slot regardless of how noisy the child is.
final class RunReporter: Sendable {
    private struct Pending: Sendable {
        var events: [(request: IPCRequest, output: Bool)] = []
        var draining = false
        var sent = 0
    }

    private let pending = OSAllocatedUnfairLock(initialState: Pending())
    private let worker = DispatchQueue(label: "com.notchflow.cli.report", qos: .utility)
    private let slots = DispatchSemaphore(value: 8)
    private let deliver: @Sendable (IPCRequest, Bool) -> Void

    init(deliver: @escaping @Sendable (IPCRequest, Bool) -> Void) {
        self.deliver = deliver
    }

    convenience init?(socketPath: String, warn: Bool) {
        let client = UnixSocketClient(socketPath: socketPath)
        do {
            try client.connect(timeoutSeconds: 0.25)
        } catch {
            if warn {
                fputs("notchflow: warning: \(error.localizedDescription). Running commands locally.\n", stderr)
            }
            return nil
        }
        self.init { request, drainReplies in
            // Keep a single ordered stream. Drain replies periodically so a long
            // run cannot fill the server's output buffer. The server consumes the
            // remaining frames even when the CLI exits before it sends a reply.
            do {
                try client.connect(timeoutSeconds: 0.25)
                try client.send(request, awaitReply: false)
                // A timeout while draining previous replies must not suppress
                // the actual event, especially a terminal one.
                if drainReplies { try client.send(.ping) }
            } catch {
                // Never replay an ambiguous write or fail the user's command.
            }
        }
    }

    func push(_ request: IPCRequest, output: Bool = false) {
        if !output { slots.wait() }
        let start = pending.withLock { state in
            if output, let last = state.events.last, last.output {
                let index = state.events.count - 1
                state.events[index].request = Self.merge(last.request, request)
            } else {
                state.events.append((request, output))
            }
            guard !state.draining else { return false }
            state.draining = true
            return true
        }
        if start { worker.async { self.drain() } }
    }

    private static func merge(_ previous: IPCRequest, _ latest: IPCRequest) -> IPCRequest {
        // Progress and diagnostic text can arrive on separate lines.
        if case let .step(id, step, status, nil, detail, title) = latest,
           case let .step(oldID, oldStep, _, progress?, _, _) = previous, oldID == id, oldStep == step {
            return .step(workflowId: id, stepId: step, status: status, progress: progress, detail: detail, title: title)
        }
        return latest
    }

    private func drain() {
        while true {
            let next = pending.withLock { state -> (IPCRequest, Bool, Bool)? in
                guard !state.events.isEmpty else {
                    state.draining = false
                    return nil
                }
                let event = state.events.removeFirst()
                state.sent += 1
                return (event.request, event.output, state.sent.isMultiple(of: 32))
            }
            guard let (request, output, drainReplies) = next else { return }
            deliver(request, drainReplies)
            if !output { slots.signal() }
        }
    }

    /// Called after both pipe readers have finished and the final event is queued.
    func flush() { worker.sync {} }
}

/// Installed only in the CLI while it owns a child command. A caught signal
/// resets to its default disposition on exec; ignoring SIGINT would be inherited.
private final class RunInterruption {
    private struct State: Sendable {
        var child: Process?
        var received: Int32?
    }

    static let signals = [SIGINT, SIGTERM, SIGHUP, SIGQUIT]
    private let state = OSAllocatedUnfairLock(initialState: State())
    private var cleanup: [() -> Void] = []

    init() {
        let queue = DispatchQueue(label: "com.notchflow.cli.interrupt", qos: .userInitiated)
        for number in Self.signals {
            let previous = Darwin.signal(number, { _ in })
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [state] in
                state.withLock { current in
                    current.received = current.received ?? number
                    guard let child = current.child, child.isRunning else { return }
                    let pid = child.processIdentifier
                    guard pid > 0 else { return }
                    // Forward to descendants only when the child leads its own
                    // process group. Never signal the invoking terminal's group.
                    let ownsGroup = getpgid(pid) == pid && pid != getpgrp()
                    _ = Darwin.kill(ownsGroup ? -pid : pid, number)
                }
            }
            source.resume()
            cleanup.append {
                source.cancel()
                Darwin.signal(number, previous)
            }
        }
    }

    func launch(_ process: Process) throws -> Int32? {
        try state.withLock { current in
            if let received = current.received { return received }
            try process.run()
            current.child = process
            return nil
        }
    }

    func completed(_ process: Process) -> Int32? {
        state.withLock { current in
            current.child = nil
            if let received = current.received { return received }
            guard process.terminationReason == .uncaughtSignal,
                  Self.signals.contains(process.terminationStatus) else { return nil }
            return process.terminationStatus
        }
    }

    deinit { for restore in cleanup { restore() } }
}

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
    private static let zh = SettingsRepository.load().language == .zhHans

    static func runFromFile(path: String, socketPath: String) throws -> Int32 {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let spec = try JSONDecoder().decode(WorkflowRunSpec.self, from: data)
        return try execute(spec: spec, socketPath: socketPath)
    }

    static func runInline(
        title: String?,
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
            title: title ?? (zh ? "终端工作流" : "Terminal workflow"),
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
        let interruption = RunInterruption()
        let reporter = RunReporter(socketPath: socketPath, warn: false)
        defer { withExtendedLifetime(interruption) { reporter?.flush() } }

        reporter?.push(.start(workflow: WorkflowDefinition(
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
            cwd: nil, interruption: interruption, reporting: reporter != nil,
            onOutputLine: { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let clipped = trimmed.count > 64 ? String(trimmed.prefix(64)) + "…" : trimmed
                reporter?.push(.activity(
                    workflowId: workflowId,
                    entryId: "live-output",
                    action: summarizeCommand(clipped),
                    detail: clipped,
                    status: .running
                ), output: true)
            }
        )

        if result.cancelled {
            reporter?.push(.cancel(workflowId: workflowId, message: nil))
        } else if result.exitCode == 0 {
            reporter?.push(.finish(workflowId: workflowId, message: result.lastLine))
        } else {
            let err = result.lastErrorLine ?? result.lastLine ?? "exit \(result.exitCode)"
            reporter?.push(.fail(workflowId: workflowId, message: err))
        }
        return result.exitCode
    }

    private static func execute(spec: WorkflowRunSpec, socketPath: String) throws -> Int32 {
        let workflowId = spec.id ?? "run-\(ProcessInfo.processInfo.processIdentifier)-\(Int(Date().timeIntervalSince1970))"
        let stepIds = spec.steps.enumerated().map { idx, step in
            step.id ?? "step-\(idx + 1)"
        }

        let interruption = RunInterruption()
        let reporter = RunReporter(socketPath: socketPath, warn: true)
        defer { withExtendedLifetime(interruption) { reporter?.flush() } }

        let definitions = zip(stepIds, spec.steps).map { sid, step in
            WorkflowStepDefinition(
                id: sid,
                title: step.title,
                detail: step.detail ?? step.command,
                weight: step.weight
            )
        }

        reporter?.push(.start(workflow: WorkflowDefinition(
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
            reporter?.push(.step(
                workflowId: workflowId,
                stepId: sid,
                status: .running,
                progress: nil,
                detail: step.detail ?? step.command,
                title: nil
            ))

            let result = runProcess(
                executable: "/bin/zsh", arguments: ["-lc", step.command],
                cwd: step.cwd ?? spec.cwd, interruption: interruption, reporting: reporter != nil,
                onOutputLine: { line in
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let clipped = trimmed.count > 64 ? String(trimmed.prefix(64)) + "…" : trimmed
                    reporter?.push(.step(
                        workflowId: workflowId,
                        stepId: sid,
                        status: .running,
                        progress: parsePercent(from: trimmed),
                        detail: clipped,
                        title: nil
                    ), output: true)
                }
            )

            if result.cancelled {
                reporter?.push(.cancel(workflowId: workflowId, message: nil))
                return result.exitCode
            }
            if result.exitCode == 0 {
                reporter?.push(.step(
                    workflowId: workflowId,
                    stepId: sid,
                    status: .succeeded,
                    progress: 1.0,
                    detail: result.lastLine ?? (zh ? "完成" : "Done"),
                    title: nil
                ))
            } else {
                let errSummary = result.lastErrorLine ?? result.lastLine ?? (zh ? "退出码 \(result.exitCode)" : "Exit \(result.exitCode)")
                reporter?.push(.step(
                    workflowId: workflowId,
                    stepId: sid,
                    status: .failed,
                    progress: nil,
                    detail: errSummary,
                    title: nil
                ))
                finalExitCode = result.exitCode
                if step.continueOnError != true {
                    let message = zh ? "\(step.title) 失败（退出码 \(result.exitCode)）" : "\(step.title) failed (exit \(result.exitCode))"
                    reporter?.push(.fail(workflowId: workflowId, message: message))
                    return finalExitCode
                }
            }
        }

        if finalExitCode == 0 {
            let message = zh ? "全部 \(spec.steps.count) 步执行成功" : "All steps succeeded"
            reporter?.push(.finish(workflowId: workflowId, message: message))
        } else {
            let message = zh ? "部分步骤失败（退出码 \(finalExitCode)）" : "Some steps failed (exit \(finalExitCode))"
            reporter?.push(.fail(workflowId: workflowId, message: message))
        }
        return finalExitCode
    }

    private struct CommandResult {
        let exitCode: Int32
        let lastLine: String?
        let lastErrorLine: String?
        var cancelled = false

        static func interrupted(by signal: Int32) -> Self {
            Self(exitCode: 128 + signal, lastLine: nil, lastErrorLine: nil, cancelled: true)
        }
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        cwd: String?,
        interruption: RunInterruption,
        reporting: Bool,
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

        let capture = reporting ? OutputCapture(onOutputLine: onOutputLine) : nil

        do {
            if let signal = try interruption.launch(process) { return .interrupted(by: signal) }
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
                let destination = isError ? FileHandle.standardError : FileHandle.standardOutput
                // FileHandle.read(upToCount:) may wait to fill the requested
                // buffer on macOS. A pipe read returns as soon as bytes arrive.
                var buffer = [UInt8](repeating: 0, count: 16 * 1024)
                while true {
                    let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { break }
                    let data = Data(buffer.prefix(count))
                    destination.write(data)
                    capture?.handleChunk(data, isStdErr: isError)
                }
            }
        }
        process.waitUntilExit()
        readers.wait()
        if let signal = interruption.completed(process) { return .interrupted(by: signal) }
        let (finalOut, finalErr) = capture?.snapshot() ?? (nil, nil)

        return CommandResult(
            exitCode: process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus,
            lastLine: finalOut,
            lastErrorLine: finalErr
        )
    }

    private final class OutputCapture: Sendable {
        private struct State: Sendable {
            var lastLine: String?
            var lastErrLine: String?
            var nextEmission = ContinuousClock.now
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        private let onOutputLine: @Sendable (String) -> Void

        init(onOutputLine: @escaping @Sendable (String) -> Void) {
            self.onOutputLine = onOutputLine
        }

        func handleChunk(_ data: Data, isStdErr: Bool) {
            // Inspect only the latest nonempty line in this chunk. The child's
            // original stdout/stderr bytes have already been forwarded intact.
            guard let end = data.lastIndex(where: { $0 > 0x20 }) else { return }
            let line = data[...end]
            let start = line.lastIndex(where: { $0 == 10 || $0 == 13 }).map { $0 + 1 } ?? line.startIndex
            guard let newest = String(data: line[start...], encoding: .utf8) else { return }
            let shouldEmit = state.withLock { value in
                if isStdErr { value.lastErrLine = newest } else { value.lastLine = newest }
                let now = ContinuousClock.now
                guard now >= value.nextEmission else { return false }
                value.nextEmission = now.advanced(by: .milliseconds(180))
                return true
            }
            if shouldEmit { onOutputLine(newest) }
        }

        func snapshot() -> (String?, String?) {
            state.withLock { ($0.lastLine, $0.lastErrLine) }
        }
    }

    private static let percentPattern = try? NSRegularExpression(pattern: #"(?<![\d.-])(\d{1,3}(?:\.\d+)?)%"#)

    private static func parsePercent(from line: String) -> Double? {
        guard let regex = percentPattern else { return nil }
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
