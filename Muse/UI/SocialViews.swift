import AppKit
import SwiftUI

/// Light trackpad feedback for social actions (send, follow, join). Does nothing without a Force Touch trackpad.
enum Haptics {
    static func tap() { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
    static func success() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
}

/// Mac sheet frame: title on top, content, buttons at the bottom.
struct SheetChrome<Content: View, Buttons: View>: View {
    let title: String
    var width: CGFloat = 440
    var height: CGFloat = 540
    @ViewBuilder let content: () -> Content
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.bold)).foregroundColor(.white)
            content()
            HStack {
                Spacer()
                buttons()
            }
        }
        .padding(20)
        .frame(width: width, height: height)
        .background(Theme.bg)
    }
}

/* ---------------- Friends page (sidebar → Friends) ---------------- */

struct FriendsPage: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @State private var query = ""
    @State private var results: [UserCard] = []
    @State private var searching = false
    @State private var newMessage = false
    @State private var newGroup = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    PeopleResults(people: results, searching: searching)
                } else {
                    ActivitySections()
                }
            }
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(tr("Φίλοι"))
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else {
                results = []
                return
            }
            searching = true
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            results = await social.searchPeople(q)
            searching = false
        }
        .sheet(isPresented: $newMessage) {
            UserPickerSheet(title: tr("Νέο μήνυμα"), multiple: false) { users in
                guard let u = users.first else { return }
                Task { if let c = await social.openDM(u.id) { router.go(.chat(c.id)) } }
            }
        }
        .sheet(isPresented: $newGroup) { NewGroupSheet() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(tr("Φίλοι")).font(.system(size: 34, weight: .heavy)).foregroundColor(.white)
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(Theme.muted)
                TextField(tr("Βρες άτομα"), text: $query)
                    .textFieldStyle(.plain)
                    .frame(width: 200)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(Theme.muted) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            Menu {
                Button { newMessage = true } label: { Label(tr("Νέο μήνυμα"), systemImage: "square.and.pencil") }
                Button { newGroup = true } label: { Label(tr("Νέα ομάδα"), systemImage: "person.3") }
                Divider()
                Button { social.showJam = true } label: { Label(social.jam == nil ? tr("Ξεκίνα ένα Jam") : "Jam", systemImage: "person.2.wave.2") }
            } label: {
                Image(systemName: "square.and.pencil").font(.title3).foregroundColor(Theme.muted)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(tr("Νέο μήνυμα"))
            Button { router.go(.profile(store.user?.id ?? "me")) } label: {
                Avatar(name: store.user?.name ?? "", path: store.avatarUrl, seed: store.user?.id ?? "me", size: 32)
            }
            .buttonStyle(.pressable)
            .help(tr("Το προφίλ μου"))
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 8)
    }
}

/// Invites, the Jam, what friends play, who you follow.
struct ActivitySections: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !social.invites.isEmpty {
                Button { router.go(.invites) } label: {
                    HStack {
                        Image(systemName: "envelope.badge").foregroundColor(Theme.accent2)
                        Text(tr("Προσκλήσεις")).foregroundColor(.white)
                        Spacer()
                        Text("\(social.invites.groups.count + social.invites.jams.count)")
                            .font(.caption.weight(.bold)).foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent))
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(Theme.muted)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 28)
                .padding(.top, 10)
            }
            if social.jam != nil {
                JamCapsule().padding(.horizontal, 28).padding(.top, 12)
            }
            SectionTitle(title: tr("Τι ακούνε οι φίλοι σου"))
            if social.activity.isEmpty {
                if social.activityLoaded {
                    SocialEmpty(icon: "person.2.wave.2", title: tr("Ακολούθησε φίλους για να βλέπεις τι ακούνε"), text: tr("Βρες άτομα με την αναζήτηση εδώ πάνω."))
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                }
            }
            LazyVStack(spacing: 2) {
                ForEach(social.activity) { a in FriendActivityRow(item: a) }
            }
            .padding(.horizontal, 18)
            let others = social.friends.filter { f in !social.activity.contains { $0.user.id == f.id } }
            if !others.isEmpty {
                SectionTitle(title: tr("Ακολουθείς"))
                LazyVStack(spacing: 2) {
                    ForEach(others) { u in
                        PersonRow(user: u, showFollow: false)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
        // friend activity every ~30 s while this is on screen (and on every pulse)
        .task {
            await social.loadFriends()
            await social.loadInvites()
            while !Task.isCancelled {
                await social.loadActivity()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
}

/// A friend and what they play: click the song = play it, click the name = their profile.
struct FriendActivityRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    let item: ActivityItem
    var compact = false
    @State private var hover = false

    var body: some View {
        let l = item.listening
        let t = store.library.byId[l.trackId]
        HStack(spacing: 12) {
            Button { router.go(.profile(item.user.id)) } label: {
                Avatar(item.user, size: compact ? 38 : 44)
                    .overlay(alignment: .bottomTrailing) {
                        if l.live {
                            Circle().fill(Theme.accent2).frame(width: 11, height: 11).overlay(Circle().stroke(Theme.bg, lineWidth: 2))
                        }
                    }
            }
            .buttonStyle(.plain)
            .help(tr("Προβολή προφίλ"))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Button { router.go(.profile(item.user.id)) } label: {
                        Text(item.user.name).font(.callout.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 4)
                    ListeningBadge(listening: l)
                }
                Button { social.playTrack(l.trackId, context: item.user.name) } label: {
                    HStack(spacing: 8) {
                        Cover(path: t?.coverUrl, seed: t?.albumKey ?? l.trackId, size: 30, corner: 4)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t?.title ?? tr("Άγνωστο τραγούδι")).font(.caption.weight(.medium)).foregroundColor(.white).lineLimit(1)
                            Text(t?.artist ?? "").font(.caption2).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Αναπαραγωγή"))
            }
            if let jid = l.jamId, social.jam?.id != jid {
                Button(tr("Μπες")) {
                    Haptics.tap()
                    Task { await social.joinJam(jid) }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0)))
        .onHover { hover = $0 }
        .contextMenu {
            Button { social.playTrack(l.trackId, context: item.user.name) } label: { Label(tr("Αναπαραγωγή"), systemImage: "play") }
            if let t {
                Button { social.sendItem = .track(t) } label: { Label(tr("Αποστολή σε φίλο"), systemImage: "paperplane") }
            }
            Divider()
            Button { router.go(.profile(item.user.id)) } label: { Label(tr("Προβολή προφίλ"), systemImage: "person.crop.circle") }
            Button {
                Task { if let c = await social.openDM(item.user.id) { router.go(.chat(c.id)) } }
            } label: { Label(tr("Μήνυμα"), systemImage: "message") }
        }
    }
}

/// Friend activity in the right-side panel (next to Lyrics / Queue).
struct FriendsPanel: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if social.jam != nil {
                    JamCapsule().frame(maxWidth: .infinity).padding(.bottom, 8)
                }
                if !social.invites.isEmpty {
                    Button { router.go(.invites) } label: {
                        Label(tr("Προσκλήσεις (\(social.invites.groups.count + social.invites.jams.count))"), systemImage: "envelope.badge")
                            .font(.callout.weight(.semibold))
                            .foregroundColor(Theme.accent2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
                if social.activity.isEmpty {
                    if social.activityLoaded {
                        SocialEmpty(icon: "person.2.wave.2", title: tr("Ακολούθησε φίλους για να βλέπεις τι ακούνε"))
                        Button(tr("Βρες φίλους")) { router.open(.friends) }
                            .frame(maxWidth: .infinity)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(30)
                    }
                }
                ForEach(social.activity) { a in FriendActivityRow(item: a, compact: true) }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
        }
        .task {
            while !Task.isCancelled {
                await social.loadActivity()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
}

/* ---------------- people ---------------- */

/// Avatar, name and what they play now.
struct UserRow: View {
    @EnvironmentObject var store: Store
    let user: UserCard
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Avatar(user, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(user.name).font(.body.weight(.medium)).foregroundColor(.white).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                } else if let l = user.listening, let t = store.library.byId[l.trackId] {
                    HStack(spacing: 4) {
                        if l.live { LiveBars(height: 9) }
                        Text("\(t.title) · \(t.artist)").font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if user.role == "admin" {
                Text(tr("Διαχειριστής")).font(.caption2.weight(.semibold)).foregroundColor(Theme.accent2)
            }
        }
    }
}

/// A person in a page list: click = profile, with Follow and a context menu.
struct PersonRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    let user: UserCard
    var showFollow = true
    @State private var hover = false

    var body: some View {
        HStack {
            Button { router.go(.profile(user.id)) } label: {
                UserRow(user: user).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showFollow && user.id != store.user?.id {
                FollowButton(userId: user.id, following: user.following ?? false)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0)))
        .onHover { hover = $0 }
        .contextMenu {
            Button { router.go(.profile(user.id)) } label: { Label(tr("Προβολή προφίλ"), systemImage: "person.crop.circle") }
            if user.id != store.user?.id {
                Button {
                    Task { if let c = await social.openDM(user.id) { router.go(.chat(c.id)) } }
                } label: { Label(tr("Μήνυμα"), systemImage: "message") }
            }
            if let l = user.listening {
                Button { social.playTrack(l.trackId, context: user.name) } label: { Label(tr("Παίξε αυτό που ακούει"), systemImage: "play") }
            }
        }
    }
}

/// Follow / Following button with its own state.
struct FollowButton: View {
    @EnvironmentObject var social: SocialStore
    let userId: String
    @State var following: Bool
    @State private var busy = false

    var body: some View {
        Button {
            let on = !following
            busy = true
            Haptics.tap()
            Task {
                if await social.setFollow(userId, on) { following = on }
                busy = false
            }
        } label: {
            Text(following ? tr("Ακολουθείς") : tr("Ακολούθησε"))
                .font(.caption.weight(.bold))
                .foregroundColor(following ? .white : .black)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(following ? Theme.card2 : Color.white))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

struct PeopleResults: View {
    let people: [UserCard]
    let searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if people.isEmpty {
                if searching {
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                } else {
                    SocialEmpty(icon: "person.fill.questionmark", title: tr("Δεν βρέθηκε κανείς"))
                }
            }
            ForEach(people) { u in PersonRow(user: u) }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }
}

/// Followers / following of someone.
struct PeopleListView: View {
    @EnvironmentObject var social: SocialStore
    let userId: String
    let followers: Bool
    @State private var people: [UserCard] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text(followers ? tr("Ακόλουθοι") : tr("Ακολουθεί"))
                    .font(.system(size: 30, weight: .heavy)).foregroundColor(.white)
                    .padding(.horizontal, 10).padding(.top, 24).padding(.bottom, 10)
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                } else if people.isEmpty {
                    SocialEmpty(icon: "person.2", title: followers ? tr("Κανένας ακόλουθος ακόμα") : tr("Δεν ακολουθεί κανέναν ακόμα"))
                }
                ForEach(people) { u in PersonRow(user: u) }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(followers ? tr("Ακόλουθοι") : tr("Ακολουθεί"))
        .task {
            if followers {
                people = await social.followers(userId)
            } else {
                people = await social.following(userId)
            }
            loaded = true
        }
    }
}

/* ---------------- invites ---------------- */

struct InvitesView: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Προσκλήσεις")).font(.system(size: 30, weight: .heavy)).foregroundColor(.white).padding(.top, 24)
                if social.invites.isEmpty {
                    SocialEmpty(icon: "envelope.open", title: tr("Δεν έχεις προσκλήσεις"))
                }
                if !social.invites.jams.isEmpty {
                    Text("Jam").font(.headline).foregroundColor(Theme.muted).padding(.top, 8)
                    ForEach(social.invites.jams) { j in
                        HStack(spacing: 12) {
                            Image(systemName: "headphones").font(.title3).foregroundColor(.white)
                                .frame(width: 40, height: 40).background(Circle().fill(Theme.gradient))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr("Jam του \(j.host?.name ?? j.inviter?.name ?? "")")).font(.callout.weight(.semibold)).foregroundColor(.white)
                                Text(tr("\(j.memberCount) άτομα ακούνε μαζί")).font(.caption).foregroundColor(Theme.muted)
                            }
                            Spacer()
                            Button(tr("Απόρριψη")) { social.declineJam(j.jamId) }
                            Button(tr("Μπες")) {
                                Haptics.tap()
                                Task { await social.joinJam(j.jamId) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                    }
                }
                if !social.invites.groups.isEmpty {
                    Text(tr("Ομάδες")).font(.headline).foregroundColor(Theme.muted).padding(.top, 8)
                    ForEach(social.invites.groups) { g in
                        HStack(spacing: 12) {
                            Avatar(name: g.name, path: nil, seed: g.chatId, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.name).font(.callout.weight(.semibold)).foregroundColor(.white)
                                Text(tr("Από \(g.inviter?.name ?? "")") + " · " + tr("\(g.memberCount) μέλη")).font(.caption).foregroundColor(Theme.muted)
                            }
                            Spacer()
                            Button(tr("Απόρριψη")) { social.declineGroup(g.chatId) }
                            Button(tr("Αποδοχή")) {
                                Haptics.tap()
                                Task { if let c = await social.acceptGroup(g.chatId) { router.go(.chat(c.id)) } }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 30)
        }
        .background(Theme.bg)
        .navigationTitle(tr("Προσκλήσεις"))
        .task { await social.loadInvites() }
    }
}

/* ---------------- Jam ---------------- */

/// "Jam · N people" with the members' avatars. Click = Jam settings.
struct JamCapsule: View {
    @EnvironmentObject var social: SocialStore

    var body: some View {
        if let j = social.jam {
            Button { social.showJam = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.wave.2.fill").font(.callout.weight(.semibold))
                    Text(tr("Jam · \(j.capacityLabel)")).font(.callout.weight(.bold)).lineLimit(1)
                    HStack(spacing: -7) {
                        ForEach(j.members.prefix(4)) { m in
                            Avatar(m, size: 20).overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1.5))
                        }
                    }
                    if !j.canControl {
                        Image(systemName: "lock.fill").font(.caption2)
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.gradient))
                .shadow(color: Theme.accent.opacity(0.35), radius: 6, y: 2)
            }
            .buttonStyle(.pressable)
            .help(tr("Ρυθμίσεις Jam"))
            .transition(.scale.combined(with: .opacity))
        }
    }
}

/// Jam settings and members: invite, everyone controls, make admin, remove, Exit jam. Without a Jam: "Start a Jam".
struct JamSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    @State private var inviting = false
    @State private var starting = false

    var body: some View {
        SheetChrome(title: "Jam", width: 460, height: 580) {
            if let j = social.jam {
                jamList(j)
            } else {
                startView
            }
        } buttons: {
            Button(tr("Τέλος")) { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .sheet(isPresented: $inviting) {
            UserPickerSheet(title: tr("Πρόσκληση στο Jam"), multiple: true, exclude: Set((social.jam?.members ?? []).map { $0.id })) { users in
                Task {
                    if social.jam == nil {
                        await social.startJam(userIds: users.map { $0.id })
                    } else {
                        await social.inviteToJam(userIds: users.map { $0.id })
                    }
                }
            }
        }
    }

    private var startView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "person.2.wave.2.fill").font(.system(size: 50)).foregroundStyle(Theme.gradient)
            Text(tr("Ακούστε μαζί")).font(.title2.weight(.bold)).foregroundColor(.white)
            Text(tr("Ξεκίνα ένα Jam: οι φίλοι σου ακούνε ό,τι παίζει σε συγχρονισμό και μπορούν να προσθέτουν τραγούδια στην ουρά."))
                .font(.callout).foregroundColor(Theme.muted).multilineTextAlignment(.center).padding(.horizontal, 20)
            Button {
                starting = true
                Task {
                    await social.startJam()
                    starting = false
                    if social.jam != nil { inviting = true }
                }
            } label: {
                HStack {
                    if starting { ProgressView().controlSize(.small) }
                    Text(tr("Ξεκίνα ένα Jam")).font(.headline)
                }
                .foregroundColor(.black)
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.white))
            }
            .buttonStyle(.pressable)
            .disabled(starting)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func jamList(_ j: Jam) -> some View {
        let admin = social.amJamAdmin
        return List {
            if let t = j.trackId.flatMap({ store.library.byId[$0] }) {
                Section(j.chatName.map { tr("Jam της ομάδας \($0)") } ?? tr("Παίζει τώρα")) {
                    HStack(spacing: 12) {
                        Cover(path: t.coverUrl, seed: t.albumKey, size: 46, corner: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.headline).foregroundColor(.white).lineLimit(1)
                            Text(t.artist).font(.callout).foregroundColor(Theme.muted).lineLimit(1)
                        }
                        Spacer()
                        if j.playing { LiveBars(height: 14) }
                    }
                    if !j.canControl {
                        Label(tr("Μόνο ο διαχειριστής του Jam ελέγχει την αναπαραγωγή"), systemImage: "lock")
                            .font(.footnote).foregroundColor(Theme.muted)
                    }
                }
            }

            Section(tr("\(j.capacityLabel) άτομα")) {
                ForEach(j.members) { m in
                    HStack {
                        UserRow(user: m, subtitle: m.id == j.adminId ? tr("Διαχειριστής") : nil)
                        if m.id == j.adminId {
                            Image(systemName: "crown.fill").foregroundColor(.yellow)
                        } else if admin && m.id != social.myId {
                            Menu {
                                Button { social.makeJamAdmin(m.id) } label: { Label(tr("Κάνε διαχειριστή"), systemImage: "crown") }
                                Button(role: .destructive) { social.removeFromJam(m.id) } label: { Label(tr("Αφαίρεση από το Jam"), systemImage: "person.fill.xmark") }
                            } label: {
                                Image(systemName: "ellipsis").foregroundColor(Theme.muted)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                    }
                    .contextMenu {
                        if admin && m.id != social.myId {
                            Button { social.makeJamAdmin(m.id) } label: { Label(tr("Κάνε διαχειριστή"), systemImage: "crown") }
                            Button(role: .destructive) { social.removeFromJam(m.id) } label: { Label(tr("Αφαίρεση από το Jam"), systemImage: "person.fill.xmark") }
                        }
                    }
                }
                ForEach(j.invited) { u in
                    HStack {
                        UserRow(user: u, subtitle: tr("Έχει προσκληθεί")).opacity(0.6)
                        if admin {
                            Button(tr("Ακύρωση")) { social.removeFromJam(u.id) }
                        }
                    }
                }
                Button { social.copyJamLink() } label: { Label(tr("Αντιγραφή συνδέσμου"), systemImage: "link") }
                    .buttonStyle(.plain)
                    .foregroundColor(Theme.accent2)
                Button { inviting = true } label: { Label(tr("Πρόσκληση φίλων"), systemImage: "person.badge.plus") }
                    .buttonStyle(.plain)
                    .foregroundColor(Theme.accent2)
            }

            if admin {
                Section {
                    Toggle(isOn: Binding(get: { j.everyoneControls }, set: { social.setEveryoneControls($0) })) {
                        Label(tr("Όλοι ελέγχουν την αναπαραγωγή"), systemImage: "hand.raised")
                    }
                }
            }

            Section(tr("Καθυστέρηση ήχου στο Jam")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Slider(value: $social.jamOffsetMs, in: -500...500, step: 10)
                        Text("\(Int(social.jamOffsetMs.rounded())) ms").foregroundColor(Theme.muted).monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                    Text(tr("Ανέβασέ το αν αυτή η συσκευή ακούγεται πίσω (Bluetooth)")).font(.caption).foregroundColor(Theme.muted)
                    if !social.jamSyncInfo.isEmpty {
                        Text(social.jamSyncInfo).font(.caption2).foregroundColor(Theme.muted).monospacedDigit()
                    }
                }
            }

            let queue = j.queue.compactMap { store.library.byId[$0] }
            if !queue.isEmpty {
                Section(tr("Ουρά του Jam")) {
                    ForEach(Array(queue.prefix(30).enumerated()), id: \.offset) { _, t in
                        HStack(spacing: 10) {
                            Cover(path: t.coverUrl, seed: t.albumKey, size: 32, corner: 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).font(.callout).foregroundColor(.white).lineLimit(1)
                                Text(t.artist).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                            }
                        }
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    social.leaveJam()
                    dismiss()
                } label: {
                    Label(tr("Έξοδος από το Jam"), systemImage: "rectangle.portrait.and.arrow.right")
                }
                .buttonStyle(.plain)
                .foregroundColor(.red)
                Text(tr("Συνεχίζεις να ακούς μόνος σου από εκεί που είσαι.")).font(.caption).foregroundColor(Theme.muted)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }
}

/* ---------------- pickers ---------------- */

/// Pick friends (or anyone, by search): new message, new group, invites, collaborators.
struct UserPickerSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let title: String
    var multiple = true
    var exclude: Set<String> = []
    let onDone: ([UserCard]) -> Void
    @State private var query = ""
    @State private var results: [UserCard] = []
    @State private var picked: [UserCard] = []

    private var shown: [UserCard] {
        let base = query.trimmingCharacters(in: .whitespaces).isEmpty ? social.friends : results
        return base.filter { !exclude.contains($0.id) && $0.id != store.user?.id }
    }

    var body: some View {
        SheetChrome(title: title, width: 420, height: 520) {
            TextField(tr("Αναζήτηση ατόμων"), text: $query).textFieldStyle(.roundedBorder)
            List {
                if shown.isEmpty {
                    SocialEmpty(icon: "person.2", title: query.isEmpty ? tr("Ακολούθησε άτομα για να τα βρίσκεις εδώ") : tr("Δεν βρέθηκε κανείς"))
                }
                ForEach(shown) { u in
                    Button {
                        if multiple {
                            if let i = picked.firstIndex(where: { $0.id == u.id }) { picked.remove(at: i) } else { picked.append(u) }
                        } else {
                            dismiss()
                            onDone([u])
                        }
                    } label: {
                        HStack {
                            UserRow(user: u)
                            if multiple {
                                Image(systemName: picked.contains { $0.id == u.id } ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundColor(picked.contains { $0.id == u.id } ? Theme.accent2 : Theme.muted)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        } buttons: {
            Button(tr("Άκυρο")) { dismiss() }.keyboardShortcut(.cancelAction)
            if multiple {
                Button(picked.isEmpty ? tr("Τέλος") : tr("Τέλος (\(picked.count))")) {
                    dismiss()
                    if !picked.isEmpty { onDone(picked) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(picked.isEmpty)
            }
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            results = await social.searchPeople(q)
        }
        .task { await social.loadFriends() }
    }
}

struct NewGroupSheet: View {
    @EnvironmentObject var social: SocialStore
    @EnvironmentObject var router: Router
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var members: [UserCard] = []
    @State private var picking = false
    @State private var busy = false

    var body: some View {
        SheetChrome(title: tr("Νέα ομάδα"), width: 420, height: 480) {
            TextField(tr("Όνομα ομάδας"), text: $name).textFieldStyle(.roundedBorder)
            Button { picking = true } label: { Label(tr("Προσθήκη μελών"), systemImage: "person.badge.plus") }
            List {
                ForEach(members) { u in
                    HStack {
                        UserRow(user: u)
                        Button { members.removeAll { $0.id == u.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(Theme.muted)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            Text(tr("Οι φίλοι σου θα πάρουν πρόσκληση και μπαίνουν όταν την αποδεχτούν.")).font(.caption).foregroundColor(Theme.muted)
        } buttons: {
            Button(tr("Άκυρο")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(tr("Δημιουργία")) {
                busy = true
                Task {
                    if let c = await social.createGroup(name, members.map { $0.id }) {
                        dismiss()
                        router.go(.chat(c.id))
                    }
                    busy = false
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || members.isEmpty)
        }
        .sheet(isPresented: $picking) {
            UserPickerSheet(title: tr("Προσθήκη μελών"), multiple: true, exclude: Set(members.map { $0.id })) { users in
                members += users
            }
        }
    }
}

/// Search the library and pick a song (send a song, pinned song).
struct TrackPickerSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    let title: String
    let onPick: (Track) -> Void
    @State private var query = ""

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = tracks(q)
        SheetChrome(title: title, width: 440, height: 540) {
            TextField(tr("Καλλιτέχνης ή τραγούδι"), text: $query).textFieldStyle(.roundedBorder)
            List {
                if list.isEmpty {
                    SocialEmpty(icon: "magnifyingglass", title: tr("Δεν βρέθηκε τίποτα"))
                }
                Section(q.isEmpty ? tr("Πρόσφατα") : tr("Τραγούδια")) {
                    ForEach(list) { t in
                        Button {
                            dismiss()
                            onPick(t)
                        } label: {
                            HStack(spacing: 12) {
                                Cover(path: t.coverUrl, seed: t.albumKey, size: 38, corner: 4)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title).foregroundColor(.white).lineLimit(1)
                                    Text(t.artist).font(.caption).foregroundColor(Theme.muted).lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        } buttons: {
            Button(tr("Άκυρο")) { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    /// Empty query: the current song, then recently played. Otherwise library search.
    private func tracks(_ q: String) -> [Track] {
        if !q.isEmpty { return Array(store.library.search(q).prefix(60)) }
        var out: [Track] = []
        var seen = Set<String>()
        if let c = player.current {
            out.append(c)
            seen.insert(c.id)
        }
        for id in store.recentTracks.prefix(40) where !seen.contains(id) {
            if let t = store.library.byId[id] {
                out.append(t)
                seen.insert(id)
            }
        }
        return out
    }
}

/// Pick one of my playlists (send a playlist).
struct PlaylistPickerSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let onPick: (Playlist) -> Void

    var body: some View {
        SheetChrome(title: tr("Στείλε ένα playlist"), width: 420, height: 500) {
            List {
                ForEach(store.playlists + social.collab + store.saved) { p in
                    Button {
                        dismiss()
                        onPick(p)
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistArt(p: p, size: 40, corner: 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlistTitle(p)).foregroundColor(.white).lineLimit(1)
                                Text(tr("\(p.trackIds.count) τραγούδια")).font(.caption).foregroundColor(Theme.muted)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        } buttons: {
            Button(tr("Άκυρο")) { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }
}

/* ---------------- Send to… ---------------- */

/// Share → Send to friend: recent chats and friends, with an optional message.
struct SendToSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var social: SocialStore
    @Environment(\.dismiss) var dismiss
    let item: ShareItem
    @State private var caption = ""
    @State private var query = ""
    @State private var results: [UserCard] = []
    @State private var sent = Set<String>()
    @State private var busy = Set<String>()

    var body: some View {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        let chats = social.chats.filter { q.isEmpty || fold($0.name).contains(q) }
        let dmIds = Set(social.chats.compactMap { $0.other?.id })
        let people = (q.isEmpty ? social.friends : results).filter { !dmIds.contains($0.id) && $0.id != store.user?.id }
        SheetChrome(title: tr("Αποστολή σε…"), width: 460, height: 580) {
            HStack(spacing: 12) {
                Cover(path: item.coverPath, seed: item.ref, size: 50, corner: item.kind == "artist" ? 25 : 6, circle: item.kind == "artist")
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.headline).foregroundColor(.white).lineLimit(1)
                    Text([cardKindName(item.kind), item.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundColor(Theme.muted).lineLimit(1)
                }
            }
            TextField(tr("Πρόσθεσε ένα μήνυμα (προαιρετικό)"), text: $caption).textFieldStyle(.roundedBorder)
            TextField(tr("Αναζήτηση"), text: $query).textFieldStyle(.roundedBorder)
            List {
                if !chats.isEmpty {
                    Section(tr("Συνομιλίες")) {
                        ForEach(chats) { c in
                            row(key: "c:" + c.id, name: c.name, path: c.avatarPath, seed: c.avatarSeed, group: c.isGroup) {
                                await social.send(item, toChat: c.id, caption: caption)
                            }
                        }
                    }
                }
                if !people.isEmpty {
                    Section(q.isEmpty ? tr("Φίλοι") : tr("Άτομα")) {
                        ForEach(people) { u in
                            row(key: "u:" + u.id, name: u.name, path: u.avatarUrl, seed: u.id, group: false) {
                                await social.send(item, toUser: u.id, caption: caption)
                            }
                        }
                    }
                }
                if chats.isEmpty && people.isEmpty {
                    SocialEmpty(icon: "person.2", title: tr("Ακολούθησε άτομα για να τα βρίσκεις εδώ"))
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        } buttons: {
            Button(tr("Τέλος")) { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            results = await social.searchPeople(q)
        }
        .task {
            await social.loadFriends()
            if !social.chatsLoaded { await social.loadChats() }
        }
    }

    private func row(key: String, name: String, path: String?, seed: String, group: Bool, send: @escaping () async -> Bool) -> some View {
        HStack(spacing: 12) {
            if group && path == nil {
                Image(systemName: "person.3.fill").font(.system(size: 13)).foregroundColor(.white)
                    .frame(width: 34, height: 34).background(Circle().fill(seedColor(seed)))
            } else {
                Avatar(name: name, path: path, seed: seed, size: 34)
            }
            Text(name).foregroundColor(.white).lineLimit(1)
            Spacer()
            if sent.contains(key) {
                Label(tr("Στάλθηκε"), systemImage: "checkmark").font(.caption.weight(.bold)).foregroundColor(Theme.accent2)
            } else if busy.contains(key) {
                ProgressView().controlSize(.small)
            } else {
                Button(tr("Αποστολή")) {
                    busy.insert(key)
                    Task {
                        if await send() {
                            sent.insert(key)
                            Haptics.success()
                        }
                        busy.remove(key)
                    }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white))
                .buttonStyle(.plain)
            }
        }
    }
}
