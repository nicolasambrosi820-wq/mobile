import SwiftUI

@MainActor
@Observable
final class ArtSwipe {
    var offset: CGFloat = 0
    var pending: Track?
    var swiped = false
    var stride: CGFloat = 1
    @ObservationIgnored private var pendingTask: Task<Void, Never>?

    func drag(_ raw: CGFloat, hasPrev: Bool, hasNext: Bool) {
        let blocked = (raw > 0 && !hasPrev) || (raw < 0 && !hasNext)
        offset = blocked ? raw * 0.3 : raw
    }

    func end(velocity: CGFloat, player: PlayerEngine) {
        let x = offset
        let next = player.nextTrack, prev = player.previousTrack
        let goNext = next != nil && (x < -stride * 0.28 || (velocity < -900 && x < 0))
        let goPrev = prev != nil && (x > stride * 0.28 || (velocity > 900 && x > 0))
        guard goNext || goPrev else {
            withAnimation(.spring(ratio: 0.8, stiffness: 420)) { offset = 0 }
            return
        }
        let target = goNext ? next : prev
        withAnimation(.spring(ratio: 1, stiffness: 700), completionCriteria: .logicallyComplete) {
            offset = goNext ? -stride : stride
        } completion: {
            self.swiped = true
            self.pending = target
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) { self.offset = 0 }
            if goNext { player.skipNextItem() } else { player.skipPreviousItem() }
            self.pendingTask?.cancel()
            self.pendingTask = Task {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                self.pending = nil
                self.swiped = false
            }
        }
    }

    func trackChanged(_ id: String?) {
        guard let p = pending, p.id == id else { return }
        pending = nil
        pendingTask?.cancel()
        pendingTask = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            self.swiped = false
        }
    }
}

struct FullPlayer: View {
    /// true when iOS presents the player with its zoom transition (open from the mini player,
    /// swipe down to shrink it back), like Apple Music. false: the app animates it itself.
    var system = false
    @Environment(PlayerEngine.self) private var player
    @Environment(DeviceConnect.self) private var devices
    @Environment(Router.self) private var router
    @Environment(\.accent) private var accent
    @Namespace private var ns
    @State private var dragY: CGFloat = 0
    @State private var axis: Axis?
    @State private var swipe = ArtSwipe()
    @State private var artScale: CGFloat = 1
    @State private var height: CGFloat = 1000
    @State private var closing = false

    private var progress: CGFloat { min(max(dragY / max(height, 1), 0), 1) }

    var body: some View {
        if let track = devices.remoteTrack ?? player.currentTrack {
            GeometryReader { geo in
                ZStack {
                    Color.black
                    PlayerBackground(artwork: track.artwork, accent: accent, playing: player.isPlaying)
                    VStack(spacing: 0) {
                        TopBar(track: track)
                        panels(track)
                            .frame(maxHeight: .infinity)
                        if let remote = devices.remote {
                            RemoteCard(remote: remote)
                        } else {
                            SeekBar()
                        }
                        Controls()
                        // Three evenly spaced: lyrics under shuffle, output under play, queue under repeat.
                        HStack(spacing: 0) {
                            ToggleIcon(icon: "quote.bubble", active: router.panel == .lyrics) { switchPanel(.lyrics) }
                            Spacer(minLength: 0)
                            AirPlayButton()
                            Spacer(minLength: 0)
                            ToggleIcon(icon: "list.bullet", active: router.panel == .queue) { switchPanel(.queue) }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                    .padding(.top, geo.safeAreaInsets.top)
                    .padding(.bottom, max(geo.safeAreaInsets.bottom - 8, 8))
                    .opacity(isWide(geo) ? 0 : 1)
                    .allowsHitTesting(!isWide(geo))
                    if isWide(geo) {
                        WidePlayer(track: track, safe: geo.safeAreaInsets)
                    } else {
                        FloatingArt(track: track, swipe: swipe, ns: ns, compact: router.panel != .art)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: dragY > 0 ? 38 : 0, style: .continuous))
                .scaleEffect(1 - progress * 0.06, anchor: .top)
                .offset(y: dragY)
                .onAppear {
                    height = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
                    guard !system else { return }
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { dragY = height }
                    withAnimation(.spring(ratio: 0.88, stiffness: 260)) { dragY = 0 }
                }
                .onChange(of: geo.size.height) { _, h in height = h + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom }
                .gesture(dragGesture, including: !isWide(geo) && router.panel == .art ? .all : .subviews)
                .ignoresSafeArea()
            }
            .onChange(of: player.playWhenReady, initial: true) { _, on in
                withAnimation(.spring(ratio: 0.6, stiffness: 220)) { artScale = on ? 1 : 0.86 }
            }
            .onChange(of: track.id) { _, id in swipe.trackChanged(id) }
            .onChange(of: router.dismissPlayerToken) { dismiss() }
            .environment(\.artScale, artScale)
        }
    }

    /// Slides the player down from wherever the finger left it, then removes it without a second animation.
    /// (Animating the removal itself forces SwiftUI to snapshot the Metal backdrop, which caused a freeze.)
    private func dismiss(velocity: CGFloat = 0) {
        if system {
            // iOS shrinks it back into the mini player.
            router.playerExpanded = false
            return
        }
        guard !closing else { return }
        closing = true
        let remaining = max(height - dragY, 1)
        let anim = Animation.interpolatingSpring(mass: 1, stiffness: 260, damping: 32, initialVelocity: max(velocity, 0) / remaining)
        withAnimation(anim, completionCriteria: .logicallyComplete) {
            dragY = height
        } completion: {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { router.playerExpanded = false }
        }
    }

    private func isWide(_ geo: GeometryProxy) -> Bool {
        geo.size.width >= 900 && geo.size.width > geo.size.height
    }

    private func switchPanel(_ p: PlayerPanel) {
        withAnimation(.spring(duration: 0.42, bounce: 0)) {
            router.panel = router.panel == p ? .art : p
        }
    }

    @ViewBuilder private func panels(_ track: Track) -> some View {
        ZStack {
            switch router.panel {
            case .art:
                VStack(spacing: 0) {
                    ArtPanel(swipe: swipe, ns: ns, compact: false)
                    if HiFiSettings.shared.spectrumInPlayer, devices.remote == nil {
                        SpectrumView()
                            .frame(height: 44)
                            .padding(.horizontal, 28)
                            .padding(.top, 10)
                            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                    }
                    TitleRow(track: track, ns: ns)
                }
                .transition(panelTransition)
            case .lyrics:
                VStack(spacing: 0) {
                    CompactHeader(track: track, ns: ns, trailing: AnyView(Color.clear.frame(width: 40, height: 40)))
                    LyricsPanel(track: track)
                }
                // The lyrics options button lands in the slot kept free in the header card.
                .overlayPreferenceValue(LyricsMenuKey.self, alignment: .topTrailing) { box in
                    if let box {
                        box.view
                            .padding(.trailing, 28)
                            .padding(.top, 22)
                    }
                }
                .transition(panelTransition)
            case .queue:
                VStack(spacing: 0) {
                    CompactHeader(track: track, ns: ns)
                    QueuePanel()
                }
                .transition(panelTransition)
            }
        }
    }

    /// Plain cross-fade: the cover glides between big and small on its own, the rest just fades.
    private var panelTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.08)),
            removal: .opacity.animation(.easeIn(duration: 0.12))
        )
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { v in
                if axis == nil {
                    axis = abs(v.translation.width) > abs(v.translation.height) ? .horizontal : .vertical
                }
                if axis == .horizontal {
                    swipe.drag(v.translation.width, hasPrev: player.previousTrack != nil, hasNext: player.nextTrack != nil)
                } else {
                    // Pull down from anywhere on the cover: the player follows the finger.
                    dragY = max(0, v.translation.height)
                }
            }
            .onEnded { v in
                defer { axis = nil }
                if axis == .horizontal {
                    swipe.end(velocity: v.velocity.width, player: player)
                } else if system {
                    if dragY > 110 || v.velocity.height > 800 {
                        // iOS then shrinks it back into the mini player from where the finger left it.
                        router.playerExpanded = false
                    } else {
                        withAnimation(.spring(ratio: 0.82, stiffness: 420)) { dragY = 0 }
                    }
                } else if dragY > 140 || v.velocity.height > 900 {
                    dismiss(velocity: v.velocity.height)
                } else {
                    withAnimation(.spring(ratio: 0.82, stiffness: 420)) { dragY = 0 }
                }
            }
    }
}

extension EnvironmentValues {
    @Entry var artScale: CGFloat = 1
}

private struct TopBar: View {
    let track: Track
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 0) {
            Button { router.dismissPlayerToken += 1 } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.88))
            .accessibilityLabel("Close")
            Button {
                if let id = track.albumId { router.open(.album(id)) }
            } label: {
                VStack(spacing: 1) {
                    Text("PLAYING FROM").mono(.labelSmall).foregroundStyle(.white.opacity(0.6))
                    Text(source).mono(.labelLarge).foregroundStyle(.white).lineLimit(1)
                    if player.radioLoading { RadioLoadingLabel(size: .labelSmall) }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .disabled(track.albumId == nil)
            PlayerTrackMenu(track: track)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var source: String {
        switch player.currentSource {
        case .auto: player.radio?.name ?? String(localized: "Autoplay")
        case .queue: String(localized: "Your queue")
        case .context: player.currentFrom ?? track.albumTitle ?? track.artistLine
        }
    }
}

struct ArtSlotKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let n = nextValue()
        if n != .zero { value = n }
    }
}

private struct ArtPanel: View {
    let swipe: ArtSwipe
    let ns: Namespace.ID
    let compact: Bool
    @Environment(\.artScale) private var scale
    @Environment(Router.self) private var router

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width - 48, g.size.height)
            // Bigger cover, sitting a little above the middle like Apple Music; spare room goes under it.
            let top = max(0, (g.size.height - side) * 0.35)
            Color.clear
                .frame(width: side * scale, height: side * scale)
                .matchedGeometryEffect(id: "art", in: ns, isSource: router.panel == .art)
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, top)
                .onAppear { swipe.stride = side + 24 }
                .onChange(of: side) { _, s in swipe.stride = s + 24 }
        }
    }
}

private struct FloatingArt: View {
    let track: Track
    let swipe: ArtSwipe
    let ns: Namespace.ID
    let compact: Bool
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        let shown = swipe.pending ?? track
        let dragging = swipe.offset != 0
        let radius: CGFloat = compact ? 6 : Appearance.shared.squareCovers ? 0 : 10
        GeometryReader { g in
            ZStack {
                if !compact, swipe.pending == nil {
                    if let prev = player.previousTrack {
                        neighbor(prev, radius: radius).offset(x: swipe.offset - swipe.stride).opacity(dragging ? 1 : 0)
                    }
                    if let next = player.nextTrack {
                        neighbor(next, radius: radius).offset(x: swipe.offset + swipe.stride).opacity(dragging ? 1 : 0)
                    }
                }
                PlayerCover(track: shown, radius: radius, compact: compact)
                // Shadow from a plain shape behind the cover: much cheaper to move than one
                // traced around the picture, so the zoom open/close stays smooth.
                .background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.black)
                        .shadow(color: .black.opacity(compact ? 0.25 : 0.45), radius: compact ? 8 : 28, y: compact ? 4 : 14)
                }
                .offset(x: swipe.offset)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .matchedGeometryEffect(id: "art", in: ns, isSource: false)
        .allowsHitTesting(false)
    }

    private func neighbor(_ t: Track, radius: CGFloat) -> some View {
        Artwork(url: t.artwork, radius: radius, pixels: 1200)
            .themedShadow(color: .black.opacity(0.4), radius: 20, y: 10)
    }
}

private struct CompactHeader: View {
    let track: Track
    let ns: Namespace.ID
    var trailing: AnyView? = nil
    @Environment(Router.self) private var router

    /// Tapping the cover or the title in the card brings the big cover back.
    private func backToCover() {
        Haptics.tap()
        withAnimation(.spring(duration: 0.42, bounce: 0)) { router.panel = .art }
    }

    var body: some View {
        HStack(spacing: 14) {
            Color.clear
                .frame(width: 52, height: 52)
                .matchedGeometryEffect(id: "art", in: ns, isSource: router.panel != .art)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).mono(.titleMedium).foregroundStyle(.white).lineLimit(1)
                    .matchedGeometryEffect(id: "title", in: ns)
                Text(track.artistLine).mono(.bodyMedium).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    .matchedGeometryEffect(id: "artist", in: ns)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: backToCover)
            LikeButton(track: track)
                .matchedGeometryEffect(id: "like", in: ns)
            if let trailing { trailing }
        }
        // The cover slot is under the floating cover, so catch taps over the whole left part too.
        .overlay(alignment: .leading) {
            Color.clear
                .frame(width: 72, height: 72)
                .contentShape(Rectangle())
                .onTapGesture(perform: backToCover)
        }
        // Glass card holding cover, title, heart and options, as in the mockup.
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.07)))
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }
}

private struct TitleRow: View {
    let track: Track
    let ns: Namespace.ID
    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: track.title, style: .headlineSmall)
                    .id(track.id)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                    .animation(.spring(ratio: 0.85, stiffness: 220), value: track.id)
                    .matchedGeometryEffect(id: "title", in: ns)
                Button {
                    if let a = track.artists.first(where: { !$0.id.isEmpty }) { router.open(.artist(a.id)) }
                } label: {
                    HStack(spacing: 0) {
                        DownloadMark(trackId: track.id, size: 14)
                        Text(track.artistLine).mono(.bodyLarge).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .matchedGeometryEffect(id: "artist", in: ns)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            LikeButton(track: track)
                .matchedGeometryEffect(id: "like", in: ns)
        }
        .padding(.leading, 28)
        .padding(.trailing, 16)
        .padding(.top, 8)
    }
}

struct MarqueeText: View {
    let text: String
    let style: MonoTextStyle
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var animate = false

    var body: some View {
        let overflow = textWidth > boxWidth + 1 && boxWidth > 0
        let gap: CGFloat = 48
        Text(text).mono(style).foregroundStyle(.white).lineLimit(1).hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                HStack(spacing: gap) {
                    label
                    if overflow { label }
                }
                .offset(x: animate && overflow ? -(textWidth + gap) : 0)
                .fixedSize()
            }
            .background(GeometryReader { g in Color.clear.onAppear { boxWidth = g.size.width }.onChange(of: g.size.width) { _, w in boxWidth = w } })
            .clipped()
            .mask(LinearGradient(stops: overflow ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.03), .init(color: .black, location: 0.92), .init(color: .clear, location: 1)] : [.init(color: .black, location: 0), .init(color: .black, location: 1)], startPoint: .leading, endPoint: .trailing))
            .task(id: "\(text)|\(overflow)") {
                animate = false
                guard overflow else { return }
                try? await Task.sleep(for: .milliseconds(2500))
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: Double(textWidth + gap) / 32).delay(0).repeatForever(autoreverses: false)) { animate = true }
            }
    }

    private var label: some View {
        Text(text).mono(style).foregroundStyle(.white).lineLimit(1).fixedSize()
            .background(GeometryReader { g in Color.clear.onAppear { textWidth = g.size.width }.onChange(of: g.size.width) { _, w in textWidth = w } })
    }
}

struct LikeButton: View {
    let track: Track
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let liked = library.isLiked(track.id)
        Button {
            if library.isLiked(track.id) { Haptics.tick() } else { Haptics.success() }
            library.toggleLike(track)
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(liked ? .white : .white.opacity(0.7))
                .scaleEffect(liked ? 1 : 0.9)
                .animation(.spring(ratio: 0.35, stiffness: 600), value: liked)
                .frame(width: 48, height: 48)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
    }
}

struct ToggleIcon: View {
    let icon: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button { Haptics.tick(); action() } label: {
            ZStack(alignment: .bottom) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(active ? .white : .white.opacity(0.55))
                    .frame(width: 46, height: 46)
                Circle().fill(.white).frame(width: 4, height: 4).padding(.bottom, 3).opacity(active ? 1 : 0)
            }
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .animation(.easeOut(duration: 0.2), value: active)
    }
}

private struct Controls: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(DeviceConnect.self) private var devices
    @State private var pressed = false

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                ToggleIcon(icon: "shuffle", active: player.shuffle) { player.toggleShuffle() }
                Spacer()
                Button { Haptics.tick(); player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 30)).foregroundStyle(.white)
                        .frame(width: 60, height: 60)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.86))
                Spacer()
                PlayButton()
                Spacer()
                Button { Haptics.tick(); player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 30))
                        .foregroundStyle(.white.opacity(player.hasNext || devices.remote != nil ? 1 : 0.3))
                        .frame(width: 60, height: 60)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.86))
                .disabled(!player.hasNext && devices.remote == nil)
                Spacer()
                ToggleIcon(icon: player.repeatMode == .one ? "repeat.1" : "repeat", active: player.repeatMode != .off) { player.cycleRepeat() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .environment(\.layoutDirection, .leftToRight)
            if let error = player.error {
                Text("\(error) · tap play to retry")
                    .mono(.bodySmall)
                    .foregroundStyle(Mono.error)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
        }
    }
}

private struct PlayButton: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(DeviceConnect.self) private var devices

    var body: some View {
        let playing = devices.remote?.playing ?? player.playWhenReady
        Button { Haptics.tap(); player.toggle() } label: {
            ZStack {
                Color.clear.glassPlay()
                Spinner(color: .white.opacity(0.35), lineWidth: 3)
                    .frame(width: 70, height: 70)
                    .opacity(player.slowLoading ? 1 : 0)
                    .animation(.easeInOut(duration: 0.25), value: player.slowLoading)
                PlayPauseIcon(playing: playing, color: .white, size: 36)
            }
            .frame(width: 80, height: 80)
        }
        .buttonStyle(SquishStyle())
    }
}

struct SquishStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(ratio: 0.55, stiffness: 600), value: configuration.isPressed)
    }
}

struct Spinner: View {
    var color: Color
    var lineWidth: CGFloat = 2
    @State private var spin = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true } }
    }
}


/// iPad landscape: artwork and controls on the left, lyrics or queue always visible on the right.
private struct WidePlayer: View {
    let track: Track
    let safe: EdgeInsets
    @Environment(PlayerEngine.self) private var player
    @Environment(DeviceConnect.self) private var devices
    @Environment(Router.self) private var router
    @Environment(\.artScale) private var scale
    @Namespace private var wideNs

    private var showQueue: Bool { router.panel == .queue }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(track: track)
            HStack(alignment: .top, spacing: 32) {
                VStack(spacing: 0) {
                    GeometryReader { g in
                        let side = max(0, min(g.size.width - 32, g.size.height - 8)) * scale
                        PlayerCover(track: track, radius: Appearance.shared.squareCovers ? 0 : 12, compact: false)
                            .frame(width: side, height: side)
                            .background {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.black)
                                    .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if HiFiSettings.shared.spectrumInPlayer, devices.remote == nil {
                        SpectrumView().frame(height: 44).padding(.horizontal, 28).padding(.top, 10)
                    }
                    TitleRow(track: track, ns: wideNs)
                    if let remote = devices.remote {
                        RemoteCard(remote: remote)
                    } else {
                        SeekBar()
                    }
                    Controls()
                    HStack(spacing: 0) {
                        ToggleIcon(icon: "quote.bubble", active: !showQueue) { select(.lyrics) }
                        Spacer(minLength: 0)
                        AirPlayButton()
                        Spacer(minLength: 0)
                        ToggleIcon(icon: "list.bullet", active: showQueue) { select(.queue) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)

                ZStack {
                    if showQueue {
                        QueuePanel().transition(.opacity)
                    } else {
                        LyricsPanel(track: track).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeOut(duration: 0.2), value: showQueue)
            }
            .padding(.horizontal, 24)
        }
        .padding(.top, safe.top)
        .padding(.bottom, max(safe.bottom - 8, 8))
    }

    private func select(_ p: PlayerPanel) {
        withAnimation(.spring(ratio: 0.86, stiffness: 340)) { router.panel = p }
    }
}


/// The "…" in the player: a native menu that grows out of the button in glass, as in Apple Music.
private struct PlayerTrackMenu: View {
    let track: Track
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerEngine.self) private var player
    @Environment(Router.self) private var router
    @Environment(DownloadStore.self) private var downloads
    @State private var devices = false

    var body: some View {
        let liked = library.isLiked(track.id)
        Menu {
            ControlGroup {
                Button { Haptics.tap(); library.toggleLike(track) } label: {
                    Label(liked ? String(localized: "Unlike") : String(localized: "Like"), systemImage: liked ? "heart.fill" : "heart")
                }
                Button { router.addToPlaylist = [track] } label: {
                    Label(String(localized: "Add to playlist"), systemImage: "text.badge.plus")
                }
                if downloads.entry(track.id) == nil {
                    Button { downloads.download([track]); router.showToast(String(localized: "Downloading")) } label: {
                        Label(String(localized: "Download"), systemImage: "arrow.down.circle")
                    }
                }
            }
            Section {
                Button { player.playNext(track); router.showToast(String(localized: "Playing next")) } label: {
                    Label(String(localized: "Play next"), systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button { model.startRadio([track], title: track.title, type: "track") } label: {
                    Label(String(localized: "Start radio"), systemImage: "dot.radiowaves.left.and.right")
                }
            }
            Section {
                if let albumId = track.albumId {
                    Button { router.open(.album(albumId)) } label: {
                        Label(String(localized: "Go to album"), systemImage: "square.stack")
                    }
                }
                if let artist = track.artists.first(where: { !$0.id.isEmpty }) {
                    Button { router.open(.artist(artist.id)) } label: {
                        Label(String(localized: "Go to artist"), systemImage: "music.microphone")
                    }
                }
                Button { router.songInfo = track } label: {
                    Label(String(localized: "Song info & credits"), systemImage: "opticaldisc")
                }
            }
            Button { devices = true } label: {
                Label(String(localized: "Devices"), systemImage: "hifispeaker.2")
            }
            Button { router.trackMenu = track } label: {
                Label(String(localized: "More…"), systemImage: "ellipsis.circle")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("More")
        .sheet(isPresented: $devices) { DevicesSheet() }
    }
}

