import Foundation
import NotchFlowCore

@main
struct NotchFlowCLI {
    static func main() {
        do {
            try run(arguments: Array(CommandLine.arguments.dropFirst()))
        } catch {
            fputs("notchflow error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func run(arguments: [String]) throws {
        guard let command = arguments.first else {
            printUsage()
            return
        }

        let rest = Array(arguments.dropFirst())
        let parsed = try parseFlags(rest, wrappingCommand: command == "run")
        let socketPath = parsed.options["socket"] ?? NotchFlowIPC.defaultSocketPath

        switch command {
        case "help", "-h", "--help":
            printUsage()

        case "ping":
            let resp = try UnixSocketClient.sendOnce(.ping, socketPath: socketPath)
            let version = resp?.protocolVersion ?? NotchFlowIPC.protocolVersion
            let active = resp?.activeCount ?? 0
            print("ok (protocol v\(version), active workflows: \(active))")

        case "start":
            if let jsonFile = parsed.options["file"] {
                let data = try Data(contentsOf: URL(fileURLWithPath: jsonFile))
                let def = try JSONDecoder().decode(WorkflowDefinition.self, from: data)
                _ = try UnixSocketClient.sendOnce(.start(workflow: def), socketPath: socketPath)
                return
            }

            let id = try requireOption("id", from: parsed)
            let title = try requireOption("title", from: parsed)
            let mode = parsed.options["mode"].flatMap(TaskMode.init(rawValue:))
            let brand = parsed.options["brand"].flatMap(BrandKind.init(rawValue:))
            let steps: [WorkflowStepDefinition]
            if let stepsJSON = parsed.options["steps-json"] {
                guard let data = stepsJSON.data(using: .utf8) else {
                    throw CLIError.invalidArgument("--steps-json must be valid UTF-8 JSON")
                }
                steps = try JSONDecoder().decode([WorkflowStepDefinition].self, from: data)
            } else if !parsed.repeated["step", default: []].isEmpty {
                steps = try parsed.repeated["step", default: []].map { raw in
                    try parseCompactStep(raw)
                }
            } else if mode == .activity || parsed.options["action"] != nil {
                steps = []
            } else {
                throw CLIError.missingArgument("Provide at least one --step id:title[:weight], or use --mode activity [--action <text>], or --file")
            }

            let definition = WorkflowDefinition(
                id: id,
                title: title,
                subtitle: parsed.options["subtitle"],
                icon: parsed.options["icon"],
                brand: brand,
                mode: mode,
                accentColor: parsed.options["accent"],
                autoDismissSeconds: parsed.options["dismiss"].flatMap(Double.init),
                currentAction: parsed.options["action"],
                currentDetail: parsed.options["detail"],
                steps: steps
            )
            _ = try UnixSocketClient.sendOnce(.start(workflow: definition), socketPath: socketPath)

        case "activity":
            let workflowId = try requireOption("id", from: parsed)
            let action = try requireOption("action", from: parsed)
            let status = parsed.options["status"].flatMap(StepStatus.init(rawValue:))
            let attention = parsed.options["attention"].flatMap(AttentionKind.init(rawValue:))
            if parsed.options["status"] != nil && status == nil {
                throw CLIError.invalidArgument("Invalid --status. Expected running|waitingForInput|succeeded|failed")
            }
            if parsed.options["attention"] != nil && attention == nil {
                throw CLIError.invalidArgument("Invalid --attention. Expected permission|question|confirmation")
            }
            _ = try UnixSocketClient.sendOnce(
                .activity(
                    workflowId: workflowId,
                    entryId: parsed.options["entry"],
                    action: action,
                    detail: parsed.options["detail"],
                    status: status,
                    attentionKind: attention
                ),
                socketPath: socketPath
            )

        case "step":
            let workflowId = try requireOption("id", from: parsed)
            let stepId = try requireOption("step", from: parsed)
            let status: StepStatus?
            if let rawStatus = parsed.options["status"] {
                guard let s = StepStatus(rawValue: rawStatus) else {
                    throw CLIError.invalidArgument("Invalid --status '\(rawStatus)'. Expected pending|running|waitingForInput|succeeded|failed|skipped")
                }
                status = s
            } else {
                status = nil
            }
            let progress: Double?
            if let rawProgress = parsed.options["progress"] {
                guard let p = Double(rawProgress), p.isFinite, (0...1).contains(p) else {
                    throw CLIError.invalidArgument("Invalid --progress '\(rawProgress)'. Expected a fraction from 0 to 1")
                }
                progress = p
            } else {
                progress = nil
            }
            let req = IPCRequest.step(
                workflowId: workflowId,
                stepId: stepId,
                status: status,
                progress: progress,
                detail: parsed.options["detail"],
                title: parsed.options["title"]
            )
            _ = try UnixSocketClient.sendOnce(req, socketPath: socketPath)

        case "upsert-steps":
            let workflowId = try requireOption("id", from: parsed)
            let steps: [WorkflowStepDefinition]
            if let stepsJSON = parsed.options["steps-json"] {
                guard let data = stepsJSON.data(using: .utf8) else {
                    throw CLIError.invalidArgument("--steps-json must be valid UTF-8")
                }
                steps = try JSONDecoder().decode([WorkflowStepDefinition].self, from: data)
            } else if !parsed.repeated["step", default: []].isEmpty {
                steps = try parsed.repeated["step", default: []].map { try parseCompactStep($0) }
            } else {
                throw CLIError.missingArgument("Provide --step or --steps-json")
            }
            _ = try UnixSocketClient.sendOnce(.upsertSteps(workflowId: workflowId, steps: steps), socketPath: socketPath)

        case "finish":
            let workflowId = try requireOption("id", from: parsed)
            _ = try UnixSocketClient.sendOnce(
                .finish(workflowId: workflowId, message: parsed.options["message"]),
                socketPath: socketPath
            )

        case "fail":
            let workflowId = try requireOption("id", from: parsed)
            _ = try UnixSocketClient.sendOnce(
                .fail(workflowId: workflowId, message: parsed.options["message"]),
                socketPath: socketPath
            )

        case "cancel":
            let workflowId = try requireOption("id", from: parsed)
            _ = try UnixSocketClient.sendOnce(
                .cancel(workflowId: workflowId, message: parsed.options["message"]),
                socketPath: socketPath
            )

        case "dismiss":
            let workflowId = try requireOption("id", from: parsed)
            _ = try UnixSocketClient.sendOnce(.dismiss(workflowId: workflowId), socketPath: socketPath)

        case "run":
            let sources = [parsed.options["file"] != nil, parsed.options["step"] != nil, !parsed.positionals.isEmpty]
            guard sources.filter({ $0 }).count <= 1 else {
                throw CLIError.invalidArgument("Choose one of --file, --step, or a command")
            }
            if let file = parsed.options["file"] {
                let code = try WorkflowRunner.runFromFile(path: file, socketPath: socketPath)
                if code != 0 { exit(code) }
                return
            }
            let stepArgs = parsed.repeated["step", default: []]
            if !stepArgs.isEmpty {
                let code = try WorkflowRunner.runInline(
                    title: parsed.options["title"],
                    subtitle: parsed.options["subtitle"],
                    icon: parsed.options["icon"],
                    accentColor: parsed.options["accent"],
                    stepSpecs: stepArgs,
                    socketPath: socketPath
                )
                if code != 0 { exit(code) }
                return
            }
            let cmdTokens = parsed.positionals
            guard let executable = cmdTokens.first, !executable.isEmpty else {
                throw CLIError.missingArgument("Usage: notchflow run --file <workflow.json> | --step \"title:command\" ... | -- <command>")
            }
            let code = try WorkflowRunner.wrapSingleCommand(
                title: parsed.options["title"],
                arguments: cmdTokens,
                socketPath: socketPath
            )
            if code != 0 { exit(code) }

        case "shell-hook":
            let shell = parsed.positionals.first ?? "zsh"
            guard shell == "zsh" else {
                throw CLIError.invalidArgument("Currently supported shell hooks: zsh")
            }
            let saved = SettingsRepository.load()
            let threshold = parsed.options["threshold"].flatMap(Int.init) ?? saved.terminalDurationThresholdSeconds
            let agentThreshold = parsed.options["agent-threshold"].flatMap(Int.init) ?? saved.agentDurationThresholdSeconds
            print(ZshHookGenerator.script(
                thresholdSeconds: threshold,
                agentThresholdSeconds: agentThreshold,
                followTerminalThreshold: parsed.options["threshold"] == nil,
                followAgentThreshold: parsed.options["agent-threshold"] == nil,
                enabledTerminals: saved.enabledTerminalSet,
                ignoredCommands: saved.ignoredCommands
            ))

        case "hook-bridge":
            let rawBrand = parsed.positionals.first ?? "grok"
            let desktop = rawBrand == IntegrationTarget.grokDesktop.rawValue
            let brand = desktop ? BrandKind.grok : (BrandKind(rawValue: rawBrand) ?? .terminal)
            HookBridge.handle(brand: brand, socketPath: socketPath, grokDesktop: desktop)

        case "integrate":
            try handleIntegrate(args: parsed.positionals)

        case "setup":
            try handleSetup()

        case "cache":
            guard rest == ["prune"] || rest == ["clear"] else {
                throw CLIError.invalidArgument("Usage: notchflow cache <prune|clear>")
            }
            let removed = try HookSessionCache.prune(maxInactive: rest == ["clear"] ? 0 : 500)
            print("Removed \(removed) inactive Hook session(s).")

        case "doctor":
            try handleDoctor(socketPath: socketPath)

        case "raw":
            try forwardRawStdin(socketPath: socketPath)

        default:
            throw CLIError.invalidArgument("Unknown command '\(command)'. Run 'notchflow help'.")
        }
    }

    private static func handleSetup() throws {
        let currentBinary = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
        try IntegrationManager.ensureCLISymlink(targetBinaryPath: currentBinary)
        print("✓ Linked CLI at \(IntegrationManager.cliLinkPath)")
        let logs = try IntegrationManager.installDetectedAll(cliBinaryPath: currentBinary)
        if logs.isEmpty {
            print("No detected integrations require setup.")
        } else {
            for line in logs {
                print("✓ \(line)")
            }
        }
    }

    private static func handleDoctor(socketPath: String) throws {
        print("NotchFlow Doctor:")
        if let resp = try? UnixSocketClient.sendOnce(.ping, socketPath: socketPath) {
            let version = resp.protocolVersion ?? NotchFlowIPC.protocolVersion
            let active = resp.activeCount ?? 0
            print("  [OK]   App IPC socket reachable (\(socketPath), v\(version), active: \(active))")
        } else {
            print("  [WARN] NotchFlow.app is not running or IPC socket is unreachable (\(socketPath))")
        }
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: IntegrationManager.cliLinkPath) {
            print("  [OK]   CLI symlink ready (\(IntegrationManager.cliLinkPath))")
        } else {
            print("  [WARN] CLI symlink missing at \(IntegrationManager.cliLinkPath) — run `notchflow setup`")
        }
        for item in IntegrationManager.statusAll() {
            let state = item.installed ? (item.target == .deepseek ? "BUNDLE READY" : "ON") : (item.detected ? "OFF (detected)" : "not found")
            print("  [\(state.padding(toLength: 14, withPad: " ", startingAt: 0))] \(item.target.rawValue): \(item.detail)")
            if item.target.isNativeHook && (item.detected || item.installed) {
                print("      \(item.target.capabilities)")
                if item.installed { print("      \(item.receiptSummary(chinese: false))") }
            }
        }
    }

    private static func handleIntegrate(args: [String]) throws {
        let sub = args.first ?? "status"
        let currentBinary = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path

        switch sub {
        case "status":
            print("NotchFlow Integration Status:")
            for item in IntegrationManager.statusAll() {
                let mark = item.installed ? "[ON] " : "[OFF]"
                let hostState = item.detected ? "detected" : "not found"
                print("  \(mark) \(item.target.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0))  [\(hostState)] \(item.target.displayName) — \(item.detail)")
            }

        case "install":
            let targetArg = args.count > 1 ? args[1] : "all"
            if targetArg == "all" {
                for line in try IntegrationManager.installAll(cliBinaryPath: currentBinary) {
                    print("✓ \(line)")
                }
            } else if let target = IntegrationTarget(rawValue: targetArg) {
                print("✓ \(try IntegrationManager.install(target: target, cliBinaryPath: currentBinary))")
            } else {
                throw CLIError.invalidArgument("Unknown target '\(targetArg)'. Use: all | iterm2-zsh | grok | claude | pi | antigravity | codex")
            }

        case "uninstall":
            let targetArg = args.count > 1 ? args[1] : "all"
            if targetArg == "all" {
                for target in IntegrationTarget.allCases {
                    print("✓ \(try IntegrationManager.uninstall(target: target))")
                }
            } else if let target = IntegrationTarget(rawValue: targetArg) {
                print("✓ \(try IntegrationManager.uninstall(target: target))")
            } else {
                throw CLIError.invalidArgument("Unknown target '\(targetArg)'. Use: all | iterm2-zsh | grok | claude | pi | antigravity | codex")
            }

        default:
            throw CLIError.invalidArgument("Usage: notchflow integrate <status|install|uninstall> [all|iterm2-zsh|grok|grok-desktop|deepseek|claude|pi|antigravity|codex]")
        }
    }

    private static func forwardRawStdin(socketPath: String) throws {
        let client = UnixSocketClient(socketPath: socketPath)
        try client.connect()
        defer { client.disconnect() }

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            let req = try NDJSONCodec.decodeLine(IPCRequest.self, from: data)
            _ = try client.send(req)
        }
    }

    private static func parseCompactStep(_ raw: String) throws -> WorkflowStepDefinition {
        let parts = raw.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw CLIError.invalidArgument("Invalid --step '\(raw)'. Expected format id:title[:weight]")
        }
        let weight = parts.count == 3 ? Double(parts[2]) : nil
        return WorkflowStepDefinition(id: parts[0], title: parts[1], weight: weight)
    }

    private static func requireOption(_ key: String, from parsed: ParsedFlags) throws -> String {
        guard let value = parsed.options[key], !value.isEmpty else {
            throw CLIError.missingArgument("Missing required option --\(key)")
        }
        return value
    }

    private static func parseFlags(_ args: [String], wrappingCommand: Bool) throws -> ParsedFlags {
        var options: [String: String] = [:]
        var repeated: [String: [String]] = [:]
        var positionals: [String] = []
        var index = 0
        while index < args.count {
            let token = args[index]
            if token == "--" {
                positionals.append(contentsOf: args[(index + 1)...])
                break
            }
            if token.hasPrefix("--") {
                let key = String(token.dropFirst(2))
                if wrappingCommand && !["file", "step", "title", "subtitle", "icon", "accent", "socket"].contains(key) {
                    throw CLIError.invalidArgument("Unknown run option --\(key)")
                }
                guard index + 1 < args.count, args[index + 1] != "--" else {
                    throw CLIError.missingArgument("Missing value for --\(key)")
                }
                let value = args[index + 1]
                options[key] = value
                repeated[key, default: []].append(value)
                index += 2
            } else if wrappingCommand {
                // All tokens from the executable onwards belong to the child.
                positionals.append(contentsOf: args[index...])
                break
            } else {
                positionals.append(token)
                index += 1
            }
        }
        return ParsedFlags(options: options, repeated: repeated, positionals: positionals)
    }

    private static func printUsage() {
        print("""
        notchflow — Connect AI coding agents and track requests from the MacBook notch

        USAGE:
          notchflow setup
          notchflow doctor
          notchflow cache <prune|clear>
          notchflow ping
          notchflow integrate <status|install|uninstall> [all|iterm2-zsh|grok|grok-desktop|deepseek|claude|pi|antigravity|codex]
          notchflow run [--title <title>] -- <executable> [args...]
          notchflow shell-hook zsh [--threshold <seconds>] [--agent-threshold <seconds>]

        ADVANCED — SCRIPT PROGRESS (Workflow, IPC v2)
          notchflow run --file <commands.json>
          notchflow run --title <title> --step "Build:swift build" --step "Test:swift test"
          notchflow start --file <definition.json>
          notchflow start --id <id> --title <title> --mode activity [--brand <brand>] [--action <text>]
          notchflow start --id <id> --title <title> [--subtitle <text>] [--icon <sf-symbol>] [--accent <#RRGGBB>] [--dismiss <sec>] (--step <id:title[:weight]> ... | --steps-json <json>)
          notchflow step --id <workflowId> --step <stepId> [--status pending|running|waitingForInput|succeeded|failed|skipped] [--progress 0..1] [--detail <text>] [--title <text>]
          notchflow activity --id <workflowId> --action <text> [--detail <text>] [--status running|waitingForInput|succeeded|failed] [--attention permission|question|confirmation]
          notchflow upsert-steps --id <workflowId> (--step <id:title[:weight]> ... | --steps-json <json>)
          notchflow finish --id <workflowId> [--message <text>]
          notchflow fail --id <workflowId> [--message <text>]
          notchflow cancel --id <workflowId> [--message <text>]
          notchflow dismiss --id <workflowId>
          notchflow raw < events.ndjson

          run --step and run --file execute trusted shell commands.
          start and step report state only. Omit --progress when unmeasured.

        OPTIONS:
          --socket <path>   Override Unix domain socket path (default: $NOTCHFLOW_SOCKET or ~/Library/Caches/NotchFlow/ipc.sock)
        """)
    }
}

private struct ParsedFlags {
    let options: [String: String]
    let repeated: [String: [String]]
    let positionals: [String]
}

private enum CLIError: Error, LocalizedError {
    case missingArgument(String)
    case invalidArgument(String)

    var errorDescription: String? {
        switch self {
        case .missingArgument(let msg), .invalidArgument(let msg):
            return msg
        }
    }
}
