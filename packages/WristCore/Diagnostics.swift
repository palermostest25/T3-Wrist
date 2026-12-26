import Foundation
import T3Models

/// A report that is safe to share: no tokens, no full addresses, no names, no message text.
public struct DiagnosticReport: Sendable {
    public struct Check: Sendable, Hashable, Identifiable {
        public enum Outcome: String, Sendable { case passed, failed, skipped }
        public var name: String
        public var outcome: Outcome
        public var detail: String
        public var id: String { name }
        public init(name: String, outcome: Outcome, detail: String) {
            self.name = name
            self.outcome = outcome
            self.detail = detail
        }
    }

    public var appVersion: String
    public var system: String
    public var sections: [(title: String, checks: [Check])]
    public var createdAt: Date

    public init(appVersion: String, system: String, sections: [(title: String, checks: [Check])], createdAt: Date = Date()) {
        self.appVersion = appVersion
        self.system = system
        self.sections = sections
        self.createdAt = createdAt
    }

    public var text: String {
        var lines = [
            "Wrist diagnostics", "App \(appVersion) on \(system)", createdAt.formatted(Date.ISO8601FormatStyle()), "",
        ]
        for (index, section) in sections.enumerated() {
            lines.append("Environment \(index + 1)")
            lines += section.checks.map { "[\($0.outcome.rawValue)] \($0.name): \(Self.redact($0.detail))" }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Hides host names, addresses, ids and anything token-shaped, whatever text it is given.
    public static func redact(_ text: String) -> String {
        text.replacing(/https?:\/\/[^\s"']+/, with: "<address>")
            .replacing(/[A-Za-z0-9_-]{20,}(\.[A-Za-z0-9_-]+)*/, with: "<redacted>")
            .replacing(/\b([a-z0-9-]+\.)+[a-z]{2,}\b/.ignoresCase(), with: "<host>")
            .replacing(/\b\d{1,3}(\.\d{1,3}){3}\b/, with: "<ip>")
    }
}

/// The tools each feature needs, checked against what the server offers.
public enum RequiredTools {
    public static let reading: Set<String> = ["t3_thread_list", "t3_thread_read", "t3_project_list"]
    public static let messaging: Set<String> = ["t3_thread_send", "t3_thread_launch", "t3_thread_interrupt"]
    public static let questions: Set<String> = ["t3_pending_request"]
    public static let models: Set<String> = ["orchestrator_capabilities"]
}
