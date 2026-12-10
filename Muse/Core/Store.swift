import AppKit
import AuthenticationServices
import Foundation
import SwiftUI

/// Everything the app knows about the signed-in user: library, playlists, likes, follows.
/// Changes are applied locally at once and sent to the server; other devices' changes come in
/// through a cheap /me/state poll (ETag), like the desktop and Android apps.
@MainActor
final class Store: ObservableObject {
    enum Phase { case starting, signedOut, signedIn }

    @Published var phase: Phase = .starting
    @Published var user: User?
    @Published var library = Library.empty
    @Published var playlists: [Playlist] = []
    /// Most recently liked first.
    @Published var liked: [String] = [] {
        didSet { likedSet = Set(liked) }
    }
    /// Same ids as a set: every song row asks isLiked, so it must not scan the whole list.
    private var likedSet = Set<String>()
    @Published var followed: [String] = []
    @Published var saved: [Playlist] = []
    @Published var charts: [Playlist] = []
    @Published var avatarUrl: String?
    @Published var loadingLibrary = false
    @Published var offline = false
    /// Offline mode switched on by hand: only downloads play, nothing goes to the server.
    @Published var offlineForced = UserDefaults.standard.bool(forKey: "offline_forced")
    /// Data saver: streams in 128 kbps; downloads stay in full quality.
    @Published var dataSaver = UserDefaults.standard.bool(forKey: "data_saver") {
        didSet { API.shared.dataSaver = dataSaver }
    }
    /// Radio (continuous play): ON by default ? the music never stops, similar songs keep coming.
    @Published var radio = UserDefaults.standard.object(forKey: "radio") as? Bool ?? true

    /// Discord account linked for status: nil = unknown, "" = not linked, else the Discord username ("-" if none).
    @Published var discordLinked: String? = nil
    @Published var discordLinking = false
    /// Prentzas ID linked: nil = unknown, false = not linked, true = linked.
    @Published var prentzasLinked: Bool? = nil
    @Published var prentzasLinking = false

    /// The app's player (set by Player.attach), for the Discord status.
    weak var player: Player?

    /// Discord status from the iPhone (needs a linked Discord account).
    @Published var discordStatusOn = UserDefaults.standard.object(forKey: "discord_status") as? Bool ?? true
    private var discordTask: Task<Void, Never>?

    func refreshDiscordLink() async {
        guard user != nil, !offline, let o = try? await api.discordStatus() else { return }
        let on = (o["status"] as? Bool) == true
        discordLinked = on ? ((o["username"] as? String) ?? "-") : ""
        if on && discordStatusOn { startDiscordToken() }
    }

    /// Token for the status, refreshed every 12 h (the server refreshes it with Discord).
    func startDiscordToken() {
        discordTask?.cancel()
        discordTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let (_, tok) = await self.api.discordToken() {
                    DiscordStatus.setToken(appId: DiscordPresence.appID, token: tok)
                    self.player?.refreshDiscord()
                } else {
                    // not linked (or revoked on Discord's side): the app's local socket still works
                    DiscordStatus.clearToken()
                    self.player?.refreshDiscord()
                }
                try? await Task.sleep(nanoseconds: 12 * 3600 * 1_000_000_000)
            }
        }
    }

    func setDiscordStatus(_ on: Bool) {
        discordStatusOn = on
        defaults.set(on, forKey: "discord_status")
        if on {
            if let l = discordLinked, !l.isEmpty { startDiscordToken() }
        } else {
            discordTask?.cancel()
            DiscordStatus.clear()
        }
        pushPrefs()
    }

    /// "Link Discord account": the browser opens, then we wait for the answer (up to 5 minutes).
    func linkDiscord(open: @escaping (URL) -> Void) {
        guard !offline else { showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά.")); return }
        Task {
            let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            guard let url = try? await api.discordLink(id) else { showToast(tr("Η σύνδεση με Discord δεν ολοκληρώθηκε. Δοκίμασε ξανά.")); return }
            discordLinking = true
            defer { discordLinking = false }
            open(url)
            for _ in 0..<150 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let r = try? await api.discordLinkPoll(id) else { continue }
                if (r["linked"] as? Bool) == true {
                    discordLinked = (r["username"] as? String) ?? "-"
                    if discordStatusOn { startDiscordToken() }
                    showToast(tr("Ο λογαριασμός Discord συνδέθηκε. Το status σου φαίνεται και με κλειστό το Discord."))
                } else {
                    showToast(tr("Η σύνδεση με Discord δεν ολοκληρώθηκε. Δοκίμασε ξανά."))
                }
                return
            }
        }
    }

    func unlinkDiscord() {
        discordTask?.cancel()
        DiscordStatus.clear()
        discordLinked = ""
        Task {
            if (try? await api.discordUnlink()) != nil { showToast(tr("Ο λογαριασμός Discord αποσυνδέθηκε")) }
        }
    }

    func refreshPrentzasLink() async {
        guard user != nil, !offline, let o = try? await api.prentzasStatus() else { return }
        prentzasLinked = (o["linked"] as? Bool) == true
    }

    /// "Link Prentzas ID": the browser opens, then we wait for the answer (up to 5 minutes).
    func linkPrentzas(open: @escaping (URL) -> Void) {
        guard !offline else { showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά.")); return }
        Task {
            let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            guard let url = try? await api.prentzasLink(id) else { showToast(tr("Η σύνδεση με Prentzas ID δεν ολοκληρώθηκε. Δοκίμασε ξανά.")); return }
            prentzasLinking = true
            defer { prentzasLinking = false }
            open(url)
            for _ in 0..<150 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let r = try? await api.prentzasLinkPoll(id) else { continue }
                if (r["linked"] as? Bool) == true {
                    prentzasLinked = true
                    showToast(tr("Το Prentzas ID συνδέθηκε"))
                } else {
                    showToast(tr("Η σύνδεση με Prentzas ID δεν ολοκληρώθηκε. Δοκίμασε ξανά."))
                }
                return
            }
        }
    }

    func unlinkPrentzas() {
        prentzasLinked = false
        Task {
            if (try? await api.prentzasUnlink()) != nil { showToast(tr("Το Prentzas ID αποσυνδέθηκε")) }
        }
    }

    func setDataSaver(_ on: Bool) {
        dataSaver = on
        defaults.set(on, forKey: "data_saver")
        showToast(on ? tr("Εξοικονόμηση δεδομένων: ενεργή. Τα τραγούδια παίζουν σε 128 kbps (από το επόμενο τραγούδι)") : tr("Εξοικονόμηση δεδομένων: ανενεργή. Τα τραγούδια παίζουν στην αρχική ποιότητα"))
        pushPrefs()
    }

    /// Radio: the user's choice, synced to the account so every device follows it (default ON).
    func setRadio(_ on: Bool) {
        radio = on
        defaults.set(on, forKey: "radio")
        showToast(on ? tr("Ραδιόφωνο: ενεργό. Όταν τελειώσει η ουρά, συνεχίζει με παρόμοια τραγούδια") : tr("Ραδιόφωνο: ανενεργό. Η μουσική σταματάει όταν τελειώσει η ουρά"))
        pushPrefs()
    }

    func setOfflineForced(_ on: Bool) {
        offlineForced = on
        defaults.set(on, forKey: "offline_forced")
        if on {
            offline = true
            showToast(Downloads.shared.count == 0 ? tr("Offline mode: δεν έχεις κατεβάσει ακόμα τραγούδια") : tr("Offline mode: παίζουν μόνο τα κατεβασμένα τραγούδια"))
        } else {
            showToast(tr("Σύνδεση…"))
            Task { await loadLibrary(); startSync() }
        }
    }
    @Published var toast: String?
    @Published var recentAlbums: [String] = []
    @Published var recentTracks: [String] = []
    @Published var plays: [String: Int] = [:]
    /// Global stream counts for artist / album pages (Spotify-style).
    @Published var streams: [String: Int64] = [:]
    private var streamsV: Int64 = 0
    @Published var lang: String = L10n.lang
    @Published var theme = ThemePref()
    /// A newer Mac version published on the server (data/updates/macos.json).
    @Published var update: MacRelease?

    let api = API.shared
    private var etag = ""
    private var libVersion = ""
    private var lastLocal = Date.distantPast
    private var syncTask: Task<Void, Never>?
    /// Consecutive connectivity failures before entering offline mode.
    private var netFails = 0
    private func clearNetFails() { netFails = 0 }
    private func noteNetFail() -> Bool { netFails += 1; return netFails >= 2 }
    private var toastTask: Task<Void, Never>?
    private var lyricsCache: [String: Lyrics?] = [:]
    @Published var artistInfo: [String: ArtistInfo] = [:]
    private let defaults = UserDefaults.standard

    init() {
        recentAlbums = defaults.stringArray(forKey: "recentAlbums") ?? []
        recentTracks = defaults.stringArray(forKey: "recentTracks") ?? []
        plays = (defaults.dictionary(forKey: "plays") as? [String: Int]) ?? [:]
        if let d = defaults.data(forKey: "theme"), let t = try? JSONDecoder().decode(ThemePref.self, from: d) {
            theme = t
        }
        Theme.pref = theme
    }

    /* ---------------- session ---------------- */

    func boot() async {
        API.shared.dataSaver = dataSaver
        guard api.token != nil else {
            phase = .signedOut
            return
        }
        // Start from the cached library so the app opens instantly (also offline).
        if let cached = loadCache() {
            user = cached.user
            Downloads.shared.signedIn(cached.user.id)
            apply(cached.state)
            library = Library(cached.tracks)
            phase = .signedIn
            if offlineForced {
                offline = true
                startSync()
                return
            }
        }
        do {
            let me = try await api.me()
            user = me
            Downloads.shared.signedIn(me.id)
            phase = .signedIn
            await loadLibrary()
        } catch {
            if error.isUnauthorized {
                signOutLocal()
            } else if error.isNetwork, user != nil {
                offline = true
                startSync()
            } else if user != nil {
                // Cached session stays online; server/parse errors are not "offline".
                startSync()
                showToast(tr("Δεν ήταν δυνατή η σύνδεση με τον server"))
            } else {
                phase = .signedOut
                showToast(tr("Δεν ήταν δυνατή η σύνδεση με τον server"))
            }
        }
    }

    func signedIn(_ auth: Auth) async {
        if let t = auth.token { api.token = t }
        user = auth.user
        Downloads.shared.signedIn(auth.user.id)
        phase = .signedIn
        await loadLibrary()
        // Linked Discord token/status: refresh on sign-in (Settings also refreshes; startDiscordToken cancels any prior loop).
        await refreshDiscordLink()
    }

    func logout() {
        let old = api.token
        signOutLocal()
        Task { await api.logout(old) }
    }

    private func signOutLocal() {
        syncTask?.cancel()
        discordTask?.cancel()
        DiscordStatus.clear()
        discordLinked = nil
        prentzasLinked = nil
        api.token = nil
        user = nil
        library = .empty
        playlists = []
        liked = []
        followed = []
        saved = []
        charts = []
        etag = ""
        libVersion = ""
        try? FileManager.default.removeItem(at: cacheURL)
        phase = .signedOut
        NotificationCenter.default.post(name: .museSignedOut, object: nil)
    }

    func loadLibrary() async {
        loadingLibrary = true
        defer { loadingLibrary = false }
        do {
            guard let res = try await api.state(etag: "") else { return }
            let (st, tag) = res
            let tracks = try await api.tracks()
            etag = tag
            apply(st)
            libVersion = st.libraryVersion
            library = await Task.detached { Library(tracks) }.value
            clearNetFails()
            offline = false
            saveCache(tracks: tracks, state: st)
            Task { if let c = try? await api.charts() { charts = c } }
            Downloads.shared.sync(self, prune: true)
            startSync()
            await flushListens()
            await checkUpdate()
            // Cold start / library reload: same as Android — refresh Discord link once if still unknown.
            if discordLinked == nil { await refreshDiscordLink() }
        } catch {
            if error.isUnauthorized {
                signOutLocal()
            } else if error.isNetwork {
                offline = true
                startSync()
            } else {
                showToast(tr("Αποτυχία φόρτωσης βιβλιοθήκης: \(error.localizedDescription)"))
            }
        }
    }

    private func apply(_ st: UserState) {
        playlists = st.playlists
        liked = st.likedTrackIds.reversed()
        followed = st.followedArtists
        saved = st.savedPlaylists
        avatarUrl = st.avatarUrl
        // Account prefs follow every device (lang/theme/playback). Local UserDefaults is only a cache.
        if let l = st.prefs?.lang, L10n.languages.contains(where: { $0.code == l }), l != L10n.lang {
            setLanguage(l, push: false)
        }
        if let t = st.prefs?.theme, t != theme {
            setTheme(t, push: false)
        }
        if let on = st.prefs?.dataSaver, on != dataSaver {
            dataSaver = on
            defaults.set(on, forKey: "data_saver")
        }
        if let on = st.prefs?.radio, on != radio {
            radio = on
            defaults.set(on, forKey: "radio")
        }
        if let on = st.prefs?.discordRpc, on != discordStatusOn {
            discordStatusOn = on
            defaults.set(on, forKey: "discord_status")
            if on {
                if let l = discordLinked, !l.isEmpty { startDiscordToken() }
            } else {
                discordTask?.cancel()
                DiscordStatus.clear()
            }
        }
        player?.applyAccountPrefs(shuffle: st.prefs?.shuffle, repeatMode: st.prefs?.repeatMode, crossfade: st.prefs?.crossfade)
    }

    /// Polls /me/state every 20 s (cheap: 304 when nothing changed).
    private func startSync() {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                await self?.syncNow()
            }
        }
    }

    func syncNow() async {
        guard user != nil, !loadingLibrary, !offlineForced else { return }
        let started = Date()
        do {
            guard let res = try await api.state(etag: etag) else {
                clearNetFails()
                if offline {
                    offline = false
                    await flushListens()
                }
                return
            }
            let (st, tag) = res
            clearNetFails()
            let wasOffline = offline
            offline = false
            if lastLocal > started { return } // a local change is on its way
            etag = tag
            if !st.libraryVersion.isEmpty && !libVersion.isEmpty && st.libraryVersion != libVersion {
                // songs / artists / covers changed on the server
                await loadLibrary()
                return
            }
            if library.tracks.isEmpty || wasOffline {
                await loadLibrary()
                return
            }
            apply(st)
            Downloads.shared.sync(self, prune: true)
            if let c = try? await api.charts() { charts = c }
        } catch {
            if error.isUnauthorized {
                signOutLocal()
            } else if error.isNetwork {
                if noteNetFail() { offline = true }
            }
        }
    }

    /* ---------------- cache ---------------- */

    private struct Cache: Codable {
        var user: User
        var state: UserState
        var tracks: [Track]
    }
    private var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("library.json")
    }
    private func loadCache() -> Cache? {
        guard let d = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: d)
    }
    private func saveCache(tracks: [Track], state: UserState) {
        guard let user else { return }
        let c = Cache(user: user, state: state, tracks: tracks)
        let url = cacheURL
        Task.detached(priority: .background) {
            if let d = try? JSONEncoder().encode(c) { try? d.write(to: url, options: .atomic) }
        }
    }

    /* ---------------- toasts ---------------- */

    /// Poll global stream counts for artist / album pages until the task is cancelled.
    func watchStreams(_ ids: [String]) async {
        let uniq = Array(Set(ids)).prefix(250).map { $0 }
        guard !uniq.isEmpty else { return }
        var v = streamsV
        while !Task.isCancelled {
            do {
                let r = try await api.streams(uniq, v: v)
                if r.version != v || !r.streams.isEmpty {
                    v = r.version
                    streamsV = v
                    if !r.streams.isEmpty {
                        var next = streams
                        for (k, n) in r.streams { next[k] = n }
                        withAnimation(.easeOut(duration: 0.42)) { streams = next }
                    }
                }
            } catch {}
            try? await Task.sleep(nanoseconds: 20_000_000_000)
        }
    }

    func showToast(_ s: String) {
        toast = s
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    /// Runs a server change; on failure undoes the local change and tells the user.
    private func remote(_ undo: @escaping () -> Void, _ op: @escaping () async throws -> Void) {
        lastLocal = Date()
        Task {
            do {
                try await op()
            } catch {
                if error.isUnauthorized {
                    signOutLocal()
                    return
                }
                undo()
                showToast(error.isNetwork ? tr("Δεν υπάρχει σύνδεση") : error.localizedDescription)
            }
        }
    }

    /* ---------------- likes / follows ---------------- */

    func isLiked(_ id: String) -> Bool { likedSet.contains(id) }

    func toggleLike(_ id: String) {
        let on = !isLiked(id)
        let before = liked
        if on { liked.insert(id, at: 0) } else { liked.removeAll { $0 == id } }
        showToast(on ? tr("Προστέθηκε στη βιβλιοθήκη σου") : tr("Αφαιρέθηκε από τα Αγαπημένα τραγούδια"))
        remote({ self.liked = before }) { try await self.api.setLike(id, on) }
    }

    func isFollowed(_ name: String) -> Bool { followed.contains { $0.lowercased() == name.lowercased() } }

    func toggleFollow(_ name: String) {
        let on = !isFollowed(name)
        let before = followed
        if on { followed.append(name) } else { followed.removeAll { $0.lowercased() == name.lowercased() } }
        remote({ self.followed = before }) { try await self.api.setFollow(name, on) }
    }

    /* ---------------- playlists ---------------- */

    func playlist(_ id: String) -> Playlist? {
        playlists.first { $0.id == id } ?? saved.first { $0.id == id } ?? charts.first { $0.id == id }
    }
    func isOwn(_ id: String) -> Bool { playlists.contains { $0.id == id } }
    func isSaved(_ id: String) -> Bool { saved.contains { $0.id == id } }

    @discardableResult
    func createPlaylist(_ name: String, ids: [String] = []) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        let p = Playlist(id: UUID().uuidString.lowercased(), name: n.isEmpty ? tr("Νέο playlist") : n, trackIds: ids)
        playlists.append(p)
        showToast(tr("Δημιουργήθηκε: \(p.name)"))
        remote({ self.playlists.removeAll { $0.id == p.id } }) { try await self.api.putPlaylist(p) }
        return p.id
    }

    /// `op`: the server request (default: the whole playlist with PUT). Song edits use the
    /// fine-grained endpoints, so collaborators editing at the same time don't overwrite each other.
    private func update(_ id: String, _ change: (inout Playlist) -> Void, op: ((Playlist) async throws -> Void)? = nil) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let before = playlists
        change(&playlists[i])
        let p = playlists[i]
        remote({ self.playlists = before }) {
            if let op { try await op(p) } else { try await self.api.putPlaylist(p) }
        }
    }

    func addToPlaylist(_ id: String, _ ids: [String]) {
        guard let p = playlists.first(where: { $0.id == id }) else { return }
        let new = ids.filter { !p.trackIds.contains($0) }
        if new.isEmpty {
            showToast(tr("Υπάρχει ήδη στο playlist"))
            return
        }
        update(id, { $0.trackIds += new }, op: { _ in
            _ = try await self.api.call("POST", "/playlists/\(enc(id))/tracks", json: ["trackIds": new])
        })
        showToast(tr("Προστέθηκε στο \(p.name)"))
    }

    func removeFromPlaylist(_ id: String, at offsets: IndexSet) {
        guard let p = playlists.first(where: { $0.id == id }) else { return }
        let gone = offsets.filter { p.trackIds.indices.contains($0) }.map { p.trackIds[$0] }
        update(id, { $0.trackIds.remove(atOffsets: offsets) }, op: { _ in
            _ = try await self.api.call("DELETE", "/playlists/\(enc(id))/tracks", json: ["trackIds": gone])
        })
    }

    func movePlaylistTracks(_ id: String, from: IndexSet, to: Int) {
        update(id, { $0.trackIds.move(fromOffsets: from, toOffset: to) }, op: { p in
            _ = try await self.api.call("PUT", "/playlists/\(enc(id))/order", json: ["trackIds": p.trackIds])
        })
    }

    func renamePlaylist(_ id: String, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        update(id) { $0.name = n }
    }

    /// Description under the title ("" removes it). Saved with the whole playlist, like the rename.
    func setPlaylistDescription(_ id: String, _ text: String) {
        // same limit as the server: 500 characters
        let d = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        update(id) { $0.desc = d }
        showToast(d.isEmpty ? tr("Η περιγραφή αφαιρέθηκε") : tr("Η περιγραφή αποθηκεύτηκε"))
    }

    /// Custom playlist cover (JPEG bytes); removed with `removePlaylistCover`.
    func uploadPlaylistCover(_ id: String, _ data: Data) {
        guard !offline, !offlineForced else {
            showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά."))
            return
        }
        Task {
            guard let jpeg = Self.shrinkAvatar(data) else {
                showToast(tr("Δεν ήταν δυνατό το άνοιγμα της φωτογραφίας"))
                return
            }
            let old = playlists.first(where: { $0.id == id })?.imageUrl
            do {
                let url = try await api.putPlaylistImage(id, jpeg)
                if let i = playlists.firstIndex(where: { $0.id == id }) { playlists[i].imageUrl = url }
                social.collab = social.collab.map { $0.id == id ? { var p = $0; p.imageUrl = url; return p }() : $0 }
                showToast(tr("Η φωτογραφία του playlist άλλαξε"))
            } catch {
                if let i = playlists.firstIndex(where: { $0.id == id }) { playlists[i].imageUrl = old }
                if error.isUnauthorized { signOutLocal() } else { showToast(error.localizedDescription) }
            }
        }
    }

    func removePlaylistCover(_ id: String) {
        guard !offline, !offlineForced else {
            showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά."))
            return
        }
        let old = playlists.first(where: { $0.id == id })?.imageUrl
        if let i = playlists.firstIndex(where: { $0.id == id }) { playlists[i].imageUrl = nil }
        Task {
            do { try await api.deletePlaylistImage(id) } catch {
                if let i = playlists.firstIndex(where: { $0.id == id }) { playlists[i].imageUrl = old }
                if error.isUnauthorized { signOutLocal() } else { showToast(error.localizedDescription) }
            }
        }
    }

    /// GDPR: saves `<user>-muse-data.json` on the Desktop (or asks where to put it).
    func exportData() {
        guard !offline, !offlineForced else {
            showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά."))
            return
        }
        Task {
            do {
                let data = try await api.exportData()
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "muse-data.json"
                panel.allowedContentTypes = [.json]
                panel.canCreateDirectories = true
                panel.message = tr("Πού να αποθηκευτεί το αρχείο δεδομένων (JSON)")
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try data.write(to: url, options: .atomic)
                showToast(tr("Αποθηκεύτηκε στο: \(url.lastPathComponent)"))
            } catch {
                if error.isUnauthorized { signOutLocal() } else { showToast(error.localizedDescription) }
            }
        }
    }

    func setPublic(_ id: String, _ on: Bool) {
        update(id) {
            $0.isPublic = on
            if !on { $0.saves = 0 }
        }
    }

    func deletePlaylist(_ id: String) {
        let before = playlists
        playlists.removeAll { $0.id == id }
        remote({ self.playlists = before }) { try await self.api.deletePlaylist(id) }
    }

    func toggleSave(_ p: Playlist) {
        let on = !isSaved(p.id)
        let beforeSaved = saved
        let beforePlaylists = playlists
        let beforeCharts = charts
        let bump: (Int) -> Int = { on ? $0 + 1 : max(0, $0 - 1) }
        if let i = playlists.firstIndex(where: { $0.id == p.id }) { playlists[i].saves = bump(playlists[i].saves) }
        if let i = charts.firstIndex(where: { $0.id == p.id }) { charts[i].saves = bump(charts[i].saves) }
        if let i = saved.firstIndex(where: { $0.id == p.id }) { saved[i].saves = bump(saved[i].saves) }
        var copy = playlists.first(where: { $0.id == p.id }) ?? charts.first(where: { $0.id == p.id }) ?? saved.first(where: { $0.id == p.id }) ?? p
        if playlists.first(where: { $0.id == p.id }) == nil && charts.first(where: { $0.id == p.id }) == nil && beforeSaved.first(where: { $0.id == p.id }) == nil {
            copy.saves = bump(p.saves)
        }
        copy.saved = on
        if on { saved.append(copy) } else { saved.removeAll { $0.id == p.id } }
        showToast(on ? tr("Προστέθηκε στη βιβλιοθήκη σου") : tr("Αφαιρέθηκε από τη βιβλιοθήκη σου"))
        remote({
            self.saved = beforeSaved
            self.playlists = beforePlaylists
            self.charts = beforeCharts
        }) { try await self.api.savePlaylist(p.id, on) }
    }

    /// Someone else's playlist (shared link, search result).
    func fetchPlaylist(_ id: String) async -> Playlist? { try? await api.getPlaylist(id) }

    func playlistTracks(_ p: Playlist) -> [Track] { p.trackIds.compactMap { library.byId[$0] } }

    func likedTracks() -> [Track] { liked.compactMap { library.byId[$0] } }

    func playlistCover(_ p: Playlist) -> String? { p.imageUrl ?? p.trackIds.lazy.compactMap { self.library.byId[$0]?.coverUrl }.first }

    /* ---------------- lyrics / artist info ---------------- */

    func lyrics(_ id: String) async -> Lyrics? {
        if let c = lyricsCache[id] { return c }
        let l = await api.lyrics(id)
        lyricsCache[id] = l
        return l
    }

    func loadArtistInfo(_ name: String) {
        guard artistInfo[name] == nil else { return }
        Task {
            if let i = await api.artistInfo(name) { artistInfo[name] = i }
        }
    }

    /* ---------------- history + listens ---------------- */

    func notePlayed(_ t: Track) {
        recentTracks.removeAll { $0 == t.id }
        recentTracks.insert(t.id, at: 0)
        if recentTracks.count > 200 { recentTracks.removeLast(recentTracks.count - 200) }
        recentAlbums.removeAll { $0 == t.albumKey }
        recentAlbums.insert(t.albumKey, at: 0)
        if recentAlbums.count > 24 { recentAlbums.removeLast(recentAlbums.count - 24) }
        defaults.set(recentTracks, forKey: "recentTracks")
        defaults.set(recentAlbums, forKey: "recentAlbums")
    }

    /// A play = 30 s heard, or half of a short song (same rule as the server and the other apps).
    func addListen(_ l: Listen) {
        let dur = library.byId[l.trackId]?.duration ?? 0
        if l.listenedMs >= 30_000 || (dur > 0 && Double(l.listenedMs) * 2 >= dur * 1000) {
            plays[l.trackId, default: 0] += 1
            defaults.set(plays, forKey: "plays")
        }
        guard l.listenedMs >= 1000 else { return }
        var pending = pendingListens()
        pending.append(l)
        if pending.count > 2000 { pending.removeFirst(pending.count - 2000) }
        savePending(pending)
        Task { await flushListens() }
    }

    private func pendingListens() -> [Listen] {
        guard let d = defaults.data(forKey: "pendingListens") else { return [] }
        return (try? JSONDecoder().decode([Listen].self, from: d)) ?? []
    }
    private func savePending(_ ls: [Listen]) {
        defaults.set(try? JSONEncoder().encode(ls), forKey: "pendingListens")
    }

    func flushListens() async {
        guard user != nil, !offline else { return }
        let ls = pendingListens()
        guard !ls.isEmpty else { return }
        savePending([])
        do {
            try await api.listened(ls)
        } catch {
            // keep them only if it was the network / the server; a 4xx would repeat forever
            if error.isNetwork || ((error as? APIError)?.code ?? 0) >= 500 {
                savePending(ls + pendingListens())
            }
        }
    }

    /* ---------------- settings ---------------- */

    func setTheme(_ t: ThemePref, push: Bool = true) {
        theme = t
        Theme.pref = t
        defaults.set(try? JSONEncoder().encode(t), forKey: "theme")
        if push { pushPrefs() }
    }

    private var prefsTask: Task<Void, Never>?
    /// Account prefs (debounced) ? language, theme, playback. Server merges; other devices follow via /me/state.
    func pushPrefs() {
        lastLocal = Date()
        prefsTask?.cancel()
        let t = theme
        let shuffle = player?.shuffle.rawValue ?? defaults.integer(forKey: "shuffle")
        let repeatMode = player?.repeatMode.rawValue ?? defaults.integer(forKey: "repeat")
        let crossfade = Int(player?.crossfade ?? defaults.double(forKey: "crossfade"))
        let saver = dataSaver
        let radioOn = radio
        let discord = discordStatusOn
        prefsTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            if Task.isCancelled { return }
            let body: [String: Any] = [
                "lang": L10n.lang,
                "theme": ["preset": t.preset, "a1": t.a1, "a2": t.a2, "tint": t.tint],
                "shuffle": shuffle,
                "repeat": repeatMode,
                "crossfade": crossfade,
                "dataSaver": saver,
                "radio": radioOn,
                "discordRpc": discord,
            ]
            _ = try? await api.call("PUT", "/me/prefs", json: body)
        }
    }

    /* ---------------- updates ---------------- */

    var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    func checkUpdate() async {
        guard let r: MacRelease = try? await api.get("/app/download/macos.json") else { return }
        update = isNewer(r.version, appVersion) ? r : nil
    }

    func setLanguage(_ code: String, push: Bool = true) {
        guard L10n.languages.contains(where: { $0.code == code }) else { return }
        defaults.set(code, forKey: "lang")
        L10n.lang = code
        lang = code
        // the library's "Unknown artist" names are translated when it is built
        let tracks = library.tracks
        if !tracks.isEmpty { library = Library(tracks) }
        if push { pushPrefs() }
    }

    func rename(_ name: String) {
        Task {
            do {
                user = try await api.updateMe(name: name)
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    /// Profile photo: upload (replaces server-side; old file is deleted) or remove.
    func uploadAvatar(_ data: Data) {
        guard !offline, !offlineForced else {
            showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά."))
            return
        }
        Task {
            guard let jpeg = Self.shrinkAvatar(data) else {
                showToast(tr("Δεν ήταν δυνατό το άνοιγμα της φωτογραφίας"))
                return
            }
            do {
                lastLocal = Date()
                avatarUrl = try await api.putAvatar(jpeg)
                showToast(tr("Η φωτογραφία σου άλλαξε"))
            } catch {
                if error.isUnauthorized { signOutLocal() }
                else { showToast(error.localizedDescription) }
            }
        }
    }

    func removeAvatar() {
        guard !offline, !offlineForced else {
            showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά."))
            return
        }
        let old = avatarUrl
        avatarUrl = nil
        lastLocal = Date()
        Task {
            do {
                try await api.deleteAvatar()
            } catch {
                avatarUrl = old
                if error.isUnauthorized { signOutLocal() }
                else { showToast(error.localizedDescription) }
            }
        }
    }

    /// Max ~1280 px JPEG (server still crops to 400?).
    private static func shrinkAvatar(_ data: Data, maxSide: CGFloat = 1280) -> Data? {
        guard let img = NSImage(data: data) else { return nil }
        let src = img.size
        let m = max(src.width, src.height)
        let scale = m > maxSide ? maxSide / m : 1
        let size = NSSize(width: max(1, src.width * scale), height: max(1, src.height * scale))
        let out = NSImage(size: size)
        out.lockFocus()
        img.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }
}

extension Notification.Name {
    static let museSignedOut = Notification.Name("museSignedOut")
}

/* ---------------- Google / Discord sign-in ---------------- */

/// Google / Discord sign-in through macOS: the page opens in the user's default browser (Safari,
/// Chrome, Firefox?), where they are usually already signed in to Google / Discord. Only if macOS
/// can't open it, Apple's sign-in window is used instead. Meanwhile it polls the server until the
/// login is done (same flow as the other apps: /auth/<provider>/start?login_id=... then /auth/oauth/poll).
@MainActor
final class OAuthFlow: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    /// The sign-in page, shown in the sign-in screen as a link in case nothing opened.
    @Published private(set) var url: URL?
    private var session: ASWebAuthenticationSession?
    private var polling: Task<Void, Never>?

    func start(provider: String, store: Store, invite: String = "", done: @escaping @MainActor (String?) -> Void) {
        let loginId = UUID().uuidString.lowercased()
        guard let url = API.shared.oauthStartURL(provider: provider, loginId: loginId, invite: invite) else {
            done(tr("Δεν ήταν δυνατή η σύνδεση με τον server"))
            return
        }
        self.url = url
        session?.cancel()
        session = nil
        openInBrowser()
        polling?.cancel()
        polling = Task { @MainActor [weak self] in
            for _ in 0..<200 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { return }
                do {
                    if let auth = try await API.shared.oauthPoll(loginId) {
                        self?.session?.cancel()
                        self?.session = nil
                        self?.url = nil
                        await store.signedIn(auth)
                        NSApp.activate(ignoringOtherApps: true)
                        done(nil)
                        return
                    }
                } catch {
                    if !error.isNetwork {
                        self?.session?.cancel()
                        self?.session = nil
                        self?.url = nil
                        done(error.localizedDescription)
                        return
                    }
                }
            }
            self?.session?.cancel()
            self?.url = nil
            done(tr("Η σύνδεση άργησε πολύ. Δοκίμασε ξανά."))
        }
    }

    /// Opens the sign-in page in the default browser and brings the browser to the front.
    /// If macOS reports an error, falls back to Apple's sign-in window.
    func openInBrowser() {
        guard let url else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open(url, configuration: cfg) { _, error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in self?.openSheet() }
        }
    }

    /// Apple's sign-in window inside Muse (Safari): the fallback, and the "Sign-in window" link.
    func openSheet() {
        guard let url else { return }
        session?.cancel()
        let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "muse") { _, _ in }
        s.presentationContextProvider = self
        s.prefersEphemeralWebBrowserSession = false
        session = s
        if !s.start() { session = nil }
    }

    func cancel() {
        polling?.cancel()
        polling = nil
        session?.cancel()
        session = nil
        url = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible } ?? ASPresentationAnchor()
        }
    }
}

/// data/updates/macos.json, written by publish-macos.ps1.
struct MacRelease: Decodable, Equatable {
    var version: String
    var url: String
    var notes: String?
}

func isNewer(_ a: String, _ b: String) -> Bool {
    let x = a.split(separator: ".").map { Int($0) ?? 0 }
    let y = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(x.count, y.count) {
        let p = i < x.count ? x[i] : 0
        let q = i < y.count ? y[i] : 0
        if p != q { return p > q }
    }
    return false
}
