import DesignSystem
import SwiftUI
import T3Models
import UserNotifications
import WatchKit

@main
struct WristWatchApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    private var model: WatchModel { delegate.model }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Color(Tokens.primaryText))
                .onOpenURL { model.open($0) }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: model.activate()
            case .background: model.scheduleBackgroundCheck()
            default: break
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = WatchModel()

    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
        Notifications.registerCategories()
        model.link.start()
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if task is WKApplicationRefreshBackgroundTask {
                Task {
                    await model.backgroundCheck()
                    model.scheduleBackgroundCheck()
                    task.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let link = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: link) else { return }
        let reply = (response as? UNTextInputNotificationResponse)?.userText
        let action = response.actionIdentifier
        await MainActor.run { () -> Task<Void, Never>? in
            if let reply, let id = ConversationID(url: url) { return Task { await model.reply(reply, to: id) } }
            if action == UNNotificationDefaultActionIdentifier { model.open(url) }
            return nil
        }?.value
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}
