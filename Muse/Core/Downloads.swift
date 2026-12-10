import Foundation
import SwiftUI

/// Offline downloads, like the desktop and Android apps: you mark albums, playlists, Liked
/// Songs or single songs ("sets"); their songs are downloaded into the app's private storage
/// and play from there (also online: faster, no data). New songs in a marked playlist download
/// by themselves, songs no longer in any marked set are removed.
@MainActor
final class Downloads: NSObject, ObservableObject {
    static let shared = Downloads()

    struct Entry: Codable {
        var file: String
        var size: Int64
    }

    /// track id → downloaded file
    @Published private(set) var done: [String: Entry] = [:]
    /// track id → 0…1 while downloading
    @Published private(set) var active: [String: Double] = [:]
    @Published private(set) var queue: [String] = []
    /// Marked collections: "liked", "pl:<id>", "al:<album key>", "tr:<track id>".
    @Published private(set) var sets: [String] = []
    /// Songs added since the queue was last empty (for "3 / 20").
    @Published private(set) var batch = 0

    private let dir: URL
    private var uid = ""
    private var tracks: [String: Track] = [:]
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
                return URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
    }()
    private var running: [Int: String] = [:]
    private var failures: [String: Int] = [:]
    private let workers = 2
    /// Paused until then because the server's download limit was reached (HTTP 429); resumes by itself.
    @Published private(set) var pausedUntil: Date?

    override init() {
        var d = Keychain.dir.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        try? d.setResourceValues(rv)
        dir = d
        super.init()
        if let data = try? Data(contentsOf: dir.appendingPathComponent("index.json")), let idx = try? JSONDecoder().decode([String: Entry].self, from: data) {
            // only entries whose file is really there
            done = idx.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.value.file).path) }
        }
    }

    var count: Int { done.count }
    var bytes: Int64 { done.values.reduce(0) { $0 + $1.size } }
    var busy: Bool { !queue.isEmpty || !active.isEmpty }
    var progressText: String? {
        guard busy else { return nil }
        let left = queue.count + active.count
        let text = tr("Λήψη \(max(0, batch - left) + 1)/\(batch)…")
        return pausedUntil != nil ? text + tr(" · Παύση λόγω ορίου, συνεχίζει αυτόματα") : text
    }

    func localURL(_ id: String) -> URL? {
        guard let e = done[id] else { return nil }
        return dir.appendingPathComponent(e.file)
    }
    func has(_ id: String) -> Bool { done[id] != nil }
    func isSet(_ key: String) -> Bool { sets.contains(key) }

    /* ---------------- who is signed in ---------------- */

    func signedIn(_ userId: String) {
        let owner = UserDefaults.standard.string(forKey: "dlOwner")
        if let owner, owner != userId, !done.isEmpty {
            // another account: its downloads are not this user's
            removeAll()
        }
        UserDefaults.standard.set(userId, forKey: "dlOwner")
        uid = userId
        sets = UserDefaults.standard.stringArray(forKey: "dlSets.\(userId)") ?? []
    }

    private func saveSets() {
        guard !uid.isEmpty else { return }
        UserDefaults.standard.set(sets, forKey: "dlSets.\(uid)")
    }

    /* ---------------- marking ---------------- */

    /// Track ids of one marked collection.
    func ids(_ key: String, _ store: Store) -> [String] {
        if key == "liked" { return store.liked }
        if key.hasPrefix("pl:") { return store.playlist(String(key.dropFirst(3)))?.trackIds ?? [] }
        if key.hasPrefix("al:") { return store.library.albums[String(key.dropFirst(3))]?.tracks.map { $0.id } ?? [] }
        if key.hasPrefix("tr:") { return [String(key.dropFirst(3))] }
        if key.hasPrefix("ar:") { return store.library.artists[String(key.dropFirst(3))]?.tracks.map { $0.id } ?? [] }
        return []
    }

    func toggle(_ key: String, _ store: Store) {
        if store.offline {
            store.showToast(tr("Είσαι offline: οι λήψεις αλλάζουν μόνο με σύνδεση."))
            return
        }
        if sets.contains(key) {
            sets.removeAll { $0 == key }
            store.showToast(tr("Αφαιρέθηκε από τις λήψεις"))
        } else {
            sets.append(key)
            let n = ids(key, store).count
            store.showToast(n == 1 ? tr("Γίνεται λήψη…") : tr("Γίνεται λήψη \(n) τραγουδιών…"))
        }
        saveSets()
        sync(store, prune: true)
    }

    /// Downloads what the marked sets contain; with `prune`, removes what they no longer contain.
    func sync(_ store: Store, prune: Bool) {
        guard !store.library.tracks.isEmpty else { return }
        var want: [String] = []
        var seen = Set<String>()
        for key in sets {
            for id in ids(key, store) where seen.insert(id).inserted {
                if let t = store.library.byId[id] {
                    want.append(id)
                    tracks[id] = t
                }
            }
        }
        if prune && !store.offline {
            let gone = Set(done.keys).union(queue).union(active.keys).subtracting(seen)
            remove(gone)
        }
        let new = want.filter { done[$0] == nil && !queue.contains($0) && active[$0] == nil && (failures[$0] ?? 0) < 3 }
        if queue.isEmpty && active.isEmpty { batch = 0 }
        batch += new.count
        queue += new
        pump()
    }

    /* ---------------- downloading ---------------- */

    private func pump() {
        if let p = pausedUntil, p > Date() { return }
        pausedUntil = nil
        while running.count < workers, !queue.isEmpty {
            let id = queue.removeFirst()
            guard let t = tracks[id], let url = API.shared.streamURL(t, download: true) else { continue }
            let task = session.downloadTask(with: url)
            running[task.taskIdentifier] = id
            active[id] = 0
            task.resume()
        }
    }

    private func finished(_ taskId: Int, file: URL?, response: URLResponse?) {
        guard let id = running.removeValue(forKey: taskId) else { return }
        active[id] = nil
        defer { pump() }
        if let http = response as? HTTPURLResponse, http.statusCode == 429 {
            // the server's song limit: wait as long as it says, then carry on (not a failure)
            if let file { try? FileManager.default.removeItem(at: file) }
            queue.insert(id, at: 0)
            let secs = min(max(Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 120, 30), 6 * 3600)
            if pausedUntil == nil {
                pausedUntil = Date().addingTimeInterval(secs)
                DispatchQueue.main.asyncAfter(deadline: .now() + secs) { [weak self] in
                    self?.pausedUntil = nil
                    self?.pump()
                }
            }
            return
        }
        guard let file, let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            failures[id, default: 0] += 1
            return
        }
        let ext = Downloads.fileExtension(response)
        let name = id.replacingOccurrences(of: "/", with: "_") + "." + ext
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: file, to: dest)
            let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? 0
            done[id] = Entry(file: name, size: size)
            saveIndex()
        } catch {
            failures[id, default: 0] += 1
        }
    }

    /// AVPlayer needs the right file extension to play a local file.
    static func fileExtension(_ r: URLResponse?) -> String {
        if let s = r?.suggestedFilename, let e = s.split(separator: ".").last, e.count <= 5, s.contains(".") {
            let ext = e.lowercased()
            if ["mp3", "m4a", "aac", "flac", "wav", "alac", "mp4", "aiff", "caf", "ogg", "opus"].contains(ext) { return ext }
        }
        switch r?.mimeType?.lowercased() ?? "" {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/aac", "audio/aacp": return "aac"
        case "audio/ogg": return "ogg"
        default: return "m4a"
        }
    }

    private func saveIndex() {
        if let d = try? JSONEncoder().encode(done) {
            try? d.write(to: dir.appendingPathComponent("index.json"), options: .atomic)
        }
    }

    /* ---------------- removing ---------------- */

    func remove(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        queue.removeAll { ids.contains($0) }
        for (taskId, id) in running where ids.contains(id) {
            session.getAllTasks { tasks in tasks.first { $0.taskIdentifier == taskId }?.cancel() }
        }
        for id in ids {
            if let e = done.removeValue(forKey: id) {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(e.file))
            }
        }
        saveIndex()
    }

    func removeAll() {
        queue = []
        session.getAllTasks { $0.forEach { $0.cancel() } }
        running = [:]
        active = [:]
        for e in done.values { try? FileManager.default.removeItem(at: dir.appendingPathComponent(e.file)) }
        done = [:]
        sets = []
        saveSets()
        saveIndex()
    }
}

extension Downloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // the temp file is deleted when this returns: move it somewhere safe first
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.moveItem(at: location, to: keep)
        let id = downloadTask.taskIdentifier
        let resp = downloadTask.response
        MainActor.assumeIsolated { self.finished(id, file: keep, response: resp) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let id = downloadTask.taskIdentifier
        let p = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        MainActor.assumeIsolated {
            // every 5 % is enough for the UI (fewer redraws of long song lists)
            if let track = self.running[id], p - (self.active[track] ?? 0) >= 0.05 || p >= 1 { self.active[track] = p }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return }
        let id = task.taskIdentifier
        MainActor.assumeIsolated { self.finished(id, file: nil, response: nil) }
    }
}

func fmtBytes(_ b: Int64) -> String {
    let mb = Double(b) / 1_048_576
    return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
}
