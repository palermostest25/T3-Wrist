import DesignSystem
import Network
import Observation
import SharedStorage
import SwiftUI
import T3Client
import T3Models
import WatchKit
import WidgetKit
import WristCore

@MainActor @Observable
final class WatchModel {
    let connections: ConnectionStore
    let inbox: InboxStore
    let outbox: Outbox
    let cache: FileCache
    let link: PhoneLink
    private(set) var preferences: Preferences
    var path: [ConversationID] = []
    /// The network the watch uses now. `nil` while there is none.
    private(set) var network: NetworkKind?

    enum NetworkKind: String { case wifi = "Wi-Fi", cellular = "Cellular", phone = "iPhone" }

    @ObservationIgnored private let monitor: AttentionMonitor
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var drafts: [String: String]
    @ObservationIgnored private var speaker: Speaker?
    @ObservationIgnored private var shownAttention: Int?

    init() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        cache = .standard(appGroup: Bundle.main.object(forInfoDictionaryKey: "WristAppGroup") as? String)
        connections = ConnectionStore(
            cache: cache, secrets: KeychainStore(service: "wrist.connections"), clientName: "Wrist on Apple Watch",
            clientVersion: version)
        #if DEBUG
            Self.signInForUITests(connections)
        #endif
        inbox = InboxStore(connections: connections, cache: cache)
        outbox = Outbox(connections: connections, cache: cache)
        monitor = AttentionMonitor(connections: connections, inbox: inbox, cache: cache)
        preferences = cache.load("preferences") ?? Preferences()
        drafts = cache.load("drafts") ?? [:]
        link = PhoneLink(appVersion: version)
        link.model = self
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let kind: NetworkKind? =
                path.status != .satisfied
                ? nil : path.usesInterfaceType(.cellular) ? .cellular : path.usesInterfaceType(.wifi) ? .wifi : .phone
            Task { @MainActor in self?.networkChanged(to: kind) }
        }
        pathMonitor.start(queue: .main)
    }

    #if DEBUG
        /// The simulator cannot pair with an iPhone in CI, so UI tests hand over the sign-in themselves.
        /// It is for tests/stub_server.py on this machine and nothing else.
        private static func signInForUITests(_ connections: ConnectionStore) {
            guard let port = ProcessInfo.processInfo.environment["WRIST_STUB_PORT"].flatMap(Int.init),
                let endpoint = URL(string: "http://127.0.0.1:\(port)/mcp")
            else { return }
            _ = try? connections.save(
                Connection(
                    endpoint: endpoint, environmentId: "stub", serverLabel: "Studio", serverVersion: "0.1.18",
                    expiresAt: Date(timeIntervalSinceNow: 86_400)), token: "ui-test")
        }
    #endif

    // MARK: Lifecycle

    func activate() {
        Task {
            await outbox.flush()
            await refresh()
        }
    }

    func refresh() async {
        await inbox.refresh()
        updateComplication()
        link.sendStatus()
    }

    private func networkChanged(to kind: NetworkKind?) {
        let recovered = network == nil && kind != nil
        network = kind
        if recovered, WKApplication.shared().applicationState == .active { activate() }
    }

    private func updateComplication() {
        guard shownAttention != inbox.attentionCount else { return }
        shownAttention = inbox.attentionCount
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// watchOS decides when this runs: at best a few times an hour, more often with the complication
    /// on the current face.
    func scheduleBackgroundCheck() {
        guard !connections.connections.isEmpty else { return }
        let interval: TimeInterval = inbox.conversations.contains { $0.state.isBusy } ? 15 * 60 : 45 * 60
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date(timeIntervalSinceNow: interval), userInfo: nil) { @Sendable _ in }
    }

    func backgroundCheck() async {
        await inbox.refresh(loadsPreviews: false)
        let alerts = await monitor.check(preferences.notifications)
        await Notifications.post(alerts.filter { path.last != $0.conversation || WKApplication.shared().applicationState != .active })
        updateComplication()
    }

    // MARK: Conversations

    func environment(for id: ConversationID) -> EnvironmentRef? {
        inbox.environments.first { $0.id == id.environment }
            ?? connections.connections.map { EnvironmentRef(connectionID: $0.id, label: $0.label) }.first { $0.id == id.environment }
    }

    func conversationStore(for id: ConversationID) -> ConversationStore? {
        guard let environment = environment(for: id) else { return nil }
        return ConversationStore(
            conversation: inbox.conversation(id), id: id, environment: environment, connections: connections, inbox: inbox,
            outbox: outbox, cache: cache)
    }

    func open(_ url: URL) {
        if let id = ConversationID(url: url), environment(for: id) != nil { path = [id] } else { path = [] }
    }

    func reply(_ text: String, to id: ConversationID) async {
        guard let environment = environment(for: id) else { return }
        do { try await outbox.send(text, to: id.threadId, in: environment) } catch {
            await Notifications.postSendFailure(id, title: inbox.conversation(id)?.thread.title ?? "Message not sent", error: error)
        }
    }

    func draft(for key: String) -> String { drafts[key] ?? "" }

    func setDraft(_ text: String, for key: String) {
        drafts[key] = text.isEmpty ? nil : text
        cache.save(drafts, as: "drafts")
    }

    func speechOutput() -> Speaker {
        let speaker = speaker ?? Speaker()
        self.speaker = speaker
        speaker.rate = preferences.speechRate
        speaker.voice = preferences.speechVoice
        speaker.isMuted = !preferences.speaksReplies
        return speaker
    }

    /// Remembers what a new thread was started with. The iPhone's defaults still win when they change.
    func remember(project: String, model: ModelSelection?, in environment: EnvironmentRef) {
        cache.save(environment.id, as: "last-environment")
        cache.save(Preferences.NewThreadDefaults(projectId: project, model: model), as: "last-new-thread-\(environment.id)")
    }

    func lastEnvironment() -> EnvironmentRef? {
        let id: String? = cache.load("last-environment")
        return inbox.environments.first { $0.id == id } ?? inbox.environments.first
    }

    func newThreadDefaults(in environment: EnvironmentRef) -> Preferences.NewThreadDefaults {
        cache.load("last-new-thread-\(environment.id)") ?? preferences.newThread[environment.id] ?? .init()
    }

    // MARK: From the iPhone

    func apply(_ grant: WatchGrant) {
        do { try connections.save(grant.connection, token: grant.token) } catch { return }
        WKInterfaceDevice.current().play(.success)
        Task {
            await Notifications.requestPermission()
            await refresh()
        }
    }

    func apply(_ context: WatchContext) {
        let entries = Dictionary(context.connections.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for connection in connections.connections {
            guard let entry = entries[connection.id] else {
                signOut(connection.id)
                continue
            }
            var updated = connection
            updated.localLabel = entry.label
            updated.isEnabledOnWatch = entry.isEnabled
            if updated != connection { connections.update(updated) }
        }
        for (id, defaults) in context.preferences.newThread where defaults != preferences.newThread[id] {
            cache.remove("last-new-thread-\(id)")
        }
        preferences = context.preferences
        cache.save(preferences, as: "preferences")
        Task { await refresh() }
    }

    private func signOut(_ id: UUID) {
        connections.remove(id)
        inbox.forget(id)
        outbox.removeAll(for: id)
        cache.removeAll(prefix: "thread-\(id.uuidString)")
        path.removeAll { $0.environment.hasPrefix(id.uuidString) }
    }

    func status(appVersion: String) -> WatchStatus {
        WatchStatus(
            appVersion: appVersion,
            checks: connections.connections.map {
                .init(
                    connectionID: $0.id, grantID: $0.grantID, lastReached: connections.lastReached[$0.id],
                    wasStandalone: network == .wifi || network == .cellular, needsSignIn: connections.requiresSignIn($0))
            })
    }
}
