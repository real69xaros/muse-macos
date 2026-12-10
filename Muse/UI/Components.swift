import SwiftUI

@MainActor
func isPlaying(_ player: Player, context: String, ids: [String]) -> Bool {
    player.isPlaying && player.contextName == context && player.current.map { ids.contains($0.id) } == true
}

/* ---------------- cached derived data ---------------- */

/// Keeps the last result of an expensive computation (search, sorting, home shelves) and
/// recomputes it only when its inputs change. Hold it in `@State`.
final class Memo<Value> {
    private var key: [AnyHashable]?
    private var value: Value?

    func get(_ key: [AnyHashable], _ make: () -> Value) -> Value {
        if let v = value, self.key == key { return v }
        let v = make()
        self.key = key
        value = v
        return v
    }
}

/* ---------------- song rows ---------------- */

func fmtStreams(_ n: Int64?) -> String {
    guard let n else { return "—" }
    if n < 100 { return "<100" }
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale(identifier: "el_GR")
    return f.string(from: NSNumber(value: n)) ?? "\(n)"
}

struct StreamLabel: View {
    @EnvironmentObject var store: Store
    let id: String
    var body: some View {
        Text(fmtStreams(store.streams[id]))
            .font(.callout.monospacedDigit())
            .foregroundColor(Theme.muted)
            .contentTransition(.numericText())
            .animation(.easeOut(duration: 0.42), value: store.streams[id])
            .frame(width: 88, alignment: .trailing)
    }
}

/// One song: hover highlight, double-click plays, right-click / ⋯ opens the song menu.
struct TrackRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    let track: Track
    var number: Int? = nil
    var showCover = true
    var showAlbum = true
    var showStreams = false
    var playlistId: String? = nil
    var onRemove: (() -> Void)? = nil
    /// Move up (-1) / Move down (+1) inside an editable playlist.
    var onMove: ((Int) -> Void)? = nil
    let onPlay: () -> Void
    @State private var hover = false

    var body: some View {
        let isCurrent = player.current?.id == track.id
        HStack(spacing: 12) {
            ZStack {
                if hover {
                    Button(action: { isCurrent ? player.toggle() : onPlay() }) {
                        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if isCurrent {
                    Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.accent2)
                        .symbolMorph()
                } else if let number {
                    Text("\(number)").font(.callout.monospacedDigit()).foregroundColor(Theme.muted)
                }
            }
            .frame(width: 26)

            if showCover {
                Cover(path: track.coverUrl, seed: track.albumKey, size: 38, corner: 4)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body.weight(.medium))
                    .foregroundColor(isCurrent ? Theme.accent2 : .white)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    DownloadedMark(id: track.id)
                    ArtistLinks(names: track.artists)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showAlbum {
                Button { router.go(.album(track.albumKey)) } label: {
                    Text(track.album).font(.callout).foregroundColor(Theme.muted).lineLimit(1)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 260, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showStreams { StreamLabel(id: track.id) }

            Button { store.toggleLike(track.id) } label: {
                Image(systemName: store.isLiked(track.id) ? "heart.fill" : "heart")
                    .foregroundColor(store.isLiked(track.id) ? Theme.accent : Theme.muted)
                    .symbolBounce(store.isLiked(track.id))
            }
            .buttonStyle(.plain)
            .opacity(hover || store.isLiked(track.id) ? 1 : 0)
            .help(store.isLiked(track.id) ? tr("Αφαίρεση από τα Αγαπημένα") : tr("Προσθήκη στα Αγαπημένα"))

            Text(fmtTime(track.duration))
                .font(.callout.monospacedDigit())
                .foregroundColor(Theme.muted)
                .frame(width: 44, alignment: .trailing)

            Menu {
                TrackActions(track: track, playlistId: playlistId, onRemove: onRemove, onMove: onMove)
            } label: {
                Image(systemName: "ellipsis").foregroundColor(Theme.muted)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hover ? 1 : 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white.opacity(hover ? 0.07 : (isCurrent ? 0.035 : 0)))
        )
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2, perform: onPlay)
        .contextMenu { TrackActions(track: track, playlistId: playlistId, onRemove: onRemove, onMove: onMove) }
    }
}

/// "Artist A, Artist B" where every name opens its artist page.
struct ArtistLinks: View {
    @EnvironmentObject var router: Router
    @EnvironmentObject var player: Player
    let names: [String]
    var font: Font = .callout

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                if i > 0 { Text(", ").font(font).foregroundColor(Theme.muted) }
                Button {
                    player.showNowPlaying = false
                    router.go(.artist(artistKey(name)))
                } label: {
                    Text(name).font(font).foregroundColor(Theme.muted).lineLimit(1)
                }
                .buttonStyle(.plain)
            }
        }
        .lineLimit(1)
    }
}

/// The "downloaded" mark of a song row. It alone observes Downloads, so download progress
/// doesn't re-render whole rows.
struct DownloadedMark: View {
    @ObservedObject private var dl = Downloads.shared
    let id: String

    var body: some View {
        if dl.has(id) {
            Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundColor(Theme.accent2)
        }
    }
}

/// The song menu (⋯ button and right-click), in sections: queue · library · go to · edit · share.
struct TrackActions: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    let track: Track
    var playlistId: String? = nil
    var onRemove: (() -> Void)? = nil
    /// Move up (-1) / Move down (+1) inside an editable playlist.
    var onMove: ((Int) -> Void)? = nil

    var body: some View {
        Button { player.playNext([track.id]) } label: { Label(tr("Αναπαραγωγή μετά"), systemImage: "text.insert") }
        Button { player.startRadio(track) } label: { Label(tr("Ραδιόφωνο τραγουδιού"), systemImage: "dot.radiowaves.left.and.right") }
        Button { player.addToQueue([track.id]) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
        if social.jam != nil {
            Button { social.jamEnqueue([track.id], next: false) } label: { Label(tr("Προσθήκη στην ουρά του Jam"), systemImage: "headphones") }
        }
        Divider()
        Menu {
            Button { router.addToPlaylist = [track.id] } label: { Label(tr("Νέο playlist…"), systemImage: "plus") }
            Divider()
            ForEach(store.playlists) { p in
                Button(p.name) { store.addToPlaylist(p.id, [track.id]) }
            }
            if !social.collab.isEmpty {
                Divider()
                ForEach(social.collab) { p in
                    Button(p.name) { Task { await social.playlistAdd(p.id, [track.id], name: p.name) } }
                }
            }
        } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
        Button { store.toggleLike(track.id) } label: {
            store.isLiked(track.id)
                ? Label(tr("Αφαίρεση από τα Αγαπημένα"), systemImage: "heart.slash")
                : Label(tr("Προσθήκη στα Αγαπημένα"), systemImage: "heart")
        }
        Button { Downloads.shared.toggle("tr:" + track.id, store) } label: {
            Downloads.shared.isSet("tr:" + track.id)
                ? Label(tr("Αφαίρεση λήψης"), systemImage: "xmark.circle")
                : Label(tr("Λήψη"), systemImage: "arrow.down.circle")
        }
        Divider()
        if track.artists.count > 1 {
            Menu {
                ForEach(track.artists, id: \.self) { name in
                    Button(name) { goArtist(name) }
                }
            } label: { Label(tr("Μετάβαση στον καλλιτέχνη"), systemImage: "person") }
        } else {
            Button { goArtist(track.artists.first ?? track.artist) } label: { Label(tr("Μετάβαση στον καλλιτέχνη"), systemImage: "person") }
        }
        Button {
            player.showNowPlaying = false
            router.go(.album(track.albumKey))
        } label: { Label(tr("Μετάβαση στο album"), systemImage: "square.stack") }
        if onMove != nil || onRemove != nil {
            Divider()
            if let onMove {
                Button { onMove(-1) } label: { Label(tr("Μετακίνηση πάνω"), systemImage: "arrow.up") }
                Button { onMove(1) } label: { Label(tr("Μετακίνηση κάτω"), systemImage: "arrow.down") }
            }
            if let onRemove {
                Button(role: .destructive, action: onRemove) { Label(tr("Αφαίρεση από αυτό το playlist"), systemImage: "minus.circle") }
            }
        }
        Divider()
        ShareMenu(url: ShareLinks.track(track), title: tr("Κοινοποίηση"), item: .track(track))
        if social.me.pinnedTrackId == track.id {
            Button { social.pin(nil) } label: { Label(tr("Ξεκαρφίτσωμα από το προφίλ"), systemImage: "pin.slash") }
        } else {
            Button { social.pin(track.id) } label: { Label(tr("Καρφίτσωμα στο προφίλ"), systemImage: "pin") }
        }
    }

    private func goArtist(_ name: String) {
        player.showNowPlaying = false
        router.go(.artist(artistKey(name)))
    }
}

/// "Share" submenu: send to a friend, copy the link, or the system share sheet (AirDrop, Messages, Mail…).
struct ShareMenu: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    let url: URL
    var title: String = tr("Κοινοποίηση")
    /// Adds "Send to friend" (Muse messages).
    var item: ShareItem? = nil

    var body: some View {
        Menu {
            if let item {
                Button { social.sendItem = item } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                Divider()
            }
            Button {
                ShareLinks.copy(url)
                store.showToast(tr("Ο σύνδεσμος αντιγράφηκε"))
            } label: { Label(tr("Αντιγραφή συνδέσμου"), systemImage: "link") }
            ShareLink(item: url) { Label(tr("Κοινοποίηση…"), systemImage: "square.and.arrow.up") }
        } label: {
            Label(title, systemImage: "square.and.arrow.up")
        }
    }
}

/// Plain list of songs (used inside ScrollViews with headers).
struct TrackList: View {
    @EnvironmentObject var player: Player
    let tracks: [Track]
    let context: String
    var numbered = true
    var showCover = true
    var showAlbum = true
    var showStreams = false
    var playlistId: String? = nil
    var onRemove: ((Int) -> Void)? = nil
    /// (row, -1 | +1): Move up / Move down.
    var onMove: ((Int, Int) -> Void)? = nil
    @State private var limit = 200

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(tracks.prefix(limit).enumerated()), id: \.offset) { i, t in
                TrackRow(
                    track: t, number: numbered ? (i + 1) : nil, showCover: showCover, showAlbum: showAlbum, showStreams: showStreams, playlistId: playlistId,
                    onRemove: onRemove.map { f in { f(i) } },
                    onMove: onMove.map { f in { d in f(i, d) } }
                ) {
                    player.playTrack(t, in: tracks, context: context)
                }
                .onAppear {
                    if i == limit - 1 && limit < tracks.count { limit += 200 }
                }
            }
        }
        .padding(.horizontal, 18)
    }
}

/* ---------------- tiles + sections ---------------- */

struct SectionTitle: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.title2.weight(.bold))
            .foregroundColor(.white)
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Card with art, title and subtitle; lifts a little and shows a play button on hover.
struct Tile<Art: View>: View {
    let title: String
    let subtitle: String
    var width: CGFloat = 170
    var circle = false
    var onPlay: (() -> Void)? = nil
    @ViewBuilder let art: () -> Art
    @State private var hover = false

    var body: some View {
        VStack(alignment: circle ? .center : .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                art()
                if let onPlay, hover {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(Theme.gradient))
                            .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                    }
                    .buttonStyle(.pressable)
                    .padding(8)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
            }
            .shadow(color: .black.opacity(hover ? 0.45 : 0.25), radius: hover ? 14 : 6, y: hover ? 8 : 3)
            Text(title).font(.callout.weight(.semibold)).foregroundColor(.white).lineLimit(1)
            Text(subtitle).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
        }
        .frame(width: width, alignment: circle ? .center : .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

struct AlbumTile: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    let album: Album
    var width: CGFloat = 170

    var body: some View {
        Button { router.go(.album(album.key)) } label: {
            Tile(title: album.title, subtitle: album.year.map { "\($0) · \(album.artist)" } ?? album.artist, width: width, onPlay: {
                player.play(ids: album.tracks.map { $0.id }, start: 0, context: album.title)
            }) {
                Cover(path: album.cover, seed: album.key, size: width, corner: 8)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { player.playNext(album.tracks.map { $0.id }) } label: { Label(tr("Αναπαραγωγή μετά"), systemImage: "text.insert") }
            Button { player.addToQueue(album.tracks.map { $0.id }) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
            Button { router.addToPlaylist = album.tracks.map { $0.id } } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
            Divider()
            Button { router.go(.artist(album.artistKey)) } label: { Label(tr("Μετάβαση στον καλλιτέχνη"), systemImage: "person") }
            Divider()
            ShareMenu(url: ShareLinks.album(album), title: tr("Κοινοποίηση album"), item: .album(album))
        }
    }
}

struct ArtistTile: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    let artist: Artist
    var width: CGFloat = 160

    var body: some View {
        Button { router.go(.artist(artist.key)) } label: {
            Tile(title: artist.name, subtitle: tr("Καλλιτέχνης"), width: width, circle: true, onPlay: {
                player.play(ids: artist.tracks.map { $0.id }, start: nil, context: artist.name)
            }) {
                Cover(path: artist.cover, seed: artist.key, size: width, circle: true)
            }
        }
        .buttonStyle(.plain)
        .contextMenu { ArtistActions(artist: artist) }
    }
}

/// Right-click menu of an artist: follow, queue, share.
struct ArtistActions: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    let artist: Artist

    var body: some View {
        Button { store.toggleFollow(artist.name) } label: {
            store.isFollowed(artist.name)
                ? Label(tr("Ακολουθείς"), systemImage: "checkmark")
                : Label(tr("Ακολούθησε"), systemImage: "person.badge.plus")
        }
        Button { player.addToQueue(artist.tracks.map { $0.id }) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
        Divider()
        ShareMenu(url: ShareLinks.artist(artist.name), title: tr("Κοινοποίηση καλλιτέχνη"), item: .artist(artist))
    }
}

struct PlaylistTile: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    let p: Playlist
    var width: CGFloat = 170

    var body: some View {
        Button { router.go(.playlist(p.id)) } label: {
            Tile(title: playlistTitle(p), subtitle: playlistSub(p, own: store.isOwn(p.id)), width: width, onPlay: {
                player.play(ids: store.playlistTracks(p).map { $0.id }, start: 0, context: playlistTitle(p))
            }) {
                PlaylistArt(p: p, size: width, corner: 8)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { player.addToQueue(store.playlistTracks(p).map { $0.id }) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
            if !store.isOwn(p.id) {
                Button { store.toggleSave(p) } label: {
                    store.isSaved(p.id)
                        ? Label(tr("Αφαίρεση από τη βιβλιοθήκη σου"), systemImage: "minus.circle")
                        : Label(tr("Αποθήκευση στη βιβλιοθήκη σου"), systemImage: "plus.circle")
                }
            }
            Divider()
            PlaylistShareMenu(p: p)
        }
    }
}

/// Horizontal row of tiles with a title (Home, artist pages).
struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 4) { content() }
                    .padding(.horizontal, 18)
            }
        }
    }
}

/// Grid of tiles that fills the window width (Albums, Artists, Search).
struct TileGrid<Content: View>: View {
    var min: CGFloat = 170
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min + 20, maximum: min + 60), spacing: 4, alignment: .top)], alignment: .leading, spacing: 8) {
            content()
        }
        .padding(.horizontal, 18)
    }
}

/* ---------------- page parts ---------------- */

/// Big header of album / playlist / artist pages: art on the left, title on the right,
/// over a gradient taken from the cover.
struct CollectionHeader<Art: View>: View {
    let kind: String
    let title: String
    let subtitle: String
    let color: Color
    @ViewBuilder let art: () -> Art

    var body: some View {
        HStack(alignment: .bottom, spacing: 26) {
            art().shadow(color: .black.opacity(0.5), radius: 22, y: 10)
            VStack(alignment: .leading, spacing: 8) {
                Text(kind).font(.callout.weight(.semibold)).foregroundColor(.white.opacity(0.8))
                Text(title)
                    .font(.system(size: 48, weight: .heavy))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.45)
                Text(subtitle).font(.callout).foregroundColor(.white.opacity(0.8)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, 36)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [color.opacity(0.85), color.opacity(0.35), Theme.bg], startPoint: .top, endPoint: .bottom))
    }
}

/// Play + shuffle + extra buttons under a page header.
struct PlayRow<Extra: View>: View {
    @EnvironmentObject var player: Player
    var playing: Bool
    var onPlay: () -> Void
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(spacing: 20) {
            PlayFab(playing: playing, size: 56, action: onPlay)
            Button { player.toggleShuffle() } label: {
                Image(systemName: player.shuffle == .smart ? "sparkles" : "shuffle")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(player.shuffle != .off ? Theme.accent2 : Theme.muted)
                    .symbolMorph()
            }
            .buttonStyle(.pressable)
            .help(tr("Τυχαία σειρά"))
            extra()
            Spacer()
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
    }
}

extension PlayRow where Extra == EmptyView {
    init(playing: Bool, onPlay: @escaping () -> Void) {
        self.init(playing: playing, onPlay: onPlay) { EmptyView() }
    }
}

struct PlayFab: View {
    var playing: Bool
    var size: CGFloat = 52
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundColor(.white)
                .symbolMorph()
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.gradient))
                .shadow(color: Theme.accent.opacity(0.45), radius: 10, y: 4)
        }
        .buttonStyle(.pressable)
    }
}

/// Round icon button used in page rows (download, share, ⋯).
struct IconButton: View {
    let systemImage: String
    var help: String = ""
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundColor(on ? Theme.accent2 : Theme.muted)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(help)
    }
}

/// "⋯" menu with a page's extra actions.
struct MoreMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu(content: content) {
            Image(systemName: "ellipsis").font(.title3).foregroundColor(Theme.muted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct Chip: View {
    let title: String
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundColor(on ? .black : .white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.1)))
        }
        .buttonStyle(.pressable)
    }
}

/// Header of the songs list: # · title · album · streams · duration.
struct TrackListHeader: View {
    var showAlbum = true
    var showStreams = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Text("#").frame(width: 26)
                Text(tr("Τίτλος")).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 50)
                if showAlbum { Text("Album").frame(maxWidth: .infinity, alignment: .leading) }
                if showStreams { Text(tr("Ακροάσεις")).frame(width: 88, alignment: .trailing) }
                Image(systemName: "clock").frame(width: 44 + 30, alignment: .trailing)
                Color.clear.frame(width: 20, height: 1)
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(Theme.muted)
            .padding(.horizontal, 10)
            Divider().opacity(0.5)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }
}

/* ---------------- downloads ---------------- */

struct DownloadButton: View {
    @EnvironmentObject var store: Store
    @ObservedObject var dl = Downloads.shared
    let key: String

    var body: some View {
        // only songs that exist (a like of a song no longer in the library can never download)
        let ids = dl.ids(key, store).filter { store.library.byId[$0] != nil || dl.has($0) }
        let total = ids.count
        let have = ids.filter { dl.has($0) }.count
        Button { dl.toggle(key, store) } label: {
            Group {
                if dl.isSet(key) && total > 0 && have >= total {
                    Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundColor(Theme.accent2)
                } else if dl.isSet(key) {
                    ZStack {
                        Circle().stroke(Theme.muted.opacity(0.3), lineWidth: 2.5)
                        Circle().trim(from: 0, to: total > 0 ? CGFloat(have) / CGFloat(total) : 0)
                            .stroke(Theme.accent2, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "arrow.down").font(.caption.weight(.bold)).foregroundColor(Theme.accent2)
                    }
                    .frame(width: 22, height: 22)
                } else {
                    Image(systemName: "arrow.down.circle").font(.title2).foregroundColor(Theme.muted)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(dl.isSet(key) ? tr("Αφαίρεση λήψης") : tr("Λήψη"))
    }
}

/* ---------------- add to playlist ---------------- */

struct AddToPlaylistSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let ids: [String]
    @State private var newName = ""
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Προσθήκη σε playlist")).font(.title2.weight(.bold))
            HStack {
                TextField(tr("Νέο playlist"), text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(create)
                Button(tr("Δημιουργία"), action: create)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            List {
                ForEach(store.playlists) { p in
                    Button {
                        store.addToPlaylist(p.id, ids)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistArt(p: p, size: 40, corner: 5)
                            VStack(alignment: .leading) {
                                Text(p.name).foregroundColor(.white)
                                Text(tr("\(p.trackIds.count) τραγούδια")).font(.caption).foregroundColor(Theme.muted)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                }
                if !social.collab.isEmpty {
                    Section(tr("Συνεργατικά")) {
                        ForEach(social.collab) { p in
                            Button {
                                let picked = self.ids
                                Task { await social.playlistAdd(p.id, picked, name: p.name) }
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    PlaylistArt(p: p, size: 40, corner: 5)
                                    VStack(alignment: .leading) {
                                        Text(p.name).foregroundColor(.white)
                                        Text(tr("Συνεργατικό · από \(p.ownerName)")).font(.caption).foregroundColor(Theme.muted)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 260)
            HStack {
                Spacer()
                Button(tr("Άκυρο")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 420, height: 460)
    }

    private func create() {
        let n = newName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        _ = store.createPlaylist(n, ids: ids)
        dismiss()
    }
}
