import Foundation
import SharedStorage
import T3Client
import T3Models

public struct AttentionAlert: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable { case completed, failed, question, approval }
    public var id: String
    public var kind: Kind
    public var conversation: ConversationID
    public var title: String
    public var body: String
}

/// Turns T3 Code's milestone events into alerts.
///
/// It runs in the background refresh watchOS grants, a few times an hour at most. Cursors make each
/// check cheap and complete: whatever happened since the last one is returned once.
@MainActor
public final class AttentionMonitor {
    private struct State: Codable {
        var cursors: [String: String] = [:]
        var checkedAt: [String: Date] = [:]
    }

    /// Alerts for things that happened longer ago than this are noise.
    static let maximumAge: TimeInterval = 6 * 3600

    private let connections: ConnectionStore
    private let inbox: InboxStore
    private let cache: FileCache
    private var state: State

    public init(connections: ConnectionStore, inbox: InboxStore, cache: FileCache) {
        self.connections = connections
        self.inbox = inbox
        self.cache = cache
        state = cache.load("attention-cursors") ?? State()
    }

    public func check(_ preferences: Preferences.Notifications, now: Date = Date()) async -> [AttentionAlert] {
        var alerts: [AttentionAlert] = []
        for connection in connections.connections where connection.isEnabledOnWatch && !connections.requiresSignIn(connection) {
            var types: [String] = []
            if preferences.needsInput { types.append("thread.needs_input") }
            if preferences.completed || preferences.failed { types.append("thread.run_settled") }
            for type in types {
                // Scoped to the sign-in: a cursor from before says nothing about what was already shown.
                let key = "\(connection.grantID.uuidString)/\(type)"
                let cursor = state.cursors[key]
                guard let page = try? await connections.perform(on: connection.id, { try await $0.milestones(type, cursor: cursor) })
                else { continue }
                let since = max(state.checkedAt[key] ?? now, now.addingTimeInterval(-Self.maximumAge))
                state.cursors[key] = page.cursor
                state.checkedAt[key] = now
                // The first check only sets the starting point.
                guard cursor != nil else { continue }
                // After a server restart the cursor is unknown and everything buffered comes back.
                let events = page.events.map(\.data).filter { $0.occurredAt > (page.truncated == true ? since : now.addingTimeInterval(-Self.maximumAge)) }
                alerts += events.compactMap { alert($0, connection: connection, preferences: preferences) }
            }
        }
        cache.save(state, as: "attention-cursors")

        // A question that was answered meanwhile needs no alert.
        return alerts.filter { alert in
            guard alert.kind == .question || alert.kind == .approval else { return true }
            return inbox.conversation(alert.conversation)?.state.needsAttention ?? true
        }
    }

    private func alert(_ event: Milestone, connection: Connection, preferences: Preferences.Notifications) -> AttentionAlert? {
        guard let threadId = event.threadId, event.isSubagentChild != true else { return nil }
        let kind: AttentionAlert.Kind
        switch (event.type, event.outcome, event.kind) {
        case ("thread.run_settled", "completed", _) where preferences.completed: kind = .completed
        case ("thread.run_settled", "failed", _) where preferences.failed: kind = .failed
        case ("thread.needs_input", _, "approval"): kind = .approval
        case ("thread.needs_input", _, _): kind = .question
        default: return nil
        }
        let id = ConversationID(environment: EnvironmentRef(connectionID: connection.id, label: connection.label), threadId: threadId)
        let conversation = inbox.conversation(id)
        let body =
            switch kind {
            case .completed: conversation?.previewIsFromUser == false ? conversation?.preview ?? "Done" : "Done"
            case .failed: "The turn failed"
            case .question: "Has a question for you"
            case .approval: "Needs approval in T3 Code"
            }
        return AttentionAlert(id: event.id, kind: kind, conversation: id, title: conversation?.thread.title ?? connection.label, body: body)
    }
}
