import Foundation
import T3Models

/// Settings edited on the iPhone and mirrored to the watch. It holds no secrets.
public struct Preferences: Codable, Sendable, Hashable {
    public enum Theme: String, Codable, Sendable, CaseIterable { case system, light, dark }

    public struct Notifications: Codable, Sendable, Hashable {
        public var completed = true
        public var failed = true
        public var needsInput = true
        public init() {}
    }

    /// What a new thread starts with, per environment.
    public struct NewThreadDefaults: Codable, Sendable, Hashable {
        public var projectId: String?
        public var model: ModelSelection?
        public init(projectId: String? = nil, model: ModelSelection? = nil) {
            self.projectId = projectId
            self.model = model
        }
    }

    public static let defaultQuickReplies = [
        "Continue.", "Run the tests.", "Fix the errors.", "What’s the status?", "Show me the changes.",
    ]

    public var theme = Theme.system
    public var quickReplies = Preferences.defaultQuickReplies
    public var speaksReplies = true
    /// 0 to 1, as `AVSpeechUtterance` takes it.
    public var speechRate = 0.5
    public var speechVoice: String?
    public var notifications = Notifications()
    /// Keyed by `EnvironmentRef.id`.
    public var newThread: [String: NewThreadDefaults] = [:]

    public init() {}

    // Decoded field by field, so a watch on an older build keeps the settings it knows.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let base = Preferences()
        theme = (try? container.decode(Theme.self, forKey: .theme)) ?? base.theme
        quickReplies = (try? container.decode([String].self, forKey: .quickReplies)) ?? base.quickReplies
        speaksReplies = (try? container.decode(Bool.self, forKey: .speaksReplies)) ?? base.speaksReplies
        speechRate = (try? container.decode(Double.self, forKey: .speechRate)) ?? base.speechRate
        speechVoice = try? container.decode(String.self, forKey: .speechVoice)
        notifications = (try? container.decode(Notifications.self, forKey: .notifications)) ?? base.notifications
        newThread = (try? container.decode([String: NewThreadDefaults].self, forKey: .newThread)) ?? base.newThread
    }
}
