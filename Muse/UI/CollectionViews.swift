import SwiftUI

/* ---------------- Album ---------------- */

struct AlbumView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    let key: String
    @State private var color = Theme.card2

    var body: some View {
        if let al = store.library.albums[key] {
            let ids = al.tracks.map { $0.id }
            let ctx = al.title
            let playing = isPlaying(player, context: ctx, ids: ids)
            ScrollView {
                VStack(spacing: 0) {
                    CollectionHeader(
                        kind: al.kind, title: al.title,
                        subtitle: [al.artist, al.year.map(String.init), tr("\(al.tracks.count) τραγούδια"), fmtLong(al.duration)].compactMap { $0 }.joined(separator: " · "),
                        color: color
                    ) {
                        Cover(path: al.cover, seed: al.key, size: 220, corner: 8, loadSize: 600)
                    }
                    PlayRow(playing: playing, onPlay: {
                        playing ? player.pause() : player.play(ids: ids, start: player.shuffle == .off ? 0 : nil, context: ctx)
                    }) {
                        DownloadButton(key: "al:" + al.key)
                        Button { router.go(.artist(al.artistKey)) } label: {
                            Cover(path: store.library.artists[al.artistKey]?.cover, seed: al.artistKey, size: 30, circle: true)
                        }
                        .buttonStyle(.pressable)
                        .help(al.artist)
                        Menu {
                            Button { social.sendItem = .album(al) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                            Divider()
                            Button {
                                ShareLinks.copy(ShareLinks.album(al))
                                store.showToast(tr("Ο σύνδεσμος αντιγράφηκε"))
                            } label: { Label(tr("Αντιγραφή συνδέσμου"), systemImage: "link") }
                            ShareLink(item: ShareLinks.album(al)) { Label(tr("Κοινοποίηση…"), systemImage: "square.and.arrow.up") }
                        } label: {
                            Image(systemName: "square.and.arrow.up").font(.title3).foregroundColor(Theme.muted)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(tr("Κοινοποίηση album"))
                        MoreMenu {
                            Button { player.playNext(ids) } label: { Label(tr("Αναπαραγωγή μετά"), systemImage: "text.insert") }
                            Button { player.addToQueue(ids) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
                            Button { router.addToPlaylist = ids } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
                        }
                    }
                    TrackListHeader(showAlbum: false, showStreams: true)
                    TrackList(tracks: al.tracks, context: ctx, showCover: false, showAlbum: false, showStreams: true)
                    let more = (store.library.artists[al.artistKey]?.albums ?? []).filter { $0 != al.key }.compactMap { store.library.albums[$0] }
                    if !more.isEmpty {
                        Shelf(title: tr("Περισσότερα από \(al.artist)")) {
                            ForEach(more) { a in AlbumTile(album: a, width: 160) }
                        }
                    }
                }
                .padding(.bottom, 30)
            }
            .task(id: ids) { await store.watchStreams(ids) }
            .modifier(CoverColor(path: al.cover, color: $color))
            .background(Theme.bg)
            .navigationTitle(al.title)
        } else {
            NotFound(text: tr("Το album δεν βρέθηκε"))
        }
    }
}

/* ---------------- Artist ---------------- */

struct ArtistView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    let key: String
    @State private var color = Theme.card2
    @State private var showAllPopular = false
    @State private var showBio = false
    @State private var popularMemo = Memo<[Track]>()

    var body: some View {
        if let ar = store.library.artists[key] {
            let plays = store.plays
            let popular = popularMemo.get([ObjectIdentifier(store.library), key, plays]) {
                ar.tracks.sorted { (plays[$0.id] ?? 0, $0.year ?? 0) > (plays[$1.id] ?? 0, $1.year ?? 0) }
            }
            let ids = ar.tracks.map { $0.id }
            let shown = Array(popular.prefix(showAllPopular ? 30 : 5))
            let playing = isPlaying(player, context: ar.name, ids: ids)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        GeometryReader { g in
                            Cover(path: ar.cover, seed: ar.key, size: g.size.width, corner: 0, loadSize: 1200)
                                .frame(width: g.size.width, height: 340, alignment: .top)
                                .clipped()
                        }
                        LinearGradient(colors: [.clear, Theme.bg.opacity(0.6), Theme.bg], startPoint: .top, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 6) {
                            if store.isFollowed(ar.name) {
                                Label(tr("Ακολουθείς"), systemImage: "checkmark.seal.fill")
                                    .font(.callout.weight(.semibold))
                                    .foregroundColor(Theme.accent2)
                            }
                            Text(ar.name)
                                .font(.system(size: 64, weight: .heavy))
                                .foregroundColor(.white)
                                .lineLimit(2)
                                .minimumScaleFactor(0.4)
                                .shadow(color: .black.opacity(0.4), radius: 12)
                            Text(tr("\(ar.tracks.count) τραγούδια στη βιβλιοθήκη σου")).font(.callout).foregroundColor(.white.opacity(0.8))
                        }
                        .padding(.horizontal, 28)
                        .padding(.bottom, 18)
                    }
                    .frame(height: 340)

                    PlayRow(playing: playing, onPlay: {
                        playing ? player.pause() : player.play(ids: popular.map { $0.id }, start: player.shuffle == .off ? 0 : nil, context: ar.name)
                    }) {
                        Button { store.toggleFollow(ar.name) } label: {
                            let on = store.isFollowed(ar.name)
                            Text(on ? tr("Ακολουθείς") : tr("Ακολούθησε"))
                                .font(.callout.weight(.bold))
                                .foregroundColor(on ? Theme.accent2 : .white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 7)
                                .overlay(Capsule().stroke(on ? Theme.accent2 : Color.white.opacity(0.6), lineWidth: 1.2))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.pressable)
                        DownloadButton(key: "ar:" + ar.key)
                        Menu {
                            Button { social.sendItem = .artist(ar) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                            Divider()
                            Button {
                                ShareLinks.copy(ShareLinks.artist(ar.name))
                                store.showToast(tr("Ο σύνδεσμος αντιγράφηκε"))
                            } label: { Label(tr("Αντιγραφή συνδέσμου"), systemImage: "link") }
                            ShareLink(item: ShareLinks.artist(ar.name)) { Label(tr("Κοινοποίηση…"), systemImage: "square.and.arrow.up") }
                        } label: {
                            Image(systemName: "square.and.arrow.up").font(.title3).foregroundColor(Theme.muted)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(tr("Κοινοποίηση καλλιτέχνη"))
                        MoreMenu {
                            Button {
                                var seen = Set<String>()
                                let all = ids.filter { seen.insert($0).inserted }
                                router.open(.playlist(store.createPlaylist(ar.name, ids: all)))
                            } label: { Label(tr("Playlist με όλα"), systemImage: "music.note.list") }
                            Button { player.addToQueue(ids) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
                            Button { router.addToPlaylist = ids } label: { Label(tr("Προσθήκη σε playlist"), systemImage: "plus.square.on.square") }
                        }
                    }

                    SectionTitle(title: tr("Δημοφιλή"))
                    TrackListHeader(showAlbum: true, showStreams: true)
                    TrackList(tracks: shown, context: ar.name, showStreams: true)
                    if popular.count > 5 {
                        Button(showAllPopular ? tr("Λιγότερα") : tr("Δες περισσότερα")) {
                            withAnimation(.easeInOut(duration: 0.25)) { showAllPopular.toggle() }
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.bold))
                        .foregroundColor(Theme.muted)
                        .padding(.horizontal, 28)
                        .padding(.top, 8)
                    }

                    let albums = ar.albums.compactMap { store.library.albums[$0] }
                    if !albums.isEmpty {
                        Shelf(title: tr("Δισκογραφία")) {
                            ForEach(albums) { a in AlbumTile(album: a, width: 160) }
                        }
                    }
                    let appears = ar.appears.compactMap { store.library.albums[$0] }
                    if !appears.isEmpty {
                        Shelf(title: tr("Εμφανίζεται σε")) {
                            ForEach(appears) { a in AlbumTile(album: a, width: 160) }
                        }
                    }

                    SectionTitle(title: tr("Σχετικά"))
                    let bio = store.artistInfo[ar.name]?.bio.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackBio(ar)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(bio)
                            .font(.body)
                            .foregroundColor(.white.opacity(0.88))
                            .lineLimit(showBio ? nil : 5)
                            .textSelection(.enabled)
                        if bio.count > 300 {
                            Button(showBio ? tr("Λιγότερα") : tr("Δες περισσότερα")) { withAnimation { showBio.toggle() } }
                                .buttonStyle(.plain)
                                .font(.callout.weight(.bold))
                                .foregroundColor(.white)
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: 760, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LinearGradient(colors: [color.opacity(0.7), Theme.card], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .padding(.horizontal, 28)
                }
                .padding(.bottom, 30)
            }
            .task(id: shown.map(\.id)) { await store.watchStreams(shown.map(\.id)) }
            .modifier(CoverColor(path: ar.cover, color: $color))
            .background(Theme.bg)
            .navigationTitle(ar.name)
            .onAppear { store.loadArtistInfo(ar.name) }
        } else {
            NotFound(text: tr("Ο καλλιτέχνης δεν βρέθηκε"))
        }
    }

    private func fallbackBio(_ ar: Artist) -> String {
        let years = ar.albums.compactMap { store.library.albums[$0]?.year }
        var s = tr("\(ar.name): \(ar.tracks.count) τραγούδια σε \(ar.albums.count) κυκλοφορίες στη βιβλιοθήκη σου")
        if !ar.genres.isEmpty { s += tr(", κυρίως \(ar.genres.prefix(3).joined(separator: ", "))") }
        if let a = years.min(), let b = years.max() { s += tr(". Κυκλοφορίες από \(a) έως \(b)") }
        return s + "."
    }
}

/* ---------------- Playlist ---------------- */

struct PlaylistView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    @State private var showCollaborators = false
    @State private var showOrder = false
    let id: String
    @State private var fetched: Playlist?
    @State private var color = Theme.card2
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var notFound = false
    @State private var editingDetails = false

    private var playlist: Playlist? { store.playlist(id) ?? social.collabPlaylist(id) ?? fetched }

    var body: some View {
        Group {
            if let p = playlist {
                content(p)
            } else if notFound {
                NotFound(text: tr("Το playlist δεν βρέθηκε"))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
            }
        }
        // reloads when a collaborator changes it (pulse)
        .task(id: "\(id)#\(social.tick)") {
            if store.playlist(id) == nil || !store.isOwn(id) {
                if let p = await store.fetchPlaylist(id) { fetched = p } else if store.playlist(id) == nil { notFound = true }
            }
        }
    }

    @ViewBuilder
    private func content(_ p: Playlist) -> some View {
        let tracks = store.playlistTracks(p)
        let ids = tracks.map { $0.id }
        let own = store.isOwn(p.id)
        let editable = !p.blend && (own || social.canEdit(p))
        let ctx = playlistTitle(p)
        let owner = p.muse && !p.blend ? "Muse" : (own ? (store.user?.name ?? "") : p.ownerName)
        let playing = isPlaying(player, context: ctx, ids: ids)
        let blendSub: String = {
            if !p.blend { return "" }
            var parts: [String] = p.users.map(\.name).filter { !$0.isEmpty }
            if let m = p.matchPercent { parts.append("\(m)% match") }
            parts.append(tr("\(tracks.count) τραγούδια"))
            let dur = fmtLong(tracks.reduce(0) { $0 + $1.duration })
            if !dur.isEmpty && !tracks.isEmpty { parts.append(dur) }
            return parts.joined(separator: " · ")
        }()
        let removeAt: ((Int) -> Void)? = !editable ? nil : { (i: Int) -> Void in
            if own {
                removeTrack(p, tracks: tracks, at: i)
            } else if tracks.indices.contains(i) {
                let tid = tracks[i].id
                Task { await social.playlistRemove(p.id, [tid]) }
            }
        }
        let moveAt: ((Int, Int) -> Void)? = !editable ? nil : { (i: Int, d: Int) -> Void in
            guard tracks.indices.contains(i) else { return }
            let tid = tracks[i].id
            Task { await social.playlistMove(p.id, trackId: tid, delta: d) }
        }
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(
                    kind: p.blend ? tr("Blend · τελευταίες 30 μέρες") : (p.collaborative ? tr("Συνεργατικό playlist") : (p.isPublic || p.muse ? tr("Δημόσιο playlist") : tr("Ιδιωτικό playlist"))),
                    title: ctx,
                    subtitle: p.blend ? blendSub : {
                        var parts = [p.muse && !p.blend ? chartDesc(p) : "", owner, tr("\(tracks.count) τραγούδια"), fmtLong(tracks.reduce(0) { $0 + $1.duration })]
                        if (p.isPublic || p.muse), let s = playlistSavesLabel(p.saves) { parts.append(s) }
                        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
                    }(),
                    color: color
                ) {
                    PlaylistArt(p: p, size: 220, corner: 8)
                }
                if p.blend, let m = p.message, !m.isEmpty {
                    Text(m).font(.subheadline).foregroundColor(Theme.muted).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !p.blend && (own || !p.desc.isEmpty) {
                    descriptionRow(p, own: own)
                }
                PlayRow(playing: playing, onPlay: {
                    playing ? player.pause() : player.play(ids: ids, start: player.shuffle == .off ? 0 : nil, context: ctx)
                }) {
                    if !p.blend { DownloadButton(key: "pl:" + p.id) }
                    if p.blend || !own {
                        IconButton(systemImage: store.isSaved(p.id) ? "checkmark.circle.fill" : "plus.circle",
                                   help: store.isSaved(p.id) ? tr("Αφαίρεση από τη βιβλιοθήκη σου") : tr("Αποθήκευση στη βιβλιοθήκη σου"),
                                   on: store.isSaved(p.id)) { store.toggleSave(p) }
                    }
                    if !p.blend {
                        Menu {
                            Button { social.sendItem = .playlist(p, cover: store.playlistCover(p)) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
                            Divider()
                            Button {
                                if own && !p.isPublic {
                                    store.showToast(tr("Κάνε πρώτα το playlist δημόσιο για να το μοιραστείς."))
                                    return
                                }
                                ShareLinks.copy(ShareLinks.playlist(p.id))
                                store.showToast(tr("Ο σύνδεσμος αντιγράφηκε"))
                            } label: { Label(tr("Αντιγραφή συνδέσμου"), systemImage: "link") }
                            ShareLink(item: ShareLinks.playlist(p.id)) { Label(tr("Κοινοποίηση…"), systemImage: "square.and.arrow.up") }
                        } label: {
                            Image(systemName: "square.and.arrow.up").font(.title3).foregroundColor(Theme.muted)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(tr("Κοινοποίηση"))
                    }
                    MoreMenu {
                        Button { player.addToQueue(ids) } label: { Label(tr("Προσθήκη στην ουρά"), systemImage: "text.badge.plus") }
                        if !p.muse && !p.blend {
                            Divider()
                            Button { showCollaborators = true } label: { Label(tr("Συνεργάτες"), systemImage: "person.2") }
                        }
                        if editable && tracks.count > 1 {
                            Button { showOrder = true } label: { Label(tr("Αλλαγή σειράς"), systemImage: "arrow.up.arrow.down") }
                        }
                        if !own && social.canEdit(p) {
                            Divider()
                            Button(role: .destructive) {
                                Task { if await social.removeCollaborator(p.id, "me") { router.open(.home) } }
                            } label: { Label(tr("Αποχώρηση από το playlist"), systemImage: "rectangle.portrait.and.arrow.right") }
                        }
                        if own {
                            Divider()
                            Button { newName = p.name; renaming = true } label: { Label(tr("Μετονομασία"), systemImage: "pencil") }
                            Button { editingDetails = true } label: { Label(tr("Επεξεργασία περιγραφής & φωτογραφίας"), systemImage: "text.alignleft") }
                            Button { store.setPublic(p.id, !p.isPublic) } label: {
                                p.isPublic ? Label(tr("Κάνε το ιδιωτικό"), systemImage: "lock") : Label(tr("Κάνε το δημόσιο"), systemImage: "globe")
                            }
                            Divider()
                            Button(role: .destructive) { confirmDelete = true } label: { Label(tr("Διαγραφή playlist"), systemImage: "trash") }
                        }
                    }
                }
                if tracks.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "music.note.list").font(.system(size: 40)).foregroundColor(Theme.muted)
                        Text(tr("Αυτό το playlist είναι άδειο")).font(.title3.weight(.semibold)).foregroundColor(.white)
                        Text(p.blend ? (p.message ?? tr("Χρειάζεστε περισσότερες ακροάσεις τις τελευταίες 30 μέρες για Blend.")) : tr("Κάνε δεξί κλικ σε ένα τραγούδι → Προσθήκη σε playlist.")).font(.callout).foregroundColor(Theme.muted)
                    }
                    .padding(40)
                } else {
                    TrackListHeader()
                    TrackList(tracks: tracks, context: ctx, playlistId: editable ? p.id : nil, onRemove: removeAt, onMove: moveAt)
                }
            }
            .padding(.bottom, 30)
        }
        .modifier(CoverColor(path: p.muse && !p.blend ? nil : store.playlistCover(p), color: $color))
        .background(Theme.bg)
        .navigationTitle(ctx)
        .alert(tr("Μετονομασία"), isPresented: $renaming) {
            TextField(tr("Όνομα playlist"), text: $newName)
            Button(tr("Αποθήκευση")) { store.renamePlaylist(p.id, newName) }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .confirmationDialog(tr("Διαγραφή του «\(p.name)»;"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("Διαγραφή"), role: .destructive) {
                router.open(.home)
                store.deletePlaylist(p.id)
            }
        }
        .sheet(isPresented: $showCollaborators) { CollaboratorsSheet(playlist: p) }
        .sheet(isPresented: $showOrder) { PlaylistOrderSheet(playlist: p) }
        .sheet(isPresented: $editingDetails) { PlaylistEditSheet(p: p) }
    }

    /// Description under the header: the owner taps to edit, everyone else just reads it.
    @ViewBuilder
    private func descriptionRow(_ p: Playlist, own: Bool) -> some View {
        let text = p.desc.isEmpty ? tr("Πρόσθεσε περιγραφή") : p.desc
        HStack(alignment: .top, spacing: 8) {
            Text(text)
                .font(.callout)
                .foregroundColor(p.desc.isEmpty ? Theme.muted : .white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if own {
                Image(systemName: "pencil").font(.caption).foregroundColor(Theme.muted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .contentShape(Rectangle())
        .onTapGesture { if own { editingDetails = true } }
        .help(own ? tr("Επεξεργασία περιγραφής") : "")
    }

    /// The row index is in the visible list (songs missing from the library are skipped there).
    private func removeTrack(_ p: Playlist, tracks: [Track], at i: Int) {
        guard tracks.indices.contains(i) else { return }
        let id = tracks[i].id
        var seen = 0
        for (j, t) in p.trackIds.enumerated() where store.library.byId[t] != nil {
            if seen == i && t == id {
                store.removeFromPlaylist(p.id, at: IndexSet(integer: j))
                return
            }
            seen += 1
        }
    }
}

/* ---------------- Liked songs ---------------- */

struct LikedView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player

    var body: some View {
        let tracks = store.likedTracks()
        let ids = tracks.map { $0.id }
        let ctx = tr("Αγαπημένα τραγούδια")
        let playing = isPlaying(player, context: ctx, ids: ids)
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: "Playlist", title: ctx, subtitle: [store.user?.name ?? "", tr("\(tracks.count) τραγούδια")].filter { !$0.isEmpty }.joined(separator: " · "), color: Color(red: 0.31, green: 0.17, blue: 0.85)) {
                    LikedArt(size: 220, corner: 8)
                }
                PlayRow(playing: playing, onPlay: {
                    playing ? player.pause() : player.play(ids: ids, start: player.shuffle == .off ? 0 : nil, context: ctx)
                }) {
                    DownloadButton(key: "liked")
                }
                if tracks.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "heart").font(.system(size: 40)).foregroundColor(Theme.muted)
                        Text(tr("Τα τραγούδια που σου αρέσουν μπαίνουν εδώ. Πάτα την καρδιά σε ένα τραγούδι.")).font(.callout).foregroundColor(Theme.muted)
                    }
                    .padding(40)
                } else {
                    TrackListHeader()
                    TrackList(tracks: tracks, context: ctx)
                }
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(ctx)
    }
}

/* ---------------- Made for you ---------------- */

struct MixArt: View {
    let title: String
    let colors: [Color]
    var size: CGFloat = 220
    var corner: CGFloat = 8
    var body: some View {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .topLeading) {
                Text(tr("ΓΙΑ ΣΕΝΑ")).font(.system(size: size * 0.07, weight: .bold)).foregroundColor(.white.opacity(0.85)).padding(size * 0.08)
            }
            .overlay(alignment: .bottomLeading) {
                Text(title).font(.system(size: size * 0.15, weight: .black)).foregroundColor(.white).padding(size * 0.08).lineLimit(2)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct MixCard: View {
    @EnvironmentObject var router: Router
    @EnvironmentObject var player: Player
    @EnvironmentObject var store: Store
    let title: String
    let sub: String
    let colors: [Color]
    let route: Route
    var width: CGFloat = 160
    var body: some View {
        Button { router.go(route) } label: {
            Tile(title: title.replacingOccurrences(of: " ✦", with: ""), subtitle: sub, width: width, onPlay: {
                playMix(route)
            }) {
                MixArt(title: title, colors: colors, size: width, corner: 8)
            }
        }
        .buttonStyle(.plain)
    }

    private func playMix(_ route: Route) {
        let day = Int(Date().timeIntervalSince1970 / 86400)
        let liked = store.likedTracks()
        let taste = SmartShuffle.Taste(liked: Set(store.liked), recent: store.recentTracks, seenRecs: [])
        let seeds = SmartShuffle.mixSeeds(liked: liked, recentIds: store.recentTracks, lib: store.library)
        switch route {
        case .mixSmart:
            let tracks = SmartShuffle.smartMixPlaylist(seeds: seeds, lib: store.library, taste: taste)
            guard !tracks.isEmpty else { store.showToast(tr("Κάνε like ή άκουσε μερικά τραγούδια πρώτα")); return }
            player.setShuffle(.smart)
            player.play(ids: tracks.map(\.id), start: nil, context: "Smart Mix")
        case .mixDiscover:
            let tracks = SmartShuffle.discoverPlaylist(seeds: seeds, lib: store.library, taste: taste, plays: store.plays, day: day)
            guard !tracks.isEmpty else { store.showToast(tr("Δεν υπάρχουν τραγούδια ακόμα")); return }
            player.play(ids: tracks.map(\.id), start: 0, context: "Discover")
        default: break
        }
    }
}

struct MixSmartView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @State private var memo = Memo<[Track]>()

    private var day: Int { Int(Date().timeIntervalSince1970 / 86400) }

    var body: some View {
        let tracks = memo.get([ObjectIdentifier(store.library), store.liked, store.plays, day]) {
            let liked = store.likedTracks()
            let taste = SmartShuffle.Taste(liked: Set(store.liked), recent: store.recentTracks, seenRecs: [])
            let seeds = SmartShuffle.mixSeeds(liked: liked, recentIds: store.recentTracks, lib: store.library)
            return SmartShuffle.smartMixPlaylist(seeds: seeds, lib: store.library, taste: taste)
        }
        let ids = tracks.map(\.id)
        let ctx = "Smart Mix"
        let playing = isPlaying(player, context: ctx, ids: ids)
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: tr("Mix · Φτιαγμένο για σένα"), title: ctx, subtitle: tr("\(tracks.count) τραγούδια"), color: Color(red: 0.545, green: 0.271, blue: 0.710)) {
                    MixArt(title: "Smart Mix ✦", colors: [Color(red: 0.545, green: 0.271, blue: 0.710), Color(red: 0.769, green: 0.353, blue: 0.557), Color(red: 0.949, green: 0.451, blue: 0.361)], size: 220)
                }
                PlayRow(playing: playing, onPlay: {
                    if playing { player.pause() }
                    else if ids.isEmpty { store.showToast(tr("Κάνε like ή άκουσε μερικά τραγούδια πρώτα")) }
                    else { player.setShuffle(.smart); player.play(ids: ids, start: nil, context: ctx) }
                })
                if tracks.isEmpty {
                    Text(tr("Κάνε like ή άκουσε μερικά τραγούδια για να φτιαχτεί το Smart Mix σου.")).font(.callout).foregroundColor(Theme.muted).padding(40)
                } else {
                    TrackListHeader()
                    TrackList(tracks: tracks, context: ctx)
                }
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(ctx)
    }
}

struct MixDiscoverView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @State private var memo = Memo<[Track]>()

    private var day: Int { Int(Date().timeIntervalSince1970 / 86400) }

    var body: some View {
        let tracks = memo.get([ObjectIdentifier(store.library), store.liked, store.plays, day]) {
            let liked = store.likedTracks()
            let taste = SmartShuffle.Taste(liked: Set(store.liked), recent: store.recentTracks, seenRecs: [])
            let seeds = SmartShuffle.mixSeeds(liked: liked, recentIds: store.recentTracks, lib: store.library)
            return SmartShuffle.discoverPlaylist(seeds: seeds, lib: store.library, taste: taste, plays: store.plays, day: day)
        }
        let ids = tracks.map(\.id)
        let ctx = "Discover"
        let playing = isPlaying(player, context: ctx, ids: ids)
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: tr("Mix · Φτιαγμένο για σένα"), title: ctx, subtitle: tr("\(tracks.count) τραγούδια"), color: Color(red: 0.094, green: 0.392, blue: 0.671)) {
                    MixArt(title: "Discover", colors: [Color(red: 0.094, green: 0.392, blue: 0.671), Color(red: 0.047, green: 0.651, blue: 0.471)], size: 220)
                }
                PlayRow(playing: playing, onPlay: {
                    if playing { player.pause() }
                    else if ids.isEmpty { store.showToast(tr("Δεν υπάρχουν τραγούδια ακόμα")) }
                    else { player.play(ids: ids, start: 0, context: ctx) }
                })
                if tracks.isEmpty {
                    Text(tr("Δεν βρέθηκαν νέες προτάσεις. Άκουσε λίγο ακόμα και δοκίμασε ξανά.")).font(.callout).foregroundColor(Theme.muted).padding(40)
                } else {
                    TrackListHeader()
                    TrackList(tracks: tracks, context: ctx)
                }
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(ctx)
    }
}

/* ---------------- Genre ---------------- */

struct GenreView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    let key: String
    let name: String
    @State private var tracksMemo = Memo<[Track]>()

    var body: some View {
        let lib = store.library
        let tracks = tracksMemo.get([ObjectIdentifier(lib), key]) { lib.genreTracks(key) }
        let ids = tracks.map { $0.id }
        let playing = isPlaying(player, context: name, ids: ids)
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: tr("Είδος"), title: name, subtitle: tr("\(tracks.count) τραγούδια"), color: seedColor(key)) {
                    EmptyView()
                }
                PlayRow(playing: playing, onPlay: {
                    playing ? player.pause() : player.play(ids: ids, start: nil, context: name)
                })
                TrackListHeader()
                TrackList(tracks: tracks, context: name)
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(name)
    }
}

/* ---------------- Downloads ---------------- */

struct DownloadsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @ObservedObject var dl = Downloads.shared
    @State private var confirmClear = false

    var body: some View {
        let tracks = store.library.tracks.filter { dl.has($0.id) }
        let ctx = tr("Λήψεις")
        ScrollView {
            VStack(spacing: 0) {
                CollectionHeader(kind: "Playlist", title: ctx, subtitle: dl.progressText ?? tr("\(tracks.count) τραγούδια · \(fmtBytes(dl.bytes))"), color: Theme.accent2) {
                    DownloadsArt(size: 220, corner: 8)
                }
                PlayRow(playing: isPlaying(player, context: ctx, ids: tracks.map { $0.id }), onPlay: {
                    let ids = tracks.map { $0.id }
                    if isPlaying(player, context: ctx, ids: ids) { player.pause() }
                    else { player.play(ids: ids, start: player.shuffle == .off ? 0 : nil, context: ctx) }
                }) {
                    if !tracks.isEmpty {
                        IconButton(systemImage: "folder", help: tr("Εμφάνιση στο Finder")) {
                            NSWorkspace.shared.open(Keychain.dir.appendingPathComponent("Downloads", isDirectory: true))
                        }
                        MoreMenu {
                            Button(role: .destructive) { confirmClear = true } label: { Label(tr("Διαγραφή όλων των λήψεων"), systemImage: "trash") }
                        }
                    }
                }
                if tracks.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle").font(.system(size: 40)).foregroundColor(Theme.muted)
                        Text(tr("Κατέβασε albums, playlists ή τα Αγαπημένα με το ⬇ για να τα ακούς χωρίς internet.")).font(.callout).foregroundColor(Theme.muted)
                    }
                    .padding(40)
                } else {
                    TrackListHeader()
                    TrackList(tracks: tracks, context: ctx)
                }
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(ctx)
        .confirmationDialog(tr("Διαγραφή όλων των λήψεων;"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(tr("Διαγραφή"), role: .destructive) { dl.removeAll() }
        }
    }
}

struct NotFound: View {
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "questionmark.circle").font(.system(size: 40)).foregroundColor(Theme.muted)
            Text(text).font(.title3).foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
    }
}
