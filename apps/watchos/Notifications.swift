import Foundation
import T3Models
import UserNotifications
import WristCore

/// Local notifications for what a background check found. T3 Code's own push service only serves its
/// official apps; docs/limitations.md has the details.
enum Notifications {
    private static let replyCategory = "reply"
    private static let openCategory = "open"

    static func registerCategories() {
        let reply = UNTextInputNotificationAction(
            identifier: "reply", title: "Reply", options: [], textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: replyCategory, actions: [reply], intentIdentifiers: []),
            UNNotificationCategory(identifier: openCategory, actions: [], intentIdentifiers: []),
        ])
    }

    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func post(_ alerts: [AttentionAlert]) async {
        for alert in alerts {
            // A question must be answered as a question, so it has no quick reply.
            await post(
                id: alert.id, title: alert.title, body: alert.body, conversation: alert.conversation,
                category: alert.kind == .completed || alert.kind == .failed ? replyCategory : openCategory,
                isUrgent: alert.kind == .question || alert.kind == .approval)
        }
    }

    static func postSendFailure(_ conversation: ConversationID, title: String, error: any Error) async {
        await post(
            id: UUID().uuidString, title: title, body: "Reply not sent yet. \(error.localizedDescription)", conversation: conversation,
            category: openCategory, isUrgent: false)
    }

    private static func post(
        id: String, title: String, body: String, conversation: ConversationID, category: String, isUrgent: Bool
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = conversation.url.absoluteString
        content.categoryIdentifier = category
        content.userInfo = ["url": conversation.url.absoluteString]
        content.relevanceScore = isUrgent ? 1 : 0.5
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
