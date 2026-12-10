import SwiftUI

/* ---------------- social UI parts shared by the iPhone and Mac apps (same file) ---------------- */

/// Round photo, or the initials on a colour when there is none.
struct Avatar: View {
    let name: String
    let path: String?
    let seed: String
    var size: CGFloat = 40

    init(name: String, path: String?, seed: String, size: CGFloat = 40) {
        self.name = name
        self.path = path
        self.seed = seed
        self.size = size
    }
    init(_ u: UserCard, size: CGFloat = 40) {
        self.init(name: u.name, path: u.avatarUrl, seed: u.id, size: size)
    }

    var body: some View {
        if let path, !path.isEmpty {
            Cover(path: path, seed: seed, size: size, circle: true)
        } else {
            Circle()
                .fill(LinearGradient(colors: [seedColor(seed), seedColor(seed + "x")], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Text(initials(name)).font(.system(size: size * 0.38, weight: .bold)).foregroundColor(.white))
                .frame(width: size, height: size)
        }
    }
}

/// Small moving equalizer: "playing right now".
struct LiveBars: View {
    var color: Color = Theme.accent2
    var height: CGFloat = 12

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.18)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { i in
                    let v = 0.35 + 0.65 * abs(sin(t * (2.1 + Double(i) * 0.9) + Double(i)))
                    Capsule().fill(color).frame(width: 2.5, height: max(3, height * v))
                }
            }
            .frame(height: height, alignment: .bottom)
            .animation(.easeInOut(duration: 0.18), value: t)
        }
    }
}

/// "▮▮▮ Live" or "12 min ago".
struct ListeningBadge: View {
    let listening: Listening

    var body: some View {
        if listening.live {
            HStack(spacing: 4) {
                LiveBars(height: 10)
                Text(tr("Τώρα")).font(.caption2.weight(.bold)).foregroundColor(Theme.accent2)
            }
        } else {
            Text(agoText(listening.at)).font(.caption2).foregroundColor(Theme.muted)
        }
    }
}

/// The cover of a message card (song, album, playlist, artist).
@MainActor
func messageCover(_ m: Message, _ store: Store) -> String? {
    let lib = store.library
    switch m.kind {
    case "track":
        return m.ref.flatMap { lib.byId[$0]?.coverUrl }
    case "album":
        if let c = m.meta?.coverTrackId.flatMap({ lib.byId[$0]?.coverUrl }) { return c }
        let title = fold(m.ref ?? "")
        return lib.albums.values.first { fold($0.title) == title }?.cover
    case "playlist":
        if let p = m.ref.flatMap({ store.playlist($0) }) { return store.playlistCover(p) }
        return m.meta?.coverTrackId.flatMap { lib.byId[$0]?.coverUrl }
    case "artist":
        return m.ref.flatMap { lib.artists[artistKey($0)]?.cover }
    default:
        return nil
    }
}

/// Label of a card's kind ("Song", "Album"…).
func cardKindName(_ kind: String) -> String {
    switch kind {
    case "track": return tr("Τραγούδι")
    case "album": return "Album"
    case "playlist": return "Playlist"
    case "artist": return tr("Καλλιτέχνης")
    case "jam": return "Jam"
    case "group_invite": return tr("Πρόσκληση σε ομάδα")
    default: return ""
    }
}

/// One-line preview of a message (chat list).
func messagePreview(_ m: Message, myId: String) -> String {
    let mine = m.senderId == myId
    let body: String
    switch m.kind {
    case "text": body = m.text ?? ""
    case "deleted": body = tr("Το μήνυμα διαγράφηκε")
    case "system": body = m.text ?? ""
    case "jam": body = "🎧 " + tr("Πρόσκληση σε Jam")
    case "group_invite": body = tr("Πρόσκληση σε ομάδα") + ": " + (m.meta?.title ?? "")
    default: body = "♫ " + cardKindName(m.kind) + ": " + (m.meta?.title ?? m.ref ?? "")
    }
    return mine && m.kind != "system" ? tr("Εσύ: \(body)") : body
}

/// The card part of a message bubble (song / album / playlist / artist / Jam / group invite).
struct MessageCardBody: View {
    @EnvironmentObject var store: Store
    let message: Message
    var width: CGFloat = 230
    /// "Join" (Jam / group invite) or "Ended".
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        let m = message
        HStack(spacing: 10) {
            switch m.kind {
            case "jam":
                Image(systemName: "headphones")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.gradient))
            case "group_invite":
                Image(systemName: "person.3.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card2))
            default:
                Cover(path: messageCover(m, store), seed: m.ref ?? m.kind, size: 48, corner: m.kind == "artist" ? 24 : 6, circle: m.kind == "artist")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(m.meta?.title ?? m.ref ?? "").font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(2)
                HStack(spacing: 4) {
                    if m.meta?.collab == true { Image(systemName: "person.2.fill").font(.caption2) }
                    Text([cardKindName(m.kind), m.meta?.subtitle ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            if let actionTitle {
                Button(actionTitle) { action?() }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white))
                    .buttonStyle(.plain)
                    .disabled(action == nil)
            } else if m.kind == "track" {
                Image(systemName: "play.circle.fill").font(.title2).foregroundColor(.white.opacity(0.9))
            } else {
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundColor(.white.opacity(0.6))
            }
        }
        .padding(8)
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.25)))
    }
}

/// Empty / info state with an icon.
struct SocialEmpty: View {
    let icon: String
    let title: String
    var text: String = ""

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 38)).foregroundColor(Theme.muted)
            Text(title).font(.headline).foregroundColor(.white).multilineTextAlignment(.center)
            if !text.isEmpty {
                Text(text).font(.subheadline).foregroundColor(Theme.muted).multilineTextAlignment(.center)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity)
    }
}
