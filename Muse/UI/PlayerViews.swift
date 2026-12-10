import SwiftUI

/* ---------------- player bar (bottom of the window, Liquid Glass on macOS 26) ---------------- */

struct PlayerBar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    @State private var showEQ = false

    var body: some View {
        if let t = player.current {
            VStack(spacing: 6) {
                if social.jam != nil {
                    JamCapsule()
                }
                HStack(spacing: 16) {
                    // song
                    HStack(spacing: 12) {
                        Button { player.showNowPlaying = true } label: {
                            Cover(path: t.coverUrl, seed: t.albumKey, size: 54, corner: 6)
                                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(4)
                                        .background(Circle().fill(.black.opacity(0.5)))
                                        .padding(3)
                                        .opacity(0.9)
                                }
                        }
                        .buttonStyle(.pressable)
                        .help(tr("Παίζει τώρα"))
                        VStack(alignment: .leading, spacing: 3) {
                            Button { router.go(.album(t.albumKey)) } label: {
                                Text(t.title).font(.callout.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            ArtistLinks(names: t.artists, font: .caption)
                        }
                        Button { store.toggleLike(t.id) } label: {
                            Image(systemName: store.isLiked(t.id) ? "heart.fill" : "heart")
                                .foregroundColor(store.isLiked(t.id) ? Theme.accent : Theme.muted)
                                .symbolBounce(store.isLiked(t.id))
                        }
                        .buttonStyle(.pressable)
                        .help(store.isLiked(t.id) ? tr("Αφαίρεση από τα Αγαπημένα") : tr("Προσθήκη στα Αγαπημένα"))
                    }
                    .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
                    .contextMenu { TrackActions(track: t) }

                    // transport + progress
                    VStack(spacing: 4) {
                        TransportControls(size: 1)
                        PlayerScrubber(clock: player.clock, duration: player.duration, compact: true) { player.seek($0) }
                            .frame(maxWidth: 560)
                    }
                    .frame(minWidth: 320, maxWidth: 620)

                    // extras
                    HStack(spacing: 12) {
                        BarToggle(systemImage: "quote.bubble", on: router.panel == .lyrics, help: tr("Στίχοι")) { router.toggle(.lyrics) }
                        BarToggle(systemImage: "list.bullet", on: router.panel == .queue, help: tr("Ουρά")) { router.toggle(.queue) }
                        BarToggle(systemImage: "person.2", on: router.panel == .friends, help: tr("Δραστηριότητα φίλων")) { router.toggle(.friends) }
                        BarToggle(systemImage: social.jam != nil ? "person.2.wave.2.fill" : "person.2.wave.2", on: social.jam != nil, help: "Jam") { social.showJam = true }
                        EQToggle { showEQ.toggle() }
                            .popover(isPresented: $showEQ, arrowEdge: .top) { EqualizerView().frame(width: 560) }
                        OutputMenu()
                        VolumeControl()
                            .frame(width: 110)
                    }
                    .frame(minWidth: 200, maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .museGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), tint: Theme.card.opacity(Native.glass ? 0.25 : 0))
                .shadow(color: .black.opacity(Native.glass ? 0.15 : 0.35), radius: 16, y: 6)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .padding(.top, 4)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: social.jam != nil)
        }
    }
}

/// Shuffle · previous · play/pause · next · repeat.
struct TransportControls: View {
    @EnvironmentObject var player: Player
    var size: CGFloat = 1
    var light = false

    var body: some View {
        HStack(spacing: 22 * size) {
            Menu {
                Button { player.setShuffle(.off) } label: { Label(tr("Τυχαία σειρά: ανενεργή"), systemImage: "arrow.right") }
                Button { player.setShuffle(.on) } label: { Label(tr("Τυχαία σειρά"), systemImage: "shuffle") }
                Button { player.setShuffle(.smart) } label: { Label("Smart Shuffle", systemImage: "sparkles") }
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 14 * size, weight: .semibold))
                    .foregroundColor(player.shuffle == .off ? Theme.muted : Theme.accent2)
                    .overlay(alignment: .topTrailing) {
                        if player.shuffle == .smart {
                            Image(systemName: "sparkle").font(.system(size: 7 * size, weight: .bold)).foregroundColor(Theme.accent2).offset(x: 6, y: -5)
                        }
                    }
            } primaryAction: {
                player.toggleShuffle()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(player.shuffle == .smart ? "Smart Shuffle" : tr("Τυχαία σειρά"))

            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 17 * size)).foregroundColor(.white)
            }
            .buttonStyle(.pressable)
            .help(tr("Προηγούμενο"))

            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 38 * size, height: 38 * size)
                    if player.loading {
                        ProgressView().controlSize(size > 1.3 ? .regular : .small).colorScheme(.light)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16 * size, weight: .bold))
                            .foregroundColor(.black)
                            .symbolMorph()
                            .offset(x: player.isPlaying ? 0 : 1.5 * size)
                    }
                }
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .help(player.isPlaying ? tr("Παύση") : tr("Αναπαραγωγή"))

            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 17 * size)).foregroundColor(.white)
            }
            .buttonStyle(.pressable)
            .help(tr("Επόμενο"))

            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 14 * size, weight: .semibold))
                    .foregroundColor(player.repeatMode == .off ? Theme.muted : Theme.accent2)
                    .symbolMorph()
            }
            .buttonStyle(.pressable)
            .help(tr("Επανάληψη"))
        }
        .disabled(player.jamLocked)
        .opacity(player.jamLocked ? 0.45 : 1)
        .help(player.jamLocked ? tr("Μόνο ο διαχειριστής του Jam ελέγχει την αναπαραγωγή") : "")
    }
}

private struct BarToggle: View {
    let systemImage: String
    let on: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(on ? Theme.accent2 : Theme.muted)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(help)
    }
}

/// Opens the equalizer; coloured while it is on.
private struct EQToggle: View {
    @ObservedObject private var eq = Equalizer.shared
    let action: () -> Void

    var body: some View {
        BarToggle(systemImage: "slider.vertical.3", on: eq.enabled, help: "Equalizer", action: action)
    }
}

/// Speaker picker: the Mac's default output or any other output device (AirPods, DAC, HDMI…).
struct OutputMenu: View {
    @EnvironmentObject var player: Player
    @State private var devices: [AudioDevice] = []

    var body: some View {
        Menu {
            Picker(tr("Έξοδος ήχου"), selection: Binding(get: { player.outputDevice ?? "" }, set: { player.setOutputDevice($0.isEmpty ? nil : $0) })) {
                Text(tr("Προεπιλογή συστήματος")).tag("")
                ForEach(devices) { d in Text(d.name).tag(d.uid) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: player.outputDevice == nil ? "hifispeaker" : "hifispeaker.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(player.outputDevice == nil ? Theme.muted : Theme.accent2)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(tr("Έξοδος ήχου"))
        .onAppear { devices = AudioDevices.outputs() }
        .onHover { if $0 { devices = AudioDevices.outputs() } }
    }
}

struct VolumeControl: View {
    @EnvironmentObject var player: Player
    @State private var lastVolume: Double = 1

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if player.volume > 0 {
                    lastVolume = player.volume
                    player.setVolume(0)
                } else {
                    player.setVolume(max(0.1, lastVolume))
                }
            } label: {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Theme.muted)
                    .frame(width: 20)
            }
            .buttonStyle(.plain)
            .help(tr("Σίγαση"))
            ThinSlider(value: player.volume) { player.setVolume($0) }
        }
    }

    private var icon: String {
        switch player.volume {
        case 0: return "speaker.slash.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}

/// Thin bar that grows and shows a knob on hover (volume, progress). Scroll wheel works too.
struct ThinSlider: View {
    let value: Double
    var tint: Color = .white
    let set: (Double) -> Void
    var end: ((Double) -> Void)? = nil
    @State private var hover = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let frac = min(1, max(0, value))
            let active = hover || dragging
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: active ? 6 : 4)
                Capsule().fill(active ? Theme.accent2 : tint).frame(width: max(0, g.size.width * frac), height: active ? 6 : 4)
                if active {
                    Circle().fill(Color.white)
                        .frame(width: 13, height: 13)
                        .shadow(color: .black.opacity(0.35), radius: 2)
                        .offset(x: g.size.width * frac - 6.5)
                }
            }
            .frame(height: 16)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                dragging = true
                set(Double(min(1, max(0, v.location.x / g.size.width))))
            }.onEnded { v in
                dragging = false
                end?(Double(min(1, max(0, v.location.x / g.size.width))))
            })
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        }
        .frame(height: 16)
    }
}

/// The progress bar fed by the playback clock; the ticks re-render only this view.
struct PlayerScrubber: View {
    @ObservedObject var clock: PlaybackClock
    let duration: Double
    var compact = false
    let seek: (Double) -> Void
    @State private var scrubbing: Double?

    var body: some View {
        let pos = scrubbing ?? clock.position
        let frac = duration > 0 ? pos / duration : 0
        if compact {
            HStack(spacing: 8) {
                Text(fmtTime(pos)).frame(width: 40, alignment: .trailing)
                ThinSlider(value: frac, set: { scrubbing = $0 * duration }, end: { v in
                    seek(v * duration)
                    scrubbing = nil
                })
                Text(fmtTime(duration)).frame(width: 40, alignment: .leading)
            }
            .font(.caption2.monospacedDigit())
            .foregroundColor(Theme.muted)
        } else {
            VStack(spacing: 6) {
                ThinSlider(value: frac, set: { scrubbing = $0 * duration }, end: { v in
                    seek(v * duration)
                    scrubbing = nil
                })
                HStack {
                    Text(fmtTime(pos))
                    Spacer()
                    Text("-" + fmtTime(max(0, duration - pos)))
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(.white.opacity(0.7))
            }
        }
    }
}

/* ---------------- side panel: lyrics / queue ---------------- */

struct SidePanelView: View {
    @EnvironmentObject var router: Router
    let panel: SidePanel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: Binding(get: { panel }, set: { router.panel = $0 })) {
                    Text(tr("Στίχοι")).tag(SidePanel.lyrics)
                    Text(tr("Ουρά")).tag(SidePanel.queue)
                    Text(tr("Φίλοι")).tag(SidePanel.friends)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)
                Spacer()
                Button { router.toggle(panel) } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundColor(Theme.muted).frame(width: 22, height: 22)
                }
                .buttonStyle(.pressable)
                .help(tr("Κλείσιμο"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            switch panel {
            case .lyrics: LyricsPanel(fontSize: 22)
            case .queue: QueuePanel()
            case .friends: FriendsPanel()
            }
        }
        .background(Theme.card.opacity(0.55))
    }
}

/// Lyrics of the current song; synced lyrics follow the music and a click jumps there.
struct LyricsPanel: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    var fontSize: CGFloat = 22
    var centered = false
    @State private var lyrics: Lyrics?
    @State private var loaded = false

    var body: some View {
        ZStack {
            if let l = lyrics {
                LyricsLines(lyrics: l, clock: player.clock, fontSize: fontSize, centered: centered) { player.seek($0) }
            } else if loaded {
                VStack(spacing: 10) {
                    Image(systemName: "music.mic").font(.largeTitle)
                    Text(player.current == nil ? tr("Δεν παίζει τίποτα") : tr("Δεν υπάρχουν στίχοι για αυτό το τραγούδι"))
                        .multilineTextAlignment(.center)
                }
                .foregroundColor(.white.opacity(0.6))
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: player.current?.id) {
            loaded = false
            lyrics = nil
            if let t = player.current, t.hasLyrics { lyrics = await store.lyrics(t.id) }
            loaded = true
        }
    }
}

private struct LyricsLines: View {
    let lyrics: Lyrics
    @ObservedObject var clock: PlaybackClock
    let fontSize: CGFloat
    let centered: Bool
    let seek: (Double) -> Void

    var body: some View {
        let l = lyrics
        let cur: Int? = l.synced ? l.lines.lastIndex(where: { $0.time <= clock.position + 0.25 }) : nil
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: centered ? .center : .leading, spacing: fontSize * 0.7) {
                    ForEach(Array(l.lines.enumerated()), id: \.offset) { i, line in
                        LyricLineView(
                            text: line.text.trimmingCharacters(in: .whitespaces).isEmpty ? "♪" : line.text,
                            size: fontSize,
                            opacity: lineOpacity(i, cur, synced: l.synced),
                            current: i == cur,
                            centered: centered
                        ) { if l.synced { seek(line.time) } }
                        .id(i)
                    }
                }
                .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 140)
                .animation(.easeOut(duration: 0.3), value: cur)
            }
            .onChange(of: cur) { c in
                if let c { withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(c, anchor: .center) } }
            }
            .onAppear { if let cur { proxy.scrollTo(cur, anchor: .center) } }
        }
    }

    private func lineOpacity(_ i: Int, _ cur: Int?, synced: Bool) -> Double {
        guard synced else { return 0.9 }
        guard let cur else { return 0.4 }
        return i == cur ? 1 : (i < cur ? 0.5 : 0.32)
    }
}

private struct LyricLineView: View {
    let text: String
    let size: CGFloat
    let opacity: Double
    let current: Bool
    let centered: Bool
    let tap: () -> Void
    @State private var hover = false

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .heavy))
            .foregroundColor(.white.opacity(hover ? max(opacity, 0.8) : opacity))
            .multilineTextAlignment(centered ? .center : .leading)
            .scaleEffect(current ? 1.03 : 1, anchor: centered ? .center : .leading)
            .blur(radius: current || hover ? 0 : (opacity < 0.4 ? 0.6 : 0))
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .onHover { hover = $0 }
    }
}

/// Up next: drag to reorder, click to play, right-click / Delete to remove.
struct QueuePanel: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var store: Store

    var body: some View {
        List {
            if let t = player.current {
                Section(tr("Παίζει τώρα")) {
                    QueueRow(track: t, current: true)
                }
            }
            Section(player.jamOn ? tr("Ουρά του Jam") : (player.contextName.isEmpty ? tr("Επόμενα") : tr("Επόμενα από: \(player.contextName)"))) {
                let up = player.upNext
                ForEach(Array(up.enumerated()), id: \.offset) { i, t in
                    QueueRow(track: t, current: false)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { player.jump(to: (player.index ?? 0) + 1 + i) }
                        .contextMenu {
                            Button { player.jump(to: (player.index ?? 0) + 1 + i) } label: { Label(tr("Αναπαραγωγή"), systemImage: "play") }
                            Button(role: .destructive) { player.removeFromQueue(at: IndexSet(integer: i)) } label: { Label(tr("Αφαίρεση από την ουρά"), systemImage: "minus.circle") }
                        }
                }
                .onMove { player.moveInQueue(from: $0, to: $1) }
                .onDelete { player.removeFromQueue(at: $0) }
                if up.isEmpty {
                    Text(tr("Η ουρά είναι άδεια")).foregroundColor(Theme.muted)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }
}

private struct QueueRow: View {
    let track: Track
    let current: Bool

    var body: some View {
        HStack(spacing: 10) {
            Cover(path: track.coverUrl, seed: track.albumKey, size: 36, corner: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).foregroundColor(current ? Theme.accent2 : .white).lineLimit(1)
                Text(track.artist).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(fmtTime(track.duration)).font(.caption.monospacedDigit()).foregroundColor(Theme.muted)
        }
        .padding(.vertical, 2)
    }
}

/* ---------------- Now Playing (fills the window) ---------------- */

struct NowPlayingView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @State private var color = Theme.card2
    @State private var showLyrics = true
    @State private var showEQ = false

    var body: some View {
        ZStack {
            // blurred cover behind everything
            if let t = player.current {
                GeometryReader { g in
                    Cover(path: t.coverUrl, seed: t.albumKey, size: max(g.size.width, g.size.height), corner: 0, loadSize: 300)
                        .frame(width: g.size.width, height: g.size.height)
                        .blur(radius: 80)
                        .opacity(0.65)
                        .clipped()
                }
            }
            LinearGradient(colors: [color.opacity(0.55), Color.black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            if let t = player.current {
                content(t)
            }
        }
        .background(Color.black)
        .modifier(CoverColor(path: player.current?.coverUrl, color: $color))
        .onExitCommand { player.showNowPlaying = false }
    }

    @ViewBuilder
    private func content(_ t: Track) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button { player.showNowPlaying = false } label: {
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .museGlass(Circle(), interactive: true)
                }
                .buttonStyle(.pressable)
                .keyboardShortcut(.cancelAction)
                .help(tr("Κλείσιμο"))
                Spacer()
                VStack(spacing: 2) {
                    Text(tr("ΠΑΙΖΕΙ ΑΠΟ")).font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.65))
                    Text(player.contextName.isEmpty ? "Muse" : player.contextName).font(.callout.weight(.bold)).foregroundColor(.white).lineLimit(1)
                }
                Spacer()
                Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showLyrics.toggle() } } label: {
                    Image(systemName: "quote.bubble")
                        .font(.body.weight(.semibold))
                        .foregroundColor(showLyrics ? Theme.accent2 : .white)
                        .frame(width: 36, height: 36)
                        .museGlass(Circle(), interactive: true)
                }
                .buttonStyle(.pressable)
                .help(tr("Στίχοι"))
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)

            GeometryReader { g in
                let side = min(g.size.height - 20, showLyrics ? g.size.width * 0.42 : g.size.width * 0.7, 560)
                HStack(spacing: 48) {
                    VStack(alignment: .leading, spacing: 18) {
                        Cover(path: t.coverUrl, seed: t.albumKey, size: max(160, side), corner: 14, loadSize: 1000)
                            .id(t.id)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                            .scaleEffect(player.isPlaying ? 1 : 0.92)
                            .animation(.spring(response: 0.5, dampingFraction: 0.75), value: player.isPlaying)
                    }
                    .frame(maxWidth: showLyrics ? nil : .infinity)
                    if showLyrics {
                        LyricsPanel(fontSize: 30)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
                .animation(.easeInOut(duration: 0.5), value: t.id)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 18)

            // controls
            VStack(spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t.title).font(.system(size: 24, weight: .bold)).foregroundColor(.white).lineLimit(1)
                        ArtistLinks(names: t.artists, font: .title3)
                    }
                    Spacer()
                    Button { store.toggleLike(t.id) } label: {
                        Image(systemName: store.isLiked(t.id) ? "heart.fill" : "heart").font(.title2)
                            .foregroundColor(store.isLiked(t.id) ? Theme.accent2 : .white)
                            .symbolBounce(store.isLiked(t.id))
                    }
                    .buttonStyle(.pressable)
                    MoreMenu { TrackActions(track: t) }
                }
                PlayerScrubber(clock: player.clock, duration: player.duration) { player.seek($0) }
                ZStack {
                    TransportControls(size: 1.45)
                    HStack {
                        SleepMenu()
                        Spacer()
                        Button { showEQ.toggle() } label: {
                            Image(systemName: "slider.vertical.3").font(.title3).foregroundColor(Equalizer.shared.enabled ? Theme.accent2 : .white)
                        }
                        .buttonStyle(.pressable)
                        .popover(isPresented: $showEQ, arrowEdge: .top) { EqualizerView().frame(width: 560) }
                        OutputMenu()
                        VolumeControl().frame(width: 130)
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 18)
            .museGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .frame(maxWidth: 980)
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
    }
}

/// Sleep timer menu.
struct SleepMenu: View {
    @EnvironmentObject var player: Player

    var body: some View {
        let on = player.sleepAt != nil || player.sleepEndOfTrack
        Menu {
            Button(tr("Στο τέλος του τραγουδιού")) { player.sleep(minutes: 0) }
            ForEach([5, 15, 30, 45, 60, 90], id: \.self) { m in
                Button(tr("\(m) λεπτά")) { player.sleep(minutes: m) }
            }
            if on {
                Divider()
                Button(tr("Απενεργοποίηση χρονοδιακόπτη"), role: .destructive) { player.sleep(minutes: nil) }
            }
        } label: {
            Image(systemName: on ? "moon.zzz.fill" : "moon.zzz").font(.title3).foregroundColor(on ? Theme.accent2 : .white)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(tr("Χρονοδιακόπτης ύπνου"))
    }
}

/* ---------------- menu bar mini player ---------------- */

struct MenuBarPlayer: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @Environment(\.openWindow) private var openWindow
    @State private var color = Theme.card2

    var body: some View {
        VStack(spacing: 12) {
            if let t = player.current {
                HStack(spacing: 12) {
                    Cover(path: t.coverUrl, seed: t.albumKey, size: 64, corner: 8)
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title).font(.headline).foregroundColor(.white).lineLimit(1)
                        Text(t.artist).font(.callout).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                        if !player.contextName.isEmpty {
                            Text(player.contextName).font(.caption).foregroundColor(.white.opacity(0.5)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { store.toggleLike(t.id) } label: {
                        Image(systemName: store.isLiked(t.id) ? "heart.fill" : "heart")
                            .foregroundColor(store.isLiked(t.id) ? Theme.accent2 : .white)
                            .symbolBounce(store.isLiked(t.id))
                    }
                    .buttonStyle(.pressable)
                }
                PlayerScrubber(clock: player.clock, duration: player.duration, compact: true) { player.seek($0) }
                TransportControls(size: 1.05)
                VolumeControl()
            } else {
                Image("Logo").resizable().scaledToFit().frame(width: 44)
                Text(tr("Δεν παίζει τίποτα")).foregroundColor(.white.opacity(0.7))
            }
            Divider()
            HStack {
                Button(tr("Άνοιγμα του Muse")) {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button(tr("Έξοδος")) { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(16)
        .frame(width: 320)
        .background(LinearGradient(colors: [color.opacity(0.6), Theme.bg], startPoint: .top, endPoint: .bottom))
        .modifier(CoverColor(path: player.current?.coverUrl, color: $color))
        .environment(\.colorScheme, .dark)
    }
}
