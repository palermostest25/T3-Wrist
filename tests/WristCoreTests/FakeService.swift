import Foundation
import SharedStorage
import T3Client

@testable import T3Models
@testable import WristCore

/// A T3 Code server in memory. Like the real one, it answers a repeated request id with the first result.
final class FakeService: T3Service, @unchecked Sendable {
    private let lock = NSLock()
    private var _failures: [T3Error] = []
    private var _delivered: [(id: String, text: String)] = []
    private var _attempts: [String] = []
    private var _page = ThreadPage(thread: ThreadDetail(threadId: "t", title: "Thread", status: .completed), items: [])
    private var _threads: [ThreadSummary] = []
    private var _milestones: [Milestone] = []
    private var _truncated = false
    private var _answers: [[String: JSONValue]] = []
    var onSend: (@Sendable (FakeService) -> Void)?

    private func locked<T>(_ body: () -> T) -> T { lock.withLock(body) }

    var delivered: [String] { locked { _delivered.map(\.text) } }
    var attempts: [String] { locked { _attempts } }
    var answers: [[String: JSONValue]] { locked { _answers } }
    var page: ThreadPage {
        get { locked { _page } }
        set { locked { _page = newValue } }
    }
    var threadList: [ThreadSummary] {
        get { locked { _threads } }
        set { locked { _threads = newValue } }
    }
    func setMilestones(_ events: [Milestone], truncated: Bool = false) { locked { (_milestones, _truncated) = (events, truncated) } }
    /// Each failure is used by one send. Ambiguous ones happen after the message was accepted.
    func fail(_ errors: T3Error...) { locked { _failures = errors } }

    private func deliver(_ id: String, _ text: String) throws {
        let failure: T3Error? = locked {
            _attempts.append(id)
            let failure = _failures.isEmpty ? nil : _failures.removeFirst()
            if failure == nil || failure?.isAmbiguous == true, !_delivered.contains(where: { $0.id == id }) {
                _delivered.append((id, text))
            }
            return failure
        }
        if let failure { throw failure }
        onSend?(self)
    }

    func send(_ environment: String?, thread: String, message: String, requestID: String) async throws -> SendResult {
        try deliver(requestID, message)
        return SendResult(threadId: thread, messageId: "m-\(requestID)", runId: "r", status: .running, delivery: "started")
    }
    func launch(_ environment: String?, _ request: LaunchRequest) async throws -> LaunchResult {
        try deliver(request.requestID, request.message)
        return LaunchResult(threadId: "new", projectId: request.projectId, runId: "r", status: .running)
    }
    func capabilities(_ environment: String?) async throws -> Capabilities { Capabilities(runtimeMode: .fullAccess, providers: []) }
    func environmentLinks() async throws -> EnvironmentLinks { EnvironmentLinks(environmentId: "e", links: []) }
    func projects(_ environment: String?) async throws -> [Project] { [Project(id: "p", title: "Project")] }
    func threads(_ environment: String?, includeSettled: Bool, limit: Int) async throws -> [ThreadSummary] {
        if let failure = locked({ _failures.isEmpty ? nil : _failures.removeFirst() }) { throw failure }
        return threadList
    }
    func thread(_ environment: String?, id: String, before: Int?, limit: Int, view: ThreadView) async throws -> ThreadPage { page }
    func itemText(_ environment: String?, thread: String, item: String, offset: Int) async throws -> TimelineItem? { nil }
    func stop(_ environment: String?, thread: String, requestID: String) async throws -> InterruptResult { InterruptResult(threadId: thread, status: "interrupt_requested") }
    func question(_ environment: String?, thread: String, request: String) async throws -> PendingRequest {
        PendingRequest(requestId: request, questions: [])
    }
    func answer(_ environment: String?, thread: String, request: String, answers: [String: JSONValue]) async throws {
        locked { _answers.append(answers) }
    }
    func milestones(_ type: String, cursor: String?) async throws -> MilestonePage {
        locked { MilestonePage(events: _milestones.filter { $0.type == type }.map { .init(data: $0) }, cursor: "next", truncated: _truncated) }
    }
}

@MainActor struct Harness {
    let service = FakeService()
    let cache = FileCache(directory: FileManager.default.temporaryDirectory.appending(path: "wrist-\(UUID().uuidString)"))
    let secrets = InMemorySecretStore()
    let connections: ConnectionStore
    let connection: Connection

    init() throws {
        let service = service
        connections = ConnectionStore(cache: cache, secrets: secrets) { _, _ in service }
        connection = try connections.save(
            Connection(endpoint: URL(string: "https://e.example/mcp")!, environmentId: "e", serverLabel: "Host", serverVersion: "0.1.18", expiresAt: .distantFuture),
            token: "secret")
    }

    var environment: EnvironmentRef { EnvironmentRef(connectionID: connection.id, label: "Host") }

    func outbox(now: @escaping @Sendable () -> Date = { Date() }) -> Outbox {
        Outbox(connections: connections, cache: cache, now: now, pause: { _ in })
    }

    func conversation(_ outbox: Outbox? = nil) -> ConversationStore {
        ConversationStore(
            conversation: nil, id: ConversationID(environment: environment, threadId: "t"), environment: environment,
            connections: connections, inbox: InboxStore(connections: connections, cache: cache), outbox: outbox ?? self.outbox(), cache: cache)
    }
}

func item(_ position: Int, _ text: String = "", user: Bool = false) -> TimelineItem {
    TimelineItem(position: position, itemId: "i\(position)", type: user ? "user_message" : "assistant_message", text: text, updatedAt: Date(timeIntervalSince1970: Double(position)))
}
