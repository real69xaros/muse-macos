import AppKit
import CoreText
import SwiftUI

/* ---------------- Muse Rewind: the year in music, as stories (macOS port of the iPhone app) ---------------- */

extension Store {
    /// Rewind Y covers 1 December of Y-1 up to 30 November of Y and comes out on 1 December Y
    /// (the server's period=rewind). Until then the latest one out is last year's.
    static func rewindYear(_ d: Date = Date()) -> Int {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        let y = c.year ?? 2026
        return c.month == 12 ? y : y - 1
    }

    /// Everyone sees Rewind during December (1 Dec - 1 Jan), every year; the owner's account always (for testing).
    var rewindEnabled: Bool {
        guard let u = user else { return false }
        if Calendar.current.component(.month, from: Date()) == 12 { return true }
        return u.email.trimmingCharacters(in: .whitespaces).lowercased() == "owner@usemuse.space"
    }
}

/// GET /me/stats?period=rewind&year=… (the server's Wrapped-style statistics).
struct RewindStats: Decodable {
    struct Totals: Decodable {
        var minutes: Double = 0
        var streams: Int = 0
        var skips: Int = 0
        var uniqueTracks: Int = 0
        var uniqueArtists: Int = 0
        var daysListened: Int = 0

        private enum K: String, CodingKey { case minutes, streams, skips, uniqueTracks, uniqueArtists, daysListened }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            minutes = (try? c.decode(Double.self, forKey: .minutes)) ?? 0
            streams = (try? c.decode(Int.self, forKey: .streams)) ?? 0
            skips = (try? c.decode(Int.self, forKey: .skips)) ?? 0
            uniqueTracks = (try? c.decode(Int.self, forKey: .uniqueTracks)) ?? 0
            uniqueArtists = (try? c.decode(Int.self, forKey: .uniqueArtists)) ?? 0
            daysListened = (try? c.decode(Int.self, forKey: .daysListened)) ?? 0
        }
        init() {}
    }
    struct Song: Decodable, Hashable {
        var id: String?
        var title: String?
        var artist: String?
        var album: String?
        var streams: Int?
        var minutes: Double?
        var coverUrl: String?
        var date: String?
    }
    struct Named: Decodable, Hashable {
        var name: String?
        var title: String?
        var artist: String?
        var streams: Int?
        var minutes: Double?
        var share: Double?
        var coverUrl: String?
        var label: String { name ?? title ?? "" }
    }
    struct Streak: Decodable {
        var longest: Int = 0
        var longestFrom: String?
        var longestTo: String?
        var current: Int = 0
        init() {}
    }
    struct Day: Decodable {
        var date: String
        var streams: Int = 0
        var minutes: Double = 0
    }

    var totals = Totals()
    var topTracks: [Song] = []
    var topArtists: [Named] = []
    var topAlbums: [Named] = []
    var topGenres: [Named] = []
    var streak = Streak()
    var topDay: Day?
    var firstStream: Song?
    var peakHour: Int?
    var minutesByHour: [Double] = []
    var minutesByWeekday: [Double] = []
    var minutesByMonth: [Double] = []

    enum CodingKeys: String, CodingKey {
        case totals, topTracks, topArtists, topAlbums, topGenres, streak, topDay, firstStream, peakHour, minutesByHour, minutesByWeekday, minutesByMonth
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        totals = (try? c.decode(Totals.self, forKey: .totals)) ?? Totals()
        topTracks = (try? c.decode([Song].self, forKey: .topTracks)) ?? []
        topArtists = (try? c.decode([Named].self, forKey: .topArtists)) ?? []
        topAlbums = (try? c.decode([Named].self, forKey: .topAlbums)) ?? []
        topGenres = (try? c.decode([Named].self, forKey: .topGenres)) ?? []
        streak = (try? c.decode(Streak.self, forKey: .streak)) ?? Streak()
        topDay = try? c.decode(Day.self, forKey: .topDay)
        firstStream = try? c.decode(Song.self, forKey: .firstStream)
        peakHour = try? c.decode(Int.self, forKey: .peakHour)
        minutesByHour = (try? c.decode([Double].self, forKey: .minutesByHour)) ?? []
        minutesByWeekday = (try? c.decode([Double].self, forKey: .minutesByWeekday)) ?? []
        minutesByMonth = (try? c.decode([Double].self, forKey: .minutesByMonth)) ?? []
    }
}

/* ---------------- helpers ---------------- */

enum RW {
    static let weekdays = ["Δευτέρα", "Τρίτη", "Τετάρτη", "Πέμπτη", "Παρασκευή", "Σάββατο", "Κυριακή"]
    static let months = ["Ιανουάριος", "Φεβρουάριος", "Μάρτιος", "Απρίλιος", "Μάιος", "Ιούνιος", "Ιούλιος", "Αύγουστος", "Σεπτέμβριος", "Οκτώβριος", "Νοέμβριος", "Δεκέμβριος"]

    static func num(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "el_GR")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    /// "2026-03-14" → "14 Μαρτίου"
    static func day(_ iso: String?) -> String {
        guard let iso else { return "" }
        let p = DateFormatter()
        p.dateFormat = "yyyy-MM-dd"
        p.timeZone = TimeZone(identifier: "UTC")
        guard let d = p.date(from: iso) else { return iso }
        let f = DateFormatter()
        f.locale = Locale(identifier: "el_GR")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "d MMMM"
        return f.string(from: d)
    }
    static func hour(_ h: Int) -> String { String(format: "%02d:00", h) }
    /// Deterministic 0..1 noise (same as the PC app).
    static func rand(_ seed: Int, _ i: Int, _ k: Int) -> Double {
        var x = UInt32(truncatingIfNeeded: seed) &* 0x9E37_79B1 ^ UInt32(truncatingIfNeeded: i) &* 0x85EB_CA77 ^ UInt32(truncatingIfNeeded: k) &* 0xC2B2_AE3D ^ 0x2545_F491
        x ^= x >> 15
        x = x &* 0x2C1B_3C6D
        x ^= x >> 12
        x = x &* 0x297A_2D39
        x ^= x >> 15
        return Double(x & 0xFF_FFFF) / 16_777_216.0
    }
}

/// Rewind's artwork (bundled WebP) and font (Manrope).
enum RWArt {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ name: String) -> NSImage? {
        if let i = cache.object(forKey: name as NSString) { return i }
        for ext in ["webp", "png"] {
            if let p = Bundle.main.path(forResource: name, ofType: ext), let i = NSImage(contentsOfFile: p) {
                cache.setObject(i, forKey: name as NSString)
                return i
            }
        }
        if let u = Bundle.main.url(forResource: name, withExtension: "webp"), let i = NSImage(contentsOf: u) {
            cache.setObject(i, forKey: name as NSString)
            return i
        }
        return nil
    }

    static let fontsRegistered: Bool = {
        for n in ["Manrope-ExtraBold", "Manrope-Bold", "Manrope-SemiBold", "Manrope-Medium"] {
            if let u = Bundle.main.url(forResource: n, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil)
            }
        }
        return true
    }()
}

enum RWWeight: String {
    case extraBold = "Manrope-ExtraBold", bold = "Manrope-Bold", semi = "Manrope-SemiBold", medium = "Manrope-Medium"
}

func rwFont(_ size: CGFloat, _ w: RWWeight = .extraBold) -> Font {
    _ = RWArt.fontsRegistered
    return .custom(w.rawValue, fixedSize: size)
}

/// Rewind text: Manrope, tighter tracking on big type, wraps instead of being cut.
func RT(_ s: String, _ size: CGFloat, _ w: RWWeight = .extraBold, color: Color = .white, lines: Int = 3) -> some View {
    Text(s)
        .font(rwFont(size, w))
        .kerning(size >= 40 ? -0.035 * size : (size >= 22 ? -0.015 * size : 0))
        .foregroundColor(color)
        .lineLimit(lines)
        .minimumScaleFactor(0.6)
}

let easeA = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.76)

/// A number that counts up when it appears.
struct CountUp: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text(RW.num(Int(value.rounded()))) }
}

/* ---------------- look: art, sparkles, motion ---------------- */

enum RewindPage: Int, Hashable {
    case intro, minutes, first, genres, topArtist, artists, topSong, songs, albums, habits, days, persona, summary

    var art: String { String(format: "rw_%02d", rawValue + 1) }

    var accent: Color {
        let a = ["#FF5EC4", "#FF9A2E", "#2CE3FF", "#9EE85A", "#FF3B9A", "#F3A8DC", "#5CF595", "#FFD447", "#66BEFF", "#8B6BFF", "#FF6A3D", "#F07062", "#965CD6"]
        return Color(hex: a[rawValue])
    }
}

/// The story's artwork: zooms in as it opens, then drifts slowly (Ken Burns), under a veil that keeps text readable.
struct RewindArt: View {
    let page: RewindPage
    @State private var start = Date()

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(hex: "#07060B")
                if let img = RWArt.image(page.art) {
                    TimelineView(.animation) { tl in
                        let t = tl.date.timeIntervalSince(start)
                        let k = (sin(t / 8 - 1.57) + 1) / 2
                        let e = 1 - pow(1 - min(max(t / 1.8, 0), 1), 4)
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: g.size.width, height: g.size.height)
                            .scaleEffect(CGFloat(1.06 + 0.07 * k + (1 - e) * 0.22))
                            .offset(x: CGFloat(k - 0.5) * g.size.width * 0.035, y: CGFloat(0.5 - k) * g.size.height * 0.02 + CGFloat(1 - e) * 40)
                            .opacity(0.25 + 0.75 * e)
                    }
                }
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.62), location: 0),
                        .init(color: .black.opacity(0.28), location: 0.2),
                        .init(color: .black.opacity(0.34), location: 0.55),
                        .init(color: .black.opacity(0.78), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
