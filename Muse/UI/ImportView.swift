import SwiftUI
import UniformTypeIdentifiers

/* ---------- POST /import/preview (same endpoint and matching as the iPhone / PC / Android apps) ---------- */

struct ImportPreview: Decodable {
    var source: String = ""
    var name: String = ""
    var truncated: Bool = false
    var items: [ImportItem] = []

    enum CodingKeys: String, CodingKey { case source, name, truncated, items }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        source = (try? c.decode(String.self, forKey: .source)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        truncated = (try? c.decode(Bool.self, forKey: .truncated)) ?? false
        items = (try? c.decode([ImportItem].self, forKey: .items)) ?? []
    }
}

struct ImportItem: Decodable {
    var title: String = ""
    var artist: String = ""
    var durationMs: Int?
    var match: ImportMatch?

    enum CodingKeys: String, CodingKey { case title, artist, durationMs, match }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        durationMs = try? c.decode(Int.self, forKey: .durationMs)
        match = try? c.decode(ImportMatch.self, forKey: .match)
    }
}

struct ImportMatch: Decodable {
    var id: String
    var title: String = ""
    var artist: String = ""
    var album: String = ""

    enum CodingKeys: String, CodingKey { case id, title, artist, album }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        album = (try? c.decode(String.self, forKey: .album)) ?? ""
    }
}

extension API {
    /// A Spotify link (url) or a pasted list / CSV (text), matched against the library.
    func importPreview(url: String?, text: String?) async throws -> ImportPreview {
        var body: [String: Any] = [:]
        if let url { body["url"] = url }
        if let text { body["text"] = text }
        return try await send("POST", "/import/preview", body)
    }
}

/* ---------- state (kept while you look around the app) ---------- */

@MainActor
final class ImportModel: ObservableObject {
    static let shared = ImportModel()
    @Published var textMode = false
    @Published var url = ""
    @Published var text = ""
    @Published var label: String?
    @Published var busy = false
    @Published var res: ImportPreview?
    @Published var name = ""
    @Published var skip = Set<Int>()
    @Published var filter = 0 // 0 all, 1 found, 2 missing

    func reset() { url = ""; text = ""; label = nil; res = nil; name = ""; skip = []; filter = 0 }

    var found: Int { res?.items.filter { $0.match != nil }.count ?? 0 }

    func chosenIds() -> [String] {
        guard let r = res else { return [] }
        var out: [String] = []
        for (k, i) in r.items.enumerated() {
            if let m = i.match, !skip.contains(k), !out.contains(m.id) { out.append(m.id) }
        }
        return out
    }

    func run(_ store: Store) async {
        guard !busy else { return }
        if store.offline { store.showToast(tr("Δεν γίνεται σε offline mode. Θα είναι διαθέσιμο μόλις συνδεθείς ξανά.")); return }
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !textMode && u.isEmpty { store.showToast(tr("Βάλε ένα link από το Spotify")); return }
        if textMode && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { store.showToast(tr("Άνοιξε ένα αρχείο ή επικόλλησε μια λίστα")); return }
        busy = true
        defer { busy = false }
        do {
            let r = textMode ? try await API.shared.importPreview(url: nil, text: text) : try await API.shared.importPreview(url: u, text: nil)
            res = r
            skip = []
            filter = 0
            let fileName = label.flatMap { $0.isEmpty ? nil : ($0 as NSString).deletingPathExtension }
            name = String((r.name.isEmpty ? (fileName ?? tr("Εισαγωγή playlist")) : r.name).prefix(100))
        } catch {
            store.showToast(tr(error.localizedDescription))
        }
    }
}

/* ---------- screen ---------- */

struct ImportView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var router: Router
    @ObservedObject private var m = ImportModel.shared
    @State private var picking = false

    var body: some View {
        let res = m.res
        let total = res?.items.count ?? 0
        let found = m.found
        let chosen = m.chosenIds().count
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("Φέρε μια playlist από το Spotify ή από άλλη εφαρμογή. Το Muse βρίσκει τα ίδια τραγούδια στη βιβλιοθήκη του και φτιάχνει μια δική σου playlist."))
                    .font(.subheadline).foregroundColor(Theme.muted).padding(.bottom, 16)
                modePicker.padding(.bottom, 14)
                sourceBox
                if let res {
                    header(res, total: total, found: found, chosen: chosen).padding(.top, 22)
                    filters(total: total, found: found).padding(.vertical, 12)
                    ForEach(Array(res.items.enumerated()), id: \.offset) { k, i in
                        if m.filter == 0 || (m.filter == 1) == (i.match != nil) {
                            row(k, i)
                            Divider().overlay(Color.white.opacity(0.06))
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, res == nil ? 24 : 90)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.bg)
        .navigationTitle(tr("Εισαγωγή playlist"))
        .overlay(alignment: .bottom) { if res != nil { footer(chosen: chosen) } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .tabSeparatedText], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let u = urls.first else { return }
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: u), data.count <= 1_000_000,
                  let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
                  !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                store.showToast(tr("Το αρχείο είναι άδειο ή πολύ μεγάλο"))
                return
            }
            m.text = s
            m.label = u.lastPathComponent
            m.textMode = true
            Task { await m.run(store) }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach([false, true], id: \.self) { mode in
                let on = m.textMode == mode
                Button { m.textMode = mode } label: {
                    Text(tr(mode ? "Αρχείο ή λίστα" : "Link από Spotify")).font(.subheadline.weight(.bold))
                        .foregroundColor(on ? Theme.text : Theme.muted)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(on ? Theme.card2 : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Theme.card, in: Capsule())
    }

    @ViewBuilder private var sourceBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !m.textMode {
                HStack(spacing: 8) {
                    Image(systemName: "link").foregroundColor(Theme.muted)
                    TextField("https://open.spotify.com/playlist/…", text: $m.url)
                        .textFieldStyle(.plain)
                        .onSubmit { Task { await m.run(store) } }
                    if m.url.isEmpty, NSPasteboard.general.string(forType: .string) != nil {
                        Button { if let s = NSPasteboard.general.string(forType: .string) { m.url = s.trimmingCharacters(in: .whitespacesAndNewlines) } } label: {
                            Image(systemName: "doc.on.clipboard")
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.muted)
                    }
                }
                .padding(12)
                .background(Theme.card2, in: RoundedRectangle(cornerRadius: 10))
                goButton
                hint(tr("Playlist, άλμπουμ ή τραγούδι. Στο Spotify: ... → Κοινοποίηση → Αντιγραφή συνδέσμου. Η playlist πρέπει να είναι δημόσια. Από ένα link το Spotify δίνει έως 100 τραγούδια· για μεγαλύτερες χρησιμοποίησε αρχείο."))
            } else {
                TextEditor(text: $m.text)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 130, maxHeight: 240)
                    .padding(8)
                    .background(Theme.card2, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topLeading) {
                        if m.text.isEmpty {
                            Text(tr("Ένα τραγούδι ανά γραμμή (Καλλιτέχνης - Τίτλος)")).font(.system(size: 13)).foregroundColor(Theme.muted).padding(16).allowsHitTesting(false)
                        }
                    }
                HStack(spacing: 8) {
                    pill("doc", tr("Αρχείο CSV / TXT")) { picking = true }
                    pill("doc.on.clipboard", tr("Επικόλληση")) {
                        if let s = NSPasteboard.general.string(forType: .string), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { m.text = s; m.label = "" }
                    }
                }
                goButton
                hint(tr("Ένα τραγούδι ανά γραμμή (Καλλιτέχνης - Τίτλος) ή αρχείο CSV. Μεγάλες playlists από Spotify: exportify.net → Export. Από YouTube Music, Apple Music, Deezer κ.ά.: tunemymusic.com → εξαγωγή σε αρχείο."))
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private var goButton: some View {
        Button { Task { await m.run(store) } } label: {
            HStack(spacing: 10) {
                if m.busy { ProgressView().controlSize(.small).tint(.white) }
                Text(tr(m.busy ? "Ψάχνω…" : "Εισαγωγή")).font(.body.weight(.bold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.gradient, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(m.busy)
    }

    private func header(_ res: ImportPreview, total: Int, found: Int, chosen: Int) -> some View {
        let pct = total > 0 ? found * 100 / total : 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 14) {
                mosaic(res)
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr(res.source == "spotify" ? "ΑΠΟ SPOTIFY" : "ΑΠΟ ΛΙΣΤΑ")).font(.caption.weight(.bold)).foregroundColor(Theme.muted)
                    TextField(tr("Όνομα playlist"), text: $m.name)
                        .textFieldStyle(.plain)
                        .font(.title2.weight(.heavy))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.card2, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.card2)
                    Capsule().fill(Theme.gradient).frame(width: g.size.width * CGFloat(pct) / 100)
                }
            }
            .frame(height: 6)
            Text(found > 0 ? tr("Βρέθηκαν \(found) από \(total) τραγούδια (\(pct)%) · θα μπουν \(chosen)") : tr("Βρέθηκαν 0 από \(total) τραγούδια"))
                .font(.footnote).foregroundColor(Theme.muted)
            if res.truncated { warn(tr("Το Spotify δείχνει μόνο τα πρώτα 100 τραγούδια από ένα link. Αν η playlist έχει περισσότερα, κατέβασέ την με το Exportify (exportify.net) και άνοιξε το αρχείο στην καρτέλα «Αρχείο ή λίστα».")) }
            if found == 0 { warn(tr("Κανένα από αυτά τα τραγούδια δεν υπάρχει ακόμα στη βιβλιοθήκη του Muse.")) }
        }
    }

    private func filters(total: Int, found: Int) -> some View {
        HStack(spacing: 8) {
            chip(tr("Όλα \(total)"), 0)
            chip(tr("Βρέθηκαν \(found)"), 1)
            chip(tr("Λείπουν \(total - found)"), 2)
        }
    }

    private func chip(_ label: String, _ f: Int) -> some View {
        Button { m.filter = f } label: {
            Text(label).font(.subheadline.weight(.semibold))
                .foregroundColor(m.filter == f ? .black : Theme.text)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(m.filter == f ? Color.white : Theme.card2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func row(_ k: Int, _ i: ImportItem) -> some View {
        let t = i.match.flatMap { store.library.byId[$0.id] }
        let on = i.match != nil && !m.skip.contains(k)
        let dim = i.match == nil ? 0.55 : 1.0
        return Button {
            guard i.match != nil else { return }
            if m.skip.contains(k) { m.skip.remove(k) } else { m.skip.insert(k) }
        } label: {
            HStack(spacing: 12) {
                Group {
                    if i.match != nil {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(on ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.muted))
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 26)
                if let t {
                    Cover(path: t.coverUrl, seed: t.albumKey, size: 46, corner: 4)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.card2).frame(width: 46, height: 46)
                        .overlay(Text("♪").foregroundColor(Theme.muted))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.title).font(.subheadline.weight(.semibold)).foregroundColor(Theme.text.opacity(dim)).lineLimit(1)
                    Text(i.artist.isEmpty ? "—" : i.artist + (i.durationMs.map { " · \($0 / 60000):" + String(format: "%02d", ($0 / 1000) % 60) } ?? ""))
                        .font(.caption).foregroundColor(Theme.muted.opacity(dim)).lineLimit(1)
                    if let mt = i.match {
                        if mt.title.lowercased() != i.title.lowercased() {
                            Text("→ \(mt.title) · \(mt.artist)").font(.caption2).foregroundColor(Theme.accent2).lineLimit(1)
                        }
                    } else {
                        Text(tr("Δεν υπάρχει στη βιβλιοθήκη")).font(.caption2).foregroundColor(Theme.muted.opacity(0.6))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func footer(chosen: Int) -> some View {
        HStack(spacing: 8) {
            Button(tr("Από την αρχή")) { m.reset() }
                .buttonStyle(.plain)
                .font(.body.weight(.bold)).foregroundColor(Theme.text).padding(.horizontal, 12).padding(.vertical, 12)
            Button {
                let ids = m.chosenIds()
                guard !ids.isEmpty else { return }
                let id = store.createPlaylist(m.name.isEmpty ? tr("Εισαγωγή playlist") : m.name, ids: ids)
                m.reset()
                router.go(.playlist(id))
            } label: {
                Text(tr("Δημιουργία playlist (\(chosen))")).font(.body.weight(.bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Theme.gradient, in: Capsule())
                    .opacity(chosen > 0 ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .disabled(chosen == 0)
        }
        .padding(.horizontal, 28).padding(.vertical, 12)
        .frame(maxWidth: 980, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [Theme.bg.opacity(0), Theme.bg, Theme.bg], startPoint: .top, endPoint: .bottom))
    }

    private func mosaic(_ res: ImportPreview) -> some View {
        var seen = Set<String>()
        var ts: [Track] = []
        for i in res.items {
            guard let mt = i.match, let t = store.library.byId[mt.id], let c = t.coverUrl, !seen.contains(c) else { continue }
            seen.insert(c)
            ts.append(t)
            if ts.count == 4 { break }
        }
        return ZStack {
            Theme.gradient
            if ts.count >= 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { Cover(path: ts[0].coverUrl, seed: ts[0].albumKey, size: 50, corner: 0); Cover(path: ts[1].coverUrl, seed: ts[1].albumKey, size: 50, corner: 0) }
                    HStack(spacing: 0) { Cover(path: ts[2].coverUrl, seed: ts[2].albumKey, size: 50, corner: 0); Cover(path: ts[3].coverUrl, seed: ts[3].albumKey, size: 50, corner: 0) }
                }
            } else if let t = ts.first {
                Cover(path: t.coverUrl, seed: t.albumKey, size: 100, corner: 0)
            } else {
                Image(systemName: "square.and.arrow.down").font(.system(size: 38, weight: .semibold)).foregroundColor(.white)
            }
        }
        .frame(width: 100, height: 100)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func pill(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(.footnote.weight(.bold)).foregroundColor(Theme.text)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Theme.card2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func hint(_ s: String) -> some View {
        Text(s).font(.caption).foregroundColor(Theme.muted.opacity(0.85))
    }

    private func warn(_ s: String) -> some View {
        Text(s).font(.footnote).foregroundColor(Color(red: 1, green: 0.77, blue: 0.71))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(red: 0.95, green: 0.45, blue: 0.36).opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }
}
