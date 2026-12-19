import AVFoundation
import Foundation

/// Experimental "AirPlay lossless" mode.
///
/// Apple's player (AVPlayer) is sent over AirPlay 2 as "buffered" audio, which iOS compresses to
/// AAC ~256 kbps. Audio from an app's own audio engine goes out as "realtime" AirPlay, which is ALAC
/// (lossless, 16-bit/44.1 kHz). So when this mode is on and the output is AirPlay, the song is
/// downloaded whole and played through AVAudioEngine instead. Off, or not on AirPlay: nothing changes.
@MainActor
final class LosslessAirPlay {
    static let shared = LosslessAirPlay()
    static let key = "airplay.lossless"

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var file: AVAudioFile?
    private var segmentStart: AVAudioFramePosition = 0
    private var generation = 0
    private var downloadTask: Task<URL, Error>?
    private(set) var loaded = false
    private(set) var playing = false
    var onEnd: (() -> Void)?

    private init() {
        engine.attach(node)
    }

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.key) }

    static var routeIsAirPlay: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// Use the lossless path for the next song?
    var shouldUse: Bool { enabled && Self.routeIsAirPlay }

    var durationMs: Double {
        guard let file else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate * 1000
    }

    /// Where the song is now, from what the engine has actually played.
    var positionMs: Double? {
        guard loaded, let file else { return nil }
        let rate = file.processingFormat.sampleRate
        guard let nodeTime = node.lastRenderTime, let t = node.playerTime(forNodeTime: nodeTime) else {
            return Double(segmentStart) / rate * 1000
        }
        let frame = segmentStart + max(0, t.sampleTime)
        return min(Double(frame) / rate * 1000, durationMs)
    }

    /// Downloads the song (if streamed), opens it and starts at `ms`.
    func load(_ info: StreamInfo, at ms: Double, play: Bool) async throws {
        stop()
        let local: URL
        if info.isLocal {
            local = info.url
        } else {
            let ext = info.format.lowercased().contains("flac") ? "flac" : (info.url.pathExtension.isEmpty ? "m4a" : info.url.pathExtension)
            let task = Task.detached(priority: .userInitiated) { () throws -> URL in
                let (tmp, _) = try await URLSession.shared.download(from: info.url)
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent("airplay-lossless.\(ext)")
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                return dest
            }
            downloadTask = task
            local = try await task.value
        }
        try Task.checkCancellation()
        let f = try AVAudioFile(forReading: local)
        file = f
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: f.processingFormat)
        engine.prepare()
        try engine.start()
        loaded = true
        schedule(from: ms)
        if play { resume() }
    }

    private func schedule(from ms: Double) {
        guard let file else { return }
        generation += 1
        let gen = generation
        node.stop()
        let rate = file.processingFormat.sampleRate
        let start = min(max(0, AVAudioFramePosition(ms / 1000 * rate)), max(0, file.length - 1))
        segmentStart = start
        let frames = AVAudioFrameCount(max(0, file.length - start))
        guard frames > 0 else { return }
        node.scheduleSegment(file, startingFrame: start, frameCount: frames, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == gen, self.loaded else { return }
                self.playing = false
                self.onEnd?()
            }
        }
    }

    func resume() {
        guard loaded else { return }
        if !engine.isRunning { try? engine.start() }
        node.play()
        playing = true
    }

    func pause() {
        guard loaded else { return }
        node.pause()
        playing = false
    }

    func seek(to ms: Double) {
        guard loaded else { return }
        let wasPlaying = playing
        schedule(from: ms)
        if wasPlaying { node.play() }
    }

    func stop() {
        downloadTask?.cancel()
        downloadTask = nil
        generation += 1
        node.stop()
        if engine.isRunning { engine.stop() }
        file = nil
        loaded = false
        playing = false
    }
}
