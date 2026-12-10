import Foundation

/* ---------------- social models (docs/SOCIAL_API.md) ---------------- */
// Same file in the iPhone and Mac apps. Decoding is tolerant (missing / null fields get defaults),
// like the rest of the app's models.

/// What someone listens to: live now, or the last song ("12 min ago").
struct Listening: Decodable, Hashable {
    var trackId: String
    var positionMs: Int64?
    var playing: Bool
    var live: Bool
    /// unix seconds
    var at: Int64
    /// They are in a Jam (offer "Join").
    var jamId: String?

    enum CodingKeys: String, CodingKey { case trackId, positionMs, playing, live, at, jamId }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        trackId = c.v(.trackId, "")
        positionMs = c.opt(.positionMs)
        playing = c.v(.playing, false)
        live = c.v(.live, false)
        at = c.v(.at, 0)
        jamId = c.opt(.jamId)
    }
}

/// A person: `{id, name, avatarUrl}` plus whatever the endpoint adds.
struct UserCard: Decodable, Hashable, Identifiable {
    var id: String
    var name: String
    var avatarUrl: String?
    var following: Bool?
    var mutual: Bool?
    var role: String?
    var listening: Listening?

    enum CodingKeys: String, CodingKey { case id, name, avatarUrl, following, mutual, role, listening }
    init(id: String, name: String, avatarUrl: String? = nil) {
        self.id = id
        self.name = name
        self.avatarUrl = avatarUrl
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, "")
        name = c.v(.name, "")
        avatarUrl = c.opt(.avatarUrl)
        following = c.opt(.following)
        mutual = c.opt(.mutual)
        role = c.opt(.role)
        listening = c.opt(.listening)
    }
    var isAdmin: Bool { role == "admin" }
}

struct ActivityItem: Decodable, Hashable, Identifiable {
    var user: UserCard
    var listening: Listening
    var id: String { user.id }
}

struct TopTrack: Decodable, Hashable {
    var trackId: String
    var plays: Int
    enum CodingKeys: String, CodingKey { case trackId, plays }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        trackId = c.v(.trackId, "")
        plays = c.v(.plays, 0)
    }
}

struct ProfilePlaylist: Decodable, Hashable, Identifiable {
    var id: String
    var name: String
    var imageUrl: String?
    var trackCount: Int
    var saves: Int
    var coverTrackId: String?
    enum CodingKeys: String, CodingKey { case id, name, imageUrl, trackCount, saves, coverTrackId }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, "")
        name = c.v(.name, "")
        imageUrl = c.opt(.imageUrl)
        trackCount = c.v(.trackCount, 0)
        saves = c.v(.saves, 0)
        coverTrackId = c.opt(.coverTrackId)
    }
}

struct Profile: Decodable {
    var id: String
    var name: String
    var avatarUrl: String?
    var joinedAt: Int64
    var bio: String
    var pinnedTrackId: String?
    var followers: Int
    var following: Int
    var isFollowing: Bool
    var followsMe: Bool
    var blocked: Bool
    var isMe: Bool
    var listening: Listening?
    var topTracks: [TopTrack]
    var playlists: [ProfilePlaylist]

    enum CodingKeys: String, CodingKey {
        case id, name, avatarUrl, joinedAt, bio, pinnedTrackId, followers, following, isFollowing, followsMe, blocked, isMe, listening, topTracks, playlists
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, "")
        name = c.v(.name, "")
        avatarUrl = c.opt(.avatarUrl)
        joinedAt = c.v(.joinedAt, 0)
        bio = c.v(.bio, "")
        pinnedTrackId = c.opt(.pinnedTrackId)
        followers = c.v(.followers, 0)
        following = c.v(.following, 0)
        isFollowing = c.v(.isFollowing, false)
        followsMe = c.v(.followsMe, false)
        blocked = c.v(.blocked, false)
        isMe = c.v(.isMe, false)
        listening = c.opt(.listening)
        topTracks = c.v(.topTracks, [])
        playlists = c.v(.playlists, [])
    }
    var card: UserCard { UserCard(id: id, name: name, avatarUrl: avatarUrl) }
}

/// GET /me/social
struct MySocial: Decodable {
    var pinnedTrackId: String?
    var shareActivity: Bool
    var bio: String
    enum CodingKeys: String, CodingKey { case pinnedTrackId, shareActivity, bio }
    init() {
        pinnedTrackId = nil
        shareActivity = true
        bio = ""
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        pinnedTrackId = c.opt(.pinnedTrackId)
        shareActivity = c.v(.shareActivity, true)
        bio = c.v(.bio, "")
    }
}

/// Data for drawing a message card without a lookup.
struct MessageMeta: Decodable, Hashable {
    var title: String?
    var subtitle: String?
    var coverTrackId: String?
    var artistId: String?
    var collab: Bool?
    enum CodingKeys: String, CodingKey { case title, subtitle, coverTrackId, artistId, collab }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = c.opt(.title)
        subtitle = c.opt(.subtitle)
        coverTrackId = c.opt(.coverTrackId)
        // artistId may be a number on some servers
        artistId = c.opt(.artistId) ?? (c.opt(.artistId) as Int?).map { String($0) }
        collab = c.opt(.collab)
    }
}

struct Message: Decodable, Hashable, Identifiable {
    var id: Int64
    var chatId: String
    var senderId: String?
    /// text, track, playlist, album, artist, jam, group_invite, system, deleted
    var kind: String
    var text: String?
    var ref: String?
    var meta: MessageMeta?
    /// unix seconds
    var createdAt: Int64

    enum CodingKeys: String, CodingKey { case id, chatId, senderId, kind, text, ref, meta, createdAt }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, 0)
        chatId = c.v(.chatId, "")
        senderId = c.opt(.senderId)
        kind = c.v(.kind, "text")
        text = c.opt(.text)
        ref = c.opt(.ref)
        meta = c.opt(.meta)
        createdAt = c.v(.createdAt, 0)
    }
    var isCard: Bool { ["track", "playlist", "album", "artist", "jam", "group_invite"].contains(kind) }
}

struct ReadMark: Decodable, Hashable {
    var userId: String
    var lastRead: Int64
    enum CodingKeys: String, CodingKey { case userId, lastRead }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        userId = c.v(.userId, "")
        lastRead = c.v(.lastRead, 0)
    }
}

struct MessagesPage: Decodable {
    var messages: [Message]
    var reads: [ReadMark]
    enum CodingKeys: String, CodingKey { case messages, reads }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        messages = c.v(.messages, [])
        reads = c.v(.reads, [])
    }
}

/// The running group Jam of a chat.
struct ChatJam: Decodable, Hashable {
    var id: String
    var members: Int
    enum CodingKeys: String, CodingKey { case id, members }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, "")
        members = c.v(.members, 0)
    }
}

struct Chat: Decodable, Hashable, Identifiable {
    var id: String
    /// "dm" | "group"
    var kind: String
    var name: String
    var imageUrl: String?
    var other: UserCard?
    /// my role: "admin" | "member"
    var role: String
    var muted: Bool
    var unread: Int
    var memberCount: Int
    var updatedAt: Int64
    var lastRead: Int64
    var lastMessage: Message?
    // GET /chats/:id only
    var members: [UserCard]
    var invited: [UserCard]
    var jam: ChatJam?

    enum CodingKeys: String, CodingKey { case id, kind, name, imageUrl, other, role, muted, unread, memberCount, updatedAt, lastRead, lastMessage, members, invited, jam }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, "")
        kind = c.v(.kind, "dm")
        name = c.v(.name, "")
        imageUrl = c.opt(.imageUrl)
        other = c.opt(.other)
        role = c.v(.role, "member")
        muted = c.v(.muted, false)
        unread = c.v(.unread, 0)
        memberCount = c.v(.memberCount, 0)
        updatedAt = c.v(.updatedAt, 0)
        lastRead = c.v(.lastRead, 0)
        lastMessage = c.opt(.lastMessage)
        members = c.v(.members, [])
        invited = c.v(.invited, [])
        jam = c.opt(.jam)
    }
    var isGroup: Bool { kind == "group" }
    var isAdmin: Bool { role == "admin" }
    /// Avatar path: the other person in a 1-on-1 chat, the group image otherwise.
    var avatarPath: String? { other?.avatarUrl ?? imageUrl }
    var avatarSeed: String { other?.id ?? id }
}

struct ChatTop: Decodable {
    var since: Int64
    var tracks: [TopTrack]
    enum CodingKeys: String, CodingKey { case since, tracks }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        since = c.v(.since, 0)
        tracks = c.v(.tracks, [])
    }
}

struct GroupInvite: Decodable, Hashable, Identifiable {
    var chatId: String
    var name: String
    var memberCount: Int
    var inviter: UserCard?
    var createdAt: Int64
    var id: String { chatId }
    enum CodingKeys: String, CodingKey { case chatId, name, memberCount, inviter, createdAt }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        chatId = c.v(.chatId, "")
        name = c.v(.name, "")
        memberCount = c.v(.memberCount, 0)
        inviter = c.opt(.inviter)
        createdAt = c.v(.createdAt, 0)
    }
}

struct JamInvite: Decodable, Hashable, Identifiable {
    var jamId: String
    var inviter: UserCard?
    var host: UserCard?
    var chatId: String?
    var memberCount: Int
    var id: String { jamId }
    enum CodingKeys: String, CodingKey { case jamId, inviter, host, chatId, memberCount }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        jamId = c.v(.jamId, "")
        inviter = c.opt(.inviter)
        host = c.opt(.host)
        chatId = c.opt(.chatId)
        memberCount = c.v(.memberCount, 0)
    }
}

struct Invites: Decodable {
    var groups: [GroupInvite]
    var jams: [JamInvite]
    enum CodingKeys: String, CodingKey { case groups, jams }
    init() {
        groups = []
        jams = []
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        groups = c.v(.groups, [])
        jams = c.v(.jams, [])
    }
    var isEmpty: Bool { groups.isEmpty && jams.isEmpty }
}

struct PulseJam: Decodable, Hashable {
    var id: String
    var version: Int64
    enum CodingKeys: String, CodingKey { case id, version }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, "")
        version = c.v(.version, 0)
    }
}

/// GET /me/pulse
struct Pulse: Decodable {
    var seq: Int64
    var unread: Int
    var invites: Int
    var jam: PulseJam?
    enum CodingKeys: String, CodingKey { case seq, unread, invites, jam }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        seq = c.v(.seq, 0)
        unread = c.v(.unread, 0)
        invites = c.v(.invites, 0)
        jam = c.opt(.jam)
    }
}

/// Listening together. `ended` = it is over (the other fields are then empty).
struct Jam: Decodable, Equatable {
    var id: String
    var ended: Bool
    var adminId: String
    var everyoneControls: Bool
    var chatId: String?
    var chatName: String?
    var members: [UserCard]
    var invited: [UserCard]
    var isMember: Bool
    var canControl: Bool
    var trackId: String?
    var positionMs: Int64
    var playing: Bool
    var queue: [String]
    var version: Int64
    var serverMs: Int64
    var updatedMs: Int64
    /// Server time (ms) when the timeline holds `anchorPositionMs`; often in the future (a scheduled
    /// start). An older server sends neither: then the anchor is `positionMs` at `serverMs`.
    var anchorMs: Int64
    var anchorPositionMs: Int64
    /// The server sent `anchorMs` (> 0): it understands `atMs` on /next (early, gapless reports).
    var hasAnchor: Bool
    var inviteToken: String?
    var memberCount: Int
    var maxMembers: Int

    enum CodingKeys: String, CodingKey {
        case id, ended, adminId, everyoneControls, chatId, chatName, members, invited, isMember, canControl, trackId, positionMs, playing, queue, version, serverMs, updatedMs, anchorMs, anchorPositionMs, inviteToken, memberCount, maxMembers
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.v(.id, "")
        ended = c.v(.ended, false)
        adminId = c.v(.adminId, "")
        everyoneControls = c.v(.everyoneControls, false)
        chatId = c.opt(.chatId)
        chatName = c.opt(.chatName)
        members = c.v(.members, [])
        invited = c.v(.invited, [])
        isMember = c.v(.isMember, false)
        canControl = c.v(.canControl, false)
        trackId = c.opt(.trackId)
        positionMs = c.v(.positionMs, 0)
        playing = c.v(.playing, false)
        queue = c.v(.queue, [])
        version = c.v(.version, 0)
        serverMs = c.v(.serverMs, 0)
        updatedMs = c.v(.updatedMs, 0)
        let anchor: Int64? = c.opt(.anchorMs)
        hasAnchor = (anchor ?? 0) > 0
        anchorMs = hasAnchor ? (anchor ?? serverMs) : serverMs
        anchorPositionMs = c.opt(.anchorPositionMs) ?? positionMs
        inviteToken = c.opt(.inviteToken)
        memberCount = c.v(.memberCount, 0)
        maxMembers = c.v(.maxMembers, 20)
    }
    /// Song position (ms) the Jam's timeline holds at server time `t` (negative = not started yet).
    func target(at t: Double) -> Double {
        playing ? Double(anchorPositionMs) + (t - Double(anchorMs)) : Double(anchorPositionMs)
    }
    func isAdmin(_ userId: String) -> Bool { adminId == userId }
    var capacityLabel: String {
        let n = memberCount > 0 ? memberCount : members.count
        let max = maxMembers > 0 ? maxMembers : 20
        return "\(n)/\(max)"
    }
    var shareURL: URL? {
        guard let t = inviteToken?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let eid = id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
        let et = t.addingPercentEncoding(withAllowedCharacters: allowed) ?? t
        return URL(string: "https://usemuse.space/j/\(eid)?t=\(et)")
    }
}

/// GET /time
struct ServerTime: Decodable {
    var t: Double
}

struct Collaborators: Decodable {
    var owner: UserCard?
    var collaborators: [UserCard]
    var myRole: String?
    enum CodingKeys: String, CodingKey { case owner, collaborators, myRole }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        owner = c.opt(.owner)
        collaborators = c.v(.collaborators, [])
        myRole = c.opt(.myRole)
    }
}

/// Something sent to a chat as a tappable card ("Send to…").
struct ShareItem: Identifiable, Hashable {
    /// track, playlist, album, artist
    var kind: String
    var ref: String
    var title: String
    var subtitle: String
    var coverTrackId: String?
    var coverPath: String?
    var collab = false

    var id: String { kind + ":" + ref }

    var meta: [String: Any] {
        var m: [String: Any] = ["title": title]
        if !subtitle.isEmpty { m["subtitle"] = subtitle }
        if let coverTrackId { m["coverTrackId"] = coverTrackId }
        if collab { m["collab"] = true }
        return m
    }

    static func track(_ t: Track) -> ShareItem {
        ShareItem(kind: "track", ref: t.id, title: t.title, subtitle: t.artist, coverTrackId: t.id, coverPath: t.coverUrl)
    }
    static func album(_ a: Album) -> ShareItem {
        ShareItem(kind: "album", ref: a.title, title: a.title, subtitle: a.artist, coverTrackId: a.tracks.first?.id, coverPath: a.cover)
    }
    static func artist(_ a: Artist) -> ShareItem {
        ShareItem(kind: "artist", ref: a.name, title: a.name, subtitle: "", coverTrackId: nil, coverPath: a.cover)
    }
    static func playlist(_ p: Playlist, cover: String?) -> ShareItem {
        ShareItem(kind: "playlist", ref: p.id, title: playlistTitle(p), subtitle: p.muse ? "Muse" : p.ownerName, coverTrackId: p.trackIds.first, coverPath: cover, collab: p.collaborative)
    }
}

/* ---------------- relative times ---------------- */

/// "just now", "12 min ago", "3 h ago", "2 d ago", else the date.
func agoText(_ unixSeconds: Int64) -> String {
    let s = max(0, Int64(Date().timeIntervalSince1970) - unixSeconds)
    if s < 60 { return tr("μόλις τώρα") }
    if s < 3600 { return tr("πριν από \(s / 60) λεπ.") }
    if s < 86_400 { return tr("πριν από \(s / 3600) ώρ.") }
    if s < 7 * 86_400 { return tr("πριν από \(s / 86_400) ημ.") }
    return shortDate(unixSeconds)
}

func shortDate(_ unixSeconds: Int64) -> String {
    let f = DateFormatter()
    f.dateFormat = "d/M/yy"
    return f.string(from: Date(timeIntervalSince1970: TimeInterval(unixSeconds)))
}

/// Chat list / bubble time: today "14:05", this week the day, else the date.
func chatTime(_ unixSeconds: Int64) -> String {
    let d = Date(timeIntervalSince1970: TimeInterval(unixSeconds))
    let f = DateFormatter()
    if Calendar.current.isDateInToday(d) {
        f.dateFormat = "HH:mm"
    } else if Date().timeIntervalSince(d) < 6 * 86_400 {
        f.locale = Locale(identifier: L10n.lang)
        f.dateFormat = "EEE"
    } else {
        f.dateFormat = "d/M/yy"
    }
    return f.string(from: d)
}

func initials(_ name: String) -> String {
    let parts = name.split(separator: " ").prefix(2)
    let s = parts.compactMap { $0.first.map { String($0).uppercased() } }.joined()
    return s.isEmpty ? "?" : s
}

/* ---------------- API ---------------- */

extension API {
    private static let socialDecoder = JSONDecoder()

    /// GET returning JSON (`null` → nil for optional results).
    func sget<T: Decodable>(_ path: String) async throws -> T {
        let (_, data, _) = try await call("GET", path)
        return try Self.socialDecode(data)
    }

    /// POST / PUT / PATCH / DELETE returning JSON.
    func ssend<T: Decodable>(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> T {
        let (_, data, _) = try await call(method, path, json: body)
        return try Self.socialDecode(data)
    }

    /// A request whose answer we don't need (204 etc.).
    func sdo(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws {
        _ = try await call(method, path, json: body)
    }

    /// GET /time: the server clock in ms (float, µs precision) for the Jam clock sync. No auth needed.
    func time() async throws -> Double {
        let (_, data, _) = try await call("GET", "/time")
        let r: ServerTime = try Self.socialDecode(data)
        return r.t
    }

    /// Long poll (pulse, jam): the server waits up to `wait` seconds, so the timeout is longer than usual.
    func poll<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: urlString(path)) else { throw APIError(code: 0, message: "bad url") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 50)
        if let t = token { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError(code: 0, message: "no response") }
        if http.statusCode == 401 { throw APIError(code: 401, message: "UNAUTHORIZED") }
        if !(200...299).contains(http.statusCode) {
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw APIError(code: http.statusCode, message: body?.error ?? body?.message ?? "HTTP \(http.statusCode)")
        }
        return try Self.socialDecode(data)
    }

    private static func socialDecode<T: Decodable>(_ data: Data) throws -> T {
        return try socialDecoder.decode(T.self, from: data.isEmpty ? Data("null".utf8) : data)
    }
}

/// JSON null for request bodies.
func jsonOrNull(_ s: String?) -> Any { s.map { $0 as Any } ?? NSNull() }
