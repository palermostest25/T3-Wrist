import DesignSystem
import SwiftUI
import T3Authentication
import T3Models

struct EnvironmentView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var label = ""
    @State private var isWorking = false
    @State private var problem: String?
    @State private var isConfirmingSignOut = false
    @State private var couldNotRevoke = false

    var body: some View {
        if let connection = model.connections.connection(id) {
            List {
                Section {
                    EnvironmentRow(connection: connection)
                    LabeledContent("Route", value: Endpoint.isT3Connect(connection.endpoint) ? "T3 Connect" : "Own address")
                    TextField(connection.serverLabel, text: $label)
                        .onSubmit { model.rename(connection, to: label) }
                        .accessibilityLabel("Name on this iPhone and watch")
                } footer: {
                    Text("The name is only used on this iPhone and your watch.")
                }

                Section("This iPhone") {
                    LabeledContent("Signed in until", value: connection.expiresAt.formatted(date: .abbreviated, time: .omitted))
                    Button("Sign in again") { run { _ = try await model.connect(to: connection.endpoint) } }
                }

                WatchAccessSection(connection: connection)

                if let links = model.links[id], !links.isEmpty {
                    Section {
                        ForEach(links) { link in LabeledContent(link.label, value: link.status.capitalized) }
                    } header: {
                        Text("Linked environments")
                    } footer: {
                        Text("Your watch reaches these through \(connection.label).")
                    }
                }

                if let problem { Text(problem).foregroundStyle(Color(Tokens.dangerForeground)) }

                Section {
                    Button("Sign out and remove", role: .destructive) { isConfirmingSignOut = true }
                } footer: {
                    Text("Ends access for this iPhone and your watch.")
                }
            }
            .navigationTitle(connection.label)
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isWorking)
            .onAppear { label = connection.label }
            .confirmationDialog("Sign out of \(connection.label)?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { signOut(connection, force: false) }
            }
            .alert("Couldn’t reach T3 Code", isPresented: $couldNotRevoke) {
                Button("Remove anyway", role: .destructive) { signOut(connection, force: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Access wasn’t revoked on the server. If you remove it now, also revoke “Wrist” in T3 Code under Settings → Sharing & access.")
            }
        }
    }

    private func signOut(_ connection: Connection, force: Bool) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await model.signOut(connection, force: force)
                dismiss()
            } catch { couldNotRevoke = true }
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

struct WatchAccessSection: View {
    @Environment(PhoneModel.self) private var model
    let connection: Connection
    @State private var isWorking = false
    @State private var problem: String?
    @State private var isConfirming = false

    var body: some View {
        let authorization = model.authorization(for: connection)
        Section {
            if let authorization {
                LabeledContent("Access", value: authorization.ceiling?.label ?? "Read only")
                LabeledContent("Signed in until", value: authorization.connection.expiresAt.formatted(date: .abbreviated, time: .omitted))
                Toggle("Show on watch", isOn: Binding(get: { connection.isEnabledOnWatch }, set: { model.setEnabledOnWatch($0, connection.id) }))
                Button("Authorize again") { run { try await model.authorizeWatch(for: connection) } }
                Button("Revoke watch access", role: .destructive) { isConfirming = true }
            } else {
                Button("Authorize Apple Watch") { run { try await model.authorizeWatch(for: connection) } }
            }
            if let problem { Text(problem).foregroundStyle(Color(Tokens.dangerForeground)) }
        } header: {
            Text("Apple Watch")
        } footer: {
            if let authorization, authorization.ceiling != .fullAccess {
                Text("Your watch can’t message threads that run with more access than this. Authorize again and choose Full access to message every thread.")
            } else if authorization == nil {
                AccessExplanation()
            }
        }
        .disabled(isWorking)
        .confirmationDialog("Revoke watch access?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Revoke", role: .destructive) { run { try await model.revokeWatch(connection) } }
        } message: {
            Text("The watch is signed out of \(connection.label) right away, wherever it is.")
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
