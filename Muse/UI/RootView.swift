import SwiftUI

/* ---------------- navigation ---------------- */

/// A place in the sidebar.
enum SidebarItem: Hashable {
    case home, search, songs, albums, artists, liked, downloads
    case friends, messages
    case playlist(String)
}

/// A page pushed on top of a sidebar place (back with ⌘[).
enum Route: Hashable {
    case album(String)
    case artist(String)
    case playlist(String)
    case liked
    case mixSmart
    case mixDiscover
    case genre(String, String)
    case downloads
    case profile(String)
    case chat(String)
    case groupInfo(String)
    /// (user, followers?) followers / following list.
    case people(String, Bool)
    case invites
    /// Spotify / CSV / pasted-list import (POST /import/preview → create playlist).
    case importPlaylist
}

enum SidePanel: Hashable { case lyrics, queue, friends }

@MainActor
final class Router: ObservableObject {
    @Published var selection: SidebarItem? = .home {
        didSet { if oldValue != selection { path = [] } }
    }
    @Published var path: [Route] = []
    /// Text in the toolbar search field; non-empty shows the results.
    @Published var query = ""
    @Published var panel: SidePanel?
    /// Songs waiting for "Add to playlist".
    @Published var addToPlaylist: [String]?
    @Published var creatingPlaylist = false

    func go(_ r: Route) { path.append(r) }

    func open(_ s: SidebarItem) {
        query = ""
        if selection == s { path = [] } else { selection = s }
    }

    func back() { if !path.isEmpty { path.removeLast() } }

    func toggle(_ p: SidePanel) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { panel = panel == p ? nil : p }
    }
}

/* ---------------- root ---------------- */

struct RootView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch store.phase {
            case .starting:
                Image("Logo").resizable().scaledToFit().frame(width: 110)
            case .signedOut:
                AuthView()
            case .signedIn:
                // rebuild chrome when language or theme changes (tr() is not reactive by itself)
                MainView().id("\(store.lang)|\(store.theme.preset)|\(store.theme.a1)|\(store.theme.a2)|\(store.theme.tint)")
            }
        }
        .overlay(alignment: .top) {
            if let t = store.toast {
                Text(t)
                    .font(.callout.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .museGlass(tint: Theme.accent.opacity(0.25))
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(t)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.toast)
    }
}

struct MainView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    @State private var newName = ""

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            HStack(spacing: 0) {
                NavigationStack(path: $router.path) {
                    root
                        .navigationDestination(for: Route.self) { RouteView(route: $0) }
                }
                if let p = router.panel {
                    Divider()
                    SidePanelView(panel: p)
                        .frame(width: 340)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .background(Theme.bg)
        }
        .searchable(text: $router.query, placement: .toolbar, prompt: tr("Τι θέλεις να ακούσεις;"))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if player.index != nil { PlayerBar() }
        }
        .overlay {
            if player.showNowPlaying && player.current != nil {
                NowPlayingView()
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    .zIndex(2)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.88), value: player.showNowPlaying)
        .overlay(alignment: .top) {
            if store.offline {
                Label(tr("Είσαι offline"), systemImage: "wifi.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .museGlass(tint: Color.orange.opacity(0.6))
                    .padding(.top, 6)
            }
        }
        .sheet(item: Binding(get: { router.addToPlaylist.map { IdList(ids: $0) } }, set: { router.addToPlaylist = $0?.ids })) { l in
            AddToPlaylistSheet(ids: l.ids)
        }
        .background {
            Color.clear.sheet(item: $social.sendItem) { item in SendToSheet(item: item) }
        }
        .background {
            Color.clear.sheet(isPresented: $social.showJam) { JamSheet() }
        }
        .alert(tr("Νέο playlist"), isPresented: $router.creatingPlaylist) {
            TextField(tr("Όνομα playlist"), text: $newName)
            Button(tr("Δημιουργία")) {
                let id = store.createPlaylist(newName)
                newName = ""
                router.open(.playlist(id))
            }
            Button(tr("Άκυρο"), role: .cancel) { newName = "" }
        }
        .onChange(of: router.query) { q in
            if !q.isEmpty && !router.path.isEmpty { router.path = [] }
        }
        .onExitCommand { if player.showNowPlaying { player.showNowPlaying = false } }
    }

    @ViewBuilder
    private var root: some View {
        if !router.query.trimmingCharacters(in: .whitespaces).isEmpty {
            SearchResultsView(query: router.query)
        } else {
            switch router.selection ?? .home {
            case .home: HomeView()
            case .search: BrowseView()
            case .songs: SongsView()
            case .albums: AlbumsView()
            case .artists: ArtistsView()
            case .liked: LikedView()
            case .downloads: DownloadsView()
            case .friends: FriendsPage()
            case .messages: MessagesScreen()
            case .playlist(let id): PlaylistView(id: id)
            }
        }
    }
}

struct RouteView: View {
    let route: Route
    var body: some View {
        switch route {
        case .album(let k): AlbumView(key: k)
        case .artist(let k): ArtistView(key: k)
        case .playlist(let id): PlaylistView(id: id)
        case .liked: LikedView()
        case .mixSmart: MixSmartView()
        case .mixDiscover: MixDiscoverView()
        case .genre(let k, let name): GenreView(key: k, name: name)
        case .downloads: DownloadsView()
        case .profile(let id): ProfileView(userId: id)
        case .chat(let id): ChatView(chatId: id)
        case .groupInfo(let id): GroupInfoView(chatId: id)
        case .people(let id, let followers): PeopleListView(userId: id, followers: followers)
        case .invites: InvitesView()
        case .importPlaylist: ImportView()
        }
    }
}

struct IdList: Identifiable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}

/* ---------------- sidebar ---------------- */

struct Sidebar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var router: Router
    @EnvironmentObject var social: SocialStore
    @ObservedObject private var dl = Downloads.shared
    @State private var renaming: Playlist?
    @State private var newName = ""
    @State private var deleting: Playlist?
    /// Playlist details sheet: description + cover (+ name).
    @State private var editing: Playlist?

    var body: some View {
        List(selection: $router.selection) {
            Section("Muse") {
                Label(tr("Αρχική"), systemImage: "house").tag(SidebarItem.home)
                Label(tr("Αναζήτηση"), systemImage: "square.grid.2x2").tag(SidebarItem.search)
            }
            Section(tr("Βιβλιοθήκη")) {
                Label(tr("Τραγούδια"), systemImage: "music.note").tag(SidebarItem.songs)
                Label("Albums", systemImage: "square.stack").tag(SidebarItem.albums)
                Label(tr("Καλλιτέχνες"), systemImage: "music.mic").tag(SidebarItem.artists)
                Label(tr("Αγαπημένα τραγούδια"), systemImage: "heart").tag(SidebarItem.liked)
                Label {
                    HStack {
                        Text(tr("Λήψεις"))
                        Spacer()
                        if dl.busy { ProgressView().controlSize(.mini) }
                    }
                } icon: {
                    Image(systemName: "arrow.down.circle")
                }
                .tag(SidebarItem.downloads)
            }
            Section(tr("Φίλοι")) {
                Label(tr("Φίλοι"), systemImage: "person.2")
                    .badge(social.invitesCount)
                    .tag(SidebarItem.friends)
                Label(tr("Μηνύματα"), systemImage: "bubble.left.and.bubble.right")
                    .badge(social.unread)
                    .tag(SidebarItem.messages)
            }
            Section("Playlists") {
                ForEach(store.playlists + store.saved) { p in
                    Label {
                        Text(playlistTitle(p)).lineLimit(1)
                    } icon: {
                        PlaylistArt(p: p, size: 18, corner: 3)
                    }
                    .tag(SidebarItem.playlist(p.id))
                    .contextMenu { playlistMenu(p) }
                }
                // other people's playlists I can edit
                ForEach(social.collab) { p in
                    Label {
                        HStack(spacing: 4) {
                            Text(p.name).lineLimit(1)
                            Image(systemName: "person.2.fill").font(.system(size: 8)).foregroundColor(Theme.muted)
                        }
                    } icon: {
                        PlaylistArt(p: p, size: 18, corner: 3)
                    }
                    .help(tr("Συνεργατικό · από \(p.ownerName)"))
                    .tag(SidebarItem.playlist(p.id))
                    .contextMenu {
                        PlaylistShareMenu(p: p)
                        Button(tr("Αποχώρηση από το playlist"), role: .destructive) {
                            Task {
                                if await social.removeCollaborator(p.id, "me"), router.selection == .playlist(p.id) { router.open(.home) }
                            }
                        }
                    }
                }
                Button { router.creatingPlaylist = true } label: {
                    Label(tr("Νέο playlist"), systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundColor(Theme.muted)
                Button { router.go(.importPlaylist) } label: {
                    Label(tr("Εισαγωγή playlist"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.plain)
                .foregroundColor(Theme.muted)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let u = store.update {
                    Button { NSWorkspace.shared.open(URL(string: API.shared.urlString(u.url))!) } label: {
                        Label(tr("Νέα έκδοση \(u.version)"), systemImage: "arrow.down.app.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.gradient))
                    }
                    .buttonStyle(.pressable)
                }
                AccountBar()
            }
            .padding(10)
        }
        .alert(tr("Μετονομασία"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(tr("Όνομα playlist"), text: $newName)
            Button(tr("Αποθήκευση")) { if let p = renaming { store.renamePlaylist(p.id, newName) } }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .sheet(item: $editing) { p in
            PlaylistEditSheet(p: p)
                .environmentObject(store)
        }
        .confirmationDialog(tr("Διαγραφή του «\(deleting?.name ?? "")»;"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(tr("Διαγραφή"), role: .destructive) {
                if let p = deleting {
                    if router.selection == .playlist(p.id) { router.open(.home) }
                    store.deletePlaylist(p.id)
                }
            }
        }
    }

    @ViewBuilder
    private func playlistMenu(_ p: Playlist) -> some View {
        PlaylistShareMenu(p: p)
        if store.isOwn(p.id) {
            Button(tr("Επεξεργασία playlist…")) { editing = p }
            Button(tr("Μετονομασία")) { newName = p.name; renaming = p }
            if p.desc.isEmpty {
                Button(tr("Προσθήκη περιγραφής")) { editing = p }
            } else {
                Button(tr("Επεξεργασία περιγραφής")) { editing = p }
            }
            Button(p.isPublic ? tr("Κάνε το ιδιωτικό") : tr("Κάνε το δημόσιο")) { store.setPublic(p.id, !p.isPublic) }
            Divider()
            Button(tr("Διαγραφή playlist"), role: .destructive) { deleting = p }
        } else {
            Button(tr("Αφαίρεση από τη βιβλιοθήκη σου")) { store.toggleSave(p) }
        }
    }
}

/* ---------------- playlist details: name, description, custom cover ---------------- */

struct PlaylistEditSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var desc: String
    @State private var pickPhoto = false
    private let id: String

    init(p: Playlist) {
        self.id = p.id
        _name = State(initialValue: p.name)
        _desc = State(initialValue: p.desc)
    }

    /// Always the latest copy (the cover upload updates it while the sheet is open).
    private var current: Playlist? { store.playlists.first(where: { $0.id == id }) ?? store.playlist(id) }

    private var isOwn: Bool { store.isOwn(id) }
    private var left: Int { max(0, 500 - desc.count) }
    private var changed: Bool { name.trimmingCharacters(in: .whitespaces) != (current?.name ?? "") || desc.trimmingCharacters(in: .whitespacesAndNewlines) != (current?.desc ?? "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(tr("Λεπτομέρειες playlist")).font(.system(size: 20, weight: .heavy)).foregroundColor(.white)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundColor(Theme.muted)
            }
            HStack(alignment: .top, spacing: 18) {
                ZStack(alignment: .bottomTrailing) {
                    if let p = current { PlaylistArt(p: p, size: 132, corner: 10) }
                    if isOwn {
                        Button { pickPhoto = true } label: {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(8)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                        }
                        .buttonStyle(.pressable)
                        .padding(8)
                        .help(tr("Αλλαγή φωτογραφίας"))
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    field(tr("Όνομα"), text: $name)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("Περιγραφή playlist")).font(.caption.weight(.semibold)).foregroundColor(Theme.muted)
                        TextEditor(text: $desc)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .frame(height: 92)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.25)))
                            .overlay(alignment: .topLeading) {
                                if desc.isEmpty {
                                    Text(tr("Γράψε λίγα λόγια για αυτό το playlist…")).foregroundColor(Theme.muted.opacity(0.7)).padding(.horizontal, 13).padding(.vertical, 15).allowsHitTesting(false)
                                }
                            }
                            .onChange(of: desc) { v in if v.count > 500 { desc = String(v.prefix(500)) } }
                        Text(tr("{} χαρακτήρες ακόμα").replacingOccurrences(of: "{}", with: String(left))).font(.caption2).foregroundColor(Theme.muted)
                    }
                }
            }
            if isOwn && current?.imageUrl != nil {
                Button(tr("Αφαίρεση φωτογραφίας"), role: .destructive) { store.removePlaylistCover(id) }
                    .buttonStyle(.plain)
                    .foregroundColor(Color(red: 1, green: 0.55, blue: 0.6))
            }
            HStack {
                Spacer()
                Button(tr("Άκυρο")) { dismiss() }
                Button(tr("Αποθήκευση")) {
                    if !name.trimmingCharacters(in: .whitespaces).isEmpty { store.renamePlaylist(id, name) }
                    store.setPlaylistDescription(id, desc)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isOwn || !changed)
            }
        }
        .padding(26)
        .frame(width: 440)
        .background(Theme.card)
        .fileImporter(isPresented: $pickPhoto, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) { store.uploadPlaylistCover(id, data) }
                else { store.showToast(tr("Δεν ήταν δυνατό το άνοιγμα της φωτογραφίας")) }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundColor(Theme.muted)
            TextField(title, text: text)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.25)))
                .onChange(of: text.wrappedValue) { v in if v.count > 100 { text.wrappedValue = String(v.prefix(100)) } }
        }
    }
}

/// "Share" submenu of a playlist: copy link, or AirDrop / Messages / Mail through the system.
struct PlaylistShareMenu: View {    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    let p: Playlist

    var body: some View {
        Menu {
            Button(tr("Αποστολή σε φίλο")) { social.sendItem = .playlist(p, cover: store.playlistCover(p)) }
            Divider()
            Button(tr("Αντιγραφή συνδέσμου")) {
                if store.isOwn(p.id) && !p.isPublic {
                    store.showToast(tr("Κάνε πρώτα το playlist δημόσιο για να το μοιραστείς."))
                    return
                }
                ShareLinks.copy(ShareLinks.playlist(p.id))
                store.showToast(tr("Ο σύνδεσμος αντιγράφηκε"))
            }
            ShareLink(item: ShareLinks.playlist(p.id)) { Text(tr("Κοινοποίηση…")) }
        } label: {
            Label(tr("Κοινοποίηση"), systemImage: "square.and.arrow.up")
        }
    }
}

/* ---------------- account + settings (bottom of the sidebar) ---------------- */

/// Your photo and name, with the gear that opens Settings (also Muse → Settings…, ⌘,).
struct AccountBar: View {
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 10) {
            Cover(path: store.avatarUrl, seed: store.user?.id ?? "u", size: 30, circle: true)
            VStack(alignment: .leading, spacing: 0) {
                Text(store.user?.name ?? "").font(.callout.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                Text(store.user?.email ?? "").font(.caption2).foregroundColor(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            SettingsButton {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15))
                    .foregroundColor(Theme.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .help(tr("Ρυθμίσεις") + " (⌘,)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

/// Opens the Settings window: SettingsLink on macOS 14+, the menu action on macOS 13.
struct SettingsButton<Label: View>: View {
    @ViewBuilder let label: () -> Label

    var body: some View {
        if #available(macOS 14, *) {
            SettingsLink(label: label).buttonStyle(.pressable)
        } else {
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                label()
            }
            .buttonStyle(.pressable)
        }
    }
}
