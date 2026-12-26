import DesignSystem
import SwiftUI
import T3Models
import WatchKit
import WristCore

/// Talk, wait, listen. Speaking opens the system's dictation, so the microphone is only on while
/// watchOS shows it.
struct VoiceView: View {
    let store: ConversationStore
    @State private var voice: VoiceSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(WatchModel.self) private var model

    init(store: ConversationStore, speech: Speaker) {
        self.store = store
        _voice = State(initialValue: VoiceSession(conversation: store, speech: speech))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    status
                    if let heard = voice.heard { UserBubble { Text(heard) } }
                    if let reply = voice.reply { MarkdownText(reply) }
                    controls
                }
                .padding(.horizontal, 4)
            }
            .defaultScrollAnchor(.bottom)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .onChange(of: voice.phase) { _, phase in haptic(phase) }
        .onDisappear { voice.interrupt() }
    }

    private var status: some View {
        HStack(spacing: 6) {
            switch voice.phase {
            case .ready:
                Image(systemName: "waveform").foregroundStyle(Color(Tokens.foregroundMuted))
                Text("Ready")
            case .sending:
                ProgressView().frame(width: 18, height: 18)
                Text("Sending")
            case .working:
                StatusDot(.working)
                Text(store.activity?.activityLabel ?? "Working").lineLimit(2)
            case .speaking:
                Image(systemName: "speaker.wave.2.fill").symbolEffect(.variableColor.iterative).foregroundStyle(Color(Tokens.primaryText))
                Text("Speaking")
            case .attention:
                StatusDot(.needsInput)
                Text("The agent needs you. Close voice to respond.")
            case .failed(let reason):
                StatusDot(.failed)
                Text(reason)
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, minHeight: 28)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 10) {
            switch voice.phase {
            case .speaking:
                Button("Stop speaking", systemImage: "speaker.slash.fill") { voice.interrupt() }.labelStyle(.iconOnly)
            case .working:
                Button("Stop agent", systemImage: "stop.fill") { Task { await voice.stopAgent() } }
                    .labelStyle(.iconOnly)
                    .tint(Color(Tokens.dangerForeground))
            default: EmptyView()
            }
            if voice.phase != .sending {
                TextFieldLink(prompt: Text("Speak or type")) {
                    Image(systemName: "mic.fill").font(.title3).frame(maxWidth: .infinity, minHeight: 34)
                } onSubmit: { text in
                    voice.say(text)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(Tokens.primary))
                .accessibilityLabel("Speak")
            }
        }
    }

    private func haptic(_ phase: VoiceSession.Phase) {
        switch phase {
        case .working: WKInterfaceDevice.current().play(.start)
        case .speaking: WKInterfaceDevice.current().play(.success)
        case .attention: WKInterfaceDevice.current().play(.notification)
        case .failed: WKInterfaceDevice.current().play(.failure)
        case .ready, .sending: break
        }
    }
}
