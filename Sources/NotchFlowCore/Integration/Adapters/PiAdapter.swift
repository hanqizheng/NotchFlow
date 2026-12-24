import Foundation

public struct PiAdapter: AgentAdapter {
    public let brand: BrandKind = .pi

    public init() {}

    public func normalizeHook(event: [String: Any], context: HookBridgeContext) -> HookNormalizationResult {
        let rawEvent = ((event["hook_event_name"] as? String) ?? "").lowercased()
        let sessionId = (event["session_id"] as? String) ?? "default"
        let cwd = event["cwd"] as? String

        let promptId = AgentParsingHelpers.promptId(in: event)
        let normalized: NormalizedHookEvent
        switch rawEvent {
        case "userpromptsubmit", "user_prompt_submit":
            let prompt = AgentParsingHelpers.extractPromptText(from: event, keys: ["prompt"])
            normalized = .turnStarted(prompt: prompt, promptId: promptId, onlyIfNotStarted: false)

        case "pretooluse", "pre_tool_use":
            let id = event["tool_use_id"] as? String
            let name = (event["tool_name"] as? String) ?? "tool"
            let input = (event["tool_input"] as? [String: Any]) ?? [:]
            if let attention = AgentParsingHelpers.detectInteractiveToolAttention(toolName: name, input: input, event: event) {
                normalized = .attentionRequested(
                    entryId: id,
                    action: attention.action,
                    detail: attention.detail,
                    kind: attention.kind,
                    prompt: nil
                )
            } else {
                let (action, detail) = AgentParsingHelpers.extractRawToolInfo(name: name, input: input, event: event)
                normalized = .toolStarted(id: id, action: action, detail: detail, prompt: nil)
            }

        case "posttooluse", "post_tool_use":
            let id = event["tool_use_id"] as? String
            let name = (event["tool_name"] as? String) ?? "tool"
            let input = (event["tool_input"] as? [String: Any]) ?? [:]
            normalized = AgentParsingHelpers.normalizeToolFinished(id: id, name: name, input: input, event: event)

        case "posttoolusefailure", "post_tool_use_failure":
            let id = event["tool_use_id"] as? String
            let name = (event["tool_name"] as? String) ?? "tool"
            let input = (event["tool_input"] as? [String: Any]) ?? [:]
            normalized = AgentParsingHelpers.normalizeToolFailure(id: id, name: name, input: input, event: event)

        case "uipromptstart", "ui_prompt_start":
            let rawKind = ((event["kind"] as? String) ?? "custom").lowercased()
            let (action, kind) = Self.uiPromptMeta(rawKind: rawKind)
            let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (title?.isEmpty == false) ? AgentParsingHelpers.shortText(title!, limit: 64) : nil
            normalized = .attentionRequested(entryId: nil, action: action, detail: detail, kind: kind, prompt: nil)

        case "uipromptend", "ui_prompt_end":
            let isIdle = (event["is_idle"] as? Bool) ?? (event["isIdle"] as? Bool) ?? false
            let rawKind = ((event["kind"] as? String) ?? "custom").lowercased()
            let (action, _) = Self.uiPromptMeta(rawKind: rawKind)
            let title = (event["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (title?.isEmpty == false) ? AgentParsingHelpers.shortText(title!, limit: 64) : nil
            normalized = .attentionResolved(entryId: nil, action: action, detail: detail, isIdle: isIdle)

        case "stop":
            let summary = AgentParsingHelpers.extractCompletionSummary(from: event)
            normalized = .turnFinished(summary: summary, promptId: promptId)

        case "stopfailure", "stop_failure":
            normalized = .turnFailed(message: AgentParsingHelpers.formatFailureMessage(from: event), promptId: promptId)

        case "stopcancelled", "stop_cancelled", "interrupt":
            normalized = .turnCancelled(
                message: AgentParsingHelpers.formatCancellationMessage(from: event) ?? "Cancelled by user",
                promptId: promptId
            )

        default:
            normalized = .ignore
        }

        return HookNormalizationResult(sessionId: sessionId, workspaceRoot: cwd, event: normalized, promptId: promptId)
    }

    public func observeTab(context: AgentProcessObservationContext) -> AgentTabObservation {
        // Resolve transcript first so we can match either stable session UUID hook state or legacy PID hook state.
        var transcriptInfo = context.cwd.flatMap { cwd in
            Self.loadTranscriptTailWithSessionId(
                cwd: cwd,
                processStartTime: context.startTime,
                homeDir: context.homeDir
            )
        }

        let resolvedWorkflowId: String
        let hookState: HookBridgeSessionState?
        let transcriptState = transcriptInfo?.sessionId.flatMap {
            AgentParsingHelpers.loadHookSessionState(brand: .pi, sessionId: $0, in: context.stateDir)
        }
        if let cached = transcriptState,
           cached.hostApp != nil || (context.terminalTTY != nil && cached.terminalTTY != nil && cached.terminalTTY != context.terminalTTY) {
            transcriptInfo = nil
        }
        if let tty = context.terminalTTY,
           let match = AgentParsingHelpers.findMatchingHookSessionState(brand: .pi, context: context),
           match.state.terminalTTY == tty {
            resolvedWorkflowId = match.state.workflowId
            hookState = match.state
            if transcriptInfo?.sessionId != match.sessionId { transcriptInfo = nil }
        } else if let stableId = transcriptInfo?.sessionId, let stableState = transcriptState {
            resolvedWorkflowId = stableState.workflowId.isEmpty ? "pi-\(stableId)" : stableState.workflowId
            hookState = stableState
        } else if let pidState = AgentParsingHelpers.loadHookSessionState(
            brand: .pi,
            sessionId: "pi-\(context.pid)",
            in: context.stateDir
        ) {
            resolvedWorkflowId = pidState.workflowId.isEmpty ? "pi-pi-\(context.pid)" : pidState.workflowId
            hookState = pidState
        } else if let stableId = transcriptInfo?.sessionId {
            resolvedWorkflowId = "pi-\(stableId)"
            hookState = nil
        } else {
            resolvedWorkflowId = "pi-pi-\(context.pid)"
            hookState = nil
        }

        var obs = AgentTabObservation(workflowId: resolvedWorkflowId)
        if let hookState {
            obs.applyHookState(hookState, now: context.now)
        }

        if let transcript = transcriptInfo?.parsed {
            if obs.title == nil, let prompt = transcript.title, !prompt.isEmpty {
                obs.title = prompt
            }
            if obs.activities.isEmpty && !transcript.activities.isEmpty {
                obs.activities = transcript.activities
            }
            if !obs.isActivelyExecuting, obs.statusMessage == nil, let summary = transcript.summary, !summary.isEmpty {
                obs.statusMessage = summary
                obs.summary = summary
                obs.detail = nil
            } else if obs.summary == nil, let lastAct = transcript.activities.last {
                obs.summary = lastAct.label
                obs.detail = lastAct.detail
            }
        }
        return obs
    }

    private static func uiPromptMeta(rawKind: String) -> (action: String, kind: AttentionKind) {
        switch rawKind {
        case "confirm": return ("Confirm", .permission)
        case "select": return ("Select", .question)
        case "input", "editor": return ("Input", .question)
        default: return ("Prompt", .confirmation)
        }
    }

    private static func loadTranscriptTailWithSessionId(
        cwd: String,
        processStartTime: Date,
        homeDir: URL
    ) -> (sessionId: String?, parsed: (title: String?, summary: String?, activities: [ActivityEntry])?)? {
        let stripped = cwd.hasPrefix("/") ? String(cwd.dropFirst()) : cwd
        let slug = stripped
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let dir = homeDir.appendingPathComponent(".pi/agent/sessions/--\(slug)--")
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let cutoff = processStartTime.addingTimeInterval(-10)
        let latest = urls
            .filter { $0.pathExtension == "jsonl" }
            .compactMap { url -> (URL, Date)? in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return mtime >= cutoff ? (url, mtime) : nil
            }
            .max(by: { $0.1 < $1.1 })?.0
        guard let url = latest else {
            return nil
        }
        let sid = OrcaSessionDiscovery.extractPiSessionUUID(from: url.path)
        return (sid, loadTranscriptTail(fromFile: url))
    }

    internal static func loadTranscriptTail(
        fromFile url: URL
    ) -> (title: String?, summary: String?, activities: [ActivityEntry])? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize > 0 else { return nil }
        let readBytes: UInt64 = min(fileSize, 64 * 1024)
        let offset = fileSize - readBytes
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.read(upToCount: Int(readBytes)),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return parseTranscriptText(text, dropLeadingPartialLine: offset > 0)
    }

    internal static func parseTranscriptText(
        _ text: String,
        dropLeadingPartialLine: Bool = false
    ) -> (title: String?, summary: String?, activities: [ActivityEntry])? {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        if dropLeadingPartialLine && !lines.isEmpty {
            lines.removeFirst()
        }

        var title: String?
        var summary: String?
        var activities: [ActivityEntry] = []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for line in lines {
            guard let lineData = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  (obj["type"] as? String) == "message",
                  let message = obj["message"] as? [String: Any],
                  let role = message["role"] as? String else {
                continue
            }

            let ts: Date = (obj["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date()

            if role == "user", title == nil, let content = message["content"] as? [[String: Any]] {
                for block in content where (block["type"] as? String) == "text" {
                    if let raw = block["text"] as? String {
                        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            title = AgentParsingHelpers.shortText(cleaned, limit: 36)
                            break
                        }
                    }
                }
            } else if role == "assistant", let content = message["content"] as? [[String: Any]] {
                for block in content {
                    guard let bType = block["type"] as? String else { continue }
                    if bType == "toolCall", let name = block["name"] as? String {
                        let args = (block["arguments"] as? [String: Any]) ?? [:]
                        let detail = AgentParsingHelpers.extractTranscriptToolDetail(name: name, input: args)
                        let id = (block["id"] as? String) ?? "pi-tr-\(activities.count)"
                        activities.append(ActivityEntry(
                            id: id,
                            label: AgentParsingHelpers.shortText(name, limit: 22),
                            detail: detail,
                            status: .succeeded,
                            timestamp: ts
                        ))
                    } else if bType == "text", let rawText = block["text"] as? String {
                        if let firstLine = AgentParsingHelpers.extractMeaningfulSummaryLine(rawText), !firstLine.isEmpty {
                            summary = firstLine
                        }
                    }
                }
            } else if role == "toolResult",
                      (message["isError"] as? Bool) == true,
                      let toolCallId = message["toolCallId"] as? String,
                      let idx = activities.firstIndex(where: { $0.id == toolCallId }) {
                activities[idx].status = .failed
            }
        }

        if activities.count > 6 {
            activities = Array(activities.suffix(6))
        }
        guard title != nil || summary != nil || !activities.isEmpty else { return nil }
        return (title, summary, activities)
    }
}

extension PiAdapter: NativeHookInstallable {
    public var integrationTarget: IntegrationTarget { .pi }

    public func hookConfigPath(in homeDir: URL) -> String {
        homeDir.appendingPathComponent(".pi/agent/extensions/notchflow.ts").path
    }

    public func checkIntegration(context: IntegrationInstallContext) -> IntegrationStatusItem {
        let fm = FileManager.default
        let dir = context.homeDir.appendingPathComponent(".pi/agent").path
        let exe = IntegrationManager.findExecutable(
            names: ["pi"],
            extraPaths: [context.homeDir.appendingPathComponent(".pi/agent/bin/pi").path],
            homeDir: context.homeDir
        )
        let detectedPath = exe ?? (fm.fileExists(atPath: dir) ? dir : nil)
        let path = hookConfigPath(in: context.homeDir)
        let raw = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        let installed = raw == Self.extensionSource(context: context)
        return IntegrationStatusItem(
            target: .pi,
            detected: detectedPath != nil,
            installed: installed,
            detail: installed ? "~/.pi/agent/extensions/notchflow.ts" : "Not installed",
            detectedPath: detectedPath
        )
    }

    private static let header = "// Auto-generated by NotchFlow — native Pi lifecycle extension."

    private func extensionFile(in home: URL) throws -> IntegrationFile {
        let file = try IntegrationFile(hookConfigPath(in: home))
        if let text = try file.text(), !text.hasPrefix(Self.header) { throw file.invalidFormat() }
        return file
    }

    public func installIntegration(context: IntegrationInstallContext) throws -> String {
        let file = try extensionFile(in: context.homeDir)
        try file.write(Data(Self.extensionSource(context: context).utf8))
        return "Pi Agent: installed ~/.pi/agent/extensions/notchflow.ts"
    }

    private static func extensionSource(context: IntegrationInstallContext) -> String {
        """
        \(Self.header)
        // Streams real-time tool calls, interactive UI prompts, error details, and turn summaries over NotchFlow's Unix socket.
        import { spawn } from "node:child_process";
        import path from "node:path";

        const NOTCHFLOW_BIN = "\(context.hookCommandPath)";
        const FALLBACK_SESSION_ID = `pi-${process.pid}`;

        function resolveSessionId(ctx?: any): string {
          try {
            const id = ctx?.sessionManager?.getSessionId?.();
            if (typeof id === "string" && id.trim().length > 0) {
              return id.trim();
            }
          } catch {
            // Fall back to PID-scoped session ID
          }
          return FALLBACK_SESSION_ID;
        }

        // Serialize the bridge processes without blocking Pi's event callbacks.
        let bridgeQueue = Promise.resolve();
        function pushBridge(payload: Record<string, unknown>) {
          let input: string;
          try { input = JSON.stringify(payload); } catch { return; }
          bridgeQueue = bridgeQueue.then(() => new Promise<void>((resolve) => {
            const child = spawn(NOTCHFLOW_BIN, ["hook-bridge", "pi"], {
              stdio: ["pipe", "ignore", "ignore"],
              detached: false,
              timeout: 5000,
            });
            child.once("close", () => resolve());
            child.once("error", () => resolve());
            child.stdin?.on("error", () => {});
            child.stdin?.end(input);
          })).catch(() => {});
        }

        function extractContentText(content: unknown): string | undefined {
          if (typeof content === "string") {
            const trimmed = content.trim();
            return trimmed || undefined;
          }
          if (Array.isArray(content)) {
            for (const block of content) {
              if (block && typeof block === "object" && (block as any).type === "text") {
                const text = typeof (block as any).text === "string" ? (block as any).text.trim() : "";
                if (text) return text;
              }
            }
          }
          return undefined;
        }

        function extractToolErrorText(result: unknown): string {
          if (typeof result === "string" && result.trim()) {
            return result.trim();
          }
          if (result && typeof result === "object") {
            const obj = result as Record<string, unknown>;
            const fromContent = extractContentText(obj.content);
            if (fromContent) return fromContent;
            for (const key of ["error", "errorMessage", "message"]) {
              if (typeof obj[key] === "string" && (obj[key] as string).trim()) {
                return (obj[key] as string).trim();
              }
            }
          }
          return "tool error";
        }

        export default function (pi: any) {
          let cwd = process.cwd();
          let sessionId = FALLBACK_SESSION_ID;
          let activeTitle = path.basename(cwd);
          let turnActive = false;
          let lastAssistantText: string | undefined;
          let lastErrorText: string | undefined;
          const toolArgsById = new Map<string, Record<string, unknown>>();

          pi.on("session_start", async (_event: any, ctx: any) => {
            sessionId = resolveSessionId(ctx);
          });

          pi.on("input", async (event: any, ctx: any) => {
            const text = typeof event?.text === "string" ? event.text.trim() : "";
            if (!text || text.startsWith("/")) return;
            cwd = process.cwd();
            sessionId = resolveSessionId(ctx);
            activeTitle = text;
            turnActive = true;
            lastAssistantText = undefined;
            lastErrorText = undefined;
            toolArgsById.clear();
            pushBridge({
              hook_event_name: "UserPromptSubmit",
              session_id: sessionId,
              cwd,
              prompt: text,
            });
          });

          pi.on("tool_execution_start", async (event: any, ctx: any) => {
            sessionId = resolveSessionId(ctx) || sessionId;
            const toolCallId = typeof event?.toolCallId === "string" ? event.toolCallId : `pi-tool-${Date.now()}`;
            const args = event?.args && typeof event.args === "object" ? event.args : {};
            toolArgsById.set(toolCallId, args);
            pushBridge({
              hook_event_name: "PreToolUse",
              session_id: sessionId,
              cwd,
              tool_use_id: toolCallId,
              tool_name: event?.toolName ?? "tool",
              tool_input: args,
            });
          });

          pi.on("tool_execution_end", async (event: any, ctx: any) => {
            sessionId = resolveSessionId(ctx) || sessionId;
            const toolCallId = typeof event?.toolCallId === "string" ? event.toolCallId : `pi-tool-${Date.now()}`;
            const savedArgs = toolArgsById.get(toolCallId) ?? (event?.args && typeof event.args === "object" ? event.args : {});
            toolArgsById.delete(toolCallId);
            if (event?.isError) {
              pushBridge({
                hook_event_name: "PostToolUseFailure",
                session_id: sessionId,
                cwd,
                tool_use_id: toolCallId,
                tool_name: event?.toolName ?? "tool",
                tool_input: savedArgs,
                error: extractToolErrorText(event?.result),
              });
            } else {
              pushBridge({
                hook_event_name: "PostToolUse",
                session_id: sessionId,
                cwd,
                tool_use_id: toolCallId,
                tool_name: event?.toolName ?? "tool",
                tool_input: savedArgs,
                tool_response: { exit_code: 0 },
              });
            }
          });

          pi.on("message_end", async (event: any) => {
            const msg = event?.message;
            if (!msg || msg.role !== "assistant") return;
            const text = extractContentText(msg.content);
            if (text) {
              lastAssistantText = text;
            }
            if (msg.stopReason === "error") {
              const err = typeof msg.errorMessage === "string" && msg.errorMessage.trim()
                ? msg.errorMessage.trim()
                : text;
              if (err) {
                lastErrorText = err;
              }
            } else if (msg.stopReason === "stop") {
              lastErrorText = undefined;
            }
          });

          // Official Pi interactive dialog lifecycle (select / confirm / input / editor / custom).
          // Guaranteed symmetric: ui_prompt_end always fires on answer, cancel, Escape, or timeout.
          pi.on("ui_prompt_start", async (event: any, ctx: any) => {
            sessionId = resolveSessionId(ctx) || sessionId;
            pushBridge({
              hook_event_name: "UIPromptStart",
              session_id: sessionId,
              cwd,
              kind: typeof event?.kind === "string" ? event.kind : "custom",
              title: typeof event?.title === "string" ? event.title : undefined,
            });
          });

          pi.on("ui_prompt_end", async (event: any, ctx: any) => {
            sessionId = resolveSessionId(ctx) || sessionId;
            const isIdle = typeof ctx?.isIdle === "function" ? Boolean(ctx.isIdle()) : !turnActive;
            pushBridge({
              hook_event_name: "UIPromptEnd",
              session_id: sessionId,
              cwd,
              kind: typeof event?.kind === "string" ? event.kind : "custom",
              title: typeof event?.title === "string" ? event.title : undefined,
              is_idle: isIdle,
            });
          });

          pi.on("agent_settled", async (event: any, ctx: any) => {
            sessionId = resolveSessionId(ctx) || sessionId;
            turnActive = false;
            if (event?.aborted) {
              pushBridge({
                hook_event_name: "StopCancelled",
                session_id: sessionId,
                cwd,
                prompt: activeTitle,
                reason: "user_interrupt",
                last_assistant_message: lastAssistantText,
              });
            } else if (lastErrorText) {
              pushBridge({
                hook_event_name: "StopFailure",
                session_id: sessionId,
                cwd,
                prompt: activeTitle,
                error_details: lastErrorText,
                last_assistant_message: lastAssistantText,
              });
            } else {
              pushBridge({
                hook_event_name: "Stop",
                session_id: sessionId,
                cwd,
                prompt: activeTitle,
                last_assistant_message: lastAssistantText,
              });
            }
            lastAssistantText = undefined;
            lastErrorText = undefined;
            toolArgsById.clear();
          });

          pi.on("session_shutdown", async (_event: any, ctx: any) => {
            sessionId = resolveSessionId(ctx) || sessionId;
            if (!turnActive) return bridgeQueue;
            turnActive = false;
            pushBridge({
              hook_event_name: "StopCancelled",
              session_id: sessionId,
              cwd,
              reason: "shutdown",
            });
            await bridgeQueue;
          });
        }
        """

    }

    public func uninstallIntegration(context: IntegrationInstallContext) throws -> String {
        try extensionFile(in: context.homeDir).delete()
        return "Pi Agent: removed ~/.pi/agent/extensions/notchflow.ts"
    }
}
