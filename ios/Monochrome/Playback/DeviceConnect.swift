import Foundation
import MonochromeCore
import Observation
import UIKit

@MainActor
@Observable
final class DeviceConnect {
    private(set) var status = ConnectStatus(connected: false, devices: [], active: nil, activeName: nil, remote: nil, remoteAtMs: 0)
    private(set) var enabled: Bool
    private(set) var name: String
    let deviceId: String
    let kind: String

    @ObservationIgnored private let connect: Connect?
    @ObservationIgnored private let player: PlayerEngine
    @ObservationIgnored private let router: Router
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var heartbeat: Task<Void, Never>?

    private static let idKey = "connect_device_id"
    private static let nameKey = "connect_device_name"
    private static let enabledKey = "connect_enabled"

    init(data: MonoData, player: PlayerEngine, router: Router) {
        let d = UserDefaults.standard
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        kind = pad ? "tablet" : "phone"
        if let id = d.string(forKey: Self.idKey) {
            deviceId = id
        } else {
            deviceId = "ios_" + UUID().uuidString.lowercased()
            d.set(deviceId, forKey: Self.idKey)
        }
        name = d.string(forKey: Self.nameKey) ?? (pad ? "iPad" : "iPhone")
        enabled = d.object(forKey: Self.enabledKey) as? Bool ?? true
        connect = (data as? CoreData)?.core.connect()
        self.player = player
        self.router = router
        connect?.setListener(listener: ConnectBridge(self))
        player.connectEvent = { [weak self] in self?.local(claim: $0) }
        player.connectRoute = { [weak self] in self?.route($0) ?? false }
        player.connectPlay = { [weak self] in self?.routePlay($0, $1, $2) ?? false }
        if enabled { start() }
    }

    var remote: ConnectPlayback? { enabled ? status.remote : nil }
    var remoteTrack: Track? { remote?.track.map(Track.init) }
    var available: Bool { connect != nil }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on {
            start()
        } else {
            connect?.stop()
            heartbeat?.cancel()
            heartbeat = nil
        }
    }

    func setName(_ value: String) {
        let n = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        guard !n.isEmpty, n != name else { return }
        name = n
        UserDefaults.standard.set(n, forKey: Self.nameKey)
        connect?.rename(name: n)
    }

    func reconnect() {
        if enabled { connect?.reconnect() }
    }

    func transfer(to id: String) {
        connect?.transfer(to: id, current: player.active ? snapshot() : nil)
    }

    func playHere() { transfer(to: deviceId) }

    func remotePosition(_ r: ConnectPlayback, at date: Date = .now) -> Double {
        let elapsed = r.playing ? max(0, date.timeIntervalSince1970 * 1000 - Double(status.remoteAtMs)) / 1000 : 0
        return min(r.position + elapsed, max(r.duration, 0))
    }

    private func start() {
        connect?.start(deviceId: deviceId, name: name, kind: kind)
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, !Task.isCancelled else { return }
                if self.player.playWhenReady, !self.applying { self.connect?.report(playback: self.snapshot(), claim: false) }
            }
        }
    }

    private func snapshot() -> ConnectPlayback {
        let tracks = player.items.map(\.track)
        let i = player.index
        let rep: Int32 = switch player.repeatMode {
        case .off: 0
        case .all: 1
        case .one: 2
        }
        return ConnectPlayback(
            track: tracks.indices.contains(i) ? MonochromeCore.Track(tracks[i]) : nil,
            queue: tracks.map(MonochromeCore.Track.init),
            index: UInt32(max(0, i)),
            position: player.positionMs() / 1000,
            duration: Double(player.durationMs) / 1000,
            playing: player.playWhenReady,
            volume: player.connectVolume,
            shuffle: player.shuffle,
            repeat: rep
        )
    }

    private func local(claim: Bool) {
        guard enabled, !applying, let c = connect, player.active else { return }
        c.report(playback: snapshot(), claim: claim && !c.isActive())
    }

    private func route(_ action: String) -> Bool {
        guard enabled, !applying, status.remote != nil, let c = connect else { return false }
        c.command(action: action, value: nil)
        return true
    }

    /// Hands a newly picked queue to the device that is playing (e.g. the iPad on the TV),
    /// so choosing a song on the phone doesn't pull the audio back to the phone.
    private func routePlay(_ tracks: [Track], _ start: Int, _ shuffle: Bool) -> Bool {
        guard enabled, !applying, let r = status.remote, let target = status.active, target != deviceId, let c = connect, !tracks.isEmpty else { return false }
        var list = tracks
        var i = min(max(0, start), list.count - 1)
        if shuffle {
            let first = list.remove(at: Int.random(in: list.indices))
            list = [first] + list.shuffled()
            i = 0
        }
        let p = ConnectPlayback(
            track: MonochromeCore.Track(list[i]),
            queue: list.map(MonochromeCore.Track.init),
            index: UInt32(i),
            position: 0,
            duration: Double(list[i].durationMs) / 1000,
            playing: true,
            volume: r.volume,
            shuffle: shuffle,
            repeat: r.repeat
        )
        c.report(playback: p, claim: true)
        c.transfer(to: target, current: nil)
        return true
    }

    private func quietly(_ body: () -> Void) {
        applying = true
        body()
        applying = false
    }

    private func load(_ p: ConnectPlayback, play: Bool) {
        var tracks = p.queue.map(Track.init)
        var index = Int(p.index)
        if tracks.isEmpty, let t = p.track { tracks = [Track(t)]; index = 0 }
        guard !tracks.isEmpty else { return }
        let mode: RepeatMode = switch p.repeat {
        case 1: .all
        case 2: .one
        default: .off
        }
        player.load(tracks, at: index, ms: p.position * 1000, play: play, shuffle: p.shuffle, repeat: mode)
    }

    fileprivate func onStatus(_ s: ConnectStatus) {
        status = s
    }

    fileprivate func onTakeover(_ p: ConnectPlayback, play: Bool) {
        guard enabled else { return }
        quietly {
            player.connectVolume = min(max(p.volume, 0), 1)
            if p.track?.id == player.currentTrack?.id, player.active {
                player.seek(to: p.position * 1000)
                if play { player.resume() } else { player.pause() }
            } else {
                load(p, play: play)
            }
        }
        connect?.report(playback: snapshot(), claim: false)
    }

    fileprivate func onRelease(_ by: String?) {
        guard enabled else { return }
        quietly { player.pause() }
        if let by { router.showToast(String(localized: "Playing on \(by)")) }
    }

    fileprivate func onCommand(_ action: String, _ value: Double?) {
        guard enabled else { return }
        quietly {
            switch action {
            case "play": player.resume()
            case "pause": player.pause()
            case "toggle": player.toggle()
            case "next": player.next()
            case "previous": player.previous()
            case "seek": if let v = value { player.seek(to: v * 1000) }
            case "volume": if let v = value { player.connectVolume = min(max(v, 0), 1) }
            default: break
            }
        }
        connect?.report(playback: snapshot(), claim: false)
    }
}

private final class ConnectBridge: ConnectListener, @unchecked Sendable {
    private weak var owner: DeviceConnect?

    init(_ owner: DeviceConnect) { self.owner = owner }

    func onStatus(status: ConnectStatus) {
        Task { @MainActor [weak owner] in owner?.onStatus(status) }
    }

    func onTakeover(playback: ConnectPlayback, play: Bool) {
        Task { @MainActor [weak owner] in owner?.onTakeover(playback, play: play) }
    }

    func onRelease(byName: String?) {
        Task { @MainActor [weak owner] in owner?.onRelease(byName) }
    }

    func onCommand(action: String, value: Double?) {
        Task { @MainActor [weak owner] in owner?.onCommand(action, value) }
    }
}
