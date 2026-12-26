import Foundation
import Observation
import SharedStorage
import T3Client
import T3Models

/// One open conversation: its messages, live state and pending requests.
@MainActor @Observable
public final class ConversationStore {
    public let environment: EnvironmentRef
    public let threadId: String

    public private(set) var title: String
    public private(set) var detail: ThreadDetail?
    /// Messages, oldest first.
    public private(set) var items: [TimelineItem] = []
    public private(set) var earlierPosition: Int?
    /// What the agent is doing now, from its latest activity item.
    public private(set) var activity: TimelineItem?
    public private(set) var question: PendingRequest?
    /// The approval the agent waits on. T3 Code only lets its own clients answer it.
    public private(set) var approval: TimelineItem?
    /// Messages came from the last visit and no refresh has confirmed them.
    public private(set) var isCached = false
    public private(set) var isLoadingEarlier = false
    public private(set) var error: T3Error?
    public private(set) var isStopping = false

    static let pageSize = 20
    static let cachedItems = 20

    private let connections: ConnectionStore
    private let inbox: InboxStore
    private let cache: FileCache
    public let outbox: Outbox

    public init(
        conversation: Conversation?, id: ConversationID, environment: EnvironmentRef, connections: ConnectionStore,
        inbox: InboxStore, outbox: Outbox, cache: FileCache
    ) {
        self.environment = environment
        threadId = id.threadId
        title = conversation?.thread.title ?? "Thread"
        self.connections = connections
        self.inbox = inbox
        self.outbox = outbox
        self.cache = cache
        if let saved: ThreadPage = cache.load(cacheName) {
            detail = saved.thread
            title = saved.thread.title
            items = saved.items
            isCached = true
        }
    }

    public var id: ConversationID { ConversationID(environment: environment, threadId: threadId) }
    public var pending: [OutboxEntry] { outbox.entries(in: id) }
    public var hasEarlier: Bool { earlierPosition != nil }

    public var state: AgentState {
        guard let detail else { return inbox.conversation(id)?.state ?? .idle }
        return AgentState(detail: detail)
    }

    public var isOffline: Bool { error?.isConnectivity == true }
    public var canSend: Bool { detail?.readOnly != true }

    private var cacheName: String { "thread-\(environment.connectionID.uuidString)-\(threadId)" }

    /// Keeps the conversation current while it is on screen. watchOS suspends it with the app.
    public func follow() async {
        var quietRounds = 0
        while !Task.isCancelled {
            let before = (items.last?.updatedAt, activity?.id, state)
            await refresh()
            let changed = before != (items.last?.updatedAt, activity?.id, state)
            quietRounds = changed ? 0 : quietRounds + 1
            try? await Task.sleep(for: Self.interval(state: state, quietRounds: quietRounds, isOffline: isOffline))
        }
    }

    /// Fast while the agent works, slower as nothing changes, slow once it is done.
    static func interval(state: AgentState, quietRounds: Int, isOffline: Bool) -> Duration {
        if isOffline { return .seconds(min(5 + 5 * quietRounds, 30)) }
        if state.isBusy { return .seconds(min(3 + quietRounds, 8)) }
        return .seconds(min(10 + 5 * quietRounds, 30))
    }

    public func refresh() async {
        let target = environment.linkedEnvironmentId
        let threadId = threadId
        do {
            let page = try await perform {
                try await $0.thread(target, id: threadId, before: nil, limit: Self.pageSize, view: .messages)
            }
            apply(page)
            error = nil
            await loadRequests()
            if state.isBusy {
                activity = try? await perform {
                    try await $0.thread(target, id: threadId, before: nil, limit: 1, view: .activity)
                }.items.last
            } else {
                activity = nil
            }
        } catch let error as T3Error {
            self.error = error
        } catch {}
    }

    func apply(_ page: ThreadPage) {
        let merged = Self.merge(items, latest: page)
        items = merged.items
        if merged.replacedAll { earlierPosition = page.earlierPosition }
        detail = page.thread
        title = page.thread.title
        isCached = false
        cache.save(ThreadPage(thread: page.thread, items: items.suffix(Self.cachedItems)), as: cacheName)
        inbox.setPreview(id, from: items.last, at: page.thread.updatedAt ?? Date())
        inbox.markRead(id, at: max(page.thread.updatedAt ?? Date(), Date()))
    }

    /// Replaces the tail with the server's page and keeps older messages already loaded. When the
    /// page does not reach them, they are dropped rather than shown next to a hidden gap.
    static func merge(_ existing: [TimelineItem], latest page: ThreadPage) -> (items: [TimelineItem], replacedAll: Bool) {
        guard let first = page.items.first else { return ([], true) }
        let older = existing.filter { $0.position < first.position }
        let overlaps = existing.contains { $0.position >= first.position }
        guard !older.isEmpty, overlaps else { return (page.items, true) }
        return (older + page.items, false)
    }

    public func loadEarlier() async {
        guard let earlierPosition, !isLoadingEarlier else { return }
        isLoadingEarlier = true
        defer { isLoadingEarlier = false }
        let target = environment.linkedEnvironmentId
        let threadId = threadId
        do {
            let page = try await perform {
                try await $0.thread(target, id: threadId, before: earlierPosition, limit: Self.pageSize, view: .messages)
            }
            guard self.earlierPosition == earlierPosition else { return }
            let known = Set(items.map(\.itemId))
            items = page.items.filter { !known.contains($0.itemId) } + items
            self.earlierPosition = page.items.isEmpty ? nil : page.earlierPosition
        } catch let error as T3Error {
            self.error = error
        } catch {}
    }

    /// Loads the rest of a message that was cut at the page limit.
    public func loadRest(of item: TimelineItem) async {
        guard let offset = item.nextTextOffset else { return }
        let target = environment.linkedEnvironmentId
        let threadId = threadId
        guard let more = try? await perform({ try await $0.itemText(target, thread: threadId, item: item.itemId, offset: offset) }),
            let index = items.firstIndex(where: { $0.itemId == item.itemId })
        else { return }
        items[index].text = (items[index].text ?? "") + (more.text ?? "")
        items[index].nextTextOffset = more.nextTextOffset
        items[index].textTruncated = more.nextTextOffset != nil
    }

    /// The tool calls and other steps around the messages, newest page only.
    public func recentActivity() async throws -> [TimelineItem] {
        let target = environment.linkedEnvironmentId
        let threadId = threadId
        return try await perform { try await $0.thread(target, id: threadId, before: nil, limit: 40, view: .activity) }.items
            .filter { !$0.isUserMessage && !$0.isAssistantMessage }
    }

    @discardableResult
    public func send(_ text: String) async throws -> Delivery {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CancellationError() }
        let delivery = try await outbox.send(text, to: threadId, in: environment)
        await refresh()
        return delivery
    }

    public func stop() async throws {
        guard !isStopping else { return }
        isStopping = true
        defer { isStopping = false }
        let target = environment.linkedEnvironmentId
        let threadId = threadId
        let requestID = UUID().uuidString.lowercased()
        _ = try await perform { try await $0.stop(target, thread: threadId, requestID: requestID) }
        await refresh()
    }

    private func loadRequests() async {
        let target = environment.linkedEnvironmentId
        let threadId = threadId
        if let requestID = detail?.pendingQuestionRequestIds?.first {
            if question?.requestId != requestID {
                question = try? await perform { try await $0.question(target, thread: threadId, request: requestID) }
            }
        } else {
            question = nil
        }
        if detail?.waitsOnApproval == true {
            if approval == nil {
                approval = try? await perform { try await $0.thread(target, id: threadId, before: nil, limit: 20, view: .activity) }
                    .items.last { $0.type == "approval_request" }
            }
        } else {
            approval = nil
        }
    }

    public enum AnswerOutcome: Sendable { case answered, alreadyResolved }

    /// Answers a question once. It checks that the question is still open and never retries by itself,
    /// because T3 Code takes no request id here.
    public func answer(_ request: PendingRequest, _ answers: [String: JSONValue]) async throws -> AnswerOutcome {
        let target = environment.linkedEnvironmentId
        let threadId = threadId
        do {
            let page = try await perform {
                try await $0.thread(target, id: threadId, before: nil, limit: Self.pageSize, view: .messages)
            }
            apply(page)
            guard page.thread.pendingQuestionRequestIds?.contains(request.requestId) == true else {
                question = nil
                return .alreadyResolved
            }
            try await perform { try await $0.answer(target, thread: threadId, request: request.requestId, answers: answers) }
        } catch {
            await refresh()
            // The reply was lost, but the question is gone, so the answer arrived.
            if (error as? T3Error)?.isAmbiguous == true, detail?.pendingQuestionRequestIds?.contains(request.requestId) != true,
                self.error == nil
            {
                return .answered
            }
            throw error
        }
        question = nil
        await refresh()
        return .answered
    }

    private func perform<Result: Sendable>(
        _ body: @Sendable (any T3Service) async throws -> Result
    ) async throws -> Result {
        try await connections.perform(on: environment.connectionID, body)
    }
}

/// Answers being filled in, in the shape the official clients submit.
public struct AnswerDraft: Sendable, Equatable {
    public var selections: [String: [String]] = [:]
    public var custom: [String: String] = [:]

    public init() {}

    public mutating func toggle(_ option: PendingQuestion.Option, in question: PendingQuestion) {
        custom[question.id] = nil
        var selected = selections[question.id] ?? []
        if question.multiSelect == true {
            if let index = selected.firstIndex(of: option.answer) { selected.remove(at: index) } else { selected.append(option.answer) }
        } else {
            selected = [option.answer]
        }
        selections[question.id] = selected
    }

    public func isSelected(_ option: PendingQuestion.Option, in question: PendingQuestion) -> Bool {
        selections[question.id]?.contains(option.answer) == true
    }

    /// `nil` until every required question has an answer.
    public func answers(to questions: [PendingQuestion]) -> [String: JSONValue]? {
        var answers: [String: JSONValue] = [:]
        for question in questions {
            let text = custom[question.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let selected = selections[question.id] ?? []
            if !text.isEmpty, question.allowCustomAnswer != false {
                answers[question.id] = .string(text)
            } else if question.multiSelect == true, !selected.isEmpty, selected.count >= question.minSelections ?? 1 {
                // In the order the question lists them.
                answers[question.id] = .array(question.options.map(\.answer).filter(selected.contains).map(JSONValue.string))
            } else if question.multiSelect != true, let choice = selected.first {
                answers[question.id] = .string(choice)
            } else if question.required != false {
                return nil
            }
        }
        return answers
    }
}
