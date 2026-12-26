import Foundation
import Observation
import SharedStorage
import T3Authentication
import T3Client
import T3Models
import WristCore

/// A sign-in that belongs to the watch. The iPhone keeps a copy of its token for one reason: T3 Code
/// revokes an app's access by its token, and a lost watch cannot do that itself.
struct WatchAuthorization: Codable, Identifiable, Equatable {
    /// The same id as the iPhone's connection to that server.
    var id: UUID
    var connection: Connection
    /// The most it may do, as the server reports it.
    var ceiling: RuntimeMode?
}

@MainActor @Observable
final class PhoneModel {
    let connections: ConnectionStore
    let watch: WatchLink
    private(set) var watchAuthorizations: [WatchAuthorization]
    private(set) var links: [UUID: [EnvironmentLink]] = [:]
    private(set) var reachable: [UUID: Bool] = [:]
    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            cache.save(preferences, as: "preferences")
            syncWatch()
        }
    }

    @ObservationIgnored private let cache = FileCache.standard()
    @ObservationIgnored private let watchSecrets = KeychainStore(service: "wrist.watch")
    @ObservationIgnored private let signIn = SignInCoordinator()

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    init() {
        connections = ConnectionStore(
            cache: cache, secrets: KeychainStore(service: "wrist.connections"), clientName: "Wrist on iPhone", clientVersion: Self.version)
        watchAuthorizations = cache.load("watch-authorizations") ?? []
        preferences = cache.load("preferences") ?? Preferences()
        watch = WatchLink()
        watch.model = self
        watch.start()
    }

    func refresh() async {
        await withTaskGroup(of: Void.self) { group in
            for connection in connections.connections { group.addTask { await self.refresh(connection) } }
        }
    }

    private func refresh(_ connection: Connection) async {
        // Public, so it also tells an offline server from an expired sign-in.
        guard let descriptor = try? await OAuthClient(endpoint: connection.endpoint).descriptor() else {
            reachable[connection.id] = false
            return
        }
        reachable[connection.id] = true
        if var current = connections.connection(connection.id),
            current.serverVersion != descriptor.serverVersion || current.serverLabel != descriptor.label
        {
            current.serverVersion = descriptor.serverVersion
            current.serverLabel = descriptor.label
            connections.update(current)
            syncWatch()
        }
        if let links = try? await connections.perform(on: connection.id, { try await $0.environmentLinks() }) {
            self.links[connection.id] = links.links
        }
    }

    // MARK: Sign-in

    /// Connects this iPhone to a server, or renews its sign-in.
    func connect(to endpoint: URL) async throws -> Connection {
        let (grant, descriptor) = try await signIn.signIn(to: endpoint, as: "Wrist on iPhone")
        let previous = connections.connections.first { $0.environmentId == descriptor.environmentId }
        let connection = try connections.save(
            Connection(
                id: previous?.id ?? UUID(), endpoint: endpoint, environmentId: descriptor.environmentId, serverLabel: descriptor.label,
                localLabel: previous?.localLabel, serverVersion: descriptor.serverVersion,
                isEnabledOnWatch: previous?.isEnabledOnWatch ?? true, expiresAt: grant.expiresAt),
            token: grant.token)
        reachable[connection.id] = true
        await refresh(connection)
        return connection
    }

    /// Signs the watch in separately, so it can be revoked without touching this iPhone.
    func authorizeWatch(for connection: Connection) async throws {
        let (grant, descriptor) = try await signIn.signIn(to: connection.endpoint, as: "Wrist on Apple Watch")
        let oauth = OAuthClient(endpoint: connection.endpoint)
        guard descriptor.environmentId == connection.environmentId else {
            try? await oauth.revoke(token: grant.token)
            throw OAuthError.server("A different environment answered at this address. Connect it again.")
        }
        // The new sign-in replaces the old one, so the old one should not stay valid.
        if let old = watchSecrets.secret(for: connection.id.uuidString) { try? await oauth.revoke(token: old) }

        var watchConnection = connection
        watchConnection.expiresAt = grant.expiresAt
        watchConnection.grantID = UUID()
        watchConnection.isEnabledOnWatch = true
        try watchSecrets.setSecret(grant.token, for: connection.id.uuidString)

        let client = T3Client(
            mcp: MCPClient(
                endpoint: connection.endpoint, clientName: "Wrist on Apple Watch", clientVersion: Self.version,
                transport: URLSessionTransport(), token: { grant.token }))
        let ceiling = grant.canOperate ? try? await client.capabilities(nil).runtimeMode : nil
        watchAuthorizations.removeAll { $0.id == connection.id }
        watchAuthorizations.append(WatchAuthorization(id: connection.id, connection: watchConnection, ceiling: grant.canOperate ? ceiling : nil))
        saveWatchAuthorizations()
        setEnabledOnWatch(true, connection.id)
        // Settings first: the watch drops connections its settings do not list.
        syncWatch()
        watch.deliver(WatchGrant(connection: watchConnection, token: grant.token))
    }

    func authorization(for connection: Connection) -> WatchAuthorization? { watchAuthorizations.first { $0.id == connection.id } }

    /// Ends the watch's access on the server, then on the watch.
    func revokeWatch(_ connection: Connection) async throws {
        if let token = watchSecrets.secret(for: connection.id.uuidString) {
            try await OAuthClient(endpoint: connection.endpoint).revoke(token: token)
        }
        forgetWatch(connection.id)
    }

    /// Signs both devices out of a server and removes it. If the server cannot be reached, `force`
    /// removes it here and leaves the access to be revoked in T3 Code.
    func signOut(_ connection: Connection, force: Bool = false) async throws {
        let oauth = OAuthClient(endpoint: connection.endpoint)
        do {
            if let token = watchSecrets.secret(for: connection.id.uuidString) { try await oauth.revoke(token: token) }
            if let token = connections.token(for: connection.id) { try await oauth.revoke(token: token) }
        } catch where force {}
        forgetWatch(connection.id)
        connections.remove(connection.id)
        links[connection.id] = nil
        reachable[connection.id] = nil
        syncWatch()
    }

    private func forgetWatch(_ id: UUID) {
        try? watchSecrets.setSecret(nil, for: id.uuidString)
        watchAuthorizations.removeAll { $0.id == id }
        saveWatchAuthorizations()
        syncWatch()
    }

    private func saveWatchAuthorizations() { cache.save(watchAuthorizations, as: "watch-authorizations") }

    // MARK: Settings

    func rename(_ connection: Connection, to label: String) {
        var updated = connection
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.localLabel = label.isEmpty || label == connection.serverLabel ? nil : label
        connections.update(updated)
        syncWatch()
    }

    func setEnabledOnWatch(_ isEnabled: Bool, _ id: UUID) {
        guard var connection = connections.connection(id) else { return }
        connection.isEnabledOnWatch = isEnabled
        connections.update(connection)
        syncWatch()
    }

    func syncWatch() {
        let entries = watchAuthorizations.compactMap { authorization -> WatchContext.Entry? in
            guard let connection = connections.connection(authorization.id) else { return nil }
            return .init(
                id: connection.id, grantID: authorization.connection.grantID, label: connection.label, isEnabled: connection.isEnabledOnWatch)
        }
        watch.send(WatchContext(connections: entries, preferences: preferences))
    }

    /// The watch app was reinstalled, or missed a delivery. The system drops deliveries made before the
    /// watch app is installed, so `onlyMissing` sends what the watch has not confirmed.
    func redeliver(onlyMissing: Bool = false) {
        syncWatch()
        let confirmed = Set(onlyMissing ? watch.status?.checks.map(\.grantID) ?? [] : [])
        for authorization in watchAuthorizations where !confirmed.contains(authorization.connection.grantID) {
            guard let token = watchSecrets.secret(for: authorization.id.uuidString) else { continue }
            watch.deliver(WatchGrant(connection: authorization.connection, token: token))
        }
    }

    // MARK: Diagnostics

    func diagnose(_ connection: Connection) async -> [DiagnosticReport.Check] {
        var checks: [DiagnosticReport.Check] = []
        func add(_ name: String, _ outcome: DiagnosticReport.Check.Outcome, _ detail: String) {
            checks.append(.init(name: name, outcome: outcome, detail: detail))
        }

        let oauth = OAuthClient(endpoint: connection.endpoint)
        do {
            let started = Date()
            let descriptor = try await oauth.descriptor()
            add("Server", .passed, "T3 Code \(descriptor.serverVersion), \(Int(Date().timeIntervalSince(started) * 1000)) ms")
            add("Route", .passed, Endpoint.isT3Connect(connection.endpoint) ? "T3 Connect" : "The server’s own address")
            add(
                "One-tap approval", descriptor.supports("mcpHostedApproval") ? .passed : .skipped,
                descriptor.supports("mcpHostedApproval") ? "Available with T3 Connect" : "Needs a newer T3 Code. Pairing codes still work.")
        } catch {
            add("Server", .failed, error.localizedDescription)
            return checks
        }

        do {
            let transport = URLSessionTransport()
            let token = connections.token(for: connection.id)
            let client = T3Client(
                mcp: MCPClient(
                    endpoint: connection.endpoint, clientName: "Wrist on iPhone", clientVersion: Self.version, transport: transport,
                    token: { token }))
            let tools = try await client.toolNames()
            add("iPhone sign-in", .passed, "Valid until \(connection.expiresAt.formatted(date: .abbreviated, time: .omitted))")
            for (name, needed) in [
                ("Reading threads", RequiredTools.reading), ("Messaging", RequiredTools.messaging), ("Questions", RequiredTools.questions),
                ("Models", RequiredTools.models),
            ] {
                let missing = needed.subtracting(tools).sorted()
                add(name, missing.isEmpty ? .passed : .failed, missing.isEmpty ? "Supported" : "Missing \(missing.joined(separator: ", "))")
            }
            do {
                _ = try await client.milestones("thread.run_settled", cursor: nil)
                add("Notifications", .passed, "Supported")
            } catch {
                add("Notifications", .failed, "This T3 Code version has no MCP events")
            }
        } catch {
            add("iPhone sign-in", .failed, error.localizedDescription)
        }

        if let authorization = authorization(for: connection) {
            let expiry = authorization.connection.expiresAt
            add("Watch sign-in", expiry > .now ? .passed : .failed, "\(authorization.ceiling?.label ?? "Read only"), until \(expiry.formatted(date: .abbreviated, time: .omitted))")
            if let check = watch.status?.checks.first(where: { $0.connectionID == connection.id }) {
                let reached = check.lastReached.map { "Reached T3 Code \($0.formatted(.relative(presentation: .named)))\(check.wasStandalone ? " on its own network" : " through iPhone")" }
                add("Watch connection", check.needsSignIn ? .failed : check.lastReached == nil ? .skipped : .passed, check.needsSignIn ? "Needs to sign in again" : reached ?? "Not used yet")
            } else {
                add("Watch connection", .skipped, "Open Wrist on the watch once")
            }
        } else {
            add("Watch sign-in", .skipped, "Not authorized")
        }
        return checks
    }
}
