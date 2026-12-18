import UIKit
import SwiftUI

extension EnvironmentValues {
    @Entry var glassChrome = false
}

extension View {
    @ViewBuilder func glassCircle(fallback: Color = .clear) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(.regular.interactive(), in: .circle)
        } else {
            background(fallback, in: Circle())
        }
    }

    @ViewBuilder func glassCapsule(fallback: Color) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(.regular, in: .capsule)
        } else {
            background(fallback, in: Capsule())
        }
    }

    @ViewBuilder func glassPanel(radius: CGFloat, fallback: Color) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            background(fallback, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    @ViewBuilder func sheetBackground() -> some View {
        if #available(iOS 26, *) { self } else { presentationBackground(Mono.raised) }
    }

    @ViewBuilder func sheetChrome() -> some View {
        if #available(iOS 26, *) { self } else { presentationBackground(Mono.raised).presentationCornerRadius(24) }
    }

    @ViewBuilder func sheetBarBackground() -> some View {
        if #available(iOS 26, *) { self } else { toolbarBackground(Mono.raised, for: .navigationBar) }
    }

    func stretchy() -> some View {
        visualEffect { content, proxy in
            let pull = max(proxy.frame(in: .scrollView).minY, 0)
            return content.scaleEffect(1 + pull / max(proxy.size.height, 1), anchor: .bottom)
        }
    }

    func pullGrow(rest: CGFloat) -> some View {
        visualEffect { content, proxy in
            let pull = max(proxy.frame(in: .scrollView).minY - rest, 0)
            return content.scaleEffect(1 + min(pull, 400) / 700, anchor: .bottom)
        }
    }
}

extension View {
    @ViewBuilder func glassField(radius: CGFloat? = nil, fallback: Color = Mono.elevated) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            if let radius { glassEffect(.regular.interactive(), in: .rect(cornerRadius: radius)) }
            else { glassEffect(.regular.interactive(), in: .capsule) }
        } else {
            if let radius { background(fallback, in: RoundedRectangle(cornerRadius: radius, style: .continuous)) }
            else { background(fallback, in: Capsule()) }
        }
    }

    @ViewBuilder func glassChip(selected: Bool, on: Color = Mono.text, off: Color = Mono.elevated) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(selected ? .regular.tint(on).interactive() : .regular.interactive(), in: .capsule)
        } else {
            background(selected ? on : off, in: Capsule())
        }
    }

    @ViewBuilder func glassCircleToggle(selected: Bool, off: Color = Mono.elevated) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(selected ? .regular.interactive() : .identity, in: .circle)
        } else {
            background(selected ? off : .clear, in: Circle())
        }
    }
}

extension View {
    func nativeNav(_ title: LocalizedStringKey, large: Bool = true) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(large ? .large : .inline)
            .toolbar(.visible, for: .navigationBar)
    }
}


extension View {
    /// Glass disc that lights up when the option is on.
    @ViewBuilder func glassToggle(_ on: Bool) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(on ? .regular.tint(.white.opacity(0.28)).interactive() : .regular.interactive(), in: .circle)
        } else {
            background(.white.opacity(on ? 0.22 : 0.08), in: Circle())
        }
    }

    /// Coloured "liquid glass" disc (play buttons on albums, playlists, artists).
    @ViewBuilder func glassTinted(_ color: Color) -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(.regular.tint(color.opacity(0.9)).interactive(), in: .circle)
        } else {
            background(color, in: Circle())
        }
    }

    /// White "liquid glass" disc for the main play button.
    @ViewBuilder func glassPlay() -> some View {
        if #available(iOS 26, *), ThemeLook.blur {
            glassEffect(.regular.tint(.white.opacity(0.92)).interactive(), in: .circle)
        } else {
            background(Color.white, in: Circle())
        }
    }
}

/// Light haptic feedback, shared across the app.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notify = UINotificationFeedbackGenerator()
    private static let select = UISelectionFeedbackGenerator()

    static var enabled: Bool { UserDefaults.standard.object(forKey: "haptics.enabled") as? Bool ?? true }

    static func tap() { if enabled { light.impactOccurred() } }
    static func tick() { if enabled { select.selectionChanged() } }
    static func soft(_ intensity: CGFloat = 0.7) { if enabled { soft.impactOccurred(intensity: intensity) } }
    static func thunk() { if enabled { rigid.impactOccurred(intensity: 0.9) } }
    static func success() { if enabled { notify.notificationOccurred(.success) } }
}
