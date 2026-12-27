import Foundation

public enum NotchFlowIPC {
    public static let protocolVersion = 2
    public static let maxLineBytes = 64 * 1024

    public static var defaultSocketPath: String {
        if let override = ProcessInfo.processInfo.environment["NOTCHFLOW_SOCKET"], !override.isEmpty {
            return override
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Caches/NotchFlow/ipc.sock"
    }
}

public enum IPCRequest: Codable, Sendable, Equatable {
    case start(workflow: WorkflowDefinition)
    case step(
        workflowId: String,
        stepId: String,
        status: StepStatus?,
        progress: Double?,
        detail: String?,
        title: String?
    )
    case upsertSteps(workflowId: String, steps: [WorkflowStepDefinition])
    case activity(
        workflowId: String,
        entryId: String?,
        action: String,
        detail: String?,
        status: StepStatus?,
        attentionKind: AttentionKind? = nil
    )
    case subagent(
        workflowId: String,
        subagentId: String,
        agentType: String?,
        label: String?,
        action: String?,
        detail: String?,
        status: StepStatus
    )
    case finish(workflowId: String, message: String?)
    case fail(workflowId: String, message: String?)
    case cancel(workflowId: String, message: String?)
    case dismiss(workflowId: String)
    case ping

    private enum CodingKeys: String, CodingKey {
        case op
        case workflow
        case workflowId
        case stepId
        case entryId
        case subagentId
        case agentType
        case label
        case action
        case status
        case attentionKind
        case progress
        case detail
        case title
        case steps
        case message
    }

    private enum Op: String, Codable {
        case start
        case step
        case upsertSteps
        case activity
        case subagent
        case finish
        case fail
        case cancel
        case dismiss
        case ping
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let op = try container.decode(Op.self, forKey: .op)
        switch op {
        case .start:
            let workflow = try container.decode(WorkflowDefinition.self, forKey: .workflow)
            self = .start(workflow: workflow)
        case .step:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            let stepId = try container.decode(String.self, forKey: .stepId)
            let status = try container.decodeIfPresent(StepStatus.self, forKey: .status)
            let progress = try container.decodeIfPresent(Double.self, forKey: .progress)
            let detail = try container.decodeIfPresent(String.self, forKey: .detail)
            let title = try container.decodeIfPresent(String.self, forKey: .title)
            self = .step(
                workflowId: workflowId,
                stepId: stepId,
                status: status,
                progress: progress,
                detail: detail,
                title: title
            )
        case .upsertSteps:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            let steps = try container.decode([WorkflowStepDefinition].self, forKey: .steps)
            self = .upsertSteps(workflowId: workflowId, steps: steps)
        case .activity:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            let entryId = try container.decodeIfPresent(String.self, forKey: .entryId)
            let action = try container.decode(String.self, forKey: .action)
            let detail = try container.decodeIfPresent(String.self, forKey: .detail)
            let status = try container.decodeIfPresent(StepStatus.self, forKey: .status)
            let attentionKind = try container.decodeIfPresent(AttentionKind.self, forKey: .attentionKind)
            self = .activity(
                workflowId: workflowId,
                entryId: entryId,
                action: action,
                detail: detail,
                status: status,
                attentionKind: attentionKind
            )
        case .subagent:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            let subagentId = try container.decode(String.self, forKey: .subagentId)
            let agentType = try container.decodeIfPresent(String.self, forKey: .agentType)
            let label = try container.decodeIfPresent(String.self, forKey: .label)
            let action = try container.decodeIfPresent(String.self, forKey: .action)
            let detail = try container.decodeIfPresent(String.self, forKey: .detail)
            let status = try container.decodeIfPresent(StepStatus.self, forKey: .status) ?? .running
            self = .subagent(
                workflowId: workflowId,
                subagentId: subagentId,
                agentType: agentType,
                label: label,
                action: action,
                detail: detail,
                status: status
            )
        case .finish:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            let message = try container.decodeIfPresent(String.self, forKey: .message)
            self = .finish(workflowId: workflowId, message: message)
        case .fail:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            let message = try container.decodeIfPresent(String.self, forKey: .message)
            self = .fail(workflowId: workflowId, message: message)
        case .cancel:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            let message = try container.decodeIfPresent(String.self, forKey: .message)
            self = .cancel(workflowId: workflowId, message: message)
        case .dismiss:
            let workflowId = try container.decode(String.self, forKey: .workflowId)
            self = .dismiss(workflowId: workflowId)
        case .ping:
            self = .ping
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .start(let workflow):
            try container.encode(Op.start, forKey: .op)
            try container.encode(workflow, forKey: .workflow)
        case .step(let workflowId, let stepId, let status, let progress, let detail, let title):
            try container.encode(Op.step, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
            try container.encode(stepId, forKey: .stepId)
            try container.encodeIfPresent(status, forKey: .status)
            try container.encodeIfPresent(progress, forKey: .progress)
            try container.encodeIfPresent(detail, forKey: .detail)
            try container.encodeIfPresent(title, forKey: .title)
        case .upsertSteps(let workflowId, let steps):
            try container.encode(Op.upsertSteps, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
            try container.encode(steps, forKey: .steps)
        case .activity(let workflowId, let entryId, let action, let detail, let status, let attentionKind):
            try container.encode(Op.activity, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
            try container.encodeIfPresent(entryId, forKey: .entryId)
            try container.encode(action, forKey: .action)
            try container.encodeIfPresent(detail, forKey: .detail)
            try container.encodeIfPresent(status, forKey: .status)
            try container.encodeIfPresent(attentionKind, forKey: .attentionKind)
        case .subagent(let workflowId, let subagentId, let agentType, let label, let action, let detail, let status):
            try container.encode(Op.subagent, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
            try container.encode(subagentId, forKey: .subagentId)
            try container.encodeIfPresent(agentType, forKey: .agentType)
            try container.encodeIfPresent(label, forKey: .label)
            try container.encodeIfPresent(action, forKey: .action)
            try container.encodeIfPresent(detail, forKey: .detail)
            try container.encode(status, forKey: .status)
        case .finish(let workflowId, let message):
            try container.encode(Op.finish, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
            try container.encodeIfPresent(message, forKey: .message)
        case .fail(let workflowId, let message):
            try container.encode(Op.fail, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
            try container.encodeIfPresent(message, forKey: .message)
        case .cancel(let workflowId, let message):
            try container.encode(Op.cancel, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
            try container.encodeIfPresent(message, forKey: .message)
        case .dismiss(let workflowId):
            try container.encode(Op.dismiss, forKey: .op)
            try container.encode(workflowId, forKey: .workflowId)
        case .ping:
            try container.encode(Op.ping, forKey: .op)
        }
    }
}

public struct IPCResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var error: String?
    /// Optional v2 extension. Unknown codes can pass through older clients.
    public var errorCode: String?
    public var protocolVersion: Int?
    public var activeCount: Int?

    public init(
        ok: Bool,
        error: String? = nil,
        errorCode: String? = nil,
        protocolVersion: Int? = nil,
        activeCount: Int? = nil
    ) {
        self.ok = ok
        self.error = error
        self.errorCode = errorCode
        self.protocolVersion = protocolVersion
        self.activeCount = activeCount
    }

    public static func success(activeCount: Int? = nil) -> IPCResponse {
        IPCResponse(ok: true, protocolVersion: NotchFlowIPC.protocolVersion, activeCount: activeCount)
    }

    static let unknownWorkflowCode = "unknownWorkflow"

    public static func unknownWorkflow(_ id: String) -> IPCResponse {
        IPCResponse(ok: false, error: "Unknown workflowId '\(id)'", errorCode: unknownWorkflowCode,
                    protocolVersion: NotchFlowIPC.protocolVersion)
    }

    public static func failure(_ message: String) -> IPCResponse {
        IPCResponse(ok: false, error: message, protocolVersion: NotchFlowIPC.protocolVersion)
    }
}

public enum NDJSONCodec {
    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    public static func decodeLine<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        return try decoder.decode(type, from: data)
    }
}
