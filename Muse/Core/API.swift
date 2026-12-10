import Foundation

/// HTTP error from the server (network problems are URLErrors > offline mode).
struct APIError: LocalizedError {
    let code: Int
    let message: String
    var errorDescription: String? { message }
}

extension Error {
    var isUnauthorized: Bool { (self as? APIError)?.code == 401 }
    /// No connection / server unreachable (not an HTTP error / cancelled task).
    var isNetwork: Bool {
        guard let e = self as? URLError else { return false }
        switch e.code {
        case .cancelled, .userCancelledAuthentication, .userAuthenticationRequired:
            return false
        default:
            return true
        }
    }
}

func enc(_ s: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

/// The login token. On the Mac it lives in a file only this user can read
/// (~/Library/Application Support/Muse/session, mode 0600). The Keychain would ask for the
/// Mac password after every update, because the app is not signed with an Apple Developer ID.
enum Keychain {
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Muse", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }
    private static var file: URL { dir.appendingPathComponent("session") }

    static func get() -> String? {
        guard let d = try? Data(contentsOf: file), let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    static func set(_ token: String?) {
        guard let token, let data = token.data(using: .utf8) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
    }
}

final class API {
    static let shared = API()
    static let base = "https://api.usemuse.space"
    static let host = "api.usemuse.space"

    var token: String? {
        didSet { Keychain.set(token) }
    }
    let session: URLSession
    private let decoder = JSONDecoder()

    private init() {
        token = Keychain.get()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 300 << 20)
        cfg.httpAdditionalHeaders = ["User-Agent": "Muse-macOS"]
        session = URLSession(configuration: cfg)
    }

    func urlString(_ path: String) -> String {
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return path }
        return API.base + "/" + path.drop(while: { $0 == "/" })
    }

    /// Adds the login token as `?token=` (streams and covers are loaded without our headers).
    private func withToken(_ s: String) -> URL? {
        guard let t = token, URL(string: s)?.host == API.host else { return URL(string: s) }
        return URL(string: s + (s.contains("?") ? "&" : "?") + "token=" + enc(t))
    }

    /// Data saver (Settings): the player asks the server for the 128 kbps version.
    var dataSaver = false
    /// `low` = 128 kbps (data saver). Downloads always use the original file.
    /// `download` = offline download: the server counts it on its own, bigger limit.
    func streamURL(_ t: Track, low: Bool = false, download: Bool = false) -> URL? {
        var s = urlString(t.streamUrl ?? "/stream/\(enc(t.id))")
        if low { s += (s.contains("?") ? "&" : "?") + "q=low" }
        if download { s += (s.contains("?") ? "&" : "?") + "dl=1" }
        return withToken(s)
    }

    func coverURL(_ path: String?, size: Int) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        let s = urlString(path)
        return withToken(s + (s.contains("?") ? "&" : "?") + "size=\(size)")
    }

    func oauthStartURL(provider: String, loginId: String, invite: String = "") -> URL? {
        var path = "/auth/\(provider)/start?login_id=\(enc(loginId))"
        let inv = invite.trimmingCharacters(in: .whitespacesAndNewlines)
        if !inv.isEmpty { path += "&invite=\(enc(inv))" }
        return URL(string: urlString(path))
    }

    @discardableResult
    func call(_ method: String, _ path: String, json: Any? = nil, raw: Data? = nil, contentType: String? = nil, auth: String? = nil, headers: [String: String] = [:]) async throws -> (Int, Data, HTTPURLResponse) {
        guard let url = URL(string: urlString(path)) else { throw APIError(code: 0, message: "bad url") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let t = auth ?? token { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let json {
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        } else if let raw {
            req.httpBody = raw
            req.setValue(contentType ?? "application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError(code: 0, message: "no response") }
        if http.statusCode == 401 { throw APIError(code: 401, message: "UNAUTHORIZED") }
        if http.statusCode == 304 { return (304, data, http) }
        if !(200...299).contains(http.statusCode) {
            let body = try? decoder.decode(ErrorBody.self, from: data)
            throw APIError(code: http.statusCode, message: body?.error ?? body?.message ?? tr("Σφάλμα διακομιστή (\(http.statusCode))"))
        }
        return (http.statusCode, data, http)
    }

    func get<T: Decodable>(_ path: String) async throws -> T {
        let (_, data, _) = try await call("GET", path)
        return try decoder.decode(T.self, from: data)
    }
    /// Whatever the server answered (status 200 always) - for endpoints that return `null` / no JSON.
    func getAny(_ path: String) async -> [String: Any] {
        guard let (_, data, _) = try? await call("GET", path) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func send<T: Decodable>(_ method: String, _ path: String, _ body: [String: Any]) async throws -> T {
        let (_, data, _) = try await call(method, path, json: body)
        return try decoder.decode(T.self, from: data)
    }

    /* ---------- endpoints (same as the Android app) ---------- */

    func login(_ login: String, _ password: String) async throws -> Auth {
        try await send("POST", "/auth/login", ["login": login, "password": password])
    }
    func signup(name: String, email: String, password: String, invite: String) async throws -> Auth {
        var b: [String: Any] = ["name": name, "email": email, "password": password]
        if !invite.trimmingCharacters(in: .whitespaces).isEmpty { b["inviteCode"] = invite.trimmingCharacters(in: .whitespaces) }
        return try await send("POST", "/auth/signup", b)
    }
    func forgot(_ email: String) async throws { try await call("POST", "/auth/forgot", json: ["email": email]) }
    func logout(_ old: String?) async {
        guard let old else { return }
        _ = try? await call("POST", "/auth/logout", auth: old)
    }
    func me() async throws -> User { (try await get("/auth/me") as UserWrap).user }
    func updateMe(name: String) async throws -> User { (try await send("PATCH", "/me", ["name": name]) as UserWrap).user }

    /// PUT /me/avatar - raw image bytes (server crops/resizes to JPEG). Returns the new `/media/` URL.
    func putAvatar(_ jpeg: Data) async throws -> String {
        let (_, data, _) = try await call("PUT", "/me/avatar", raw: jpeg, contentType: "application/octet-stream")
        let o = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let url = o["avatarUrl"] as? String else { throw APIError(code: 500, message: "upload failed") }
        return url
    }
    func deleteAvatar() async throws { try await call("DELETE", "/me/avatar") }

    /// PUT /playlists/:id/image - raw image bytes; returns the new `/media/` URL.
    func putPlaylistImage(_ id: String, _ jpeg: Data) async throws -> String {
        let (_, data, _) = try await call("PUT", "/playlists/\(enc(id))/image", raw: jpeg, contentType: "application/octet-stream")
        let o = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let url = o["imageUrl"] as? String else { throw APIError(code: 500, message: "upload failed") }
        return url
    }
    func deletePlaylistImage(_ id: String) async throws { try await call("DELETE", "/playlists/\(enc(id))/image") }

    /// GET /me/export (GDPR): the whole account as pretty-printed JSON.
    func exportData() async throws -> Data {
        let (_, data, _) = try await call("GET", "/me/export")
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else {
            throw APIError(code: 500, message: tr("Το αρχείο εξαγωγής δεν είναι έγκυρο JSON"))
        }
        return data
    }

    /// nil when nothing changed since `etag` (HTTP 304).
    func state(etag: String) async throws -> (UserState, String)? {
        let (code, data, http) = try await call("GET", "/me/state", headers: etag.isEmpty ? [:] : ["If-None-Match": etag])
        if code == 304 { return nil }
        return (try decoder.decode(UserState.self, from: data), http.value(forHTTPHeaderField: "ETag") ?? "")
    }

    func tracks() async throws -> [Track] {
        var all: [Track] = []
        var off = 0
        while true {
            let p: Page = try await get("/library/tracks?offset=\(off)&limit=1000")
            all += p.items
            off += p.items.count
            if p.items.count < 1000 || (p.total.map { all.count >= $0 } ?? false) { break }
        }
        return all
    }

    func lyrics(_ id: String) async -> Lyrics? {
        guard let l: Lyrics = try? await get("/lyrics/\(enc(id))"), !l.lines.isEmpty else { return nil }
        return l
    }
    func artistInfo(_ name: String) async -> ArtistInfo? { try? await get("/artists/\(enc(name))/info") }

    func putPlaylist(_ p: Playlist) async throws {
        try await call("PUT", "/playlists/\(enc(p.id))", json: ["name": p.name, "public": p.isPublic, "trackIds": p.trackIds, "desc": p.desc])
    }
    func getPlaylist(_ id: String) async throws -> Playlist { try await get("/playlists/\(enc(id))") }
    func savePlaylist(_ id: String, _ on: Bool) async throws { try await call(on ? "PUT" : "DELETE", "/playlists/\(enc(id))/save") }
    func deletePlaylist(_ id: String) async throws { try await call("DELETE", "/playlists/\(enc(id))") }
    func searchPlaylists(_ q: String) async throws -> [Playlist] { try await get("/search/playlists?q=\(enc(q))") }
    func charts() async throws -> [Playlist] { try await get("/charts") }
    func setLike(_ id: String, _ on: Bool) async throws { try await call(on ? "PUT" : "DELETE", "/likes/\(enc(id))") }
    func setFollow(_ artist: String, _ on: Bool) async throws { try await call(on ? "PUT" : "DELETE", "/follows/\(enc(artist))") }

    func listened(_ ls: [Listen]) async throws {
        guard !ls.isEmpty else { return }
        let data = try JSONEncoder().encode(ls)
        try await call("POST", "/plays/batch", raw: data, contentType: "application/json")
    }

    /// nil while the user is still in the browser (HTTP 202).
    /* ---- Discord account linked for status (shown from PC / Android, also with Discord closed) ---- */
    func discordStatus() async throws -> [String: Any] {
        let (_, data, _) = try await call("GET", "/me/discord")
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    func discordLink(_ loginId: String) async throws -> URL? {
        let (_, data, _) = try await call("POST", "/me/discord/link", json: ["login_id": loginId])
        return ((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["url"] as? String).flatMap(URL.init(string:))
    }
    /// nil while the user is still in the browser
    func discordLinkPoll(_ loginId: String) async throws -> [String: Any]? {
        let (code, data, _) = try await call("GET", "/auth/oauth/poll?login_id=\(enc(loginId))")
        if code == 202 || data.isEmpty { return nil }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    func discordUnlink() async throws { try await call("DELETE", "/me/discord") }
    /// Access token for the status (the server refreshes it); nil = not linked for status.
    func discordToken() async -> (appId: UInt64, token: String)? {
        let o = await getAny("/me/discord/token")
        guard let tok = o["accessToken"] as? String, !tok.isEmpty else { return nil }
        let app = (o["appId"] as? NSNumber)?.uint64Value ?? (o["appId"] as? String).flatMap { UInt64($0) } ?? DiscordPresence.appIDNumber
        return (app, tok)
    }
    /* ---- Prentzas ID linked as an extra sign-in method ---- */
    func prentzasStatus() async throws -> [String: Any] {
        let (_, data, _) = try await call("GET", "/me/prentzas")
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    func prentzasLink(_ loginId: String) async throws -> URL? {
        let (_, data, _) = try await call("POST", "/me/prentzas/link", json: ["login_id": loginId])
        return ((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["url"] as? String).flatMap(URL.init(string:))
    }
    /// nil while the user is still in the browser
    func prentzasLinkPoll(_ loginId: String) async throws -> [String: Any]? {
        let (code, data, _) = try await call("GET", "/auth/oauth/poll?login_id=\(enc(loginId))")
        if code == 202 || data.isEmpty { return nil }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    func prentzasUnlink() async throws { try await call("DELETE", "/me/prentzas") }
    /// Live "what's playing" for the admin panel; nil = paused / stopped.
    /// `next`: the song that plays next, so the server has it ready (Next starts at once).
    func nowPlaying(_ trackId: String?, next: String? = nil) async throws {
        try await call("POST", "/me/now-playing", json: ["trackId": trackId.map { $0 as Any } ?? NSNull(), "nextId": next.map { $0 as Any } ?? NSNull(), "low": dataSaver] as [String: Any])
    }
    func oauthPoll(_ loginId: String) async throws -> Auth? {
        let (code, data, _) = try await call("GET", "/auth/oauth/poll?login_id=\(enc(loginId))")
        if code == 202 || data.isEmpty { return nil }
        return try decoder.decode(Auth.self, from: data)
    }

    /// Global stream counts (Spotify-style). Empty `streams` when `v` is still current.
    func streams(_ ids: [String], v: Int64 = 0) async throws -> StreamsResp {
        guard !ids.isEmpty else { return StreamsResp() }
        let q = ids.prefix(250).map(enc).joined(separator: ",")
        return try await get("/library/streams?ids=\(q)&v=\(v)")
    }
}
