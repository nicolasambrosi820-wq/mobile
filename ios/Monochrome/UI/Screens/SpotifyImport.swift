import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// "Import from Spotify": runs Exportify inside the app, catches the exported file and imports everything.
struct SpotifyImportButton: View {
    @State private var open = false

    var body: some View {
        PillButton(title: String(localized: "Import from Spotify"), icon: "arrow.down.circle") { open = true }
            .sheet(isPresented: $open) { SpotifyImportSheet() }
    }
}

@MainActor @Observable
private final class SpotifyImportState {
    enum Phase { case web, importing, done }
    var phase: Phase = .web
    var playlistIndex = 0
    var playlistCount = 0
    var playlistName = ""
    var current = 0
    var total = 0
    var importedLiked = 0
    var importedPlaylists = 0
    var importedSongs = 0
    var missing = 0
    var error: String?
}

struct SpotifyImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var state = SpotifyImportState()
    @State private var task: Task<Void, Never>?
    @State private var picking = false
    @State private var showWeb = false

    var body: some View {
        NavigationStack {
            Group {
                switch state.phase {
                case .web: webPhase
                case .importing: importingPhase
                case .done: donePhase
                }
            }
            .background(Mono.black)
            .navigationTitle(String(localized: "Import from Spotify"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if state.phase != .done {
                        Button("Cancel") { task?.cancel(); dismiss() }.foregroundStyle(Mono.muted)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if state.phase == .done {
                        Button("Done") { dismiss(); router.tab = .library }.fontWeight(.semibold)
                    }
                }
            }
        }
        .interactiveDismissDisabled(state.phase == .importing)
        .sheet(isPresented: $picking) {
            DocumentPicker { urls in
                picking = false
                loadFiles(urls)
            }
            .ignoresSafeArea()
        }
        .onDisappear { task?.cancel() }
    }

    @ViewBuilder private var webPhase: some View {
        if showWeb { exportifyPhase } else { choosePhase }
    }

    private var choosePhase: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "arrow.down.doc.fill").font(.system(size: 46)).foregroundStyle(Mono.text)
            Text("Bring your Spotify music").mono(.headlineSmall).foregroundStyle(Mono.text)
            Text("Pick the file exported from Spotify (CSV, or the ZIP with all your playlists). Liked songs and every playlist are imported in one go.")
                .mono(.bodyMedium).foregroundStyle(Mono.muted).multilineTextAlignment(.center).padding(.horizontal, 24)
            if let e = state.error {
                Text(e).mono(.bodySmall).foregroundStyle(Mono.error).multilineTextAlignment(.center).padding(.horizontal, 24)
            }
            Button { picking = true } label: {
                Label("Choose file", systemImage: "folder")
                    .mono(.titleMedium)
                    .foregroundStyle(Mono.onText)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Mono.text))
            }
            .buttonStyle(PressStyle())
            .padding(.horizontal, 24)
            .padding(.top, 8)
            Button { withAnimation { showWeb = true } } label: {
                Text("Don't have the file? Export it here").mono(.titleSmall).foregroundStyle(Mono.muted).underline()
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            Spacer()
        }
    }

    private var exportifyPhase: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "1.circle.fill")
                Text("Log in to Spotify, then tap **Export All** (or Export next to a single playlist). The import starts by itself.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .mono(.bodySmall)
            .foregroundStyle(Mono.text)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Mono.raised)
            if let e = state.error {
                Text(e).mono(.bodySmall).foregroundStyle(Mono.error).padding(8)
            }
            ExportifyWebView { name, data in handleDownload(name: name, data: data) }
        }
    }

    private var importingPhase: some View {
        VStack(spacing: 18) {
            Spacer()
            ProgressView(value: Double(state.playlistIndex) + (state.total > 0 ? Double(state.current) / Double(state.total) : 0),
                         total: Double(max(state.playlistCount, 1)))
                .tint(Mono.text)
                .padding(.horizontal, 40)
            Text(state.playlistCount > 1
                 ? String(localized: "Playlist \(state.playlistIndex + 1) of \(state.playlistCount)")
                 : String(localized: "Importing"))
                .mono(.labelLarge).foregroundStyle(Mono.muted)
            Text(state.playlistName).mono(.headlineSmall).foregroundStyle(Mono.text).multilineTextAlignment(.center).lineLimit(2)
            Text(String(localized: "\(state.current) of \(state.total) songs"))
                .mono(.bodyMedium).foregroundStyle(Mono.muted)
            Spacer()
            Text("You can keep the app open while it finishes.").mono(.bodySmall).foregroundStyle(Mono.faint).padding(.bottom, 24)
        }
        .padding(20)
    }

    private var donePhase: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
            Text("Import complete").mono(.headlineMedium).foregroundStyle(Mono.text)
            VStack(spacing: 6) {
                if state.importedLiked > 0 {
                    Text(String(localized: "\(state.importedLiked) liked songs")).mono(.bodyLarge).foregroundStyle(Mono.text)
                }
                Text(String(localized: "\(state.importedPlaylists) playlists · \(state.importedSongs) songs")).mono(.bodyLarge).foregroundStyle(Mono.text)
                if state.missing > 0 {
                    Text(String(localized: "\(state.missing) songs weren't found")).mono(.bodyMedium).foregroundStyle(Mono.muted)
                }
            }
            Spacer()
        }
        .padding(20)
    }

    private func loadFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var items: [(String, Data)] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: url) { items.append((url.lastPathComponent, d)) }
        }
        handleFiles(items)
    }

    private func handleDownload(name: String, data: Data) { handleFiles([(name, data)]) }

    private func handleFiles(_ items: [(String, Data)]) {
        state.error = nil
        var files: [(String, String)] = []
        for (name, data) in items {
            if ZipReader.isZip(data) {
                for e in ZipReader.entries(data) where e.name.lowercased().hasSuffix(".csv") {
                    files.append((e.name, String(data: e.data, encoding: .utf8) ?? String(decoding: e.data, as: UTF8.self)))
                }
            } else {
                files.append((name, String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)))
            }
        }
        var parsed: [(name: String, liked: Bool, playlist: ParsedPlaylist)] = []
        for (file, text) in files {
            guard let p = try? PlaylistIO.parse(.csv, text: text), !p.entries.isEmpty else { continue }
            let base = ((file as NSString).lastPathComponent as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
            let title = p.name.isEmpty ? base : p.name
            let liked = base.lowercased().contains("liked") || title.lowercased() == "liked songs"
            parsed.append((title, liked, p))
        }
        guard !parsed.isEmpty, let io = model.data.playlistIO else {
            state.error = String(localized: "Couldn't read this file. Use the CSV or ZIP exported from Spotify.")
            return
        }
        parsed.sort { $0.liked && !$1.liked }
        state.phase = .importing
        state.playlistCount = parsed.count
        let st = state
        task = Task {
            for (i, item) in parsed.enumerated() {
                guard !Task.isCancelled else { return }
                st.playlistIndex = i
                st.playlistName = item.liked ? String(localized: "Liked songs") : item.name
                st.current = 0
                st.total = item.playlist.entries.count
                do {
                    let r = try await io.importTracks(item.playlist, strictAlbum: false) { current, total, _, _ in
                        Task { @MainActor in
                            st.current = current
                            st.total = total
                        }
                    }
                    guard !Task.isCancelled else { return }
                    st.missing += r.missing.count
                    if item.liked {
                        st.importedLiked += library.likeAll(r.tracks)
                    } else if !r.tracks.isEmpty {
                        _ = library.createPlaylist(name: String(item.name.prefix(100)), tracks: r.tracks, description: String(item.playlist.description.prefix(500)), cover: item.playlist.cover)
                        st.importedPlaylists += 1
                        st.importedSongs += r.tracks.count
                    }
                } catch {
                    continue
                }
            }
            withAnimation(.spring(ratio: 0.9, stiffness: 300)) { st.phase = .done }
        }
    }
}

/// WKWebView showing Exportify that hands back any file it downloads.
private struct ExportifyWebView: UIViewRepresentable {
    let onFile: @MainActor (String, Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFile: onFile) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .black
        if let url = URL(string: "https://exportify.app/") { web.load(URLRequest(url: url)) }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        let onFile: @MainActor (String, Data) -> Void
        private var files: [ObjectIdentifier: (URL, String)] = [:]

        init(onFile: @escaping @MainActor (String, Data) -> Void) { self.onFile = onFile }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            navigationAction.shouldPerformDownload ? .download : .allow
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            navigationResponse.canShowMIMEType ? .allow : .download
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        /// Exportify sometimes opens links in a new window: load them in place.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "-" + suggestedFilename)
            files[ObjectIdentifier(download)] = (url, suggestedFilename)
            return url
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let (url, name) = files.removeValue(forKey: ObjectIdentifier(download)), let data = try? Data(contentsOf: url) else { return }
            try? FileManager.default.removeItem(at: url)
            onFile(name, data)
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            files.removeValue(forKey: ObjectIdentifier(download))
        }
    }
}


/// UIKit document picker: copies the chosen files into the app, so "Open" always returns them.
private struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: @MainActor ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [.commaSeparatedText, .zip, .plainText, .text]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: @MainActor ([URL]) -> Void
        init(onPick: @escaping @MainActor ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}


/// One "Import" button for both Spotify and playlist files.
struct ImportMenuButton: View {
    @State private var spotify = false
    @State private var playlistFile = false

    var body: some View {
        Menu {
            Button { spotify = true } label: { Label("From Spotify", systemImage: "music.note.list") }
            Button { playlistFile = true } label: { Label("Playlist file (CSV, M3U…)", systemImage: "doc") }
        } label: {
            Label("Import", systemImage: "square.and.arrow.down")
                .mono(.labelLarge)
                .foregroundStyle(Mono.text)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Mono.raised, in: Capsule())
        }
        .sheet(isPresented: $spotify) { SpotifyImportSheet() }
        .sheet(isPresented: $playlistFile) { PlaylistImportSheet() }
    }
}
