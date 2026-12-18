import AVFoundation
import SwiftUI

/// Shows every stage the audio goes through, from the source file to the output, and whether it is bit-perfect.
struct SignalPathView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    private struct Stage: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
        let alters: Bool
    }

    var body: some View {
        let stages = buildStages()
        let altered = stages.filter(\.alters)
        let lossless = player.probe?.lossless ?? player.stream?.lossless ?? false
        let perfect = lossless && altered.isEmpty
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: perfect ? "checkmark.seal.fill" : "slider.horizontal.3")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(perfect ? Color.green : Mono.text)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(perfect ? String(localized: "Bit-perfect") : String(localized: "Processed"))
                                .mono(.headlineSmall).foregroundStyle(Mono.text)
                            Text(verdict(perfect: perfect, lossless: lossless, altered: altered.count))
                                .mono(.bodyMedium).foregroundStyle(Mono.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(20)

                    ForEach(Array(stages.enumerated()), id: \.element.id) { i, s in
                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 0) {
                                ZStack {
                                    Circle().fill(s.alters ? Color.orange.opacity(0.18) : Mono.raised)
                                    Image(systemName: s.icon)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(s.alters ? Color.orange : Mono.text)
                                }
                                .frame(width: 36, height: 36)
                                if i < stages.count - 1 {
                                    Rectangle().fill(Mono.line).frame(width: 2).frame(minHeight: 22)
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).mono(.titleMedium).foregroundStyle(Mono.text)
                                Text(s.detail).mono(.bodySmall).foregroundStyle(Mono.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, 2)
                            .padding(.bottom, 12)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 20)
                    }

                    Text("Orange stages change the sound. The system volume is applied by iOS after the app.")
                        .mono(.bodySmall).foregroundStyle(Mono.faint)
                        .padding(20)
                }
            }
            .background(Mono.black)
            .navigationTitle(String(localized: "Signal path"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Mono.black)
    }

    private func verdict(perfect: Bool, lossless: Bool, altered: Int) -> String {
        if perfect { return String(localized: "The music reaches the output exactly as it is in the file.") }
        if !lossless { return String(localized: "The source is compressed, so it can't be bit-perfect.") }
        return altered == 1 ? String(localized: "1 stage is changing the sound.") : String(localized: "\(altered) stages are changing the sound.")
    }

    private func buildStages() -> [Stage] {
        var out: [Stage] = []
        let probe = player.probe
        let stream = player.stream
        var src: [String] = []
        if let c = probe?.codec ?? stream?.format { src.append(c.uppercased()) }
        if let b = probe?.bitDepth { src.append("\(b)-bit") }
        if let r = probe?.sampleRate { src.append(String(format: "%.1f kHz", Double(r) / 1000)) }
        if let ch = probe?.channels { src.append(ch == 2 ? String(localized: "stereo") : "\(ch) ch") }
        if let br = probe?.bitrate ?? stream?.bitrate { src.append("\(br) kbps") }
        out.append(Stage(
            icon: stream?.isLocal == true ? "arrow.down.circle" : "antenna.radiowaves.left.and.right",
            title: stream?.isLocal == true ? String(localized: "Downloaded file") : String(localized: "Stream"),
            detail: src.isEmpty ? String(localized: "Checking…") : src.joined(separator: " · "),
            alters: !(probe?.lossless ?? stream?.lossless ?? true)
        ))

        let s = player.audio.settings
        if s.replayGain != .off {
            out.append(Stage(icon: "speaker.wave.2", title: "ReplayGain", detail: String(localized: "Volume levelled per \(s.replayGain == .album ? String(localized: "album") : String(localized: "track"))"), alters: true))
        }
        if abs(s.speed - 1) > 0.001 {
            out.append(Stage(icon: "gauge.with.dots.needle.67percent", title: String(localized: "Speed"), detail: s.speedLabel, alters: true))
        }
        if s.crossfade {
            out.append(Stage(icon: "arrow.triangle.merge", title: "Crossfade", detail: String(localized: "\(s.crossfadeSeconds) s between songs"), alters: false))
        }

        let fx = AudioEffects.shared.settings
        if fx.mono { out.append(Stage(icon: "circle.circle", title: "Mono", detail: String(localized: "Left and right mixed together"), alters: true)) }
        if fx.spatialEnabled && fx.crossfeedEnabled {
            out.append(Stage(icon: "headphones", title: "Crossfeed", detail: String(localized: "Speaker-like stereo for headphones"), alters: true))
        }
        if fx.spatialEnabled && fx.widthEnabled && abs(fx.width - 1) > 0.001 {
            out.append(Stage(icon: "arrow.left.and.right", title: String(localized: "Stereo width"), detail: String(format: "%.0f%%", fx.width * 100), alters: true))
        }
        if fx.eqEnabled {
            let n = fx.bands.filter { $0.enabled && abs($0.gain) > 0.01 }.count
            out.append(Stage(icon: "slider.vertical.3", title: String(localized: "Equalizer"), detail: [fx.preset, String(localized: "\(n) bands")].compactMap { $0 }.joined(separator: " · "), alters: n > 0 || abs(fx.preamp) > 0.01))
        }
        let hifi = HiFiSettings.shared
        if hifi.loudness {
            let g = hifi.loudnessGains
            out.append(Stage(icon: "speaker.wave.3", title: "Loudness", detail: String(format: String(localized: "Bass +%.1f dB · Treble +%.1f dB at this volume"), g.low, g.high), alters: g.low > 0.05 || g.high > 0.05))
        }

        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute.outputs.map(\.portName).joined(separator: ", ")
        let outRate = session.sampleRate
        let resampled = probe?.sampleRate.map { abs(Double($0) - outRate) > 1 } ?? false
        out.append(Stage(
            icon: "hifispeaker",
            title: route.isEmpty ? String(localized: "Output") : route,
            detail: String(format: "%.1f kHz", outRate / 1000) + (resampled ? " · " + String(localized: "resampled by iOS") : ""),
            alters: resampled
        ))
        return out
    }
}
