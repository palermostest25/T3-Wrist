import Foundation

public enum T3Error: Error, Sendable, Equatable, LocalizedError {
    /// The sign-in expired or was revoked.
    case signInRequired
    /// Nothing reached the server.
    case offline
    /// The request may or may not have been processed.
    case interrupted
    /// T3 Connect answered, but the environment behind it did not.
    case environmentOffline
    /// The tool refused. `code` is an upstream `OrchestratorMcpFailure` code.
    case refused(code: String, message: String)
    case unsupported(tool: String)
    case server(status: Int)
    case unreadableResponse

    /// The server may have acted on the request, so only a retry with the same key is safe.
    public var isAmbiguous: Bool {
        switch self {
        case .interrupted, .unreadableResponse: true
        case .server(let status): status >= 500
        default: false
        }
    }

    public var isConnectivity: Bool {
        switch self {
        case .offline, .interrupted, .environmentOffline: true
        case .server(let status): status >= 500
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .signInRequired: "Sign in again from your iPhone."
        case .offline: "No connection."
        case .interrupted: "The connection dropped."
        case .environmentOffline: "This environment is offline."
        case .refused(let code, let message): Self.friendly(code, message) ?? message
        case .unsupported: "This T3 Code version doesn’t support that. Update T3 Code on the host."
        case .server(let status): "T3 Code had a problem (\(status))."
        case .unreadableResponse: "T3 Code sent an answer this app can’t read."
        }
    }

    /// Upstream messages for these codes address coding agents. Say it for a person.
    private static func friendly(_ code: String, _ message: String) -> String? {
        // `orchestratorMcpQuestionBlocksSend` upstream. It has no code of its own.
        if message.contains("is waiting on a question") { return "The agent is waiting for an answer to its question. Answer that first." }
        return switch code {
        case "runtime_mode_escalation_denied", "interaction_mode_escalation_denied":
            "This thread runs with more access than you gave this device. Reauthorize it and choose Full access."
        case "capability_denied": "This device has read-only access. Reauthorize it to send messages."
        case "thread_not_found": "This thread is no longer available."
        default: nil
        }
    }
}
