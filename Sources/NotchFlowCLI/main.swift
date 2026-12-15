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
        let parsed = parseFlags(rest)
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
                    throw CLIError.invalidArgument("Invalid --status '\(rawStatus)'. Expected pending|running|succeeded|failed|skipped")
                }
                status = s
            } else {
                status = nil
            }
            let progress: Double?
            if let rawProgress = parsed.options["progress"] {
                guard let p = Double(rawProgress) else {
                    throw CLIError.invalidArgument("Invalid --progress '\(rawProgress)'")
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
            if let file = parsed.options["file"] {
                let code = try WorkflowRunner.runFromFile(path: file, socketPath: socketPath)
                if code != 0 { exit(code) }
                return
            }
            let stepArgs = parsed.repeated["step", default: []]
            if !stepArgs.isEmpty {
                let title = parsed.options["title"] ?? "终端工作流"
                let code = try WorkflowRunner.runInline(
                    title: title,
                    subtitle: parsed.options["subtitle"],
                    icon: parsed.options["icon"],
                    accentColor: parsed.options["accent"],
                    stepSpecs: stepArgs,
                    socketPath: socketPath
                )
                if code != 0 { exit(code) }
                return
            }
            // Allow `notchflow run -- <any shell command>` or `notchflow run <command...>`
            let cmdTokens: [String]
            if let sep = rest.firstIndex(of: "--") {
                cmdTokens = Array(rest[rest.index(after: sep)...])
            } else {
                cmdTokens = parsed.positionals
            }
            guard !cmdTokens.isEmpty else {
                throw CLIError.missingArgument("Usage: notchflow run --file <workflow.json> | --step \"名称:命令\" ... | -- <command>")
            }
            let code = try WorkflowRunner.wrapSingleCommand(
                title: parsed.options["title"],
                command: cmdTokens.joined(separator: " "),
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
            print(ZshHookGenerator.script(thresholdSeconds: threshold, agentThresholdSeconds: agentThreshold))

        case "hook-bridge":
            let rawBrand = parsed.positionals.first ?? "grok"
            let brand = BrandKind(rawValue: rawBrand) ?? .terminal
            HookBridge.handle(brand: brand, socketPath: socketPath)

        case "integrate":
            try handleIntegrate(args: parsed.positionals)

        case "raw":
            try forwardRawStdin(socketPath: socketPath)

        case "demo":
            try runDemo(socketPath: socketPath)

        default:
            throw CLIError.invalidArgument("Unknown command '\(command)'. Run 'notchflow help'.")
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
                throw CLIError.invalidArgument("Unknown target '\(targetArg)'. Use: all | iterm2-zsh | grok | claude | pi")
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
                throw CLIError.invalidArgument("Unknown target '\(targetArg)'. Use: all | iterm2-zsh | grok | claude | pi")
            }

        default:
            throw CLIError.invalidArgument("Usage: notchflow integrate <status|install|uninstall> [all|iterm2-zsh|grok|claude|pi]")
        }
    }

    private static func runDemo(socketPath: String) throws {
        let client = UnixSocketClient(socketPath: socketPath)
        try client.connect()
        defer { client.disconnect() }

        let deployId = "cli-deploy-\(Int.random(in: 100...999))"
        let trainId = "cli-sync-\(Int.random(in: 100...999))"

        print("Streaming concurrent demo workflows to \(socketPath)...")

        _ = try client.send(.start(workflow: WorkflowDefinition(
            id: deployId,
            title: "发布生产环境",
            subtitle: "release/v2.4.0",
            icon: "shippingbox.fill",
            accentColor: "#00D2FF",
            autoDismissSeconds: nil,
            steps: [
                WorkflowStepDefinition(id: "build", title: "构建产物", detail: "Swift Release", weight: 1.0),
                WorkflowStepDefinition(id: "test", title: "运行测试", detail: "64 个用例", weight: 1.8),
                WorkflowStepDefinition(id: "upload", title: "推送镜像", detail: "registry.local", weight: 1.5),
                WorkflowStepDefinition(id: "rollout", title: "滚动发布", detail: "10 Pods", weight: 1.0)
            ]
        )))

        usleep(450_000)
        _ = try client.send(.step(workflowId: deployId, stepId: "build", status: .running, progress: 0.4, detail: "编译核心模块...", title: nil))
        usleep(700_000)
        _ = try client.send(.step(workflowId: deployId, stepId: "build", status: .succeeded, progress: 1.0, detail: "产物 14.2 MB", title: nil))
        _ = try client.send(.step(workflowId: deployId, stepId: "test", status: .running, progress: 0.3, detail: "通过 20/64", title: nil))

        _ = try client.send(.start(workflow: WorkflowDefinition(
            id: trainId,
            title: "数据管道同步",
            subtitle: "warehouse -> analytics",
            icon: "arrow.triangle.2.circlepath.circle.fill",
            accentColor: "#7D7AFF",
            autoDismissSeconds: nil,
            steps: [
                WorkflowStepDefinition(id: "extract", title: "增量拉取", detail: "48,200 行", weight: 1.0, status: .running, progress: 0.5),
                WorkflowStepDefinition(id: "transform", title: "清洗转换", weight: 1.5),
                WorkflowStepDefinition(id: "load", title: "写入分析库", weight: 1.0)
            ]
        )))

        usleep(800_000)
        _ = try client.send(.step(workflowId: deployId, stepId: "test", status: .running, progress: 0.85, detail: "通过 55/64", title: nil))
        _ = try client.send(.step(workflowId: trainId, stepId: "extract", status: .succeeded, progress: 1.0, detail: "48,200 行完成", title: nil))
        _ = try client.send(.step(workflowId: trainId, stepId: "transform", status: .running, progress: 0.5, detail: "parquet 分区中", title: nil))

        usleep(850_000)
        _ = try client.send(.step(workflowId: deployId, stepId: "test", status: .succeeded, progress: 1.0, detail: "64/64 全部通过", title: nil))
        _ = try client.send(.step(workflowId: deployId, stepId: "upload", status: .running, progress: 0.55, detail: "上传层 3/5", title: nil))
        _ = try client.send(.step(workflowId: trainId, stepId: "transform", status: .succeeded, progress: 1.0, detail: "校验通过", title: nil))
        _ = try client.send(.step(workflowId: trainId, stepId: "load", status: .running, progress: 0.6, detail: "批量提交中", title: nil))

        usleep(900_000)
        _ = try client.send(.step(workflowId: deployId, stepId: "upload", status: .succeeded, progress: 1.0, detail: "digest 已确认", title: nil))
        _ = try client.send(.step(workflowId: deployId, stepId: "rollout", status: .running, progress: 0.7, detail: "7/10 Pod 就绪", title: nil))
        _ = try client.send(.finish(workflowId: trainId, message: "数据同步完成"))

        usleep(900_000)
        _ = try client.send(.finish(workflowId: deployId, message: "v2.4.0 发布成功"))
        print("Demo finished.")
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

    private static func parseFlags(_ args: [String]) -> ParsedFlags {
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
                if index + 1 < args.count {
                    let value = args[index + 1]
                    options[key] = value
                    repeated[key, default: []].append(value)
                    index += 2
                    continue
                }
            } else {
                positionals.append(token)
            }
            index += 1
        }
        return ParsedFlags(options: options, repeated: repeated, positionals: positionals)
    }

    private static func printUsage() {
        print("""
        notchflow — Lightweight IPC CLI & Terminal Runner for NotchFlow Dynamic Island

        USAGE:
          notchflow ping
          notchflow demo
          notchflow run --file <workflow.json>
          notchflow run --title <title> --step "编译:swift build" --step "测试:swift test"
          notchflow run [--title <title>] -- <any shell command>
          notchflow shell-hook zsh [--threshold <seconds>]
          notchflow start --id <id> --title <title> [--subtitle <text>] [--icon <sf-symbol>] [--accent <#RRGGBB>] [--dismiss <sec>] (--step <id:title[:weight]> ... | --steps-json <json> | --file <workflow.json>)
          notchflow step --id <workflowId> --step <stepId> [--status pending|running|succeeded|failed|skipped] [--progress 0..1] [--detail <text>] [--title <text>]
          notchflow upsert-steps --id <workflowId> (--step <id:title[:weight]> ... | --steps-json <json>)
          notchflow finish --id <workflowId> [--message <text>]
          notchflow fail --id <workflowId> [--message <text>]
          notchflow cancel --id <workflowId> [--message <text>]
          notchflow dismiss --id <workflowId>
          notchflow raw < events.ndjson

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
