import AVFoundation
import MediaToolbox
import MonochromeCore
import Observation
import os

struct DspBand: Sendable {
    var freq: Double
    var gain: Double
    var q: Double
    var kind: FilterKind
}

struct DspParams: Sendable {
    var mono = false
    var crossfeed = false
    var cutoff = 700.0
    var crossGain = 0.0
    var directGain = 1.0
    var delayMs = 0.3
    var width = false
    var mid = 1.0
    var side = 1.0
    var eq = false
    var preamp = 1.0
    var bands: [DspBand] = []

    var active: Bool { mono || crossfeed || width || eq }

    init() {}

    init(_ s: DspSettings) {
        mono = s.mono
        crossfeed = s.spatialEnabled && s.crossfeedEnabled
        let preset: (Double, Double, Double) = switch s.crossfeedLevel {
        case .low: (500, -6, 0.2)
        case .medium: (700, -4.5, 0.3)
        case .high: (1000, -3, 0.4)
        }
        cutoff = preset.0
        crossGain = pow(10, preset.1 / 20)
        directGain = 1 - crossGain * 0.5
        delayMs = preset.2
        width = s.spatialEnabled && s.widthEnabled && abs(s.width - 1) > 0.001
        mid = 2 - s.width
        side = s.width
        eq = s.eqEnabled
        preamp = pow(10, s.preamp / 20)
        bands = s.bands.filter { $0.enabled && abs($0.gain) > 0.01 }.prefix(TapProcessor.maxBands).map { DspBand(freq: $0.freq, gain: $0.gain, q: $0.q, kind: $0.kind) }
    }
}

private let dspParams = OSAllocatedUnfairLock(initialState: (version: 0, params: DspParams()))

final class TapProcessor: @unchecked Sendable {
    static let maxBands = 32
    private static let maxDelay = 1024

    private var sampleRate = 44100.0
    private var supported = false
    private var version = -1
    private var p = DspParams()
    private var bandCount = 0
    private let coefs = UnsafeMutablePointer<Double>.allocate(capacity: maxBands * 5)
    private let states = UnsafeMutablePointer<Double>.allocate(capacity: maxBands * 4)
    private var lp = (b0: 0.0, b1: 0.0, b2: 0.0, a1: 0.0, a2: 0.0)
    private var lpState = (0.0, 0.0, 0.0, 0.0)
    private let delayLine = UnsafeMutablePointer<Double>.allocate(capacity: maxDelay * 2)
    private var delay = 0
    private var writeIndex = 0
    private var crossNorm = 1.0
    private var widthNorm = 1.0

    init() {
        coefs.initialize(repeating: 0, count: Self.maxBands * 5)
        states.initialize(repeating: 0, count: Self.maxBands * 4)
        delayLine.initialize(repeating: 0, count: Self.maxDelay * 2)
    }

    deinit {
        coefs.deallocate()
        states.deallocate()
        delayLine.deallocate()
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44100
        supported = format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        version = -1
        reset()
    }

    private func reset() {
        states.update(repeating: 0, count: Self.maxBands * 4)
        delayLine.update(repeating: 0, count: Self.maxDelay * 2)
        lpState = (0, 0, 0, 0)
    }

    private func refresh() {
        guard let snap = dspParams.withLockIfAvailable({ $0 }), snap.version != version else { return }
        version = snap.version
        p = snap.params
        let nyquist = sampleRate / 2 * 0.98
        let count = min(p.bands.count, Self.maxBands)
        if count > bandCount {
            (states + bandCount * 4).update(repeating: 0, count: (count - bandCount) * 4)
        }
        bandCount = count
        for i in 0..<count {
            let b = p.bands[i]
            let c = Self.coefficients(freq: min(b.freq, nyquist), gain: b.gain, q: max(b.q, 0.05), kind: b.kind, sr: sampleRate)
            coefs[i * 5] = c.0
            coefs[i * 5 + 1] = c.1
            coefs[i * 5 + 2] = c.2
            coefs[i * 5 + 3] = c.3
            coefs[i * 5 + 4] = c.4
        }
        let w = 2 * Double.pi * min(p.cutoff, nyquist) / sampleRate
        let alpha = sin(w) / (2 * 0.707)
        let cw = cos(w)
        let a0 = 1 + alpha
        lp = ((1 - cw) / 2 / a0, (1 - cw) / a0, (1 - cw) / 2 / a0, -2 * cw / a0, (1 - alpha) / a0)
        delay = min(Self.maxDelay - 1, max(1, Int((p.delayMs / 1000 * sampleRate).rounded())))
        crossNorm = 1 / (p.directGain + p.crossGain)
        widthNorm = 1 / max(1, p.mid, p.side)
    }

    static func coefficients(freq: Double, gain: Double, q: Double, kind: FilterKind, sr: Double) -> (Double, Double, Double, Double, Double) {
        let a = pow(10, gain / 40)
        let w = 2 * Double.pi * freq / sr
        let s = sin(w) / (2 * q)
        let c = cos(w)
        let sq = 2 * a.squareRoot() * s
        let r: (Double, Double, Double, Double, Double, Double) = switch kind {
        case .peaking: (1 + s * a, -2 * c, 1 - s * a, 1 + s / a, -2 * c, 1 - s / a)
        case .lowshelf: (a * (a + 1 - (a - 1) * c + sq), 2 * a * (a - 1 - (a + 1) * c), a * (a + 1 - (a - 1) * c - sq), a + 1 + (a - 1) * c + sq, -2 * (a - 1 + (a + 1) * c), a + 1 + (a - 1) * c - sq)
        case .highshelf: (a * (a + 1 + (a - 1) * c + sq), -2 * a * (a - 1 + (a + 1) * c), a * (a + 1 + (a - 1) * c - sq), a + 1 - (a - 1) * c + sq, 2 * (a - 1 - (a + 1) * c), a + 1 - (a - 1) * c - sq)
        }
        return (r.0 / r.3, r.1 / r.3, r.2 / r.3, r.4 / r.3, r.5 / r.3)
    }

    func process(_ abl: UnsafeMutableAudioBufferListPointer, frames: Int) {
        refresh()
        let capture = SpectrumTap.isOn
        guard supported, p.active || capture, frames > 0, let first = abl.first?.mData else { return }
        let left = first.assumingMemoryBound(to: Float.self)
        let right: UnsafeMutablePointer<Float>
        let stride: Int
        if abl.count >= 2, let second = abl[1].mData {
            right = second.assumingMemoryBound(to: Float.self)
            stride = 1
        } else if abl.count == 1, abl[0].mNumberChannels >= 2 {
            right = left + 1
            stride = Int(abl[0].mNumberChannels)
        } else {
            right = left
            stride = 1
        }
        let mono = p.mono, crossfeed = p.crossfeed, width = p.width, eq = p.eq
        let pre = eq ? p.preamp : 1
        let direct = p.directGain * crossNorm, cross = p.crossGain * crossNorm
        let mid = p.mid * widthNorm, side = p.side * widthNorm
        let nb = eq ? bandCount : 0
        defer { if capture { SpectrumTap.write(left: left, right: right, stride: stride, frames: frames, sampleRate: sampleRate) } }
        guard p.active else { return }
        for f in 0..<frames {
            let i = f * stride
            var l = Double(left[i])
            var r = Double(right[i])
            if mono {
                let m = 0.5 * (l + r)
                l = m
                r = m
            }
            if crossfeed {
                let fl = lp.b0 * l + lpState.0
                lpState.0 = lp.b1 * l - lp.a1 * fl + lpState.1
                lpState.1 = lp.b2 * l - lp.a2 * fl
                let fr = lp.b0 * r + lpState.2
                lpState.2 = lp.b1 * r - lp.a1 * fr + lpState.3
                lpState.3 = lp.b2 * r - lp.a2 * fr
                let readIndex = (writeIndex + Self.maxDelay - delay) % Self.maxDelay
                let dl = delayLine[readIndex * 2]
                let dr = delayLine[readIndex * 2 + 1]
                delayLine[writeIndex * 2] = fl
                delayLine[writeIndex * 2 + 1] = fr
                writeIndex = (writeIndex + 1) % Self.maxDelay
                let nl = direct * l + cross * dr
                r = direct * r + cross * dl
                l = nl
            }
            if width {
                let m = 0.5 * (l + r) * mid
                let s = 0.5 * (l - r) * side
                l = m + s
                r = m - s
            }
            l *= pre
            r *= pre
            for b in 0..<nb {
                let c = coefs + b * 5
                let z = states + b * 4
                let yl = c[0] * l + z[0]
                z[0] = c[1] * l - c[3] * yl + z[1]
                z[1] = c[2] * l - c[4] * yl
                l = yl
                let yr = c[0] * r + z[2]
                z[2] = c[1] * r - c[3] * yr + z[3]
                z[3] = c[2] * r - c[4] * yr
                r = yr
            }
            if !l.isFinite || !r.isFinite {
                reset()
                l = 0
                r = 0
            }
            left[i] = Float(min(1, max(-1, l)))
            right[i] = Float(min(1, max(-1, r)))
        }
    }
}

@MainActor
@Observable
final class AudioEffects {
    static let shared = AudioEffects()

    let engine: Dsp
    let presets: [EqPreset]
    let targets: [AutoEqTarget]
    private(set) var settings: DspSettings
    private(set) var profiles: [EqProfile]
    private(set) var curves: AutoEqCurves
    @ObservationIgnored private var commitTask: Task<Void, Never>?

    private init() {
        let dir = URL.applicationSupportDirectory.appending(path: "core", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        engine = dspEngine(dataDir: dir.path)
        presets = engine.presets()
        targets = engine.targets()
        settings = engine.settings()
        profiles = engine.profiles()
        curves = engine.autoeqCurves(points: AudioEffects.points)
        publish()
    }

    static let points: UInt32 = 160

    func edit(_ change: (inout DspSettings) -> Void) {
        var s = settings
        change(&s)
        if s.autoPreamp { s.preamp = engine.peakPreamp(bands: s.bands) }
        settings = s
        publish()
        commitTask?.cancel()
        commitTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled else { return }
            self.commitTask = nil
            self.apply(self.engine.update(settings: self.settings))
        }
    }

    func flush() {
        guard let task = commitTask else { return }
        task.cancel()
        commitTask = nil
        apply(engine.update(settings: settings))
    }

    func perform(_ op: (Dsp) -> DspSettings) {
        flush()
        apply(op(engine))
    }

    func apply(_ s: DspSettings) {
        settings = s
        curves = engine.autoeqCurves(points: Self.points)
        publish()
    }

    func setProfiles(_ p: [EqProfile]) { profiles = p }

    /// Re-sends the DSP parameters (used when Hi-Fi options such as Loudness change).
    func republish() { publish() }

    private func publish() {
        var params = DspParams(settings)
        HiFiSettings.shared.apply(to: &params)
        let p = params
        dspParams.withLock {
            $0.version += 1
            $0.params = p
        }
    }

    func attach(_ item: AVPlayerItem) {
        Task {
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first, let tap = Self.makeTap() else { return }
            let params = AVMutableAudioMixInputParameters(track: track)
            params.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = (item.audioMix?.inputParameters.filter { $0.trackID != track.trackID } ?? []) + [params]
            item.audioMix = mix
        }
    }

    nonisolated private static func makeTap() -> MTAudioProcessingTap? {
        let processor = TapProcessor()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(processor).toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in Unmanaged<TapProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in Unmanaged<TapProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(format.pointee) },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                Unmanaged<TapProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .process(UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee))
            }
        )
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr else {
            Unmanaged.passUnretained(processor).release()
            return nil
        }
        return tap
    }
}
