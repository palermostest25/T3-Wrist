import AVFoundation
import WristCore

/// Reads replies aloud with the system voice, on the device.
@MainActor
final class Speaker: NSObject, SpeechOutput {
    var rate = 0.5
    var voice: String?
    var isMuted = false
    private let synthesizer = AVSpeechSynthesizer()
    private var finished: CheckedContinuation<Void, Never>?
    private var current: ObjectIdentifier?
    private var interruptions: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
        // A call or Siri takes the audio: stop, rather than talk over it or resume mid-sentence.
        interruptions = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification).map({ _ in () }) {
                self?.stop()
            }
        }
    }

    deinit { interruptions?.cancel() }

    func speak(_ text: String) async {
        stop()
        guard !isMuted, !text.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = Float(rate)
        utterance.voice = voice.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        await withCheckedContinuation { continuation in
            finished = continuation
            current = ObjectIdentifier(utterance)
            synthesizer.speak(utterance)
        }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        finish()
    }

    private func finish() {
        finished?.resume()
        finished = nil
    }
}

extension Speaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        // This can arrive after the next reply has started.
        Task { @MainActor in if id == current { finish() } }
    }
}
