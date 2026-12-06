import AVFoundation
import AudioToolbox

/// Short UI sounds from the WeChat APK (provenance in ASSETS.md).
/// AudioServices playback follows the ringer switch, like WeChat's own UI sounds.
enum SoundEffects {
    private static var soundIDs: [String: SystemSoundID] = [:]

    static func playScanSuccess() { play("qrcode_completed_2") }

    private static func play(_ resource: String) {
        let id: SystemSoundID
        if let cached = soundIDs[resource] {
            id = cached
        } else {
            guard let url = Bundle.main.url(forResource: resource, withExtension: "caf") else { return }
            var created: SystemSoundID = 0
            guard AudioServicesCreateSystemSoundID(url as CFURL, &created) == noErr, created != 0 else { return }
            soundIDs[resource] = created
            id = created
        }
        AudioServicesPlaySystemSound(id)
    }
}

/// Call sounds from the WeChat APK (provenance in ASSETS.md): the looping
/// ringtone while waiting for an answer, and one-shot tones for call end and
/// the reconnecting hint. Tones play through the shared AVAudioSession, so the
/// reconnecting hint stays audible on the voice-chat route during a call.
@MainActor
final class CallSoundPlayer {
    static let shared = CallSoundPlayer()
    private var ring: AVAudioPlayer?
    private var tone: AVAudioPlayer?

    func startRing() {
        guard ring?.isPlaying != true, let player = Self.player("phonering") else { return }
        player.numberOfLoops = -1
        player.play()
        ring = player
    }

    func stopRing() {
        ring?.stop()
        ring = nil
    }

    func playEndTone() { playTone("playend") }

    func playNetworkHint() { playTone("voip_bad_netstatus_hint") }

    private func playTone(_ resource: String) {
        stopRing()
        tone?.stop()
        guard let player = Self.player(resource) else { return }
        player.play()
        tone = player
    }

    private static func player(_ resource: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "caf") else { return nil }
        return try? AVAudioPlayer(contentsOf: url)
    }
}
