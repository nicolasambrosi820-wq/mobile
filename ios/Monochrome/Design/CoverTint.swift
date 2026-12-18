import SwiftUI

/// Page background: black, with a soft wash of the playing song's cover colour coming down
/// from the top, so the whole app takes on the mood of what's playing.
struct CoverTint: View {
    @Environment(\.accent) private var accent

    var body: some View {
        ZStack {
            Mono.black
            LinearGradient(
                stops: [
                    .init(color: accent.opacity(0.32), location: 0),
                    .init(color: accent.opacity(0.12), location: 0.45),
                    .init(color: accent.opacity(0), location: 0.85),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: accent)
        .allowsHitTesting(false)
    }
}
