import Foundation

/// One signed-in T3 Code server. The credential itself lives in the Keychain under `id`.
public struct Connection: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// `https://<host>/mcp`
    public var endpoint: URL
    public var environmentId: String
    /// The name the server gives itself.
    public var serverLabel: String
    /// A name chosen on this iPhone. Never sent to the server.
    public var localLabel: String?
    public var serverVersion: String
    public var isEnabledOnWatch: Bool
    public var expiresAt: Date
    /// Changes with every sign-in. Retry keys are only valid within one sign-in.
    public var grantID: UUID

    public init(
        id: UUID = UUID(), endpoint: URL, environmentId: String, serverLabel: String, localLabel: String? = nil,
        serverVersion: String, isEnabledOnWatch: Bool = true, expiresAt: Date, grantID: UUID = UUID()
    ) {
        self.id = id
        self.endpoint = endpoint
        self.environmentId = environmentId
        self.serverLabel = serverLabel
        self.localLabel = localLabel
        self.serverVersion = serverVersion
        self.isEnabledOnWatch = isEnabledOnWatch
        self.expiresAt = expiresAt
        self.grantID = grantID
    }

    public var label: String {
        if let localLabel, !localLabel.isEmpty { localLabel } else { serverLabel }
    }

    public func isExpired(at date: Date = Date()) -> Bool { expiresAt <= date }
}

/// Where a call goes: a signed-in server, or an environment linked to it.
public struct EnvironmentRef: Codable, Sendable, Hashable, Identifiable {
    public var connectionID: UUID
    /// `nil` for the signed-in server itself.
    public var linkedEnvironmentId: String?
    public var label: String

    public init(connectionID: UUID, linkedEnvironmentId: String? = nil, label: String) {
        self.connectionID = connectionID
        self.linkedEnvironmentId = linkedEnvironmentId
        self.label = label
    }

    public var id: String { "\(connectionID.uuidString)/\(linkedEnvironmentId ?? "")" }
}

public struct ConversationID: Codable, Sendable, Hashable {
    public var environment: String
    public var threadId: String

    public init(environment: EnvironmentRef, threadId: String) {
        self.environment = environment.id
        self.threadId = threadId
    }

    /// `wrist://thread?env=...&id=...`, for notifications and the complication.
    public var url: URL {
        var components = URLComponents()
        components.scheme = "wrist"
        components.host = "thread"
        components.queryItems = [URLQueryItem(name: "env", value: environment), URLQueryItem(name: "id", value: threadId)]
        return components.url!
    }

    public init?(url: URL) {
        guard url.scheme == "wrist", url.host() == "thread",
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let environment = items.first(where: { $0.name == "env" })?.value,
            let threadId = items.first(where: { $0.name == "id" })?.value, !threadId.isEmpty
        else { return nil }
        self.environment = environment
        self.threadId = threadId
    }
}

/// A row in the conversation list.
public struct Conversation: Codable, Sendable, Hashable, Identifiable {
    public var environment: EnvironmentRef
    public var thread: ThreadSummary
    public var projectTitle: String?
    /// The latest message, once it was read.
    public var preview: String?
    public var previewIsFromUser: Bool?
    /// The `updatedAt` the preview was read at, so an unchanged thread is not read again.
    public var previewedAt: Date?

    public init(
        environment: EnvironmentRef, thread: ThreadSummary, projectTitle: String? = nil, preview: String? = nil,
        previewIsFromUser: Bool? = nil, previewedAt: Date? = nil
    ) {
        self.environment = environment
        self.thread = thread
        self.projectTitle = projectTitle
        self.preview = preview
        self.previewIsFromUser = previewIsFromUser
        self.previewedAt = previewedAt
    }

    public var id: ConversationID { ConversationID(environment: environment, threadId: thread.threadId) }
    public var state: AgentState { AgentState(status: thread.status, waitingForInput: thread.waitingForInput ?? false) }
}

/// The states the app shows. All come from the server; none is guessed from elapsed time.
public enum AgentState: String, Codable, Sendable, Hashable {
    case working, queued, needsInput, needsApproval, completed, failed, stopped, idle

    /// Thread lists do not say whether a waiting thread has a question or an approval.
    public init(status: RunStatus, waitingForInput: Bool) {
        if waitingForInput {
            self = .needsInput
            return
        }
        switch status {
        case .queued: self = .queued
        case .preparing, .starting, .running, .waiting: self = .working
        case .completed: self = .completed
        case .failed: self = .failed
        case .interrupted, .cancelled, .rolledBack: self = .stopped
        case .idle, .unknown: self = .idle
        }
    }

    public init(detail: ThreadDetail) {
        if !(detail.pendingQuestionRequestIds ?? []).isEmpty {
            self = .needsInput
        } else if detail.waitsOnApproval {
            self = .needsApproval
        } else {
            self.init(status: detail.status ?? .unknown, waitingForInput: false)
        }
    }

    public var needsAttention: Bool { self == .needsInput || self == .needsApproval }
    public var isBusy: Bool { self == .working || self == .queued }

    public var label: String {
        switch self {
        case .working: "Working"
        case .queued: "Queued"
        case .needsInput: "Needs input"
        case .needsApproval: "Needs approval"
        case .completed: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .idle: "Idle"
        }
    }
}

extension TimelineItem {
    /// A short, factual line for what this item is, such as "Running a command".
    public var activityLabel: String {
        if let description = commandDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
            return description
        }
        switch type {
        case "reasoning": return "Thinking"
        case "command_execution": return "Running a command"
        case "file_change": return "Editing files"
        case "file_search": return "Searching files"
        case "web_search": return "Searching the web"
        case "todo_list": return "Updating the plan"
        case "proposed_plan": return "Proposed a plan"
        case "subagent": return title.map { "Subagent: \($0)" } ?? "Running a subagent"
        case "approval_request": return "Approval request"
        case "user_input_request": return "Question"
        case "error": return "Error"
        case "assistant_message": return "Writing a reply"
        case "user_message": return "Starting"
        case "compaction": return "Compacting context"
        default:
            if let title, !title.isEmpty { return title }
            return type.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
