#if canImport(SwiftUI) && !os(macOS)
    import SwiftUI
    import T3Models

    #if canImport(UIKit)
        import UIKit
    #endif

    extension Color {
        public init(_ token: TokenColor) {
            #if os(watchOS)
                // watchOS apps are always dark.
                self.init(rgb: token.dark)
            #else
                self.init(
                    uiColor: UIColor { traits in
                        UIColor(Color(rgb: traits.userInterfaceStyle == .dark ? token.dark : token.light))
                    })
            #endif
        }

        init(rgb: UInt32) {
            self.init(
                .sRGB, red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255,
                blue: Double(rgb & 0xFF) / 255)
        }
    }

    extension AgentState {
        public var color: Color {
            switch self {
            case .working: Color(Tokens.working)
            case .needsInput, .needsApproval: Color(Tokens.warningForeground)
            case .completed: Color(Tokens.completed)
            case .failed: Color(Tokens.failed)
            case .queued, .stopped, .idle: Color(Tokens.foregroundMuted)
            }
        }

        public var symbol: String {
            switch self {
            case .working: "circle.dotted"
            case .queued: "clock"
            case .needsInput: "questionmark.circle.fill"
            case .needsApproval: "hand.raised.fill"
            case .completed: "checkmark.circle.fill"
            case .failed: "exclamationmark.circle.fill"
            case .stopped: "stop.circle"
            case .idle: "circle"
            }
        }
    }

    /// T3 Code's status dot: still when nothing runs, breathing while the agent works.
    public struct StatusDot: View {
        private let state: AgentState
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isLuminanceReduced) private var isLuminanceReduced

        public init(_ state: AgentState) { self.state = state }

        public var body: some View {
            Circle()
                .fill(state.color)
                .frame(width: 7, height: 7)
                .phaseAnimator(state == .working && !reduceMotion && !isLuminanceReduced ? [1.0, 0.35] : [1.0]) { dot, opacity in
                    dot.opacity(opacity)
                } animation: { _ in
                    .easeInOut(duration: 0.9)
                }
                .accessibilityHidden(true)
        }
    }

    /// The provider behind a thread, as a small monogram. Provider logos are their owners' marks.
    public struct ProviderBadge: View {
        private let provider: String
        public init(_ provider: String) { self.provider = provider }

        /// "claudeAgent" is Claude, "codex_gw_proxy" is Codex.
        public static func name(for provider: String) -> String {
            let id = provider.lowercased()
            let known = [
                ("claude", "Claude"), ("codex", "Codex"), ("cursor", "Cursor"), ("opencode", "OpenCode"),
                ("antigravity", "Antigravity"), ("copilot", "Copilot"), ("grok", "Grok"), ("kiro", "Kiro"),
            ]
            return known.first { id.hasPrefix($0.0) }?.1 ?? provider
        }

        public var body: some View {
            Text(Self.name(for: provider).prefix(1).uppercased())
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(Color(Tokens.foregroundMuted))
                .frame(width: 15, height: 15)
                .background(Color(Tokens.groupedCard), in: .rect(cornerRadius: 4))
                .accessibilityLabel(Self.name(for: provider))
        }
    }
#endif
