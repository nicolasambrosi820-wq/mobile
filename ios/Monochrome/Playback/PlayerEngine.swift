import AVFoundation
import MediaPlayer
import Observation
import QuartzCore
import UIKit

enum QueueSource: String, Sendable { case context, queue, auto }
enum RepeatMode: Sendable { case off, all, one }

struct QueueItem: Identifiable, Equatable, Sendable {
    let id = UUID()
    var track: Track
    var source: QueueSource
    var from: String?
    var seq: Int
}

@MainActor
@Observable
final class PlayerEngine {
    private(set) var items: [QueueItem] = []
    private(set) var index = 0
    private(set) var playWhenReady = false
    private(set) var isPlaying = false
    private(set) var buffering = false {
        didSet { if buffering != oldValue { scheduleSpinner() } }
    }
    /// True only when loading has lasted a while, so the spinner doesn't flash on every short buffer.
    private(set) var slowLoading = false
    @ObservationIgnored private var spinnerTask: Task<Void, Never>?

    private func scheduleSpinner() {
        spinnerTask?.cancel()
        guard buffering else { slowLoading = false; return }
        spinnerTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled, self.buffering, self.playWhenReady else { return }
            self.slowLoading = true
        }
    }
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off
    private(set) var durationMs: Int64 = 0
    private(set) var bufferedMs: Int64 = 0
    private(set) var error: String?
    private(set) var radio: RadioState?
    private(set) var radioLoading = false
    private(set) var stream: StreamInfo?
    private(set) var probe: AudioProbe?
    private(set) var ended = false
    private var anchorMs: Double = 0
    private var anchorTime: CFTimeInterval = CACurrentMediaTime()
    private var anchorRate: Double = 0

    @ObservationIgnored private let data: MonoData
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let downloads: DownloadStore
    @ObservationIgnored private var player = AVQueuePlayer()
    @ObservationIgnored private var loaded: [UUID: AVPlayerItem] = [:]
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservations: [UUID: [NSKeyValueObservation]] = [:]
    @ObservationIgnored private var loaders: [UUID: CoreAssetLoader] = [:]
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    @ObservationIgnored private var preloadTask: Task<Void, Never>?
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private var autoFailedFor: String?
    @ObservationIgnored private var streams: [String: StreamInfo] = [:]
    /// Assets opened ahead of time (keyed by stream URL) so a song starts without waiting.
    @ObservationIgnored private var warmAssets: [URL: AVURLAsset] = [:]
    @ObservationIgnored private var warmTask: Task<Void, Never>?
    @ObservationIgnored private var losslessClock: Timer?
    @ObservationIgnored private var itemStreams: [UUID: StreamInfo] = [:]
    @ObservationIgnored private var retries: [String: Int] = [:]
    @ObservationIgnored private var reported: Set<String> = []
    @ObservationIgnored private var nextSeq = 1_000_000
    @ObservationIgnored private var nowPlayingArtworkURL: String?
    @ObservationIgnored private var nowPlayingArtwork: MPMediaItemArtwork?
    @ObservationIgnored private var pendingArtworkURL: String?
    @ObservationIgnored private var artworkHoldUntil: Date?
    @ObservationIgnored var connectEvent: ((Bool) -> Void)?
    @ObservationIgnored var connectRoute: ((String) -> Bool)?
    @ObservationIgnored var connectVolume: Double = 1 { didSet { applyVolume() } }
    let audio = PlaybackAudio()

    init(data: MonoData, library: LibraryStore, downloads: DownloadStore) {
        self.data = data
        self.library = library
        self.downloads = downloads
        player.automaticallyWaitsToMinimizeStalling = true
        player.actionAtItemEnd = .advance
        observe()
        setupAudio()
        RemoteCommands.install(self)
    }

    var current: QueueItem? { items.indices.contains(index) ? items[index] : nil }
    var currentTrack: Track? { current?.track }
    var active: Bool { current != nil }
    var currentFrom: String? { current?.from }
    var currentSource: QueueSource { current?.source ?? .context }
    var hasNext: Bool { nextIndex != nil }
    var hasPrevious: Bool { previousIndex != nil }
    var upcoming: [(offset: Int, item: QueueItem)] {
        items.indices.contains(index + 1) ? (index + 1..<items.count).map { ($0, items[$0]) } : []
    }

    private var nextIndex: Int? {
        unblocked(from: index, step: 1, wrap: repeatMode == .all)
    }

    private var previousIndex: Int? {
        unblocked(from: index, step: -1, wrap: repeatMode == .all && items.count > 1)
    }

    var previousTrack: Track? { previousIndex.map { items[$0].track } }
    var nextTrack: Track? { nextIndex.map { items[$0].track } }

    func positionMs(at time: CFTimeInterval = CACurrentMediaTime()) -> Double {
        let p = anchorMs + (time - anchorTime) * 1000 * anchorRate
        return min(max(0, p), Double(max(durationMs, 1)))
    }

    private func setAnchor(_ ms: Double, rate: Double) {
        anchorMs = ms
        anchorTime = CACurrentMediaTime()
        anchorRate = rate
    }

    private func seq() -> Int {
        nextSeq += 1
        return nextSeq
    }

    func startRadio(_ seeds: [Track], name: String) {
        let playable = seeds.filter(downloads.canPlay)
        guard !playable.isEmpty else { return }
        play(Array(playable.prefix(5)), from: name, radio: RadioState(name: name, seeds: playable))
    }

    func play(_ tracks: [Track], start: Int = 0, shuffle: Bool = false, from: String? = nil, radio: RadioState? = nil) {
        let playable = tracks.filter(downloads.canPlay)
        guard !playable.isEmpty else { return }
        let startId = tracks.indices.contains(start) ? tracks[start].id : nil
        let queued = upcoming.map(\.item).filter { $0.source == .queue }
        var list = playable.enumerated().map { QueueItem(track: $0.element, source: .context, from: from, seq: $0.offset) }
        var startIndex = max(0, list.firstIndex { $0.track.id == startId } ?? 0)
        if shuffle {
            startIndex = Int.random(in: list.indices)
            let first = list.remove(at: startIndex)
            list = [first] + list.shuffled()
            startIndex = 0
        }
        list.insert(contentsOf: queued, at: startIndex + 1)
        self.shuffle = shuffle
        items = list
        index = startIndex
        autoFailedFor = nil
        autoTask?.cancel()
        autoTask = nil
        radioLoading = false
        self.radio = radio
        startCurrent(at: 0, play: true)
        topUp()
    }

    func playNext(_ track: Track) {
        guard active else { return play([track]) }
        items.insert(QueueItem(track: track, source: .queue, from: nil, seq: seq()), at: index + 1)
        queueChanged()
    }

    func addToQueue(_ track: Track) {
        guard active else { return play([track]) }
        var at = index + 1
        while at < items.count, items[at].source == .queue { at += 1 }
        items.insert(QueueItem(track: track, source: .queue, from: nil, seq: seq()), at: at)
        queueChanged()
    }

    func clearQueue() {
        let cur = current?.id
        items = items.enumerated().filter { $0.offset <= index || $0.element.source != .queue }.map(\.element)
        index = items.firstIndex { $0.id == cur } ?? 0
        queueChanged()
    }

    func setAutoplay(_ on: Bool) {
        library.setAutoplay(on)
        autoFailedFor = nil
        if !on, radio == nil {
            let cur = current?.id
            items = items.enumerated().filter { $0.offset <= index || $0.element.source != .auto }.map(\.element)
            index = items.firstIndex { $0.id == cur } ?? 0
            queueChanged()
        } else {
            topUp()
        }
    }

    func toggle() {
        if connectRoute?("toggle") == true { return }
        guard active else { return }
        if error != nil {
            error = nil
            startCurrent(at: positionMs(), play: true)
        } else if playWhenReady {
            pause()
        } else {
            if ended { seek(to: 0) }
            resume()
        }
    }

    func resume() {
        guard active else { return }
        ended = false
        playWhenReady = true
        Audio.activate()
        if LosslessAirPlay.shared.loaded {
            LosslessAirPlay.shared.resume()
            isPlaying = true
            setAnchor(LosslessAirPlay.shared.positionMs ?? positionMs(), rate: 1)
        } else if player.currentItem == nil { startCurrent(at: positionMs(), play: true) } else { player.play() }
        updateNowPlaying()
        connectEvent?(true)
    }

    func pause() {
        finishCrossfade()
        playWhenReady = false
        player.pause()
        if LosslessAirPlay.shared.loaded {
            LosslessAirPlay.shared.pause()
            isPlaying = false
        }
        setAnchor(LosslessAirPlay.shared.positionMs ?? positionMs(), rate: 0)
        updateNowPlaying()
        connectEvent?(false)
    }

    func next() {
        if connectRoute?("next") == true { return }
        guard let n = nextIndex else { return }
        jump(to: n)
    }

    func previous() {
        if connectRoute?("previous") == true { return }
        if positionMs() > 3000 || previousIndex == nil { seek(to: 0) } else { jump(to: previousIndex!) }
    }

    func skipNextItem() { if let n = nextIndex { jump(to: n) } }
    func skipPreviousItem() { if let p = previousIndex { jump(to: p) } }

    func skipTo(_ i: Int) {
        guard items.indices.contains(i) else { return }
        playWhenReady = true
        jump(to: i)
    }

    private func jump(to i: Int) {
        // Next song already buffered in the queue player: switch instantly, like Apple Music.
        if i == nextIndex, items.indices.contains(i), let av = loaded[items[i].id] {
            let queued = player.items()
            if queued.count > 1, queued[1] === av {
                finishCrossfade()
                ended = false
                player.advanceToNextItem()
                if playWhenReady { player.playImmediately(atRate: player.defaultRate) }
                return
            }
        }
        index = i
        ended = false
        startCurrent(at: 0, play: playWhenReady)
        topUp()
    }

    func seek(to ms: Double) {
        guard active else { return }
        let target = min(max(0, ms), Double(durationMs))
        finishCrossfade()
        setAnchor(target, rate: anchorRate)
        ended = false
        if LosslessAirPlay.shared.loaded {
            LosslessAirPlay.shared.seek(to: target)
            updateNowPlaying()
            return
        }
        player.seek(to: CMTime(seconds: target / 1000, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.syncTime() }
        }
        updateNowPlaying()
        connectEvent?(false)
    }

    func load(_ tracks: [Track], at i: Int, ms: Double, play: Bool, shuffle: Bool, repeat r: RepeatMode) {
        guard !tracks.isEmpty else { return }
        items = tracks.enumerated().map { QueueItem(track: $0.element, source: .context, from: nil, seq: $0.offset) }
        index = min(max(0, i), items.count - 1)
        self.shuffle = shuffle
        repeatMode = r
        autoFailedFor = nil
        autoTask?.cancel()
        autoTask = nil
        radioLoading = false
        radio = nil
        startCurrent(at: ms, play: play)
        topUp()
    }

    func remove(_ i: Int) {
        guard items.indices.contains(i), i != index else { return }
        let cur = current?.id
        items.remove(at: i)
        index = items.firstIndex { $0.id == cur } ?? 0
        queueChanged()
    }

    func move(from: Int, to: Int) {
        guard items.indices.contains(from), from != index else { return }
        let cur = current?.id
        let item = items.remove(at: from)
        items.insert(item, at: min(max(index + 1, to), items.count))
        index = items.firstIndex { $0.id == cur } ?? 0
        queueChanged()
    }

    func toggleShuffle() {
        shuffle.toggle()
        guard let cur = current else { return }
        let before = Array(items[..<index])
        let after = Array(items[(index + 1)...])
        let queued = after.filter { $0.source == .queue }
        let auto = after.filter { $0.source == .auto }
        let rest = after.filter { $0.source == .context }
        if shuffle {
            items = before + [cur] + queued + rest.shuffled() + auto
        } else {
            let context = (before + rest).filter { $0.source == .context }.sorted { $0.seq < $1.seq }
            let earlier = context.filter { $0.seq < cur.seq }
            let later = context.filter { $0.seq > cur.seq }
            let oldAuto = before.filter { $0.source != .context }
            items = oldAuto + earlier + [cur] + queued + later + auto
        }
        index = items.firstIndex { $0.id == cur.id } ?? 0
        queueChanged()
    }

    func cycleRepeat() {
        repeatMode = switch repeatMode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        queueChanged()
        topUp()
    }

    func setQuality(_ q: StreamQuality) {
        library.setQuality(q)
        streams.removeAll()
        guard active else { return }
        startCurrent(at: positionMs(), play: playWhenReady)
    }

    private func queueChanged() {
        preloadNext()
        topUp()
    }

    private func startCurrent(at ms: Double, play: Bool) {
        guard let item = current else { return stop() }
        finishCrossfade()
        prepareTask?.cancel()
        preloadTask?.cancel()
        player.removeAllItems()
        LosslessAirPlay.shared.stop()
        loaded.removeAll()
        itemObservations.removeAll()
        loaders.removeAll()
        error = nil
        ended = false
        stream = nil
        probe = nil
        bufferedMs = 0
        durationMs = item.track.durationMs
        playWhenReady = play
        buffering = play
        setAnchor(ms, rate: 0)
        library.recordPlay(item.track)
        updateNowPlaying()
        prefetchNeighbourArtwork()
        if play { Audio.activate() }
        connectEvent?(play)
        prepareTask = Task { [weak self] in
            guard let self else { return }
            do {
                let info = try await self.resolve(item.track)
                guard !Task.isCancelled, self.current?.id == item.id else { return }
                if LosslessAirPlay.shared.shouldUse {
                    try await self.startLossless(info, item: item, at: ms)
                    return
                }
                let avItem = self.makeItem(info, for: item)
                self.player.insert(avItem, after: nil)
                self.stream = info
                self.refreshGain()
                if ms > 500 {
                    await avItem.seek(to: CMTime(seconds: ms / 1000, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
                }
                // Start as soon as there is audio, instead of waiting 1–2 s for a big buffer.
                if self.playWhenReady { self.player.playImmediately(atRate: self.player.defaultRate) }
                self.preloadNext()
                guard !info.isLocal else { return }
                let probe = await self.data.probe(info, trackId: item.track.id)
                if self.current?.id == item.id { self.probe = probe }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, self.current?.id == item.id else { return }
                await self.handleFailure(error, item: item)
            }
        }
    }

    /// Experimental AirPlay lossless path: the song plays through our own engine (sent as ALAC).
    private func startLossless(_ info: StreamInfo, item: QueueItem, at ms: Double) async throws {
        let l = LosslessAirPlay.shared
        l.onEnd = { [weak self] in self?.losslessEnded() }
        try await l.load(info, at: ms, play: playWhenReady)
        guard current?.id == item.id else { l.stop(); return }
        stream = info
        if l.durationMs > 0 { durationMs = Int64(l.durationMs) }
        isPlaying = playWhenReady
        buffering = false
        setAnchor(ms, rate: playWhenReady ? 1 : 0)
        updateNowPlaying()
        losslessClock?.invalidate()
        losslessClock = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, l.loaded, let p = l.positionMs else { return }
                self.setAnchor(p, rate: l.playing ? 1 : 0)
            }
        }
        guard !info.isLocal else { return }
        let probe = await data.probe(info, trackId: item.track.id)
        if current?.id == item.id { self.probe = probe }
    }

    private func losslessEnded() {
        if consumeSleepAtEnd() { return }
        if repeatMode == .one {
            LosslessAirPlay.shared.seek(to: 0)
            LosslessAirPlay.shared.resume()
            setAnchor(0, rate: 1)
            return
        }
        if let n = nextIndex, n != index {
            index = n
            startCurrent(at: 0, play: true)
            topUp()
        } else {
            ended = true
            playWhenReady = false
            isPlaying = false
            setAnchor(Double(durationMs), rate: 0)
            updateNowPlaying()
        }
    }

    private func stop() {
        finishCrossfade()
        player.removeAllItems()
        LosslessAirPlay.shared.stop()
        playWhenReady = false
        isPlaying = false
        buffering = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func resolve(_ track: Track) async throws -> StreamInfo {
        if data.localFile(trackId: track.id) != nil {
            return try await data.resolveStream(trackId: track.id, quality: library.state.quality)
        }
        if downloads.offline { throw MonoError.offline }
        let q = library.state.quality
        let key = "\(track.id)|\(q.rawValue)"
        if let s = streams[key] { return s }
        let info = try await data.resolveStream(trackId: track.id, quality: q)
        streams[key] = info
        return info
    }

    private func makeItem(_ info: StreamInfo, for item: QueueItem) -> AVPlayerItem {
        let asset: AVURLAsset
        if Net.fallback, let loader = CoreAssetLoader(source: info.url) {
            asset = AVURLAsset(url: loader.assetURL)
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            loaders[item.id] = loader
        } else {
            asset = warmAssets.removeValue(forKey: info.url) ?? AVURLAsset(url: info.url)
        }
        let av = AVPlayerItem(asset: asset)
        av.preferredForwardBufferDuration = 30
        av.audioTimePitchAlgorithm = audio.settings.pitchAlgorithm
        AudioEffects.shared.attach(av)
        AirPlayMetadata.attach(to: av, track: item.track)
        loaded[item.id] = av
        itemStreams = itemStreams.filter { k, _ in k == current?.id }
        itemStreams[item.id] = info
        let id = item.id
        itemObservations[id] = [
            av.observe(\.status, options: [.new]) { [weak self] obj, _ in
                let failed = obj.status == .failed
                let err = obj.error.map { ($0 as NSError).code }
                let transport = obj.error.map(Net.isTransport) ?? false
                let secs = obj.duration.seconds
                Task { @MainActor in self?.itemStatusChanged(id: id, failed: failed, code: err, transport: transport, duration: secs) }
            },
            av.observe(\.loadedTimeRanges, options: [.new]) { [weak self] obj, _ in
                let end = obj.loadedTimeRanges.last.map { CMTimeRangeGetEnd($0.timeRangeValue).seconds } ?? 0
                Task { @MainActor in
                    guard let self, self.current?.id == id else { return }
                    self.bufferedMs = Int64(end * 1000)
                }
            },
        ]
        return av
    }

    private func itemStatusChanged(id: UUID, failed: Bool, code: Int?, transport: Bool, duration: Double) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        if failed {
            if current?.id == id {
                if transport, !Net.fallback, let url = itemStreams[id]?.url, !url.isFileURL {
                    Task {
                        if await Net.confirm(url) {
                            guard self.current?.id == id else { return }
                            self.startCurrent(at: self.positionMs(), play: self.playWhenReady)
                        } else {
                            await self.handleFailure(MonoError.server(String(localized: "Couldn't load this track")), item: item)
                        }
                    }
                    return
                }
                Task { await handleFailure(MonoError.server(String(localized: "Couldn't load this track")), item: item) }
            } else {
                loaded[id] = nil
            }
            return
        }
        if current?.id == id {
            if duration.isFinite, duration > 0 { durationMs = Int64(duration * 1000) }
            retries[item.track.id] = nil
            if reported.insert(item.track.id).inserted {
                let tid = item.track.id
                data.reportStream(trackId: tid, ok: true)
            }
            updateNowPlaying()
        }
    }

    private func handleFailure(_ err: Error, item: QueueItem) async {
        let tid = item.track.id
        streams = streams.filter { !$0.key.hasPrefix(tid + "|") }
        if case MonoError.session = err {
            setError(err)
            return
        }
        if case MonoError.offline = err {
            if let n = nextPlayable(after: index) {
                index = n
                startCurrent(at: 0, play: true)
            } else {
                setError(err)
            }
            return
        }
        data.reportStream(trackId: tid, ok: false)
        let attempt = retries[tid, default: 0]
        if attempt < 2 {
            retries[tid] = attempt + 1
            try? await Task.sleep(for: .milliseconds(600 * (attempt + 1)))
            guard current?.id == item.id else { return }
            startCurrent(at: positionMs(), play: playWhenReady)
        } else if let n = nextIndex, n != index {
            retries[tid] = nil
            index = n
            startCurrent(at: 0, play: true)
        } else {
            setError(err)
        }
    }

    private func setError(_ err: Error) {
        buffering = false
        isPlaying = false
        playWhenReady = false
        player.pause()
        error = switch err {
        case let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost].contains(e.code): String(localized: "Connection problem")
        case MonoError.unavailable, MonoError.notFound: String(localized: "Stream unavailable")
        case MonoError.network: String(localized: "Connection problem")
        case MonoError.server: String(localized: "Couldn't load this track")
        case MonoError.session: String(localized: "Verification didn't complete", comment: "Player error: the stream could not be verified (playback session check failed).")
        case MonoError.offline: String(localized: "Not downloaded")
        case let e as URLError where e.code == .fileDoesNotExist: String(localized: "Download missing", comment: "Player error: a downloaded file is missing from the device.")
        default: String(localized: "Playback error", comment: "Player error for any other playback failure.")
        }
        updateNowPlaying()
    }

    /// Resolves and opens the songs around the current one (next two, previous one) in the background,
    /// so skipping, going back or starting a song you just tapped begins right away.
    private func warmNeighbours() {
        warmTask?.cancel()
        guard !items.isEmpty else { return }
        prefetchNeighbourArtwork()
        guard !downloads.offline else { return }
        var targets: [Track] = []
        if let n = nextIndex { targets.append(items[n].track) }
        if let n = nextIndex, n + 1 < items.count, n + 1 != index { targets.append(items[n + 1].track) }
        if let p = previousIndex { targets.append(items[p].track) }
        warmTask = Task { [weak self] in
            for t in targets {
                guard let self, !Task.isCancelled else { return }
                guard let info = try? await self.resolve(t), !info.isLocal, !Net.fallback else { continue }
                if self.warmAssets[info.url] == nil {
                    let asset = AVURLAsset(url: info.url)
                    _ = try? await asset.load(.isPlayable, .duration)
                    guard !Task.isCancelled else { return }
                    self.warmAssets[info.url] = asset
                }
            }
            guard let self else { return }
            // Keep only what is still near the current song.
            if self.warmAssets.count > 6 {
                for k in self.warmAssets.keys.prefix(self.warmAssets.count - 6) { self.warmAssets.removeValue(forKey: k) }
            }
        }
    }

    private func preloadNext() {
        warmNeighbours()
        preloadTask?.cancel()
        let queued = player.items()
        for extra in queued.dropFirst() { player.remove(extra) }
        loaded = loaded.filter { k, _ in k == current?.id }
        loaders = loaders.filter { loaded[$0.key] != nil }
        guard repeatMode != .one, audio.preloading, let n = nextIndex, n != index, player.currentItem != nil else { return }
        let target = items[n]
        preloadTask = Task { [weak self] in
            guard let self else { return }
            guard let info = try? await self.resolve(target.track), !Task.isCancelled else { return }
            guard self.nextIndex.map({ self.items[$0].id }) == target.id, let cur = self.player.currentItem else { return }
            let av = self.makeItem(info, for: target)
            if self.player.canInsert(av, after: cur) { self.player.insert(av, after: cur) }
        }
    }

    private func bindPlayer() {
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            let rate = Double(p.rate)
            let secs = p.currentTime().seconds
            Task { @MainActor in self?.statusChanged(status, rate: rate, seconds: secs) }
        })
        observations.append(player.observe(\.currentItem, options: [.new]) { [weak self] p, _ in
            let item = p.currentItem.map(ObjectIdentifier.init)
            Task { @MainActor in self?.currentItemChanged(item) }
        })
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncTime()
                self?.crossfadeTick()
            }
        }
    }

    private func observe() {
        bindPlayer()
        let nc = NotificationCenter.default
        nc.addObserver(forName: Net.didFallBack, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.current != nil, let av = self.player.currentItem, av.status != .readyToPlay, self.stream?.isLocal != true else { return }
                self.startCurrent(at: self.positionMs(), play: self.playWhenReady)
            }
        }
        nc.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let obj = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { self?.itemEnded(obj) }
        }
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let opts = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            MainActor.assumeIsolated {
                guard let self else { return }
                if type == .began, self.playWhenReady { self.pause(); self.resumeAfterInterruption = true }
                if type == .ended, opts?.contains(.shouldResume) == true, self.resumeAfterInterruption { self.resume() }
                if type == .ended { self.resumeAfterInterruption = false }
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                guard let self else { return }
                if reason == .oldDeviceUnavailable { self.pause() }
                // AirPlay lossless: switch engine when the output starts or stops being AirPlay.
                if LosslessAirPlay.shared.enabled, self.active, LosslessAirPlay.shared.loaded != LosslessAirPlay.routeIsAirPlay {
                    self.startCurrent(at: self.positionMs(), play: self.playWhenReady)
                }
            }
        }
    }

    @ObservationIgnored private var resumeAfterInterruption = false

    private func statusChanged(_ status: AVPlayer.TimeControlStatus, rate: Double, seconds: Double) {
        // In AirPlay lossless mode the empty AVPlayer has nothing to say about playback.
        if LosslessAirPlay.shared.loaded { return }
        isPlaying = status == .playing
        buffering = playWhenReady && (status == .waitingToPlayAtSpecifiedRate || player.currentItem == nil) && error == nil
        if seconds.isFinite, player.currentItem != nil { setAnchor(seconds * 1000, rate: status == .playing ? rate : 0) }
        updateNowPlaying()
    }

    private func syncTime() {
        guard player.currentItem != nil else { return }
        let secs = player.currentTime().seconds
        guard secs.isFinite else { return }
        setAnchor(secs * 1000, rate: player.timeControlStatus == .playing ? Double(player.rate) : 0)
    }

    private func currentItemChanged(_ id: ObjectIdentifier?) {
        guard let id, let uid = loaded.first(where: { ObjectIdentifier($0.value) == id })?.key,
              uid != current?.id, let i = items.firstIndex(where: { $0.id == uid })
        else { return }
        index = i
        let item = items[i]
        stream = itemStreams[uid] ?? streams["\(item.track.id)|\(library.state.quality.rawValue)"]
        probe = nil
        durationMs = item.track.durationMs
        bufferedMs = 0
        setAnchor(0, rate: Double(player.rate))
        loaded = loaded.filter { $0.key == uid }
        loaders = loaders.filter { loaded[$0.key] != nil }
        library.recordPlay(item.track)
        refreshGain()
        updateNowPlaying()
        connectEvent?(false)
        if let info = stream, !info.isLocal {
            Task {
                let p = await data.probe(info, trackId: item.track.id)
                if current?.id == uid { probe = p }
            }
        }
        preloadNext()
        topUp()
    }

    private func itemEnded(_ id: ObjectIdentifier?) {
        guard let id, let cur = current, let av = loaded[cur.id], ObjectIdentifier(av) == id else { return }
        if consumeSleepAtEnd() { return }
        if repeatMode == .one {
            av.seek(to: .zero, completionHandler: nil)
            player.play()
            return
        }
        if player.items().count > 1 { return }
        if let n = nextIndex, n != index {
            index = n
            startCurrent(at: 0, play: true)
            topUp()
        } else {
            ended = true
            playWhenReady = false
            player.pause()
            setAnchor(Double(durationMs), rate: 0)
            updateNowPlaying()
        }
    }

    private func nextPlayable(after i: Int) -> Int? {
        let order = Array(items.indices.dropFirst(i + 1)) + (repeatMode == .all ? Array(items.indices.prefix(i)) : [])
        return order.first { downloads.isDownloaded(items[$0].track.id) }
    }

    private func remaining() -> Int { min(5, max(0, items.count - index - 1)) }

    func topUp() {
        if let radio { return radioTopUp(radio) }
        guard library.state.autoplay, !downloads.offline, !items.isEmpty, repeatMode == .off, autoTask == nil, remaining() <= 4,
              let cur = current?.track, autoFailedFor != cur.id
        else { return }
        let seeds = [cur] + items[..<index].reversed().prefix(4).map(\.track)
        let exclude = Set(items.map(\.track.id)).union(library.state.history.prefix(40).map(\.value.id))
        autoTask = Task { [weak self, data] in
            let recs = await data.similar(to: seeds, excluding: exclude, limit: 10)
            guard !Task.isCancelled, let self else { return }
            self.autoTask = nil
            if recs.isEmpty { self.autoFailedFor = cur.id; return }
            guard self.library.state.autoplay, !self.items.isEmpty else { return }
            self.items += recs.map { QueueItem(track: $0, source: .auto, from: "Autoplay", seq: self.seq()) }
            self.preloadNext()
        }
    }

    private func radioTopUp(_ radio: RadioState) {
        guard !downloads.offline, !items.isEmpty, autoTask == nil, items.count - index - 1 <= 2 else { return }
        radioLoading = true
        let queue = items.map(\.track.id)
        autoTask = Task { [weak self, data] in
            let recs = await data.radioBatch(seeds: radio.seeds, queue: queue, limit: 5)
            guard !Task.isCancelled, let self, self.radio == radio else { return }
            self.autoTask = nil
            self.radioLoading = false
            guard !recs.isEmpty else { return }
            self.items += recs.map { QueueItem(track: $0, source: .auto, from: radio.name, seq: self.seq()) }
            self.preloadNext()
        }
    }

    func updateNowPlaying() {
        ScrobbleHook.shared.update(current, playing: isPlaying)
        WidgetBridge.update(track: currentTrack, playing: playWhenReady)
        guard let t = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artistLine,
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: positionMs() / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? audio.settings.speed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let a = t.albumTitle { info[MPMediaItemPropertyAlbumTitle] = a }
        if let url = t.artwork, url != nowPlayingArtworkURL, let img = Self.anyCachedCover(url) {
            // Already in memory (prefetched with the neighbours): swap instantly, no empty square.
            nowPlayingArtworkURL = url
            nowPlayingArtwork = .make(img)
            WidgetBridge.updateArtwork(img, key: url, track: t, playing: playWhenReady)
        }
        if t.artwork == nowPlayingArtworkURL, let art = nowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = art
        } else if let url = t.artwork {
            if url != pendingArtworkURL {
                // Not cached yet: hold the lock-screen update briefly instead of flashing a blank cover.
                pendingArtworkURL = url
                artworkHoldUntil = Date().addingTimeInterval(2)
                Task {
                    try? await Task.sleep(for: .milliseconds(2050))
                    if self.pendingArtworkURL == url { self.updateNowPlaying() }
                }
                Task {
                    guard let img = await ImagePipeline.shared.image(url, pixels: 640), self.currentTrack?.artwork == url else { return }
                    self.pendingArtworkURL = nil
                    self.nowPlayingArtworkURL = url
                    self.nowPlayingArtwork = .make(img)
                    WidgetBridge.updateArtwork(img, key: url, track: self.currentTrack, playing: self.playWhenReady)
                    self.updateNowPlaying()
                }
            }
            if let until = artworkHoldUntil, Date() < until { return }
        }
        publishNowPlaying(info)
    }

    private func publishNowPlaying(_ info: [String: Any]) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playWhenReady ? .playing : .paused
        RemoteCommands.refresh(self)
    }

    /// Loads the covers of the songs around the current one, so skipping shows them at once.
    func prefetchNeighbourArtwork() {
        guard !items.isEmpty else { return }
        var urls: [String] = []
        for d in [1, 2, 3, -1, -2] {
            let i = index + d
            if i >= 0, i < items.count, let u = items[i].track.artwork { urls.append(u) }
        }
        for u in urls where Self.anyCachedCover(u) == nil {
            Task { _ = await ImagePipeline.shared.image(u, pixels: 640) }
        }
    }

    /// The cover at lock-screen size, or a bigger one already in memory.
    static func anyCachedCover(_ url: String) -> UIImage? {
        ImagePipeline.cached(url, pixels: 640) ?? ImagePipeline.cached(url, pixels: 1200)
    }
}

extension PlayerEngine {
    var queueTracks: [Track] {
        var seen = Set<String>()
        return items.map(\.track).filter { seen.insert($0.id).inserted }
    }

    func clearAll() {
        guard let cur = current else { return }
        items = [cur]
        index = 0
        queueChanged()
    }

    private func setupAudio() {
        audio.settings.changed = { [weak self] in self?.audioSettingsChanged() }
        audio.sleep.changed = { [weak self] in self?.sleepChanged() }
        audio.sleep.expired = { [weak self] in self?.pause() }
        configure(player)
    }

    private func configure(_ p: AVQueuePlayer) {
        p.automaticallyWaitsToMinimizeStalling = true
        p.actionAtItemEnd = audio.sleep.atTrackEnd ? .pause : .advance
        p.defaultRate = Float(audio.settings.speed)
    }

    private func audioSettingsChanged() {
        let s = audio.settings
        player.defaultRate = Float(s.speed)
        if player.rate != 0 { player.rate = Float(s.speed) }
        loaded.values.forEach { $0.audioTimePitchAlgorithm = s.pitchAlgorithm }
        if !s.crossfade { finishCrossfade() }
        refreshGain()
        let preload = true
        if preload != audio.preloading {
            audio.preloading = preload
            preloadNext()
        }
        syncTime()
        updateNowPlaying()
    }

    private func sleepChanged() {
        player.actionAtItemEnd = audio.sleep.atTrackEnd ? .pause : .advance
        if audio.sleep.atTrackEnd { finishCrossfade() }
        applyVolume()
    }

    private func consumeSleepAtEnd() -> Bool {
        guard audio.sleep.consumeTrackEnd() else { return false }
        if let n = nextIndex, n != index {
            index = n
            startCurrent(at: 0, play: false)
            topUp()
        } else {
            ended = true
            playWhenReady = false
            player.pause()
            setAnchor(Double(durationMs), rate: 0)
            updateNowPlaying()
        }
        return true
    }

    private func refreshGain() {
        let s = audio.settings
        audio.gain = current.map { ReplayGain.scale(trackId: $0.track.id, mode: s.replayGain, preamp: s.preamp) } ?? 1
        applyVolume()
    }

    @discardableResult private func applyVolume() -> Double {
        let sleep = audio.sleep.fade
        guard let f = audio.fade else {
            player.volume = Float(min(1, audio.gain * sleep * connectVolume))
            return 1
        }
        let t = f.progress
        player.volume = Float(min(1, audio.gain * sleep * connectVolume * sin(t * .pi / 2)))
        f.old.volume = Float(min(1, f.gain * sleep * cos(t * .pi / 2)))
        return t
    }

    private func unbindPlayer() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        if let t = timeObserver { player.removeTimeObserver(t) }
        timeObserver = nil
    }

    private func crossfadeTick() {
        let s = audio.settings
        guard s.crossfade, audio.fade == nil, !audio.sleep.atTrackEnd, playWhenReady, isPlaying, repeatMode != .one,
              let cur = current, let av = loaded[cur.id], player.currentItem === av,
              let next = player.items().dropFirst().first, next.status == .readyToPlay
        else { return }
        let dur = av.duration.seconds, pos = av.currentTime().seconds, secs = Double(s.crossfadeSeconds)
        guard dur.isFinite, pos.isFinite, dur > secs * 2 else { return }
        let left = (dur - pos) / max(Double(player.rate), 0.01)
        guard left <= secs, left > 0.3 else { return }
        startCrossfade(next, seconds: left)
    }

    private func startCrossfade(_ next: AVPlayerItem, seconds: Double) {
        let old = player
        let fade = Crossfade(old: old, loader: current.flatMap { loaders[$0.id] }, gain: audio.gain, seconds: seconds)
        old.remove(next)
        unbindPlayer()
        let fresh = AVQueuePlayer()
        configure(fresh)
        fresh.volume = 0
        player = fresh
        audio.fade = fade
        bindPlayer()
        player.insert(next, after: nil)
        player.play()
        fade.task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard let self, !Task.isCancelled else { return }
                if self.applyVolume() >= 1 { return self.finishCrossfade() }
            }
        }
    }

    private func finishCrossfade() {
        guard let f = audio.fade else { return }
        audio.fade = nil
        f.task?.cancel()
        f.old.pause()
        f.old.removeAllItems()
        applyVolume()
    }
}

enum Audio {
    static func configure() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
    }

    static func activate() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }
}

@MainActor
enum RemoteCommands {
    static func install(_ engine: PlayerEngine) {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak engine] _ in
            MainActor.assumeIsolated { engine?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak engine] _ in
            MainActor.assumeIsolated { engine?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak engine] _ in
            MainActor.assumeIsolated { engine?.toggle() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak engine] _ in
            MainActor.assumeIsolated { engine?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak engine] _ in
            MainActor.assumeIsolated { engine?.previous() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak engine] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            MainActor.assumeIsolated { engine?.seek(to: t * 1000) }
            return .success
        }
    }

    static func refresh(_ engine: PlayerEngine) {
        let c = MPRemoteCommandCenter.shared()
        c.nextTrackCommand.isEnabled = engine.hasNext
        c.previousTrackCommand.isEnabled = engine.active
    }
}

extension MPMediaItemArtwork {
    nonisolated static func make(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }
}
