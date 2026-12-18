import AppIntents
import SwiftUI
import WidgetKit

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let snapshot: NowPlayingSnapshot?
    let artworkData: Data?
    var artwork: UIImage? { artworkData.flatMap(UIImage.init(data:)) }
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: .now, snapshot: NowPlayingSnapshot(title: "Monochrome", artist: "—", playing: false), artworkData: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> NowPlayingEntry {
        let snap = NowPlayingShared.load()
        var art: Data?
        if snap?.artworkKey != nil, let url = NowPlayingShared.artworkURL {
            art = try? Data(contentsOf: url)
        }
        return NowPlayingEntry(date: .now, snapshot: snap, artworkData: art)
    }
}

private struct ArtView: View {
    let image: UIImage?
    var radius: CGFloat = 10

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: "music.note").font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct ControlButton<I: AppIntent>: View {
    let intent: I
    let icon: String
    var size: CGFloat = 18

    var body: some View {
        Button(intent: intent) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NowPlayingEntry

    private var title: String { entry.snapshot?.title ?? String(localized: "Nothing playing") }
    private var artist: String { entry.snapshot?.artist ?? "Monochrome" }
    private var playing: Bool { entry.snapshot?.playing ?? false }
    private var playIcon: String { playing ? "pause.fill" : "play.fill" }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Button(intent: PlayPauseIntent()) {
                    Image(systemName: playIcon).font(.system(size: 20, weight: .semibold))
                }
                .buttonStyle(.plain)
            }
            .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Label(title, systemImage: playing ? "waveform" : "music.note")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(intent: PlayPauseIntent()) {
                    Image(systemName: playIcon).font(.system(size: 18, weight: .semibold))
                }
                .buttonStyle(.plain)
            }
            .containerBackground(.clear, for: .widget)
        case .accessoryInline:
            Text("\(Image(systemName: "music.note")) \(title) · \(artist)")
                .containerBackground(.clear, for: .widget)
        case .systemMedium:
            HStack(spacing: 14) {
                ArtView(image: entry.artwork, radius: 12)
                    .aspectRatio(1, contentMode: .fit)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                    Text(artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).padding(.top, 2)
                    Spacer(minLength: 6)
                    HStack(spacing: 0) {
                        ControlButton(intent: PreviousTrackIntent(), icon: "backward.fill")
                        ControlButton(intent: PlayPauseIntent(), icon: playIcon, size: 24)
                        ControlButton(intent: NextTrackIntent(), icon: "forward.fill")
                    }
                }
            }
            .containerBackground(for: .widget) { background }
        default:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ArtView(image: entry.artwork, radius: 10).frame(width: 64, height: 64)
                    Spacer()
                    Button(intent: PlayPauseIntent()) {
                        Image(systemName: playIcon)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(.white))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 4)
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                Text(artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            .containerBackground(for: .widget) { background }
        }
    }

    private var background: some View {
        ZStack {
            Color.black
            if let art = entry.artwork {
                Image(uiImage: art).resizable().scaledToFill().blur(radius: 30).opacity(0.55)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
        }
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NowPlaying", provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
                .widgetURL(URL(string: "monochrome://player"))
        }
        .configurationDisplayName("Now playing")
        .description("See what's playing and control the music.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LikedWidgetView: View {
    var body: some View {
        Button(intent: PlayLikedIntent()) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "heart.fill").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Text("Liked songs").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                Text("Shuffle").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(white: 0.28), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

struct LikedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Liked", provider: NowPlayingProvider()) { _ in
            LikedWidgetView()
        }
        .configurationDisplayName("Liked songs")
        .description("Start your liked songs with one tap.")
        .supportedFamilies([.systemSmall])
    }
}

@main
struct MonochromeWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        LikedWidget()
    }
}
