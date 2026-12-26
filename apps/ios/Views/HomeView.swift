import DesignSystem
import SwiftUI
import T3Models

struct HomeView: View {
    @Environment(PhoneModel.self) private var model
    @State private var isConnecting = false

    var body: some View {
        NavigationStack {
            if model.connections.connections.isEmpty {
                WelcomeView { isConnecting = true }
            } else {
                List {
                    Section("Environments") {
                        ForEach(model.connections.connections) { connection in
                            NavigationLink { EnvironmentView(id: connection.id) } label: { EnvironmentRow(connection: connection) }
                        }
                        Button("Connect another", systemImage: "plus") { isConnecting = true }
                    }
                    Section {
                        NavigationLink { WatchView() } label: { WatchRow() }
                    }
                    Section {
                        NavigationLink { PreferencesView() } label: { Label("Preferences", systemImage: "slider.horizontal.3") }
                        NavigationLink { DiagnosticsView() } label: { Label("Diagnostics", systemImage: "stethoscope") }
                        NavigationLink { AboutView() } label: { Label("About", systemImage: "info.circle") }
                    }
                }
                .refreshable { await model.refresh() }
                .navigationTitle("Wrist")
            }
        }
        .sheet(isPresented: $isConnecting) { ConnectView() }
    }
}

struct WelcomeView: View {
    let onConnect: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "applewatch.radiowaves.left.and.right")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(Color(Tokens.primaryText))
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Your threads, on your wrist").font(.title2.bold())
                Text("Read and reply to your T3 Code agents from Apple Watch, even without your iPhone.")
                    .foregroundStyle(Color(Tokens.foregroundMuted))
            }
            .multilineTextAlignment(.center)
            Spacer()
            Button(action: onConnect) { Text("Connect to T3 Code").frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.borderedProminent)
                .tint(Color(Tokens.primary))
            Text("An unofficial companion. Not affiliated with T3 Tools Inc.")
                .font(.footnote)
                .foregroundStyle(Color(Tokens.foregroundMuted))
        }
        .padding(24)
        .background(Color(Tokens.screen))
    }
}

struct EnvironmentRow: View {
    @Environment(PhoneModel.self) private var model
    let connection: Connection

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 9, height: 9).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.label)
                Text(state).font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var state: String {
        if model.connections.requiresSignIn(connection) { return "Sign in again" }
        switch model.reachable[connection.id] {
        case true?: return "Online · T3 Code \(connection.serverVersion)"
        case false?: return "Offline"
        case nil: return "Checking…"
        }
    }

    private var color: Color {
        if model.connections.requiresSignIn(connection) { return Color(Tokens.warningForeground) }
        switch model.reachable[connection.id] {
        case true?: return Color(Tokens.completed)
        case false?: return Color(Tokens.failed)
        case nil: return Color(Tokens.foregroundMuted)
        }
    }
}

struct WatchRow: View {
    @Environment(PhoneModel.self) private var model
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple Watch")
                Text(state).font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted))
            }
        } icon: {
            Image(systemName: "applewatch")
        }
    }

    private var state: String {
        let count = model.watchAuthorizations.count
        if count > 0 { return "Authorized for \(count) \(count == 1 ? "environment" : "environments")" }
        return model.watch.isPaired ? "Not authorized yet" : "No watch paired"
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: PhoneModel.version)
                Link("Source code", destination: URL(string: "https://github.com/palermostest25/T3-Wrist")!)
                Link("T3 Code", destination: URL(string: "https://t3.codes")!)
            } footer: {
                Text("Wrist is an unofficial, open-source companion for T3 Code. It is not affiliated with, endorsed by or maintained by T3 Tools Inc. Design tokens and protocol definitions come from T3 Code, © T3 Tools Inc., MIT License.\n\nWrist collects no analytics. It only talks to the T3 Code servers you connect.")
            }
        }
        .navigationTitle("About")
    }
}
