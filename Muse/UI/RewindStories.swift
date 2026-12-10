import AppKit
import SwiftUI

/// One story.
struct RewindPageView: View {
    let page: RewindPage
    let stats: RewindStats
    let year: Int
    let playTop: () -> Void
    @State var shown = false

    var ac: Color { page.accent }

    var body: some View {
        content
            .foregroundColor(.white)
            .padding(.horizontal, 26)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { shown = true }
            }
    }

    func rise(_ delay: Double, dx: CGFloat = 0, dy: CGFloat = 26) -> Rise { Rise(shown: shown, delay: delay, dx: dx, dy: dy) }

    @ViewBuilder var content: some View {
        switch page {
        case .intro: intro
        case .minutes: minutes
        case .first: first
        case .genres: genres
        case .topArtist: topArtist
        case .artists: ranked(title: "Οι καλλιτέχνες σου", items: stats.topArtists.prefix(5).map { ($0.label, "\(RW.num(Int($0.minutes ?? 0))) λεπτά", $0.coverUrl, true, String?.none) })
        case .topSong: topSong
        case .songs: songs
        case .albums: ranked(title: "Τα albums της χρονιάς", items: stats.topAlbums.prefix(5).map { ($0.label, $0.artist ?? "", $0.coverUrl, false, String?.none) })
        case .habits: habits
        case .days: days
        case .persona: persona
        case .summary: RewindSummary(stats: stats, year: year)
        }
    }

    // ---- intro ----
    private var intro: some View {
        VStack(spacing: 18) {
            Spacer()
            RT("Muse", 30).modifier(rise(0, dy: -26))
            RT("REWIND", 66, lines: 1).modifier(rise(0.12))
            ZStack {
                Glow(color: ac, size: 260)
                RT(String(year), 104, color: ac, lines: 1).modifier(Floaty(amp: 6, period: 3.8, tilt: 0)).modifier(rise(0.26, dy: 60))
            }
            RT("Η χρονιά σου στη μουσική. Πάμε να τη θυμηθούμε.", 20, .semi).multilineTextAlignment(.center).modifier(rise(0.35))
            Spacer()
            RT("Πάτα δεξιά για το επόμενο, κράτα για παύση", 13, .medium).opacity(0.75).multilineTextAlignment(.center).modifier(rise(0.6))
        }
    }

    // ---- minutes ----
    private var minutes: some View {
        let mins = stats.totals.minutes
        let days = mins / 1440
        return VStack(alignment: .leading, spacing: 16) {
            Spacer()
            RT("Φέτος άκουσες", 24).modifier(rise(0))
            CountUp(value: shown ? mins : 0)
                .font(rwFont(84))
                .kerning(-0.035 * 84)
                .foregroundColor(ac)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .animation(.easeOut(duration: 2), value: shown)
                .modifier(rise(0.08, dy: 40))
            RT("λεπτά μουσικής", 34).modifier(rise(0.2))
            RT(days >= 1 ? "Δηλαδή \(String(format: "%.1f", days)) ολόκληρες μέρες non-stop" : "Κάθε λεπτό μετράει", 19, .semi).opacity(0.9).modifier(rise(0.5))
            HStack(spacing: 10) {
                stat(RW.num(stats.totals.streams), "ακροάσεις")
                stat(RW.num(stats.totals.uniqueTracks), "τραγούδια")
                stat(RW.num(stats.totals.daysListened), "μέρες")
            }
            .modifier(rise(0.8))
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            RT(v, 22, lines: 1)
            RT(l, 12, .semi, lines: 1).opacity(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
    }

    func hero<V: View>(_ size: CGFloat, @ViewBuilder _ v: () -> V) -> some View {
        ZStack {
            Glow(color: ac, size: size)
            v()
        }
    }

    // ---- first song ----
    private var first: some View {
        let f = stats.firstStream
        return VStack(spacing: 18) {
            Spacer()
            RT("Όλα ξεκίνησαν στις \(RW.day(f?.date)) με…", 24).multilineTextAlignment(.center).modifier(rise(0))
            hero(330) {
                Cover(path: f?.coverUrl, seed: f?.title ?? "first", size: 230, corner: 18, loadSize: 600)
                    .shadow(color: .black.opacity(0.4), radius: 30, y: 16)
                    .rotationEffect(.degrees(shown ? 0 : -8))
                    .modifier(Floaty())
                    .modifier(rise(0.15, dy: 60))
            }
            VStack(spacing: 4) {
                RT(f?.title ?? "", 30, lines: 2).multilineTextAlignment(.center)
                RT(f?.artist ?? "", 19, .medium, lines: 1).opacity(0.85)
            }
            .modifier(rise(0.35))
            RT("Το πρώτο τραγούδι της χρονιάς σου", 15, .semi, color: ac).modifier(rise(0.5))
            Spacer()
        }
    }

    // ---- genres ----
    private var genres: some View {
        let g = Array(stats.topGenres.prefix(5))
        let maxShare = g.map { $0.share ?? 0 }.max() ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            Spacer()
            RT("Το είδος σου ήταν", 24).modifier(rise(0))
            RT(g.first?.label ?? "", 52, color: ac, lines: 2).modifier(rise(0.1))
            VStack(spacing: 12) {
                ForEach(Array(g.enumerated()), id: \.offset) { i, x in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            RT(x.label, 17, .semi, lines: 1)
                            Spacer()
                            RT("\(String(format: "%.0f", x.share ?? 0))%", 17, .semi, lines: 1)
                        }
                        GeometryReader { geo in
                            Capsule().fill(Color.white.opacity(0.2))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(i == 0 ? ac : Color.white)
                                        .frame(width: shown ? geo.size.width * CGFloat((x.share ?? 0) / max(maxShare, 1)) : 0)
                                        .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.9).delay(0.3 + Double(i) * 0.11), value: shown)
                                }
                        }
                        .frame(height: 10)
                    }
                    .modifier(rise(0.25 + Double(i) * 0.085, dx: 50, dy: 0))
                }
            }
            Spacer()
        }
    }

    // ---- top artist ----
    private var topArtist: some View {
        let a = stats.topArtists[0]
        let share = stats.totals.minutes > 0 ? (a.minutes ?? 0) / stats.totals.minutes * 100 : 0
        return VStack(spacing: 16) {
            Spacer()
            RT("Ο καλλιτέχνης σου #1", 24).modifier(rise(0))
            hero(340) {
                Cover(path: a.coverUrl, seed: a.label, size: 240, circle: true, loadSize: 600)
                    .overlay(Circle().stroke(ac.opacity(0.9), lineWidth: 4))
                    .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
                    .scaleEffect(shown ? 1 : 0.6)
                    .animation(.spring(response: 0.8, dampingFraction: 0.6), value: shown)
                    .modifier(Floaty(amp: 6, period: 4, tilt: 0))
                    .modifier(rise(0.1))
            }
            RT(a.label, 42, lines: 2).multilineTextAlignment(.center).modifier(rise(0.25))
            RT("\(RW.num(Int(a.minutes ?? 0))) λεπτά · \(RW.num(a.streams ?? 0)) ακροάσεις", 19, .semi, color: ac).multilineTextAlignment(.center).modifier(rise(0.4))
            if share >= 1 {
                RT("Το \(String(format: "%.0f", share))% της χρονιάς σου ήταν δικό του", 15, .semi).opacity(0.85).multilineTextAlignment(.center).modifier(rise(0.55))
            }
            Spacer()
        }
    }

    // ---- top song ----
    private var topSong: some View {
        let t = stats.topTracks[0]
        return VStack(spacing: 16) {
            Spacer()
            RT("Το τραγούδι σου της χρονιάς", 24).multilineTextAlignment(.center).modifier(rise(0))
            hero(350) {
                Cover(path: t.coverUrl, seed: t.title ?? "top", size: 250, corner: 20, loadSize: 600)
                    .shadow(color: .black.opacity(0.45), radius: 34, y: 18)
                    .rotation3DEffect(.degrees(shown ? 0 : 50), axis: (x: 0, y: 1, z: 0))
                    .animation(easeA.delay(0.1), value: shown)
                    .modifier(Floaty())
                    .modifier(rise(0.1))
            }
            VStack(spacing: 4) {
                RT(t.title ?? "", 32, lines: 2).multilineTextAlignment(.center)
                RT(t.artist ?? "", 19, .medium, lines: 1).opacity(0.85)
            }
            .modifier(rise(0.3))
            RT("Το άκουσες \(RW.num(t.streams ?? 0)) φορές", 19, .bold, color: ac).modifier(rise(0.45))
            Spacer()
        }
    }

    private var songs: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            RT("Τα top τραγούδια σου", 32, lines: 2).modifier(rise(0))
            ForEach(Array(stats.topTracks.prefix(5).enumerated()), id: \.offset) { i, t in
                rankRow(i, title: t.title ?? "", sub: t.artist ?? "", cover: t.coverUrl, circle: false, trailing: "\(t.streams ?? 0)×")
                    .modifier(rise(0.12 + Double(i) * 0.085, dx: 70, dy: 0))
            }
            Button(action: playTop) {
                Label("Παίξε τα τραγούδια σου του \(String(year))", systemImage: "play.fill")
                    .font(rwFont(16, .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                    .background(Capsule().fill(Color.white))
            }
            .buttonStyle(.pressable)
            .padding(.top, 8)
            .modifier(rise(0.7))
            Spacer()
        }
    }

    private func rankRow(_ i: Int, title: String, sub: String, cover: String?, circle: Bool, trailing: String?) -> some View {
        HStack(spacing: 12) {
            RT("\(i + 1)", 22, color: i == 0 ? ac : .white, lines: 1).frame(width: 28)
            Cover(path: cover, seed: title.isEmpty ? "\(i)" : title, size: 56, corner: 8, circle: circle)
            VStack(alignment: .leading, spacing: 2) {
                RT(title, 16, .bold, lines: 1)
                RT(sub, 14, .medium, lines: 1).opacity(0.8)
            }
            Spacer()
            if let trailing { RT(trailing, 14, .semi, lines: 1).opacity(0.85) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(i == 0 ? 0.38 : 0.24)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(i == 0 ? ac.opacity(0.7) : .clear, lineWidth: 1.5))
    }

    private func ranked(title: String, items: [(String, String, String?, Bool, String?)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            RT(title, 32, lines: 2).modifier(rise(0))
            ForEach(Array(items.enumerated()), id: \.offset) { i, x in
                rankRow(i, title: x.0, sub: x.1, cover: x.2, circle: x.3, trailing: x.4)
                    .modifier(rise(0.12 + Double(i) * 0.085, dx: 70, dy: 0))
            }
            Spacer()
        }
    }

    // ---- habits ----
    private var habits: some View {
        let h = stats.peakHour ?? 20
        let hours = stats.minutesByHour.count == 24 ? stats.minutesByHour : Array(repeating: 0, count: 24)
        let maxH = max(hours.max() ?? 1, 1)
        let wd = stats.minutesByWeekday
        let bestDay = wd.indices.max(by: { wd[$0] < wd[$1] }).flatMap { wd[$0] > 0 ? RW.weekdays[$0] : nil }
        let mood: String = {
            switch h {
            case 0...4, 22...23: return "Νυχτοπούλι. Η μουσική σου ζωντανεύει όταν οι άλλοι κοιμούνται."
            case 5...10: return "Πρωινός τύπος. Ξεκινάς τη μέρα με μουσική."
            case 11...16: return "Μεσημεριανό groove. Η μουσική σε κρατάει όλη μέρα."
            default: return "Απογευματινό vibe. Η ώρα σου είναι μετά τη δουλειά."
            }
        }()
        return VStack(alignment: .leading, spacing: 14) {
            Spacer()
            RT("Η ώρα σου ήταν", 24).modifier(rise(0))
            RT(RW.hour(h), 80, color: ac, lines: 1).modifier(rise(0.1, dy: 40))
            RT(mood, 19, .semi).modifier(rise(0.25))
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(i == h ? ac : Color.white.opacity(0.4))
                        .frame(height: shown ? max(3, 110 * CGFloat(hours[i] / maxH)) : 3)
                        .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.9).delay(0.3 + Double(i) * 0.025), value: shown)
                }
            }
            .frame(height: 110, alignment: .bottom)
            HStack {
                Text("00:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("23:00")
            }
            .font(rwFont(11, .semi)).opacity(0.7)
            if let d = bestDay {
                RT("Και η μέρα σου; Η \(d).", 19, .bold).modifier(rise(0.6))
            }
            Spacer()
        }
    }

    // ---- days / streak / months ----
    private var days: some View {
        let m = stats.minutesByMonth
        let bestMonth = m.indices.max(by: { m[$0] < m[$1] }).flatMap { m[$0] > 0 ? RW.months[$0] : nil }
        return VStack(alignment: .leading, spacing: 16) {
            Spacer()
            if let d = stats.topDay {
                RT("Η πιο μουσική σου μέρα", 24).modifier(rise(0))
                RT(RW.day(d.date), 54, color: ac, lines: 2).modifier(rise(0.1, dy: 40))
                RT("\(RW.num(Int(d.minutes))) λεπτά · \(RW.num(d.streams)) τραγούδια σε μία μέρα", 19, .semi).modifier(rise(0.2))
            }
            if stats.streak.longest > 1 {
                HStack(spacing: 14) {
                    RT("\(stats.streak.longest)", 46, color: ac, lines: 1)
                    VStack(alignment: .leading, spacing: 2) {
                        RT("μέρες στη σειρά", 22)
                        RT("από \(RW.day(stats.streak.longestFrom)) έως \(RW.day(stats.streak.longestTo))", 14, .medium).opacity(0.85)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.32)))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(ac.opacity(0.6), lineWidth: 1.5))
                .modifier(rise(0.4))
            }
            if let bm = bestMonth {
                RT("Ο μήνας σου: \(bm)", 19, .bold).modifier(rise(0.6))
            }
            Spacer()
        }
    }

    // ---- persona ----
    private var persona: some View {
        let (sticker, name, line) = RewindPersona.pick(stats)
        return VStack(spacing: 18) {
            Spacer()
            RT("Ο μουσικός σου χαρακτήρας", 24).multilineTextAlignment(.center).modifier(rise(0))
            ZStack {
                Glow(color: ac, size: 320)
                Sparkles(accent: ac, seed: 99, count: 14, scale: 0.9).frame(width: 300, height: 300)
                if let ui = RWArt.image(sticker) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 230, height: 230)
                        .modifier(Floaty(amp: 10, period: 3.2, tilt: 3))
                        .scaleEffect(shown ? 1 : 0.01)
                        .rotationEffect(.degrees(shown ? 0 : -45))
                        .opacity(shown ? 1 : 0)
                        .animation(.spring(response: 0.8, dampingFraction: 0.55).delay(0.15), value: shown)
                }
            }
            RT(name, 42, color: ac, lines: 2).multilineTextAlignment(.center).modifier(rise(0.25))
            RT(line, 19, .semi, lines: 4).multilineTextAlignment(.center).opacity(0.9).modifier(rise(0.4))
            Spacer()
        }
    }
}

enum RewindPersona {
    /// (sticker artwork, title, line)
    static func pick(_ s: RewindStats) -> (String, String, String) {
        let total = max(s.totals.minutes, 1)
        let top = s.topArtists.first
        let topShare = (top?.minutes ?? 0) / total
        let h = s.peakHour ?? 18
        if topShare >= 0.25, let a = top?.label {
            return ("rw_persona_fan", "Ο Πιστός Fan", "Το \(Int(topShare * 100))% της χρονιάς σου ήταν \(a). Αυτό λέγεται αγάπη.")
        }
        if s.totals.uniqueArtists >= 120 {
            return ("rw_persona_explorer", "Ο Εξερευνητής", "\(RW.num(s.totals.uniqueArtists)) διαφορετικοί καλλιτέχνες. Δεν σε σταματάει τίποτα.")
        }
        if h >= 22 || h <= 4 {
            return ("rw_persona_night_owl", "Το Νυχτοπούλι", "Οι καλύτερες στιγμές σου με τη μουσική ήταν μετά τα μεσάνυχτα.")
        }
        if s.totals.skips > s.totals.streams / 2 {
            return ("rw_persona_impatient", "Ο Ανυπόμονος", "\(RW.num(s.totals.skips)) skips. Ξέρεις ακριβώς τι θέλεις να ακούσεις.")
        }
        if s.streak.longest >= 30 {
            return ("rw_persona_unstoppable", "Ο Ασταμάτητος", "\(s.streak.longest) μέρες στη σειρά με μουσική. Ούτε μία μέρα κενό.")
        }
        if let t = s.topTracks.first, (t.streams ?? 0) >= 60 {
            return ("rw_persona_repeat", "Ο Repeat Master", "Το \(t.title ?? "αγαπημένο σου") \(RW.num(t.streams ?? 0)) φορές. Και θα το ξανάκουγες.")
        }
            return ("rw_persona_music_lover", "Ο Μουσικόφιλος", "Λίγο απ' όλα, πάντα με το σωστό τραγούδι για τη στιγμή.")
    }
}
