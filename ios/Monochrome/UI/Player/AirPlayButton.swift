import AVKit
import SwiftUI

/// Centre of the player's bottom row, as in Apple Music: the AirPlay icon with the name of
/// where the sound is going ("AirPlay" on the phone's own speaker). Tapping opens iOS's picker.
struct AirPlayButton: View {
    private let monitor = OutputMonitor.shared
    @State private var picker = RoutePickerHolder()

    var body: some View {
        let _ = monitor.tick
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.first
        let builtIn = route.map { $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver } ?? true
        let label = builtIn ? "AirPlay" : (route?.portName ?? "AirPlay")
        Button { Haptics.tick(); picker.present() } label: {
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
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.94))
        // The system picker lives here, out of sight; the button above taps it for us.
        .background { RoutePicker(holder: picker).frame(width: 1, height: 1).opacity(0.02) }
        .accessibilityLabel(String(localized: "Audio output: \(label)"))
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

@MainActor
final class RoutePickerHolder {
    weak var view: AVRoutePickerView?

    /// Opens iOS's AirPlay / output picker by pressing the picker's own button.
    func present() {
        guard let view else { return }
        for case let button as UIButton in view.subviews {
            button.sendActions(for: .touchUpInside)
            return
        }
    }
}

private struct RoutePicker: UIViewRepresentable {
    let holder: RoutePickerHolder

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        holder.view = v
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) { holder.view = uiView }
}
