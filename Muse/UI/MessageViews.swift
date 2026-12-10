import AppKit
import SwiftUI

/* ---------------- Messages page (sidebar → Messages): chats on the left, the open chat on the right ---------------- */

struct MessagesScreen: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @State private var selected: String?
    @State private var newMessage = false
    @State private var newGroup = false
    @State private var leaving: Chat?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(tr("Μηνύματα")).font(.title2.weight(.heavy)).foregroundColor(.white)
                    Spacer()
                    Menu {
                        Button { newMessage = true } label: { Label(tr("Νέο μήνυμα"), systemImage: "square.and.pencil") }
                        Button { newGroup = true } label: { Label(tr("Νέα ομάδα"), systemImage: "person.3") }
                    } label: {
                        Image(systemName: "square.and.pencil").font(.title3).foregroundColor(Theme.muted)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(tr("Νέο μήνυμα"))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                if !social.invites.isEmpty {
                    Button { router.go(.invites) } label: {
                        Label(tr("Προσκλήσεις (\(social.invites.groups.count + social.invites.jams.count))"), systemImage: "envelope.badge")
                            .font(.callout.weight(.semibold)).foregroundColor(Theme.accent2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.bottom, 6)
                    }
                    .buttonStyle(.plain)
                }
                List(selection: $selected) {
                    if social.chats.isEmpty {
                        if social.chatsLoaded {
                            SocialEmpty(icon: "bubble.left.and.bubble.right", title: tr("Δεν έχεις μηνύματα ακόμα"), text: tr("Στείλε ένα τραγούδι σε έναν φίλο: δεξί κλικ στο τραγούδι → Κοινοποίηση → Αποστολή σε φίλο."))
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }
                    ForEach(social.chats) { c in
                        ChatRow(chat: c)
                            .tag(c.id)
                            .contextMenu { chatMenu(c) }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            .frame(width: 300)
            .background(Theme.card.opacity(0.4))
            Divider()
            Group {
                if let id = selected {
                    ChatView(chatId: id).id(id)
                } else {
                    SocialEmpty(icon: "bubble.left.and.bubble.right", title: tr("Διάλεξε μια συνομιλία"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg)
        .navigationTitle(tr("Μηνύματα"))
        .task { await social.loadChats() }
        .sheet(isPresented: $newMessage) {
            UserPickerSheet(title: tr("Νέο μήνυμα"), multiple: false) { users in
                guard let u = users.first else { return }
                Task { if let c = await social.openDM(u.id) { selected = c.id } }
            }
        }
        .sheet(isPresented: $newGroup) { NewGroupSheet() }
        .confirmationDialog(tr("Αποχώρηση από την ομάδα;"), isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible) {
            Button(tr("Αποχώρηση"), role: .destructive) {
                if let c = leaving {
                    if selected == c.id { selected = nil }
                    Task { _ = await social.removeMember(c.id, "me") }
                }
            }
        }
    }

    @ViewBuilder
    private func chatMenu(_ c: Chat) -> some View {
        if c.unread > 0 {
            Button { social.markRead(c.id, c.lastMessage?.id) } label: { Label(tr("Σήμανση ως αναγνωσμένο"), systemImage: "envelope.open") }
        }
        Button { social.setMuted(c.id, !c.muted) } label: {
            c.muted ? Label(tr("Κατάργηση σίγασης"), systemImage: "bell") : Label(tr("Σίγαση"), systemImage: "bell.slash")
        }
        Divider()
        if let o = c.other {
            Button { router.go(.profile(o.id)) } label: { Label(tr("Προβολή προφίλ"), systemImage: "person.crop.circle") }
        } else {
            Button { router.go(.groupInfo(c.id)) } label: { Label(tr("Πληροφορίες ομάδας"), systemImage: "info.circle") }
            Button(role: .destructive) { leaving = c } label: { Label(tr("Αποχώρηση από την ομάδα"), systemImage: "rectangle.portrait.and.arrow.right") }
        }
    }
}

struct ChatRow: View {
    @EnvironmentObject var social: SocialStore
    let chat: Chat

    var body: some View {
        HStack(spacing: 10) {
            if chat.isGroup && chat.imageUrl == nil {
                Image(systemName: "person.3.fill").font(.system(size: 14)).foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(LinearGradient(colors: [seedColor(chat.id), Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)))
            } else {
                Avatar(name: chat.name, path: chat.avatarPath, seed: chat.avatarSeed, size: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(chat.name).font(.callout.weight(chat.unread > 0 ? .bold : .medium)).foregroundColor(.white).lineLimit(1)
                    if chat.muted { Image(systemName: "bell.slash.fill").font(.caption2).foregroundColor(Theme.muted) }
                    Spacer(minLength: 4)
                    if let m = chat.lastMessage {
                        Text(chatTime(m.createdAt)).font(.caption2).foregroundColor(chat.unread > 0 ? Theme.accent2 : Theme.muted)
                    }
                }
                HStack {
                    Text(chat.lastMessage.map { messagePreview($0, myId: social.myId) } ?? (chat.isGroup ? tr("\(chat.memberCount) μέλη") : ""))
                        .font(.caption)
                        .foregroundColor(chat.unread > 0 ? .white : Theme.muted)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if chat.unread > 0 {
                        Text("\(chat.unread)").font(.caption2.weight(.bold)).foregroundColor(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(chat.muted ? Theme.muted : Theme.accent))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/* ---------------- one chat ---------------- */

@MainActor
final class ChatModel: ObservableObject {
    @Published var chat: Chat?
    @Published var messages: [Message] = []
    @Published var reads: [ReadMark] = []
    @Published var loaded = false
    @Published var hasMore = false
    @Published var failed = false
    private var loadingOlder = false

    func load(_ social: SocialStore, _ id: String) async {
        if let c = try? await social.loadChat(id) { chat = c }
        do {
            let p = try await social.messages(id)
            messages = p.messages
            reads = p.reads
            hasMore = p.messages.count >= 60
            loaded = true
            failed = false
            social.markRead(id, messages.last?.id)
        } catch {
            failed = !loaded
            loaded = true
        }
    }

    func newer(_ social: SocialStore, _ id: String) async {
        guard loaded else { return }
        if let c = try? await social.loadChat(id) { chat = c }
        guard let p = try? await social.messages(id, after: messages.last?.id) else { return }
        reads = p.reads
        let have = Set(messages.map { $0.id })
        let new = p.messages.filter { !have.contains($0.id) }
        if !new.isEmpty {
            messages += new
            social.markRead(id, messages.last?.id)
        }
        // deletions of older messages: refresh the visible tail
        if let full = try? await social.messages(id) {
            let byId = Dictionary(full.messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in messages.indices { if let m = byId[messages[i].id], m != messages[i] { messages[i] = m } }
        }
    }

    func older(_ social: SocialStore, _ id: String) async {
        guard hasMore, !loadingOlder, let first = messages.first?.id else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        guard let p = try? await social.messages(id, before: first) else { return }
        let have = Set(messages.map { $0.id })
        messages = p.messages.filter { !have.contains($0.id) } + messages
        hasMore = p.messages.count >= 60
    }

    func append(_ m: Message) {
        if !messages.contains(where: { $0.id == m.id }) { messages.append(m) }
    }

    func markDeleted(_ id: Int64) {
        if let i = messages.firstIndex(where: { $0.id == id }) {
            messages[i].kind = "deleted"
            messages[i].text = nil
        }
    }

    func member(_ id: String?) -> UserCard? {
        guard let id else { return nil }
        return chat?.members.first { $0.id == id } ?? (chat?.other?.id == id ? chat?.other : nil)
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var player: Player
    let chatId: String
    @StateObject private var model = ChatModel()
    @State private var text = ""
    @State private var pickSong = false
    @State private var pickPlaylist = false
    @State private var sending = false

    private var title: String { model.chat?.name ?? social.chat(chatId)?.name ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        if model.hasMore {
                            ProgressView()
                                .controlSize(.small)
                                .padding(10)
                                .onAppear {
                                    let first = model.messages.first?.id
                                    Task {
                                        await model.older(social, chatId)
                                        if let first { proxy.scrollTo(first, anchor: .top) }
                                    }
                                }
                        }
                        if model.loaded && model.messages.isEmpty {
                            SocialEmpty(icon: "hand.wave", title: tr("Πες ένα γεια ή στείλε ένα τραγούδι"))
                        }
                        ForEach(Array(model.messages.enumerated()), id: \.element.id) { i, m in
                            MessageRow(
                                message: m,
                                sender: model.member(m.senderId),
                                group: model.chat?.isGroup ?? false,
                                firstOfRun: i == 0 || model.messages[i - 1].senderId != m.senderId || model.messages[i - 1].kind == "system",
                                seen: seenText(for: m),
                                open: { openMessageCard(m, store: store, social: social, router: router) },
                                delete: { delete(m) }
                            )
                            .id(m.id)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
                .onChange(of: model.messages.last?.id) { id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            .overlay {
                if !model.loaded { ProgressView() } else if model.failed { SocialEmpty(icon: "wifi.slash", title: tr("Δεν ήταν δυνατή η φόρτωση")) }
            }
            inputBar
        }
        .background(Theme.bg)
        .navigationTitle(title)
        .task {
            social.openChat = chatId
            await model.load(social, chatId)
        }
        .onChange(of: social.tick) { _ in Task { await model.newer(social, chatId) } }
        .onDisappear { if social.openChat == chatId { social.openChat = nil } }
        .sheet(isPresented: $pickSong) {
            TrackPickerSheet(title: tr("Στείλε ένα τραγούδι")) { t in send(.track(t)) }
        }
        .sheet(isPresented: $pickPlaylist) {
            PlaylistPickerSheet { p in send(.playlist(p, cover: store.playlistCover(p))) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                if let o = model.chat?.other { router.go(.profile(o.id)) } else { router.go(.groupInfo(chatId)) }
            } label: {
                HStack(spacing: 10) {
                    Avatar(name: title, path: model.chat?.avatarPath, seed: model.chat?.avatarSeed ?? chatId, size: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.headline).foregroundColor(.white).lineLimit(1)
                        if let c = model.chat, c.isGroup {
                            Text(tr("\(c.memberCount) μέλη")).font(.caption).foregroundColor(Theme.muted)
                        } else if let l = model.chat?.other.flatMap({ model.member($0.id)?.listening }), l.live {
                            Text(tr("Ακούει τώρα")).font(.caption).foregroundColor(Theme.accent2)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.chat?.isGroup == true ? tr("Πληροφορίες ομάδας") : tr("Προβολή προφίλ"))
            Spacer()
            jamMenu
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var jamMenu: some View {
        Menu {
            if let j = model.chat?.jam, social.jam?.id != j.id {
                Button { Task { await social.joinJam(j.id) } } label: { Label(tr("Μπες στο Jam της ομάδας"), systemImage: "headphones") }
            }
            if social.jam != nil {
                Button {
                    Task {
                        if let c = model.chat, c.isGroup {
                            await social.inviteToJam(chatId: c.id)
                        } else if let o = model.chat?.other {
                            await social.inviteToJam(userIds: [o.id])
                        }
                    }
                } label: { Label(tr("Πρόσκληση στο Jam μου"), systemImage: "person.badge.plus") }
                Button { social.showJam = true } label: { Label(tr("Ρυθμίσεις Jam"), systemImage: "slider.horizontal.3") }
            } else {
                Button {
                    Task {
                        if let c = model.chat, c.isGroup {
                            await social.startJam(chatId: c.id)
                        } else if let o = model.chat?.other {
                            await social.startJam(userIds: [o.id])
                        }
                    }
                } label: { Label(tr("Ξεκίνα ένα Jam"), systemImage: "person.2.wave.2") }
            }
            Divider()
            if let c = model.chat {
                Button { social.setMuted(c.id, !c.muted) } label: {
                    c.muted ? Label(tr("Κατάργηση σίγασης"), systemImage: "bell") : Label(tr("Σίγαση"), systemImage: "bell.slash")
                }
                if c.isGroup {
                    Button { router.go(.groupInfo(c.id)) } label: { Label(tr("Πληροφορίες ομάδας"), systemImage: "info.circle") }
                }
            }
        } label: {
            Image(systemName: social.jam != nil || model.chat?.jam != nil ? "person.2.wave.2.fill" : "person.2.wave.2")
                .font(.title3)
                .foregroundColor(social.jam != nil || model.chat?.jam != nil ? Theme.accent2 : Theme.muted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Jam")
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button { pickSong = true } label: { Label(tr("Στείλε ένα τραγούδι"), systemImage: "music.note") }
                Button { pickPlaylist = true } label: { Label(tr("Στείλε ένα playlist"), systemImage: "music.note.list") }
                if let t = player.current {
                    Button { send(.track(t)) } label: { Label(tr("Στείλε αυτό που παίζει"), systemImage: "play.circle") }
                }
            } label: {
                Image(systemName: "plus.circle.fill").font(.title2).foregroundColor(Theme.muted)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(tr("Στείλε ένα τραγούδι"))
            TextField(tr("Μήνυμα…"), text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .onSubmit(sendText)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
            Button(action: sendText) {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.gradient))
            }
            .buttonStyle(.pressable)
            .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
            .help(tr("Αποστολή"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func sendText() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        sending = true
        text = ""
        Task {
            if let m = await social.send(chatId, kind: "text", text: t) {
                model.append(m)
            } else {
                text = t
            }
            sending = false
        }
    }

    private func send(_ item: ShareItem) {
        Task {
            if let m = await social.send(chatId, kind: item.kind, ref: item.ref, meta: item.meta) {
                model.append(m)
                Haptics.success()
            }
        }
    }

    private func delete(_ m: Message) {
        Task { if await social.deleteMessage(chatId, m.id) { model.markDeleted(m.id) } }
    }

    /// "Seen" under my last message (1-on-1) / "Seen by N" (group).
    private func seenText(for m: Message) -> String? {
        let me = social.myId
        guard m.senderId == me, let lastMine = model.messages.last(where: { $0.senderId == me }), lastMine.id == m.id else { return nil }
        let seenBy = model.reads.filter { $0.userId != me && $0.lastRead >= m.id }
        if seenBy.isEmpty { return nil }
        if model.chat?.isGroup == true { return tr("Το είδαν \(seenBy.count)") }
        return tr("Το είδε")
    }
}

/// What clicking a card does: play the song, open the playlist / album / artist, join the Jam / group.
@MainActor
func openMessageCard(_ m: Message, store: Store, social: SocialStore, router: Router) {
    guard let ref = m.ref else { return }
    let lib = store.library
    switch m.kind {
    case "track":
        social.playTrack(ref, context: m.meta?.title ?? "")
    case "playlist":
        router.go(.playlist(ref))
    case "album":
        let title = fold(ref)
        let artist = m.meta?.subtitle.map { fold($0) }
        let all = lib.albums.values.filter { fold($0.title) == title }
        if let a = all.first(where: { artist == nil || fold($0.artist) == artist }) ?? all.first {
            router.go(.album(a.key))
        } else {
            store.showToast(tr("Το album δεν βρέθηκε"))
        }
    case "artist":
        let key = artistKey(ref)
        if lib.artists[key] != nil { router.go(.artist(key)) } else { store.showToast(tr("Ο καλλιτέχνης δεν βρέθηκε")) }
    case "jam":
        Task { await social.joinJam(ref) }
    case "group_invite":
        Task { if let c = await social.acceptGroup(ref) { router.go(.chat(c.id)) } }
    default:
        break
    }
}

/// One message: bubble (mine right, theirs left), card, system line or "deleted".
struct MessageRow: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    let message: Message
    let sender: UserCard?
    let group: Bool
    let firstOfRun: Bool
    let seen: String?
    let open: () -> Void
    let delete: () -> Void

    var body: some View {
        let m = message
        let mine = m.senderId == social.myId
        if m.kind == "system" {
            Text(m.text ?? "").font(.caption).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.vertical, 6)
        } else {
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                if group && !mine && firstOfRun {
                    Text(sender?.name ?? "").font(.caption2.weight(.semibold)).foregroundColor(Theme.muted).padding(.leading, 38)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    if mine { Spacer(minLength: 80) }
                    if group && !mine {
                        if firstOfRun, let s = sender {
                            Button { router.go(.profile(s.id)) } label: { Avatar(s, size: 28) }.buttonStyle(.plain)
                        } else {
                            Color.clear.frame(width: 28, height: 1)
                        }
                    }
                    bubble(m, mine: mine)
                    if !mine { Spacer(minLength: 80) }
                }
                if let seen {
                    Text(seen).font(.caption2).foregroundColor(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
            .padding(.top, firstOfRun ? 6 : 0)
        }
    }

    @ViewBuilder
    private func bubble(_ m: Message, mine: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        // Short text hugs; long text wraps up to the cap (no fixed bubble width).
        let maxBubble: CGFloat = 420
        let body = VStack(alignment: .trailing, spacing: 4) {
            if m.kind == "deleted" {
                Label(tr("Το μήνυμα διαγράφηκε"), systemImage: "nosign").font(.callout.italic()).foregroundColor(.white.opacity(0.6))
            } else if m.isCard {
                Button(action: open) {
                    MessageCardBody(message: m, width: 260, actionTitle: action(m), action: action(m) == nil ? nil : open)
                }
                .buttonStyle(.plain)
            }
            if let t = m.text, !t.isEmpty, m.kind != "deleted" {
                ViewThatFits(in: .horizontal) {
                    Text(t).font(.body).foregroundColor(.white).textSelection(.enabled).fixedSize()
                    Text(t).font(.body).foregroundColor(.white).multilineTextAlignment(.leading).textSelection(.enabled)
                        .frame(maxWidth: maxBubble, alignment: .leading)
                }
            }
            Text(chatTime(m.createdAt)).font(.caption2).foregroundColor(.white.opacity(0.55))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(shape.fill(mine ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.card2)))
        .contentShape(shape)
        body.contextMenu {
            if let t = m.text, !t.isEmpty, m.kind != "deleted" {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(t, forType: .string)
                } label: { Label(tr("Αντιγραφή"), systemImage: "doc.on.doc") }
            }
            if m.isCard && m.kind != "deleted" {
                Button(action: open) { Label(tr("Άνοιγμα"), systemImage: "arrow.up.forward") }
            }
            if mine && m.kind != "deleted" {
                Divider()
                Button(role: .destructive, action: delete) { Label(tr("Διαγραφή"), systemImage: "trash") }
            }
        }
    }

    private func action(_ m: Message) -> String? {
        switch m.kind {
        case "jam": return social.jam?.id == m.ref ? tr("Είσαι μέσα") : tr("Μπες")
        case "group_invite": return social.chats.contains { $0.id == m.ref } ? nil : tr("Μπες")
        default: return nil
        }
    }
}

/* ---------------- group info ---------------- */

struct GroupInfoView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @EnvironmentObject var player: Player
    let chatId: String
    @State private var chat: Chat?
    @State private var top: [TopTrack] = []
    @State private var renaming = false
    @State private var newName = ""
    @State private var inviting = false
    @State private var confirmLeave = false

    var body: some View {
        ScrollView {
            if let c = chat {
                content(c)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(60)
            }
        }
        .background(Theme.bg)
        .navigationTitle(chat?.name ?? tr("Πληροφορίες ομάδας"))
        .task(id: social.tick) { await reload() }
        .alert(tr("Μετονομασία ομάδας"), isPresented: $renaming) {
            TextField(tr("Όνομα ομάδας"), text: $newName)
            Button(tr("Αποθήκευση")) { Task { if await social.renameGroup(chatId, newName) { await reload() } } }
            Button(tr("Άκυρο"), role: .cancel) {}
        }
        .confirmationDialog(tr("Αποχώρηση από την ομάδα;"), isPresented: $confirmLeave, titleVisibility: .visible) {
            Button(tr("Αποχώρηση"), role: .destructive) {
                Task { if await social.removeMember(chatId, "me") { router.path = [] } }
            }
        }
        .sheet(isPresented: $inviting) {
            UserPickerSheet(title: tr("Πρόσκληση στην ομάδα"), multiple: true, exclude: Set((chat?.members ?? []).map { $0.id } + (chat?.invited ?? []).map { $0.id })) { users in
                Task { if await social.inviteToGroup(chatId, users.map { $0.id }) { await reload() } }
            }
        }
    }

    @ViewBuilder
    private func content(_ c: Chat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 22) {
                Image(systemName: "person.3.fill").font(.system(size: 44)).foregroundColor(.white)
                    .frame(width: 140, height: 140)
                    .background(Circle().fill(LinearGradient(colors: [seedColor(c.id), Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Ομάδα") + " · " + tr("\(c.memberCount) μέλη")).font(.callout.weight(.semibold)).foregroundColor(.white.opacity(0.8))
                    Text(c.name).font(.system(size: 40, weight: .heavy)).foregroundColor(.white).lineLimit(2)
                    HStack(spacing: 10) {
                        Button {
                            Task {
                                if let j = c.jam, social.jam?.id != j.id { await social.joinJam(j.id) } else if social.jam == nil { await social.startJam(chatId: c.id) } else { social.showJam = true }
                            }
                        } label: {
                            Label(c.jam != nil && social.jam?.id != c.jam?.id ? tr("Μπες στο Jam") : "Jam", systemImage: "person.2.wave.2")
                        }
                        .buttonStyle(.borderedProminent)
                        Button { inviting = true } label: { Label(tr("Πρόσκληση"), systemImage: "person.badge.plus") }
                        Button {
                            social.setMuted(c.id, !c.muted)
                            chat?.muted.toggle()
                        } label: {
                            Label(c.muted ? tr("Κατάργηση σίγασης") : tr("Σίγαση"), systemImage: c.muted ? "bell" : "bell.slash")
                        }
                        MoreMenu {
                            if c.isAdmin {
                                Button { newName = c.name; renaming = true } label: { Label(tr("Μετονομασία ομάδας"), systemImage: "pencil") }
                            }
                            Button(role: .destructive) { confirmLeave = true } label: { Label(tr("Αποχώρηση από την ομάδα"), systemImage: "rectangle.portrait.and.arrow.right") }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28)
            .padding(.top, 32)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [seedColor(c.id).opacity(0.6), Theme.bg], startPoint: .top, endPoint: .bottom))

            let tracks = top.compactMap { store.library.byId[$0.trackId] }
            if !tracks.isEmpty {
                SectionTitle(title: tr("Top 10 της ομάδας αυτόν τον μήνα"))
                TrackList(tracks: tracks, context: c.name)
            }

            SectionTitle(title: tr("Μέλη"))
            VStack(spacing: 2) {
                ForEach(c.members) { u in
                    HStack {
                        PersonRow(user: u, showFollow: false)
                        if c.isAdmin && u.id != social.myId {
                            Menu { memberMenu(c, u) } label: { Image(systemName: "ellipsis").foregroundColor(Theme.muted) }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                        }
                    }
                    .contextMenu { memberMenu(c, u) }
                }
                ForEach(c.invited) { u in
                    UserRow(user: u, subtitle: tr("Έχει προσκληθεί")).opacity(0.6).padding(.horizontal, 10).padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.bottom, 30)
    }

    private func reload() async {
        if let c = try? await social.loadChat(chatId) { chat = c }
        top = await social.chatTop(chatId)
    }

    @ViewBuilder
    private func memberMenu(_ c: Chat, _ u: UserCard) -> some View {
        Button { router.go(.profile(u.id)) } label: { Label(tr("Προβολή προφίλ"), systemImage: "person.crop.circle") }
        if let l = u.listening {
            Button { social.playTrack(l.trackId, context: u.name) } label: { Label(tr("Παίξε αυτό που ακούει"), systemImage: "play") }
        }
        if c.isAdmin && u.id != social.myId {
            Divider()
            Button {
                Task { if await social.setRole(c.id, u.id, admin: !u.isAdmin) { await reload() } }
            } label: {
                u.isAdmin ? Label(tr("Αφαίρεση διαχειριστή"), systemImage: "person.badge.minus") : Label(tr("Κάνε διαχειριστή"), systemImage: "star")
            }
            Button(role: .destructive) {
                Task { if await social.removeMember(c.id, u.id) { await reload() } }
            } label: { Label(tr("Αφαίρεση από την ομάδα"), systemImage: "person.fill.xmark") }
        }
    }
}
