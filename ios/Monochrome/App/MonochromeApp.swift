import SwiftUI

@main
struct MonochromeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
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
                .task {
                    CustomThemeStore.shared.loader = (model.data as? CoreData)?.core.themeFonts()
                    await model.start()
                }
                .onOpenURL { url in
                    if url.scheme == "monochrome", url.host == "player" {
                        if model.player.active { model.router.playerExpanded = true }
                        return
                    }
                    if url.scheme != AccountStore.callbackScheme || !model.account.handleCallback(url) {
                        _ = model.router.openLink(url.absoluteString)
                    }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { a in
                    if let url = a.webpageURL { _ = model.router.openLink(url.absoluteString) }
                }
                .onChange(of: phase) { _, p in if p == .active { model.account.refreshIfStale(); model.devices.reconnect(); Task { await UpdateChecker.shared.check() } } }
        }
        .commands { KeyboardCommands(model: model) }
    }
}

/// Hardware keyboard shortcuts (iPad with Magic Keyboard / trackpad). Hold ⌘ to see the list.
private struct KeyboardCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Playback") {
            Button("Play / Pause") { model.player.toggle() }
                .keyboardShortcut(.space, modifiers: [])
            Button("Next") { model.player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("Previous") { model.player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Divider()
            Button("Like current song") {
                if let t = model.player.currentTrack { model.library.toggleLike(t) }
            }
            .keyboardShortcut("l", modifiers: .command)
            Button("Shuffle") { model.player.toggleShuffle() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Repeat") { model.player.cycleRepeat() }
                .keyboardShortcut("r", modifiers: [.command, .option])
            Divider()
            Button("Show player") {
                if model.router.playerExpanded { model.router.dismissPlayerToken += 1 }
                else if model.player.active { model.router.playerExpanded = true }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Close player") { if model.router.playerExpanded { model.router.dismissPlayerToken += 1 } }
                .keyboardShortcut(.escape, modifiers: [])
        }
        CommandMenu("Go") {
            Button("Home") { model.router.tab = .home }
                .keyboardShortcut("1", modifiers: .command)
            Button("Search") {
                model.router.tab = .search
                model.router.searchFocusToken += 1
            }
            .keyboardShortcut("f", modifiers: .command)
            Button("Library") { model.router.tab = .library }
                .keyboardShortcut("2", modifiers: .command)
            Button("Back") { model.router.back() }
                .keyboardShortcut("[", modifiers: .command)
        }
    }
}
