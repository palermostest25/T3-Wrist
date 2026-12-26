import Foundation
import Observation
import os
import SharedStorage
import WatchConnectivity

/// State only, never content.
private let log = Logger(subsystem: "wrist", category: "link")

/// The iPhone's side of the link: it delivers sign-ins and settings and hears how the watch is doing.
@MainActor @Observable
final class WatchLink: NSObject {
    private(set) var isPaired = false
    private(set) var isAppInstalled = false
    private(set) var isActivated = false
    private(set) var status: WatchStatus?
    /// Sign-ins on their way to the watch.
    private(set) var pendingDeliveries = 0

    @ObservationIgnored weak var model: PhoneModel?
    @ObservationIgnored private var unsent: WatchContext?

    var isSupported: Bool { WCSession.isSupported() }

    func start() {
        guard isSupported else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ context: WatchContext) {
        guard isActivated, isAppInstalled else {
            unsent = context
            return
        }
        do {
            try WCSession.default.updateApplicationContext(WatchWire.encode(context, as: WatchWire.context))
            unsent = nil
        } catch { unsent = context }
    }

    /// Arrives at once if Wrist is open on the watch. Otherwise the system queues it until the watch is
    /// near, even if this app closes.
    func deliver(_ grant: WatchGrant) {
        guard isActivated else { return }
        log.notice("deliver, reachable: \(WCSession.default.isReachable)")
        guard WCSession.default.isReachable else { return queue(grant) }
        WCSession.default.sendMessage(WatchWire.encode(grant, as: WatchWire.grant), replyHandler: nil) { @Sendable [weak self] error in
            log.error("deliver failed: \((error as NSError).code)")
            Task { @MainActor in self?.queue(grant) }
        }
    }

    private func queue(_ grant: WatchGrant) {
        WCSession.default.transferUserInfo(WatchWire.encode(grant, as: WatchWire.grant))
        pendingDeliveries = WCSession.default.outstandingUserInfoTransfers.count
    }

    private struct Snapshot: Sendable {
        var isPaired: Bool
        var isAppInstalled: Bool
        var isActivated: Bool
        var pending: Int
        init(_ session: WCSession) {
            isActivated = session.activationState == .activated
            isPaired = isActivated && session.isPaired
            isAppInstalled = isActivated && session.isWatchAppInstalled
            pending = isActivated ? session.outstandingUserInfoTransfers.count : 0
        }
    }

    private func update(_ snapshot: Snapshot) {
        log.notice("activated: \(snapshot.isActivated), paired: \(snapshot.isPaired), installed: \(snapshot.isAppInstalled)")
        let appeared = snapshot.isAppInstalled && !isAppInstalled
        isPaired = snapshot.isPaired
        isAppInstalled = snapshot.isAppInstalled
        isActivated = snapshot.isActivated
        pendingDeliveries = snapshot.pending
        if let unsent { send(unsent) }
        if appeared, snapshot.pending == 0 { model?.redeliver(onlyMissing: true) }
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        let snapshot = Snapshot(session)
        let status = WatchWire.decode(WatchStatus.self, from: session.receivedApplicationContext, key: WatchWire.status)
        Task { @MainActor in
            // First, because it says which sign-ins the watch already has.
            self.status = status ?? self.status
            update(snapshot)
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    /// The person switched to another watch.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let snapshot = Snapshot(session)
        Task { @MainActor in update(snapshot) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let status = WatchWire.decode(WatchStatus.self, from: applicationContext, key: WatchWire.status) else { return }
        Task { @MainActor in self.status = status }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { receive(userInfo) }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receive(message) }

    private nonisolated func receive(_ userInfo: [String: Any]) {
        guard userInfo[WatchWire.hello] != nil else { return }
        log.notice("the watch asked for its sign-ins")
        Task { @MainActor in model?.redeliver() }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: (any Error)?) {
        let snapshot = Snapshot(session)
        Task { @MainActor in update(snapshot) }
    }
}
