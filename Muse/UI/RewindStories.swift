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
}
