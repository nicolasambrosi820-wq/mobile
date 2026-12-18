import SwiftUI

/// Apple Music style progress bar: no knob, a thin track that swells when touched,
/// relative scrubbing (the finger moves the position, it doesn't jump to it), rubber-band at the ends.
struct SeekBar: View {
    @Environment(PlayerEngine.self) private var player
    @State private var dragFraction: Double?
    @State private var startFraction: Double = 0
    @State private var stretch: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !player.isPlaying || dragFraction != nil)) { _ in
            let duration = Double(max(player.durationMs, 1))
            let pos = dragFraction.map { $0 * duration } ?? player.positionMs()
            let fraction = min(max(pos / duration, 0), 1)
            let buffered = min(Double(player.bufferedMs) / duration, 1)
            let scrubbing = dragFraction != nil
            VStack(spacing: 6) {
                bar(fraction: fraction, buffered: buffered)
                    .environment(\.layoutDirection, .leftToRight)
                ZStack {
                    HStack {
                        Text(formatDuration(Int64(pos))).monospacedDigit()
                        Spacer()
                        Text("-" + formatDuration(Int64(max(0, duration - pos)))).monospacedDigit()
                    }
                    .mono(.labelSmall)
                    .foregroundStyle(.white.opacity(scrubbing ? 0.9 : 0.5))
                    .offset(y: scrubbing ? 4 : 0)
                    .environment(\.layoutDirection, .leftToRight)
                    QualityBadge()
                        .opacity(scrubbing ? 0 : 1)
                }
                .animation(.spring(ratio: 0.85, stiffness: 420), value: scrubbing)
                OutputLinkBadge()
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 4)
        }
    }

    private func bar(fraction: Double, buffered: Double) -> some View {
        let dragging = dragFraction != nil
        let h: CGFloat = dragging ? 14 : 7
        return GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Rectangle().fill(.white.opacity(0.12)).frame(width: w * buffered)
                Rectangle().fill(.white.opacity(dragging ? 1 : 0.82)).frame(width: w * fraction)
            }
            .frame(height: h)
            .clipShape(Capsule())
            .scaleEffect(x: dragging ? 1.03 + abs(stretch) * 0.02 : 1, y: 1, anchor: stretch < 0 ? .trailing : (stretch > 0 ? .leading : .center))
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .animation(.spring(ratio: 0.72, stiffness: 380), value: dragging)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if dragFraction == nil {
                            startFraction = fraction
                            Haptics.soft()
                        }
                        let raw = startFraction + v.translation.width / w
                        let over = raw < 0 ? raw : (raw > 1 ? raw - 1 : 0)
                        // Rubber band past the ends, like iOS.
                        stretch = CGFloat(over == 0 ? 0 : (over < 0 ? -1 : 1) * min(1, sqrt(abs(over)) * 0.9))
                        dragFraction = min(max(raw, 0), 1)
                    }
                    .onEnded { _ in
                        let f = dragFraction ?? fraction
                        // Never land exactly on the end, or the song finishes and skips.
                        let d = Double(player.durationMs)
                        player.seek(to: min(f * d, max(0, d - 1500)))
                        withAnimation(.spring(ratio: 0.7, stiffness: 380)) {
                            dragFraction = nil
                            stretch = 0
                        }
                    }
            )
        }
        .frame(height: 30)
    }
}

struct QualityBadge: View {
    @Environment(PlayerEngine.self) private var player
    @State private var open = false
    @State private var signalPath = false

    var body: some View {
        if let label {
            Button {
                withAnimation(.spring(ratio: 0.72, stiffness: 520)) { open.toggle() }
            } label: {
                // Plain monospaced text, "FLAC • 16/44,1", no box around it.
                Text(label.replacingOccurrences(of: " ", with: " • ", options: [], range: label.range(of: " ")))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(open ? 0.95 : 0.6))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.22), value: open)
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottom) {
                ZStack {
                    if open {
                        Popover(rows: rows) {
                            withAnimation(.easeIn(duration: 0.15)) { open = false }
                            signalPath = true
                        }
                            .transition(.asymmetric(
                                insertion: .opacity.animation(.easeOut(duration: 0.18))
                                    .combined(with: .scale(scale: 0.82, anchor: .bottom).animation(.spring(ratio: 0.72, stiffness: 520)))
                                    .combined(with: .offset(y: 16).animation(.spring(ratio: 0.8, stiffness: 420))),
                                removal: .opacity.animation(.easeIn(duration: 0.14))
                                    .combined(with: .scale(scale: 0.9, anchor: .bottom).animation(.easeIn(duration: 0.16)))
                            ))
                    }
                }
                .fixedSize()
                .offset(y: -30)
                .allowsHitTesting(open)
            }
            .background {
                if open {
                    Color.black.opacity(0.001)
                        .frame(width: 4000, height: 4000)
                        .onTapGesture { withAnimation(.easeIn(duration: 0.15)) { open = false } }
                }
            }
            .zIndex(10)
            .onChange(of: player.currentTrack?.id) { _, _ in open = false }
            .sheet(isPresented: $signalPath) { SignalPathView() }
        }
    }

    private var label: String? {
        if let p = player.probe { return p.label }
        guard let s = player.stream else { return nil }
        if s.lossless { return s.format.uppercased() == "PCM" ? "PCM" : "FLAC" }
        return s.bitrate.map { "\(s.format.uppercased()) \($0)" } ?? "…"
    }

    private var rows: [(String, String)] {
        player.probe?.details(excluded: player.stream?.excluded ?? 0) ?? [(String(localized: "Source"), String(localized: "Auto")), (String(localized: "Format"), String(localized: "Checking…"))]
    }
}

private struct Popover: View {
    let rows: [(String, String)]
    var onSignalPath: () -> Void = {}
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                HStack {
                    Text(row.0).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Text(row.1).foregroundStyle(.white)
                }
                .mono(.bodySmall)
                .padding(.vertical, 3)
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : 10)
                .animation(.easeOut(duration: 0.2).delay(0.04 + Double(i) * 0.028), value: shown)
            }
            Button(action: onSignalPath) {
                HStack {
                    Text("Signal path")
                    Spacer()
                    Image(systemName: "chevron.forward").font(.system(size: 10, weight: .bold))
                }
                .mono(.labelMedium)
                .foregroundStyle(.white)
                .padding(.top, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.2).delay(0.04 + Double(rows.count) * 0.028), value: shown)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 230)
        .background(Color(hex: 0x1A1A1A, alpha: 0.94), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .themedShadow(color: .black.opacity(0.4), radius: 16, y: 6)
        .onAppear { shown = true }
    }
}
