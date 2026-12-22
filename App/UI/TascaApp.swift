import AppIntents
import SwiftUI

@main struct TascaApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(Store.shared)
                .environment(Router.shared)
                .background(SceneReader())
                .preferredColorScheme(.dark)
        }
    }
}

/// Appena la finestra esiste ci mette sopra il blocco.
private struct SceneReader: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let s = window?.windowScene { Gate.shared.start(s) }
        }
    }
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ v: Probe, context: Context) {}
}

// MARK: Siri, Comandi rapidi, tasto Azione

struct DocEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Documento")
    static let defaultQuery = DocQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct DocQuery: EntityQuery {
    func entities(for ids: [UUID]) async throws -> [DocEntity] {
        Store.peek().filter { ids.contains($0.id) }.map { DocEntity(id: $0.id, name: $0.name) }
    }
    func suggestedEntities() async throws -> [DocEntity] {
        Store.peek().map { DocEntity(id: $0.id, name: $0.name) }
    }
}

struct ShowDocIntent: AppIntent {
    static let title: LocalizedStringResource = "Mostra documento"
    static let openAppWhenRun = true
    @Parameter(title: "Documento") var doc: DocEntity

    @MainActor func perform() async throws -> some IntentResult {
        Router.shared.open = doc.id
        return .result()
    }
}

struct TascaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ShowDocIntent(),
                    phrases: ["Mostra \(\.$doc) in \(.applicationName)", "Apri \(\.$doc) in \(.applicationName)"],
                    shortTitle: "Mostra documento", systemImageName: "person.text.rectangle")
    }
}
