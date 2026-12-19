import AVFoundation
import SwiftUI

/// What actually reaches the headphones. iOS doesn't expose the Bluetooth codec or its live bitrate,
/// so for wireless outputs the figures are the known limits of the link iOS uses.
struct OutputLink: Equatable {
    enum Kind { case wired, hdmi, bluetooth, bluetoothCall, bluetoothLE, airplay, speaker }

    var kind: Kind
    var name: String
    var codec: String
    var sampleRate: Double        // Hz
    var bits: String               // e.g. "24-bit" or "~16-bit (lossy)"
    var kbps: Int                  // kilobits per second reaching the output
    var estimated: Bool
    var lossless: Bool

    var icon: String {
        switch kind {
        case .airplay: "airplayaudio"
        case .wired: "cable.connector"
        case .hdmi: "tv"
        case .speaker: "speaker.wave.2"
        default: "headphones"
        }
    }

    var kBytesPerSecond: Double { Double(kbps) / 8 }
    var isWireless: Bool { kind == .bluetooth || kind == .bluetoothCall || kind == .bluetoothLE || kind == .airplay }
    /// Anything other than the device's own speaker: headphones, DAC, AirPlay receiver, amplifier.
    var isExternal: Bool { kind != .speaker }

    var short: String {
        let hz = String(format: "%.1f kHz", sampleRate / 1000)
        return "\(codec) · \(estimated ? "~" : "")\(kbps) kbps · \(hz)"
    }

    @MainActor static func current(probe: AudioProbe?) -> OutputLink {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        let port = outputs.first(where: { $0.portType == .airPlay }) ?? outputs.first
        let name = port?.portName ?? String(localized: "Output")
        let rate = session.sampleRate
        let channels = max(1, session.outputNumberOfChannels)
        let srcBits = probe?.bitDepth ?? 16
        let srcKbps = probe?.bitrate
        let pcm = Int(rate) * srcBits * min(channels, 2) / 1000

        switch port?.portType {
        case .bluetoothA2DP?:
            // iPhone/iPad send AAC to AirPods, Beats and most headphones (SBC only as a fallback); ~256 kbps.
            return OutputLink(kind: .bluetooth, name: name, codec: "AAC", sampleRate: rate,
                              bits: String(localized: "~16-bit (lossy)"), kbps: 256, estimated: true, lossless: false)
        case .bluetoothHFP?:
            // Microphone in use (call, Siri, dictation): the link drops to voice quality.
            return OutputLink(kind: .bluetoothCall, name: name, codec: rate > 12_000 ? "mSBC" : "CVSD", sampleRate: rate,
                              bits: String(localized: "16-bit mono"), kbps: 64, estimated: true, lossless: false)
        case .bluetoothLE?:
            return OutputLink(kind: .bluetoothLE, name: name, codec: "LC3", sampleRate: rate,
                              bits: String(localized: "~16-bit (lossy)"), kbps: 160, estimated: true, lossless: false)
        case .airPlay? where LosslessAirPlay.shared.loaded:
            // Experimental mode: our own engine, which iOS sends as realtime ALAC.
            let fits = (probe?.bitDepth ?? 16) <= 16 && (probe?.sampleRate ?? 44_100) <= 44_100
            return OutputLink(kind: .airplay, name: name, codec: "ALAC", sampleRate: 44_100,
                              bits: "16-bit", kbps: 1411, estimated: true, lossless: fits)
        case .airPlay?:
            // Measured by people who reverse-engineered AirPlay 2: apps using Apple's player (like this
            // one and Apple Music) are sent as "buffered" AAC at about 256 kbps, at most 44.1 kHz.
            return OutputLink(kind: .airplay, name: name, codec: "AAC", sampleRate: 44_100,
                              bits: String(localized: "~16-bit (lossy)"), kbps: 256, estimated: true, lossless: false)
        case .HDMI?:
            let lossless = probe?.lossless ?? false
            return OutputLink(kind: .hdmi, name: name, codec: "PCM", sampleRate: rate,
                              bits: "\(srcBits)-bit", kbps: pcm, estimated: false, lossless: lossless)
        case .builtInSpeaker?, .builtInReceiver?:
            return OutputLink(kind: .speaker, name: name, codec: "PCM", sampleRate: rate,
                              bits: "\(srcBits)-bit", kbps: pcm, estimated: false, lossless: probe?.lossless ?? false)
        default:
            // Wired, USB DAC, Lightning/USB-C adapters: digital PCM, nothing lost on the way.
            let lossless = probe?.lossless ?? false
            return OutputLink(kind: .wired, name: name, codec: "PCM", sampleRate: rate,
                              bits: "\(srcBits)-bit", kbps: lossless ? pcm : (srcKbps ?? pcm), estimated: false, lossless: lossless)
        }
    }
}

/// Refreshes when headphones connect or disconnect, or when the route changes (e.g. a call starts).
@MainActor @Observable
final class OutputMonitor {
    static let shared = OutputMonitor()
    private(set) var tick = 0
    @ObservationIgnored private var token: NSObjectProtocol?

    private init() {
        token = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick += 1 }
        }
    }
}

/// Small chip in the player that shows what really reaches wireless headphones.
struct OutputLinkBadge: View {
    @Environment(PlayerEngine.self) private var player
    @AppStorage("hifi.outputBadge") private var enabled = true
    @State private var details = false
    private let monitor = OutputMonitor.shared

    var body: some View {
        let _ = monitor.tick
        let link = OutputLink.current(probe: player.probe)
        if enabled, link.isExternal {
            Button { details = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: link.icon)
                        .font(.system(size: 10, weight: .bold))
                    Text(link.isWireless ? link.short : link.name + " · " + link.short).monospacedDigit().lineLimit(1)
                }
                .mono(.labelSmall)
                .foregroundStyle(link.lossless ? Color.green : Color.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background((link.lossless ? Color.green : Color.orange).opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .sheet(isPresented: $details) { SignalPathView() }
        }
    }
}

/// Card at the top of the signal path: source vs what the headphones receive.
struct OutputLinkCard: View {
    let link: OutputLink
    let probe: AudioProbe?

    var body: some View {
        let srcBits = probe?.bitDepth.map { "\($0)-bit" } ?? "—"
        let srcRate = probe?.sampleRate.map { String(format: "%.1f kHz", Double($0) / 1000) } ?? "—"
        let srcKbps: Int? = {
            guard let p = probe else { return nil }
            if p.lossless, let r = p.sampleRate, let b = p.bitDepth { return r * b * (p.channels ?? 2) / 1000 }
            return p.bitrate
        }()
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: link.icon)
                Text(link.name).lineLimit(1)
                Spacer()
                Text(link.codec)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background((link.lossless ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                    .foregroundStyle(link.lossless ? Color.green : Color.orange)
            }
            .mono(.titleSmall).foregroundStyle(Mono.text)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    Text("File").foregroundStyle(Mono.faint)
                    Text(link.kind == .bluetooth || link.kind == .bluetoothCall || link.kind == .bluetoothLE ? "Headphones" : "Output").foregroundStyle(Mono.faint)
                }
                row(String(localized: "Data rate"),
                    srcKbps.map { String(format: "%.0f KB/s", Double($0) / 8) } ?? "—",
                    (link.estimated ? "~" : "") + String(format: "%.0f KB/s", link.kBytesPerSecond))
                row("Bitrate", srcKbps.map { "\($0) kbps" } ?? "—", (link.estimated ? "~" : "") + "\(link.kbps) kbps")
                row(String(localized: "Bit depth"), srcBits, link.bits)
                row(String(localized: "Sample rate"), srcRate, String(format: "%.1f kHz", link.sampleRate / 1000))
            }
            .mono(.bodySmall)

            if let s = srcKbps, s > 0, !link.lossless {
                let pct = min(100, Double(link.kbps) / Double(s) * 100)
                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Mono.raised)
                            Capsule().fill(Color.orange).frame(width: g.size.width * pct / 100)
                        }
                    }
                    .frame(height: 6)
                    Text(String(format: String(localized: "Only about %.0f%% of the file's data reaches the headphones."), pct))
                        .mono(.bodySmall).foregroundStyle(Mono.muted)
                }
            }

            Text(note).mono(.bodySmall).foregroundStyle(Mono.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Mono.raised.opacity(0.6)))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var note: String {
        switch link.kind {
        case .bluetooth:
            return String(localized: "Over Bluetooth iOS re-encodes the music as AAC at about 256 kbps. iOS doesn't let apps read the exact live value, so the headphone figures are the link's known limit. For true lossless use wired headphones or a USB DAC.")
        case .bluetoothCall:
            return String(localized: "The microphone is in use (call, Siri or dictation), so Bluetooth has switched to voice quality. It goes back to normal when the mic is released.")
        case .bluetoothLE:
            return String(localized: "Bluetooth LE Audio (LC3). Lossy; the figures are an estimate.")
        case .airplay where LosslessAirPlay.shared.loaded:
            return String(localized: "AirPlay lossless (experimental): the song plays through the app's own audio engine, which iOS sends as realtime ALAC, lossless up to 16-bit / 44.1 kHz. Check: when you pause, the TV should stop about 2 seconds later.")
        case .airplay:
            return String(localized: "With AirPlay 2, iOS most likely sends this app's music as AAC at about 256 kbps (the same as Apple Music), never above 44.1 kHz. iOS doesn't tell apps the exact codec. For lossless or Hi-Res, connect the amplifier with a USB DAC.")
        default:
            return String(localized: "Wired output: the audio arrives digitally, with nothing lost on the way.")
        }
    }

    @ViewBuilder private func row(_ label: String, _ a: String, _ b: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Mono.muted)
            Text(a).foregroundStyle(Mono.text).monospacedDigit()
            Text(b).foregroundStyle(link.lossless ? Mono.text : Color.orange).monospacedDigit()
        }
    }
}
