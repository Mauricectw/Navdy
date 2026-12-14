import AVFoundation
import Foundation
import NavdyWire

/// Speaks the HUD's voice prompts through the phone (and the car, over Bluetooth / CarPlay audio).
///
/// The Navdy display has no speaker: its navigation engine builds the sentence ("請順著高速公路 1 行駛")
/// and sends SpeechRequest to the phone. Without this, turn-by-turn guidance is silent.
final class HUDSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Keys.enabled) } }
    /// The HUD's own speed-camera / speed-limit warnings (the app has its own speed-camera voice).
    @Published var speakWarnings: Bool { didSet { defaults.set(speakWarnings, forKey: Keys.warnings) } }
    @Published private(set) var lastSpoken: String?

    /// Sends SpeechRequestStatus back to the HUD.
    var sendStatus: ((SpeechRequestStatus) -> Void)?
    var log: ((String) -> Void)?

    private let synth = AVSpeechSynthesizer()
    private let defaults = UserDefaults.standard
    /// utterance → (request id, HUD wants status)
    private var pending: [ObjectIdentifier: (id: String?, status: Bool)] = [:]

    private enum Keys {
        static let enabled = "voice.hudPrompts"
        static let warnings = "voice.hudWarnings"
    }

    override init() {
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        speakWarnings = defaults.object(forKey: Keys.warnings) as? Bool ?? true
        super.init()
        synth.delegate = self
    }

    func handle(_ r: SpeechRequest) {
        let words = r.words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !words.isEmpty else { return }
        if !speakWarnings, r.category == .speedWarning || r.category == .cameraWarning { return }
        // A new turn instruction replaces one that is still queued or being spoken.
        if r.category == .turnByTurn || r.category == .reroute, synth.isSpeaking {
            synth.stopSpeaking(at: .word)
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt,
                                 options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let u = AVSpeechUtterance(string: words)
        u.voice = AVSpeechSynthesisVoice(language: Self.voiceLanguage(r.language, words))
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        pending[ObjectIdentifier(u)] = (r.id, r.sendStatus)
        synth.speak(u)
        lastSpoken = words
        log?("🔊 \(words)")
    }

    func cancel(id: String?) {
        guard synth.isSpeaking else { return }
        if id == nil || pending.values.contains(where: { $0.id == id }) {
            synth.stopSpeaking(at: .immediate)
        }
    }

    func test() {
        var r = try! SpeechRequest(serialized: Data())
        r.words = "前方三百公尺右轉，進入台灣大道"
        r.categoryRaw = SpeechRequest.Category.turnByTurn.rawValue
        let was = enabled
        enabled = true
        handle(r)
        enabled = was
    }

    /// "zh_TW" → "zh-TW"; falls back to the script of the text itself.
    private static func voiceLanguage(_ lang: String?, _ words: String) -> String {
        if let lang, !lang.isEmpty { return lang.replacingOccurrences(of: "_", with: "-") }
        return words.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF } ? "zh-TW" : "en-US"
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        if let p = pending[ObjectIdentifier(u)], p.status { sendStatus?(SpeechRequestStatus(id: p.id, status: .starting)) }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished(u) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finished(u) }

    private func finished(_ u: AVSpeechUtterance) {
        if let p = pending.removeValue(forKey: ObjectIdentifier(u)), p.status {
            sendStatus?(SpeechRequestStatus(id: p.id, status: .stopped))
        }
        if !synth.isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
