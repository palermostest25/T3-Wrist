import Foundation
import T3Models

/// A sign-in made for the watch, delivered once over WatchConnectivity.
///
/// Apple encrypts this transfer between the paired devices. It is the only message with a secret in it.
public struct WatchGrant: Codable, Sendable {
    public var connection: Connection
    public var token: String

    public init(connection: Connection, token: String) {
        self.connection = connection
        self.token = token
    }
}

/// The iPhone's current settings for the watch. Only the latest one matters.
public struct WatchContext: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var id: UUID
        public var grantID: UUID
        public var label: String
        public var isEnabled: Bool
        public init(id: UUID, grantID: UUID, label: String, isEnabled: Bool) {
            self.id = id
            self.grantID = grantID
            self.label = label
            self.isEnabled = isEnabled
        }
    }

    /// Every connection the watch may keep. One that is missing was signed out or revoked.
    public var connections: [Entry]
    public var preferences: Preferences

    public init(connections: [Entry], preferences: Preferences) {
        self.connections = connections
        self.preferences = preferences
    }
}

/// What the watch tells the iPhone about itself.
public struct WatchStatus: Codable, Sendable, Equatable {
    public struct Check: Codable, Sendable, Equatable {
        public var connectionID: UUID
        public var grantID: UUID
        /// The last time the watch itself reached the server.
        public var lastReached: Date?
        /// Whether that was without the iPhone's network.
        public var wasStandalone: Bool
        public var needsSignIn: Bool

        public init(connectionID: UUID, grantID: UUID, lastReached: Date?, wasStandalone: Bool, needsSignIn: Bool) {
            self.connectionID = connectionID
            self.grantID = grantID
            self.lastReached = lastReached
            self.wasStandalone = wasStandalone
            self.needsSignIn = needsSignIn
        }
    }

    public var appVersion: String
    public var checks: [Check]

    public init(appVersion: String, checks: [Check]) {
        self.appVersion = appVersion
        self.checks = checks
    }
}

/// WatchConnectivity carries property lists, so each message is one JSON blob under its own key.
public enum WatchWire {
    public static let grant = "grant"
    public static let context = "context"
    public static let status = "status"
    /// The watch asks for its sign-ins and settings again, after a reinstall.
    public static let hello = "hello"

    public static func encode<Value: Encodable>(_ value: Value, as key: String) -> [String: Any] {
        guard let data = try? T3JSON.encoder().encode(value) else { return [:] }
        return [key: data]
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from message: [String: Any], key: String) -> Value? {
        (message[key] as? Data).flatMap { try? T3JSON.decoder().decode(type, from: $0) }
    }
}
