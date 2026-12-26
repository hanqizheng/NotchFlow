import Foundation

public struct DeepSeekAdapter: AgentAdapter, NativeHookInstallable {
    public let brand = BrandKind.deepseek
    public let integrationTarget = IntegrationTarget.deepseek
    public init() {}

    public func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation {
        var observation = AgentTabObservation()
        if let match = AgentParsingHelpers.findMatchingHookSessionState(brand: brand, context: context) {
            observation.workflowId = match.state.workflowId
            observation.applyHookState(match.state, now: context.now)
        }
        return observation
    }

    public func normalizeHook(event raw: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        guard let session = raw["session"] as? String, !session.isEmpty,
            let turn = raw["turn"] as? Int, turn >= 0,
            raw["parentSession"] == nil, let type = raw["type"] as? String
        else { return .ignored() }
        let prompt = String(turn)
        let id = raw["id"] as? String
        let event: NormalizedHookEvent
        switch type {
        case "turn/start":
            event = .turnStarted(prompt: nil, promptId: prompt, onlyIfNotStarted: false)
        case "approval/asked", "question":
            guard let id, !id.isEmpty else { return .ignored() }
            let question = type == "question"
            event = .attentionRequested(
                entryId: id, action: question ? "AskUserQuestion" : "Permission",
                detail: nil, kind: question ? .question : .permission, prompt: nil)
        case "approval/decided", "answered":
            guard let id, !id.isEmpty else { return .ignored() }
            if ["rejected", "cancelled"].contains(raw["outcome"] as? String ?? "") {
                event = .turnCancelled(message: nil, promptId: prompt)
            } else {
                event = .attentionResolved(entryId: id, action: "DeepSeek", detail: nil, isIdle: false)
            }
        case "turn/end":
            switch raw["reason"] as? String {
            case "completed": event = .turnFinished(summary: nil, promptId: prompt)
            case "error", "max-tokens": event = .turnFailed(message: nil, promptId: prompt)
            case "aborted", "blocked", "interrupted": event = .turnCancelled(message: nil, promptId: prompt)
            default: return .ignored()
            }
        default: return .ignored()
        }
        return HookNormalizationResult(
            sessionId: session, workspaceRoot: raw["cwd"] as? String,
            event: event, promptId: prompt)
    }

    static let directory = ".local/share/notchflow/dsh"
    public func hookConfigPath(in homeDir: URL) -> String {
        homeDir.appendingPathComponent(Self.directory + "/index.js").path
    }

    // User profiles are explicitly selected by the user. Do not invoke a package
    // manager or silently change the composition of unrelated dsh profiles.
    static let files = [
        "package.json": """
        {"name":"dsh-notchflow","version":"0.5.0","type":"module","main":"index.js",
         "files":["index.js","cordis.patch.yml"],"dsh":{"bundle":{"patch":"./cordis.patch.yml"}}}
        """,
        "cordis.patch.yml": "- insert:\n    - id: notchflow\n      name: dsh-notchflow\n",
        "index.js": plugin,
    ]

    public func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem {
        let detected =
            IntegrationManager.findExecutable(names: ["dsh"], homeDir: context.homeDir)
            ?? HostAppKind.deepseekHarness.appPaths.first(where: FileManager.default.fileExists(atPath:))
        let dir = context.homeDir.appendingPathComponent(Self.directory)
        let ready = Self.files.allSatisfy { name, contents in
            (try? IntegrationFile(dir.appendingPathComponent(name).path).text()) == contents
        }
        return IntegrationStatusItem(
            target: .deepseek, detected: detected != nil, installed: ready,
            detail: ready ? "Bundle ready · dsh plugin --profile <name> add ~/\(Self.directory)" : "Plugin not staged",
            detectedPath: detected)
    }

    private func update(_ context: IntegrationInstallContext, install: Bool) throws {
        let dir = context.homeDir.appendingPathComponent(Self.directory)
        let files = try Self.files.map { name, contents in
            let file = try IntegrationFile(dir.appendingPathComponent(name).path)
            if let old = try file.text(), old != contents { throw file.invalidFormat() }
            return (file, contents)
        }
        for (file, contents) in files {
            if install { try file.write(Data(contents.utf8)) } else { try file.delete() }
        }
    }

    public func installIntegration(context: IntegrationInstallContext) throws -> String {
        try update(context, install: true)
        return "DeepSeek Harness · dsh plugin --profile <name> add ~/\(Self.directory)"
    }

    public func uninstallIntegration(context: IntegrationInstallContext) throws -> String {
        try update(context, install: false)
        return "DeepSeek Harness · dsh plugin --profile <name> remove dsh-notchflow"
    }

    static let plugin = #"""
        import { spawn } from 'node:child_process'
        import { existsSync } from 'node:fs'
        import { homedir } from 'node:os'
        import { join } from 'node:path'
        export const name = 'notchflow'
        export function apply(ctx) {
          const sessions = new Map()
          const cli = join(homedir(), '.local/bin/notchflow')
          const enabled = join(homedir(), '.local/share/notchflow/dsh/index.js')
          let queue = Promise.resolve()
          function send(s, type, fields = {}) {
            const line = JSON.stringify({session:s.id, cwd:s.cwd, turn:s.turn, type, ...fields})
            queue = queue.then(() => new Promise(resolve => {
              if (!existsSync(enabled)) return resolve()
              const child = spawn(cli, ['hook-bridge', 'deepseek'], {
                stdio:['pipe','ignore','ignore'], timeout:2000
              })
              child.on('error', resolve)
              child.on('close', resolve)
              child.stdin.on('error', () => {})
              child.stdin.end(line)
            })).catch(() => {})
          }
          function finish(session, reason) {
            const s = sessions.get(session)
            if (!s) return
            for (const timer of s.timers.values()) clearTimeout(timer)
            sessions.delete(session)
            send(s, 'turn/end', {reason})
          }
          ctx.on('session/disposed', session => finish(session, 'interrupted'))
          ctx.on('session/event', (session, {type, data}) => {
            if (!data || session.header.parentSession) return
            if (type === 'turn/start') {
              if (sessions.get(session)?.turn === data.turn) return
              finish(session, 'interrupted')
              const s = {id:session.header.id, cwd:session.header.cwd, turn:data.turn,
                timers:new Map(), pending:new Map()}
              sessions.set(session, s)
              return send(s, type)
            }
            const s = sessions.get(session)
            if (!s || (data.turn != null && data.turn !== s.turn)) return
            if (type === 'turn/end') return finish(session, data.reason?.kind)
            function wait(id, event) {
              if (s.pending.has(id)) return
              s.pending.set(id, event)
              if (s.pending.size === 1) send(s, event, {id})
            }
            function resume(id, event, outcome) {
              const first = s.pending.keys().next().value
              if (!s.pending.delete(id) || first !== id) return
              const next = s.pending.keys().next().value
              if (next) send(s, s.pending.get(next), {id:next})
              else send(s, event, {id, outcome})
            }
            if (type === 'approval/asked' && !s.timers.has(data.id)) {
              s.timers.set(data.id, setTimeout(() => {
                s.timers.delete(data.id)
                wait(data.id, type)
              }, 600))
            } else if (type === 'approval/decided') {
              clearTimeout(s.timers.get(data.id))
              s.timers.delete(data.id)
              resume(data.id, type, data.outcome)
            } else if (type === 'tool/call' && data.name === 'ask_user_question') {
              wait(data.callId, 'question')
            } else if (type === 'tool/result') {
              resume(data.message.toolCallId, 'answered')
            }
          })
        }
        """#
}
