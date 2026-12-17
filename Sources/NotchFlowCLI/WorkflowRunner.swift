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
        command: String,
        socketPath: String
    ) throws -> Int32 {
        let displayTitle = title ?? summarizeCommand(command)
        let cwdPath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL.path
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let subtitle: String? = (cwdPath == homePath) ? nil : URL(fileURLWithPath: cwdPath).lastPathComponent
        let brand = BrandKind.detect(fromCommand: command) ?? .terminal
        return try executeActivityCommand(
            title: displayTitle,
            subtitle: subtitle,
            brand: brand,
            command: command,
            socketPath: socketPath
        )
    }

    private static func executeActivityCommand(
        title: String,
        subtitle: String?,
        brand: BrandKind,
        command: String,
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
            currentDetail: command,
            steps: []
        )))

        let result = runShellCommand(
            command,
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

            let result = runShellCommand(
                step.command,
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

    private static func runShellCommand(
        _ command: String,
        cwd: String?,
        onOutputLine: @escaping @Sendable (String) -> Void
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        if let cwd, !cwd.isEmpty {
            process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let capture = OutputCapture(onOutputLine: onOutputLine)

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { capture.handleChunk(data, isStdErr: false) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { capture.handleChunk(data, isStdErr: true) }
        }

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return CommandResult(exitCode: 127, lastLine: nil, lastErrorLine: error.localizedDescription)
        }

        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        let trailingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        if !trailingOut.isEmpty { capture.handleChunk(trailingOut, isStdErr: false) }
        let trailingErr = errPipe.fileHandleForReading.readDataToEndOfFile()
        if !trailingErr.isEmpty { capture.handleChunk(trailingErr, isStdErr: true) }

        let (finalOut, finalErr) = capture.snapshot()

        return CommandResult(
            exitCode: process.terminationStatus,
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

enum ZshHookGenerator {
    static func script(
        thresholdSeconds: Int = 3,
        agentThresholdSeconds: Int = 1,
        enabledTerminals: Set<TerminalAppKind> = Set(TerminalAppKind.allCases),
        ignoredCommands: [String] = NotchFlowSettings.defaultIgnoredCommands
    ) -> String {
        let termProgramPatterns = enabledTerminals
            .flatMap(\.termProgramValues)
            .sorted()
            .joined(separator: "|")
        let termGuard: String
        if termProgramPatterns.isEmpty {
            termGuard = "return 0"
        } else {
            let kittyCheck = enabledTerminals.contains(.kitty) ? " || [[ -n \"$KITTY_WINDOW_ID\" ]]" : ""
            termGuard = """
            case "$TERM_PROGRAM" in
              \(termProgramPatterns)) ;;
              *) [[ -n "$ITERM_SESSION_ID" ]] && true\(kittyCheck) || return 0 ;;
            esac
            """
        }

        var ignorePatterns = ["notchflow*"]
        for raw in ignoredCommands {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let escaped = cleaned
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            ignorePatterns.append("\"\(escaped)\"|\"\(escaped) \"*")
        }
        let ignoreCasePattern = ignorePatterns.joined(separator: "|")

        return """
        # NotchFlow Multi-Terminal (Zsh) integration — raw terminal command sync
        \(termGuard)

        typeset -g __nf_cmd=""
        typeset -g __nf_id=""
        typeset -g __nf_brand=""
        typeset -g __nf_start=0
        typeset -g __nf_timer_pid=""
        typeset -g __nf_threshold=\(max(0, thresholdSeconds))
        typeset -g __nf_agent_threshold=\(max(0, agentThresholdSeconds))

        __nf_detect_brand() {
          local cmd="$1"
          local word=""
          for w in ${=cmd}; do
            [[ "$w" == *=* && "$w" != -* ]] && continue
            word="${w:t:l}"
            break
          done
          case "$word" in
            claude|claude-code)      echo "claude:native" ;;
            grok|grok-build)         echo "grok:native" ;;
            pi|pi-agent)
              if [[ -f "$HOME/.pi/agent/extensions/notchflow.ts" ]]; then
                echo "pi:native"
              else
                echo "pi:shell"
              fi
              ;;
            codex|codex-cli)
              if [[ -f "$HOME/.codex/hooks.json" ]] && grep -q "hook-bridge codex" "$HOME/.codex/hooks.json" 2>/dev/null; then
                echo "codex:native"
              else
                echo "codex:shell"
              fi
              ;;
            antigravity|agy)
              if [[ -f "$HOME/.gemini/config/hooks.json" ]] && grep -q "hook-bridge antigravity" "$HOME/.gemini/config/hooks.json" 2>/dev/null; then
                echo "antigravity:native"
              else
                echo "antigravity:shell"
              fi
              ;;
            deepseek|deepseek-cli)   echo "deepseek:shell" ;;
            node|npm|pnpm|yarn|npx|tsx|ts-node|bun|vite|next|nuxt|vitest|jest)
                                     echo "node:shell" ;;
            go|gofmt|golangci-lint|dlv)
                                     echo "go:shell" ;;
            cargo|rustc|rustup|rustfmt)
                                     echo "rust:shell" ;;
            *)                       echo "terminal:shell" ;;
          esac
        }

        __nf_preexec() {
          local cmd="$1"
          case "$cmd" in
            \(ignoreCasePattern))
              __nf_cmd=""
              return
              ;;
          esac

          local detected="$(__nf_detect_brand "$cmd")"
          local brand="${detected%%:*}"
          local adapter="${detected##*:}"

          # Grok Build and Claude Code report live tool events via native hooks
          if [[ "$adapter" == "native" ]]; then
            __nf_cmd=""
            return
          fi

          __nf_cmd="$cmd"
          __nf_brand="$brand"
          # Reuse one stable workflow ID aligned with TTY discovery (term-tty-ttysXXX) so commands run in an
          # already-discovered terminal tab merge seamlessly into the same tab.
          local tty_short="${TTY:t}"
          if [[ -n "$tty_short" ]]; then
            __nf_id="term-tty-${tty_short}"
          else
            local pane_key="${ITERM_SESSION_ID:-shell-$$}"
            pane_key="${pane_key//[^a-zA-Z0-9_-]/_}"
            __nf_id="term-${pane_key}"
          fi
          __nf_start=$EPOCHSECONDS

          local dir=""
          if [[ "$PWD" != "$HOME" ]]; then
            dir="${PWD:t}"
          fi
          local short_cmd="${cmd[1,32]}"
          local delay="$__nf_threshold"
          if [[ "$brand" == "codex" || "$brand" == "pi" || "$brand" == "antigravity" || "$brand" == "deepseek" ]]; then
            delay="$__nf_agent_threshold"
          fi

          (
            sleep "$delay"
            if [[ -n "$dir" ]]; then
              command notchflow start \\
                --id "$__nf_id" \\
                --title "$short_cmd" \\
                --subtitle "$dir" \\
                --brand "$brand" \\
                --mode activity \\
                --action "$short_cmd" \\
                --detail "$cmd" >/dev/null 2>&1
            else
              command notchflow start \\
                --id "$__nf_id" \\
                --title "$short_cmd" \\
                --brand "$brand" \\
                --mode activity \\
                --action "$short_cmd" \\
                --detail "$cmd" >/dev/null 2>&1
            fi
          ) &!
          __nf_timer_pid=$!
        }

        __nf_precmd() {
          local exit_code=$?
          if [[ -n "$__nf_timer_pid" ]]; then
            kill "$__nf_timer_pid" 2>/dev/null
            __nf_timer_pid=""
          fi
          if [[ -n "$__nf_cmd" ]]; then
            local elapsed=$(( EPOCHSECONDS - __nf_start ))
            local min_wait="$__nf_threshold"
            if [[ "$__nf_brand" == "codex" || "$__nf_brand" == "pi" || "$__nf_brand" == "antigravity" || "$__nf_brand" == "deepseek" ]]; then
              min_wait="$__nf_agent_threshold"
            fi
            if (( elapsed >= min_wait )); then
              if (( exit_code == 0 )); then
                (command notchflow finish --id "$__nf_id" >/dev/null 2>&1 &)
              else
                (command notchflow fail --id "$__nf_id" --message "exit ${exit_code}" >/dev/null 2>&1 &)
              fi
            fi
            __nf_cmd=""
            __nf_brand=""
          fi
        }

        autoload -Uz add-zsh-hook
        zmodload zsh/datetime 2>/dev/null
        add-zsh-hook preexec __nf_preexec
        add-zsh-hook precmd __nf_precmd
        """
    }
}
