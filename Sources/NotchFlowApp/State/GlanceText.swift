import Foundation
import NotchFlowCore

private enum GlanceFilter {
    static let command = try! NSRegularExpression(pattern: #"(?i)^(?:sudo|bash|sh|zsh|echo|curl|npm|pnpm|git|swift|python3?|rm)\s"#)
    static let project = try! NSRegularExpression(pattern: #"^[\p{L}\p{N}_.-][\p{L}\p{N}_. -]*$"#)
    static let sensitive = try! NSRegularExpression(pattern: #"(?i)(?:ttys\d+|bearer\s|(?:password|token|secret|api[_-]?key)\s*[:= ]|sk-|gh[pousr]_|github_pat_|[a-z0-9_-]{32,})"#)
}

private extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

extension WorkflowState {
    var sourceName: String? { terminalApp?.displayName ?? hostApp?.displayName }

    var projectName: String? {
        guard let subtitle, subtitle.count <= 512 else { return nil }
        let raw = subtitle.trimmingCharacters(in: .whitespaces)
        let name = raw.hasPrefix("/") || raw.hasPrefix("~/") ? (raw as NSString).lastPathComponent : raw
        guard !name.isEmpty, name.count <= 64, ![".", "..", "~", NSUserName(), brand?.displayName].contains(name),
              !name.lowercased().hasPrefix("ttys"), !name.contains(" -"),
              !GlanceFilter.command.matches(name), GlanceFilter.project.matches(name),
              !Self.sensitive(name) else { return nil }
        return name
    }

    private static func sensitive(_ text: String) -> Bool {
        GlanceFilter.sensitive.matches(text)
    }

    func excerpt(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let line = raw.prefix(240).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty, line != brand?.displayName, !line.contains(NSUserName()), !Self.sensitive(line),
              !line.contains("/Users/"), !line.contains("~/") else { return nil }
        return String(line.prefix(80))
    }

    var attentionTitle: String { projectName ?? excerpt(tabDisplayTitle) ?? "" }

    func glanceIdentity(_ privacy: IslandPrivacy, language: AppLanguage = .en) -> String {
        if privacy == .detailed {
            let project = projectName, session = excerpt(tabDisplayTitle)
            if let project, let session, session != project {
                return "\(project) · \(session.prefix(24))"
            }
            if let name = project ?? session { return name }
        }
        if privacy == .standard, let projectName { return projectName }
        return sourceName ?? (brand == nil ? (language == .zhHans ? "任务" : "Task") : "")
    }

    /// Match known tools and command prefixes only. Never copy untrusted text into a category.
    func actionCategory(_ language: AppLanguage) -> String? {
        let zh = language == .zhHans
        let action = (currentAction ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch action {
        case "bash", "shell", "exec_command", "shell_command", "run_command", "terminal":
            let words = (currentDetail ?? "").prefix(128).split(whereSeparator: \.isWhitespace).prefix(3)
            let command = words.prefix(2).joined(separator: " ")
            if ["swift test", "cargo test", "go test", "npm test", "pnpm test", "yarn test", "xcodebuild test"].contains(command)
                || ["pytest", "jest", "vitest"].contains(words.first ?? "")
                || words.joined(separator: " ") == "npm run test" { return zh ? "运行测试" : "Run tests" }
            if ["swift build", "cargo build", "go build", "pnpm build", "yarn build", "xcodebuild build"].contains(command)
                || words.joined(separator: " ") == "npm run build" { return zh ? "构建项目" : "Build project" }
            return zh ? "执行命令" : "Run command"
        case "read", "read_file", "view_file": return zh ? "读取文件" : "Read files"
        case "edit", "multiedit", "write", "apply_patch", "write_file", "edit_file": return zh ? "修改文件" : "Edit files"
        case "grep", "glob", "search", "list_files": return zh ? "搜索文件" : "Search files"
        case "websearch", "webfetch", "web_search": return zh ? "联网查询" : "Search web"
        default: return nil
        }
    }
}

extension WorkOverview.Row {
    func summary(_ privacy: IslandPrivacy, language: AppLanguage) -> String {
        let zh = language == .zhHans
        if let until = event?.snoozedUntil {
            return (zh ? "稍后提醒 " : "Snoozed until ") + until.formatted(date: .omitted, time: .shortened)
        }
        guard privacy != .minimal else { return progress == nil ? stepPosition ?? "" : "" }
        let host = item.sourceName
        var parts = [String]()
        let failed = item.subagents.filter { $0.status == .failed }.count
        let running = item.activeSubagents.count
        if item.status == .running && (failed > 0 || running > 0) {
            if failed > 0 { parts.append(zh ? "\(failed) 个子任务失败" : (failed == 1 ? "1 subtask failed" : "\(failed) subtasks failed")) }
            if running > 0 { parts.append(zh ? "\(running) 个子任务运行中" : (running == 1 ? "1 subtask running" : "\(running) subtasks running")) }
        } else if let index = stepIndex {
            let step = item.steps[index]
            parts.append("\(index + 1)/\(item.steps.count)")
            if privacy == .detailed, let title = item.excerpt(step.status == .waitingForInput ? step.detail ?? step.title : step.title) {
                parts.append(title)
            }
        } else {
            let category = item.status.isTerminal ? nil : item.actionCategory(language)
            let detail = item.status.isTerminal ? item.statusMessage : item.currentDetail ?? item.currentAction
            if privacy == .detailed, let text = item.excerpt(detail), text != item.attentionTitle {
                parts.append(text)
            } else if let category { parts.append(category) }
        }
        if let host, host != item.glanceIdentity(privacy) { parts.append(host) }
        return parts.joined(separator: " · ")
    }
}
