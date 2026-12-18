import SwiftUI

/// "Wrapped": personal listening stats built from the local play log.
struct WrappedScreen: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router
    @Environment(\.accent) private var accent
    @State private var period: WrappedPeriod = .month
    @State private var stats = WrappedStats(events: [], period: .month)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    IconButton(icon: "chevron.left", size: 20, frame: 44) { router.back() }
                    Text("Your Wrapped").mono(.headlineLarge).foregroundStyle(Mono.text)
                    Spacer()
                }
                .padding(.leading, 8)
                .padding(.top, 8)

                HStack(spacing: 8) {
                    Chip(text: String(localized: "This month"), selected: period == .month) { period = .month }
                    Chip(text: String(localized: "This year"), selected: period == .year) { period = .year }
                    Chip(text: String(localized: "All time"), selected: period == .all) { period = .all }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if stats.plays == 0 {
                    MessageState(
                        icon: "chart.bar",
                        title: String(localized: "No listening data yet"),
                        message: String(localized: "Your stats start from now: play some music and come back here.")
                    )
                    .padding(.top, 40)
                } else {
                    content
                }
                Color.clear.frame(height: 32)
            }
        }
        .scrollIndicators(.hidden)
        .background(Mono.black)
        .hideNavBar()
        .onAppear(perform: refresh)
        .onChange(of: period) { refresh() }
    }

    private func refresh() {
        stats = WrappedStats(events: PlayLog.shared.events, period: period)
    }

    @ViewBuilder private var content: some View {
        HStack(spacing: 10) {
            StatTile(value: stats.minutes.formatted(), label: String(localized: "minutes"), tint: accent)
            StatTile(value: stats.plays.formatted(), label: String(localized: "plays"), tint: accent)
            StatTile(value: stats.artistsCount.formatted(), label: String(localized: "artists"), tint: accent)
        }
        .padding(.horizontal, 16)

        if let top = stats.topArtists.first {
            VStack(spacing: 12) {
                Text("Your top artist").mono(.labelLarge).foregroundStyle(Mono.muted)
                Artwork(url: top.artwork, radius: 0, circle: true, pixels: 600)
                    .frame(width: 170, height: 170)
                    .shadow(color: accent.opacity(0.45), radius: 30)
                Text(top.title).mono(.headlineMedium).foregroundStyle(Mono.text).multilineTextAlignment(.center)
                Text(playsText(top.plays)).mono(.bodyMedium).foregroundStyle(Mono.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.35), Mono.raised], startPoint: .top, endPoint: .bottom))
            )
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .contentShape(Rectangle())
            .onTapGesture { if top.id != top.title { router.open(.artist(top.id)) } }
        }

        ShelfHeader(title: String(localized: "Top songs"), icon: "play.fill") {
            let tracks = stats.topSongs.compactMap(\.track)
            if !tracks.isEmpty { player.play(tracks, from: String(localized: "Your Wrapped")) }
        }
        VStack(spacing: 0) {
            ForEach(Array(stats.topSongs.enumerated()), id: \.element.id) { i, item in
                Button {
                    player.play(stats.topSongs.compactMap(\.track), start: i, from: String(localized: "Your Wrapped"))
                } label: {
                    RankRow(rank: i + 1, item: item, detail: playsText(item.plays))
                }
                .buttonStyle(PressStyle())
            }
        }

        if stats.topArtists.count > 1 {
            ShelfHeader(title: String(localized: "Top artists"))
            VStack(spacing: 0) {
                ForEach(Array(stats.topArtists.enumerated()), id: \.element.id) { i, item in
                    Button { if item.id != item.title { router.open(.artist(item.id)) } } label: {
                        RankRow(rank: i + 1, item: item, detail: playsText(item.plays), circle: true)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }

        if !stats.topAlbums.isEmpty {
            ShelfHeader(title: String(localized: "Top albums"))
            HScroller {
                ForEach(stats.topAlbums) { item in
                    Button { if let id = item.albumId { router.open(.album(id)) } } label: {
                        MediaCard(artwork: item.artwork, title: item.title, subtitle: playsText(item.plays), width: 140)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }

        if let h = stats.busiestHour, let d = stats.busiestWeekday {
            ShelfHeader(title: String(localized: "Your habits"))
            HStack(spacing: 10) {
                StatTile(value: String(format: "%02d:00", h), label: String(localized: "favourite hour"), tint: accent)
                StatTile(value: Calendar.current.standaloneWeekdaySymbols[d - 1].capitalized, label: String(localized: "favourite day"), tint: accent)
            }
            .padding(.horizontal, 16)
        }

        Text("Minutes are estimated from song length. Stats are kept only on this device.")
            .mono(.bodySmall)
            .foregroundStyle(Mono.faint)
            .padding(.horizontal, 20)
            .padding(.top, 24)
    }

    private func playsText(_ n: Int) -> String {
        n == 1 ? String(localized: "1 play") : String(localized: "\(n) plays")
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .mono(.headlineMedium)
                .foregroundStyle(Mono.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(label).mono(.bodySmall).foregroundStyle(Mono.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Mono.raised)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.25)))
        )
    }
}

private struct RankRow: View {
    let rank: Int
    let item: WrappedStats.Item
    let detail: String
    var circle = false

    var body: some View {
        HStack(spacing: 14) {
            Text("\(rank)")
                .mono(.titleMedium)
                .foregroundStyle(rank <= 3 ? Mono.text : Mono.muted)
                .frame(width: 26)
            Artwork(url: item.artwork, radius: 4, circle: circle, pixels: 160)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).mono(.titleSmall).foregroundStyle(Mono.text).lineLimit(1)
                if let s = item.subtitle {
                    Text(s).mono(.bodySmall).foregroundStyle(Mono.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(detail).mono(.bodySmall).foregroundStyle(Mono.faint)
        }
        .padding(.horizontal, 16)
        .frame(height: 62)
        .contentShape(Rectangle())
    }
}
