import AppIntents

@MainActor
enum IntentBridge {
    /// Makes sure audio is configured when Siri or a widget wakes the app in the background.
    static func prepare() async {
        await AppModel.shared.start()
    }
}

struct MonochromeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayLikedIntent(),
            phrases: [
                "Play my liked songs on \(.applicationName)",
                "Metti i miei preferiti su \(.applicationName)",
                "Riproduci i preferiti con \(.applicationName)",
            ],
            shortTitle: "Liked songs",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: PlayPauseIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Play \(.applicationName)",
                "Metti in pausa \(.applicationName)",
                "Riprendi \(.applicationName)",
            ],
            shortTitle: "Play / Pause",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "Next song on \(.applicationName)",
                "Prossima canzone su \(.applicationName)",
            ],
            shortTitle: "Next song",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: PreviousTrackIntent(),
            phrases: [
                "Previous song on \(.applicationName)",
                "Canzone precedente su \(.applicationName)",
            ],
            shortTitle: "Previous song",
            systemImageName: "backward.fill"
        )
    }
}
