import DesignSystem
import SwiftUI
import T3Client
import T3Models
import WatchKit
import WristCore

struct NewThreadView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onStarted: (ConversationID) -> Void

    @State private var environment: EnvironmentRef?
    @State private var projectID: String?
    @State private var selection: ModelSelection?
    @State private var providers: [ProviderCapability] = []
    @State private var message = ""
    @State private var isStarting = false
    @State private var problem: String?

    private static let draftKey = "new-thread"

    var body: some View {
        NavigationStack {
            Form {
                TextField("What should the agent do?", text: $message, axis: .vertical)
                Button(isStarting ? "Starting…" : "Start") { Task { await start() } }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(Tokens.primary))
                    .listRowBackground(Color.clear)
                    .disabled(isStarting || projectID == nil || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let problem { Text(problem).font(.footnote).foregroundStyle(Color(Tokens.warningForeground)) }
                Section {
                    if model.inbox.environments.count > 1 {
                        Picker("Environment", selection: $environment) {
                            ForEach(model.inbox.environments) { Text($0.label).tag(Optional($0)) }
                        }
                        .pickerStyle(.navigationLink)
                    }
                    Picker("Project", selection: $projectID) {
                        ForEach(projects) { Text($0.title).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.navigationLink)
                    NavigationLink {
                        ModelPicker(providers: providers, selection: $selection)
                    } label: {
                        VStack(alignment: .leading) {
                            Text("Model")
                            Text(modelName).font(.footnote).foregroundStyle(Color(Tokens.foregroundMuted))
                        }
                    }
                }
            }
            .navigationTitle("New thread")
        }
        .interactiveDismissDisabled(isStarting)
        .onAppear {
            message = model.draft(for: Self.draftKey)
            if environment == nil { environment = model.lastEnvironment() }
        }
        .onChange(of: message) { model.setDraft(message, for: Self.draftKey) }
        .task(id: environment) { await environmentChanged() }
    }

    private var projects: [Project] {
        guard let environment else { return [] }
        return (model.inbox.projects[environment.id] ?? []).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var modelName: String {
        guard let selection else { return "Project default" }
        let provider = providers.first { $0.id == selection.instanceId }
        return provider?.models.first { $0.id == selection.model }?.displayName ?? selection.model
    }

    private func environmentChanged() async {
        guard let environment else { return }
        let defaults = model.newThreadDefaults(in: environment)
        projectID = projects.contains { $0.id == defaults.projectId } ? defaults.projectId : projects.first?.id
        selection = defaults.model
        providers = []
        let target = environment.linkedEnvironmentId
        providers =
            (try? await model.connections.perform(on: environment.connectionID) { try await $0.capabilities(target) })?
            .providers.filter { !$0.models.isEmpty } ?? []
    }

    private func start() async {
        guard let environment, let projectID else { return }
        isStarting = true
        defer { isStarting = false }
        let text = message
        do {
            let delivery = try await model.outbox.startThread(text, project: projectID, model: selection, in: environment)
            model.remember(project: projectID, model: selection, in: environment)
            message = ""
            WKInterfaceDevice.current().play(.success)
            onStarted(ConversationID(environment: environment, threadId: delivery.threadId))
        } catch {
            WKInterfaceDevice.current().play(.failure)
            // It is in the outbox now, shown at the top of the list, so the draft must not send it twice.
            message = ""
            problem = "\(error.localizedDescription) It’s saved at the top of your threads."
        }
    }
}

struct ModelPicker: View {
    let providers: [ProviderCapability]
    @Binding var selection: ModelSelection?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            choice("Project default", nil)
            if providers.isEmpty { ProgressView() }
            ForEach(providers) { provider in
                Section(provider.name) {
                    ForEach(provider.models) { choice($0.displayName, ModelSelection(instanceId: provider.id, model: $0.id)) }
                }
            }
        }
        .navigationTitle("Model")
    }

    private func choice(_ title: String, _ value: ModelSelection?) -> some View {
        Button {
            selection = value
            dismiss()
        } label: {
            HStack {
                Text(title)
                Spacer()
                if selection == value { Image(systemName: "checkmark").foregroundStyle(Color(Tokens.primaryText)) }
            }
        }
        .accessibilityAddTraits(selection == value ? .isSelected : [])
    }
}
