import AppKit
import SwiftUI

@main
struct MuseMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store: Store
    @StateObject private var player: Player
    @StateObject private var router = Router()
    @StateObject private var social = SocialStore()
    @AppStorage("menuBarPlayer") private var menuBarPlayer = true
    /// A shared link that arrived before the library was loaded.
    @State private var pendingLink: MuseLink?
    @State private var booted = false

    init() {
        L10n.lang = L10n.initial()
        let s = Store()
        let p = Player()
        _store = StateObject(wrappedValue: s)
        _player = StateObject(wrappedValue: p)
        AppDelegate.player = p
    }

    var body: some Scene {
        Window("Muse", id: "main") {
            RootView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(router)
                .environmentObject(social)
                .preferredColorScheme(.dark)
                .tint(Theme.accent2)
                .frame(minWidth: 940, minHeight: 600)
                .task {
                    player.attach(store)
                    social.attach(store: store, player: player)
                    await store.boot()
                    player.libraryReady()
                    booted = true
                    handlePending()
                }
                .onOpenURL { open($0) }
                .onReceive(store.$loadingLibrary) { busy in
                    // fires before the value changes: look again on the next turn
                    if !busy { Task { @MainActor in handlePending() } }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    // refreshAll also runs store.syncNow()
                    Task { if store.phase == .signedIn { await social.refreshAll() } else { await store.syncNow() } }
                }
        }
        .defaultSize(width: 1240, height: 800)
        .windowToolbarStyle(.unified)
        .commands { MuseCommands(store: store, player: player, router: router) }

        Settings {
            SettingsView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(router)
                .environmentObject(social)
                .preferredColorScheme(.dark)
                .tint(Theme.accent2)
        }

        MenuBarExtra(isInserted: $menuBarPlayer) {
            MenuBarPlayer()
                .environmentObject(store)
                .environmentObject(player)
                .preferredColorScheme(.dark)
        } label: {
            Image(systemName: player.isPlaying ? "music.note" : "music.note.list")
        }
        .menuBarExtraStyle(.window)
    }

    /// Shared links: muse://track|album|artist|playlist/<x> and https://usemuse.space/t|a|ar|p/<x>.
    /// Songs open their album and play from that song; albums and artists open their page.
    /// Links that arrive before the library is loaded wait for it.
    @MainActor private func open(_ url: URL) {
        guard let link = MuseLink(url) else { return }
        if case .playlist(let id) = link {
            router.open(.playlist(id))
            return
        }
        if case .jam(let id, let token) = link {
            Task {
                guard store.phase == .signedIn else { pendingLink = link; return }
                _ = await social.joinJam(id, inviteToken: token)
            }
            return
        }
        // before boot ends wait: the saved queue is restored then and would replace a song started now
        if !booted || !handle(link, last: libraryReady) { pendingLink = link }
    }

    /// The library has finished loading (from the server, or offline from the cache).
    @MainActor private var libraryReady: Bool { booted && store.phase == .signedIn && !store.loadingLibrary }

    @MainActor private func handlePending() {
        guard booted, let link = pendingLink else { return }
        if handle(link, last: libraryReady) { pendingLink = nil }
    }

    /// Opens the link. Returns false when it isn't in the library yet and the library is still loading
    /// (`last` false): the caller keeps it for later. With `last` true a missing item shows a toast.
    @MainActor private func handle(_ link: MuseLink, last: Bool) -> Bool {
        if case .jam(let id, let token) = link {
            guard store.phase == .signedIn else { return false }
            Task { _ = await social.joinJam(id, inviteToken: token) }
            return true
        }
        let lib = store.library
        switch link {
        case .playlist(let id):
            router.open(.playlist(id))
        case .track(let id):
            guard let t = lib.byId[id], let al = lib.albums[t.albumKey] else {
                if last { store.showToast(tr("Το τραγούδι δεν βρέθηκε")) }
                return last
            }
            show(.album(al.key))
            player.playTrack(t, in: al.tracks, context: al.title)
        case .album(let id):
            guard let t = lib.byId[id], lib.albums[t.albumKey] != nil else {
                if last { store.showToast(tr("Το album δεν βρέθηκε")) }
                return last
            }
            show(.album(t.albumKey))
        case .artist(let name):
            let key = artistKey(name)
            guard lib.artists[key] != nil else {
                if last { store.showToast(tr("Ο καλλιτέχνης δεν βρέθηκε")) }
                return last
            }
            show(.artist(key))
        case .jam:
            break
        }
        return true
    }

    /// Shows a page on top of the current sidebar place.
    @MainActor private func show(_ r: Route) {
        router.query = ""
        player.showNowPlaying = false
        if router.selection == nil { router.selection = .home }
        router.path = [r]
    }
}

/// A parsed shared link.
enum MuseLink {
    case track(String)
    case album(String)
    case artist(String)
    case playlist(String)
    case jam(id: String, token: String)

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        // Split the raw (still encoded) path so an encoded "/" inside an artist name stays in one piece.
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let raw = comps?.percentEncodedPath ?? url.path
        let parts = raw.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let kind: String
        let value: String
        if scheme == "muse" {
            guard let h = url.host?.lowercased(), let v = parts.first else { return nil }
            kind = h
            value = v
        } else if scheme == "https" || scheme == "http", url.host?.lowercased().hasSuffix("usemuse.space") == true, parts.count >= 2 {
            switch parts[0].lowercased() {
            case "t": kind = "track"
            case "a": kind = "album"
            case "ar": kind = "artist"
            case "p": kind = "playlist"
            case "j": kind = "jam"
            default: return nil
            }
            value = parts[1]
        } else {
            return nil
        }
        switch kind {
        case "track":
            guard MuseLink.validId(value) else { return nil }
            self = .track(value)
        case "album":
            guard MuseLink.validId(value) else { return nil }
            self = .album(value)
        case "playlist":
            guard MuseLink.validId(value) else { return nil }
            self = .playlist(value)
        case "artist":
            let name = value.trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty else { return nil }
            self = .artist(name)
        case "jam":
            guard MuseLink.validId(value) else { return nil }
            let token = (comps?.queryItems?.first(where: { $0.name == "t" })?.value ?? "")
                .trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty, token.count <= 128,
                  token.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
            self = .jam(id: value, token: token)
        default:
            return nil
        }
    }

    /// Ids are [A-Za-z0-9-]{1,64}.
    static func validId(_ s: String) -> Bool {
        guard (1...64).contains(s.count) else { return false }
        return s.unicodeScalars.allSatisfy { c in
            (c.value >= 48 && c.value <= 57) || (c.value >= 65 && c.value <= 90) || (c.value >= 97 && c.value <= 122) || c == "-"
        }
    }
}

/// Dock menu, the Space key, and keeping the music playing when the window is closed.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static weak var player: Player?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Space = play / pause, except while typing (search field, rename…)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 49,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  !(NSApp.keyWindow?.firstResponder is NSText) else { return event }
            MainActor.assumeIsolated { AppDelegate.player?.toggle() }
            return nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        // Quit while playing: finish the listen + clear Discord without blocking the main thread.
        // Do not call stop() here — that wipes queueState and would lose resume on next launch.
        MainActor.assumeIsolated {
            AppDelegate.player?.prepareForQuit()
            DiscordStatus.clear()
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        MainActor.assumeIsolated {
            guard let p = AppDelegate.player else { return }
            if let t = p.current {
                let now = NSMenuItem(title: "\(t.title) · \(t.artist)", action: nil, keyEquivalent: "")
                now.isEnabled = false
                menu.addItem(now)
                menu.addItem(.separator())
            }
            menu.addItem(item(p.isPlaying ? tr("Παύση") : tr("Αναπαραγωγή"), #selector(dockToggle)))
            menu.addItem(item(tr("Επόμενο"), #selector(dockNext)))
            menu.addItem(item(tr("Προηγούμενο"), #selector(dockPrevious)))
        }
        return menu
    }

    private func item(_ title: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func dockToggle() { MainActor.assumeIsolated { AppDelegate.player?.toggle() } }
    @objc private func dockNext() { MainActor.assumeIsolated { AppDelegate.player?.next() } }
    @objc private func dockPrevious() { MainActor.assumeIsolated { AppDelegate.player?.previous() } }
}

/* ---------------- menu bar commands ---------------- */

struct MuseCommands: Commands {
    @ObservedObject var store: Store
    @ObservedObject var player: Player
    @ObservedObject var router: Router

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(tr("Νέο playlist")) { router.creatingPlaylist = true }
                .keyboardShortcut("n")
                .disabled(store.phase != .signedIn)
        }
        CommandMenu(tr("Αναπαραγωγή")) {
            Button(player.isPlaying ? tr("Παύση") : tr("Αναπαραγωγή")) { player.toggle() }
                .disabled(player.current == nil)
            Button(tr("Επόμενο")) { player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(player.current == nil)
            Button(tr("Προηγούμενο")) { player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(player.current == nil)
            Divider()
            Button(tr("Αύξηση έντασης")) { player.setVolume(player.volume + 0.1) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button(tr("Μείωση έντασης")) { player.setVolume(player.volume - 0.1) }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Divider()
            Picker(tr("Τυχαία σειρά"), selection: Binding(get: { player.shuffle }, set: { player.setShuffle($0) })) {
                Text(tr("Ανενεργή")).tag(Player.Shuffle.off)
                Text(tr("Τυχαία σειρά")).tag(Player.Shuffle.on)
                Text("Smart Shuffle").tag(Player.Shuffle.smart)
            }
            Button(repeatTitle) { player.cycleRepeat() }
                .keyboardShortcut("r", modifiers: .command)
            Divider()
            Button(tr("Στίχοι")) { router.toggle(.lyrics) }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button(tr("Ουρά")) { router.toggle(.queue) }
                .keyboardShortcut("u", modifiers: [.command, .option])
            Button(tr("Δραστηριότητα φίλων")) { router.toggle(.friends) }
                .keyboardShortcut("y", modifiers: [.command, .option])
            Button(tr("Παίζει τώρα")) { player.showNowPlaying.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(player.current == nil)
        }
        CommandGroup(after: .sidebar) {
            Button(tr("Πίσω")) { router.back() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(router.path.isEmpty)
            Button(tr("Αρχική")) { router.open(.home) }
                .keyboardShortcut("1", modifiers: .command)
            Button(tr("Αναζήτηση")) { router.open(.search) }
                .keyboardShortcut("2", modifiers: .command)
            Button(tr("Αγαπημένα τραγούδια")) { router.open(.liked) }
                .keyboardShortcut("3", modifiers: .command)
            Divider()
        }
        CommandGroup(replacing: .help) {
            Link(tr("Επικοινωνία & υποστήριξη"), destination: URL(string: "https://usemuse.space/contact")!)
            Link("usemuse.space", destination: URL(string: "https://usemuse.space")!)
        }
    }

    private var repeatTitle: String {
        switch player.repeatMode {
        case .off: return tr("Επανάληψη: ανενεργή")
        case .all: return tr("Επανάληψη: όλα")
        case .one: return tr("Επανάληψη: ένα")
        }
    }
}
