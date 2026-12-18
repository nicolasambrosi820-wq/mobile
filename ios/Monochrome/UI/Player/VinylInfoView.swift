import SwiftUI

/// "Song info" as a record you can handle: the sleeve turns in 3D, the disc slides out,
/// and flipping the sleeve over reveals the liner notes (details + credits).
struct VinylInfoView: View {
    let track: Track
    @Environment(AppModel.self) private var model
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var yaw: Double = -24
    @State private var pitch: Double = 8
    @State private var dragStart: (yaw: Double, pitch: Double)?
    /// 0 = disc inside the sleeve, 1 = fully pulled out.
    @State private var pull: CGFloat = 0
    @State private var pullStart: CGFloat?
    @State private var lastStep = 0
    @State private var page: AlbumPage?
    @State private var credits: SongCredits?
    @State private var creditsLoaded = false

    private var normalized: Double {
        var a = yaw.truncatingRemainder(dividingBy: 360)
        if a > 180 { a -= 360 }
        if a < -180 { a += 360 }
        return a
    }
    private var showingBack: Bool { abs(normalized) > 90 }
    private var isCurrent: Bool { player.currentTrack?.id == track.id }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width * 0.62, 320)
            ScrollView {
                    VStack(spacing: 0) {
                        HStack {
                            IconButton(icon: "xmark", size: 18, color: .white, frame: 44, glass: true) { dismiss() }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)

                        record(side: side)
                            .frame(width: min(geo.size.width, 560), height: side + 80)
                            .padding(.top, 12)

                        Text(showingBack ? String(localized: "Turn it back to see the record") : String(localized: "Pull the record out · turn the sleeve · tap it to read the credits"))
                            .mono(.bodySmall)
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.top, 6)
                            .contentTransition(.opacity)

                        if showingBack {
                            linerNotes
                                .padding(.top, 20)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        Color.clear.frame(height: 40)
                    }
                    .frame(width: min(geo.size.width, 560))
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .background { backdrop }
        .preferredColorScheme(.dark)
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.spring(ratio: 0.72, stiffness: 160)) { pull = 0.45 }
            Haptics.soft(0.5)
        }
        .task { await load() }
    }

    // MARK: - Record

    private func record(side: CGFloat) -> some View {
        let out = showingBack ? 0 : pull
        return ZStack {
            Disc(artwork: track.artwork, spinning: isCurrent && player.isPlaying)
                .frame(width: side * 0.96, height: side * 0.96)
                .offset(x: out * side * 0.66)
                .opacity(showingBack ? 0 : 1)
                .highPriorityGesture(discDrag(side: side))
            Sleeve(track: track, back: showingBack, side: side, year: page?.album.year, label: page?.album.label)
                .frame(width: side, height: side)
                .contentShape(Rectangle())
                .gesture(drag)
                .onTapGesture { flip() }
        }
        .offset(x: -out * side * 0.30)
        .rotation3DEffect(.degrees(yaw), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .rotation3DEffect(.degrees(pitch), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
        .shadow(color: .black.opacity(0.55), radius: 30, y: 24)
        .animation(.spring(ratio: 0.8, stiffness: 180), value: showingBack)
    }

    /// Slide the record in and out of the sleeve with a finger.
    private func discDrag(side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if pullStart == nil { pullStart = pull }
                let facing = cos(normalized * .pi / 180) >= 0 ? 1.0 : -1.0
                let new = min(1.08, max(0, pullStart! + v.translation.width * facing / (side * 0.66)))
                if (pull < 0.98) != (new < 0.98) || (pull > 0.02) != (new > 0.02) { Haptics.soft(0.5) }
                pull = new
            }
            .onEnded { v in
                pullStart = nil
                let target: CGFloat = pull + v.predictedEndTranslation.width / (side * 3) > 0.5 ? 1 : 0
                withAnimation(.spring(ratio: 0.7, stiffness: 200)) { pull = target }
                Haptics.thunk()
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                if dragStart == nil { dragStart = (yaw, pitch) }
                let wasBack = showingBack
                yaw = dragStart!.yaw + v.translation.width * 0.55
                pitch = min(28, max(-28, dragStart!.pitch - v.translation.height * 0.18))
                let step = Int((yaw / 60).rounded(.down))
                if step != lastStep { lastStep = step; Haptics.tick() }
                if wasBack != showingBack { Haptics.thunk() }
            }
            .onEnded { v in
                dragStart = nil
                let predicted = yaw + (v.predictedEndTranslation.width - v.translation.width) * 0.25
                // Settle on the nearest face, slightly turned so it still looks 3D.
                let faces = stride(from: -1080.0, through: 1080, by: 180).map { $0 + (Int(($0 / 180).rounded()) % 2 == 0 ? -24 : 24) }
                let target = faces.min { abs($0 - predicted) < abs($1 - predicted) } ?? -24
                let wasBack = showingBack
                withAnimation(.spring(ratio: 0.75, stiffness: 140)) {
                    yaw = target
                    pitch = 8
                }
                if wasBack != showingBack { Haptics.thunk() }
            }
    }

    private func flip() {
        Haptics.thunk()
        withAnimation(.spring(ratio: 0.78, stiffness: 120)) {
            yaw += showingBack ? 180 : -180
            pitch = 8
        }
    }

    private var backdrop: some View {
        ZStack {
            Color.black
            Artwork(url: track.artwork, radius: 0, pixels: 300)
                .scaledToFill()
                .blur(radius: 60)
                .opacity(0.55)
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .ignoresSafeArea()
    }

    // MARK: - Liner notes

    private var details: [(String, String)] {
        var rows: [(String, String)] = []
        rows.append((String(localized: "Title"), track.title))
        rows.append((String(localized: "Artist"), track.artistLine))
        if let a = track.albumTitle { rows.append((String(localized: "Album"), a)) }
        if let y = page?.album.year { rows.append((String(localized: "Year"), y)) }
        if let l = page?.album.label, !l.isEmpty { rows.append((String(localized: "Label"), l)) }
        if let n = track.trackNumber {
            let disc = (track.discNumber ?? 1) > 1 ? " · " + String(localized: "Disc \(track.discNumber ?? 1)") : ""
            rows.append((String(localized: "Track"), "\(n)" + disc))
        }
        let secs = Int(track.durationMs / 1000)
        rows.append((String(localized: "Duration"), String(format: "%d:%02d", secs / 60, secs % 60)))
        if isCurrent, let p = player.probe {
            var f: [String] = []
            f.append(p.codec.uppercased())
            if let b = p.bitDepth { f.append("\(b)-bit") }
            if let r = p.sampleRate { f.append(String(format: "%.1f kHz", Double(r) / 1000)) }
            if !f.isEmpty { rows.append((String(localized: "Format"), f.joined(separator: " · "))) }
        }
        if let i = track.isrc, !i.isEmpty { rows.append(("ISRC", i)) }
        let plays = PlayLog.shared.events.filter { $0.track.id == track.id }.count
        if plays > 0 { rows.append((String(localized: "Your plays"), "\(plays)")) }
        return rows
    }

    private var linerNotes: some View {
        VStack(alignment: .leading, spacing: 18) {
            NotesCard(title: String(localized: "Details")) {
                ForEach(Array(details.enumerated()), id: \.offset) { _, row in
                    NoteRow(key: row.0, value: row.1)
                }
            }
            NotesCard(title: String(localized: "Credits")) {
                if !creditsLoaded {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("Looking up the credits…").mono(.bodySmall).foregroundStyle(.white.opacity(0.6))
                    }
                } else if let roles = credits?.roles, !roles.isEmpty {
                    ForEach(roles) { r in NoteRow(key: r.role, value: r.names.joined(separator: ", ")) }
                    Text("Credits from MusicBrainz").mono(.bodySmall).foregroundStyle(.white.opacity(0.4)).padding(.top, 4)
                } else {
                    Text("No credits found for this song.").mono(.bodySmall).foregroundStyle(.white.opacity(0.6))
                }
            }
            if let c = page?.copyright, !c.isEmpty {
                Text(c).mono(.bodySmall).foregroundStyle(.white.opacity(0.45)).padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 20)
    }

    private func load() async {
        if let id = track.albumId, let p = try? await model.data.album(id) {
            withAnimation(.easeOut(duration: 0.25)) { page = p }
        }
        if let isrc = track.isrc, !isrc.isEmpty {
            let c = await CreditsService.shared.credits(isrc: isrc)
            withAnimation(.easeOut(duration: 0.25)) {
                credits = c
                creditsLoaded = true
            }
        } else {
            creditsLoaded = true
        }
    }
}

// MARK: - Pieces

private struct Sleeve: View {
    let track: Track
    let back: Bool
    let side: CGFloat
    let year: String?
    let label: String?

    var body: some View {
        ZStack {
            if back {
                // The back of the sleeve, mirrored so it reads correctly once turned over.
                ZStack {
                    Artwork(url: track.artwork, radius: 0, pixels: 300)
                        .blur(radius: 18)
                        .overlay(Color.black.opacity(0.72))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(track.artistLine.uppercased())
                            .font(.system(size: side * 0.045, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                        Text(track.title)
                            .font(.system(size: side * 0.085, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(3)
                            .minimumScaleFactor(0.6)
                        Spacer(minLength: 0)
                        if let a = track.albumTitle {
                            Text(a).font(.system(size: side * 0.042, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                        }
                        Text([year, label].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: side * 0.038)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                        HStack {
                            Image(systemName: "barcode").font(.system(size: side * 0.1))
                            Spacer()
                            Text("33⅓ RPM").font(.system(size: side * 0.036, weight: .bold, design: .monospaced))
                        }
                        .foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(side * 0.08)
                }
                .scaleEffect(x: -1, y: 1)
            } else {
                Artwork(url: track.artwork, radius: 0, pixels: 1000)
                    .overlay(
                        LinearGradient(colors: [.white.opacity(0.16), .clear, .black.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }
}

private struct Disc: View {
    let artwork: String?
    let spinning: Bool

    var body: some View {
        TimelineView(.animation(paused: !spinning)) { ctx in
            let angle = ctx.date.timeIntervalSinceReferenceDate * 200 // ≈ 33⅓ rpm
            ZStack {
                Canvas { g, size in
                    let r = min(size.width, size.height) / 2
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(Color(white: 0.06)))
                    var rr = r * 0.97
                    var i = 0
                    while rr > r * 0.36 {
                        let o = 0.05 + 0.05 * Double(i % 3)
                        g.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)), with: .color(.white.opacity(o)), lineWidth: 0.6)
                        rr -= r * 0.018
                        i += 1
                    }
                }
                // Light reflection that stays still while the disc turns.
                Circle()
                    .fill(AngularGradient(colors: [.clear, .white.opacity(0.18), .clear, .clear, .white.opacity(0.12), .clear], center: .center))
                    .rotationEffect(.degrees(-angle))
                Artwork(url: artwork, radius: 0, circle: true, pixels: 300)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(0.34)
                Circle().fill(Color.black).scaleEffect(0.03)
            }
            .rotationEffect(.degrees(angle))
        }
        .accessibilityHidden(true)
    }
}

private struct NotesCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).mono(.labelLarge).foregroundStyle(.white.opacity(0.55))
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassPanel(radius: 20, fallback: .white.opacity(0.08))
    }
}

private struct NoteRow: View {
    let key: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(key).mono(.bodySmall).foregroundStyle(.white.opacity(0.55)).frame(width: 110, alignment: .leading)
            Text(value).mono(.bodyMedium).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}
