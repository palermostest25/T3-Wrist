import AuthenticationServices
import T3Authentication
import T3Models
import UIKit

/// Runs T3 Code's approval page in the system's sign-in sheet.
@MainActor
final class SignInCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static let finishScheme = "wrist-signin"

    func signIn(to endpoint: URL, as clientName: String) async throws -> (AccessGrant, EnvironmentDescriptor) {
        let oauth = OAuthClient(endpoint: endpoint)
        let descriptor = try await oauth.descriptor()
        let receiver = try LoopbackReceiver(finishURL: URL(string: "\(Self.finishScheme)://done")!)
        let port = try await receiver.start()
        do {
            let pending = try await oauth.begin(clientName: clientName, redirectPort: port)
            let session = ASWebAuthenticationSession(url: pending.authorizationURL, callback: .customScheme(Self.finishScheme)) { @Sendable _, error in
                // Closing the sheet ends the wait. After a real answer this does nothing.
                if error != nil { Task { await receiver.stop() } }
            }
            session.presentationContextProvider = self
            // Shares Safari's cookies, so the second sign-in, for the watch, is one tap.
            session.prefersEphemeralWebBrowserSession = false
            guard session.start() else { throw OAuthError.server("The sign-in page could not open.") }
            let callback = try await receiver.callback()
            let grant = try await oauth.complete(pending, callback: callback)
            session.cancel()
            await receiver.stop()
            return (grant, descriptor)
        } catch {
            await receiver.stop()
            throw error
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive }?.keyWindow ?? scenes.first?.keyWindow ?? ASPresentationAnchor()
    }
}
