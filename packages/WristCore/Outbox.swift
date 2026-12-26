import Foundation
import Observation
import SharedStorage
import T3Client
import T3Models

public struct OutboxEntry: Codable, Sendable, Hashable, Identifiable {
    public enum Destination: Codable, Sendable, Hashable {
        case thread(String)
        case newThread(projectId: String, model: ModelSelection?)
    }

    public enum State: Codable, Sendable, Hashable {
        case sending
        /// Not delivered yet. It goes out by itself when the server is reachable again.
        case waiting
        /// Needs a person: refused, signed out, or too old to send without asking.
        case failed(String)
        /// It may have arrived under an earlier sign-in, where its key no longer protects a retry.
        case uncertain
    }

    /// Doubles as T3 Code's `clientRequestId`, which makes a retry return the first result.
    public var id: UUID
    public var environment: EnvironmentRef
    public var destination: Destination
    public var text: String
    public var createdAt: Date
    public var state: State
    /// The sign-in the first attempt used. T3 Code scopes request ids to it.
    public var grantID: UUID
    /// An attempt ended without an answer, so the server may have it.
    public var mayHaveArrived: Bool

    public var threadId: String? {
        if case .thread(let id) = destination { id } else { nil }
    }
}

public struct Delivery: Sendable, Hashable {
    public var threadId: String
    public var messageId: String?
    public var runId: String?
}

/// Every message leaves through here. An entry is on disk before its first request, and it keeps one
/// request id until T3 Code confirms it, so a lost reply never starts the same work twice.
@MainActor @Observable
public final class Outbox {
    public private(set) var entries: [OutboxEntry]

    /// An instruction older than this is not sent without asking: the thread has probably moved on.
    static let autoRetryWindow: TimeInterval = 10 * 60
    static let attempts = 3

    private let connections: ConnectionStore
    private let cache: FileCache
    private let pause: @Sendable (Int) async -> Void
    private let now: @Sendable () -> Date
    @ObservationIgnored private var inFlight: Set<UUID> = []

    public init(
        connections: ConnectionStore, cache: FileCache,
        now: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (Int) async -> Void = { try? await Task.sleep(for: .seconds(1 << $0)) }
    ) {
        self.connections = connections
        self.cache = cache
        self.now = now
        self.pause = pause
        // The app was closed mid-request. The outcome is unknown, so treat it as possibly delivered.
        entries = (cache.load("outbox", as: [OutboxEntry].self) ?? []).map { entry in
            var entry = entry
            if entry.state == .sending {
                entry.state = .waiting
                entry.mayHaveArrived = true
            }
            return entry
        }
    }

    public func entries(in thread: ConversationID) -> [OutboxEntry] {
        entries.filter { $0.environment.id == thread.environment && $0.threadId == thread.threadId }
    }

    @discardableResult
    public func send(_ text: String, to thread: String, in environment: EnvironmentRef) async throws -> Delivery {
        try await submit(text, destination: .thread(thread), environment: environment)
    }

    @discardableResult
    public func startThread(
        _ text: String, project: String, model: ModelSelection?, in environment: EnvironmentRef
    ) async throws -> Delivery {
        try await submit(text, destination: .newThread(projectId: project, model: model), environment: environment)
    }

    private func submit(
        _ text: String, destination: OutboxEntry.Destination, environment: EnvironmentRef
    ) async throws -> Delivery {
        guard let connection = connections.connection(environment.connectionID) else { throw T3Error.signInRequired }
        let entry = OutboxEntry(
            id: UUID(), environment: environment, destination: destination, text: text, createdAt: now(), state: .sending,
            grantID: connection.grantID, mayHaveArrived: false)
        entries.append(entry)
        persist()
        return try await deliver(entry.id)
    }

    /// Sends what is still waiting. Called when the app opens and when the network returns.
    public func flush() async {
        for entry in entries where entry.state == .waiting && !inFlight.contains(entry.id) {
            guard now().timeIntervalSince(entry.createdAt) < Self.autoRetryWindow else {
                set(entry.id, .failed("Not sent. Send it now?"))
                continue
            }
            _ = try? await deliver(entry.id)
        }
    }

    /// The person asked to send this again.
    @discardableResult
    public func retry(_ id: UUID) async throws -> Delivery {
        guard let index = entries.firstIndex(where: { $0.id == id }), !inFlight.contains(id) else { throw CancellationError() }
        if entries[index].state == .uncertain, let connection = connections.connection(entries[index].environment.connectionID) {
            // They confirmed it despite the risk, so it starts over under the current sign-in.
            entries[index].id = UUID()
            entries[index].grantID = connection.grantID
            entries[index].mayHaveArrived = false
        }
        return try await deliver(entries[index].id)
    }

    public func discard(_ id: UUID) {
        guard !inFlight.contains(id) else { return }
        entries.removeAll { $0.id == id }
        persist()
    }

    public func removeAll(for connection: UUID) {
        entries.removeAll { $0.environment.connectionID == connection }
        persist()
    }

    private func deliver(_ id: UUID) async throws -> Delivery {
        guard var entry = entries.first(where: { $0.id == id }), inFlight.insert(id).inserted else { throw CancellationError() }
        defer { inFlight.remove(id) }
        guard let connection = connections.connection(entry.environment.connectionID) else {
            set(id, .failed("This environment was removed."))
            throw T3Error.signInRequired
        }
        if connection.grantID != entry.grantID {
            if entry.mayHaveArrived {
                set(id, .uncertain)
                throw T3Error.interrupted
            }
            entry.grantID = connection.grantID
            modify(id) { $0.grantID = connection.grantID }
        }
        set(id, .sending)

        var attempt = 0
        while true {
            do {
                let request = entry
                let delivery = try await connections.perform(on: connection.id) { try await Self.perform(request, on: $0) }
                entries.removeAll { $0.id == id }
                persist()
                return delivery
            } catch {
                // Leaving the screen cancels the task, not the request, so its outcome is unknown.
                guard let error = error as? T3Error else {
                    modify(id) {
                        $0.mayHaveArrived = true
                        $0.state = .waiting
                    }
                    throw error
                }
                if error.isAmbiguous {
                    entry.mayHaveArrived = true
                    modify(id) { $0.mayHaveArrived = true }
                }
                attempt += 1
                if error.isConnectivity || error.isAmbiguous {
                    if attempt < Self.attempts {
                        await pause(attempt - 1)
                        continue
                    }
                    set(id, .waiting)
                } else {
                    set(id, .failed(error.localizedDescription))
                }
                throw error
            }
        }
    }

    private nonisolated static func perform(_ entry: OutboxEntry, on service: any T3Service) async throws -> Delivery {
        let environment = entry.environment.linkedEnvironmentId
        let requestID = entry.id.uuidString.lowercased()
        switch entry.destination {
        case .thread(let thread):
            let result = try await service.send(environment, thread: thread, message: entry.text, requestID: requestID)
            return Delivery(threadId: result.threadId, messageId: result.messageId, runId: result.runId)
        case .newThread(let project, let model):
            let result = try await service.launch(
                environment, LaunchRequest(projectId: project, message: entry.text, model: model, requestID: requestID))
            return Delivery(threadId: result.threadId, runId: result.runId)
        }
    }

    private func set(_ id: UUID, _ state: OutboxEntry.State) { modify(id) { $0.state = state } }

    private func modify(_ id: UUID, _ change: (inout OutboxEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
        persist()
    }

    private func persist() { cache.save(entries, as: "outbox") }
}
