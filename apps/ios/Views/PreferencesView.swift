import AVFoundation
import DesignSystem
import SharedStorage
import SwiftUI
import T3Client
import T3Models

struct PreferencesView: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Appearance", selection: $model.preferences.theme) {
                    Text("System").tag(Preferences.Theme.system)
                    Text("Light").tag(Preferences.Theme.light)
                    Text("Dark").tag(Preferences.Theme.dark)
                }
            } footer: {
                Text("For this iPhone. Watch apps are always dark.")
            }
            Section("Apple Watch") {
                NavigationLink("Quick replies") { QuickRepliesEditor() }
                NavigationLink("Voice") { VoicePreferences() }
                ForEach(model.connections.connections) { connection in
                    NavigationLink("New threads in \(connection.label)") { NewThreadPreferences(connection: connection) }
                }
            }
            Section {
                Toggle("Needs your input", isOn: $model.preferences.notifications.needsInput)
                Toggle("Turn finished", isOn: $model.preferences.notifications.completed)
                Toggle("Turn failed", isOn: $model.preferences.notifications.failed)
            } header: {
                Text("Notifications")
            } footer: {
                Text("The watch checks for news when watchOS lets it, so these can arrive up to an hour late. Adding the Threads waiting complication to your watch face makes checks more frequent. For instant alerts, use T3 Code’s own app.")
            }
        }
        .navigationTitle("Preferences")
    }
}

struct QuickRepliesEditor: View {
    @Environment(PhoneModel.self) private var model
    @State private var newReply = ""

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                ForEach(model.preferences.quickReplies, id: \.self) { Text($0) }
                    .onDelete { model.preferences.quickReplies.remove(atOffsets: $0) }
                    .onMove { model.preferences.quickReplies.move(fromOffsets: $0, toOffset: $1) }
                TextField("Add a reply", text: $newReply).onSubmit(add)
            } footer: {
                Text("Tapping a reply on the watch sends it right away.")
            }
            Button("Restore defaults") { model.preferences.quickReplies = Preferences.defaultQuickReplies }
        }
        .toolbar { EditButton() }
        .navigationTitle("Quick replies")
    }

    private func add() {
        let reply = newReply.trimmingCharacters(in: .whitespacesAndNewlines)
        newReply = ""
        guard !reply.isEmpty, !model.preferences.quickReplies.contains(reply) else { return }
        model.preferences.quickReplies.append(reply)
    }
}

struct VoicePreferences: View {
    @Environment(PhoneModel.self) private var model
    @State private var synthesizer = AVSpeechSynthesizer()

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Read replies aloud", isOn: $model.preferences.speaksReplies)
                Slider(value: $model.preferences.speechRate, in: 0.3...0.65) { Text("Speed") } minimumValueLabel: {
                    Image(systemName: "tortoise")
                } maximumValueLabel: {
                    Image(systemName: "hare")
                }
                Picker("Voice", selection: $model.preferences.speechVoice) {
                    Text("System default").tag(String?.none)
                    ForEach(voices, id: \.identifier) { Text($0.name).tag(Optional($0.identifier)) }
                }
                Button("Play a sample", action: play)
            } footer: {
                Text("Voice mode uses the system’s dictation and voices. If the chosen voice isn’t on your watch, the watch uses its default.")
            }
        }
        .navigationTitle("Voice")
    }

    private var voices: [AVSpeechSynthesisVoice] {
        let language = AVSpeechSynthesisVoice.currentLanguageCode().prefix(2)
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(language) }.sorted { $0.name < $1.name }
    }

    private func play() {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "The tests pass. Shall I open a pull request?")
        utterance.rate = Float(model.preferences.speechRate)
        utterance.voice = model.preferences.speechVoice.flatMap(AVSpeechSynthesisVoice.init(identifier:))
        synthesizer.speak(utterance)
    }
}

struct NewThreadPreferences: View {
    @Environment(PhoneModel.self) private var model
    let connection: Connection
    @State private var projects: [Project] = []
    @State private var providers: [ProviderCapability] = []
    @State private var problem: String?

    private var key: String { EnvironmentRef(connectionID: connection.id, label: connection.label).id }

    var body: some View {
        @Bindable var model = model
        let defaults = Binding(
            get: { model.preferences.newThread[key] ?? .init() }, set: { model.preferences.newThread[key] = $0 })
        Form {
            if let problem {
                Text(problem).foregroundStyle(Color(Tokens.dangerForeground))
            } else if projects.isEmpty {
                ProgressView()
            } else {
                Section {
                    Picker("Project", selection: defaults.projectId) {
                        Text("First in the list").tag(String?.none)
                        ForEach(projects) { Text($0.title).tag(Optional($0.id)) }
                    }
                    Picker("Model", selection: defaults.model) {
                        Text("Project default").tag(ModelSelection?.none)
                        ForEach(providers) { provider in
                            Section(provider.name) {
                                ForEach(provider.models) {
                                    Text($0.displayName).tag(Optional(ModelSelection(instanceId: provider.id, model: $0.id)))
                                }
                            }
                        }
                    }
                } footer: {
                    Text("The watch starts with these, then remembers what you last used.")
                }
            }
        }
        .navigationTitle("New threads")
        .task {
            do {
                let loaded = try await model.connections.perform(on: connection.id) { service in
                    async let projects = service.projects(nil)
                    async let capabilities = service.capabilities(nil)
                    return try await (projects, capabilities)
                }
                projects = loaded.0
                providers = loaded.1.providers.filter { !$0.models.isEmpty }
            } catch { problem = error.localizedDescription }
        }
    }
}
