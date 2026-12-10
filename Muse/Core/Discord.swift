import Foundation

/* ---------------- Discord status (same protocol as the Windows app) ----------------
 * Two ways, both ending in the same status:
 *  1. The Discord app is running: standard Discord RPC over its local socket (discord-ipc-N).
 *  2. Account linked (Discord → "Muse" authorized once in the browser): the server refreshes the
 *     token (GET /me/discord/token) and we report the presence straight to Discord's API. The status
 *     then shows on the profile even with the Discord app closed, from any device.
 * When both are available the API wins and the app socket is cleared, so the profile never shows
 * Muse twice.
 */

/// What is playing, in the shape both Discord APIs expect.
struct DiscordNowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String = ""
    var coverURL: String?
    var logoURL: String?
    /// Web player pages opened from the song title / artist / cover in Discord.
    var songURL: String?
    var artistURL: String?
    var position: Double
    var duration: Double
    var paused: Bool

    /// Discord limits: 2…128 characters for text, 256 for URLs.
    static func fit(_ s: String) -> String {
        var t = String(s.prefix(128))
        while t.count < 2 { t += " " }
        return t
    }
    static func okURL(_ u: String?) -> String? {
        guard let u, u.hasPrefix("http"), u.utf8.count <= 256 else { return nil }
        return u
    }
}

@MainActor
final class DiscordPresence {
    static let shared = DiscordPresence()

    /// Same Discord application as the PC, Android and iPhone apps (covers, logo, links).
    nonisolated static let appID = "1571317353952841880"
    nonisolated static let appIDNumber: UInt64 = 1571317353952841880
    private static let logo = "https://api.usemuse.space/app/logo.png?v=2"

    private let queue = DispatchQueue(label: "space.usemuse.muse.discord")
    /// Touched on the worker queue only.
    private var pipe: FileHandle?
    private var want: DiscordNowPlaying?
    private var sent: DiscordNowPlaying?
    private var stopped = false
    private var apiTimer: Timer?
    /// Access token from the server (nil = account not linked); already inside the worker.
    private var apiToken: String?

    private init() { startTimer() }

    /// Thread-safe note of what is playing now (nil = nothing / clear the status).
    func set(_ np: DiscordNowPlaying?) {
        queue.async { [weak self] in
            self?.want = np
            self?.pending = true
        }
    }

    func clear() {
        set(nil)
    }

    /// The linked account's token from the server (nil = link removed / status off).
    func setToken(_ token: String?) {
        queue.async { [weak self] in
            self?.apiToken = token
            self?.pending = true
        }
    }

    // MARK: worker

    private var pending = false

    /// Starts the worker (idempotent). Runs off the main thread; per-0.5 s it pushes the latest state.
    private func startTimer() {
        guard apiTimer == nil else { return }
        apiTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(apiTimer!, forMode: .common)
    }

    /// Called on the main thread; hops to the serial queue for the network / socket work.
    private func tick() {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            if let tok = self.apiToken {
                if self.pipe != nil {
                    self.clearPipe()
                    self.sent = nil
                }
                self.pushAPI(token: tok)
            } else {
                self.pushRPC()
            }
        }
    }

    /// Discord app running: SET_ACTIVITY over its socket (the app drops the status when it quits,
    /// which is why the linked account is the better path).
    private func pushRPC() {
        let np = want
        if np == sent { return }
        if np == nil && pipe == nil { sent = nil; return }
        if pipe == nil {
            guard np != nil, let p = DiscordPresence.connect() else { sent = nil; return }
            pipe = p
        }
        guard let p = pipe else { return }
        let activity: Any = np.map { DiscordPresence.activityJSON($0) as Any } ?? NSNull()
        let msg: [String: Any] = ["cmd": "SET_ACTIVITY", "args": ["pid": ProcessInfo.processInfo.processIdentifier, "activity": activity], "nonce": UUID().uuidString]
        let ok = DiscordPresence.send(msg, to: p) && DiscordPresence.read(p) != nil
        if ok {
            sent = np
        } else {
            try? p.close()
            pipe = nil
            sent = nil
        }
    }

    private func clearPipe() {
        if let p = pipe {
            let msg: [String: Any] = ["cmd": "SET_ACTIVITY", "args": ["pid": ProcessInfo.processInfo.processIdentifier, "activity": NSNull()], "nonce": UUID().uuidString]
            _ = DiscordPresence.send(msg, to: p)
            _ = DiscordPresence.read(p)
            try? p.close()
            pipe = nil
        }
    }

    /// Linked account: PATCH /users/@me/settings with the OAuth bearer token (Discord's own presence API).
    private func pushAPI(token: String) {
        let np = want
        if np == sent { return }
        guard let url = URL(string: "https://discord.com/api/v9/users/@me/settings") else { return }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("DiscordBot (\(DiscordPresence.appID))", forHTTPHeaderField: "User-Agent")
        if let np {
            let body: [String: Any] = [
                "status": np.paused ? "idle" : "online",
                "activities": [DiscordPresence.activityJSON(np)],
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        } else {
            // clearing: back to the default online status, no activity
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["status": "online", "activities": [Any]()])
        }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        API.shared.session.dataTask(with: req) { _, resp, _ in
            if let h = resp as? HTTPURLResponse { ok = (200..<300).contains(h.statusCode) }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 20)
        if ok { sent = np }
    }

    // MARK: wire formats

    /// RPC "activity" object (Discord app running).
    nonisolated static func activityJSON(_ np: DiscordNowPlaying) -> [String: Any] {
        var a: [String: Any] = [
            "type": 2,                // Listening to
            "status_display_type": 2, // song title in the member list
            "details": DiscordNowPlaying.fit(np.title),
            "state": DiscordNowPlaying.fit(np.paused ? "⏸ \(np.artist)" : np.artist),
            "assets": ["large_text": DiscordNowPlaying.fit(np.album.isEmpty ? np.title : np.album)],
            "instance": false,
            "name": "Muse",
        ]
        var assets = a["assets"] as! [String: Any]
        if let c = DiscordNowPlaying.okURL(np.coverURL) {
            assets["large_image"] = c
        } else if let l = DiscordNowPlaying.okURL(np.logoURL) {
            assets["large_image"] = l
        }
        if let l = DiscordNowPlaying.okURL(np.logoURL) {
            assets["small_image"] = l
            assets["small_text"] = np.paused ? "Muse (paused)" : "Muse"
        }
        if let u = DiscordNowPlaying.okURL(np.songURL) {
            a["details_url"] = u
            assets["large_url"] = u
        }
        if let u = DiscordNowPlaying.okURL(np.artistURL) {
            a["state_url"] = u
        }
        a["assets"] = assets
        if !np.paused && np.duration > 0 {
            let start = Int(Date().timeIntervalSince1970 * 1000) - Int(np.position * 1000)
            a["timestamps"] = ["start": start, "end": start + Int(np.duration * 1000)]
        }
        return a
    }

    private nonisolated static func socketPath(_ i: Int) -> String {
        let dir = ProcessInfo.processInfo.environment["TMPDIR"].map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 } ?? "/tmp"
        return "\(dir)/discord-ipc-\(i)"
    }

    /// discord-ipc-0 … 9: first socket that answers the handshake.
    nonisolated static func connect() -> FileHandle? {
        for i in 0..<10 {
            guard let f = FileHandle(forUpdatingAtPath: socketPath(i)) else { continue }
            let hello: [String: Any] = ["v": 1, "client_id": appID]
            if send(hello, to: f), read(f) != nil { return f }
            try? f.close()
        }
        return nil
    }

    private nonisolated static func frame(_ json: [String: Any]) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        var d = Data()
        var op = UInt32(1).littleEndian
        var len = UInt32(body.count).littleEndian
        withUnsafeBytes(of: &op) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: &len) { d.append(contentsOf: $0) }
        d.append(body)
        return d
    }

    @discardableResult
    nonisolated static func send(_ json: [String: Any], to f: FileHandle) -> Bool {
        do { try f.write(contentsOf: frame(json)); return true } catch { return false }
    }

    /// One reply frame (op + length + JSON); nil when the app closed the socket.
    nonisolated static func read(_ f: FileHandle) -> Data? {
        guard let hdr = try? f.read(upToCount: 8), hdr.count == 8 else { return nil }
        let len = hdr.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self) }.littleEndian
        guard len > 0, len < 1 << 20 else { return nil }
        return try? f.read(upToCount: Int(len))
    }
}
