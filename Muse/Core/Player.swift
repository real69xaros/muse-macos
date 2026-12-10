import AppKit
import AVFoundation
import Foundation
import MediaPlayer
import SwiftUI

/// The playback position on its own: it changes every tick, so only the views that show it
/// (progress bars, time labels, synced lyrics) observe this, not every screen that observes Player.
/// Only touched on the main thread (by Player and views).
final class PlaybackClock: ObservableObject {
    @Published var position: Double = 0
}

/// Playback. macOS shows it from this one source of truth in Control Center / the menu bar
/// Now Playing, on the keyboard's media keys, AirPods and the Touch Bar
/// (MPNowPlayingInfoCenter + MPRemoteCommandCenter).
@MainActor
final class Player: ObservableObject {
    enum Shuffle: Int { case off = 0, on = 1, smart = 2 }
    enum Repeat: Int { case off = 0, all = 1, one = 2 }

    @Published private(set) var queue: [String] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var loading = false
    /// Position updates go to `clock` (not published here), so lists and screens don't re-render every tick.
    let clock = PlaybackClock()
    var position: Double {
        get { clock.position }
        set { if clock.position != newValue { clock.position = newValue } }
    }
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle: Shuffle = .off
    @Published private(set) var repeatMode: Repeat = .off
    @Published private(set) var contextName = ""
    /// Songs Smart Shuffle added (marked in the queue).
    @Published private(set) var recommended: Set<String> = []
    @Published var sleepAt: Date?
    @Published var sleepEndOfTrack = false
    @Published var showNowPlaying = false

    /* ---- Jam (listen together): see SocialStore ---- */
    /// In a Jam where only the admin controls playback (transport buttons are dimmed).
    @Published var jamLocked = false
    /// In a Jam (the Jam bar shows; set by SocialStore).
    @Published var jamOn = false
    /// Set by SocialStore: while in a Jam, transport goes to the Jam instead of the local queue.
    weak var jamHook: PlayerJamHook?
    /// Called on every play / pause / seek / song change (presence for friends).
    var onPlaybackChange: (() -> Void)?
    /// Quit/terminate: clear friends presence with trackId null (bypasses the settle delay).
    var onQuitClear: (() -> Void)?
    /// True while SocialStore applies the Jam's state (nothing is sent back).
    private var jamApplying = false
    private var inJam: Bool { jamHook?.jamActive == true && !jamApplying }
    /// In a Jam without control: shows the hint and returns true.
    private func jamDenied() -> Bool {
        guard inJam, jamHook?.jamCanControl == false else { return false }
        jamHook?.jamDenied()
        return true
    }
    /// App volume 0...1 (the Mac's own volume stays as it is).
    @Published private(set) var volume: Double = UserDefaults.standard.object(forKey: "volume") as? Double ?? 1
    /// Chosen speaker (Core Audio device UID); nil = the Mac's default output.
    @Published private(set) var outputDevice: String? = UserDefaults.standard.string(forKey: "outputDevice")

    /// Crossfade length in seconds (0 = off). Songs blend like a DJ mix: the old one fades out while
    /// the next one fades in. Skipping by hand uses a short fade.
    @Published private(set) var crossfade: Double = UserDefaults.standard.double(forKey: "crossfade")
    /// Bumped on every song change (the now-playing cover transition uses it to stack covers).
    @Published private(set) var changeCount = 0

    /// Two players, so the previous song can fade out on one while the next starts on the other.
    private let players = [AVPlayer(), AVPlayer()]
    private var active = 0
    private var player: AVPlayer { players[active] }
    private var fadingOut: AVPlayer?
    private var fadeTask: Task<Void, Never>?
    private weak var store: Store?
    private var timeObservers: [Any] = []
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var rateObservers: [NSKeyValueObservation] = []
    private var watchdog: Task<Void, Never>?
    private var stuckChecks = 0
    private var lastCheckPos: Double = -1
    /// Order the songs had before shuffle (to switch shuffle off again).
    private var original: [String] = []
    private var seenRecs: [String] = []
    private var artwork: (String, MPMediaItemArtwork)?
    private var artworkTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    // listen tracking: time actually playing (pauses excluded), one listen per song play
    private var listenTrack: String?
    private var listenStarted: Int64 = 0
    private var listenedMs: Int64 = 0
    private var lastTick: Double?

    var current: Track? { index.flatMap { queue.indices.contains($0) ? store?.library.byId[queue[$0]] : nil } }

    init() {
        shuffle = Shuffle(rawValue: UserDefaults.standard.integer(forKey: "shuffle")) ?? .off
        repeatMode = Repeat(rawValue: UserDefaults.standard.integer(forKey: "repeat")) ?? .off
        setupRemote()
        for (n, p) in players.enumerated() {
            p.automaticallyWaitsToMinimizeStalling = true
            p.volume = Float(volume)
            p.audioOutputDeviceUniqueID = outputDevice
            // only the active player drives the UI; the other one is just fading out
            timeObservers.append(p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
                MainActor.assumeIsolated {
                    guard let self, self.active == n else { return }
                    self.tick(t.seconds)
                }
            })
            rateObservers.append(p.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
                let status = p.timeControlStatus
                Task { @MainActor in
                    guard let self, self.active == n else { return }
                    self.statusChanged(status)
                }
            })
        }
        // a stream that hangs at the very end (no "finished" event) or stops by itself: move on
        watchdog = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.checkStuck()
            }
        }
        NotificationCenter.default.addObserver(forName: .museSignedOut, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        // only publish real changes (every publish re-renders every screen observing the player)
        let waiting = status == .waitingToPlayAtSpecifiedRate
        if waiting != loading { loading = waiting }
        // still loading after Play is "playing" for the UI (no paused icon while it buffers)
        let playing = status != .paused
        if playing != isPlaying {
            isPlaying = playing
            updateNowPlaying()
        }
    }

    /// Every 2 s: a song stuck within the last seconds is treated as finished; a failed one is skipped.
    private func checkStuck() {
        guard isPlaying, let item = player.currentItem else {
            stuckChecks = 0
            return
        }
        if item.status == .failed {
            stuckChecks = 0
            next(fade: 0)
            return
        }
        let t = player.currentTime().seconds
        guard t.isFinite else { return }
        if abs(t - lastCheckPos) < 0.05 { stuckChecks += 1 } else { stuckChecks = 0 }
        lastCheckPos = t
        let len = duration > 0 ? duration : (current?.duration ?? 0)
        if stuckChecks >= 2, len > 0, t >= len - 3 {
            stuckChecks = 0
            ended()
        } else if stuckChecks == 5 {
            // stalled mid-song for ~10 s: nudge the player
            player.play()
        }
    }

    /* ---------------- crossfade ---------------- */

    func setCrossfade(_ seconds: Double) {
        crossfade = max(0, min(12, seconds.rounded()))
        UserDefaults.standard.set(crossfade, forKey: "crossfade")
    }

    /// Fade length for a song change made by hand (skip / previous / tapping another song).
    private var skipFade: Double { crossfade > 0 ? min(crossfade, 1.5) : 0 }

    /// Equal-power curves, so the loudness stays even through the blend.
    private func runFade(from old: AVPlayer, to new: AVPlayer, over secs: Double) {
        fadeTask?.cancel()
        fadingOut = old
        let start = Date()
        fadeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let x = min(1, Date().timeIntervalSince(start) / secs)
                let v = self?.volume ?? 1
                old.volume = Float(cos(x * .pi / 2) * v)
                new.volume = Float(sin(x * .pi / 2) * v)
                if x >= 1 { break }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            guard !Task.isCancelled else { return }
            self?.finishFade()
        }
    }

    /// Ends a running fade at once: the old song stops, the new one is at full volume.
    private func finishFade() {
        fadeTask?.cancel()
        fadeTask = nil
        if let old = fadingOut {
            old.pause()
            old.replaceCurrentItem(with: nil)
            old.volume = Float(volume)
            fadingOut = nil
        }
        player.volume = Float(volume)
    }

    /* ---------------- volume + speaker ---------------- */

    func setVolume(_ v: Double) {
        volume = max(0, min(1, v))
        UserDefaults.standard.set(volume, forKey: "volume")
        if fadeTask == nil { for p in players { p.volume = Float(volume) } }
    }

    func setOutputDevice(_ uid: String?) {
        outputDevice = uid
        UserDefaults.standard.set(uid, forKey: "outputDevice")
        for p in players { p.audioOutputDeviceUniqueID = uid }
    }

    func attach(_ store: Store) {
        self.store = store
        store.player = self
        restore()
    }

    /* ---------------- Control Center / media keys ---------------- */

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(e.positionTime)
            return .success
        }
        c.likeCommand.localizedTitle = tr("Αγαπημένα τραγούδια")
        c.likeCommand.addTarget { [weak self] _ in
            guard let self, let t = self.current else { return .noActionableNowPlayingItem }
            self.store?.toggleLike(t.id)
            self.updateNowPlaying()
            return .success
        }
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
    }

    private var npSent: String?
    private var npSentAny = false
    private var npTask: Task<Void, Never>?

    /// Tells the server what is playing (downloaded songs never hit /stream). Settles for 1.5 s first,
    /// so a song change is one request. Clearing (nil) is immediate so quit / stop still reaches the server.
    private func syncServerNowPlaying() {
        guard store?.user != nil, store?.offline == false else {
            npTask?.cancel()
            npSent = nil
            npSentAny = false
            return
        }
        let want: String? = isPlaying ? current?.id : nil
        // the next song (unless downloaded): the server gets it ready while this one plays
        let next = upNext.first.map(\.id).flatMap { Downloads.shared.has($0) ? nil : $0 }
        if npSentAny && npSent == want { return }
        npTask?.cancel()
        npTask = Task { [weak self] in
            if want != nil { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            guard let self, !Task.isCancelled else { return }
            self.npSent = want
            self.npSentAny = true
            do { try await API.shared.nowPlaying(want, next: want == nil ? nil : next) } catch { self.npSentAny = false }
        }
    }

    /// Discord status follows the player (only with a linked account, see DiscordStatus).
    func refreshDiscord() {
        syncServerNowPlaying()
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        onPlaybackChange?()
        refreshDiscord()
        guard let t = current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: duration > 0 ? duration : t.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index ?? 0,
        ]
        if let a = artwork, a.0 == t.id { info[MPMediaItemPropertyArtwork] = a.1 }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
        MPRemoteCommandCenter.shared().likeCommand.isActive = store?.isLiked(t.id) ?? false
        loadArtwork(t)
    }

    private func loadArtwork(_ t: Track) {
        if artwork?.0 == t.id { return }
        artworkTask?.cancel()
        guard let url = API.shared.coverURL(t.coverUrl, size: 600) else { return }
        artworkTask = Task { [weak self] in
            guard let img = await ImageLoader.shared.image(url) else { return }
            guard let self, !Task.isCancelled, self.current?.id == t.id else { return }
            let art = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            self.artwork = (t.id, art)
            self.updateNowPlaying()
        }
    }

    /* ---------------- queue ---------------- */

    private var taste: SmartShuffle.Taste {
        SmartShuffle.Taste(liked: Set(store?.liked ?? []), recent: store?.recentTracks ?? [], seenRecs: Set(seenRecs))
    }

    /// Plays `ids` starting at `start` (nil = from a random song when shuffle is on).
    func play(ids: [String], start: Int? = 0, context: String) {
        if inJam {
            if jamDenied() || ids.isEmpty { return }
            jamHook?.jamPick(ids, start: start ?? Int.random(in: 0..<ids.count))
            return
        }
        var ids = ids, start = start
        // offline: only downloaded songs can play
        if store?.offline == true {
            let firstId = start.flatMap { ids.indices.contains($0) ? ids[$0] : nil }
            ids = ids.filter { Downloads.shared.has($0) }
            if let f = firstId { start = ids.firstIndex(of: f) }
            if ids.isEmpty || (firstId != nil && start == nil) {
                store?.showToast(tr("Είσαι offline: αυτό το τραγούδι δεν έχει κατέβει."))
                return
            }
        }
        guard let lib = store?.library, !ids.isEmpty else { return }
        let first = start.flatMap { ids.indices.contains($0) ? ids[$0] : nil }
        contextName = context
        original = ids
        recommended = []
        if shuffle != .off {
            let tracks = ids.compactMap { lib.byId[$0] }
            let pick = first.flatMap { lib.byId[$0] } ?? tracks.randomElement()
            let rest = tracks.filter { $0.id != pick?.id }
            var order = SmartShuffle.order(rest, taste, before: pick)
            if shuffle == .smart { order = smartMix(order, base: tracks, history: pick.map { [$0] } ?? []) }
            queue = (pick.map { [$0.id] } ?? []) + order.map { $0.id }
            load(0, autoplay: true)
        } else {
            queue = ids
            load(start ?? 0, autoplay: true)
        }
        showToastIfSmart()
    }

    func playTrack(_ t: Track, in list: [Track], context: String) {
        let ids = list.map { $0.id }
        play(ids: ids, start: ids.firstIndex(of: t.id) ?? 0, context: context)
    }

    /// Smart Shuffle: similar library songs mixed into the shuffled `order`, about one every three
    /// songs, each next to songs it fits. `history` = the songs right before, oldest first.
    private func smartMix(_ order: [Track], base: [Track], history: [Track], exclude: Set<String> = []) -> [Track] {
        guard let lib = store?.library else { return order }
        let n = SmartShuffle.smartCount(order.count)
        let offline = store?.offline == true
        // extra picks, since songs not downloaded (offline) drop out
        let recs = Array(SmartShuffle.recommend(base: base, lib: lib, taste: taste, n: n * 2 + 20, exclude: exclude).filter { !offline || Downloads.shared.has($0.id) }.prefix(n))
        recommended.formUnion(recs.map { $0.id })
        seenRecs = Array((recs.map { $0.id } + seenRecs).prefix(300))
        return SmartShuffle.smartMix(order, recs, taste, history: history)
    }

    /// The queue's songs up to `i` (the last 50, oldest first): what a reshuffle must not repeat soon.
    private func played(until i: Int, _ lib: Library) -> [Track] {
        queue.prefix(i + 1).suffix(50).compactMap { lib.byId[$0] }
    }

    private func showToastIfSmart() {
        if shuffle == .smart { store?.showToast(tr("Smart Shuffle: προστίθενται παρόμοια τραγούδια")) }
    }

    func playNext(_ ids: [String]) {
        if inJam {
            jamHook?.jamEnqueue(ids, next: true)
            return
        }
        guard let i = index else {
            play(ids: ids, start: 0, context: "")
            return
        }
        queue.insert(contentsOf: ids, at: min(i + 1, queue.count))
        store?.showToast(tr("Θα παίξει μετά"))
        saveState()
    }

    func addToQueue(_ ids: [String]) {
        if inJam {
            jamHook?.jamEnqueue(ids, next: false)
            return
        }
        guard index != nil else {
            play(ids: ids, start: 0, context: "")
            return
        }
        queue.append(contentsOf: ids)
        store?.showToast(tr("Προστέθηκε στην ουρά"))
        saveState()
    }

    func removeFromQueue(at offsets: IndexSet) {
        if inJam { return }
        guard let i = index else { return }
        // offsets are in the "up next" list (after the current song)
        let real = IndexSet(offsets.map { $0 + i + 1 })
        queue.remove(atOffsets: real)
        saveState()
    }

    func moveInQueue(from: IndexSet, to: Int) {
        if inJam { return }
        guard let i = index else { return }
        queue.move(fromOffsets: IndexSet(from.map { $0 + i + 1 }), toOffset: to + i + 1)
        saveState()
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        if inJam {
            if jamDenied() { return }
            jamHook?.jamPick(Array(queue[i...]), start: 0)
            return
        }
        load(i, autoplay: true, fade: skipFade)
    }

    var upNext: [Track] {
        guard let i = index, let lib = store?.library else { return [] }
        return queue.dropFirst(i + 1).prefix(200).compactMap { lib.byId[$0] }
    }

    /* ---------------- transport ---------------- */

    private func load(_ i: Int, autoplay: Bool, at: Double = 0, fade: Double = 0) {
        finishListen()
        guard queue.indices.contains(i), let lib = store?.library else { return }
        // a queued song that is no longer in the library: skip to the next one instead of stopping
        guard let t = lib.byId[queue[i]] else {
            if let j = queue.indices.first(where: { $0 > i && lib.byId[queue[$0]] != nil }) { load(j, autoplay: autoplay) } else { pause() }
            return
        }
        // downloaded songs play from the phone (offline, no data); everything else streams
        guard let url = Downloads.shared.localURL(t.id) ?? API.shared.streamURL(t, low: API.shared.dataSaver) else { return }
        index = i
        position = at
        duration = t.duration
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 30
        Equalizer.attach(to: item)
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended() }
        }
        // the stream broke off mid-song: go on with the next one instead of going quiet
        if let o = failObserver { NotificationCenter.default.removeObserver(o) }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.next(fade: 0) }
        }
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            let failed = it.status == .failed
            let dur = it.duration.seconds
            Task { @MainActor in
                guard let self else { return }
                if dur.isFinite && dur > 0 { self.duration = dur }
                if failed {
                    self.store?.showToast(tr("Δεν ήταν δυνατή η αναπαραγωγή του τραγουδιού"))
                    self.next(fade: 0)
                }
            }
        }
        // crossfade: the song playing now goes on fading out on the other player
        let fadeSecs = (fade > 0 && autoplay && isPlaying && player.currentItem != nil && player.timeControlStatus == .playing) ? fade : 0
        finishFade()
        if fadeSecs > 0 {
            let old = player
            active = 1 - active
            player.volume = 0
            player.replaceCurrentItem(with: item)
            runFade(from: old, to: player, over: fadeSecs)
        } else {
            player.replaceCurrentItem(with: item)
        }
        stuckChecks = 0
        lastCheckPos = -1
        changeCount &+= 1
        if at > 0 { player.seek(to: CMTime(seconds: at, preferredTimescale: 600)) }
        listenTrack = t.id
        listenStarted = Int64(Date().timeIntervalSince1970 * 1000)
        listenedMs = 0
        lastTick = nil
        store?.notePlayed(t)
        if autoplay { play() } else { updateNowPlaying() }
        if shuffle == .smart && jamHook?.jamActive != true { growSmartIfNeeded() }
        saveState()
        // the next cover is ready before the player shows it
        if let n = upNext.first, let u = API.shared.coverURL(n.coverUrl, size: 900) {
            let path = n.coverUrl
            Task { _ = await ImageLoader.shared.image(u, path: path) }
        }
    }

    func play() {
        if jamDenied() { return }
        defer { if inJam { jamHook?.jamLocalChange() } }
        guard player.currentItem != nil else {
            if let i = index { load(i, autoplay: true, at: position) }
            return
        }
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        if jamDenied() { return }
        defer { if inJam { jamHook?.jamLocalChange() } }
        finishFade()
        player.pause()
        isPlaying = false
        updateNowPlaying()
        saveState()
    }

    func toggle() { isPlaying ? pause() : play() }

    func stop() {
        finishListen()
        finishFade()
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []
        index = nil
        isPlaying = false
        updateNowPlaying()
        UserDefaults.standard.removeObject(forKey: "queueState")
    }

    /// Quit while playing: finish the open listen and pause, but keep the queue for next launch.
    /// Must stay non-blocking on the main thread (no Discord SDK stop/join).
    func prepareForQuit() {
        finishListen()
        finishFade()
        player.pause()
        isPlaying = false
        saveState()
        updateNowPlaying()
        // Cancels the delayed pause presence from updateNowPlaying and POSTs trackId null.
        onQuitClear?()
    }

    func seek(_ s: Double) {
        if jamDenied() { return }
        defer { if inJam { jamHook?.jamLocalChange() } }
        position = s
        player.seek(to: CMTime(seconds: s, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
        lastTick = nil
    }

    /// `fade`: nil = a song change by hand (short fade when crossfade is on).
    func next(fade: Double? = nil) {
        if inJam {
            // by hand needs control; a song ending / failing always asks the Jam for the next one
            if fade == nil && jamDenied() { return }
            jamHook?.jamNext(from: current?.id)
            return
        }
        guard let i = index else { return }
        if i + 1 < queue.count {
            load(i + 1, autoplay: true, fade: fade ?? skipFade)
        } else if repeatMode == .all, !original.isEmpty {
            play(ids: original, start: shuffle == .off ? 0 : nil, context: contextName)
        } else if shuffle == .smart {
            growSmartIfNeeded(force: true)
            if i + 1 < queue.count { load(i + 1, autoplay: true) } else { pause() }
        } else {
            pause()
            seek(0)
        }
    }

    func previous() {
        if inJam {
            if jamDenied() { return }
            seek(0)
            return
        }
        if position > 3 {
            seek(0)
            return
        }
        guard let i = index else { return }
        if i > 0 { load(i - 1, autoplay: true, fade: skipFade) } else { seek(0) }
    }

    private func ended() {
        if sleepEndOfTrack {
            sleepEndOfTrack = false
            pause()
            seek(0)
            store?.showToast(tr("Χρονοδιακόπτης ύπνου: η μουσική σταμάτησε"))
            return
        }
        if jamHook?.jamActive == true {
            // the Jam moves on for everyone: ask the server, don't advance locally
            jamHook?.jamNext(from: current?.id)
            return
        }
        if repeatMode == .one {
            seek(0)
            finishListen()
            listenStarted = Int64(Date().timeIntervalSince1970 * 1000)
            listenTrack = current?.id
            play()
            return
        }
        next(fade: 0)
    }

    func cycleShuffle() {
        setShuffle(shuffle == .off ? .on : (shuffle == .on ? .smart : .off))
    }

    /// The shuffle button: on / off (Smart Shuffle only when picked from its menu, so it never
    /// turns on by an extra tap).
    func toggleShuffle() {
        setShuffle(shuffle == .off ? .on : .off)
    }

    func setShuffle(_ newMode: Shuffle) {
        guard newMode != shuffle else { return }
        if jamHook?.jamActive == true {
            store?.showToast(tr("Στο Jam παίζει η ουρά του Jam"))
            return
        }
        shuffle = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: "shuffle")
        guard let i = index, let lib = store?.library, let cur = current else {
            store?.showToast(newMode == .off ? tr("Τυχαία σειρά: ανενεργή") : (newMode == .on ? tr("Τυχαία σειρά: ενεργή") : tr("Smart Shuffle: προστίθενται παρόμοια τραγούδια")))
            return
        }
        let hist = played(until: i, lib)
        switch newMode {
        case .on:
            let rest = queue.dropFirst(i + 1).filter { !recommended.contains($0) }.compactMap { lib.byId[$0] }
            queue = Array(queue.prefix(i + 1)) + SmartShuffle.order(rest, taste, history: hist).map { $0.id }
            recommended = recommended.filter { $0 == cur.id }
            store?.showToast(tr("Τυχαία σειρά: ενεργή"))
        case .smart:
            let rest = queue.dropFirst(i + 1).compactMap { lib.byId[$0] }
            let base = original.compactMap { lib.byId[$0] }
            queue = Array(queue.prefix(i + 1)) + smartMix(rest, base: base.isEmpty ? rest : base, history: hist, exclude: Set(queue)).map { $0.id }
            store?.showToast(tr("Smart Shuffle: προστίθενται παρόμοια τραγούδια"))
        case .off:
            // back to the original order, continuing after the current song
            let pos = original.firstIndex(of: cur.id) ?? -1
            let after = pos >= 0 ? Array(original.dropFirst(pos + 1)) : []
            queue = Array(queue.prefix(i + 1)).filter { !recommended.contains($0) || $0 == cur.id } + after
            index = queue.firstIndex(of: cur.id) ?? 0
            recommended = []
            store?.showToast(tr("Τυχαία σειρά: ανενεργή"))
        }
        saveState()
    }

    func cycleRepeat() {
        if jamHook?.jamActive == true {
            store?.showToast(tr("Στο Jam παίζει η ουρά του Jam"))
            return
        }
        repeatMode = repeatMode == .off ? .all : (repeatMode == .all ? .one : .off)
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
    }

    /// Smart Shuffle keeps going: near the end of the queue, more similar songs are added.
    private func growSmartIfNeeded(force: Bool = false) {
        guard let i = index, let lib = store?.library else { return }
        guard force || queue.count - i <= 3 else { return }
        let base = (original.isEmpty ? Array(queue.suffix(20)) : original).compactMap { lib.byId[$0] }
        if !original.isEmpty {
            // a new round: the list again in a new order, with new similar songs mixed in
            // the songs queued before count, so none of them comes back within 4 songs
            let hist = played(until: queue.count - 1, lib)
            let round = smartMix(SmartShuffle.order(base, taste, history: hist), base: base, history: hist, exclude: Set(queue))
            queue += round.map { $0.id }
            return
        }
        let recs = SmartShuffle.recommend(base: base, lib: lib, taste: taste, n: 10, exclude: Set(queue))
        guard !recs.isEmpty else { return }
        recommended.formUnion(recs.map { $0.id })
        seenRecs = Array((recs.map { $0.id } + seenRecs).prefix(300))
        queue += SmartShuffle.order(recs, taste, history: played(until: queue.count - 1, lib)).map { $0.id }
    }

    /* ---------------- Jam ---------------- */

    /// Plays what the Jam plays (SocialStore passes the expected position); sends nothing back.
    func jamApply(trackId: String?, queue upcoming: [String], position: Double, playing: Bool) {
        jamApplying = true
        defer { jamApplying = false }
        guard let trackId else {
            if isPlaying { pause() }
            return
        }
        let want = [trackId] + Array(upcoming.prefix(500))
        if current?.id != trackId || player.currentItem == nil {
            contextName = "Jam"
            original = []
            recommended = []
            queue = want
            load(0, autoplay: playing, at: max(0, position))
            if !playing {
                player.pause()
                isPlaying = false
                updateNowPlaying()
            }
            return
        }
        if queue != want { queue = want }
        if index != 0 { index = 0 }
        let now = player.currentTime().seconds
        if !loading, now.isFinite, abs(now - position) > 1.5 { seek(position) }
        if playing && !isPlaying { play() } else if !playing && isPlaying { pause() }
    }

    /// Left the Jam: keep playing the current song alone.
    func jamEnded() {
        jamLocked = false
        jamOn = false
        if contextName == "Jam" { contextName = "" }
        saveState()
    }

    /* ---------------- sleep timer ---------------- */

    func sleep(minutes: Int?) {
        sleepTask?.cancel()
        sleepEndOfTrack = false
        sleepAt = nil
        guard let m = minutes else { return }
        if m == 0 {
            sleepEndOfTrack = true
            store?.showToast(tr("Η μουσική θα σταματήσει στο τέλος του τραγουδιού"))
            return
        }
        sleepAt = Date().addingTimeInterval(Double(m) * 60)
        store?.showToast(tr("Η μουσική θα σταματήσει σε \(m) λεπτά"))
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(m) * 60_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pause()
            self.sleepAt = nil
            self.store?.showToast(tr("Χρονοδιακόπτης ύπνου: η μουσική σταμάτησε"))
        }
    }

    /* ---------------- progress + listens ---------------- */

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        position = t
        if isPlaying, let last = lastTick, t > last, t - last < 2 {
            listenedMs += Int64((t - last) * 1000)
        }
        lastTick = isPlaying ? t : nil
        if Int(t) % 10 == 0 { saveState() }
        // crossfade: start the next song this many seconds before the end
        if crossfade > 0, isPlaying, fadeTask == nil, jamHook?.jamActive != true, !sleepEndOfTrack, repeatMode != .one,
           let i = index, i + 1 < queue.count, duration > crossfade * 2 + 2, t >= duration - crossfade {
            next(fade: crossfade)
        }
    }

    private func finishListen() {
        guard let id = listenTrack else { return }
        listenTrack = nil
        let l = Listen(trackId: id, listenedMs: listenedMs, startedAt: listenStarted, tzOffset: TimeZone.current.secondsFromGMT() / 60)
        listenedMs = 0
        store?.addListen(l)
    }

    /* ---------------- resume after the app was closed ---------------- */

    private struct Saved: Codable {
        var queue: [String]
        var index: Int
        var position: Double
        var context: String
        var original: [String]
    }

    private func saveState() {
        guard jamHook?.jamActive != true, let i = index, !queue.isEmpty else { return }
        let s = Saved(queue: Array(queue.prefix(2000)), index: min(i, 1999), position: position, context: contextName, original: Array(original.prefix(2000)))
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: "queueState")
    }

    private func restore() {
        guard index == nil, let d = UserDefaults.standard.data(forKey: "queueState"), let s = try? JSONDecoder().decode(Saved.self, from: d), s.queue.indices.contains(s.index) else { return }
        queue = s.queue
        original = s.original
        contextName = s.context
        index = s.index
        position = s.position
        duration = store?.library.byId[s.queue[s.index]]?.duration ?? 0
        updateNowPlaying()
    }

    /// Called once the library is loaded (the saved queue needs track info).
    func libraryReady() {
        if let t = current, duration == 0 { duration = t.duration }
        if index != nil && player.currentItem == nil { updateNowPlaying() }
    }
}

/// The Jam side of the player (SocialStore): while `jamActive`, transport goes through it.
@MainActor
protocol PlayerJamHook: AnyObject {
    var jamActive: Bool { get }
    var jamCanControl: Bool { get }
    /// A controller played / paused / seeked here: send it to the Jam.
    func jamLocalChange()
    /// The song ended, or Next was pressed: ask the Jam for the next song.
    func jamNext(from trackId: String?)
    /// Picking songs: this one now, the rest becomes the Jam queue.
    func jamPick(_ ids: [String], start: Int)
    /// "Add to queue" / "Play next" go to the Jam queue (everyone may).
    func jamEnqueue(_ ids: [String], next: Bool)
    /// Shows "Only the Jam admin controls playback".
    func jamDenied()
}
