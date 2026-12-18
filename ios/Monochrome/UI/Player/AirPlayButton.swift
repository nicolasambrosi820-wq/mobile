import AVKit
import SwiftUI

/// Centre of the player's bottom row, as in Apple Music: the AirPlay icon with the name of
/// where the sound is going ("AirPlay" on the phone's own speaker). Tapping opens iOS's picker.
struct AirPlayButton: View {
    private let monitor = OutputMonitor.shared

    var body: some View {
        let _ = monitor.tick
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.first
        let builtIn = route.map { $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver } ?? true
        let label = builtIn ? "AirPlay" : (route?.portName ?? "AirPlay")
        HStack(spacing: 8) {
            Image(systemName: icon(route?.portType))
                .font(.system(size: 19, weight: .medium))
            Text(label)
                .font(.system(size: 17, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(builtIn ? .white.opacity(0.6) : .white)
        .frame(height: 46)
        .padding(.horizontal, 8)
        // The real system button sits on top, invisible, so the whole label opens the picker.
        .overlay { RoutePicker().opacity(0.02) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Audio output: \(label)"))
        .accessibilityAddTraits(.isButton)
    }

    private func icon(_ type: AVAudioSession.Port?) -> String {
        switch type {
        case .bluetoothA2DP?, .bluetoothLE?, .bluetoothHFP?, .headphones?: "headphones"
        case .HDMI?: "tv"
        case .usbAudio?, .lineOut?: "hifispeaker"
        default: "airplayaudio"
        }
    }
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        v.tintColor = .white
        v.activeTintColor = .white
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
