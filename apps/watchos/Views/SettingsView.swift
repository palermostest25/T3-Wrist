import DesignSystem
import SwiftUI
import T3Models

struct SettingsView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        List {
            Section("Environments") {
                ForEach(model.connections.connections) { connection in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(connection.label)
                        Text(state(of: connection))
                            .font(.footnote)
                            .foregroundStyle(Color(model.connections.requiresSignIn(connection) ? Tokens.warningForeground : Tokens.foregroundMuted))
                    }
                }
            }
            Section {
                LabeledContent("Network", value: model.network?.rawValue ?? "None")
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            } footer: {
                Text("Sign-ins, quick replies and voice are set in Wrist on your iPhone. Unofficial companion for T3 Code, not affiliated with T3 Tools Inc.")
            }
        }
        .navigationTitle("Settings")
    }

    private func state(of connection: Connection) -> String {
        if model.connections.requiresSignIn(connection) { return "Sign in again on iPhone" }
        if !connection.isEnabledOnWatch { return "Hidden on this watch" }
        return "Signed in until \(connection.expiresAt.formatted(.dateTime.day().month(.abbreviated)))"
    }
}
