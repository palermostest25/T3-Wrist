import DesignSystem
import SwiftUI
import T3Models

struct WatchView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        List {
            Section {
                check("Watch paired", model.watch.isPaired, "Pair a watch in Apple’s Watch app.")
                check("Wrist installed", model.watch.isAppInstalled, "Install Wrist from Apple’s Watch app.")
                if model.watch.pendingDeliveries > 0 {
                    Label("Sign-in on its way. Keep the watch nearby.", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            ForEach(model.connections.connections) { connection in
                Section(connection.label) {
                    if model.authorization(for: connection) == nil {
                        NavigationLink("Authorize") { EnvironmentView(id: connection.id) }
                    } else {
                        standalone(connection)
                        NavigationLink("Manage access") { EnvironmentView(id: connection.id) }
                    }
                }
            }
            Section {
                Button("Send sign-ins and settings again") { model.redeliver() }.disabled(!model.watch.isAppInstalled || model.watchAuthorizations.isEmpty)
            } footer: {
                Text("Once authorized, the watch connects to T3 Code by itself over Wi-Fi or cellular. To confirm it, turn off Bluetooth and Wi-Fi on this iPhone in Settings, then open Wrist on the watch.")
            }
        }
        .navigationTitle("Apple Watch")
    }

    @ViewBuilder private func standalone(_ connection: Connection) -> some View {
        if let status = model.watch.status?.checks.first(where: { $0.connectionID == connection.id }) {
            if status.needsSignIn {
                Label("Needs to sign in again", systemImage: "exclamationmark.circle").foregroundStyle(Color(Tokens.warningForeground))
            } else if let date = status.lastReached {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.wasStandalone ? "Connected on its own" : "Connected through iPhone")
                        Text(date, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted))
                    }
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(Tokens.completed))
                }
            } else {
                Text("Hasn’t connected yet").foregroundStyle(Color(Tokens.foregroundMuted))
            }
        } else {
            Text("Open Wrist on the watch to finish").foregroundStyle(Color(Tokens.foregroundMuted))
        }
    }

    private func check(_ title: String, _ isDone: Bool, _ help: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !isDone { Text(help).font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted)) }
            }
        } icon: {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(Color(isDone ? Tokens.completed : Tokens.foregroundMuted))
        }
        .accessibilityValue(isDone ? "Yes" : "No")
    }
}
