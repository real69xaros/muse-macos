import Foundation

extension KeyedDecodingContainer {
    /// Value for `key`, or `fallback` when it is missing, null or of another type.
    func v<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
    func opt<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

struct User: Codable, Hashable {
    var id: String
    var name: String
    var email: String

    enum CodingKeys: String, CodingKey { case id, name, email }
    init(id: String, name: String, email: String) {
        self.id = id
        self.name = name
        self.email = email
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.v(.name, "")
        email = c.v(.email, "")
    }
}

struct Auth: Decodable {
    var token: String?
    var user: User
}

struct UserWrap: Decodable {
    var user: User
}

struct Track: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var artist: String
    var artistList: [String]
    var albumArtist: String
    var album: String
    var year: Int?
    var genre: String
    var trackNumber: Int
    var discNumber: Int
    var duration: Double
    var coverUrl: String?
    var publicCoverUrl: String?
    var streamUrl: String?
    var hasLyrics: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, artist, albumArtist, album, year, genre, trackNumber, discNumber, duration, coverUrl, publicCoverUrl, streamUrl, hasLyrics
        case artistList = "artists"
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = c.v(.title, "")
        artist = c.v(.artist, "")
        artistList = c.v(.artistList, [])
        albumArtist = c.v(.albumArtist, "")
        album = c.v(.album, "")
        year = c.opt(.year)
        genre = c.v(.genre, "")
        trackNumber = c.v(.trackNumber, 0)
        discNumber = c.v(.discNumber, 0)
        duration = c.v(.duration, 0)
        coverUrl = c.opt(.coverUrl)
        publicCoverUrl = c.opt(.publicCoverUrl)
        streamUrl = c.opt(.streamUrl)
        hasLyrics = c.v(.hasLyrics, true)
    }

    var albumArtistOrArtist: String { albumArtist.isEmpty ? artist : albumArtist }
    var albumKey: String { "al:\(albumArtistOrArtist.lowercased())|\(album.lowercased())" }
    /// Every credited artist: the server's list, else split from the name ("A feat. B" → A, B).
    var artists: [String] {
        if !artistList.isEmpty { return artistList }
        let s = splitArtists(artist)
        return s.isEmpty ? [artist] : s
    }
    var artistKey: String { Muse.artistKey(artists.first ?? artist) }
}

func artistKey(_ name: String) -> String { "ar:\(name.trimmingCharacters(in: .whitespaces).lowercased())" }

func splitArtists(_ s: String) -> [String] {
    var x = s
    // commas, "&" and "/" are not split: they are part of real names ("Tyler, The Creator", "AC/DC")
    for sep in [" feat. ", " feat ", " ft. ", " ft ", " featuring ", " Feat. ", " Feat ", " Ft. ", " FT. ", " Featuring "] {
        x = x.replacingOccurrences(of: sep, with: ";")
    }
    var seen = Set<String>()
    var out: [String] = []
    for part in x.split(separator: ";") {
        let n = part.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "()")).trimmingCharacters(in: .whitespaces)
        if !n.isEmpty && seen.insert(n.lowercased()).inserted {
            out.append(n)
        }
    }
    return out
}

struct BlendUser: Codable, Hashable, Identifiable {
    var id: String = ""
    var name: String = ""
    var avatarUrl: String?
}

struct Playlist: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    /// Free text under the title (≤ 500 characters, "" = none).
    var desc: String
    var trackIds: [String]
    var isPublic: Bool
    var ownerId: String
    var ownerName: String
    var muse: Bool
    /// Live mutual-friend Blend (virtual playlist).
    var blend = false
    var matchPercent: Int?
    var periodDays: Int?
    var users: [BlendUser] = []
    var message: String?
    var key: String
    var colors: [String]
    var saved: Bool
    /// How many users have this playlist in their library.
    var saves: Int
    var imageUrl: String?
    var ownerAvatar: String?
    /// Has collaborators (social layer); `myRole` = "owner" | "admin" | "editor" | nil.
    var collaborative = false
    var myRole: String?

    enum CodingKeys: String, CodingKey {
        case id, name, desc, trackIds, ownerId, ownerName, muse, blend, matchPercent, periodDays, users, message, key, colors, saved, saves, imageUrl, ownerAvatar, collaborative, myRole
        case isPublic = "public"
    }

    init(id: String, name: String, trackIds: [String] = []) {
        self.id = id
        self.name = name
        self.desc = ""
        self.trackIds = trackIds
        isPublic = true
        ownerId = ""
        ownerName = ""
        muse = false
        key = ""
        colors = []
        saved = false
        saves = 0
        imageUrl = nil
        ownerAvatar = nil
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.v(.name, "")
        desc = c.v(.desc, "")
        trackIds = c.v(.trackIds, [])
        isPublic = c.v(.isPublic, true)
        ownerId = c.v(.ownerId, "")
        ownerName = c.v(.ownerName, "")
        muse = c.v(.muse, false)
        blend = c.v(.blend, false)
        matchPercent = c.opt(.matchPercent)
        periodDays = c.opt(.periodDays)
        users = c.v(.users, [])
        message = c.opt(.message)
        key = c.v(.key, "")
        colors = c.v(.colors, [])
        saved = c.v(.saved, false)
        saves = c.v(.saves, 0)
        imageUrl = c.opt(.imageUrl)
        ownerAvatar = c.opt(.ownerAvatar)
        collaborative = c.v(.collaborative, false)
        myRole = c.opt(.myRole)
    }
}

/// Colour theme, the same shape as on desktop / Android ({"preset","a1","a2","tint"}).
struct ThemePref: Codable, Hashable {
    var preset: String
    var a1: String
    var a2: String
    var tint: Bool

    init(preset: String = "muse", a1: String = "#965CD6", a2: String = "#F07062", tint: Bool = false) {
        self.preset = preset
        self.a1 = a1
        self.a2 = a2
        self.tint = tint
    }
    enum CodingKeys: String, CodingKey { case preset, a1, a2, tint }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        preset = c.v(.preset, "muse")
        a1 = c.v(.a1, "#965CD6")
        a2 = c.v(.a2, "#F07062")
        tint = c.v(.tint, false)
    }
}

struct Prefs: Codable, Hashable {
    var lang: String?
    var theme: ThemePref?
    /// 0 off, 1 shuffle, 2 Smart Shuffle
    var shuffle: Int?
    /// 0 off, 1 all, 2 one — JSON key `repeat`
    var repeatMode: Int?
    var crossfade: Int?
    var dataSaver: Bool?
    var discordRpc: Bool?
    var radio: Bool?

    enum CodingKeys: String, CodingKey {
        case lang, theme, shuffle, repeatMode = "repeat", crossfade, dataSaver, discordRpc, radio
    }
}

struct UserState: Codable {
    var playlists: [Playlist]
    var likedTrackIds: [String]
    var followedArtists: [String]
    var savedPlaylists: [Playlist]
    var prefs: Prefs?
    var avatarUrl: String?
    var libraryVersion: String

    enum CodingKeys: String, CodingKey { case playlists, likedTrackIds, followedArtists, savedPlaylists, prefs, avatarUrl, libraryVersion }

    init() {
        playlists = []
        likedTrackIds = []
        followedArtists = []
        savedPlaylists = []
        prefs = nil
        avatarUrl = nil
        libraryVersion = ""
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        playlists = c.v(.playlists, [])
        likedTrackIds = c.v(.likedTrackIds, [])
        followedArtists = c.v(.followedArtists, [])
        savedPlaylists = c.v(.savedPlaylists, [])
        prefs = c.opt(.prefs)
        avatarUrl = c.opt(.avatarUrl)
        libraryVersion = c.v(.libraryVersion, "")
    }
}

struct Page: Decodable {
    var items: [Track]
    var total: Int?
    enum CodingKeys: String, CodingKey { case items, total }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        items = c.v(.items, [])
        total = c.opt(.total)
    }
}

struct LyricLine: Decodable, Hashable {
    var time: Double
    var text: String
    enum CodingKeys: String, CodingKey { case time, text }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        time = c.v(.time, 0)
        text = c.v(.text, "")
    }
}

struct Lyrics: Decodable {
    var synced: Bool
    var lines: [LyricLine]
    enum CodingKeys: String, CodingKey { case synced, lines }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        synced = c.v(.synced, false)
        lines = c.v(.lines, [])
    }
}

struct ArtistInfo: Decodable {
    var bio: String?
    var imageUrl: String?
}

/// GET /library/streams — global stream counts for artist / album UIs.
struct StreamsResp: Decodable {
    var version: Int64 = 0
    var streams: [String: Int64] = [:]
    enum CodingKeys: String, CodingKey { case version, streams }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = c.v(.version, 0)
        streams = c.v(.streams, [:])
    }
}

/// One listen, for the server's listening stats (same as the desktop and Android apps).
struct Listen: Codable {
    var trackId: String
    var listenedMs: Int64
    var startedAt: Int64
    var tzOffset: Int
}

struct ErrorBody: Decodable {
    var error: String?
    var message: String?
}

/// Greek-friendly search folding: lowercase + strip accents, ς→σ.
func fold(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.count)
    for ch in s.lowercased() {
        switch ch {
        case "ά": out.append("α")
        case "έ": out.append("ε")
        case "ή": out.append("η")
        case "ί", "ϊ", "ΐ": out.append("ι")
        case "ό": out.append("ο")
        case "ύ", "ϋ", "ΰ": out.append("υ")
        case "ώ": out.append("ω")
        case "ς": out.append("σ")
        case "à", "á", "â", "ä", "ã": out.append("a")
        case "è", "é", "ê", "ë": out.append("e")
        case "ì", "í", "î", "ï": out.append("i")
        case "ò", "ó", "ô", "ö", "õ": out.append("o")
        case "ù", "ú", "û", "ü": out.append("u")
        default: out.append(ch)
        }
    }
    return out
}

/* ---------------- library index ---------------- */

struct Album: Hashable, Identifiable {
    var key: String
    var title: String
    var artist: String
    var artistKey: String
    var year: Int?
    var cover: String?
    var tracks: [Track]
    var id: String { key }
    var kind: String { tracks.count > 3 ? "Album" : (tracks.count > 1 ? "EP" : "Single") }
    var duration: Double { tracks.reduce(0) { $0 + $1.duration } }
}

struct Artist: Hashable, Identifiable {
    var key: String
    var name: String
    var cover: String?
    var tracks: [Track]
    var albums: [String]
    var appears: [String]
    var genres: [String]
    var id: String { key }
}

/// In-memory index built from the flat track list (same rules as the desktop and Android apps).
final class Library {
    let tracks: [Track]
    let byId: [String: Track]
    let albums: [String: Album]
    let albumOrder: [String]
    let artists: [String: Artist]
    let artistOrder: [String]
    private let searchKeys: [String: String]
    /// Folded names, built once (search runs on every keystroke).
    private let artistSearchKeys: [String: String]
    private let albumSearchKeys: [String: (title: String, artist: String)]

    static let empty = Library([])

    init(_ list: [Track]) {
        let fixed: [Track] = list.map { t in
            var t = t
            if t.artist.isEmpty { t.artist = tr("Άγνωστος καλλιτέχνης") }
            if t.album.isEmpty { t.album = tr("Άγνωστο album") }
            return t
        }
        tracks = fixed
        var byId: [String: Track] = [:]
        var keys: [String: String] = [:]
        var albumTracks: [String: [Track]] = [:]
        var albumSeen: [String] = []
        for t in fixed {
            byId[t.id] = t
            keys[t.id] = fold("\(t.title) \(t.artist) \(t.album)")
            if albumTracks[t.albumKey] == nil { albumSeen.append(t.albumKey) }
            albumTracks[t.albumKey, default: []].append(t)
        }
        self.byId = byId
        searchKeys = keys

        var albums: [String: Album] = [:]
        for k in albumSeen {
            let sorted = (albumTracks[k] ?? []).sorted { a, b in
                if a.discNumber != b.discNumber { return a.discNumber < b.discNumber }
                if a.trackNumber != b.trackNumber { return a.trackNumber < b.trackNumber }
                return a.title < b.title
            }
            guard let f = sorted.first else { continue }
            albums[k] = Album(
                key: k, title: f.album, artist: f.albumArtistOrArtist, artistKey: Muse.artistKey(f.albumArtistOrArtist),
                year: sorted.compactMap { $0.year }.first, cover: sorted.compactMap { $0.coverUrl }.first, tracks: sorted
            )
        }
        self.albums = albums
        albumSearchKeys = albums.mapValues { (title: fold($0.title), artist: fold($0.artist)) }
        albumOrder = albums.values.sorted { a, b in
            if (a.year ?? 0) != (b.year ?? 0) { return (a.year ?? 0) > (b.year ?? 0) }
            return a.title.lowercased() < b.title.lowercased()
        }.map { $0.key }

        struct Acc {
            var name: String
            var tracks: [Track] = []
            var albums: [String] = []
            var appears: [String] = []
            var genres: [String] = []
        }
        var acc: [String: Acc] = [:]
        func add(_ list: inout [String], _ v: String) {
            if !list.contains(v) { list.append(v) }
        }
        for t in fixed {
            for (i, name) in t.artists.enumerated() {
                let k = Muse.artistKey(name)
                var a = acc[k] ?? Acc(name: name)
                a.tracks.append(t)
                if !t.genre.isEmpty { add(&a.genres, t.genre) }
                if i == 0 && Muse.artistKey(t.albumArtistOrArtist) == k {
                    add(&a.albums, t.albumKey)
                } else {
                    add(&a.appears, t.albumKey)
                }
                acc[k] = a
            }
            // The album artist owns the album even if not credited on every track.
            let ak = Muse.artistKey(t.albumArtistOrArtist)
            var owner = acc[ak] ?? Acc(name: t.albumArtistOrArtist)
            add(&owner.albums, t.albumKey)
            acc[ak] = owner
        }
        var artists: [String: Artist] = [:]
        for (k, a) in acc where !a.tracks.isEmpty {
            let albs = a.albums.sorted { (albums[$0]?.year ?? 0) > (albums[$1]?.year ?? 0) }
            artists[k] = Artist(
                key: k, name: a.name,
                cover: albs.compactMap { albums[$0]?.cover }.first ?? a.tracks.compactMap { $0.coverUrl }.first,
                tracks: a.tracks, albums: albs, appears: a.appears.filter { !a.albums.contains($0) }, genres: a.genres
            )
        }
        self.artists = artists
        artistSearchKeys = artists.mapValues { fold($0.name) }
        artistOrder = artists.values.sorted { $0.name.lowercased() < $1.name.lowercased() }.map { $0.key }
    }

    /// Every word must be in title + artists + album ("snik sinefa" finds "Sinefa" by SNIK).
    /// Rank: exact title > title starts with the words > all words in the title >
    /// artist words match an artist and the rest the title > other (docs/SOCIAL_API.md).
    func search(_ q: String) -> [Track] {
        if q.trimmingCharacters(in: .whitespaces).count < 3 { return [] }
        let words = fold(q).split(separator: " ").map(String.init).filter { !$0.isEmpty }
        if words.isEmpty { return [] }
        let joined = words.joined(separator: " ")
        var hits: [(t: Track, rank: Int, i: Int)] = []
        for (i, t) in tracks.enumerated() {
            let k = searchKeys[t.id] ?? ""
            guard words.allSatisfy({ k.contains($0) }) else { continue }
            let title = fold(t.title)
            var rank = 0
            if title == joined {
                rank = 5
            } else if title.hasPrefix(joined) {
                rank = 4
            } else if words.allSatisfy({ title.contains($0) }) {
                rank = 3
            } else {
                let arts = t.artists.map { fold($0) }
                let inArtist = words.filter { w in arts.contains { $0.contains(w) } }
                let rest = words.filter { !inArtist.contains($0) }
                if !inArtist.isEmpty && rest.allSatisfy({ title.contains($0) }) { rank = rest.isEmpty ? 1 : 2 }
            }
            hits.append((t: t, rank: rank, i: i))
        }
        hits.sort { $0.rank != $1.rank ? $0.rank > $1.rank : $0.i < $1.i }
        return hits.map { $0.t }
    }
    func searchArtists(_ q: String) -> [Artist] {
        let raw = q.trimmingCharacters(in: .whitespaces)
        if raw.count < 3 { return [] }
        let f = fold(raw)
        if f.isEmpty { return [] }
        return artists.values.filter { (artistSearchKeys[$0.key] ?? fold($0.name)).contains(f) }.sorted { $0.tracks.count > $1.tracks.count }
    }
    func searchAlbums(_ q: String) -> [Album] {
        let raw = q.trimmingCharacters(in: .whitespaces)
        if raw.count < 3 { return [] }
        let f = fold(raw)
        if f.isEmpty { return [] }
        return albums.values.filter { a in
            let k = albumSearchKeys[a.key] ?? (title: fold(a.title), artist: fold(a.artist))
            return k.title.contains(f) || k.artist.contains(f)
        }
    }

    /// (key, name, song count), most songs first.
    func genres() -> [(key: String, name: String, count: Int)] {
        var counts: [String: (String, Int)] = [:]
        for t in tracks {
            for g in t.genre.split(separator: ";") {
                let name = g.trimmingCharacters(in: .whitespaces)
                if name.isEmpty { continue }
                let k = name.lowercased()
                let cur = counts[k] ?? (name, 0)
                counts[k] = (cur.0, cur.1 + 1)
            }
        }
        return counts.map { (key: $0.key, name: $0.value.0, count: $0.value.1) }.sorted { $0.count > $1.count }
    }
    func genreTracks(_ key: String) -> [Track] {
        tracks.filter { t in t.genre.split(separator: ";").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == key } }
    }
}

/* ---------------- Made by Muse charts ---------------- */

func chartTitle(_ p: Playlist) -> String {
    switch p.key {
    case "top50_global": return tr("Top 50 Παγκόσμια")
    case "top50_greece": return tr("Top 50 Ελλάδα")
    case "top50_muse": return "Muse Top 50"
    case "viral": return "Viral 50"
    case "hiphop": return "Hip-Hop Central"
    case "greek_hiphop": return tr("Ελληνικό Rap")
    case "pop": return "Pop Rising"
    case "dance": return "Dance Party"
    case "new": return tr("Νέες κυκλοφορίες")
    case "throwback": return "Throwback"
    case "chill": return "Chill Vibes"
    case "onrepeat": return tr("Σε επανάληψη")
    default: return p.name
    }
}

func chartDesc(_ p: Playlist) -> String {
    switch p.key {
    case "top50_global": return tr("Τα 50 τραγούδια που ακούγονται περισσότερο στο Muse αυτή τη στιγμή.")
    case "top50_greece": return tr("Τα 50 πιο δημοφιλή ελληνικά τραγούδια στο Muse.")
    case "top50_muse": return tr("Τα 50 τραγούδια που ακούγονται περισσότερο από όλους στο Muse.")
    case "viral": return tr("Τα τραγούδια που ανεβαίνουν πιο γρήγορα αυτή την εβδομάδα.")
    case "hiphop": return tr("Το καλύτερο hip-hop και rap του Muse.")
    case "greek_hiphop": return tr("Τα πιο δυνατά ελληνικά rap κομμάτια.")
    case "pop": return tr("Οι μεγαλύτερες pop επιτυχίες τώρα.")
    case "dance": return tr("Dance, house και electronic για πάρτι.")
    case "new": return tr("Οι πιο πρόσφατες κυκλοφορίες της βιβλιοθήκης.")
    case "throwback": return tr("Επιτυχίες από τα παλιά.")
    case "chill": return tr("Χαλαρά κομμάτια για να ηρεμήσεις.")
    case "onrepeat": return tr("Τα τραγούδια που ακούς περισσότερο τον τελευταίο μήνα.")
    default: return tr("Playlist από το Muse")
    }
}

func playlistTitle(_ p: Playlist) -> String { p.muse && !p.blend ? chartTitle(p) : p.name }

func playlistSavesLabel(_ n: Int) -> String? {
    if n <= 0 { return nil }
    return n == 1 ? tr("1 αποθήκευση") : tr("\(n) αποθηκεύσεις")
}

func playlistSub(_ p: Playlist, own: Bool) -> String {
    let base: String
    if p.blend { base = "Blend" }
    else if p.muse { base = "Playlist · Muse" }
    else if !own && !p.ownerName.isEmpty { base = "Playlist · \(p.ownerName)" }
    else { base = tr("Playlist · \(p.trackIds.count) τραγούδια") }
    if (p.isPublic || p.muse), let s = playlistSavesLabel(p.saves) { return "\(base) · \(s)" }
    return base
}

func fmtTime(_ s: Double) -> String {
    guard s.isFinite, s > 0 else { return "0:00" }
    let t = Int(s.rounded(.down))
    return String(format: "%d:%02d", t / 60, t % 60)
}

func fmtLong(_ s: Double) -> String {
    let m = Int(s / 60)
    if m >= 60 { return tr("\(m / 60) ώ \(m % 60) λ") }
    return tr("\(m) λεπτά")
}
