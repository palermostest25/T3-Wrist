import Foundation
import SharedStorage
import os
import WatchConnectivity

/// State only, never content.
private let log = Logger(subsystem: "wrist", category: "link")

/// Receives sign-ins and settings from the iPhone. Nothing else depends on it: once a sign-in has
/// arrived, the watch talks to T3 Code by itself.
@MainActor
final class PhoneLink: NSObject {
    weak var model: WatchModel?
    private let appVersion: String
    private var lastStatus: WatchStatus?

    init(appVersion: String) { self.appVersion = appVersion }

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Asks the iPhone to deliver sign-ins again, which it needs to after a reinstall.
    func requestSignIns() {
        let session = WCSession.default
        log.notice("asking for sign-ins, activated: \(session.activationState == .activated), reachable: \(session.isReachable), companion installed: \(session.isCompanionAppInstalled)")
        guard session.activationState == .activated else { return }
        guard session.isReachable else {
            session.transferUserInfo([WatchWire.hello: true])
            return
        }
        // Wakes the iPhone app if it is closed. The handler runs on a background queue.
        session.sendMessage([WatchWire.hello: true], replyHandler: nil) { @Sendable error in
            log.error("asking failed: \((error as NSError).code)")
            WCSession.default.transferUserInfo([WatchWire.hello: true])
        }
    }

    func sendStatus() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, let status = model?.status(appVersion: appVersion),
            status != lastStatus
        else { return }
        lastStatus = status
        try? WCSession.default.updateApplicationContext(WatchWire.encode(status, as: WatchWire.status))
    }

    private func activated(_ context: WatchContext?) {
        if let context { model?.apply(context) }
        if model?.connections.connections.isEmpty == true { requestSignIns() }
        sendStatus()
    }

    private func received(_ grant: WatchGrant) {
        log.notice("received a sign-in")
        model?.apply(grant)
        sendStatus()
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        guard state == .activated else { return }
        let context = WatchWire.decode(WatchContext.self, from: session.receivedApplicationContext, key: WatchWire.context)
        Task { @MainActor in activated(context) }
    }

    /// Wrist was installed on the iPhone after the watch.
    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) { sessionReachabilityDidChange(session) }

    /// The iPhone came near. Without a sign-in, ask for one again.
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in if model?.connections.connections.isEmpty == true { requestSignIns() } }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let context = WatchWire.decode(WatchContext.self, from: applicationContext, key: WatchWire.context) else { return }
        Task { @MainActor in model?.apply(context) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { receive(userInfo) }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receive(message) }

    private nonisolated func receive(_ userInfo: [String: Any]) {
        guard let grant = WatchWire.decode(WatchGrant.self, from: userInfo, key: WatchWire.grant) else { return }
        Task { @MainActor in received(grant) }
    }
}
