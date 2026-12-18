import SwiftUI

/// Checks the GitHub source for a newer build and offers a one-tap update.
@MainActor @Observable
final class UpdateChecker {
    static let shared = UpdateChecker()
    static let sourceURL = "https://github.com/nicolasambrosi820-wq/mobile/releases/download/ipad-source/source.json"

    struct Available: Equatable {
        let version: String
        let build: Int
        let ipaURL: URL
    }

    private(set) var available: Available?
    private var checked: Date?

    var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    func check(force: Bool = false) async {
        if !force, let c = checked, Date.now.timeIntervalSince(c) < 1800 { return }
        checked = .now
        guard let url = URL(string: Self.sourceURL),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = root["apps"] as? [[String: Any]],
              let app = apps.first(where: { ($0["bundleIdentifier"] as? String) == Bundle.main.bundleIdentifier }) ?? apps.first,
              let v = (app["versions"] as? [[String: Any]])?.first,
              let version = v["version"] as? String,
              let link = (v["downloadURL"] as? String).flatMap(URL.init(string:)) else { return }
        let build = Int(v["buildVersion"] as? String ?? "") ?? 0
        let dismissed = UserDefaults.standard.integer(forKey: "update.dismissedBuild")
        if build > currentBuild && build != dismissed {
            withAnimation(.spring(ratio: 0.85, stiffness: 260)) { available = Available(version: version, build: build, ipaURL: link) }
        } else {
            available = nil
        }
    }

    func dismiss() {
        if let a = available { UserDefaults.standard.set(a.build, forKey: "update.dismissedBuild") }
        withAnimation(.easeOut(duration: 0.2)) { available = nil }
    }
}

/// Small glass banner shown at the top when an update is ready.
struct UpdateBanner: View {
    @State private var updates = UpdateChecker.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let a = updates.available {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.app.fill").font(.system(size: 26)).foregroundStyle(Mono.text)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Update available").mono(.titleSmall).foregroundStyle(Mono.text)
                    Text(String(localized: "Version \(a.version)")).mono(.bodySmall).foregroundStyle(Mono.muted)
                }
                Spacer(minLength: 4)
                Menu {
                    Button {
                        let src = UpdateChecker.sourceURL
                        if let u = URL(string: "feather://source/" + src) { openURL(u) }
                    } label: { Label("Update in Feather", systemImage: "arrow.triangle.2.circlepath") }
                    Button { openURL(a.ipaURL) } label: { Label("Download the .ipa", systemImage: "arrow.down.circle") }
                    ShareLink(item: a.ipaURL) { Label("Open with…", systemImage: "square.and.arrow.up") }
                } label: {
                    Text("Update").mono(.titleSmall).foregroundStyle(Mono.onText)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(Capsule().fill(Mono.text))
                }
                IconButton(icon: "xmark", size: 13, color: Mono.muted, frame: 32) { updates.dismiss() }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 10)
            .glassPanel(radius: 22, fallback: Mono.raised)
            .padding(.horizontal, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
