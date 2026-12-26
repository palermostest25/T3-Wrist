import Foundation
import Observation
import SharedStorage
import T3Client
import T3Models

/// The signed-in servers on this device, and the only place that pairs one with its token.
@MainActor @Observable
public final class ConnectionStore {
    public private(set) var connections: [Connection]
    /// Connections whose token the server refused.
    public private(set) var needsSignIn: Set<UUID> = []
    public private(set) var lastReached: [UUID: Date] = [:]

    @ObservationIgnored private var services: [UUID: any T3Service] = [:]
    private let cache: FileCache
    private let secrets: any SecretStore
    private let makeService: @MainActor (Connection, @escaping @Sendable () -> String?) -> any T3Service

    public init(
        cache: FileCache, secrets: any SecretStore,
        makeService: @escaping @MainActor (Connection, @escaping @Sendable () -> String?) -> any T3Service
    ) {
        self.cache = cache
        self.secrets = secrets
        self.makeService = makeService
        connections = cache.load("connections") ?? []
    }

    public convenience init(cache: FileCache, secrets: any SecretStore, clientName: String, clientVersion: String) {
        let transport = URLSessionTransport()
        self.init(cache: cache, secrets: secrets) { connection, token in
            T3Client(
                mcp: MCPClient(
                    endpoint: connection.endpoint, clientName: clientName, clientVersion: clientVersion,
                    transport: transport, token: token))
        }
    }

    public func connection(_ id: UUID) -> Connection? { connections.first { $0.id == id } }

    public func requiresSignIn(_ connection: Connection) -> Bool {
        needsSignIn.contains(connection.id) || connection.isExpired()
    }

    /// Adds a connection, or replaces the one for the same server and keeps its local name.
    @discardableResult
    public func save(_ connection: Connection, token: String) throws -> Connection {
        var connection = connection
        if let existing = connections.first(where: { $0.environmentId == connection.environmentId && $0.id != connection.id }) {
            connection.id = existing.id
            connection.localLabel = connection.localLabel ?? existing.localLabel
        }
        try secrets.setSecret(token, for: connection.id.uuidString)
        update(connection)
        needsSignIn.remove(connection.id)
        services[connection.id] = nil
        return connection
    }

    public func update(_ connection: Connection) {
        if let index = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[index] = connection
        } else {
            connections.append(connection)
        }
        cache.save(connections, as: "connections")
    }

    public func remove(_ id: UUID) {
        connections.removeAll { $0.id == id }
        services[id] = nil
        needsSignIn.remove(id)
        lastReached[id] = nil
        try? secrets.setSecret(nil, for: id.uuidString)
        cache.save(connections, as: "connections")
    }

    public func token(for id: UUID) -> String? { secrets.secret(for: id.uuidString) }

    public func service(for id: UUID) -> (any T3Service)? {
        if let service = services[id] { return service }
        guard let connection = connection(id) else { return nil }
        let service = makeService(connection) { [secrets] in secrets.secret(for: id.uuidString) }
        services[id] = service
        return service
    }

    /// Runs one call and records what its outcome says about the connection.
    public func perform<Result: Sendable>(
        on id: UUID, _ body: @Sendable (any T3Service) async throws -> Result
    ) async throws -> Result {
        guard let connection = connection(id), let service = service(for: id) else { throw T3Error.signInRequired }
        guard !connection.isExpired() else {
            needsSignIn.insert(id)
            throw T3Error.signInRequired
        }
        do {
            let result = try await body(service)
            noteReached(id)
            return result
        } catch let error as T3Error {
            switch error {
            case .signInRequired: needsSignIn.insert(id)
            case .refused, .unsupported: noteReached(id)
            default: break
            }
            throw error
        }
    }

    private func noteReached(_ id: UUID) {
        needsSignIn.remove(id)
        // Written at most once a minute: views and the status sent to the iPhone observe it.
        if let last = lastReached[id], last.timeIntervalSinceNow > -60 { return }
        lastReached[id] = Date()
    }
}
