import AVFoundation
import Foundation
import Observation
import QuartzCore

enum ReplayGainMode: String, CaseIterable, Sendable {
    case off, track, album

    var label: String { rawValue.capitalized }
}

@MainActor
@Observable
final class PlaybackSettings {
    static let crossfadeOptions = [1, 2, 3, 4, 5, 6, 8, 10, 12]
    static let speedRange = 0.25...4.0

    var speed: Double { didSet { save(speed, "speed") } }
    var preservePitch: Bool { didSet { save(preservePitch, "preservePitch") } }
    var crossfade: Bool { didSet { save(crossfade, "crossfade") } }
    var crossfadeSeconds: Int { didSet { save(crossfadeSeconds, "crossfadeSeconds") } }
    var gapless: Bool { didSet { save(gapless, "gapless") } }
    var replayGain: ReplayGainMode { didSet { save(replayGain.rawValue, "replayGain") } }
    var preamp: Double { didSet { save(preamp, "preamp") } }
    @ObservationIgnored var changed: (() -> Void)?

    init() {
        let d = UserDefaults.standard
        func get<T>(_ key: String) -> T? { d.object(forKey: "playback." + key) as? T }
        speed = min(max(get("speed") ?? 1, Self.speedRange.lowerBound), Self.speedRange.upperBound)
        preservePitch = get("preservePitch") ?? true
        crossfade = get("crossfade") ?? false
        crossfadeSeconds = get("crossfadeSeconds") ?? 5
        gapless = get("gapless") ?? true
        replayGain = (get("replayGain") as String?).flatMap(ReplayGainMode.init) ?? .track
        preamp = get("preamp") ?? 3
    }

    var pitchAlgorithm: AVAudioTimePitchAlgorithm { preservePitch ? .spectral : .varispeed }

    var speedLabel: String { Self.speedLabel(speed) }

    static func speedLabel(_ s: Double) -> String {
        formatSpeed(s)
    }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: "playback." + key)
        changed?()
    }
}

@MainActor
@Observable
final class SleepTimer {
    static let presets: [(Int, String)] = [(15, String(localized: "\(15) min")), (30, String(localized: "\(30) min")), (45, String(localized: "\(45) min")), (60, String(localized: "\(1) hours")), (90, String(localized: "1.5 hours")), (120, String(localized: "\(2) hours"))]

    private(set) var endsAt: Date?
    private(set) var atTrackEnd = false
    private(set) var remaining = 0
    @ObservationIgnored private(set) var fade: Double = 1
    @ObservationIgnored var changed: (() -> Void)?
    @ObservationIgnored var expired: (() -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?

    var active: Bool { endsAt != nil || atTrackEnd }

    var label: String? {
        if atTrackEnd { return String(localized: "END") }
        guard endsAt != nil else { return nil }
        return remaining >= 3600
            ? String(format: "%d:%02d", remaining / 3600, (remaining % 3600) / 60)
            : String(format: "%d:%02d", remaining / 60, remaining % 60)
    }

    var status: String? { atTrackEnd ? String(localized: "After this track") : label }

    func set(minutes: Int) {
        atTrackEnd = false
        endsAt = Date().addingTimeInterval(Double(minutes) * 60)
        start()
    }

    func setTrackEnd() {
        task?.cancel()
        endsAt = nil
        atTrackEnd = true
        remaining = 0
        fade = 1
        changed?()
    }

    func extend(minutes: Int) {
        guard let e = endsAt else { return set(minutes: minutes) }
        endsAt = e.addingTimeInterval(Double(minutes) * 60)
        update()
    }

    func cancel() {
        task?.cancel()
        task = nil
        endsAt = nil
        atTrackEnd = false
        remaining = 0
        fade = 1
        changed?()
    }

    func consumeTrackEnd() -> Bool {
        guard atTrackEnd else { return false }
        cancel()
        return true
    }

    private func start() {
        task?.cancel()
        update()
        changed?()
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.update()
            }
        }
    }

    private func update() {
        guard let e = endsAt else { return }
        let left = max(0, e.timeIntervalSinceNow)
        let secs = Int(left.rounded(.up))
        if secs != remaining { remaining = secs }
        let f = left < 20 ? left / 20 : 1
        if f != fade {
            fade = f
            changed?()
        }
        if left <= 0 {
            expired?()
            cancel()
        }
    }

    static func minutesLabel(_ m: Int) -> String {
        if m < 60 { return String(localized: "\(m) minutes") }
        let h = m / 60, r = m % 60
        if r == 0 { return String(localized: "\(h) hours") }
        return String(localized: "\(h)h \(r)m")
    }
}

@MainActor
final class Crossfade {
    let old: AVQueuePlayer
    let loader: AnyObject?
    let gain: Double
    let seconds: Double
    let start = CACurrentMediaTime()
    var task: Task<Void, Never>?

    init(old: AVQueuePlayer, loader: AnyObject?, gain: Double, seconds: Double) {
        self.old = old
        self.loader = loader
        self.gain = gain
        self.seconds = seconds
    }

    var progress: Double { min(1, max(0, (CACurrentMediaTime() - start) / max(seconds, 0.05))) }
}

@MainActor
final class PlaybackAudio {
    let settings = PlaybackSettings()
    let sleep = SleepTimer()
    var gain: Double = 1
    var fade: Crossfade?
    /// The next song is always buffered in advance so it starts instantly.
    lazy var preloading = true
}
