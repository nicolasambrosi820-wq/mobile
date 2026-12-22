import LocalAuthentication
import SwiftUI

/// Il blocco vive in una finestra sopra a tutto, così copre anche fogli e foto a schermo intero.
@MainActor @Observable final class Gate {
    static let shared = Gate()
    static let key = "faceid"

    private(set) var locked = true
    private(set) var covered = true
    private(set) var message: String?

    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var shouldAsk = true

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.key) == nil || UserDefaults.standard.bool(forKey: Self.key) }

    func start(_ scene: UIWindowScene) {
        guard window == nil else { return }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        let host = UIHostingController(rootView: LockView().preferredColorScheme(.dark))
        host.view.backgroundColor = .clear
        w.rootViewController = host
        w.isHidden = false
        window = w

        let nc = NotificationCenter.default
        for (name, act) in [(UIScene.willDeactivateNotification, #selector(Bridge.resign)),
                            (UIScene.didEnterBackgroundNotification, #selector(Bridge.background)),
                            (UIScene.didActivateNotification, #selector(Bridge.active))] {
            nc.addObserver(Bridge.shared, selector: act, name: name, object: scene)
        }
        if scene.activationState == .foregroundActive { active() }
    }

    func resign() { if !asking, !Demo.on { cover() } }

    func background() {
        guard !Demo.on else { return }
        cover()
        if enabled { locked = true }
        shouldAsk = true
    }

    func active() {
        if Demo.on { if Demo.shot != "lock" { open() }; return }
        if !locked || !enabled { open(); return }
        if shouldAsk { shouldAsk = false; ask() }
    }

    func ask() {
        guard !asking else { return }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            // Telefono senza codice: non c'è nulla con cui bloccare.
            open(); return
        }
        asking = true
        message = nil
        Task {
            let ok = (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Apri i tuoi documenti")) ?? false
            asking = false
            if ok { open() } else { message = "Tocca per riprovare" }
        }
    }

    private func cover() {
        window?.layer.removeAllAnimations()
        window?.isHidden = false
        window?.alpha = 1
        covered = true
    }

    private func open() {
        locked = false
        Store.shared.load()
        Store.shared.warm()
        Task { await Store.shared.upgrade() }
        Task { await Demo.selfTest() }
        covered = false
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) { self.window?.alpha = 0 } completion: { _ in
            if !self.covered { self.window?.isHidden = true }
        }
    }

    private final class Bridge: NSObject {
        static let shared = Bridge()
        @objc func resign() { MainActor.assumeIsolated { Gate.shared.resign() } }
        @objc func background() { MainActor.assumeIsolated { Gate.shared.background() } }
        @objc func active() { MainActor.assumeIsolated { Gate.shared.active() } }
    }
}

struct LockView: View {
    private var gate: Gate { .shared }
    var body: some View {
        ZStack {
            Backdrop()
            Color.clear.ignoresSafeArea()
            GeometryReader { g in
                PocketMark().frame(width: 96, height: 96).position(x: g.size.width / 2, y: g.size.height / 2)
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .bottom) {
            if let m = gate.message {
                Button { gate.ask() } label: {
                    Label(m, systemImage: "faceid").font(.headline).padding(.horizontal, 24).frame(height: 56)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.bottom, 24)
                .transition(.opacity)
            }
        }
        .animation(.smooth, value: gate.message)
        .contentShape(.rect)
        .onTapGesture { if gate.message != nil { gate.ask() } }
    }
}
