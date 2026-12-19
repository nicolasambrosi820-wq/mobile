import AVFoundation
import SwiftUI

/// Shows every stage the audio goes through, from the source file to the output, and whether it is bit-perfect.
struct SignalPathView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    enum FixLink { case playback, effects, hifi }

    private struct Stage: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
        let alters: Bool
        var fix: String? = nil
        var link: FixLink? = nil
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

                    let _ = OutputMonitor.shared.tick
                    let link = OutputLink.current(probe: player.probe)
                    if link.isExternal {
                        OutputLinkCard(link: link, probe: player.probe)
                    }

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
                                if s.alters, let fix = s.fix {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Label(fix, systemImage: "wrench.and.screwdriver")
                                            .mono(.bodySmall)
                                            .foregroundStyle(Mono.text)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let link = s.link {
                                            NavigationLink(value: link) {
                                                HStack(spacing: 4) {
                                                    Text("Fix it")
                                                    Image(systemName: "chevron.forward").font(.system(size: 10, weight: .bold))
                                                }
                                                .mono(.labelMedium)
                                                .foregroundStyle(Mono.onText)
                                                .padding(.horizontal, 12)
                                                .frame(height: 30)
                                                .background(Capsule().fill(Color.orange))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.10)))
                                    .padding(.top, 6)
                                }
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
            .navigationDestination(for: FixLink.self) { link in
                switch link {
                case .playback: PlaybackSettingsScreen()
                case .effects: AudioEffectsScreen()
                case .hifi: HiFiSettingsScreen()
                }
            }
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
            alters: !(probe?.lossless ?? stream?.lossless ?? true),
            fix: String(localized: "Set Streaming quality to Lossless or Hi-Res in Settings, or download the song again in lossless.")
        ))

        let s = player.audio.settings
        if s.replayGain != .off {
            out.append(Stage(icon: "speaker.wave.2", title: "ReplayGain", detail: String(localized: "Volume levelled per \(s.replayGain == .album ? String(localized: "album") : String(localized: "track"))"), alters: true,
                             fix: String(localized: "Turn ReplayGain off: songs will play at their original level."), link: .playback))
        }
        if abs(s.speed - 1) > 0.001 {
            out.append(Stage(icon: "gauge.with.dots.needle.67percent", title: String(localized: "Speed"), detail: s.speedLabel, alters: true,
                             fix: String(localized: "Set the speed back to 1×."), link: .playback))
        }
        if s.crossfade {
            out.append(Stage(icon: "arrow.triangle.merge", title: "Crossfade", detail: String(localized: "\(s.crossfadeSeconds) s between songs"), alters: false))
        }

        let fx = AudioEffects.shared.settings
        if fx.mono { out.append(Stage(icon: "circle.circle", title: "Mono", detail: String(localized: "Left and right mixed together"), alters: true,
                             fix: String(localized: "Turn Mono off in Audio effects."), link: .effects)) }
        if fx.spatialEnabled && fx.crossfeedEnabled {
            out.append(Stage(icon: "headphones", title: "Crossfeed", detail: String(localized: "Speaker-like stereo for headphones"), alters: true,
                             fix: String(localized: "Turn Crossfeed off in Audio effects (it's nice with headphones, but it changes the signal)."), link: .effects))
        }
        if fx.spatialEnabled && fx.widthEnabled && abs(fx.width - 1) > 0.001 {
            out.append(Stage(icon: "arrow.left.and.right", title: String(localized: "Stereo width"), detail: String(format: "%.0f%%", fx.width * 100), alters: true,
                             fix: String(localized: "Set Stereo width back to 100% or turn it off."), link: .effects))
        }
        if fx.eqEnabled {
            let n = fx.bands.filter { $0.enabled && abs($0.gain) > 0.01 }.count
            out.append(Stage(icon: "slider.vertical.3", title: String(localized: "Equalizer"), detail: [fx.preset, String(localized: "\(n) bands")].compactMap { $0 }.joined(separator: " · "), alters: n > 0 || abs(fx.preamp) > 0.01,
                             fix: String(localized: "Turn the Equalizer off, or set every band and the preamp to 0 dB."), link: .effects))
        }
        let hifi = HiFiSettings.shared
        if hifi.loudness {
            let g = hifi.loudnessGains
            out.append(Stage(icon: "speaker.wave.3", title: "Loudness", detail: String(format: String(localized: "Bass +%.1f dB · Treble +%.1f dB at this volume"), g.low, g.high), alters: g.low > 0.05 || g.high > 0.05,
                             fix: String(localized: "Turn Loudness off, or listen at full volume where it does nothing."), link: .hifi))
        }

        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute.outputs.map(\.portName).joined(separator: ", ")
        let outRate = session.sampleRate
        let resampled = probe?.sampleRate.map { abs(Double($0) - outRate) > 1 } ?? false
        let link = OutputLink.current(probe: probe)
        if link.kind == .airplay {
            out.append(Stage(
                icon: "airplayaudio",
                title: link.name,
                detail: LosslessAirPlay.shared.loaded ? "AirPlay · ALAC realtime · 16-bit · 44.1 kHz" : "AirPlay · AAC ~\(link.kbps) kbps · 44.1 kHz",
                alters: !link.lossless,
                fix: String(localized: "AirPlay most likely compresses to AAC and never goes above 44.1 kHz. For lossless, connect the amplifier with a USB DAC.")
            ))
            return out
        }
        if link.isWireless && !link.lossless {
            out.append(Stage(
                icon: "headphones",
                title: link.name,
                detail: "\(link.codec) · ~\(link.kbps) kbps (~\(Int(link.kBytesPerSecond)) KB/s) · " + String(format: "%.1f kHz", link.sampleRate / 1000) + " · " + link.bits,
                alters: true,
                fix: String(localized: "Bluetooth always compresses the audio. For lossless, use wired headphones or a USB DAC.")
            ))
            return out
        }
        let fixText: String = link.kind == .hdmi
            ? String(format: String(localized: "Over HDMI iOS usually sends %@ whatever the receiver supports: the app asks for the song's rate, but iOS doesn't always allow it. For the native rate use a USB DAC."), String(format: "%.1f kHz", outRate / 1000))
            : String(format: String(localized: "iOS converts everything to %@ for this output. It isn't the app: use a USB DAC or headphones that accept %@ to avoid it."),
                     String(format: "%.1f kHz", outRate / 1000),
                     String(format: "%.1f kHz", Double(probe?.sampleRate ?? 0) / 1000))
        out.append(Stage(
            icon: link.kind == .hdmi ? "tv" : "hifispeaker",
            title: route.isEmpty ? String(localized: "Output") : route,
            detail: (link.kind == .hdmi ? "HDMI · " : "") + String(format: "%.1f kHz", outRate / 1000) + (resampled ? " · " + String(localized: "resampled by iOS") : ""),
            alters: resampled,
            fix: fixText
        ))
        return out
    }
}
