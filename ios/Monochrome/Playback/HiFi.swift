import Accelerate
import AVFoundation
import Observation
import os

// MARK: - Settings

/// Extra "Hi-Fi" options layered on top of the core DSP: Loudness and the spectrum analyzer.
@MainActor
@Observable
final class HiFiSettings {
    static let shared = HiFiSettings()

    var loudness: Bool { didSet { save(); AudioEffects.shared.republish() } }
    /// 0...1, how strong the compensation is at low volume.
    var loudnessAmount: Double { didSet { save(); AudioEffects.shared.republish() } }
    var spectrumInPlayer: Bool { didSet { save() } }
    private(set) var volume: Double = 1

    @ObservationIgnored private var observation: NSKeyValueObservation?

    private init() {
        let d = UserDefaults.standard
        loudness = d.object(forKey: "hifi.loudness") as? Bool ?? false
        loudnessAmount = d.object(forKey: "hifi.loudnessAmount") as? Double ?? 0.6
        spectrumInPlayer = d.object(forKey: "hifi.spectrum") as? Bool ?? false
        volume = Double(AVAudioSession.sharedInstance().outputVolume)
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { _, change in
            guard let v = change.newValue else { return }
            Task { @MainActor in HiFiSettings.shared.volumeChanged(Double(v)) }
        }
    }

    private func volumeChanged(_ v: Double) {
        guard abs(v - volume) > 0.01 else { return }
        volume = v
        if loudness { AudioEffects.shared.republish() }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(loudness, forKey: "hifi.loudness")
        d.set(loudnessAmount, forKey: "hifi.loudnessAmount")
        d.set(spectrumInPlayer, forKey: "hifi.spectrum")
    }

    /// Bass boost / treble boost in dB for the current volume (0 at full volume).
    var loudnessGains: (low: Double, high: Double) {
        guard loudness else { return (0, 0) }
        let quiet = pow(max(0, 1 - volume), 1.2)
        return (loudnessAmount * quiet * 12, loudnessAmount * quiet * 6)
    }

    func apply(to p: inout DspParams) {
        let g = loudnessGains
        guard g.low > 0.05 || g.high > 0.05 else { return }
        let shelves = [
            DspBand(freq: 100, gain: g.low, q: 0.7, kind: .lowshelf),
            DspBand(freq: 10_000, gain: g.high, q: 0.7, kind: .highshelf),
        ]
        if p.eq {
            p.bands = Array((p.bands + shelves).prefix(TapProcessor.maxBands))
        } else {
            p.eq = true
            p.bands = shelves
            p.preamp = 1
        }
        // Leave a little headroom so the boost doesn't clip.
        p.preamp *= pow(10, -max(g.low, g.high) * 0.5 / 20)
    }
}

// MARK: - Spectrum capture (audio thread → UI)

enum SpectrumTap {
    static let size = 2048

    private struct Ring: @unchecked Sendable {
        var buffer = [Float](repeating: 0, count: SpectrumTap.size)
        var write = 0
        var sampleRate = 44_100.0
        var lastWrite = 0.0
    }

    private static let ring = OSAllocatedUnfairLock(initialState: Ring())
    private static let enabled = OSAllocatedUnfairLock(initialState: 0)

    static var isOn: Bool { (enabled.withLockIfAvailable { $0 } ?? 0) > 0 }

    static func retain() { enabled.withLock { $0 += 1 } }
    static func release() { enabled.withLock { $0 = max(0, $0 - 1) } }

    /// Called from the audio tap. Never blocks: skips the buffer if the UI is reading.
    static func write(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, stride: Int, frames: Int, sampleRate: Double) {
        _ = ring.withLockIfAvailableUnchecked { r in
            r.sampleRate = sampleRate
            r.lastWrite = CACurrentMediaTime()
            var w = r.write
            r.buffer.withUnsafeMutableBufferPointer { buf in
                for f in 0..<frames {
                    let i = f * stride
                    buf[w] = 0.5 * (left[i] + right[i])
                    w = (w + 1) & (SpectrumTap.size - 1)
                }
            }
            r.write = w
        }
    }

    /// Latest samples in time order, the sample rate, and how long ago audio last arrived.
    static func read() -> ([Float], Double, Double) {
        ring.withLock { r in
            let w = r.write
            let ordered = Array(r.buffer[w...] + r.buffer[..<w])
            return (ordered, r.sampleRate, CACurrentMediaTime() - r.lastWrite)
        }
    }
}

// MARK: - Analyzer

@MainActor
final class SpectrumAnalyzer {
    static let shared = SpectrumAnalyzer()
    static let bandCount = 32

    private(set) var bars = [Float](repeating: 0, count: bandCount)
    private(set) var peaks = [Float](repeating: 0, count: bandCount)
    private var peakHold = [Int](repeating: 0, count: bandCount)

    private let n = SpectrumTap.size
    private let log2n = vDSP_Length(11)
    private let setup: FFTSetup
    private let window: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var mags: [Float]

    private init() {
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: SpectrumTap.size, isHalfWindow: false)
        real = [Float](repeating: 0, count: SpectrumTap.size / 2)
        imag = [Float](repeating: 0, count: SpectrumTap.size / 2)
        mags = [Float](repeating: 0, count: SpectrumTap.size / 2)
    }

    /// Advance one frame. `live` false makes the bars fall to zero.
    func step(live: Bool) {
        let (samples, sampleRate, age) = SpectrumTap.read()
        var target = [Float](repeating: 0, count: Self.bandCount)
        if live && age < 0.5 {
            let windowed = vDSP.multiply(samples, window)
            let half = n / 2
            real.withUnsafeMutableBufferPointer { rp in
                imag.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    windowed.withUnsafeBufferPointer { wp in
                        wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    mags.withUnsafeMutableBufferPointer { mp in
                        vDSP_zvmags(&split, 1, mp.baseAddress!, 1, vDSP_Length(half))
                    }
                }
            }
            let binHz = sampleRate / Double(n)
            let lo = 40.0, hi = min(16_000.0, sampleRate / 2)
            for b in 0..<Self.bandCount {
                let f0 = lo * pow(hi / lo, Double(b) / Double(Self.bandCount))
                let f1 = lo * pow(hi / lo, Double(b + 1) / Double(Self.bandCount))
                let i0 = max(1, Int(f0 / binHz))
                let i1 = min(half - 1, max(i0, Int(f1 / binHz)))
                var sum: Float = 0
                for i in i0...i1 { sum += mags[i] }
                let power = sum / Float(i1 - i0 + 1)
                let db = 10 * log10(power + 1e-9)
                // Gentle tilt so highs (which carry less energy) still move.
                let tilt = Float(b) / Float(Self.bandCount) * 9
                target[b] = min(1, max(0, (db + tilt - 18) / 46))
            }
        }
        for b in 0..<Self.bandCount {
            let t = target[b]
            bars[b] = t > bars[b] ? bars[b] + (t - bars[b]) * 0.6 : max(t, bars[b] - 0.035)
            if bars[b] >= peaks[b] {
                peaks[b] = bars[b]
                peakHold[b] = 24
            } else if peakHold[b] > 0 {
                peakHold[b] -= 1
            } else {
                peaks[b] = max(bars[b], peaks[b] - 0.012)
            }
        }
    }
}
