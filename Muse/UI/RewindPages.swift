import SwiftUI

/// Twinkling four-point stars drifting up; they pop in one by one when the story opens.
struct Sparkles: View {
    let accent: Color
    let seed: Int
    var count = 20
    var scale: CGFloat = 1
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSince(start)
                for i in 0..<count {
                    let x = RW.rand(seed, i, 0)
                    let y0 = RW.rand(seed, i, 1)
                    let sz = 1.6 + RW.rand(seed, i, 2) * RW.rand(seed, i, 3) * 4.4
                    let phase = RW.rand(seed, i, 4)
                    let speed = 0.35 + RW.rand(seed, i, 5) * 0.8
                    let tinted = RW.rand(seed, i, 6) < 0.34
                    let delay = RW.rand(seed, i, 7) * 1.4
                    let born = min(max((t - delay) / 0.6, 0), 1)
                    if born <= 0 { continue }
                    let pop = 1 - pow(1 - born, 3)
                    let tw = 0.5 + 0.5 * sin((t * speed + phase) * 2 * .pi)
                    let a = (0.15 + 0.65 * tw * tw) * pop
                    var y = (y0 - t * 0.006 * speed).truncatingRemainder(dividingBy: 1)
                    if y < 0 { y += 1 }
                    let c = CGPoint(x: CGFloat(x) * size.width, y: CGFloat(y) * size.height)
                    let grow: Double = born < 1 ? 0.4 + 1.1 * pop : 1
                    let r: CGFloat = CGFloat(sz) * scale * CGFloat(0.65 + 0.35 * tw) * CGFloat(grow)
                    let col = tinted ? accent : Color.white
                    let g: CGFloat = r * 2.6
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: c.x - g, y: c.y - g, width: g * 2, height: g * 2)),
                        with: .radialGradient(Gradient(colors: [col.opacity(a * 0.35), .clear]), center: c, startRadius: 0, endRadius: g)
                    )
                    var star = Path()
                    star.move(to: CGPoint(x: c.x, y: c.y - r))
                    star.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
                    star.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
                    star.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
                    star.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
                    star.closeSubpath()
                    ctx.fill(star, with: .color(col.opacity(a)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Flies content into place: grows, sharpens and slides in (from below, or from the side).
struct Rise: ViewModifier {
    let shown: Bool
    let delay: Double
    var dx: CGFloat = 0
    var dy: CGFloat = 26
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.9)
            .blur(radius: shown ? 0 : 8)
            .offset(x: shown ? 0 : dx, y: shown ? 0 : dy)
            .animation(easeA.delay(delay), value: shown)
    }
}

/// Keeps something gently floating once it has landed.
struct Floaty: ViewModifier {
    var amp: CGFloat = 7
    var period: Double = 3.4
    var tilt: Double = 2
    @State private var up = false
    func body(content: Content) -> some View {
        content
            .offset(y: up ? -amp : amp)
            .rotationEffect(.degrees(up ? -tilt : tilt))
            .onAppear { withAnimation(.easeInOut(duration: period / 2).repeatForever(autoreverses: true)) { up = true } }
    }
}

/// Soft breathing glow behind a hero element.
struct Glow: View {
    let color: Color
    let size: CGFloat
    @State private var on = false
    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [color, .clear], center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
            .scaleEffect(on ? 1.1 : 0.75)
            .opacity(0.55)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { on = true } }
    }
}

/* ---------------- the story player ---------------- */

struct RewindView: View {
    let year: Int
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss

    @State private var stats: RewindStats?
    @State private var failed = false
    @State private var index = 0
    @State private var progress: Double = 0
    @State private var paused = false

    private let seconds = 7.5

    private var pages: [RewindPage] {
        guard let s = stats, s.totals.streams > 0 else { return [] }
        var p: [RewindPage] = [.intro, .minutes]
        if s.firstStream?.title != nil { p.append(.first) }
        if !s.topGenres.isEmpty { p.append(.genres) }
        if !s.topArtists.isEmpty { p += [.topArtist, .artists] }
        if !s.topTracks.isEmpty { p += [.topSong, .songs] }
        if !s.topAlbums.isEmpty { p.append(.albums) }
        if s.peakHour != nil { p.append(.habits) }
        if s.topDay != nil || s.streak.longest > 1 { p.append(.days) }
        p += [.persona, .summary]
        return p
    }

    var body: some View {
        ZStack {
            if let s = stats, !pages.isEmpty {
                let page = pages[min(index, pages.count - 1)]
                ZStack {
                    RewindArt(page: page)
                    Sparkles(accent: page.accent, seed: index + 3)
                }
                .id("bg\(index)")
                .transition(.opacity)
                RewindPageView(page: page, stats: s, year: year, playTop: playTop)
                    .id(index)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 24)), removal: .opacity.combined(with: .offset(x: -24))))
                    .padding(.top, 70)
                    .padding(.bottom, 30)
                tapZones
                chrome(accent: page.accent)
            } else {
                RewindArt(page: .intro)
                Sparkles(accent: RewindPage.intro.accent, seed: 1)
                VStack(spacing: 16) {
                    if failed || stats != nil {
                        RT(failed ? "Δεν φόρτωσε το Rewind" : "Άκου λίγη ακόμα μουσική και ξαναέλα", 22).multilineTextAlignment(.center)
                        Button("Κλείσιμο") { dismiss() }.buttonStyle(.borderedProminent).tint(.white).foregroundColor(.black)
                    } else {
                        ProgressView().controlSize(.large).tint(.white)
                        RT("Ετοιμάζουμε τη χρονιά σου…", 17, .semi)
                    }
                }
                .foregroundColor(.white)
                .padding(30)
            }
        }
        .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.42), value: index)
        .task { await load() }
        .task(id: "\(index)-\(pages.count)") { await runTimer() }
        .frame(minWidth: 980, minHeight: 700)
        .background(Color(hex: "#07060B"))
    }

    private func load() async {
        do {
            let s: RewindStats = try await API.shared.get("/me/stats?period=rewind&year=\(year)")
            withAnimation { stats = s }
        } catch {
            failed = true
        }
    }

    /// The bar at the top fills up; at the end the next story comes.
    private func runTimer() async {
        guard !pages.isEmpty else { return }
        progress = 0
        let step = 0.05
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
            if Task.isCancelled { return }
            if paused { continue }
            progress = min(1, progress + step / seconds)
            if progress >= 1 {
                if index < pages.count - 1 { index += 1 }
                return
            }
        }
    }

    private var tapZones: some View {
        HStack(spacing: 0) {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { if index > 0 { index -= 1 } else { progress = 0 } }
                .frame(maxWidth: .infinity)
            Color.clear.contentShape(Rectangle())
                .onTapGesture { if index < pages.count - 1 { index += 1 } }
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
        }
        .padding(.top, 90)
        .padding(.bottom, 120)
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in paused = true }.onEnded { _ in paused = false })
    }

    private func chrome(accent: Color) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(0..<pages.count, id: \.self) { i in
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.3))
                            .overlay(alignment: .leading) {
                                Capsule().fill(i == index ? accent : Color.white)
                                    .frame(width: g.size.width * (i < index ? 1 : (i == index ? progress : 0)))
                            }
                    }
                    .frame(height: 3)
                }
            }
            HStack {
                Image("Logo").resizable().scaledToFit().frame(width: 24, height: 24)
                RT("Muse Rewind \(String(year))", 15, lines: 1)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.bold))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }
            .foregroundColor(.white)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private func playTop() {
        guard let s = stats else { return }
        let ids = s.topTracks.compactMap(\.id).filter { store.library.byId[$0] != nil }
        guard !ids.isEmpty else { return }
        player.play(ids: ids, start: 0, context: "Muse Rewind \(year)")
    }
}
