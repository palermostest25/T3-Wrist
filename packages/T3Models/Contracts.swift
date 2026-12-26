import Foundation

// Wire types for the T3 Code MCP tools this app uses, mirrored from
// packages/contracts/src/orchestratorMcp.ts at v0.1.18 (MIT, (c) T3 Tools Inc.).
//
// Only the fields the app reads are declared. Anything a newer or older server may leave out is
// optional, and every enum has a fallback, so an upstream addition never breaks decoding.

/// `OrchestrationV2RunStatus` plus the `idle` that threads report.
public enum RunStatus: String, Codable, Sendable, Hashable {
    case idle, preparing, queued, starting, running, waiting, completed, interrupted, failed, cancelled
    case rolledBack = "rolled_back"
    case unknown

    public init(from decoder: any Decoder) throws {
        self = RunStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    /// The agent is on it, or about to be.
    public var isActive: Bool {
        switch self {
        case .preparing, .queued, .starting, .running, .waiting: true
        default: false
        }
    }
}

/// `RuntimeMode`, ordered from most supervised to least.
public enum RuntimeMode: String, Codable, Sendable, Hashable, CaseIterable {
    case approvalRequired = "approval-required"
    case autoAcceptEdits = "auto-accept-edits"
    case auto
    case fullAccess = "full-access"
    case unknown

    public init(from decoder: any Decoder) throws {
        self = RuntimeMode(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    /// Upstream's names for these modes.
    public var label: String {
        switch self {
        case .approvalRequired: "Supervised"
        case .autoAcceptEdits: "Auto-accept edits"
        case .auto: "Auto"
        case .fullAccess: "Full access"
        case .unknown: "Unknown"
        }
    }
}

public struct ThreadSummary: Codable, Sendable, Hashable, Identifiable {
    public var threadId: String
    public var projectId: String?
    public var title: String
    public var status: RunStatus
    public var latestRunId: String?
    public var providerInstanceId: String?
    public var model: String?
    public var runtimeMode: RuntimeMode?
    public var settled: Bool?
    public var snoozed: Bool?
    public var pinned: Bool?
    /// A question or an approval waits on a person.
    public var waitingForInput: Bool?
    /// A subagent its provider runs. It cannot be messaged.
    public var readOnly: Bool?
    public var createdAt: Date?
    public var updatedAt: Date

    public var id: String { threadId }

    public init(
        threadId: String, projectId: String? = nil, title: String, status: RunStatus, latestRunId: String? = nil,
        providerInstanceId: String? = nil, model: String? = nil, runtimeMode: RuntimeMode? = nil, settled: Bool? = nil,
        snoozed: Bool? = nil, pinned: Bool? = nil, waitingForInput: Bool? = nil, readOnly: Bool? = nil,
        createdAt: Date? = nil, updatedAt: Date
    ) {
        self.threadId = threadId
        self.projectId = projectId
        self.title = title
        self.status = status
        self.latestRunId = latestRunId
        self.providerInstanceId = providerInstanceId
        self.model = model
        self.runtimeMode = runtimeMode
        self.settled = settled
        self.snoozed = snoozed
        self.pinned = pinned
        self.waitingForInput = waitingForInput
        self.readOnly = readOnly
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ThreadListPage: Codable, Sendable {
    public var threads: [ThreadSummary]
    public var nextCursor: Int?
    public var total: Int?
}

public struct ThreadDetail: Codable, Sendable, Hashable {
    public var threadId: String
    public var projectId: String?
    public var title: String
    public var status: RunStatus?
    public var activeRunId: String?
    public var providerInstanceId: String?
    public var model: String?
    public var runtimeMode: RuntimeMode?
    public var branch: String?
    public var readOnly: Bool?
    public var pendingRequestCount: Int?
    /// Live questions `t3_pending_request` can answer. Approvals are only in `pendingRequestCount`.
    public var pendingQuestionRequestIds: [String]?
    public var updatedAt: Date?

    /// Something waits on a person that is not an answerable question.
    public var waitsOnApproval: Bool {
        (pendingRequestCount ?? 0) > (pendingQuestionRequestIds?.count ?? 0)
    }

    public init(
        threadId: String, projectId: String? = nil, title: String, status: RunStatus? = nil, activeRunId: String? = nil,
        providerInstanceId: String? = nil, model: String? = nil, runtimeMode: RuntimeMode? = nil, branch: String? = nil,
        readOnly: Bool? = nil, pendingRequestCount: Int? = nil, pendingQuestionRequestIds: [String]? = nil,
        updatedAt: Date? = nil
    ) {
        self.threadId = threadId
        self.projectId = projectId
        self.title = title
        self.status = status
        self.activeRunId = activeRunId
        self.providerInstanceId = providerInstanceId
        self.model = model
        self.runtimeMode = runtimeMode
        self.branch = branch
        self.readOnly = readOnly
        self.pendingRequestCount = pendingRequestCount
        self.pendingQuestionRequestIds = pendingQuestionRequestIds
        self.updatedAt = updatedAt
    }
}

public struct TimelineItem: Codable, Sendable, Hashable, Identifiable {
    public var position: Int
    public var itemId: String
    public var runId: String?
    public var messageId: String?
    public var createdBy: String?
    public var type: String
    public var status: String?
    public var title: String?
    public var commandDescription: String?
    public var text: String?
    public var textTruncated: Bool?
    public var nextTextOffset: Int?
    public var updatedAt: Date

    public var id: String { itemId }
    public var isUserMessage: Bool { type == "user_message" }
    public var isAssistantMessage: Bool { type == "assistant_message" }

    public init(
        position: Int, itemId: String, runId: String? = nil, messageId: String? = nil, createdBy: String? = nil,
        type: String, status: String? = nil, title: String? = nil, commandDescription: String? = nil,
        text: String? = nil, textTruncated: Bool? = nil, nextTextOffset: Int? = nil, updatedAt: Date
    ) {
        self.position = position
        self.itemId = itemId
        self.runId = runId
        self.messageId = messageId
        self.createdBy = createdBy
        self.type = type
        self.status = status
        self.title = title
        self.commandDescription = commandDescription
        self.text = text
        self.textTruncated = textTruncated
        self.nextTextOffset = nextTextOffset
        self.updatedAt = updatedAt
    }
}

public struct ThreadPage: Codable, Sendable {
    public var thread: ThreadDetail
    public var items: [TimelineItem]
    public var hasMore: Bool?
    /// Pass as `beforePosition` for the page before this one. `nil` when nothing is older.
    public var earlierPosition: Int?

    public init(thread: ThreadDetail, items: [TimelineItem], hasMore: Bool? = nil, earlierPosition: Int? = nil) {
        self.thread = thread
        self.items = items
        self.hasMore = hasMore
        self.earlierPosition = earlierPosition
    }
}

public struct ModelSelection: Codable, Sendable, Hashable {
    public var instanceId: String
    public var model: String

    public init(instanceId: String, model: String) {
        self.instanceId = instanceId
        self.model = model
    }

    public var json: JSONValue { ["instanceId": .string(instanceId), "model": .string(model)] }
}

public struct Project: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var defaultModelSelection: ModelSelection?
    public var archivedAt: Date?
    public var updatedAt: Date?

    public init(
        id: String, title: String, defaultModelSelection: ModelSelection? = nil, archivedAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.defaultModelSelection = defaultModelSelection
        self.archivedAt = archivedAt
        self.updatedAt = updatedAt
    }
}

public struct ProjectPage: Codable, Sendable {
    public var projects: [Project]
    public var nextCursor: Int?
}

public struct ProviderCapability: Codable, Sendable, Hashable, Identifiable {
    public struct Model: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var label: String?
        public var favorite: Bool?
        public var displayName: String { label ?? id }
    }

    public var providerInstanceId: String
    public var driverKind: String
    public var displayName: String?
    public var models: [Model]

    public var id: String { providerInstanceId }
    public var name: String { displayName ?? providerInstanceId }
}

public struct Capabilities: Codable, Sendable {
    /// The most this sign-in may do: threads above it can be read but not messaged.
    public var runtimeMode: RuntimeMode?
    public var providers: [ProviderCapability]
}

public struct SendResult: Codable, Sendable, Hashable {
    public var threadId: String
    public var messageId: String
    public var runId: String
    public var status: RunStatus
    /// started, queued, steered or restarted
    public var delivery: String
}

public struct LaunchResult: Codable, Sendable, Hashable {
    public var threadId: String
    public var projectId: String?
    public var runId: String?
    public var status: RunStatus?
}

public struct InterruptResult: Codable, Sendable, Hashable {
    public var threadId: String
    public var status: String
}

public struct WaitResult: Codable, Sendable, Hashable {
    public var threadId: String
    public var runId: String?
    public var status: RunStatus
    public var timedOut: Bool
    public var pendingQuestionRequestIds: [String]?
}

public struct PendingQuestion: Codable, Sendable, Hashable, Identifiable {
    public struct Option: Codable, Sendable, Hashable, Identifiable {
        public var label: String
        public var description: String
        public var value: String?
        public var id: String { answer }
        /// What the official clients submit for this option.
        public var answer: String { value ?? label }

        public init(label: String, description: String, value: String? = nil) {
            self.label = label
            self.description = description
            self.value = value
        }
    }

    public var id: String
    public var header: String
    public var question: String
    public var options: [Option]
    public var multiSelect: Bool?
    public var minSelections: Int?
    public var allowCustomAnswer: Bool?
    public var required: Bool?

    public init(
        id: String, header: String, question: String, options: [Option], multiSelect: Bool? = nil,
        minSelections: Int? = nil, allowCustomAnswer: Bool? = nil, required: Bool? = nil
    ) {
        self.id = id
        self.header = header
        self.question = question
        self.options = options
        self.multiSelect = multiSelect
        self.minSelections = minSelections
        self.allowCustomAnswer = allowCustomAnswer
        self.required = required
    }
}

public struct PendingRequest: Codable, Sendable, Hashable, Identifiable {
    public var requestId: String
    public var questions: [PendingQuestion]
    public var id: String { requestId }

    public init(requestId: String, questions: [PendingQuestion]) {
        self.requestId = requestId
        self.questions = questions
    }
}

public struct EnvironmentLink: Codable, Sendable, Hashable, Identifiable {
    public var environmentId: String
    public var label: String
    /// reachable, unreachable or expired
    public var status: String
    public var access: String?
    public var id: String { environmentId }

    public init(environmentId: String, label: String, status: String, access: String? = nil) {
        self.environmentId = environmentId
        self.label = label
        self.status = status
        self.access = access
    }
}

public struct EnvironmentLinks: Codable, Sendable {
    public var environmentId: String
    public var links: [EnvironmentLink]
}

/// `/.well-known/t3/environment`, which every T3 Code server publishes without sign-in.
public struct EnvironmentDescriptor: Codable, Sendable, Hashable {
    public var environmentId: String
    public var label: String
    public var serverVersion: String
    public var capabilities: [String: JSONValue]?

    public init(environmentId: String, label: String, serverVersion: String, capabilities: [String: JSONValue]? = nil) {
        self.environmentId = environmentId
        self.label = label
        self.serverVersion = serverVersion
        self.capabilities = capabilities
    }

    public func supports(_ capability: String) -> Bool { capabilities?[capability] == .bool(true) }
}

/// One milestone from the server's MCP events (`thread.run_settled`, `thread.needs_input`, ...).
public struct Milestone: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var type: String
    public var occurredAt: Date
    public var threadId: String?
    public var projectId: String?
    /// completed, failed, interrupted or cancelled, on `thread.run_settled`
    public var outcome: String?
    public var requestId: String?
    /// user_input or approval, on `thread.needs_input`
    public var kind: String?
    public var isSubagentChild: Bool?

    public init(
        id: String, type: String, occurredAt: Date, threadId: String? = nil, projectId: String? = nil,
        outcome: String? = nil, requestId: String? = nil, kind: String? = nil, isSubagentChild: Bool? = nil
    ) {
        self.id = id
        self.type = type
        self.occurredAt = occurredAt
        self.threadId = threadId
        self.projectId = projectId
        self.outcome = outcome
        self.requestId = requestId
        self.kind = kind
        self.isSubagentChild = isSubagentChild
    }
}

public struct MilestonePage: Codable, Sendable {
    public struct Event: Codable, Sendable { public var data: Milestone }
    public var events: [Event]
    public var cursor: String
    public var truncated: Bool?
    public var hasMore: Bool?
}
