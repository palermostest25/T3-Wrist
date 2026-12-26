import Foundation
import T3Models

/// The T3 Code operations this app uses, over one signed-in connection.
public protocol T3Service: Sendable {
    func capabilities(_ environment: String?) async throws -> Capabilities
    func environmentLinks() async throws -> EnvironmentLinks
    func projects(_ environment: String?) async throws -> [Project]
    func threads(_ environment: String?, includeSettled: Bool, limit: Int) async throws -> [ThreadSummary]
    func thread(_ environment: String?, id: String, before: Int?, limit: Int, view: ThreadView) async throws -> ThreadPage
    func itemText(_ environment: String?, thread: String, item: String, offset: Int) async throws -> TimelineItem?
    func send(_ environment: String?, thread: String, message: String, requestID: String) async throws -> SendResult
    func launch(_ environment: String?, _ request: LaunchRequest) async throws -> LaunchResult
    func stop(_ environment: String?, thread: String, requestID: String) async throws -> InterruptResult
    func question(_ environment: String?, thread: String, request: String) async throws -> PendingRequest
    func answer(_ environment: String?, thread: String, request: String, answers: [String: JSONValue]) async throws
    func milestones(_ type: String, cursor: String?) async throws -> MilestonePage
}

public enum ThreadView: String, Sendable {
    /// User and assistant messages only.
    case messages
    /// Everything, including tool calls.
    case activity
}

public struct LaunchRequest: Codable, Sendable, Hashable {
    public var projectId: String
    public var message: String
    /// `nil` uses the project's own default.
    public var model: ModelSelection?
    public var requestID: String

    public init(projectId: String, message: String, model: ModelSelection? = nil, requestID: String) {
        self.projectId = projectId
        self.message = message
        self.model = model
        self.requestID = requestID
    }
}

public struct T3Client: T3Service {
    private let mcp: MCPClient

    public init(mcp: MCPClient) { self.mcp = mcp }

    public func toolNames() async throws -> Set<String> { try await mcp.toolNames() }

    public func capabilities(_ environment: String?) async throws -> Capabilities {
        try await mcp.call("orchestrator_capabilities", target(environment))
    }

    public func environmentLinks() async throws -> EnvironmentLinks {
        try await mcp.call("t3_environment_links", [:])
    }

    public func projects(_ environment: String?) async throws -> [Project] {
        var projects: [Project] = []
        var cursor: Int?
        repeat {
            var arguments = target(environment)
            arguments["limit"] = 100
            if let cursor { arguments["cursor"] = .int(cursor) }
            let page: ProjectPage = try await mcp.call("t3_project_list", arguments)
            projects += page.projects
            cursor = page.nextCursor
        } while cursor != nil && projects.count < 500
        return projects.filter { $0.archivedAt == nil }
    }

    public func threads(_ environment: String?, includeSettled: Bool, limit: Int) async throws -> [ThreadSummary] {
        var arguments = target(environment)
        arguments["allProjects"] = true
        arguments["limit"] = .int(min(limit, 100))
        if !includeSettled { arguments["settled"] = false }
        let page: ThreadListPage = try await mcp.call("t3_thread_list", arguments)
        return page.threads
    }

    public func thread(
        _ environment: String?, id: String, before: Int?, limit: Int, view: ThreadView
    ) async throws -> ThreadPage {
        var arguments = target(environment)
        arguments["threadId"] = .string(id)
        arguments["view"] = .string(view.rawValue)
        arguments["limit"] = .int(limit)
        arguments["runLimit"] = 1
        // Tool output can be huge. Long items load the rest on request.
        arguments["maxCharsPerItem"] = view == .messages ? 6_000 : 600
        if let before { arguments["beforePosition"] = .int(before) }
        return try await mcp.call("t3_thread_read", arguments)
    }

    public func itemText(_ environment: String?, thread: String, item: String, offset: Int) async throws -> TimelineItem? {
        var arguments = target(environment)
        arguments["threadId"] = .string(thread)
        arguments["itemId"] = .string(item)
        arguments["textOffset"] = .int(offset)
        arguments["maxCharsPerItem"] = 6_000
        let page: ThreadPage = try await mcp.call("t3_thread_read", arguments)
        return page.items.first { $0.itemId == item }
    }

    public func send(_ environment: String?, thread: String, message: String, requestID: String) async throws -> SendResult {
        var arguments = target(environment)
        arguments["threadId"] = .string(thread)
        arguments["message"] = .string(message)
        arguments["clientRequestId"] = .string(requestID)
        return try await mcp.call("t3_thread_send", arguments, timeout: 40)
    }

    public func launch(_ environment: String?, _ request: LaunchRequest) async throws -> LaunchResult {
        var arguments = target(environment)
        arguments["projectId"] = .string(request.projectId)
        arguments["message"] = .string(request.message)
        arguments["title"] = .string(Self.provisionalTitle(request.message))
        arguments["generateTitle"] = true
        arguments["clientRequestId"] = .string(request.requestID)
        if let model = request.model { arguments["modelSelection"] = model.json }
        return try await mcp.call("t3_thread_launch", arguments, timeout: 60)
    }

    public func stop(_ environment: String?, thread: String, requestID: String) async throws -> InterruptResult {
        var arguments = target(environment)
        arguments["threadId"] = .string(thread)
        // The same as the Stop button in the official clients.
        arguments["stop"] = true
        arguments["clientRequestId"] = .string(requestID)
        return try await mcp.call("t3_thread_interrupt", arguments)
    }

    public func question(_ environment: String?, thread: String, request: String) async throws -> PendingRequest {
        var arguments = target(environment)
        arguments["action"] = "read"
        arguments["threadId"] = .string(thread)
        arguments["requestId"] = .string(request)
        return try await mcp.call("t3_pending_request", arguments)
    }

    public func answer(
        _ environment: String?, thread: String, request: String, answers: [String: JSONValue]
    ) async throws {
        var arguments = target(environment)
        arguments["action"] = "respond"
        arguments["threadId"] = .string(thread)
        arguments["requestId"] = .string(request)
        arguments["answers"] = .object(answers)
        let _: JSONValue = try await mcp.call("t3_pending_request", arguments)
    }

    public func milestones(_ type: String, cursor: String?) async throws -> MilestonePage {
        try await mcp.pollEvents(type, cursor: cursor)
    }

    private func target(_ environment: String?) -> [String: JSONValue] {
        environment.map { ["environmentId": .string($0)] } ?? [:]
    }

    /// T3 Code requires a title and replaces this one with a generated title.
    static func provisionalTitle(_ message: String) -> String {
        let title = Markdown.plainText(message, limit: 60)
        return title.isEmpty ? "New thread" : title
    }
}
