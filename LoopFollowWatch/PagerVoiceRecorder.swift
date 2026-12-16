// LoopFollow
// PagerVoiceRecorder.swift

import AVFoundation
import Foundation

/// Fork: Pager voice on the watch: records the message while a Pager button is held, and plays the
/// ones that come in. Clips are AAC, one channel, 16 kHz, about 4 KB a second, at most 30 seconds,
/// well under what LF Hub takes.
@MainActor
final class PagerVoiceRecorder {
    static let shared = PagerVoiceRecorder()

    /// The longest message; recording stops by itself then.
    nonisolated static let longest: TimeInterval = 30
    /// Shorter than this is a slip, and is not sent.
    nonisolated static let shortest: TimeInterval = 0.5

    private var recorder: AVAudioRecorder?
    private var startedAt: Date?
    private var player: AVAudioPlayer?
    private var playingPage: String?

    private var file: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pager-voice.m4a")
    }

    /// Whether Pager may use the microphone, asking the first time.
    func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    /// Whether Pager may use the microphone, without asking.
    var microphoneGranted: Bool {
        AVAudioApplication.shared.recordPermission == .granted
    }

    /// Starts recording; false when the microphone cannot be used.
    func start() -> Bool {
        stopPlaying()
        cancel()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            return false
        }
        try? FileManager.default.removeItem(at: file)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        guard let recorder = try? AVAudioRecorder(url: file, settings: settings),
              recorder.record(forDuration: Self.longest)
        else {
            deactivate()
            return false
        }
        self.recorder = recorder
        startedAt = Date()
        return true
    }

    /// Stops recording: the clip and its length in milliseconds, or nil when it is too short to send.
    func finish() -> (clip: Data, ms: Int)? {
        guard let recorder, let startedAt else { return nil }
        let seconds = min(Date().timeIntervalSince(startedAt), Self.longest)
        recorder.stop()
        self.recorder = nil
        self.startedAt = nil
        deactivate()
        guard seconds >= Self.shortest, let clip = try? Data(contentsOf: file), !clip.isEmpty else { return nil }
        try? FileManager.default.removeItem(at: file)
        return (clip, Int(seconds * 1000))
    }

    /// Stops recording and drops the clip.
    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        recorder.deleteRecording()
        self.recorder = nil
        startedAt = nil
        deactivate()
    }

    /// Plays the page's voice message, unless it is playing already, and drops its file, so it
    /// plays once; false when there is none.
    @discardableResult
    func play(pageID: String) -> Bool {
        if playingPage == pageID, player?.isPlaying == true { return true }
        guard recorder == nil, let url = PagerVoiceFiles.saved(for: pageID),
              let clip = try? Data(contentsOf: url)
        else { return false }
        PagerVoiceFiles.remove(pageID: pageID)
        stopPlaying()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        guard let player = try? AVAudioPlayer(data: clip, fileTypeHint: AVFileType.m4a.rawValue) else { return false }
        player.volume = 1
        guard player.play() else { return false }
        self.player = player
        playingPage = pageID
        return true
    }

    func stopPlaying() {
        player?.stop()
        player = nil
        playingPage = nil
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
