import CoreMotion
import SwiftUI

/// Reads how the phone is tilted, for the 3D artist header.
@MainActor @Observable
final class MotionTilt {
    static let shared = MotionTilt()
    private(set) var x: Double = 0
    private(set) var y: Double = 0
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var base: (Double, Double)?

    func start() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        base = nil
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let a = m?.attitude else { return }
            let roll = a.roll, pitch = a.pitch
            MainActor.assumeIsolated {
                if self.base == nil { self.base = (roll, pitch) }
                let b = self.base!
                let tx = max(-1, min(1, (roll - b.0) / 0.5))
                let ty = max(-1, min(1, (pitch - b.1) / 0.5))
                // Smooth it so it floats instead of jittering.
                self.x += (tx - self.x) * 0.12
                self.y += (ty - self.y) * 0.12
                // Slowly re-centre so the "rest" position follows how you hold the phone.
                self.base = (b.0 + (roll - b.0) * 0.004, b.1 + (pitch - b.1) * 0.004)
            }
        }
    }

    func stop() {
        users = max(0, users - 1)
        if users == 0 { manager.stopDeviceMotionUpdates(); x = 0; y = 0 }
    }
}

/// Artist header with depth: the photo, a giant name and the title sit on different layers
/// and move against each other as you tilt the phone.
struct ArtistDepthHero: View {
    let url: String?
    let name: String
    var accent: Color = .white
    private let height: CGFloat = 420
    @State private var motion = MotionTilt.shared

    var body: some View {
        GeometryReader { g in
            let minY = g.frame(in: .named("detail")).minY
            let pull = max(minY, 0)
            let scrolled = max(-minY, 0)
            let tx = motion.x, ty = motion.y
            ZStack {
                Artwork(url: url, radius: 0, pixels: 1200)
                    .frame(width: g.size.width + 40, height: height + pull + 40)
                    .offset(x: -tx * 18, y: scrolled * 0.45 - ty * 14)
                    .scaleEffect(1.04)

                Text(name.uppercased())
                    .font(.system(size: 120, weight: .black))
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.16))
                    .blendMode(.plusLighter)
                    .padding(.horizontal, 8)
                    .offset(x: tx * 34, y: ty * 22 + height * 0.12)

                LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.5), .init(color: Mono.black, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: g.size.width, height: height + pull)
            .clipped()
            .rotation3DEffect(.degrees(ty * 4), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(-tx * 4), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .offset(y: -pull)
            .frame(width: g.size.width, height: height, alignment: .top)
            .overlay(alignment: .bottomLeading) {
                Text(name)
                    .mono(.displayMedium)
                    .foregroundStyle(Mono.text)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                    .offset(x: tx * 8, y: ty * 6)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .frame(height: height)
        .zIndex(1)
        .onAppear { motion.start() }
        .onDisappear { motion.stop() }
    }
}

/// Discography as a jukebox: covers in a 3D row; the one in the middle faces you.
struct JukeboxShelf: View {
    let title: String
    let albums: [Album]
    @Environment(Router.self) private var router
    @State private var centered: String?

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: title)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: -28) {
                        ForEach(albums) { a in
                            Button {
                                Haptics.tap()
                                router.open(.album(a.id))
                            } label: {
                                VStack(spacing: 10) {
                                    Artwork(url: a.artwork, radius: 6, pixels: 600)
                                        .frame(width: 200, height: 200)
                                        .shadow(color: .black.opacity(0.55), radius: 16, y: 10)
                                    VStack(spacing: 2) {
                                        Text(a.title).mono(.titleSmall).foregroundStyle(Mono.text).lineLimit(1)
                                        Text([a.year, a.isPlainAlbum ? nil : a.typeLabel].compactMap { $0 }.joined(separator: " · "))
                                            .mono(.bodySmall).foregroundStyle(Mono.muted).lineLimit(1)
                                    }
                                    .frame(width: 190)
                                    .opacity(centered == a.id ? 1 : 0)
                                }
                            }
                            .buttonStyle(PressStyle(scale: 0.96))
                            .zoomSource(.album(a.id))
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .rotation3DEffect(.degrees(phase.value * -50), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                                    .scaleEffect(1 - abs(phase.value) * 0.18)
                                    .offset(x: phase.value * -10)
                                    .brightness(-abs(phase.value) * 0.25)
                            }
                            .zIndex(centered == a.id ? 1 : 0)
                            .id(a.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $centered, anchor: .center)
                .contentMargins(.horizontal, 90, for: .scrollContent)
                .scrollIndicators(.hidden)
                .frame(height: 270)
                .onChange(of: centered) { _, _ in Haptics.tick() }
                .onAppear { if centered == nil { centered = albums.first?.id } }
            }
        }
    }
}
