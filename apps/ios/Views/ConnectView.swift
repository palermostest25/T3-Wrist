import DesignSystem
import SwiftUI
import T3Authentication
import T3Models

/// Onboarding: find the address, sign the iPhone in, then the watch.
struct ConnectView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var connection: Connection?
    @State private var isWorking = false
    @State private var problem: String?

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
    }

    @ViewBuilder private var addressStep: some View {
        Section {
            Step(number: 1, text: "Open T3 Code on your computer or [on the web](https://app.t3.codes), then **Settings → Environments**.")
            Step(number: 2, text: "Open your environment’s menu and choose **Copy MCP URL**.")
            Step(number: 3, text: "Paste it here. Copying on a nearby Mac works too.")
        } footer: {
            Text("The environment needs T3 Connect turned on, so your watch can reach it from anywhere.")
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
        run {
            let endpoint = try Endpoint.normalize(address)
            connection = try await model.connect(to: endpoint)
        }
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
