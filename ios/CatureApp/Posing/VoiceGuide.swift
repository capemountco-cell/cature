import AVFoundation
import CatureCore

/// Plays Hope's recorded lines and the chime, one after another, never over each other. The lines
/// were recorded once with ElevenLabs and ship inside the app: no network, no key on the phone.
@MainActor
final class VoiceGuide: NSObject, AVAudioPlayerDelegate {
    private var queue: [VoiceDirector.Cue] = []
    private var player: AVAudioPlayer?
    private var chimePlayer: AVAudioPlayer?
    private var sessionReady = false

    var isSpeaking: Bool { player?.isPlaying == true || !queue.isEmpty }

    func play(_ cues: [VoiceDirector.Cue]) {
        guard !cues.isEmpty else { return }
        for cue in cues {
            if cue == .chime { chime() } else { queue.append(cue) }
        }
        if player?.isPlaying != true { playNext() }
    }

    func stop() {
        queue.removeAll()
        player?.stop(); player = nil
    }

    private func prepareSession() {
        guard !sessionReady else { return }
        // Plays alongside music (lowering it while Hope speaks) and through the silent switch,
        // because the guide was turned on to be heard.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers, .duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        sessionReady = true
    }

    private func chime() {
        prepareSession()
        guard let url = Bundle.main.url(forResource: "chime", withExtension: "wav") else { return }
        chimePlayer = try? AVAudioPlayer(contentsOf: url)
        chimePlayer?.volume = 0.8
        chimePlayer?.play()
    }

    private func playNext() {
        while !queue.isEmpty {
            guard case .say(let key) = queue.removeFirst(),
                  let url = Bundle.main.url(forResource: "hope-\(key)", withExtension: "mp3"),
                  let next = try? AVAudioPlayer(contentsOf: url) else { continue }
            prepareSession()
            next.delegate = self
            player = next
            next.play()
            return
        }
        player = nil
        if sessionReady {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionReady = false
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playNext() }
    }
}
