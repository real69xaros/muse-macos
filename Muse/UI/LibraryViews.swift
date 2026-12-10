import SwiftUI

/* ---------------- Home ---------------- */

struct HomeView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @State private var topArtistsMemo = Memo<[Artist]>()
    @State private var rediscoverMemo = Memo<[Album]>()
    @State private var showRewind = false

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let first = store.user?.name.split(separator: " ").first.map(String.init) ?? ""
        let base = h < 12 ? tr("Καλημέρα") : (h < 18 ? tr("Καλησπέρα") : tr("Καλό βράδυ"))
        return first.isEmpty ? base : "\(base), \(first)"
    }

    private var quick: [QuickItem] {
        var out: [QuickItem] = [.liked]
        for p in store.playlists.prefix(3) { out.append(.playlist(p)) }
        for k in store.recentAlbums where out.count < 8 {
            if let a = store.library.albums[k] { out.append(.album(a)) }
        }
        for p in store.saved where out.count < 8 { out.append(.playlist(p)) }
        return out
    }

    private var recentAlbums: [Album] { store.recentAlbums.compactMap { store.library.albums[$0] }.prefix(14).map { $0 } }

    private var topArtists: [Artist] {
        let plays = store.plays
        let lib = store.library
        return topArtistsMemo.get([ObjectIdentifier(lib), plays]) {
            var scored: [(artist: Artist, plays: Int)] = []
            for a in lib.artists.values {
                var n = 0
                for t in a.tracks { n += plays[t.id] ?? 0 }
                scored.append((artist: a, plays: n))
            }
            scored.sort { x, y in x.plays != y.plays ? x.plays > y.plays : x.artist.tracks.count > y.artist.tracks.count }
            return scored.prefix(14).map { $0.artist }
        }
    }

    /// Stable "random" albums that change once a day.
    private var rediscover: [Album] {
        let day = Int(Date().timeIntervalSince1970 / 86400)
        let lib = store.library
        return rediscoverMemo.get([ObjectIdentifier(lib), day]) {
            let ranked = lib.albumOrder.map { (key: $0, h: hash($0, day)) }.sorted { $0.h < $1.h }
            return ranked.prefix(14).compactMap { lib.albums[$0.key] }
        }
    }

    private func hash(_ s: String, _ salt: Int) -> UInt64 {
        var h: UInt64 = 1469598103934665603 ^ UInt64(salt)
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(greeting)
                        .font(.system(size: 32, weight: .heavy))
                        .foregroundColor(.white)
                    Spacer()
                    SettingsButton {
                        Image(systemName: "gearshape")
                            .font(.title2)
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .help(tr("Ρυθμίσεις") + " (⌘,)")
                }
                .padding(.horizontal, 28)
                .padding(.top, 26)
                if store.rewindEnabled {
                    RewindBanner(year: Store.rewindYear()) { showRewind = true }
                        .padding(.horizontal, 28)
                        .padding(.top, 18)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                    ForEach(quick) { q in QuickCard(item: q) }
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)

                if store.loadingLibrary && store.library.tracks.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(50)
                }
                Shelf(title: tr("Φτιαγμένα για σένα")) {
                    MixCard(
                        title: "Smart Mix ✦",
                        sub: tr("Τα αγαπημένα σου και παρόμοια τραγούδια, ανακατεμένα έξυπνα"),
                        colors: [Color(red: 0.545, green: 0.271, blue: 0.710), Color(red: 0.769, green: 0.353, blue: 0.557), Color(red: 0.949, green: 0.451, blue: 0.361)],
                        route: .mixSmart
                    )
                    MixCard(
                        title: "Discover",
                        sub: tr("Τραγούδια που δεν έχεις ακούσει ακόμα"),
                        colors: [Color(red: 0.094, green: 0.392, blue: 0.671), Color(red: 0.047, green: 0.651, blue: 0.471)],
                        route: .mixDiscover
                    )
                }
                if !store.charts.isEmpty {
                    Shelf(title: tr("Φτιαγμένα από το Muse")) {
                        ForEach(store.charts) { c in PlaylistTile(p: c) }
                    }
                }
                if !recentAlbums.isEmpty {
                    Shelf(title: tr("Παίχτηκαν πρόσφατα")) {
                        ForEach(recentAlbums) { a in AlbumTile(album: a) }
                    }
                }
                let top = topArtists
                if !top.isEmpty {
                    Shelf(title: tr("Οι καλλιτέχνες σου")) {
                        ForEach(top) { a in ArtistTile(artist: a) }
                    }
                }
                let again = rediscover
                if !again.isEmpty {
                    Shelf(title: tr("Ανακάλυψε ξανά")) {
                        ForEach(again) { a in AlbumTile(album: a) }
                    }
                }
                let mine = store.playlists + store.saved.filter { !$0.muse }
                if !mine.isEmpty {
                    Shelf(title: tr("Τα playlists σου")) {
                        ForEach(mine) { p in PlaylistTile(p: p) }
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .background(
            LinearGradient(colors: [Theme.accent.opacity(0.38), Theme.bg], startPoint: .top, endPoint: .init(x: 0.5, y: 0.45))
        )
        .navigationTitle(tr("Αρχική"))
        .sheet(isPresented: $showRewind) {
            RewindView(year: Store.rewindYear())
                .environmentObject(store)
                .environmentObject(player)
                .frame(minWidth: 980, minHeight: 700)
        }
        .toolbar {
            ToolbarItem {
                Button { Task { await store.loadLibrary() } } label: { Label(tr("Ανανέωση"), systemImage: "arrow.clockwise") }
                    .help(tr("Ανανέωση"))
            }
        }
    }
}

enum QuickItem: Identifiable {
    case liked
    case playlist(Playlist)
    case album(Album)

    var id: String {
        switch self {
        case .liked: return "liked"
        case .playlist(let p): return "p:" + p.id
        case .album(let a): return "a:" + a.key
        }
    }
}

/// Wide card of the Home grid: art + title, play button on hover.
struct QuickCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    let item: QuickItem
    @State private var hover = false

    var body: some View {
        Button { router.go(route) } label: {
            HStack(spacing: 12) {
                art.frame(width: 60, height: 60)
                Text(title).font(.callout.weight(.bold)).foregroundColor(.white).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if hover {
                    Button(action: play) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Theme.gradient))
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    }
                    .buttonStyle(.pressable)
                    .padding(.trailing, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .frame(height: 60)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hover ? 0.16 : 0.09)))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }

    private var route: Route {
        switch item {
        case .liked: return .liked
        case .playlist(let p): return .playlist(p.id)
        case .album(let a): return .album(a.key)
        }
    }

    private var title: String {
        switch item {
        case .liked: return tr("Αγαπημένα τραγούδια")
        case .playlist(let p): return playlistTitle(p)
        case .album(let a): return a.title
        }
    }

    private func play() {
        switch item {
        case .liked: player.play(ids: store.liked, start: 0, context: tr("Αγαπημένα τραγούδια"))
        case .playlist(let p): player.play(ids: store.playlistTracks(p).map { $0.id }, start: 0, context: playlistTitle(p))
        case .album(let a): player.play(ids: a.tracks.map { $0.id }, start: 0, context: a.title)
        }
    }

    @ViewBuilder private var art: some View {
        switch item {
        case .liked: LikedArt(size: 60, corner: 0)
        case .playlist(let p): PlaylistArt(p: p, size: 60, corner: 0)
        case .album(let a): Cover(path: a.cover, seed: a.key, size: 60, corner: 0)
        }
    }
}

/* ---------------- Browse (genres) ---------------- */

struct BrowseView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var router: Router
    @State private var genresMemo = Memo<[(key: String, name: String, count: Int)]>()

    private let colors: [Color] = [Color(hex: "#E13300"), Color(hex: "#1E3264"), Color(hex: "#8D67AB"), Color(hex: "#148A08"), Color(hex: "#BA5D07"), Color(hex: "#E8115B"), Color(hex: "#509BF5"), Color(hex: "#27856A")]

    var body: some View {
        let lib = store.library
        let genres = genresMemo.get([ObjectIdentifier(lib)]) { Array(lib.genres().prefix(40)) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("Περιήγηση σε όλα"))
                    .font(.system(size: 32, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 28)
                    .padding(.top, 26)
                    .padding(.bottom, 6)
                Text(tr("Γράψε στην αναζήτηση πάνω δεξιά για τραγούδια, καλλιτέχνες, albums και playlists."))
                    .font(.callout)
                    .foregroundColor(Theme.muted)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 18)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16)], spacing: 16) {
                    ForEach(0..<genres.count, id: \.self) { i in
                        let g = genres[i]
                        GenreCard(name: g.name, count: g.count, color: colors[i % colors.count]) {
                            router.go(.genre(g.key, g.name))
                        }
                    }
                }
                .padding(.horizontal, 28)
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(tr("Αναζήτηση"))
    }
}

private struct GenreCard: View {
    let name: String
    let count: Int
    let color: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [color, color.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.title3.weight(.bold)).foregroundColor(.white).lineLimit(2)
                    Text(tr("\(count) τραγούδια")).font(.caption.weight(.medium)).foregroundColor(.white.opacity(0.8))
                }
                .padding(14)
                Image(systemName: "music.note")
                    .font(.system(size: 54, weight: .bold))
                    .foregroundColor(.white.opacity(0.18))
                    .rotationEffect(.degrees(22))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(x: 6, y: 8)
            }
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .scaleEffect(hover ? 1.03 : 1)
            .shadow(color: .black.opacity(hover ? 0.4 : 0.15), radius: hover ? 12 : 4, y: 4)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
    }
}

/* ---------------- Search results ---------------- */

struct SearchResultsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    let query: String
    @State private var remote: [Playlist] = []
    @State private var people: [UserCard] = []
    @State private var memo = Memo<Found>()

    private struct Found {
        var songs: [Track]
        var artists: [Artist]
        var albums: [Album]
    }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.count < 3 {
            return AnyView(
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 40)).foregroundColor(Theme.muted)
                    Text(tr("Συνέχισε να γράφεις… Χρειάζονται τουλάχιστον 3 χαρακτήρες."))
                        .font(.title3.weight(.semibold)).foregroundColor(Theme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.bg)
                .navigationTitle(tr("Αναζήτηση"))
            )
        }
        let lib = store.library
        let found = memo.get([q, ObjectIdentifier(lib)]) {
            Found(songs: Array(lib.search(q).prefix(50)), artists: lib.searchArtists(q), albums: lib.searchAlbums(q))
        }
        return AnyView(ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if found.songs.isEmpty && found.artists.isEmpty && found.albums.isEmpty && remote.isEmpty && people.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 40)).foregroundColor(Theme.muted)
                        Text(tr("Δεν βρέθηκε τίποτα για «\(q)»")).font(.title3.weight(.semibold)).foregroundColor(.white)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 90)
                }
                if !found.songs.isEmpty || !found.artists.isEmpty {
                    HStack(alignment: .top, spacing: 24) {
                        if let a = found.artists.first {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(tr("Κορυφαίο αποτέλεσμα")).font(.title2.weight(.bold)).padding(.bottom, 10)
                                TopResult(artist: a)
                            }
                            .frame(width: 330)
                        }
                        if !found.songs.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(tr("Τραγούδια")).font(.title2.weight(.bold)).padding(.bottom, 6)
                                ForEach(Array(found.songs.prefix(5).enumerated()), id: \.offset) { _, t in
                                    TrackRow(track: t, showAlbum: false) {
                                        player.playTrack(t, in: found.songs, context: tr("Αναζήτηση: \(q)"))
                                    }
                                }
                            }
                        }
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 28)
                    .padding(.top, 24)
                }
                if found.artists.count > 1 {
                    Shelf(title: tr("Καλλιτέχνες")) {
                        ForEach(found.artists.prefix(20)) { a in ArtistTile(artist: a, width: 150) }
                    }
                }
                if !found.albums.isEmpty {
                    Shelf(title: "Albums") {
                        ForEach(found.albums.prefix(20)) { a in AlbumTile(album: a, width: 160) }
                    }
                }
                if !remote.isEmpty {
                    Shelf(title: "Playlists") {
                        ForEach(remote) { p in PlaylistTile(p: p, width: 160) }
                    }
                }
                if !people.isEmpty {
                    Shelf(title: tr("Άτομα")) {
                        ForEach(people) { u in
                            Button { router.go(.profile(u.id)) } label: {
                                Tile(title: u.name, subtitle: u.following == true ? tr("Ακολουθείς") : tr("Προφίλ"), width: 140, circle: true) {
                                    Avatar(u, size: 140)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if found.songs.count > 5 {
                    SectionTitle(title: tr("Όλα τα τραγούδια"))
                    TrackList(tracks: found.songs, context: tr("Αναζήτηση: \(q)"))
                }
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(tr("Αναζήτηση"))
        .task(id: q) {
            guard q.count >= 3 else {
                remote = []
                people = []
                return
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            remote = (try? await API.shared.searchPlaylists(q)) ?? []
            if store.offline {
                people = []
            } else {
                people = await social.searchPeople(q)
            }
        })
    }
}

private struct TopResult: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    let artist: Artist
    @State private var hover = false

    var body: some View {
        Button { router.go(.artist(artist.key)) } label: {
            VStack(alignment: .leading, spacing: 14) {
                Cover(path: artist.cover, seed: artist.key, size: 96, circle: true)
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
                Text(artist.name).font(.system(size: 28, weight: .heavy)).foregroundColor(.white).lineLimit(1)
                Text(tr("Καλλιτέχνης"))
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.35)))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(hover ? 0.12 : 0.07)))
            .overlay(alignment: .bottomTrailing) {
                if hover {
                    PlayFab(playing: false, size: 48) {
                        player.play(ids: artist.tracks.map { $0.id }, start: nil, context: artist.name)
                    }
                    .padding(18)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
        .contextMenu { ArtistActions(artist: artist) }
    }
}

/* ---------------- Songs (a real Mac table: sortable columns) ---------------- */

struct SongsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @State private var sort = [KeyPathComparator(\Track.title)]
    @State private var selection = Set<Track.ID>()
    @State private var filter = ""
    @State private var memo = Memo<[Track]>()

    var body: some View {
        let lib = store.library
        let f = filter.trimmingCharacters(in: .whitespaces)
        let sortKey = sort.map { "\($0.keyPath)\($0.order == .forward)" }.joined()
        let rows = memo.get([ObjectIdentifier(lib), f, sortKey]) {
            (f.isEmpty ? lib.tracks : lib.search(f)).sorted(using: sort)
        }
        let ctx = tr("Τραγούδια")
        Table(rows, selection: $selection, sortOrder: $sort) {
            TableColumn(tr("Τίτλος"), value: \.title) { t in
                HStack(spacing: 10) {
                    Cover(path: t.coverUrl, seed: t.albumKey, size: 28, corner: 3)
                    Text(t.title)
                        .foregroundColor(player.current?.id == t.id ? Theme.accent2 : .white)
                        .lineLimit(1)
                    DownloadedMark(id: t.id)
                }
            }
            .width(min: 180, ideal: 320)
            TableColumn(tr("Καλλιτέχνης"), value: \.artist) { t in
                Text(t.artist).foregroundColor(Theme.muted).lineLimit(1)
            }
            .width(min: 120, ideal: 200)
            TableColumn("Album", value: \.album) { t in
                Text(t.album).foregroundColor(Theme.muted).lineLimit(1)
            }
            .width(min: 120, ideal: 220)
            TableColumn(tr("Έτος"), value: \.yearValue) { t in
                Text(t.year.map(String.init) ?? "").foregroundColor(Theme.muted)
            }
            .width(56)
            TableColumn(tr("Διάρκεια"), value: \.duration) { t in
                Text(fmtTime(t.duration)).font(.body.monospacedDigit()).foregroundColor(Theme.muted)
            }
            .width(70)
            TableColumn("") { t in
                Button { store.toggleLike(t.id) } label: {
                    Image(systemName: store.isLiked(t.id) ? "heart.fill" : "heart")
                        .foregroundColor(store.isLiked(t.id) ? Theme.accent : Theme.muted.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
            .width(30)
        }
        .contextMenu(forSelectionType: Track.ID.self) { ids in
            let picked = rows.filter { ids.contains($0.id) }
            if picked.count == 1, let t = picked.first {
                TrackActions(track: t)
            } else if !picked.isEmpty {
                Button { player.play(ids: picked.map { $0.id }, start: 0, context: ctx) } label: { Label(tr("Αναπαραγωγή"), systemImage: "play") }
                Button { player.playNext(picked.map { $0.id }) } label: { Label(tr("Αναπαραγωγή μετά"), systemImage: "text.insert") }
                Button { player.addToQueue(picked.map { $0.id }) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
                Button { router.addToPlaylist = picked.map { $0.id } } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
            }
        } primaryAction: { ids in
            if let t = rows.first(where: { ids.contains($0.id) }) {
                player.playTrack(t, in: rows, context: ctx)
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(tr("Τραγούδια"))
        .navigationSubtitle(tr("\(rows.count) τραγούδια"))
        .toolbar {
            ToolbarItem {
                TextField(tr("Φίλτρο"), text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
            }
            ToolbarItem {
                Button { player.play(ids: rows.map { $0.id }, start: nil, context: ctx) } label: { Label(tr("Τυχαία αναπαραγωγή"), systemImage: "shuffle") }
                    .help(tr("Τυχαία αναπαραγωγή"))
            }
        }
    }
}

extension Track {
    /// Sort key for the Year column (songs without a year go first).
    var yearValue: Int { year ?? 0 }
}

/* ---------------- Albums / Artists grids ---------------- */

struct AlbumsView: View {
    @EnvironmentObject var store: Store
    @AppStorage("albumsSort") private var byArtist = false
    @State private var memo = Memo<[Album]>()

    var body: some View {
        let lib = store.library
        let albums = memo.get([ObjectIdentifier(lib), byArtist]) {
            let all = lib.albumOrder.compactMap { lib.albums[$0] }
            return byArtist
                ? all.sorted { (fold($0.artist), fold($0.title)) < (fold($1.artist), fold($1.title)) }
                : all.sorted { fold($0.title) < fold($1.title) }
        }
        ScrollView {
            TileGrid { ForEach(albums) { a in AlbumTile(album: a) } }
                .padding(.vertical, 18)
        }
        .background(Theme.bg)
        .navigationTitle("Albums")
        .navigationSubtitle(tr("\(albums.count) albums"))
        .toolbar {
            ToolbarItem {
                Picker(tr("Ταξινόμηση"), selection: $byArtist) {
                    Text(tr("Τίτλος")).tag(false)
                    Text(tr("Καλλιτέχνης")).tag(true)
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

struct ArtistsView: View {
    @EnvironmentObject var store: Store
    @AppStorage("artistsFollowedOnly") private var followedOnly = false
    @State private var memo = Memo<[Artist]>()

    var body: some View {
        let lib = store.library
        let followed = store.followed
        let artists = memo.get([ObjectIdentifier(lib), followedOnly, followed]) {
            let all = followedOnly
                ? followed.compactMap { lib.artists[artistKey($0)] }
                : lib.artistOrder.compactMap { lib.artists[$0] }
            return all.sorted { fold($0.name) < fold($1.name) }
        }
        ScrollView {
            if artists.isEmpty && followedOnly {
                Text(tr("Ακολούθησε καλλιτέχνες και θα εμφανίζονται εδώ."))
                    .foregroundColor(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(60)
            }
            TileGrid(min: 160) { ForEach(artists) { a in ArtistTile(artist: a) } }
                .padding(.vertical, 18)
        }
        .background(Theme.bg)
        .navigationTitle(tr("Καλλιτέχνες"))
        .toolbar {
            ToolbarItem {
                Picker("", selection: $followedOnly) {
                    Text(tr("Όλοι")).tag(false)
                    Text(tr("Ακολουθείς")).tag(true)
                }
                .pickerStyle(.segmented)
            }
        }
    }
}
