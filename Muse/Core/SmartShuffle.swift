import Foundation

/// Shuffle and Smart Shuffle, built the way Spotify's work (same rules as the desktop, Android and web apps):
///  - Shuffle (Spotify's 2014 "dithering" + its 2025 "Fewer Repeats"): every artist's songs are spread
///    over the whole list at even spacing (random start, a little jitter), albums take turns inside an
///    artist. Several such orders are made and the freshest wins: songs heard lately cost points the
///    earlier they come, the same artist / album close together costs points too.
///  - Smart Shuffle: about one similar library song for every three of the list, spaced evenly, each in
///    the nearby gap whose neighbours it fits best; never two in a row, never next to its own artist.
///    Picks avoid songs heard lately and songs it added lately.
///  - Hard rule (`guardGap`): a song never plays again before `minGap` other songs have played.
enum SmartShuffle {
    struct Taste {
        var liked: Set<String>
        /// Recently played ids, newest first.
        var recent: [String]
        /// Songs Smart Shuffle added lately (picked less often).
        var seenRecs: Set<String> = []
    }

    static let minGap = 4
    private static let recentWindow = 50
    private static let candidates = 10

    private static func rand() -> Double { Double.random(in: 0..<1) }
    private static func draw(_ w: Double) -> Double { pow(max(rand(), 1e-12), 1.0 / w) }
    private static func weight(_ id: String, _ t: Taste) -> Double { t.liked.contains(id) ? 1.6 : 1.0 }

    static func artistOf(_ t: Track) -> String {
        if t.artist.isEmpty { return "?" + t.id }
        let main = t.artists.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? t.artist
        return main.trimmingCharacters(in: .whitespaces).lowercased()
    }
    private static func albumOf(_ t: Track) -> String { t.album.isEmpty ? "?" + t.id : artistOf(t) + "|" + t.album.trimmingCharacters(in: .whitespaces).lowercased() }

    /// How many songs ago each song was heard (1 = right before): `before` (oldest first) + the play history.
    private static func heardAgo(_ taste: Taste, _ before: [Track]) -> [String: Int] {
        var m: [String: Int] = [:]
        for (p, t) in before.reversed().enumerated() { m[t.id] = min(m[t.id] ?? Int.max, p + 1) }
        for (p, id) in taste.recent.prefix(recentWindow).enumerated() { m[id] = min(m[id] ?? Int.max, p + 1) }
        return m
    }

    /// 1.0 = just heard, 0.0 = not lately.
    private static func recency(_ ago: [String: Int], _ id: String) -> Double {
        guard let d = ago[id] else { return 0 }
        return max(0, 1 - Double(d - 1) / Double(recentWindow))
    }

    /* ---------------- shuffle ---------------- */

    /// `n` positions spread evenly over [0, 1): random start, a little jitter.
    private static func spaced(_ n: Int) -> [Double] {
        let nf = Double(max(n, 1))
        let start = rand() / nf
        return (0..<n).map { start + Double($0) / nf + (rand() - 0.5) * 0.2 / nf }
    }

    private static func dither(_ tracks: [Track], _ ago: [String: Int]) -> [Track] {
        var placed: [(Double, Track)] = []
        for (_, songs) in Dictionary(grouping: tracks, by: { artistOf($0) }) {
            var inner: [(Double, Track)] = []
            for (_, album) in Dictionary(grouping: songs, by: { albumOf($0) }) {
                // heard lately → later inside its album
                let keyed = album.map { (rand() + 1.5 * recency(ago, $0.id), $0) }.sorted { $0.0 < $1.0 }.map { $0.1 }
                inner += zip(spaced(keyed.count), keyed).map { ($0.0, $0.1) }
            }
            inner.sort { $0.0 < $1.0 }
            placed += zip(spaced(inner.count), inner).map { ($0.0 + 0.4 * recency(ago, $0.1.1.id), $0.1.1) }
        }
        placed.sort { $0.0 < $1.0 }
        return placed.map { $0.1 }
    }

    private static func cost(_ order: [Track], _ ago: [String: Int], _ before: [Track]) -> Double {
        let n = Double(max(order.count, 1))
        var c = 0.0
        for (k, t) in order.enumerated() {
            let early = 1 - Double(k) / n
            c += 4 * recency(ago, t.id) * early * early
        }
        let tail = Array(before.suffix(3))
        let all = (tail + order).map { (artistOf($0), albumOf($0)) }
        let weights = [3.0, 1.0, 0.3]
        var i = max(tail.count, 1)
        while i < all.count {
            for back in 1...min(3, i) {
                let p = all[i - back]
                if p.0 == all[i].0 { c += weights[back - 1] } else if p.1 == all[i].1 { c += 0.5 }
            }
            i += 1
        }
        return c
    }

    static func order(_ tracks: [Track], _ taste: Taste, before: Track? = nil) -> [Track] {
        order(tracks, taste, history: before.map { [$0] } ?? [])
    }

    /// Shuffled order of `tracks`; `history` = the songs played right before them, oldest first.
    static func order(_ tracks: [Track], _ taste: Taste, history: [Track]) -> [Track] {
        guard tracks.count > 1 else { return guardGap(tracks, taste, history: history) }
        let ago = heardAgo(taste, history)
        let tries = tracks.count > 3000 ? 3 : candidates
        var best: [Track] = tracks
        var bestCost = Double.infinity
        for _ in 0..<tries {
            let o = dither(tracks, ago)
            let c = cost(o, ago, history)
            if c < bestCost { best = o; bestCost = c }
        }
        return guardGap(repair(best, before: history.last), taste, history: history)
    }

    /// Fixes a same-artist pair (also at the seam with `before`) by moving it to a gap away from its artist.
    private static func repair(_ list: [Track], before: Track?) -> [Track] {
        var out = list
        let prevBefore = before.map { artistOf($0) }
        for _ in 0..<out.count {
            guard let bad = stride(from: out.count - 1, through: 0, by: -1).first(where: { $0 == 0 ? prevBefore == artistOf(out[0]) : artistOf(out[$0]) == artistOf(out[$0 - 1]) }) else { return out }
            var rest = out
            let t = rest.remove(at: bad)
            let a = artistOf(t)
            guard let j = (0...rest.count).first(where: { g in
                let left = g == 0 ? prevBefore : artistOf(rest[g - 1])
                let right = g < rest.count ? artistOf(rest[g]) : nil
                return left != a && right != a
            }) else { return out }
            rest.insert(t, at: j)
            out = rest
        }
        return out
    }

    /// The hard rule: no song plays again before `minGap` other songs have played (counting `history`
    /// and the play history). A song that comes too soon moves to the first later spot far enough from
    /// both its other plays (preferably not next to its own artist); with too few songs, to the end.
    static func guardGap(_ list: [Track], _ taste: Taste, history: [Track]) -> [Track] {
        let ago = heardAgo(taste, history)
        var out = list
        func prevGap(_ k: Int) -> Int? {
            let id = out[k].id
            var j = k - 1
            while j >= 0 { if out[j].id == id { return k - j }; j -= 1 }
            return ago[id].map { k + $0 }
        }
        func nextGap(_ k: Int) -> Int? {
            var j = k + 1
            while j < out.count { if out[j].id == out[k].id { return j - k }; j += 1 }
            return nil
        }
        func ok(_ k: Int) -> Bool { (prevGap(k).map { $0 > minGap } ?? true) && (nextGap(k).map { $0 > minGap } ?? true) }
        var stuck = Set<Int>()
        for _ in 0..<(out.count * 3) {
            guard let k = out.indices.first(where: { !stuck.contains($0) && (prevGap($0).map { $0 <= minGap } ?? false) }) else { break }
            let t = out.remove(at: k)
            let a = artistOf(t)
            var good: Int? = nil
            var any: Int? = nil
            var p = k + 1
            while p <= out.count && good == nil {
                out.insert(t, at: p)
                if ok(p) {
                    if any == nil { any = p }
                    let leftOk = p == 0 || artistOf(out[p - 1]) != a
                    let rightOk = p + 1 >= out.count || artistOf(out[p + 1]) != a
                    if leftOk && rightOk { good = p }
                }
                out.remove(at: p)
                p += 1
            }
            if let at = good ?? any {
                out.insert(t, at: at)
            } else {
                out.append(t)
                stuck.insert(out.count - 1)
            }
        }
        return out
    }

    /* ---------------- Smart Shuffle ---------------- */

    private static func genreWords(_ t: Track) -> [String] {
        let parts = t.genre.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        return Array(Set(parts.filter { $0.count >= 3 }))
    }
    private static func genresOf(_ t: Track) -> [String] {
        t.genre.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    /// Up to `n` library songs that fit `base` (its artists, artists they make songs with, its genres),
    /// not in it, not heard lately, not in `exclude`, at most 2 per artist.
    static func recommend(base: [Track], lib: Library, taste: Taste, n: Int, exclude: Set<String> = []) -> [Track] {
        guard !base.isEmpty, n > 0 else { return [] }
        let inSet = Set(base.map { $0.id })
        let heard = Set(taste.recent.prefix(30))
        var artists: [String: Double] = [:]
        var genres: [String: Double] = [:]
        var words: [String: Double] = [:]
        for t in base {
            artists[artistOf(t), default: 0] += 1
            for g in genresOf(t) { genres[g, default: 0] += 1 }
            for w in genreWords(t) { words[w, default: 0] += 1 }
        }
        let count = Double(base.count)
        // every artist name of the list (features too), and the artists they make songs with
        var names: [String: Double] = [:]
        for t in base {
            for n in Set(t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !n.isEmpty { names[n, default: 0] += 1 }
        }
        var related: [String: Double] = [:]
        for t in lib.tracks {
            let ns = Set(t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
            guard ns.count >= 2 else { continue }
            let share = ns.map { names[$0] ?? 0 }.max() ?? 0
            if share > 0 { for n in ns where names[n] == nil { related[n] = max(related[n] ?? 0, share) } }
        }
        var similar: [(Double, Track)] = []
        var other: [(Double, Track)] = []
        for t in lib.tracks where !inSet.contains(t.id) && !heard.contains(t.id) && !exclude.contains(t.id) {
            let ns = t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let a = max(artists[artistOf(t)] ?? 0, ns.map { names[$0] ?? 0 }.max() ?? 0) / count
            let rel = (ns.map { related[$0] ?? 0 }.max() ?? 0) / count
            let g = genresOf(t).map { (genres[$0] ?? 0) / count }.max() ?? 0
            // "Electro House" ~ "House": half a genre match
            let gw = (genreWords(t).map { (words[$0] ?? 0) / count }.max() ?? 0) * 0.5
            // a little of every kind of match, so it isn't always the same artist again
            let s = 3 * a.squareRoot() + 2 * rel.squareRoot() + 2.5 * max(g, gw).squareRoot()
            let w = weight(t.id, taste) * (taste.seenRecs.contains(t.id) ? 0.15 : 1.0)
            // weighted random draw: similar songs win more often, but not always the same ones
            if s > 0 { similar.append((draw(s * w), t)) } else { other.append((draw(w), t)) }
        }
        var per: [String: Int] = [:]
        var out: [Track] = []
        // similar songs first; nothing similar enough → songs the listener likes
        for (_, t) in similar.sorted(by: { $0.0 > $1.0 }) + other.sorted(by: { $0.0 > $1.0 }) {
            let k = artistOf(t)
            if per[k, default: 0] >= 2 { continue }
            per[k, default: 0] += 1
            out.append(t)
            if out.count >= n { break }
        }
        return out.shuffled()
    }

    /// How many new songs to mix into a list: about one for every three, at least 4 (so even a
    /// one-song list never repeats within 4 songs).
    static func smartCount(_ len: Int) -> Int { min(max((len + 2) / 3, 4), 60) }

    private struct Features {
        let artist: String
        let names: Set<String>
        let genres: Set<String>
        let words: Set<String>
        let year: Int?
    }

    private static func features(_ t: Track) -> Features {
        Features(
            artist: artistOf(t),
            names: Set(t.artists.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }),
            genres: Set(genresOf(t)),
            words: Set(genreWords(t)),
            year: t.year
        )
    }

    /// How well `b` sits next to `a`: the same genre counts most, then shared artists, then the era.
    private static func similarity(_ a: Features, _ b: Features) -> Double {
        var s = 0.0
        if !a.genres.isDisjoint(with: b.genres) { s += 1.0 } else if !a.words.isDisjoint(with: b.words) { s += 0.55 }
        if !a.names.isDisjoint(with: b.names) { s += 0.5 }
        if let ya = a.year, let yb = b.year, ya > 0, yb > 0 {
            s += 0.35 * max(0, 1 - Double(abs(ya - yb)) / 12)
        }
        return s
    }

    /// Smart Shuffle: puts `recs` into the (already shuffled) `list` at even spacing, each in the gap near
    /// its even spot whose neighbours it fits best; never two new songs in a row while list songs are
    /// left, never next to its own artist when avoidable. `history` = the songs played right before, oldest first.
    static func smartMix(_ list: [Track], _ recs: [Track], _ taste: Taste, history: [Track]) -> [Track] {
        guard !list.isEmpty, !recs.isEmpty else { return guardGap(list + recs, taste, history: history) }
        let l = list.count
        let lf = list.map { features($0) }
        let bf = history.last.map { features($0) }
        let step = Double(l) / Double(recs.count)
        let win = max(step * 0.45, 1)
        var slots: [[Track]] = Array(repeating: [], count: l + 1) // slot g = before list[g]
        for (j, r) in recs.enumerated() {
            let rf = features(r)
            let target = min(Double(l), max(1, (Double(j) + 0.5) * step))
            func score(_ g: Int) -> Double {
                var s = rand() * 0.3 - 0.4 * abs(Double(g) - target) / win
                let left: Features? = g == 0 ? bf : lf[g - 1]
                let right: Features? = g < l ? lf[g] : nil
                for nb in [left, right].compactMap({ $0 }) {
                    s += similarity(nb, rf)
                    if nb.artist == rf.artist { s -= 1.5 }
                }
                return s
            }
            func pick(_ lo: Int, _ hi: Int) -> Int? {
                guard lo <= hi else { return nil }
                return (lo...hi).filter { slots[$0].isEmpty }.map { ($0, score($0)) }.max { $0.1 < $1.1 }?.0
            }
            let lo = max(0, Int((target - win).rounded(.down)))
            let hi = min(l, Int((target + win).rounded(.up)))
            let g = pick(lo, hi) ?? pick(0, l) ?? Int.random(in: 0...l)
            slots[g].append(r)
        }
        var out: [Track] = []
        out.reserveCapacity(l + recs.count)
        for g in 0...l {
            out += slots[g]
            if g < l { out.append(list[g]) }
        }
        return guardGap(out, taste, history: history)
    }

    /* ---------------- Made for you (Smart Mix + Discover) ---------------- */

    /// Liked tracks (newest first), or up to 50 recent plays when there are no likes.
    static func mixSeeds(liked: [Track], recentIds: [String], lib: Library) -> [Track] {
        if !liked.isEmpty { return liked }
        return recentIds.prefix(50).compactMap { lib.byId[$0] }
    }

    /// Familiar seeds interleaved with similar recommendations.
    static func smartMixPlaylist(seeds: [Track], lib: Library, taste: Taste) -> [Track] {
        guard !seeds.isEmpty else { return [] }
        let fam = order(Array(seeds.prefix(30)), taste)
        let n = smartCount(fam.count)
        let famIds = Set(fam.map(\.id))
        let recs = Array(recommend(base: seeds, lib: lib, taste: taste, n: n * 2 + 20).filter { !famIds.contains($0.id) }.prefix(n))
        return smartMix(fam, recs, taste, history: [])
    }

    /// Similar-but-unheard tracks; fills with unheard library songs when short.
    static func discoverPlaylist(seeds: [Track], lib: Library, taste: Taste, plays: [String: Int], day: Int) -> [Track] {
        var heard = Set(taste.recent)
        heard.formUnion(plays.keys)
        var out: [Track] = seeds.isEmpty ? [] : recommend(base: seeds, lib: lib, taste: taste, n: 60).filter { !heard.contains($0.id) }
        if out.count < 20 {
            let have = Set(out.map(\.id))
            var other = lib.tracks.filter { !heard.contains($0.id) && !have.contains($0.id) }
            other.sort { a, b in hash(a.id, day) < hash(b.id, day) }
            out += other.prefix(60 - out.count)
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    private static func hash(_ s: String, _ salt: Int) -> UInt64 {
        var h: UInt64 = 1469598103934665603 ^ UInt64(salt)
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }
}
