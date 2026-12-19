import SwiftUI
import UIKit

/// TV mode: when the iPad (or iPhone) is connected to a TV or amplifier over HDMI, iOS would only
/// mirror the screen (4:3 with black bars on an iPad). Instead the app gives the TV its own
/// full-screen 16:9 picture: big cover, synced lyrics, title and progress. The device stays the remote.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if session.role == .windowExternalDisplayNonInteractive {
            let config = UISceneConfiguration(name: "TV", sessionRole: session.role)
            config.delegateClass = TVSceneDelegate.self
            return config
        }
        return session.configuration
    }
}

final class TVSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        MainActor.assumeIsolated {
            let model = AppModel.shared
            let root = TVNowPlaying()
                .environment(model)
                .environment(model.router)
                .environment(model.library)
                .environment(model.player)
                .environment(model.home)
                .environment(model.account)
                .environment(model.session)
                .environment(model.downloads)
                .environment(model.devices)
                .monoAppearance()
            let w = UIWindow(windowScene: windowScene)
            let host = UIHostingController(rootView: root)
            host.view.backgroundColor = .black
            w.rootViewController = host
            w.isHidden = false
            window = w
        }
    }
}

/// What the TV shows: cover on the left, lyrics on the right, title and progress at the bottom.
struct TVNowPlaying: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.accent) private var accent

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            ZStack {
                Color.black
                if let t = player.currentTrack {
                    PlayerBackground(artwork: t.artwork, accent: accent, playing: player.isPlaying)
                        .ignoresSafeArea()
                    HStack(alignment: .center, spacing: h * 0.08) {
                        VStack(alignment: .leading, spacing: h * 0.03) {
                            Artwork(url: t.artwork, radius: h * 0.02, pixels: 1200)
                                .frame(width: h * 0.55, height: h * 0.55)
                                .shadow(color: .black.opacity(0.5), radius: h * 0.04, y: h * 0.02)
                            VStack(alignment: .leading, spacing: h * 0.008) {
                                Text(t.title)
                                    .font(.system(size: h * 0.045, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                Text(t.artistLine)
                                    .font(.system(size: h * 0.032, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .lineLimit(1)
                            }
                            TVProgress(width: h * 0.55, height: h)
                        }
                        .frame(width: h * 0.55)
                        // Lyrics drawn at phone size, then scaled up so they read from the sofa.
                        GeometryReader { lg in
                            let s: CGFloat = 1.6
                            LyricsPanel(track: t)
                                .frame(width: lg.size.width / s, height: lg.size.height / s)
                                .scaleEffect(s, anchor: .topLeading)
                        }
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    }
                    .padding(.horizontal, h * 0.1)
                    .padding(.vertical, h * 0.08)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note").font(.system(size: h * 0.08))
                        Text("Monochrome").font(.system(size: h * 0.04, weight: .bold))
                    }
                    .foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .ignoresSafeArea()
    }
}

private struct TVProgress: View {
    let width: CGFloat
    let height: CGFloat
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let d = Double(max(player.durationMs, 1))
            let p = player.positionMs()
            VStack(spacing: height * 0.01) {
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white.opacity(0.85)).frame(width: width * min(max(p / d, 0), 1))
                }
                .frame(height: height * 0.008)
                HStack {
                    Text(formatDuration(Int64(p)))
                    Spacer()
                    Text("-" + formatDuration(Int64(max(0, d - p))))
                }
                .font(.system(size: height * 0.022, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }
            .frame(width: width)
        }
    }
}
