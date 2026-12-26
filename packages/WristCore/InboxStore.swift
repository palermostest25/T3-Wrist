import Foundation
import Observation
import SharedStorage
import T3Client
import T3Models

public struct EnvironmentStatus: Sendable, Hashable, Identifiable {
    public enum State: Sendable, Hashable { case loading, live, offline, needsSignIn, failed(String) }
    public var environment: EnvironmentRef
    public var state: State
    public var updatedAt: Date?
    public var id: String { environment.id }
}

/// The conversation list across every enabled environment.
@MainActor @Observable
public final class InboxStore {
    public private(set) var conversations: [Conversation] = []
    public private(set) var statuses: [EnvironmentStatus] = []
    public private(set) var projects: [String: [Project]] = [:]
    public private(set) var isRefreshing = false
    /// No refresh has finished since launch, so rows come from the last session.
    public private(set) var isShowingCache = true
    public var includesSettled = false

    private struct Snapshot: Codable {
        var environment: EnvironmentRef
        var conversations: [Conversation]
        var projects: [Project]
        var updatedAt: Date
    }

    private struct ReadMarks: Codable {
        /// Threads older than the first launch count as read.
        var baseline: Date
        var seen: [String: Date]
    }

    static let previewLimit = 12

    private let connections: ConnectionStore
    private let cache: FileCache
    private var marks: ReadMarks
    @ObservationIgnored private var projectsReadAt: [String: Date] = [:]

    public init(connections: ConnectionStore, cache: FileCache) {
        self.connections = connections
        self.cache = cache
        if let saved: ReadMarks = cache.load("read-marks") {
            marks = saved
        } else {
            marks = ReadMarks(baseline: Date(), seen: [:])
            cache.save(marks, as: "read-marks")
        }
        for snapshot in cache.load("inbox", as: [Snapshot].self) ?? []
        where connections.connection(snapshot.environment.connectionID)?.isEnabledOnWatch == true {
            conversations += snapshot.conversations
            projects[snapshot.environment.id] = snapshot.projects
            statuses.append(EnvironmentStatus(environment: snapshot.environment, state: .loading, updatedAt: snapshot.updatedAt))
        }
        conversations = Self.sorted(conversations)
    }

    public var environments: [EnvironmentRef] { statuses.map(\.environment) }
    public var attentionCount: Int { conversations.count { $0.state.needsAttention } }

    public func conversation(_ id: ConversationID) -> Conversation? { conversations.first { $0.id == id } }

    public func isUnread(_ conversation: Conversation) -> Bool {
        guard !conversation.state.isBusy else { return false }
        return conversation.thread.updatedAt > (marks.seen[Self.key(conversation.id)] ?? marks.baseline)
    }

    public func markRead(_ id: ConversationID, at date: Date = Date()) {
        marks.seen[Self.key(id)] = date
        // Keep the file small: a mark older than two months says nothing the baseline cannot.
        if marks.seen.count > 400 { marks.seen = marks.seen.filter { $0.value > date.addingTimeInterval(-60 * 86_400) } }
        cache.save(marks, as: "read-marks")
    }

    /// Attention first, then most recent activity.
    static func sorted(_ conversations: [Conversation]) -> [Conversation] {
        conversations.sorted { left, right in
            if left.state.needsAttention != right.state.needsAttention { return left.state.needsAttention }
            if left.thread.updatedAt != right.thread.updatedAt { return left.thread.updatedAt > right.thread.updatedAt }
            return left.thread.threadId < right.thread.threadId
        }
    }

    public func refresh(loadsPreviews: Bool = true) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let enabled = connections.connections.filter(\.isEnabledOnWatch)
        let enabledIDs = Set(enabled.map(\.id))
        conversations.removeAll { !enabledIDs.contains($0.environment.connectionID) }
        statuses.removeAll { !enabledIDs.contains($0.environment.connectionID) }

        // Task groups inherit nothing from the actor, so each child hops back only to store its result.
        await withTaskGroup(of: Void.self) { group in
            for connection in enabled { group.addTask { await self.refresh(connection) } }
        }
        if !statuses.contains(where: { $0.state == .loading }) { isShowingCache = false }
        persist()
        if loadsPreviews {
            await refreshPreviews()
            persist()
        }
    }

    private func refresh(_ connection: Connection) async {
        let host = EnvironmentRef(connectionID: connection.id, label: connection.label)
        guard await refresh(host) else {
            // Linked environments are reached through the host, so they share its fate.
            let state = statuses.first { $0.id == host.id }?.state ?? .offline
            for index in statuses.indices where statuses[index].environment.connectionID == connection.id {
                statuses[index].state = state
            }
            return
        }
        guard let links = try? await connections.perform(on: connection.id, { try await $0.environmentLinks() }).links else {
            return
        }
        let linked = links.map {
            EnvironmentRef(connectionID: connection.id, linkedEnvironmentId: $0.environmentId, label: $0.label)
        }
        let known = Set(linked.map(\.id) + [host.id])
        statuses.removeAll { $0.environment.connectionID == connection.id && !known.contains($0.id) }
        conversations.removeAll { $0.environment.connectionID == connection.id && !known.contains($0.environment.id) }
        for (link, environment) in zip(links, linked) {
            if link.status == "reachable" {
                _ = await refresh(environment)
            } else {
                setStatus(environment, link.status == "expired" ? .failed("Link expired") : .offline)
            }
        }
    }

    private func refresh(_ environment: EnvironmentRef) async -> Bool {
        if !statuses.contains(where: { $0.id == environment.id }) { setStatus(environment, .loading) }
        let target = environment.linkedEnvironmentId
        let includesSettled = includesSettled
        do {
            if projects[environment.id] == nil || (projectsReadAt[environment.id]?.timeIntervalSinceNow ?? -.infinity) < -300 {
                projects[environment.id] = try await connections.perform(on: environment.connectionID) {
                    try await $0.projects(target)
                }
                projectsReadAt[environment.id] = Date()
            }
            let threads = try await connections.perform(on: environment.connectionID) {
                try await $0.threads(target, includeSettled: includesSettled, limit: 40)
            }
            apply(threads, to: environment)
            setStatus(environment, .live, updatedAt: Date())
            return true
        } catch let error as T3Error {
            switch error {
            case .signInRequired: setStatus(environment, .needsSignIn)
            case _ where error.isConnectivity: setStatus(environment, .offline)
            default: setStatus(environment, .failed(error.localizedDescription))
            }
        } catch {
            setStatus(environment, .offline)
        }
        return false
    }

    func apply(_ threads: [ThreadSummary], to environment: EnvironmentRef) {
        let previous = Dictionary(
            conversations.filter { $0.environment.id == environment.id }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let titles = Dictionary((projects[environment.id] ?? []).map { ($0.id, $0.title) }, uniquingKeysWith: { $1 })
        let fresh = threads.filter { $0.snoozed != true && $0.readOnly != true }.map { thread in
            var row = Conversation(
                environment: environment, thread: thread, projectTitle: thread.projectId.flatMap { titles[$0] })
            if let old = previous[row.id] {
                row.preview = old.preview
                row.previewIsFromUser = old.previewIsFromUser
                row.previewedAt = old.previewedAt
            }
            return row
        }
        conversations = Self.sorted(conversations.filter { $0.environment.id != environment.id } + fresh)
    }

    /// T3 Code's thread list has no message text, so the top rows read their latest message.
    private func refreshPreviews() async {
        let stale = conversations.prefix(Self.previewLimit).filter { row in
            guard let previewedAt = row.previewedAt else { return true }
            // A busy thread changes every second. Its row shows "Working" anyway.
            return row.state.isBusy ? false : row.thread.updatedAt > previewedAt
        }
        var queue = stale[...]
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                guard let row = queue.popFirst() else { break }
                group.addTask { await self.loadPreview(row) }
            }
            while await group.next() != nil {
                if let row = queue.popFirst() { group.addTask { await self.loadPreview(row) } }
            }
        }
    }

    private func loadPreview(_ row: Conversation) async {
        let target = row.environment.linkedEnvironmentId
        let threadId = row.thread.threadId
        guard
            let page = try? await connections.perform(on: row.environment.connectionID, {
                try await $0.thread(target, id: threadId, before: nil, limit: 1, view: .messages)
            })
        else { return }
        setPreview(row.id, from: page.items.last, at: row.thread.updatedAt)
    }

    /// Also called by an open conversation, which already has the newest message.
    public func setPreview(_ id: ConversationID, from item: TimelineItem?, at date: Date) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].preview = item?.text.map { Markdown.plainText($0, limit: 120) }
        conversations[index].previewIsFromUser = item?.isUserMessage
        conversations[index].previewedAt = date
    }

    public func forget(_ connection: UUID) {
        conversations.removeAll { $0.environment.connectionID == connection }
        statuses.removeAll { $0.environment.connectionID == connection }
        persist()
    }

    private func setStatus(_ environment: EnvironmentRef, _ state: EnvironmentStatus.State, updatedAt: Date? = nil) {
        if let index = statuses.firstIndex(where: { $0.id == environment.id }) {
            statuses[index].environment = environment
            statuses[index].state = state
            if let updatedAt { statuses[index].updatedAt = updatedAt }
        } else {
            statuses.append(EnvironmentStatus(environment: environment, state: state, updatedAt: updatedAt))
        }
    }

    private func persist() {
        cache.save(
            statuses.compactMap { status -> Snapshot? in
                guard let updatedAt = status.updatedAt else { return nil }
                return Snapshot(
                    environment: status.environment,
                    conversations: conversations.filter { $0.environment.id == status.id },
                    projects: projects[status.id] ?? [], updatedAt: updatedAt)
            }, as: "inbox")
        cache.save(attentionCount, as: "attention")
    }

    private static func key(_ id: ConversationID) -> String { "\(id.environment)#\(id.threadId)" }
}
