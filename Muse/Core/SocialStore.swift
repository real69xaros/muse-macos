import Combine
import Foundation
import SwiftUI

/// Friends, messages, groups, Jams and collaborative playlists (docs/SOCIAL_API.md).
/// One `/me/pulse` long poll drives badges and refreshes; while in a Jam a second long poll on
/// `/jams/:id` drives the Player (it is the Player's `jamHook`). Same file in the iPhone and Mac apps.
@MainActor
final class SocialStore: ObservableObject, PlayerJamHook {
    weak var store: Store?
    weak var player: Player?
    let api = API.shared

    /// Unread messages in unmuted chats (badge on Messages).
    @Published var unread = 0
    /// Pending group + Jam invites.
    @Published var invitesCount = 0
    /// Bumped whenever the pulse reports a change: open screens (chat, profile, playlist) reload.
    @Published var tick = 0
    @Published var chats: [Chat] = []
    @Published var chatsLoaded = false
    @Published var activity: [ActivityItem] = []
    @Published var activityLoaded = false
    @Published var friends: [UserCard] = []
    @Published var invites = Invites()
    /// Other people's playlists I can edit (shown in the library "by <owner>").
    @Published var collab: [Playlist] = []
    @Published var me = MySocial()
    @Published private(set) var jam: Jam?
    /// "Send to…" sheet.
    @Published var sendItem: ShareItem?
    /// The Jam sheet / popover.
    @Published var showJam = false
    /// The chat on screen: its new messages are marked read at once.
    var openChat: String?

    private var pulseTask: Task<Void, Never>?
    private var jamTask: Task<Void, Never>?
    private var driftTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var phaseSub: AnyCancellable?
    private var seq: Int64?
    private var jamReceived = Date()
    private var localChangeAt = Date.distantPast
    private var jamStartedAt = Date.distantPast
    private var missingToast: String?
    private var lastPresence: (track: String?, playing: Bool, pos: Int64, at: Date)?

    var myId: String { store?.user?.id ?? "" }
    var badge: Int { unread + invitesCount }

    func attach(store: Store, player: Player) {
        self.store = store
        self.player = player
        player.jamHook = self
        player.onPlaybackChange = { [weak self] in self?.playbackChanged() }
        player.onQuitClear = { [weak self] in self?.clearPresenceForQuit() }
        phaseSub = store.$phase.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] phase in
            MainActor.assumeIsolated {
                if phase == .signedIn { self?.start() } else { self?.stop() }
            }
        }
    }

    /* ---------------- lifecycle ---------------- */

    func start() {
        guard pulseTask == nil, store?.user != nil else { return }
        pulseTask = Task { [weak self] in await self?.pulseLoop() }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.player?.isPlaying == true { await self.sendPresence(force: true) }
            }
        }
        Task {
            await resumeJam()
            await loadMe()
            await refreshAll()
        }
    }

    func stop() {
        for t in [pulseTask, jamTask, driftTask, heartbeatTask, presenceTask, playbackTask] { t?.cancel() }
        pulseTask = nil
        jamTask = nil
        driftTask = nil
        heartbeatTask = nil
        seq = nil
        lastPresence = nil
        if jam != nil {
            jam = nil
            player?.jamEnded()
        }
        unread = 0
        invitesCount = 0
        chats = []
        chatsLoaded = false
        activity = []
        activityLoaded = false
        friends = []
        invites = Invites()
        collab = []
        me = MySocial()
    }

    private func pulseLoop() async {
        while !Task.isCancelled {
            guard store?.user != nil else { return }
            if store?.offlineForced == true {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                continue
            }
            do {
                let q = seq.map { "?since=\($0)&wait=20" } ?? ""
                let p: Pulse = try await api.poll("/me/pulse" + q)
                if Task.isCancelled { return }
                handle(p)
            } catch {
                if Task.isCancelled || error.isUnauthorized { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    private func handle(_ p: Pulse) {
        if unread != p.unread { unread = p.unread }
        if invitesCount != p.invites { invitesCount = p.invites }
        let changed = seq != nil && seq != p.seq
        seq = p.seq
        if changed {
            tick += 1
            Task { await refreshAll() }
        }
        if let pj = p.jam {
            if pj.id != jam?.id { Task { await fetchJam(pj.id) } }
        } else if jam != nil && Date().timeIntervalSince(jamStartedAt) > 6 {
            // removed from the Jam, or it ended
            endLocal(tr("Το Jam τελείωσε"))
        }
    }

    func refreshAll() async {
        async let a: Void = loadChats()
        async let b: Void = loadInvites()
        async let c: Void = loadActivity()
        async let d: Void = loadCollab()
        _ = await (a, b, c, d)
        // a collaborator edited one of my playlists: /me/state has it (304 when nothing changed)
        await store?.syncNow()
    }

    /* ---------------- loading ---------------- */

    func loadChats() async {
        guard let c: [Chat] = try? await api.sget("/chats") else { return }
        chats = c
        chatsLoaded = true
    }
    func loadActivity() async {
        guard let a: [ActivityItem] = try? await api.sget("/friends/activity") else { return }
        if a != activity { activity = a }
        activityLoaded = true
    }
    func loadFriends() async {
        guard let f: [UserCard] = try? await api.sget("/friends") else { return }
        friends = f
    }
    func loadInvites() async {
        guard let i: Invites = try? await api.sget("/me/invites") else { return }
        invites = i
    }
    func loadCollab() async {
        guard let c: [Playlist] = try? await api.sget("/me/collab-playlists") else { return }
        if c != collab { collab = c }
    }
    func loadMe() async {
        guard let m: MySocial = try? await api.sget("/me/social") else { return }
        me = m
    }

    /* ---------------- errors ---------------- */

    func fail(_ error: Error) {
        if error.isUnauthorized { return }
        store?.showToast(error.isNetwork ? tr("Δεν υπάρχει σύνδεση") : error.localizedDescription)
    }

    /// Runs a request and shows a toast on failure. Returns true on success.
    @discardableResult
    func run(_ op: () async throws -> Void) async -> Bool {
        do {
            try await op()
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /* ---------------- people ---------------- */

    func searchPeople(_ q: String) async -> [UserCard] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 1 else { return [] }
        return (try? await api.sget("/users/search?q=\(enc(t))")) ?? []
    }

    func profile(_ id: String) async throws -> Profile { try await api.sget("/users/\(enc(id))") }

    func followers(_ id: String) async -> [UserCard] { (try? await api.sget("/users/\(enc(id))/followers")) ?? [] }
    func following(_ id: String) async -> [UserCard] { (try? await api.sget("/users/\(enc(id))/following")) ?? [] }

    @discardableResult
    func setFollow(_ id: String, _ on: Bool) async -> Bool {
        let ok = await run { try await api.sdo(on ? "PUT" : "DELETE", "/users/\(enc(id))/follow") }
        if ok {
            Task {
                await loadFriends()
                await loadActivity()
            }
        }
        return ok
    }

    @discardableResult
    func setBlocked(_ id: String, _ on: Bool) async -> Bool {
        let ok = await run { try await api.sdo(on ? "PUT" : "DELETE", "/users/\(enc(id))/block") }
        if ok { store?.showToast(on ? tr("Ο χρήστης αποκλείστηκε") : tr("Ο αποκλεισμός άρθηκε")) }
        return ok
    }

    /* ---------------- me ---------------- */

    func setShareActivity(_ on: Bool) {
        let before = me.shareActivity
        me.shareActivity = on
        Task {
            if !(await run({ try await api.sdo("PUT", "/me/social", ["shareActivity": on]) })) { me.shareActivity = before }
        }
    }

    func setBio(_ bio: String) async {
        let b = String(bio.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        if await run({ try await api.sdo("PUT", "/me/social", ["bio": b]) }) {
            me.bio = b
            tick += 1
        }
    }

    func pin(_ trackId: String?) {
        Task {
            if await run({ try await api.sdo("PUT", "/me/pinned", ["trackId": jsonOrNull(trackId)]) }) {
                me.pinnedTrackId = trackId
                tick += 1
                store?.showToast(trackId == nil ? tr("Αφαιρέθηκε από το προφίλ σου") : tr("Καρφιτσώθηκε στο προφίλ σου"))
            }
        }
    }

    /* ---------------- chats ---------------- */

    func chat(_ id: String) -> Chat? { chats.first { $0.id == id } }

    func loadChat(_ id: String) async throws -> Chat { try await api.sget("/chats/\(enc(id))") }

    /// The 1-on-1 chat with someone (made on first use).
    func openDM(_ userId: String) async -> Chat? {
        do {
            let c: Chat = try await api.ssend("POST", "/chats/dm/\(enc(userId))")
            if !chats.contains(where: { $0.id == c.id }) { chats.insert(c, at: 0) }
            return c
        } catch {
            fail(error)
            return nil
        }
    }

    /// Live Blend playlist with a mutual friend (GET /blends/:id).
    func openBlend(_ userId: String) async -> Playlist? {
        do {
            let p: Playlist = try await api.sget("/blends/\(enc(userId))")
            if let m = p.message, !m.isEmpty { store?.showToast(m) }
            return p
        } catch {
            fail(error)
            return nil
        }
    }

    func createGroup(_ name: String, _ memberIds: [String]) async -> Chat? {
        do {
            let c: Chat = try await api.ssend("POST", "/chats", ["name": name.trimmingCharacters(in: .whitespaces), "memberIds": memberIds])
            chats.insert(c, at: 0)
            store?.showToast(tr("Η ομάδα δημιουργήθηκε. Οι φίλοι σου πήραν πρόσκληση."))
            return c
        } catch {
            fail(error)
            return nil
        }
    }

    func messages(_ chatId: String, before: Int64? = nil, after: Int64? = nil) async throws -> MessagesPage {
        var q = "?limit=60"
        if let before { q += "&before=\(before)" }
        if let after { q += "&after=\(after)" }
        return try await api.sget("/chats/\(enc(chatId))/messages" + q)
    }

    func send(_ chatId: String, kind: String = "text", text: String? = nil, ref: String? = nil, meta: [String: Any]? = nil) async -> Message? {
        var body: [String: Any] = ["kind": kind]
        if let text, !text.isEmpty { body["text"] = String(text.prefix(2000)) }
        if let ref { body["ref"] = ref }
        if let meta { body["meta"] = meta }
        do {
            let m: Message = try await api.ssend("POST", "/chats/\(enc(chatId))/messages", body)
            if let i = chats.firstIndex(where: { $0.id == chatId }) {
                var c = chats.remove(at: i)
                c.lastMessage = m
                c.updatedAt = m.createdAt
                chats.insert(c, at: 0)
            }
            return m
        } catch {
            fail(error)
            return nil
        }
    }

    /// "Send to…": a song / album / artist / playlist card to a chat.
    @discardableResult
    func send(_ item: ShareItem, toChat chatId: String, caption: String = "") async -> Bool {
        let m = await send(chatId, kind: item.kind, text: caption.isEmpty ? nil : caption, ref: item.ref, meta: item.meta)
        return m != nil
    }

    @discardableResult
    func send(_ item: ShareItem, toUser userId: String, caption: String = "") async -> Bool {
        guard let c = await openDM(userId) else { return false }
        return await send(item, toChat: c.id, caption: caption)
    }

    func deleteMessage(_ chatId: String, _ id: Int64) async -> Bool {
        await run { try await api.sdo("DELETE", "/chats/\(enc(chatId))/messages/\(id)") }
    }

    func markRead(_ chatId: String, _ messageId: Int64?) {
        if let i = chats.firstIndex(where: { $0.id == chatId }) {
            unread = max(0, unread - (chats[i].muted ? 0 : chats[i].unread))
            chats[i].unread = 0
            if let messageId { chats[i].lastRead = max(chats[i].lastRead, messageId) }
        }
        Task {
            var body: [String: Any] = [:]
            if let messageId { body["messageId"] = messageId }
            _ = try? await api.sdo("POST", "/chats/\(enc(chatId))/read", body)
        }
    }

    func setMuted(_ chatId: String, _ on: Bool) {
        if let i = chats.firstIndex(where: { $0.id == chatId }) { chats[i].muted = on }
        Task {
            if await run({ try await api.sdo(on ? "PUT" : "DELETE", "/chats/\(enc(chatId))/mute") }) {
                store?.showToast(on ? tr("Σίγαση συνομιλίας") : tr("Η σίγαση αναιρέθηκε"))
            }
            await loadChats()
        }
    }

    func renameGroup(_ chatId: String, _ name: String) async -> Bool {
        let n = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        guard !n.isEmpty else { return false }
        if chats.first(where: { $0.id == chatId })?.name == n { return true }
        let ok = await run { try await api.sdo("PATCH", "/chats/\(enc(chatId))", ["name": n]) }
        if ok { await loadChats() }
        return ok
    }

    func inviteToGroup(_ chatId: String, _ userIds: [String]) async -> Bool {
        guard !userIds.isEmpty else { return false }
        let ok = await run { try await api.sdo("POST", "/chats/\(enc(chatId))/members", ["userIds": userIds]) }
        if ok { store?.showToast(tr("Οι προσκλήσεις στάλθηκαν")) }
        return ok
    }

    /// `userId` = "me" leaves the group.
    func removeMember(_ chatId: String, _ userId: String) async -> Bool {
        let ok = await run { try await api.sdo("DELETE", "/chats/\(enc(chatId))/members/\(enc(userId))") }
        if ok && userId == "me" {
            chats.removeAll { $0.id == chatId }
            store?.showToast(tr("Έφυγες από την ομάδα"))
        }
        return ok
    }

    func setRole(_ chatId: String, _ userId: String, admin: Bool) async -> Bool {
        await run { try await api.sdo("PATCH", "/chats/\(enc(chatId))/members/\(enc(userId))", ["role": admin ? "admin" : "member"]) }
    }

    func chatTop(_ chatId: String) async -> [TopTrack] {
        guard let t: ChatTop = try? await api.sget("/chats/\(enc(chatId))/top") else { return [] }
        return t.tracks
    }

    /* ---------------- invites ---------------- */

    func acceptGroup(_ chatId: String) async -> Chat? {
        do {
            let c: Chat = try await api.ssend("POST", "/invites/group/\(enc(chatId))/accept")
            invites.groups.removeAll { $0.chatId == chatId }
            invitesCount = max(0, invitesCount - 1)
            await loadChats()
            return c
        } catch {
            fail(error)
            await loadInvites()
            return nil
        }
    }

    func declineGroup(_ chatId: String) {
        invites.groups.removeAll { $0.chatId == chatId }
        invitesCount = max(0, invitesCount - 1)
        Task { _ = await run { try await api.sdo("POST", "/invites/group/\(enc(chatId))/decline") } }
    }

    func declineJam(_ jamId: String) {
        invites.jams.removeAll { $0.jamId == jamId }
        invitesCount = max(0, invitesCount - 1)
        Task { _ = try? await api.sdo("POST", "/jams/\(enc(jamId))/decline") }
    }

    /* ---------------- playback helpers ---------------- */

    /// Tapping a friend's song / a song card: plays it if it is in the library.
    func playTrack(_ id: String, context: String) {
        guard store?.library.byId[id] != nil else {
            store?.showToast(tr("Το τραγούδι δεν βρέθηκε"))
            return
        }
        player?.play(ids: [id], start: 0, context: context)
    }

    /* ---------------- presence ---------------- */

    private func playbackChanged() {
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.sendPresence(force: false)
        }
    }

    /// Terminate path: drop listening presence now (800 ms settle never runs in time).
    func clearPresenceForQuit() {
        presenceTask?.cancel()
        lastPresence = (track: nil, playing: false, pos: 0, at: Date())
        presenceTask = Task { [weak self] in
            guard let self, self.store?.user != nil, self.store?.offline == false else { return }
            try? await self.api.sdo("POST", "/me/presence", ["trackId": NSNull(), "positionMs": 0, "playing": false])
        }
    }

    /// POST /me/presence on play / pause / seek / song change, and every 20 s while playing.
    private func sendPresence(force: Bool) async {
        guard store?.user != nil, store?.offline == false, let p = player else { return }
        let track = p.current?.id
        let playing = p.isPlaying && track != nil
        let pos = Int64(max(0, p.position) * 1000)
        if !force, let l = lastPresence, l.track == track, l.playing == playing {
            let expected = l.pos + (playing ? Int64(Date().timeIntervalSince(l.at) * 1000) : 0)
            if abs(expected - pos) < 3000 { return }
        }
        lastPresence = (track: track, playing: playing, pos: pos, at: Date())
        do {
            try await api.sdo("POST", "/me/presence", ["trackId": jsonOrNull(track), "positionMs": pos, "playing": playing])
        } catch {
            lastPresence = nil
        }
    }

    /* ---------------- Jam ---------------- */

    var jamActive: Bool { jam != nil }
    var jamCanControl: Bool { jam?.canControl ?? true }

    func jamDenied() {
        store?.showToast(tr("Μόνο ο διαχειριστής του Jam ελέγχει την αναπαραγωγή"))
    }

    var amJamAdmin: Bool { jam.map { $0.adminId == myId } ?? false }

    /// GET /me/jam at start: back into the Jam we were in.
    private func resumeJam() async {
        do {
            let j: Jam? = try await api.sget("/me/jam")
            if let j { apply(j) }
        } catch {}
    }

    private func fetchJam(_ id: String) async {
        do {
            let j: Jam = try await api.sget("/jams/\(enc(id))")
            apply(j)
        } catch {
            if (error as? APIError)?.code == 404 && jam?.id == id { endLocal(nil) }
        }
    }

    private func apply(_ j: Jam, poll: Bool = false) {
        if j.ended || !j.isMember {
            if jam?.id == j.id || jam == nil { endLocal(jam == nil ? nil : tr("Το Jam τελείωσε")) }
            return
        }
        let isNew = jam?.id != j.id
        if jam != j { jam = j }
        jamReceived = Date()
        if player?.jamLocked != !j.canControl { player?.jamLocked = !j.canControl }
        if player?.jamOn != true { player?.jamOn = true }
        if isNew {
            jamStartedAt = Date()
            startJamLoop(j.id)
        }
        // a change made here is on its way: don't let an older state undo it
        if poll && Date().timeIntervalSince(localChangeAt) < 1.5 { return }
        drive()
    }

    private func startJamLoop(_ id: String) {
        jamTask?.cancel()
        jamTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let j = self.jam, j.id == id else { return }
                do {
                    let n: Jam = try await self.api.poll("/jams/\(enc(id))?since=\(j.version)&wait=20")
                    if Task.isCancelled || self.jam?.id != id { return }
                    self.apply(n, poll: true)
                } catch {
                    if Task.isCancelled || error.isUnauthorized { return }
                    if (error as? APIError)?.code == 404 {
                        self.endLocal(tr("Δεν είσαι πια στο Jam"))
                        return
                    }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
        // drift check between updates (sync rule 2)
        driftTask?.cancel()
        driftTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, !Task.isCancelled, self.jam?.id == id else { return }
                if Date().timeIntervalSince(self.localChangeAt) > 2 { self.drive() }
            }
        }
    }

    /// Where the Jam is now (sync rule 1).
    private func expectedPosition() -> Double {
        guard let j = jam else { return 0 }
        var ms = Double(j.positionMs)
        if j.playing { ms += Date().timeIntervalSince(jamReceived) * 1000 }
        return max(0, ms / 1000)
    }

    /// Makes the player match the Jam (sync rule 2).
    private func drive() {
        guard let j = jam, let player else { return }
        guard let tid = j.trackId else {
            player.jamApply(trackId: nil, queue: j.queue, position: 0, playing: false)
            return
        }
        guard let t = store?.library.byId[tid] else {
            if missingToast != tid {
                missingToast = tid
                store?.showToast(tr("Το τραγούδι του Jam δεν είναι στη βιβλιοθήκη σου"))
            }
            return
        }
        var pos = expectedPosition()
        if t.duration > 0 && pos > t.duration - 1 {
            // the song is ending: the next state comes with /next
            if player.current?.id == tid { return }
            pos = max(0, t.duration - 2)
        }
        player.jamApply(trackId: tid, queue: j.queue.filter { store?.library.byId[$0] != nil }, position: pos, playing: j.playing)
    }

    /// Leave the Jam / it ended: back to listening alone (the current song keeps playing).
    private func endLocal(_ message: String?) {
        jamTask?.cancel()
        driftTask?.cancel()
        playbackTask?.cancel()
        jamTask = nil
        driftTask = nil
        let was = jam != nil
        jam = nil
        showJam = false
        player?.jamEnded()
        if was, let message { store?.showToast(message) }
    }

    func jamLocalChange() {
        guard let id = jam?.id else { return }
        localChangeAt = Date()
        playbackTask?.cancel()
        playbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled, let p = self.player else { return }
            var body: [String: Any] = ["positionMs": Int64(max(0, p.position) * 1000), "playing": p.isPlaying]
            if let t = p.current?.id { body["trackId"] = t }
            await self.putPlayback(id, body)
        }
    }

    private func putPlayback(_ id: String, _ body: [String: Any]) async {
        do {
            let n: Jam = try await api.ssend("PUT", "/jams/\(enc(id))/playback", body)
            localChangeAt = .distantPast
            apply(n)
        } catch {
            fail(error)
        }
    }

    func jamNext(from trackId: String?) {
        guard let id = jam?.id else { return }
        localChangeAt = .distantPast
        Task {
            do {
                let n: Jam = try await api.ssend("POST", "/jams/\(enc(id))/next", ["fromTrackId": jsonOrNull(trackId)])
                apply(n)
            } catch {
                fail(error)
            }
        }
    }

    func jamPick(_ ids: [String], start: Int) {
        guard let id = jam?.id, ids.indices.contains(start) else { return }
        let rest = Array(ids.dropFirst(start + 1).prefix(300))
        localChangeAt = Date()
        player?.jamApply(trackId: ids[start], queue: rest, position: 0, playing: true)
        Task { await putPlayback(id, ["trackId": ids[start], "positionMs": 0, "playing": true, "queue": rest]) }
    }

    func jamEnqueue(_ ids: [String], next: Bool) {
        guard let id = jam?.id, !ids.isEmpty else { return }
        Task {
            if await run({ try await api.sdo("POST", "/jams/\(enc(id))/queue", ["trackIds": ids, "next": next]) }) {
                store?.showToast(next ? tr("Θα παίξει μετά στο Jam") : tr("Προστέθηκε στην ουρά του Jam"))
            }
        }
    }

    /// "Start a Jam" with what I'm playing (my upcoming songs become its queue).
    func startJam(userIds: [String] = [], chatId: String? = nil) async {
        guard let p = player else { return }
        var body: [String: Any] = ["playing": p.isPlaying, "positionMs": Int64(max(0, p.position) * 1000), "queue": p.upNext.prefix(300).map { $0.id }]
        if let t = p.current?.id { body["trackId"] = t }
        if !userIds.isEmpty { body["userIds"] = userIds }
        if let chatId { body["chatId"] = chatId }
        do {
            let j: Jam = try await api.ssend("POST", "/jams", body)
            localChangeAt = Date()
            apply(j)
            store?.showToast(tr("Το Jam ξεκίνησε"))
        } catch {
            fail(error)
        }
    }

    @discardableResult
    func joinJam(_ jamId: String) async -> Bool {
        do {
            let j: Jam = try await api.ssend("POST", "/jams/\(enc(jamId))/join")
            invites.jams.removeAll { $0.jamId == jamId }
            localChangeAt = .distantPast
            apply(j)
            store?.showToast(tr("Μπήκες στο Jam"))
            return true
        } catch {
            if (error as? APIError)?.code == 410 {
                store?.showToast(tr("Αυτό το Jam έχει τελειώσει"))
            } else {
                fail(error)
            }
            return false
        }
    }

    /// Exit jam: back to listening alone.
    func leaveJam() {
        guard let id = jam?.id else { return }
        endLocal(tr("Έφυγες από το Jam"))
        Task { _ = try? await api.sdo("POST", "/jams/\(enc(id))/leave") }
    }

    func inviteToJam(userIds: [String] = [], chatId: String? = nil) async {
        guard let id = jam?.id else { return }
        var body: [String: Any] = [:]
        if !userIds.isEmpty { body["userIds"] = userIds }
        if let chatId { body["chatId"] = chatId }
        if await run({ try await api.sdo("POST", "/jams/\(enc(id))/invite", body) }) {
            store?.showToast(tr("Οι προσκλήσεις στάλθηκαν"))
        }
    }

    func setEveryoneControls(_ on: Bool) {
        guard let id = jam?.id else { return }
        Task {
            if let n: Jam = try? await api.ssend("PATCH", "/jams/\(enc(id))/settings", ["everyoneControls": on]) { apply(n) }
        }
    }

    func makeJamAdmin(_ userId: String) {
        guard let id = jam?.id else { return }
        Task {
            do {
                let n: Jam = try await api.ssend("PATCH", "/jams/\(enc(id))/settings", ["adminId": userId])
                apply(n)
            } catch {
                fail(error)
            }
        }
    }

    func removeFromJam(_ userId: String) {
        guard let id = jam?.id else { return }
        Task { _ = await run { try await api.sdo("DELETE", "/jams/\(enc(id))/members/\(enc(userId))") } }
    }

    /* ---------------- collaborative playlists ---------------- */

    /// A playlist I can edit: my own, or one where I'm a collaborator (not live Blends).
    func canEdit(_ p: Playlist) -> Bool {
        if p.blend { return false }
        return (store?.isOwn(p.id) ?? false) || p.myRole == "owner" || p.myRole == "admin" || p.myRole == "editor"
    }

    func collabPlaylist(_ id: String) -> Playlist? { collab.first { $0.id == id } }

    func collaborators(_ pid: String) async -> Collaborators? { try? await api.sget("/playlists/\(enc(pid))/collaborators") }

    func setCollaborator(_ pid: String, _ userId: String, admin: Bool) async -> Bool {
        let ok = await run { try await api.sdo("PUT", "/playlists/\(enc(pid))/collaborators/\(enc(userId))", ["role": admin ? "admin" : "editor"]) }
        if ok { store?.showToast(tr("Ο συνεργάτης προστέθηκε")) }
        return ok
    }

    /// `userId` = "me" leaves the playlist.
    func removeCollaborator(_ pid: String, _ userId: String) async -> Bool {
        let ok = await run { try await api.sdo("DELETE", "/playlists/\(enc(pid))/collaborators/\(enc(userId))") }
        if ok && userId == "me" { collab.removeAll { $0.id == pid } }
        return ok
    }

    private struct TrackIds: Decodable {
        var trackIds: [String]
        enum CodingKeys: String, CodingKey { case trackIds }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            trackIds = c.v(.trackIds, [])
        }
    }

    /// The server's new song order for a playlist (mine or a collaborative one).
    private func setTracks(_ pid: String, _ ids: [String]) {
        if let i = store?.playlists.firstIndex(where: { $0.id == pid }) { store?.playlists[i].trackIds = ids }
        if let i = collab.firstIndex(where: { $0.id == pid }) { collab[i].trackIds = ids }
        tick += 1
    }

    func playlistAdd(_ pid: String, _ ids: [String], name: String) async {
        do {
            let r: TrackIds = try await api.ssend("POST", "/playlists/\(enc(pid))/tracks", ["trackIds": ids])
            setTracks(pid, r.trackIds)
            store?.showToast(tr("Προστέθηκε στο \(name)"))
        } catch {
            fail(error)
        }
    }

    func playlistRemove(_ pid: String, _ ids: [String]) async {
        do {
            let r: TrackIds = try await api.ssend("DELETE", "/playlists/\(enc(pid))/tracks", ["trackIds": ids])
            setTracks(pid, r.trackIds)
        } catch {
            fail(error)
        }
    }

    /// Move up (-1) / Move down (+1).
    func playlistMove(_ pid: String, trackId: String, delta: Int) async {
        do {
            let r: TrackIds = try await api.ssend("POST", "/playlists/\(enc(pid))/move", ["trackId": trackId, "delta": delta])
            setTracks(pid, r.trackIds)
        } catch {
            fail(error)
        }
    }

    /// Drag and drop: the whole new order.
    func playlistOrder(_ pid: String, _ ids: [String]) async {
        setTracks(pid, ids)
        do {
            let r: TrackIds = try await api.ssend("PUT", "/playlists/\(enc(pid))/order", ["trackIds": ids])
            setTracks(pid, r.trackIds)
        } catch {
            fail(error)
        }
    }
}
