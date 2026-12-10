import SwiftUI
import UniformTypeIdentifiers

/// Muse → Settings… (⌘,): a standard Mac preferences window with tabs.
struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Group {
            if store.phase == .signedIn {
                TabView {
                    GeneralSettings().tabItem { Label(tr("Γενικά"), systemImage: "gearshape") }
                    SoundSettings().tabItem { Label(tr("Ήχος"), systemImage: "speaker.wave.2") }
                    DownloadSettings().tabItem { Label(tr("Λήψεις"), systemImage: "arrow.down.circle") }
                    AccountSettings().tabItem { Label(tr("Λογαριασμός"), systemImage: "person.crop.circle") }
                }
            } else {
                Text(tr("Συνδέσου για να ακούσεις")).foregroundColor(Theme.muted).padding(40)
            }
        }
        .frame(width: 560)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject var store: Store
    @AppStorage("menuBarPlayer") private var menuBarPlayer = true
    @State private var checking = false

    var body: some View {
        Form {
            Section(tr("Εμφάνιση")) {
                HStack(spacing: 14) {
                    ForEach(Theme.presets, id: \.id) { p in
                        Button {
                            store.setTheme(ThemePref(preset: p.id, a1: p.a1, a2: p.a2, tint: store.theme.tint))
                        } label: {
                            ZStack {
                                Circle().fill(LinearGradient(colors: [Color(hex: p.a1), Color(hex: p.a2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 28, height: 28)
                                if store.theme.preset == p.id {
                                    Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundColor(.white)
                                }
                            }
                            .overlay(Circle().stroke(Color.white, lineWidth: store.theme.preset == p.id ? 2 : 0).padding(-3))
                        }
                        .buttonStyle(.pressable)
                        .help(tr(p.name))
                    }
                }
                .padding(.vertical, 4)
                Toggle(tr("Χρώμα και στο φόντο"), isOn: Binding(get: { store.theme.tint }, set: { v in
                    var t = store.theme
                    t.tint = v
                    store.setTheme(t)
                }))
                Picker(tr("Γλώσσα"), selection: Binding(get: { store.lang }, set: { store.setLanguage($0) })) {
                    ForEach(L10n.languages, id: \.code) { l in Text(l.name).tag(l.code) }
                }
                Toggle(tr("Mini player στη γραμμή μενού"), isOn: $menuBarPlayer)
            }
            Section(tr("Ενημερώσεις")) {
                LabeledContent(tr("Έκδοση"), value: store.appVersion)
                if let u = store.update {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(tr("Νέα έκδοση \(u.version)"), systemImage: "arrow.down.app.fill").foregroundColor(Theme.accent2)
                        if let n = u.notes, !n.isEmpty { Text(n).font(.callout).foregroundColor(Theme.muted) }
                    }
                    Button(tr("Λήψη του .dmg")) {
                        if let url = URL(string: API.shared.urlString(u.url)) { NSWorkspace.shared.open(url) }
                    }
                }
                Button(checking ? tr("Έλεγχος…") : tr("Έλεγχος για ενημερώσεις")) {
                    checking = true
                    Task {
                        await store.checkUpdate()
                        checking = false
                        if store.update == nil { store.showToast(tr("Έχεις την τελευταία έκδοση")) }
                    }
                }
                .disabled(checking)
            }
        }
        .formStyle(.grouped)
        .frame(height: 440)
    }
}

private struct SoundSettings: View {
    @EnvironmentObject var player: Player
    @State private var devices: [AudioDevice] = []

    var body: some View {
        Form {
            Section("Equalizer") {
                EqualizerView(compact: true)
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Crossfade")
                        Spacer()
                        Text(player.crossfade == 0 ? tr("Ανενεργό") : "\(Int(player.crossfade)) s").foregroundColor(Theme.muted).monospacedDigit()
                    }
                    Slider(value: Binding(get: { player.crossfade }, set: { player.setCrossfade($0) }), in: 0...12, step: 1)
                    Text(tr("Τα τραγούδια μπλέκονται ομαλά σαν DJ: το ένα σβήνει σιγά σιγά ενώ ξεκινάει το επόμενο. Όταν αλλάζεις τραγούδι μόνος σου, γίνεται μια γρήγορη μετάβαση."))
                        .font(.caption).foregroundColor(Theme.muted)
                }
                Picker(tr("Έξοδος ήχου"), selection: Binding(get: { player.outputDevice ?? "" }, set: { player.setOutputDevice($0.isEmpty ? nil : $0) })) {
                    Text(tr("Προεπιλογή συστήματος")).tag("")
                    ForEach(devices) { d in Text(d.name).tag(d.uid) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
        .onAppear { devices = AudioDevices.outputs() }
    }
}

private struct DownloadSettings: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var router: Router
    @ObservedObject var dl = Downloads.shared
    @State private var confirmClear = false
    @State private var cacheCleared = false

    var body: some View {
        Form {
            Section(tr("Λήψεις & offline")) {
                LabeledContent(tr("Λήψεις"), value: tr("\(dl.count) τραγούδια · \(fmtBytes(dl.bytes))"))
                if let p = dl.progressText {
                    Text(p).foregroundColor(Theme.accent2)
                }
                Toggle(isOn: Binding(get: { store.offlineForced }, set: { store.setOfflineForced($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Offline mode")
                        Text(tr("Παίζουν μόνο τα κατεβασμένα τραγούδια, χωρίς καμία σύνδεση, μέχρι να το κλείσεις (και μετά από επανεκκίνηση).")).font(.caption).foregroundColor(Theme.muted)
                    }
                }
                Toggle(isOn: Binding(get: { store.dataSaver }, set: { store.setDataSaver($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Εξοικονόμηση δεδομένων"))
                        Text(tr("Τα τραγούδια που δεν έχεις κατεβάσει παίζουν σε 128 kbps αντί για την αρχική ποιότητα: περίπου 1 MB ανά λεπτό. Τα κατεβασμένα παίζουν πάντα από τη συσκευή.")).font(.caption).foregroundColor(Theme.muted)
                    }
                }
                Toggle(isOn: Binding(get: { store.radio }, set: { store.setRadio($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Ραδιόφωνο"))
                        Text(tr("Ανοιχτό από προεπιλογή: η μουσική δεν σταματάει ποτέ. Όταν τελειώνει η ουρά μπαίνουν παρόμοια τραγούδια με smart επιλογή. Κλείσ' το για να σταματάει στο τέλος. Η επιλογή συγχρονίζεται σε όλες τις συσκευές σου.")).font(.caption).foregroundColor(Theme.muted)
                    }
                }
                HStack {
                    Button(tr("Εμφάνιση στο Finder")) {
                        NSWorkspace.shared.open(Keychain.dir.appendingPathComponent("Downloads", isDirectory: true))
                    }
                    Spacer()
                    if dl.count > 0 || dl.busy {
                        Button(tr("Διαγραφή όλων"), role: .destructive) { confirmClear = true }
                    }
                }
            }
            Section(tr("Βιβλιοθήκη")) {
                LabeledContent(tr("Τραγούδια"), value: "\(store.library.tracks.count)")
                LabeledContent(tr("Καλλιτέχνες"), value: "\(store.library.artists.count)")
                LabeledContent("Albums", value: "\(store.library.albums.count)")
                HStack {
                    Button(tr("Επαναφόρτωση βιβλιοθήκης")) { Task { await store.loadLibrary() } }
                    Spacer()
                    Button(cacheCleared ? tr("Έγινε") : tr("Καθαρισμός προσωρινής μνήμης εικόνων")) {
                        API.shared.session.configuration.urlCache?.removeAllCachedResponses()
                        cacheCleared = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 460)
        .confirmationDialog(tr("Διαγραφή όλων των λήψεων;"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(tr("Διαγραφή"), role: .destructive) { dl.removeAll() }
        }
    }
}

private struct AccountSettings: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @State private var name = ""
    @State private var editingName = false
    @State private var confirmLogout = false
    @State private var pickPhoto = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Button { pickPhoto = true } label: {
                        Cover(path: store.avatarUrl, seed: store.user?.id ?? "u", size: 52, circle: true)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Αλλαγή φωτογραφίας"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.user?.name ?? "").font(.headline)
                        Text(store.user?.email ?? "").font(.callout).foregroundColor(Theme.muted)
                    }
                    Spacer()
                    Button(tr("Επεξεργασία")) {
                        name = store.user?.name ?? ""
                        editingName = true
                    }
                }
                Button(tr("Αλλαγή φωτογραφίας")) { pickPhoto = true }
                if store.avatarUrl != nil {
                    Button(tr("Αφαίρεση φωτογραφίας"), role: .destructive) { store.removeAvatar() }
                }
                Button(tr("Αποσύνδεση"), role: .destructive) { confirmLogout = true }
            } header: {
                Text(tr("Λογαριασμός"))
            } footer: {
                Text(tr("Φωτογραφία προφίλ"))
            }
            .fileImporter(isPresented: $pickPhoto, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else {
                        store.showToast(tr("Δεν ήταν δυνατό το άνοιγμα της φωτογραφίας"))
                        return
                    }
                    store.uploadAvatar(data)
                case .failure:
                    store.showToast(tr("Δεν ήταν δυνατό το άνοιγμα της φωτογραφίας"))
                }
            }
            Section(tr("Φίλοι")) {
                Toggle(tr("Κοινοποίηση της δραστηριότητάς μου"), isOn: Binding(get: { social.me.shareActivity }, set: { social.setShareActivity($0) }))
                Text(tr("Όταν είναι ανενεργό, οι φίλοι σου δεν βλέπουν τι ακούς.")).font(.caption).foregroundColor(Theme.muted)
            }
            // Discord status: works with the Discord app open (Discord's own RPC); linking the
            // account adds the status on the profile even with the app closed (same as PC/iPhone).
            Section {
                Toggle(tr("Δείξε στο Discord τι ακούω"), isOn: Binding(get: { store.discordStatusOn }, set: { store.setDiscordStatus($0) }))
                switch store.discordLinked {
                case nil:
                    Text(tr("Έλεγχος…")).foregroundColor(Theme.muted)
                case .some(let name) where !name.isEmpty:
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").foregroundColor(Theme.accent)
                        Text(name == "-" ? tr("Συνδεδεμένος. Το status σου φαίνεται και με κλειστό το Discord, σε όλες τις συσκευές.") : tr("Συνδεδεμένος ως \(name). Το status σου φαίνεται και με κλειστό το Discord, σε όλες τις συσκευές."))
                    }
                    .font(.callout)
                    Button(tr("Αποσύνδεση"), role: .destructive) { store.unlinkDiscord() }
                default:
                    if store.discordLinking {
                        Text(tr("Ολοκλήρωσε τη σύνδεση στον browser που άνοιξε…")).foregroundColor(Theme.muted)
                    } else {
                        Button {
                            store.linkDiscord { NSWorkspace.shared.open($0) }
                        } label: {
                            Label(tr("Σύνδεση λογαριασμού Discord"), systemImage: "link")
                        }
                    }
                }
            } header: {
                Text("Discord")
            } footer: {
                Text(tr("Σύνδεσε τον λογαριασμό σου στο Discord για να φαίνεται τι ακούς και με κλειστό το Discord, από υπολογιστή και κινητό. Χωρίς σύνδεση, το status εμφανίζεται όσο τρέχει το Discord."))
            }
            .task { await store.refreshDiscordLink() }
            Section {
                switch store.prentzasLinked {
                case nil:
                    Text(tr("Έλεγχος…")).foregroundColor(Theme.muted)
                case .some(true):
                    Text(tr("Συνδεδεμένο. Μπορείς να συνδέεσαι στο Muse με Prentzas ID."))
                        .font(.callout)
                    Button(tr("Αποσύνδεση"), role: .destructive) { store.unlinkPrentzas() }
                default:
                    if store.prentzasLinking {
                        Text(tr("Ολοκλήρωσε τη σύνδεση στον browser που άνοιξε…")).foregroundColor(Theme.muted)
                    } else {
                        Button {
                            store.linkPrentzas { NSWorkspace.shared.open($0) }
                        } label: {
                            Label(tr("Σύνδεση Prentzas ID"), systemImage: "link")
                        }
                    }
                }
            } header: {
                Text("Prentzas ID")
            } footer: {
                Text(tr("Σύνδεσε το Prentzas ID σου ως επιπλέον τρόπο σύνδεσης σε αυτόν τον λογαριασμό."))
            }
            .task { await store.refreshPrentzasLink() }
            Section(tr("Νομικά & υποστήριξη")) {
                Link(tr("Όροι χρήσης"), destination: URL(string: "https://usemuse.space/terms")!)
                Link(tr("Απόρρητο"), destination: URL(string: "https://usemuse.space/privacy")!)
                Link(tr("Πνευματικά δικαιώματα"), destination: URL(string: "https://usemuse.space/copyright")!)
                Link(tr("Επικοινωνία & υποστήριξη"), destination: URL(string: "https://usemuse.space/contact")!)
                Link(tr("Διαγραφή λογαριασμού"), destination: URL(string: "https://usemuse.space/delete-account")!)
                    .foregroundColor(.red)
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
        .alert(tr("Το όνομά σου"), isPresented: $editingName) {
            TextField(tr("Όνομα"), text: $name)
            Button(tr("Αποθήκευση")) { store.rename(name) }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .confirmationDialog(tr("Αποσύνδεση από το Muse;"), isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(tr("Αποσύνδεση"), role: .destructive) { store.logout() }
        }
    }
}

/* ---------------- equalizer ---------------- */

/// On/off, presets and 10 band sliders. Used in a popover (player bar) and in Settings → Sound.
struct EqualizerView: View {
    @ObservedObject private var eq = Equalizer.shared
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle(isOn: Binding(get: { eq.enabled }, set: { eq.setEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Equalizer").font(.headline)
                    Text(tr("Ισχύει για όλα τα τραγούδια, και τα κατεβασμένα.")).font(.caption).foregroundColor(Theme.muted)
                }
            }
            .toggleStyle(.switch)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Equalizer.presets) { p in
                        Button {
                            eq.apply(p)
                            if !eq.enabled { eq.setEnabled(true) }
                        } label: {
                            Text(p.name)
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(eq.preset == p.id ? Theme.accent2 : Color.white.opacity(0.1)))
                                .foregroundColor(eq.preset == p.id ? .black : .white)
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(Equalizer.frequencies.enumerated()), id: \.offset) { i, f in
                    BandSlider(
                        value: eq.gains[i],
                        label: f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))",
                        active: eq.enabled,
                        height: compact ? 150 : 180,
                        set: { eq.setGain(i, $0) }
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))

            HStack {
                Text(tr("Προφίλ: \(eq.presetName)")).font(.caption).foregroundColor(Theme.muted)
                Spacer()
                Button(tr("Επαναφορά")) { eq.reset() }
            }
        }
        .padding(compact ? 0 : 20)
    }
}

/// One vertical band: -12…+12 dB. Drag, or scroll over it; double-click resets to 0.
private struct BandSlider: View {
    let value: Float
    let label: String
    let active: Bool
    var height: CGFloat = 180
    let set: (Float) -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 8) {
            Text(value == 0 ? "0" : String(format: "%+.0f", value))
                .font(.caption2.monospacedDigit())
                .foregroundColor(hover ? .white : Theme.muted)
            GeometryReader { g in
                let h = g.size.height
                let frac = CGFloat((value + Equalizer.maxGain) / (2 * Equalizer.maxGain))
                let y = h * (1 - frac)
                ZStack(alignment: .top) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(width: 4)
                    Rectangle().fill(Color.white.opacity(0.25)).frame(width: 14, height: 1).offset(y: h / 2)
                    Capsule()
                        .fill(active ? Theme.accent2 : Color.white.opacity(0.4))
                        .frame(width: 4, height: abs(y - h / 2))
                        .offset(y: min(y, h / 2))
                    Circle()
                        .fill(Color.white)
                        .frame(width: hover ? 16 : 13, height: hover ? 16 : 13)
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .offset(y: y - (hover ? 8 : 6.5))
                }
                .frame(width: g.size.width, height: h)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let f = 1 - max(0, min(1, v.location.y / h))
                    set((Float(f) * 2 * Equalizer.maxGain - Equalizer.maxGain).rounded())
                })
                .onTapGesture(count: 2) { set(0) }
                .onHover { hover = $0 }
            }
            .frame(height: height)
            Text(label).font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.8))
        }
    }
}
