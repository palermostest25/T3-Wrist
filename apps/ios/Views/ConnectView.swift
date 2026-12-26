import DesignSystem
import SwiftUI
import T3Authentication
import T3Models

/// Onboarding: find the address, sign the iPhone in, then the watch.
struct ConnectView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var address = ""
    @State private var connection: Connection?
    @State private var isWorking = false
    @State private var problem: String?
    /// An address outside T3 Connect, until the person decides about it.
    @State private var ownAddress: URL?

    var body: some View {
        NavigationStack {
            Form {
                if let connection { watchStep(connection) } else { addressStep }
                if let problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color(Tokens.dangerForeground)) }
                }
            }
            .navigationTitle(connection == nil ? "Connect to T3 Code" : "Authorize Apple Watch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(connection == nil ? "Cancel" : "Later") { dismiss() } }
            }
            .disabled(isWorking)
            .overlay { if isWorking { ProgressView().controlSize(.large) } }
        }
        .interactiveDismissDisabled(isWorking)
        .alert("Not a T3 Connect address", isPresented: Binding(get: { ownAddress != nil }, set: { if !$0 { ownAddress = nil } }), presenting: ownAddress) { endpoint in
            Button("Open app.t3.codes") { openURL(URL(string: "https://app.t3.codes/settings/connections")!) }
            Button("Use it anyway") { connect(to: endpoint) }
            Button("Cancel", role: .cancel) {}
        } message: { endpoint in
            Text("\(endpoint.host() ?? "This") is your server’s own address, so the watch would skip T3 Connect. Copy the MCP URL from app.t3.codes to go through T3 Connect.")
        }
    }

    @ViewBuilder private var addressStep: some View {
        Section {
            Step(number: 1, text: "Open [app.t3.codes](https://app.t3.codes), sign in to T3 Connect and go to **Settings → Environments**.")
            Step(number: 2, text: "Open your environment’s menu and choose **Copy MCP URL**.")
            Step(number: 3, text: "Paste it here. Copying on a nearby Mac works too.")
        } footer: {
            Text("Copying from the T3 Code desktop app works too. The environment needs T3 Connect turned on, so your watch can reach it from anywhere without a VPN.")
        }
        Section {
            HStack {
                TextField("https://…/mcp", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .onSubmit(connect)
                PasteButton(payloadType: String.self) { strings in
                    Task { @MainActor in address = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
            }
        }
        Section {
            Button("Continue", action: connect).disabled(address.isEmpty)
        } footer: {
            Text("T3 Code asks you to approve this iPhone. **Read only** is enough here. Your watch gets its own access next.")
        }
    }

    @ViewBuilder private func watchStep(_ connection: Connection) -> some View {
        Section {
            Label("\(connection.label) is connected", systemImage: "checkmark.circle.fill").foregroundStyle(Color(Tokens.completed))
        }
        Section {
            Button("Authorize Apple Watch") { authorizeWatch(connection) }
        } footer: {
            AccessExplanation()
        }
    }

    private func connect() {
        do {
            let endpoint = try Endpoint.normalize(address)
            if Endpoint.isT3Connect(endpoint) || Endpoint.isLoopback(endpoint) { connect(to: endpoint) } else { ownAddress = endpoint }
        } catch { problem = error.localizedDescription }
    }

    private func connect(to endpoint: URL) {
        run { connection = try await model.connect(to: endpoint) }
    }

    private func authorizeWatch(_ connection: Connection) {
        run {
            try await model.authorizeWatch(for: connection)
            dismiss()
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        problem = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do { try await action() } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

struct AccessExplanation: View {
    var body: some View {
        Text("T3 Code asks how much your watch may do. It can only message threads at or below the level you pick:\n\n**Full access** works with every thread.\n**Supervised** works with supervised threads only.\n**Read only** can’t send messages.\n\nAccess lasts 30 days. You can revoke it here or in T3 Code at any time.")
    }
}

struct Step: View {
    let number: Int
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number, format: .number).font(.footnote.bold()).foregroundStyle(Color(Tokens.foregroundMuted)).monospacedDigit()
            Text(text)
        }
    }
}
