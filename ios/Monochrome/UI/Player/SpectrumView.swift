import SwiftUI

/// Classic hi-fi style spectrum analyzer: 32 bars with falling peak markers.
struct SpectrumView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.accent) private var accent
    var barColor: Color = .white

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 45.0)) { _ in
            let analyzer = SpectrumAnalyzer.shared
            let _ = analyzer.step(live: player.isPlaying)
            let bars = analyzer.bars
            let peaks = analyzer.peaks
            let peakColor: Color = accent == Mono.defaultAccent ? .white : accent
            let color = barColor
            Canvas { ctx, size in
                let count = bars.count
                let gap: CGFloat = 3
                let w = (size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                for i in 0..<count {
                    let x = CGFloat(i) * (w + gap)
                    let h = max(2, CGFloat(bars[i]) * size.height)
                    let rect = CGRect(x: x, y: size.height - h, width: w, height: h)
                    ctx.fill(
                        Path(roundedRect: rect, cornerRadius: min(2, w / 2)),
                        with: .linearGradient(
                            Gradient(colors: [color.opacity(0.95), color.opacity(0.35)]),
                            startPoint: CGPoint(x: 0, y: size.height - h),
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                    let py = size.height - CGFloat(peaks[i]) * size.height
                    if peaks[i] > 0.02 {
                        ctx.fill(Path(CGRect(x: x, y: max(0, py - 2), width: w, height: 2)), with: .color(peakColor))
                    }
                }
            }
        }
        .onAppear { SpectrumTap.retain() }
        .onDisappear { SpectrumTap.release() }
        .accessibilityHidden(true)
    }
}
