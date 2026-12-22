import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

/// Cartella di passaggio per i file da condividere, svuotata ogni volta.
enum Outbox {
    static func write(_ files: [(String, Data)]) throws -> [URL] {
        let dir = URL.temporaryDirectory.appending(path: "Outbox")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return try files.map { name, data in
            let u = dir.appending(path: name.replacingOccurrences(of: "/", with: "-"))
            try data.write(to: u, options: .completeFileProtection)
            return u
        }
    }
    static func clear() { try? FileManager.default.removeItem(at: URL.temporaryDirectory.appending(path: "Outbox")) }
}

struct Outgoing: Identifiable { let id = UUID(); let urls: [URL] }

struct ActivityView: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let v = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        v.completionWithItemsHandler = { _, _, _, _ in Outbox.clear() }
        return v
    }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

struct ShareSheet: View {
    let doc: Doc
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var note = ""
    @State private var out: Outgoing?
    @State private var failed = false

    private var images: [UIImage] { doc.pages.compactMap(store.image) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(uiImage: Photocopy.preview(images, note: note))
                    .resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
                    .frame(maxHeight: .infinity)
                TextField("Scritta sulla copia, es. Solo per affitto", text: $note)
                    .padding(.horizontal, 20).frame(height: 52)
                    .background(.fill.tertiary, in: .capsule)
                HStack(spacing: 12) {
                    action("Foto") { export(pdf: false) }
                    action("PDF") { export(pdf: true) }
                }
            }
            .padding(20)
            .navigationTitle("Condividi").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { dismiss() } } }
        }
        .sheet(item: $out, onDismiss: Outbox.clear) { ActivityView(urls: $0.urls).presentationDetents([.medium, .large]) }
        .alert("Non sono riuscito a preparare il file.", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func action(_ t: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(t).font(.headline).frame(maxWidth: .infinity).frame(height: 52).contentShape(.capsule) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func export(pdf: Bool) {
        do {
            if pdf { out = Outgoing(urls: try Outbox.write([("\(doc.name).pdf", Photocopy.pdf(images, note: note))])) }
            else {
                let files = images.enumerated().map { i, img -> (String, Data) in
                    let stamped = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 1000 * img.size.height / img.size.width)).image { _ in
                        Photocopy.draw([(img, CGRect(x: 0, y: 0, width: 1000, height: 1000 * img.size.height / img.size.width))], note: note)
                    }
                    return ("\(doc.name) \(doc.sideName(i)).jpg", (note.isEmpty ? img : stamped).jpegData(compressionQuality: 0.9) ?? Data())
                }
                out = Outgoing(urls: try Outbox.write(files))
            }
        } catch { failed = true }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @AppStorage(Gate.key) private var faceID = true
    @AppStorage(Reminders.key) private var reminders = true
    @State private var asking: Mode?
    @State private var password = ""
    @State private var picked: Data?
    @State private var importing = false
    @State private var out: Outgoing?
    @State private var message: String?
    @State private var busy = false

    private enum Mode { case export, restore }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Blocco con Face ID", isOn: Binding(get: { faceID }, set: setLock))
                    Toggle("Avvisa prima delle scadenze", isOn: $reminders)
                        .onChange(of: reminders) { Reminders.refresh(store.docs) }
                }
                Section {
                    Button("Salva un backup") { password = ""; asking = .export }.disabled(store.docs.isEmpty || busy)
                    Button("Ripristina un backup") { importing = true }.disabled(busy)
                } footer: {
                    Text("I documenti stanno solo su questo dispositivo. Se cancelli l'app si cancellano anche loro: tieni un backup. È protetto da una password che nessuno può recuperare.").foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .navigationTitle("Impostazioni").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .alert(asking == .restore ? "Password del backup" : "Scegli una password", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            SecureField("Password", text: $password)
            Button("Annulla", role: .cancel) {}
            Button("Continua") { [mode = asking] in mode == .restore ? restore() : export() }
        } message: {
            Text(asking == .restore ? "Quella che avevi scelto quando l'hai salvato." : "Almeno 8 caratteri. Segnala da qualche parte: senza, il backup non si apre.")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK", role: .cancel) {} }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: u) else { message = "Non riesco ad aprire questo file."; return }
            picked = d
            password = ""
            Task { try? await Task.sleep(for: .milliseconds(400)); asking = .restore }
        }
        .sheet(item: $out, onDismiss: Outbox.clear) { ActivityView(urls: $0.urls).presentationDetents([.medium, .large]) }
    }

    private func setLock(_ on: Bool) {
        if on { faceID = true; return }
        Task {
            let ctx = LAContext()
            if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Togli il blocco")) == true { faceID = false }
        }
    }

    private func export() {
        let pw = password
        guard pw.count >= 8 else { message = "La password deve avere almeno 8 caratteri."; return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let content = try store.backupContent()
                let data = try await Task.detached { try Backup.seal(content, password: pw) }.value
                let day = Date.now.formatted(.iso8601.year().month().day())
                out = Outgoing(urls: try Outbox.write([("Tasca \(day).tasca", data)]))
            } catch { message = "Non sono riuscito a creare il backup." }
        }
    }

    private func restore() {
        guard let d = picked else { return }
        let pw = password
        busy = true
        Task {
            defer { busy = false }
            do {
                let content = try await Task.detached { try Backup.open(d, password: pw) }.value
                let n = try store.restore(content)
                message = n == 0 ? "Avevi già tutti i documenti di questo backup." : n == 1 ? "Ripristinato un documento." : "Ripristinati \(n) documenti."
            } catch { message = (error as? LocalizedError)?.errorDescription ?? "Non sono riuscito a ripristinare." }
        }
    }
}
