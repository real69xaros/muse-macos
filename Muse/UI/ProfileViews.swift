import SwiftUI

/* ---------------- profile ---------------- */

struct ProfileView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    let userId: String
    @State private var profile: Profile?
    @State private var failed = false
    @State private var busy = false
    @State private var editing = false
    @State private var pickPinned = false
    @State private var sendSong = false
    @State private var sendPlaylist = false
    @State private var confirmBlock = false

    var body: some View {
        Group {
            if let p = profile {
                content(p)
            } else if failed {
                SocialEmpty(icon: "person.fill.questionmark", title: tr("Το προφίλ δεν βρέθηκε"))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .navigationTitle(profile?.name ?? "")
        .task(id: "\(userId)#\(social.tick)") { await load() }
    }

    private func load() async {
        do {
            profile = try await social.profile(userId)
            failed = false
        } catch {
            if profile == nil { failed = true }
        }
    }

    @ViewBuilder
    private func content(_ p: Profile) -> some View {
        let lib = store.library
        let top = p.topTracks.compactMap { lib.byId[$0.trackId] }
        let pinned = (p.isMe ? social.me.pinnedTrackId : nil) ?? p.pinnedTrackId
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(p)
                if let l = p.listening, let t = lib.byId[l.trackId] {
                    SectionTitle(title: l.live ? tr("Ακούει τώρα") : tr("Άκουσε τελευταία"))
                    listeningCard(p, l, t)
                }
                if let pid = pinned, let t = lib.byId[pid] {
                    HStack(alignment: .lastTextBaseline) {
                        SectionTitle(title: tr("Καρφιτσωμένο τραγούδι"))
                        if p.isMe {
                            Button(tr("Αλλαγή καρφιτσωμένου τραγουδιού")) { pickPinned = true }
                                .buttonStyle(.plain)
                                .font(.callout.weight(.semibold))
                                .foregroundColor(Theme.muted)
                                .padding(.trailing, 28)
                        }
                    }
                    TrackRow(track: t, showAlbum: false, onPlay: { player.playTrack(t, in: [t], context: p.name) })
                        .padding(.horizontal, 18)
                } else if p.isMe {
                    Button { pickPinned = true } label: {
                        Label(tr("Καρφίτσωσε ένα τραγούδι στο προφίλ σου"), systemImage: "pin")
                            .font(.callout.weight(.semibold))
                            .frame(maxWidth: 420)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.muted.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5])))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.white)
                    .padding(.horizontal, 28)
                    .padding(.top, 20)
                }
                if !top.isEmpty {
                    SectionTitle(title: tr("Top 10 αυτόν τον μήνα"))
                    TrackList(tracks: top, context: p.name)
                }
                if !p.playlists.isEmpty {
                    Shelf(title: tr("Δημόσια playlists")) {
                        ForEach(p.playlists) { pl in
                            Button { router.go(.playlist(pl.id)) } label: {
                                Tile(title: pl.name, subtitle: {
                                    var s = tr("\(pl.trackCount) τραγούδια")
                                    if let x = playlistSavesLabel(pl.saves) { s += " · \(x)" }
                                    return s
                                }(), width: 160) {
                                    Cover(path: pl.imageUrl ?? pl.coverTrackId.flatMap { lib.byId[$0]?.coverUrl }, seed: pl.id, size: 160, corner: 8)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !p.isMe && top.isEmpty && p.playlists.isEmpty && p.listening == nil {
                    SocialEmpty(icon: "music.note", title: tr("Τίποτα να δεις ακόμα"))
                }
            }
            .padding(.bottom, 30)
        }
        .sheet(isPresented: $editing) { EditProfileSheet(profile: p) }
        .sheet(isPresented: $pickPinned) {
            TrackPickerSheet(title: tr("Καρφιτσωμένο τραγούδι")) { t in social.pin(t.id) }
        }
        .sheet(isPresented: $sendSong) {
            TrackPickerSheet(title: tr("Στείλε ένα τραγούδι")) { t in
                Task { if await social.send(.track(t), toUser: p.id) { Haptics.success(); store.showToast(tr("Στάλθηκε")) } }
            }
        }
        .sheet(isPresented: $sendPlaylist) {
            PlaylistPickerSheet { pl in
                Task { if await social.send(.playlist(pl, cover: store.playlistCover(pl)), toUser: p.id) { Haptics.success(); store.showToast(tr("Στάλθηκε")) } }
            }
        }
        .confirmationDialog(p.blocked ? tr("Άρση αποκλεισμού του \(p.name);") : tr("Αποκλεισμός του \(p.name);"), isPresented: $confirmBlock, titleVisibility: .visible) {
            Button(p.blocked ? tr("Άρση αποκλεισμού") : tr("Αποκλεισμός"), role: p.blocked ? nil : .destructive) {
                Task { if await social.setBlocked(p.id, !p.blocked) { await load() } }
            }
        } message: {
            if !p.blocked { Text(tr("Δεν θα μπορεί να σου στέλνει μηνύματα ούτε να βλέπει τι ακούς.")) }
        }
    }

    private func header(_ p: Profile) -> some View {
        HStack(alignment: .bottom, spacing: 26) {
            Avatar(name: p.name, path: p.avatarUrl, seed: p.id, size: 180)
                .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(tr("Προφίλ")).font(.callout.weight(.semibold)).foregroundColor(.white.opacity(0.8))
                    if p.followsMe && !p.isMe {
                        Text(tr("Σε ακολουθεί")).font(.caption.weight(.semibold)).foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Color.white.opacity(0.15)))
                    }
                }
                Text(p.name).font(.system(size: 48, weight: .heavy)).foregroundColor(.white).lineLimit(2).minimumScaleFactor(0.5)
                if !p.bio.isEmpty {
                    Text(p.bio).font(.callout).foregroundColor(.white.opacity(0.85)).lineLimit(3)
                }
                HStack(spacing: 18) {
                    Button { router.go(.people(p.id, true)) } label: { count(p.followers, tr("Ακόλουθοι")) }
                        .buttonStyle(.plain)
                    Button { router.go(.people(p.id, false)) } label: { count(p.following, tr("Ακολουθεί")) }
                        .buttonStyle(.plain)
                }
                actions(p).padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.top, 36)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [seedColor(p.id).opacity(0.7), seedColor(p.id).opacity(0.25), Theme.bg], startPoint: .top, endPoint: .bottom))
    }

    private func count(_ n: Int, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text("\(n)").font(.callout.weight(.bold)).foregroundColor(.white)
            Text(label).font(.callout).foregroundColor(.white.opacity(0.75))
        }
    }

    @ViewBuilder
    private func actions(_ p: Profile) -> some View {
        HStack(spacing: 10) {
            if p.isMe {
                Button { editing = true } label: { pill(tr("Επεξεργασία προφίλ"), filled: false) }
                    .buttonStyle(.pressable)
            } else if p.blocked {
                Button { confirmBlock = true } label: { pill(tr("Άρση αποκλεισμού"), filled: false) }
                    .buttonStyle(.pressable)
            } else {
                Button {
                    busy = true
                    Haptics.tap()
                    Task {
                        if await social.setFollow(p.id, !p.isFollowing) { await load() }
                        busy = false
                    }
                } label: { pill(p.isFollowing ? tr("Ακολουθείς") : tr("Ακολούθησε"), filled: !p.isFollowing) }
                .buttonStyle(.pressable)
                .disabled(busy)
                Button {
                    Task { if let c = await social.openDM(p.id) { router.go(.chat(c.id)) } }
                } label: { pill(tr("Μήνυμα"), filled: false) }
                .buttonStyle(.pressable)
                if p.isFollowing && p.followsMe {
                    Button {
                        Task {
                            if let pl = await social.openBlend(p.id) {
                                router.go(.playlist(pl.id))
                            }
                        }
                    } label: { pill(tr("Blend"), filled: false) }
                    .buttonStyle(.pressable)
                }
            }
            MoreMenu { overflow(p) }
        }
    }

    @ViewBuilder
    private func overflow(_ p: Profile) -> some View {
        if !p.isMe && !p.blocked {
            Button { sendSong = true } label: { Label(tr("Στείλε ένα τραγούδι"), systemImage: "music.note") }
            Button { sendPlaylist = true } label: { Label(tr("Στείλε ένα playlist"), systemImage: "music.note.list") }
            Divider()
            if social.jam != nil {
                Button { Task { await social.inviteToJam(userIds: [p.id]) } } label: { Label(tr("Πρόσκληση στο Jam μου"), systemImage: "person.badge.plus") }
            } else {
                Button { Task { await social.startJam(userIds: [p.id]) } } label: { Label(tr("Ξεκίνα ένα Jam μαζί"), systemImage: "person.2.wave.2") }
            }
            Divider()
        }
        if p.isMe {
            Button { pickPinned = true } label: { Label(tr("Αλλαγή καρφιτσωμένου τραγουδιού"), systemImage: "pin") }
            Button { editing = true } label: { Label(tr("Επεξεργασία προφίλ"), systemImage: "pencil") }
        } else {
            Button(role: p.blocked ? nil : .destructive) { confirmBlock = true } label: {
                p.blocked ? Label(tr("Άρση αποκλεισμού"), systemImage: "hand.raised.slash") : Label(tr("Αποκλεισμός"), systemImage: "hand.raised")
            }
        }
    }

    private func pill(_ title: String, filled: Bool) -> some View {
        Text(title)
            .font(.callout.weight(.bold))
            .foregroundColor(filled ? .black : .white)
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(Capsule().fill(filled ? Color.white : Color.clear))
            .overlay(Capsule().stroke(Color.white.opacity(filled ? 0 : 0.6), lineWidth: 1.2))
    }

    private func listeningCard(_ p: Profile, _ l: Listening, _ t: Track) -> some View {
        HStack(spacing: 14) {
            Cover(path: t.coverUrl, seed: t.albumKey, size: 64, corner: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.headline).foregroundColor(.white).lineLimit(1)
                Text(t.artist).font(.callout).foregroundColor(Theme.muted).lineLimit(1)
                ListeningBadge(listening: l)
            }
            Spacer()
            if let jid = l.jamId, social.jam?.id != jid {
                Button(tr("Μπες στο Jam")) { Task { await social.joinJam(jid) } }
                    .buttonStyle(.borderedProminent)
            }
            Button { social.playTrack(t.id, context: p.name) } label: {
                Image(systemName: "play.circle.fill").font(.system(size: 34)).foregroundColor(.white)
            }
            .buttonStyle(.pressable)
            .help(tr("Αναπαραγωγή"))
        }
        .padding(12)
        .frame(maxWidth: 560)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .padding(.horizontal, 28)
        .contextMenu { TrackActions(track: t) }
    }
}

struct EditProfileSheet: View {
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let profile: Profile
    @State private var bio = ""
    @State private var saving = false

    var body: some View {
        SheetChrome(title: tr("Επεξεργασία προφίλ"), width: 440, height: 360) {
            Text(tr("Βιογραφικό")).font(.headline).foregroundColor(.white)
            TextField(tr("Λίγα λόγια για σένα"), text: $bio, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
                .onChange(of: bio) { v in if v.count > 160 { bio = String(v.prefix(160)) } }
            Text("\(bio.count)/160").font(.caption).foregroundColor(Theme.muted)
            Toggle(tr("Κοινοποίηση της δραστηριότητάς μου"), isOn: Binding(get: { social.me.shareActivity }, set: { social.setShareActivity($0) }))
                .padding(.top, 6)
            Text(tr("Όταν είναι ανενεργό, οι φίλοι σου δεν βλέπουν τι ακούς.")).font(.caption).foregroundColor(Theme.muted)
            Spacer(minLength: 0)
        } buttons: {
            Button(tr("Άκυρο")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(tr("Αποθήκευση")) {
                saving = true
                Task {
                    await social.setBio(bio)
                    saving = false
                    dismiss()
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(saving)
        }
        .onAppear { bio = profile.bio }
    }
}

/* ---------------- collaborative playlists ---------------- */

/// Who can edit a playlist: add friends as editors or admins, change roles, remove, leave.
struct CollaboratorsSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let playlist: Playlist
    @State private var data: Collaborators?
    @State private var adding = false
    @State private var addAsAdmin = false

    private var isOwner: Bool { store.isOwn(playlist.id) || data?.myRole == "owner" }
    /// Owner, or a playlist admin (they manage editors).
    private var canManage: Bool { isOwner || data?.myRole == "admin" }

    var body: some View {
        SheetChrome(title: tr("Συνεργάτες"), width: 440, height: 520) {
            if let d = data {
                List {
                    if let o = d.owner {
                        Section(tr("Ιδιοκτήτης")) { UserRow(user: o) }
                    }
                    Section(tr("Συνεργάτες")) {
                        if d.collaborators.isEmpty {
                            Text(tr("Πρόσθεσε φίλους για να προσθέτουν και να αφαιρούν τραγούδια μαζί σου.")).font(.callout).foregroundColor(Theme.muted)
                        }
                        ForEach(d.collaborators) { u in
                            HStack {
                                UserRow(user: u, subtitle: u.role == "admin" ? tr("Διαχειριστής") : tr("Μπορεί να επεξεργαστεί"))
                                if canManage {
                                    Menu { memberMenu(u) } label: { Image(systemName: "ellipsis").foregroundColor(Theme.muted) }
                                        .menuStyle(.borderlessButton)
                                        .menuIndicator(.hidden)
                                        .fixedSize()
                                }
                            }
                            .contextMenu { if canManage { memberMenu(u) } }
                        }
                        if canManage {
                            Button { addAsAdmin = false; adding = true } label: { Label(tr("Προσθήκη συνεργάτη"), systemImage: "person.badge.plus") }
                                .buttonStyle(.plain).foregroundColor(Theme.accent2)
                            if isOwner {
                                Button { addAsAdmin = true; adding = true } label: { Label(tr("Προσθήκη διαχειριστή"), systemImage: "star") }
                                    .buttonStyle(.plain).foregroundColor(Theme.accent2)
                            }
                        }
                    }
                    if !store.isOwn(playlist.id) && (d.myRole == "editor" || d.myRole == "admin") {
                        Section {
                            Button(role: .destructive) {
                                Task { if await social.removeCollaborator(playlist.id, "me") { dismiss() } }
                            } label: { Label(tr("Αποχώρηση από το playlist"), systemImage: "rectangle.portrait.and.arrow.right") }
                            .buttonStyle(.plain)
                            .foregroundColor(.red)
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } buttons: {
            Button(tr("Τέλος")) { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .task { await load() }
        .sheet(isPresented: $adding) {
            UserPickerSheet(title: addAsAdmin ? tr("Προσθήκη διαχειριστή") : tr("Προσθήκη συνεργάτη"), multiple: true,
                            exclude: Set((data?.collaborators ?? []).map { $0.id } + [data?.owner?.id ?? ""])) { users in
                Task {
                    for u in users { _ = await social.setCollaborator(playlist.id, u.id, admin: addAsAdmin) }
                    await load()
                }
            }
        }
    }

    @ViewBuilder
    private func memberMenu(_ u: UserCard) -> some View {
        if isOwner {
            Button {
                Task { if await social.setCollaborator(playlist.id, u.id, admin: u.role != "admin") { await load() } }
            } label: {
                u.role == "admin" ? Label(tr("Κάνε συντάκτη"), systemImage: "pencil") : Label(tr("Κάνε διαχειριστή"), systemImage: "star")
            }
        }
        Button(role: .destructive) {
            Task { if await social.removeCollaborator(playlist.id, u.id) { await load() } }
        } label: { Label(tr("Αφαίρεση"), systemImage: "person.fill.xmark") }
    }

    private func load() async {
        data = await social.collaborators(playlist.id)
    }
}

/// Drag the songs into a new order, then save.
struct PlaylistOrderSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let playlist: Playlist
    @State private var ids: [String] = []

    var body: some View {
        SheetChrome(title: tr("Αλλαγή σειράς"), width: 460, height: 600) {
            Text(tr("Σύρε τα τραγούδια στη θέση που θέλεις.")).font(.callout).foregroundColor(Theme.muted)
            List {
                ForEach(ids, id: \.self) { id in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal").foregroundColor(Theme.muted)
                        if let t = store.library.byId[id] {
                            Cover(path: t.coverUrl, seed: t.albumKey, size: 34, corner: 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).foregroundColor(.white).lineLimit(1)
                                Text(t.artist).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                            }
                        } else {
                            Text(tr("Μη διαθέσιμο τραγούδι")).foregroundColor(Theme.muted)
                        }
                    }
                }
                .onMove { ids.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        } buttons: {
            Button(tr("Άκυρο")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(tr("Αποθήκευση")) {
                let order = ids
                dismiss()
                if order != playlist.trackIds { Task { await social.playlistOrder(playlist.id, order) } }
            }
            .keyboardShortcut(.defaultAction)
        }
        .onAppear { ids = playlist.trackIds }
    }
}
