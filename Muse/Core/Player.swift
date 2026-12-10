import AppKit
import AVFoundation
import Foundation
import MediaPlayer
import QuartzCore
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
    private var inJam: Bool { jamHook?.jamActive == true }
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
        store?.pushPrefs()
    }

    /// Apply account playback prefs without reshuffling the live queue or pushing back.
    func applyAccountPrefs(shuffle: Int?, repeatMode: Int?, crossfade: Int?) {
        if let s = shuffle, let m = Shuffle(rawValue: s), m != self.shuffle {
            self.shuffle = m
            UserDefaults.standard.set(m.rawValue, forKey: "shuffle")
        }
        if let r = repeatMode, let m = Repeat(rawValue: r), m != self.repeatMode {
            self.repeatMode = m
            UserDefaults.standard.set(m.rawValue, forKey: "repeat")
        }
        if let c = crossfade {
            let v = max(0, min(12, Double(c)))
            if v != self.crossfade {
                self.crossfade = v
                UserDefaults.standard.set(v, forKey: "crossfade")
            }
        }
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
        c.likeCommand.localizedTitle = tr("Μου αρέσει")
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

    /// Discord status follows the player: song, artist, cover, seek position. With a linked Discord
    /// account the server hands out a token and the status shows even with the Discord app closed;
    /// otherwise the Discord app's local socket is used (see Discord.swift).
    func refreshDiscord() {
        syncServerNowPlaying()
        let st = store
        guard st?.discordStatusOn ?? true, st?.user != nil else {
            DiscordStatus.clear()
            return
        }
        guard let t = current else {
            DiscordStatus.clear()
            return
        }
        let abs = { (u: String?) -> String? in
            guard let u else { return nil }
            return u.hasPrefix("http") ? u : API.base + (u.hasPrefix("/") ? u : "/" + u)
        }
        let names = t.artistList.isEmpty ? [t.artist] : t.artistList
        DiscordStatus.set(DiscordNowPlaying(
            title: t.title,
            artist: t.artist,
            album: t.album,
            coverURL: abs(t.publicCoverUrl),
            logoURL: "https://api.usemuse.space/app/logo.png?v=2",
            songURL: ShareLinks.track(t).absoluteString,
            artistURL: (names.first.map { ShareLinks.artist($0) })?.absoluteString,
            position: position,
            duration: duration > 0 ? duration : t.duration,
            paused: !isPlaying
        ))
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

    /// "Song radio": the song, then the same artist, same genre and the rest (the same 30-song mix as
    /// the PC / Android), plus a couple of dozen similar songs after it.
    func startRadio(_ seed: Track) {
        guard let lib = store?.library else { return }
        var same = lib.tracks.filter { $0.id != seed.id && SmartShuffle.artistOf($0) == SmartShuffle.artistOf(seed) }.shuffled()
        var genre = lib.tracks.filter { $0.id != seed.id && SmartShuffle.artistOf($0) != SmartShuffle.artistOf(seed) && !seed.genre.isEmpty && $0.genre == seed.genre }.shuffled()
        var other = lib.tracks.filter { $0.id != seed.id && SmartShuffle.artistOf($0) != SmartShuffle.artistOf(seed) && $0.genre != seed.genre }.shuffled()
        if store?.offline == true {
            let ok = { (t: Track) in Downloads.shared.has(t.id) }
            same = same.filter(ok); genre = genre.filter(ok); other = other.filter(ok)
        }
        let mix = (Array(same.prefix(8)) + Array(genre.prefix(14)) + Array(other.prefix(8))).shuffled().prefix(30)
        let ids = [seed.id] + mix.map(\.id)
        guard !ids.isEmpty else { return }
        // starts from the song itself, shuffle off (order matters)
        shuffle = .off
        play(ids: ids, start: 0, context: tr("Ραδιόφωνο: \(seed.title)"))
        if store?.radio == true {
            _ = extendAutoplay(force: true)
        }
        store?.showToast(tr("Ραδιόφωνο με βάση το «\(seed.title)»"))
    }

    /// Plays `ids` starting at `start` (nil = from a random song when shuffle is on).
    func play(ids: [String], start: Int? = 0, context: String) {        if inJam {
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
        ensureAutoplayAhead()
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
        store?.showToast(tr("Προστέθηκε στην ουρά"))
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
        guard let item = makeItem(t) else { return }
        index = i
        position = at
        duration = t.duration
        observeItem(item)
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

    /// A player item for a song: downloaded songs play from the device (offline, no data), everything
    /// else streams. EQ attached; the time-domain stretch keeps the pitch when a Jam nudges the speed.
    private func makeItem(_ t: Track) -> AVPlayerItem? {
        guard let url = Downloads.shared.localURL(t.id) ?? API.shared.streamURL(t, low: API.shared.dataSaver) else { return nil }
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 30
        item.audioTimePitchAlgorithm = .timeDomain
        Equalizer.attach(to: item)
        return item
    }

    /// End / failure / status events of the song now playing.
    private func observeItem(_ item: AVPlayerItem) {
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended() }
        }
        // the stream broke off mid-song: go on with the next one instead of going quiet
        if let o = failObserver { NotificationCenter.default.removeObserver(o) }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.next(fade: 0) }
        }
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] it, _ in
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
    }

    func play() {
        if jamDenied() { return }
        if inJam {
            // everyone starts together at the server's anchor (the sync loop starts this player)
            jamHook?.jamLocalChange(playing: true, positionMs: nil)
            return
        }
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
        defer { if inJam { jamHook?.jamLocalChange(playing: false, positionMs: nil) } }
        finishFade()
        if inJam {
            jamCancelStart()
            jamCancelSwitch()
        }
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
        if inJam {
            // the slider shows it now; playback moves with the Jam's new anchor
            position = s
            jamHook?.jamLocalChange(playing: nil, positionMs: s * 1000)
            return
        }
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
        let auto = fade == 0.0 // natural end / seamless advance
        if auto { ensureAutoplayAhead() }
        if i + 1 < queue.count {
            load(i + 1, autoplay: true, fade: fade ?? skipFade)
        } else if repeatMode == .all, !original.isEmpty {
            play(ids: original, start: shuffle == .off ? 0 : nil, context: contextName)
        } else if shuffle == .smart, store?.radio == true {
            // Radio off: the Smart Shuffle rounds stop too, so the queue really ends
            growSmartIfNeeded(force: true)
            if i + 1 < queue.count { load(i + 1, autoplay: true) } else if extendAutoplay() {
                load(i + 1, autoplay: true)
            } else { pause() }
        } else if extendAutoplay() {
            // Spotify-style: never stop ? similar songs keep playing
            load(i + 1, autoplay: true, fade: fade ?? skipFade)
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
            // the Jam moves on for everyone (normally already announced ~6 s ahead); never advance locally
            jamHook?.jamTrackEnded(current?.id)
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
        store?.pushPrefs()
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
        store?.pushPrefs()
    }

    /// Smart Shuffle keeps going: near the end of the queue, more similar songs are added.
    private func growSmartIfNeeded(force: Bool = false) {
        guard store?.radio == true else { return } // Radio off: Smart Shuffle stops adding songs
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

    /// Near the end of any queue, append similar songs early (Smart Shuffle has its own growth).
    private func ensureAutoplayAhead() {
        guard store?.radio == true, shuffle != .smart, let i = index else { return }
        guard queue.count - i <= 4 else { return }
        _ = extendAutoplay()
    }

    /// Spotify-style continuous play: append ~25 similar tracks so listening never runs dry.
    /// `force`: a song radio the user asked for — plays even with Radio off (but nothing more is added after).
    @discardableResult
    private func extendAutoplay(force: Bool = false) -> Bool {
        guard force || store?.radio == true else { return false } // Radio off: the queue ends and playback stops
        guard let lib = store?.library else { return false }
        var seeds = (original.isEmpty ? Array(queue.suffix(40)) : Array(original.suffix(40))).compactMap { lib.byId[$0] }
        if seeds.isEmpty, let c = current { seeds = [c] }
        guard !seeds.isEmpty else { return false }
        let offline = store?.offline == true
        var recs = SmartShuffle.recommend(base: seeds, lib: lib, taste: taste, n: 50, exclude: Set(queue))
        if offline { recs = recs.filter { Downloads.shared.has($0.id) } }
        if recs.count < 12 {
            let have = Set(queue).union(recs.map(\.id))
            let heard = Set(taste.recent)
            let fill = lib.tracks.filter { !have.contains($0.id) && (!offline || Downloads.shared.has($0.id)) }
            let unheard = fill.filter { !heard.contains($0.id) }.shuffled()
            let heardOnes = fill.filter { heard.contains($0.id) }.shuffled()
            recs += (unheard + heardOnes).prefix(25 - recs.count)
        }
        let picks = Array(recs.prefix(25))
        guard !picks.isEmpty else { return false }
        let ordered = SmartShuffle.order(picks, taste, history: played(until: max(0, queue.count - 1), lib))
        recommended.formUnion(ordered.map(\.id))
        seenRecs = Array((ordered.map(\.id) + seenRecs).prefix(300))
        original += ordered.map(\.id)
        queue += ordered.map(\.id)
        saveState()
        return true
    }

    /* ---------------- Jam sync (SocialStore drives it every 100 ms) ---------------- */
    // In a Jam the player never moves on by itself: one song at a time, no crossfade, no repeat.
    // Starts are scheduled on the host clock (preroll + setRate(_:time:atHostTime:)), drift is fixed
    // with tiny speed changes (pitch kept), and the next song waits, primed, on the other AVPlayer.

    /// Jam control is on: AVPlayer doesn't wait to minimize stalling (needed for host-time starts).
    private var jamSync = false
    /// A scheduled start is being primed (seek + preroll).
    private var jamStarting = false
    private var jamSeeking = false
    /// No drift judging before this (CACurrentMediaTime seconds): a start or seek is settling.
    private var jamHoldUntil: CFTimeInterval = 0
    /// Bumped to cancel a pending start.
    private var jamToken = 0
    /// The Jam's next song, buffered on the other player.
    private var jamPreloaded: (id: String, item: AVPlayerItem)?
    private var jamSwitchTask: Task<Void, Never>?
    private var jamSwitchKey: String?
    /// The pending gapless switch has its host-time start set on the other player.
    private var jamSwitchArmed = false

    /// A start or a seek is settling: don't judge drift now.
    var jamBusy: Bool { jamStarting || jamSeeking || CACurrentMediaTime() < jamHoldUntil }
    /// The song loaded on the active player (nil = none).
    var jamLoadedId: String? { player.currentItem == nil ? nil : current?.id }
    /// The song a pending gapless switch will start.
    var jamSwitchingTo: String? { jamSwitchTask == nil ? nil : jamPreloaded?.id }
    /// The active player's position in ms (nil while unknown).
    var jamPositionMs: Double? {
        let s = player.currentTime().seconds
        return s.isFinite ? s * 1000 : nil
    }
    /// The active player's rate (0 = paused / stalled / ended).
    var jamRate: Double { Double(player.rate) }
    /// The active player is really playing (not paused, not buffering).
    var jamRunning: Bool { player.timeControlStatus == .playing }
    /// The loaded song's length in ms (the file's own once known).
    var jamDurationMs: Double { duration * 1000 }

    private func jamSyncOn() {
        guard !jamSync else { return }
        jamSync = true
        finishFade()
        for p in players { p.automaticallyWaitsToMinimizeStalling = false }
    }

    /// Host-clock time of a server time (ms), via the Jam clock sync.
    private func jamHostTime(_ serverMs: Double) -> CMTime {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let delta = (serverMs - (jamHook?.jamServerNowMs() ?? serverMs)) / 1000
        return CMTimeAdd(now, CMTime(seconds: delta, preferredTimescale: 1_000_000_000))
    }

    private func secondsUntil(_ host: CMTime) -> Double {
        CMTimeGetSeconds(CMTimeSubtract(host, CMClockGetTime(CMClockGetHostTimeClock())))
    }

    /// Cancels a scheduled start that is still being primed.
    func jamCancelStart() {
        jamToken &+= 1
        if jamStarting { player.cancelPendingPrerolls() }
        jamStarting = false
        jamHoldUntil = 0
    }

    private func jamCancelSwitch() {
        jamSwitchTask?.cancel()
        jamSwitchTask = nil
        jamSwitchKey = nil
        let other = players[1 - active]
        if let pre = jamPreloaded, other.currentItem === pre.item {
            other.cancelPendingPrerolls()
            // an armed host-time start must not fire
            if other.rate != 0 { other.pause() }
        }
        jamSwitchArmed = false
    }

    /// Jam paused (or no song): stop at once.
    func jamHold() {
        jamSyncOn()
        jamCancelStart()
        jamCancelSwitch()
        if player.rate != 0 { player.pause() }
        if isPlaying {
            isPlaying = false
            updateNowPlaying()
        }
    }

    /// Loads the Jam's song paused at `atMs` (the preloaded one when it is that song: no wait).
    /// Starting it is up to the sync loop (`jamStart`).
    func jamLoad(_ t: Track, queue upcoming: [String], atMs: Double) {
        jamSyncOn()
        jamCancelStart()
        jamCancelSwitch()
        contextName = "Jam"
        original = []
        recommended = []
        queue = [t.id] + Array(upcoming.prefix(500))
        player.pause()
        if let pre = jamPreloaded, pre.id == t.id, pre.item.status != .failed, players[1 - active].currentItem === pre.item {
            let old = player
            active = 1 - active
            old.replaceCurrentItem(with: nil)
            jamPreloaded = nil
            player.pause()
            player.volume = Float(volume)
            jamAdopt(t, item: pre.item)
            if abs((jamPositionMs ?? 0) - atMs) > 5 { jamSeek(atMs) }
        } else {
            load(0, autoplay: false, at: max(0, atMs) / 1000)
            player.pause()
        }
        if isPlaying {
            isPlaying = false
            updateNowPlaying()
        }
    }

    /// The Jam queue changed (same song).
    func jamSetQueue(_ trackId: String, _ upcoming: [String]) {
        let want = [trackId] + Array(upcoming.prefix(500))
        if queue != want { queue = want }
        if index != 0 { index = 0 }
    }

    /// Keeps the Jam's next song buffered on the other player, so the switch is instant.
    func jamPreload(_ t: Track) {
        jamSyncOn()
        let other = players[1 - active]
        if let pre = jamPreloaded, pre.id == t.id, pre.item.status != .failed, other.currentItem === pre.item { return }
        guard jamSwitchTask == nil, fadingOut == nil, let item = makeItem(t) else { return }
        other.pause()
        other.volume = Float(volume)
        other.replaceCurrentItem(with: item)
        jamPreloaded = (id: t.id, item: item)
    }

    /// Starts the active player at song time `itemMs` exactly at server time `atServerMs`: precise seek,
    /// preroll, then `setRate(1, time:, atHostTime:)`. The host time is worked out once the media is
    /// primed. If priming fails or ends too late it just plays and the sync loop corrects the rest.
    /// Returns false when the song isn't ready yet (the loop tries again).
    @discardableResult
    func jamStart(itemMs: Double, atServerMs: Double) -> Bool {
        jamSyncOn()
        let p = player
        guard let item = p.currentItem, item.status == .readyToPlay, p.status == .readyToPlay else { return false }
        jamCancelStart()
        jamStarting = true
        let token = jamToken
        if p.rate != 0 { p.pause() }
        let at = CMTime(seconds: max(0, itemMs) / 1000, preferredTimescale: 44100)
        let go: () -> Void = { [weak self] in
            p.preroll(atRate: 1) { ok in
                Task { @MainActor in
                    guard let self, token == self.jamToken, p === self.player, p.currentItem === item else { return }
                    self.jamStarting = false
                    p.automaticallyWaitsToMinimizeStalling = false
                    let host = self.jamHostTime(atServerMs)
                    let lead = self.secondsUntil(host)
                    if ok && lead > 0.004 {
                        p.setRate(1, time: at, atHostTime: host)
                        self.jamHoldUntil = CACurrentMediaTime() + lead + 0.35
                    } else {
                        p.play()
                        self.jamHoldUntil = CACurrentMediaTime() + 0.4
                    }
                    self.isPlaying = true
                    self.updateNowPlaying()
                }
            }
        }
        let cur = p.currentTime().seconds
        if cur.isFinite && abs(cur - at.seconds) < 0.002 {
            go()
        } else {
            p.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
                Task { @MainActor in
                    guard let self, token == self.jamToken else { return }
                    if done { go() } else { self.jamStarting = false }
                }
            }
        }
        position = at.seconds
        return true
    }

    /// Hard correction: exact seek (while playing or paused), then a settle time before judging again.
    func jamSeek(_ ms: Double) {
        jamSyncOn()
        guard player.currentItem != nil else { return }
        jamSeeking = true
        player.seek(to: CMTime(seconds: max(0, ms) / 1000, preferredTimescale: 44100), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.jamSeeking = false
                self.jamHoldUntil = CACurrentMediaTime() + 0.4
            }
        }
        position = max(0, ms) / 1000
    }

    /// Soft correction: a speed a few percent off 1 (only while playing).
    func jamSetRate(_ r: Double) {
        guard player.rate != 0 else { return }
        let f = Float(r)
        if abs(player.rate - f) > 0.0005 { player.rate = f }
    }

    /// Gapless switch at a future anchor: the old song plays on, the next one (preloaded on the other
    /// player) is primed about a second ahead and starts at the anchor's host time; then the players
    /// swap roles. `key` identifies the anchor (a new one reschedules).
    func jamScheduleSwitch(_ t: Track, queue upcoming: [String], itemMs: Double, atServerMs: Double, key: String) {
        if jamSwitchKey == key && jamSwitchTask != nil { return }
        jamSyncOn()
        jamCancelSwitch()
        jamPreload(t)
        guard let pre = jamPreloaded, pre.id == t.id else { return }
        jamSwitchKey = key
        let next = players[1 - active]
        let item = pre.item
        let at = CMTime(seconds: max(0, itemMs) / 1000, preferredTimescale: 44100)
        jamSwitchTask = Task { @MainActor [weak self] in
            var primed = false
            while !Task.isCancelled {
                guard let self else { return }
                let lead = self.secondsUntil(self.jamHostTime(atServerMs))
                if lead <= 0 { break }
                if !primed, lead < 1.2, item.status == .readyToPlay, next.status == .readyToPlay {
                    primed = true
                    self.jamArm(next, item: item, at: at, atServerMs: atServerMs, key: key)
                }
                try? await Task.sleep(nanoseconds: UInt64(min(max(lead, 0.001), 0.05) * 1_000_000_000))
            }
            guard let self, !Task.isCancelled, self.jamSwitchKey == key else { return }
            self.jamFinishSwitch(t, queue: upcoming, item: item, next: next)
        }
    }

    private func jamArm(_ p: AVPlayer, item: AVPlayerItem, at: CMTime, atServerMs: Double, key: String) {
        let go: () -> Void = { [weak self] in
            p.preroll(atRate: 1) { ok in
                Task { @MainActor in
                    guard let self, ok, self.jamSwitchKey == key, p.currentItem === item, p !== self.player else { return }
                    let host = self.jamHostTime(atServerMs)
                    guard self.secondsUntil(host) > 0.004 else { return }
                    p.automaticallyWaitsToMinimizeStalling = false
                    p.setRate(1, time: at, atHostTime: host)
                    self.jamSwitchArmed = true
                }
            }
        }
        let cur = p.currentTime().seconds
        if cur.isFinite && abs(cur - at.seconds) < 0.002 {
            go()
        } else {
            p.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero) { done in
                Task { @MainActor in
                    if done { go() }
                }
            }
        }
    }

    /// The anchor time came: the next song is playing (or starts now if it wasn't primed in time);
    /// the old player stops and the roles swap.
    private func jamFinishSwitch(_ t: Track, queue upcoming: [String], item: AVPlayerItem, next: AVPlayer) {
        jamSwitchTask = nil
        jamSwitchKey = nil
        guard next === players[1 - active], next.currentItem === item else { return }
        if !jamSwitchArmed {
            next.cancelPendingPrerolls()
            next.automaticallyWaitsToMinimizeStalling = false
            next.play()
        }
        jamSwitchArmed = false
        let old = player
        active = 1 - active
        old.pause()
        old.replaceCurrentItem(with: nil)
        jamPreloaded = nil
        player.volume = Float(volume)
        queue = [t.id] + Array(upcoming.prefix(500))
        isPlaying = true
        if loading { loading = false }
        jamAdopt(t, item: item)
        jamHoldUntil = CACurrentMediaTime() + 0.4
    }

    /// Bookkeeping when a ready item becomes the playing song (no reload).
    private func jamAdopt(_ t: Track, item: AVPlayerItem) {
        finishListen()
        index = 0
        let d = item.duration.seconds
        duration = d.isFinite && d > 0 ? d : t.duration
        let p = item.currentTime().seconds
        position = p.isFinite ? max(0, p) : 0
        observeItem(item)
        stuckChecks = 0
        lastCheckPos = -1
        changeCount &+= 1
        listenTrack = t.id
        listenStarted = Int64(Date().timeIntervalSince1970 * 1000)
        listenedMs = 0
        lastTick = nil
        store?.notePlayed(t)
        updateNowPlaying()
    }

    /// Left the Jam: keep playing the current song alone.
    func jamEnded() {
        jamLocked = false
        jamOn = false
        if contextName == "Jam" { contextName = "" }
        if jamSync {
            jamCancelStart()
            jamCancelSwitch()
            let other = players[1 - active]
            if let pre = jamPreloaded, other.currentItem === pre.item { other.replaceCurrentItem(with: nil) }
            jamPreloaded = nil
            jamSync = false
            if player.rate != 0 && player.rate != 1 { player.rate = 1 }
            for p in players { p.automaticallyWaitsToMinimizeStalling = true }
        }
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
    /// A controller pressed play / pause / seek here: send it to the Jam (nil = unchanged).
    func jamLocalChange(playing: Bool?, positionMs: Double?)
    /// Next was pressed, or the song failed: ask the Jam for the next song now.
    func jamNext(from trackId: String?)
    /// The local song really ended (the Jam was normally told ~6 s ahead; this is the fallback).
    func jamTrackEnded(_ trackId: String?)
    /// The server clock now (ms), from the Jam clock sync.
    func jamServerNowMs() -> Double
    /// Picking songs: this one now, the rest becomes the Jam queue.
    func jamPick(_ ids: [String], start: Int)
    /// "Add to queue" / "Play next" go to the Jam queue (everyone may).
    func jamEnqueue(_ ids: [String], next: Bool)
    /// Shows "Only the Jam admin controls playback".
    func jamDenied()
}
