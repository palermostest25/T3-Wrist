import Foundation
import Observation
import T3Client
import T3Models

@MainActor
public protocol SpeechOutput: AnyObject {
    /// Returns when the text was spoken, or when `stop` cut it off.
    func speak(_ text: String) async
    func stop()
}

/// One hands-light exchange after another: say something, the agent works, its reply is read out.
///
/// watchOS has no speech recognition API for apps, so listening is the system's dictation, started by
/// a tap. The microphone is never open outside of it.
@MainActor @Observable
public final class VoiceSession {
    public enum Phase: Sendable, Equatable { case ready, sending, working, speaking, attention, failed(String) }

    public private(set) var phase = Phase.ready
    public private(set) var heard: String?
    public private(set) var reply: String?

    private let conversation: ConversationStore
    private let speech: any SpeechOutput
    private let poll: Duration
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(conversation: ConversationStore, speech: any SpeechOutput, poll: Duration = .seconds(3)) {
        self.conversation = conversation
        self.speech = speech
        self.poll = poll
    }

    /// Sends what was dictated. Speaking again while the agent works steers or queues, as T3 Code decides.
    public func say(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        interrupt()
        heard = text
        reply = nil
        phase = .sending
        task = Task { await run(text) }
    }

    /// Stops reading aloud, and stops waiting. The agent keeps working.
    public func interrupt() {
        task?.cancel()
        task = nil
        speech.stop()
        phase = .ready
    }

    public func stopAgent() async {
        interrupt()
        do { try await conversation.stop() } catch { phase = .failed(error.localizedDescription) }
    }

    /// The task runs until the reply is read out; tests wait for it.
    func finish() async { await task?.value }

    private func run(_ text: String) async {
        let lastPosition = conversation.items.last?.position ?? -1
        do {
            try await conversation.send(text)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(
                (error as? T3Error)?.isConnectivity == true
                    ? "No connection. Your message is saved and will be sent." : error.localizedDescription)
            return
        }
        guard !Task.isCancelled else { return }
        phase = .working
        while conversation.state.isBusy || conversation.isOffline {
            try? await Task.sleep(for: poll)
            guard !Task.isCancelled else { return }
            await conversation.refresh()
        }
        guard !Task.isCancelled else { return }
        if conversation.state.needsAttention {
            phase = .attention
            return
        }
        guard let answer = conversation.items.last(where: { $0.isAssistantMessage && $0.position > lastPosition })?.text else {
            phase = conversation.state == .failed ? .failed("The turn failed.") : .ready
            return
        }
        reply = answer
        phase = .speaking
        await speech.speak(Markdown.spoken(answer))
        if !Task.isCancelled { phase = .ready }
    }
}
